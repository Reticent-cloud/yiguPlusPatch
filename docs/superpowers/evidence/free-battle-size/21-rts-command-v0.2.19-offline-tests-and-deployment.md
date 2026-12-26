# yiguPlusPatch v0.2.19 RTS 指挥系统、阵亡接管士兵与时间控制：离线契约测试与部署

- 日期：2026-12-26
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.18（RTS 自由视角，提交 `8ab5d6e`，已部署）。用户反馈："指挥系统阵亡接管士兵、时间控制/暂停等扩展功能也要加上，单纯自由视角没用"。本版在 v0.2.18 自由视角上按社区 RTS Camera 的完整核心交互补齐这三块，仍为 **零 Harmony 补丁**，不触碰衣谷 `HarmonyTargetGuard` 保护面。

## 1. 参考与兼容性调研

- 参考模组：社区 **"RTS Camera"**（lzh-mb-mod / Lizhenhuan，MIT）。通过 jsDelivr 读取其仓库 `README.zh-CN.md`、`ControlTroopLogic.cs`、`SwitchFreeCameraLogic.cs`、`MissionSpeedLogic.cs` 与 `MissionLibrary` 的 `Utility.cs`：
  - 指挥：鼠标中键点击你的士兵选编队、点击敌人下达集中冲锋；自由视角下相机/命令面板配合；阵亡后可控制下属士兵并继续战斗和指挥；玩家阵亡后自动控制队友（优先同编队）避免部队交给 AI；`E` 控制选中单位。
  - 时间：`Pause` 键切换 `MissionState.Current.Paused`；慢速通过时间流速请求/补丁；快进通过 `Mission.SetFastForwardingFromUI`，并带快捷键冷却避免快进多 tick 重复触发。
  - 接管实现要点（`MissionLibrary.Utility.SetPlayerAsCommander`）：把 `PlayerOrderController.Owner` 与各编队 `PlayerOwner` 指向新主角色；为不改变 `Formation.IsAIControlled` 标记，用反射写 `Formation._playerOwner` 私有字段（原版 `Team.DelegateCommandToAI()` 在主角色阵亡时会把所有编队设回 AI 控制）。
- 原版反编译核对（`vanilla-decompiled` + ILSpy）：
  - `MissionScreen.ScreenPointToWorldRay` / `SceneView.WorldPointToScreenPoint` / `Scene.RayCastForClosestEntityOrTerrain` / `Mission.RayCastForClosestAgent`：用于鼠标拾取士兵、投影编队与地面落点。
  - `OrderController`：`SelectedFormations` / `SelectFormation` / `DeselectFormation` / `SelectAllFormations` / `ClearSelectedFormations` / `SetOrder` / `SetOrderWithPosition(Move)` / `SetOrderWithFormation(Charge, target)` / `SetOrderWithAgent(FollowMe)`，以及 `BeforeSetOrder` 会把 `IsAIControlled && PlayerOwner != null` 的选中编队恢复玩家控制。
  - `Team.DelegateCommandToAI()`、`Formation.PlayerOwner`、`Agent.Controller` setter（切 `Player` 时设置 `Mission.MainAgent`、触发 `OnMainAgentChanged` / `OnAgentControllerSetToPlayer`）、`Agent.OnAgentRemoved` 回调顺序（先通知 MissionBehavior，再把 `MainAgent` 置空并调用 `Team.DelegateCommandToAI`）。
  - `Mission.AddTimeSpeedRequest/RemoveTimeSpeedRequest`（`UpdateSceneTimeSpeed` 取请求的最小流速，默认 1.0）、`MissionState.Current.Paused`（`TickMission` 中把 dt 置 0 但 `OnTick` 仍执行，行为 tick 仍收到调用）、`Mission.SetFastForwardingFromUI`（`MissionState.TickMission` 额外跑约 10x 的 `TickMissionAux`）、`MBCommon.IsPaused`（仅引擎级暂停，如 Esc 菜单/失焦，本模组不设置）。
  - `GauntletOrderUIHandler`：原版命令菜单打开时 `OrderTroopPlacer` 才解除挂起，关闭时 `SuspendTroopPlacer=true`；若原版菜单打开，本模组不抢按键/鼠标，避免同时下达两套指令。
  - `ScreenManager.UpdateMouseVisibility`：任意活跃 `ScreenLayer.InputRestrictions.MouseVisibility=true` 即显示鼠标指针；`MissionScreen` 每帧只重写自己 `SceneLayer` 的可见性。因此新增无控件、不命中、不抢焦点的 `RtsMouseLayer : ScreenLayer` 来保持鼠标可见。
  - `AgentVisuals.SetContourColor(uint?, bool)` 与原版 `MissionAgentContourControllerView` 的颜色用法：选中编队蓝色描边、目标敌军红色描边；该原版 view `IsEnabled=false` 不会与我们的描边冲突。

