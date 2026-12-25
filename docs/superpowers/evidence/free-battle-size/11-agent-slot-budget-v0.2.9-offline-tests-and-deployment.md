# FreeBattleSize v0.2.9：Agent 槽位预算（离线契约测试与部署）

- 日期：2026-12-25
- 适用环境：《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包；Bannerlord.Harmony 2.4.2；MCMv5
- 前置版本：v0.2.8（骑手退场时坐骑一并阵亡，提交 `6f68782`）。**本文所有测试均为离线反射/Harmony 契约测试；部署期间没有启动游戏，实际初始缩放、援军拦截、性能收益与衣谷共存仍待用户实机验证。**

## 1. 目标、范围与决策

- v0.2.9 新增独立性能预算 `max_agent_slots`（400–8160，默认 4800，3200 为保守安全档）与 `agent_slot_budget_enabled`（布尔，默认 true）。
- 槽位成本模型来自原版 `MissionBattleSideSpawnContext.GetReservedTroopQuota` 与 `SpawnTroops`：骑手与坐骑同时生成时占 **2 槽**，步兵或未生成坐骑的骑兵占 **1 槽**。
- 初始生成：读取双方 `MissionBattleSideSpawnContext` 的预留兵种列表，按累计槽位成本与双方原始人数比例分配预算；若原始总成本超过预算则按人数比例取整并截断，预算覆盖双方总和。
- 援军：以当前任务存活的全部人类与坐骑 Agent 数作为已占用槽位；若剩余槽位不足则拒绝或缩减本次 `SpawnTroops` 请求，不挤占其它存活单位。
- 不改衣谷或官方 DLL、不改存档、不修改 `MissionBattleSideSpawnContext` 以外的新原生字节；仅通过 Harmony prefix 挂在既有 `MissionBattleSideSpawnContext.SpawnTroops(int, bool)`。
- `enabled=false` 时不安装该 Harmony 钩子；专项开关关闭时 prefix 直接透传；钩子安装失败或找不到双侧上下文时失败开放（保持游戏原版初始生成与援军），不影响既有人数、技能、骑术与坐骑层。

## 2. 机制、挂钩与失败开放依据

