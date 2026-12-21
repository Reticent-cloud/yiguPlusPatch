using System;
using MCM.Abstractions.Attributes;
using MCM.Abstractions.Attributes.v2;
using MCM.Abstractions.Base.Global;

namespace FreeBattleSize
{
    /// <summary>
    /// MCMv5 global settings page for FreeBattleSize. The MCM JSON format is
    /// intentionally disabled ("none"): RuntimeState writes the module's existing
    /// config.txt so the UI and manual editing share one persistent source of truth.
    /// </summary>
    public sealed class FreeBattleSizeSettings : AttributeGlobalSettings<FreeBattleSizeSettings>
    {
        private int _targetBattleSize = RuntimeState.Target;
        private int _siegeBattleSize = RuntimeState.SiegeTarget;
        private bool _playerSkillCapEnabled = RuntimeState.SkillCapEnabled;

        public override string Id { get { return "FreeBattleSize"; } }
        public override string DisplayName { get { return "FreeBattleSize 战场人数"; } }
        public override string FolderName { get { return "FreeBattleSize"; } }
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
    }

    internal static class McmOptionHost
    {
        internal static void ReconcileFromRuntime()
        {
            FreeBattleSizeSettings settings;
            try
            {
                settings = FreeBattleSizeSettings.Instance;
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
                    + "; settings will read the runtime target when MCM registers them");
                return;
            }
            settings.ReconcileFromRuntime(RuntimeState.Target, RuntimeState.SiegeTarget);
            settings.ReconcilePlayerSkillCapFromRuntime(RuntimeState.SkillCapEnabled);
            RuntimeState.Log("MCM_SETTINGS_READY id=" + settings.Id + " target=" + RuntimeState.Target
                + " siege_target=" + RuntimeState.SiegeTarget
                + " skill_cap=" + RuntimeState.SkillCapEnabled + " format=" + settings.FormatType);
        }
    }
}
