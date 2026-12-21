using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using TaleWorlds.MountAndBlade;

namespace FreeBattleSize.NativeSpike
{
    /// <summary>
    /// Diagnostic-only in-process probe for the FreeBattleSize Task 1 gate.
    /// It never writes game files or persistent configuration. The only
    /// product-like change is one eight-byte code patch in the live process,
    /// which is restored in-process before the probe finishes.
    /// </summary>
    public class SubModule : MBSubModuleBase
    {
        internal const string ProbeVersion = "fbs-native-spike/3";
        internal const string ExpectedNativeSha256 =
            "2A5E0E0B15513EBB7052D747A621B82C50EE834553EBA283B33BBBC33766E12A";
        internal const long GetterRva = 0x6F93B0L;
        internal const int VanillaAgents = 2040;
        internal const int TierRequest = 3000;         // capacity model target tier
        internal const int GateRequest = 1500;         // one real field battle for this gate
        internal const int MarginAgents = 64;
        internal const int RequiredAgents = 6064;       // 2 * 3000 + 64
        internal const int GateRequiredAgents = 3064;   // 2 * 1500 + 64
        internal const int ProbeCapacity = 8160;         // 4 * 2040, >= 6064

        private static readonly object Gate = new object();
        private static readonly object LogLock = new object();
        private static string _logPath;
        private static string _mode = "baseline";
        private static bool _initAttempted;
        private static bool _initDone;
        private static bool _patched;
        private static bool _missionAttached;
        private static IntPtr _target;
        private static IntPtr _nativeProbeHandle;
        private static InstallDelegate _install;
        private static RollbackDelegate _rollback;
        private static string _lastRollback = "not-requested";

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate uint InstallDelegate(
            IntPtr target, uint expected, uint requested, StringBuilder detail, uint detailSize);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate uint RollbackDelegate(
            IntPtr target, uint expected, uint restore, StringBuilder detail, uint detailSize);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr LoadLibraryW(string fileName);

        [DllImport("kernel32.dll", CharSet = CharSet.Ansi, SetLastError = true)]
        private static extern IntPtr GetProcAddress(IntPtr module, string procName);

        static SubModule()
        {
            _logPath = Environment.GetEnvironmentVariable("FBS_SPIKE_LOG");
            if (string.IsNullOrEmpty(_logPath))
            {
                _logPath = @"D:\dsh-work\.testdata\FreeBattleSize\Logs\fbs-native-spike.log";
            }
            string requestedMode = Environment.GetEnvironmentVariable("FBS_SPIKE_MODE");
            if (!string.IsNullOrEmpty(requestedMode))
            {
                _mode = requestedMode.Trim().ToLowerInvariant();
            }
        }

        internal static string Mode
        {
            get { return _mode; }
        }

        internal static bool Patched
        {
            get { return _patched; }
        }

        internal static void Log(string message)
        {
            try
            {
                lock (LogLock)
                {
                    string directory = Path.GetDirectoryName(_logPath);
                    if (!string.IsNullOrEmpty(directory))
                    {
                        Directory.CreateDirectory(directory);
                    }
                    string line = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture)
                        + " " + message + Environment.NewLine;
                    File.AppendAllText(_logPath, line, new UTF8Encoding(false));
                }
            }
            catch
            {
                // Logging must never prevent the diagnostic module from loading.
            }
        }

        internal static void LogException(string tag, Exception ex)
        {
            Log(tag + " " + ex.GetType().FullName + ": " + ex.Message);
            Log(tag + "_STACK " + (ex.StackTrace ?? "<none>").Replace("\r", "").Replace("\n", " | "));
            Exception inner = ex.InnerException;
            int depth = 0;
            while (inner != null && depth < 4)
            {
                Log(tag + "_INNER" + depth + " " + inner.GetType().FullName + ": " + inner.Message);
                inner = inner.InnerException;
                depth++;
            }
        }

        protected override void OnSubModuleLoad()
        {
            Log("SUBMODULE_LOAD version=" + ProbeVersion + " pid=" + Process.GetCurrentProcess().Id
                + " mode=" + _mode + " log=" + _logPath);
        }

        protected override void OnSubModuleUnloaded()
        {
            Log("SUBMODULE_UNLOADED version=" + ProbeVersion);
        }

