using System;
using System.Collections.Generic;
using System.Reflection;
using System.Xml;
using Bannerlord.UIExtenderEx.Attributes;
using Bannerlord.UIExtenderEx.Prefabs2;
using Bannerlord.UIExtenderEx.ViewModels;
using HarmonyLib;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.MountAndBlade;
using TaleWorlds.MountAndBlade.ViewModelCollection.HUD.FormationMarker;
using TaleWorlds.MountAndBlade.ViewModelCollection.Order;
using TaleWorlds.ScreenSystem;

namespace FreeBattleSize
{
    /// <summary>
    /// One persistent troop card in the RTS HUD (v0.2.20). Mirrors the vanilla
    /// order troop cards: formation type icon, current member count, hotkey
    /// number and selected highlight. Only visible while the RTS view is active.
    /// </summary>
    internal sealed class FbsRtsHudCardVM : ViewModel
    {
        internal int FormationIndex;

        private int _fbsCardFormationClass;
        private string _fbsCardLabel = "";
        private string _fbsCardKey = "";
        private int _fbsCardCount;
        private bool _fbsCardSelected;

        [DataSourceProperty]
        public int FbsCardFormationClass
        {
            get { return _fbsCardFormationClass; }
            set { SetField(ref _fbsCardFormationClass, value, "FbsCardFormationClass"); }
        }

        [DataSourceProperty]
        public string FbsCardLabel
        {
            get { return _fbsCardLabel; }
            set { SetField(ref _fbsCardLabel, value, "FbsCardLabel"); }
        }

        [DataSourceProperty]
        public string FbsCardKey
        {
            get { return _fbsCardKey; }
            set { SetField(ref _fbsCardKey, value, "FbsCardKey"); }
        }

        [DataSourceProperty]
        public int FbsCardCount
        {
            get { return _fbsCardCount; }
            set { SetField(ref _fbsCardCount, value, "FbsCardCount"); }
        }

        [DataSourceProperty]
        public bool FbsCardSelected
        {
            get { return _fbsCardSelected; }
            set { SetField(ref _fbsCardSelected, value, "FbsCardSelected"); }
        }

        internal void UpdateFrom(Formation formation, bool selected)
        {
            if (formation == null) return;
            FbsCardFormationClass = IconClassFor(formation);
            FbsCardLabel = RtsCommandMath.FormationLabel((int)formation.FormationIndex);
            FbsCardKey = (((int)formation.FormationIndex) + 1).ToString(System.Globalization.CultureInfo.InvariantCulture);
            FbsCardCount = formation.CountOfUnits;
            FbsCardSelected = selected;
        }

        private static int IconClassFor(Formation formation)
        {
            try
            {
                int cls = (int)formation.RepresentativeClass;
                if (cls >= 0 && cls <= 3) return cls;
                if (cls == 4) return 1; // Skirmisher -> ranged icon
                if (cls == 6 || cls == 7) return 2; // light/heavy cavalry -> cavalry icon
                int idx = (int)formation.FormationIndex;
                if (idx >= 0 && idx <= 3) return idx;
                if (idx == 4) return 1;
                if (idx == 6 || idx == 7) return 2;
                return 0;
            }
            catch
            {
                return 0;
            }
        }
    }

    /// <summary>
    /// View-model mixin attached to MissionFormationMarkerVM (the always-present
    /// battle formation marker movie). The injected FormationMarker prefab node
    /// renders the persistent RTS troop cards and control hints from these
    /// Fbs-prefixed properties; RtsCameraBehavior pushes live data every frame.
    /// </summary>
    [ViewModelMixin]
    internal sealed class FbsRtsHudMixin : BaseViewModelMixin<MissionFormationMarkerVM>
    {
        internal static FbsRtsHudMixin Current;

        private bool _fbsRtsHudVisible;
        private string _fbsRtsHintLine1 = "";
        private string _fbsRtsHintLine2 = "";
        private string _fbsRtsHintLine3 = "";
        private string _fbsRtsHintLine4 = "";
        private string _fbsRtsHintLine5 = "";
        private string _fbsRtsStatusText = "";
        private MBBindingList<FbsRtsHudCardVM> _fbsRtsCards = new MBBindingList<FbsRtsHudCardVM>();

