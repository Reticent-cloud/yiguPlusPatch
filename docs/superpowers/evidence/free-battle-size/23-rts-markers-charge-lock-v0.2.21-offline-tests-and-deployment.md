# yiguPlusPatch v0.2.21 RTS 移动目标方框、锁定目标冲锋与地图边缘修复：离线契约测试与部署

- 日期：2026-12-26
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.20（提交 `8d35376`，已部署；用户实机日志 `SUBMODULE_LOAD version=yigupluspatch/0.2.20-rts-vanilla-orders`、`RTS_ORDER_UI_PATCH_OK`、`RTS_HUD_UI_READY`、`RTS_HUD_MIXIN_ATTACHED`、`RTS_CAMERA_ON ... mouse_layer=true`、`RTS_SELECT formation=4` 确认常驻兵牌、原版指挥界面在 AI 代管主角时可打开并选编队）。
- 用户 v0.2.20 反馈与新需求：
  1. 地图边缘的士兵不渲染、地图边缘变虚空；
  2. 参考 RTSCamera 截图，希望有方框显示士兵移动目标点位置；
  3. 让编队（兵牌）只冲向指定敌方编队（例如只冲敌方骑兵或后排射手），而不是按最近目标乱冲——原版 `Charge + TargetFormation` 仍会改冲最近目标。

## 1. 根因与实现要点

### 1.1 地图边缘虚空 / 边缘士兵不渲染

- v0.2.20 的 RTS 相机允许焦点与相机位置任意平移出 `Mission.IsPositionInsideBoundaries` 的可行走区域；部分战场边界外没有地形网格，相机飞出去后地面消失成虚空，边界士兵也不可见。
- 另外原版 `MissionScreen.CheckForUpdateCamera` 在 `CustomCamera != null` 分支只做 `SceneView.SetCamera(CombatCamera)` 与 `SoundManager.SetListenerFrame`，**不会调用 `Mission.SetCameraFrame`**，引擎侧 `Mission` 相机帧停留在进入 RTS 前（或不再跟随自定义相机）；社区 RTSCamera 在自由相机视图里每帧调用 `Mission.SetCameraFrame(ref frame, Zoom)`。
- v0.2.21 修复（`RtsCameraBehavior.ApplyCamera` / `ClampToBoundaries`）：
  - `ClampToBoundaries(Mission, ref x, ref y)`：若坐标不在 `Mission.IsPositionInsideBoundaries` 内，用 `Mission.GetClosestBoundaryPosition` 拉回最近边界点；异常 5 秒节流记录 `RTS_BOUNDARY_ERROR` 并保持原值（fail-open）。
  - 每帧对轨道焦点 `_focusX/_focusY` 与计算出的相机位置 `cx/cy` 都执行边界夹取；`_focusZ` 取地形高度；若相机高度低于相机下方地形高度 + 1m 则抬高，避免穿地。
  - `cam.LookAt(...)` 后通过 `cam.Frame` 取得矩阵并调用 `mission.SetCameraFrame(ref frame, 1f)`（异常 5 秒节流记录 `RTS_CAMERA_FRAME_ERROR`，不影响视角）。
  - 未新增任何 Harmony 补丁。

### 1.2 移动目标点方框、路线与旗帜

- 新增 `FreeBattleSize/src/RtsOrderMarkers.cs`：
  - `RtsMarkerMath`（纯数学，离线可测）：`FootprintX/FootprintY` 按 Bannerlord `OrderPosition`=前排中心、`Direction` 朝前、`RightVec=(dirY,-dirX)` 换算编队局部坐标；常量 `BoxFrontOffset=0.5`、`BoxSideOffset=0.1`、`MarkerHeightOffset=1.0`、`DotSpacing=1.5`、`PathSpacing=2.5`、`ArrivedDistance=2.5`、`MaxDotsPerFormation=180`、`MaxPathDotsPerFormation=80`；`EdgeDotCount`/`PerimeterDotCount`/`PathDotCount` 决定描边与路径点数并限制单编队点数。
  - `RtsDestinationMarkers.Update(Mission, OrderController)` 每帧在 RTS 视角激活时运行（`RtsCameraBehavior.OnMissionTick` 中调用）：
    - 遍历 `mission.PlayerTeam.FormationsIncludingEmpty` 中人数 > 0、`OrderPositionIsValid`、`GetMovementState()==Hold`（即移动/前进/后退/跟随等，排除 Stop/Charge/Retreat）且目标与 `CachedAveragePosition` 距离 > 2.5m 的自编队；
    - 以 `Formation.OrderPosition/Direction/Width/Depth` 生成矩形描边点：使用原版 `barrier_sphere` MetaMesh + 复制材质 `vertex_color_blend_no_depth_mat` + `SetFactor1` 绿色/淡白（通过 `orderController.IsFormationListening(formation)` 判定选中：选中亮绿 alpha=1.0，未选中淡白 alpha=0.35），每点按 `Mission.Scene.GetTerrainHeight` 贴合地形并抬高 1m；
    - 选中编队额外绘制从 `CachedAveragePosition` 到方框中心的路径点（2.5m 间隔，最多 80 点）与目标点中心 `order_flag_a` 原版命令旗帜（按 RTSCamera 同款 `frame.Scale(30,30,30)` 与 `Mat3.CreateMat3WithForward(direction)` 放置）；
    - 到达 2.5m 内、改为停止/冲锋或编队消失后对应实体隐藏；实体池复用，首次创建记录 `RTS_MARKER_READY meshes=barrier_sphere,order_flag_a material=vertex_color_blend_no_depth_mat`；异常 5 秒节流记录 `RTS_MARKER_ERROR`；`RtsDestinationMarkers.Reset` 在禁用 RTS / 退出任务时隐藏并清理引用。
    - 只使用场景实体与公开 `Mission/Formation/OrderController` API，无 Harmony 补丁。
