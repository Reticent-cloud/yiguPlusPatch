# yiguPlusPatch v0.3.0 文件名/目录/DLL/命名空间统一改名：离线契约测试与部署

- 日期：2026-12-27
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.25（提交 `7e9f618`，已部署并被用户实机试玩）。
- 用户要求：把文件名也改一下，现在不是 free-battle-size 了是 yiguPlusPatch。

## 1. 改名范围与实现

- **仓库目录与文件名**：
  - 源码/模块目录 `FreeBattleSize/` → `yiguPlusPatch/`；
  - `FreeBattleSize/src/FreeBattleSizeSubModule.cs` → `yiguPlusPatch/src/yiguPlusPatchSubModule.cs`；
  - `FreeBattleSize/artifacts/FreeBattleSize/` → `yiguPlusPatch/artifacts/yiguPlusPatch/`，产物 `FreeBattleSize.dll` / `FreeBattleSize.Native.dll` → `yiguPlusPatch.dll` / `yiguPlusPatch.Native.dll`（并重新构建仓库内 `artifacts/yiguPlusPatch` 至 v0.3.0）；
  - 证据目录 `docs/superpowers/evidence/free-battle-size/` → `docs/superpowers/evidence/yiguPlusPatch/`；
  - 设计/计划文件 `docs/superpowers/plans/2026-12-21-free-battle-size.md`、`docs/superpowers/specs/2026-12-21-free-battle-size-design.md` → `2026-12-21-yiguPlusPatch.md`、`2026-12-21-yiguPlusPatch-design.md`；
  - 遗留 native spike 模块目录 `tools/native-spike/module/FreeBattleSize.NativeSpike/` → `yiguPlusPatch.NativeSpike/`，相关脚本/README 同步。
- **程序集与 SubModule 标识**：
  - 托管 DLL `yiguPlusPatch.dll`，原生 DLL `yiguPlusPatch.Native.dll`（`NativeCapacityBridge` 加载路径同步）；
  - `SubModule.xml`：`<Name value="yiguPlusPatch" />`、`<DLLName value="yiguPlusPatch.dll" />`、`<SubModuleClassType value="yiguPlusPatch.yiguPlusPatchSubModule" />`、`<Version value="v0.3.0" />`；
  - C# 命名空间 `FreeBattleSize` → `yiguPlusPatch`；类 `FreeBattleSizeSubModule` → `yiguPlusPatchSubModule`、`FreeBattleSizeSettings` → `yiguPlusPatchSettings`；UIExtenderEx 相关类型保持 `Fbs*` 前缀不变（仅命名空间跟随改名，prefab/mixin 绑定名未变）；
  - HarmonyId `freebattlesize.experimental.v0` → `yigupluspatch.experimental.v0`（测试中的离线 HarmonyId 同步为 `yigupluspatch.offline-*`）；
  - `build.ps1` / `install.ps1` 默认产物目录、DLL 路径、编译源文件路径全部改为 `yiguPlusPatch*`；
  - `RuntimeState.Version = "yigupluspatch/0.3.0-yigupluspatch-rename"`；默认配置/`config.txt` 头 `# yiguPlusPatch 0.3.0 ...`。
- **保留的历史名称**：仅 README/历史证据文字中作为旧称“原 FreeBattleSize”保留；当前文件名、目录名、DLL 名、SubModule 标识、命名空间与 HarmonyId 已全部统一为 yiguPlusPatch（原生导出符号 `fbs_capacity_*` 与 `Fbs*` 前缀 UI 类型为兼容既有补丁/绑定保留）。
- **兼容/部署处理**：已安装模块中旧 `FreeBattleSize.dll` 被删除；已安装的已知良好 `FreeBattleSize.Native.dll`（SHA-256 `9BF2C4AD...`）原字节重命名为 `yiguPlusPatch.Native.dll`，不部署本次重编译的原生产物；用户 `config.txt` 仅头注释 0.2.25→0.3.0，全部用户值保留；`logs/` 未触碰。

## 2. 改动清单（相对 v0.2.25 / 提交 `7e9f618`）

