# yiguPlusPatch v0.2.18 RTS 自由视角（兼容衣谷三国）：离线契约测试与部署

- 日期：2026-12-26
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.17（骑术"+N，现为330"提示修复，提交 `2931f4d`）。用户需求：参考网络上的骑砍2 RTS 自由视角模组，加一个兼容衣谷三国的 RTS 自由视角功能。

## 1. 参考与兼容性调研

- 参考模组：社区 **"RTS Camera"**（作者 lzh-mb-mod / Lizhenhuan，GitHub `lzh-mb-mod/RTSCamera`，中文名"RTS自由视角"）。其核心交互（取自仓库 `README.zh-CN.md`）：**F10** 切换自由视角（再按切回），自由视角中玩家角色由 AI 控制；`W/A/S/D + 空格 + Z` 移动相机，`Shift` 加速，移动鼠标旋转相机，滚轮缩放。本实现只做**自由视角相机**这一核心（不做其指挥系统/兵牌/阵亡接管/时间控制/UI 菜单等扩展功能）。
- 衣谷兼容性核对：
  - 衣谷无任何 `InputKey.F10` 绑定（全量反编译检索为空）；
  - 衣谷唯一的战场相机代码是调试用 `HarnessFixedBattleCamera`，它通过**原版 `MissionScreen.CustomCamera` 属性**接管相机（`Camera.CreateCamera()` → `FillParametersFrom(screen.CombatCamera)` → `LookAt(pos, target, Vec3.Up)` → `screen.CustomCamera = cam`，结束时 `screen.CustomCamera = null` + `ReleaseCamera()`）——证明该原版钩子在衣谷环境中可用；
  - 本功能**不安装任何 Harmony 补丁**（纯 `MissionBehavior` + 原版公共 API），完全不触碰衣谷 `HarmonyTargetGuard` 的保护面，也不会被其摘除；
  - `MissionScreen.CustomCamera` 非空时原版相机输入自动停用（`MissionScreen.HandleUserInput` 的 gate），我们设置前先检查 `CustomCamera == null`，若已被别的模组占用则拒绝接管（`RTS_CAMERA_REJECTED reason=custom-camera-busy`），退出时只在 `ReferenceEquals(screen.CustomCamera, ours)` 时清空。
- 玩家角色 AI 代管：原版阵亡观战逻辑 `CustomBattleAgentLogic.BecomeGhost` 用 `Mission.MainAgent.Controller = AgentControllerType.AI` 切换控制权；`Agent.Controller` 有公开 setter，切回 `AgentControllerType.Player` 时 setter 会自动重新设置 `Mission.MainAgent` 并广播事件。本功能进入时切 AI、退出时若角色仍存活且仍为 AI 则切回 Player；任务结束只归还相机、不动角色（避免收尾阶段动 Agent 的连锁风险）。

## 2. 实现要点