- 反编译依据（`D:\dsh-work\FreeBattleSize-research\vanilla-decompiled\mountandblade-project\TaleWorlds.MountAndBlade\`）：
  - `MissionBattleSideSpawnContext.cs`：`SpawnTroops(int number, bool isReinforcement)`（L230 起）从私有 `_reservedTroops` 取兵并调用 `SpawnTroop`；`_spawnLogic` / `_side` / `_reservedTroops` / `SpawnWithHorses` 可用于读取双侧上下文、阵营与兵种构成；`GetReservedTroopQuota` 在同时生成坐骑时返回 2，否则 1。
  - `DefaultBattleMissionAgentSpawnLogic.cs`：`private readonly MissionBattleSideSpawnContext[] _battleSideSpawnContexts`（L40）；部署阶段在各侧 `ReserveTroops`（L549）后分别调用 `SpawnTroops(initialSpawnNumber, isReinforcement: false)`（L621）；`TryReinforcementSpawn` 反复按 1 人调用 `SpawnTroops(1, isReinforcement: true)`。
  - `Mission.cs`：`Agents` 是 `_activeAgents`，因此可用 `agent.IsHuman || agent.IsMount` 统计当前占用槽位；死亡移除的单位不再计入。
- `FreeBattleSize/src/AgentSlotBudgetPatches.cs`（新文件）：
  - 纯函数：
    - `ComputeSlotCost(bool mounted, bool horse)`：仅 `mounted && horse` 返回 2，否则 1。
    - `BuildPrefixCosts(bool[] mounted)`：按累计成本生成长度 `n+1` 的前缀数组，首项为 0；空列表返回 `[0]`。
    - `FindMaxAffordableCount(int[] prefix, int remaining)`：返回前缀成本不超过剩余槽位的最大人数；`remaining <= 0` 返回 0。
    - `PlanInitialCounts(int[] requestedCounts, int[][] prefixCosts, int budget)`：原始总成本不超过预算时原样返回；否则按人数比例分配 `requested[i] * budget / totalCost` 向下取整，再按累计实际成本裁剪超额并回收剩余槽位；`budget <= 0` 返回全 0。混合兵种按前缀累计成本而非人数线性估算。
  - 运行状态：`PlanScaled`、`ReinforcementsAllowed`、`ReinforcementsBlocked` 原子更新；`Reset()` 清空规划缓存、阻塞日志门闩与三项统计，在 `OnBehaviorInitialized`、`OnSubModuleUnloaded` 与 `OnMissionEnd` 调用。
  - `SpawnTroopsPrefix(MissionBattleSideSpawnContext __instance, ref int number, bool isReinforcement)`：`__instance == null` 直接返回不写错误日志；仅当 `RuntimeState.Enabled && AgentSlotBudgetPatched && AgentSlotBudgetEnabled && number > 0` 时生效。
  - 初始生成：首次调用时通过反射读取 `_spawnLogic` → `_battleSideSpawnContexts` 获取双方上下文，用 `ReservedTroopsCount` / 当前 `number` 与 `_reservedTroops` 经 `context.SpawnWithHorses`、`IAgentOriginBase.Troop.HasMount()` 构建双方累计成本，调用 `PlanInitialCounts` 缓存每侧计划数；任一侧上下文缺失时写 `AGENT_SLOT_BUDGET_FALLBACK reason=side-context-unavailable` 并失败开放；随后把当前调用的 `number` 限制为该侧计划数，记录 `AGENT_SLOT_BUDGET_PLAN`。
  - 援军：用 `Mission.Current.Agents` 中人类与坐骑数量计算已占用槽位，读取 `context` 前 `number` 个预留兵种的骑乘标记并求最大可负担人数；不足时缩减 `number`（可为 0），阻塞日志只在状态切换时记录一次，避免游戏逐帧重试造成刷屏；统计与日志字段见下。
  - `TryInstall(Harmony)`：反射查找 `MissionBattleSideSpawnContext.SpawnTroops(int,bool)` 并挂 prefix；成功置 `RuntimeState.AgentSlotBudgetPatched = true` 并记录精确日志 `AGENT_BUDGET_PATCH_OK harmony=<id> target=MissionBattleSideSpawnContext.SpawnTroops prefix=SpawnTroopsPrefix`；失败置 false 并记录 `AGENT_BUDGET_PATCH_FAILED ...`，不抛给启动流程。
  - 任何 prefix 执行异常写 `AGENT_BUDGET_ERROR` 并返回 `true` 保持原版行为。所有状态访问受锁保护，取消补丁由 `OnSubModuleUnloaded` 的 `UnpatchAll` 完成。

## 3. 配置、MCM 与日志契约

- `max_agent_slots`：范围 400..8160，默认 4800；`RuntimeState.LoadConfig` 每次先重置为 4800，旧配置缺键或格式错误保持默认；越界夹取并记录 `CONFIG_RANGE_CLAMP key=max_agent_slots requested=<requested> min=400 max=8160`。
- `agent_slot_budget_enabled`：布尔，默认 true；缺键或非法值保持 true；解析 false 时关闭前缀效果。
- 模板配置 `FreeBattleSize/module/config.txt` 与首次保存生成的默认配置均以 `# FreeBattleSize 0.2.9` 开头并包含：
  - `max_agent_slots=4800`
  - `agent_slot_budget_enabled=true`
- MCM `FreeBattleSize/src/FbsMcmSettings.cs` 新增：
  - `AgentSlotBudgetEnabled`：Bool，分组 `性能预算`，Order 4 / GroupOrder 4，`RequireRestart=false`，标签 `启用 Agent 槽位预算`；提示包含骑兵、步兵、4800、3200、config.txt、下一场、无需重启等约束关键词。
  - `MaxAgentSlots`：Integer 400–8160，同组，标签 `最大 Agent 槽位预算`；提示包含 4800、3200、骑兵 2、步兵 1、config.txt、下一场、无需重启等关键词。
  - 两个 setter 通过 `TryApplyUiAgentSlotBudgetEnabled` / `TryApplyUiMaxAgentSlots` 先原子写盘再发布运行时；失败/目录不可用保留旧值并记录 `_FAILED` / `_REJECTED`。成功日志分别为 `AGENT_SLOT_BUDGET_UI_SET old=.. requested=.. applied=.. persisted=true path=.. next_battle=true` 与 `MAX_AGENT_SLOTS_UI_SET old=.. requested=.. applied=.. persisted=true path=.. next_battle=true`。
  - `ReconcileAgentSlotBudgetFromRuntime(bool,int)` 与 `McmOptionHost` 就绪同步只更新设置对象，不写盘、不改运行字段。
