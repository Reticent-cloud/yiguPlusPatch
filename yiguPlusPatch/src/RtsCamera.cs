using System;
using System.Collections.Generic;
using System.Globalization;
using System.Reflection;
using System.Text;
using TaleWorlds.Core;
using TaleWorlds.Engine;
using TaleWorlds.Library;
using TaleWorlds.MountAndBlade;
using TaleWorlds.MountAndBlade.View.Screens;
using TaleWorlds.ScreenSystem;
using TWInput = TaleWorlds.InputSystem.Input;
using InputKey = TaleWorlds.InputSystem.InputKey;

namespace yiguPlusPatch
{
    /// <summary>
    /// Pure camera math for the RTS free camera (v0.2.18). Kept free of game
    /// state so the offline contract tests can verify the arithmetic.
    ///
    /// Convention: the camera looks along yaw on the ground plane
    /// (forward = (cos yaw, sin yaw)), pitch is the downward tilt of the view
    /// (camera sits above and behind the focus point), distance is the
    /// focus-to-camera distance. right = (sin yaw, -cos yaw).
    /// </summary>
    internal static class RtsCameraMath
    {
        internal const float MinPitch = 0.25f;
        internal const float MaxPitch = 1.40f;
        internal const float MinDistance = 10f;
        internal const float MaxDistance = 260f;
        internal const float DefaultPitch = 0.85f;
        internal const float DefaultDistance = 38f;
        internal const float YawMouseSensitivity = 0.0022f;
        internal const float PitchMouseSensitivity = 0.0022f;
        internal const float KeyRotateSpeed = 1.6f;
        internal const float ZoomPerScroll = 10f;
        internal const float ScrollNotch = 120f;
        internal const float MinPanSpeed = 12f;
        internal const float PanSpeedPerDistance = 0.22f;
        internal const float ShiftMultiplier = 3.5f;
        internal const float VerticalSpeed = 30f;
        // MissionScreen only re-applies FOV/near/far to a CustomCamera when its
        // own zoom amount is non-zero, so the RTS camera must set its projection
        // itself. The vanilla third-person camera uses a 12500m far plane; with a
        // tiny default far plane far terrain nodes and agents were clipped, which
        // left the map edge looking like a blue void.
        internal const float FieldOfViewDegrees = 65f;
        internal const float NearClipPlane = 0.1f;
        internal const float FarClipPlane = 12500f;
        internal const float DefaultAspect = 1.7777778f;

        internal static float ClampPitch(float pitch)
        {
            if (float.IsNaN(pitch)) return DefaultPitch;
            if (pitch < MinPitch) return MinPitch;
            if (pitch > MaxPitch) return MaxPitch;
            return pitch;
        }

        internal static float ClampDistance(float distance)
        {
            if (float.IsNaN(distance)) return DefaultDistance;
            if (distance < MinDistance) return MinDistance;
            if (distance > MaxDistance) return MaxDistance;
            return distance;
        }

        internal static float NormalizeYaw(float yaw)
        {
            if (float.IsNaN(yaw) || float.IsInfinity(yaw)) return 0f;
            double twoPi = Math.PI * 2.0;
            double value = yaw;
            value = value % twoPi;
            if (value > Math.PI) value -= twoPi;
            if (value < -Math.PI) value += twoPi;
            return (float)value;
        }

        internal static float ForwardX(float yaw)
        {
            return (float)Math.Cos(yaw);
        }

        internal static float ForwardY(float yaw)
        {
            return (float)Math.Sin(yaw);
        }

        internal static float RightX(float yaw)
        {
            return (float)Math.Sin(yaw);
        }

        internal static float RightY(float yaw)
        {
            return -(float)Math.Cos(yaw);
        }

        internal static float CameraPosX(float focusX, float yaw, float pitch, float distance)
        {
            return focusX - (float)Math.Cos(yaw) * (float)Math.Cos(pitch) * distance;
        }

        internal static float CameraPosY(float focusY, float yaw, float pitch, float distance)
        {
            return focusY - (float)Math.Sin(yaw) * (float)Math.Cos(pitch) * distance;
        }

        internal static float CameraPosZ(float focusZ, float pitch, float distance)
        {
            return focusZ + (float)Math.Sin(pitch) * distance;
        }

        internal static float PanSpeed(float distance, bool fast)
        {
            float baseSpeed = MinPanSpeed + Math.Max(0f, distance) * PanSpeedPerDistance;
            return fast ? baseSpeed * ShiftMultiplier : baseSpeed;
        }

        internal static float YawFromLook(float lookX, float lookY)
        {
            if (lookX == 0f && lookY == 0f) return 0f;
            return (float)Math.Atan2(lookY, lookX);
        }

        internal static float YawAfterMouse(float yaw, float mouseX)
        {
            return NormalizeYaw(yaw - mouseX * YawMouseSensitivity);
        }

        internal static float PitchAfterMouse(float pitch, float mouseY)
        {
            return ClampPitch(pitch + mouseY * PitchMouseSensitivity);
        }

        internal static float DistanceAfterScroll(float distance, float scroll)
        {
            // Input.DeltaMouseScroll is raw wheel units (~120 per notch); scale
            // it to notches before applying ZoomPerScroll so one notch does not
            // slam the camera straight to the min/max distance.
            return ClampDistance(distance - (scroll / ScrollNotch) * ZoomPerScroll);
        }
    }

    /// <summary>
    /// Pure helpers for the RTS command / time-control parts (v0.2.19).
    /// </summary>
    internal static class RtsCommandMath
    {
        internal const float SlowMotionFactor = 0.25f;
        internal const float PickRadiusNormalized = 0.12f;
        internal const float DragThresholdPixels = 6f;
        internal const float MarkerPickRadiusNormalized = 0.085f;
        internal const float MinMarkerPickRadiusPixels = 40f;
        internal const float MinDragLineLength = 1f;

        internal static float MarkerPickRadiusPixels(float screenHeight)
        {
            if (float.IsNaN(screenHeight) || float.IsInfinity(screenHeight) || screenHeight <= 0f)
            {
                screenHeight = 1080f;
            }
            float pixels = screenHeight * MarkerPickRadiusNormalized;
            if (pixels < MinMarkerPickRadiusPixels) pixels = MinMarkerPickRadiusPixels;
            return pixels;
        }

        internal static float ClampRealDelta(float dt)
        {
            if (float.IsNaN(dt) || dt < 0f) return 0f;
            if (dt > 0.1f) return 0.1f;
            return dt;
        }

        internal static int FormationIndexFromDigit(int digit)
        {
            if (digit < 1 || digit > 8) return -1;
            return digit - 1;
        }

        internal static bool IsAllFormationsDigit(int digit)
        {
            return digit == 0;
        }

        internal static float ScreenDistanceSquared(float x1, float y1, float x2, float y2, float aspect)
        {
            float dx = (x1 - x2) * aspect;
            float dy = y1 - y2;
            return dx * dx + dy * dy;
        }

        internal static bool IsWithinPickRadius(float distanceSquared, float radius)
        {
            if (radius <= 0f) return false;
            return distanceSquared <= radius * radius;
        }

        internal static float DistanceSquared2D(float x1, float y1, float x2, float y2)
        {
            float dx = x1 - x2;
            float dy = y1 - y2;
            return dx * dx + dy * dy;
        }

        internal static string FormationLabel(int formationClass)
        {
            switch (formationClass)
            {
                case 0: return "步兵";
                case 1: return "远程";
                case 2: return "骑兵";
                case 3: return "骑射";
                case 4: return "散兵";
                case 5: return "重步兵";
                case 6: return "轻骑兵";
                case 7: return "重骑兵";
                default: return "编队";
            }
        }
    }

    /// <summary>
    /// Empty ScreenLayer whose only job is to keep the mouse cursor visible while
    /// the RTS view is active. ScreenManager.UpdateMouseVisibility shows the cursor
    /// when any active ScreenLayer requests it; MissionScreen rewrites only its own
    /// SceneLayer restrictions each frame, so this tiny side layer survives. It has
    /// no widgets and never hit-tests or takes focus, so clicks still reach our
    /// MissionBehavior through the global Input state.
    /// </summary>
    internal sealed class RtsMouseLayer : ScreenLayer
    {
        internal RtsMouseLayer() : base("RtsMouse", 1)
        {
            InputRestrictions.SetMouseVisibility(true);
        }

        protected override void OnActivate()
        {
            base.OnActivate();
            InputRestrictions.SetMouseVisibility(true);
        }
    }

    /// <summary>
    /// RTS free camera + command system (v0.2.19), modeled on the community
    /// "RTS Camera" mod's core: F10 toggles a top-down free camera in battles,
    /// WASD pans over the ground, RMB-drag / Q/E rotates the view, Space/Z and
    /// the mouse wheel change altitude, Shift speeds up panning. While active the
    /// player's character is handed to the AI (the same Controller switch vanilla
    /// uses when the player becomes a ghost) and is returned to the player on
    /// exit. The camera is attached through the vanilla MissionScreen.CustomCamera
    /// hook (the same hook YiGu's own fixed battle camera uses), so this feature
    /// installs no Harmony patches and does not touch any YiGu-protected method.
    ///
    /// Command system: LMB / vanilla 1-8 / Backspace-F1-F9 select a formation
    /// (Ctrl adds or toggles), RMB on ground moves selected formations, RMB on an
    /// enemy or MMB on an enemy / enemy formation orders a locked targeted charge
    /// (MovementOrderChargeToTarget + TargetFormation, v0.2.21), 0 selects all and
    /// Delete clears. Selected formations are outlined blue and the focused enemy
    /// red. RMB drag rotates the camera (click vs drag threshold), so the mouse
    /// cursor stays free for command clicks. v0.2.21 adds persistent destination
    /// markers (box + path + banner) and clamps the camera/focus inside the mission
    /// boundaries so the map edge never turns into void.
    ///
    /// Death takeover: while the RTS view is active, if the current main agent
    /// falls the behavior takes over a surviving friendly human agent (preferring
    /// the same formation; vanilla's Team.DelegateCommandToAI is undone and the
    /// OrderController/formation PlayerOwner are pointed at the new commander) and
    /// keeps him AI-controlled for as long as the RTS view stays on. F10 then
    /// hands direct control to that successor. G performs a manual takeover of
    /// the friendly unit under the cursor (or current/selected/nearest friendly)
    /// and leaves the RTS view so the player controls that unit directly.
    ///
    /// Time control: P toggles MissionState.Current.Paused (camera/commands still
    /// work while paused), [ toggles a vanilla Mission.TimeSpeedRequest slow-motion
    /// factor of 0.25, ] toggles vanilla fast-forward (SetFastForwardingFromUI) and
    /// \ resets to normal speed. Time control is always reset when the RTS view
    /// ends so it can never leave the mission paused/slowed/accelerated.
    /// </summary>
    public sealed class RtsCameraBehavior : MissionBehavior
    {
        private const int TimeSpeedRequestId = 1381266177;

        private static RtsCameraBehavior _activeInstance;

        internal static bool IsRtsViewActive
        {
            get { return _activeInstance != null && _activeInstance._active; }
        }

        private static readonly FieldInfo FormationPlayerOwnerField =
            typeof(Formation).GetField("_playerOwner", BindingFlags.Instance | BindingFlags.NonPublic);

        private static readonly uint OwnContourColor = new Color(0.25f, 0.65f, 1f, 1f).ToUnsignedInteger();
        private static readonly uint TargetContourColor = new Color(1f, 0.25f, 0.25f, 1f).ToUnsignedInteger();

        private static readonly InputKey[] FormationDigitKeys = new InputKey[]
        {
            InputKey.D1, InputKey.D2, InputKey.D3, InputKey.D4,
            InputKey.D5, InputKey.D6, InputKey.D7, InputKey.D8
        };

        private bool _active;
        private MissionScreen _screen;
        private Camera _camera;
        private RtsMouseLayer _mouseLayer;
        private Agent _rtsControlledAgent;
        private Agent _commanderAgent;
        private Formation _lastCommandFormation;
        private Vec3 _lastCommanderPosition;
        private bool _hasLastCommanderPosition;

        private float _focusX;
        private float _focusY;
        private float _focusZ;
        private float _yaw;
        private float _pitch;
        private float _distance;

        private bool _rmbDown;
        private bool _rmbDragging;
        private float _rmbStartPixelX;
        private float _rmbStartPixelY;

        private bool _lmbDown;
        private bool _lmbDragging;
        private float _lmbStartPixelX;
        private float _lmbStartPixelY;
        private bool _lmbHasStartGround;
        private Vec3 _lmbStartGround;
        private bool _lmbHasCurrentGround;
        private Vec3 _lmbCurrentGround;

