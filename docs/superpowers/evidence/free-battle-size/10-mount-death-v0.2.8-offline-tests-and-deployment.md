# FreeBattleSize v0.2.8：骑手退场时坐骑一并阵亡（离线契约测试与部署）

- 日期：2026-12-21
- 适用环境：《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包；Bannerlord.Harmony 2.4.2；MCMv5
- 前置版本：v0.2.7（玩家骑术操控封顶，提交 `40dad10`）。**本文所有测试均为离线反射/Harmony 契约测试；部署期间没有启动游戏，实际战斗击杀、衣谷共存与性能收益仍待用户实机验证。**

## 1. 起因、已确认方案与范围

- 用户请求（m07724）：骑手 / 骑兵死亡时把马匹一并杀死，以降低无主马匹继续占用 AI、物理等资源的性能损耗，并提供开关控制该功能是否开启。
- 只读调查发现衣谷自带的 `PatchAgent` 只在骑手 `Agent.Die` 且仍有坐骑时以 80% 概率调用 `mount.Retreat(...)`，并不是让马匹一并阵亡；本模组不改衣谷代码或文件，而是在自己模块里另加可独立关闭的 Harmony postfix。
- 用户以「A」批准方案（m05878 / m07891）：**骑手阵亡（`AgentState.Killed`）或被击晕退场（`AgentState.Unconscious`）时，其坐骑一并阵亡；默认开启；覆盖所有人类骑兵，包括玩家；关闭即保持原版 / 衣谷处理。** 原提案只写“死亡”，经澄清后明确包含击晕退场；两者都是原版从任务移除骑手的终态。
- 不在范围：主动下马、溃逃（`Routed`）、仍由其他骑手骑乘的马匹；不改变游戏平衡数值、不改衣谷 / 官方 DLL、不改存档、不替换衣谷 `Retreat` 行为、不宣称已测得帧率提升。

## 2. 机制、挂钩与失败关闭依据

