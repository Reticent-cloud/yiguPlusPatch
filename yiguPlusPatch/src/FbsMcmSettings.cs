using System;
using MCM.Abstractions.Attributes;
using MCM.Abstractions.Attributes.v2;
using MCM.Abstractions.Base.Global;

namespace yiguPlusPatch
{
    /// <summary>
    /// MCMv5 global settings page for yiguPlusPatch. The MCM JSON format is
    /// intentionally disabled ("none"): RuntimeState writes the module's existing
    /// config.txt so the UI and manual editing share one persistent source of truth.
    /// </summary>
    public sealed class yiguPlusPatchSettings : AttributeGlobalSettings<yiguPlusPatchSettings>
    {
        private int _targetBattleSize = RuntimeState.Target;
        private int _siegeBattleSize = RuntimeState.SiegeTarget;
        private bool _playerSkillCapEnabled = RuntimeState.SkillCapEnabled;
        private bool _playerRidingCapEnabled = RuntimeState.RidingCapEnabled;
        private int _playerRidingCap = RuntimeState.RidingCap;
        private bool _killMountOnRiderDeath = RuntimeState.KillMountOnRiderDeath;
        private bool _agentSlotBudgetEnabled = RuntimeState.AgentSlotBudgetEnabled;
        private int _maxAgentSlots = RuntimeState.MaxAgentSlots;
        private bool _encyclopediaRemoteTalkEnabled = RuntimeState.EncyclopediaRemoteTalkEnabled;
        private bool _clanRecallAllEnabled = RuntimeState.ClanRecallAllEnabled;
        private bool _clanArmyJoinBlockEnabled = RuntimeState.ClanArmyJoinBlockEnabled;
        private bool _rtsCameraEnabled = RuntimeState.RtsCameraEnabled;

        public override string Id { get { return "yiguPlusPatch"; } }
        public override string DisplayName { get { return "yiguPlusPatch 衣谷增强补丁"; } }
        public override string FolderName { get { return "yiguPlusPatch"; } }
        public override string FormatType { get { return "none"; } }

        [SettingPropertyInteger("目标战场人数", RuntimeState.MinTarget, RuntimeState.MaxTarget, "0",
            Order = 0, RequireRestart = false,
            HintText = "野战每方上阵士兵的目标人数，范围 200–4000。1500 与 2000 档已实机验证，更高数值属于实验档。修改会写回本模组的 config.txt，并在下一场野战生效，无需重启游戏；原生容量层仍只在主菜单安装一次。")]
        [SettingPropertyGroup("战场人数", GroupOrder = 0)]
        public int TargetBattleSize
        {
            get { return _targetBattleSize; }
            set
            {
                int oldValue = _targetBattleSize;
                int applied;
                RuntimeState.TryApplyUiTarget(value, out applied);
                _targetBattleSize = applied;
                if (_targetBattleSize != oldValue || _targetBattleSize != value)
                {
                    OnPropertyChanged("TargetBattleSize");
                }
            }
        }

        [SettingPropertyInteger("攻城/守城战场人数", RuntimeState.MinTarget, RuntimeState.MaxTarget, "0",
            Order = 1, RequireRestart = false,
            HintText = "攻城战、守城战和出城迎击时每方上阵士兵的目标人数，范围 200–4000，默认 1000；可单独设置，例如野战 4000、攻城守城 2000。修改会写回本模组的 config.txt，并在下一场攻城/守城/出城迎击战斗生效，无需重启游戏。")]
        [SettingPropertyGroup("战场人数", GroupOrder = 0)]
        public int SiegeBattleSize
        {
            get { return _siegeBattleSize; }
            set
            {
                int oldValue = _siegeBattleSize;
                int applied;
                RuntimeState.TryApplyUiSiegeTarget(value, out applied);
                _siegeBattleSize = applied;
                if (_siegeBattleSize != oldValue || _siegeBattleSize != value)
                {
                    OnPropertyChanged("SiegeBattleSize");
                }
            }
        }

        [SettingPropertyBool("突破玩家技能上限", Order = 1, RequireRestart = false,
            HintText = "仅对玩家主角生效：技能学习入口不再受学习上限惩罚，学习上限提高到引擎硬上限 1024（最高可升到 1023 级），超过 330 后仍可获得技能经验并升级；关闭后立即恢复原版学习上限，同伴与 AI 始终使用原版上限。修改会写回本模组的 config.txt，无需重启游戏。")]
        [SettingPropertyGroup("技能上限", GroupOrder = 1)]
        public bool PlayerSkillCapEnabled
        {
            get { return _playerSkillCapEnabled; }
            set
            {
                bool oldValue = _playerSkillCapEnabled;
                bool applied;
                RuntimeState.TryApplyUiSkillCap(value, out applied);
                _playerSkillCapEnabled = applied;
                if (_playerSkillCapEnabled != oldValue || _playerSkillCapEnabled != value)
                {
                    OnPropertyChanged("PlayerSkillCapEnabled");
                }
            }
        }

