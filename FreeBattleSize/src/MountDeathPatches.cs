using System;
using System.Collections.Generic;
using System.Reflection;
using HarmonyLib;
using TaleWorlds.Core;
using TaleWorlds.MountAndBlade;

namespace FreeBattleSize
{
    /// <summary>
    /// Optional performance aid: when a human rider leaves the mission dead or
    /// unconscious, kill the horse that rider owned on the next mission tick.
    /// The original Mission removal callback only queues the mount. Mount.Die is
    /// called later by the existing observer, never inside the removal callback.
    /// This class does not patch the Yigu-guarded agent property update methods.
    /// </summary>
    internal static class MountDeathPatches
    {
        private sealed class PendingMount
        {
            internal Agent Mount;
            internal Agent Rider;
            internal Mission Mission;
            internal AgentState RiderState;
        }

        private static readonly object Sync = new object();
        private static readonly List<PendingMount> Pending = new List<PendingMount>();
        private static bool _flushing;
        private static int _killedCount;
        private static int _skippedCount;

        internal static int PendingCount
        {
            get { lock (Sync) { return Pending.Count; } }
        }

        internal static int KilledCount
        {
            get { lock (Sync) { return _killedCount; } }
        }

        internal static int SkippedCount
        {
            get { lock (Sync) { return _skippedCount; } }
        }

        internal static bool IsTerminalRiderState(AgentState state)
        {
            return state == AgentState.Killed || state == AgentState.Unconscious;
        }

        internal static bool ShouldQueueMount(bool enabled, bool riderIsHuman, bool stateIsTerminal, bool mountPresent)
        {
            return enabled && riderIsHuman && stateIsTerminal && mountPresent;
        }

        internal static bool ShouldKillQueuedMount(bool enabled, bool sameMission, bool mountIsActive, bool mountIsAlive, bool hasOtherRider)
        {
            return enabled && sameMission && mountIsActive && mountIsAlive && !hasOtherRider;
        }

        internal static bool TryInstall(Harmony harmony)
        {
            try
            {
                if (harmony == null) throw new ArgumentNullException("harmony");
                MethodInfo target = null;
                foreach (MethodInfo candidate in typeof(Mission).GetMethods(BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic))
                {
                    if (candidate.Name == "OnAgentRemoved" && candidate.GetParameters().Length == 4)
                    {
                        target = candidate;
                        break;
                    }
                }
                if (target == null) throw new MissingMethodException("Mission.OnAgentRemoved(Agent,Agent,AgentState,KillingBlow)");
                MethodInfo postfix = typeof(MountDeathPatches).GetMethod(
                    "OnAgentRemovedPostfix", BindingFlags.Static | BindingFlags.NonPublic);
                if (postfix == null) throw new MissingMethodException("MountDeathPatches.OnAgentRemovedPostfix");
                harmony.Patch(target, postfix: new HarmonyMethod(postfix));
                RuntimeState.MountDeathPatched = true;
                RuntimeState.Log("MOUNT_DEATH_PATCH_OK harmony=" + harmony.Id
                    + " target=Mission.OnAgentRemoved postfix=OnAgentRemovedPostfix enabled="
                    + (RuntimeState.Enabled && RuntimeState.KillMountOnRiderDeath));
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.MountDeathPatched = false;
                RuntimeState.LogException("MOUNT_DEATH_PATCH_FAILED", ex);
                return false;
            }
        }