- 生命周期与观测：
  - `FreeBattleSizeSubModule` 版本字符串改为 `free-battle-size/0.2.9-mount-death`；`RuntimeState` 新增 `AgentSlotBudgetMin=400`、`AgentSlotBudgetMax=8160`、`MaxAgentSlots=4800`、`AgentSlotBudgetEnabled=true`、`AgentSlotBudgetPatched=false`；在既有 `MountDeathPatches.TryInstall` 之后调用 `AgentSlotBudgetPatches.TryInstall(_harmony)`；卸载时清标志并 `AgentSlotBudgetPatches.Reset()`。
  - `SUBMODULE_LOAD` / `GAME_READY` / `MCM_SETTINGS_READY` / `MISSION_INIT` 记录 `agent_slot_budget_enabled=.. max_agent_slots=..` 与 `agent_slot_budget_patched=..`；`MISSION_FINISH` / `MISSION_END` 记录 `agent_slot_plan_scaled=.. reinforcements_allowed=.. reinforcements_blocked=..`。
  - 运行细节日志：`AGENT_SLOT_BUDGET_PLAN`、`AGENT_SLOT_BUDGET_REINFORCEMENT_BLOCKED`、`AGENT_SLOT_BUDGET_REINFORCEMENT_LIMITED`、`AGENT_SLOT_BUDGET_FALLBACK` 与 `AGENT_BUDGET_ERROR`。