        protected override void OnBeforeInitialModuleScreenSetAsRoot()
        {
            EnsureInitialized();
        }

        protected override void OnApplicationTick(float dt)
        {
            if (!_initAttempted)
            {
                EnsureInitialized();
            }
        }

        public override void OnMissionBehaviorInitialize(Mission mission)
        {
            try
            {
                EnsureInitialized();
                if (mission == null)
                {
                    Log("MISSION_INIT_NULL");
                    return;
                }
                if (_missionAttached)
                {
                    Log("MISSION_EXTRA_BEHAVIOR_SKIPPED first_mission_still_attached=True");
                    return;
                }
                _missionAttached = true;
                mission.AddMissionBehavior(new ProbeMissionBehavior());
                Log("MISSION_BEHAVIOR_ADDED mission=" + mission.GetHashCode()
                    + " patched=" + _patched + " mode=" + _mode);
            }
            catch (Exception ex)
            {
                LogException("MISSION_BEHAVIOR_INIT_ERROR", ex);
            }
        }

        public override void OnGameEnd(TaleWorlds.Core.Game game)
        {
            Log("GAME_END mode=" + _mode + " patched=" + _patched + " last_rollback=" + _lastRollback);
        }

        private static void EnsureInitialized()
        {
            lock (Gate)
            {
                if (_initAttempted || _initDone)
                {
                    return;
                }
                _initAttempted = true;
                try
                {
                    Initialize();
                    _initDone = true;
                }
                catch (Exception ex)
                {
                    LogException("INIT_ERROR", ex);
                }
            }
        }