        /// <summary>
        /// Harmony postfix on Mission.OnAgentRemoved. Only the affected agent and
        /// its removal state are consumed; the original callback continues untouched.
        /// </summary>
        private static void OnAgentRemovedPostfix(Agent affectedAgent, AgentState agentState)
        {
            try
            {
                if (affectedAgent == null) return;
                if (!RuntimeState.Enabled || !RuntimeState.KillMountOnRiderDeath) return;
                Agent mount = affectedAgent.MountAgent;
                if (!ShouldQueueMount(
                    RuntimeState.Enabled && RuntimeState.KillMountOnRiderDeath,
                    affectedAgent.IsHuman,
                    IsTerminalRiderState(agentState),
                    mount != null))
                {
                    return;
                }
                if (ReferenceEquals(mount, affectedAgent) || !mount.IsMount) return;
                if (!mount.IsActive() || mount.Health <= 0f) return;
                Mission mission = Mission.Current;
                if (mission == null || mission.MissionEnded) return;
                if (!ReferenceEquals(affectedAgent.Mission, mission) || !ReferenceEquals(mount.Mission, mission)) return;
                Agent currentRider = mount.RiderAgent;
                if (currentRider != null && !ReferenceEquals(currentRider, affectedAgent)) return;
                lock (Sync)
                {
                    for (int i = 0; i < Pending.Count; i++)
                    {
                        if (ReferenceEquals(Pending[i].Mount, mount) && ReferenceEquals(Pending[i].Mission, mission)) return;
                    }
                    PendingMount item = new PendingMount();
                    item.Mount = mount;
                    item.Rider = affectedAgent;
                    item.Mission = mission;
                    item.RiderState = agentState;
                    Pending.Add(item);
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("MOUNT_DEATH_QUEUE_ERROR", ex);
            }
        }

        /// <summary>
        /// Called from BattleSizeObserver.OnMissionTick before its once-per-second
        /// heartbeat limit. One mission tick is the maximum intentional delay.
        /// </summary>
        internal static void FlushPending()
        {
            lock (Sync)
            {
                if (_flushing) return;
                _flushing = true;
            }
            try
            {
                while (true)
                {
                    PendingMount item = null;
                    lock (Sync)
                    {
                        if (Pending.Count == 0) break;
                        item = Pending[0];
                        Pending.RemoveAt(0);
                    }
                    Process(item);
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("MOUNT_DEATH_FLUSH_ERROR", ex);
            }
            finally
            {
                lock (Sync) { _flushing = false; }
            }
        }

        internal static void Reset()
        {
            lock (Sync)
            {
                Pending.Clear();
                _killedCount = 0;
                _skippedCount = 0;
            }
        }

        private static void Process(PendingMount item)
        {
            if (item == null || item.Mount == null) return;
            if (!RuntimeState.Enabled || !RuntimeState.KillMountOnRiderDeath)
            {
                Skip("disabled");
                return;
            }
            try
            {
                Mission mission = Mission.Current;
                Agent mount = item.Mount;
                bool sameMission = mission != null && !mission.MissionEnded
                    && ReferenceEquals(item.Mission, mission)
                    && ReferenceEquals(mount.Mission, mission);
                bool active = sameMission && mount.IsActive();
                bool alive = sameMission && mount.Health > 0f;
                Agent currentRider = sameMission ? mount.RiderAgent : null;
                bool hasOtherRider = currentRider != null && !ReferenceEquals(currentRider, item.Rider);
                if (!ShouldKillQueuedMount(
                    RuntimeState.Enabled && RuntimeState.KillMountOnRiderDeath,
                    sameMission, active, alive, hasOtherRider))
                {
                    Skip("recheck-failed");
                    return;
                }
                int riderIndex = item.Rider != null ? item.Rider.Index : -1;
                mount.Die(new Blow(-1), Agent.KillInfo.Invalid);
                lock (Sync) { _killedCount++; }
                RuntimeState.Log("MOUNT_KILLED reason=rider-removed rider_index=" + riderIndex
                    + " mount_index=" + mount.Index + " rider_state=" + item.RiderState);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("MOUNT_DEATH_KILL_ERROR", ex);
            }
        }

        private static void Skip(string reason)
        {
            int skipped;
            lock (Sync)
            {
                _skippedCount++;
                skipped = _skippedCount;
            }
            if (skipped <= 20)
            {
                RuntimeState.Log("MOUNT_DEATH_SKIPPED reason=" + reason + " skipped=" + skipped);
            }
        }
    }
}
