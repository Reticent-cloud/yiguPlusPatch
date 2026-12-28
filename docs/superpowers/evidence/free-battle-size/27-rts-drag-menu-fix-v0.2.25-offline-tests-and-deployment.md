# yiguPlusPatch v0.2.25 RTS 左键拖拽调站位/宽度失效修复：离线契约测试与部署

- 日期：2026-12-27
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.24（提交 `aeb7365`，已部署并被用户实机试玩）。
- 用户 v0.2.24 实机反馈：左键拖拽调整部队站位方框的功能没生效。

## 1. 日志证据与根因

- `Modules\yiguPlusPatch\logs\runtime.log` 中 v0.2.23（pid 4264）与 v0.2.24（pid 17292）两段长会话共约 2 小时：
  - 有大量 `RTS_SELECT formation=...`、`RTS_ORDER type=charge_target ...`、`RTS_CAMERA_ON/OFF`、`RTS_TIME` 记录；
  - **完全没有** `RTS_ORDER type=move_line`、`RTS_DRAG_*`、`RTS_ORDER_REJECTED reason=drag-*`，也无 `RTS_ORDER type=move`（右键地面移动）记录，说明拖拽/移动代码路径从未被执行，而不是执行后被引擎拒绝。
- 根因（代码路径）：v0.2.23/24 的左键状态机放在 `RtsCameraBehavior.UpdateInput` 的“指挥界面未打开”分支；`UpdateInput` 的入口是

  ```csharp
  if (MBCommon.IsPaused || mission.IsOrderMenuOpen || mission.IsTransferMenuOpen || TWInput.IsGamepadActive)
  {
      ...只处理右键锁定冲锋...
      ResetMouseInput();
      return;
  }
  ```

  而用 **1-8 数字键或点击原版指挥界面兵牌** 选编队时，原版 `MissionOrderVM.OnTroopFormationSelected` 会执行 `TryCloseToggleOrder(); OpenToggleOrder()`（`MissionOrderVM.cs` 反编译 970–984 行），即**选完编队立刻重新打开原版指挥界面**。用户拖拽时 `IsOrderMenuOpen` 为真，`UpdateInput` 直接 `ResetMouseInput()` 返回，左键拖拽分支永远不可达；这与日志中“有选编队、有锁定冲锋、零 move_line”完全吻合。
- 次要问题：
  1. v0.2.23/24 释放判定用 `IsKeyDown` 的反相，边沿语义在部分输入帧上不可靠；
  2. 起点/终点取地面用手写 `ScreenPointToWorldRay + RayCastForClosestEntityOrTerrain`，在 RTS 自定义相机与原版指挥界面并存时不如原版 `MissionScreen.GetProjectedMousePositionOnGround`（`OrderFlag.GetFlagPosition` 同款路径）可靠；
  3. 指挥界面打开时原版 `OrderTroopPlacer` 也在活动，可能与我们的拖拽重复/冲突。

## 2. 修复实现（v0.2.25）

- **抽公共左键处理**：新增 `RtsCameraBehavior.HandleLeftMouseInput(Mission, bool allowDrag, bool allowClick)`（按下记录起点/松开判定改用 `IsKeyReleased`，按住判定 `IsKeyDown || IsKeyPressed || GetKeyState > 0.5` 三重兜底），供“指挥界面关闭”和“指挥界面打开”两个分支共用。
- **指挥界面打开时也允许地面左键拖拽**：
  - `UpdateInput` 的界面打开分支不再无条件 `ResetMouseInput()`，改为右键锁定冲锋 + `HandleLeftMouseInput(mission, !overUi, false)`；
  - `overUi = RtsOrderUi.IsPointerOverOrderUi(mission)`（用原版 `GauntletLayer.IsHitThisFrame`/`EventManager.AnyWidgetsAt` 判定光标是否压在兵牌/命令按钮等 UI 控件上），压在 UI 上时不抢拖拽，交给原版 UI；
  - 拖拽成功后自动 `RtsOrderUi.Close(mission)` 关闭原版指挥界面，HUD 顶部显示“拖拽站位: 宽 …”提示。
