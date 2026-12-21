using System;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Text;
using HarmonyLib;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.MountAndBlade;

namespace FreeBattleSize
{
    /// <summary>
    /// Shared, main-thread state for the experimental managed-layer build.
    /// No file in the game installation or in a save is modified by this state.
    /// </summary>
    internal static class RuntimeState
    {
        internal const string HarmonyId = "freebattlesize.experimental.v0";
        internal const int MinTarget = 200;
        // 1.4.8.119303 crashed in native code while deploying a 1500-soldier custom
        // battle at 2000 live agents (1000 soldiers + 1000 mounts). Never override the
        // vanilla 1000-soldier ceiling from the managed layer.
        internal const int MaxTarget = 1000;
        internal const int ObservedNativeAgentPool = 2040;
        internal static bool Enabled;
        internal static bool Patched;
        internal static int Target;
        internal static string ModuleRoot = "";
        internal static string LogPath = "";
        private static readonly object LogLock = new object();

        internal static void LoadConfig()
        {
            Enabled = true;
            Target = 1000;
            ModuleRoot = Path.GetFullPath(Path.Combine(
                Path.GetDirectoryName(typeof(RuntimeState).Assembly.Location), "..", ".."));
            LogPath = Path.Combine(ModuleRoot, "logs", "runtime.log");
            string configPath = Path.Combine(ModuleRoot, "config.txt");
            if (!File.Exists(configPath))
            {
                Log("CONFIG_MISSING path=" + configPath + "; using defaults enabled=True target=1000");
                return;
            }
            foreach (string raw in File.ReadAllLines(configPath, Encoding.UTF8))
            {
                string line = raw.Trim();
                if (line.Length == 0 || line.StartsWith("#")) continue;
                int eq = line.IndexOf('=');
                if (eq <= 0) continue;
                string key = line.Substring(0, eq).Trim().ToLowerInvariant();
                string value = line.Substring(eq + 1).Trim();
                if (key == "enabled")
                {
                    bool parsedEnabled;
                    if (bool.TryParse(value, out parsedEnabled)) Enabled = parsedEnabled;
                }
                else if (key == "target_battle_size")
                {
                    int parsedTarget;
                    if (int.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out parsedTarget))
                    {
                        if (parsedTarget < MinTarget || parsedTarget > MaxTarget)
                        {
                            Log("CONFIG_RANGE_CLAMP requested=" + parsedTarget.ToString(CultureInfo.InvariantCulture)
                                + " min=" + MinTarget + " max=" + MaxTarget);
                        }
                        Target = Math.Max(MinTarget, Math.Min(MaxTarget, parsedTarget));
                    }
                }
            }
        }