## 2. 实现要点

- `FreeBattleSize/src/RtsCamera.cs`（大幅扩展，仍为单文件）：
  - **`RtsCommandMath`**（新增纯函数）：`SlowMotionFactor=0.25`、`PickRadiusNormalized=0.12`、`DragThresholdPixels=6`、`ClampRealDelta`（NaN/负→0，上限 0.1）、`FormationIndexFromDigit`（1..8→0..7，其余 -1）、`IsAllFormationsDigit`（0）、`ScreenDistanceSquared`（x 按宽高比缩放）、`IsWithinPickRadius`、`DistanceSquared2D`、`FormationLabel`（步兵/远程/骑兵/骑射/散兵/重步兵/轻骑兵/重骑兵/编队）。
  - **`RtsMouseLayer : ScreenLayer`**（新增，internal sealed，localOrder=1）：构造与 `OnActivate` 中 `InputRestrictions.SetMouseVisibility(true)`；无控件、默认 `HitTest=false`、`IsFocusLayer=false`，不阻断 SceneLayer 输入；仅在 RTS 激活期间由 `screen.AddLayer` 添加、退出/结束时 `RemoveLayer`。
  - **`RtsCameraBehavior`**（v0.2.19 扩展）：
    - **输入去重与现实帧间隔**：`OnMissionTick` 用 `TaleWorlds.Engine.Utilities.EngineFrameNo` 判定新帧，只用 `MBCommon.GetApplicationTime()` 的差值算现实 `realDt`（`ClampRealDelta`）。快进时一帧内多次 `OnTick` 只有第一次处理按键/命令；`MissionState.Paused` 暂停时应用时钟仍走，所以镜头/指挥仍可用。`MBCommon.IsPaused`（Esc 菜单/引擎暂停）或 `ScreenManager.TopScreen != _screen` 时完全跳过 RTS 输入；`mission.IsOrderMenuOpen || IsTransferMenuOpen` 时只处理时间键并取消右键待处理状态，不抢原版命令菜单。
    - **相机输入**：保留 v0.2.18 WASD 平移、Q/E 旋转、空格/Z 与滚轮高度、Shift 加速；由于鼠标指针可见，**鼠标旋转改为按住右键拖动**（`MousePositionPixel` 位移超过 `DragThresholdPixels` 才启动拖动，使用 `MouseMoveX/Y` 调 yaw/pitch）；右键按下未越过阈值即松开则触发一次场景指令。若在暂停/菜单/手柄切换时中断，清空 `_rmbDown`/`_rmbDragging` 避免菜单关闭后误发指令。
    - **指挥系统**：
      - 选中走原版 `PlayerOrderController`：左键/中键点击己方士兵（`RayCastForClosestAgent`）或屏幕投影命中己方编队（`WorldPointToScreenPoint`，0.12 屏幕高度半径 + 宽高比换算，且要求 `IsFormationSelectable`），键盘 **1-8** 按 `FormationIndex` 选择，**Shift/Ctrl** 加选切换，`0` 全选，`Delete` 取消；无修饰左键点空地取消选择。不修改原版命令菜单的选中模型。
      - 右键单击：先拾取敌兵（按其 `Formation`），否则找屏幕投影最近敌方编队，命中则 `SetOrderWithFormation(OrderType.Charge, enemyFormation)` 并记录目标；否则用 `ScreenPointToWorldRay` + `Scene.RayCastForClosestEntityOrTerrain`（`BodyFlags 67188481`，0.3m 厚度；失败时沿射线按地形高度步进兜底）生成 `WorldPosition(mission.Scene, UIntPtr.Zero, ground, false)`，调用 `SetOrderWithPosition(OrderType.Move, wp)`。
      - 中键：己方士兵/编队选编队；敌方士兵/编队集中冲锋。快捷键 **C** 冲锋、**H** 坚守、**F** 跟随我（`SetOrderWithAgent(FollowMe, Mission.MainAgent)`）、**V** 自由射击、**B** 停火；无选中时提示并拒绝。
      - 每次选择/命令调用 `MessageManager.DisplayMessage` 显示简短中文反馈并写日志 `RTS_SELECT` / `RTS_ORDER`（拒绝 `RTS_SELECT_REJECTED` / `RTS_ORDER_REJECTED`）；进入视角时用 `MessageManager.DisplayMultilineMessage` 显示三行操作提示。
      - 描边：`RefreshHighlights` 通过 `Formation.ApplyActionOnEachUnit` 给选中编队所有活跃人类单位 `AgentVisuals.SetContourColor(蓝色, true)`，给目标敌军 `红色`；每 2 秒刷新以覆盖援军/新兵，切换选择/目标立即刷新；记录 `_highlightedAgents` 并在退出/任务结束时逐个清除（仅清自己设置过的 agent）。
    - **阵亡接管**：
      - `OnAgentRemoved` 覆写：当前 `_commanderAgent`/`_rtsControlledAgent`/`Mission.MainAgent` 被移除时记录其编队与坐标，写 `RTS_COMMANDER_FALLEN agent=..`。
      - `CheckCommanderAndTakeover` 每新帧检查 `Mission.MainAgent`：活跃则更新最后编队/坐标；为空或不活跃且未结束时每 0.5 秒尝试一次 `ChooseTakeoverAgent`（玩家队伍 `ActiveAgents` 中活跃人类，跳过已为 Player 控制的非当前主角；评分：同最后编队/选中编队 -1,000,000，英雄 -400，溃逃 +500,000，平面距离平方；优先同编队、英雄、近旧位置），找到一个后 `AssignCommander(kind=auto, controlNow=false)`。
      - `AssignCommander`：旧主角色若非目标且仍为 Player 则切 AI；`Mission.MainAgent = 新士兵`（**保持其 `Controller=AI`**，让 AI 继续战斗但玩家获得指挥权；任务结束/F10 退出时由 `RestorePlayerController` 若其仍活跃且为 AI 则切回 `Player` 直接控制）；调用 `SyncCommanderOwnership`：`oc.Owner = commander`；对 `f.PlayerOwner != null || team.IsPlayerGeneral` 的编队反射写 `_playerOwner = commander`（失败退回属性 setter），并对其 `IsAIControlled` 的调用 `SetControlledByAI(false)`，撤销 `Team.DelegateCommandToAI` 的 AI 接管；`_rtsControlledAgent = 新士兵`；写 `RTS_TAKEOVER kind=auto ...` 并提示。
      - **G** 手动接管 `ManualTakeover`：依次选鼠标下友军（含当前主角色）、当前活跃主角色、选中编队/最近友军（`ChooseTakeoverAgent(..., allowCurrentMain=true)`）；保存旧编队、把旧主角色切 AI（若需）、同步所有权、将 `_rtsControlledAgent=目标` 后 `Disable("takeover")`——退出时为目标切 `Player` 并退出 RTS 视角，若仍未成为 `MainAgent` 再兜底设置；写 `RTS_TAKEOVER kind=manual ...` 并提示。
      - 当前主角色/目标为空等异常一律 try/catch 记录 `RTS_TAKEOVER_ERROR`，不崩溃；玩家角色阵亡且同队仍有存活友军时自动接管，直到队伍全灭才每 0.5 秒静默重试并只记一次 `RTS_TAKEOVER_FAILED reason=no-friendly-troop`。
    - **时间控制**：
      - **P** `TogglePause`：若本模组开着快进则先关快进；切换 `MissionState.Current.Paused`，记录 `_timePausedByRts`，写 `RTS_TIME mode=pause|resume` 并屏幕提示。
      - **[** `ToggleSlowMotion`：添加/移除 `Mission.AddTimeSpeedRequest(new Mission.TimeSpeedRequest(0.25f, 1381266177))`；开启前若本模组开着快进先关；写 `RTS_TIME mode=slow-on factor=0.25|slow-off`。
      - **]** `ToggleFastForward`：如果本模组暂停中先恢复暂停，移除本模组慢速请求，`Mission.SetFastForwardingFromUI(true)`；再按关闭；写 `RTS_TIME mode=fast-on|fast-off`。
      - **\\** `ResetTimeControl`：恢复正常（移除慢速、关闭本模组快进、取消本模组暂停）；写 `RTS_TIME mode=reset`。
      - `Disable` / `CleanupOnMissionEnd` 均调用 `ResetTimeControl(mission, false)` 并清理描边/鼠标层/相机，保证退出 RTS 或任务结束绝不留下暂停/慢速/快进；任务结束不触碰 Agent 控制权。
    - **零 Harmony**：未新增任何 `Harmony` 引用或补丁；`RtsCameraBehavior` 仅在 `OnMissionBehaviorInitialize` 中作为普通 `MissionBehavior` 添加（v0.2.18 已有）。