## 4. 改动清单（相对 v0.2.8 / 提交 `6f68782`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/AgentSlotBudgetPatches.cs` | 新增：槽位成本/前缀/可负担人数/初始分配纯函数，双侧上下文读取、初始缩放、援军预算、阻塞日志节流与真实 `MissionBattleSideSpawnContext.SpawnTroops` Harmony prefix。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本改 `free-battle-size/0.2.9-mount-death`；新增范围/默认值/补丁状态字段与加载重置；解析两个新配置键与越界夹取；默认配置头改 0.2.9 并追加新键；`TryApplyUiAgentSlotBudgetEnabled` / `TryApplyUiMaxAgentSlots`；安装与卸载、观测日志与清理。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | 新增 `性能预算` 分组下两个 MCM 设置、setter 写回日志、`ReconcileAgentSlotBudgetFromRuntime` 与就绪日志。 |
| `FreeBattleSize/build.ps1` | 编译列表加入 `src/AgentSlotBudgetPatches.cs`，其余构建参数与原生构建不变。 |
| `FreeBattleSize/module/SubModule.xml` | `<Version value="v0.2.9" />`。 |
| `FreeBattleSize/module/config.txt` | 头注释改 0.2.9，追加 Agent 槽位预算说明、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`；模板默认野战 2000 / 攻城 1000 不变。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | v0.2.9 契约测试（总断言 534）；并修复测试自身 PowerShell 数组传参问题（见第 5 节），断言内容未放宽。 |
| `FreeBattleSize/README.md` | 顶部状态、版本与回退、MCM 与手动配置用法、日志说明、已知边界与离线证据路径更新至 v0.2.9。 |
| `docs/superpowers/evidence/free-battle-size/11-agent-slot-budget-v0.2.9-offline-tests-and-deployment.md` | 本文件。 |

## 5. 测试证据（Windows PowerShell 5.1）

- 基线：v0.2.8 完整套件 `RESULT passed=423 failed=0`（exit 0）。
- **RED**：在尚未实现 v0.2.9 产品代码时，对旧 v0.2.8 构建运行新增契约测试：`RESULT passed=417 failed=13`，退出码 1（`D:\dsh-work\FreeBattleSize-research\v029-red.log`）；失败均为新增运行时字段、MCM 设置、默认配置与 `AgentSlotBudgetPatches` 缺失。
- 产品实现后测试自身出现三处 Windows PowerShell 数组传参问题，逐项定位并只修正测试的反射调用方式：
  1. `[object[]]@($mounted)` 在 PowerShell 5.1 会把单个 `bool[]` 变量展开为多个 `bool` 参数，导致 `BuildPrefixCosts(bool[])` 反射调用报参数数量不匹配；改为一元逗号包装 `[object[]]@(,$mounted)`（空数组同理 `,[bool[]]@()`；`$First` / `$Second` / `$foot800` / `$cav2000` 同样处理）。
  2. `New-Object 'System.Int32[][]' 2` 返回的数组被 PSObject 包装，反射传给 `PlanInitialCounts(int[],int[][],int)` 时报无法从 `PSObject` 转为 `Int32[][]`；改用 `[int[][]]::new(2)`，数组内容与断言保持不变。
  3. 实现初版 `PlanInitialCounts` 的余量分配循环在余数已耗尽时会把最优侧重置为 0，导致 2000v2000 全骑兵用例死循环；测试进程被手动终止，随后在实现中跳过 `remainders[i] < 0` 的侧并重新构建。
- **GREEN（最终）**：完整套件 `RESULT passed=534 failed=0`，退出码 0（`D:\dsh-work\FreeBattleSize-research\v029-green.log`；由 Windows PowerShell 5.1 执行，`-ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.9-agent-slot-budget`，`-McmDll` 指向游戏模块 `MCMv5.dll`）。既有 423 项全部通过。
- 新增 111 项覆盖：
  1. 版本 `free-battle-size/0.2.9-mount-death`、`RuntimeState` 范围 400..8160 / 默认值 / 补丁标志、`SubModule.xml` 0.2.9、默认模板头与两个新键。
  2. 配置读取：缺失或非法值时默认 4800 / true；解析 false；越界 9999 夹到 8160 并记录精确 `CONFIG_RANGE_CLAMP key=max_agent_slots requested=9999 min=400 max=8160`。
  3. MCM 真实反射：两个属性的类型、标签、分组 `性能预算`、顺序、`RequireRestart=false`、提示关键词、范围与默认值；写回分别只改对应键、日志精确格式、冷启动/改值/回切字节一致、缺键追加、写盘锁失败保留旧值与文件字节、无临时/备份残留、模块目录不可用日志 `_REJECTED`、`ReconcileAgentSlotBudgetFromRuntime` 只改设置对象不写盘不改运行字段。
  4. 纯函数：`ComputeSlotCost` 四组合；`BuildPrefixCosts` 累计成本与空列表 `[0]`；`FindMaxAffordableCount` 从 -1 到 100 的边界；`PlanInitialCounts` 800v800 骑兵 4800 不变、2000v2000 骑兵 4800→1200v1200、3200→800v800、8160→2000v2000、混合 [0,2,3,5] 与 [0] 预算 4→(2,0)、10:5 比例预算 10→7:3、预算 0→(0,0)、不对称 20:50 成本 2/1 预算 40 不超预算且严格低于请求。
  5. 真实 Harmony 2.4.2：独立 id `freebattlesize.offline-agent-slot-budget-contract` 调 `TryInstall` 返回 true 并置 `AgentSlotBudgetPatched`；日志含精确 id/目标/prefix；`PatchProcessor.GetPatchInfo(MissionBattleSideSpawnContext.SpawnTroops)` 中恰好一个本模组 prefix；直接调用已安装 prefix 且 `__instance=null` 时不改 `number`、不抛异常、不写 `AGENT_BUDGET_ERROR`；`Reset()` 后 `PlanScaled=false`、`ReinforcementsAllowed=0`、`ReinforcementsBlocked=0`；`UnpatchAll` 后本模组 prefix 归零。
- **未覆盖**：离线测试没有真实 `Mission` / `MissionBattleSideSpawnContext` / 兵种预留列表，不能证明实局中初始预留兵种构成、缩放后阵型部署、援军配额与双方实际人数、性能收益或与衣谷/其它模组共存；真实游戏验证以用户实机日志为准。

## 6. 构建与部署证据

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File D:\dsh-work\.agents\worktrees\free-battle-size\FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.9-agent-slot-budget`（exit 0）。staging：`D:\dsh-work\FreeBattleSize-research\build-v0.2.9-agent-slot-budget`。
- staging 文件哈希：

