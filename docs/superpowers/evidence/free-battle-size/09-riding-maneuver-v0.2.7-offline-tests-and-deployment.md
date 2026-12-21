# FreeBattleSize v0.2.7：玩家骑术操控封顶（离线契约测试与部署）

- 日期：2026-12-21
- 适用环境：《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包；Bannerlord.Harmony 2.4.2；MCMv5
- 前置版本：v0.2.6（独立攻城人数）。**本文所有测试均为离线反射/Harmony 契约测试，部署期间未启动游戏；骑术操控手感与默认 330 是否合适仍待用户实机验证。**

## 1. 起因与范围

- 用户反馈（m06194）：骑马技能等级太高后按 A/D 转向过快、会原地转圈。只读存档实测主英雄 `Riding=902`。
- 根因：原版 `SandboxAgentStatCalculateModel.SetMountedAgentProperties` 计算坐骑机动 `MountManeuver`（`DrivenProperty` 92）时，`HorseManeuver` 技能因子按有效骑术每级增加，且 `The Way of the Saddle` 在史诗特长阈值（原版 250）以上每点再加 `+0.3`；两者都进入同一结果值。技能上限补丁只改学习/成长上限，不会降低已经达到的 902，且实际转向贡献会被原版公式放大。
- 用户选择的方案：给 FreeBattleSize 增加**玩家专属骑术操控封顶**。默认上限 330，允许 100..1024，可在 MCM 关闭。只对当前主英雄本人骑乘的马匹，将 `MountManeuver` 中由骑术技能和上述特长贡献的部分按“上限等级”重算；不降低骑术等级或经验，不改速度，不影响同伴/AI，不改原版模型类，不写存档。
- 不在范围：降低/重置角色技能数值、改变马匹速度或马具属性、修改其它 `DrivenProperty`、调整 AI 骑术、为每个坐骑建立独立设置。

## 2. 机制、挂钩依据与边界

- 纯函数 `RidingCapPatches.CapManeuver(actual, ground, effectiveRiding, cap, epicThreshold, wayBonusPerPoint, maneuverFactorPerPoint)`（`FreeBattleSize/src/RidingCapPatches.cs:37`）：
  - `groundManeuver` 已包含非骑术贡献（例如马具缺失修正）；`way` 加成按 `max(0, min(effectiveRiding, cap) - epicThreshold) * wayBonusPerPoint` 重算（原版在阈值之上按超出点数计），`HorseManeuver` 因子按 `min(effectiveRiding, cap)` 重算。它从 `actual` 反推出不含骑术的乘数/加数，再以限制后的等级重建结果，从而保留其它已知/未知贡献。
  - 实际值低于 `ground`、不超过上限、输入非正/非有限、异常参数或无法证明可安全降低时一律透传；只有重建结果严格小于当前值才写入，**封顶不会把结果抬高**。
- 运行时截取点（`CapMountManeuverPrefix`，`FreeBattleSize/src/RidingCapPatches.cs:100`）只在同时满足以下条件时生效：
  1. `RuntimeState.Enabled`、`RidingCapEnabled`、`RidingCapPatched` 均为真；
  2. `propertyEnum == DrivenProperty.MountManeuver`；
  3. 当前处于 `Agent.InitializeAgentProperties` / `Agent.UpdateAgentProperties` 建立的属性更新上下文，且 `__instance` 就是该上下文 Agent 的 `AgentDrivenProperties`（`ReferenceEquals`，避免改写其它 Agent 或 UI 临时对象）；
  4. 可取得当前战役/任务模型，`agent.RiderAgent != null && IsMainAgent`；
  5. 主英雄的有效骑术高于当前 `RidingCap`。
  随后从 `spawnEquipment` 读取坐骑与马具，调用 `mount.GetModifiedMountManeuver(ref harness)` 取得 ground 值，并从游戏模型取史诗阈值、玩家是否拥有 `TheWayOfTheSaddle` 特长及加成参数；仅在 `HorseManeuver` 是 `AddFactor` 且基础值为 0 时按原贡献替换。任何异常被捕获并记录 `RIDING_CAP_ERROR`，不阻断原版属性写入。
