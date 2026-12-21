# FreeBattleSize v0.2.6：攻城/守城独立战场人数（离线契约测试与部署）

- 日期：2026-12-21
- 适用环境：《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包；Bannerlord.Harmony 2.4.2；MCMv5
- 前置版本：v0.2.5（技能上限改挂非受保护入口）。**本文所有测试均为离线反射/Harmony 契约测试，部署期间未启动游戏；攻城、守城和出城迎击的实机效果仍待用户验证。**

## 1. 起因与范围

- 用户反馈在 4000 人设置下进入守城/攻城时，实际规模仍像原版上限；用户选择方案 A（2026-12-21）：攻城/守城使用独立的 `siege_battle_size`，**出城迎击（SallyOut）跟随攻城/守城人数**，野战 `target_battle_size` 保持原用法。
- 只读旁证：v0.2.5 的 `runtime.log` 最后一场战斗（UTC 13:40:02，`MISSION_FINISH`）为 `mission_mode=Battle is_field_battle=False ticks=57813 max_humans=1000 configured_target=4000`。这不是行为回归——v0.2.5 只给 `BannerlordConfig.GetRealBattleSize` 装 prefix，非野战 getter 从未被覆盖——但与此前"当前验证范围是玩家野战"的边界一致。
- 反编译确认 v1.4.8 的 `BannerlordConfig` 有三个相关静态 getter：`GetRealBattleSize`（野战）、`GetRealBattleSizeForSiege`（攻城/守城/防御任务）、`GetRealBattleSizeForSallyOut`（出城迎击）。本轮只新增后两者的 prefix，不改原生补丁、不改游戏文件、不改存档。
- 不在范围：自定义战斗、多人、海战、掩护撤退/逃脱等其它 getter；攻城器械/城墙破坏、增援批次、经验或掉落经济不做新改动。

## 2. 机制与用户可见语义

- `RuntimeState.SiegeTarget`（默认 1000，允许 200..4000）：新配置键 `siege_battle_size`；读不到或整数格式错误时保持默认；越界夹到 200..4000 并写 `CONFIG_RANGE_CLAMP key=siege_battle_size ...`。旧的只看 `target_battle_size` 的 config 不需要迁移，按默认 1000 运行。
- `ManagedPatches.Install(Harmony)` 依次为 `BannerlordConfig.GetRealBattleSize` 装 `GetRealBattleSizePrefix`、为 `GetRealBattleSizeForSiege` 装 `GetRealBattleSizeForSiegePrefix`、为 `GetRealBattleSizeForSallyOut` 装 `GetRealBattleSizeForSallyOutPrefix`；任一 getter 或 prefix 方法找不到即抛 `MissingMethodException`（整个安装失败），由 `OnSubModuleLoad` 的失败路径记录 `PATCH_FAILED_DISABLED` 并清掉 `Enabled`/`Patched`，因此即使前面已装上的 prefix 也不会生效。`Patched=true` 仅在 `Install` 返回后设置。
- 两个新 prefix 与旧 prefix 一样先检查 `if (!Enabled || !Patched) return true;`，否则把 `__result` 改为对应的目标人数。因此 `enabled=false` 时三个入口均为原版值。
- 两个新的人数只是**每方上阵士兵请求**，仍受同一原生容量层（`vanilla_agent_limit=8160`、`managed_troop_ceiling=4080`）约束；不是保证每场必定达到该人数。
- MCM：`战场人数` 组新增 `攻城/守城战场人数`（`SiegeBattleSize`，Order=1，范围 200..4000，默认 1000），提示说明包含攻城战、守城战、出城迎击、下一场生效、无需重启。修改走 `TryApplyUiSiegeTarget`：与野战共用 `ConfigLock`，只替换 `config.txt` 中 `siege_battle_size` 行（原子写回，保留其它行），写成功才更新内存值；失败保留旧值。`ReconcileFromRuntime(target, siegeTarget)` 在 MCM 就绪时同步两项。
- 日志（`Modules/FreeBattleSize/logs/runtime.log`）：`SUBMODULE_LOAD version=free-battle-size/0.2.6-siege-size ... siege_target=<n>`；`GAME_READY ... target=.. siege_target=..`；`PATCH_OK` 列出三个 getter 及各自目标；`MISSION_INIT` / `MISSION_TICK` / `MISSION_EARLY_START` / `MISSION_AFTER_START` / `MISSION_FINISH` / `MISSION_END` 的 `configured_siege_target=<n>`；界面写入为 `SIEGE_CONFIG_UI_SET old=.. requested=.. applied=.. persisted=true path=.. next_battle=true`，失败为 `SIEGE_CONFIG_UI_SET_FAILED ...` / `SIEGE_CONFIG_UI_SET_REJECTED ...`。

