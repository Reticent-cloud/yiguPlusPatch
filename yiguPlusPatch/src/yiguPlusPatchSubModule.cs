using System;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using HarmonyLib;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.MountAndBlade;

namespace yiguPlusPatch
{
    /// <summary>
    /// Shared, main-thread state for the experimental managed-layer build.
    /// No file in the game installation or in a save is modified by this state.
    /// </summary>
    internal static class RuntimeState
    {
        internal const string HarmonyId = "yigupluspatch.experimental.v0";
        internal const string Version = "yigupluspatch/0.3.3-rts-near-self-move";
        internal const int MinTarget = 200;
        // The native core raises the Mission object's total-agent capacity to 8160.
        // 4000 soldiers leave room for mounts while staying below that ceiling.
        internal const int MaxTarget = 4000;
        internal const int ObservedNativeAgentPool = 2040;
        internal const int NativeAgentCapacity = 8160;
        internal const int AgentSlotBudgetMin = 400;
        internal const int AgentSlotBudgetMax = 8160;
        internal static bool Enabled;
        internal static bool Patched;
        internal static bool NativeInstalled;
        internal static int NativePatchCount;
        internal static int Target = 1500;
        // Siege battles, wall defence and sally-out battles read this separate target.
        internal static int SiegeTarget = 1000;
        // Player-only skill cap lift: learning limit raised to the engine skill table size.
        internal const int SkillCapLimit = 1024;
        internal static bool SkillCapEnabled = true;
        internal static bool SkillCapPatched;
        // Player-only riding maneuver cap: the Riding-dependent part of the main
        // rider's MountManeuver is evaluated at this effective Riding value.
        internal const int RidingCapMin = 100;
        internal const int RidingCapMax = 1024;
        internal static int RidingCap = 330;
        internal static bool RidingCapEnabled = true;
        internal static bool RidingCapPatched;
        // Optional performance aid: kill a rider's mount after the rider is
        // removed dead or unconscious. Off restores the vanilla/Yigu behaviour.
        internal static bool KillMountOnRiderDeath = true;
        internal static bool MountDeathPatched;
        // Agent slot budget: mounted troops spawned with horses cost 2 slots,
        // foot troops (and mounted troops without horses) cost 1 slot.
        internal static bool AgentSlotBudgetEnabled = true;
        internal static int MaxAgentSlots = 4800;
        internal static bool AgentSlotBudgetPatched;
        // 飞鸽传书: a remote-talk button on encyclopedia hero pages that opens a
        // map conversation with that hero. UIExtenderEx registration is fail-soft.
        internal static bool EncyclopediaRemoteTalkEnabled = true;
        // 一键召回: a recall-all button on the clan members page that recalls every
        // currently recallable family member and companion to the main party.
        internal static bool ClanRecallAllEnabled = true;
        // 禁止家族部队加入其他领主的军团: block AI army calls for player-clan parties.
        internal static bool ClanArmyJoinBlockEnabled = true;
        internal static bool ClanArmyJoinBlockPatched;
        // RTS 自由视角与指挥: F10 toggles the top-down free camera via vanilla
        // MissionScreen.CustomCamera. RtsOrderUiPatch adds a narrow fail-open scope
        // patch so the vanilla order interface can open while the AI controls the
        // main character; RtsFormationMarkerPatch keeps the vanilla overhead formation
        // markers visible without holding Alt while the RTS view is active.
        internal static bool RtsCameraEnabled = true;
        internal static bool RtsOrderUiPatched;
        internal static bool RtsMarkerUiPatched;
        internal static string ModuleRoot = "";
        internal static string LogPath = "";
        private static readonly object LogLock = new object();
        private static readonly object ConfigLock = new object();

