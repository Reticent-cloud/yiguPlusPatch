# FreeBattleSize v0.2.10：骑术操控封顶生成时机修复（离线契约测试与部署）

- 日期：2026-12-25
- 适用环境：《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包；Bannerlord.Harmony 2.4.2；MCMv5
- 前置版本：v0.2.9（Agent 槽位预算，提交 `ecfbc4f`）。**本文所有测试均为离线反射/Harmony 契约测试；部署期间没有启动游戏，骑乘时的实际转向手感、生成后补算的实机效果仍待用户实机验证。**

## 1. 问题、根因与决策

- 用户反馈（v0.2.7）：高 Riding（此前实测存档主骑手 Riding 已达 902）时，静止状态下轻点转向键会让马匹原地连续打转；移动时基本正常。实机 v0.2.7/v0.2.8 `runtime.log` 有 `RIDING_CAP_PATCH_OK`，但整场没有一条 `RIDING_CAP_APPLIED`，与“封顶从未应用到玩家入场自带的坐骑”吻合。
- 根因（原版反编译依据）：
  - `Mission.SpawnAgent` 在创建骑手和坐骑后，先 `BuildAgent(agent2, agentBuildData)`（坐骑，`Mission.cs` L4343），再 `BuildAgent(agent, agentBuildData)`（骑手，L4349）。
  - `Agent.Build` 先设置 `Controller = agentBuildData.AgentController`（`Agent.cs` L5172），再调用 `InitializeAgentProperties`（L5175）；`Agent.Controller` setter 仅在值变为 `AgentControllerType.Player` 时才会执行 `Mission.MainAgent = this`（L1217–1223）。
  - `Agent.IsMainAgent => this == Mission.Current?.MainAgent`（L638）。
  - 因此玩家坐骑执行 `InitializeAgentProperties` → `SandboxAgentStatCalculateModel.UpdateHorseStats` 时，`mount.RiderAgent` 虽已可取得（否则骑术不会影响坐骑属性），但骑手尚未成为 `MainAgent`；v0.2.7 的 `CapMountManeuverPrefix` 只检查 `rider.IsMainAgent`，于是提前返回，`MountManeuver` 保留未封顶值。坐骑属性之后通常不会再次重算。
- 决策：
  - **生成时识别**：放开玩家骑手判断，接受 `IsMainAgent`、`Controller == Player`、`CharacterObject.IsPlayerCharacter` 任一成立；仍要求 `mountAgent.RiderAgent` 非空且 `AgentDrivenProperties` 实例与上下文匹配。
  - **生成后安全网**：在 `BattleSizeObserver.OnMissionTick` 调用 `RidingCapPatches.ReconcileMainAgentMount()`，当 `Mission.MainAgent` 已骑乘且 `(mount.Index, main.Index, cap)` 组合变化时，以玩家上下文强制重算一次该坐骑属性，覆盖入场生成遗漏以及战斗中换马等路径；不逐帧重复计算。
  - 仍只修改玩家本人坐骑的 `MountManeuver`，不改骑术等级、经验、马速、存档、AI/同伴、衣谷文件或原版模型类；`enabled=false`、`player_riding_cap_enabled=false`、补丁未安装或参数/上下文异常时保持原版值。
  - 版本升至 `free-battle-size/0.2.10-riding-cap`，模板 `SubModule.xml` 与 `config.txt` 头注释改为 v0.2.10；不改配置键、默认值与既有功能。

## 2. 实现机制