- `FreeBattleSize/src/FbsMcmSettings.cs`：RTS MCM 标签/分组/提示更新为 `RTS 自由视角与指挥 → RTS 自由视角与指挥系统（战斗按 F10 切换）`（GroupOrder 7，仍为 `rts_camera_enabled` 单开关），提示列出全部新按键与阵亡接管规则。
- `FreeBattleSize/src/FreeBattleSizeSubModule.cs`：运行版本 `yigupluspatch/0.2.19-rts-command`；`DefaultConfigText` 头注释 0.2.19 与 v0.2.19 RTS 注释块。
- `FreeBattleSize/module/SubModule.xml` / `config.txt`：v0.2.19、更新 RTS 注释块（默认值仍为 rts_camera_enabled=true）。
- `FreeBattleSize/tests/Test-McmSettings.ps1`：版本断言更新；新增 46 项 v0.2.19 契约断言（详见第 4 节）。

## 3. 改动清单（相对 v0.2.18 / 提交 `8ab5d6e`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RtsCamera.cs` | 新增 `RtsCommandMath`、`RtsMouseLayer`；扩展 `RtsCameraBehavior`：鼠标可见/右键拖动、右键/中键/键盘指挥、描边与屏幕反馈、阵亡自动/手动接管、暂停/慢速/快进/复位、帧去重与菜单/引擎暂停防护。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | RTS MCM 标签、分组名与提示文案更新（GroupOrder 7 不变）。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本 0.2.19；默认配置头与 RTS 注释块更新。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.19；RTS 注释块更新。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本/头注释断言更新；新增 46 项 v0.2.19 断言。 |
| `FreeBattleSize/README.md` | 0.2.19 状态/用法/配置/日志/已知边界/历史/测试结果更新。 |
| `docs/superpowers/evidence/free-battle-size/21-rts-command-v0.2.19-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/free-battle-size/raw/v0.2.19-offline-tests.log` | 原始离线测试日志（51836 字节，SHA-256 `1FD72AFAF068ECB6FF8CBBE6BF9535F32993B97D0A29994C4150FD18B6D7F94B`）。 |