        [SettingPropertyBool("限制骑术等级", Order = 0, RequireRestart = false,
            HintText = "仅对玩家主角生效：把骑术等级硬限制在下面的等级，转向（操控）与速度等全部骑术效果都按该等级计算，骑术升级到此为止，面板显示同步受限；同伴与 AI 始终不受影响。修改会写回本模组的 config.txt，并在下一场战斗生效，无需重启游戏。")]
        [SettingPropertyGroup("骑术操控", GroupOrder = 2)]
        public bool PlayerRidingCapEnabled
        {
            get { return _playerRidingCapEnabled; }
            set
            {
                bool oldValue = _playerRidingCapEnabled;
                bool applied;
                RuntimeState.TryApplyUiRidingCapEnabled(value, out applied);
                _playerRidingCapEnabled = applied;
                if (_playerRidingCapEnabled != oldValue || _playerRidingCapEnabled != value)
                {
                    OnPropertyChanged("PlayerRidingCapEnabled");
                }
            }
        }

        [SettingPropertyInteger("骑术等级上限", RuntimeState.RidingCapMin, RuntimeState.RidingCapMax, "0",
            Order = 1, RequireRestart = false,
            HintText = "玩家主角骑术等级的硬上限，范围 100–1024，默认 330（原版封顶附近）。超过此等级的骑术不再生效：转向（操控）、速度等全部骑术加成都按此等级计算，面板显示也被限制到 330，骑术升级到此为止；1024 档等于不限。同伴与 AI 始终不受影响。修改会写回本模组的 config.txt，并在下一场战斗生效，无需重启游戏。")]
        [SettingPropertyGroup("骑术操控", GroupOrder = 2)]
        public int PlayerRidingCap
        {
            get { return _playerRidingCap; }
            set
            {
                int oldValue = _playerRidingCap;
                int applied;
                RuntimeState.TryApplyUiRidingCap(value, out applied);
                _playerRidingCap = applied;
                if (_playerRidingCap != oldValue || _playerRidingCap != value)
                {
                    OnPropertyChanged("PlayerRidingCap");
                }
            }
        }

        [SettingPropertyBool("骑手退场时坐骑一并阵亡", Order = 0, RequireRestart = false,
            HintText = "开启后，骑手阵亡或被击晕退场时，其坐骑会在下一任务刻（最迟约一帧后）被一并杀死，避免无主马匹继续消耗性能。对所有骑兵生效（包括玩家）；主动下马、溃逃或仍被其他骑手骑乘的马匹不受影响。关闭后保持原版/衣谷行为。修改会写回本模组的 config.txt，并在下一场战斗生效，无需重启游戏。")]
        [SettingPropertyGroup("坐骑处理", GroupOrder = 3)]
        public bool KillMountOnRiderDeath
        {
            get { return _killMountOnRiderDeath; }
            set
            {
                bool oldValue = _killMountOnRiderDeath;
                bool applied;
                RuntimeState.TryApplyUiKillMountOnRiderDeath(value, out applied);
                _killMountOnRiderDeath = applied;
                if (_killMountOnRiderDeath != oldValue || _killMountOnRiderDeath != value)
                {
                    OnPropertyChanged("KillMountOnRiderDeath");
                }
            }
        }

        [SettingPropertyBool("启用 Agent 槽位预算", Order = 0, RequireRestart = false,
            HintText = "开启后按 Agent 槽位预算控制战场人数：骑兵（骑手加坐骑）每个占 2 个槽位，步兵每个占 1 个槽位，开局按比例缩放双方人数并在战斗中限制援军。默认预算 4800，保守安全档 3200。修改会写回本模组的 config.txt，并在下一场战斗生效，无需重启游戏。")]
        [SettingPropertyGroup("性能预算", GroupOrder = 4)]
        public bool AgentSlotBudgetEnabled
        {
            get { return _agentSlotBudgetEnabled; }
            set
            {
                bool oldValue = _agentSlotBudgetEnabled;
                bool applied;
                RuntimeState.TryApplyUiAgentSlotBudgetEnabled(value, out applied);
                _agentSlotBudgetEnabled = applied;
                if (_agentSlotBudgetEnabled != oldValue || _agentSlotBudgetEnabled != value)
                {
                    OnPropertyChanged("AgentSlotBudgetEnabled");
                }
            }
        }

