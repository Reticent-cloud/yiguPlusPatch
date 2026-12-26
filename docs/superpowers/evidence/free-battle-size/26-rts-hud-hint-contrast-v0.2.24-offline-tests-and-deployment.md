# yiguPlusPatch v0.2.24 RTS HUD 左下角提示文字对比度修复：离线契约测试与部署

- 日期：2026-12-27
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.23（提交 `26a3614`，已部署并被用户实机试玩；用户反馈截图见对话附件，截图显示左下角五行 RTS 操作提示文字几乎呈黑色、难以辨认，而下方状态行“时间: 正常 | 已选: 散兵(133) | 锁定目标: 无”为亮白色）。
- 用户 v0.2.23 实机反馈：左下角提示文字太黑。

## 1. 根因与实现要点

- 根因：v0.2.20 起注入 `FormationMarker` 的 `FbsRtsHud` 预置件中，左下角五行常驻操作提示（`FbsRtsHintLine1..5`）使用 `Brush="NameMarker.TextBrush"`，该 Brush 在原版 `FormationMarker` 影片中是深色文字样式；同一 HUD 中的状态行（`FbsRtsStatusText`）使用 `Brush="Order.Troop.CountText"`（亮白色高对比文字，带描边/阴影），因此在战斗背景上提示行发黑、状态行清晰。
- 修复（`FreeBattleSize/src/RtsHud.cs` 的 `FbsRtsHudPrefabExtension.BuildNode`）：
  - 五行提示 `TextWidget` 的 Brush 全部从 `NameMarker.TextBrush` 改为 `Order.Troop.CountText`，字号保持 17，`DoNotAcceptEvents="true"` 不变；
  - 顶部 `FbsRtsAlertText`（30px）与状态行仍为 `Order.Troop.CountText`，整个 HUD 文字风格统一、对比度足够；
  - 不改任何布局尺寸/间距/事件穿透，不改变 RTS 功能逻辑。
- 离线测试（`FreeBattleSize/tests/Test-McmSettings.ps1`）：新增 1 项断言，读取 HUD 预置件 XML 并检查五行 `FbsRtsHintLine1..5` 节点的 `Brush` 属性均为 `Order.Troop.CountText`；其余 983 项回归全过。

## 2. 改动清单（相对 v0.2.23 / 提交 `26a3614`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RtsHud.cs` | HUD 预置件五行 `FbsRtsHintLine1..5` 的 Brush 由 `NameMarker.TextBrush` 改为 `Order.Troop.CountText`（字号 17 不变）。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本 `yigupluspatch/0.2.24-rts-hud-hint-contrast`；默认配置头 0.2.24。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.24；0.2.24 配置头（RTS 注释块与 v0.2.23 相同）。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本/配置头期望更新为 0.2.24；新增五行提示亮色 Brush 断言；BOM 保持 `EF BB BF`。 |
| `FreeBattleSize/README.md` | 顶部状态、测试结果、离线证据链接更新。 |
| `docs/superpowers/evidence/free-battle-size/26-rts-hud-hint-contrast-v0.2.24-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/free-battle-size/raw/v0.2.24-offline-tests.log` | 原始测试日志（60549 字节，SHA-256 `1A53C1CD7254E1C0A5CE6677A0FAECFD3910CC74568B0A32DEF2204760AD4640`）。 |

## 3. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.24-rts-hud-hint-contrast -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=984 failed=0`（exit 0）。原始日志：60549 字节，SHA-256 `1A53C1CD7254E1C0A5CE6677A0FAECFD3910CC74568B0A32DEF2204760AD4640`。测试脚本 BOM 验证 `EF BB BF`。
- 新增断言：`PASS all five hint lines use the bright high-contrast Order.Troop.CountText brush`；其余 983 项回归全过。
- **未验证**：离线无法启动游戏，未实机确认 1920x1080/其它分辨率下 `Order.Troop.CountText` 的五行提示在亮色/暗色地形背景上的实际观感与是否与背景面板宽度冲突（字号/布局未改，仅换 Brush）。