- HUD 状态栏（`FbsRtsHudMixin.UpdateFrom`）在“时间 / 已选”后追加“锁定目标: <编队名(人数)>”，无锁定时显示“无”；底部提示第 3 行更新为“右键地面移动(方框=目标点) 右键敌军锁定冲锋 ...”。

### 1.3 锁定目标冲锋（`ChargeToTarget`）

- 根因：v0.2.20 的 `IssueChargeWithTarget` 调用 `OrderController.SetOrderWithFormation(OrderType.Charge, enemyFormation)`，原版该方法只设置 `MovementOrder.MovementOrderCharge`（泛冲锋）+ `Formation.TargetFormation`；引擎仍按最近敌人重新选目标，所以骑兵会改冲步兵。原版指挥界面右键/聚焦敌方编队执行 `order_movement_charge` 走同一个 `SetOrderWithFormation(Charge, target)`。
- v0.2.21：
  - `RtsCameraBehavior.UpgradeChargeToTarget(formation, target)`：`formation.SetMovementOrder(MovementOrder.MovementOrderChargeToTarget(target))` + `formation.SetTargetFormation(target)`（`SetMovementOrder` 末尾会清空目标，因此必须随后重设，使每个 agent 的 `TargetFormationIndex` 指向目标；`MovementOrderChargeToTarget` 的 `TargetFormation` 同时保证适用性检查针对该编队）。
  - `IssueChargeWithTarget`（右键/中键敌军士兵或编队）：先保留原版 `SetOrderWithFormation(Charge, target)` 的语音/反馈等副作用，再对每个选中编队升级为 `ChargeToTarget` 并记录到 `_chargeTargets` 字典；日志 `RTS_ORDER type=charge_target target=.. locked=ChargeToTarget selected=..`。
  - `SyncTargetedCharges(Mission)` 每个任务帧（RTS 激活时，即使原版指挥界面打开）运行：
    - 扫描玩家队伍全部编队，发现 `movementOrder.OrderEnum == Charge` 且 `Formation.TargetFormation != null`（原版指挥界面/其它路径产生的泛冲锋+目标）立即升级为 `ChargeToTarget` 并记录 `RTS_CHARGE_LOCK formation=.. target=.. source=order-ui`；
    - 对 `_chargeTargets` 中每个锁定：目标仍为敌人且存活时维持 `ChargeToTarget + TargetFormation`（若被重置为泛冲锋则修复）；目标人数归零/消失后若仍在冲锋状态则改为 `MovementOrderStop` 并清空目标，记录 `RTS_CHARGE_DONE formation=.. target=..`；用户改下移动/停止/普通冲锋（`TargetFormation == null` 的泛冲锋或非冲锋指令）则解除锁定并尊重新指令；
    - 通过反射读取私有 `Formation._movementOrder` 的 `OrderEnum` 以区分 `Charge` 与 `ChargeToTarget`；异常记录 `RTS_CHARGE_LOCK_ERROR` / `RTS_CHARGE_SYNC_ERROR` / `RTS_CHARGE_DONE_ERROR`，fail-open。
  - 原版指挥界面 `ChargeVisualOrder`（反编译确认）对聚焦敌军执行 `orderController.SetOrderWithFormation((OrderType)4, executionParameters.Formation)`，因此同样被 `SyncTargetedCharges` 升级为锁定冲锋；普通“冲锋”（无聚焦敌编队）仍为泛冲锋。

