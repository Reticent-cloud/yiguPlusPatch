# yiguPlusPatch v0.2.20 原版指挥界面、常驻兵牌 HUD 与 RTS 实机反馈修复：离线契约测试与部署

- 日期：2026-12-26
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.19（提交 `aa54505`，已部署并被用户实机试玩）。用户反馈 + 参考截图：
  - 进入 RTS 视角后画面空荡荡没有提示；
  - 鼠标滚轮一动就移到特别远的地方；
  - 按 P 键或 C 键提示"此时无法访问角色界面/无法访问部队界面"；
  - 希望 RTS 视角下能使用正常模式下那样的指挥系统，并且常驻兵牌显示哪个部队是什么类型；
  - 参考截图（RTS Camera 模组）：顶部常驻编队兵牌（兵种图标、人数、编号），原版式指挥界面/兵牌点选/地面移动旗帜预览与快捷键提示。
- 用户实机 v0.2.19 日志（`Modules\yiguPlusPatch\logs\runtime.log`，已被部署原样保留）确认：`RTS_CAMERA_ON ... mouse_layer=true`、编队选择 `RTS_SELECT`、右键移动 `RTS_ORDER type=move`、冲锋 `RTS_ORDER type=Charge`、暂停/继续 `RTS_TIME mode=pause/resume`、快进 `fast-on/fast-off` 均实际执行过；同时日志出现一次 `RTS_TIME_ERROR ArgumentOutOfRangeException`：原版 `Mission.RemoveTimeSpeedRequest` 在请求 ID 不存在时会 `RemoveAt(-1)` 抛异常（原版 1.4.8 的这个方法没有判断 `index != -1`），v0.2.19 在开启慢速前无条件调用它导致异常并中断"关闭快进→开启慢速"流程；v0.2.20 已改为只移除本模组确认添加过的请求，不再在添加前移除。

## 1. 根因与实现要点

### 1.1 常驻 HUD / 兵牌（解决"空荡荡没有提示" + 常驻兵牌）

- 旧版只调用 `MessageManager.DisplayMessage/MultilineMessage` 显示瞬时提示，几秒即淡出/被原版提示顶掉，且没有常驻界面。
- v0.2.20 复用 UIExtenderEx 3.0.3（与飞鸽传书同一实例，注册在 `RemoteTalkUi.TryRegister`，额外记录 `RTS_HUD_UI_READY`）：
  - 新增 `FbsRtsHudMixin : BaseViewModelMixin<MissionFormationMarkerVM>`（`[ViewModelMixin]`，`Fbs` 前缀全部属性）：在 `MissionFormationMarkerVM` 构造时挂接（日志 `RTS_HUD_MIXIN_ATTACHED`），暴露 `FbsRtsHudVisible`、`FbsRtsCards`、`FbsRtsHintLine1..5`、`FbsRtsStatusText` 8 个 `DataSourceProperty`；静态 `Current` 由 `RtsCameraBehavior.OnMissionTick` 每帧调用 `RtsHud.Update(mission, true, timeStatus)` 推送当前己方编队、选中状态与时间流速。
  - 新增 `FbsRtsHudCardVM : ViewModel`（5 个 `DataSourceProperty`：`FbsCardFormationClass`、`FbsCardLabel`、`FbsCardKey`、`FbsCardCount`、`FbsCardSelected`）：按 `Formation.RepresentativeClass` 映射 0 步/1 远/2 骑/3 骑射图标（4 散兵→远程、6/7 轻/重骑→骑兵），标签用 `RtsCommandMath.FormationLabel`（步兵/远程/骑兵/骑射/散兵/重步兵/轻骑兵/重骑兵），快捷键 = 编队序号+1，人数 = `Formation.CountOfUnits`，选中 = `OrderController.IsFormationListening`。
  - 新增 `FbsRtsHudPrefabExtension`：`[PrefabExtension("FormationMarker", "descendant::Widget[@DataSource='{Targets}']")]`，`InsertType.Append` 注入原版始终加载的 `FormationMarker` 影片：
    - 顶部居中 `ListPanel DataSource="{FbsRtsCards}"`，卡片 `112×162`，复用原版 `Order.Card.Background.Melee`、`Order.Card.Highlight.Melee`（选中高亮）、`OrderFormationClassVisualBrushWidget`（`Brush="Order.Troop.Icon"`，`FormationClassValue="@FbsCardFormationClass"`）、`Order.Troop.CountText`、`Order.Item.ShortcutText`，显示图标/人数/兵种名/序号；
    - 左下方常驻 960×164 半透明面板（`BlankWhiteSquare_9` + `#0B1018C8`），五行 `NameMarker.TextBrush` 操作提示 + 一行 `Order.Troop.CountText` 状态（时间/已选编队人数）；提示含 F10/WASD/右键拖动/QE/滚轮/空格/Z/Shift、Backspace/F1-F9 原版指挥、1-8(Ctrl)/0、右键移动/冲锋、G 接管、T/[/]/= 时间键；
    - 所有节点 `DoNotAcceptEvents="true"`，`UIContext` 命中测试直接穿过，不挡镜头/场景/原版 UI 点击；
    - 若 HUD 未挂接（如用户隐藏 Battle UI 导致 FormationMarker 影片未创建），`UpdateHud` 每 10 秒回退调用一次 `MessageManager` 提示，避免完全无提示；日志 `RTS_HUD_UPDATE_ERROR`（异常）。

