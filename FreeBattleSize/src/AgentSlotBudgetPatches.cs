using System;
using System.Collections;
using System.Collections.Generic;
using System.Reflection;
using HarmonyLib;
using TaleWorlds.Core;
using TaleWorlds.MountAndBlade;

namespace FreeBattleSize
{
    /// <summary>
    /// Optional performance budget for the number of agent slots a battle may
    /// occupy. A mounted troop spawned with its horse costs 2 slots (rider and
    /// mount); every other troop costs 1 slot. Initial spawn counts are scaled
    /// proportionally across both sides, and reinforcement spawns are limited to
    /// the slots still available in the budget.
    /// </summary>
    internal static class AgentSlotBudgetPatches
    {
        private static readonly object Sync = new object();
        private static Mission _planMission;
        private static int[] _plannedCounts;
        private static bool _planScaled;
        private static int _reinforcementsAllowed;
        private static int _reinforcementsBlocked;
        private static bool _reinforcementBlockLogged;
        private static FieldInfo _reservedTroopsField;

        internal static bool PlanScaled
        {
            get { lock (Sync) { return _planScaled; } }
        }

        internal static int ReinforcementsAllowed
        {
            get { lock (Sync) { return _reinforcementsAllowed; } }
        }

        internal static int ReinforcementsBlocked
        {
            get { lock (Sync) { return _reinforcementsBlocked; } }
        }

        internal static int ComputeSlotCost(bool mounted, bool horse)
        {
            return (mounted && horse) ? 2 : 1;
        }

        internal static int[] BuildPrefixCosts(bool[] mounted)
        {
            if (mounted == null)
            {
                return new int[] { 0 };
            }
            int[] prefix = new int[mounted.Length + 1];
            prefix[0] = 0;
            for (int i = 0; i < mounted.Length; i++)
            {
                prefix[i + 1] = prefix[i] + ComputeSlotCost(mounted[i], true);
            }
            return prefix;
        }

        internal static int FindMaxAffordableCount(int[] prefix, int remaining)
        {
            if (prefix == null || prefix.Length == 0 || remaining <= 0)
            {
                return 0;
            }
            int count = 0;
            for (int i = 1; i < prefix.Length; i++)
            {
                if (prefix[i] <= remaining)
                {
                    count = i;
                }
                else
                {
                    break;
                }
            }
            return count;
        }

        internal static int[] PlanInitialCounts(int[] requestedCounts, int[][] prefixCosts, int budget)
        {
            if (requestedCounts == null)
            {
                return new int[0];
            }
            int sideCount = requestedCounts.Length;
            int[] result = new int[sideCount];
            if (sideCount == 0 || budget <= 0 || prefixCosts == null)
            {
                return result;
            }

            int[] requested = new int[sideCount];
            long totalCost = 0;
            for (int i = 0; i < sideCount; i++)
            {
                int req = requestedCounts[i];
                if (req < 0) req = 0;
                int[] prefix = (i < prefixCosts.Length) ? prefixCosts[i] : null;
                if (prefix == null || prefix.Length == 0)
                {
                    req = 0;
                }
                else if (req > prefix.Length - 1)
                {
                    req = prefix.Length - 1;
                }
                requested[i] = req;
                if (req > 0)
                {
                    totalCost += prefix[req];
                }
            }

            if (totalCost <= 0)
            {
                return result;
            }
            if (totalCost <= budget)
            {
                for (int i = 0; i < sideCount; i++)
                {
                    result[i] = requested[i];
                }
                return result;
            }

            long[] remainders = new long[sideCount];
            long assignedCost = 0;
            for (int i = 0; i < sideCount; i++)
            {
                if (requested[i] <= 0) continue;
                long numerator = (long)requested[i] * (long)budget;
                int quota = (int)(numerator / totalCost);
                if (quota > requested[i]) quota = requested[i];
                result[i] = quota;
                remainders[i] = numerator % totalCost;
                assignedCost += prefixCosts[i][result[i]];
            }

            // Variable mounted/foot composition can make the initial proportional
            // floors exceed the budget slightly. Trim the largest side until the
            // summed cumulative cost fits.
            while (assignedCost > budget)
            {
                int bestSide = -1;
                for (int i = 0; i < sideCount; i++)
                {
                    if (result[i] <= 0) continue;
                    if (bestSide < 0 || result[i] > result[bestSide])
                    {
                        bestSide = i;
                    }
                }
                if (bestSide < 0) break;
                int before = prefixCosts[bestSide][result[bestSide]];
                int after = prefixCosts[bestSide][result[bestSide] - 1];
                result[bestSide]--;
                assignedCost -= (before - after);
                remainders[bestSide] = -1;
            }

            // Spend any left-over slots in descending fractional-remainder order,
            // always re-checking the actual cumulative cost of the next troop.
            while (true)
            {
                int best = -1;
                for (int i = 0; i < sideCount; i++)
                {
                    if (result[i] >= requested[i] || remainders[i] < 0) continue;
                    if (best < 0 || remainders[i] > remainders[best])
                    {
                        best = i;
                    }
                }
                if (best < 0) break;
                int nextCount = result[best] + 1;
                int extraCost = prefixCosts[best][nextCount] - prefixCosts[best][result[best]];
                if (assignedCost + extraCost <= budget)
                {
                    result[best] = nextCount;
                    assignedCost += extraCost;
                }
                else
                {
                    remainders[best] = -1;
                }
            }

            return result;
        }

