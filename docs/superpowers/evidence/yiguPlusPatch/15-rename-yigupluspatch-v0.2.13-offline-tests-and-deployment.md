# yiguPlusPatch v0.2.13 模组更名（原 FreeBattleSize）+ 骑术封顶诊断日志：离线契约测试与部署

- 日期：2026-12-25
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.12（飞鸽传书按钮点击修复，提交 `0b770c7`）。用户已实机确认飞鸽传书功能正常；同时反馈骑马 A/D 原地转圈问题依旧。

## 1. 更名：FreeBattleSize → yiguPlusPatch

用户要求把模组改名为 **yiguPlusPatch**。风险评估与处理：

| 风险 | 处理 |
|---|---|
| 启动器按模块 Id 记录勾选与顺序，改名视为新模块 | 直接迁移 `LauncherData.xml` 中的 `<Id>FreeBattleSize</Id>` → `<Id>yiguPlusPatch</Id>`、`LastKnownVersion` → `v0.2.13.0`（逐行 diff 验证仅这 2 行变化；备份 `LauncherData.xml.pre-yiguPlusPatch.bak`），勾选状态与顺序原样保留 |
| 旧目录若保留，同一 DLL 会被两个模块各加载一次，Harmony 补丁重复安装 | 部署脚本先整目录备份，再 `Move-Item` 改名迁移，最后断言旧路径不存在 |
| MCM 视 Id 变化为新设置页 | 本模组 `FormatType=none`、config.txt 是唯一持久化源（`Modules/yiguPlusPatch/config.txt` 随目录原样迁移），无任何设置数据丢失 |
| 其它硬编码名字 | 逐项核对并更新（见下表）；C# 命名空间/DLL 文件名/HarmonyId 刻意保留 |

名称映射（对外 vs 刻意保留）：

| 项 | v0.2.12 | v0.2.13 |
|---|---|---|
| `SubModule.xml` Name/Id | FreeBattleSize | **yiguPlusPatch** |
| 模块目录 | `Modules\FreeBattleSize` | **`Modules\yiguPlusPatch`** |
| MCM Id / FolderName / 显示名 | FreeBattleSize / FreeBattleSize / "FreeBattleSize 战场人数" | **yiguPlusPatch / yiguPlusPatch / "yiguPlusPatch 衣谷增强补丁"** |
| config.txt 头注释 | `# FreeBattleSize 0.2.12 ...` | **`# yiguPlusPatch 0.2.13 ...`** |
| 日志版本标记 | `free-battle-size/0.2.12-remote-talk-fix` | **`yigupluspatch/0.2.13-rename`** |
| UIExtenderEx 注册名 | `UIExtender.Create("FreeBattleSize")` | **`UIExtender.Create("yiguPlusPatch")`**（日志 `REMOTE_TALK_UI_READY module=yiguPlusPatch`） |
| `install.ps1` 安装目标 | `Modules\FreeBattleSize` | **`Modules\yiguPlusPatch`** |
| C# 命名空间 / 类型 | `FreeBattleSize.*` | 不变（内部符号，无功能影响） |
| DLL 文件名 | `FreeBattleSize.dll` / `FreeBattleSize.Native.dll` | 不变（`SubModuleClassType`、Native 加载路径、LauncherData DLL 信任记录都依赖它） |
| HarmonyId | `freebattlesize.experimental.v0` | 不变（补丁归属标识，避免换名后旧归属残留） |

## 2. 骑术封顶诊断日志（v0.2.13 不改任何计算行为）

用户实机反馈高骑术下 A/D 仍快速原地转圈。调查进展：