| 路径 | 改动 |
|---|---|
| `yiguPlusPatch/`（原 `FreeBattleSize/`） | 目录整体改名；README、build.ps1、install.ps1、module/SubModule.xml、module/config.txt、src/*.cs、native/*、tools/generate_patch_table.py、tests/Test-McmSettings.ps1 同步改名/替换。 |
| `yiguPlusPatch/src/yiguPlusPatchSubModule.cs` | 原 `FreeBattleSizeSubModule.cs` 重命名；命名空间/类名/HarmonyId/原生 DLL 路径/版本/配置头更新。 |
| `yiguPlusPatch/src/FbsMcmSettings.cs` 等其余 src | 命名空间改为 `yiguPlusPatch`；`FreeBattleSizeSettings` → `yiguPlusPatchSettings`；其余类随命名空间迁移。 |
| `yiguPlusPatch/artifacts/yiguPlusPatch/` | 原 artifacts 改名并重建为 v0.3.0（`yiguPlusPatch.dll` / `yiguPlusPatch.Native.dll` / manifest）。 |
| `docs/superpowers/evidence/yiguPlusPatch/` | 证据目录改名（文件内容历史名称保留）；本文件与 raw 日志新增。 |
| `docs/superpowers/plans/2026-12-21-yiguPlusPatch.md`、`docs/superpowers/specs/2026-12-21-yiguPlusPatch-design.md` | 计划/规格文件改名。 |
| `tools/native-spike/*` | 遗留 spike 模块目录与脚本命名同步为 yiguPlusPatch。 |
| `yiguPlusPatch/tests/Test-McmSettings.ps1` | 类型名/DLL 路径/HarmonyId 离线标识/版本/配置头期望更新为 yiguPlusPatch 0.3.0；BOM 保持 `EF BB BF`。 |
| `docs/superpowers/evidence/yiguPlusPatch/28-rename-yiguPlusPatch-files-v0.3.0-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/yiguPlusPatch/raw/v0.3.0-offline-tests.log` | 原始测试日志（60986 字节，SHA-256 `D57127BABE1BAEDA824DB1B9944C79735FC27C8E3B250723F1EB1EA75A475E5D`）。 |

## 3. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File yiguPlusPatch\tests\Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.3.0-yiguPlusPatch-rename -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=991 failed=0`（exit 0）。原始日志：60986 字节，SHA-256 `D57127BABE1BAEDA824DB1B9944C79735FC27C8E3B250723F1EB1EA75A475E5D`。测试脚本 BOM 验证 `EF BB BF`。
- 验证内容：全部 991 项测试从新路径 `yiguPlusPatch/tests/Test-McmSettings.ps1` 运行，加载新构建 `bin/Win64_Shipping_Client/yiguPlusPatch.dll`，通过 `yiguPlusPatch.*` 类型名访问所有运行时类型，并验证 `yiguPlusPatch 0.3.0` 配置头、版本字符串 `yigupluspatch/0.3.0-yigupluspatch-rename` 与全部既有功能契约；原有 991 项回归全过。

## 4. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File yiguPlusPatch\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.3.0-yiguPlusPatch-rename`
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.3.0，yiguPlusPatch 标识） | 1067 | `751DB1E4704E134CCFFE6C06D6FFE849E4158B2D8AD71C3A278B364605191B76` |
| `config.txt`（默认值 + 0.3.0 头） | 3610 | `438B8C76A4EB73D91C304B34588ABEA8FA48B70093884C3E33093C32CC25945E` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.dll` | 169472 | `923C88011A69B93418000395085D50A558501D4803AE03EE92F849D197D3442A` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.Native.dll`（重编译产物，**未部署**） | 105255 | `62EA3BC222AD6E49FF96AF019AC255BE9F2BA59949D96EE62D44650DA565FDAF` |
| `build-manifest.json` | 724 | `1FCD452505FE9476EE374BC6860DE0F0A5200FA4431B67597AC9136558D7E34B` |

- 仓库内默认产物 `yiguPlusPatch/artifacts/yiguPlusPatch/` 已用默认 `build.ps1` 重建至 v0.3.0（`SubModule.xml` / `config.txt` 哈希与 staging 一致）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v030.ps1`：断言安装前 v0.2.25 代码（旧 `FreeBattleSize.dll` / `FreeBattleSize.Native.dll` 哈希）与用户配置 `76687F93...` → 全目录备份 → 仅替换配置头 0.2.25→0.3.0 并逐行校验其它键/值不变（硬断言 `target_battle_size=3200`、`rts_camera_enabled=true`）→ 删除旧 `FreeBattleSize.dll`、将已知良好 `FreeBattleSize.Native.dll` 原字节移动为 `yiguPlusPatch.Native.dll`、拷贝新 `yiguPlusPatch.dll` / `SubModule.xml` / `build-manifest.json` / `README.md` → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变；进程检查含 `Bannerlord` / `TaleWorlds.MountAndBlade.Launcher`。日志 `D:\dsh-work\FreeBattleSize-research\deploy-v030.log`（`BACKUP_OK files=12 bytes=6525699`、`DEPLOY_OK`）。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.3.0-yiguPlusPatch-rename-20261227\yiguPlusPatch`。
- 已安装文件实测哈希（`Modules\yiguPlusPatch`）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.3.0） | 1067 | `751DB1E4704E134CCFFE6C06D6FFE849E4158B2D8AD71C3A278B364605191B76` |
| `config.txt`（用户值全保留 + 0.3.0 头） | 3563 | `FDA40C0A0BB0C526C0195548AA6375B7F61D368BC68B5013E81398B30BB425C4` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.dll` | 169472 | `923C88011A69B93418000395085D50A558501D4803AE03EE92F849D197D3442A` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.Native.dll`（原 9BF2C4AD 字节重命名保留） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 724 | `1FCD452505FE9476EE374BC6860DE0F0A5200FA4431B67597AC9136558D7E34B` |
| `README.md` | 113528 | `ED7504DCD1F429405187FC14599C1C2A762E97F5BAFBA9866737A0A9663E88FD` |
| `install-manifest.json` | 1116 | `F2F4B56636620F2AF1B1602DF84303467E014C0B8AA2916010271583705B510A` |

- 配置关键值核对：`enabled=true`、`target_battle_size=3200`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留。
- 部署前后 6 个 `logs\*` 文件路径/字节/SHA-256 全部一致（含用户最新试玩日志 `runtime.log` 6111806 字节 / `F6864212722DA9ECCA492C1DC4579141444F932F0B0C0125FA2F44FF501A5815`），用户日志未被触碰。
- 部署后 `bin\Win64_Shipping_Client` 仅保留 `yiguPlusPatch.dll` 与 `yiguPlusPatch.Native.dll`，旧 `FreeBattleSize.dll` / `FreeBattleSize.Native.dll` 已移除。

## 5. 复测建议与回滚

- 启动游戏/读档确认 `Modules\yiguPlusPatch\SubModule.xml` 正确加载 `yiguPlusPatch.dll`：`runtime.log` 出现 `SUBMODULE_LOAD version=yigupluspatch/0.3.0-yigupluspatch-rename`、`PATCH_OK harmony=yigupluspatch.experimental.v0 ...`、`RTS_MARKER_UI_PATCH_OK`、`RTS_HUD_UI_READY` 等行，MCM 设置页仍可用，战斗/远征/技能/RTS 功能正常。
- 若启动器提示找不到模块/SubModule：检查 `bin\Win64_Shipping_Client` 中 DLL 名是否为 `yiguPlusPatch.dll` / `yiguPlusPatch.Native.dll`，以及 `SubModule.xml` 的 `SubModuleClassType` 是否为 `yiguPlusPatch.yiguPlusPatchSubModule`；可回滚到 v0.2.25 备份。
- 回滚：恢复 `backups\FreeBattleSize-before-v0.3.0-yiguPlusPatch-rename-20261227\yiguPlusPatch`（含旧 `FreeBattleSize.dll` / `FreeBattleSize.Native.dll`、v0.2.25 配置头与全部日志，保留用户配置值），或从提交 `7e9f618` 重新构建 v0.2.25。