- 反编译依据（`D:\dsh-work\FreeBattleSize-research\vanilla-decompiled\mountandblade-project\TaleWorlds.MountAndBlade\`）：
  - `Agent.cs:4644` `Agent.Die(Blow b, KillInfo overrideKillInfo = KillInfo.Invalid)` 把 `Health` 置零并调用原生 `MBAPI.IMBAgent.Die`；`AgentState` 位于 `TaleWorlds.Core` 命名空间。
  - `Agent.cs:1001` `MountAgent` / `RiderAgent` 读取 `_cachedMountAgent` / `_cachedRiderAgent`；`Agent.cs:1813-1831` 的 `UpdateMountAgentCache` / `UpdateRiderAgentCache` 维护这两个缓存及 `Mission` 的无主坐骑列表。
  - `Mission.cs:2990` 起 `Mission.OnAgentRemoved(Agent affectedAgent, Agent affectorAgent, AgentState agentState, KillingBlow killingBlow)` 是骑手从任务移除时的内部回调；回调内还维护战役移除计数、清理主代理与列表、调用 `affectedAgent.OnRemove()` 等。因而不在移除回调内部直接 `Die`，而是只入队、下一任务刻再处理。
- `FreeBattleSize/src/MountDeathPatches.cs`（新文件，239 行）：
  - 纯决策 `IsTerminalRiderState(state) = state == Killed || state == Unconscious`；`ShouldQueueMount(enabled, riderIsHuman, stateIsTerminal, mountPresent)` 四项全真才入队；`ShouldKillQueuedMount(enabled, sameMission, mountIsActive, mountIsAlive, hasOtherRider)` 为 `enabled && sameMission && active && alive && !hasOtherRider`。
  - `OnAgentRemovedPostfix(Agent affectedAgent, AgentState agentState)`（L100）只读取回调的 `affectedAgent` 与 `agentState`（Harmony 允许 postfix 参数为原方法的子集）。入队条件是：`RuntimeState.Enabled && RuntimeState.KillMountOnRiderDeath`；受影响者非空、是人类、状态是 `Killed` / `Unconscious`；`mount = affectedAgent.MountAgent` 非空、不是骑手本人、`mount.IsMount`；坐骑 `IsActive()` 且 `Health > 0`；`Mission.Current` 非空、尚未 `MissionEnded`，骑手与坐骑的 `Mission` 都是该任务；`mount.RiderAgent` 为空或仍是该受影响骑手。同一任务、同一坐骑只保留一个队列项。入队后不调用任何击杀 API。
  - `TryInstall(Harmony)`（L63）反射查找 `Mission` 上名为 `OnAgentRemoved` 且 4 个参数的实例方法，挂 `OnAgentRemovedPostfix`。成功后 `RuntimeState.MountDeathPatched = true` 并写 `MOUNT_DEATH_PATCH_OK harmony=<harmony.Id> target=Mission.OnAgentRemoved postfix=OnAgentRemovedPostfix enabled=<Enabled && KillMountOnRiderDeath>`；任何失败只置 `false` 并写 `MOUNT_DEATH_PATCH_FAILED`，不影响人数、技能或骑术层。
  - `FlushPending()`（L146）由现有 `BattleSizeObserver.OnMissionTick` **一进入就调用**，早于 1 Hz 心跳节流；用锁保护队列并用 `_flushing` 防重入，逐个取出处理。`Process(item)`（L187）先复检：开关仍开；任务未变、仍为当前任务且未结束；坐骑仍活跃且存活；当前没有其他骑手（当前骑手为空或仍是原骑手）。任一不满足就 `Skip("recheck-failed")`（或关开关时 `Skip("disabled")`），不会误杀换骑 / 已死 / 已离场的坐骑。复检全部通过后调用 `mount.Die(new Blow(-1), Agent.KillInfo.Invalid)`（L214），以负 owner id 避免把击杀归给某位英雄，并记录 `MOUNT_KILLED`。
  - 入队 / 执行 / 刷新分别捕获异常并写 `MOUNT_DEATH_QUEUE_ERROR` / `MOUNT_DEATH_KILL_ERROR` / `MOUNT_DEATH_FLUSH_ERROR`，不向原版回调或渲染循环抛出；前 20 次跳过写 `MOUNT_DEATH_SKIPPED reason=.. skipped=..`。`Reset()` 清空队列与计数，在 `OnBehaviorInitialize`、子模块卸载与战斗结束时调用；`KilledCount` / `SkippedCount` / `PendingCount` 写入 `MISSION_FINISH`。
- 选择挂在 `Mission.OnAgentRemoved` 而不是 `Agent.Die` / `Agent.UpdateDrivenProperties` 等：衣谷 `HarmonyTargetGuard` 的严格保护名单包含 `Agent.UpdateDrivenProperties` 与 `AgentDrivenProperties.UpdateDrivenProperties`（v0.2.7 已据此避开）；本补丁不触碰它们或任何 GameModel。`Mission.OnAgentRemoved` 是任务移除回调，且这里仅添加 postfix 观察者，不改原方法执行。衣谷是否在其它版本改变该回调或加守卫未实测，以启动日志及实机行为为准。
- 现有 `BattleSizeObserver.OnMissionTick` 在任何情况下都先 `FlushPending()`（空队列是廉价空操作）。`RuntimeState.Enabled=false` 时不会安装本补丁；专项开关关闭时 postfix 入队 / flush 都立即返回。

## 3. 配置、MCM 与日志契约

- `kill_mount_on_rider_death`（布尔，默认 `true`）：模板配置与已安装配置都包含该键。`RuntimeState.LoadConfig` 每次加载先重置为 `true`，解析失败或旧配置缺键保持默认 `true`；MCM 改值通过 `TryApplyUiKillMountOnRiderDeath(bool, out bool)` 用与既有设置相同的原子写盘（仅替换该键行），写成功才更新运行时，写失败保持旧值，下一场战斗读取新值，无需重启游戏。手动改配置文件后需重启游戏才重新读取。
- `FreeBattleSize/src/FbsMcmSettings.cs`：新增 `KillMountOnRiderDeath` 属性，特性 `[SettingPropertyBool("骑手退场时坐骑一并阵亡", Order = 0, RequireRestart = false, HintText = "开启后，骑手阵亡或被击晕退场时，其坐骑会在下一任务刻（最迟约一帧后）被一并杀死，避免无主马匹继续消耗性能。对所有骑兵生效（包括玩家）；主动下马、溃逃或仍被其他骑手骑乘的马匹不受影响。关闭后保持原版/衣谷行为。修改会写回本模组的 config.txt，并在下一场战斗生效，无需重启游戏。")]`、`[SettingPropertyGroup("坐骑处理", GroupOrder = 3)]`。setter 调用 `TryApplyUiKillMountOnRiderDeath` 并只在值变化或写回被拒时通知属性变化；新增 `ReconcileKillMountOnRiderDeathFromRuntime(bool)` 供设置就绪时同步运行时字段。
- 日志：
  - 安装：`MOUNT_DEATH_PATCH_OK harmony=.. target=Mission.OnAgentRemoved postfix=OnAgentRemovedPostfix enabled=..` 或 `MOUNT_DEATH_PATCH_FAILED ...`。
  - 启动 / 设置 / 任务：`SUBMODULE_LOAD`、`GAME_READY`、`MCM_SETTINGS_READY`、`MISSION_INIT` 记录 `kill_mount_on_rider_death=..`，`GAME_READY` / `MISSION_INIT` 记录 `mount_death_patched=..`（`mount_death_patched=True` 只表示钩子装上，是否实际启用还看 `kill_mount_on_rider_death` 和全局 `enabled`）。
  - MCM 写入：`MOUNT_DEATH_UI_SET old=.. requested=.. applied=.. persisted=true path=.. next_battle=true`；失败保留旧值并记 `MOUNT_DEATH_UI_SET_FAILED ...`；模块目录不可用记 `MOUNT_DEATH_UI_SET_REJECTED ... reason=module-root-unavailable`。
  - 实局：`MOUNT_KILLED reason=rider-removed rider_index=.. mount_index=.. rider_state=..`；`MOUNT_DEATH_SKIPPED reason=disabled|recheck-failed skipped=..`（每场最多前 20 条）；`MOUNT_DEATH_QUEUE_ERROR` / `MOUNT_DEATH_FLUSH_ERROR` / `MOUNT_DEATH_KILL_ERROR`。`MISSION_FINISH` 记录 `mount_deaths_killed=.. mounts_skipped=.. mounts_pending=..`。

## 4. 改动清单（相对 v0.2.7 / 提交 `40dad10`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/MountDeathPatches.cs` | 新增：终态 / 入队 / 复检纯函数、`Mission.OnAgentRemoved` postfix 与队列、下一任务刻刷新与诊断计数。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 模块版本改 `free-battle-size/0.2.8-mount-death`；新增 `KillMountOnRiderDeath=true` / `MountDeathPatched=false` 与加载重置、`enabled` 缺省值、解析 `kill_mount_on_rider_death`；默认配置模板头改 0.2.8 并追加说明与默认值；新增 `TryApplyUiKillMountOnRiderDeath`；加载时在骑术层后调用 `MountDeathPatches.TryInstall`，失败清理；`BattleSizeObserver` 初始化 / 改 tick 入口 / 结束清理与日志接入。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | 新增 `KillMountOnRiderDeath` 设置、分组“坐骑处理”、写回拒绝回退、`ReconcileKillMountOnRiderDeathFromRuntime` 与就绪日志字段。 |
| `FreeBattleSize/build.ps1` | 编入 `src/MountDeathPatches.cs`；其余引用与原生构建不变。 |
| `FreeBattleSize/module/SubModule.xml` | `<Version value="v0.2.8" />`。 |
| `FreeBattleSize/module/config.txt` | 头注释改 0.2.8，末尾追加两项说明与 `kill_mount_on_rider_death=true`；模板默认野战 2000 / 攻城 1000 不变。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 347 项扩至 423 项（新增 76 项覆盖，见下）；UTF-8 **BOM** 保留、LF、语法解析 0 错。 |
| `FreeBattleSize/README.md` | 顶部状态、版本与回退列表、MCM / 手动配置用法、日志说明、已知边界与离线证据路径更新到 v0.2.8。 |
| `docs/superpowers/evidence/free-battle-size/10-mount-death-v0.2.8-offline-tests-and-deployment.md` | 本文件。 |

