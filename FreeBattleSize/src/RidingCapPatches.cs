using System;
using System.Globalization;
using System.Reflection;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.Core;
using TaleWorlds.MountAndBlade;

namespace FreeBattleSize
{
    /// <summary>
    /// Optional, player-only riding maneuver cap (v0.2.7).
    ///
    /// At very high Riding (possible after the v0.2.5 skill-cap lift) the vanilla
    /// mount maneuver formula grows without bound: the generic HorseManeuver effect
    /// adds 0.0004 per skill point, and The Way of the Saddle adds 0.3 maneuver
    /// points for every Riding point above 250. That makes A/D steering twitchy.
    ///
    /// This class never touches hero skills or saves. During the player's own
    /// mount statistics update it substitutes the Riding-dependent part of the
    /// final MountManeuver value with the same formula evaluated at the configured
    /// cap. Other factors (Nimble Steed, missing harness, other effects) keep their
    /// actual contribution. All other agents, mounts, stats and the vanilla model
    /// classes stay untouched. Yigu's protected AgentDrivenProperties update methods
    /// are not hooked: the prefix is on the public SetStat setter and the context is
    /// opened around the public Agent stats update entry points.
    /// </summary>
    internal static class RidingCapPatches
    {
        [ThreadStatic]
        private static Agent _statsAgent;
        private static string _lastAppliedKey;

        // Pure arithmetic helper used by the hook and by the offline contract tests.
        // Returns the original value whenever a safe reduction cannot be proven.
        internal static float CapManeuver(float actualManeuver, float groundManeuver, int effectiveRiding,
            int cap, int epicThreshold, float wayBonusPerPoint, float maneuverFactorPerPoint)
        {
            if (!IsFinite(actualManeuver) || actualManeuver <= 0f) return actualManeuver;
            if (!IsFinite(groundManeuver) || groundManeuver <= 0f) return actualManeuver;
            // A value below the ground maneuver cannot carry a positive Riding
            // multiplier; leave such an inconsistent state to vanilla.
            if (actualManeuver < groundManeuver) return actualManeuver;
            if (cap <= 0 || effectiveRiding <= cap) return actualManeuver;
            if (!IsFinite(wayBonusPerPoint) || wayBonusPerPoint < 0f) return actualManeuver;
            if (!IsFinite(maneuverFactorPerPoint) || maneuverFactorPerPoint <= 0f) return actualManeuver;

            double wayNow = WayBonus(effectiveRiding, epicThreshold, wayBonusPerPoint);
            double wayAtCap = WayBonus(cap, epicThreshold, wayBonusPerPoint);
            double baseActual = (double)groundManeuver + wayNow;
            if (baseActual <= 0.0) return actualManeuver;

            // The model applies Riding as a multiplicative skill-effect factor on
            // (ground maneuver + additive Riding perk bonuses). Keep every other
            // additive/multiplicative contributor and replace only those two
            // Riding-dependent terms with their values at the cap.
            double factorWithoutRiding = (double)actualManeuver / baseActual
                - (double)maneuverFactorPerPoint * effectiveRiding;
            if (!IsFinite(factorWithoutRiding) || factorWithoutRiding <= 0.0) return actualManeuver;

            double capped = ((double)groundManeuver + wayAtCap)
                * (factorWithoutRiding + (double)maneuverFactorPerPoint * cap);
            if (!IsFinite(capped) || capped <= 0.0 || capped >= (double)actualManeuver) return actualManeuver;
            float result = (float)capped;
            if (!IsFinite(result) || result <= 0f || result >= actualManeuver) return actualManeuver;
            return result;
        }

        private static double WayBonus(int skill, int epicThreshold, float bonusPerPoint)
        {
            double above = (double)skill - epicThreshold;
            return above > 0.0 ? above * (double)bonusPerPoint : 0.0;
        }

        private static bool IsFinite(float value)
        {
            return !float.IsNaN(value) && !float.IsInfinity(value);
        }

        private static bool IsFinite(double value)
        {
            return !double.IsNaN(value) && !double.IsInfinity(value);
        }

        internal static void BeginStatsContext(Agent __instance, out Agent __state)
        {
            __state = _statsAgent;
            _statsAgent = __instance;
        }

        internal static void EndStatsContext(Agent __state)
        {
            _statsAgent = __state;
        }