- `FreeBattleSize/src/RtsCamera.cs`（新增）：
  - `RtsCameraMath`（纯函数，供离线测试）：`ClampPitch`（0.25–1.40 rad）、`ClampDistance`（10–260，默认 38）、`NormalizeYaw`、`ForwardX/Y`、`RightX/Y`、`CameraPosX/Y/Z`（焦点 + yaw + pitch + distance 求相机位置：`pos = focus - forward*cos(pitch)*d + up*sin(pitch)*d`）、`PanSpeed`（12 + 0.22×距离，Shift ×3.5）、`YawFromLook`、`YawAfterMouse`、`PitchAfterMouse`、`DistanceAfterScroll`；
  - `RtsCameraBehavior : MissionBehavior`（`OnMissionBehaviorInitialize` 在 `Enabled` 时无条件添加，Fail-safe）：
    - `OnMissionTick`：读取配置开关；仅在 `mission.Mode == MissionMode.Battle && mission.IsDeploymentFinished` 时响应 F10（`TaleWorlds.InputSystem.Input.IsKeyPressed(InputKey.F10)`）；激活时处理输入并刷新相机；
    - 进入（`Enable`）：确认 `ScreenManager.TopScreen as MissionScreen` 与 `CustomCamera == null`；创建相机并 `FillParametersFrom`；初始焦点取主角位置（主角不存在/已阵亡时取当前相机位置投影），初始 yaw 取主角 `LookDirection`（否则相机前向）；`ApplyCamera` 后设置 `screen.CustomCamera`；把玩家 `Controller` 切为 AI；记录 `RTS_CAMERA_ON focus_x=.. focus_y=.. yaw=.. pitch=.. distance=.. player_ai=..`；
    - 输入（`UpdateInput`）：`MBCommon.IsPaused`、订单菜单打开、手柄激活时跳过移动输入；WASD 沿相机朝向平移（对角线归一化），Shift 加速；空格/Z 与滚轮调整距离；鼠标 X 转 yaw、鼠标 Y 调 pitch（`YawAfterMouse`/`PitchAfterMouse`）；Q/E 旋转；dt 夹取 [0, 0.1]；
    - 相机刷新（`ApplyCamera`）：焦点 z 每帧取 `Mission.Scene.GetTerrainHeight(Vec2)`（防穿地，异常时回退当前高度）；`cam.LookAt(pos, target, Vec3.Up)`（`MissionScreen.CheckForUpdateCamera` 每帧从 `CustomCamera.Entity` 同步到 `CombatCamera` 并 `SceneView.SetCamera`）；
    - 退出（`Disable(reason)`：再按 F10 / 关闭开关 / 屏幕丢失 / 异常）：先 `RestorePlayerController`（仅当角色仍 `IsActive()` 且仍是 AI），再 `ReleaseCamera`（清 `CustomCamera` 仅当仍是自己 + `ReleaseCamera()`），记 `RTS_CAMERA_OFF reason=..`；
    - 任务结束（`OnEndMission` / `OnRemoveBehavior`）：只归还相机，不碰角色；
    - 全程 try/catch，异常记 `RTS_CAMERA_*ERROR` 并安全退出激活状态。
- `FreeBattleSizeSubModule.cs`：`RuntimeState.RtsCameraEnabled`（默认 true）、`rts_camera_enabled` 解析/缺省/默认配置、`TryApplyUiRtsCameraEnabled`（`RTS_CAMERA_UI_SET*`，`next_use=true`）、`OnMissionBehaviorInitialize` 添加 `RtsCameraBehavior`、日志字段。
- `FbsMcmSettings.cs`：MCM `RTS 自由视角 → RTS 自由视角（战斗按 F10 切换）`（GroupOrder 7）+ `ReconcileRtsCameraFromRuntime`。
- `build.ps1`：新增引用 `TaleWorlds.InputSystem.dll`、`TaleWorlds.MountAndBlade.ViewModelCollection.dll`（`MissionScreen` 的 `IMissionScreen` 基接口链）；新增源文件 `src\RtsCamera.cs`。
- `module/SubModule.xml` / `config.txt`：v0.2.18、`rts_camera_enabled=true` 与注释。

## 3. 改动清单（相对 v0.2.17 / 提交 `2931f4d`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RtsCamera.cs` | 新增：`RtsCameraMath` 纯函数、`RtsCameraBehavior` 任务行为（相机 + 输入 + AI 代管 + 清理）。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | `RtsCameraEnabled` 配置/持久化/日志、任务行为注册、版本 0.2.18。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | MCM `RTS 自由视角` 组与开关、对账、MCM 日志字段。 |
| `FreeBattleSize/build.ps1` | 新增 2 个引用与新源文件。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.18、`rts_camera_enabled=true`。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本断言更新；新增 62 项 RTS 契约断言。 |
| `FreeBattleSize/README.md` | 0.2.18 版本条目、MCM 用法、config 说明、日志清单、已知边界、测试结果。 |
| `docs/superpowers/evidence/free-battle-size/20-rts-camera-v0.2.18-offline-tests-and-deployment.md` | 本文件。 |

