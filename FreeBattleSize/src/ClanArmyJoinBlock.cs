using System;
using System.Collections.Generic;
using System.Reflection;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;

namespace FreeBattleSize
{
    /// <summary>
    /// 禁止家族部队加入其他领主的军团 (v0.2.16).
    ///
    /// Vanilla AI army creation flows: AiPartyThinkBehavior -> Kingdom.CreateArmy(...,
    /// possibleArmyMembers) -> Army.Gather(...) -> foreach (party in parties) party.Army = army.
    /// The Army constructor also does LeaderParty.Army = this. MobileParty.Army's setter
    /// is therefore the single chokepoint every join path goes through (including
    /// YiGu's own historical CreateArmy call).
    ///
    /// Prefix rule (fail-open): block only when a party whose LeaderHero belongs to the
    /// player's clan (family members and companion-led parties; never the player's own
    /// MainParty) is being assigned to a non-null army whose leader belongs to another
    /// clan. Leaving an army (value == null) is always allowed, as are armies led by the
    /// player's own clan (the player's own army or a clan member's army).
    /// </summary>
    internal static class ClanArmyJoinBlock
    {
        private static readonly HashSet<string> LoggedKeys = new HashSet<string>(StringComparer.Ordinal);

        // Pure decision helper used by the prefix and by the offline contract tests.
        internal static bool ShouldBlockJoin(bool partyIsMainParty, bool partyIsPlayerClanParty,
            bool armyIsPlayerClanArmy, bool alreadyInSameArmy)
        {
            if (partyIsMainParty) return false;
            if (!partyIsPlayerClanParty) return false;
            if (armyIsPlayerClanArmy) return false;
            if (alreadyInSameArmy) return false;
            return true;
        }

        // Prefix on MobileParty.set_Army(Army). Returning false skips the original
        // setter entirely, so the party is never added (OnAddPartyInternal is not
        // called and the army's party list stays consistent).
        internal static bool ArmySetterPrefix(MobileParty __instance, Army value)
        {
            try
            {
                if (!RuntimeState.Enabled || !RuntimeState.ClanArmyJoinBlockEnabled
                    || !RuntimeState.ClanArmyJoinBlockPatched) return true;
                if (__instance == null || value == null) return true;
                Clan playerClan = Clan.PlayerClan;
                if (playerClan == null) return true;

                Hero partyLeader = __instance.LeaderHero;
                bool partyIsPlayerClan = partyLeader != null && partyLeader.Clan == playerClan;
                // Fast path: parties outside the player's clan are never touched, so
                // we do not even read the army fields for them.
                if (!partyIsPlayerClan) return true;

                MobileParty armyLeaderParty = value.LeaderParty;
                Hero armyLeader = armyLeaderParty != null ? armyLeaderParty.LeaderHero : null;
                bool armyIsPlayerClan = armyLeader != null && armyLeader.Clan == playerClan;
                bool sameArmy = ReferenceEquals(__instance.Army, value);
                bool partyIsMain = __instance.IsMainParty;

                if (!ShouldBlockJoin(partyIsMain, partyIsPlayerClan, armyIsPlayerClan, sameArmy))
                {
                    return true;
                }

                LogBlocked(__instance, partyLeader, armyLeader);
                return false;
            }
            catch (Exception ex)
            {
                // Never break army management on an unexpected state.
                RuntimeState.LogException("CLAN_ARMY_BLOCK_ERROR", ex);
                return true;
            }
        }

        private static void LogBlocked(MobileParty party, Hero partyLeader, Hero armyLeader)
        {
            try
            {
                string key = (party != null ? party.StringId : "?") + "|" + (armyLeader != null ? armyLeader.StringId : "?");
                if (LoggedKeys.Count > 200) LoggedKeys.Clear();
                if (!LoggedKeys.Add(key)) return;
                RuntimeState.Log("CLAN_ARMY_JOIN_BLOCKED party=" + (party != null ? party.StringId : "?")
                    + " party_leader=" + (partyLeader != null ? partyLeader.StringId : "?")
                    + " army_leader=" + (armyLeader != null ? armyLeader.StringId : "?"));
            }
            catch
            {
                // Diagnostics must never take the game down.
            }
        }

        internal static bool TryInstall(Harmony harmony)
        {
            try
            {
                if (harmony == null) throw new ArgumentNullException("harmony");
                MethodInfo setter = AccessTools.PropertySetter(typeof(MobileParty), "Army");
                if (setter == null)
                {
                    setter = AccessTools.Method(typeof(MobileParty), "set_Army", new Type[] { typeof(Army) });
                }
                MethodInfo prefix = typeof(ClanArmyJoinBlock).GetMethod("ArmySetterPrefix",
                    BindingFlags.Static | BindingFlags.NonPublic);
                if (setter == null || prefix == null)
                {
                    RuntimeState.ClanArmyJoinBlockPatched = false;
                    RuntimeState.Log("CLAN_ARMY_BLOCK_PATCH_FAILED reason=method-not-found target=MobileParty.set_Army");
                    return false;
                }
                harmony.Patch(setter, prefix: new HarmonyMethod(prefix));
                RuntimeState.ClanArmyJoinBlockPatched = true;
                RuntimeState.Log("CLAN_ARMY_BLOCK_PATCH_OK harmony=" + harmony.Id
                    + " target=MobileParty.set_Army prefix=ArmySetterPrefix enabled=" + RuntimeState.ClanArmyJoinBlockEnabled);
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.ClanArmyJoinBlockPatched = false;
                RuntimeState.LogException("CLAN_ARMY_BLOCK_PATCH_FAILED", ex);
                return false;
            }
        }
    }
}