## 3. 改动清单（相对 v0.2.5）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | `Version="free-battle-size/0.2.6-siege-size"`（L22）；`SiegeTarget=1000`（L35）与 `LoadConfig` 重置（L49）；`siege_battle_size` 解析/夹取（L92–L100）；`TryApplyUiSiegeTarget`（L252）；三个 getter 的 prefix（L441/L448）；`Install(Harmony)` 预检与逐项安装（L457 起）；`SUBMODULE_LOAD` / `PATCH_OK` / `CAPACITY_NOTE` / `GAME_READY` / `MISSION_*` 日志追加 siege 字段（L494/L517–L518/L524/L573/L616/L625/L630/L751）。`DefaultConfigText()` 写入 0.2.6 头与 `siege_battle_size` 段。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | 新增 `_siegeBattleSize` 字段（L16）、`SiegeBattleSize` 属性与 setter（L48–L60）、`ReconcileFromRuntime(int target, int siegeTarget)`（L83 起）并对两项调用 `OnPropertyChanged`；MCM 就绪日志同步。 |
| `FreeBattleSize/module/SubModule.xml` | `<Version value="v0.2.6" />`（L5）。 |
| `FreeBattleSize/module/config.txt` | 头注释改为 0.2.6，新增 `siege_battle_size=1000`（默认 `target_battle_size=2000` 不变）。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 基线 145 项 → 222 项，新增 siege 配置/持久化/MCM 反射/prefix 签名/真实 Harmony 安装/日志契约（见下）。 |
| `FreeBattleSize/README.md` | 顶部状态、版本列表、使用、日志、已知边界补 v0.2.6；同步到模块目录。 |

## 4. 测试证据（TDD，Windows PowerShell 5.1）

- 基线：改动前以旧 staging 跑现有套件 `RESULT passed=145 failed=0`（`raw/v0.2.6-baseline-145.log`）。
- RED：先写新契约、未改产品代码时对旧 v0.2.5 构建运行：`RESULT passed=161 failed=47`，退出码 1，47 个失败全部来自新 siege/版本/日志/安装契约，旧功能断言未回归（`raw/v0.2.6-red-oldbuild.log`）。随后才写实现。
- GREEN：构建新二进制后运行完整套件：`RESULT passed=222 failed=0`，退出码 0（`raw/v0.2.6-green-222.log`）。
- 新契约覆盖：
  1. 版本字符串、README/XML 声明一致、默认配置头与 `siege_battle_size=1000`。
  2. 新配置键：缺省 1000、有效值（200/1000/2000/4000）、越界夹取、非整数忽略、旧配置无该键仍可加载；普通 `target_battle_size` 语义不受影响。
  3. 界面写回：`TryApplyUiSiegeTarget` 只改 `siege_battle_size` 行、保留注释与 `target_battle_size`/技能开关；写盘失败/模块目录不可用时旧值不变；`enabled=false` 不写；返回值与实际持久化一致。
  4. MCM 反射：`SiegeBattleSize` 为 `int` 属性、存在 `SettingPropertyInteger` 特性且范围 200..4000、分组为 `战场人数`、默认值 1000；既有 `TargetBattleSize` 与 `PlayerSkillCapEnabled` 元数据保持。
  5. 静态签名：`GetRealBattleSizeForSiegePrefix(ref int __result)`、`GetRealBattleSizeForSallyOutPrefix(ref int __result)`、`ManagedPatches.Install(Harmony)` 存在；旧 `GetRealBattleSizePrefix` 保留。
  6. 真实 Harmony 2.4.2：`Install` 成功日志列出三个 getter；`PatchProcessor.GetPatchInfo` 确认三个目标各恰有一个本模组 prefix；空闲/无战役状态下直接调用三个 prefix 均返回 true 且不改传入的 `__result`（含 `enabled=false` 路径）。
  7. 日志字段：`MISSION_*` 快照含 `configured_siege_target`，`SUBMODULE_LOAD`/`GAME_READY` 含 `siege_target`；原 v0.2.5 的四个技能补丁契约与离线技能计算仍通过。
- 已修复的测试脚本坑：编辑工具会去掉 `Test-McmSettings.ps1` 的 UTF-8 BOM，Windows PowerShell 5.1 随即按 ANSI 误读中文引号并报解析错误；恢复 BOM（`EF BB BF`）后全绿。此后未再对测试脚本使用会移除 BOM 的写入方式。

## 5. 构建与部署