        public FbsRtsHudMixin(MissionFormationMarkerVM vm) : base(vm)
        {
            Current = this;
            SetHintLines();
            RuntimeState.Log("RTS_HUD_MIXIN_ATTACHED movie=FormationMarker cards=FbsRtsCards");
        }

        public override void OnRefresh()
        {
            SetHintLines();
        }

        public override void OnFinalize()
        {
            if (ReferenceEquals(Current, this)) Current = null;
            base.OnFinalize();
        }

        [DataSourceProperty]
        public bool FbsRtsHudVisible
        {
            get { return _fbsRtsHudVisible; }
            set { SetField(ref _fbsRtsHudVisible, value, "FbsRtsHudVisible"); }
        }

        [DataSourceProperty]
        public string FbsRtsHintLine1
        {
            get { return _fbsRtsHintLine1; }
            set { SetField(ref _fbsRtsHintLine1, value, "FbsRtsHintLine1"); }
        }

        [DataSourceProperty]
        public string FbsRtsHintLine2
        {
            get { return _fbsRtsHintLine2; }
            set { SetField(ref _fbsRtsHintLine2, value, "FbsRtsHintLine2"); }
        }

        [DataSourceProperty]
        public string FbsRtsHintLine3
        {
            get { return _fbsRtsHintLine3; }
            set { SetField(ref _fbsRtsHintLine3, value, "FbsRtsHintLine3"); }
        }

        [DataSourceProperty]
        public string FbsRtsHintLine4
        {
            get { return _fbsRtsHintLine4; }
            set { SetField(ref _fbsRtsHintLine4, value, "FbsRtsHintLine4"); }
        }

        [DataSourceProperty]
        public string FbsRtsHintLine5
        {
            get { return _fbsRtsHintLine5; }
            set { SetField(ref _fbsRtsHintLine5, value, "FbsRtsHintLine5"); }
        }

        [DataSourceProperty]
        public string FbsRtsStatusText
        {
            get { return _fbsRtsStatusText; }
            set { SetField(ref _fbsRtsStatusText, value, "FbsRtsStatusText"); }
        }

        [DataSourceProperty]
        public MBBindingList<FbsRtsHudCardVM> FbsRtsCards
        {
            get { return _fbsRtsCards; }
            set
            {
                if (value != _fbsRtsCards)
                {
                    _fbsRtsCards = value;
                    OnPropertyChangedWithValue(value, "FbsRtsCards");
                }
            }
        }

        private void SetHintLines()
        {
            FbsRtsHintLine1 = "RTS  F10退出  WASD移动  右键拖动/QE旋转  滚轮/空格/Z高度  Shift加速";
            FbsRtsHintLine2 = "指挥  Backspace/F1-F9 打开原版指挥界面  1-8选编队(Ctrl加选)  0全选";
            FbsRtsHintLine3 = "快速  右键地面移动(移动时显示目标框)  右键敌军锁定冲锋  G接管士兵  Delete取消选择";
            FbsRtsHintLine4 = "时间  T暂停  [慢速0.25x  ]快进10x  =正常（暂停时镜头/指挥可用）";
            FbsRtsHintLine5 = "阵亡后自动接管同编队友军继续指挥；F10退出后直接控制该继任者";
        }