        private static void Initialize()
        {
            Log("INIT_BEGIN mode=" + _mode);
            Log("CONSTANTS version=" + ProbeVersion + " tierLimit=" + TierRequest
                + " gateRequest=" + GateRequest + " marginAgents=" + MarginAgents
                + " requiredAgents=" + RequiredAgents + " gateRequiredAgents=" + GateRequiredAgents
                + " candidateCapacity=" + ProbeCapacity + " getterRva=0x" + GetterRva.ToString("X", CultureInfo.InvariantCulture)
                + " expectedNativeSha256=" + ExpectedNativeSha256);

            string gameBin = Path.GetDirectoryName(typeof(MBSubModuleBase).Assembly.Location);
            string nativeFile = Path.Combine(gameBin, "TaleWorlds.Native.dll");
            Log("NATIVE_FILE path=" + nativeFile + " length=" + new FileInfo(nativeFile).Length);
            string actualHash = ComputeSha256(nativeFile);
            bool hashOk = string.Equals(actualHash, ExpectedNativeSha256, StringComparison.OrdinalIgnoreCase);
            Log("HASH_CHECK actual=" + actualHash + " expected=" + ExpectedNativeSha256 + " match=" + hashOk);
            if (!hashOk)
            {
                Log("GATE_ABORT hash mismatch; no memory patch attempted");
                return;
            }

            IntPtr nativeBase = IntPtr.Zero;
            foreach (ProcessModule module in Process.GetCurrentProcess().Modules)
            {
                if (string.Equals(module.ModuleName, "TaleWorlds.Native.dll", StringComparison.OrdinalIgnoreCase))
                {
                    nativeBase = module.BaseAddress;
                    break;
                }
            }
            if (nativeBase == IntPtr.Zero)
            {
                Log("GATE_ABORT TaleWorlds.Native.dll not present in current process modules");
                return;
            }
            _target = new IntPtr(nativeBase.ToInt64() + GetterRva);
            Log("TARGET module_base=0x" + nativeBase.ToInt64().ToString("X", CultureInfo.InvariantCulture)
                + " rva=0x" + GetterRva.ToString("X", CultureInfo.InvariantCulture)
                + " address=0x" + _target.ToInt64().ToString("X", CultureInfo.InvariantCulture));

            int apiOriginal = ReadApiCapacity();
            int logicOriginal = ReadLogicCapacity(true);
            Log("ORIGINAL_READBACK api=" + apiOriginal + " logic=" + logicOriginal
                + " raw=" + Hex(ReadBytes(_target, 8)));

            if (_mode != "smoke" && _mode != "request1500")
            {
                Log("BASELINE_ONLY mode=" + _mode + " patch_installed=False request_override=False");
                return;
            }

            string probeDll = Path.Combine(Path.GetDirectoryName(typeof(SubModule).Assembly.Location),
                                           "fbs_native_probe.dll");
            _nativeProbeHandle = LoadLibraryW(probeDll);
            if (_nativeProbeHandle == IntPtr.Zero)
            {
                Log("GATE_ABORT LoadLibraryW failed path=" + probeDll + " win32_error="
                    + Marshal.GetLastWin32Error());
                return;
            }
            IntPtr installPtr = GetProcAddress(_nativeProbeHandle, "fbs_probe_install");
            IntPtr rollbackPtr = GetProcAddress(_nativeProbeHandle, "fbs_probe_rollback");
            if (installPtr == IntPtr.Zero || rollbackPtr == IntPtr.Zero)
            {
                Log("GATE_ABORT probe export missing install=0x" + installPtr.ToInt64().ToString("X", CultureInfo.InvariantCulture)
                    + " rollback=0x" + rollbackPtr.ToInt64().ToString("X", CultureInfo.InvariantCulture));
                return;
            }
            _install = (InstallDelegate)Marshal.GetDelegateForFunctionPointer(installPtr, typeof(InstallDelegate));
            _rollback = (RollbackDelegate)Marshal.GetDelegateForFunctionPointer(rollbackPtr, typeof(RollbackDelegate));
            Log("PROBE_LOADED path=" + probeDll + " install_export=0x"
                + installPtr.ToInt64().ToString("X", CultureInfo.InvariantCulture) + " rollback_export=0x"
                + rollbackPtr.ToInt64().ToString("X", CultureInfo.InvariantCulture));

            // First install is an immediate readback test; it is then rolled
            // back and verified before the diagnostic session's install.
            CallInstall("INSTALL_SELFTEST", apiOriginal, logicOriginal);
            if (!_patched)
            {
                Log("GATE_ABORT first install failed");
                return;
            }
            CallRollback("ROLLBACK_SELFTEST");

            if (_mode == "request1500")
            {
                ApplyRequest1500();
            }

            int apiBeforeFinal = ReadApiCapacity();
            int logicBeforeFinal = ReadLogicCapacity(true);
            CallInstall("INSTALL_FINAL", apiBeforeFinal, logicBeforeFinal);
            if (!_patched)
            {
                Log("GATE_ABORT final install failed");
                return;
            }

            if (_mode == "request1500")
            {
                Log("REQUEST_READY mode=request1500 gateRequest=" + GateRequest + " patched=" + _patched);
            }
            else
            {
                Log("SMOKE_READY mode=" + _mode + " vanilla_battle_size_requested=True patched=" + _patched);
            }
        }

        private static void CallInstall(string tag, int apiBefore, int logicBefore)
        {
            StringBuilder detail = new StringBuilder(512);
            uint rc = _install(_target, (uint)VanillaAgents, (uint)ProbeCapacity, detail, (uint)detail.Capacity);
            if (rc == 0)
            {
                _patched = true;
            }
            int apiAfter = -1;
            int logicAfter = -1;
            string postError = "";
            try
            {
                apiAfter = ReadApiCapacity();
                logicAfter = ReadLogicCapacity(true);
            }
            catch (Exception ex)
            {
                postError = " post_exception=" + ex.GetType().Name + ":" + ex.Message;
                LogException(tag + "_POST_ERROR", ex);
            }
            Log(tag + " rc=" + rc + " detail=\"" + detail.ToString() + "\""
                + " api_before=" + apiBefore + " api_after=" + apiAfter
                + " logic_before=" + logicBefore + " logic_after=" + logicAfter
                + " raw_after=" + Hex(ReadBytes(_target, 8))
                + " patched=" + _patched + postError);
        }