## 5. 测试证据（TDD，Windows PowerShell 5.1）

- 基线：v0.2.7 完整套件 `RESULT passed=347 failed=0`（exit 0）。
- **RED**：先把测试契约改到 v0.2.8（版本 / header / 新 RuntimeState 字段 / MCM 新属性 / config key / `TryApplyUiKillMountOnRiderDeath` / Reconcile / `MountDeathPatches`），在尚未改产品代码时对旧 v0.2.7 构建运行：`RESULT passed=345 failed=17`，退出码 1（`D:\dsh-work\FreeBattleSize-research\v028-red.log`）。失败均属于新契约，之后才写生产实现。
- 首次构建成功（exit 0）后首轮 GREEN：`RESULT passed=422 failed=1`（exit 1）。唯一失败是测试要求的 MCM 提示词“所有骑兵”“包括玩家”未原样出现（实现写成“所有人类骑兵……包括玩家”）。把提示改为“对所有骑兵生效（包括玩家）”后通过；**没有放宽或删除测试断言**。重新构建，托管 DLL 哈希由首轮 `A8ED0B...` 变为最终 `1AA7F3...`。
- **GREEN（最终）**：完整套件 `RESULT passed=423 failed=0`，退出码 0（`D:\dsh-work\FreeBattleSize-research\v028-green-2.log`；由 Windows PowerShell 5.1 执行，`-ArtifactsDir build-v0.2.8-mount-death`、`-McmDll` 指向游戏模块的 `MCMv5.dll`、`-GameBinDir` 指向游戏原生 bin）。所有 347 项既有回归通过。
- 新增 76 项覆盖：
  1. 版本常量 / 模块 XML / 默认模板 header 0.2.8，`kill_mount_on_rider_death` 默认 true、shipped config 含 true、旧配置缺键或非法值回退 true、加载 false、`enabled` 相关既有行为。
  2. 真实 MCM 反射：新属性 Bool、DisplayName、HintText 关键词、`RequireRestart=false`、分组 `坐骑处理` / GroupOrder 3、默认 true；`TryApplyUiKillMountOnRiderDeath` 写回仅替换该 key、日志字段、冷启动 / 热改 / 回切字节恢复、缺失键追加、写盘锁失败保持运行时与配置不变、目录不可用拒绝、`Reconcile...` 只同步对象不写盘。
  3. 纯函数：`IsTerminalRiderState` 对 `Killed` / `Unconscious` 为真、`Active` / `Routed` 为假；`ShouldQueueMount` 4 输入逐项否决；`ShouldKillQueuedMount` 5 输入逐项否决（含不同 / 已结束任务、未激活、已死、另一骑手）。
  4. `MountDeathPatches` 反射生命周期：`Reset` 清队列与计数、空队列 `FlushPending` 为无害空操作、状态属性存在、postfix 精确只消耗 `Agent` 与 `TaleWorlds.Core.AgentState` 两个参数、`Mission.OnAgentRemoved(Agent,Agent,AgentState,KillingBlow)` 真实存在且可安装。
  5. 真实 Harmony 2.4.2：测试用独立 id `freebattlesize.offline-mount-death-contract` 调 `TryInstall` 返回 true、置 `MountDeathPatched`、日志含 id 与目标；`PatchProcessor.GetPatchInfo(Mission.OnAgentRemoved)` 中恰好一个本模组 postfix；直接调用已安装 postfix（null / `Killed`）不抛异常、不写 `MOUNT_DEATH_QUEUE_ERROR`、空队列刷新不写 `MOUNT_DEATH_KILL_ERROR`；`UnpatchAll` 后该 postfix 归零。