- **地面点取样改用原版投影**：`PickGround` 优先调用 `MissionScreen.GetProjectedMousePositionOnGround(out ground, out normal, (BodyFlags)67108864, true)`（与原版 `OrderFlag.GetFlagPosition` 相同的 SceneView 投影，跟随 RTS 自定义相机与实时鼠标位置），失败再退回原来的 `ScreenPointToWorldRay + RayCastForClosestEntityOrTerrain` 与地形步进兜底。
- **避免原版 `OrderTroopPlacer` 双重指令**：`RtsOrderUi.Update` 在 RTS 激活且指挥界面打开时把 `OrderTroopPlacer.SuspendTroopPlacer` 置真（其公开 setter），地面拖拽由本模组单一负责。
- **诊断日志**（帮助复测定位）：
  - `RTS_DRAG_START start_x=.. start_y=.. selected=.. menu=open|closed`：拖拽越过 6px 阈值时记录；
  - `RTS_ORDER type=move_line width=.. applied_width=.. start_x=.. start_y=.. end_x=.. end_y=.. menu=open|closed selected=..`：下达成功；
  - 失败原因：`RTS_ORDER_REJECTED reason=drag-no-ground|drag-no-selection|drag-too-short`。
- 其它：`FinishLeftDrag` 过短拖拽不再误触 `HandleLeftClick` 清选中（指挥界面打开时直接忽略）。

## 3. 改动清单（相对 v0.2.24 / 提交 `aeb7365`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RtsCamera.cs` | `UpdateInput` 指挥界面打开分支支持左键拖拽；新增 `HandleLeftMouseInput`；`PickGround` 优先 `MissionScreen.GetProjectedMousePositionOnGround`；`FinishLeftDrag` 拒绝原因日志/`menu=` 字段/成功后关闭指挥界面；`RTS_DRAG_START` 日志。 |
| `FreeBattleSize/src/RtsHud.cs` | 新增 `RtsOrderUi.IsPointerOverOrderUi(Mission)`；RTS 激活且指挥界面打开时 `OrderTroopPlacer.SuspendTroopPlacer = true`；`using TaleWorlds.MountAndBlade.View.MissionViews.Order`。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本 `yigupluspatch/0.2.25-rts-drag-menu-fix`；默认配置头 0.2.25。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.25；0.2.25 配置头（其余注释/用户值不变）。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本/配置头更新；新增 `IsPointerOverOrderUi` 签名/空任务惰性、`HandleLeftMouseInput` 签名、`OrderTroopPlacer.SuspendTroopPlacer` setter 三项断言；BOM 保持 `EF BB BF`。 |
| `FreeBattleSize/README.md` | 顶部状态、RTS 用法、测试结果更新。 |
| `docs/superpowers/evidence/free-battle-size/27-rts-drag-menu-fix-v0.2.25-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/free-battle-size/raw/v0.2.25-offline-tests.log` | 原始测试日志（60992 字节，SHA-256 `35F719D6FA99D3F5755F9B9C2757D9FD4BA5EE51ADBDB7B6160EF9B0971753D0`）。 |

## 4. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.25-rts-drag-menu-fix -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=991 failed=0`（exit 0）。原始日志：60992 字节，SHA-256 `35F719D6FA99D3F5755F9B9C2757D9FD4BA5EE51ADBDB7B6160EF9B0971753D0`。测试脚本 BOM 验证 `EF BB BF`。
- 相对 v0.2.24 的 984 项新增 7 项：`RtsOrderUi.IsPointerOverOrderUi(Mission):bool` 存在/签名/空任务 false、`RtsCameraBehavior.HandleLeftMouseInput(Mission,bool,bool)` 存在/签名、原版 `OrderTroopPlacer.SuspendTroopPlacer` 有公开 setter、方法列表加入 `HandleLeftMouseInput`；原有 984 项回归全过。
- **未验证（离线无法启动游戏）**：
  - 指挥界面打开时地面拖拽的实机手感、`IsPointerOverOrderUi` 对原版 OrderBar/Radial 两种布局（`BannerlordConfig.OrderType`）的命中判定是否准确（若有 UI 误抢/误拖请截图反馈）；
  - `MissionScreen.GetProjectedMousePositionOnGround` 在不同地形/城墙/水面/超远相机下的命中精度；
  - 按住判定三重兜底在手柄/键鼠切换、暂停恢复、快进多 tick 去重下的稳定性；
  - `OrderTroopPlacer.SuspendTroopPlacer` 抑制是否影响原版指挥界面其它交互（兵牌/命令按钮/右键关闭）。