## 2. 改动清单（相对 v0.2.20 / 提交 `8d35376`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RtsOrderMarkers.cs` | 新增：`RtsMarkerMath`、`RtsDestinationMarkers`（目标框、路径点、旗帜、实体池、材质与地形贴合）。 |
| `FreeBattleSize/src/RtsCamera.cs` | `ApplyCamera` 边界夹取/相机不低于地形/`SetCameraFrame`；`ClampToBoundaries`；`_chargeTargets`、`GetMovementOrderEnum`、`UpgradeChargeToTarget`、`ClearChargeTargetsForSelected`、`SyncTargetedCharges`；`IssueChargeWithTarget` 升级为锁定冲锋；移动/其它指令清除锁定；每帧更新目标框；退出/任务结束重置；帮助文本更新。 |
| `FreeBattleSize/src/RtsHud.cs` | 状态栏追加“锁定目标”；底部提示第 3 行更新。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | RTS MCM 提示增加边界限制、目标方框、锁定冲锋说明。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本 `yigupluspatch/0.2.21-rts-target-markers-and-charge-lock`；默认配置头 0.2.21 与新的 9 行 RTS 注释块。 |
| `FreeBattleSize/build.ps1` | 编译 `src\RtsOrderMarkers.cs`。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.21；新 RTS 注释块（9 行）。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本/配置头/注释断言更新；新增 37 项 v0.2.21 断言。 |
| `FreeBattleSize/README.md` | 状态、用法、配置、日志、已知边界、测试结果更新。 |
| `docs/superpowers/evidence/free-battle-size/23-rts-markers-charge-lock-v0.2.21-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/free-battle-size/raw/v0.2.21-offline-tests.log` | 原始测试日志（56716 字节，SHA-256 `16466844888170280503B28D399A9F9CEE058C1A262285E03A178824C4176598`）。 |

## 3. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.21-rts-markers-charge-lock -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=920 failed=0`（exit 0）。原始日志：56716 字节，SHA-256 `16466844888170280503B28D399A9F9CEE058C1A262285E03A178824C4176598`。测试脚本 BOM 验证 `EF BB BF`。
- 相对 v0.2.20 的 883 项新增 37 项：
  - `RtsMarkerMath` 类型与 8 个常量（0.5/0.1/1.0/1.5/2.5/2.5/180/80）；
  - `FootprintX/Y` 四组坐标（朝 +x / 朝 +y 的左右/前后偏移）；`EdgeDotCount` 三组（0→1、3/1.5→2、10/1.5→7）；`PerimeterDotCount(10,5,1.5)=22`；`PathDotCount` 四组（10/2.5=4、2.5/2.5=0、1/2.5=0、5.1/2.5=2）；
  - `RtsDestinationMarkers` 类型、`Update(Mission, OrderController)` 签名与空参数惰性、`Reset(Mission)` 空参数惰性；
  - `RtsCameraBehavior.SyncTargetedCharges/IssueChargeWithTarget/UpgradeChargeToTarget/ClearChargeTargetsForSelected/GetMovementOrderEnum/ClampToBoundaries` 存在性、`_chargeTargets` 为 `Formation→Formation` 字典、`IsRtsViewActive` 属性；
  - `ClampToBoundaries(Mission, ref float, ref float)` 签名与空任务 fail-open；
  - 原版 `MovementOrder.MovementOrderChargeToTarget`、`Formation.SetMovementOrder/SetTargetFormation/GetMovementState`、`Mission.SetCameraFrame/IsPositionInsideBoundaries/GetClosestBoundaryPosition` API 存在性；
  - 版本字符串 `yigupluspatch/0.2.21-rts-target-markers-and-charge-lock`、shipped config 与 `DefaultConfigText` 的 0.2.21 头注释/新 RTS 注释（`ChargeToTarget`、`green destination box`、`kept inside mission boundaries` 等）。
  - 原有 883 项回归全过。
- **未验证**：离线测试无法启动游戏，未实机验证目标框/旗帜的观感与性能、`ChargeToTarget` 在真实引擎里是否完全阻止个体改打最近敌人、目标歼灭后自动停止的时序、边界夹取与 `Mission.SetCameraFrame` 对全部地图与镜头手感的实际效果；见 README 已知边界。

## 4. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.21-rts-markers-charge-lock`
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.21） | 1072 | `6757A9E2722A8276251CF854E179FB4F223E706A41B0E8741C2397296A3F3E0D` |
| `config.txt`（默认值 + v0.2.21 RTS 注释块） | 3361 | `C326217636E56B114AEB653B5345D4906D6618777DFF8D895BE94B7DEC738485` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 152576 | `F48CDC88DB302F8C627F911BBEECF312580C723172B62599CE9CD0140B0B13AF` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，**未部署**） | 105255 | `A7BC82AC293CA744BE0ECDAF11EA5F0F1CC716DB57B921034D3824398EDAD781` |
| `build-manifest.json` | 726 | `33B2B375642410D6950FC2EF4B4BB3BA5193CE7E8D005E1C5CBD5A7ACFE25BD9` |