- 构建：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -Gcc <mingw64\bin\gcc.exe> -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.6-siege-size`，exit 0（`raw/v0.2.6-build.log`）。原生 DLL 与 v0.2.4/v0.2.5 字节相同（sha256 `9BF2C4AD...`，105255 字节），说明本轮未触碰原生层；托管 DLL 34816 字节。
- staging SHA-256（`build-v0.2.6-siege-size`，默认配置 `target_battle_size=2000`）：

| 文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml` | 1020 | `E8616884BB456F985E51093C811F90C9B1DD6333255CC2F00B730BD3A24F71CC` |
| `config.txt`（默认模板，target=2000） | 736 | `EC605D7ACB974CBB06CF92EB2DE28557B237CD5DC9758FC4A5A30C83BEDCA099` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 34816 | `BE67359504FA78AF3909D71A78E8F1F0796618645AA2C78270AB93F69AE8A994` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll` | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |

- 部署前确认没有 Bannerlord/TaleWorlds 进程；把整个旧模块目录（12 个文件、1220973 字节，含 5 个旧日志）备份到 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.6-siege-size-20261221\FreeBattleSize`。
- 部署到 `D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\FreeBattleSize`：复制 staging 的 `SubModule.xml`、`build-manifest.json`、两个 DLL、工作树 `README.md`，重写 `install-manifest.json`。**旧安装的 `config.txt` 没有被模板覆盖**：以旧文件为底仅更新头注释为 0.2.6，并在技能段前插入 `siege_battle_size=1000` 及说明，用户的 `target_battle_size=4000` 与 `player_skill_cap_enabled=true` 原样保留。
- 部署后实际文件（`Get-FileHash` 回读）：

| 文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml` | 1020 | `E8616884BB456F985E51093C811F90C9B1DD6333255CC2F00B730BD3A24F71CC` |
| `config.txt`（保留用户值 target=4000，新 siege=1000，skill=true） | 724 | `9958BFB632603B44BA9F79C6A1A58092FEC6BB3A1741D47E04E923C700D329D6` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 34816 | `BE67359504FA78AF3909D71A78E8F1F0796618645AA2C78270AB93F69AE8A994` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll` | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json`（staging 生成，描述默认模板） | 724 | `295063933AC78C2B5CF5384B3A88EC6790794A1B8582AB8CD1AFAAE9F66C5DF3` |
| `install-manifest.json`（部署实际四项） | 1025 | `27D8EEB8BFF307CDB07B3C3F0712C72835936119F15C419AF5D45EF433F8AFB1` |
| `README.md` | 19090 | `B01F493081899526A7763EB5F17AF98874AA411D826C74F1358BE24EBE1E9C7C` |

- `build-manifest.json` 是构建脚本对 staging 默认输出的哈希，其中 `config.txt` 一项对应 736 字节默认模板；安装后的配置因保留用户 `target_battle_size=4000` 而是 724 字节，其权威哈希见 `install-manifest.json` 与上表。5 个 `logs\` 文件部署前后名称/字节/SHA-256 全部一致（未改动）。

## 6. 未验证与回退

- **未实机验证**：未启动游戏。待用户完全重启并进入攻城/守城/出城迎击后确认：(a) `runtime.log` 出现 `SUBMODULE_LOAD version=free-battle-size/0.2.6-siege-size ... siege_target=1000`；(b) `PATCH_OK` 含三个 getter 行；(c) 在 MCM 设置“攻城/守城战场人数”（例如 2000）得到 `SIEGE_CONFIG_UI_SET ... persisted=true`；(d) 下一场守城/攻城的 `MISSION_INIT`/`MISSION_FINISH` 含期望的 `configured_siege_target` 且实际 `max_humans` 随之变化（不是只改日志）；(e) 同进程随后一场野战仍以 `configured_target=4000` 生效；(f) 衣谷冲突守卫是否保留这三个 prefix。
- 离线测试不能证明：游戏任务实际分配的士兵数一定达到设置（受部队数量、增援规则、人数上限、地图/性能影响）、衣谷是否有其它逻辑绕过这些 getter（例如直接读取原版设置或自行改写）、海战/撤退/自定义战斗等其它场景的行为。
- 4000 人档的攻城/守城**没有任何实机证据**，风险高于野战（场景里有城墙、器械与更多物体）。首次验证建议把“攻城/守城战场人数”设为 2000 或更低，并保留可恢复的存档备份；确认稳定后再逐档上调。
- 回退：完全退出游戏后，把备份目录 `...\backups\FreeBattleSize-before-v0.2.6-siege-size-20261221\FreeBattleSize` 整体复制回 `Modules\FreeBattleSize`（或重新构建 v0.2.5 覆盖），即可恢复 0.2.5（含当时用户配置与日志）。本轮未改存档、未改衣谷或游戏原生文件。

## 7. 用户验收步骤

1. 完全退出当前游戏，再通过启动器进入存档（让模块重新加载）。
2. 打开 **Mod Options（MCM）→ FreeBattleSize 战场人数**，应看到“目标战场人数”和新增的“攻城/守城战场人数”，后者默认 1000。
3. 建议先把“攻城/守城战场人数”设为 2000，再进入一场守城或攻城；看战斗规模是否明显不同于原来的约 1000 人封顶。
4. 如遇异常（崩溃、人数不对、卡住），退出后把 `Modules\FreeBattleSize\logs\runtime.log` 里最后一场 `SUBMODULE_LOAD`/`PATCH_OK`/`MISSION_INIT`/`MISSION_FINISH` 行及 MCM 写入行发回；可先用启动器禁用 FreeBattleSize 并恢复备份目录。