## 5. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.25-rts-drag-menu-fix`
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.25） | 1072 | `F4B0E2C7EF5301315E7EFCE225F33CB31436A5A000A60AB6A44D570DAB4561DA` |
| `config.txt`（默认值 + 0.2.25 头） | 3611 | `35931465754D68D67B543CE223CB4157047BA8F029B8C758522DC00C24DFC0C2` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 169472 | `BDBCFD012A5053D2300EADCF0449A53D85A52FBFFB77540EEEA9C1EBB250B172` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，**未部署**） | 105255 | `EAB6232D4A005887D4D044EE9A7EF83DACCF7A20D783BEA1AD2D9A981B8D8A04` |
| `build-manifest.json` | 726 | `16F77FB02BA2A9E860736702A3AA4555964B2CE7001013FF694068FAF0CDEF21` |

- **Native DLL 未替换**（保留 `9BF2C4AD...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0225.ps1`（进程检查含 `Bannerlord`/`TaleWorlds.MountAndBlade.Launcher`；断言安装前 v0.2.24 哈希；备份后仅替换配置头并硬断言 `target_battle_size=3200`/`rts_camera_enabled=true` 保留；拷贝 4 文件；重写 install-manifest；逐项回读 + logs 逐文件哈希不变）。日志 `D:\dsh-work\FreeBattleSize-research\deploy-v0225.log`（`BACKUP_OK files=12 bytes=6523208`、`DEPLOY_OK`）。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.25-rts-drag-menu-fix-20261227\yiguPlusPatch`。
- 已安装文件实测哈希：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.25） | 1072 | `F4B0E2C7EF5301315E7EFCE225F33CB31436A5A000A60AB6A44D570DAB4561DA` |
| `config.txt`（用户值全保留：target 3200/siege 2000/riding 330/slots 4800 + 0.2.25 头） | 3564 | `76687F93A7D9EAE0789098EBC33F1B716052DF5496006BAEF37F133FE0FECD96` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 169472 | `BDBCFD012A5053D2300EADCF0449A53D85A52FBFFB77540EEEA9C1EBB250B172` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 726 | `16F77FB02BA2A9E860736702A3AA4555964B2CE7001013FF694068FAF0CDEF21` |
| `README.md` | 112660 | `76EE94C6808620ADE2CB6B936B42C350B70D01407DA5F1956BE7C673BA41B39A` |
| `install-manifest.json` | 1118 | `C3F48430763C32072AD3F6DEC9C4D2C0F69ABDF83AF6DF69B147A1E764DBB202` |

- 配置关键值核对：`enabled=true`、`target_battle_size=3200`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留。
- 部署前后 6 个 `logs\*` 文件路径/字节/SHA-256 全部一致（含用户最新试玩日志 `runtime.log` 6111806 字节 / `F6864212722DA9ECCA492C1DC4579141444F932F0B0C0125FA2F44FF501A5815`），用户日志未被触碰。

## 6. 复测建议与判据

- 进入野战按 F10，选中编队后（无论指挥界面开着还是关着）在地面按住左键拖出一条线再松开：
  - 应出现青色预览线 + HUD 顶部“拖拽站位: 宽 X.Xm（松开左键下达…）”；
  - 松开后编队移动到拖拽线中点、正面宽度=拖拽长度、朝向垂直拖拽线，日志出现 `RTS_DRAG_START ... menu=...` 与 `RTS_ORDER type=move_line width=.. applied_width=.. menu=...`；
  - 指挥界面开着时拖拽成功后界面应自动关闭；只是点击（未拖动）仍保持原选中/取消选择行为。
- 若仍无效，请回报 `runtime.log` 中 `RTS_DRAG_START`/`RTS_ORDER type=move_line`/`RTS_ORDER_REJECTED reason=drag-*` 三类行（有 `RTS_DRAG_START` 但无 `move_line` 说明释放/下达环节有问题；完全无 `RTS_DRAG_START` 说明按下仍未进入处理）以及当时指挥界面是否打开。
- 回滚：恢复 `backups\FreeBattleSize-before-v0.2.25-rts-drag-menu-fix-20261227\yiguPlusPatch`（保留用户 config），或从提交 `aeb7365` 重新构建 v0.2.24。
