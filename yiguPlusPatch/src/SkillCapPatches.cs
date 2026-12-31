using System;
using System.Collections.Generic;
using System.Reflection;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.ComponentInterfaces;
using TaleWorlds.CampaignSystem.ViewModelCollection;
using TaleWorlds.CampaignSystem.ViewModelCollection.CharacterDeveloper;
using TaleWorlds.Core;
using TaleWorlds.Core.ViewModelCollection.Information;
using TaleWorlds.Localization;

namespace yiguPlusPatch
{
    /// <summary>
    /// Optional player-only skill cap lift.
    ///
    /// v0.2.4 patched DefaultCharacterDevelopmentModel.CalculateLearningLimit, a
    /// GameModel hook that Yigu's HarmonyTargetGuard protects: the guard removed
    /// the foreign postfix at runtime. This version keeps the vanilla model
    /// untouched and hooks points that the guard does not own:
    ///   HeroDeveloper.GetFocusFactor            gameplay learning rate (AddSkillXp)
    ///   SkillVM.RefreshWithCurrentValues        character sheet numbers
    ///   CampaignUIHelper.GetLearningRateTooltip / GetLearningLimitTooltip
    ///
    /// The vanilla learning-rate formula adds -1 - 0.1 * (value - limit) once the
    /// skill value is above the rounded learning limit. For the main hero only,
    /// while that rounded vanilla limit is below the engine skill table size
    /// (1024), the postfix samples the same model at the rounded limit instead.
    /// The result equals playing with a 1024 learning limit as long as the actual
    /// skill value is inside the engine table (<= 1024); the model's own formula,
    /// perks and the Yigu constellation scaling still run. Nothing here writes a
    /// save or edits a game assembly on disk.
    /// </summary>
    internal static class SkillCapPatches
    {
        internal const int EngineSkillTableSize = 1024;
        private static readonly TextObject SkillCapEffectText = new TextObject("{=fbsPlayerSkillCap}yiguPlusPatch 技能上限");
        private static readonly TextObject LearningRateLabel = new TextObject("{=q1J4a8rr}Learning Rate");
        private static readonly TextObject LearningLimitLabel = new TextObject("{=YT9giTet}Learning Limit");
        private static FieldInfo _heroItemField;
        // CharacterDeveloperHeroItemVM owns its own PropertyOwner<CharacterAttribute>
        // (not Hero.CharacterAttributes), so the sheet refresh records which attribute
        // owner belongs to the main hero for the tooltip hooks.
        private static object _mainHeroSheetAttributes;

        // Skill value at which the learning rate should be sampled: the rounded
        // vanilla limit for an over-limit main hero inside the engine table,
        // otherwise the actual value (vanilla behaviour).
        internal static int RateSkillValue(int skillValue, int roundedVanillaLimit)
        {
            if (skillValue > roundedVanillaLimit && skillValue <= EngineSkillTableSize)
            {
                return roundedVanillaLimit;
            }
            return skillValue;
        }

        // The cap shown on the main hero's character sheet.
        internal static int EffectiveLearningLimit(int roundedVanillaLimit)
        {
            return roundedVanillaLimit < EngineSkillTableSize ? EngineSkillTableSize : roundedVanillaLimit;
        }

        private static bool IsActive()
        {
            return RuntimeState.Enabled && RuntimeState.SkillCapEnabled && RuntimeState.SkillCapPatched
                && Campaign.Current != null;
        }

        private static Hero GetAffectedHero(IReadOnlyPropertyOwner<CharacterAttribute> characterAttributes, SkillObject skill)
        {
            if (!IsActive() || characterAttributes == null || skill == null)
            {
                return null;
            }
            Hero mainHero = Hero.MainHero;
            if (mainHero == null)
            {
                return null;
            }
            if (!ReferenceEquals(characterAttributes, mainHero.CharacterAttributes)
                && !ReferenceEquals(characterAttributes, _mainHeroSheetAttributes))
            {
                // Companions, vassals, notables and AI heroes keep vanilla behaviour.
                return null;
            }
            return mainHero;
        }