## 4. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.19-rts-command -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=836 failed=0`（exit 0）。原始日志：`docs/superpowers/evidence/free-battle-size/raw/v0.2.19-offline-tests.log`（SHA-256 `1FD72AFAF068ECB6FF8CBBE6BF9535F32993B97D0A29994C4150FD18B6D7F94B`，51836 字节）。
- 相对 v0.2.18 的 790 项新增 46 项：
  - `RtsCommandMath` 类型存在；`SlowMotionFactor=0.25`、`PickRadiusNormalized=0.12`、`DragThresholdPixels=6`（literal 字段值）。
  - `ClampRealDelta`：0.05 保持、0.5→0.1、-1→0、NaN→0。
  - `FormationIndexFromDigit`：1→0、8→7、0→-1、9→-1；`IsAllFormationsDigit` 0→true、1→false。
  - `ScreenDistanceSquared` 宽高比 2.0 下水平 0.1→0.04；`IsWithinPickRadius` 0.01/0.0144 接受、0.0145 拒绝（半径 0.12）；`DistanceSquared2D` 3-4→25。
  - `FormationLabel` 0=步兵、3=骑射、7=重骑兵、99=编队。
  - `RtsMouseLayer` 类型存在、派生自 `TaleWorlds.ScreenSystem.ScreenLayer`、sealed、有内部构造函数。
  - `RtsCameraBehavior.OnAgentRemoved` 覆写声明确认；16 个内部方法存在：`CheckCommanderAndTakeover`、`AssignCommander`、`ManualTakeover`、`TogglePause`、`ToggleSlowMotion`、`ToggleFastForward`、`ResetTimeControl`、`IssueContextOrder`、`IssueSimpleOrder`、`SelectFormation`、`RefreshHighlights`、`SyncCommanderOwnership`、`PickAgent`、`PickGround`、`PickFormationByScreen`、`ApplyContourToFormation`。
  - MCM 标签/分组/提示新文案（含 F10、WASD、右键拖动、1-8、暂停、阵亡、接管、config.txt、无需重启）；shipped config 与 `DefaultConfigText` 的 0.2.19 头、RTS 命令/时间/接管注释与 `rts_camera_enabled=true`。
  - 原有 790 项回归全过（版本/头注释断言随 0.2.19 更新）。