        private static void CallRollback(string tag)
        {
            if (!_patched || _rollback == null)
            {
                Log(tag + " skipped patched=False");
                return;
            }
            StringBuilder detail = new StringBuilder(512);
            uint rc = _rollback(_target, (uint)VanillaAgents, (uint)ProbeCapacity, detail, (uint)detail.Capacity);
            if (rc == 0)
            {
                _patched = false;
            }
            int apiAfter = ReadApiCapacity();
            int logicAfter = ReadLogicCapacity(true);
            _lastRollback = "rc=" + rc + " api=" + apiAfter + " logic=" + logicAfter;
            Log(tag + " rc=" + rc + " detail=\"" + detail.ToString() + "\""
                + " api_after=" + apiAfter + " logic_after=" + logicAfter
                + " raw_after=" + Hex(ReadBytes(_target, 8)) + " patched=" + _patched);
        }

        internal static void RollbackFromMission(string reason)
        {
            lock (Gate)
            {
                if (!_patched)
                {
                    return;
                }
                try
                {
                    CallRollback("ROLLBACK_AFTER_MISSION reason=" + reason);
                }
                catch (Exception ex)
                {
                    LogException("ROLLBACK_AFTER_MISSION_ERROR reason=" + reason, ex);
                }
            }
        }

        private static void ApplyRequest1500()
        {
            try
            {
                Type configType = typeof(BannerlordConfig);
                FieldInfo sizesField = configType.GetField("_battleSizes",
                    BindingFlags.Static | BindingFlags.NonPublic);
                if (sizesField == null)
                {
                    Log("REQUEST_OVERRIDE_ERROR _battleSizes field missing");
                    return;
                }
                int[] sizes = (int[])sizesField.GetValue(null);
                if (sizes == null || sizes.Length < 7)
                {
                    Log("REQUEST_OVERRIDE_ERROR _battleSizes unexpected shape");
                    return;
                }
                int oldSlot = sizes[6];
                PropertyInfo selected = configType.GetProperty("BattleSize", BindingFlags.Static | BindingFlags.Public);
                int oldSelected = -1;
                if (selected != null && selected.CanRead && selected.CanWrite)
                {
                    oldSelected = (int)selected.GetValue(null, null);
                    if (oldSelected != 6)
                    {
                        selected.SetValue(null, 6, null);
                    }
                }
                sizes[6] = GateRequest;
                int newSelected = selected != null && selected.CanRead
                    ? (int)selected.GetValue(null, null) : -1;
                Log("REQUEST_OVERRIDE field=BannerlordConfig._battleSizes[6]" + " old_value=" + oldSlot
                    + " new_value=" + sizes[6] + " selected_index_before=" + oldSelected
                    + " selected_index_after=" + newSelected + " memory_only=True");
            }
            catch (Exception ex)
            {
                LogException("REQUEST_OVERRIDE_ERROR", ex);
            }
        }

        private static int ReadLogicCapacity(bool resetCache)
        {
            Type logicType = typeof(DefaultBattleMissionAgentSpawnLogic);
            FieldInfo cache = logicType.GetField("_maxNumberOfAgentsForMissionCache",
                BindingFlags.Static | BindingFlags.NonPublic);
            if (cache != null && resetCache)
            {
                cache.SetValue(null, 0);
            }
            PropertyInfo property = logicType.GetProperty("MaxNumberOfAgentsForMission",
                BindingFlags.Static | BindingFlags.Public);
            if (property == null)
            {
                throw new MissingFieldException("DefaultBattleMissionAgentSpawnLogic.MaxNumberOfAgentsForMission");
            }
            return (int)property.GetValue(null, null);
        }