        // Postfix for HeroDeveloper.GetFocusFactor(SkillObject). AddSkillXp calls
        // GetFocusFactor once and multiplies raw xp by the returned rate.
        internal static void GetFocusFactorPostfix(HeroDeveloper __instance, SkillObject skill, ref float __result)
        {
            try
            {
                if (__instance == null || skill == null)
                {
                    return;
                }
                Hero hero = __instance.Hero;
                if (hero == null || !ReferenceEquals(hero, Hero.MainHero))
                {
                    return;
                }
                // v0.2.14 riding hard cap: no Riding experience past the cap, no
                // matter whether the skill learning lift is enabled. hero.GetSkillValue
                // already returns the clamped value (RidingCapPatches postfix).
                if (RuntimeState.Enabled && RuntimeState.RidingCapEnabled
                    && ReferenceEquals(skill, DefaultSkills.Riding)
                    && RidingCapPatches.RidingXpStopped(hero.GetSkillValue(skill), RuntimeState.RidingCap))
                {
                    __result = 0f;
                    return;
                }
                if (!IsActive())
                {
                    return;
                }
                CharacterDevelopmentModel model = Campaign.Current.Models.CharacterDevelopmentModel;
                if (model == null)
                {
                    return;
                }
                int focusValue = __instance.GetFocus(skill);
                int skillValue = hero.GetSkillValue(skill);
                int roundedLimit = TaleWorlds.Library.MathF.Round(
                    model.CalculateLearningLimit(hero.CharacterAttributes, focusValue, skill).ResultNumber);
                int rateSkillValue = RateSkillValue(skillValue, roundedLimit);
                if (rateSkillValue == skillValue)
                {
                    return;
                }
                __result = model.CalculateLearningRate(hero.CharacterAttributes, focusValue, rateSkillValue, skill).ResultNumber;
            }
            catch (Exception ex)
            {
                // A failed diagnostic or model call must never break skill learning.
                RuntimeState.LogException("SKILL_CAP_PATCH_ERROR", ex);
            }
        }

        // Postfix for SkillVM.RefreshWithCurrentValues(): keep the character-sheet
        // learning rate and limit consistent with the gameplay hook above.
        internal static void RefreshWithCurrentValuesPostfix(SkillVM __instance)
        {
            try
            {
                if (!IsActive() || __instance == null)
                {
                    return;
                }
                FieldInfo field = _heroItemField;
                if (field == null)
                {
                    field = AccessTools.Field(typeof(SkillVM), "_heroItem");
                    _heroItemField = field;
                }
                CharacterDeveloperHeroItemVM heroItem = field == null ? null : field.GetValue(__instance) as CharacterDeveloperHeroItemVM;
                if (heroItem == null)
                {
                    return;
                }
                Hero hero = heroItem.Hero;
                SkillObject skill = __instance.Skill;
                if (hero == null || skill == null || !ReferenceEquals(hero, Hero.MainHero))
                {
                    return;
                }
                _mainHeroSheetAttributes = heroItem.CharacterAttributes;
                CharacterDevelopmentModel model = Campaign.Current.Models.CharacterDevelopmentModel;
                if (model == null)
                {
                    return;
                }
                int focusValue = __instance.CurrentFocusLevel;
                int skillValue = hero.GetSkillValue(skill);
                int roundedLimit = TaleWorlds.Library.MathF.Round(
                    model.CalculateLearningLimit(heroItem.CharacterAttributes, focusValue, skill).ResultNumber);
                __instance.FullLearningRateLevel = EffectiveLearningLimit(roundedLimit);
                int rateSkillValue = RateSkillValue(skillValue, roundedLimit);
                if (rateSkillValue == skillValue)
                {
                    return;
                }
                // Sample with Hero.CharacterAttributes so the Yigu constellation
                // multiplier recognises the main hero exactly as in gameplay.
                float rate = model.CalculateLearningRate(hero.CharacterAttributes, focusValue, rateSkillValue, skill).ResultNumber;
                __instance.LearningRate = rate;
                __instance.CanLearnSkill = Math.Round(rate, 2) > 0.0;
                GameTexts.SetVariable("COUNT", rate.ToString("0.00"));
                __instance.CurrentLearningRateText = GameTexts.FindText("str_learning_rate_COUNT").ToString();
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("SKILL_CAP_UI_PATCH_ERROR", ex);
            }
        }

        // Postfix for CampaignUIHelper.GetLearningRateTooltip: rebuild the tooltip
        // from the model at the effective skill value so the explanation lines and
        // the total match the learning rate that gameplay actually uses.
        internal static void GetLearningRateTooltipPostfix(IReadOnlyPropertyOwner<CharacterAttribute> characterAttributes,
            int focusValue, int skillValue, SkillObject skill, ref List<TooltipProperty> __result)
        {
            try
            {
                Hero hero = GetAffectedHero(characterAttributes, skill);
                if (hero == null)
                {
                    return;
                }
                CharacterDevelopmentModel model = Campaign.Current.Models.CharacterDevelopmentModel;
                if (model == null)
                {
                    return;
                }
                int roundedLimit = TaleWorlds.Library.MathF.Round(
                    model.CalculateLearningLimit(hero.CharacterAttributes, focusValue, skill).ResultNumber);
                int rateSkillValue = RateSkillValue(skillValue, roundedLimit);
                if (rateSkillValue == skillValue)
                {
                    return;
                }
                ExplainedNumber adjusted = model.CalculateLearningRate(hero.CharacterAttributes, focusValue, rateSkillValue, skill, true);
                __result = CampaignUIHelper.GetTooltipForAccumulatingPropertyWithResult(
                    LearningRateLabel.ToString(), adjusted.ResultNumber, ref adjusted);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("SKILL_CAP_UI_PATCH_ERROR", ex);
            }
        }