### 1.2 滚轮缩放修复（解决"一动就飞远"）

- 原版 `Input.DeltaMouseScroll` 是原始滚轮单位（一格 ±120，见 `MissionScreen` 用 `* (1/120)` 处理相机缩放）；v0.2.19 把 `scroll * 10` 直接当距离，一格 120→1200 米，瞬间夹到 10/260。
- v0.2.20：`RtsCameraMath.ScrollNotch = 120f`，`DistanceAfterScroll(distance, scroll) = ClampDistance(distance - (scroll / 120) * 10)`；一格 10 米（38→28），半格 5 米（38→33），小触摸板增量按比例平滑缩放。

### 1.3 键位冲突修复

- 原版 `GenericCampaignPanelsGameKeyCategory` 在任务中仍注册在 SceneLayer：`C`=角色界面、`P`=部队界面、`V`=美容、`B`=旗帜面板；在 AI 代管主角时按这些键会由原版弹出"目前无法访问角色/部队界面"。
- v0.2.20 移除本模组旧自定义指令键 `C/H/F/V/B` 与 `P`/`\`；时间键改为 **T** 暂停、**[** 慢速、**]** 快进、**=** 恢复（均不与任务/面板/战斗热键冲突）；保留 `G` 手动接管、`Delete` 取消选择、右键快速移动/敌军集中冲锋、左键世界选编队；`Backspace/F1-F9/0-8(数字选编队，Ctrl 加选，0 全选)/鼠标` 全部交给原版 `MissionOrderUIHandler`（与正常模式一致），不再双重处理。

### 1.4 原版指挥界面接入（解决"正常模式下那样的指挥系统"）

- 原版 `MissionOrderVM.CheckCanBeOpened` 在 `Agent.Main == null` 或 `!Agent.Main.IsPlayerControlled` 时拒绝打开并显示"我现在无法下达命令。"——RTS 自由视角期间主角 `Controller=AI`，因此 F1-F9/Backspace 无法打开原版指挥界面；v0.2.19 的自定义快捷键无法替代原版完整指挥系统。
- **兼容性关键**：衣谷自己用 `[HarmonyPatch]` 的 `BattleDuelPatch.CheckCanBeOpened` 补丁了 `MissionOrderVM.CheckCanBeOpened`；其 `HarmonyTargetGuard` 会摘除任何挂在该方法上的外部非 observer 补丁，所以不能直接补丁 `CheckCanBeOpened`。
- v0.2.20 新增 `RtsOrderUiPatch.TryInstall(Harmony)`（失败开放，日志 `RTS_ORDER_UI_PATCH_OK harmony=.. target=Agent.get_IsPlayerControlled,MissionOrderVM.OpenToggleOrder,Update,TrySelectOrderSet,OnTroopFormationSelected,OnTroopHighlightSelection protected_targets_untouched=MissionOrderVM.CheckCanBeOpened` / `RTS_ORDER_UI_PATCH_FAILED`）：
  - 在 `Agent.get_IsPlayerControlled` 加前缀 `IsPlayerControlledPrefix(Agent, ref bool)`，仅当 `RuntimeState.RtsOrderUiPatched` 且 `RtsCameraBehavior.IsRtsViewActive` 且 `_orderUiScopeDepth > 0` 且 `Agent == Mission.Current.MainAgent` 时把结果临时设为 true（其它时刻完全走原版）；异常 fail-open 并记 `RTS_ORDER_UI_PREFIX_ERROR`。
  - 在 5 个调用 `CheckCanBeOpened` 的 `MissionOrderVM` 入口（`OpenToggleOrder(bool,bool)`、`Update()`、`TrySelectOrderSet(OrderSetVM)`、`OnTroopFormationSelected(int)`、`OnTroopHighlightSelection(bool)`）各加 `EnterOrderUiScope` 前缀 / `ExitOrderUiScope` 后缀（作用域计数，`ResetScope` 每帧兜底清零）；仅在这些方法执行期间让原版 `CheckCanBeOpened` 认为 AI 主角仍被玩家控制，从而原版指挥界面可打开/保持/选编队/执行命令，同时角色继续由 AI 战斗。
  - 上述目标均不在衣谷 `HarmonyTargetGuard` 保护面内（已核对 YiGu 反编译：其 `MissionOrderVM` 仅补丁 `CheckCanBeOpened`，对 `Agent` 仅补丁 `TryToWieldWeaponInSlot`/`InitializeSpawnEquipment`/`MakeVoice`/`SetScriptedPosition*` 等；`get_IsPlayerControlled` 与 `MissionOrderVM.Update/OpenToggleOrder/...` 均未被衣谷补丁，守卫不会摘除）。
  - `RtsOrderUi` 反射桥：找到原版 `MissionGauntletSingleplayerOrderUIHandler` 的 `_gauntletLayer`，在 RTS 激活且 `mission.IsOrderMenuOpen` 时调用 `InputRestrictions.SetInputRestrictions(true, InputUsageMask.All)` 让可见鼠标可直接点原版兵牌/命令按钮（离开/关闭时恢复 `ResetInputRestrictions`）；`Disable` 时调用 `RtsOrderUi.Close`（`MissionOrderVM.TryCloseToggleOrder(false)`）干净关闭原版指挥界面；异常记 `RTS_ORDER_UI_SYNC_ERROR` / `RTS_ORDER_UI_CLOSE_ERROR`。
- 原版指挥界面打开时，本模组 `UpdateInput` 继续早退（镜头/自定义命令暂停响应），右键关闭/左键地面拖动/OrderTroopPlacer 旗帜/阵型预览/数字键选编队均按原版逻辑运行；常驻 HUD 兵牌仍显示在顶部；`RtsOrderUiPatch` 的 5 个包装保证 `MissionOrderVM.Update` 每帧检查不把界面关掉，只有原版正常执行命令/关闭时才关闭。
- 衣谷守卫兼容性：补丁不触碰 `CheckCanBeOpened`；若实机 `ModConflict.log` 显示摘除本模组补丁或 `RTS_ORDER_UI_PREFIX_ERROR`，需按日志回退。

## 2. 改动清单（相对 v0.2.19 / 提交 `aa54505`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RtsHud.cs` | 新增：`FbsRtsHudCardVM`、`FbsRtsHudMixin`、`FbsRtsHudPrefabExtension`、`RtsHud`、`RtsOrderUiPatch`、`RtsOrderUi`。 |
| `FreeBattleSize/src/RtsCamera.cs` | 滚轮 120/格修复；时间键 T/[/]/=；移除冲突指令键；HUD 推送与每 10 秒回退提示；原版指挥界面作用域/输入限制/关闭钩子；`IsRtsViewActive` 静态状态；`ToggleSlowMotion` 不再无条件 `RemoveTimeSpeedRequest`。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本 `yigupluspatch/0.2.20-rts-vanilla-orders`；`RtsOrderUiPatched` 状态；`RtsOrderUiPatch.TryInstall` 安装；默认配置头 0.2.20 与新 RTS 注释块。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | RTS MCM 提示更新为原版指挥/常驻兵牌/T 键说明。 |
| `FreeBattleSize/src/RemoteTalk.cs` | UIExtenderEx 注册时追加 `RTS_HUD_UI_READY movie=FormationMarker anchor=Targets mixin=MissionFormationMarkerVM cards=FbsRtsCards` 日志（共用同一实例）。 |
| `FreeBattleSize/build.ps1` | 编译 `src\RtsHud.cs`。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.20；新 RTS 注释块（8 行）。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本/头注释/滚轮断言更新；新增 47 项 v0.2.20 断言。 |
| `FreeBattleSize/README.md` | 状态、用法、配置、日志、已知边界、历史、测试结果更新。 |
| `docs/superpowers/evidence/free-battle-size/22-rts-vanilla-orders-hud-v0.2.20-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/free-battle-size/raw/v0.2.20-offline-tests.log` | 原始测试日志（54797 字节，SHA-256 `02A3447CE9C54144A8B4946184CA5F85C8FE1EB5C91CB0E8231E6499B515E6B3`）。 |

