using System;
using System.Collections.Generic;
using TaleWorlds.Engine;
using TaleWorlds.Library;
using TaleWorlds.MountAndBlade;

namespace FreeBattleSize
{
    /// <summary>
    /// Pure footprint/path math for the RTS destination marker (v0.2.21).
    /// Formation coordinates follow Bannerlord's OrderPosition convention:
    /// OrderPosition is the front-rank centre, the formation extends backwards
    /// (-direction) by Depth and sideways by +/- Width/2.
    /// </summary>
    internal static class RtsMarkerMath
    {
        internal const float BoxFrontOffset = 0.5f;
        internal const float BoxSideOffset = 0.1f;
        internal const float MarkerHeightOffset = 1.0f;
        internal const float DotSpacing = 1.5f;
        internal const float PathSpacing = 2.5f;
        internal const float ArrivedDistance = 1.5f;
        internal const int MaxDotsPerFormation = 180;
        internal const int MaxPathDotsPerFormation = 80;

        // Local formation layout: local right = (dirY, -dirX), local forward = (dirX, dirY).
        internal static float FootprintX(float centerX, float dirX, float dirY, float rightOffset, float forwardOffset)
        {
            return centerX + dirY * rightOffset + dirX * forwardOffset;
        }

        internal static float FootprintY(float centerY, float dirX, float dirY, float rightOffset, float forwardOffset)
        {
            return centerY - dirX * rightOffset + dirY * forwardOffset;
        }

        internal static int EdgeDotCount(float length, float spacing)
        {
            if (!(length > 0f) || !(spacing > 0f)) return 1;
            int count = (int)Math.Ceiling((double)(length / spacing));
            if (count < 2) count = 2;
            return count;
        }

        internal static int PerimeterDotCount(float width, float depth, float spacing)
        {
            float sideWidth = Math.Max(0f, width) + 2f * BoxSideOffset;
            float sideDepth = Math.Max(0f, depth) + BoxFrontOffset;
            return 2 * (EdgeDotCount(sideWidth, spacing) + EdgeDotCount(sideDepth, spacing));
        }

        internal static int PathDotCount(float length, float spacing)
        {
            if (!(length > 0f) || !(spacing > 0f)) return 0;
            if (length <= spacing) return 0;
            int count = (int)Math.Floor((double)(length / spacing));
            if (count < 0) count = 0;
            return count;
        }
    }

    /// <summary>
    /// Persistent world-space destination marker (v0.2.21): for every player
    /// formation with an active move order it draws a green dot rectangle around
    /// the destination footprint, a dotted path from the current position and a
    /// vanilla order banner at the destination. It only creates GameEntities in
    /// the current scene and uses public Mission/Formation APIs, so it installs no
    /// Harmony patches and never touches YiGu-protected methods.
    /// </summary>
    internal static class RtsDestinationMarkers
    {
        private static readonly Color SelectedDotColor = new Color(0.5f, 1f, 0.5f, 1f);
        private static readonly Color UnselectedDotColor = new Color(0.9f, 1f, 0.9f, 1f);

        private static readonly List<GameEntity> DotEntities = new List<GameEntity>();
        private static readonly List<MetaMesh> DotMeshes = new List<MetaMesh>();
        private static readonly List<GameEntity> FlagEntities = new List<GameEntity>();
        private static Material _dotMaterial;
        private static Material _unselectedDotMaterial;
        private static bool _readyLogged;
        private static float _nextErrorLogTime;

