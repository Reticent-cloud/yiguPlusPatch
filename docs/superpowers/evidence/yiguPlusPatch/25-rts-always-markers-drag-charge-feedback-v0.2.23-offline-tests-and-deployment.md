# yiguPlusPatch v0.2.23 RTS 编队头顶图标常显、左键拖拽调站位/宽度、锁定冲锋反馈与退出弹窗排查：离线契约测试与部署

- 日期：2026-12-27
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.22（提交 `3a1917d`，已部署并被用户实机试玩；日志见 `Modules\yiguPlusPatch\logs\runtime.log` 中 `SUBMODULE_LOAD version=yigupluspatch/0.2.22-rts-farclip-charge-fixes pid=12032`、`RTS_ORDER type=charge_target ...`、`RTS_CHARGE_DONE ...`）。
- 用户 v0.2.22 实机反馈：
  1. 希望编队头顶图标**无需按住 Alt 常驻显示**。
  2. 希望**左键拖拽调整编队站位/站区范围（正面宽度）**。
  3. 右键敌军编队头顶图标时只是关闭了原版指挥界面、**没有明显的锁定冲锋结果提示**。
  4. 退出游戏时出现错误弹窗，需排查是否由本模组导致。

## 1. 根因与实现要点

### 1.1 编队头顶图标常显（无需 Alt）

- 原版 `MissionGauntletFormationMarker.OnMissionScreenTick`（`TaleWorlds.MountAndBlade.GauntletUI.dll`）中：
  - `_dataSource.IsEnabled = Input.IsGameKeyDown(5) || Mission.IsOrderMenuOpen;`（按键 5 即 LeftAlt "ShowIndicators"）；
  - 仅当 `_dataSource.IsEnabled` 为真时才调用 `_dataSource.RefreshFormationMarkers()`、`RefreshTargetProperties()`、`UpdateMarkerPositions()`；否则仅靠 `_fadeOutTimer` 做 2 秒淡出。
- 实现：新增 `RtsFormationMarkerPatch`（`src/RtsHud.cs`）：
  - `TryInstall(Harmony)` 反射定位 `TaleWorlds.MountAndBlade.GauntletUI.Mission.Singleplayer.MissionGauntletFormationMarker` 及其 `OnMissionScreenTick(float)`，安装一个 Harmony 前缀 `Prefix(MissionView __instance, float dt)`；缓存私有字段 `_dataSource`、`_formationTargetHandler`、`_showDistanceTexts`、`_fadeOutTimer` 与私有方法 `RefreshTargetProperties`、`UpdateMarkerPositions`、公共属性 `IsViewCreated`。
  - 仅在 `RuntimeState.Enabled && RuntimeState.RtsCameraEnabled && RuntimeState.RtsMarkerUiPatched && RtsCameraBehavior.IsRtsViewActive` 时拦截原方法：保留原版视图创建/隐藏战斗 UI 判断（未创建或 `BannerlordConfig.HideBattleUI` 时放行原方法），把 `MissionFormationMarkerVM.IsEnabled = true`，其余属性（`IsFormationTargetRelevant`、`ShowDistanceTexts`）按原版逻辑计算，然后**正常调用 `dataSource.RefreshFormationMarkers()`**、反射调用 `RefreshTargetProperties`/`UpdateMarkerPositions` 并重置 `_fadeOutTimer=2f`，返回 `false` 跳过原 tick 的 Alt 门控。
  - 衣谷在 `BattleDuelPatch` 中自己补丁了 `MissionFormationMarkerVM.RefreshFormationMarkers`（决斗时只显示决斗编队），本模组**完全不打该方法**，只补丁衣谷未补丁的视图 tick（衣谷 `HarmonyTargetGuard` 不保护该方法），所以衣谷决斗过滤仍在 RTS 视角下生效。
  - 若模块加载时 `TaleWorlds.MountAndBlade.GauntletUI` 尚未加载，`TryInstall` 返回失败并记录 `RTS_MARKER_UI_PATCH_DEFERRED`；`FreeBattleSizeSubModule.OnMissionBehaviorInitialize` 在首个任务初始化时重试，成功记录 `RTS_MARKER_UI_PATCH_OK`。失败保持原版 Alt/指挥界面显示行为（fail-open）。
  - 运行异常记录 `RTS_MARKER_UI_ERROR`（5 秒节流，fail-open 回退原方法）。
  - 退出 RTS 视角（F10/任务结束/关闭开关）后 `IsRtsViewActive` 为假，立即恢复原版 Alt/指挥界面显示规则。

