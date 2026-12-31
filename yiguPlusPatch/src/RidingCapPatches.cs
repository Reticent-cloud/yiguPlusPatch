using System;
using System.Globalization;
using System.Reflection;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.Core;
using TaleWorlds.MountAndBlade;

namespace yiguPlusPatch
{
    /// <summary>
    /// Optional, player-only riding maneuver cap (v0.2.7, spawn-timing fix v0.2.10).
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
    ///
    /// v0.2.10 fix: the original v0.2.7 check required rider.IsMainAgent, but the
    /// game computes a spawned mount's properties before the rider's Build() sets
    /// MainAgent (see Mission.SpawnAgent: mount BuildAgent runs before rider
    /// BuildAgent). The cap therefore never fired for the player's spawned horse.
    /// Player eligibility now also accepts the player character and the Player
    /// controller, so the cap applies during the initial mount stats update.
    /// </summary>
    internal static class RidingCapPatches
    {
        [ThreadStatic]
        private static Agent _statsAgent;
        [ThreadStatic]
        private static bool _forcePlayerContext;
        private static string _lastAppliedKey;
        private static string _lastSkipKey;
        private static int _lastSkillClampRaw = int.MinValue;
        private static int _lastSkillClampCap = int.MinValue;
        private static int _lastXpBlockChange = int.MinValue;
        private static int _lastXpBlockCap = int.MinValue;
        private static int _writesSeen;
        private static int _lastReconciledMountIndex = -1;
        private static int _lastReconciledRiderIndex = -1;
        private static int _lastReconciledCap = -1;

        // Player eligibility is checked without depending on the timing of
        // Mission.MainAgent assignment. When a mounted player spawns, the game builds
        // the mount's properties before the rider's Build() promotes the rider to
        // MainAgent; at that moment rider.IsMainAgent is still false even though the
        // rider's Character is already CharacterObject.PlayerCharacter. Checking the
        // player character (and controller) as fallbacks fixes the v0.2.7 bug where
        // the cap never applied to the player's own spawned mount.
        internal static bool IsEligiblePlayerRider(bool isMainAgent, bool isPlayerControlled,
            bool isPlayerCharacter)
        {
            return isMainAgent || isPlayerControlled || isPlayerCharacter;
        }

        private static bool IsEligiblePlayerRiderAgent(Agent rider)
        {
            if (rider == null) return false;
            bool isMainAgent = rider.IsMainAgent;
            bool isPlayerControlled = rider.Controller == AgentControllerType.Player;
            CharacterObject character = rider.Character as CharacterObject;
            bool isPlayerCharacter = character != null && character.IsPlayerCharacter;
            return IsEligiblePlayerRider(isMainAgent, isPlayerControlled, isPlayerCharacter);
        }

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

        internal static void Reset()
        {
            _statsAgent = null;
            _forcePlayerContext = false;
            _lastReconciledMountIndex = -1;
            _lastReconciledRiderIndex = -1;
            _lastReconciledCap = -1;
            _lastSkillClampRaw = int.MinValue;
            _lastSkillClampCap = int.MinValue;
            _lastXpBlockChange = int.MinValue;
            _lastXpBlockCap = int.MinValue;
            _lastAppliedKey = null;
            _lastSkipKey = null;
            _writesSeen = 0;
        }