        [SettingPropertyInteger("最大 Agent 槽位预算", RuntimeState.AgentSlotBudgetMin, RuntimeState.AgentSlotBudgetMax, "0",
            Order = 1, RequireRestart = false,
            HintText = "每场战斗允许占用的最大 Agent 槽位预算，范围 400–8160，默认 4800；3200 为保守安全档。骑兵每个占 2 个槽位（骑手加坐骑），步兵每个占 1 个槽位。修改会写回本模组的 config.txt，并在下一场战斗生效，无需重启游戏。")]
        [SettingPropertyGroup("性能预算", GroupOrder = 4)]
        public int MaxAgentSlots
        {
            get { return _maxAgentSlots; }
            set
            {
                int oldValue = _maxAgentSlots;
                int applied;
                RuntimeState.TryApplyUiMaxAgentSlots(value, out applied);
                _maxAgentSlots = applied;
                if (_maxAgentSlots != oldValue || _maxAgentSlots != value)
                {
                    OnPropertyChanged("MaxAgentSlots");
                }
            }
        }

        [SettingPropertyBool("飞鸽传书远程对话", Order = 0, RequireRestart = false,
            HintText = "开启后，在百科全书的人物页面显示“飞鸽传书”按钮，点击即可关闭百科并与该人物远程对话。只有在世、未被俘且不是玩家本人的英雄可以接收；对话在地图界面安全时自动打开，若状态不合适会自动取消并记录日志。关闭后按钮隐藏。修改会写回本模组的 config.txt，无需重启游戏。")]
        [SettingPropertyGroup("飞鸽传书", GroupOrder = 5)]
        public bool EncyclopediaRemoteTalkEnabled
        {
            get { return _encyclopediaRemoteTalkEnabled; }
            set
            {
                bool oldValue = _encyclopediaRemoteTalkEnabled;
                bool applied;
                RuntimeState.TryApplyUiEncyclopediaRemoteTalkEnabled(value, out applied);
                _encyclopediaRemoteTalkEnabled = applied;
                if (_encyclopediaRemoteTalkEnabled != oldValue || _encyclopediaRemoteTalkEnabled != value)
                {
                    OnPropertyChanged("EncyclopediaRemoteTalkEnabled");
                }
            }
        }

        [SettingPropertyBool("一键召回家族成员与同伴", Order = 0, RequireRestart = false,
            HintText = "开启后，在家族界面的成员页显示“一键召回成员”按钮，一次确认即可把所有当前可召回的家族成员与同伴召回到主部队（等同逐个点击各自的召回按钮，带队/被俘/出征/执行任务/正在赶路的成员自动跳过）。关闭后按钮隐藏。修改会写回本模组的 config.txt，无需重启游戏。")]
        [SettingPropertyGroup("家族管理", GroupOrder = 6)]
        public bool ClanRecallAllEnabled
        {
            get { return _clanRecallAllEnabled; }
            set
            {
                bool oldValue = _clanRecallAllEnabled;
                bool applied;
                RuntimeState.TryApplyUiClanRecallAllEnabled(value, out applied);
                _clanRecallAllEnabled = applied;
                if (_clanRecallAllEnabled != oldValue || _clanRecallAllEnabled != value)
                {
                    OnPropertyChanged("ClanRecallAllEnabled");
                }
            }
        }

        [SettingPropertyBool("禁止家族部队加入其他领主的军团", Order = 1, RequireRestart = false,
            HintText = "开启后，你的家族部队（家族成员与同伴带领的部队）不会被阵营其他领主建立的军团自动征召加入；你自己的主力部队，以及你自己家族建立的军团不受影响。立即生效，无需重启游戏。修改会写回本模组的 config.txt。")]
        [SettingPropertyGroup("家族管理", GroupOrder = 6)]
        public bool ClanArmyJoinBlockEnabled
        {
            get { return _clanArmyJoinBlockEnabled; }
            set
            {
                bool oldValue = _clanArmyJoinBlockEnabled;
                bool applied;
                RuntimeState.TryApplyUiClanArmyJoinBlockEnabled(value, out applied);
                _clanArmyJoinBlockEnabled = applied;
                if (_clanArmyJoinBlockEnabled != oldValue || _clanArmyJoinBlockEnabled != value)
                {
                    OnPropertyChanged("ClanArmyJoinBlockEnabled");
                }
            }
        }