        internal static bool TryInstall(Harmony harmony)
        {
            try
            {
                if (harmony == null) throw new ArgumentNullException("harmony");
                MethodInfo target = typeof(MissionBattleSideSpawnContext).GetMethod(
                    "SpawnTroops",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic,
                    null,
                    new Type[] { typeof(int), typeof(bool) },
                    null);
                if (target == null)
                {
                    throw new MissingMethodException("MissionBattleSideSpawnContext.SpawnTroops(int,bool)");
                }
                MethodInfo prefix = typeof(AgentSlotBudgetPatches).GetMethod(
                    "SpawnTroopsPrefix", BindingFlags.Static | BindingFlags.NonPublic);
                if (prefix == null)
                {
                    throw new MissingMethodException("AgentSlotBudgetPatches.SpawnTroopsPrefix");
                }
                harmony.Patch(target, prefix: new HarmonyMethod(prefix));
                RuntimeState.AgentSlotBudgetPatched = true;
                RuntimeState.Log("AGENT_BUDGET_PATCH_OK harmony=" + harmony.Id
                    + " target=MissionBattleSideSpawnContext.SpawnTroops prefix=SpawnTroopsPrefix");
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.AgentSlotBudgetPatched = false;
                RuntimeState.LogException("AGENT_BUDGET_PATCH_FAILED", ex);
                return false;
            }
        }

        internal static void Reset()
        {
            lock (Sync)
            {
                _planMission = null;
                _plannedCounts = null;
                _planScaled = false;
                _reinforcementsAllowed = 0;
                _reinforcementsBlocked = 0;
                _reinforcementBlockLogged = false;
            }
        }

        private static bool SpawnTroopsPrefix(MissionBattleSideSpawnContext __instance, ref int number, bool isReinforcement)
        {
            if (__instance == null) return true;
            try
            {
                if (!RuntimeState.Enabled || !RuntimeState.AgentSlotBudgetPatched
                    || !RuntimeState.AgentSlotBudgetEnabled || number <= 0)
                {
                    return true;
                }
                if (isReinforcement)
                {
                    return HandleReinforcement(__instance, ref number);
                }
                return HandleInitialSpawn(__instance, ref number);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("AGENT_BUDGET_ERROR", ex);
                return true;
            }
        }