        // Safety net for the spawn-ordering fix: once the main agent is known and
        // mounted, recompute that mount's properties once for each mount/rider/cap
        // combination. This covers paths that bypass the regular stats context
        // (for example mounting a different horse during a battle) and guarantees
        // the player's mount receives the capped maneuver value even if the early
        // spawn-time identity check could not recognize the rider.
        internal static void ReconcileMainAgentMount()
        {
            try
            {
                if (!RuntimeState.Enabled || !RuntimeState.RidingCapEnabled
                    || !RuntimeState.RidingCapPatched) return;
                Mission mission = Mission.Current;
                if (mission == null) return;
                Agent main = mission.MainAgent;
                if (main == null) return;
                Agent mount = main.MountAgent;
                if (mount == null)
                {
                    Reset();
                    return;
                }
                int cap = RuntimeState.RidingCap;
                if (mount.Index == _lastReconciledMountIndex
                    && main.Index == _lastReconciledRiderIndex
                    && cap == _lastReconciledCap) return;
                _lastReconciledMountIndex = mount.Index;
                _lastReconciledRiderIndex = main.Index;
                _lastReconciledCap = cap;
                bool previous = _forcePlayerContext;
                _forcePlayerContext = true;
                try
                {
                    mount.UpdateAgentProperties();
                    RuntimeState.Log("RIDING_CAP_RECONCILE mount_index="
                        + mount.Index.ToString(CultureInfo.InvariantCulture)
                        + " rider_index=" + main.Index.ToString(CultureInfo.InvariantCulture)
                        + " cap=" + cap.ToString(CultureInfo.InvariantCulture)
                        + " writes_seen=" + _writesSeen.ToString(CultureInfo.InvariantCulture));
                }
                finally
                {
                    _forcePlayerContext = previous;
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RIDING_CAP_RECONCILE_ERROR", ex);
            }
        }

        // v0.2.14 primary mechanism: the player's Riding skill is hard-capped at
        // RuntimeState.RidingCap (default 330) at the single managed chokepoint
        // every formula and the character sheet read the skill through
        // (Hero.GetSkillValue). The v0.2.7 maneuver-stat interception never saw a
        // MountManeuver write in the field (v0.2.13 diagnostics: writes_seen=0), so
        // instead of intercepting one stat the Riding-dependent part of *all*
        // effects (turning, speed, penalties) is now computed from the capped
        // value by the vanilla formulas themselves. Player main hero only;
        // companions and AI keep vanilla values. Nothing is written to the save.
        internal static int ClampRiding(int rawValue, int cap)
        {
            if (cap <= 0) return rawValue;
            return rawValue > cap ? cap : rawValue;
        }

        // Postfix for Hero.GetSkillValue(SkillObject). Receives the raw value in
        // __result and clamps Riding for the main hero. Runs on a very hot path:
        // only reference/skill comparisons plus a deduplicated log line.
        internal static void HeroGetSkillValuePostfix(Hero __instance, SkillObject skill, ref int __result)
        {
            try
            {
                if (!RuntimeState.Enabled || !RuntimeState.RidingCapEnabled) return;
                if (__instance == null || skill == null) return;
                if (!ReferenceEquals(__instance, Hero.MainHero)) return;
                if (!ReferenceEquals(skill, DefaultSkills.Riding)) return;
                int cap = RuntimeState.RidingCap;
                int raw = __result;
                int clamped = ClampRiding(raw, cap);
                if (clamped == raw) return;
                __result = clamped;
                if (raw == _lastSkillClampRaw && cap == _lastSkillClampCap) return;
                _lastSkillClampRaw = raw;
                _lastSkillClampCap = cap;
                RuntimeState.Log("RIDING_SKILL_CLAMP raw=" + raw.ToString(CultureInfo.InvariantCulture)
                    + " capped=" + clamped.ToString(CultureInfo.InvariantCulture)
                    + " cap=" + cap.ToString(CultureInfo.InvariantCulture));
            }
            catch (Exception ex)
            {
                // Diagnostics must never take the game down.
                RuntimeState.LogException("RIDING_SKILL_CLAMP_ERROR", ex);
            }
        }

        // True when Riding experience must stop: the (already clamped) skill value
        // reached the cap. Used by SkillCapPatches.GetFocusFactorPostfix.
        internal static bool RidingXpStopped(int clampedSkillValue, int cap)
        {
            return cap > 0 && clampedSkillValue >= cap;
        }

        // v0.2.17: the Hero.GetSkillValue clamp makes HeroDeveloper's XP bookkeeping
        // inconsistent: GetSkillLevelChange() derives the new level from the stored
        // XP (raw level 1023) but subtracts the clamped current value (330), so every
        // Riding XP event produced a bogus "+693, now 330" notification (and fired
        // OnHeroGainedSkill listeners) through ChangeSkillLevelFromXpChange, which
        // also re-wrote the raw value from the clamped read. This prefix skips that
        // level-change bookkeeping for the capped player Riding entirely: no
        // notification, no event spam, no raw value rewrite. Fail-open.
        internal static bool BlockRidingLevelFromXpPrefix(HeroDeveloper __instance, SkillObject skill, int changeAmount)
        {
            try
            {
                if (!RuntimeState.Enabled || !RuntimeState.RidingCapEnabled) return true;
                if (__instance == null || skill == null) return true;
                Hero hero = __instance.Hero;
                if (hero == null || !ReferenceEquals(hero, Hero.MainHero)) return true;
                if (!ReferenceEquals(skill, DefaultSkills.Riding)) return true;
                int cap = RuntimeState.RidingCap;
                if (!RidingXpStopped(hero.GetSkillValue(skill), cap)) return true;
                if (changeAmount != _lastXpBlockChange || cap != _lastXpBlockCap)
                {
                    _lastXpBlockChange = changeAmount;
                    _lastXpBlockCap = cap;
                    RuntimeState.Log("RIDING_XP_GAIN_BLOCKED change=" + changeAmount.ToString(CultureInfo.InvariantCulture)
                        + " cap=" + cap.ToString(CultureInfo.InvariantCulture));
                }
                return false;
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RIDING_XP_BLOCK_ERROR", ex);
                return true;
            }
        }

        // Prefix on AgentDrivenProperties.SetStat(DrivenProperty, float). It only
        // changes MountManeuver while the stats update of the player's own mount is
        // on the stack, and only when every required game value is available.
        // Every early-out after the player's mount is identified records one
        // deduplicated RIDING_CAP_SKIP line so a field report pinpoints exactly
        // which guard held the cap back (v0.2.13 diagnostics).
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
                _writesSeen++;
                Agent rider = mountAgent.RiderAgent;
                if (rider == null)
                {
                    LogSkip("rider-null", mountAgent, 0, 0, value, value);
                    return;
                }
                if (!_forcePlayerContext && !IsEligiblePlayerRiderAgent(rider)) return;

                Campaign campaign = Campaign.Current;
                if (campaign == null || campaign.Models == null)
                {
                    LogSkip("campaign-null", mountAgent, rider.Index, 0, value, value);
                    return;
                }
                MissionGameModels models = MissionGameModels.Current;
                if (models == null)
                {
                    LogSkip("models-null", mountAgent, rider.Index, 0, value, value);
                    return;
                }
                AgentStatCalculateModel model = models.AgentStatCalculateModel;
                if (model == null)
                {
                    LogSkip("stat-model-null", mountAgent, rider.Index, 0, value, value);
                    return;
                }

                Equipment spawnEquipment = mountAgent.SpawnEquipment;
                if (spawnEquipment == null)
                {
                    LogSkip("spawn-equipment-null", mountAgent, rider.Index, 0, value, value);
                    return;
                }
                EquipmentElement mount = spawnEquipment[(EquipmentIndex)10];
                if (mount.Item == null)
                {
                    LogSkip("horse-item-missing", mountAgent, rider.Index, 0, value, value);
                    return;
                }
                EquipmentElement harness = spawnEquipment[(EquipmentIndex)11];
                int groundManeuver = mount.GetModifiedMountManeuver(ref harness);
                int effectiveRiding = model.GetEffectiveSkill(rider, DefaultSkills.Riding);
                if (effectiveRiding <= RuntimeState.RidingCap)
                {
                    LogSkip("riding-not-above-cap", mountAgent, rider.Index, effectiveRiding, value, value);
                    return;
                }

                if (campaign.Models.CharacterDevelopmentModel == null)
                {
                    LogSkip("dev-model-null", mountAgent, rider.Index, effectiveRiding, value, value);
                    return;
                }
                int epicThreshold = campaign.Models.CharacterDevelopmentModel.MaxSkillRequiredForEpicPerkBonus;
                CharacterObject character = rider.Character as CharacterObject;
                PerkObject way = DefaultPerks.Riding.TheWayOfTheSaddle;
                float wayBonus = 0f;
                if (character != null && way != null && character.GetPerkValue(way)) wayBonus = way.PrimaryBonus;

                SkillEffect maneuverEffect = DefaultSkillEffects.HorseManeuver;
                if (maneuverEffect == null || maneuverEffect.IncrementType != EffectIncrementType.AddFactor
                    || maneuverEffect.BaseValue != 0f)
                {
                    LogSkip("skill-effect-shape", mountAgent, rider.Index, effectiveRiding, value, value);
                    return;
                }

                int cap = RuntimeState.RidingCap;
                float capped = CapManeuver(value, (float)groundManeuver, effectiveRiding, cap, epicThreshold,
                    wayBonus, maneuverEffect.Bonus);
                if (capped < value)
                {
                    float uncapped = value;
                    value = capped;
                    LogApplied(rider.Index, effectiveRiding, cap, groundManeuver, uncapped, capped);
                }
                else
                {
                    LogSkip("cap-no-reduction", mountAgent, rider.Index, effectiveRiding, value, value);
                }
            }
            catch (Exception ex)
            {
                // Diagnostics must never take the game down.
                RuntimeState.LogException("RIDING_CAP_ERROR", ex);
            }
        }