        [SettingPropertyBool("RTS 自由视角与指挥系统（战斗按 F10 切换）", Order = 0, RequireRestart = false,
            HintText = "开启后，在战场部署结束开打后按 F10 进入/退出 RTS 俯视自由视角与指挥：WASD 平移镜头，右键拖动或 Q/E 旋转视角，滚轮/空格/Z 调整高度，Shift 加速，镜头限制在战场边界内并固定 12500 米远裁剪面（防止远处地形/士兵不加载变虚空）；顶部常驻显示各编队兵牌（类型图标+人数+快捷键+选中高亮）与控制提示；RTS 视角下编队头顶图标常驻显示，无需按住 Alt；按 Backspace 或 F1-F9 打开原版指挥界面（鼠标可点兵牌/命令按钮，与正常模式一致），1-8 或左键选编队（0 全选/Delete 取消），左键单击地面或己方已选编队可把所选编队移动到该点并保持当前正面宽度（即使原版指挥界面开着也生效并自动关闭界面），左键拖拽地面可调整所选编队的站位/正面宽度（松开左键下达，方向与拖拽线垂直，拖拽中显示青色预览线），右键地面移动（仅移动时显示目标框+旗帜+路线，到达后隐藏），右键敌军或敌军头顶图标/中键锁定冲锋（即使原版指挥界面开着也生效；只冲向指定敌方编队直到其被歼灭，不会改冲最近目标；目标显示红色方框+连线并在 HUD 顶部与状态栏提示）；T 暂停，[ 慢速，] 快进，= 恢复正常。视角激活时角色由 AI 控制；角色阵亡会自动接管同编队友军并保持指挥，G 可手动接管鼠标下或选中编队的友军并退出视角直接控制。镜头本身无 Harmony 补丁；仅用失败开放的辅助前缀让 AI 控制主角时原版指挥界面仍可打开、并在 RTS 视角下常显头顶编队标记（不触碰衣谷保护目标）。修改会写回本模组的 config.txt，下一次战斗生效，无需重启游戏。")]
        [SettingPropertyGroup("RTS 自由视角与指挥", GroupOrder = 7)]
        public bool RtsCameraEnabled
        {
            get { return _rtsCameraEnabled; }
            set
            {
                bool oldValue = _rtsCameraEnabled;
                bool applied;
                RuntimeState.TryApplyUiRtsCameraEnabled(value, out applied);
                _rtsCameraEnabled = applied;
                if (_rtsCameraEnabled != oldValue || _rtsCameraEnabled != value)
                {
                    OnPropertyChanged("RtsCameraEnabled");
                }
            }
        }

        internal void ReconcileFromRuntime(int target, int siegeTarget)
        {
            if (_targetBattleSize != target)
            {
                _targetBattleSize = target;
                OnPropertyChanged("TargetBattleSize");
            }
            if (_siegeBattleSize != siegeTarget)
            {
                _siegeBattleSize = siegeTarget;
                OnPropertyChanged("SiegeBattleSize");
            }
        }

        internal void ReconcilePlayerSkillCapFromRuntime(bool enabled)
        {
            if (_playerSkillCapEnabled != enabled)
            {
                _playerSkillCapEnabled = enabled;
                OnPropertyChanged("PlayerSkillCapEnabled");
            }
        }

        internal void ReconcileRidingCapFromRuntime(bool enabled, int cap)
        {
            if (_playerRidingCapEnabled != enabled)
            {
                _playerRidingCapEnabled = enabled;
                OnPropertyChanged("PlayerRidingCapEnabled");
            }
            if (_playerRidingCap != cap)
            {
                _playerRidingCap = cap;
                OnPropertyChanged("PlayerRidingCap");
            }
        }

        internal void ReconcileKillMountOnRiderDeathFromRuntime(bool enabled)
        {
            if (_killMountOnRiderDeath != enabled)
            {
                _killMountOnRiderDeath = enabled;
                OnPropertyChanged("KillMountOnRiderDeath");
            }
        }

        internal void ReconcileAgentSlotBudgetFromRuntime(bool enabled, int maxSlots)
        {
            if (_agentSlotBudgetEnabled != enabled)
            {
                _agentSlotBudgetEnabled = enabled;
                OnPropertyChanged("AgentSlotBudgetEnabled");
            }
            if (_maxAgentSlots != maxSlots)
            {
                _maxAgentSlots = maxSlots;
                OnPropertyChanged("MaxAgentSlots");
            }
        }

        internal void ReconcileEncyclopediaRemoteTalkFromRuntime(bool enabled)
        {
            if (_encyclopediaRemoteTalkEnabled != enabled)
            {
                _encyclopediaRemoteTalkEnabled = enabled;
                OnPropertyChanged("EncyclopediaRemoteTalkEnabled");
            }
        }