### 1.2 左键拖拽调整站位与正面宽度

- 参考原版 `OrderTroopPlacer.UpdateFormationDrawingForMovementOrder` 与社区 RTS Camera 的交互：地面左键按下/拖动/松开，起终点地面坐标构成一条线段，原版 `OrderController.SetOrderWithTwoPositions(OrderType.MoveToLineSegment, start, end)`（`MoveToLineSegment` vertical layout）会把所选编队布置到线段中点、宽为线段长度、朝向与线段垂直，并调用 `SetFormOrder(FormOrderCustom(width))` 保存自定义宽度。
- 实现（`RtsCameraBehavior`）：
  - 新增左键状态字段 `_lmbDown`、`_lmbDragging`、起止像素/地面坐标；`UpdateInput` 中左键**按下**先记录起点地面坐标（`PickGround`），**移动超过 `DragThresholdPixels=6px`** 且已有选中编队时进入拖拽，**松开**才下达命令；未拖动则调用原 `HandleLeftClick` 保持原有单击选择/取消选择行为。
  - 拖拽过程中每帧 `PickGround` 更新终点并调用 `RtsDestinationMarkers.SetDragPreview(true, start, end)` 绘制**青色预览点线**；松开后 `ClearDragPreview()`。若起终点世界距离小于 `MinDragLineLength=1m` 则按普通点击处理；无效地面记录 `RTS_ORDER_REJECTED reason=drag-no-ground`。
  - `FinishLeftDrag(Mission)` 清除锁定冲锋目标、调用 `oc.SetOrderWithTwoPositions(OrderType.MoveToLineSegment, wpStart, wpEnd)`，读取应用后的实际 `Width`，写入日志 `RTS_ORDER type=move_line width=.. applied_width=.. start_x=.. start_y=.. end_x=.. end_y=.. selected=..`，屏幕提示并在 HUD 顶部显示约 4 秒“拖拽站位: 宽 X.Xm -> 编队”。
  - 拖拽期间 `BuildAlertText()` 实时显示“拖拽站位: 宽 X.Xm（松开左键下达，方向与拖拽线垂直）”；菜单/暂停/退出 RTS 时 `ResetMouseInput()` 清理状态与预览，避免误下命令。
  - 拖拽下达后仍由现有移动目标点方框显示新宽度/新位置的占地框、路径点和旗帜（`RtsDestinationMarkers.Update` 读取 `Formation.Width/Depth/Direction/OrderPosition`）。
  - `RtsDestinationMarkers` 新增 `SetDragPreview(bool, Vec3, Vec3)`/`ClearDragPreview()` 与青色点阵材质；`RtsMarkerMath` 新增 `MaxDragPreviewDots=120`。

### 1.3 锁定冲锋结果反馈与敌军头顶图标拾取

- 根因：
  1. 原 v0.2.22 的敌方右键拾取仅采样编队 `CurrentPosition`、四角与每个存活敌兵；**原版头顶编队图标**绘制在 `CachedMedianPosition.GetGroundVec3() + 3m` 处（`MissionGauntletFormationMarker.UpdateMarkerPositions` 使用 `MBWindowManager.WorldToScreen`），点击悬浮在编队上方的图标可能落在所有采样点之外；且打开原版指挥界面时右键被原版当作关闭菜单处理，用户看不到任何“已锁定目标”的明显反馈。
  2. 即便命令下达，之前只有状态栏“锁定目标”文字与红色士兵描边，变化不够醒目；未选编队时右键敌军图标直接静默返回，原版随后关闭界面看起来像“什么都没发生”。