- `FreeBattleSize/src/RidingCapPatches.cs`：
  - 新增纯函数 `IsEligiblePlayerRider(bool isMainAgent, bool isPlayerControlled, bool isPlayerCharacter) => isMainAgent || isPlayerControlled || isPlayerCharacter`，供挂钩与离线契约测试共用。
  - 新增 `IsEligiblePlayerRiderAgent(Agent rider)`：读取 `rider.IsMainAgent`、`rider.Controller == AgentControllerType.Player`、`rider.Character as CharacterObject` 的 `IsPlayerCharacter` 后交给纯函数；任一为空/异常不满足时返回 false。
  - `CapMountManeuverPrefix` 中 `rider == null` 仍直接返回；随后在 `_forcePlayerContext` 为假时用 `IsEligiblePlayerRiderAgent(rider)` 判断；为真时按原有 `CapManeuver` 公式封顶并写 `RIDING_CAP_APPLIED ...`（同字段重复只记一次，逻辑未改）。
  - 新增 `[ThreadStatic] bool _forcePlayerContext` 与 `_lastReconciledMountIndex` / `_lastReconciledRiderIndex` / `_lastReconciledCap` 跟踪字段。
  - 新增 `ReconcileMainAgentMount()`：仅在 `RuntimeState.Enabled && RidingCapEnabled && RidingCapPatched`、存在 `Mission.Current` 与 `MainAgent` 且 `main.MountAgent != null` 时工作；坐骑为空时调用 `Reset()` 清空组合记录；同一 `(mount.Index, main.Index, cap)` 只补算一次；补算时临时置 `_forcePlayerContext = true` 并调用 `mount.UpdateAgentProperties()`（仍经 `BeginStatsContext`/`EndStatsContext` 与 `SetStat` 前缀），成功后记录 `RIDING_CAP_RECONCILE mount_index=.. rider_index=.. cap=..`，`finally` 恢复原 `_forcePlayerContext`；任何异常写 `RIDING_CAP_RECONCILE_ERROR` 且不向外抛出。
  - 新增 `Reset()` 清空三项补算跟踪字段；不改 `_lastAppliedKey`。
- `FreeBattleSize/src/FreeBattleSizeSubModule.cs`：
  - `RuntimeState.Version` 改为 `free-battle-size/0.2.10-riding-cap`；`DefaultConfigText` 头注释改为 `# FreeBattleSize 0.2.10 native-core with in-game MCM options.`。
  - `BattleSizeObserver.OnMissionTick` 在 `MountDeathPatches.FlushPending()` 之后、1 Hz 节流提前返回之前调用 `RidingCapPatches.ReconcileMainAgentMount()`。
  - `OnBehaviorInitialize`、`Finish`、`OnSubModuleUnloaded` 调用 `RidingCapPatches.Reset()`。
- `FreeBattleSize/module/SubModule.xml`：`<Version value="v0.2.10" />`。
- `FreeBattleSize/module/config.txt`：仅头注释改为 `# FreeBattleSize 0.2.10 ...`；键、注释与默认值（target 2000 / siege 1000 / skill cap true / riding cap 330 enabled / mount death true / max_agent_slots 4800 / slot budget enabled）不变。

## 3. 改动清单（相对 v0.2.9 / 提交 `ecfbc4f`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RidingCapPatches.cs` | 新增玩家骑手三条件识别与纯函数 `IsEligiblePlayerRider`；新增 `_forcePlayerContext`、`ReconcileMainAgentMount`、`Reset` 与 `RIDING_CAP_RECONCILE` 日志；`CapMountManeuverPrefix` 改用新识别与强制上下文。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本/默认配置头改 0.2.10；`OnMissionTick` 调用安全网；任务初始化/结束/子模块卸载清理补算跟踪。 |
| `FreeBattleSize/module/SubModule.xml` | `<Version value="v0.2.10" />`。 |
| `FreeBattleSize/module/config.txt` | 头注释改 0.2.10；其余内容不变。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本/配置头断言更新为 v0.2.10；新增 `IsEligiblePlayerRider` 签名与 4 种真值组合断言、`ReconcileMainAgentMount` / `Reset` 存在性与无任务惰性断言；总断言 546。 |
| `FreeBattleSize/README.md` | 顶部状态、版本与回退、MCM 用法、日志说明、已知边界与离线证据路径更新至 v0.2.10。 |
| `docs/superpowers/evidence/free-battle-size/12-riding-cap-spawn-timing-v0.2.10-offline-tests-and-deployment.md` | 本文件。 |

## 4. 测试证据（Windows PowerShell 5.1）