        private string _noticeText = "";
        private float _noticeUntil;

        private bool _hasInputFrame;
        private int _lastInputFrame;
        private float _lastInputTime;

        private bool _timePausedByRts;
        private bool _slowMotionAdded;
        private bool _fastForwardByRts;
        private bool _takeoverWaitLogged;
        private bool _missionCleanupLogged;
        private float _nextTakeoverAttemptTime;
        private float _nextHighlightRefreshTime;
        private float _fallbackHelpAt;

        private Formation _targetFormation;
        private readonly Dictionary<Formation, Formation> _chargeTargets = new Dictionary<Formation, Formation>();
        private readonly List<Agent> _highlightedAgents = new List<Agent>();
        private static float _nextBoundaryLogTime;
        private static float _nextCameraFrameLogTime;
        private static float _nextCameraFovLogTime;
        private static float _nextPickMarkerLogTime;

        private static readonly FieldInfo FormationMovementOrderField =
            typeof(Formation).GetField("_movementOrder", BindingFlags.Instance | BindingFlags.NonPublic);
        private static readonly FieldInfo MovementOrderEnumField =
            typeof(MovementOrder).GetField("OrderEnum", BindingFlags.Instance | BindingFlags.Public);

        public override MissionBehaviorType BehaviorType
        {
            get { return MissionBehaviorType.Other; }
        }

        public override void OnMissionTick(float dt)
        {
            Mission mission = Mission.Current;
            if (mission == null)
            {
                CleanupOnMissionEnd();
                return;
            }
            try
            {
                if (!RuntimeState.Enabled || !RuntimeState.RtsCameraEnabled)
                {
                    if (_active) Disable("config-disabled", mission);
                    return;
                }

                // Fast-forward makes MissionState run several OnTick calls in one
                // rendered frame. Deduplicate all discrete input per frame so F10,
                // pauses and orders cannot fire multiple times in one frame.
                int frameNo = TaleWorlds.Engine.Utilities.EngineFrameNo;
                float appTime = MBCommon.GetApplicationTime();
                bool newFrame = !_hasInputFrame || frameNo != _lastInputFrame;
                float realDt = 0f;
                if (newFrame)
                {
                    if (_hasInputFrame) realDt = RtsCommandMath.ClampRealDelta(appTime - _lastInputTime);
                    _hasInputFrame = true;
                    _lastInputFrame = frameNo;
                    _lastInputTime = appTime;
                    RtsOrderUiPatch.ResetScope();

                    // MBCommon.IsPaused is used by the escape menu / engine pause
                    // (our own MissionState pause does not set it), so never process
                    // RTS input while the engine itself is paused.
                    bool enginePaused = MBCommon.IsPaused;
                    bool canToggle = !enginePaused && mission.Mode == MissionMode.Battle && mission.IsDeploymentFinished;
                    bool onMissionScreen = _active && _screen != null && ReferenceEquals(ScreenManager.TopScreen, _screen);
                    if (canToggle && TWInput.IsKeyPressed(InputKey.F10))
                    {
                        if (_active)
                        {
                            if (onMissionScreen) Disable("toggle", mission);
                        }
                        else
                        {
                            Enable(mission);
                        }
                    }
                    if (_active)
                    {
                        if (_screen == null)
                        {
                            Disable("screen-lost", mission);
                        }
                        else if (!enginePaused && ReferenceEquals(ScreenManager.TopScreen, _screen))
                        {
                            RtsOrderUi.Update(mission, true);
                            CheckCommanderAndTakeover(mission, appTime);
                            if (_active)
                            {
                                SyncTargetedCharges(mission);
                                HandleHotkeysAndTime(mission);
                                if (_active)
                                {
                                    UpdateInput(mission, realDt);
                                    if (_active)
                                    {
                                        OrderController markerOrderController = GetOrderController(mission);
                                        RtsDestinationMarkers.Update(mission, markerOrderController);
                                        if (appTime >= _nextHighlightRefreshTime)
                                        {
                                            RefreshHighlights(mission);
                                            _nextHighlightRefreshTime = appTime + 2f;
                                        }
                                    }
                                }
                            }
                        }
                        else
                        {
                            // Escape menu / another screen / engine pause: ignore input.
                            ResetMouseInput();
                        }
                        if (_active) UpdateHud(mission);
                    }
                }
                if (!_active) return;
                if (_screen == null)
                {
                    Disable("screen-lost", mission);
                    return;
                }
                ApplyCamera(mission);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_CAMERA_ERROR", ex);
                try { if (_active) Disable("error", mission); } catch { }
            }
        }

