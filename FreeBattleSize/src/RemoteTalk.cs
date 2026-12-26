using System;
using System.Xml;
using Bannerlord.UIExtenderEx;
using Bannerlord.UIExtenderEx.Attributes;
using Bannerlord.UIExtenderEx.Prefabs2;
using Bannerlord.UIExtenderEx.ViewModels;
using SandBox.View.Map;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Conversation;
using TaleWorlds.CampaignSystem.Encounters;
using TaleWorlds.CampaignSystem.GameState;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.ViewModelCollection.Encyclopedia.Pages;
using TaleWorlds.Core;
using TaleWorlds.Core.ViewModelCollection.Information;
using TaleWorlds.Library;
using TaleWorlds.Localization;
using TaleWorlds.MountAndBlade;
using TaleWorlds.ScreenSystem;

namespace FreeBattleSize
{
    /// <summary>
    /// 飞鸽传书 (remote letter): a button on the encyclopedia hero page that opens
    /// a normal map conversation with that hero from anywhere on the campaign map.
    ///
    /// Fail-safe contract:
    ///  - the click handler only validates and queues a request; it never touches
    ///    screens or conversations directly;
    ///  - a campaign behavior drains the queue on a later campaign tick, closing the
    ///    encyclopedia first and opening the conversation only when the exact same
    ///    "map conversation released" guard conditions used by YiGu's own proactive
    ///    dialog scheduler are all true;
    ///  - any invalid state, exception or timeout cancels the request with a log
    ///    line and leaves the vanilla/YiGu game flow untouched;
    ///  - all identifiers are Fbs-prefixed so nothing collides with YiGu's own
    ///    encyclopedia mixin/prefab names.
    /// </summary>
    internal static class RemoteTalk
    {
        // A request that cannot open within this many wall-clock seconds is dropped.
        // The timer only runs while campaign ticks are flowing, so a long pause in
        // the menu simply cancels quietly instead of opening at a surprising time.
        internal const double PendingTimeoutSeconds = 30.0;

        private static Hero _pendingHero;
        private static string _pendingSource = "";
        private static DateTime _pendingSinceUtc = DateTime.MinValue;

        internal static bool HasPendingRequest
        {
            get { return _pendingHero != null; }
        }

        internal static string DescribeHero(Hero hero)
        {
            if (hero == null) return "hero=null";
            string name = "?";
            try
            {
                if (hero.Name != null) name = hero.Name.ToString();
            }
            catch
            {
                name = "?";
            }
            return "hero=" + hero.StringId + " name=" + name;
        }

        // Returns "" when the hero can receive a remote letter, otherwise a short
        // reason token used in logs and in the button hint.
        internal static string GetHeroIneligibility(Hero hero)
        {
            if (hero == null) return "hero-null";
            if (hero.CharacterObject == null) return "character-null";
            if (hero == Hero.MainHero) return "main-hero";
            if (hero.IsDead) return "not-alive";
            if (hero.IsDisabled) return "disabled";
            if (hero.IsPrisoner) return "prisoner";
            if (hero.IsFugitive) return "fugitive";
            return "";
        }

        internal static bool IsHeroTalkEligible(Hero hero)
        {
            return GetHeroIneligibility(hero).Length == 0;
        }

        // Mirrors YiGu's TKProactiveConversationSchedulerBehavior.IsMapConversationReleased
        // locally (no YiGu type dependency) so a conversation is only started while the
        // campaign map is completely idle. Every access is null-checked.
        internal static bool IsMapConversationReleased()
        {
            try
            {
                Campaign campaign = Campaign.Current;
                if (campaign == null) return false;
                MapScreen screen = MapScreen.Instance;
                Game game = Game.Current;
                GameState activeState = (game != null && game.GameStateManager != null)
                    ? game.GameStateManager.ActiveState
                    : null;
                if (!(activeState is MapState)) return false;
                if (Mission.Current != null) return false;
                if (CampaignMission.Current != null) return false;
                if (screen == null) return false;
                if (!object.ReferenceEquals(ScreenManager.TopScreen, screen)) return false;
                if (!screen.IsReady) return false;
                ConversationManager conversation = campaign.ConversationManager;
                if (conversation == null) return false;
                if (conversation.IsConversationInProgress) return false;
                if (conversation.IsConversationFlowActive) return false;
                if (conversation.ConversationAgents != null && conversation.ConversationAgents.Count > 0) return false;
                MapConversationView conversationView = screen.GetMapView<MapConversationView>();
                if (conversationView != null && conversationView.IsConversationActive) return false;
                if (PlayerEncounter.Current != null) return false;
                MobileParty mainParty = MobileParty.MainParty;
                if (mainParty != null && mainParty.MapEvent != null) return false;
                if (mainParty != null && mainParty.SiegeEvent != null) return false;
                if (mainParty != null && mainParty.BesiegedSettlement != null) return false;
                Hero mainHero = Hero.MainHero;
                if (mainHero == null || mainHero.IsPrisoner) return false;
                if (campaign.CurrentMenuContext != null) return false;
                SaveHandler saveHandler = campaign.SaveHandler;
                if (saveHandler != null && saveHandler.IsSaving) return false;
                if (campaign.TimeControlModeLock) return false;
                if (screen.IsEscapeMenuOpened) return false;
                MapEncyclopediaView encyclopedia = screen.EncyclopediaScreenManager;
                if (encyclopedia != null && encyclopedia.IsEncyclopediaOpen) return false;
                if (screen.IsInArmyManagement) return false;
                if (screen.IsInTownManagement) return false;
                if (screen.IsInRecruitment) return false;
                if (screen.IsInCampaignOptions) return false;
                if (screen.IsMarriageOfferPopupActive) return false;
                if (screen.IsHeirSelectionPopupActive) return false;
                if (screen.IsMapIncidentActive) return false;
                if (screen.IsOverlayContextMenuEnabled) return false;
                if (InformationManager.IsAnyInquiryActive()) return false;
                return MBInformationManager.GetIsAnySceneNotificationActive() != true;
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("REMOTE_TALK_GUARD_ERROR", ex);
                return false;
            }
        }

