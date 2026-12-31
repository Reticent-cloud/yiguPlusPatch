# yiguPlusPatch v0.3.3 RTS 左键点击己方已选编队附近可移动：离线契约测试与部署

- 日期：2026-12-31
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.3.2（提交 `b146a4c`，已部署；用户已实机进入 v0.3.2，日志验证 `RTS_CLEANUP` 清理生效，见 `08:39:24Z RTS_CLEANUP hud=none markers_removed=603 markers_left=0 meshes_left=0`，且打过 3200 人规模大战）。
- 用户反馈（附截图）：选中编队（截图为远程 390 人）后，如果想把编队调整到**就在他们附近**的位置，左键点击没有反应，只能点击远处空地才能下令移动。

## 1. 根因与实现

- 根因：`RtsCameraBehavior.HandleLeftClick` 先执行拾取：
  1. `PickAgent` 命中友军人类 → 直接 `SelectFormation` 并 `return`；
  2. `PickFormationByScreen` 命中己方编队（头顶图标像素拾取或编队位置屏幕拾取半径）→ 直接 `SelectFormation` 并 `return`；
  3. 只有以上都没命中且已有选中编队时才调用 `PickGround` 下达移动。
  因此选中编队后，点击其密集士兵/头顶图标/附近落入编队拾取半径的地面时，都会走“重新选择编队”分支并返回，无法下达移动；实机 v0.3.2 日志在 `08:38–08:39Z` 可见连续 `RTS_SELECT formation=1 add=false selected=远程(390)` 与少量远处 `RTS_ORDER type=move source=lmb` 交替，正是该分支。
- 修复（v0.3.3）：
  - `HandleLeftClick` 抽出 `bool hasSelection = oc.SelectedFormations.Count > 0`；命中友军士兵或 `PickFormationByScreen` 的己方编队时，新增判断：**未按 Shift/Ctrl（`!add`）且已有选中编队且被点击编队正是已选中编队**（`IsFormationSelected(oc, formation)`：先 `oc.IsFormationListening`，再遍历 `oc.SelectedFormations` 引用兜底）→ 不再重新选择，改为调用 `IssueLeftClickMove(mission, oc, menuWasOpen, "own-agent" | "own-formation")`，按光标下地面点（`PickGround`，优先原版地面投影）下达 `SetOrderWithPosition(OrderType.Move)` 并保持当前正面宽度；指挥界面打开时自动关闭。
  - 抽出 `IssueLeftClickMove(Mission, OrderController, bool menuWasOpen, string trigger)` 复用原左键移动逻辑（清除旧锁定冲锋目标、保持宽度、HUD 提示/Notify、`RTS_ORDER type=move source=lmb x=.. y=.. width=.. menu=.. selected=.. trigger=..`；无地面点记录 `RTS_ORDER_REJECTED reason=no-ground source=lmb trigger=..`）。
  - 保留原有选择语义：点击**其他**友军编队仍切换选择；Shift/Ctrl 仍加选/取消选择；未选编队点空地仍清除选择；右键地面移动/锁定冲锋、左键拖拽改宽不变；`IsFormationSelected` 对空输入返回 false。
  - HUD 第 3 行提示、`ShowHelp` 与 MCM RTS 提示文案同步为“左键点地面/己方已选编队=移动(保持宽度)”。

## 2. 改动清单（相对 v0.3.2 / 提交 `b146a4c`）

| 文件 | 改动 |
|---|---|
| `yiguPlusPatch/src/RtsCamera.cs` | `HandleLeftClick` 对已选中己方编队的士兵/图标/屏幕拾取走左键移动；新增 `IsFormationSelected`、`IssueLeftClickMove`；日志追加 `trigger=own-agent|own-formation|ground`；`ShowHelp` 更新。 |
| `yiguPlusPatch/src/RtsHud.cs` | HUD 第 3 行提示补充“左键点地面/己方已选编队=移动(保持宽度)”。 |
| `yiguPlusPatch/src/FbsMcmSettings.cs` | MCM RTS 提示补充“左键单击地面或己方已选编队”。 |
| `yiguPlusPatch/src/yiguPlusPatchSubModule.cs` | 版本 `yigupluspatch/0.3.3-rts-near-self-move`；默认配置头 0.3.3。 |
| `yiguPlusPatch/module/SubModule.xml` / `config.txt` | v0.3.3；配置头 0.3.3。 |
| `yiguPlusPatch/tests/Test-McmSettings.ps1` | 版本/配置头期望更新；新增 8 项近身左键移动契约断言，总 1015 项；BOM 保持 `EF BB BF`。 |
| `yiguPlusPatch/README.md` | 状态、用法、测试结果与证据链接更新。 |
| `docs/superpowers/evidence/yiguPlusPatch/31-rts-near-self-move-v0.3.3-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/yiguPlusPatch/raw/v0.3.3-offline-tests.log` | 原始测试日志（62662 字节，SHA-256 `D26A9D2A3D81D9DCF1DFE35ED5F617844E9375DE5650365A512A13532FDD9E28`）。 |