## 4. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.18-rts-camera -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=790 failed=0`（exit 0）。原始日志：`docs/superpowers/evidence/free-battle-size/raw/v0.2.18-offline-tests.log`（SHA-256 `F6A2BF5C952BC0A0C25200E004D53A203B3B7B1C1672BB59D6E6E6B0AEB1776D`）。
- 相对 v0.2.17 的 728 项新增 62 项：`rts_camera_enabled` 默认/读取/格式错误/缺省回退/首建默认、MCM 属性/分组（RTS 自由视角 order 7）/标签/提示/写回/失败回滚/模块根拒绝、`ReconcileRtsCameraFromRuntime`、`RtsCameraMath` 纯函数数值（俯角/距离夹取、NaN 回退、yaw 归一化 ±4.0、朝向/右向基向量、相机位置 4 组、平移速度与 Shift、鼠标 yaw/pitch、滚轮缩放与上下限、`YawFromLook`）、`RtsCameraBehavior` 类型存在/派生 `MissionBehavior`/覆写 `OnMissionTick` 与 `OnEndMission`；原有 728 项回归全过。
- **未验证**：离线无真实任务/相机/输入，未验证实机 F10 切换、相机手感与方向、AI 代管角色、与衣谷战场/其它模组的相机共存。

## 5. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.18-rts-camera`。
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.18） | 1072 | `4D4EDBF474B2E81FF2C44FA54005B83CCBD5E07956BF69EC62366741DAFB3BC6` |
| `config.txt`（默认 + 新键块） | 2731 | `87D07B0DC6E75E66610D7F14875FABD4674C620C963822097373FA38BE14CB8C` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 104960 | `86A793B796620033EE056DC5AA4008B0A24624FCA2D333D600A72BA7FE9A25D1` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，未部署） | 105255 | `4BFCC3E7A56D99F63126C061A07B115127EAA3D0E55BF80363E14C28D8081663` |
| `build-manifest.json` | 726 | `D84EC52FFA431D3BA6BF4D432118FDA6E0AE23E044F70200B612E150B167F66F` |

- **Native DLL 未替换**（原生源码未改，保留 `9BF2...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0218.ps1`（断言 v0.2.17 已安装哈希 → 全目录备份 → config 仅改头注释并追加 `rts_camera_enabled` 块（逐行核对）→ 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变；进程检查含 `TaleWorlds.MountAndBlade.Launcher`）；输出存 `D:\dsh-work\FreeBattleSize-research\deploy-v0218.log`。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.18-rts-camera-20261226\yiguPlusPatch`（`BACKUP_OK files=12 bytes=4340167`，逐文件一致）。
- 已安装文件实测哈希（与 `install-manifest.json` 一致）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.18） | 1072 | `4D4EDBF474B2E81FF2C44FA54005B83CCBD5E07956BF69EC62366741DAFB3BC6` |
| `config.txt`（用户值全保留，新增 RTS 键） | 2692 | `73C2822339790E158BBF874119C02733A86E32B76F5664135D05B3E15B43EFD2` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 104960 | `86A793B796620033EE056DC5AA4008B0A24624FCA2D333D600A72BA7FE9A25D1` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 726 | `D84EC52FFA431D3BA6BF4D432118FDA6E0AE23E044F70200B612E150B167F66F` |
| `README.md` | 71532 | `CEF21BD418CCC3A095FE72A1A80F214E94B723C732ABF3E1874D78384CE1395A` |
| `install-manifest.json` | 1118 | `A83B66AAE29DB45C15A1A3D5A3B6566E455EDB095472870072366AE9AB2BE075` |

- 部署前后 5 个 `logs\*.log` 文件路径/字节/SHA-256 全部一致，用户日志未被触碰。

## 6. 复测建议与回滚

- **复测**：进野战/攻城战，等部署结束开打后按 **F10**：应切到俯视自由镜头，角色交给 AI；WASD 平移、鼠标转动视角、滚轮/空格/Z 调高度、Q/E 旋转、Shift 加速；再按 F10 回到原版视角与操控。`runtime.log` 应有 `RTS_CAMERA_ON focus_x=.. ... player_ai=true` 与 `RTS_CAMERA_OFF reason=toggle`。
- **判据**：无 `RTS_CAMERA_ON` → 看 `RTS_CAMERA_REJECTED reason=..`（`mission-screen-missing` / `custom-camera-busy` / `camera-create-failed`）；有 `RTS_CAMERA_ERROR` 请回报该行；鼠标转向或滚轮方向感觉相反也可回报（翻转对应常量即可）。
- 回滚：MCM 关闭 `RTS 自由视角` 或 `rts_camera_enabled=false`（重启生效）；整版本回滚恢复 `backups\FreeBattleSize-before-v0.2.18-rts-camera-20261226\yiguPlusPatch`。