        internal static int ReadApiCapacity()
        {
            // MBAPI and its IMBAgent field are internal game types, so read the
            // public engine method through reflection without wrapper libraries.
            Assembly assembly = typeof(MBSubModuleBase).Assembly;
            Type apiType = assembly.GetType("TaleWorlds.MountAndBlade.MBAPI", true);
            FieldInfo field = apiType.GetField("IMBAgent",
                BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic);
            if (field == null)
            {
                throw new MissingFieldException("TaleWorlds.MountAndBlade.MBAPI.IMBAgent");
            }
            object instance = field.GetValue(null);
            if (instance == null)
            {
                throw new InvalidOperationException("MBAPI.IMBAgent is null");
            }
            MethodInfo method = instance.GetType().GetMethod("GetMaximumNumberOfAgents",
                BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
            if (method == null)
            {
                throw new MissingMethodException(instance.GetType().FullName, "GetMaximumNumberOfAgents");
            }
            return Convert.ToInt32(method.Invoke(instance, null), CultureInfo.InvariantCulture);
        }

        internal static string ComputeSha256(string path)
        {
            using (FileStream stream = File.OpenRead(path))
            using (SHA256 sha = SHA256.Create())
            {
                byte[] hash = sha.ComputeHash(stream);
                StringBuilder builder = new StringBuilder(hash.Length * 2);
                for (int i = 0; i < hash.Length; i++)
                {
                    builder.Append(hash[i].ToString("X2", CultureInfo.InvariantCulture));
                }
                return builder.ToString();
            }
        }

        internal static byte[] ReadBytes(IntPtr address, int length)
        {
            byte[] bytes = new byte[length];
            Marshal.Copy(address, bytes, 0, length);
            return bytes;
        }

        internal static string Hex(byte[] bytes)
        {
            if (bytes == null)
            {
                return "<null>";
            }
            StringBuilder builder = new StringBuilder(bytes.Length * 3);
            for (int i = 0; i < bytes.Length; i++)
            {
                if (i > 0)
                {
                    builder.Append(' ');
                }
                builder.Append(bytes[i].ToString("X2", CultureInfo.InvariantCulture));
            }
            return builder.ToString();
        }
    }

    internal sealed class ProbeMissionBehavior : MissionBehavior
    {
        private int _tickCount;
        private double _elapsed;
        private DateTime _lastHeartbeatUtc = DateTime.MinValue;
        private int _maxAgents;
        private int _maxHumans;
        private int _maxMounts;
        private int _createdHumans;
        private int _createdMounts;
        private int _builtHumans;
        private int _builtMounts;
        private bool _finalLogged;
        private bool _tickErrorLogged;

        public override MissionBehaviorType BehaviorType
        {
            get { return MissionBehaviorType.Other; }
        }

        public override void OnBehaviorInitialize()
        {
            try
            {
                Log("MISSION_INIT mode=" + SubModule.Mode + " patched=" + SubModule.Patched
                    + " mission_null=" + (Mission == null));
                string snapshot;
                string error;
                if (TrySnapshot(out snapshot, out error))
                {
                    Log("MISSION_INIT_STATE " + snapshot);
                }
                else
                {
                    Log("MISSION_INIT_STATE_ERROR " + error);
                }
            }
            catch (Exception ex)
            {
                SubModule.LogException("MISSION_INIT_ERROR", ex);
            }
        }

        public override void EarlyStart()
        {
            Log("MISSION_EARLY_START mode=" + SubModule.Mode + " patched=" + SubModule.Patched);
        }

        public override void AfterStart()
        {
            Log("MISSION_AFTER_START mode=" + SubModule.Mode + " patched=" + SubModule.Patched
                + " elapsed=" + _elapsed.ToString("F2", CultureInfo.InvariantCulture));
        }

        public override void OnAgentCreated(Agent agent)
        {
            try
            {
                if (agent == null)
                {
                    return;
                }
                if (agent.IsHuman)
                {
                    _createdHumans++;
                }
                else if (agent.IsMount)
                {
                    _createdMounts++;
                }
                int events = _createdHumans + _createdMounts;
                if (events == 1 || events % 100 == 0)
                {
                    Log("AGENT_CREATED events=" + events + " human_events=" + _createdHumans
                        + " mount_events=" + _createdMounts + " index=" + agent.Index
                        + " is_human=" + agent.IsHuman + " is_mount=" + agent.IsMount);
                }
            }
            catch (Exception ex)
            {
                if (!_tickErrorLogged)
                {
                    _tickErrorLogged = true;
                    SubModule.LogException("AGENT_CREATED_ERROR", ex);
                }
            }
        }

        public override void OnAgentBuild(Agent agent, TaleWorlds.Core.Banner banner)
        {
            try
            {
                if (agent == null)
                {
                    return;
                }
                if (agent.IsHuman)
                {
                    _builtHumans++;
                }
                else if (agent.IsMount)
                {
                    _builtMounts++;
                }
                int events = _builtHumans + _builtMounts;
                if (events == 1 || events % 100 == 0)
                {
                    Log("AGENT_BUILT events=" + events + " human_events=" + _builtHumans
                        + " mount_events=" + _builtMounts + " index=" + agent.Index);
                }
            }
            catch (Exception ex)
            {
                if (!_tickErrorLogged)
                {
                    _tickErrorLogged = true;
                    SubModule.LogException("AGENT_BUILT_ERROR", ex);
                }
            }
        }