## 4. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.24-rts-hud-hint-contrast`
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.24） | 1072 | `491DA0ABB3D289BA2CA88FB8DE1F54728F22052373C64DD0F38FBD76F7FE9CB7` |
| `config.txt`（默认值 + v0.2.24 头） | 3611 | `740A052E27409A14F9D8F970D041B57B5413A4BED960B9A248EE542B31266F8C` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 168448 | `2D1D4B44A8AEB91C6A512145DFC4083206D1588A3EA3BB7A505A07C2A6F4FDA1` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，**未部署**） | 105255 | `2C4048E2EA7F8CB90858479BA582FBA56B0A80939243C60BDC94505A6C5EE47E` |
| `build-manifest.json` | 726 | `0CEB2213A506407EB76B240BECD68D957A5BEF9D0F916BBA9D277AE0E6FA79A1` |

- **Native DLL 未替换**（原生源码未改，保留已安装 `9BF2C4AD...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0224.ps1`：首次运行因检测到游戏/启动器进程（`TaleWorlds.MountAndBlade.Launcher` PID 4264）仍在运行而按规则安全中止；用户关闭游戏后重新运行：断言安装前 v0.2.23 代码/用户配置（`2DDE34BD...`，含 target 3200）/README/install-manifest 哈希 → 全目录备份 → 仅把配置头 0.2.23→0.2.24（逐行过滤校验其它所有键/用户值/注释块不变，硬断言 `target_battle_size=3200` 与 `rts_camera_enabled=true`）→ 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变；进程检查含 `Bannerlord` 与 `TaleWorlds.MountAndBlade.Launcher`。日志 `D:\dsh-work\FreeBattleSize-research\deploy-v0224.log`（`BACKUP_OK files=12 bytes=4926200`、`DEPLOY_OK`）。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.24-rts-hud-hint-contrast-20261227\yiguPlusPatch`（逐文件一致）。
- 已安装文件实测哈希：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.24） | 1072 | `491DA0ABB3D289BA2CA88FB8DE1F54728F22052373C64DD0F38FBD76F7FE9CB7` |
| `config.txt`（用户值全保留：target 3200/siege 2000/riding 330/slots 4800 + 0.2.24 头） | 3564 | `193D6435017194D069F8FA28D2DC8D542907ADE0877970CC0543C32BD9C3F5A7` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 168448 | `2D1D4B44A8AEB91C6A512145DFC4083206D1588A3EA3BB7A505A07C2A6F4FDA1` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 726 | `0CEB2213A506407EB76B240BECD68D957A5BEF9D0F916BBA9D277AE0E6FA79A1` |
| `README.md` | 111193 | `7A1BA30BAE9A58E151428DC8E961D777094838E6395D103A1EE922212056A686` |
| `install-manifest.json` | 1118 | `DE75C547354FF415E60200008B9341E42EFE7B4D6F14B2AB6A8096728293BBA6` |

- 配置关键值核对：`enabled=true`、`target_battle_size=3200`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留；仅头注释更新。
- 部署前后 6 个 `logs\*` 文件路径/字节/SHA-256 全部一致（含用户最新 v0.2.23 试玩日志 `runtime.log` 4515371 字节 / `155E9ED2DED40D00A929E4FA6366D2EAB9A2528EDAC1D800F60FFC6294DFFFC4`），用户日志未被触碰。

## 5. 复测建议与回滚

- 进入野战按 F10：左下角五行提示文字应和状态行一样明亮可读（白色/亮色高对比）；若某分辨率下仍显暗或溢出背景框，请截图反馈分辨率与 UI 缩放比例。
- 回滚：恢复 `backups\FreeBattleSize-before-v0.2.24-rts-hud-hint-contrast-20261227\yiguPlusPatch`（保留用户 config），或从提交 `26a3614` 重新构建 v0.2.23。
