using System;
using System.Reflection;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.GameComponents;
using TaleWorlds.Core;
using TaleWorlds.Localization;

namespace FreeBattleSize
{
    /// <summary>
    /// Optional player-only skill cap lift. DefaultCharacterDevelopmentModel gives
    /// the main hero a learning limit of at most a few hundred points; once the
    /// skill value is over that limit CalculateLearningRate adds a negative factor
    /// that drives the learning rate to zero. Raising only the main hero's learning
    /// limit to the engine's skill table size (1024) keeps the vanilla learning-rate
    /// formula positive all the way up, so experience still accumulates and levels
    /// continue to increase (up to the engine's own 1023 maximum).
    /// Nothing here touches a save: the vanilla model reads the attributes and
    /// returns a value, and this postfix only edits that returned value in memory.
    /// </summary>
    internal static class SkillCapPatches
    {
        internal const int EngineSkillTableSize = 1024;
        private static readonly TextObject SkillCapEffectText = new TextObject("{=fbsPlayerSkillCap}FreeBattleSize 技能上限");

        // Postfix for DefaultCharacterDevelopmentModel.CalculateLearningLimit.
        internal static void CalculateLearningLimitPostfix(ref ExplainedNumber __result,
            IReadOnlyPropertyOwner<CharacterAttribute> characterAttributes)
        {
            try
            {
                if (!RuntimeState.Enabled || !RuntimeState.SkillCapEnabled || !RuntimeState.SkillCapPatched)
                {
                    return;
                }
                if (Campaign.Current == null)
                {
                    return;
                }
                Hero mainHero = Hero.MainHero;
                if (mainHero == null)
                {
                    return;
                }
                if (!ReferenceEquals(characterAttributes, mainHero.CharacterAttributes))
                {
                    // Companions, vassals, notables and AI heroes keep the vanilla limit.
                    return;
                }
                float limit = EngineSkillTableSize;
                RaiseLearningLimit(ref __result, limit, SkillCapEffectText);
            }
            catch (Exception ex)
            {
                // A failed diagnostic or model call must never break skill learning.
                RuntimeState.LogException("SKILL_CAP_PATCH_ERROR", ex);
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

        internal static bool TryInstall(Harmony harmony)
        {
            try
            {
                MethodInfo target = AccessTools.Method(typeof(DefaultCharacterDevelopmentModel),
                    "CalculateLearningLimit",
                    new[] { typeof(IReadOnlyPropertyOwner<CharacterAttribute>), typeof(int), typeof(SkillObject), typeof(bool) });
                if (target == null)
                {
                    RuntimeState.SkillCapPatched = false;
                    RuntimeState.Log("SKILL_CAP_PATCH_FAILED reason=method-not-found");
                    return false;
                }
                MethodInfo postfix = typeof(SkillCapPatches).GetMethod("CalculateLearningLimitPostfix",
                    BindingFlags.Static | BindingFlags.NonPublic);
                harmony.Patch(target, postfix: new HarmonyMethod(postfix));
                RuntimeState.SkillCapPatched = true;
                RuntimeState.Log("SKILL_CAP_PATCH_OK harmony=" + RuntimeState.HarmonyId
                    + " method=DefaultCharacterDevelopmentModel.CalculateLearningLimit"
                    + " max=" + EngineSkillTableSize
                    + " scope=main-hero-only enabled=" + RuntimeState.SkillCapEnabled);
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.SkillCapPatched = false;
                RuntimeState.LogException("SKILL_CAP_PATCH_FAILED", ex);
                return false;
            }
        }
    }
}