        // Called from the encyclopedia button. Validation and queueing only.
        internal static void RequestTalk(Hero hero, string source)
        {
            try
            {
                if (!RuntimeState.EncyclopediaRemoteTalkEnabled)
                {
                    RuntimeState.Log("REMOTE_TALK_REQUEST_IGNORED source=" + source + " reason=config-disabled");
                    return;
                }
                string ineligible = GetHeroIneligibility(hero);
                if (ineligible.Length > 0)
                {
                    RuntimeState.Log("REMOTE_TALK_REQUEST_IGNORED source=" + source + " " + DescribeHero(hero)
                        + " reason=" + ineligible);
                    return;
                }
                _pendingHero = hero;
                _pendingSource = source;
                _pendingSinceUtc = DateTime.UtcNow;
                RuntimeState.Log("REMOTE_TALK_REQUEST source=" + source + " " + DescribeHero(hero)
                    + " queued=true timeout_seconds=" + PendingTimeoutSeconds.ToString("F0"));
            }
            catch (Exception ex)
            {
                _pendingHero = null;
                RuntimeState.LogException("REMOTE_TALK_REQUEST_ERROR", ex);
            }
        }

        internal static void CancelPending(string reason)
        {
            Hero hero = _pendingHero;
            _pendingHero = null;
            if (hero != null)
            {
                RuntimeState.Log("REMOTE_TALK_CANCELLED source=" + _pendingSource + " " + DescribeHero(hero)
                    + " reason=" + reason);
            }
        }

        // Clears without logging: campaign restarts and module unload must stay quiet.
        internal static void ClearAll()
        {
            _pendingHero = null;
            _pendingSource = "";
            _pendingSinceUtc = DateTime.MinValue;
        }

        // Drained on every campaign tick by FbsRemoteTalkCampaignBehavior.
        internal static void Tick(float dt)
        {
            if (_pendingHero == null) return;
            try
            {
                if (!RuntimeState.EncyclopediaRemoteTalkEnabled)
                {
                    CancelPending("config-disabled");
                    return;
                }
                Hero hero = _pendingHero;
                string ineligible = GetHeroIneligibility(hero);
                if (ineligible.Length > 0)
                {
                    CancelPending("hero-" + ineligible);
                    return;
                }
                double ageSeconds = (DateTime.UtcNow - _pendingSinceUtc).TotalSeconds;
                if (ageSeconds > PendingTimeoutSeconds)
                {
                    CancelPending("timeout");
                    return;
                }
                MapScreen screen = MapScreen.Instance;
                if (screen == null) return; // not on the map yet; retry until timeout
                MapEncyclopediaView encyclopedia = screen.EncyclopediaScreenManager;
                if (encyclopedia != null && encyclopedia.IsEncyclopediaOpen)
                {
                    // Close the encyclopedia from a tick, outside the VM command
                    // stack, then reopen the conversation on a later tick.
                    try
                    {
                        encyclopedia.CloseEncyclopedia();
                        RuntimeState.Log("REMOTE_TALK_ENCYCLOPEDIA_CLOSED source=" + _pendingSource
                            + " " + DescribeHero(hero));
                    }
                    catch (Exception ex)
                    {
                        CancelPending("encyclopedia-close-failed");
                        RuntimeState.LogException("REMOTE_TALK_ENCYCLOPEDIA_CLOSE_ERROR", ex);
                    }
                    return;
                }
                if (!IsMapConversationReleased()) return; // busy UI; retry until timeout
                OpenConversation(hero);
            }
            catch (Exception ex)
            {
                Hero hero = _pendingHero;
                _pendingHero = null;
                RuntimeState.Log("REMOTE_TALK_TICK_ERROR " + DescribeHero(hero));
                RuntimeState.LogException("REMOTE_TALK_TICK_ERROR", ex);
            }
        }

