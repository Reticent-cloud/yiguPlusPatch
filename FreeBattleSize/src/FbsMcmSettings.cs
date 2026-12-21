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

        public override string Id { get { return "FreeBattleSize"; } }
        public override string DisplayName { get { return "FreeBattleSize 战场人数"; } }
        public override string FolderName { get { return "FreeBattleSize"; } }
        public override string FormatType { get { return "none"; } }

        [SettingPropertyInteger("目标战场人数", RuntimeState.MinTarget, RuntimeState.MaxTarget, "0",
            Order = 0, RequireRestart = false,
            HintText = "每方上阵士兵的目标人数，范围 200–4000。1500 与 2000 档已实机验证，更高数值属于实验档。修改会写回本模组的 config.txt，并在下一场野战生效，无需重启游戏；原生容量层仍只在主菜单安装一次。")]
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

        internal void ReconcileFromRuntime(int target)
        {
            if (_targetBattleSize != target)
            {
                _targetBattleSize = target;
                OnPropertyChanged("TargetBattleSize");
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
                    + "; settings will read the runtime target when MCM registers them");
                return;
            }
            settings.ReconcileFromRuntime(RuntimeState.Target);
            RuntimeState.Log("MCM_SETTINGS_READY id=" + settings.Id + " target=" + RuntimeState.Target
                + " format=" + settings.FormatType);
        }
    }
}