- 挂钩点为何选这三个：反编译 `TaleWorlds.MountAndBlade.Agent.InitializeAgentProperties(Equipment, AgentBuildData)` 会初始化属性并进入 `AgentDrivenProperties.UpdateDrivenProperties`；`Agent.UpdateAgentProperties()` 更新属性；原版模型写入 `agentDrivenProperties.MountManeuver` 时走属性 setter，最终调用 `AgentDrivenProperties.SetStat(DrivenProperty, float)`。衣谷 `HarmonyTargetGuard` 的保护名单包含 `Agent.UpdateDrivenProperties` 与 `AgentDrivenProperties.UpdateDrivenProperties`，不包含本次的 `InitializeAgentProperties`、`UpdateAgentProperties()`、`SetStat`。对衣谷已安装 postfix 的审阅未发现它们写入 `MountManeuver`，因此不会覆盖本补丁的结果。
- 上下文用 `[ThreadStatic]` 保存，`BeginStatsContext` / `EndStatsContext` 支持嵌套并恢复外层；无战役、空闲调用、其它 `AgentDrivenProperties` 实例均透传且不记错误日志（`FreeBattleSize/src/RidingCapPatches.cs:86,92`）。
- 配置与 MCM：
  - `player_riding_cap`（整数，默认 330，范围 100..1024，越界夹取并记 `CONFIG_RANGE_CLAMP key=player_riding_cap ...`；格式错误或旧配置缺键保持默认 330）；`player_riding_cap_enabled`（布尔，默认 true）。`RuntimeState.LoadConfig` 每次加载先重置为默认再解析。
  - MCM 分组 `骑术操控`（GroupOrder 2）：`限制骑术操控`（bool，Order 0）与 `骑术操控等级上限`（int，Order 1）。修改通过原子写回 `config.txt` 只替换对应行为，写成功才更新内存值，失败保留旧值并记录 `RIDING_CAP_UI_SET*` / `RIDING_CAP_ENABLED_UI_SET*`。手动改配置文件后需重启游戏重新读取；MCM 改值无需重启（但只影响之后的属性更新/战斗）。
  - 全局 `enabled=false` 时仍加载数值但不安装/不生效；关闭骑术专项开关只影响该功能。`TryInstall(Harmony)`（`FreeBattleSize/src/RidingCapPatches.cs:176`）预检三个目标方法后安装，成功记 `RIDING_CAP_PATCH_OK harmony=.. targets=Agent.InitializeAgentProperties,Agent.UpdateAgentProperties,AgentDrivenProperties.SetStat enabled=.. cap=..` 并置 `RidingCapPatched=true`；失败或任何安装异常置 `false` 并记 `RIDING_CAP_PATCH_FAILED ...`，不使模块崩溃。
- 日志字段：`SUBMODULE_LOAD` / `GAME_READY` 增加 `riding_cap_enabled`、`riding_cap`（`GAME_READY` 还含 `riding_cap_patched`）；`MCM_SETTINGS_READY` 同步记录；实际改写入 `RIDING_CAP_APPLIED agent_index=.. riding_effective=.. cap=.. ground_maneuver=.. uncapped_maneuver=.. capped_maneuver=..`，相同字段连续重复只记一次。