        private static bool HandleInitialSpawn(MissionBattleSideSpawnContext context, ref int number)
        {
            int requestedNumber = number;
            Mission mission = Mission.Current;
            lock (Sync)
            {
                if (_plannedCounts == null || (mission != null && !ReferenceEquals(_planMission, mission)))
                {
                    MissionBattleSideSpawnContext[] contexts = GetSideContexts(context);
                    if (contexts[0] == null || contexts[1] == null)
                    {
                        // Fail open: without both side contexts the shared budget cannot
                        // be planned safely, so keep the game's original initial spawn.
                        RuntimeState.Log("AGENT_SLOT_BUDGET_FALLBACK reason=side-context-unavailable");
                        return true;
                    }
                    int[] requestedCounts = new int[2];
                    int[][] prefixCosts = new int[2][];
                    for (int i = 0; i < 2; i++)
                    {
                        MissionBattleSideSpawnContext sideContext = contexts[i];
                        int requested;
                        if (sideContext == null)
                        {
                            requested = 0;
                        }
                        else if (ReferenceEquals(sideContext, context))
                        {
                            requested = requestedNumber;
                        }
                        else
                        {
                            requested = sideContext.ReservedTroopsCount;
                        }
                        if (requested < 0) requested = 0;
                        requestedCounts[i] = requested;
                        bool[] mounted = ReadMountedFlags(sideContext, requested);
                        prefixCosts[i] = BuildPrefixCosts(mounted);
                    }

                    int budget = RuntimeState.MaxAgentSlots;
                    int[] planned = PlanInitialCounts(requestedCounts, prefixCosts, budget);
                    _plannedCounts = planned;
                    _planMission = mission;
                    bool scaled = false;
                    for (int i = 0; i < 2; i++)
                    {
                        if (planned[i] < requestedCounts[i]) scaled = true;
                    }
                    if (scaled) _planScaled = true;
                    RuntimeState.Log("AGENT_SLOT_BUDGET_PLAN budget=" + budget
                        + " requested_defender=" + requestedCounts[0]
                        + " requested_attacker=" + requestedCounts[1]
                        + " planned_defender=" + planned[0]
                        + " planned_attacker=" + planned[1]
                        + " scaled=" + (scaled ? "true" : "false"));
                }

                int sideIndex = GetSideIndex(context);
                if (sideIndex >= 0 && sideIndex < _plannedCounts.Length)
                {
                    int plannedCount = _plannedCounts[sideIndex];
                    if (plannedCount < 0) plannedCount = 0;
                    if (plannedCount < number)
                    {
                        number = plannedCount;
                        _planScaled = true;
                    }
                }
            }
            return true;
        }

        private static bool HandleReinforcement(MissionBattleSideSpawnContext context, ref int number)
        {
            int requested = number;
            int budget = RuntimeState.MaxAgentSlots;
            int activeSlots = CountActiveSlots();
            int remaining = budget - activeSlots;
            if (remaining <= 0)
            {
                number = 0;
                bool logEvent;
                lock (Sync)
                {
                    logEvent = !_reinforcementBlockLogged;
                    if (logEvent)
                    {
                        _reinforcementBlockLogged = true;
                        _reinforcementsBlocked += requested;
                    }
                }
                if (logEvent)
                {
                    RuntimeState.Log("AGENT_SLOT_BUDGET_REINFORCEMENT_BLOCKED active=" + activeSlots
                        + " budget=" + budget + " requested=" + requested);
                }
                return true;
            }

            bool[] mounted = ReadMountedFlags(context, requested);
            int[] prefix = BuildPrefixCosts(mounted);
            int affordable = FindMaxAffordableCount(prefix, remaining);
            if (affordable >= requested)
            {
                lock (Sync)
                {
                    _reinforcementsAllowed += requested;
                    _reinforcementBlockLogged = false;
                }
                return true;
            }

            int blocked = requested - affordable;
            number = affordable;
            bool limitedLogEvent;
            lock (Sync)
            {
                _reinforcementsAllowed += affordable;
                limitedLogEvent = !_reinforcementBlockLogged;
                if (limitedLogEvent)
                {
                    _reinforcementBlockLogged = true;
                    _reinforcementsBlocked += blocked;
                }
            }
            if (limitedLogEvent)
            {
                RuntimeState.Log("AGENT_SLOT_BUDGET_REINFORCEMENT_LIMITED active=" + activeSlots
                    + " budget=" + budget + " requested=" + requested
                    + " allowed=" + affordable + " blocked=" + blocked);
            }
            return true;
        }