        internal static void LoadConfig()
        {
            Enabled = true;
            Target = 1500;
            SiegeTarget = 1000;
            Patched = false;
            NativeInstalled = false;
            NativePatchCount = 0;
            SkillCapEnabled = true;
            SkillCapPatched = false;
            RidingCap = 330;
            RidingCapEnabled = true;
            RidingCapPatched = false;
            KillMountOnRiderDeath = true;
            MountDeathPatched = false;
            AgentSlotBudgetEnabled = true;
            MaxAgentSlots = 4800;
            AgentSlotBudgetPatched = false;
            EncyclopediaRemoteTalkEnabled = true;
            ClanRecallAllEnabled = true;
            ClanArmyJoinBlockEnabled = true;
            ClanArmyJoinBlockPatched = false;
            RtsCameraEnabled = true;
            RtsOrderUiPatched = false;
            RtsMarkerUiPatched = false;
            ModuleRoot = Path.GetFullPath(Path.Combine(
                Path.GetDirectoryName(typeof(RuntimeState).Assembly.Location), "..", ".."));
            LogPath = Path.Combine(ModuleRoot, "logs", "runtime.log");
            string configPath = Path.Combine(ModuleRoot, "config.txt");
            if (!File.Exists(configPath))
            {
                Log("CONFIG_MISSING path=" + configPath + "; using defaults enabled=True target=1500 siege_target=1000 skill_cap=True riding_cap_enabled=True riding_cap=330 kill_mount_on_rider_death=True agent_slot_budget_enabled=True max_agent_slots=4800 encyclopedia_remote_talk_enabled=True clan_recall_all_enabled=True clan_army_join_block_enabled=True rts_camera_enabled=True");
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
                            Log("CONFIG_RANGE_CLAMP key=target_battle_size requested=" + parsedTarget.ToString(CultureInfo.InvariantCulture)
                                + " min=" + MinTarget + " max=" + MaxTarget);
                        }
                        Target = Math.Max(MinTarget, Math.Min(MaxTarget, parsedTarget));
                    }
                }
                else if (key == "siege_battle_size")
                {
                    int parsedSiegeTarget;
                    if (int.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out parsedSiegeTarget))
                    {
                        if (parsedSiegeTarget < MinTarget || parsedSiegeTarget > MaxTarget)
                        {
                            Log("CONFIG_RANGE_CLAMP key=siege_battle_size requested=" + parsedSiegeTarget.ToString(CultureInfo.InvariantCulture)
                                + " min=" + MinTarget + " max=" + MaxTarget);
                        }
                        SiegeTarget = Math.Max(MinTarget, Math.Min(MaxTarget, parsedSiegeTarget));
                    }
                }
                else if (key == "player_skill_cap_enabled")
                {
                    bool parsedSkillCap;
                    if (bool.TryParse(value, out parsedSkillCap)) SkillCapEnabled = parsedSkillCap;
                }
                else if (key == "player_riding_cap")
                {
                    int parsedRidingCap;
                    if (int.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out parsedRidingCap))
                    {
                        if (parsedRidingCap < RidingCapMin || parsedRidingCap > RidingCapMax)
                        {
                            Log("CONFIG_RANGE_CLAMP key=player_riding_cap requested=" + parsedRidingCap.ToString(CultureInfo.InvariantCulture)
                                + " min=" + RidingCapMin + " max=" + RidingCapMax);
                        }
                        RidingCap = Math.Max(RidingCapMin, Math.Min(RidingCapMax, parsedRidingCap));
                    }
                }
                else if (key == "player_riding_cap_enabled")
                {
                    bool parsedRidingCapEnabled;
                    if (bool.TryParse(value, out parsedRidingCapEnabled)) RidingCapEnabled = parsedRidingCapEnabled;
                }
                else if (key == "kill_mount_on_rider_death")
                {
                    bool parsedKillMount;
                    if (bool.TryParse(value, out parsedKillMount)) KillMountOnRiderDeath = parsedKillMount;
                }
                else if (key == "agent_slot_budget_enabled")
                {
                    bool parsedBudgetEnabled;
                    if (bool.TryParse(value, out parsedBudgetEnabled)) AgentSlotBudgetEnabled = parsedBudgetEnabled;
                }
                else if (key == "max_agent_slots")
                {
                    int parsedMaxAgentSlots;
                    if (int.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out parsedMaxAgentSlots))
                    {
                        if (parsedMaxAgentSlots < AgentSlotBudgetMin || parsedMaxAgentSlots > AgentSlotBudgetMax)
                        {
                            Log("CONFIG_RANGE_CLAMP key=max_agent_slots requested=" + parsedMaxAgentSlots.ToString(CultureInfo.InvariantCulture)
                                + " min=" + AgentSlotBudgetMin + " max=" + AgentSlotBudgetMax);
                        }
                        MaxAgentSlots = Math.Max(AgentSlotBudgetMin, Math.Min(AgentSlotBudgetMax, parsedMaxAgentSlots));
                    }
                }
                else if (key == "encyclopedia_remote_talk_enabled")
                {
                    bool parsedRemoteTalk;
                    if (bool.TryParse(value, out parsedRemoteTalk)) EncyclopediaRemoteTalkEnabled = parsedRemoteTalk;
                }
                else if (key == "clan_recall_all_enabled")
                {
                    bool parsedRecallAll;
                    if (bool.TryParse(value, out parsedRecallAll)) ClanRecallAllEnabled = parsedRecallAll;
                }
                else if (key == "clan_army_join_block_enabled")
                {
                    bool parsedArmyBlock;
                    if (bool.TryParse(value, out parsedArmyBlock)) ClanArmyJoinBlockEnabled = parsedArmyBlock;
                }
                else if (key == "rts_camera_enabled")
                {
                    bool parsedRtsCamera;
                    if (bool.TryParse(value, out parsedRtsCamera)) RtsCameraEnabled = parsedRtsCamera;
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

        private static string DefaultConfigText()
        {
            return "# yiguPlusPatch 0.3.3 native-core with in-game MCM options.\r\n"
                + "# enabled=false skips the native instruction patch and the managed override.\r\n"
                + "enabled=true\r\n"
                + "# Requested soldiers for the player's side in a field battle.\r\n"
                + "# Range: 200..4000. 1500 and 2000 are field-tested; higher values are experimental.\r\n"
                + "target_battle_size=1500\r\n"
                + "# Requested soldiers for the player's side in siege battles, defensive missions, and sally-out sorties.\r\n"
                + "# Range: 200..4000. Default: 1000. 2000 is supported but not yet field-tested.\r\n"
                + "siege_battle_size=1000\r\n"
                + "# Raise the main hero's learning limit to the engine skill table size (1024).\r\n"
                + "# Only the player's main hero is affected; companions and AI heroes keep vanilla limits.\r\n"
                + "player_skill_cap_enabled=true\r\n"
                + "# Cap only the main hero's Riding skill at this level: every Riding effect (mount\r\n"
                + "# maneuver/turning, speed, penalties) is computed at the cap. Range: 100..1024, default 330.\r\n"
                + "player_riding_cap=330\r\n"
                + "player_riding_cap_enabled=true\r\n"
                + "# When true, a mount is killed on the next mission tick after its rider dies or is knocked unconscious.\r\n"
                + "# Applies to all human riders including the player. Dismounting and routing are not affected; false keeps vanilla/Yigu behaviour.\r\n"
                + "kill_mount_on_rider_death=true\r\n"
                + "# Agent slot budget: a mounted troop spawned with a horse costs 2 slots, any other troop costs 1 slot.\r\n"
                + "# Range: 400..8160. Default: 4800; 3200 is a conservative safe preset. Applied to the next battle.\r\n"
                + "max_agent_slots=4800\r\n"
                + "# When true, initial troops are scaled proportionally and reinforcements are limited to the slot budget.\r\n"
                + "agent_slot_budget_enabled=true\r\n"
                + "# Flying-pigeon letter: show a remote-talk button on encyclopedia hero pages that opens a\r\n"
                + "# conversation with that hero from the campaign map. Only living, non-prisoner heroes other\r\n"
                + "# than the player can receive it. The button hides when disabled; no restart needed.\r\n"
                + "encyclopedia_remote_talk_enabled=true\r\n"
                + "# Recall-all: show a recall button on the clan members page that recalls every currently\r\n"
                + "# recallable family member and companion to the main party in one confirmation (the vanilla\r\n"
                + "# per-hero recall rules apply per hero). Hidden when disabled; no restart needed.\r\n"
                + "clan_recall_all_enabled=true\r\n"
                + "# Keep your clan's parties (family members and companion-led parties) out of armies led by\r\n"
                + "# other clans. Your own party and your own clan's armies are unaffected. No restart needed.\r\n"
                + "clan_army_join_block_enabled=true\r\n"
                + "# RTS free camera + command/takeover/time control: press F10 in a battle to toggle.\r\n"
                + "# Camera: WASD pan, RMB drag or Q/E rotate, wheel/Space/Z altitude, Shift faster; kept inside mission boundaries with a 12500m far clip.\r\n"
                + "# Overhead formation icons stay visible in RTS view without holding Alt; LMB click ground = move keeping width; LMB drag on ground resizes formation footprint/standing line.\r\n"
                + "# Command: Backspace or F1-F9 opens the vanilla order interface (mouse enabled, persistent troop cards);\r\n"
                + "# 1-8/LMB select formation (LMB click ground = move keeping width; LMB drag adjusts position/width), 0 all, Delete clear; RMB ground = move (target box shows only while moving, hides on arrival);\r\n"
                + "# RMB enemy or enemy formation icon = locked charge with red target box/link and HUD confirmation\r\n"
                + "# (also works with the order interface open; only charges that formation until destroyed); G take control.\r\n"
                + "# Time: T pause, [ slow motion, ] fast forward, = normal. Your character is AI-controlled;\r\n"
                + "# if they fall, a same-formation ally is taken over automatically while in RTS view.\r\n"
                + "# Camera: vanilla MissionScreen.CustomCamera. Order UI + always-on markers: fail-open Harmony patches (no YiGu-protected target).\r\n"
                + "# No restart needed.\r\n"
                + "rts_camera_enabled=true\r\n";
        }

        // Keep the player's existing comments/formatting and replace only the requested
        // key's value. Every key shares the same line format: key=value.
        private static string UpdateConfigText(string text, string key, string value)
        {
            Regex optionLine = new Regex(
                @"^([ \t]*" + Regex.Escape(key) + @"[ \t]*=[ \t]*)[^\r\n]*",
                RegexOptions.Multiline | RegexOptions.CultureInvariant | RegexOptions.IgnoreCase);
            if (optionLine.IsMatch(text))
            {
                return optionLine.Replace(text, delegate (Match match) { return match.Groups[1].Value + value; });
            }
            string newline = text.IndexOf("\r\n", StringComparison.Ordinal) >= 0 ? "\r\n" : "\n";
            if (text.Length > 0 && !text.EndsWith("\n", StringComparison.Ordinal) && !text.EndsWith("\r", StringComparison.Ordinal))
            {
                text += newline;
            }
            return text + key + "=" + value + newline;
        }

        private static void WriteConfigAtomic(string path, string key, string value)
        {
            string directory = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(directory) && !Directory.Exists(directory))
            {
                Directory.CreateDirectory(directory);
            }
            string original = File.Exists(path) ? File.ReadAllText(path, Encoding.UTF8) : DefaultConfigText();
            string updated = UpdateConfigText(original, key, value);
            string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            string backup = path + ".ui-backup";
            bool existed = File.Exists(path);
            File.WriteAllText(temp, updated, new UTF8Encoding(false));
            try
            {
                if (existed)
                {
                    File.Replace(temp, path, backup, true);
                }
                else
                {
                    File.Move(temp, path);
                }
                string readback = File.ReadAllText(path, Encoding.UTF8);
                if (!string.Equals(readback, updated, StringComparison.Ordinal))
                {
                    // Put the previous file back before reporting the failure so the
                    // live target and the on-disk config never diverge.
                    if (existed && File.Exists(backup))
                    {
                        File.Replace(backup, path, null, true);
                    }
                    else if (!existed && File.Exists(path))
                    {
                        File.Delete(path);
                    }
                    throw new IOException("Config readback differed after atomic replace.");
                }
            }
            finally
            {
                try { if (File.Exists(temp)) File.Delete(temp); } catch { }
                try { if (File.Exists(backup)) File.Delete(backup); } catch { }
            }
        }

        // Called by the MCM settings property setter. Persist first, then publish the
        // new target to the existing getter prefix. A failed write leaves Target unchanged.
        internal static bool TryApplyUiTarget(int requested, out int applied)
        {
            lock (ConfigLock)
            {
                int oldTarget = Target;
                int normalized = Math.Max(MinTarget, Math.Min(MaxTarget, requested));
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldTarget;
                    Log("CONFIG_UI_SET_REJECTED old=" + oldTarget + " requested=" + requested + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "target_battle_size", normalized.ToString(CultureInfo.InvariantCulture));
                    Target = normalized;
                    applied = normalized;
                    Log("CONFIG_UI_SET old=" + oldTarget + " requested=" + requested + " applied=" + normalized
                        + " persisted=true path=" + path + " next_battle=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldTarget;
                    Log("CONFIG_UI_SET_FAILED old=" + oldTarget + " requested=" + requested
                        + " applied=" + oldTarget + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM siege-size property setter. Same persist-then-publish
        // contract as TryApplyUiTarget, with its own key and its own live field.
        internal static bool TryApplyUiSiegeTarget(int requested, out int applied)
        {
            lock (ConfigLock)
            {
                int oldTarget = SiegeTarget;
                int normalized = Math.Max(MinTarget, Math.Min(MaxTarget, requested));
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldTarget;
                    Log("SIEGE_CONFIG_UI_SET_REJECTED old=" + oldTarget + " requested=" + requested + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "siege_battle_size", normalized.ToString(CultureInfo.InvariantCulture));
                    SiegeTarget = normalized;
                    applied = normalized;
                    Log("SIEGE_CONFIG_UI_SET old=" + oldTarget + " requested=" + requested + " applied=" + normalized
                        + " persisted=true path=" + path + " next_battle=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldTarget;
                    Log("SIEGE_CONFIG_UI_SET_FAILED old=" + oldTarget + " requested=" + requested
                        + " applied=" + oldTarget + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM skill-cap toggle setter. Same persist-then-publish contract
        // as TryApplyUiTarget, so a failed write never changes the effective setting.
        internal static bool TryApplyUiSkillCap(bool requested, out bool applied)
        {
            lock (ConfigLock)
            {
                bool oldValue = SkillCapEnabled;
                string requestedText = requested ? "true" : "false";
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldValue;
                    Log("SKILL_CAP_UI_SET_REJECTED old=" + (oldValue ? "true" : "false") + " requested=" + requestedText
                        + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "player_skill_cap_enabled", requestedText);
                    SkillCapEnabled = requested;
                    applied = requested;
                    Log("SKILL_CAP_UI_SET old=" + (oldValue ? "true" : "false") + " requested=" + requestedText
                        + " applied=" + requestedText + " persisted=true path=" + path + " next_skill_gain=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldValue;
                    Log("SKILL_CAP_UI_SET_FAILED old=" + (oldValue ? "true" : "false") + " requested=" + requestedText
                        + " applied=" + (oldValue ? "true" : "false") + " persisted=false error="
                        + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM riding-cap slider setter. Persist first, then publish the
        // new cap. A failed write leaves RidingCap unchanged.
        internal static bool TryApplyUiRidingCap(int requested, out int applied)
        {
            lock (ConfigLock)
            {
                int oldCap = RidingCap;
                int normalized = Math.Max(RidingCapMin, Math.Min(RidingCapMax, requested));
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldCap;
                    Log("RIDING_CAP_UI_SET_REJECTED old=" + oldCap + " requested=" + requested + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "player_riding_cap", normalized.ToString(CultureInfo.InvariantCulture));
                    RidingCap = normalized;
                    applied = normalized;
                    Log("RIDING_CAP_UI_SET old=" + oldCap + " requested=" + requested + " applied=" + normalized
                        + " persisted=true path=" + path + " next_battle=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldCap;
                    Log("RIDING_CAP_UI_SET_FAILED old=" + oldCap + " requested=" + requested
                        + " applied=" + oldCap + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM riding-cap toggle setter. Same persist-then-publish contract.
        internal static bool TryApplyUiRidingCapEnabled(bool requested, out bool applied)
        {
            lock (ConfigLock)
            {
                bool oldValue = RidingCapEnabled;
                string requestedText = requested ? "true" : "false";
                string oldText = oldValue ? "true" : "false";
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldValue;
                    Log("RIDING_CAP_ENABLED_UI_SET_REJECTED old=" + oldText + " requested=" + requestedText
                        + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "player_riding_cap_enabled", requestedText);
                    RidingCapEnabled = requested;
                    applied = requested;
                    Log("RIDING_CAP_ENABLED_UI_SET old=" + oldText + " requested=" + requestedText
                        + " applied=" + requestedText + " persisted=true path=" + path + " next_battle=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldValue;
                    Log("RIDING_CAP_ENABLED_UI_SET_FAILED old=" + oldText + " requested=" + requestedText
                        + " applied=" + oldText + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM mount-death toggle setter. Same persist-then-publish contract.
        internal static bool TryApplyUiKillMountOnRiderDeath(bool requested, out bool applied)
        {
            lock (ConfigLock)
            {
                bool oldValue = KillMountOnRiderDeath;
                string requestedText = requested ? "true" : "false";
                string oldText = oldValue ? "true" : "false";
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldValue;
                    Log("MOUNT_DEATH_UI_SET_REJECTED old=" + oldText + " requested=" + requestedText
                        + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "kill_mount_on_rider_death", requestedText);
                    KillMountOnRiderDeath = requested;
                    applied = requested;
                    Log("MOUNT_DEATH_UI_SET old=" + oldText + " requested=" + requestedText
                        + " applied=" + requestedText + " persisted=true path=" + path + " next_battle=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldValue;
                    Log("MOUNT_DEATH_UI_SET_FAILED old=" + oldText + " requested=" + requestedText
                        + " applied=" + oldText + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM agent-slot budget toggle setter. Same persist-then-publish contract.
        internal static bool TryApplyUiAgentSlotBudgetEnabled(bool requested, out bool applied)
        {
            lock (ConfigLock)
            {
                bool oldValue = AgentSlotBudgetEnabled;
                string requestedText = requested ? "true" : "false";
                string oldText = oldValue ? "true" : "false";
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldValue;
                    Log("AGENT_SLOT_BUDGET_UI_SET_REJECTED old=" + oldText + " requested=" + requestedText
                        + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "agent_slot_budget_enabled", requestedText);
                    AgentSlotBudgetEnabled = requested;
                    applied = requested;
                    Log("AGENT_SLOT_BUDGET_UI_SET old=" + oldText + " requested=" + requestedText
                        + " applied=" + requestedText + " persisted=true path=" + path + " next_battle=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldValue;
                    Log("AGENT_SLOT_BUDGET_UI_SET_FAILED old=" + oldText + " requested=" + requestedText
                        + " applied=" + oldText + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM max-agent-slots slider setter. Persist first, then publish
        // the clamped value. A failed write leaves MaxAgentSlots unchanged.
        internal static bool TryApplyUiMaxAgentSlots(int requested, out int applied)
        {
            lock (ConfigLock)
            {
                int oldValue = MaxAgentSlots;
                int normalized = Math.Max(AgentSlotBudgetMin, Math.Min(AgentSlotBudgetMax, requested));
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldValue;
                    Log("MAX_AGENT_SLOTS_UI_SET_REJECTED old=" + oldValue + " requested=" + requested
                        + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "max_agent_slots", normalized.ToString(CultureInfo.InvariantCulture));
                    MaxAgentSlots = normalized;
                    applied = normalized;
                    Log("MAX_AGENT_SLOTS_UI_SET old=" + oldValue + " requested=" + requested
                        + " applied=" + normalized + " persisted=true path=" + path + " next_battle=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldValue;
                    Log("MAX_AGENT_SLOTS_UI_SET_FAILED old=" + oldValue + " requested=" + requested
                        + " applied=" + oldValue + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM remote-talk toggle setter. Same persist-then-publish
        // contract as the other toggles: a failed write never changes the effective
        // setting. Takes effect on the next encyclopedia hero page (next use).
        internal static bool TryApplyUiEncyclopediaRemoteTalkEnabled(bool requested, out bool applied)
        {
            lock (ConfigLock)
            {
                bool oldValue = EncyclopediaRemoteTalkEnabled;
                string requestedText = requested ? "true" : "false";
                string oldText = oldValue ? "true" : "false";
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldValue;
                    Log("REMOTE_TALK_UI_SET_REJECTED old=" + oldText + " requested=" + requestedText
                        + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "encyclopedia_remote_talk_enabled", requestedText);
                    EncyclopediaRemoteTalkEnabled = requested;
                    applied = requested;
                    Log("REMOTE_TALK_UI_SET old=" + oldText + " requested=" + requestedText
                        + " applied=" + requestedText + " persisted=true path=" + path + " next_use=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldValue;
                    Log("REMOTE_TALK_UI_SET_FAILED old=" + oldText + " requested=" + requestedText
                        + " applied=" + oldText + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM recall-all toggle setter. Same persist-then-publish
        // contract as the other toggles; takes effect on the next clan page.
        internal static bool TryApplyUiClanRecallAllEnabled(bool requested, out bool applied)
        {
            lock (ConfigLock)
            {
                bool oldValue = ClanRecallAllEnabled;
                string requestedText = requested ? "true" : "false";
                string oldText = oldValue ? "true" : "false";
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldValue;
                    Log("CLAN_RECALL_UI_SET_REJECTED old=" + oldText + " requested=" + requestedText
                        + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "clan_recall_all_enabled", requestedText);
                    ClanRecallAllEnabled = requested;
                    applied = requested;
                    Log("CLAN_RECALL_UI_SET old=" + oldText + " requested=" + requestedText
                        + " applied=" + requestedText + " persisted=true path=" + path + " next_use=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldValue;
                    Log("CLAN_RECALL_UI_SET_FAILED old=" + oldText + " requested=" + requestedText
                        + " applied=" + oldText + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM clan-army-block toggle setter. Same persist-then-publish
        // contract as the other toggles; takes effect immediately (the prefix reads
        // the runtime flag on every Army assignment).
        internal static bool TryApplyUiClanArmyJoinBlockEnabled(bool requested, out bool applied)
        {
            lock (ConfigLock)
            {
                bool oldValue = ClanArmyJoinBlockEnabled;
                string requestedText = requested ? "true" : "false";
                string oldText = oldValue ? "true" : "false";
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldValue;
                    Log("CLAN_ARMY_BLOCK_UI_SET_REJECTED old=" + oldText + " requested=" + requestedText
                        + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "clan_army_join_block_enabled", requestedText);
                    ClanArmyJoinBlockEnabled = requested;
                    applied = requested;
                    Log("CLAN_ARMY_BLOCK_UI_SET old=" + oldText + " requested=" + requestedText
                        + " applied=" + requestedText + " persisted=true path=" + path + " next_use=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldValue;
                    Log("CLAN_ARMY_BLOCK_UI_SET_FAILED old=" + oldText + " requested=" + requestedText
                        + " applied=" + oldText + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }

        // Called by the MCM RTS-camera toggle setter. Same persist-then-publish
        // contract; takes effect on the next battle (mission behavior reads the flag).
        internal static bool TryApplyUiRtsCameraEnabled(bool requested, out bool applied)
        {
            lock (ConfigLock)
            {
                bool oldValue = RtsCameraEnabled;
                string requestedText = requested ? "true" : "false";
                string oldText = oldValue ? "true" : "false";
                if (string.IsNullOrEmpty(ModuleRoot))
                {
                    applied = oldValue;
                    Log("RTS_CAMERA_UI_SET_REJECTED old=" + oldText + " requested=" + requestedText
                        + " reason=module-root-unavailable");
                    return false;
                }
                string path = Path.Combine(ModuleRoot, "config.txt");
                try
                {
                    WriteConfigAtomic(path, "rts_camera_enabled", requestedText);
                    RtsCameraEnabled = requested;
                    applied = requested;
                    Log("RTS_CAMERA_UI_SET old=" + oldText + " requested=" + requestedText
                        + " applied=" + requestedText + " persisted=true path=" + path + " next_use=true");
                    return true;
                }
                catch (Exception ex)
                {
                    applied = oldValue;
                    Log("RTS_CAMERA_UI_SET_FAILED old=" + oldText + " requested=" + requestedText
                        + " applied=" + oldText + " persisted=false error=" + ex.GetType().Name + ":" + ex.Message);
                    return false;
                }
            }
        }
    }

    /// <summary>
    /// Loads only yiguPlusPatch's own native capacity DLL from this module's
    /// bin directory. There is no dependency on Limitless or any other mod DLL.
    /// </summary>
    internal static class NativeCapacityBridge
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr LoadLibraryW(string path);

        [DllImport("kernel32.dll", CharSet = CharSet.Ansi, ExactSpelling = true, SetLastError = true)]
        private static extern IntPtr GetProcAddress(IntPtr module, string exportName);

        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate uint UIntFn();

        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate int IntFn();

        private static IntPtr _module;
        private static IntFn _install;
        private static IntFn _failedIndex;
        private static IntFn _failedStage;

        private static IntPtr Export(string name)
        {
            IntPtr address = GetProcAddress(_module, name);
            if (address == IntPtr.Zero)
            {
                throw new EntryPointNotFoundException("Native export missing: " + name);
            }
            return address;
        }

        internal static bool EnsureLoaded()
        {
            if (_install != null) return true;
            string path = Path.Combine(RuntimeState.ModuleRoot, "bin", "Win64_Shipping_Client",
                "yiguPlusPatch.Native.dll");
            if (!File.Exists(path))
            {
                RuntimeState.Log("NATIVE_MISSING path=" + path);
                return false;
            }
            _module = LoadLibraryW(path);
            if (_module == IntPtr.Zero)
            {
                RuntimeState.Log("NATIVE_LOAD_FAILED path=" + path + " win32_error="
                    + Marshal.GetLastWin32Error());
                return false;
            }
            UIntFn abi = (UIntFn)Marshal.GetDelegateForFunctionPointer(Export("fbs_capacity_abi"), typeof(UIntFn));
            UIntFn count = (UIntFn)Marshal.GetDelegateForFunctionPointer(Export("fbs_capacity_patch_count"), typeof(UIntFn));
            UIntFn agents = (UIntFn)Marshal.GetDelegateForFunctionPointer(Export("fbs_capacity_agents"), typeof(UIntFn));
            _failedIndex = (IntFn)Marshal.GetDelegateForFunctionPointer(Export("fbs_capacity_failed_index"), typeof(IntFn));
            _failedStage = (IntFn)Marshal.GetDelegateForFunctionPointer(Export("fbs_capacity_failed_stage"), typeof(IntFn));
            _install = (IntFn)Marshal.GetDelegateForFunctionPointer(Export("fbs_capacity_install"), typeof(IntFn));
            uint contractAbi = abi();
            uint patchCount = count();
            uint capacity = agents();
            RuntimeState.NativePatchCount = (int)patchCount;
            RuntimeState.Log("NATIVE_LOADED path=" + path + " abi=" + contractAbi + " patch_count=" + patchCount
                + " native_capacity=" + capacity);
            if (contractAbi != 1u || capacity != (uint)RuntimeState.NativeAgentCapacity)
            {
                throw new InvalidOperationException("Unexpected native capacity contract.");
            }
            return true;
        }

        internal static bool Install()
        {
            try
            {
                if (!EnsureLoaded()) return false;
                int rc = _install();
                int badIndex = _failedIndex();
                int badStage = _failedStage();
                RuntimeState.Log("NATIVE_INSTALL rc=" + rc + " patch_count=" + RuntimeState.NativePatchCount
                    + " native_capacity=" + RuntimeState.NativeAgentCapacity
                    + " failed_index=" + badIndex + " failed_stage=" + badStage);
                if (rc == 0) return true;
                RuntimeState.Log("NATIVE_INSTALL_REFUSED reason=old_bytes_or_memory_protection_mismatch; no managed override active");
                return false;
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("NATIVE_LOAD_ERROR", ex);
                return false;
            }
        }
    }

    internal static class ManagedPatches
    {
        private static readonly string[] BattleSizeGetters = new string[]
        {
            "GetRealBattleSize",
            "GetRealBattleSizeForSiege",
            "GetRealBattleSizeForSallyOut"
        };

        private static readonly string[] BattleSizePrefixes = new string[]
        {
            "GetRealBattleSizePrefix",
            "GetRealBattleSizeForSiegePrefix",
            "GetRealBattleSizeForSallyOutPrefix"
        };

        // Field battles obtain their requested soldier count here. Returning the configured
        // value changes only process memory; BannerlordConfig on disk is never written.
        internal static bool GetRealBattleSizePrefix(ref int __result)
        {
            if (!RuntimeState.Enabled || !RuntimeState.Patched) return true;
            __result = RuntimeState.Target;
            return false;
        }

        // Siege/defensive missions read GetRealBattleSizeForSiege; sally-out sorties read
        // GetRealBattleSizeForSallyOut. Both intentionally share the separate siege target
        // and never fall back to the field-battle target.
        internal static bool GetRealBattleSizeForSiegePrefix(ref int __result)
        {
            if (!RuntimeState.Enabled || !RuntimeState.Patched) return true;
            __result = RuntimeState.SiegeTarget;
            return false;
        }

        internal static bool GetRealBattleSizeForSallyOutPrefix(ref int __result)
        {
            if (!RuntimeState.Enabled || !RuntimeState.Patched) return true;
            __result = RuntimeState.SiegeTarget;
            return false;
        }

        // A missing getter throws so OnSubModuleLoad disables the managed layer. Earlier
        // patches from this call stay inert because Patched is only set after success.
        internal static void Install(Harmony harmony)
        {
            if (harmony == null) throw new ArgumentNullException("harmony");
            for (int i = 0; i < BattleSizeGetters.Length; i++)
            {
                MethodInfo getter = AccessTools.Method(typeof(BannerlordConfig), BattleSizeGetters[i]);
                if (getter == null)
                {
                    throw new MissingMethodException("A required Bannerlord 1.4.8 managed getter was not found: BannerlordConfig."
                        + BattleSizeGetters[i]);
                }
                MethodInfo prefixMethod = typeof(ManagedPatches).GetMethod(
                    BattleSizePrefixes[i], BindingFlags.Static | BindingFlags.NonPublic);
                if (prefixMethod == null)
                {
                    throw new MissingMethodException("yiguPlusPatch prefix method missing: " + BattleSizePrefixes[i]);
                }
                harmony.Patch(getter, prefix: new HarmonyMethod(prefixMethod));
            }
        }

    }

    public class yiguPlusPatchSubModule : MBSubModuleBase
    {
        private Harmony _harmony;
        private static bool _unhandledHandlerInstalled;

        private static void InstallUnhandledExceptionLogging()
        {
            if (_unhandledHandlerInstalled) return;
            try
            {
                AppDomain.CurrentDomain.UnhandledException += OnUnhandledException;
                _unhandledHandlerInstalled = true;
            }
            catch
            {
            }
        }

        private static void OnUnhandledException(object sender, UnhandledExceptionEventArgs args)
        {
            try
            {
                Exception ex = args != null ? args.ExceptionObject as Exception : null;
                if (ex != null)
                {
                    RuntimeState.LogException("UNHANDLED_EXCEPTION terminating="
                        + ((args != null && args.IsTerminating) ? "true" : "false"), ex);
                }
                else
                {
                    object value = args != null ? args.ExceptionObject : null;
                    RuntimeState.Log("UNHANDLED_EXCEPTION terminating="
                        + ((args != null && args.IsTerminating) ? "true" : "false")
                        + " object=" + (value != null ? value.GetType().FullName : "null"));
                }
            }
            catch
            {
            }
        }

        protected override void OnSubModuleLoad()
        {
            base.OnSubModuleLoad();
            try
            {
                InstallUnhandledExceptionLogging();
                RuntimeState.LoadConfig();
                RuntimeState.Log("SUBMODULE_LOAD version=" + RuntimeState.Version + " pid="
                    + System.Diagnostics.Process.GetCurrentProcess().Id
                    + " enabled=" + RuntimeState.Enabled
                    + " target=" + RuntimeState.Target
                    + " siege_target=" + RuntimeState.SiegeTarget
                    + " skill_cap_enabled=" + RuntimeState.SkillCapEnabled
                    + " riding_cap_enabled=" + RuntimeState.RidingCapEnabled
                    + " riding_cap=" + RuntimeState.RidingCap
                    + " kill_mount_on_rider_death=" + RuntimeState.KillMountOnRiderDeath
                    + " agent_slot_budget_enabled=" + RuntimeState.AgentSlotBudgetEnabled
                    + " max_agent_slots=" + RuntimeState.MaxAgentSlots
                    + " encyclopedia_remote_talk_enabled=" + RuntimeState.EncyclopediaRemoteTalkEnabled
                    + " clan_recall_all_enabled=" + RuntimeState.ClanRecallAllEnabled
                    + " clan_army_join_block_enabled=" + RuntimeState.ClanArmyJoinBlockEnabled
                    + " rts_camera_enabled=" + RuntimeState.RtsCameraEnabled
                    + " mode=native-core-pending");
                try
                {
                    McmOptionHost.ReconcileFromRuntime();
                }
                catch (Exception ex)
                {
                    // MCM is optional: absence or an early load-order mismatch must not
                    // disable the existing config.txt-only fallback.
                    RuntimeState.Log("MCM_SETTINGS_UNAVAILABLE exception=" + ex.GetType().FullName + " message=" + ex.Message);
                }
                if (!RuntimeState.Enabled)
                {
                    RuntimeState.Log("PATCH_SKIPPED reason=config-disabled");
                    return;
                }
                _harmony = new Harmony(RuntimeState.HarmonyId);
                ManagedPatches.Install(_harmony);
                RuntimeState.Patched = true;
                RuntimeState.Log("PATCH_OK harmony=" + RuntimeState.HarmonyId
                    + " BannerlordConfig.GetRealBattleSize=>" + RuntimeState.Target
                    + " BannerlordConfig.GetRealBattleSizeForSiege=>" + RuntimeState.SiegeTarget
                    + " BannerlordConfig.GetRealBattleSizeForSallyOut=>" + RuntimeState.SiegeTarget
                    + " native_core=installs_at_main_menu"
                    + " max_target=" + RuntimeState.MaxTarget);
                RuntimeState.Log("CAPACITY_NOTE vanilla_native_pool=" + RuntimeState.ObservedNativeAgentPool
                    + " target_native_pool=" + RuntimeState.NativeAgentCapacity
                    + " target_soldiers=" + RuntimeState.Target
                    + " siege_target_soldiers=" + RuntimeState.SiegeTarget
                    + " max_target=" + RuntimeState.MaxTarget
                    + " mount_agents_are_additive=true; native install is fail-closed at main menu");
                // Optional and independently fail-soft: a failed skill patch leaves the
                // player at vanilla learning limits without disabling the battle-size layer.
                SkillCapPatches.TryInstall(_harmony);
                // Optional and independently fail-soft: a failed riding cap leaves the
                // player at vanilla steering without disabling the battle-size layer.
                RidingCapPatches.TryInstall(_harmony);
                // Optional and independently fail-soft: if the mission callback
                // cannot be patched, the game keeps its original mount behaviour.
                MountDeathPatches.TryInstall(_harmony);
                // Optional and independently fail-soft: if the spawn callback cannot
                // be patched, the game keeps its vanilla initial spawn and reinforcement counts.
                AgentSlotBudgetPatches.TryInstall(_harmony);
                // Optional and independently fail-soft: if the Army setter cannot be
                // patched, family parties keep vanilla army-joining behaviour.
                ClanArmyJoinBlock.TryInstall(_harmony);
                // Optional and independently fail-soft: enables the vanilla order
                // interface while the RTS camera has handed the character to AI.
                RtsOrderUiPatch.TryInstall(_harmony);
                // Optional and independently fail-soft: keeps the vanilla overhead
                // formation markers visible without holding Alt in RTS view. If the
                // GauntletUI assembly is not loaded yet, OnMissionBehaviorInitialize
                // retries the install once a mission starts.
                RtsFormationMarkerPatch.TryInstall(_harmony);
                // Optional and independently fail-soft: a failed UIExtenderEx setup
                // only hides the remote-talk button; the config flag keeps working.
                RemoteTalkUi.TryRegister();
            }
            catch (Exception ex)
            {
                RuntimeState.Enabled = false;
                RuntimeState.Patched = false;
                RuntimeState.SkillCapPatched = false;
                RuntimeState.RidingCapPatched = false;
                RuntimeState.MountDeathPatched = false;
                RuntimeState.AgentSlotBudgetPatched = false;
                RuntimeState.ClanArmyJoinBlockPatched = false;
                RuntimeState.RtsOrderUiPatched = false;
                RuntimeState.RtsMarkerUiPatched = false;
                RuntimeState.LogException("PATCH_FAILED_DISABLED", ex);
            }
        }

        protected override void InitializeGameStarter(Game game, IGameStarter starterObject)
        {
            base.InitializeGameStarter(game, starterObject);
            // Same hook YiGu uses for its campaign behaviors: runs during
            // Campaign.OnInitialize, before OnGameStart, for new games and loads.
            TaleWorlds.CampaignSystem.CampaignGameStarter starter = starterObject as TaleWorlds.CampaignSystem.CampaignGameStarter;
            if (starter == null) return;
            try
            {
                starter.AddBehavior(new FbsRemoteTalkCampaignBehavior());
                RuntimeState.Log("REMOTE_TALK_BEHAVIOR_ADDED encyclopedia_remote_talk_enabled="
                    + RuntimeState.EncyclopediaRemoteTalkEnabled);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("REMOTE_TALK_BEHAVIOR_ADD_FAILED", ex);
            }
        }

        protected override void OnSubModuleUnloaded()
        {
            RuntimeState.Log("SUBMODULE_UNLOADED patched=" + RuntimeState.Patched
                + " skill_cap_patched=" + RuntimeState.SkillCapPatched
                + " riding_cap_patched=" + RuntimeState.RidingCapPatched
                + " mount_death_patched=" + RuntimeState.MountDeathPatched
                + " agent_slot_budget_patched=" + RuntimeState.AgentSlotBudgetPatched
                + " encyclopedia_remote_talk_enabled=" + RuntimeState.EncyclopediaRemoteTalkEnabled
                + " clan_recall_all_enabled=" + RuntimeState.ClanRecallAllEnabled
                + " clan_army_join_block_enabled=" + RuntimeState.ClanArmyJoinBlockEnabled
                + " rts_camera_enabled=" + RuntimeState.RtsCameraEnabled);
            try
            {
                if (_harmony != null) _harmony.UnpatchAll(RuntimeState.HarmonyId);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("UNPATCH_ERROR", ex);
            }
            RtsHud.DetachMission();
            RtsDestinationMarkers.ClearReferences();
            RemoteTalk.ClearAll();
            RemoteTalkUi.Shutdown();
            RuntimeState.Patched = false;
            RuntimeState.SkillCapPatched = false;
            RuntimeState.RidingCapPatched = false;
            RuntimeState.MountDeathPatched = false;
            RuntimeState.AgentSlotBudgetPatched = false;
            RuntimeState.ClanArmyJoinBlockPatched = false;
            MountDeathPatches.Reset();
            AgentSlotBudgetPatches.Reset();
            RidingCapPatches.Reset();
            SkillCapPatches.Reset();
            try
            {
                base.OnSubModuleUnloaded();
            }
            finally
            {
                RuntimeState.RtsOrderUiPatched = false;
                RuntimeState.RtsMarkerUiPatched = false;
                RuntimeState.Log("SUBMODULE_UNLOAD_COMPLETE");
            }
        }

        protected override void OnBeforeInitialModuleScreenSetAsRoot()
        {
            if (RuntimeState.Enabled && RuntimeState.Patched && !RuntimeState.NativeInstalled)
            {
                RuntimeState.NativeInstalled = NativeCapacityBridge.Install();
                if (!RuntimeState.NativeInstalled)
                {
                    // Fail closed: the Harmony prefix returns the vanilla value when
                    // Enabled or Patched is false, so no unsupported request is made.
                    RuntimeState.Enabled = false;
                    RuntimeState.Patched = false;
                    RuntimeState.Log("NATIVE_INSTALL_FAILED_DISABLED");
                }
            }
            RuntimeState.Log("GAME_READY enabled=" + RuntimeState.Enabled + " patched=" + RuntimeState.Patched
                + " native_installed=" + RuntimeState.NativeInstalled + " target=" + RuntimeState.Target
                + " siege_target=" + RuntimeState.SiegeTarget
                + " skill_cap_enabled=" + RuntimeState.SkillCapEnabled
                + " skill_cap_patched=" + RuntimeState.SkillCapPatched
                + " skill_cap_limit=" + RuntimeState.SkillCapLimit
                + " riding_cap_enabled=" + RuntimeState.RidingCapEnabled
                + " riding_cap=" + RuntimeState.RidingCap
                + " riding_cap_patched=" + RuntimeState.RidingCapPatched
                + " kill_mount_on_rider_death=" + RuntimeState.KillMountOnRiderDeath
                + " mount_death_patched=" + RuntimeState.MountDeathPatched
                + " agent_slot_budget_enabled=" + RuntimeState.AgentSlotBudgetEnabled
                + " max_agent_slots=" + RuntimeState.MaxAgentSlots
                + " agent_slot_budget_patched=" + RuntimeState.AgentSlotBudgetPatched
                + " encyclopedia_remote_talk_enabled=" + RuntimeState.EncyclopediaRemoteTalkEnabled
                + " clan_recall_all_enabled=" + RuntimeState.ClanRecallAllEnabled
                + " clan_army_join_block_enabled=" + RuntimeState.ClanArmyJoinBlockEnabled
                + " rts_camera_enabled=" + RuntimeState.RtsCameraEnabled);
        }

        public override void OnMissionBehaviorInitialize(Mission mission)
        {
            base.OnMissionBehaviorInitialize(mission);
            if (RuntimeState.Enabled && RuntimeState.Patched && RuntimeState.RtsCameraEnabled
                && !RuntimeState.RtsMarkerUiPatched && _harmony != null)
            {
                RtsFormationMarkerPatch.TryInstall(_harmony);
            }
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
            if (RuntimeState.Enabled && mission != null)
            {
                try
                {
                    mission.AddMissionBehavior(new RtsCameraBehavior());
                }
                catch (Exception ex)
                {
                    RuntimeState.LogException("RTS_CAMERA_ADD_ERROR", ex);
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
            MountDeathPatches.Reset();
            AgentSlotBudgetPatches.Reset();
            RidingCapPatches.Reset();
            RuntimeState.Log("MISSION_INIT target=" + RuntimeState.Target + " siege_target=" + RuntimeState.SiegeTarget
                + " patched=" + RuntimeState.Patched
                + " native_installed=" + RuntimeState.NativeInstalled
                + " native_capacity=" + RuntimeState.NativeAgentCapacity
                + " native_patches=" + RuntimeState.NativePatchCount
                + " kill_mount_on_rider_death=" + RuntimeState.KillMountOnRiderDeath
                + " mount_death_patched=" + RuntimeState.MountDeathPatched
                + " agent_slot_budget_enabled=" + RuntimeState.AgentSlotBudgetEnabled
                + " max_agent_slots=" + RuntimeState.MaxAgentSlots
                + " agent_slot_budget_patched=" + RuntimeState.AgentSlotBudgetPatched);
        }

        public override void EarlyStart()
        {
            RuntimeState.Log("MISSION_EARLY_START target=" + RuntimeState.Target + " siege_target=" + RuntimeState.SiegeTarget);
        }

        public override void AfterStart()
        {
            RuntimeState.Log("MISSION_AFTER_START target=" + RuntimeState.Target + " siege_target=" + RuntimeState.SiegeTarget);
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
            // Drain rider-death mount kills every tick, before the 1 Hz heartbeat
            // early-return below. They are queued by Mission.OnAgentRemoved and
            // killed outside that removal callback.
            MountDeathPatches.FlushPending();
            // Safety net for the riding cap: recompute the main agent's mount
            // once per mount/rider/cap so the cap lands even if the mount was
            // built before the player was identifiable as MainAgent.
            RidingCapPatches.ReconcileMainAgentMount();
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
                + " mount_deaths_killed=" + MountDeathPatches.KilledCount
                + " mounts_skipped=" + MountDeathPatches.SkippedCount
                + " mounts_pending=" + MountDeathPatches.PendingCount
                + " agent_slot_plan_scaled=" + AgentSlotBudgetPatches.PlanScaled
                + " reinforcements_allowed=" + AgentSlotBudgetPatches.ReinforcementsAllowed
                + " reinforcements_blocked=" + AgentSlotBudgetPatches.ReinforcementsBlocked
                + " " + state + " patch_kept_for_next_battle=true");
            MountDeathPatches.Reset();
            AgentSlotBudgetPatches.Reset();
            RidingCapPatches.Reset();
            SkillCapPatches.Reset();
            RtsHud.DetachMission();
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
                    + " configured_siege_target=" + RuntimeState.SiegeTarget
                    + " mission_mode=" + mission.Mode.ToString()
                    + " is_field_battle=" + mission.IsFieldBattle
                    + " is_naval_battle=" + mission.IsNavalBattle
                    + " mission_ended=" + mission.MissionEnded;
                if (total > RuntimeState.NativeAgentCapacity)
                {
                    RuntimeState.Log("CAPACITY_WARNING agents=" + total + " exceeds_native_capacity="
                        + RuntimeState.NativeAgentCapacity + "; snapshot=" + snapshot);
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