- `runtime.log`：`RIDING_CAP_PATCH_OK` 三个目标安装成功；v0.2.10 安全网 `RIDING_CAP_RECONCILE mount_index=2000 rider_index=1999 cap=330` 正常触发（并调用了 `mount.UpdateAgentProperties()`），但**从未出现过 `RIDING_CAP_APPLIED`**——封顶从未实际削减过任何值（v0.2.7 至今的每次实机日志均如此）。
- 衣谷 `Log\savegame_*\ModConflict.log`：`冲突巡检：748 个已打补丁的方法中摘除 0 个外部模组补丁`——`HarmonyTargetGuard` **没有**摘除我们的补丁（其保护面为 GameModel 基类、`Agent.UpdateDrivenProperties`、世界行动/王国决策/战斗 AI 类型；我们的目标 `Agent.UpdateAgentProperties` / `Agent.InitializeAgentProperties` / `AgentDrivenProperties.SetStat` 均不在内，衣谷自身也没有补丁这三个方法）。
- 静态核对全部通过：`DefaultSkillEffects.HorseManeuver` 实为 `Initialize(..., 0.0004f, AddFactor)`、`BaseValue=0`（与 `CapManeuver` 建模一致）；原版 `SandboxAgentStatCalculateModel.UpdateHorseStats` 确实经 `agentDrivenProperties.MountManeuver = ...` → `SetStat` 写值；生成链 `Agent.UpdateAgentProperties → AgentDrivenProperties.UpdateDrivenProperties → UpdateAgentStats → UpdateHorseStats` 完整。
- 结论：某个运行期 guard 静默早退，但现日志无法区分是哪一个。本版把 `CapMountManeuverPrefix` 里"已识别玩家坐骑之后"的所有静默 `return` 改为**去重的 `RIDING_CAP_SKIP reason=.. mount_index=.. rider_index=.. riding_effective=.. cap=.. value=.. writes_seen=..` 日志**（唯一组合只记一次，不会刷屏），`RIDING_CAP_RECONCILE` 追加 `writes_seen=..`（统计上下文中收到的 MountManeuver 写入次数）。计算路径一行未改。
- 复测判据：进战场上马转两圈后回报 `runtime.log` 的 `RIDING_CAP_*` 行。若出现 `RIDING_CAP_SKIP reason=X`，X 即根因（`campaign-null`=非战役场景 / `riding-not-above-cap`=有效骑术未超上限 / `cap-no-reduction`=公式未削减 / `rider-null`、`horse-item-missing`、`skill-effect-shape` 等）；若 `writes_seen=0` 说明 `SetStat(MountManeuver)` 从未进入带上下文的统计更新（写入路径与假设不符）；若出现 `RIDING_CAP_APPLIED` 但仍转圈，则说明 `MountManeuver` 并非 A/D 转速的控制量，需转向别的层（下一步候选：原生层直接读取的转向参数）。

## 3. 改动清单（相对 v0.2.12 / 提交 `0b770c7`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/module/SubModule.xml` | Name/Id → yiguPlusPatch；Version v0.2.13。 |
| `FreeBattleSize/module/config.txt` | 头注释 → `# yiguPlusPatch 0.2.13 ...`。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | `RuntimeState.Version = yigupluspatch/0.2.13-rename`；默认配置头同步。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | MCM Id/FolderName/DisplayName → yiguPlusPatch 系。 |
| `FreeBattleSize/src/RemoteTalk.cs` | `UIExtender.Create("yiguPlusPatch")` 与日志字段。 |
| `FreeBattleSize/src/RidingCapPatches.cs` | 纯诊断：`RIDING_CAP_SKIP`（去重）、`writes_seen` 计数、RECONCILE 日志扩展；计算逻辑未改。 |
| `FreeBattleSize/install.ps1` | 安装目标 → `Modules\yiguPlusPatch`。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本/Id/显示名/配置头断言更新（UTF-8 with BOM 保持）。 |
| `FreeBattleSize/README.md` | 标题（注明原名）、路径、MCM 名称、0.2.13 版本条目与测试结果。 |
| `docs/superpowers/evidence/free-battle-size/15-rename-yigupluspatch-v0.2.13-offline-tests-and-deployment.md` | 本文件。 |