        private static int CountActiveSlots()
        {
            try
            {
                Mission mission = Mission.Current;
                if (mission == null) return 0;
                int count = 0;
                foreach (Agent agent in mission.Agents)
                {
                    if (agent == null) continue;
                    if (agent.IsHuman || agent.IsMount) count++;
                }
                return count;
            }
            catch
            {
                return 0;
            }
        }

        private static FieldInfo FindField(Type type, string name)
        {
            while (type != null)
            {
                FieldInfo field = type.GetField(name,
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly);
                if (field != null) return field;
                type = type.BaseType;
            }
            return null;
        }

        private static MissionBattleSideSpawnContext[] GetSideContexts(MissionBattleSideSpawnContext context)
        {
            MissionBattleSideSpawnContext[] contexts = new MissionBattleSideSpawnContext[2];
            try
            {
                FieldInfo logicField = FindField(typeof(MissionBattleSideSpawnContext), "_spawnLogic");
                object logic = logicField != null ? logicField.GetValue(context) : null;
                if (logic != null)
                {
                    FieldInfo contextsField = FindField(logic.GetType(), "_battleSideSpawnContexts");
                    Array array = contextsField != null ? contextsField.GetValue(logic) as Array : null;
                    if (array != null)
                    {
                        for (int i = 0; i < contexts.Length && i < array.Length; i++)
                        {
                            contexts[i] = array.GetValue(i) as MissionBattleSideSpawnContext;
                        }
                    }
                }
            }
            catch
            {
                // Fall back to the current context only.
            }
            if (contexts[0] == null && contexts[1] == null)
            {
                int index = GetSideIndex(context);
                if (index < 0) index = 0;
                contexts[index] = context;
            }
            else if (!ReferenceEquals(contexts[0], context) && !ReferenceEquals(contexts[1], context))
            {
                int index = GetSideIndex(context);
                if (index < 0 || index > 1) index = 0;
                contexts[index] = context;
            }
            return contexts;
        }

        private static int GetSideIndex(MissionBattleSideSpawnContext context)
        {
            if (context == null) return -1;
            try
            {
                FieldInfo sideField = FindField(typeof(MissionBattleSideSpawnContext), "_side");
                object raw = sideField != null ? sideField.GetValue(context) : null;
                if (raw is BattleSideEnum)
                {
                    return (int)(BattleSideEnum)raw;
                }
            }
            catch
            {
                // Fall through to the owner lookup below.
            }
            return 0;
        }

        private static bool[] ReadMountedFlags(MissionBattleSideSpawnContext context, int wanted)
        {
            bool[] flags = new bool[wanted > 0 ? wanted : 0];
            if (context == null || wanted <= 0) return flags;
            try
            {
                // Troops only receive a horse slot when the context actually spawns
                // with horses. With horses disabled every troop costs 1 slot.
                if (!context.SpawnWithHorses) return flags;
                if (_reservedTroopsField == null)
                {
                    _reservedTroopsField = FindField(typeof(MissionBattleSideSpawnContext), "_reservedTroops");
                }
                IEnumerable reserved = _reservedTroopsField != null
                    ? _reservedTroopsField.GetValue(context) as IEnumerable
                    : null;
                if (reserved == null) return flags;
                int index = 0;
                foreach (object origin in reserved)
                {
                    if (index >= wanted) break;
                    flags[index] = IsMountedOrigin(origin);
                    index++;
                }
            }
            catch
            {
                // Fail soft to foot cost for unknown compositions.
            }
            return flags;
        }

        private static bool IsMountedOrigin(object origin)
        {
            IAgentOriginBase typed = origin as IAgentOriginBase;
            if (typed == null) return false;
            try
            {
                BasicCharacterObject troop = typed.Troop;
                return troop != null && troop.HasMount();
            }
            catch
            {
                // Unknown origin data counts as a foot troop.
                return false;
            }
        }
    }
}