        // Deduplicated like LogApplied: one line per unique (reason, agent, value)
        // combination so frequent stats updates never flood runtime.log.
        private static void LogSkip(string reason, Agent mountAgent, int riderIndex, int effectiveRiding,
            float value, float capped)
        {
            string valueText = value.ToString("R", CultureInfo.InvariantCulture);
            string key = reason + "|" + mountAgent.Index + "|" + riderIndex + "|" + effectiveRiding + "|" + valueText;
            if (string.Equals(key, _lastSkipKey, StringComparison.Ordinal)) return;
            _lastSkipKey = key;
            RuntimeState.Log("RIDING_CAP_SKIP reason=" + reason
                + " mount_index=" + mountAgent.Index.ToString(CultureInfo.InvariantCulture)
                + " rider_index=" + riderIndex.ToString(CultureInfo.InvariantCulture)
                + " riding_effective=" + effectiveRiding.ToString(CultureInfo.InvariantCulture)
                + " cap=" + RuntimeState.RidingCap.ToString(CultureInfo.InvariantCulture)
                + " value=" + valueText + " writes_seen=" + _writesSeen.ToString(CultureInfo.InvariantCulture));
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
                MethodInfo getSkillValue = AccessTools.Method(typeof(Hero), "GetSkillValue",
                    new Type[] { typeof(SkillObject) });
                MethodInfo changeLevelFromXp = AccessTools.Method(typeof(HeroDeveloper), "ChangeSkillLevelFromXpChange",
                    new Type[] { typeof(SkillObject), typeof(int), typeof(bool) });
                if (initialize == null || update == null || setStat == null || getSkillValue == null
                    || changeLevelFromXp == null)
                {
                    RuntimeState.RidingCapPatched = false;
                    RuntimeState.Log("RIDING_CAP_PATCH_FAILED reason=method-not-found targets=Agent.InitializeAgentProperties,Agent.UpdateAgentProperties,AgentDrivenProperties.SetStat,Hero.GetSkillValue,HeroDeveloper.ChangeSkillLevelFromXpChange");
                    return false;
                }
                MethodInfo begin = typeof(RidingCapPatches).GetMethod("BeginStatsContext",
                    BindingFlags.Static | BindingFlags.NonPublic);
                MethodInfo end = typeof(RidingCapPatches).GetMethod("EndStatsContext",
                    BindingFlags.Static | BindingFlags.NonPublic);
                MethodInfo capPrefix = typeof(RidingCapPatches).GetMethod("CapMountManeuverPrefix",
                    BindingFlags.Static | BindingFlags.NonPublic);
                MethodInfo skillClamp = typeof(RidingCapPatches).GetMethod("HeroGetSkillValuePostfix",
                    BindingFlags.Static | BindingFlags.NonPublic);
                MethodInfo levelBlock = typeof(RidingCapPatches).GetMethod("BlockRidingLevelFromXpPrefix",
                    BindingFlags.Static | BindingFlags.NonPublic);
                if (begin == null || end == null || capPrefix == null || skillClamp == null || levelBlock == null)
                {
                    RuntimeState.RidingCapPatched = false;
                    RuntimeState.Log("RIDING_CAP_PATCH_FAILED reason=patch-method-not-found");
                    return false;
                }
                harmony.Patch(initialize, prefix: new HarmonyMethod(begin), postfix: new HarmonyMethod(end));
                harmony.Patch(update, prefix: new HarmonyMethod(begin), postfix: new HarmonyMethod(end));
                harmony.Patch(setStat, prefix: new HarmonyMethod(capPrefix));
                harmony.Patch(getSkillValue, postfix: new HarmonyMethod(skillClamp));
                harmony.Patch(changeLevelFromXp, prefix: new HarmonyMethod(levelBlock));
                RuntimeState.RidingCapPatched = true;
                RuntimeState.Log("RIDING_CAP_PATCH_OK harmony=" + harmony.Id
                    + " targets=Agent.InitializeAgentProperties,Agent.UpdateAgentProperties,AgentDrivenProperties.SetStat,Hero.GetSkillValue,HeroDeveloper.ChangeSkillLevelFromXpChange"
                    + " skill_clamp=Hero.GetSkillValue"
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