        internal void UpdateFrom(Mission mission, bool visible, string timeStatus)
        {
            FbsRtsHudVisible = visible;
            if (!visible) return;

            Team team = mission != null ? mission.PlayerTeam : null;
            OrderController orderController = null;
            if (team != null)
            {
                try { orderController = team.PlayerOrderController; } catch { }
            }

            List<Formation> formations = new List<Formation>();
            if (team != null)
            {
                try
                {
                    for (int i = 0; i < team.FormationsIncludingEmpty.Count; i++)
                    {
                        Formation formation = team.FormationsIncludingEmpty[i];
                        if (formation != null && formation.CountOfUnits > 0) formations.Add(formation);
                    }
                }
                catch
                {
                }
            }

            bool rebuild = _fbsRtsCards.Count != formations.Count;
            if (!rebuild)
            {
                for (int i = 0; i < formations.Count; i++)
                {
                    if (_fbsRtsCards[i].FormationIndex != (int)formations[i].FormationIndex)
                    {
                        rebuild = true;
                        break;
                    }
                }
            }
            if (rebuild)
            {
                MBBindingList<FbsRtsHudCardVM> fresh = new MBBindingList<FbsRtsHudCardVM>();
                for (int i = 0; i < formations.Count; i++)
                {
                    FbsRtsHudCardVM card = new FbsRtsHudCardVM();
                    card.FormationIndex = (int)formations[i].FormationIndex;
                    fresh.Add(card);
                }
                FbsRtsCards = fresh;
            }

            List<string> selectedNames = new List<string>();
            List<string> targetNames = new List<string>();
            for (int i = 0; i < formations.Count; i++)
            {
                Formation formation = formations[i];
                bool selected = false;
                try
                {
                    selected = orderController != null && orderController.IsFormationListening(formation);
                }
                catch
                {
                }
                _fbsRtsCards[i].UpdateFrom(formation, selected);
                if (selected)
                {
                    selectedNames.Add(RtsCommandMath.FormationLabel((int)formation.FormationIndex)
                        + "(" + formation.CountOfUnits.ToString(System.Globalization.CultureInfo.InvariantCulture) + ")");
                }
                try
                {
                    Formation target = formation.TargetFormation;
                    if (target != null && target.CountOfUnits > 0 && team != null && target.Team != null
                        && target.Team.IsEnemyOf(team))
                    {
                        string targetName = RtsCommandMath.FormationLabel((int)target.FormationIndex)
                            + "(" + target.CountOfUnits.ToString(System.Globalization.CultureInfo.InvariantCulture) + ")";
                        if (!targetNames.Contains(targetName)) targetNames.Add(targetName);
                    }
                }
                catch
                {
                }
            }

            string selectedText = selectedNames.Count > 0 ? string.Join(", ", selectedNames.ToArray()) : "无";
            string targetText = targetNames.Count > 0 ? string.Join(", ", targetNames.ToArray()) : "无";
            string timeText = string.IsNullOrEmpty(timeStatus) ? "正常" : timeStatus;
            FbsRtsStatusText = "时间: " + timeText + "  |  已选: " + selectedText + "  |  锁定目标: " + targetText;
        }
    }

    /// <summary>
    /// Injects the persistent RTS HUD (troop cards + key hints + status) as a sibling
    /// of the Target markers widget in the vanilla FormationMarker movie prefab.
    /// All nodes are DoNotAcceptEvents so the HUD never blocks camera/order input.
    /// </summary>
    [PrefabExtension("FormationMarker", "descendant::Widget[@DataSource='{Targets}']")]
    internal sealed class FbsRtsHudPrefabExtension : PrefabExtensionInsertPatch
    {
        private readonly XmlNode _node = BuildNode();

        public override InsertType Type
        {
            get { return InsertType.Append; }
        }

        [PrefabExtensionXmlNode(false)]
        public XmlNode GetPrefabExtension()
        {
            return _node;
        }

