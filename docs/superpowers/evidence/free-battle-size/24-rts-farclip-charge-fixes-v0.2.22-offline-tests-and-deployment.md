# yiguPlusPatch v0.2.22 RTS 地图局部虚空、目标框到达隐藏与右键锁定冲锋修复：离线契约测试与部署

- 日期：2026-12-27
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.21（提交 `f885319`，已部署并被用户实机试玩；日志见 `Modules\yiguPlusPatch\logs\runtime.log` 中 `SUBMODULE_LOAD version=yigupluspatch/0.2.21-rts-target-markers-and-charge-lock`、`RTS_MARKER_READY`、`RTS_CHARGE_LOCK formation=3 target=1 source=order-ui` 等行）。
- 用户 v0.2.21 实机反馈 + 截图：
  1. 仍有部分地图不加载：截图显示 RTS 视角下大部分屏幕为深蓝虚空/水面，仅右侧一块地形可见，己方 5 个编队的 HUD 标记悬在空白区域，士兵模型不可见；HUD 状态行显示锁定目标为空。
  2. 选中编队后右键敌军士兵有时候开始冲锋、有时候没有。
  3. 目标点方框到达目标地址后不消失，希望只在部队开始移动时显示、到达后隐藏。
- 日志/场景证据：本次战斗场景为 `battle_terrain_biome_094`（`Modules\SandBoxCore\SceneObj\battle_terrain_biome_094`，10x10 个 200m 地形节点，场景含水面 `water_level=11.8` 与 7 条 `spawn_path`；玩家编队沿不同 spawn_path 分布，与主角色相距数百米）；`rgl_log_28532.txt` 无战斗期地形 shader 缺失（缺失 shader 行仅出现在进出大地图时，同此前正常战斗），故障只在 RTS 自由相机下出现。

## 1. 根因与实现要点

### 1.1 地图局部虚空/士兵不加载：自定义相机远裁剪面

- 原版 `MissionScreen.CheckForUpdateCamera` 在 `CustomCamera != null` 时：
  - 仅在 `_zoomAmount > 0f` 分支里调用 `CustomCamera.SetFovVertical(..., 0.065f, 12500f)`；
  - 随后每帧 `CombatCamera.FillParametersFrom(CustomCamera)` 并 `CombatCamera.Frame = CustomCamera.Entity.GetGlobalFrame()`，再 `SceneView.SetCamera(CombatCamera)`。
- 我们的 RTS 相机在 `Enable` 时 `cam.FillParametersFrom(screen.CombatCamera)` 后从未主动设置自定义相机的 FOV/近远裁剪面；进入 RTS 后 `_zoomAmount` 通常为 0，MissionScreen 不会刷新投影，自定义相机沿用过小的默认远裁剪面。镜头拉远/平移后，远处地形节点（200m 网格）与士兵被整块远裁剪面剔除，只剩靠近相机的一两块地形，其余区域露出水面/背景，看起来就是“地图不加载 / 边缘虚空、士兵不渲染”。
- v0.2.22 修复（`RtsCameraBehavior.ApplyCamera`）：
  - 每帧渲染前在自定义相机上显式调用 `cam.SetFovVertical(65° * PI/180, 屏幕宽高比, 0.1f, 12500f)`，与社区 RTSCamera 的 `UpdateViewAngle` 一致；
  - FOV/近远裁剪面常量集中在 `RtsCameraMath`：`FieldOfViewDegrees=65f`、`NearClipPlane=0.1f`、`FarClipPlane=12500f`、`DefaultAspect=1.7777778f`；
  - 异常记录 `RTS_CAMERA_FOV_ERROR`（5 秒节流，fail-open，不影响镜头）；
  - 保留 v0.2.21 的焦点/相机边界夹取、相机不低于地形、`Mission.SetCameraFrame` 每帧同步。
  - 未新增 Harmony 补丁。

### 1.2 目标点方框只在移动时显示、到达后隐藏