        public override void OnAgentRemoved(Agent affectedAgent, Agent affectorAgent, AgentState agentState, KillingBlow killingBlow)
        {
            if (!_active || affectedAgent == null) return;
            try
            {
                Mission mission = Mission.Current;
                if (affectedAgent == _commanderAgent || affectedAgent == _rtsControlledAgent ||
                    (mission != null && affectedAgent == mission.MainAgent))
                {
                    if (affectedAgent.Formation != null) _lastCommandFormation = affectedAgent.Formation;
                    _lastCommanderPosition = affectedAgent.Position;
                    _hasLastCommanderPosition = true;
                    RuntimeState.Log("RTS_COMMANDER_FALLEN agent=" + SafeAgentName(affectedAgent));
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_COMMANDER_FALLEN_ERROR", ex);
            }
        }

        private void Enable(Mission mission)
        {
            if (_active) return;
            MissionScreen screen = ScreenManager.TopScreen as MissionScreen;
            if (screen == null)
            {
                RuntimeState.Log("RTS_CAMERA_REJECTED reason=mission-screen-missing");
                return;
            }
            if (screen.CustomCamera != null)
            {
                RuntimeState.Log("RTS_CAMERA_REJECTED reason=custom-camera-busy");
                return;
            }
            Camera cam = Camera.CreateCamera();
            if (cam == null)
            {
                RuntimeState.Log("RTS_CAMERA_REJECTED reason=camera-create-failed");
                return;
            }
            try
            {
                cam.FillParametersFrom(screen.CombatCamera);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_CAMERA_CREATE_ERROR", ex);
                try { cam.ReleaseCamera(); } catch { }
                return;
            }

            Agent playerAgent = mission.MainAgent;
            bool hasPlayer = playerAgent != null && playerAgent.IsActive();
            float startZ;
            float lookX;
            float lookY;
            if (hasPlayer)
            {
                Vec3 pos = playerAgent.Position;
                _focusX = pos.x;
                _focusY = pos.y;
                startZ = pos.z;
                Vec3 look = playerAgent.LookDirection;
                lookX = look.x;
                lookY = look.y;
            }
            else
            {
                Vec3 camPos = screen.CombatCamera.Position;
                _focusX = camPos.x;
                _focusY = camPos.y;
                startZ = camPos.z;
                Vec3 forward = screen.CombatCamera.Frame.rotation.f;
                lookX = forward.x;
                lookY = forward.y;
            }
            _focusZ = TerrainZ(mission, _focusX, _focusY, startZ);
            _yaw = RtsCameraMath.YawFromLook(lookX, lookY);
            _pitch = RtsCameraMath.DefaultPitch;
            _distance = RtsCameraMath.DefaultDistance;

            _camera = cam;
            ApplyCamera(mission);
            screen.CustomCamera = cam;
            _screen = screen;
            _active = true;
            _activeInstance = this;

            ResetMouseInput();
            _noticeText = "";
            _noticeUntil = 0f;
            _rtsControlledAgent = null;
            _targetFormation = null;
            _chargeTargets.Clear();
            RtsDestinationMarkers.Reset(mission);
            _takeoverWaitLogged = false;
            _nextTakeoverAttemptTime = 0f;
            _commanderAgent = mission.MainAgent;
            _lastCommandFormation = playerAgent != null ? playerAgent.Formation : null;
            if (hasPlayer)
            {
                _lastCommanderPosition = playerAgent.Position;
                _hasLastCommanderPosition = true;
            }
            else
            {
                _hasLastCommanderPosition = false;
            }

            try
            {
                _mouseLayer = new RtsMouseLayer();
                screen.AddLayer(_mouseLayer);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_MOUSE_LAYER_ERROR", ex);
                _mouseLayer = null;
            }

            bool aiSwitched = false;
            if (hasPlayer && playerAgent.Controller == AgentControllerType.Player)
            {
                try
                {
                    playerAgent.Controller = AgentControllerType.AI;
                    _rtsControlledAgent = playerAgent;
                    aiSwitched = true;
                }
                catch (Exception ex)
                {
                    RuntimeState.LogException("RTS_CAMERA_AI_SWITCH_ERROR", ex);
                }
            }

            ClearHighlights();
            RefreshHighlights(mission);
            _nextHighlightRefreshTime = MBCommon.GetApplicationTime() + 2f;
            _fallbackHelpAt = MBCommon.GetApplicationTime() + 5f;
            ShowHelp();
            RuntimeState.Log("RTS_CAMERA_ON focus_x=" + _focusX.ToString("F1", CultureInfo.InvariantCulture)
                + " focus_y=" + _focusY.ToString("F1", CultureInfo.InvariantCulture)
                + " yaw=" + _yaw.ToString("F3", CultureInfo.InvariantCulture)
                + " pitch=" + _pitch.ToString("F3", CultureInfo.InvariantCulture)
                + " distance=" + _distance.ToString("F0", CultureInfo.InvariantCulture)
                + " player_ai=" + (aiSwitched ? "true" : "false")
                + " mouse_layer=" + (_mouseLayer != null ? "true" : "false"));
        }

        private void ShowHelp()
        {
            try
            {
                MessageManager.DisplayMultilineMessage(
                    "RTS: F10 退出 | WASD 平移 | 右键拖动/QE 旋转 | 滚轮/空格/Z 高度 | Shift 加速\n"
                    + "指挥: Backspace/F1-F9 原版指挥界面 | 左键点地面/己方已选编队=移动站位（保持宽度） | 左键拖拽地面=调整正面宽度 | 右键地面=移动\n"
                    + "锁定冲锋: 右键敌军或头顶图标（红框+连线+提示） | 时间: T暂停 [慢速 ]快进 =正常 | G接管士兵 | Delete取消选择",
                    uint.MaxValue);
            }
            catch
            {
            }
        }

        private void HandleHotkeysAndTime(Mission mission)
        {
            if (TWInput.IsKeyPressed(InputKey.T)) TogglePause(mission);
            if (TWInput.IsKeyPressed(InputKey.OpenBraces)) ToggleSlowMotion(mission);
            if (TWInput.IsKeyPressed(InputKey.CloseBraces)) ToggleFastForward(mission);
            if (TWInput.IsKeyPressed(InputKey.Equals)) ResetTimeControl(mission, true);

            // Leave the vanilla order menu and its keys (Backspace/F1-F9, mouse,
            // 0-8 formation selection, Ctrl add) entirely to the game's own
            // MissionOrderUIHandler while it is open.
            if (mission.IsOrderMenuOpen || mission.IsTransferMenuOpen) return;

            if (TWInput.IsKeyPressed(InputKey.Delete)) ClearFormationSelection(mission);
            if (TWInput.IsKeyPressed(InputKey.G)) ManualTakeover(mission);
        }

        private string BuildTimeStatusText()
        {
            bool paused = _timePausedByRts
                || (MissionState.Current != null && MissionState.Current.Paused);
            if (paused) return "暂停";
            if (_slowMotionAdded) return "慢速 x0.25";
            if (_fastForwardByRts || (Mission.Current != null && Mission.Current.IsFastForward)) return "快进 10x";
            return "正常";
        }

        private void UpdateHud(Mission mission)
        {
            if (RtsHud.Update(mission, true, BuildTimeStatusText(), BuildAlertText()))
            {
                _fallbackHelpAt = 0f;
                return;
            }
            float now = MBCommon.GetApplicationTime();
            if (now >= _fallbackHelpAt)
            {
                ShowHelp();
                _fallbackHelpAt = now + 10f;
            }
        }

        private void SetNotice(string text, float seconds)
        {
            _noticeText = text ?? "";
            _noticeUntil = MBCommon.GetApplicationTime() + (seconds > 0f ? seconds : 0f);
        }

        private string BuildAlertText()
        {
            if (_lmbDragging && _lmbHasStartGround && _lmbHasCurrentGround)
            {
                float dx = _lmbCurrentGround.x - _lmbStartGround.x;
                float dy = _lmbCurrentGround.y - _lmbStartGround.y;
                float width = (float)Math.Sqrt(dx * dx + dy * dy);
                return "拖拽站位: 宽 " + width.ToString("F1", CultureInfo.InvariantCulture)
                    + "m（松开左键下达，方向与拖拽线垂直）";
            }
            if (!string.IsNullOrEmpty(_noticeText) && MBCommon.GetApplicationTime() < _noticeUntil)
            {
                return _noticeText;
            }
            return "";
        }

        private void ResetMouseInput()
        {
            _rmbDown = false;
            _rmbDragging = false;
            _lmbDown = false;
            _lmbDragging = false;
            _lmbHasStartGround = false;
            _lmbHasCurrentGround = false;
            RtsDestinationMarkers.ClearDragPreview();
        }

        private void UpdateInput(Mission mission, float dt)
        {
            if (MBCommon.IsPaused || TWInput.IsGamepadActive)
            {
                ResetMouseInput();
                return;
            }
            if (mission.IsOrderMenuOpen || mission.IsTransferMenuOpen)
            {
                bool orderMenu = mission.IsOrderMenuOpen && !mission.IsTransferMenuOpen;
                if (orderMenu && TWInput.IsKeyPressed(InputKey.RightMouseButton))
                {
                    // While the vanilla order interface is open, right-click normally
                    // only closes it. If the cursor is over an enemy formation, treat
                    // the right-click as a locked charge order and close the menu so
                    // "select formation -> right-click enemy" works consistently.
                    TryOrderChargeFromOrderMenu(mission);
                }
                // v0.2.25: allow left-drag on the ground even while the vanilla order
                // interface is open. Selecting by 1-8 or a troop card re-opens the menu
                // (MissionOrderVM.OnTroopFormationSelected), which previously made the
                // drag path unreachable. Clicks over UI widgets are left to the UI.
                bool overUi = orderMenu && RtsOrderUi.IsPointerOverOrderUi(mission);
                HandleLeftMouseInput(mission, !overUi, !overUi);
                _rmbDown = false;
                _rmbDragging = false;
                return;
            }
            float step = dt;
            if (step < 0f) step = 0f;
            if (step > 0.1f) step = 0.1f;

            bool forward = TWInput.IsKeyDown(InputKey.W);
            bool back = TWInput.IsKeyDown(InputKey.S);
            bool right = TWInput.IsKeyDown(InputKey.D);
            bool left = TWInput.IsKeyDown(InputKey.A);
            bool fast = TWInput.IsKeyDown(InputKey.LeftShift);
            bool up = TWInput.IsKeyDown(InputKey.Space);
            bool down = TWInput.IsKeyDown(InputKey.Z);
            bool rotateLeft = TWInput.IsKeyDown(InputKey.Q);
            bool rotateRight = TWInput.IsKeyDown(InputKey.E);

            int moveForward = (forward ? 1 : 0) - (back ? 1 : 0);
            int moveRight = (right ? 1 : 0) - (left ? 1 : 0);
            if (moveForward != 0 || moveRight != 0)
            {
                float fx = RtsCameraMath.ForwardX(_yaw);
                float fy = RtsCameraMath.ForwardY(_yaw);
                float rx = RtsCameraMath.RightX(_yaw);
                float ry = RtsCameraMath.RightY(_yaw);
                float diagonal = (moveForward != 0 && moveRight != 0) ? 0.70710678f : 1f;
                float pan = RtsCameraMath.PanSpeed(_distance, fast) * step * diagonal;
                _focusX += (fx * moveForward + rx * moveRight) * pan;
                _focusY += (fy * moveForward + ry * moveRight) * pan;
            }
            if (up)
            {
                _distance = RtsCameraMath.ClampDistance(_distance + RtsCameraMath.VerticalSpeed * (fast ? 2f : 1f) * step);
            }
            if (down)
            {
                _distance = RtsCameraMath.ClampDistance(_distance - RtsCameraMath.VerticalSpeed * (fast ? 2f : 1f) * step);
            }

            bool rmbDown = TWInput.IsKeyDown(InputKey.RightMouseButton);
            if (TWInput.IsKeyPressed(InputKey.RightMouseButton))
            {
                _rmbDown = true;
                _rmbDragging = false;
                Vec2 mp = TWInput.MousePositionPixel;
                _rmbStartPixelX = mp.x;
                _rmbStartPixelY = mp.y;
            }
            else if (_rmbDown && !rmbDown)
            {
                bool wasDragging = _rmbDragging;
                _rmbDown = false;
                _rmbDragging = false;
                if (!wasDragging) IssueContextOrder(mission);
            }
            if (_rmbDown && rmbDown)
            {
                Vec2 mp = TWInput.MousePositionPixel;
                float dx = mp.x - _rmbStartPixelX;
                float dy = mp.y - _rmbStartPixelY;
                if (!_rmbDragging && (dx * dx + dy * dy) >= RtsCommandMath.DragThresholdPixels * RtsCommandMath.DragThresholdPixels)
                {
                    _rmbDragging = true;
                }
                if (_rmbDragging)
                {
                    float mouseX = TWInput.MouseMoveX;
                    float mouseY = TWInput.MouseMoveY;
                    if (mouseX != 0f) _yaw = RtsCameraMath.YawAfterMouse(_yaw, mouseX);
                    if (mouseY != 0f) _pitch = RtsCameraMath.PitchAfterMouse(_pitch, mouseY);
                }
            }
            if (rotateLeft) _yaw = RtsCameraMath.NormalizeYaw(_yaw + RtsCameraMath.KeyRotateSpeed * step);
            if (rotateRight) _yaw = RtsCameraMath.NormalizeYaw(_yaw - RtsCameraMath.KeyRotateSpeed * step);

            float scroll = TWInput.DeltaMouseScroll;
            if (scroll != 0f) _distance = RtsCameraMath.DistanceAfterScroll(_distance, scroll);

            HandleLeftMouseInput(mission, true, true);
            if (TWInput.IsKeyPressed(InputKey.MiddleMouseButton)) HandleMiddleClick(mission);
        }

        private void HandleLeftMouseInput(Mission mission, bool allowDrag, bool allowClick)
        {
            bool released = TWInput.IsKeyReleased(InputKey.LeftMouseButton);
            bool held = TWInput.IsKeyDown(InputKey.LeftMouseButton)
                || TWInput.IsKeyPressed(InputKey.LeftMouseButton)
                || TWInput.GetKeyState(InputKey.LeftMouseButton).x > 0.5f;
            if (TWInput.IsKeyPressed(InputKey.LeftMouseButton))
            {
                _lmbDown = true;
                _lmbDragging = false;
                Vec2 mp = TWInput.MousePositionPixel;
                _lmbStartPixelX = mp.x;
                _lmbStartPixelY = mp.y;
                Vec3 startGround = Vec3.Zero;
                _lmbHasStartGround = allowDrag
                    && PickGround(mission, _screen, TWInput.MousePositionRanged, out startGround);
                _lmbStartGround = startGround;
                _lmbCurrentGround = startGround;
                _lmbHasCurrentGround = _lmbHasStartGround;
            }
            else if (_lmbDown && (released || !held))
            {
                bool wasDragging = _lmbDragging;
                _lmbDown = false;
                _lmbDragging = false;
                RtsDestinationMarkers.ClearDragPreview();
                if (wasDragging) FinishLeftDrag(mission);
                else if (allowClick) HandleLeftClick(mission);
            }
            else if (_lmbDown)
            {
                if (!_lmbDragging && _lmbHasStartGround)
                {
                    Vec2 mp = TWInput.MousePositionPixel;
                    float dx = mp.x - _lmbStartPixelX;
                    float dy = mp.y - _lmbStartPixelY;
                    if ((dx * dx + dy * dy) >= RtsCommandMath.DragThresholdPixels * RtsCommandMath.DragThresholdPixels)
                    {
                        OrderController dragOc = GetOrderController(mission);
                        if (dragOc != null && dragOc.SelectedFormations.Count > 0)
                        {
                            _lmbDragging = true;
                            RuntimeState.Log("RTS_DRAG_START start_x=" + _lmbStartGround.x.ToString("F1", CultureInfo.InvariantCulture)
                                + " start_y=" + _lmbStartGround.y.ToString("F1", CultureInfo.InvariantCulture)
                                + " selected=" + FormatSelection(dragOc)
                                + " menu=" + (mission.IsOrderMenuOpen ? "open" : "closed"));
                        }
                    }
                }
                if (_lmbDragging)
                {
                    Vec3 currentGround;
                    if (PickGround(mission, _screen, TWInput.MousePositionRanged, out currentGround))
                    {
                        _lmbCurrentGround = currentGround;
                        _lmbHasCurrentGround = true;
                    }
                    if (_lmbHasCurrentGround)
                    {
                        RtsDestinationMarkers.SetDragPreview(true, _lmbStartGround, _lmbCurrentGround);
                    }
                }
            }
        }

        private void FinishLeftDrag(Mission mission)
        {
            bool menuWasOpen = mission != null && mission.IsOrderMenuOpen && !mission.IsTransferMenuOpen;
            if (!_lmbHasStartGround)
            {
                RuntimeState.Log("RTS_ORDER_REJECTED reason=drag-no-ground");
                return;
            }
            OrderController oc = GetOrderController(mission);
            if (oc == null || oc.SelectedFormations.Count == 0)
            {
                RuntimeState.Log("RTS_ORDER_REJECTED reason=drag-no-selection");
                return;
            }
            Vec2 mouse = TWInput.MousePositionRanged;
            Vec3 endGround;
            if (!PickGround(mission, _screen, mouse, out endGround))
            {
                if (!_lmbHasCurrentGround)
                {
                    Notify("RTS: 无效的拖拽位置");
                    RuntimeState.Log("RTS_ORDER_REJECTED reason=drag-no-ground");
                    return;
                }
                endGround = _lmbCurrentGround;
            }
            float dx = endGround.x - _lmbStartGround.x;
            float dy = endGround.y - _lmbStartGround.y;
            float length = (float)Math.Sqrt(dx * dx + dy * dy);
            if (length < RtsCommandMath.MinDragLineLength)
            {
                RuntimeState.Log("RTS_ORDER_REJECTED reason=drag-too-short");
                if (!menuWasOpen) HandleLeftClick(mission);
                return;
            }
            try
            {
                WorldPosition startWp = new WorldPosition(mission.Scene, UIntPtr.Zero, _lmbStartGround, false);
                WorldPosition endWp = new WorldPosition(mission.Scene, UIntPtr.Zero, endGround, false);
                _targetFormation = null;
                ClearChargeTargetsForSelected(oc);
                oc.SetOrderWithTwoPositions(OrderType.MoveToLineSegment, startWp, endWp);
                float appliedWidth = length;
                try
                {
                    if (oc.SelectedFormations.Count > 0 && oc.SelectedFormations[0] != null
                        && oc.SelectedFormations[0].Width > 0.1f)
                    {
                        appliedWidth = oc.SelectedFormations[0].Width;
                    }
                }
                catch
                {
                }
                RefreshHighlights(mission);
                SetNotice("拖拽站位: 宽 " + appliedWidth.ToString("F1", CultureInfo.InvariantCulture)
                    + "m -> " + FormatSelection(oc), 4f);
                Notify("RTS 拖拽站位/宽度 " + appliedWidth.ToString("F1", CultureInfo.InvariantCulture)
                    + "m：" + FormatSelection(oc));
                RuntimeState.Log("RTS_ORDER type=move_line width=" + length.ToString("F1", CultureInfo.InvariantCulture)
                    + " applied_width=" + appliedWidth.ToString("F1", CultureInfo.InvariantCulture)
                    + " start_x=" + _lmbStartGround.x.ToString("F1", CultureInfo.InvariantCulture)
                    + " start_y=" + _lmbStartGround.y.ToString("F1", CultureInfo.InvariantCulture)
                    + " end_x=" + endGround.x.ToString("F1", CultureInfo.InvariantCulture)
                    + " end_y=" + endGround.y.ToString("F1", CultureInfo.InvariantCulture)
                    + " menu=" + (menuWasOpen ? "open" : "closed")
                    + " selected=" + FormatSelection(oc));
                if (menuWasOpen) RtsOrderUi.Close(mission);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_ORDER_ERROR", ex);
                Notify("RTS: 下达拖拽站位命令失败");
            }
        }

        private void HandleLeftClick(Mission mission)
        {
            OrderController oc = GetOrderController(mission);
            if (oc == null) return;
            bool add = IsAddModifierDown();
            bool menuWasOpen = mission.IsOrderMenuOpen && !mission.IsTransferMenuOpen;
            bool hasSelection = oc.SelectedFormations.Count > 0;
            Vec2 mouse = TWInput.MousePositionRanged;
            Agent picked = PickAgent(mission, _screen, mouse);
            if (picked != null)
            {
                if (IsFriendlyHuman(mission, picked))
                {
                    Formation pickedFormation = picked.Formation;
                    if (pickedFormation != null)
                    {
                        // v0.3.3: a plain left click on the already-selected formation's
                        // own troops is a ground move order to the point under the cursor,
                        // not a no-op re-selection. Shift/Ctrl still toggles selection and
                        // clicking another friendly formation still selects that formation.
                        if (!add && hasSelection && IsFormationSelected(oc, pickedFormation))
                        {
                            IssueLeftClickMove(mission, oc, menuWasOpen, "own-agent");
                            return;
                        }
                        SelectFormation(mission, oc, pickedFormation, add);
                    }
                    return;
                }
                if (IsEnemyHuman(mission, picked)) return;
            }
            Formation ownFormation = PickFormationByScreen(mission, oc, true, mouse);
            if (ownFormation != null)
            {
                if (!add && hasSelection && IsFormationSelected(oc, ownFormation))
                {
                    IssueLeftClickMove(mission, oc, menuWasOpen, "own-formation");
                    return;
                }
                SelectFormation(mission, oc, ownFormation, add);
                return;
            }
            // v0.3.1: a plain left click on the ground moves the selected
            // formations to that point while keeping their current width. Only a
            // left-drag (>= 6px) enters FinishLeftDrag and changes the width.
            if (hasSelection)
            {
                IssueLeftClickMove(mission, oc, menuWasOpen, "ground");
                return;
            }
            if (!add && !menuWasOpen) ClearFormationSelection(mission);
        }

        private static bool IsFormationSelected(OrderController oc, Formation formation)
        {
            if (oc == null || formation == null) return false;
            try
            {
                if (oc.IsFormationListening(formation)) return true;
                for (int i = 0; i < oc.SelectedFormations.Count; i++)
                {
                    if (ReferenceEquals(oc.SelectedFormations[i], formation)) return true;
                }
            }
            catch
            {
            }
            return false;
        }

        private bool IssueLeftClickMove(Mission mission, OrderController oc, bool menuWasOpen, string trigger)
        {
            if (mission == null || oc == null) return false;
            Vec2 mouse = TWInput.MousePositionRanged;
            Vec3 ground;
            if (!PickGround(mission, _screen, mouse, out ground))
            {
                Notify("RTS: 无效的移动位置");
                RuntimeState.Log("RTS_ORDER_REJECTED reason=no-ground source=lmb trigger=" + (trigger ?? "ground"));
                return false;
            }
            try
            {
                WorldPosition wp = new WorldPosition(mission.Scene, UIntPtr.Zero, ground, false);
                _targetFormation = null;
                ClearChargeTargetsForSelected(oc);
                oc.SetOrderWithPosition(OrderType.Move, wp);
                float keptWidth = 0f;
                try
                {
                    if (oc.SelectedFormations.Count > 0 && oc.SelectedFormations[0] != null
                        && oc.SelectedFormations[0].Width > 0.1f)
                    {
                        keptWidth = oc.SelectedFormations[0].Width;
                    }
                }
                catch
                {
                }
                RefreshHighlights(mission);
                string xy = "(" + ground.x.ToString("F0", CultureInfo.InvariantCulture)
                    + ", " + ground.y.ToString("F0", CultureInfo.InvariantCulture) + ")";
                SetNotice("移动站位: " + xy + "（保持宽度 "
                    + keptWidth.ToString("F1", CultureInfo.InvariantCulture) + "m）-> "
                    + FormatSelection(oc), 3f);
                Notify("RTS 移动站位 -> " + xy + "：" + FormatSelection(oc));
                RuntimeState.Log("RTS_ORDER type=move source=lmb x="
                    + ground.x.ToString("F1", CultureInfo.InvariantCulture)
                    + " y=" + ground.y.ToString("F1", CultureInfo.InvariantCulture)
                    + " width=" + keptWidth.ToString("F1", CultureInfo.InvariantCulture)
                    + " menu=" + (menuWasOpen ? "open" : "closed")
                    + " selected=" + FormatSelection(oc)
                    + " trigger=" + (trigger ?? "ground"));
                if (menuWasOpen) RtsOrderUi.Close(mission);
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_ORDER_ERROR", ex);
                Notify("RTS: 下达移动命令失败");
                return false;
            }
        }

        private void HandleMiddleClick(Mission mission)
        {
            OrderController oc = GetOrderController(mission);
            if (oc == null) return;
            Vec2 mouse = TWInput.MousePositionRanged;
            Agent picked = PickAgent(mission, _screen, mouse);
            if (picked != null)
            {
                if (IsFriendlyHuman(mission, picked) && picked.Formation != null)
                {
                    SelectFormation(mission, oc, picked.Formation, IsAddModifierDown());
                    return;
                }
                if (IsEnemyHuman(mission, picked) && picked.Formation != null)
                {
                    if (oc.SelectedFormations.Count == 0)
                    {
                        Notify("RTS: 请先选择编队（左键或 1-8）");
                        return;
                    }
                    IssueChargeWithTarget(mission, oc, picked.Formation);
                    return;
                }
            }
            Formation ownFormation = PickFormationByScreen(mission, oc, true, mouse);
            if (ownFormation != null)
            {
                SelectFormation(mission, oc, ownFormation, IsAddModifierDown());
                return;
            }
            Formation enemyFormation = PickEnemyFormationForCursor(mission, mouse);
            if (enemyFormation != null)
            {
                if (oc.SelectedFormations.Count == 0)
                {
                    Notify("RTS: 请先选择编队（左键或 1-8）");
                    return;
                }
                IssueChargeWithTarget(mission, oc, enemyFormation);
            }
        }

        private void TryOrderChargeFromOrderMenu(Mission mission)
        {
            if (mission == null || _screen == null || !mission.IsOrderMenuOpen || mission.IsTransferMenuOpen) return;
            Formation enemyFormation = PickEnemyFormationForCursor(mission, TWInput.MousePositionRanged);
            if (enemyFormation == null) return;
            OrderController oc = GetOrderController(mission);
            if (oc == null || oc.SelectedFormations.Count == 0)
            {
                SetNotice("未选择编队：请先用 1-8 或兵牌选择要冲锋的编队", 4f);
                Notify("RTS: 请先选择编队（左键或 1-8）");
                RuntimeState.Log("RTS_ORDER_REJECTED reason=no-selection source=order-menu target="
                    + ((int)enemyFormation.FormationIndex).ToString(CultureInfo.InvariantCulture));
                return;
            }
            IssueChargeWithTarget(mission, oc, enemyFormation);
            RtsOrderUi.Close(mission);
        }

        private void IssueContextOrder(Mission mission)
        {
            OrderController oc = GetOrderController(mission);
            if (oc == null)
            {
                RuntimeState.Log("RTS_ORDER_REJECTED reason=no-order-controller");
                return;
            }
            if (oc.SelectedFormations.Count == 0)
            {
                Notify("RTS: 请先选择编队（左键或 1-8）");
                RuntimeState.Log("RTS_ORDER_REJECTED reason=no-selection");
                return;
            }
            Vec2 mouse = TWInput.MousePositionRanged;
            Agent picked = PickAgent(mission, _screen, mouse);
            if (picked != null && IsEnemyHuman(mission, picked) && picked.Formation != null)
            {
                IssueChargeWithTarget(mission, oc, picked.Formation);
                return;
            }
            Formation enemyFormation = PickEnemyFormationForCursor(mission, mouse);
            if (enemyFormation != null)
            {
                IssueChargeWithTarget(mission, oc, enemyFormation);
                return;
            }
            Vec3 ground;
            if (!PickGround(mission, _screen, mouse, out ground))
            {
                Notify("RTS: 无效的移动位置");
                RuntimeState.Log("RTS_ORDER_REJECTED reason=no-ground");
                return;
            }
            try
            {
                WorldPosition wp = new WorldPosition(mission.Scene, UIntPtr.Zero, ground, false);
                _targetFormation = null;
                ClearChargeTargetsForSelected(oc);
                oc.SetOrderWithPosition(OrderType.Move, wp);
                RefreshHighlights(mission);
                Notify("RTS 移动 -> (" + ground.x.ToString("F0", CultureInfo.InvariantCulture)
                    + ", " + ground.y.ToString("F0", CultureInfo.InvariantCulture) + ")：" + FormatSelection(oc));
                RuntimeState.Log("RTS_ORDER type=move x=" + ground.x.ToString("F1", CultureInfo.InvariantCulture)
                    + " y=" + ground.y.ToString("F1", CultureInfo.InvariantCulture)
                    + " selected=" + FormatSelection(oc));
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_ORDER_ERROR", ex);
                Notify("RTS: 下达移动命令失败");
            }
        }

        private void IssueChargeWithTarget(Mission mission, OrderController oc, Formation enemyFormation)
        {
            if (enemyFormation == null || enemyFormation.CountOfUnits <= 0) return;
            try
            {
                _targetFormation = enemyFormation;
                // Keep vanilla side effects (voice/order feedback) first, then switch
                // every selected formation to the real targeted charge order. Vanilla
                // SetOrderWithFormation(Charge, target) only sets generic Charge plus
                // TargetFormation; the engine then still picks the nearest enemy. The
                // ChargeToTarget movement order + TargetFormation locks agents onto the
                // requested enemy formation until it is destroyed.
                oc.SetOrderWithFormation(OrderType.Charge, enemyFormation);
                for (int i = 0; i < oc.SelectedFormations.Count; i++)
                {
                    Formation formation = oc.SelectedFormations[i];
                    if (formation == null || formation.CountOfUnits <= 0) continue;
                    if (UpgradeChargeToTarget(formation, enemyFormation))
                    {
                        _chargeTargets[formation] = enemyFormation;
                    }
                }
                RefreshHighlights(mission);
                string targetLabel = RtsCommandMath.FormationLabel((int)enemyFormation.FormationIndex)
                    + "(" + enemyFormation.CountOfUnits.ToString(CultureInfo.InvariantCulture) + ")";
                SetNotice("锁定冲锋: " + FormatSelection(oc) + " -> " + targetLabel
                    + "（红框/连线标记目标，只打该编队直到歼灭）", 6f);
                Notify("RTS 锁定冲锋 -> " + targetLabel + "：" + FormatSelection(oc));
                RuntimeState.Log("RTS_ORDER type=charge_target target=" + ((int)enemyFormation.FormationIndex).ToString(CultureInfo.InvariantCulture)
                    + " target_count=" + enemyFormation.CountOfUnits.ToString(CultureInfo.InvariantCulture)
                    + " locked=ChargeToTarget selected=" + FormatSelection(oc));
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_ORDER_ERROR", ex);
                Notify("RTS: 下达攻击命令失败");
            }
        }

        private static int GetMovementOrderEnum(Formation formation)
        {
            try
            {
                if (formation == null || FormationMovementOrderField == null || MovementOrderEnumField == null) return -1;
                object order = FormationMovementOrderField.GetValue(formation);
                if (order == null) return -1;
                object value = MovementOrderEnumField.GetValue(order);
                if (value == null) return -1;
                return Convert.ToInt32(value, CultureInfo.InvariantCulture);
            }
            catch
            {
                return -1;
            }
        }

        private static bool UpgradeChargeToTarget(Formation formation, Formation target)
        {
            if (formation == null || target == null) return false;
            try
            {
                formation.SetMovementOrder(MovementOrder.MovementOrderChargeToTarget(target));
                // SetMovementOrder clears TargetFormation at its end; restore the
                // target so every agent's TargetFormationIndex points at it.
                formation.SetTargetFormation(target);
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_CHARGE_LOCK_ERROR", ex);
                return false;
            }
        }

        private void ClearChargeTargetsForSelected(OrderController oc)
        {
            if (oc == null) return;
            try
            {
                for (int i = 0; i < oc.SelectedFormations.Count; i++)
                {
                    Formation formation = oc.SelectedFormations[i];
                    if (formation != null) _chargeTargets.Remove(formation);
                }
            }
            catch
            {
            }
        }

        private void SyncTargetedCharges(Mission mission)
        {
            try
            {
                Team playerTeam = mission.PlayerTeam;
                if (playerTeam != null)
                {
                    // Vanilla order-UI "Charge" on a focused enemy formation (and any
                    // other code path) produces generic Charge + TargetFormation.
                    // Upgrade it to ChargeToTarget so agents do not retarget. Scan all
                    // player formations because the order UI may clear its selection
                    // right after executing the order.
                    for (int i = 0; i < playerTeam.FormationsIncludingEmpty.Count; i++)
                    {
                        Formation formation = playerTeam.FormationsIncludingEmpty[i];
                        if (formation == null || formation.CountOfUnits <= 0 || formation.Team == null) continue;
                        Formation target = formation.TargetFormation;
                        if (target == null || target.CountOfUnits <= 0 || target.Team == null || !target.Team.IsEnemyOf(formation.Team)) continue;
                        int orderEnum = GetMovementOrderEnum(formation);
                        if (orderEnum == (int)MovementOrder.MovementOrderEnum.Charge)
                        {
                            if (UpgradeChargeToTarget(formation, target))
                            {
                                _chargeTargets[formation] = target;
                                RuntimeState.Log("RTS_CHARGE_LOCK formation=" + ((int)formation.FormationIndex).ToString(CultureInfo.InvariantCulture)
                                    + " target=" + ((int)target.FormationIndex).ToString(CultureInfo.InvariantCulture)
                                    + " source=order-ui");
                            }
                        }
                    }
                }
                if (_chargeTargets.Count == 0) return;
                List<Formation> remove = new List<Formation>();
                List<KeyValuePair<Formation, Formation>> updates = new List<KeyValuePair<Formation, Formation>>();
                foreach (KeyValuePair<Formation, Formation> pair in _chargeTargets)
                {
                    Formation formation = pair.Key;
                    Formation target = pair.Value;
                    if (formation == null || formation.CountOfUnits <= 0 || formation.Team == null)
                    {
                        remove.Add(formation);
                        continue;
                    }
                    int orderEnum = GetMovementOrderEnum(formation);
                    bool chargeOrder = orderEnum == (int)MovementOrder.MovementOrderEnum.Charge
                        || orderEnum == (int)MovementOrder.MovementOrderEnum.ChargeToTarget;
                    Formation currentTarget = formation.TargetFormation;
                    if (chargeOrder && currentTarget != null && currentTarget != target)
                    {
                        target = currentTarget;
                    }
                    bool targetAlive = target != null && target.CountOfUnits > 0
                        && target.Team != null && target.Team.IsEnemyOf(formation.Team);
                    if (!targetAlive)
                    {
                        if (chargeOrder)
                        {
                            try
                            {
                                formation.SetMovementOrder(MovementOrder.MovementOrderStop);
                                formation.SetTargetFormation(null);
                                RuntimeState.Log("RTS_CHARGE_DONE formation=" + ((int)formation.FormationIndex).ToString(CultureInfo.InvariantCulture)
                                    + " target=" + (target != null ? ((int)target.FormationIndex).ToString(CultureInfo.InvariantCulture) : "none"));
                            }
                            catch (Exception ex)
                            {
                                RuntimeState.LogException("RTS_CHARGE_DONE_ERROR", ex);
                            }
                        }
                        remove.Add(formation);
                        continue;
                    }
                    if (!chargeOrder)
                    {
                        // User gave the formation another order (move, stop, ...): let it win.
                        remove.Add(formation);
                        continue;
                    }
                    if (currentTarget == null)
                    {
                        // A generic Charge without a target (plain Charge order) replaced
                        // the locked charge: respect it and drop the lock.
                        remove.Add(formation);
                        continue;
                    }
                    if (orderEnum != (int)MovementOrder.MovementOrderEnum.ChargeToTarget || currentTarget != target)
                    {
                        if (UpgradeChargeToTarget(formation, target))
                        {
                            updates.Add(new KeyValuePair<Formation, Formation>(formation, target));
                        }
                    }
                }
                for (int i = 0; i < remove.Count; i++)
                {
                    if (remove[i] != null) _chargeTargets.Remove(remove[i]);
                }
                for (int i = 0; i < updates.Count; i++)
                {
                    _chargeTargets[updates[i].Key] = updates[i].Value;
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_CHARGE_SYNC_ERROR", ex);
            }
        }

        private void IssueSimpleOrder(Mission mission, OrderType orderType, string label)
        {
            OrderController oc = GetOrderController(mission);
            if (oc == null) return;
            if (oc.SelectedFormations.Count == 0)
            {
                Notify("RTS: 请先选择编队（左键或 1-8）");
                RuntimeState.Log("RTS_ORDER_REJECTED reason=no-selection type=" + orderType.ToString());
                return;
            }
            try
            {
                if (orderType == OrderType.FollowMe)
                {
                    Agent main = mission.MainAgent;
                    if (main == null || !main.IsActive())
                    {
                        Notify("RTS: 没有可跟随的角色");
                        RuntimeState.Log("RTS_ORDER_REJECTED reason=no-main-agent type=follow");
                        return;
                    }
                    oc.SetOrderWithAgent(OrderType.FollowMe, main);
                }
                else
                {
                    oc.SetOrder(orderType);
                }
                if (orderType != OrderType.HoldFire && orderType != OrderType.FireAtWill)
                {
                    _targetFormation = null;
                    ClearChargeTargetsForSelected(oc);
                }
                RefreshHighlights(mission);
                Notify("RTS " + label + "：" + FormatSelection(oc));
                RuntimeState.Log("RTS_ORDER type=" + orderType.ToString() + " selected=" + FormatSelection(oc));
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_ORDER_ERROR", ex);
                Notify("RTS: 下达命令失败");
            }
        }

        private void SelectAllFormations(Mission mission)
        {
            OrderController oc = GetOrderController(mission);
            if (oc == null) return;
            try
            {
                oc.SelectAllFormations();
                RefreshHighlights(mission);
                Notify("RTS 已选全部编队：" + FormatSelection(oc));
                RuntimeState.Log("RTS_SELECT mode=all selected=" + FormatSelection(oc));
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_SELECT_ERROR", ex);
            }
        }

        private void SelectFormationByIndex(Mission mission, int formationIndex, bool add)
        {
            OrderController oc = GetOrderController(mission);
            Team team = mission.PlayerTeam;
            if (oc == null || team == null) return;
            Formation formation = null;
            for (int i = 0; i < team.FormationsIncludingEmpty.Count; i++)
            {
                Formation f = team.FormationsIncludingEmpty[i];
                if (f != null && (int)f.FormationIndex == formationIndex)
                {
                    formation = f;
                    break;
                }
            }
            if (formation == null || formation.CountOfUnits <= 0)
            {
                Notify("RTS: " + RtsCommandMath.FormationLabel(formationIndex) + " 编队不存在或已无兵力");
                RuntimeState.Log("RTS_SELECT_REJECTED formation=" + formationIndex.ToString(CultureInfo.InvariantCulture) + " reason=empty");
                return;
            }
            SelectFormation(mission, oc, formation, add);
        }

        private void ClearFormationSelection(Mission mission)
        {
            OrderController oc = GetOrderController(mission);
            if (oc == null) return;
            if (oc.SelectedFormations.Count > 0)
            {
                try
                {
                    oc.ClearSelectedFormations();
                    RefreshHighlights(mission);
                    Notify("RTS 已取消选择");
                    RuntimeState.Log("RTS_SELECT mode=none");
                }
                catch (Exception ex)
                {
                    RuntimeState.LogException("RTS_SELECT_ERROR", ex);
                }
            }
        }

        private void SelectFormation(Mission mission, OrderController oc, Formation formation, bool add)
        {
            if (formation == null || oc == null) return;
            Agent main = mission.MainAgent;
            if (main != null && main.IsActive() && oc.Owner != main) SyncCommanderOwnership(mission, main);
            if (!oc.IsFormationSelectable(formation))
            {
                Notify("RTS: 该编队无法指挥");
                RuntimeState.Log("RTS_SELECT_REJECTED formation=" + ((int)formation.FormationIndex).ToString(CultureInfo.InvariantCulture)
                    + " reason=not-selectable");
                return;
            }
            try
            {
                bool wasSelected = oc.IsFormationListening(formation);
                if (add)
                {
                    if (wasSelected) oc.DeselectFormation(formation);
                    else oc.SelectFormation(formation);
                }
                else
                {
                    if (!(oc.SelectedFormations.Count == 1 && wasSelected))
                    {
                        oc.ClearSelectedFormations();
                        oc.SelectFormation(formation);
                    }
                }
                RefreshHighlights(mission);
                Notify("RTS 已选：" + FormatSelection(oc));
                RuntimeState.Log("RTS_SELECT formation=" + ((int)formation.FormationIndex).ToString(CultureInfo.InvariantCulture)
                    + " add=" + (add ? "true" : "false") + " selected=" + FormatSelection(oc));
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_SELECT_ERROR", ex);
            }
        }

        private void CheckCommanderAndTakeover(Mission mission, float appTime)
        {
            Agent main = mission.MainAgent;
            if (main != null && main.IsActive())
            {
                if (_commanderAgent != main)
                {
                    _commanderAgent = main;
                    _takeoverWaitLogged = false;
                }
                if (main.Formation != null) _lastCommandFormation = main.Formation;
                _lastCommanderPosition = main.Position;
                _hasLastCommanderPosition = true;
                return;
            }
            if (mission.MissionEnded) return;
            if (appTime < _nextTakeoverAttemptTime) return;
            _nextTakeoverAttemptTime = appTime + 0.5f;
            Vec3 around = _hasLastCommanderPosition
                ? _lastCommanderPosition
                : new Vec3(_focusX, _focusY, _focusZ, -1f);
            Agent candidate = ChooseTakeoverAgent(mission, _lastCommandFormation, null, around, false);
            if (candidate == null)
            {
                if (!_takeoverWaitLogged)
                {
                    _takeoverWaitLogged = true;
                    RuntimeState.Log("RTS_TAKEOVER_FAILED kind=auto reason=no-friendly-troop");
                }
                return;
            }
            _takeoverWaitLogged = false;
            AssignCommander(mission, candidate, false, "auto");
        }

        private void ManualTakeover(Mission mission)
        {
            if (mission == null || _screen == null) return;
            Agent target = null;
            OrderController oc = GetOrderController(mission);
            Vec2 mouse = TWInput.MousePositionRanged;
            Agent hovered = PickAgent(mission, _screen, mouse);
            if (hovered != null && IsFriendlyHuman(mission, hovered)) target = hovered;
            if (target == null && mission.MainAgent != null && mission.MainAgent.IsActive() &&
                IsFriendlyHuman(mission, mission.MainAgent))
            {
                target = mission.MainAgent;
            }
            Vec3 around = _hasLastCommanderPosition
                ? _lastCommanderPosition
                : new Vec3(_focusX, _focusY, _focusZ, -1f);
            if (target == null) target = ChooseTakeoverAgent(mission, null, oc, around, true);
            if (target == null)
            {
                Notify("RTS: 没有可接管的友军");
                RuntimeState.Log("RTS_TAKEOVER_FAILED kind=manual reason=no-friendly-troop");
                return;
            }

            Formation oldFormation = _lastCommandFormation;
            string oldFormationText = oldFormation != null
                ? ((int)oldFormation.FormationIndex).ToString(CultureInfo.InvariantCulture)
                : "none";
            Agent oldMain = mission.MainAgent;
            try
            {
                if (oldMain != null && oldMain != target && oldMain.IsActive() &&
                    oldMain.Controller == AgentControllerType.Player)
                {
                    oldMain.Controller = AgentControllerType.AI;
                }
                SyncCommanderOwnership(mission, target);
                _rtsControlledAgent = target;
                Disable("takeover", mission);
                if (mission.MainAgent != target && target.IsActive())
                {
                    target.Controller = AgentControllerType.Player;
                }
                _commanderAgent = target;
                if (target.Formation != null) _lastCommandFormation = target.Formation;
                _lastCommanderPosition = target.Position;
                _hasLastCommanderPosition = true;
                string formationText = target.Formation != null
                    ? ((int)target.Formation.FormationIndex).ToString(CultureInfo.InvariantCulture)
                    : "none";
                RuntimeState.Log("RTS_TAKEOVER kind=manual agent=" + SafeAgentName(target)
                    + " formation=" + formationText + " old_formation=" + oldFormationText + " controller=player");
                Notify("RTS 接管士兵：" + SafeAgentName(target) + "（已退出视角，直接控制）");
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_TAKEOVER_ERROR", ex);
                Notify("RTS: 接管士兵失败");
            }
        }

        private bool AssignCommander(Mission mission, Agent agent, bool controlNow, string kind)
        {
            try
            {
                if (mission == null || agent == null || !agent.IsActive() || !agent.IsHuman ||
                    agent.Team != mission.PlayerTeam) return false;
                Formation oldFormation = _lastCommandFormation;
                string oldFormationText = oldFormation != null
                    ? ((int)oldFormation.FormationIndex).ToString(CultureInfo.InvariantCulture)
                    : "none";
                Agent oldMain = mission.MainAgent;
                if (oldMain != null && oldMain != agent && oldMain.IsActive() &&
                    oldMain.Controller == AgentControllerType.Player)
                {
                    oldMain.Controller = AgentControllerType.AI;
                }
                if (controlNow)
                {
                    agent.Controller = AgentControllerType.Player;
                }
                else
                {
                    // Keep the new commander AI-controlled while the RTS view stays
                    // on; setting MainAgent gives the player command authority and
                    // lets F10 hand direct control to this successor on exit.
                    mission.MainAgent = agent;
                }
                SyncCommanderOwnership(mission, agent);
                _commanderAgent = agent;
                _rtsControlledAgent = agent;
                if (agent.Formation != null) _lastCommandFormation = agent.Formation;
                _lastCommanderPosition = agent.Position;
                _hasLastCommanderPosition = true;
                _takeoverWaitLogged = false;
                string formationText = agent.Formation != null
                    ? ((int)agent.Formation.FormationIndex).ToString(CultureInfo.InvariantCulture)
                    : "none";
                RuntimeState.Log("RTS_TAKEOVER kind=" + kind + " agent=" + SafeAgentName(agent)
                    + " formation=" + formationText + " old_formation=" + oldFormationText
                    + " controller=" + (controlNow ? "player" : "ai"));
                Notify("RTS 接管士兵：" + SafeAgentName(agent) + "（AI 继续战斗，F10 退出后由你直接控制）");
                RefreshHighlights(mission);
                return true;
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_TAKEOVER_ERROR", ex);
                return false;
            }
        }

        private Agent ChooseTakeoverAgent(Mission mission, Formation preferredFormation,
            OrderController preferredSelected, Vec3 aroundPos, bool allowCurrentMain)
        {
            if (mission == null) return null;
            Team team = mission.PlayerTeam;
            if (team == null) return null;
            Agent main = mission.MainAgent;
            Agent best = null;
            float bestScore = float.MaxValue;
            for (int i = 0; i < team.ActiveAgents.Count; i++)
            {
                Agent agent = team.ActiveAgents[i];
                if (agent == null || !agent.IsActive() || !agent.IsHuman || agent.Team != team) continue;
                if (agent == main && !allowCurrentMain) continue;
                if (agent.Controller == AgentControllerType.Player && agent != main) continue;
                Vec3 pos = agent.Position;
                float score = RtsCommandMath.DistanceSquared2D(pos.x, pos.y, aroundPos.x, aroundPos.y);
                bool inPreferred = preferredFormation != null && agent.Formation == preferredFormation;
                if (!inPreferred && preferredSelected != null && agent.Formation != null &&
                    preferredSelected.IsFormationListening(agent.Formation))
                {
                    inPreferred = true;
                }
                if (inPreferred) score -= 1000000f;
                if (agent.IsHero) score -= 400f;
                if (agent.IsRunningAway) score += 500000f;
                if (score < bestScore)
                {
                    bestScore = score;
                    best = agent;
                }
            }
            return best;
        }

        private static void SyncCommanderOwnership(Mission mission, Agent commander)
        {
            if (mission == null || commander == null) return;
            Team team = mission.PlayerTeam;
            if (team == null) return;
            OrderController oc = team.PlayerOrderController;
            if (oc != null) oc.Owner = commander;
            for (int i = 0; i < team.FormationsIncludingEmpty.Count; i++)
            {
                Formation f = team.FormationsIncludingEmpty[i];
                if (f == null) continue;
                bool owns = f.PlayerOwner != null || team.IsPlayerGeneral;
                if (!owns) continue;
                try
                {
                    if (FormationPlayerOwnerField != null) FormationPlayerOwnerField.SetValue(f, commander);
                    else if (f.PlayerOwner != commander) f.PlayerOwner = commander;
                    if (f.IsAIControlled) f.SetControlledByAI(false);
                }
                catch (Exception ex)
                {
                    RuntimeState.LogException("RTS_OWNERSHIP_ERROR", ex);
                }
            }
        }

        private void RefreshHighlights(Mission mission)
        {
            ClearHighlights();
            if (mission == null) return;
            OrderController oc = GetOrderController(mission);
            if (oc != null)
            {
                for (int i = 0; i < oc.SelectedFormations.Count; i++)
                {
                    ApplyContourToFormation(oc.SelectedFormations[i], OwnContourColor);
                }
            }
            if (_targetFormation != null)
            {
                if (mission.PlayerTeam != null && _targetFormation.Team != null &&
                    _targetFormation.Team.IsEnemyOf(mission.PlayerTeam) &&
                    _targetFormation.CountOfUnits > 0)
                {
                    ApplyContourToFormation(_targetFormation, TargetContourColor);
                }
                else
                {
                    _targetFormation = null;
                }
            }
            _nextHighlightRefreshTime = MBCommon.GetApplicationTime() + 2f;
        }

        private void ApplyContourToFormation(Formation formation, uint color)
        {
            if (formation == null) return;
            try
            {
                formation.ApplyActionOnEachUnit(delegate(Agent agent)
                {
                    if (agent == null || !agent.IsActive() || !agent.IsHuman) return;
                    try
                    {
                        MBAgentVisuals visuals = agent.AgentVisuals;
                        if (visuals != null && visuals.IsValid())
                        {
                            visuals.SetContourColor(color, true);
                            _highlightedAgents.Add(agent);
                        }
                    }
                    catch
                    {
                    }
                }, null);
            }
            catch
            {
            }
        }

        private void ClearHighlights()
        {
            for (int i = 0; i < _highlightedAgents.Count; i++)
            {
                Agent agent = _highlightedAgents[i];
                if (agent == null) continue;
                try
                {
                    if (agent.IsActive())
                    {
                        MBAgentVisuals visuals = agent.AgentVisuals;
                        if (visuals != null && visuals.IsValid()) visuals.SetContourColor(null);
                    }
                }
                catch
                {
                }
            }
            _highlightedAgents.Clear();
        }

        private void TogglePause(Mission mission)
        {
            if (MissionState.Current == null) return;
            if (mission != null && mission.IsFastForward && _fastForwardByRts)
            {
                try { mission.SetFastForwardingFromUI(false); } catch { }
                _fastForwardByRts = false;
                RuntimeState.Log("RTS_TIME mode=fast-off");
            }
            bool paused = !MissionState.Current.Paused;
            MissionState.Current.Paused = paused;
            _timePausedByRts = paused;
            Notify(paused ? "RTS 已暂停（T 继续，镜头与指挥仍可用）" : "RTS 继续");
            RuntimeState.Log("RTS_TIME mode=" + (paused ? "pause" : "resume"));
        }

        private void ToggleSlowMotion(Mission mission)
        {
            if (mission == null) return;
            if (_slowMotionAdded)
            {
                try { mission.RemoveTimeSpeedRequest(TimeSpeedRequestId); } catch (Exception ex) { RuntimeState.LogException("RTS_TIME_ERROR", ex); }
                _slowMotionAdded = false;
                Notify("RTS 慢速关闭");
                RuntimeState.Log("RTS_TIME mode=slow-off");
                return;
            }
            if (_fastForwardByRts)
            {
                try { mission.SetFastForwardingFromUI(false); } catch { }
                _fastForwardByRts = false;
            }
            try
            {
                // Vanilla RemoveTimeSpeedRequest calls RemoveAt(-1) when the ID is
                // absent, so only ever remove a request we know we added.
                mission.AddTimeSpeedRequest(new Mission.TimeSpeedRequest(RtsCommandMath.SlowMotionFactor, TimeSpeedRequestId));
                _slowMotionAdded = true;
                Notify("RTS 慢速 x" + RtsCommandMath.SlowMotionFactor.ToString("0.##", CultureInfo.InvariantCulture));
                RuntimeState.Log("RTS_TIME mode=slow-on factor=" + RtsCommandMath.SlowMotionFactor.ToString("0.##", CultureInfo.InvariantCulture));
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_TIME_ERROR", ex);
                Notify("RTS: 无法设置慢速");
            }
        }

        private void ToggleFastForward(Mission mission)
        {
            if (mission == null) return;
            if (_fastForwardByRts)
            {
                try { mission.SetFastForwardingFromUI(false); } catch (Exception ex) { RuntimeState.LogException("RTS_TIME_ERROR", ex); }
                _fastForwardByRts = false;
                Notify("RTS 快进关闭");
                RuntimeState.Log("RTS_TIME mode=fast-off");
                return;
            }
            if (_slowMotionAdded)
            {
                try { mission.RemoveTimeSpeedRequest(TimeSpeedRequestId); } catch { }
                _slowMotionAdded = false;
            }
            if (_timePausedByRts)
            {
                try
                {
                    if (MissionState.Current != null) MissionState.Current.Paused = false;
                }
                catch { }
                _timePausedByRts = false;
            }
            try
            {
                mission.SetFastForwardingFromUI(true);
                _fastForwardByRts = true;
                Notify("RTS 快进 10x（] 关闭，= 恢复正常）");
                RuntimeState.Log("RTS_TIME mode=fast-on");
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_TIME_ERROR", ex);
                Notify("RTS: 无法设置快进");
            }
        }

        private void ResetTimeControl(Mission mission, bool announce)
        {
            bool changed = false;
            if (_slowMotionAdded)
            {
                if (mission != null)
                {
                    try { mission.RemoveTimeSpeedRequest(TimeSpeedRequestId); } catch (Exception ex) { RuntimeState.LogException("RTS_TIME_ERROR", ex); }
                }
                _slowMotionAdded = false;
                changed = true;
            }
            if (_fastForwardByRts)
            {
                if (mission != null)
                {
                    try { mission.SetFastForwardingFromUI(false); } catch (Exception ex) { RuntimeState.LogException("RTS_TIME_ERROR", ex); }
                }
                _fastForwardByRts = false;
                changed = true;
            }
            if (_timePausedByRts)
            {
                try
                {
                    if (MissionState.Current != null) MissionState.Current.Paused = false;
                }
                catch (Exception ex)
                {
                    RuntimeState.LogException("RTS_TIME_ERROR", ex);
                }
                _timePausedByRts = false;
                changed = true;
            }
            if (changed)
            {
                RuntimeState.Log("RTS_TIME mode=reset");
            }
            if (announce)
            {
                Notify("RTS 时间流速：正常");
            }
        }

        private bool IsAddModifierDown()
        {
            return TWInput.IsKeyDown(InputKey.LeftShift) || TWInput.IsKeyDown(InputKey.RightShift)
                || TWInput.IsKeyDown(InputKey.LeftControl) || TWInput.IsKeyDown(InputKey.RightControl);
        }

        private static bool IsFriendlyHuman(Mission mission, Agent agent)
        {
            return mission != null && mission.PlayerTeam != null && agent != null &&
                agent.IsActive() && agent.IsHuman && agent.Team == mission.PlayerTeam;
        }

        private static bool IsEnemyHuman(Mission mission, Agent agent)
        {
            return mission != null && mission.PlayerTeam != null && agent != null &&
                agent.IsActive() && agent.IsHuman && agent.Team != null &&
                agent.Team.IsEnemyOf(mission.PlayerTeam);
        }

        private static OrderController GetOrderController(Mission mission)
        {
            if (mission == null) return null;
            try
            {
                Team team = mission.PlayerTeam;
                if (team == null) return null;
                return team.PlayerOrderController;
            }
            catch
            {
                return null;
            }
        }

        private static string FormatSelection(OrderController oc)
        {
            if (oc == null || oc.SelectedFormations.Count == 0) return "无";
            try
            {
                StringBuilder sb = new StringBuilder();
                for (int i = 0; i < oc.SelectedFormations.Count; i++)
                {
                    Formation f = oc.SelectedFormations[i];
                    if (f == null) continue;
                    if (sb.Length > 0) sb.Append(", ");
                    sb.Append(RtsCommandMath.FormationLabel((int)f.FormationIndex));
                    sb.Append("(");
                    sb.Append(f.CountOfUnits.ToString(CultureInfo.InvariantCulture));
                    sb.Append(")");
                }
                return sb.Length > 0 ? sb.ToString() : "无";
            }
            catch
            {
                return "?";
            }
        }

        private static string SafeAgentName(Agent agent)
        {
            if (agent == null) return "none";
            try
            {
                string name = agent.Name;
                if (!string.IsNullOrEmpty(name)) return name;
            }
            catch
            {
            }
            try
            {
                return "agent#" + agent.Index.ToString(CultureInfo.InvariantCulture);
            }
            catch
            {
                return "agent";
            }
        }

        private static void Notify(string message)
        {
            try
            {
                MessageManager.DisplayMessage(message, uint.MaxValue);
            }
            catch
            {
            }
        }

        private static bool TryNormalizeDirection(Vec3 delta, out Vec3 direction)
        {
            float length = (float)Math.Sqrt(delta.x * delta.x + delta.y * delta.y + delta.z * delta.z);
            if (float.IsNaN(length) || float.IsInfinity(length) || length < 0.0001f)
            {
                direction = Vec3.Zero;
                return false;
            }
            direction = new Vec3(delta.x / length, delta.y / length, delta.z / length, -1f);
            return true;
        }

        private Agent PickAgent(Mission mission, MissionScreen screen, Vec2 screenPoint)
        {
            if (mission == null || screen == null) return null;
            try
            {
                Vec3 rayBegin;
                Vec3 rayEnd;
                screen.ScreenPointToWorldRay(screenPoint, out rayBegin, out rayEnd);
                Vec3 direction;
                if (!TryNormalizeDirection(rayEnd - rayBegin, out direction)) return null;
                Vec3 far = new Vec3(rayBegin.x + direction.x * 1500f, rayBegin.y + direction.y * 1500f,
                    rayBegin.z + direction.z * 1500f, -1f);
                float distance;
                Agent agent = mission.RayCastForClosestAgent(rayBegin, far, -1, 0.8f, out distance);
                if (agent != null && agent.IsActive()) return agent;
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_PICK_AGENT_ERROR", ex);
            }
            return null;
        }

        private bool PickGround(Mission mission, MissionScreen screen, Vec2 screenPoint, out Vec3 ground)
        {
            ground = Vec3.Zero;
            if (mission == null || screen == null) return false;
            try
            {
                // Prefer the vanilla SceneView ground projection used by OrderFlag:
                // it follows the active CombatCamera/CustomCamera and the live mouse
                // position, so it works while the RTS camera and the vanilla order
                // interface are both active. The manual ray below remains a fallback.
                Vec3 projected;
                Vec3 projectedNormal;
                if (screen.GetProjectedMousePositionOnGround(out projected, out projectedNormal,
                        (BodyFlags)67108864, true)
                    && projected.IsValid && !float.IsNaN(projected.x) && !float.IsNaN(projected.y)
                    && !float.IsInfinity(projected.x) && !float.IsInfinity(projected.y))
                {
                    ground = projected;
                    return true;
                }
                Vec3 rayBegin;
                Vec3 rayEnd;
                screen.ScreenPointToWorldRay(screenPoint, out rayBegin, out rayEnd);
                Vec3 direction;
                if (!TryNormalizeDirection(rayEnd - rayBegin, out direction)) return false;
                Vec3 far = new Vec3(rayBegin.x + direction.x * 1500f, rayBegin.y + direction.y * 1500f,
                    rayBegin.z + direction.z * 1500f, -1f);
                float collisionDistance;
                Vec3 closestPoint;
                WeakGameEntity collidedEntity;
                if (mission.Scene.RayCastForClosestEntityOrTerrain(rayBegin, far, out collisionDistance,
                    out closestPoint, out collidedEntity, 0.3f, (BodyFlags)67188481))
                {
                    ground = new Vec3(rayBegin.x + direction.x * collisionDistance,
                        rayBegin.y + direction.y * collisionDistance,
                        rayBegin.z + direction.z * collisionDistance, -1f);
                    return true;
                }
                for (int i = 1; i <= 400; i++)
                {
                    float t = i * 2f;
                    Vec3 p = new Vec3(rayBegin.x + direction.x * t, rayBegin.y + direction.y * t,
                        rayBegin.z + direction.z * t, -1f);
                    float terrain = TerrainZ(mission, p.x, p.y, float.NaN);
                    if (!float.IsNaN(terrain) && p.z <= terrain + 0.05f)
                    {
                        ground = new Vec3(p.x, p.y, terrain, -1f);
                        return true;
                    }
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_PICK_GROUND_ERROR", ex);
            }
            return false;
        }

        private Formation PickFormationByScreen(Mission mission, OrderController oc, bool playerTeam, Vec2 mouse)
        {
            if (mission == null || _screen == null || _screen.SceneView == null || mission.PlayerTeam == null) return null;
            Formation markerHit = PickFormationMarkerByPixel(mission, oc, playerTeam, TWInput.MousePositionPixel);
            if (markerHit != null) return markerHit;
            float aspect = Screen.RealScreenResolutionHeight > 0.01f
                ? Screen.RealScreenResolutionWidth / Screen.RealScreenResolutionHeight
                : 1.7777778f;
            if (float.IsNaN(aspect) || aspect <= 0.01f) aspect = 1.7777778f;
            Formation best = null;
            float radius = RtsCommandMath.PickRadiusNormalized;
            float bestDistanceSquared = radius * radius;
            if (playerTeam)
            {
                Team team = mission.PlayerTeam;
                for (int i = 0; i < team.FormationsIncludingEmpty.Count; i++)
                {
                    Formation f = team.FormationsIncludingEmpty[i];
                    if (f == null || f.CountOfUnits <= 0) continue;
                    if (oc != null && !oc.IsFormationSelectable(f)) continue;
                    ConsiderFormationForScreenPick(mission, f, mouse, aspect, ref best, ref bestDistanceSquared);
                }
            }
            else
            {
                foreach (Team team in mission.Teams)
                {
                    if (team == null || !team.IsEnemyOf(mission.PlayerTeam)) continue;
                    for (int i = 0; i < team.FormationsIncludingEmpty.Count; i++)
                    {
                        Formation f = team.FormationsIncludingEmpty[i];
                        if (f == null || f.CountOfUnits <= 0) continue;
                        ConsiderFormationForScreenPick(mission, f, mouse, aspect, ref best, ref bestDistanceSquared);
                    }
                }
            }
            return best;
        }

        private Formation PickFormationMarkerByPixel(Mission mission, OrderController oc, bool playerTeam, Vec2 mousePixel)
        {
            if (mission == null || _screen == null || mission.PlayerTeam == null) return null;
            try
            {
                Camera activeCamera = _screen.CustomCamera ?? _screen.CombatCamera;
                if (activeCamera == null) return null;
                float radius = RtsCommandMath.MarkerPickRadiusPixels(Screen.RealScreenResolutionHeight);
                float bestDistanceSquared = radius * radius;
                Formation best = null;
                if (playerTeam)
                {
                    Team team = mission.PlayerTeam;
                    for (int i = 0; i < team.FormationsIncludingEmpty.Count; i++)
                    {
                        Formation f = team.FormationsIncludingEmpty[i];
                        if (f == null || f.CountOfUnits <= 0) continue;
                        if (oc != null && !oc.IsFormationSelectable(f)) continue;
                        ConsiderFormationMarkerPixel(mission, activeCamera, f, mousePixel, ref best, ref bestDistanceSquared);
                    }
                }
                else
                {
                    foreach (Team team in mission.Teams)
                    {
                        if (team == null || !team.IsEnemyOf(mission.PlayerTeam)) continue;
                        for (int i = 0; i < team.FormationsIncludingEmpty.Count; i++)
                        {
                            Formation f = team.FormationsIncludingEmpty[i];
                            if (f == null || f.CountOfUnits <= 0) continue;
                            ConsiderFormationMarkerPixel(mission, activeCamera, f, mousePixel, ref best, ref bestDistanceSquared);
                        }
                    }
                }
                return best;
            }
            catch (Exception ex)
            {
                float now = MBCommon.GetApplicationTime();
                if (now >= _nextPickMarkerLogTime)
                {
                    _nextPickMarkerLogTime = now + 5f;
                    RuntimeState.LogException("RTS_PICK_MARKER_ERROR", ex);
                }
                return null;
            }
        }

        private void ConsiderFormationMarkerPixel(Mission mission, Camera activeCamera, Formation formation,
            Vec2 mousePixel, ref Formation best, ref float bestDistanceSquared)
        {
            try
            {
                Vec3 anchor;
                WorldPosition median = formation.CachedMedianPosition;
                if (median.IsValid)
                {
                    Vec3 ground = median.GetGroundVec3();
                    anchor = new Vec3(ground.x, ground.y, ground.z + 3f, -1f);
                }
                else
                {
                    Vec2 pos = formation.CurrentPosition;
                    float z = TerrainZ(mission, pos.x, pos.y, _focusZ);
                    anchor = new Vec3(pos.x, pos.y, z + 3f, -1f);
                }
                float sx = 0f;
                float sy = 0f;
                float w = 0f;
                MBWindowManager.WorldToScreenInsideUsableArea(activeCamera, anchor, ref sx, ref sy, ref w);
                if (w <= 0f || float.IsNaN(sx) || float.IsNaN(sy)
                    || float.IsInfinity(sx) || float.IsInfinity(sy)) return;
                float dx = sx - mousePixel.x;
                float dy = sy - mousePixel.y;
                float distanceSquared = dx * dx + dy * dy;
                if (distanceSquared < bestDistanceSquared)
                {
                    bestDistanceSquared = distanceSquared;
                    best = formation;
                }
            }
            catch
            {
            }
        }

        private void ConsiderFormationForScreenPick(Mission mission, Formation formation, Vec2 mouse,
            float aspect, ref Formation best, ref float bestDistanceSquared)
        {
            try
            {
                Vec2 pos = formation.CurrentPosition;
                float z = TerrainZ(mission, pos.x, pos.y, _focusZ) + 1.5f;
                Vec3 anchor = new Vec3(pos.x, pos.y, z, -1f);
                ConsiderAnchorForScreenPick(formation, anchor, mouse, aspect, ref best, ref bestDistanceSquared);
            }
            catch
            {
            }
        }

        private void ConsiderAnchorForScreenPick(Formation formation, Vec3 anchor, Vec2 mouse,
            float aspect, ref Formation best, ref float bestDistanceSquared)
        {
            try
            {
                float camX = RtsCameraMath.CameraPosX(_focusX, _yaw, _pitch, _distance);
                float camY = RtsCameraMath.CameraPosY(_focusY, _yaw, _pitch, _distance);
                float camZ = RtsCameraMath.CameraPosZ(_focusZ, _pitch, _distance);
                float fx = _focusX - camX;
                float fy = _focusY - camY;
                float fz = _focusZ - camZ;
                float ax = anchor.x - camX;
                float ay = anchor.y - camY;
                float az = anchor.z - camZ;
                if (ax * fx + ay * fy + az * fz <= 0f) return;
                Vec2 screenPoint = _screen.SceneView.WorldPointToScreenPoint(anchor);
                if (float.IsNaN(screenPoint.x) || float.IsNaN(screenPoint.y) ||
                    float.IsInfinity(screenPoint.x) || float.IsInfinity(screenPoint.y)) return;
                if (screenPoint.x < -0.25f || screenPoint.x > 1.25f || screenPoint.y < -0.25f || screenPoint.y > 1.25f) return;
                float distanceSquared = RtsCommandMath.ScreenDistanceSquared(screenPoint.x, screenPoint.y, mouse.x, mouse.y, aspect);
                if (distanceSquared < bestDistanceSquared)
                {
                    bestDistanceSquared = distanceSquared;
                    best = formation;
                }
            }
            catch
            {
            }
        }

        private void ConsiderFormationSamplesForScreenPick(Mission mission, Formation formation, Vec2 mouse,
            float aspect, ref Formation best, ref float bestDistanceSquared)
        {
            if (formation == null || formation.CountOfUnits <= 0) return;
            try
            {
                Vec2 center = formation.CurrentPosition;
                float centerZ = TerrainZ(mission, center.x, center.y, _focusZ);
                ConsiderAnchorForScreenPick(formation, new Vec3(center.x, center.y, centerZ + 1.2f, -1f),
                    mouse, aspect, ref best, ref bestDistanceSquared);
                // Use the same 3m-high anchor as the vanilla overhead formation
                // marker so clicking the icon targets the formation even when the
                // median position differs from CurrentPosition.
                try
                {
                    WorldPosition median = formation.CachedMedianPosition;
                    if (median.IsValid)
                    {
                        Vec3 medianGround = median.GetGroundVec3();
                        ConsiderAnchorForScreenPick(formation,
                            new Vec3(medianGround.x, medianGround.y, medianGround.z + 3f, -1f),
                            mouse, aspect, ref best, ref bestDistanceSquared);
                    }
                }
                catch
                {
                }
                // Sample the four current footprint corners so a click anywhere in
                // a wide/deep enemy formation also targets it.
                Vec2 dir = formation.Direction;
                float dx = dir.x;
                float dy = dir.y;
                float length = (float)Math.Sqrt(dx * dx + dy * dy);
                if (length > 0.0001f)
                {
                    dx /= length;
                    dy /= length;
                    float halfW = Math.Max(1f, formation.Width) * 0.5f;
                    float halfD = Math.Max(1f, formation.Depth) * 0.5f;
                    for (int sx = -1; sx <= 1; sx += 2)
                    {
                        for (int sy = -1; sy <= 1; sy += 2)
                        {
                            float right = sx * halfW;
                            float forward = -sy * halfD;
                            float x = RtsMarkerMath.FootprintX(center.x, dx, dy, right, forward);
                            float y = RtsMarkerMath.FootprintY(center.y, dx, dy, right, forward);
                            float z = TerrainZ(mission, x, y, centerZ);
                            ConsiderAnchorForScreenPick(formation, new Vec3(x, y, z + 1.2f, -1f),
                                mouse, aspect, ref best, ref bestDistanceSquared);
                        }
                    }
                }
                // Project every active enemy soldier: when the camera is far away a
                // thin world-ray can slip between soldiers, while the projected
                // screen point still picks the formation the player clicked.
                foreach (Agent agent in formation.GetUnitsWithoutDetachedOnes())
                {
                    if (agent == null || !agent.IsActive() || !agent.IsHuman) continue;
                    Vec3 position = agent.Position;
                    ConsiderAnchorForScreenPick(formation, new Vec3(position.x, position.y, position.z + 1.0f, -1f),
                        mouse, aspect, ref best, ref bestDistanceSquared);
                }
            }
            catch
            {
            }
        }

        private Formation PickEnemyFormationForCursor(Mission mission, Vec2 mouse)
        {
            if (mission == null || _screen == null || _screen.SceneView == null || mission.PlayerTeam == null) return null;
            Agent picked = PickAgent(mission, _screen, mouse);
            if (picked != null && IsEnemyHuman(mission, picked) && picked.Formation != null) return picked.Formation;
            Formation markerFormation = PickFormationMarkerByPixel(mission, null, false, TWInput.MousePositionPixel);
            if (markerFormation != null) return markerFormation;
            float aspect = Screen.RealScreenResolutionHeight > 0.01f
                ? Screen.RealScreenResolutionWidth / Screen.RealScreenResolutionHeight
                : RtsCameraMath.DefaultAspect;
            if (float.IsNaN(aspect) || aspect <= 0.01f) aspect = RtsCameraMath.DefaultAspect;
            Formation best = null;
            float radius = RtsCommandMath.PickRadiusNormalized;
            float bestDistanceSquared = radius * radius;
            foreach (Team team in mission.Teams)
            {
                if (team == null || !team.IsEnemyOf(mission.PlayerTeam)) continue;
                for (int i = 0; i < team.FormationsIncludingEmpty.Count; i++)
                {
                    Formation formation = team.FormationsIncludingEmpty[i];
                    if (formation == null || formation.CountOfUnits <= 0) continue;
                    ConsiderFormationSamplesForScreenPick(mission, formation, mouse, aspect, ref best, ref bestDistanceSquared);
                }
            }
            return best;
        }

        private void ApplyCamera(Mission mission)
        {
            Camera cam = _camera;
            if (cam == null) return;
            // Keep the orbit focus and the camera itself inside the mission's walk
            // area. Beyond the battle boundaries some scenes have no terrain mesh;
            // letting the RTS camera fly out there made the map edge turn into void
            // and agents standing at the edge disappear from view (v0.2.21).
            ClampToBoundaries(mission, ref _focusX, ref _focusY);
            // Keep the focus on the terrain so the camera never sinks into hills
            // while panning; fall back to the current height if terrain is missing.
            _focusZ = TerrainZ(mission, _focusX, _focusY, _focusZ);
            float cx = RtsCameraMath.CameraPosX(_focusX, _yaw, _pitch, _distance);
            float cy = RtsCameraMath.CameraPosY(_focusY, _yaw, _pitch, _distance);
            float cz = RtsCameraMath.CameraPosZ(_focusZ, _pitch, _distance);
            ClampToBoundaries(mission, ref cx, ref cy);
            float cameraTerrain = TerrainZ(mission, cx, cy, float.NaN);
            if (!float.IsNaN(cameraTerrain) && cz < cameraTerrain + 1.0f)
            {
                cz = cameraTerrain + 1.0f;
            }
            Vec3 position = new Vec3(cx, cy, cz, -1f);
            Vec3 target = new Vec3(_focusX, _focusY, _focusZ, -1f);
            // MissionScreen skips CustomCamera.SetFovVertical whenever its own
            // zoom amount is zero; without this the custom camera kept a default
            // far plane and clipped far terrain nodes/agents into a blue void.
            try
            {
                float aspect = Screen.RealScreenResolutionHeight > 0.01f
                    ? Screen.RealScreenResolutionWidth / Screen.RealScreenResolutionHeight
                    : RtsCameraMath.DefaultAspect;
                if (float.IsNaN(aspect) || aspect <= 0.01f) aspect = RtsCameraMath.DefaultAspect;
                float fovRadians = RtsCameraMath.FieldOfViewDegrees * ((float)Math.PI / 180f);
                cam.SetFovVertical(fovRadians, aspect, RtsCameraMath.NearClipPlane, RtsCameraMath.FarClipPlane);
            }
            catch (Exception ex)
            {
                float now = MBCommon.GetApplicationTime();
                if (now >= _nextCameraFovLogTime)
                {
                    _nextCameraFovLogTime = now + 5f;
                    RuntimeState.LogException("RTS_CAMERA_FOV_ERROR", ex);
                }
            }
            cam.LookAt(position, target, Vec3.Up);
            // With a CustomCamera vanilla MissionScreen stops calling
            // Mission.SetCameraFrame, leaving the engine's mission camera frame at
            // its pre-RTS position. RTSCamera calls it every frame as well; keeping
            // the mission camera in sync lets the engine's camera-relative visibility
            // and audio/attenuation logic follow the RTS camera.
            try
            {
                MatrixFrame frame = cam.Frame;
                mission.SetCameraFrame(ref frame, 1f);
            }
            catch (Exception ex)
            {
                float now = MBCommon.GetApplicationTime();
                if (now >= _nextCameraFrameLogTime)
                {
                    _nextCameraFrameLogTime = now + 5f;
                    RuntimeState.LogException("RTS_CAMERA_FRAME_ERROR", ex);
                }
            }
        }

        internal static void ClampToBoundaries(Mission mission, ref float x, ref float y)
        {
            if (mission == null) return;
            try
            {
                if (float.IsNaN(x) || float.IsNaN(y) || float.IsInfinity(x) || float.IsInfinity(y)) return;
                Vec2 point = new Vec2(x, y);
                if (mission.IsPositionInsideBoundaries(point)) return;
                Vec2 closest = mission.GetClosestBoundaryPosition(point);
                if (!float.IsNaN(closest.x) && !float.IsNaN(closest.y)
                    && !float.IsInfinity(closest.x) && !float.IsInfinity(closest.y))
                {
                    x = closest.x;
                    y = closest.y;
                }
            }
            catch (Exception ex)
            {
                float now = MBCommon.GetApplicationTime();
                if (now >= _nextBoundaryLogTime)
                {
                    _nextBoundaryLogTime = now + 5f;
                    RuntimeState.LogException("RTS_BOUNDARY_ERROR", ex);
                }
            }
        }

        private static float TerrainZ(Mission mission, float x, float y, float fallback)
        {
            try
            {
                if (mission != null && mission.Scene != null)
                {
                    Vec2 point = new Vec2(x, y);
                    float z = mission.Scene.GetTerrainHeight(point);
                    if (!float.IsNaN(z) && !float.IsInfinity(z)) return z;
                }
            }
            catch
            {
                // Terrain sampling must never break the camera.
            }
            return fallback;
        }

        private void Disable(string reason, Mission mission)
        {
            if (!_active) return;
            _active = false;
            if (ReferenceEquals(_activeInstance, this)) _activeInstance = null;
            ResetMouseInput();
            _noticeText = "";
            _noticeUntil = 0f;
            RtsOrderUi.Close(mission);
            RtsOrderUi.Update(mission, false);
            RtsOrderUiPatch.ResetScope();
            RtsHud.Update(mission, false, "");
            RtsDestinationMarkers.Reset(mission);
            _chargeTargets.Clear();
            ResetTimeControl(mission, false);
            ClearHighlights();
            _targetFormation = null;
            ReleaseMouseLayer();
            RestorePlayerController();
            ReleaseCamera();
            RuntimeState.Log("RTS_CAMERA_OFF reason=" + reason);
        }

        private void RestorePlayerController()
        {
            Agent agent = _rtsControlledAgent;
            _rtsControlledAgent = null;
            if (agent == null) return;
            try
            {
                if (agent.IsActive() && agent.Controller == AgentControllerType.AI)
                {
                    agent.Controller = AgentControllerType.Player;
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_CAMERA_RESTORE_ERROR", ex);
            }
        }

        private void ReleaseMouseLayer()
        {
            RtsMouseLayer layer = _mouseLayer;
            _mouseLayer = null;
            MissionScreen screen = _screen;
            if (layer == null || screen == null) return;
            try
            {
                screen.RemoveLayer(layer);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_MOUSE_LAYER_ERROR", ex);
            }
        }

        private void ReleaseCamera()
        {
            Camera cam = _camera;
            _camera = null;
            MissionScreen screen = _screen;
            _screen = null;
            try
            {
                if (screen != null && cam != null && ReferenceEquals(screen.CustomCamera, cam))
                {
                    screen.CustomCamera = null;
                }
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_CAMERA_RELEASE_ERROR", ex);
            }
            try
            {
                if (cam != null) cam.ReleaseCamera();
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_CAMERA_RELEASE_ERROR", ex);
            }
        }

        protected override void OnEndMission()
        {
            CleanupOnMissionEnd();
        }

        public override void OnRemoveBehavior()
        {
            CleanupOnMissionEnd();
        }

        private void CleanupOnMissionEnd()
        {
            bool wasActive = _active;
            bool hadHud = RtsHud.HasCurrentMixin;
            int trackedMarkers = RtsDestinationMarkers.TrackedEntityCount;
            _active = false;
            if (ReferenceEquals(_activeInstance, this)) _activeInstance = null;
            ResetMouseInput();
            _noticeText = "";
            _noticeUntil = 0f;
            RtsOrderUiPatch.ResetScope();
            RtsHud.DetachMission();
            RtsDestinationMarkers.Reset(Mission.Current);
            _chargeTargets.Clear();
            // The mission is ending: never touch agents, only return the camera
            // and release any time-control state/reference we added.
            _rtsControlledAgent = null;
            _commanderAgent = null;
            _lastCommandFormation = null;
            _targetFormation = null;
            _hasLastCommanderPosition = false;
            _lastCommanderPosition = default(Vec3);
            _hasInputFrame = false;
            _lastInputFrame = 0;
            _lastInputTime = 0f;
            ResetTimeControl(Mission.Current, false);
            ClearHighlights();
            bool hadCamera = _camera != null || _screen != null;
            ReleaseMouseLayer();
            ReleaseCamera();
            if (wasActive || hadCamera)
            {
                RuntimeState.Log("RTS_CAMERA_OFF reason=mission-end");
            }
            if (!_missionCleanupLogged)
            {
                _missionCleanupLogged = true;
                RuntimeState.Log("RTS_CLEANUP hud=" + (hadHud ? "detached" : "none")
                    + " markers_removed=" + trackedMarkers.ToString(CultureInfo.InvariantCulture)
                    + " markers_left=" + RtsDestinationMarkers.TrackedEntityCount.ToString(CultureInfo.InvariantCulture)
                    + " meshes_left=" + RtsDestinationMarkers.TrackedMeshCount.ToString(CultureInfo.InvariantCulture)
                    + " charge_targets=" + _chargeTargets.Count.ToString(CultureInfo.InvariantCulture)
                    + " highlights=" + _highlightedAgents.Count.ToString(CultureInfo.InvariantCulture));
            }
        }
    }
}