- 实现（`RtsCamera.cs` / `RtsOrderMarkers.cs` / `RtsHud.cs`）：
  - **图标像素拾取**：新增 `PickFormationMarkerByPixel(Mission, OrderController, bool playerTeam, Vec2 mousePixel)` 与 `ConsiderFormationMarkerPixel`：
    - 使用原版 `MBWindowManager.WorldToScreenInsideUsableArea(activeCamera, anchor, ref sx, ref sy, ref w)`，其中 `activeCamera = `_screen.CustomCamera ?? _screen.CombatCamera`，`anchor = formation.CachedMedianPosition.GetGroundVec3() + (0,0,3m)`（无效时退回 `CurrentPosition + 3m`），与 `TWInput.MousePositionPixel` 直接比较像素平面距离；
    - 命中半径 `RtsCommandMath.MarkerPickRadiusPixels(Screen.RealScreenResolutionHeight)` = `height * 0.085`，最低 `40px`（1080p ≈ 92px；NaN/非法高度回退 1080p）；
    - 该像素拾取在 `PickEnemyFormationForCursor`（射线 `PickAgent` 之后、原有归一化屏幕采样之前）和 `PickFormationByScreen`（友军左键选择）中优先执行，因此点击敌军/友军头顶图标都能精确命中对应编队；原 v0.2.22 归一化采样保留作为兜底，并补充了 `CachedMedianPosition + 3m` 归一化采样；
    - 异常记录 `RTS_PICK_MARKER_ERROR`（5 秒节流，fail-open 回退原拾取）。
  - **红色目标反馈**：`RtsDestinationMarkers.Update` 新增锁定冲锋反馈通道——扫描玩家编队中 `MovementOrderEnum` 为 `Charge`/`ChargeToTarget` 且有存活敌方 `TargetFormation` 的编队：
    - 对每个目标敌编队只绘制一次**红色方框**（以 `TargetFormation.CachedAveragePosition` 为中心、`Width/Depth` 加 `BoxSideOffset` 的居中方框，`CenteredPerimeterDotCount` 估算并限制点数）；
    - 从每个冲锋编队 `CachedAveragePosition` 到目标中心绘制**红色点阵连线**；
    - 新增红色点阵颜色/材质；目标被歼灭或改令后自动消失。
  - **醒目 HUD 确认**：`FbsRtsHudMixin` 新增 `FbsRtsAlertText` 属性与 `UpdateFrom(..., string alertText)` 4 参重载（保留原 3 参），`FormationMarker` 预置件顶部（卡片下方 `MarginTop=190`）加入大号 30px `FbsRtsAlertText` 文本节点；`RtsHud.Update` 保留 3 参并新增 4 参重载。`RtsCameraBehavior` 新增 `_noticeText/_noticeUntil`、`SetNotice(string, float)`、`BuildAlertText()`：
    - 锁定冲锋成功后显示约 6 秒“锁定冲锋: 我方编队 -> 敌编队(N)（红框/连线标记目标，只打该编队直到歼灭）”，日志 `RTS_ORDER type=charge_target ... target_count=.. locked=ChargeToTarget`；
    - 拖拽中/完成后显示实时宽度与完成提示；
    - 在原版指挥界面打开时右键敌军图标但未选编队，记录 `RTS_ORDER_REJECTED reason=no-selection source=order-menu target=..` 并在 HUD 顶部提示“未选择编队：请先用 1-8 或兵牌选择要冲锋的编队”；
    - HUD 提示第 2/3/5 行更新为左键拖拽、右键敌军或图标冲锋、头顶图标无需 Alt、红框/连线提示等内容；`ShowHelp()`、MCM 提示文案、`config.txt` 注释同步更新。

### 1.4 退出游戏时报错弹窗排查

- 证据文件（均为用户 v0.2.22 实机会话 PID 12032，本地时间 2026-12-27 00:52–01:00）：
  - `C:\ProgramData\Mount and Blade II Bannerlord\logs\watchdog_log_12032.txt`：
    - 第 74–77 行：`Crash occurred. Asking for dump.` → `User canceled dump and report generation!` → `Waiting for an exception event...` → `EXIT_PROCESS_DEBUG_EVENT occurred. Detaching...`。
    - 即：崩溃转储进程确实在**进程退出阶段**捕获到一次异常事件；用户取消了转储/上报，因此 `C:\ProgramData\Mount and Blade II Bannerlord\crashes` 目录不存在，没有可用于解析调用栈的 minidump。
  - `rgl_log_12032.txt`：最后一行为 `[01:00:56.074] Unregister tooltip for type: ExplainedNumber`，之后没有正常退出流程中的 `Exiting network manager...` / `Final_cleanup...`。
  - 对照同一安装的历史会话：
    - v0.2.20 会话 5232（`rgl_log_5232.txt`）与 v0.2.21 会话 28532（`rgl_log_28532.txt`）在 `Unregister tooltip ... ExplainedNumber` 之后正常继续 `Exiting network manager...`、`Deleting Game...`、`Final_cleanup...`，最终仅输出引擎警告 `Error: Non-Zero Device Reference Count!`；
    - 更早的 v0.2.19 会话 21732（`rgl_log_21732.txt`，尚未引入本版 RTS 常显图标/拖拽/目标反馈）同样在 `ExplainedNumber` 后中断，未进入 `Exiting network manager...`，说明此类退出阶段异常在 v0.2.22 之前已偶发出现，并非本版新增功能特有。
  - 本模组日志（`Modules\yiguPlusPatch\logs\runtime.log`）：
    - `2026-12-26T16:52:26.859Z SUBMODULE_LOAD version=yigupluspatch/0.2.22-rts-farclip-charge-fixes pid=12032 ...`
    - 战斗正常 `MISSION_FINISH reason=end-internal ...`、`RTS_CAMERA_OFF reason=mission-end`；
    - 退出阶段：`2026-12-26T17:00:56.204Z SUBMODULE_UNLOADED patched=True ...`、`2026-12-26T17:00:56.366Z REMOTE_TALK_UI_SHUTDOWN`（即 `UnpatchAll`、`RemoteTalk.ClearAll`、`UIExtenderEx.Deregister` 全部执行完毕且未记录 `UNPATCH_ERROR` / `REMOTE_TALK_UI_SHUTDOWN_ERROR` / `*_ERROR`）；
    - 崩溃发生在上述日志之后（约 01:00:56.4–01:00:58 之间 watchdog 捕获），从日志看**本模组的卸载清理路径未抛出托管异常**。
- 结论：`watchdog_log_12032.txt` 证明是游戏进程退出清理阶段的异常触发了崩溃上报弹窗，而非战斗中的崩溃；本模组的卸载/反补丁/UIExtenderEx 注销均先正常完成，且同类日志中断在 v0.2.19 也出现过。**但仅凭现有日志无法 100% 排除本模组补丁/UI 扩展对引擎退出清理的间接影响（例如 UIExtenderEx 预置件卸载竞态、Harmony 反补丁后其它模组/引擎清理顺序等）**；由于用户取消转储，缺少异常类型与调用栈，不能归因到具体某一行。
- 为便于下次定责新增诊断（不改变退出行为）：
  - `FreeBattleSizeSubModule.OnSubModuleLoad` 安装一次 `AppDomain.CurrentDomain.UnhandledException` 处理，记录 `UNHANDLED_EXCEPTION terminating=true|false exception=.. message=..`；
  - `OnSubModuleUnloaded` 在 `base.OnSubModuleUnloaded()` 之后的 `finally` 中记录 `SUBMODULE_UNLOAD_COMPLETE`（无论 `base` 是否异常都会留下最后完成点）。
  - 若下次复现，请尽量**保留崩溃转储/上报**（或至少保留 `watchdog_log_*.txt`、`rgl_log_*.txt`、`Modules\yiguPlusPatch\logs\runtime.log`）；若 `SUBMODULE_UNLOAD_COMPLETE` 已写入而弹窗随后出现，说明崩溃在模块卸载完成后的游戏引擎/其它模组清理阶段。

## 2. 改动清单（相对 v0.2.22 / 提交 `3a1917d`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RtsCamera.cs` | 版本注释/`ShowHelp`；`RtsCommandMath` 新增 `MarkerPickRadiusNormalized=0.085`、`MinMarkerPickRadiusPixels=40`、`MinDragLineLength=1`、`MarkerPickRadiusPixels`；`RtsCameraBehavior` 新增左键拖拽状态/`FinishLeftDrag`/`ResetMouseInput`/`SetNotice`/`BuildAlertText`、`PickFormationMarkerByPixel`/`ConsiderFormationMarkerPixel`、`PickEnemyFormationForCursor` 图标像素拾取、`TryOrderChargeFromOrderMenu` 未选编队提示、`IssueChargeWithTarget` 醒目通知与 `target_count` 日志、`RtsHud.Update` 4 参调用。 |
| `FreeBattleSize/src/RtsOrderMarkers.cs` | `RtsMarkerMath` 新增 `MaxDragPreviewDots=120`、`CenteredPerimeterDotCount`；`RtsDestinationMarkers` 新增红色目标方框/连线通道、青色拖拽预览线、`SetDragPreview`/`ClearDragPreview`、红/青材质与样式化 `PlaceDot`。 |
| `FreeBattleSize/src/RtsHud.cs` | `FbsRtsHudMixin` 新增 `FbsRtsAlertText` 与 4 参 `UpdateFrom`；HUD 提示文案更新；预置件顶部新增 30px `FbsRtsAlertText` 节点；`RtsHud.Update` 保留 3 参并新增 4 参重载；新增 `RtsFormationMarkerPatch`（常显头顶编队图标，失败开放，仅在 RTS 视角下接管视图 tick，不补丁衣谷 `RefreshFormationMarkers`）。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本 `yigupluspatch/0.2.23-rts-marker-drag-charge-feedback`；`RuntimeState.RtsMarkerUiPatched`；`RtsFormationMarkerPatch.TryInstall`（加载时与首个任务初始化时重试）；默认配置头 0.2.23 与新 RTS 注释块；`UNHANDLED_EXCEPTION` 日志与 `SUBMODULE_UNLOAD_COMPLETE`。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | RTS MCM 提示更新：常显头顶图标、左键拖拽站位/宽度、图标像素拾取、红框/连线/HUD 确认、辅助前缀说明。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.23；0.2.23 配置头与 11 行新 RTS 注释块（保留所有默认值）。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本/配置头/MCM/注释断言更新；新增 54 项 v0.2.23 断言（见下）；BOM 保持 `EF BB BF`。 |
| `FreeBattleSize/README.md` | 顶部状态、RTS 用法、配置/日志说明、已知边界与 v0.2.23 测试结果更新。 |
| `docs/superpowers/evidence/free-battle-size/25-rts-always-markers-drag-charge-feedback-v0.2.23-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/free-battle-size/raw/v0.2.23-offline-tests.log` | 原始测试日志（60476 字节，SHA-256 `62A909C50317A7C4746F17198C79F3E286FD9AC60A0E14A9429D7E3239A1E7AE`）。 |