- v0.2.21 用 `Formation.CachedAveragePosition` 与 `Formation.OrderPosition` 比较到达；但 Bannerlord 的 `OrderPosition` 是编队**前排中心参考点**，`CachedAveragePosition` 是全员平均位置，深编队即使已到达，两者仍相差半个编队纵深（常 > 2.5m），所以方框永远不隐藏。
- v0.2.22 修复（`RtsDestinationMarkers.Update`）：
  - 到达判定改用 `Formation.CurrentPosition`（`CachedAveragePosition + CurrentDirection.TransformToParentUnitF(-OrderLocalAveragePosition)`，即编队参考点在世界中的当前位置，已扣除上述偏移）与 `Formation.OrderPosition` 比较；
  - `RtsMarkerMath.ArrivedDistance` 从 2.5f 改为 1.5f；距离 ≤ 1.5m 视为到达并隐藏该编队方框/路径/旗帜；
  - 保留 `GetMovementState() == Hold` 过滤（排除停止/冲锋/撤退）与 `OrderPositionIsValid` 检查，确保停止或非移动指令不显示方框；编队一旦离开目标 > 1.5m 且在移动指令下重新显示。
  - 路径起点仍用 `CachedAveragePosition`，方框/旗帜仍贴地形高度 + 1m。

### 1.3 右键敌军士兵有时不冲锋

- 原因分析：
  1. **原版指挥界面打开时**（例如用数字键/点击兵牌选编队后），`UpdateInput` 早退，右键只被原版界面当作“关闭菜单”，不会下冲锋令；用户看到“有时冲锋、有时没有”与界面开关状态高度相关。
  2. **相机拉远时**，`PickAgent` 的 0.8m 细射线容易从士兵模型边缘漏过；原 `PickFormationByScreen` 只投影敌方编队 `CurrentPosition` 单点并限定 0.12 归一化半径，宽/深编队或站得分散的士兵被点击时可能落在半径外，于是退化成地面移动或无效。
- v0.2.22 修复：
  - `TryOrderChargeFromOrderMenu`：当 `mission.IsOrderMenuOpen` 且未暂停、非手柄时，检测右键按下；若鼠标下有敌方编队，直接调用 `IssueChargeWithTarget` 下达锁定冲锋（`ChargeToTarget` + `SetTargetFormation`）并调用 `RtsOrderUi.Close` 关闭原版指挥界面；若鼠标下无敌人则保持原版右键关闭行为。`IssueChargeWithTarget` 仍写入 `RTS_ORDER type=charge_target ... locked=ChargeToTarget`。
  - `PickEnemyFormationForCursor`：先做原有 `PickAgent` 射线拾取（命中敌兵即取其编队），否则遍历敌方所有编队做屏幕投影采样：
    - 编队中心与编队当前占地四角（使用 `Formation.Width/Depth/Direction/CurrentPosition`）；
    - 编队每个存活人类敌兵的屏幕位置（`formation.GetUnitsWithoutDetachedOnes()`，取 `agent.Position + 1m` 投影）；
    - 所有这些采样与 `ConsiderAnchorForScreenPick` 统一按屏幕距离比较，命中半径仍为 `PickRadiusNormalized=0.12`。
    这样无论相机多远、点击的是编队中心还是某个具体敌兵，都能命中其所属编队。
  - `HandleMiddleClick` / `IssueContextOrder` 均改用 `PickEnemyFormationForCursor`；原 `PickFormationByScreen` 的友军选择逻辑保留、内部改用 `ConsiderFormationForScreenPick`→`ConsiderAnchorForScreenPick` 公共投影辅助。
  - HUD 底部提示第 3 行同步为“右键地面移动(移动时显示目标框) 右键敌军锁定冲锋 …”。