- **未验证**：离线无真实任务/相机/Agent/编队/输入层，无法实机验证：
  - `RtsMouseLayer` 是否在衣谷/原版层排序中稳定显示鼠标指针、是否与其它 UI 层冲突；
  - 射线/屏幕投影拾取的实际命中率与 0.12 半径、右键拖动 6px 阈值的手感；
  - 右键拖动旋转方向（沿用 v0.2.18 的鼠标 X/Y 常量，如相反可翻转）、滚轮方向；
  - 阵亡接管对真实 `Mission.MainAgent`/`Formation._playerOwner`/`PlayerOrderController.Owner` 的影响、撤销 `Team.DelegateCommandToAI` 的时机、继任者 AI 战斗与 F10 交还操控的表现；
  - 暂停/慢速/快进在实局与衣谷/原版的交互及快进多 tick 去重效果；
  - 与衣谷、其它模组的相机/命令 UI 共存。

## 5. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.19-rts-command`
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.19） | 1072 | `F152DB07B97A8C31FF0C415410A5C3E47CC9C3DF5583442C088B38359D2BDC51` |
| `config.txt`（默认值 + v0.2.19 RTS 注释块） | 3090 | `77FC37AD0192E3E4BCD6C50E93541C78728B39E426F81C1D31E419C8EAF00C4B` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 125440 | `9F965742113C6E885A41BAF58240BCAAC721801EB9ACA94C94246C7362E71DC4` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，**未部署**） | 105255 | `94646E6282A1B4889CCCC64698D94DD1EF28DBA020D3D15B23CA2D65B4C4A7E8` |
| `build-manifest.json` | 726 | `7C6C09C45DEFAAE527E2749BB0B847BF7294EA075A338C7AC7CEF7E3F883D654` |