        private static XmlNode BuildNode()
        {
            XmlDocument document = new XmlDocument();
            document.LoadXml(
                "<Widget Id=\"FbsRtsHud\" WidthSizePolicy=\"StretchToParent\" HeightSizePolicy=\"StretchToParent\""
                + " IsVisible=\"@FbsRtsHudVisible\" DoNotAcceptEvents=\"true\">"
                + "<Children>"
                + "<ListPanel DataSource=\"{FbsRtsCards}\" WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " HorizontalAlignment=\"Center\" VerticalAlignment=\"Top\" MarginTop=\"18\""
                + " StackLayout.LayoutMethod=\"HorizontalLeftToRight\" DoNotAcceptEvents=\"true\">"
                + "<ItemTemplate>"
                + "<Widget WidthSizePolicy=\"Fixed\" HeightSizePolicy=\"Fixed\" SuggestedWidth=\"112\" SuggestedHeight=\"162\""
                + " MarginLeft=\"4\" MarginRight=\"4\" DoNotAcceptEvents=\"true\">"
                + "<Children>"
                + "<BrushWidget WidthSizePolicy=\"StretchToParent\" HeightSizePolicy=\"StretchToParent\""
                + " Brush=\"Order.Card.Background.Melee\" DoNotAcceptEvents=\"true\" />"
                + "<BrushWidget WidthSizePolicy=\"StretchToParent\" HeightSizePolicy=\"StretchToParent\""
                + " Brush=\"Order.Card.Highlight.Melee\" IsVisible=\"@FbsCardSelected\" DoNotAcceptEvents=\"true\" />"
                + "<OrderFormationClassVisualBrushWidget WidthSizePolicy=\"Fixed\" HeightSizePolicy=\"Fixed\""
                + " SuggestedWidth=\"56\" SuggestedHeight=\"56\" HorizontalAlignment=\"Center\" VerticalAlignment=\"Top\""
                + " MarginTop=\"34\" FormationClassValue=\"@FbsCardFormationClass\" Brush=\"Order.Troop.Icon\""
                + " DoNotAcceptEvents=\"true\" />"
                + "<TextWidget WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " HorizontalAlignment=\"Center\" VerticalAlignment=\"Top\" MarginTop=\"90\""
                + " Brush=\"Order.Troop.CountText\" Brush.FontSize=\"32\" IntText=\"@FbsCardCount\""
                + " DoNotAcceptEvents=\"true\" />"
                + "<TextWidget WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " HorizontalAlignment=\"Center\" VerticalAlignment=\"Bottom\" MarginBottom=\"10\""
                + " Brush=\"Order.Item.ShortcutText\" Brush.FontSize=\"18\" Text=\"@FbsCardLabel\""
                + " DoNotAcceptEvents=\"true\" />"
                + "<TextWidget WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " HorizontalAlignment=\"Right\" VerticalAlignment=\"Top\" MarginRight=\"10\" MarginTop=\"6\""
                + " Brush=\"Order.Item.ShortcutText\" Brush.FontSize=\"18\" Text=\"@FbsCardKey\""
                + " DoNotAcceptEvents=\"true\" />"
                + "</Children>"
                + "</Widget>"
                + "</ItemTemplate>"
                + "</ListPanel>"
                + "<Widget WidthSizePolicy=\"Fixed\" HeightSizePolicy=\"Fixed\" SuggestedWidth=\"960\" SuggestedHeight=\"164\""
                + " HorizontalAlignment=\"Left\" VerticalAlignment=\"Bottom\" MarginLeft=\"16\" MarginBottom=\"120\""
                + " Sprite=\"BlankWhiteSquare_9\" Color=\"#0B1018C8\" DoNotAcceptEvents=\"true\">"
                + "<Children>"
                + "<ListPanel WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " MarginLeft=\"14\" MarginTop=\"10\" StackLayout.LayoutMethod=\"VerticalTopToBottom\""
                + " DoNotAcceptEvents=\"true\">"
                + "<Children>"
                + "<TextWidget WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " Brush=\"NameMarker.TextBrush\" Brush.FontSize=\"17\" Text=\"@FbsRtsHintLine1\" DoNotAcceptEvents=\"true\" />"
                + "<TextWidget WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " Brush=\"NameMarker.TextBrush\" Brush.FontSize=\"17\" Text=\"@FbsRtsHintLine2\" DoNotAcceptEvents=\"true\" />"
                + "<TextWidget WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " Brush=\"NameMarker.TextBrush\" Brush.FontSize=\"17\" Text=\"@FbsRtsHintLine3\" DoNotAcceptEvents=\"true\" />"
                + "<TextWidget WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " Brush=\"NameMarker.TextBrush\" Brush.FontSize=\"17\" Text=\"@FbsRtsHintLine4\" DoNotAcceptEvents=\"true\" />"
                + "<TextWidget WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " Brush=\"NameMarker.TextBrush\" Brush.FontSize=\"17\" Text=\"@FbsRtsHintLine5\" DoNotAcceptEvents=\"true\" />"
                + "<TextWidget WidthSizePolicy=\"CoverChildren\" HeightSizePolicy=\"CoverChildren\""
                + " Brush=\"Order.Troop.CountText\" Brush.FontSize=\"18\" Text=\"@FbsRtsStatusText\" DoNotAcceptEvents=\"true\" />"
                + "</Children>"
                + "</ListPanel>"
                + "</Children>"
                + "</Widget>"
                + "</Children>"
                + "</Widget>");
            return document.DocumentElement;
        }
    }

