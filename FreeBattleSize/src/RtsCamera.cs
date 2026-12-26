using System;
using System.Globalization;
using TaleWorlds.Core;
using TaleWorlds.Engine;
using TaleWorlds.Library;
using TaleWorlds.MountAndBlade;
using TaleWorlds.MountAndBlade.View.Screens;
using TaleWorlds.ScreenSystem;
using TWInput = TaleWorlds.InputSystem.Input;
using InputKey = TaleWorlds.InputSystem.InputKey;

namespace FreeBattleSize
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
        internal const float MinPanSpeed = 12f;
        internal const float PanSpeedPerDistance = 0.22f;
        internal const float ShiftMultiplier = 3.5f;
        internal const float VerticalSpeed = 30f;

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
            return ClampDistance(distance - scroll * ZoomPerScroll);
        }
    }

    /// <summary>
    /// RTS free camera (free view) mission behavior, modeled on the community
    /// "RTS Camera" mod's core: F10 toggles a top-down free camera in battles,
    /// WASD pans over the ground, Space/Z and the mouse wheel change altitude,
    /// the mouse (or Q/E) rotates the view, Shift speeds up panning. While the
    /// camera is active the player's character is handed to the AI (same
    /// Controller switch vanilla uses when the player becomes a ghost) and is
    /// returned to the player on exit. The camera is attached through the
    /// vanilla MissionScreen.CustomCamera hook (the same hook YiGu's own fixed
    /// battle camera uses), so this feature installs no Harmony patches and
    /// does not touch any YiGu-protected method.
    /// </summary>
    public sealed class RtsCameraBehavior : MissionBehavior
    {
        private bool _active;
        private MissionScreen _screen;
        private Camera _camera;
        private Agent _aiAgent;
        private float _focusX;
        private float _focusY;
        private float _focusZ;
        private float _yaw;
        private float _pitch;
        private float _distance;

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
                    if (_active) Disable("config-disabled");
                    return;
                }
                bool canToggle = mission.Mode == MissionMode.Battle && mission.IsDeploymentFinished;
                if (canToggle && TWInput.IsKeyPressed(InputKey.F10))
                {
                    if (_active) Disable("toggle");
                    else Enable(mission);
                }
                if (!_active) return;
                if (_screen == null)
                {
                    Disable("screen-lost");
                    return;
                }
                UpdateInput(mission, dt);
                ApplyCamera(mission);
            }
            catch (Exception ex)
            {
                RuntimeState.LogException("RTS_CAMERA_ERROR", ex);
                try { if (_active) Disable("error"); } catch { }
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

            bool aiSwitched = false;
            if (hasPlayer && playerAgent.Controller == AgentControllerType.Player)
            {
                try
                {
                    playerAgent.Controller = AgentControllerType.AI;
                    _aiAgent = playerAgent;
                    aiSwitched = true;
                }
                catch (Exception ex)
                {
                    RuntimeState.LogException("RTS_CAMERA_AI_SWITCH_ERROR", ex);
                }
            }
            RuntimeState.Log("RTS_CAMERA_ON focus_x=" + _focusX.ToString("F1", CultureInfo.InvariantCulture)
                + " focus_y=" + _focusY.ToString("F1", CultureInfo.InvariantCulture)
                + " yaw=" + _yaw.ToString("F3", CultureInfo.InvariantCulture)
                + " pitch=" + _pitch.ToString("F3", CultureInfo.InvariantCulture)
                + " distance=" + _distance.ToString("F0", CultureInfo.InvariantCulture)
                + " player_ai=" + (aiSwitched ? "true" : "false"));
        }

        private void UpdateInput(Mission mission, float dt)
        {
            if (MBCommon.IsPaused) return;
            if (mission.IsOrderMenuOpen) return;
            if (TWInput.IsGamepadActive) return;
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

            float mouseX = TWInput.MouseMoveX;
            float mouseY = TWInput.MouseMoveY;
            if (mouseX != 0f) _yaw = RtsCameraMath.YawAfterMouse(_yaw, mouseX);
            if (mouseY != 0f) _pitch = RtsCameraMath.PitchAfterMouse(_pitch, mouseY);
            if (rotateLeft) _yaw = RtsCameraMath.NormalizeYaw(_yaw + RtsCameraMath.KeyRotateSpeed * step);
            if (rotateRight) _yaw = RtsCameraMath.NormalizeYaw(_yaw - RtsCameraMath.KeyRotateSpeed * step);

            float scroll = TWInput.DeltaMouseScroll;
            if (scroll != 0f) _distance = RtsCameraMath.DistanceAfterScroll(_distance, scroll);
        }

        private void ApplyCamera(Mission mission)
        {
            Camera cam = _camera;
            if (cam == null) return;
            // Keep the focus on the terrain so the camera never sinks into hills
            // while panning; fall back to the current height if terrain is missing.
            _focusZ = TerrainZ(mission, _focusX, _focusY, _focusZ);
            float cx = RtsCameraMath.CameraPosX(_focusX, _yaw, _pitch, _distance);
            float cy = RtsCameraMath.CameraPosY(_focusY, _yaw, _pitch, _distance);
            float cz = RtsCameraMath.CameraPosZ(_focusZ, _pitch, _distance);
            Vec3 position = new Vec3(cx, cy, cz, -1f);
            Vec3 target = new Vec3(_focusX, _focusY, _focusZ, -1f);
            cam.LookAt(position, target, Vec3.Up);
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

        private void Disable(string reason)
        {
            if (!_active) return;
            _active = false;
            RestorePlayerController();
            ReleaseCamera();
            RuntimeState.Log("RTS_CAMERA_OFF reason=" + reason);
        }

        private void RestorePlayerController()
        {
            Agent agent = _aiAgent;
            _aiAgent = null;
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
            _active = false;
            // The mission is ending: never touch agents, only give the camera back.
            _aiAgent = null;
            bool hadCamera = _camera != null || _screen != null;
            ReleaseCamera();
            if (wasActive || hadCamera)
            {
                RuntimeState.Log("RTS_CAMERA_OFF reason=mission-end");
            }
        }
    }
}