## 3. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.23-rts-always-markers-drag-charge-feedback -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=983 failed=0`（exit 0）。原始日志：60476 字节，SHA-256 `62A909C50317A7C4746F17198C79F3E286FD9AC60A0E14A9429D7E3239A1E7AE`。测试脚本 BOM 验证 `EF BB BF`。
- 相对 v0.2.22 的 929 项新增 54 项：
  - `RuntimeState.RtsMarkerUiPatched` 存在且默认 false；
  - `RtsCommandMath`：`MarkerPickRadiusNormalized=0.085`、`MinMarkerPickRadiusPixels=40`、`MinDragLineLength=1`、`MarkerPickRadiusPixels` 1080p=91.8px / 400px→40px / 2000px→170px / NaN→91.8px；
  - `RtsMarkerMath`：`MaxDragPreviewDots=120`、`CenteredPerimeterDotCount(10,5,1.5)=22`、零尺寸=8；
  - `RtsDestinationMarkers`：`SetDragPreview(bool,Vec3,Vec3)`/`ClearDragPreview()` 存在、`ClearDragPreview` 离线安全、红/青材质与拖拽状态字段存在；
  - `RtsHud.Update` 3 参/4 参重载与 4 参签名、无线程 mixin 时 fail-soft；`FbsRtsHudMixin.UpdateFrom` 4 参重载；mixin `FbsRtsAlertText` 属性与预置件 30px 节点/不接收事件；
  - `RtsFormationMarkerPatch`：`TryInstall(Harmony)` 在真实游戏程序集上返回 true、置位 `RuntimeState.RtsMarkerUiPatched`、记录 `RTS_MARKER_UI_PATCH_OK ... target=MissionGauntletFormationMarker.OnMissionScreenTick mode=always-on-in-rts protected_targets_untouched=MissionFormationMarkerVM.RefreshFormationMarkers`；真实 Harmony 2.4.2 在 `MissionGauntletFormationMarker.OnMissionScreenTick` 恰有 1 个 `Prefix`，在衣谷已补丁的 `MissionFormationMarkerVM.RefreshFormationMarkers` 上本模组 0 补丁；`Prefix` 签名 `(MissionView __instance, float dt)` 且空对象/RTS 未激活时 fail-open 返回 true（测试后 `UnpatchAll` 清理并恢复标志）；
  - `RtsCameraBehavior`：左键字段 8 个、提示字段 2 个、`FinishLeftDrag(Mission)`、`PickFormationMarkerByPixel(Mission,OrderController,bool,Vec2)`、`SetNotice(string,float)`、`BuildAlertText():string` 存在；
  - 原版 API：`MBWindowManager.WorldToScreenInsideUsableArea`、`OrderController.SetOrderWithTwoPositions` + `OrderType.MoveToLineSegment`、`Formation.CachedMedianPosition/GetMovementState` 存在；
  - shipped config / `DefaultConfigText` 0.2.23 头与新增注释（常显头顶图标、左键拖拽、红框/连线/HUD 确认）断言更新；
  - 原有 929 项回归全过。