## 3. 改动清单（相对 v0.2.6 / HEAD b1999f9）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RidingCapPatches.cs` | 新增：纯函数 `CapManeuver`、Agent 属性上下文（Begin/End）、`CapMountManeuverPrefix`、`TryInstall` 与日志。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本 `free-battle-size/0.2.7-riding-cap`；`RidingCapMin/Max/Cap/RidingCapEnabled/RidingCapPatched`（L42–46）；加载重置/解析/夹取（L62–63、L118–134）；默认配置模板与日志；`TryApplyUiRidingCap` / `TryApplyUiRidingCapEnabled`（L354/L387）；启动安装 `RidingCapPatches.TryInstall`；`GAME_READY` 等日志增加骑术字段；卸载/失败清理状态。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | 新增 `PlayerRidingCapEnabled`（L88）、`PlayerRidingCap`（L108）及 MCM 特性、setter 写回、`ReconcileRidingCapFromRuntime`（L147）、设置就绪日志字段。 |
| `FreeBattleSize/build.ps1` | 编入 `src/RidingCapPatches.cs`；增加 `TaleWorlds.SaveSystem.dll` 引用（`EquipmentElement` 用于 `ISavedStruct` 传递导致 CS0012）。 |
| `FreeBattleSize/module/SubModule.xml` | `<Version value="v0.2.7" />`。 |
| `FreeBattleSize/module/config.txt` | 头注释改 0.2.7，新增 `player_riding_cap=330`、`player_riding_cap_enabled=true` 与说明（默认 `target_battle_size=2000` 不变）。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 222 项扩至 347 项（新增 125 项），覆盖见下；UTF-8 BOM 保留。 |
| `FreeBattleSize/README.md` | 顶部状态、版本列表、MCM 用法、配置、日志、已知边界补 v0.2.7（由 `D:\dsh-work\FreeBattleSize-research\patch-readme-v027.ps1` 写入）。 |
| `docs/superpowers/evidence/free-battle-size/09-riding-maneuver-v0.2.7-offline-tests-and-deployment.md` | 本文件。 |

## 4. 测试证据（TDD，Windows PowerShell 5.1）

- 基线：v0.2.6 已完成套件 `RESULT passed=222 failed=0`。
- RED：先写新契约、在尚未改产品代码时对旧 v0.2.5/v0.2.6 构建运行：`RESULT passed=219 failed=27`，退出码 1（日志 `D:\dsh-work\FreeBattleSize-research\v027-red.log`）；失败全部属于新版本/骑术字段/MCM/config/新类型契约，原有功能未出现回归。随后才写实现。
- 构建迭代：首轮编译 `CS0012`（`TaleWorlds.Core.EquipmentElement` 的定义程序集未引用），构建脚本加 `TaleWorlds.SaveSystem.dll` 引用后通过；首轮实现测试暴露两个问题并修正：`CapManeuver` 对 `actual < ground` 的异常输入必须透传而非重算；测试反射取泛型重载需显式 `[Type[]]` 参数。它们不属于放宽测试，最终断言保持严格。
- **GREEN（最终）**：完整套件 `RESULT passed=347 failed=0`，退出码 0（日志 `D:\dsh-work\FreeBattleSize-research\v027-green-3.log`；由 Windows PowerShell 5.1 执行，`-ArtifactsDir build-v0.2.7-riding-cap`、`-McmDll` 指向游戏模块 MCMv5.dll、`-GameBinDir` 指向游戏原生 bin）。
- 新增契约覆盖：
  1. 版本字符串、README/XML 声明一致、默认模板头与骑术两行（330/true）及旧配置缺省/夹取/非法值。
  2. MCM 反射：两项属性类型、`SettingPropertyInteger` 范围 100..1024、`SettingPropertyBool`、分组/次序/默认值；切回/同步/写盘失败/模块目录不可用时的旧值保持与日志。
  3. 纯函数公式：有效骑术高于/等于/低于上限、史诗特长阈值上下、是否有该特长、马具/其它贡献保留、非正因子与 NaN/∞ 保护、异常输入透传、以及“封顶不会抬高结果”。
  4. 运行时状态字段、配置重载、日志字段（`GAME_READY`/`RIDING_CAP_PATCH_OK` 等）。
  5. 真实 Harmony 2.4.2：`TryInstall` 在真实游戏程序集上返回 true，`RidingCapPatched=true`，日志带实例 id；`PatchProcessor.GetPatchInfo` 验证三个目标各恰有一个本模组 prefix（初始化/更新目标各有配对 postfix），不触碰受保护方法。
  6. 上下文隔离：无活动上下文、其它 Agent 属性对象透传；外部/嵌套/结束后恢复；空闲或无战役时安装好的 prefix 保持 inert 且不记录 `RIDING_CAP_ERROR`；`UnpatchAll` 清理后契约前缀移除。