        internal static void Log(string message)
        {
            try
            {
                string line = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture)
                    + " " + message + Environment.NewLine;
                lock (LogLock)
                {
                    string dir = Path.GetDirectoryName(LogPath);
                    if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
                    File.AppendAllText(LogPath, line, new UTF8Encoding(false));
                }
            }
            catch
            {
                // Diagnostics must never take the game down.
            }
        }

        internal static void LogException(string tag, Exception ex)
        {
            Log(tag + " exception=" + ex.GetType().FullName + " message=" + ex.Message);
        }
    }

    internal static class ManagedPatches
    {
        // Field battles obtain their requested soldier count here. Returning the configured
        // value changes only process memory; BannerlordConfig on disk is never written.
        internal static bool GetRealBattleSizePrefix(ref int __result)
        {
            if (!RuntimeState.Enabled || !RuntimeState.Patched) return true;
            __result = RuntimeState.Target;
            return false;
        }

    }

    public class FreeBattleSizeSubModule : MBSubModuleBase
    {
        private Harmony _harmony;

        protected override void OnSubModuleLoad()
        {
            base.OnSubModuleLoad();
            try
            {
                RuntimeState.LoadConfig();
                RuntimeState.Log("SUBMODULE_LOAD version=free-battle-size/0.1.1-managed-only pid="
                    + System.Diagnostics.Process.GetCurrentProcess().Id
                    + " enabled=" + RuntimeState.Enabled
                    + " target=" + RuntimeState.Target
                    + " mode=managed-only");
                if (!RuntimeState.Enabled)
                {
                    RuntimeState.Log("PATCH_SKIPPED reason=config-disabled");
                    return;
                }
                _harmony = new Harmony(RuntimeState.HarmonyId);
                MethodInfo getter = AccessTools.Method(typeof(BannerlordConfig), "GetRealBattleSize");
                if (getter == null)
                {
                    throw new MissingMethodException("A required Bannerlord 1.4.8 managed getter was not found.");
                }
                HarmonyMethod prefix = new HarmonyMethod(typeof(ManagedPatches).GetMethod(
                    "GetRealBattleSizePrefix", BindingFlags.Static | BindingFlags.NonPublic));
                _harmony.Patch(getter, prefix: prefix);
                RuntimeState.Patched = true;
                RuntimeState.Log("PATCH_OK harmony=" + RuntimeState.HarmonyId
                    + " BannerlordConfig.GetRealBattleSize=>" + RuntimeState.Target
                    + " native_getter=unchanged"
                    + " native_troops_getter=unchanged"
                    + " max_target=" + RuntimeState.MaxTarget);
                RuntimeState.Log("CAPACITY_NOTE native_pool_reported=" + RuntimeState.ObservedNativeAgentPool
                    + " observed_crash_agents=2000"
                    + " target_soldiers=" + RuntimeState.Target
                    + " max_target=" + RuntimeState.MaxTarget
                    + " mount_agents_are_additive=true; managed layer refuses requests above the vanilla 1000-soldier ceiling");
            }
            catch (Exception ex)
            {
                RuntimeState.Enabled = false;
                RuntimeState.Patched = false;
                RuntimeState.LogException("PATCH_FAILED_DISABLED", ex);
            }
        }

        protected override void OnSubModuleUnloaded()
        {
            RuntimeState.Log("SUBMODULE_UNLOADED patched=" + RuntimeState.Patched);
            try
            {
                if (_harmony != null) _harmony.UnpatchAll(RuntimeState.HarmonyId);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("UNPATCH_ERROR", ex);
            }
            RuntimeState.Patched = false;
            base.OnSubModuleUnloaded();
        }

        protected override void OnBeforeInitialModuleScreenSetAsRoot()
        {
            RuntimeState.Log("GAME_READY enabled=" + RuntimeState.Enabled + " patched=" + RuntimeState.Patched
                + " target=" + RuntimeState.Target);
        }

        public override void OnMissionBehaviorInitialize(Mission mission)
        {
            base.OnMissionBehaviorInitialize(mission);
            if (RuntimeState.Enabled && RuntimeState.Patched && mission != null)
            {
                try
                {
                    mission.AddMissionBehavior(new BattleSizeObserver());
                }
                catch (Exception ex)
                {
                    RuntimeState.LogException("OBSERVER_ADD_ERROR", ex);
                }
            }
        }
    }

    /// <summary>Read-only diagnostics so the player can report how many agents were spawned.</summary>
    internal sealed class BattleSizeObserver : MissionBehavior
    {
        private int _ticks;
        private double _elapsed;
        private int _maxAgents;
        private int _maxHumans;
        private int _maxMounts;
        private int _createdHumans;
        private int _createdMounts;
        private DateTime _lastHeartbeatUtc = DateTime.MinValue;
        private bool _finished;

        public override MissionBehaviorType BehaviorType
        {
            get { return MissionBehaviorType.Other; }
        }

        public override void OnBehaviorInitialize()
        {
            RuntimeState.Log("MISSION_INIT target=" + RuntimeState.Target + " patched=" + RuntimeState.Patched
                + " native_pool_observed=" + RuntimeState.ObservedNativeAgentPool);
        }

        public override void EarlyStart()
        {
            RuntimeState.Log("MISSION_EARLY_START target=" + RuntimeState.Target);
        }

        public override void AfterStart()
        {
            RuntimeState.Log("MISSION_AFTER_START target=" + RuntimeState.Target);
        }

        public override void OnAgentCreated(Agent agent)
        {
            try
            {
                if (agent == null) return;
                if (agent.IsHuman) _createdHumans++;
                else if (agent.IsMount) _createdMounts++;
                int events = _createdHumans + _createdMounts;
                if (events == 1 || events % 100 == 0)
                {
                    RuntimeState.Log("AGENT_CREATED events=" + events + " humans=" + _createdHumans
                        + " mounts=" + _createdMounts + " index=" + agent.Index);
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("AGENT_CREATED_ERROR", ex);
            }
        }

        public override void OnMissionTick(float dt)
        {
            _ticks++;
            _elapsed += dt;
            DateTime now = DateTime.UtcNow;
            if (_lastHeartbeatUtc != DateTime.MinValue
                && (now - _lastHeartbeatUtc).TotalMilliseconds < 1000.0)
            {
                return;
            }
            _lastHeartbeatUtc = now;
            try
            {
                string snapshot;
                string error;
                if (TrySnapshot(out snapshot, out error))
                {
                    RuntimeState.Log("MISSION_TICK ticks=" + _ticks + " elapsed="
                        + _elapsed.ToString("F3", CultureInfo.InvariantCulture) + " " + snapshot);
                }
                else
                {
                    RuntimeState.Log("MISSION_TICK_ERROR error=" + error);
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("MISSION_TICK_ERROR", ex);
            }
        }

        public override void OnEndMissionInternal()
        {
            Finish("end-internal");
        }

        public override void OnRemoveBehavior()
        {
            Finish("remove-behavior");
        }

        private void Finish(string reason)
        {
            if (_finished) return;
            _finished = true;
            string snapshot;
            string error;
            string state = TrySnapshot(out snapshot, out error) ? snapshot : "ERROR=" + error;
            RuntimeState.Log("MISSION_FINISH reason=" + reason + " ticks=" + _ticks + " elapsed="
                + _elapsed.ToString("F3", CultureInfo.InvariantCulture)
                + " created_humans=" + _createdHumans + " created_mounts=" + _createdMounts
                + " " + state + " patch_kept_for_next_battle=true");
        }

        private bool TrySnapshot(out string snapshot, out string error)
        {
            snapshot = "";
            error = "";
            try
            {
                Mission mission = Mission;
                if (mission == null)
                {
                    error = "mission-null";
                    return false;
                }
                int total = 0;
                int humans = 0;
                int mounts = 0;
                int others = 0;
                int activeHumans = 0;
                foreach (Agent agent in mission.Agents)
                {
                    total++;
                    if (agent.IsHuman)
                    {
                        humans++;
                        if (agent.IsActive()) activeHumans++;
                    }
                    else if (agent.IsMount)
                    {
                        mounts++;
                    }
                    else
                    {
                        others++;
                    }
                }
                if (total > _maxAgents) _maxAgents = total;
                if (humans > _maxHumans) _maxHumans = humans;
                if (mounts > _maxMounts) _maxMounts = mounts;
                snapshot = "agents=" + total + " max_agents=" + _maxAgents
                    + " humans=" + humans + " max_humans=" + _maxHumans
                    + " mounts=" + mounts + " max_mounts=" + _maxMounts
                    + " others=" + others + " active_humans=" + activeHumans
                    + " vanilla_agent_limit=" + DefaultBattleMissionAgentSpawnLogic.MaxNumberOfAgentsForMission
                    + " managed_troop_ceiling=" + DefaultBattleMissionAgentSpawnLogic.MaxNumberOfTroopsForMission
                    + " configured_target=" + RuntimeState.Target
                    + " mission_mode=" + mission.Mode.ToString()
                    + " is_field_battle=" + mission.IsFieldBattle
                    + " is_naval_battle=" + mission.IsNavalBattle
                    + " mission_ended=" + mission.MissionEnded;
                if (total > RuntimeState.ObservedNativeAgentPool)
                {
                    RuntimeState.Log("CAPACITY_WARNING agents=" + total + " exceeds_observed_native_pool="
                        + RuntimeState.ObservedNativeAgentPool + "; snapshot=" + snapshot);
                }
                return true;
            }
            catch (Exception ex)
            {
                error = ex.GetType().Name + ":" + ex.Message;
                return false;
            }
        }
    }
}