- **未验证（离线无法启动游戏）**：
  - 常显头顶图标在实机中与原版编队标记、HUD 顶部提示/兵牌、衣谷决斗过滤的视觉重叠与每帧 `RefreshFormationMarkers/UpdateMarkerPositions` 开销；
  - 左键拖拽手感、6px 阈值、青色预览线宽度/地形贴合、`MoveToLineSegment` 下达后实际宽度/朝向/队形，以及后续单击移动是否保留自定义宽度（原版/RTSCamera 曾处理过窄宽度移动后恢复的问题，若实机发现宽度被重置请反馈）；
  - 图标像素拾取在 4K/窗口化/多显示器/DPI 缩放下的坐标偏移、与 `Input.MousePositionPixel` 坐标系一致性（若图标点击仍偶尔偏移请反馈分辨率与是否窗口化）；
  - 原版指挥界面打开时右键敌军图标拦截与界面自身右键关闭的时序、未选编队提示是否清晰可见；红框/连线在大量编队时的实体数量与帧率；
  - 退出弹窗根因需下次保留转储或至少保留新日志后再定位。

## 4. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.23-rts-always-markers-drag-charge-feedback`
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.23） | 1072 | `6F0529BF0160BDA99CF69519B32568A6BAB9C4652B2B438808DC9A7B2C514049` |
| `config.txt`（默认值 + v0.2.23 RTS 注释块） | 3611 | `91B44814E59F540550BA3544447BD5152457CF77676204C82032EAEA06D10277` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 168448 | `74E474A7836919289D8D933CED19B1DA97038297A68E4CF842E481789C8854C0` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，**未部署**） | 105255 | `D169661817E1B9D8D376E5E14CF75384ABCDAFA1E32814EBD880BE13655312B3` |
| `build-manifest.json` | 726 | `E5DB2F14ACC651BD9DAD6C6F8FCED5E0AE0EDD951D8629BF4200AA384DD93541` |