- 测试脚本编辑必须保留 UTF-8 BOM（`EF BB BF`）；本轮改用 pwsh 7 对文件做字节级修改，最终 Windows PowerShell 5.1 干净通过。

## 5. 构建与部署

- 构建：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.7-riding-cap`，exit 0；产物目录 `D:\dsh-work\FreeBattleSize-research\build-v0.2.7-riding-cap`。托管 DLL 44032 字节，Native DLL 105255 字节。
- staging SHA-256（`build-manifest.json`，配置为模板默认 `target_battle_size=2000`）：

| 文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml` | 1020 | `B7B8E1484E6ED53E126945B003324C8BC71E5C3B4BEA2DF7342018FCA4FCEC25` |
| `config.txt`（模板默认 target=2000） | 973 | `43EB864775B36E13F088A9317B6C3976C20C7F59B6BA7DCADF7E789E256839B6` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 44032 | `EDA04E0EC98404A8F085262B347B54DAA4238D863F11F9FD37C654F92CC71742` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（本次重新编译的 staging 产物） | 105255 | `B6F763748BCE3C15A28EEED8BFBAFFD77CD73F61B70A75D88B58E717A0018DE2` |

- 部署前确认没有 Bannerlord / Bannerlord.Bootstrapper 进程；把整个旧模块目录（12 个文件、1229759 字节，含 5 个日志）备份到 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.7-riding-cap-20261221\FreeBattleSize`，逐文件 SHA-256 比对无差异。
- 部署到 `D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\FreeBattleSize`：复制 staging 的托管 `FreeBattleSize.dll` 与 `build-manifest.json`，复制工作树的 `README.md` 与新 `SubModule.xml`；重写 `install-manifest.json`。**没有用 staging 模板覆盖用户配置**：以旧安装的 `config.txt` 为底，只把首行改为 `# FreeBattleSize 0.2.7 native-core...`，末尾追加两行说明与 `player_riding_cap=330`、`player_riding_cap_enabled=true`；用户原值 `target_battle_size=4000`、`siege_battle_size=1000`、`player_skill_cap_enabled=true` 原样保留（部署后仍为 6 个有效键）。文件保持 LF、UTF-8 无 BOM。
- **Native DLL 处理**：`FreeBattleSize/native/` 相对 HEAD 没有任何改动（`git diff --stat -- FreeBattleSize/native` 为空）。staging 按脚本重新用 gcc 编译得到的 Native DLL 哈希与 v0.2.6 已部署的 `9BF2...` 不同（字节对比可见 PE 时间戳/校验和及部分地址/布局字节差异；未依赖本次重编译）。为不引入未经实机验证的原生二进制变化，安装目录**保留 v0.2.6 已验证的 `FreeBattleSize.Native.dll`（9BF2...）**，只更换托管 DLL。因此 `build-manifest.json` 描述的是 staging 默认产物（其中 config 为 2000 模板、Native 为 staging 重编译哈希），**已安装文件的权威哈希以 `install-manifest.json` 和下表为准**。
- 部署后实际文件（`Get-FileHash` 回读与 `install-manifest.json` 一致）：