## 2. 改动清单（相对 v0.2.21 / 提交 `f885319`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RtsCamera.cs` | 新增 `RtsCameraMath` 投影常量；`ApplyCamera` 每帧显式 `cam.SetFovVertical(65°, aspect, 0.1, 12500)` 与 `RTS_CAMERA_FOV_ERROR`；`PickEnemyFormationForCursor`、`ConsiderFormationSamplesForScreenPick`、`ConsiderAnchorForScreenPick`、`TryOrderChargeFromOrderMenu`；指挥界面打开时右键敌军冲锋并关闭；中键/右键统一使用新拾取。 |
| `FreeBattleSize/src/RtsOrderMarkers.cs` | `ArrivedDistance` 2.5→1.5；到达判定改用 `Formation.CurrentPosition` vs `OrderPosition`，到达后隐藏方框/路径/旗帜。 |
| `FreeBattleSize/src/RtsHud.cs` | 底部提示第 3 行更新为“移动时显示目标框”。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | RTS MCM 提示更新：12500m 远裁剪面、目标框到达隐藏、右键敌军在指挥界面打开时也生效。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本 `yigupluspatch/0.2.22-rts-farclip-charge-fixes`；默认配置头 0.2.22 与新 RTS 注释块。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.22；v0.2.22 RTS 注释块（9 行）。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本/配置头/注释断言更新；新增 9 项 v0.2.22 断言（投影常量 4、新方法 5）；`ArrivedDistance` 期望更新为 1.5。 |
| `FreeBattleSize/README.md` | 状态、RTS 用法、配置、日志、已知边界、测试结果更新。 |
| `docs/superpowers/evidence/free-battle-size/24-rts-farclip-charge-fixes-v0.2.22-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/free-battle-size/raw/v0.2.22-offline-tests.log` | 原始测试日志（57170 字节，SHA-256 `FC144A69FFA389531510F2C8F7204131BC0641E9CA520F1D3C37A8159ABDC910`）。 |

## 3. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.22-rts-farclip-charge-fixes -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=929 failed=0`（exit 0）。原始日志：57170 字节，SHA-256 `FC144A69FFA389531510F2C8F7204131BC0641E9CA520F1D3C37A8159ABDC910`。测试脚本 BOM 验证 `EF BB BF`。
- 相对 v0.2.21 的 920 项新增 9 项：
  - `RtsCameraMath.FieldOfViewDegrees=65`、`NearClipPlane=0.1`、`FarClipPlane=12500`、`DefaultAspect=1.7777778`；
  - `RtsCameraBehavior.PickEnemyFormationForCursor`、`TryOrderChargeFromOrderMenu`、`ConsiderFormationSamplesForScreenPick`、`ConsiderAnchorForScreenPick`、`ApplyCamera` 方法存在性；
  - `RtsMarkerMath.ArrivedDistance` 断言更新为 1.5；shipped config 与 `DefaultConfigText` 的 0.2.22 头注释及新 RTS 注释（`12500m far clip`、`target box shows only while moving, hides on arrival`、`also works with the order interface open`、`only charges that formation until destroyed`）；原有 920 项回归全过。
- **未验证**：离线测试无法启动游戏，未实机验证：自定义相机 `SetFovVertical` 是否彻底消除所有地图（尤其 `battle_terrain_biome_094` 等带水面/河川地图）的远处地形节点裁切/虚空；原版指挥界面打开时右键敌军拦截与原版右键关闭菜单逻辑的实机交互；投影采样在超远相机、密集/重叠编队下的精度与每次点击开销；`Formation.CurrentPosition` 到达判定在移动/跟随/攻击指令下的隐藏时机。详见 README 已知边界。

## 4. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.22-rts-farclip-charge-fixes`
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.22） | 1072 | `AE23976951879C7D61A4E177C15FDA6302C8D80A1968D3C74EE846B78C16214C` |
| `config.txt`（默认值 + v0.2.22 RTS 注释块） | 3356 | `4A398B3260A91B1DC17197B2D654A01931045009A1488B377D9BC69064712A21` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 154624 | `EAECE3F692DD344503D42DABDBE394907CB3BD92BAEEB1A258111F4F170B03CA` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，**未部署**） | 105255 | `7F34815BE5AA5E02A398EA5520F619813B20C9E41D5AE706081B1B5118588DB5` |
| `build-manifest.json` | 726 | `7998E3BD0D7A4012D754BA6523019D9A57D89D537E0764736D87E2EA009ECFAF` |