| staging 文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml` | 1020 | `B16C8F6420A43B45CB73FB17D53378776FE7C16B63BF22A7EE281234C22AADC6` |
| `config.txt`（模板默认 target 2000 / siege 1000） | 1605 | `ECF20C0229D0F932F1ABC0AA806B65056854A352A6C1329CBD8A16B636581CC4` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll`（最终） | 62976 | `15CABB4498D8AA163D3BEE23074F9978478BFE7901348FC847CD4DA0A65FF22E` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（本次重编译 staging） | 105255 | `86FE1EBD2E18FB725CB5806C7C77875E6FAC1A001A2E7D0294E18CD6C85FB5DA` |
| `build-manifest.json` | 725 | `59F03FFDB9AF9C3F5C0DC224F71F4DBBA1886794319BDF74B967DC721AF12740` |

- **Native DLL 未替换**：`git diff --stat -- FreeBattleSize/native` 为空，原生源码未改。staging 重编译的 Native 哈希与已安装 `9BF2...` 不同；沿用 v0.2.8 部署策略，保留已安装 `FreeBattleSize.Native.dll`，只替换托管 DLL。`build-manifest.json` 描述 staging 默认产物，已安装文件权威清单为 `install-manifest.json`。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v029.ps1`。部署前确认无 `Bannerlord*` 进程；把旧安装模块（v0.2.8，12 个文件含 5 个日志，共 3,213,245 字节）完整备份到 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.9-agent-slot-budget-20261225\FreeBattleSize`，逐文件比对相对路径 / 字节 / SHA-256 均无差异。
- 部署到 `D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\FreeBattleSize`：复制 staging 的 `SubModule.xml`、最终托管 `FreeBattleSize.dll`、`build-manifest.json` 与工作树 `README.md`；保留已安装 `FreeBattleSize.Native.dll`。没有用 staging 模板覆盖用户配置：以旧安装 `config.txt` 为首行头注释 `0.2.9` 的基础，末尾追加两项注释与 `max_agent_slots=4800` / `agent_slot_budget_enabled=true`；用户原值 `enabled=true`、`target_battle_size=4000`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true` 原样保留。配置保持 UTF-8 无 BOM、LF（首字节 `35,32,70`）。
- 已安装文件实际回读（与 `install-manifest.json` 一致）：

| 已安装文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.9） | 1020 | `B16C8F6420A43B45CB73FB17D53378776FE7C16B63BF22A7EE281234C22AADC6` |
| `config.txt`（用户值 target 4000 / siege 2000 / 新项 4800+true） | 1581 | `48B9AD2599AC58198CD3328D60660ED3A53574ED797E63CDF1DC63641D61802C` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 62976 | `15CABB4498D8AA163D3BEE23074F9978478BFE7901348FC847CD4DA0A65FF22E` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留已验证文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json`（staging 产物清单） | 725 | `59F03FFDB9AF9C3F5C0DC224F71F4DBBA1886794319BDF74B967DC721AF12740` |
| `README.md`（工作树 v0.2.9） | 35458 | `1F048287495CF800859DB801163638C6689C356839DAC33EB565A3519E8A85A9` |
| `install-manifest.json`（权威已安装清单） | 1121 | `7249B86D7788FA860B433904AD4CC6740D9CC9845BB09E8C56A2E62F4ED682E0` |

- 部署前后 5 个 `logs\*.log` 文件路径 / 字节 / SHA-256 全部一致（`runtime.log` `C5CC0BD...` / 3,003,502 字节，其余 4 个旧日志不变）；未启动游戏，未修改存档、`BannerlordConfig.txt`、启动器配置、衣谷或官方模块文件。