## 3. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.20-rts-vanilla-orders -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=883 failed=0`（exit 0）。原始日志：54797 字节，SHA-256 `02A3447CE9C54144A8B4946184CA5F85C8FE1EB5C91CB0E8231E6499B515E6B3`。
- 相对 v0.2.19 的 836 项新增 47 项：
  - 滚轮：`DistanceAfterScroll(38,120)=28`、`(38,60)=33`、`(38,12000)=10`、`(38,-12000)=260`（4 条替换原 3 条，净 +1）。
  - `RuntimeState.RtsOrderUiPatched`；`RtsOrderUiPatch/RtsOrderUi/FbsRtsHudMixin/FbsRtsHudCardVM/FbsRtsHudPrefabExtension` 类型存在。
  - `RtsOrderUiPatch.TryInstall(Harmony)` 签名/返回 true/写标志/日志；真实 Harmony 2.4.2 在 `Agent.get_IsPlayerControlled` 恰装 1 个 `IsPlayerControlledPrefix`；在 YiGu 已补丁的 `MissionOrderVM.CheckCanBeOpened` 上零本模组 prefix/postfix；`OpenToggleOrder`/`Update`/`TrySelectOrderSet`/`OnTroopFormationSelected`/`OnTroopHighlightSelection` 各恰装 1 个 `EnterOrderUiScope` 前缀 + 1 个 `ExitOrderUiScope` 后缀。
  - `IsPlayerControlledPrefix(Agent, ref bool)` 签名与空对象 fail-open；`ResetScope` 离线可调用；`RtsOrderUi.Update/Close(null)` 惰性不报错。
  - `FbsRtsHudCardVM` 派生 `ViewModel` + 5 个 `FbsCard*` DataSource 属性；`FbsRtsHudMixin` 1 个 `ViewModelMixinAttribute` + 8 个 `FbsRts*` DataSource 属性 + 静态 `Current`。
  - HUD prefab：1 个 `PrefabExtensionAttribute`（movie=`FormationMarker`，XPath 锚定 `Widget[@DataSource='{Targets}']`）、`InsertType.Append`、`GetPrefabExtension` 返回 `Widget Id=FbsRtsHud`、`IsVisible=@FbsRtsHudVisible` + `DoNotAcceptEvents=true`、`ListPanel DataSource={FbsRtsCards}`、`OrderFormationClassVisualBrushWidget`（`FormationClassValue=@FbsCardFormationClass`、`Brush=Order.Troop.Icon`）、人数/类型标签/快捷键/选中高亮绑定、五行提示与状态绑定、XML 中所有 `@Fbs` 绑定均能在 mixin/card DataSource 中找到。
  - 原版 `Modules\Native\GUI\Prefabs\Mission\FormationMarker.xml` 中锚点唯一；`OrderFormationClassVisualBrushWidget` 类型在游戏 Widgets 程序集存在。
  - 原有 836 项回归全过（版本/头注释断言随 0.2.20 更新、MCM 提示/默认配置 RTS 注释断言更新）。