        public override void OnMissionTick(float dt)
        {
            _tickCount++;
            _elapsed += dt;
            DateTime now = DateTime.UtcNow;
            if (_lastHeartbeatUtc != DateTime.MinValue
                && (now - _lastHeartbeatUtc).TotalMilliseconds < 500.0)
            {
                return;
            }
            _lastHeartbeatUtc = now;
            try
            {
                string snapshot;
                string error;
                if (TrySnapshot(out snapshot, out error))
                {
                    Log("MISSION_TICK ticks=" + _tickCount + " elapsed="
                        + _elapsed.ToString("F3", CultureInfo.InvariantCulture) + " " + snapshot);
                }
                else
                {
                    Log("MISSION_TICK_ERROR ticks=" + _tickCount + " error=" + error);
                }
            }
            catch (Exception ex)
            {
                Log("MISSION_TICK_ERROR ticks=" + _tickCount + " exception=" + ex.GetType().Name + ":" + ex.Message);
                if (!_tickErrorLogged)
                {
                    _tickErrorLogged = true;
                    SubModule.LogException("MISSION_TICK_EXCEPTION", ex);
                }
            }
        }

        public override void OnEndMissionInternal()
        {
            Finish("end-internal");
        }

        public override void OnRemoveBehavior()
        {
            Finish("remove-behavior");
        }

        private void Finish(string reason)
        {
            if (_finalLogged)
            {
                return;
            }
            _finalLogged = true;
            string snapshot;
            string error;
            string state = TrySnapshot(out snapshot, out error) ? snapshot : "ERROR=" + error;
            Log("MISSION_FINISH reason=" + reason + " mode=" + SubModule.Mode + " patched=" + SubModule.Patched
                + " ticks=" + _tickCount + " elapsed=" + _elapsed.ToString("F3", CultureInfo.InvariantCulture)
                + " created_humans=" + _createdHumans + " created_mounts=" + _createdMounts
                + " built_humans=" + _builtHumans + " built_mounts=" + _builtMounts
                + " " + state);
            SubModule.RollbackFromMission(reason);
        }

        private bool TrySnapshot(out string snapshot, out string error)
        {
            snapshot = "";
            error = "";
            try
            {
                Mission mission = Mission;
                if (mission == null)
                {
                    error = "mission-null";
                    return false;
                }
                int total = 0;
                int humans = 0;
                int mounts = 0;
                int others = 0;
                int activeHumans = 0;
                foreach (Agent agent in mission.Agents)
                {
                    total++;
                    if (agent.IsHuman)
                    {
                        humans++;
                        if (agent.IsActive())
                        {
                            activeHumans++;
                        }
                    }
                    else if (agent.IsMount)
                    {
                        mounts++;
                    }
                    else
                    {
                        others++;
                    }
                }
                if (total > _maxAgents) _maxAgents = total;
                if (humans > _maxHumans) _maxHumans = humans;
                if (mounts > _maxMounts) _maxMounts = mounts;
                int apiMax = SubModule.ReadApiCapacity();
                int logicMax = DefaultBattleMissionAgentSpawnLogic.MaxNumberOfAgentsForMission;
                snapshot = "mode=" + SubModule.Mode + " patched=" + SubModule.Patched
                    + " agents=" + total + " max_agents=" + _maxAgents
                    + " humans=" + humans + " max_humans=" + _maxHumans
                    + " mounts=" + mounts + " max_mounts=" + _maxMounts
                    + " others=" + others + " active_humans=" + activeHumans
                    + " api_max=" + apiMax + " logic_max=" + logicMax
                    + " mission_mode=" + mission.Mode.ToString()
                    + " is_field_battle=" + mission.IsFieldBattle
                    + " is_naval_battle=" + mission.IsNavalBattle
                    + " mission_ended=" + mission.MissionEnded;
                return true;
            }
            catch (Exception ex)
            {
                error = ex.GetType().Name + ":" + ex.Message;
                return false;
            }
        }

        private void Log(string message)
        {
            SubModule.Log(message);
        }
    }
}