## 4. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.13-rename -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=619 failed=0`（exit 0）。原始日志：`docs/superpowers/evidence/free-battle-size/raw/v0.2.13-offline-tests.log`（SHA-256 `58D27462DE9A369B7F667E48F22848B36618C6ABD5310456902EDB06892CA5AC`）。断言数与 v0.2.12 相同（619，改名只改断言值不改条目），版本/MCM Id/显示名/配置头断言均已按新名核对通过。

## 5. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.13-rename`。
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.13） | 1072 | `A21FC66479FFBCB26CE1A30C67E91E79A14F92614ACEBA71A5DCC7558F5F93EB` |
| `config.txt`（默认 + 头注释 0.2.13） | 1914 | `13ED25E85667D9012D1605CA094D5C9F02B076ECE7E0D59E8D785015AE1ED6A2` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 80384 | `026D08E550CC3E295FE983CECDAF31F4171624237591F7C71D1B1AA3B4567D81` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，未部署） | 105255 | `56C23EAD751FCFB86ACCA9629E39533B5C260C323B88D21DCBDE2B52F78B856E` |
| `build-manifest.json` | 725 | `E36F27F68B8D0C37DA64F125926F099BF382DF5D5B21BD464FC488C1B6B33EF6` |

- **Native DLL 未替换**（原生源码未改，保留 `9BF2...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0213.ps1`（断言 v0.2.12 已安装哈希 → 全目录备份 → `Move-Item` 目录改名 → config 仅改头注释并逐行核对 → 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + 旧路径必须不存在 + logs 逐文件哈希不变）；输出存 `D:\dsh-work\FreeBattleSize-research\deploy-v0213.log`。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.13-rename-20261225\FreeBattleSize`（`BACKUP_OK files=12 bytes=3281334`，逐文件一致；含改名前的 config.txt 与全部 logs）。
- 迁移记录：`RENAME_OK from=Modules\FreeBattleSize to=Modules\yiguPlusPatch`；5 个 `logs\*.log` 哈希与迁移前完全一致；`LauncherData.xml` 仅 2 行变化（模块 Id 与版本），备份 `LauncherData.xml.pre-yiguPlusPatch.bak`。
- 目标：`D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\yiguPlusPatch`。已安装文件实测哈希（与 `install-manifest.json` 一致）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.13，Name/Id=yiguPlusPatch） | 1072 | `A21FC66479FFBCB26CE1A30C67E91E79A14F92614ACEBA71A5DCC7558F5F93EB` |
| `config.txt`（用户值 target 4000 / siege 2000 / riding 330 / 槽位 4800 全保留） | 1886 | `9B257647ED718CB7D15945D022F6122284106E604D46B1FB7EF01994F79D989A` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 80384 | `026D08E550CC3E295FE983CECDAF31F4171624237591F7C71D1B1AA3B4567D81` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 725 | `E36F27F68B8D0C37DA64F125926F099BF382DF5D5B21BD464FC488C1B6B33EF6` |
| `README.md` | 49458 | `4209E6DAA1AA5A0C5CFA223491E79CAB4E0EC6B9D00C6FD3A02FEADE0E560D37` |
| `install-manifest.json` | 1117 | `9BB59885562EB9E20796C9839B0CA652A39BFC9936B9E727EF37A2B51C299F9E` |

## 6. 复测建议与回滚

- **启动器**：`yiguPlusPatch` 的勾选与顺序已通过 LauncherData 迁移保留；启动器如仍显示旧条目或显示未勾选，重新勾选一次即可（依赖声明 `Native/SandBoxCore/Sandbox/Bannerlord.Harmony/Bannerlord.UIExtenderEx` 会自动排序）。
- **骑术转圈复测**：进战场上马，A/D 转两圈，退出后把 `runtime.log` 里 `RIDING_CAP_*` 全部行发回（判据见第 2 节）。
- 回滚：恢复备份目录即可回到 v0.2.12（`backups\FreeBattleSize-before-v0.2.13-rename-20261225\FreeBattleSize` 放回 `Modules\FreeBattleSize`，并用 `LauncherData.xml.pre-yiguPlusPatch.bak` 还原启动器记录）。