- **未验证**：离线测试无法启动游戏，未实机验证 HUD prefab 注入渲染/分辨率布局/mixin 挂接、原版指挥界面作用域补丁在真实打开/点击/拖动/关闭/阵亡换将流程中的表现、衣谷 `HarmonyTargetGuard` 实际摘除数是否为 0、`T/[ /]/=` 与其它模组键位是否冲突、滚轮一格 10 米手感等。

## 4. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.20-rts-vanilla-orders`
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.20） | 1072 | `A9A24680FF5104263E2694F0E610A03DCCB78A4FA57345E70EC001017E211871` |
| `config.txt`（默认值 + v0.2.20 RTS 注释块） | 3148 | `C5AEE17C6CB56A4548ECA653586FBDDED24A1CC4A457F08242C65C210CD8A719` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 143360 | `59E33514D09C014ACA02F6DF471D98A2AE0FFABC019E341AEB0B9C95A82A2A6E` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，**未部署**） | 105255 | `553E2C1B7667505D3FC1E92661F4ED70CABB15AE9606475846D37538E3651943` |
| `build-manifest.json` | 726 | `AA3F19F4C7FF4DAF786C2FFE48F3DEA43BB2CBCF0296375B682BB4EA3A6C15DB` |

- **Native DLL 未替换**（原生源码未改，保留 `9BF2...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0220.ps1`：断言安装前 v0.2.19 代码/用户当前配置哈希（用户已通过 MCM 将 `target_battle_size` 从 4000 改为 3200，故 config 期望哈希 `2085C12E...`）→ 全目录备份 → 配置头 0.2.19→0.2.20 + 旧 7 行 RTS 注释块→新 8 行块（逐行过滤校验其它所有键/用户值不变，并硬断言 `target_battle_size=3200` 保留）→ 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变；进程检查含 `TaleWorlds.MountAndBlade.Launcher`。日志 `D:\dsh-work\FreeBattleSize-research\deploy-v0220.log`。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.20-rts-vanilla-orders-20261226\yiguPlusPatch`（`BACKUP_OK files=12 bytes=4458732`，逐文件一致；备份 config 为部署前用户改动后的 `2085C12E...`）。
- 已安装文件实测哈希（与 `install-manifest.json` 一致）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.20） | 1072 | `A9A24680FF5104263E2694F0E610A03DCCB78A4FA57345E70EC001017E211871` |
| `config.txt`（用户值全保留：target 3200/siege 2000/riding 330/slots 4800 + 新注释块） | 3104 | `F2A0C178EB8D86BA1756E3AB8C4837FDEC2812330F8A81CB936C30AAFFCE8ED8` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 143360 | `59E33514D09C014ACA02F6DF471D98A2AE0FFABC019E341AEB0B9C95A82A2A6E` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 726 | `AA3F19F4C7FF4DAF786C2FFE48F3DEA43BB2CBCF0296375B682BB4EA3A6C15DB` |
| `README.md` | 91219 | `1DD7DB0808D7CECFCC9BE3B9933C28EB7367470D03520A8633A8DC2D694390A1` |
| `install-manifest.json` | 1118 | `54709E294BA45EB0FF03BD6FA82412D640B55443F89E53DC88B5AED54CD32CA9` |

- 配置关键值核对：`enabled=true`、`target_battle_size=3200`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留；仅头注释与 RTS 注释块按预期更新。
- 部署前后 5 个 `logs\*.log` 文件路径/字节/SHA-256 全部一致（含用户实机试玩后的 `runtime.log` 4120707 字节 / `EBF01DFF293CC81E05581DD7741033942F632862F210727143EA19E613E48A1F`），用户日志未被触碰。

## 5. 复测建议与判据

- 进入部署结束的野战按 **F10**：应立即看到顶部常驻兵牌（类型图标/人数/序号/选中高亮）与左下方五行提示/状态；日志有 `RTS_CAMERA_ON ... mouse_layer=true`、`RTS_HUD_UI_READY`、`RTS_HUD_MIXIN_ATTACHED`、`RTS_ORDER_UI_PATCH_OK`。
- 滚轮：一格应约 38→28，不再瞬间到 260/10；`空格/Z` 仍为连续调高/调低。
- 指挥：按 **Backspace** 或 **F1–F9** 应打开原版指挥界面（带原版兵牌/命令栏/地面旗帜预览），鼠标可点兵牌和命令按钮，1-8/Ctrl/0 选择编队，左键拖动地面放置命令，右键关闭；按 T/[/]/= 测暂停/慢速/快进/正常，不应再出现 `RTS_TIME_ERROR`，退出 F10 自动复位。
- 旧键 C/P/V/B/H/F 不再承担本模组功能；若按 C/P 等仍会被原版提示无法访问界面（这是原版按键，本模组已不再使用/提示）。
- 判据/回报：
  - 看不到 HUD：回报 `RTS_HUD_UI_READY`、`RTS_HUD_MIXIN_ATTACHED`、`RTS_HUD_UPDATE_ERROR` 行（无 MIXIN_ATTACHED 说明 mixin 未挂接）。
  - 原版指挥界面打不开或报"无法下达命令"：回报 `RTS_ORDER_UI_PATCH_OK`、`RTS_ORDER_UI_PREFIX_ERROR`、`RTS_ORDER_UI_SYNC_ERROR`、`RTS_ORDER_UI_CLOSE_ERROR`，并检查衣谷 `ModConflict.log` 是否摘除了本模组补丁。
  - 兵牌/提示遮挡、字号、布局或点击问题请截图反馈；`RTS_HUD_UPDATE_ERROR`/`RTS_MOUSE_LAYER_ERROR` 请回报整行。
- 回滚：MCM 关闭 `RTS 自由视角与指挥` 或 `rts_camera_enabled=false` 并重启（关闭 F10、HUD、指挥界面补丁作用域、接管与时间键）；整版本回滚恢复 `backups\FreeBattleSize-before-v0.2.20-rts-vanilla-orders-20261226\yiguPlusPatch`（保留用户 config 3200），或从提交 `aa54505` 重新构建 v0.2.19。