    internal static class RtsHud
    {
        internal static bool Update(Mission mission, bool visible, string timeStatus)
        {
            FbsRtsHudMixin mixin = FbsRtsHudMixin.Current;
            if (mixin == null) return false;
            try
            {
                mixin.UpdateFrom(mission, visible, timeStatus);
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_HUD_UPDATE_ERROR", ex);
                return false;
            }
        }
    }

    /// <summary>
    /// Makes the vanilla order interface usable while the RTS camera has handed
    /// the player character to the AI. YiGu itself Harmony-patches
    /// MissionOrderVM.CheckCanBeOpened, so HarmonyTargetGuard would remove any
    /// foreign patch on CheckCanBeOpened. Instead this patch chain leaves
    /// CheckCanBeOpened untouched and only wraps the five MissionOrderVM entry
    /// points that call it with a narrow "order UI scope" flag; a prefix on
    /// Agent.IsPlayerControlled (not protected by YiGu) reports the AI MainAgent
    /// as player-controlled only while that flag is set. Result: CheckCanBeOpened
    /// passes while the order UI opens/ticks, while AI keeps controlling the
    /// character and IsPlayerControlled stays false everywhere else.
    /// None of the patched targets are in YiGu's HarmonyTargetGuard protected set.
    /// </summary>
    internal static class RtsOrderUiPatch
    {
        private static int _orderUiScopeDepth;

        internal static bool TryInstall(Harmony harmony)
        {
            try
            {
                if (harmony == null) throw new ArgumentNullException("harmony");
                Type vmType = typeof(MissionOrderVM);
                MethodInfo getter = AccessTools.PropertyGetter(typeof(Agent), "IsPlayerControlled");
                MethodInfo isPlayerControlledPrefix = typeof(RtsOrderUiPatch).GetMethod("IsPlayerControlledPrefix",
                    BindingFlags.Static | BindingFlags.NonPublic);
                MethodInfo enterScope = typeof(RtsOrderUiPatch).GetMethod("EnterOrderUiScope",
                    BindingFlags.Static | BindingFlags.NonPublic);
                MethodInfo exitScope = typeof(RtsOrderUiPatch).GetMethod("ExitOrderUiScope",
                    BindingFlags.Static | BindingFlags.NonPublic);
                MethodInfo open = AccessTools.Method(vmType, "OpenToggleOrder", new Type[] { typeof(bool), typeof(bool) });
                MethodInfo update = AccessTools.Method(vmType, "Update", Type.EmptyTypes);
                MethodInfo selectSet = AccessTools.Method(vmType, "TrySelectOrderSet", new Type[] { typeof(OrderSetVM) });
                MethodInfo selectFormation = AccessTools.Method(vmType, "OnTroopFormationSelected", new Type[] { typeof(int) });
                MethodInfo highlight = AccessTools.Method(vmType, "OnTroopHighlightSelection", new Type[] { typeof(bool) });
                if (getter == null || isPlayerControlledPrefix == null || enterScope == null || exitScope == null
                    || open == null || update == null || selectSet == null || selectFormation == null || highlight == null)
                {
                    RuntimeState.RtsOrderUiPatched = false;
                    RuntimeState.Log("RTS_ORDER_UI_PATCH_FAILED reason=method-not-found");
                    return false;
                }
                MethodInfo[] scopeTargets = new MethodInfo[] { open, update, selectSet, selectFormation, highlight };
                harmony.Patch(getter, prefix: new HarmonyMethod(isPlayerControlledPrefix));
                for (int i = 0; i < scopeTargets.Length; i++)
                {
                    harmony.Patch(scopeTargets[i],
                        prefix: new HarmonyMethod(enterScope),
                        postfix: new HarmonyMethod(exitScope));
                }
                RuntimeState.RtsOrderUiPatched = true;
                RuntimeState.Log("RTS_ORDER_UI_PATCH_OK harmony=" + harmony.Id
                    + " target=Agent.get_IsPlayerControlled,"
                    + "MissionOrderVM.OpenToggleOrder,Update,TrySelectOrderSet,OnTroopFormationSelected,OnTroopHighlightSelection"
                    + " protected_targets_untouched=MissionOrderVM.CheckCanBeOpened");
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.RtsOrderUiPatched = false;
                RuntimeState.LogException("RTS_ORDER_UI_PATCH_FAILED", ex);
                return false;
            }
        }