| 文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.7） | 1020 | `B7B8E1484E6ED53E126945B003324C8BC71E5C3B4BEA2DF7342018FCA4FCEC25` |
| `config.txt`（保留用户值 target=4000/siege=1000/skill=true，新 riding=330/true） | 957 | `0ED9CE9D148DA7145770F19FA1B01F3F1777B5CF1C2EA4220678F4857FB1371D` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 44032 | `EDA04E0EC98404A8F085262B347B54DAA4238D863F11F9FD37C654F92CC71742` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留 v0.2.6 已部署文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json`（staging 产物清单） | 724 | `C95BB0A629441146C25F1FFC035BAA9D9CEF31EEF0495443CE669A037D29097A` |
| `README.md`（工作树 v0.2.7） | 24229 | `869BF0D2263A6B556FC3E6F7E3F63A2F5C1CC5B4E22C818D5FEF85B47291016C` |

- 部署前后 5 个 `logs\` 文件名称/字节/SHA-256 全部一致（未改动）；`install-manifest.json` 已按实际四项重写。未修改存档、`BannerlordConfig.txt`、启动器配置、衣谷或官方模块。

## 6. 未验证、局限与回退

- **未实机验证**：未启动游戏，也没有在真实 Mission 中构造/观察主英雄骑术属性更新。离线测试不能证明：衣谷当前版本的 `Agent.InitializeAgentProperties`/`UpdateAgentProperties`/`SetStat` 调用路径与反编译一致且不会被其它模组摘除、每次坐骑属性更新都处于本补丁上下文、`GetModifiedMountManeuver` 与游戏实际写入的 ground 值在所有场景一致、默认 330 的手感适合、其它模组也改写 `SetStat` 时无冲突。需要用户实机日志确认。
- 只在主英雄本人骑乘并拥有有效坐骑时生效；步行、非主英雄、同伴、AI、未拥有该特长或 `HorseManeuver` 不是 `AddFactor` 时走原版逻辑。不改变速度与技能等级；若游戏机制通过其它入口直接写 `MountManeuver` 而绕过 `SetStat`，该次更新不会被截取，应以 `RIDING_CAP_APPLIED` 日志为准。
- 建议验收（完全退出并重启游戏后）：
  1. 查看 `Modules\FreeBattleSize\logs\runtime.log` 的 `SUBMODULE_LOAD`，确认 `version=free-battle-size/0.2.7-riding-cap`、`riding_cap=330`、`riding_cap_enabled=True`（大小写按实际日志）；`GAME_READY` 应有 `riding_cap_patched=True`；安装行应有 `RIDING_CAP_PATCH_OK`。若出现 `RIDING_CAP_PATCH_FAILED`，功能不会生效但不应崩溃。
  2. 打开 MCM → FreeBattleSize → `骑术操控`，应看到开关和 100..1024 的上限（默认 330）。可先试默认 330 的骑乘转向；转向仍过灵可逐档降到 250 或 180，转向迟钝/过头则可上调；关闭开关即恢复原版公式。改值应写回 `config.txt` 并记录 `RIDING_CAP_UI_SET ... persisted=true` / `RIDING_CAP_ENABLED_UI_SET ... persisted=true`。
  3. 实际骑马战斗时（尤其 Riding>330）观察 `runtime.log` 是否出现 `RIDING_CAP_APPLIED agent_index=.. riding_effective=.. cap=.. ground_maneuver=.. uncapped_maneuver=.. capped_maneuver=..`；`capped_maneuver` 应低于 `uncapped_maneuver` 且不低于 `ground_maneuver`。若只有安装 OK 却没有 APPLIED，可能未匹配到玩家坐骑上下文或衣谷走了其它路径，请把该场日志发回。
  4. 若出现 `RIDING_CAP_ERROR`、崩溃、卡顿或转向异常，退出游戏并回退：删除/改名当前 `Modules\FreeBattleSize`，把 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.7-riding-cap-20261221\FreeBattleSize` 复制回 `Modules\FreeBattleSize` 即可恢复 v0.2.6 文件、旧配置与旧日志。用户可先仅用 MCM 关闭骑术开关验证是否为该功能引起。
- 本轮未在真实游戏运行；最终状态以部署后文件哈希、离线测试日志与本证据文档为准。