- 基线：v0.2.9 完整套件 `RESULT passed=534 failed=0`（exit 0）。
- 第一步（仅生成时识别与版本/配置头更新）：构建后跑完整套件 `RESULT passed=540 failed=0`，退出码 0（`D:\dsh-work\FreeBattleSize-research\v0210-green-1.log`）。新增 6 项断言覆盖 `IsEligiblePlayerRider` 与版本/头注释更新。
- 第二步（加入 `ReconcileMainAgentMount` / `Reset` 安全网与生命周期调用后）：重新构建并跑完整套件，**`RESULT passed=546 failed=0`，退出码 0**（`D:\dsh-work\FreeBattleSize-research\v0210-green.log`；`-ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.10-riding-cap`，`-McmDll` 指向游戏模块 `MCMv5.dll`）。
- 最终新增/更新的断言覆盖：
  1. 运行时版本 `free-battle-size/0.2.10-riding-cap`；模板 `config.txt`、`DefaultConfigText` 与首次保存缺省配置均使用 `# FreeBattleSize 0.2.10` 且保留全部 v0.2.7–v0.2.9 默认键。
  2. `IsEligiblePlayerRider(bool,bool,bool)` 存在、签名正确；(false,false,false) 拒绝；(true,false,false)/(false,true,false)/(false,false,true) 均接受，覆盖生成时 `MainAgent` 尚未赋值但角色/控制权已可识别的场景。
  3. `ReconcileMainAgentMount()` 与 `Reset()` 存在；无任务时 `Reset()` 安全；开启相关开关但无 `Mission.Current` 时 `ReconcileMainAgentMount()` 不抛异常、不写 `RIDING_CAP_RECONCILE_ERROR`、不写 `RIDING_CAP_RECONCILE` 行。
  4. 既有 534 项全部通过：原 `CapManeuver` 数值/边界、真实 Harmony 在 `Agent.InitializeAgentProperties` / `Agent.UpdateAgentProperties` / `AgentDrivenProperties.SetStat` 上各恰好一个 prefix/postfix（或 prefix）、上下文隔离/嵌套/恢复、无战役/无骑手时透传、卸载清理，以及 v0.2.5–v0.2.9 全部配置/MCM/槽位预算/坐骑/技能契约。
- **未覆盖**：离线测试没有真实 `Mission` / `Agent` / 坐骑，无法实际执行 `OnMissionTick`、`mount.UpdateAgentProperties()` 或验证骑乘手感；不能证明所有实机场景（特殊任务、其它模组替换主角色、换马时机）都命中识别或补算，也不能实测 `MountManeuver` 在 330 时手感是否合适。

## 5. 构建与部署证据

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File D:\dsh-work\.agents\worktrees\free-battle-size\FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.10-riding-cap`（exit 0）。staging：`D:\dsh-work\FreeBattleSize-research\build-v0.2.10-riding-cap`。
- staging 文件哈希：

| staging 文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.10） | 1021 | `77CC11B834CABFE4049D1768FD5BE43B6514A903C85F023C6972B8345B8EDEC7` |
| `config.txt`（模板默认 target 2000 / siege 1000） | 1606 | `8C8DF4463AED6FB5AC2BE217B8A65DBB1FF6B80FEDBD2FF31A9507C9127EA3FD` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll`（最终） | 64000 | `EFA40BD5882D9B9F84EAD84EFE5B2D0252762AB28B780CE97BD60A22F54C122E` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（本次重编译 staging） | 105255 | `E3FD1E756BDDFBA2C67A93E8DD76F057AB592B78CEE4068DFD9F9DF69F92A3C3` |
| `build-manifest.json` | 725 | `5377CB970ACC8B43F64EF22BAC486F29DA70C368E665A3674B97872043A18A59` |

- **Native DLL 未替换**：原生源码未改；staging 重编译的 Native 哈希与已安装 `9BF2...` 不同，沿用既有策略保留已安装 `FreeBattleSize.Native.dll`，只替换托管 DLL。`build-manifest.json` 描述 staging 默认产物，已安装文件权威清单为 `install-manifest.json`。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0210.ps1`。部署前确认无 `Bannerlord*` 进程；把旧安装模块（v0.2.9，12 个文件含 5 个日志，共 3,231,664 字节）完整备份到 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.10-riding-cap-20261225\FreeBattleSize`，逐文件比对相对路径 / 字节 / SHA-256 均无差异。
- 部署到 `D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\FreeBattleSize`：复制 staging 的 `SubModule.xml`、最终托管 `FreeBattleSize.dll`、`build-manifest.json` 与工作树 `README.md`；保留已安装 `FreeBattleSize.Native.dll`。没有用 staging 模板覆盖用户配置：旧安装 `config.txt` 仅把首行头注释 `0.2.9` 改为 `0.2.10`，逐行校验其余行完全不变；用户原值 `enabled=true`、`target_battle_size=4000`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true` 原样保留。配置保持 UTF-8 无 BOM、LF。
- 已安装文件实际回读（与 `install-manifest.json` 一致）：

| 已安装文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.10） | 1021 | `77CC11B834CABFE4049D1768FD5BE43B6514A903C85F023C6972B8345B8EDEC7` |
| `config.txt`（用户值 target 4000 / siege 2000，头注释 0.2.10） | 1582 | `7577AE389459BB74AA1EC4A71763F4D71604070EA7D643AC91DA89D41F071D1F` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 64000 | `EFA40BD5882D9B9F84EAD84EFE5B2D0252762AB28B780CE97BD60A22F54C122E` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留已验证文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json`（staging 产物清单） | 725 | `5377CB970ACC8B43F64EF22BAC486F29DA70C368E665A3674B97872043A18A59` |
| `README.md`（工作树 v0.2.10） | 38484 | `32BAF84824CD595A451289EF0AB875449FB5070AC880C612FF196416E9BF25E1` |
| `install-manifest.json`（权威已安装清单） | 1121 | `AEAF788C0CE69272C3B6E60154BF240540239A6DD81AA415A1DD8E36E15BDDB7` |