- **Native DLL 未替换**（原生源码未改，保留 `9BF2C4AD...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0222.ps1`：断言安装前 v0.2.21 代码/用户配置（`ACC65943...`，含 target 3200）/README/install-manifest 哈希 → 全目录备份 → 配置头 0.2.21→0.2.22 + 旧 9 行 RTS 注释块→新 9 行块（逐行过滤校验其它所有键/用户值不变，并硬断言 `target_battle_size=3200` 保留）→ 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变；进程检查含 `TaleWorlds.MountAndBlade.Launcher`。日志 `D:\dsh-work\FreeBattleSize-research\deploy-v0222.log`。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.22-rts-farclip-charge-fixes-20261227\yiguPlusPatch`（`BACKUP_OK files=12 bytes=4657072`，逐文件一致）。
- 已安装文件实测哈希：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.22） | 1072 | `AE23976951879C7D61A4E177C15FDA6302C8D80A1968D3C74EE846B78C16214C` |
| `config.txt`（用户值全保留：target 3200/siege 2000/riding 330/slots 4800 + 新注释块） | 3311 | `B6B3FA7B3645BA26F894AF597E96F43ED7198D39849162CBA80C8C87A48CFD6A` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 154624 | `EAECE3F692DD344503D42DABDBE394907CB3BD92BAEEB1A258111F4F170B03CA` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 726 | `7998E3BD0D7A4012D754BA6523019D9A57D89D537E0764736D87E2EA009ECFAF` |
| `README.md` | 102247 | `5E6451A1D7E058AC48085E169F3DBB4500A22F397C29FC088DAAA0001FD065C5` |
| `install-manifest.json` | 1118 | `86DDEB4C3796E429F16FA0B39DC65E555E3EB0E7C00C6B8DB916E0B228EA8387` |

- 配置关键值核对：`enabled=true`、`target_battle_size=3200`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留；仅头注释与 RTS 注释块按预期更新。
- 部署前后 5 个 `logs\*.log` 文件路径/字节/SHA-256 全部一致（含用户 v0.2.21 实机试玩日志 `runtime.log` 4274870 字节 / `20E7123AEA7B62C014787E2FF413B8F5D9CF0AFFB77A0DF2D62077E462688C26`），用户日志未被触碰。

## 5. 复测建议与判据

- 进入部署结束的野战按 **F10**：
  - 地图：任意缩放/平移到 `battle_terrain_biome_094` 等河川/大地图边缘，远处地形节点与士兵应保持渲染，不再出现大片深蓝虚空；如仍出现，请回报是否仅在 RTS 视角出现、按 F10 退出是否恢复、所在场景名与 `RTS_CAMERA_FOV_ERROR` / `RTS_CAMERA_FRAME_ERROR` / `RTS_BOUNDARY_ERROR` 行；必要时可尝试清理 `C:\ProgramData\Mount and Blade II Bannerlord\Shaders\TerrainShaders`（原版地形 shader 缓存，属游戏自带缓存，非本模组文件）。
  - 目标框：右键地面移动后目标框/路径/旗帜出现；部队到达后应自动消失，不再残留（若残留请截图并回报编队编号与 `RTS_MARKER_READY`）。
  - 锁定冲锋：数字键/兵牌选编队后（无论原版指挥界面是否打开）右键敌方士兵/编队应进入冲锋，日志出现 `RTS_ORDER type=charge_target ... locked=ChargeToTarget`；HUD 状态栏显示锁定目标；目标被歼灭后日志 `RTS_CHARGE_DONE` 且部队停止。若右键无反应，请回报当时的 `RTS_SELECT` / `RTS_ORDER` 行（若无 `charge_target` 即未触发右键锁定）与是否打开了原版指挥界面；若仍出现 `RTS_CHARGE_*ERROR` 请回报整行。
- 回滚：MCM 关闭 `RTS 自由视角与指挥` 或 `rts_camera_enabled=false` 并重启；整版本回滚恢复 `backups\FreeBattleSize-before-v0.2.22-rts-farclip-charge-fixes-20261227\yiguPlusPatch`（保留用户 config 3200），或从提交 `f885319` 重新构建 v0.2.21。