        internal static void ResetScope()
        {
            _orderUiScopeDepth = 0;
        }

        private static void EnterOrderUiScope()
        {
            _orderUiScopeDepth++;
        }

        private static void ExitOrderUiScope()
        {
            if (_orderUiScopeDepth > 0) _orderUiScopeDepth--;
        }

        private static bool IsPlayerControlledPrefix(Agent __instance, ref bool __result)
        {
            try
            {
                if (_orderUiScopeDepth <= 0 || !RuntimeState.Enabled || !RuntimeState.RtsCameraEnabled
                    || !RuntimeState.RtsOrderUiPatched || !RtsCameraBehavior.IsRtsViewActive)
                {
                    return true;
                }
                Mission mission = Mission.Current;
                if (mission == null || __instance == null || !ReferenceEquals(mission.MainAgent, __instance))
                {
                    return true;
                }
                // Only the main agent's AI-controlled state is masked, and only
                // inside the wrapped MissionOrderVM methods. Vanilla
                // IsPlayerControlled stays untouched outside this scope.
                __result = true;
                return false;
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_ORDER_UI_PREFIX_ERROR", ex);
                return true;
            }
        }
    }

    /// <summary>
    /// Reflection bridge for the existing vanilla SP order UI view: keeps its
    /// GauntletLayer clickable with the visible RTS cursor while the order menu is
    /// open, and closes it cleanly when the RTS view is left.
    /// </summary>
    internal static class RtsOrderUi
    {
        private const string OrderUiViewTypeName =
            "TaleWorlds.MountAndBlade.GauntletUI.Mission.Singleplayer.MissionGauntletSingleplayerOrderUIHandler";

        internal static void Update(Mission mission, bool rtsActive)
        {
            if (mission == null) return;
            try
            {
                object view = FindOrderUiView(mission);
                if (view == null) return;
                object layerObject = GetFieldValue(view, "_gauntletLayer");
                ScreenLayer layer = layerObject as ScreenLayer;
                if (layer == null) return;
                if (rtsActive && mission.IsOrderMenuOpen)
                {
                    if (!layer.InputRestrictions.MouseVisibility
                        || layer.InputRestrictions.InputUsageMask != InputUsageMask.All)
                    {
                        layer.InputRestrictions.SetInputRestrictions(true, InputUsageMask.All);
                    }
                }
                else if (!mission.IsOrderMenuOpen && layer.InputRestrictions.InputUsageMask != InputUsageMask.Invalid)
                {
                    layer.InputRestrictions.ResetInputRestrictions();
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_ORDER_UI_SYNC_ERROR", ex);
            }
        }

        internal static void Close(Mission mission)
        {
            if (mission == null) return;
            try
            {
                object view = FindOrderUiView(mission);
                if (view == null) return;
                object vmObject = GetFieldValue(view, "_dataSource");
                MissionOrderVM vm = vmObject as MissionOrderVM;
                if (vm != null && mission.IsOrderMenuOpen)
                {
                    vm.TryCloseToggleOrder(false);
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_ORDER_UI_CLOSE_ERROR", ex);
            }
        }

        private static object FindOrderUiView(Mission mission)
        {
            try
            {
                List<MissionBehavior> behaviors = mission.MissionBehaviors;
                if (behaviors == null) return null;
                for (int i = 0; i < behaviors.Count; i++)
                {
                    MissionBehavior behavior = behaviors[i];
                    if (behavior != null && behavior.GetType().FullName == OrderUiViewTypeName) return behavior;
                }
            }
            catch
            {
            }
            return null;
        }

        private static object GetFieldValue(object target, string fieldName)
        {
            if (target == null) return null;
            Type type = target.GetType();
            while (type != null)
            {
                FieldInfo field = type.GetField(fieldName,
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly);
                if (field != null) return field.GetValue(target);
                type = type.BaseType;
            }
            return null;
        }
    }
}