- **未覆盖**：离线测试没有真实 `Mission` / `Agent` 战斗对象，没有实际执行 `mount.Die`，也没有端到端断言 `OnAgentRemoved` → 入队 → 下一 tick 击杀；它验证的是契约、纯决策、配置 / MCM 持久化、反射目标与真实 Harmony 安装。

## 6. 构建与部署证据

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.8-mount-death`（exit 0）。产物 staging：`D:\dsh-work\FreeBattleSize-research\build-v0.2.8-mount-death`。
- staging 文件哈希（`build-manifest.json`，其中 config 为模板默认 `target_battle_size=2000`）：

| staging 文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml` | 1020 | `30B18E3D9A06B395099CB97340D555EF43635F64833BFC7B9221B3B13B1630A7` |
| `config.txt`（模板默认） | 1241 | `EB76B395A9AF2D2A2F67F6CA7A8AD8EE7E54E81C8F06FFFAFAAC8C221414A792` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll`（最终） | 51200 | `1AA7F30ED3BBFB48AB0303FD8D5E928DAA0B910B8652B0993041AB3ECE400025` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（本次重编译的 staging 产物） | 105255 | `CE4D8CFB082DC4DD1DE1000899081B98BF3F54DC067AC11739FF4DCD9970C25E` |
| `build-manifest.json` | 725 | `8D500AAC105BED5ECF7A9FED7879C13289373884084678129965B312BAF4E1BA` |

- **Native DLL 未替换**：`git diff --stat -- FreeBattleSize/native` 为空，原生源码未改。staging 重新用 gcc 编译出的 Native 哈希与已安装的 `9BF2...` 不同；为不引入未实机验证的原生二进制变化，部署**保留 v0.2.6 已验证的 `FreeBattleSize.Native.dll`（`9BF2...`）**，只替换托管 DLL。`build-manifest.json` 描述的是 staging 默认产物，所以其中 Native 哈希与已安装不同；已安装文件的权威清单是 `install-manifest.json`。
- 部署前确认没有 `Bannerlord*` 进程。把旧安装模块（v0.2.7，12 个文件含 5 个日志，共 1,244,346 字节）备份到 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.8-mount-death-20261221\FreeBattleSize`，逐文件比对相对路径 / 字节 / SHA-256 均无差异。
- 部署到 `D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\FreeBattleSize`：复制 staging 的 `SubModule.xml`、最终托管 `FreeBattleSize.dll`、`build-manifest.json`，复制工作树 `README.md`；`FreeBattleSize.Native.dll` 保留已安装文件。**没有用 staging 模板覆盖用户配置**：以旧安装 `config.txt` 为底，仅把首行头注释 `0.2.7` 改 `0.2.8`，末尾追加两项注释与 `kill_mount_on_rider_death=true`；用户原值 `enabled=true`、`target_battle_size=4000`、`siege_battle_size=1000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true` 原样保留。配置保持 UTF-8 无 BOM、LF。
- 已安装文件实际回读（与 `install-manifest.json` 一致）：