- **Native DLL 未替换**（原生源码未改，保留已安装 `9BF2C4AD...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0223.ps1`：断言安装前 v0.2.22 代码/用户配置（`B6B3FA7B...`，含 target 3200）/README/install-manifest 哈希 → 全目录备份 → 配置头 0.2.22→0.2.23 + 旧 9 行 RTS 注释块→新 11 行块（逐行过滤校验其它所有键/用户值不变，并硬断言 `target_battle_size=3200` 保留）→ 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变；进程检查含 `Bannerlord` 与 `TaleWorlds.MountAndBlade.Launcher`。日志 `D:\dsh-work\FreeBattleSize-research\deploy-v0223.log`（`BACKUP_OK files=12 bytes=4798929`、`DEPLOY_OK`）。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.23-rts-always-markers-drag-charge-feedback-20261227\yiguPlusPatch`（逐文件一致）。
- 已安装文件实测哈希：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.23） | 1072 | `6F0529BF0160BDA99CF69519B32568A6BAB9C4652B2B438808DC9A7B2C514049` |
| `config.txt`（用户值全保留：target 3200/siege 2000/riding 330/slots 4800 + 新注释块 + 0.2.23 头） | 3564 | `2DDE34BDA86222117A189805C153E6776FDB1642F950699A8133BDAFA55F7DE1` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 168448 | `74E474A7836919289D8D933CED19B1DA97038297A68E4CF842E481789C8854C0` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 726 | `E5DB2F14ACC651BD9DAD6C6F8FCED5E0AE0EDD951D8629BF4200AA384DD93541` |
| `README.md` | 110620 | `DCCAD6A8E1DEA579183EF15FD3A7075076F9CB67E05A8BF20AE565AC98323E8C` |
| `install-manifest.json` | 1118 | `CEF05F5D6F1EFB259D27105820C0C1B1256FF15CC90B9CA58CB938CDAC9D2D47` |

- 配置关键值核对：`enabled=true`、`target_battle_size=3200`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留；仅头注释与 RTS 注释块按预期更新。
- 部署前后 6 个 `logs\*` 文件路径/字节/SHA-256 全部一致（含用户 v0.2.22 实机试玩日志 `runtime.log` 4410550 字节 / `DF3C7D14545D352055FD5820ED75ED27EF048293FB8210B240B46BFED81C8FEC`），用户日志未被触碰。

## 5. 复测建议与判据

- 进入部署结束的野战按 **F10**：
  - 头顶图标：不按 Alt 应一直看到双方编队的头顶图标，并随镜头/编队移动更新；按 F10 退出 RTS 后恢复原版只按 Alt/指挥界面显示。若看不到图标，请回报 `RTS_MARKER_UI_PATCH_OK`/`RTS_MARKER_UI_PATCH_DEFERRED`/`RTS_MARKER_UI_PATCH_FAILED`、`RTS_MARKER_UI_ERROR` 与 `ModConflict.log` 是否有摘除记录。
  - 左键拖拽：先选编队（1-8/左键），在空地上按住左键拖出一条线再松开——应出现青色预览线和顶部“拖拽站位: 宽 X.Xm”，松开后编队移动到线段中点、朝向垂直于拖拽线、正面宽度等于拖拽长度，日志出现 `RTS_ORDER type=move_line width=.. applied_width=..`；仅点击不拖动仍应选择/取消选择编队。若宽度/位置不符或点击选择失效，请回报该日志、`RTS_ORDER_ERROR`/`RTS_ORDER_REJECTED reason=drag-no-ground` 与截图。
  - 锁定冲锋：选中编队后右键敌兵/敌编队或**敌军头顶图标**（无论原版指挥界面是否打开）应出现红色目标框+红色连线，HUD 顶部显示大号“锁定冲锋: … -> …（红框/连线标记目标，只打该编队直到歼灭）”，状态栏“锁定目标”显示该敌编队，日志出现 `RTS_ORDER type=charge_target ... target_count=.. locked=ChargeToTarget`；目标歼灭后日志 `RTS_CHARGE_DONE`、红框/连线消失。若右键图标只是关闭界面，请回报 `RTS_ORDER`/`RTS_ORDER_REJECTED` 行与是否出现 `RTS_PICK_MARKER_ERROR`，并告知分辨率/窗口化状态。
  - 退出弹窗：正常退出后查看 `Modules\yiguPlusPatch\logs\runtime.log` 是否出现 `SUBMODULE_UNLOAD_COMPLETE`、`UNHANDLED_EXCEPTION`；若弹窗复发请尽量保留转储或反馈 `watchdog_log_*.txt`、`rgl_log_*.txt`、`runtime.log` 尾巴。
- 回滚：MCM 关闭 `RTS 自由视角与指挥` 或 `rts_camera_enabled=false` 并重启；整版本回滚恢复 `backups\FreeBattleSize-before-v0.2.23-rts-always-markers-drag-charge-feedback-20261227\yiguPlusPatch`（保留用户 config），或从提交 `3a1917d` 重新构建 v0.2.22。