        // Postfix for CampaignUIHelper.GetLearningLimitTooltip: show the raised limit
        // and add the same explanation line the v0.2.4 limit override used to add.
        internal static void GetLearningLimitTooltipPostfix(IReadOnlyPropertyOwner<CharacterAttribute> characterAttributes,
            int focusValue, SkillObject skill, ref List<TooltipProperty> __result)
        {
            try
            {
                Hero hero = GetAffectedHero(characterAttributes, skill);
                if (hero == null)
                {
                    return;
                }
                CharacterDevelopmentModel model = Campaign.Current.Models.CharacterDevelopmentModel;
                if (model == null)
                {
                    return;
                }
                ExplainedNumber adjusted = model.CalculateLearningLimit(hero.CharacterAttributes, focusValue, skill, true);
                RaiseLearningLimit(ref adjusted, EngineSkillTableSize, SkillCapEffectText);
                __result = CampaignUIHelper.GetTooltipForAccumulatingPropertyWithResult(
                    LearningLimitLabel.ToString(), adjusted.ResultNumber, ref adjusted);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("SKILL_CAP_UI_PATCH_ERROR", ex);
            }
        }

        // Pure value adjustment kept separate so the limit arithmetic can be checked
        // offline with a real ExplainedNumber, without a running campaign.
        internal static void RaiseLearningLimit(ref ExplainedNumber result, float limit, TextObject description)
        {
            float current = result.ResultNumber;
            if (current < limit)
            {
                result.Add(limit - current, description);
            }
        }

        internal static void Reset()
        {
            _mainHeroSheetAttributes = null;
            _heroItemField = null;
        }

        internal static bool TryInstall(Harmony harmony)
        {
            try
            {
                _mainHeroSheetAttributes = null;
                MethodInfo target = AccessTools.Method(typeof(HeroDeveloper), "GetFocusFactor", new[] { typeof(SkillObject) });
                if (target == null)
                {
                    RuntimeState.SkillCapPatched = false;
                    RuntimeState.Log("SKILL_CAP_PATCH_FAILED reason=method-not-found target=HeroDeveloper.GetFocusFactor");
                    return false;
                }
                MethodInfo postfix = typeof(SkillCapPatches).GetMethod("GetFocusFactorPostfix",
                    BindingFlags.Static | BindingFlags.NonPublic);
                harmony.Patch(target, postfix: new HarmonyMethod(postfix));
                RuntimeState.SkillCapPatched = true;
                RuntimeState.Log("SKILL_CAP_PATCH_OK harmony=" + RuntimeState.HarmonyId
                    + " method=HeroDeveloper.GetFocusFactor"
                    + " max=" + EngineSkillTableSize
                    + " scope=main-hero-only enabled=" + RuntimeState.SkillCapEnabled);

                // Presentation hooks are optional and independently fail-soft: a
                // missing or failing UI hook never disables the gameplay lift.
                InstallUiHook(harmony, typeof(SkillVM), "RefreshWithCurrentValues", Type.EmptyTypes,
                    "RefreshWithCurrentValuesPostfix", "SkillVM.RefreshWithCurrentValues");
                InstallUiHook(harmony, typeof(CampaignUIHelper), "GetLearningRateTooltip",
                    new[] { typeof(IReadOnlyPropertyOwner<CharacterAttribute>), typeof(int), typeof(int), typeof(SkillObject) },
                    "GetLearningRateTooltipPostfix", "CampaignUIHelper.GetLearningRateTooltip");
                InstallUiHook(harmony, typeof(CampaignUIHelper), "GetLearningLimitTooltip",
                    new[] { typeof(IReadOnlyPropertyOwner<CharacterAttribute>), typeof(int), typeof(SkillObject) },
                    "GetLearningLimitTooltipPostfix", "CampaignUIHelper.GetLearningLimitTooltip");
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.SkillCapPatched = false;
                RuntimeState.LogException("SKILL_CAP_PATCH_FAILED", ex);
                return false;
            }
        }

        private static void InstallUiHook(Harmony harmony, Type declaringType, string methodName, Type[] parameterTypes,
            string postfixName, string logTarget)
        {
            try
            {
                MethodInfo target = AccessTools.Method(declaringType, methodName, parameterTypes);
                if (target == null)
                {
                    RuntimeState.Log("SKILL_CAP_UI_PATCH_FAILED target=" + logTarget + " reason=method-not-found");
                    return;
                }
                MethodInfo postfix = typeof(SkillCapPatches).GetMethod(postfixName,
                    BindingFlags.Static | BindingFlags.NonPublic);
                if (postfix == null)
                {
                    RuntimeState.Log("SKILL_CAP_UI_PATCH_FAILED target=" + logTarget + " reason=postfix-not-found");
                    return;
                }
                harmony.Patch(target, postfix: new HarmonyMethod(postfix));
                RuntimeState.Log("SKILL_CAP_UI_PATCH_OK target=" + logTarget);
            }
            catch (Exception ex)
            {
                RuntimeState.Log("SKILL_CAP_UI_PATCH_FAILED target=" + logTarget
                    + " exception=" + ex.GetType().FullName + " message=" + ex.Message);
            }
        }
    }
}