- **Native DLL 未替换**（原生源码未改，保留 `9BF2...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0219.ps1`（断言 v0.2.18 已安装哈希 → 全目录备份 → 仅改配置头与旧 3 行 RTS 注释块为新 7 行块，逐行保留其它内容并做过滤后逐行相等校验 → 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变；进程检查含 `TaleWorlds.MountAndBlade.Launcher`）；输出日志 `D:\dsh-work\FreeBattleSize-research\deploy-v0219.log`。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.19-rts-command-20261226\yiguPlusPatch`（`BACKUP_OK files=12 bytes=4355238`，逐文件一致；备份 SubModule `4D4E...`、config `73C2...`、dll `86A7...` 与 v0.2.18 一致）。
- 已安装文件实测哈希（与 `install-manifest.json` 一致）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.19） | 1072 | `F152DB07B97A8C31FF0C415410A5C3E47CC9C3DF5583442C088B38359D2BDC51` |
| `config.txt`（用户值全保留 + 新注释块） | 3047 | `00098B05C3B57FCBAA001F8AA1CE5EA376B965F13A4AB3D276A8F9FC203243A8` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 125440 | `9F965742113C6E885A41BAF58240BCAAC721801EB9ACA94C94246C7362E71DC4` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 726 | `7C6C09C45DEFAAE527E2749BB0B847BF7294EA075A338C7AC7CEF7E3F883D654` |
| `README.md` | 81341 | `F28A7CDA021296DCF0904EDA243C6E7C9760E24388C96D289D95525C8E1991D0` |
| `install-manifest.json` | 1118 | `74F379F723EACFFD4026B3DBC1397B73E309F3E82671A97AE95098232282CFBA` |

- 配置关键值核对：`enabled=true`、`target_battle_size=4000`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留；仅头注释与 RTS 注释块按预期更新。
- 部署前后 5 个 `logs\*.log` 文件路径/字节/SHA-256 全部一致，用户日志未被触碰。
- 部署脚本首次回读时 `README.md` 为 81332 字节 / `88EBADF7...`；随后仅修正 README 中 `RTS_ORDER type=` 日志字段的大小写文档并同步安装目录，最终为 81341 字节 / `F28A7CDA021296DCF0904EDA243C6E7C9760E24388C96D289D95525C8E1991D0`（`deploy-v0219.log` 末尾已追加 `POST_DEPLOY_NOTE`；其它文件与哈希未变）。

## 6. 复测建议与回滚

- **复测（建议用一场中低人数野战，先不要用 4000）**：
  1. 进入战场部署结束后按 **F10**：应看到鼠标指针出现、屏幕顶部三行 RTS 提示与俯视自由镜头；`runtime.log` 有 `RTS_CAMERA_ON ... player_ai=true mouse_layer=true`。
  2. 镜头：WASD/Shift 平移，按住右键拖动旋转，Q/E 旋转，滚轮/空格/Z 调高度；如旋转或滚轮方向相反请回报。
  3. 指挥：左键点友军或按 1-8 选编队（应显示蓝色描边与顶部选择反馈），Shift 加选、0 全选、Delete 取消；右键点地面应移动（`RTS_ORDER type=move`）；右键/中键点敌军或编队应集中冲锋且目标红色描边（`RTS_ORDER type=charge_target`）；C/H/F/V/B 应分别记录 `RTS_ORDER type=Charge/StandYourGround/FollowMe/FireAtWill/HoldFire`。
  4. 时间：P 暂停/继续（暂停时仍可移动镜头、下达命令），[ 慢速（0.25x），] 快进（10x），\ 恢复正常；退出 F10 后应自动恢复原速/取消暂停（`RTS_TIME mode=reset`）。
  5. 阵亡接管：让角色在 RTS 视角中被击倒（或主动冲向敌阵验证）；应在 0.5 秒内自动接管同编队友军并继续可指挥，日志 `RTS_COMMANDER_FALLEN`、`RTS_TAKEOVER kind=auto ... controller=ai`；再按 F10 应直接操控该继任者。鼠标指着另一名友军按 G 应直接接管并退出视角（`RTS_CAMERA_OFF reason=takeover`、`RTS_TAKEOVER kind=manual ... controller=player`）。
- **判据**：`RTS_CAMERA_ON` 中 `mouse_layer=false` 说明鼠标层添加失败（看 `RTS_MOUSE_LAYER_ERROR`）；没有指针/点击无反应看 `RTS_CAMERA_ON` 与 `RTS_SELECT*`/`RTS_ORDER*`；阵亡后无接管看 `RTS_COMMANDER_FALLEN` / `RTS_TAKEOVER*`；异常行 `RTS_*_ERROR` 请整行回报。若原版命令菜单 F1-F8 与自定义按键冲突，可回报具体场景。
- **回滚**：MCM 关闭 `RTS 自由视角与指挥` 或把 `rts_camera_enabled=false` 写回配置并重启（关闭后 F10、指挥、接管、时间键都不生效）；整版本回滚用 `backups\FreeBattleSize-before-v0.2.19-rts-command-20261226\yiguPlusPatch` 覆盖安装目录（必要时先结束游戏与启动器进程），或从提交 `8ab5d6e` 重新构建 v0.2.18。