| 已安装文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.8） | 1020 | `30B18E3D9A06B395099CB97340D555EF43635F64833BFC7B9221B3B13B1630A7` |
| `config.txt`（用户值 target 4000 / siege 1000 / 新项 true） | 1222 | `43BD7A0559C57255D0DD2FB84E019B2BE105A0612A3B790F2B16F0C44A81A089` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 51200 | `1AA7F30ED3BBFB48AB0303FD8D5E928DAA0B910B8652B0993041AB3ECE400025` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留已验证文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json`（staging 产物清单） | 725 | `8D500AAC105BED5ECF7A9FED7879C13289373884084678129965B312BAF4E1BA` |
| `README.md`（工作树 v0.2.8） | 29270 | `E85C0D32ECCE09E3AB364FB72A4DE16BD25CB35325F7D3A3E614C30A76554C4A` |
| `install-manifest.json`（权威已安装清单） | 1025 | `CC42EE446168BF6F240A740B6CD5E63962D15E97C2287576E50FB716CDC6AF03` |

- 部署前后 5 个 `logs\*.log` 文件的路径 / 字节 / SHA-256 全部一致（未改动、未启动游戏）；未修改存档、`BannerlordConfig.txt`、启动器配置、衣谷或官方模块文件。

## 7. 未验证、局限与回退

- **未实机验证**：部署期间没有启动游戏。离线测试不能证明：衣谷环境下 `Mission.OnAgentRemoved` 的 postfix 确实在每次骑手退出时执行且不被其它守卫摘除；原版移除时 `affectedAgent.MountAgent` 缓存仍为预期坐骑、下一任务刻 `mount.Die(new Blow(-1), ...)` 可安全生效；衣谷 `PatchAgent` 的 80% `Retreat` 与本补丁同时存在时的实际先后与效果；实际帧率 / agent 数收益或大量坐骑同一刻死亡是否带来峰值卡顿；与其它补丁 `Mission.OnAgentRemoved`、`Agent.Die` 或复活 / 夺马 / 转乘类模组的兼容性。这些都以用户实机日志为准。
- 设计上最多在骑手移除后的下一任务刻执行（约一帧延迟）。仅处理 `Killed` / `Unconscious` 两种终态；`Routed`、主动下马、没有存活 / 活跃坐骑、任务切换 / 结束、或当前有其他骑手的马不会杀。若坐骑在下一 tick 前已死 / 不再活跃 / 任务改变，记录 `MOUNT_DEATH_SKIPPED reason=recheck-failed` 并跳过。
- 建议验收（完全退出并重启游戏加载新 DLL 后）：
  1. 查看 `Modules\FreeBattleSize\logs\runtime.log`：`SUBMODULE_LOAD` 应有 `version=free-battle-size/0.2.8-mount-death`、`kill_mount_on_rider_death=True`；安装行应有 `MOUNT_DEATH_PATCH_OK harmony=... target=Mission.OnAgentRemoved postfix=OnAgentRemovedPostfix enabled=True`；`GAME_READY` 应有 `mount_death_patched=True` 与 `kill_mount_on_rider_death=True`。若出现 `MOUNT_DEATH_PATCH_FAILED`，本功能不会生效但不应影响其它层，请把该行发回，并确认人数 / 骑术功能仍正常。
  2. 打开 MCM → FreeBattleSize → `坐骑处理`，应看到“骑手退场时坐骑一并阵亡”开关，默认开启。可先在开启状态打一场骑兵战斗，再切到关闭验证下一场不再由本功能击杀；改值应写回 `config.txt` 的 `kill_mount_on_rider_death` 并记录 `MOUNT_DEATH_UI_SET ... persisted=true`（手动改文件则需重启生效）。
  3. 在开启状态下，观察有骑手阵亡 / 被击晕的战斗：`runtime.log` 应出现 `MOUNT_KILLED reason=rider-removed rider_index=.. mount_index=.. rider_state=Killed`（或 `Unconscious`）；`MISSION_FINISH` 的 `mount_deaths_killed=..` 应大于 0。若开关为开、钩子已装但整场没有 `MOUNT_KILLED`，可能移除时已取不到坐骑缓存 / 被衣谷或其它模组改变路径 / 战场没有相应事件，请把该场日志发回。
  4. 若出现 `MOUNT_DEATH_QUEUE_ERROR`、`MOUNT_DEATH_FLUSH_ERROR`、`MOUNT_DEATH_KILL_ERROR`，或坐骑异常死亡 / 卡顿 / 崩溃，先在 MCM 关闭该开关（下一场生效）或把 `kill_mount_on_rider_death=false` 写回 `config.txt` 并重启，确认是否由该功能引起；需要完整回退时，删除 / 改名当前 `Modules\FreeBattleSize`，把 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.8-mount-death-20261221\FreeBattleSize` 复制回 `Modules\FreeBattleSize`，即可恢复 v0.2.7 模块、旧配置与旧日志。
- 本轮未在真实游戏运行；最终状态以部署后文件哈希、离线测试日志与本证据文档为准。
