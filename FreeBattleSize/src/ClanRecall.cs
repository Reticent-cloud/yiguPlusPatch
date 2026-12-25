using System;
using System.Collections.Generic;
using System.Xml;
using Bannerlord.UIExtenderEx.Attributes;
using Bannerlord.UIExtenderEx.Prefabs2;
using Bannerlord.UIExtenderEx.ViewModels;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.CampaignSystem.Map;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.ViewModelCollection;
using TaleWorlds.CampaignSystem.ViewModelCollection.ClanManagement.Categories;
using TaleWorlds.Core.ViewModelCollection.Information;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace FreeBattleSize
{
    /// <summary>
    /// 一键召回 (recall-all): a button on the clan members page that recalls every
    /// currently recallable family member and companion to the main party in one go.
    ///
    /// It reuses the exact vanilla per-hero path (ClanMembersVM.OnConfirmRecall):
    ///   eligibility - FactionHelper.IsMainClanMemberAvailableForRecall (which
    ///                 covers age, leading a party, battles, prisoner, governor,
    ///                 issue-solving, alleys, ...) plus the vanilla visibility
    ///                 conditions (not the main hero, not already in the main
    ///                 party, not already teleporting);
    ///   action      - TeleportHeroAction.ApplyDelayedTeleportToParty (delayed
    ///                 travel with the vanilla arrival rules).
    /// One confirmation inquiry replaces the per-hero ones; every decision is
    /// logged. Nothing else is touched: no saves, no models, no YiGu types.
    /// </summary>
    internal static class ClanRecall
    {
        // "" when the hero can be recalled, otherwise a short reason token.
        internal static string ClassifyHero(Hero hero, MobileParty mainParty,
            ITeleportationCampaignBehavior teleportation)
        {
            if (hero == null) return "hero-null";
            if (hero == Hero.MainHero) return "main-hero";
            if (mainParty != null && hero.PartyBelongedTo == mainParty) return "already-in-main-party";
            if (teleportation != null)
            {
                bool isGovernor;
                bool isPartyLeader;
                IMapPoint target;
                if (teleportation.GetTargetOfTeleportingHero(hero, out isGovernor, out isPartyLeader, out target))
                {
                    return "already-teleporting";
                }
            }
            TextObject explanation;
            if (!Helpers.FactionHelper.IsMainClanMemberAvailableForRecall(hero, mainParty, out explanation))
            {
                return "not-recallable";
            }
            return "";
        }

        internal static bool IsFeatureUsable()
        {
            return RuntimeState.Enabled && RuntimeState.ClanRecallAllEnabled && Campaign.Current != null
                && Clan.PlayerClan != null && MobileParty.MainParty != null;
        }

        // Family = the clan's alive lords (same list the clan page shows), plus the
        // player's own companions. Returns the number of recallable heroes collected.
        internal static int CollectRecallable(List<Hero> results)
        {
            results.Clear();
            try
            {
                if (!IsFeatureUsable()) return 0;
                Clan clan = Clan.PlayerClan;
                MobileParty mainParty = MobileParty.MainParty;
                ITeleportationCampaignBehavior teleportation =
                    Campaign.Current.GetCampaignBehavior<ITeleportationCampaignBehavior>();
                List<Hero> candidates = new List<Hero>();
                foreach (Hero lord in clan.AliveLords)
                {
                    if (lord != null && !lord.IsDisabled) candidates.Add(lord);
                }
                foreach (Hero companion in clan.Companions)
                {
                    if (companion != null && companion.IsPlayerCompanion && !candidates.Contains(companion))
                    {
                        candidates.Add(companion);
                    }
                }
                foreach (Hero hero in candidates)
                {
                    string reason = ClassifyHero(hero, mainParty, teleportation);
                    if (reason.Length == 0)
                    {
                        results.Add(hero);
                    }
                    else
                    {
                        RuntimeState.Log("RECALL_ALL_SKIP " + RemoteTalk.DescribeHero(hero) + " reason=" + reason);
                    }
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RECALL_ALL_COLLECT_ERROR", ex);
            }
            return results.Count;
        }

        // Re-validates each hero at execution time and applies the vanilla recall.
        internal static int RecallAll(List<Hero> heroes)
        {
            int recalled = 0;
            try
            {
                MobileParty mainParty = MobileParty.MainParty;
                ITeleportationCampaignBehavior teleportation =
                    Campaign.Current == null ? null : Campaign.Current.GetCampaignBehavior<ITeleportationCampaignBehavior>();
                foreach (Hero hero in heroes)
                {
                    try
                    {
                        string reason = ClassifyHero(hero, mainParty, teleportation);
                        if (reason.Length > 0)
                        {
                            RuntimeState.Log("RECALL_ALL_SKIP " + RemoteTalk.DescribeHero(hero) + " reason=" + reason);
                            continue;
                        }
                        TeleportHeroAction.ApplyDelayedTeleportToParty(hero, mainParty);
                        recalled++;
                        RuntimeState.Log("RECALL_ALL_HERO " + RemoteTalk.DescribeHero(hero) + " result=recalled");
                    }
                    catch (Exception ex)
                    {
                        RuntimeState.Log("RECALL_ALL_HERO_ERROR " + RemoteTalk.DescribeHero(hero));
                        RuntimeState.LogException("RECALL_ALL_HERO_ERROR", ex);
                    }
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RECALL_ALL_ERROR", ex);
            }
            return recalled;
        }

        internal static void RecallAllAndRefresh(List<Hero> heroes, ClanMembersVM vm)
        {
            int recalled = RecallAll(heroes);
            RuntimeState.Log("RECALL_ALL_DONE requested=" + heroes.Count + " recalled=" + recalled);
            try
            {
                // Same refresh the vanilla per-hero recall performs.
                if (vm != null) vm.RefreshMembersList();
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RECALL_ALL_REFRESH_ERROR", ex);
            }
        }
    }

    /// <summary>
    /// Adds the 一键召回 button to the clan members page. The movie name
    /// "ClanMembers" and prefab extensions on it are proven by YiGu's own
    /// ClanMembers_Oath insert; the anchor sort row exists in the same document.
    /// </summary>
    [PrefabExtension("ClanMembers", "descendant::ListPanel[@Id='SortButtons']")]
    internal sealed class FbsClanMembersRecallPrefabExtension : PrefabExtensionInsertPatch
    {
        private readonly XmlNode _node = BuildNode();

        public override InsertType Type
        {
            get { return InsertType.Prepend; }
        }

        [PrefabExtensionXmlNode(false)]
        public XmlNode GetPrefabExtension()
        {
            return _node;
        }

        private static XmlNode BuildNode()
        {
            XmlDocument document = new XmlDocument();
            // Same event contract as the encyclopedia button (vanilla pattern):
            // DoNotPassEventsToChildren so the hint child cannot swallow the click,
            // disabled hint widget that still receives hover.
            document.LoadXml(
                "<ButtonWidget Id=\"FbsRecallAllButton\" DoNotPassEventsToChildren=\"true\""
                + " WidthSizePolicy=\"Fixed\" HeightSizePolicy=\"Fixed\""
                + " SuggestedWidth=\"!Clan.Management.LeftTuple.Width\" SuggestedHeight=\"40\""
                + " HorizontalAlignment=\"Left\" MarginLeft=\"4\" MarginTop=\"2\" MarginBottom=\"4\""
                + " Brush=\"Popup.Done.Button.NineGrid\" UpdateChildrenStates=\"true\""
                + " Command.Click=\"ExecuteFbsRecallAll\" IsVisible=\"@FbsRecallAllVisible\">"
                + "<Children>"
                + "<HintWidget DataSource=\"{FbsRecallAllHint}\" WidthSizePolicy=\"StretchToParent\""
                + " HeightSizePolicy=\"StretchToParent\" Command.HoverBegin=\"ExecuteBeginHint\""
                + " Command.HoverEnd=\"ExecuteEndHint\" IsEnabled=\"false\" />"
                + "<TextWidget WidthSizePolicy=\"StretchToParent\" HeightSizePolicy=\"StretchToParent\""
                + " Brush=\"Popup.Button.Text\" Text=\"@FbsRecallAllText\" />"
                + "</Children>"
                + "</ButtonWidget>");
            return document.DocumentElement;
        }
    }

    /// <summary>
    /// View-model mixin for ClanMembersVM: the button's text/hint/visibility and
    /// its click handler, all Fbs-prefixed.
    /// </summary>
    [ViewModelMixin("RefreshValues")]
    internal sealed class FbsClanMembersRecallMixin : BaseViewModelMixin<ClanMembersVM>
    {
        private bool _visible;
        private string _text = "";
        private HintViewModel _hint;

        public FbsClanMembersRecallMixin(ClanMembersVM vm)
            : base(vm)
        {
            _hint = new HintViewModel();
            OnRefresh();
        }

        [DataSourceProperty]
        public bool FbsRecallAllVisible
        {
            get { return _visible; }
            set { SetField<bool>(ref _visible, value, "FbsRecallAllVisible"); }
        }

        [DataSourceProperty]
        public string FbsRecallAllText
        {
            get { return _text; }
            set { SetField<string>(ref _text, value, "FbsRecallAllText"); }
        }

        [DataSourceProperty]
        public HintViewModel FbsRecallAllHint
        {
            get { return _hint; }
            set { SetField<HintViewModel>(ref _hint, value, "FbsRecallAllHint"); }
        }

        public override void OnRefresh()
        {
            FbsRecallAllVisible = RuntimeState.Enabled && RuntimeState.ClanRecallAllEnabled;
            FbsRecallAllText = "一键召回成员";
            FbsRecallAllHint = new HintViewModel(new TextObject(
                "一键召回：把当前可召回的家族成员与同伴全部召回主部队（等同逐个点击各自的召回按钮）。"
                + "带队、被俘、出征、执行任务中、正在赶路的成员会被自动跳过；点击后需确认一次。", null), null);
        }

        [DataSourceMethod]
        public void ExecuteFbsRecallAll()
        {
            // Logged first so a missing line proves the click never arrived.
            try
            {
                RuntimeState.Log("RECALL_ALL_CLICK enabled="
                    + (RuntimeState.ClanRecallAllEnabled ? "true" : "false"));
                if (!ClanRecall.IsFeatureUsable())
                {
                    RuntimeState.Log("RECALL_ALL_REQUEST_IGNORED reason=feature-unavailable");
                    return;
                }
                TextObject disabledReason;
                if (!CampaignUIHelper.GetMapScreenActionIsEnabledWithReason(out disabledReason))
                {
                    RuntimeState.Log("RECALL_ALL_REQUEST_IGNORED reason=map-action-unavailable detail="
                        + (disabledReason != null ? disabledReason.ToString() : ""));
                    return;
                }
                List<Hero> heroes = new List<Hero>();
                int count = ClanRecall.CollectRecallable(heroes);
                RuntimeState.Log("RECALL_ALL_REQUEST source=clan-members recallable=" + count);
                if (count <= 0)
                {
                    InformationManager.ShowInquiry(new InquiryData(
                        titleText: "一键召回",
                        text: "当前没有可召回的家族成员或同伴。",
                        isAffirmativeOptionShown: true,
                        isNegativeOptionShown: false,
                        affirmativeText: "确定",
                        negativeText: "",
                        affirmativeAction: null,
                        negativeAction: null));
                    return;
                }
                ClanMembersVM vm = ViewModel;
                List<Hero> targets = heroes;
                InformationManager.ShowInquiry(new InquiryData(
                    titleText: "一键召回",
                    text: "共 " + count + " 名家族成员/同伴当前可召回，是否全部召回到主部队？（将按各自行程陆续抵达）",
                    isAffirmativeOptionShown: true,
                    isNegativeOptionShown: true,
                    affirmativeText: "全部召回",
                    negativeText: "取消",
                    affirmativeAction: delegate { ClanRecall.RecallAllAndRefresh(targets, vm); },
                    negativeAction: null));
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RECALL_ALL_CLICK_ERROR", ex);
            }
        }
    }
}