- 部署前后 5 个 `logs\*.log` 文件路径 / 字节 / SHA-256 全部一致（`runtime.log` `C5CC0BD7AB2F222C696D658A6BB84AE9D7FB834F790A51F0F48E8E9B2FC543ED` / 3,003,502 字节，其余 4 个旧日志不变）；未启动游戏，未修改存档、`BannerlordConfig.txt`、启动器配置、衣谷或官方模块文件。
- 部署命令输出存于 `D:\dsh-work\FreeBattleSize-research\deploy-v0210.log`（`BACKUP_OK` / `DEPLOY_OK`，exit 0）。

## 6. 未验证、验收建议与回退

- **未实机验证**：部署期间没有启动游戏。离线测试只验证纯函数、反射目标、真实 Harmony 安装与生命周期清理，不能证明实局中 `CharacterObject.IsPlayerCharacter` / `Controller` / `MainAgent` 的时序与预期一致，也不能直接测量 `RIDING_CAP_RECONCILE` 补算后的实际转向。以 `runtime.log` 与用户试骑反馈为准。
- 建议验收（完全退出并重启游戏加载新 DLL 后）：
  1. 查看 `Modules\FreeBattleSize\logs\runtime.log`：`SUBMODULE_LOAD` 应为 `version=free-battle-size/0.2.10-riding-cap`、`riding_cap_enabled=True`、`riding_cap=330`；`RIDING_CAP_PATCH_OK` 应存在；`GAME_READY` 应有 `riding_cap_patched=True`。若出现 `RIDING_CAP_PATCH_FAILED` 请发回，此时封顶保持原版转向且不影响其它功能。
  2. 进入一场玩家骑马入场的战斗后，日志应有 `RIDING_CAP_RECONCILE mount_index=.. rider_index=.. cap=330`；若有效骑术高于 330，应同时出现 `RIDING_CAP_APPLIED agent_index=.. riding_effective=.. cap=330 ground_maneuver=.. uncapped_maneuver=.. capped_maneuver=..`。用补算前的 `uncapped_maneuver` 与 `capped_maneuver` 可确认确实削减。
  3. 试骑原地轻点转向键：应不再原地连续打转；若仍过快可在 MCM 按 330 → 250 → 180 调低 `player_riding_cap`（下一场战斗生效）；若过钝则调高。若日志有 `RIDING_CAP_RECONCILE` 但无 `RIDING_CAP_APPLIED`，可能本场 `riding_effective` 未超过 `cap`（此时按设计不改动），请把该场 `riding_effective`/配置值与日志发回；若出现 `RIDING_CAP_ERROR` 或 `RIDING_CAP_RECONCILE_ERROR` 也请发回该行。
- 回退：
  - 保留的 v0.2.9 完整备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.10-riding-cap-20261225\FreeBattleSize`。若要回退 v0.2.9，先完全退出游戏，用备份覆盖 `Modules\FreeBattleSize`（或至少恢复其中的 `SubModule.xml`、`config.txt`、`bin\Win64_Shipping_Client\FreeBattleSize.dll`、`build-manifest.json`、`README.md`、`install-manifest.json`）并校验哈希。
  - 不修改文件的功能回退：在 MCM 关闭 `限制骑术操控`（或手动改 `player_riding_cap_enabled=false` 后重启），或把 `enabled=false` 禁用整层；均不删除存档或改动原版文件。