- **Native DLL 未替换**（原生源码未改，保留 `9BF2C4AD...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0221.ps1`：断言安装前 v0.2.20 代码/用户当前配置/README/install-manifest 哈希 → 全目录备份 → 配置头 0.2.20→0.2.21 + 旧 8 行 RTS 注释块→新 9 行块（逐行过滤校验其它所有键/用户值不变，并硬断言 `target_battle_size=3200` 保留）→ 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变；进程检查含 `TaleWorlds.MountAndBlade.Launcher`。日志 `D:\dsh-work\FreeBattleSize-research\deploy-v0221.log`。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.21-rts-markers-charge-lock-20261226\yiguPlusPatch`（`BACKUP_OK files=12 bytes=4536398`，逐文件一致；备份 config 为部署前用户配置 `F2A0C178...`）。
- 已安装文件实测哈希：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.21） | 1072 | `6757A9E2722A8276251CF854E179FB4F223E706A41B0E8741C2397296A3F3E0D` |
| `config.txt`（用户值全保留：target 3200/siege 2000/riding 330/slots 4800 + 新注释块） | 3316 | `ACC6594315D3EC8B2D292C63D3ADD3AF4AD23023FC177B15965364B7EB339C79` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 152576 | `F48CDC88DB302F8C627F911BBEECF312580C723172B62599CE9CD0140B0B13AF` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 726 | `33B2B375642410D6950FC2EF4B4BB3BA5193CE7E8D005E1C5CBD5A7ACFE25BD9` |
| `README.md` | 98113 | `90423FFE7C8451755F51B77121BDABE5A649A7FA08B76B6E005F3127899ACF65` |
| `install-manifest.json` | 1118 | `AD02CD1C737EDAF7A005DB95D65CFD63E8C169D60A42C19E594972786CC1F0E2` |

- 配置关键值核对：`enabled=true`、`target_battle_size=3200`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留；仅头注释与 RTS 注释块按预期更新。
- 部署前后 5 个 `logs\*.log` 文件路径/字节/SHA-256 全部一致（含用户 v0.2.20 实机试玩日志 `runtime.log` 4170518 字节 / `996F43E31DD76F8D5CC66BE2591947E71EB4210ABBF586FE987D9504AC44D4DA`），用户日志未被触碰。

## 5. 复测建议与判据

- 进入部署结束的野战按 **F10**：
  - 镜头：WASD 移动到地图边缘，焦点与相机应停在边界内，不再出现虚空/边缘士兵消失；若仍有异常回报 `RTS_BOUNDARY_ERROR` / `RTS_CAMERA_FRAME_ERROR` 与焦点坐标。
  - 目标框：选中/不选编队右键地面下达移动指令，目标点应出现绿色（选中）或淡白（未选中）矩形点框、选中编队有绿色路径点与目标点旗帜；到达目标/改下停止或冲锋后框消失；日志有 `RTS_MARKER_READY`（首次）与无 `RTS_MARKER_ERROR`。
  - 锁定冲锋：选中骑兵，右键（或中键）敌方骑兵/射手动向编队；HUD 状态栏“锁定目标”显示该编队，日志 `RTS_ORDER type=charge_target ... locked=ChargeToTarget`；骑兵应只追该目标，目标被歼灭后记录 `RTS_CHARGE_DONE` 并原地停止，不再改冲步兵。用原版指挥界面（Backspace/F1-F9）对聚焦敌方编队下达冲锋也会出现 `RTS_CHARGE_LOCK ... source=order-ui`；若仍乱冲请回报对应 `RTS_ORDER` / `RTS_CHARGE_LOCK` / `RTS_CHARGE_DONE` / `RTS_CHARGE_*ERROR` 行与目标编队序号。
  - 方框/旗帜位置与大小不合适、遮挡或太亮/太暗请截图反馈；可调整 `RtsMarkerMath` 常量与 `RtsDestinationMarkers` 缩放/材质后重发。
- 回滚：MCM 关闭 `RTS 自由视角与指挥` 或 `rts_camera_enabled=false` 并重启（关闭 F10、目标框、锁定冲锋、HUD、原版指挥界面作用域补丁、接管与时间键）；整版本回滚恢复 `backups\FreeBattleSize-before-v0.2.21-rts-markers-charge-lock-20261226\yiguPlusPatch`（保留用户 config 3200），或从提交 `8d35376` 重新构建 v0.2.20。