        private static void OpenConversation(Hero hero)
        {
            string source = _pendingSource;
            _pendingHero = null;
            try
            {
                ConversationCharacterData playerData = new ConversationCharacterData(
                    CharacterObject.PlayerCharacter, null, false, false, false, false, false, false);
                ConversationCharacterData heroData = new ConversationCharacterData(
                    hero.CharacterObject, null, false, false, false, false, false, false);
                RuntimeState.Log("REMOTE_TALK_OPEN source=" + source + " " + DescribeHero(hero)
                    + " via=CampaignMapConversation.OpenConversation");
                CampaignMapConversation.OpenConversation(playerData, heroData);
            }
            catch (Exception ex)
            {
                RuntimeState.Log("REMOTE_TALK_OPEN_FAILED source=" + source + " " + DescribeHero(hero));
                RuntimeState.LogException("REMOTE_TALK_OPEN_FAILED", ex);
            }
        }
    }

    /// <summary>
    /// Adds one listener to CampaignEvents.TickEvent and drains the remote-talk
    /// queue from it. Registered through InitializeGameStarter on campaign start.
    /// </summary>
    public sealed class FbsRemoteTalkCampaignBehavior : CampaignBehaviorBase
    {
        public override void RegisterEvents()
        {
            RemoteTalk.ClearAll();
            CampaignEvents.TickEvent.AddNonSerializedListener(this, new Action<float>(OnTick));
            RuntimeState.Log("REMOTE_TALK_BEHAVIOR_READY");
        }

        public override void SyncData(IDataStore dataStore)
        {
        }

        private void OnTick(float dt)
        {
            RemoteTalk.Tick(dt);
        }
    }