        internal static void Update(Mission mission, OrderController orderController)
        {
            if (mission == null || orderController == null || mission.Scene == null)
            {
                HideFrom(0, 0, 0);
                return;
            }
            int dotCursor = 0;
            int flagCursor = 0;
            try
            {
                Team team = mission.PlayerTeam;
                if (team == null)
                {
                    HideFrom(0, 0, 0);
                    return;
                }
                for (int i = 0; i < team.FormationsIncludingEmpty.Count; i++)
                {
                    Formation formation = team.FormationsIncludingEmpty[i];
                    if (formation == null || formation.CountOfUnits <= 0) continue;
                    if (!formation.OrderPositionIsValid) continue;
                    if (formation.GetMovementState() != MovementOrder.MovementStateEnum.Hold) continue;

                    Vec2 orderPos = formation.OrderPosition;
                    // CurrentPosition is the formation's order-reference point in
                    // world space (offset-compensated equivalent of OrderPosition),
                    // so the arrival test is not fooled by deep formations whose
                    // average position sits several metres behind OrderPosition.
                    Vec2 currentReference = formation.CurrentPosition;
                    float ddx = orderPos.x - currentReference.x;
                    float ddy = orderPos.y - currentReference.y;
                    if (ddx * ddx + ddy * ddy <= RtsMarkerMath.ArrivedDistance * RtsMarkerMath.ArrivedDistance) continue;
                    Vec2 current = formation.CachedAveragePosition;

                    bool selected = false;
                    try { selected = orderController.IsFormationListening(formation); } catch { }

                    Vec2 dir = formation.Direction;
                    float dirX = dir.x;
                    float dirY = dir.y;
                    float dirLen = (float)Math.Sqrt(dirX * dirX + dirY * dirY);
                    if (!(dirLen > 0.0001f))
                    {
                        dirX = 1f;
                        dirY = 0f;
                    }
                    else
                    {
                        dirX /= dirLen;
                        dirY /= dirLen;
                    }

                    float width = formation.Width;
                    if (!(width > 0.5f)) width = 0.5f;
                    float depth = formation.Depth;
                    if (!(depth > 0.5f)) depth = 0.5f;
                    float halfW = width * 0.5f + RtsMarkerMath.BoxSideOffset;
                    float front = RtsMarkerMath.BoxFrontOffset;
                    float back = -depth;
                    float fallbackZ = formation.OrderGroundPosition.z + RtsMarkerMath.MarkerHeightOffset;

                    float spacing = RtsMarkerMath.DotSpacing;
                    int estimated = RtsMarkerMath.PerimeterDotCount(width, depth, spacing);
                    if (estimated > RtsMarkerMath.MaxDotsPerFormation)
                    {
                        spacing *= (float)estimated / (float)RtsMarkerMath.MaxDotsPerFormation;
                    }
                    int uCount = RtsMarkerMath.EdgeDotCount(halfW * 2f, spacing);
                    int vCount = RtsMarkerMath.EdgeDotCount(front - back, spacing);

                    for (int edge = 0; edge < 4; edge++)
                    {
                        int count = (edge == 0 || edge == 2) ? uCount : vCount;
                        for (int j = 0; j < count; j++)
                        {
                            float t = (float)j / (float)count;
                            float u;
                            float v;
                            if (edge == 0)
                            {
                                u = -halfW + t * (halfW * 2f);
                                v = front;
                            }
                            else if (edge == 1)
                            {
                                u = halfW;
                                v = front + t * (back - front);
                            }
                            else if (edge == 2)
                            {
                                u = halfW - t * (halfW * 2f);
                                v = back;
                            }
                            else
                            {
                                u = -halfW;
                                v = back + t * (front - back);
                            }
                            float x = RtsMarkerMath.FootprintX(orderPos.x, dirX, dirY, u, v);
                            float y = RtsMarkerMath.FootprintY(orderPos.y, dirX, dirY, u, v);
                            float z = TerrainZ(mission, x, y, fallbackZ);
                            PlaceDot(mission, dotCursor++, x, y, z, selected);
                        }
                    }

                    if (selected)
                    {
                        float centerV = (front + back) * 0.5f;
                        float endX = RtsMarkerMath.FootprintX(orderPos.x, dirX, dirY, 0f, centerV);
                        float endY = RtsMarkerMath.FootprintY(orderPos.y, dirX, dirY, 0f, centerV);
                        float pathDx = endX - current.x;
                        float pathDy = endY - current.y;
                        float pathLen = (float)Math.Sqrt(pathDx * pathDx + pathDy * pathDy);
                        int pathCount = RtsMarkerMath.PathDotCount(pathLen, RtsMarkerMath.PathSpacing);
                        if (pathCount > RtsMarkerMath.MaxPathDotsPerFormation)
                        {
                            pathCount = RtsMarkerMath.MaxPathDotsPerFormation;
                        }
                        for (int j = 1; j <= pathCount; j++)
                        {
                            float t = (float)j / (float)(pathCount + 1);
                            float x = current.x + pathDx * t;
                            float y = current.y + pathDy * t;
                            float z = TerrainZ(mission, x, y, fallbackZ);
                            PlaceDot(mission, dotCursor++, x, y, z, true);
                        }
                        PlaceFlag(mission, flagCursor++, orderPos.x, orderPos.y,
                            TerrainZ(mission, orderPos.x, orderPos.y, fallbackZ), dirX, dirY);
                    }
                }
                HideFrom(dotCursor, flagCursor, 0);
                if (!_readyLogged && dotCursor > 0)
                {
                    _readyLogged = true;
                    RuntimeState.Log("RTS_MARKER_READY meshes=barrier_sphere,order_flag_a material=vertex_color_blend_no_depth_mat");
                }
            }
            catch (Exception ex)
            {
                float now = MBCommon.GetApplicationTime();
                if (now >= _nextErrorLogTime)
                {
                    _nextErrorLogTime = now + 5f;
                    RuntimeState.LogException("RTS_MARKER_ERROR", ex);
                }
            }
        }