        internal void ReconcileClanRecallAllFromRuntime(bool enabled)
        {
            if (_clanRecallAllEnabled != enabled)
            {
                _clanRecallAllEnabled = enabled;
                OnPropertyChanged("ClanRecallAllEnabled");
            }
        }

        internal void ReconcileClanArmyJoinBlockFromRuntime(bool enabled)
        {
            if (_clanArmyJoinBlockEnabled != enabled)
            {
                _clanArmyJoinBlockEnabled = enabled;
                OnPropertyChanged("ClanArmyJoinBlockEnabled");
            }
        }

        internal void ReconcileRtsCameraFromRuntime(bool enabled)
        {
            if (_rtsCameraEnabled != enabled)
            {
                _rtsCameraEnabled = enabled;
                OnPropertyChanged("RtsCameraEnabled");
            }
        }
    }

    internal static class McmOptionHost
    {
        internal static void ReconcileFromRuntime()
        {
            yiguPlusPatchSettings settings;
            try
            {
                settings = yiguPlusPatchSettings.Instance;
            }
            catch (Exception ex)
            {
                RuntimeState.Log("MCM_SETTINGS_UNAVAILABLE exception=" + ex.GetType().FullName + " message=" + ex.Message);
                return;
            }
            if (settings == null)
            {
                RuntimeState.Log("MCM_SETTINGS_NOT_READY target=" + RuntimeState.Target
                    + " siege_target=" + RuntimeState.SiegeTarget
                    + " skill_cap=" + RuntimeState.SkillCapEnabled
                    + " riding_cap=" + RuntimeState.RidingCap
                    + " riding_cap_enabled=" + RuntimeState.RidingCapEnabled
                    + " kill_mount_on_rider_death=" + RuntimeState.KillMountOnRiderDeath
                    + " agent_slot_budget_enabled=" + RuntimeState.AgentSlotBudgetEnabled
                    + " max_agent_slots=" + RuntimeState.MaxAgentSlots
                    + " encyclopedia_remote_talk_enabled=" + RuntimeState.EncyclopediaRemoteTalkEnabled
                    + " clan_recall_all_enabled=" + RuntimeState.ClanRecallAllEnabled
                    + " clan_army_join_block_enabled=" + RuntimeState.ClanArmyJoinBlockEnabled
                    + " rts_camera_enabled=" + RuntimeState.RtsCameraEnabled
                    + "; settings will read the runtime target when MCM registers them");
                return;
            }
            settings.ReconcileFromRuntime(RuntimeState.Target, RuntimeState.SiegeTarget);
            settings.ReconcilePlayerSkillCapFromRuntime(RuntimeState.SkillCapEnabled);
            settings.ReconcileRidingCapFromRuntime(RuntimeState.RidingCapEnabled, RuntimeState.RidingCap);
            settings.ReconcileKillMountOnRiderDeathFromRuntime(RuntimeState.KillMountOnRiderDeath);
            settings.ReconcileAgentSlotBudgetFromRuntime(RuntimeState.AgentSlotBudgetEnabled, RuntimeState.MaxAgentSlots);
            settings.ReconcileEncyclopediaRemoteTalkFromRuntime(RuntimeState.EncyclopediaRemoteTalkEnabled);
            settings.ReconcileClanRecallAllFromRuntime(RuntimeState.ClanRecallAllEnabled);
            settings.ReconcileClanArmyJoinBlockFromRuntime(RuntimeState.ClanArmyJoinBlockEnabled);
            settings.ReconcileRtsCameraFromRuntime(RuntimeState.RtsCameraEnabled);
            RuntimeState.Log("MCM_SETTINGS_READY id=" + settings.Id + " target=" + RuntimeState.Target
                + " siege_target=" + RuntimeState.SiegeTarget
                + " skill_cap=" + RuntimeState.SkillCapEnabled
                + " riding_cap=" + RuntimeState.RidingCap
                + " riding_cap_enabled=" + RuntimeState.RidingCapEnabled
                + " kill_mount_on_rider_death=" + RuntimeState.KillMountOnRiderDeath
                + " agent_slot_budget_enabled=" + RuntimeState.AgentSlotBudgetEnabled
                + " max_agent_slots=" + RuntimeState.MaxAgentSlots
                + " encyclopedia_remote_talk_enabled=" + RuntimeState.EncyclopediaRemoteTalkEnabled
                + " clan_recall_all_enabled=" + RuntimeState.ClanRecallAllEnabled
                + " clan_army_join_block_enabled=" + RuntimeState.ClanArmyJoinBlockEnabled
                + " rts_camera_enabled=" + RuntimeState.RtsCameraEnabled
                + " format=" + settings.FormatType);
        }
    }
}