## 7. 未验证、局限与回退

- **未实机验证**：部署期间没有启动游戏。离线测试只验证纯算法、配置/MCM 持久化、反射目标与真实 Harmony 安装，不能证明：实局中 `_spawnLogic` / `_battleSideSpawnContexts` / `_reservedTroops` 反射读取的兵种构成与 `SpawnWithHorses` 状态始终正确；初始缩放后原版部署阶段已生成的阵型计划、预留兵与后续援军配额的实际配合；`agents.IsHuman || IsMount` 对存活槽位的统计与真实占用一致；援军阻塞后游戏是否持续重试以及实际性能收益；衣谷或其它模组是否也改写 `SpawnTroops` / 初始生成路径。以上以 `runtime.log` 与用户实战反馈为准。
- 设计上，若原始双方累计成本超过预算，初始生成会按人数比例缩放，因此被缩减的初始预留兵可能仍留在原版 `_reservedTroops` 中并在后续作为援军候选，具体总兵力表现、阵型部署与援军批次行为未实测；玩家英雄强制骑马、无马配置、纯骑兵/纯步兵/混编与高预算档位也需实机确认。
- 建议验收（完全退出并重启游戏加载新 DLL 后）：
  1. 查看 `Modules\FreeBattleSize\logs\runtime.log`：`SUBMODULE_LOAD` 应有 `version=free-battle-size/0.2.9-mount-death`、`agent_slot_budget_enabled=True`、`max_agent_slots=4800`；安装行应有 `AGENT_BUDGET_PATCH_OK harmony=... target=MissionBattleSideSpawnContext.SpawnTroops prefix=SpawnTroopsPrefix`；`GAME_READY` 应有 `agent_slot_budget_patched=True`。若出现 `AGENT_BUDGET_PATCH_FAILED` 或 `AGENT_SLOT_BUDGET_FALLBACK`，本功能不会缩放/拦截但不应影响其它层，请把该行发回并确认人数/骑术/坐骑功能仍正常。
  2. 打开 MCM → FreeBattleSize → `性能预算`，应看到“启用 Agent 槽位预算”（默认开）与“最大 Agent 槽位预算”（默认 4800，范围 400–8160）；可先试 4800，若卡顿或异常再试 3200 或将开关关闭验证下一场是否恢复；改值应写回 `config.txt` 并记录 `AGENT_SLOT_BUDGET_UI_SET ... persisted=true` / `MAX_AGENT_SLOTS_UI_SET ... persisted=true`。
  3. 进入一场野战：`runtime.log` 应有 `AGENT_SLOT_BUDGET_PLAN budget=.. requested_defender=.. requested_attacker=.. planned_defender=.. planned_attacker=.. scaled=..`；若双方总成本超过预算，`scaled=true` 且 `planned_*` 小于 `requested_*`。战斗中预算用满后应出现 `AGENT_SLOT_BUDGET_REINFORCEMENT_BLOCKED` 或 `..._LIMITED`（同一次阻塞只记一次）；`MISSION_FINISH` 的 `agent_slot_plan_scaled=.. reinforcements_allowed=.. reinforcements_blocked=..` 可用于对照。若开关为开、钩子已装但整场 `scaled=false` 且计划等于请求，可能本场成本未超预算或反射读取到的兵种构成/上下文与预期不同，请把该场 `AGENT_SLOT_BUDGET_PLAN` 与 `MISSION_INIT` 发回。
  4. 若出现 `AGENT_BUDGET_ERROR`，或人数异常减少、阵型/援军卡住、崩溃、明显卡顿，可先在 MCM 关闭槽位预算（下一场生效）或把 `agent_slot_budget_enabled=false` 写回 `config.txt` 并重启验证是否由本功能引起；需要完整回退时，删除 / 改名当前 `Modules\FreeBattleSize`，把 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.9-agent-slot-budget-20261225\FreeBattleSize` 复制回 `Modules\FreeBattleSize`，即可恢复 v0.2.8 模块、旧配置与旧日志。
- 本轮未在真实游戏运行；最终状态以部署后文件哈希、离线测试日志与本证据文档为准。