## 3. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File yiguPlusPatch\tests\Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.3.3-rts-near-self-move -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=1015 failed=0`（exit 0）。原始日志：62662 字节，SHA-256 `D26A9D2A3D81D9DCF1DFE35ED5F617844E9375DE5650365A512A13532FDD9E28`。测试脚本 BOM 验证 `EF BB BF`。
- 新增断言覆盖：`RtsCameraBehavior.IsFormationSelected(OrderController, Formation)` 存在、签名与空输入 false；`IssueLeftClickMove(Mission, OrderController, bool, string)` 存在与签名；源码中 `HandleLeftClick` 将已选中己方士兵/图标分支路由至 `IssueLeftClickMove` 且 `IsFormationSelected` 同时用于 pickedFormation/ownFormation；`RTS_ORDER` 日志含 `trigger=`；HUD/MCM 提示同步。
- **未验证（离线无法启动游戏）**：实机中选中编队后点击其士兵/头顶图标/附近地面的实际命中与移动结果；点击其他友军编队是否仍正常切换选择；Shift/Ctrl 加选与拖拽改宽是否无回归；以及指挥界面打开时的近身点击移动与自动关闭。

## 4. 构建与部署验证

- staging 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File yiguPlusPatch\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.3.3-rts-near-self-move`
- 仓库默认产物已重建：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File yiguPlusPatch\build.ps1`，`artifacts\yiguPlusPatch\SubModule.xml` 为 `v0.3.3`，配置头 `0.3.3`。
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.3.3） | 1067 | `6C6B4029B8358C6BD254C8F60FAD1AFA90CCFFACB6A72BCC69DE6BABAC3ACEEB` |
| `config.txt`（默认值 + 0.3.3 头） | 3688 | `0D5CEAC9ED1A12CA02F874DEA36CDE01F89D98CEF5333D7106F244F6E5A53284` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.dll` | 173056 | `45549F5F6F7C8CF87A14B3C14D56F0C81E89536CF60E5B92A20D13B26B113771` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.Native.dll`（重编译产物，**未部署**） | 105255 | `1514A955BBE5D3AA67CED00DC864CB6ECF2698A96C0D28DB86BB2A31C54022A9` |
| `build-manifest.json` | 724 | `AD8BC10462F67DE3A17356F49AD4D8F7B8921322633080126DD31E9F6E44E66A` |

- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v033.ps1`（进程检查含 `Bannerlord`/`TaleWorlds.MountAndBlade.Launcher`；断言安装前 v0.3.2 哈希；全目录备份；仅将配置头 `0.3.2` 改为 `0.3.3` 并逐行校验其它行/用户值完全不变，硬断言 `target_battle_size=3200`/`siege_battle_size=2000`/`rts_camera_enabled=true`；拷贝 SubModule.xml/yiguPlusPatch.dll/build-manifest.json/README.md；重写 install-manifest；逐项回读 + logs 逐文件哈希不变）。日志 `D:\dsh-work\FreeBattleSize-research\deploy-v033.log`（`BACKUP_OK files=12 bytes=7868101`、`DEPLOY_OK`）。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.3.3-rts-near-self-move-20261231\yiguPlusPatch`。
- 已安装文件实测哈希（`Modules\yiguPlusPatch`）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.3.3） | 1067 | `6C6B4029B8358C6BD254C8F60FAD1AFA90CCFFACB6A72BCC69DE6BABAC3ACEEB` |
| `config.txt`（用户值全保留 + 0.3.3 头） | 3641 | `A9A03BE1C7658D2C4DD67CC01E4E1DFB584E1B925B055D601D3D35D72B4F08DB` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.dll` | 173056 | `45549F5F6F7C8CF87A14B3C14D56F0C81E89536CF60E5B92A20D13B26B113771` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 724 | `AD8BC10462F67DE3A17356F49AD4D8F7B8921322633080126DD31E9F6E44E66A` |
| `README.md` | 117123 | `1C27C8D79F5851AC7356ADB381872CA5A1BBBD1FBB766189CE22B5B7ADCD4E12` |
| `install-manifest.json` | 1116 | `B217E34F3B3381D4D8D8F1566A0AC2FA82E04E5A26A42095538BF95DB72B4161` |

- 配置关键值核对：`enabled=true`、`target_battle_size=3200`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留，仅配置头行从 0.3.2 改为 0.3.3。
- 部署前后 6 个 `logs\*` 文件路径/字节/SHA-256 全部一致（含用户 v0.3.2 实机日志 `runtime.log` 7447697 字节 / `A96768BB083A470965C7045C7CE1BC22317F6C454CDB6904E324C651EAD9054C`），用户日志未被触碰。

## 5. 实机验证建议与回滚

- 进入野战按 F10，选中一个编队（例如截图中的远程编队）：
  - 直接**左键单击该编队士兵身上/密集阵型内部/头顶图标/紧挨阵型的附近地面**：应下达移动并保持当前宽度，HUD 顶部显示“移动站位: (x, y)（保持宽度 X.Xm）-> 编队”，日志出现 `RTS_ORDER type=move source=lmb ... trigger=own-agent|own-formation`（点远处空地仍为 `trigger=ground`）；
  - 若原版指挥界面开着，移动后应自动关闭界面；
  - 点击**其他**友军编队仍应切换选择（日志 `RTS_SELECT formation=...`）；按住 Shift/Ctrl 点击已选编队仍应加选/取消选择；
  - 左键按住拖拽仍应改宽度（`RTS_ORDER type=move_line`），右键移动/锁定冲锋不变。
- 若点击己方已选编队仍然无移动：请回报 `runtime.log` 中对应时间的 `RTS_SELECT formation=` / `RTS_ORDER type=move source=lmb ... trigger=` / `RTS_ORDER_REJECTED reason=no-ground ... trigger=` 行，以及点击位置是否命中了头顶图标、士兵还是空地。
- 回滚：恢复 `backups\FreeBattleSize-before-v0.3.3-rts-near-self-move-20261231\yiguPlusPatch`（保留用户配置与日志），或从提交 `b146a4c` 重新构建 v0.3.2。