        // Prefix on AgentDrivenProperties.SetStat(DrivenProperty, float). It only
        // changes MountManeuver while the stats update of the player's own mount is
        // on the stack, and only when every required game value is available.
        internal static void CapMountManeuverPrefix(AgentDrivenProperties __instance, DrivenProperty propertyEnum,
            ref float value)
        {
            try
            {
                if (propertyEnum != DrivenProperty.MountManeuver) return;
                if (__instance == null || !RuntimeState.Enabled || !RuntimeState.RidingCapEnabled
                    || !RuntimeState.RidingCapPatched) return;

                Agent mountAgent = _statsAgent;
                if (mountAgent == null || !ReferenceEquals(mountAgent.AgentDrivenProperties, __instance)) return;
                Agent rider = mountAgent.RiderAgent;
                if (rider == null || !rider.IsMainAgent) return;

                Campaign campaign = Campaign.Current;
                if (campaign == null || campaign.Models == null) return;
                MissionGameModels models = MissionGameModels.Current;
                if (models == null) return;
                AgentStatCalculateModel model = models.AgentStatCalculateModel;
                if (model == null) return;

                Equipment spawnEquipment = mountAgent.SpawnEquipment;
                if (spawnEquipment == null) return;
                EquipmentElement mount = spawnEquipment[(EquipmentIndex)10];
                if (mount.Item == null) return;
                EquipmentElement harness = spawnEquipment[(EquipmentIndex)11];
                int groundManeuver = mount.GetModifiedMountManeuver(ref harness);
                int effectiveRiding = model.GetEffectiveSkill(rider, DefaultSkills.Riding);
                if (effectiveRiding <= RuntimeState.RidingCap) return;

                if (campaign.Models.CharacterDevelopmentModel == null) return;
                int epicThreshold = campaign.Models.CharacterDevelopmentModel.MaxSkillRequiredForEpicPerkBonus;
                CharacterObject character = rider.Character as CharacterObject;
                PerkObject way = DefaultPerks.Riding.TheWayOfTheSaddle;
                float wayBonus = 0f;
                if (character != null && way != null && character.GetPerkValue(way)) wayBonus = way.PrimaryBonus;

                SkillEffect maneuverEffect = DefaultSkillEffects.HorseManeuver;
                if (maneuverEffect == null || maneuverEffect.IncrementType != EffectIncrementType.AddFactor
                    || maneuverEffect.BaseValue != 0f) return;

                int cap = RuntimeState.RidingCap;
                float capped = CapManeuver(value, (float)groundManeuver, effectiveRiding, cap, epicThreshold,
                    wayBonus, maneuverEffect.Bonus);
                if (capped < value)
                {
                    float uncapped = value;
                    value = capped;
                    LogApplied(rider.Index, effectiveRiding, cap, groundManeuver, uncapped, capped);
                }
            }
            catch (Exception ex)
            {
                // Diagnostics must never take the game down.
                RuntimeState.LogException("RIDING_CAP_ERROR", ex);
            }
        }

        private static void LogApplied(int agentIndex, int effectiveRiding, int cap, int groundManeuver,
            float uncapped, float capped)
        {
            string uncappedText = uncapped.ToString("R", CultureInfo.InvariantCulture);
            string cappedText = capped.ToString("R", CultureInfo.InvariantCulture);
            string key = agentIndex.ToString(CultureInfo.InvariantCulture) + "|" + effectiveRiding + "|" + cap
                + "|" + groundManeuver + "|" + uncappedText + "|" + cappedText;
            if (string.Equals(key, _lastAppliedKey, StringComparison.Ordinal)) return;
            _lastAppliedKey = key;
            RuntimeState.Log("RIDING_CAP_APPLIED agent_index=" + agentIndex.ToString(CultureInfo.InvariantCulture)
                + " riding_effective=" + effectiveRiding.ToString(CultureInfo.InvariantCulture)
                + " cap=" + cap.ToString(CultureInfo.InvariantCulture)
                + " ground_maneuver=" + groundManeuver.ToString(CultureInfo.InvariantCulture)
                + " uncapped_maneuver=" + uncappedText + " capped_maneuver=" + cappedText);
        }

        // Installs only public, Yigu-unprotected entry points. On any missing target
        // or exception, RidingCapPatched stays false and the setter prefix is inert.
        internal static bool TryInstall(Harmony harmony)
        {
            try
            {
                if (harmony == null) throw new ArgumentNullException("harmony");
                MethodInfo initialize = AccessTools.Method(typeof(Agent), "InitializeAgentProperties",
                    new Type[] { typeof(Equipment), typeof(AgentBuildData) });
                MethodInfo update = AccessTools.Method(typeof(Agent), "UpdateAgentProperties", Type.EmptyTypes);
                MethodInfo setStat = AccessTools.Method(typeof(AgentDrivenProperties), "SetStat",
                    new Type[] { typeof(DrivenProperty), typeof(float) });
                if (initialize == null || update == null || setStat == null)
                {
                    RuntimeState.RidingCapPatched = false;
                    RuntimeState.Log("RIDING_CAP_PATCH_FAILED reason=method-not-found targets=Agent.InitializeAgentProperties,Agent.UpdateAgentProperties,AgentDrivenProperties.SetStat");
                    return false;
                }
                MethodInfo begin = typeof(RidingCapPatches).GetMethod("BeginStatsContext",
                    BindingFlags.Static | BindingFlags.NonPublic);
                MethodInfo end = typeof(RidingCapPatches).GetMethod("EndStatsContext",
                    BindingFlags.Static | BindingFlags.NonPublic);
                MethodInfo capPrefix = typeof(RidingCapPatches).GetMethod("CapMountManeuverPrefix",
                    BindingFlags.Static | BindingFlags.NonPublic);
                if (begin == null || end == null || capPrefix == null)
                {
                    RuntimeState.RidingCapPatched = false;
                    RuntimeState.Log("RIDING_CAP_PATCH_FAILED reason=patch-method-not-found");
                    return false;
                }
                harmony.Patch(initialize, prefix: new HarmonyMethod(begin), postfix: new HarmonyMethod(end));
                harmony.Patch(update, prefix: new HarmonyMethod(begin), postfix: new HarmonyMethod(end));
                harmony.Patch(setStat, prefix: new HarmonyMethod(capPrefix));
                RuntimeState.RidingCapPatched = true;
                RuntimeState.Log("RIDING_CAP_PATCH_OK harmony=" + harmony.Id
                    + " targets=Agent.InitializeAgentProperties,Agent.UpdateAgentProperties,AgentDrivenProperties.SetStat"
                    + " enabled=" + RuntimeState.RidingCapEnabled + " cap=" + RuntimeState.RidingCap);
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.RidingCapPatched = false;
                RuntimeState.LogException("RIDING_CAP_PATCH_FAILED", ex);
                return false;
            }
        }
    }
}