    /// <summary>
    /// Adds the 飞鸽传书 button to the encyclopedia hero page. The same patch is
    /// registered for both hero-page movie names ("EncyclopediaHeroPage" is the
    /// vanilla movie; "YiguEncyclopediaHeroPage" is YiGu's override prefab) and the
    /// anchor TextWidget exists in both documents, so the button shows regardless
    /// of which one backs the page.
    /// </summary>
    [PrefabExtension("EncyclopediaHeroPage", "descendant::TextWidget[@Text='@SkillsText']")]
    [PrefabExtension("YiguEncyclopediaHeroPage", "descendant::TextWidget[@Text='@SkillsText']")]
    internal sealed class FbsEncyclopediaHeroPageRemoteTalkPrefabExtension : PrefabExtensionInsertPatch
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
            // Event contract copied from every vanilla clickable button that carries
            // a hover hint (280 prefabs use this exact combination): the button must
            // set DoNotPassEventsToChildren so children cannot swallow the click, and
            // the HintWidget must be disabled so it never participates in input
            // routing while still receiving hover for the tooltip.
            document.LoadXml(
                "<ButtonWidget Id=\"FbsRemoteTalkButton\" DoNotPassEventsToChildren=\"true\""
                + " WidthSizePolicy=\"Fixed\" HeightSizePolicy=\"Fixed\""
                + " SuggestedWidth=\"170\" SuggestedHeight=\"44\" HorizontalAlignment=\"Center\""
                + " VerticalAlignment=\"Center\" MarginTop=\"8\" Brush=\"Popup.Done.Button.NineGrid\""
                + " UpdateChildrenStates=\"true\" Command.Click=\"ExecuteFbsRemoteTalk\""
                + " IsVisible=\"@FbsRemoteTalkVisible\" IsEnabled=\"@FbsRemoteTalkEnabled\">"
                + "<Children>"
                + "<HintWidget DataSource=\"{FbsRemoteTalkHint}\" WidthSizePolicy=\"StretchToParent\""
                + " HeightSizePolicy=\"StretchToParent\" Command.HoverBegin=\"ExecuteBeginHint\""
                + " Command.HoverEnd=\"ExecuteEndHint\" IsEnabled=\"false\" />"
                + "<TextWidget WidthSizePolicy=\"StretchToParent\" HeightSizePolicy=\"StretchToParent\""
                + " Brush=\"Popup.Button.Text\" Text=\"@FbsRemoteTalkText\" />"
                + "</Children>"
                + "</ButtonWidget>");
            return document.DocumentElement;
        }
    }

    /// <summary>
    /// View-model mixin for EncyclopediaHeroPageVM: exposes the button's
    /// visibility/enabled/text/hint and its click handler, all Fbs-prefixed so
    /// YiGu's own hero-page mixin members stay untouched.
    /// </summary>
    [ViewModelMixin("RefreshValues")]
    internal sealed class FbsEncyclopediaHeroPageRemoteTalkMixin : BaseViewModelMixin<EncyclopediaHeroPageVM>
    {
        private Hero _hero;
        private bool _visible;
        private bool _enabled;
        private string _text = "";
        private HintViewModel _hint;

        public FbsEncyclopediaHeroPageRemoteTalkMixin(EncyclopediaHeroPageVM vm)
            : base(vm)
        {
            _hero = vm.Obj as Hero;
            _hint = new HintViewModel();
            OnRefresh();
        }

        [DataSourceProperty]
        public bool FbsRemoteTalkVisible
        {
            get { return _visible; }
            set { SetField<bool>(ref _visible, value, "FbsRemoteTalkVisible"); }
        }

        [DataSourceProperty]
        public bool FbsRemoteTalkEnabled
        {
            get { return _enabled; }
            set { SetField<bool>(ref _enabled, value, "FbsRemoteTalkEnabled"); }
        }

        [DataSourceProperty]
        public string FbsRemoteTalkText
        {
            get { return _text; }
            set { SetField<string>(ref _text, value, "FbsRemoteTalkText"); }
        }

        [DataSourceProperty]
        public HintViewModel FbsRemoteTalkHint
        {
            get { return _hint; }
            set { SetField<HintViewModel>(ref _hint, value, "FbsRemoteTalkHint"); }
        }

        public override void OnRefresh()
        {
            string ineligible = RemoteTalk.GetHeroIneligibility(_hero);
            bool featureOn = RuntimeState.EncyclopediaRemoteTalkEnabled;
            FbsRemoteTalkVisible = featureOn && _hero != null;
            FbsRemoteTalkEnabled = featureOn && ineligible.Length == 0;
            FbsRemoteTalkText = "飞鸽传书";
            string hintText;
            if (!featureOn)
            {
                hintText = "飞鸽传书功能已关闭（MCM 或 config.txt 的 encyclopedia_remote_talk_enabled）。";
            }
            else if (ineligible.Length == 0)
            {
                hintText = "飞鸽传书：关闭百科后与该人物远程对话。";
            }
            else if (ineligible == "not-alive" || ineligible == "disabled")
            {
                hintText = "对方已不在人世，无法接收飞鸽传书。";
            }
            else if (ineligible == "prisoner" || ineligible == "fugitive")
            {
                hintText = "对方正被俘或在逃，无法接收飞鸽传书。";
            }
            else
            {
                hintText = "对方当前无法接收飞鸽传书。";
            }
            FbsRemoteTalkHint = new HintViewModel(new TextObject(hintText, null), null);
        }

        [DataSourceMethod]
        public void ExecuteFbsRemoteTalk()
        {
            // Logged before any validation so a missing line in runtime.log proves
            // the click never reached the handler (input routing), not that the
            // request was rejected.
            RuntimeState.Log("REMOTE_TALK_CLICK " + RemoteTalk.DescribeHero(_hero)
                + " enabled=" + (RuntimeState.EncyclopediaRemoteTalkEnabled ? "true" : "false"));
            RemoteTalk.RequestTalk(_hero, "encyclopedia-hero-page");
        }
    }

    /// <summary>
    /// Owns the UIExtenderEx instance for this module. Registration failure only
    /// disables the remote-talk button; every battle-size feature keeps working.
    /// </summary>
    internal static class RemoteTalkUi
    {
        private static UIExtender _extender;

        internal static bool TryRegister()
        {
            try
            {
                _extender = UIExtender.Create("yiguPlusPatch");
                _extender.Register(typeof(FreeBattleSizeSubModule).Assembly);
                _extender.Enable();
                RuntimeState.Log("REMOTE_TALK_UI_READY module=yiguPlusPatch"
                    + " movies=EncyclopediaHeroPage,YiguEncyclopediaHeroPage anchor=@SkillsText");
                RuntimeState.Log("RTS_HUD_UI_READY module=yiguPlusPatch movie=FormationMarker"
                    + " anchor=Targets mixin=MissionFormationMarkerVM cards=FbsRtsCards");
                return true;
            }
            catch (Exception ex)
            {
                _extender = null;
                RuntimeState.LogException("REMOTE_TALK_UI_FAILED", ex);
                return false;
            }
        }

        internal static void Shutdown()
        {
            try
            {
                if (_extender != null) _extender.Deregister();
                RuntimeState.Log("REMOTE_TALK_UI_SHUTDOWN");
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("REMOTE_TALK_UI_SHUTDOWN_ERROR", ex);
            }
            finally
            {
                _extender = null;
            }
        }
    }
}