        internal static void Reset(Mission mission)
        {
            try
            {
                for (int i = 0; i < DotEntities.Count; i++)
                {
                    if (DotEntities[i] != null) DotEntities[i].SetVisibilityExcludeParents(false);
                }
                for (int i = 0; i < FlagEntities.Count; i++)
                {
                    if (FlagEntities[i] != null) FlagEntities[i].SetVisibilityExcludeParents(false);
                }
            }
            catch
            {
            }
            DotEntities.Clear();
            DotMeshes.Clear();
            FlagEntities.Clear();
            _dotMaterial = null;
            _unselectedDotMaterial = null;
            _readyLogged = false;
            _nextErrorLogTime = 0f;
        }

        private static void PlaceDot(Mission mission, int index, float x, float y, float z, bool selected)
        {
            while (DotEntities.Count <= index)
            {
                GameEntity entity = GameEntity.CreateEmpty(mission.Scene, true, true, true);
                entity.EntityFlags = entity.EntityFlags | EntityFlags.NotAffectedBySeason;
                MetaMesh mesh = MetaMesh.GetCopy("barrier_sphere", true, false);
                Material material = selected ? GetDotMaterial() : GetUnselectedDotMaterial();
                if (material != null) mesh.SetMaterial(material);
                uint color = selected ? SelectedDotColor.ToUnsignedInteger() : UnselectedDotColor.ToUnsignedInteger();
                mesh.SetFactor1(color);
                entity.AddComponent(mesh);
                entity.SetVisibilityExcludeParents(false);
                DotEntities.Add(entity);
                DotMeshes.Add(mesh);
            }
            GameEntity dot = DotEntities[index];
            MetaMesh dotMesh = DotMeshes[index];
            Material dotMaterial = selected ? GetDotMaterial() : GetUnselectedDotMaterial();
            if (dotMesh != null && dotMaterial != null) dotMesh.SetMaterial(dotMaterial);
            if (dotMesh != null)
            {
                uint color = selected ? SelectedDotColor.ToUnsignedInteger() : UnselectedDotColor.ToUnsignedInteger();
                dotMesh.SetFactor1(color);
            }
            Mat3 identity = Mat3.Identity;
            Vec3 dotPos = new Vec3(x, y, z, -1f);
            MatrixFrame frame = new MatrixFrame(ref identity, ref dotPos);
            dot.SetFrame(ref frame, true);
            dot.SetVisibilityExcludeParents(true);
            dot.SetAlpha(selected ? 1f : 0.35f);
        }

        private static void PlaceFlag(Mission mission, int index, float x, float y, float z, float dirX, float dirY)
        {
            while (FlagEntities.Count <= index)
            {
                GameEntity entity = GameEntity.CreateEmpty(mission.Scene, true, true, true);
                entity.EntityFlags = entity.EntityFlags | EntityFlags.NotAffectedBySeason;
                MetaMesh mesh = MetaMesh.GetCopy("order_flag_a", true, false);
                entity.AddComponent(mesh);
                entity.SetVisibilityExcludeParents(false);
                FlagEntities.Add(entity);
            }
            GameEntity flag = FlagEntities[index];
            Vec3 forward = new Vec3(dirX, dirY, 0f, -1f);
            Mat3 rotation = Mat3.CreateMat3WithForward(ref forward);
            Vec3 flagPos = new Vec3(x, y, z, -1f);
            MatrixFrame frame = new MatrixFrame(ref rotation, ref flagPos);
            Vec3 scale = new Vec3(30f, 30f, 30f, -1f);
            frame.Scale(ref scale);
            flag.SetFrame(ref frame, true);
            flag.SetVisibilityExcludeParents(true);
        }

        private static void HideFrom(int dotCursor, int flagCursor, int unused)
        {
            for (int i = dotCursor; i < DotEntities.Count; i++)
            {
                if (DotEntities[i] != null) DotEntities[i].SetVisibilityExcludeParents(false);
            }
            for (int i = flagCursor; i < FlagEntities.Count; i++)
            {
                if (FlagEntities[i] != null) FlagEntities[i].SetVisibilityExcludeParents(false);
            }
        }

        private static Material GetDotMaterial()
        {
            if (_dotMaterial == null)
            {
                _dotMaterial = Material.GetFromResource("vertex_color_blend_no_depth_mat").CreateCopy();
            }
            return _dotMaterial;
        }

        private static Material GetUnselectedDotMaterial()
        {
            if (_unselectedDotMaterial == null)
            {
                _unselectedDotMaterial = Material.GetFromResource("vertex_color_blend_no_depth_mat").CreateCopy();
            }
            return _unselectedDotMaterial;
        }

        private static float TerrainZ(Mission mission, float x, float y, float fallback)
        {
            try
            {
                if (mission != null && mission.Scene != null)
                {
                    float z = mission.Scene.GetTerrainHeight(new Vec2(x, y));
                    if (!float.IsNaN(z) && !float.IsInfinity(z)) return z + RtsMarkerMath.MarkerHeightOffset;
                }
            }
            catch
            {
            }
            return fallback;
        }
    }
}
