# 自由战场人数（FreeBattleSize）实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为《骑马与砍杀2：霸主》1.4.8.119303 / 衣谷三国 0.3.0.0 交付自研的 FreeBattleSize 模组：用进程内原生容量层、最小 Harmony 适配与 MCM 设置，让玩家参与的野战把双方士兵合计部署上限调到 200–3000（正式档，默认 1000），并在通过全部硬门槛后开放 3001–4000（实验档）；全程不改原版/衣谷文件、不写存档、不与 Limitless 叠加。

**Architecture:** 四层。① `FreeBattleSize.Core`（netstandard2.0）是不引用游戏程序集的纯逻辑内核：配置校验、启动档位、场景路由、生效值公式、原因码。② `FreeBattleSize`（net472，SubModule `FreeBattleSize.SubModule`）负责 MCM 设置、版本/冲突检测、日志与提示、Harmony 后缀补丁，仅在目标构造路径上改写 `DefaultBattleMissionAgentSpawnLogic._battleSize`。③ `FreeBattleSize.Native.dll`（C / x86-64）由托管层 P/Invoke 在进程内加载，只在内存中抬高并校验引擎 Agent 容量。④ 诊断构建与实机验收层：只在 `FBS_DIAGNOSTIC` 构建中存在的故障注入 + 只读遥测，用于取得证据，正式包不包含注入钩子。

**Tech Stack:** C#（主模组 `net472`，内核 `netstandard2.0`，测试 `net10.0` + xUnit）；C（mingw-w64 gcc，输出 x64 DLL）；Bannerlord 1.4.8.119303；Harmony `2.4.2.248`；MCM v5 `5.13.1.0`；`dotnet` 10.0.401 仅作构建器。目标游戏已确认提供 `Modules\Bannerlord.Harmony`、`Modules\Bannerlord.MBOptionScreen`、`Modules\Bannerlord.ButterLib`、`Modules\Bannerlord.UIExtenderEx` 与 MCMv5；不得引入 Limitless、FastMode、ExceptionSentry 作为依赖。

**Spec:** [2026-12-21-free-battle-size-design.md](../specs/2026-12-21-free-battle-size-design.md)（已获用户批准；本计划不得改变其中目标、范围、默认值、兼容边界、存档要求与验收门槛）。

**Status:** 本文件只是实施计划，等待用户审阅并选择执行方式。尚未创建任何 FreeBattleSize 代码、尚未修改游戏目录、尚未执行任何验收项。

## Global Constraints

- **先过硬门再写产品代码。** Task 1 是原生可行性 Go/No-Go 门；未取得 GO 证据前，不进入 Task 2 及以后。若 NO-GO，停下、提交证据、向用户报告备选路径，由用户决定；不得擅自改用 Limitless、改锁版本或降低门槛。
- **锁定构建。** 游戏 1.4.8.119303、衣谷三国 v0.3.0.0、Harmony 2.4.2.248、ButterLib 2.12.0.0、UIExtenderEx 3.0.3.0、MCM 5.13.1.0。构建身份与原生签名不匹配时失败关闭：不打补丁、不进受管路径，写日志，游戏仍可启动与普通战斗。
- **规格中的数值是硬约束。** 硬范围 200–4000；默认 `Enabled=true`、`BattleSize=1000`、`EnableExperimentalHighTier=false`、`EnableSiegeAndSally=false`、`SiegeBattleSize=1000`、`DiagnosticLogging=false`。实验档关闭时 3001–4000 压到 3000 且必须提示；安全容量或档位压值必须有可见提示与日志；非法/缺失值回退默认 1000 并记原因，不崩溃、不静默生效。
- **阶段范围。** 第一版只接管玩家参与的野战。攻城/守城/出城迎击的配置字段可以存在，但对应开关开启也必须继续走原版，直到 `ReleaseProfile.SiegeAndSallyReleased` 在对应验收通过后才可改；独立战斗、竞技场、训练场、藏身处、自定义战斗、多人、海战、AI 对 AI 不接管。
- **实验档只在正式档全部门槛通过后开放。** `ReleaseProfile.ExperimentalReleased` 初始为 `false`。即使配置里打开实验开关，构建未放开时也不允许超过 3000；正式验收通过、用户确认后才打开并在新候选包上重跑相关验收。
- **零存档写入、零原版/衣谷改写。** 本模组不得引用/定义 `SaveableTypeDefiner`、`CampaignBehavior`、自定义 `SyncData`、`SaveManager`、任何 `.sav` 写入，不修改战役对象。只允许写自己的日志与经 MCM 写自己的全局设置；不得改 `BannerlordConfig.txt` 或启动器配置（只读读取用于冲突检测）。所有实机测试只用复制出的测试存档；原存档必须备份并保留哈希，不直接在唯一存档上做破坏性验证。
- **部署边界。** 构建产物、证据、测试备份都放工作区 `D:\dsh-work`；向游戏目录 `Modules\FreeBattleSize` 写入、修改启动器勾选项、启动游戏属于工作区外实机操作，执行前取得用户批准，并记录改动前后的文件哈希清单。除新增 `Modules\FreeBattleSize` 外不得改游戏目录内任何文件；升级只覆盖自建目录内文件。
- **证据纪律。** 验收台账 `docs/superpowers/evidence/free-battle-size/README.md` 逐项记录 A1–A8、B1–B4、C1–C4、D1–D6、E1–E3 的证据路径、判定、验证者与时间。本人实测与用户/执行方声明分开；未执行写“未验证”，失败写失败，不得用设计推断替代实机结论。
- **TDD 与提交范围。** 纯逻辑先写失败测试再实现；游戏运行时任务以可复现实机证据为测试。每任务只提交本任务文件；仓库有大量无关未跟踪文件，提交必须显式 `git add <文件>`，禁止 `git add -A`。本机沙箱下不要给 dotnet/gcc 等外部命令接 PowerShell 管道或 `>` 重定向（会报命名管道拒绝）；构建脚本直接调用可执行文件，输出写文件。
- **时间与预算。** Task 1 若无法在本机形成可验证的原生证据，不靠猜测地址继续；应记录已尝试路径、失败点与仍可验证的假设。任何原生修补一旦导致存档风险或无法回退，立即停止实机试验并恢复测试环境。

## Review Focus

- **先审 Task 1 的 Go/No-Go 判据。** 只有“容量读回达到要求 + 分配/使用路径证明读回值与实际容量一致 + 实测超过 1000 士兵且正常结算退出 + 失败关闭与内存回滚可验证”四项证据同时成立才放行；没有已知偏移表，计划不假设单一全局变量就够。
- **再审托管补丁面。** 对照反编译基线：`DefaultBattleMissionAgentSpawnLogic(IMissionTroopSupplier[], BattleSideEnum, Mission.BattleSizeType)` 用 `BannerlordConfig.GetRealBattleSize*()` 初始化只读字段 `_battleSize`，再由 `BattleSize`、`Init`、`MaxNumberOfTroopsForMission` 影响首波与增援。计划只在这条路径上把候选值换成生效值，不改 `BannerlordConfig` getter、不改 `MissionBattleSideSpawnContext`、不重写增援。
- **再审场景识别。** `battleSizeType` 只是入口线索；必须先证明普通野战、自定义战斗、竞技场、藏身处、攻城、出城迎击在 `DefaultBattleMissionAgentSpawnLogic` 构造时能可靠区分，否则宁可不生效也不误接管。
- **再审安全失败。** 原生、配置、场景、版本、冲突、运行时异常每条失败路径都必须回到原版，不能只覆盖正常路径。
- **最后审验收可操作性。** 性能门槛按规格原值；3000 不达标只能降低正式上限，不得放宽 30 FPS / 1% low 20 FPS 门槛。

## 文件与职责地图

所有路径相对于 `D:\dsh-work\`。计划创建的项目根是 `FreeBattleSize/`，与游戏模块运行时目录同名但物理位置不同；只有打包后才复制到游戏 `Modules\FreeBattleSize`。

| 路径 | 必建 | 职责 |
|---|---|---|
| `FreeBattleSize/src/FreeBattleSize.Core/` | 是 | 无游戏引用的纯策略：配置清洗、档位、场景路由、生效值、原因码 |
| `FreeBattleSize/src/FreeBattleSize/` | 是 | SubModule 入口、MCM 设置、日志/提示、版本/冲突检测、Harmony 补丁、原生桥、诊断 |
| `FreeBattleSize/native/FreeBattleSize.Native/` | 是 | C 原生容量层与只在内存生效的补丁 |
| `FreeBattleSize/tests/FreeBattleSize.Core.Tests/` | 是 | xUnit 单元测试与纯逻辑回归 |
| `FreeBattleSize/scripts/` | 是 | `build.ps1`、`test.ps1`、`pack.ps1`、`verify-static.ps1`、`install.ps1`、`uninstall.ps1` |
| `FreeBattleSize/artifacts/` | 生成 | 构建与打包输出，不入库 |
| `docs/superpowers/evidence/free-battle-size/` | 是 | 可行性报告、调用点报告、验收台账、实机日志/清单/截图 |

## Task 1: 原生可行性硬门（Go/No-Go）

**目的：** 在写任何产品代码前，证明自研原生容量层在 1.4.8.119303 上可行。此任务是尖刺，不是产品实现；产物是可复核报告与不发布的探针。

**Files:**
- Create `docs/superpowers/evidence/free-battle-size/01-native-feasibility.md`
- Create `tools/native-spike/`（探针源码、构建命令、诊断 SubModule；不进入 `FreeBattleSize/` 产品包）
- Read `D:\dsh-work\.tools\decompiled\TaleWorlds.MountAndBlade.DefaultBattleMissionAgentSpawnLogic.decompiled.cs` 等既有反编译资料

**已核实基线（供定位，不是补丁地址）：**

- `DefaultBattleMissionAgentSpawnLogic.MaxNumberOfAgentsForMission` 在静态缓存 `_maxNumberOfAgentsForMissionCache == 0` 时调用 `MBAPI.IMBAgent.GetMaximumNumberOfAgents()`，之后缓存；`MaxNumberOfTroopsForMission => MaxNumberOfAgentsForMission / 2`。
- 目标构造函数以 `BannerlordConfig.GetRealBattleSize*()` 读值，随后 `MathF.Min(_battleSize, MaxNumberOfTroopsForMission)`；`_battleSize` 是只读字段，`BattleSize => _battleSize`。
- 现有直接证据只到托管层；原生容量如何存储、哪些分配用到它尚未知，这是本任务唯一要回答的核心问题。

**步骤：**

- [ ] 建立证据目录和只读清单：记录游戏目录、游戏版本号、`Bannerlord.exe`、`TaleWorlds.Native.dll`、`TaleWorlds.MountAndBlade.dll`、衣谷三国与依赖模块的 SHA-256/版本；记录工具版本（ILSpyCmd 9.1.0.7988、objdump、gcc、dotnet）。不得在此步修改游戏目录。
- [ ] 备份测试存档到 `D:\dsh-work\.testdata\FreeBattleSize\Saves\`（完整目录复制，保留原始哈希）；确认能加载复制档进入大地图。之后所有探针只用此测试档，不覆盖原档。
- [ ] 只读取证定位原生 getter：用 Mono.Cecil 或 ILSpyCmd 顺 `IMBAgent.GetMaximumNumberOfAgents` 的 P/Invoke 找到 `TaleWorlds.Native.dll` 的导出/内部目标；用 `objdump` 反汇编该函数，记录镜像基址/RVA、符号名、指令序列、读写的全局/静态/实例地址与计算式。
- [ ] 查清容量数据流：在报告中列出所有被确认消费“最大 Agent 数”的位置，至少覆盖 getter 的读点、容量初始化/分配、任务槽位分配与边界检查。区分哪些是单纯只读上限、哪些会分配定长内存；用交叉引用和运行时探针证明，不能只因改大了 getter 返回值就宣布可行。若找不到完整数据流，记录缺口并视为未通过。
- [ ] 形成容量模型：说明必须修改哪些内存位置/函数以及先后顺序、需要保留的原始字节/签名、启动时执行时机、线程安全假设、容量读回方式、失败回滚方式。报告必须给出一个可执行的补丁清单（每个点：模块/RVA/原字节/新字节或 trampoline/前置条件/回执校验）；本计划不预填未知地址。
- [ ] 固定最坏情况余量口径：按“每名士兵可能占 1 名骑手 + 1 匹坐骑 Agent，再加其他实体”解释需要多少额外槽位，给出候选 `marginAgents` 的计算依据。`requiredAgentCapacity(tierLimit) = 2 * tierLimit + marginAgents`；`marginAgents` 必须为非负安全余量，普通档 `tierLimit=3000` 至少需 `required >= 6000`。最终余量可在后续阶梯/全骑测试中加大，但不得取消 2 倍口径。
- [ ] 写最小探针：`tools/native-spike/` 中一个 C DLL（只做只读查询/在内存中安装候选补丁）+ 一个诊断用托管 SubModule（加载探针、写日志，不改产品配置）。探针必须：
  - 只在哈希/签名匹配时安装，不确定就不写内存；
  - 不写磁盘上的游戏文件，不持久化任何东西；
  - 输出安装前 `MBAPI.IMBAgent.GetMaximumNumberOfAgents()`、安装后读回、`DefaultBattleMissionAgentSpawnLogic.MaxNumberOfAgentsForMission` 读回与 `requiredAgentCapacity`；
  - 记录补丁是否安装、是否有任何失败。
- [ ] 进行第一次“提高容量但不提高战斗人数”的冒烟：用当前原版设置 1000 进入一场野战，确认读回容量已抬高、原版 1000 人流程正常、能回到大地图并退出；观察是否出现崩溃、卡死、渲染/分配异常。失败时保留日志与转储位置，不继续加码。
- [ ] 进行可行性“真实突破”探针：在测试档、测试用诊断 SubModule 中仅对一场识别明确的野战请求 1500，确认同时活跃的人类士兵（不含坐骑/马夫统计口径在报告中写清）实际超过 1000，且 `BattleSize` 读回与请求一致、Agent 总数未超过读回容量、战斗可结束结算并退出。探针不进入发布包；若 1500 都无法突破或无法稳定退出，视为未通过。
- [ ] 给出最终判定：在 `01-native-feasibility.md` 顶部写 `GO` 或 `NO-GO`，逐条对照四项硬判据：① 能在进程内把引擎容量读回抬到 `2 * 3000 + marginAgents` 以上；② 读回值与引擎实际可分配/使用的容量一致（有分配路径证据）；③ 实测超过原版 1000 士兵且总 Agent 不越界、可正常结算退出；④ 失败关闭与内存回滚路径可验证。任一项未闭合即 `NO-GO`。
- [ ] 若 `NO-GO`：停止后续产品任务，报告已完成实验、原始日志/截图位置、失败根因或未决假设、可能备选路线（只列选项与代价，不擅自实施），请用户决定。若 `GO`：请用户确认可进入实现阶段，再把报告作为后续 Task 6 的唯一实现依据。
- [ ] Commit（仅证据/探针源码，不提交测试存档或游戏二进制）：`git add docs/superpowers/evidence/free-battle-size/01-native-feasibility.md tools/native-spike`；提交说明 `docs: record FreeBattleSize native feasibility gate`。

**验收退出：** 报告结论为 `GO` 且包含补丁清单、容量模型、余量口径与可复现探针命令；或 `NO-GO` 且产品代码零新增。

## Task 2: 工程骨架、构建与测试工具链

**Files:**
- Create `FreeBattleSize/Directory.Build.props`
- Create `FreeBattleSize/FreeBattleSize.sln`
- Create `FreeBattleSize/src/FreeBattleSize.Core/FreeBattleSize.Core.csproj`
- Create `FreeBattleSize/src/FreeBattleSize/FreeBattleSize.csproj`
- Create `FreeBattleSize/tests/FreeBattleSize.Core.Tests/FreeBattleSize.Core.Tests.csproj` 与 `UnitTest1.cs`
- Create `FreeBattleSize/native/FreeBattleSize.Native/src/free_battle_size_native.c`（暂为空桩/版本导出）、`FreeBattleSize/scripts/build-native.ps1`
- Create `FreeBattleSize/scripts/test.ps1`、`FreeBattleSize/scripts/build.ps1`、`FreeBattleSize/.gitignore`

**Interfaces:**
- `FreeBattleSize.Core` 不引用任何 `TaleWorlds.*`、`MCM.*`、`0Harmony` 程序集。
- 主项目 `net472` 通过 `$(FBSGameDir)` 引用游戏与依赖 DLL，统一 `Private=false`，不会把游戏 DLL 复制进包。
- `scripts/test.ps1` 执行 `dotnet test` 并返回真实退出码；`scripts/build.ps1` 依次构建内核、主项目、原生 DLL 并汇总到 `artifacts/build/`；所有脚本 `$ErrorActionPreference='Stop'` 并检查 `$LASTEXITCODE`。
- NuGet 包缓存放 `D:\dsh-work\.packages\nuget`（`NUGET_PACKAGES`），不依赖工作区外缓存。

- [ ] 先创建空内核与一个失败测试，确认 `scripts/test.ps1` 因断言失败而非环境问题 RED；再补齐最小实现使其 GREEN。测试工程的目标框架是 `net10.0`，引用 `netstandard2.0` 内核工程。
- [ ] 主项目引用路径可通过 `FBSGameDir` 设置；默认使用本机 `D:\software\steam\steamapps\common\Mount & Blade II Bannerlord`，缺失时脚本报明确错误而不是静默跳过。`Microsoft.NETFramework.ReferenceAssemblies.net472` 仅用于 net472 编译，版本固定在 lock/固定版本号，不进入游戏包。
- [ ] 原生脚本定位 `gcc`（当前工具链 mingw-w64 UCRT）并输出 `FreeBattleSize.Native.dll` 到 `artifacts/build/native/`；C 编译参数含 `-O2 -Wall -Wextra -Werror -shared`，先用版本导出桩证明可加载。不要在同一条 pwsh 管道里重定向外部命令。
- [ ] `.gitignore` 忽略 `bin/`、`obj/`、`artifacts/`、`.packages/`；确认 `git status` 只显示预期源码。
- [ ] 运行 `pwsh -NoProfile -File FreeBattleSize/scripts/test.ps1` 与 `pwsh -NoProfile -File FreeBattleSize/scripts/build.ps1`，记录命令、退出码、输出摘要到证据目录 `toolchain.md`。
- [ ] Commit：`git add FreeBattleSize`；说明 `chore: scaffold FreeBattleSize mod workspace`。

**验收退出：** 三端工具链（内核测试、net472 编译、x64 原生 DLL）在本机可重复构建；无游戏目录改动。

## Task 3: 纯逻辑内核 — 配置、档位、场景与生效值（TDD）

**Files:**
- Create `FreeBattleSize/src/FreeBattleSize.Core/ModSettingsSnapshot.cs`
- Create `FreeBattleSize/src/FreeBattleSize.Core/RawConfigValues.cs`
- Create `FreeBattleSize/src/FreeBattleSize.Core/SettingsSanitizer.cs`
- Create `FreeBattleSize/src/FreeBattleSize.Core/ReleaseProfile.cs`
- Create `FreeBattleSize/src/FreeBattleSize.Core/BattleScenario.cs`
- Create `FreeBattleSize/src/FreeBattleSize.Core/EffectiveBattleSize.cs`
- Create `FreeBattleSize/src/FreeBattleSize.Core/BattleSizePolicy.cs`
- Create tests under `FreeBattleSize/tests/FreeBattleSize.Core.Tests/`：`SettingsSanitizerTests.cs`、`BattleSizePolicyTests.cs`、`SceneRoutingTests.cs`

**Interfaces（实现可按此签名落盘，不得削语义）：**
```csharp
// 原始值全部以字符串/null 进入，null 表示缺失；用于从 MCM 文件或 UI 适配器解耦。
public sealed class RawConfigValues {
    public string Enabled { get; set; }
    public string BattleSize { get; set; }
    public string EnableExperimentalHighTier { get; set; }
    public string EnableSiegeAndSally { get; set; }
    public string SiegeBattleSize { get; set; }
    public string DiagnosticLogging { get; set; }
}

public sealed class ModSettingsSnapshot {
    public bool Enabled { get; }                 // 默认 true
    public int BattleSize { get; }               // 默认 1000
    public bool EnableExperimentalHighTier { get; } // 默认 false
    public bool EnableSiegeAndSally { get; }     // 默认 false
    public int SiegeBattleSize { get; }          // 默认 1000
    public bool DiagnosticLogging { get; }       // 默认 false
}

public static class SettingsSanitizer {
    // 缺失/非法字段各自回退默认值，并在 Issues 写明字段与 Code；合法字段保留。
    public static SanitizedSettings Sanitize(RawConfigValues raw);
}

public enum SettingIssueCode { Missing, NotAnInteger, NotABoolean, BelowHardMin, AboveHardMax }

public sealed class SettingIssue {
    public string Field { get; }
    public SettingIssueCode Code { get; }
    public string RawValue { get; }
}

public sealed class SanitizedSettings {
    public ModSettingsSnapshot Values { get; }
    public IReadOnlyList<SettingIssue> Issues { get; }
}

public enum BattleScenario { FieldBattle, Siege, SallyOut, Unsupported }

public sealed class EffectiveBattleSize {
    public int Requested { get; }          // 经清洗后的请求值（野战或攻城）
    public int TierLimit { get; }          // 本次决策实际采用的允许上限（正式档 StandardMax，或实验档 ExperimentalMax）
    public int SafeTroops { get; }         // 已校验安全容量对应人数
    public int Effective { get; }          // Override=true 时写入的生效值；Override=false 时该值不应用
    public bool Override { get; }          // 是否改写 _battleSize；false 表示保留原版值
    public bool Experimental { get; }      // 生效应值是否处于 >3000 的实验档
    public IReadOnlyList<string> Reasons { get; } // 稳定原因码，供日志/提示复用
}

public sealed class BootCapabilities {
    public BootCapabilities(int bootTierLimit, bool nativeReady,
        int validatedAgentCapacity, int marginAgents);
    public int BootTierLimit { get; }       // 仅在进程启动时决定：3000 或 4000
    public bool NativeReady { get; }
    public int ValidatedAgentCapacity { get; }
    public int MarginAgents { get; }
}

public static class BattleSizePolicy {
    public static EffectiveBattleSize Decide(
        ModSettingsSnapshot settings,
        BootCapabilities boot,
        BattleScenario scenario,
        ReleaseProfile profile,
        bool conflictDetected);
}
```

`ReleaseProfile` 是纯逻辑的发布门常量：`StandardMax=3000`（经正式档验收后可保持，若不达标只能下调为实际通过的最高档，且不得低于 200）、`ExperimentalMin=3001`、`ExperimentalMax=4000`、`HardMin=200`、`HardMax=4000`、`DefaultBattleSize=1000`、`SiegeAndSallyReleased=false`、`ExperimentalReleased=false`。正式档验收不通过时只能下调 `StandardMax` 并同步界面/文档；实验与攻城开关只能在对应实机验收通过并获用户确认后改为 `true`，改动必须留提交记录与复测。即使 `StandardMax` 下调，3001–4000 也只能在实验档门开启时生效，不把被下调的 2501–3000 自动变成实验档。

**档位与上限的计算规则：** 普通启动（`BootTierLimit=3000`）或实验未放开时，允许上限为 `StandardMax`（默认 3000）。只有 `BootTierLimit=4000` 且 `profile.ExperimentalReleased=true` 时才允许实验路径：`requested >= profile.ExperimentalMin` 的请求按 `min(requested, ExperimentalMax)` 计上限并走实验标记；`requested <= 3000` 仍按正式档 `StandardMax` 计。无论 `BootTierLimit` 收到什么值，凡 `profile.ExperimentalReleased=false` 时都封顶在 `StandardMax`；`BootTierLimit` 不是 3000/4000 的异常值按未认证处理（`CapacityNotValidated`，不覆盖）。这样 3000 不达标而下调 `StandardMax` 时，不会因开启实验开关而把 3000 当正式档放行。

**必经行为（每一条都先写失败测试）：**

- [ ] 默认设置全部正确；合法范围 200–4000 的整数、bool 字符串（`true`/`false`，大小写不敏感）正常解析。
- [ ] `BattleSize`/`SiegeBattleSize` 缺失、非数字（`NaN`、带小数、空串、中文数字）或 `<200`/`>4000` → 回退该字段默认 1000，记录对应 Issue；不崩溃。bool 缺失/非法 → 对应默认值并记录 Issue。缺失每个字段都要有独立测试。
- [ ] 范围边界：199 拒绝回退；200 接受；3000 接受；4000 接受但受档位控制；4001 拒绝回退。
- [ ] 实验开关关闭（启动档 3000）且请求 3001–4000 → 生效上限先压到 `StandardMax`（默认 3000），`Reasons` 含实验关闭压值码，且必须标记需要提示；3001、3500、4000 各测。`profile.ExperimentalReleased=true` 且启动档 4000 → 允许原请求到 4000，`Experimental` 仅当生效值 >3000；若 `ExperimentalReleased=false` 即使启动档误传 4000 也不得超过 `StandardMax`。
- [ ] **重启前不误报：** 启动快照 `BootTierLimit=3000`，即使当前设置对象里开关已改为 true（且 profile 已放开实验档），仍按启动档压值并记录 `RequiresRestart`；反向（启动 4000、之后关闭）当前进程仍按启动档 4000 工作并提示重启，重启后才按 3000。`BootCapabilities` 只保存启动档位/原生事实，进程内不可变，逐场传给策略；策略函数不得重新读取“当前开关”来决定档位。开关与启动档不一致且 `ExperimentalReleased=true` 时附加 `RequiresRestart` 原因；profile 未放开实验档时只报告档位上限，不误报“重启即可用”。
- [ ] `Enabled=false` → `Override=false`、不压值也不应用设置，原因 `Disabled`；原生容量是否留在进程由启动决定，不在决策里“回滚”。
- [ ] `conflictDetected=true` → `Override=false`，原因 `KnownConflict`，即使请求有效；不进入任何改写。
- [ ] 场景路由：`FieldBattle` 使用 `BattleSize`；`Siege`/`SallyOut` 仅当 `settings.EnableSiegeAndSally && profile.SiegeAndSallyReleased` 才使用 `SiegeBattleSize`（并从对应 `TierLimit` 起算），否则 `Override=false`，原因 `ScenarioNotReleased`/`ScenarioSwitchOff`；`Unsupported` 永远 `Override=false`。默认 profile 下，即使打开攻城开关也保留原版（A8 的第一阶段防线）。
- [ ] 生效值公式：`effective = min(requested, tierLimit, safeTroops)`。`Override=true` 仅当启用、无冲突、`boot.NativeReady`、场景允许且 `effective` 已通过容量校验。原生未就绪/容量未达校验 → `Override=false`（回退原版），记录 `NativeUnavailable`/`CapacityNotValidated`，不能硬超配。`safeTroops = floor((ValidatedAgentCapacity - MarginAgents) / 2)`；`MarginAgents` 为负或 `safeTroops < profile.HardMin` 视为容量未就绪，不覆盖；不得用负数/零冒充安全容量。
- [ ] 压值原因：`effective < requested` 时必带一个或多个原因码（`ClampedByExperimentalOff`、`ClampedBySafeCapacity`、`ClampedByTier`）。当 requested 本身低于原版但合法时允许降为 requested；当 requested 大于安全容量时压低。正好等于边界不标压值。`Experimental = Override && effective > 3000`。
- [ ] 正式上限下调场景：参数化测试 `StandardMax` 为 2500 时，实验关闭下请求 3000 被压到 2500 并带压值原因；实验开启且已放开、启动档 4000 时，请求 3000 仍压到 `StandardMax=2500` 且不标实验，请求 3001 才允许作为实验档。`StandardMax` 必须落在 200–3000，否则视为无效发布配置并不覆盖任何战斗。安全容量短于档位但 ≥200 时（`ValidatedAgentCapacity` 对应 `safeTroops` 小于请求）压到 `safeTroops` 并带 `ClampedBySafeCapacity`；该情况必须能被单测直接构造，运行时合规安装应已满足整档容量，见 E2 的故障注入验证。
- [ ] 保留原版值兜底：`Override=false` 时策略结果不得把 `Effective` 当作已应用的原版人数；运行时必须直接保留构造器算出的原值。测试覆盖失败返回不污染输入对象（策略无状态、不缓存跨战斗结果）。
- [ ] 运行 `scripts/test.ps1` 全绿并保存输出摘要到 `docs/superpowers/evidence/free-battle-size/unit-core.md`。
- [ ] Commit：`git add FreeBattleSize/src/FreeBattleSize.Core FreeBattleSize/tests/FreeBattleSize.Core.Tests`；说明 `feat: add FreeBattleSize configuration and tier policy core`。

**验收退出：** 所有纯逻辑行为有自动化测试，实验重启语义、非法值回退、未认证场景、失败关闭均被测试固定。

## Task 4: MCM 设置、持久化与实验档二次确认

**目的与验证边界：** 本任务实现六个 MCM 设置项、清洗后的 `SettingsService`、落盘审计 `SettingsFileReader` 与实验档会话确认 `ExperimentalConsent`，并完成可脱离游戏运行的单元测试。此时尚无游戏可加载的入口（Task 5 才建立），因此 MCM 页面/写盘往返与启动读回的真实行为在 Task 5 的启动冒烟中验证，实验档二次确认的实际 Inquiry 交互在 Task 12 验证；若实测显示 MCM 格式或字段名与这里假定不同，按探针结果修订本任务文件并保留提交记录，不改设置语义与默认值。

**Files:**
- Create `FreeBattleSize/src/FreeBattleSize/Configuration/FreeBattleSizeSettings.cs`
- Create `FreeBattleSize/src/FreeBattleSize/Configuration/SettingsService.cs`
- Create `FreeBattleSize/src/FreeBattleSize.Core/SettingsFileReader.cs`（纯读取与解析，跟随 MCM 往返探针确认的实际格式）
- Create `FreeBattleSize/src/FreeBattleSize/Configuration/ExperimentalConsent.cs`
- Create `FreeBattleSize/tests/FreeBattleSize.Core.Tests/SettingsFileReaderTests.cs`

**Interfaces:**
```csharp
// 由 MCM 发现并保存；这是设置 UI 与落盘的唯一写入口。
[AttributeGlobalSettings(typeof(FreeBattleSizeSettings))]
public sealed class FreeBattleSizeSettings : AttributeGlobalSettings<FreeBattleSizeSettings> {
    public override string Id => "FreeBattleSize";
    public override string DisplayName => "自由战场人数";
    public override string FolderName => "FreeBattleSize";
    public override string FormatType => "xml"; // 以实机 MCM 5.13.1 往返探针结果为准；不通过则调整并记录
    // 六个属性同名、同类型、同默认值；AttributeSetting 的范围/提示见下
}

public interface ISettingsService {
    event Action Changed;
    ModSettingsSnapshot Current { get; }      // 永远经过 SettingsSanitizer
    IReadOnlyList<string> LoadDiagnostics { get; }
    void Refresh();                         // 新战斗/新战役边界调用：重读 MCM 持久化结果并清洗
}

public interface IExperimentalConsent {
    bool IsConfirmedForThisSession { get; }
    void RequestIfNeeded(Action<bool> onResolved); // 首次进入可交互界面时弹出，取消则本会话按正式档上限（默认 3000）
}
```

**设置项与行为：**

- [ ] 六个 MCM 条目：`Enabled`（bool，默认 true）、`BattleSize`（int，200–4000，默认 1000，RequireRestart=false）、`EnableExperimentalHighTier`（bool，默认 false，RequireRestart=true）、`EnableSiegeAndSally`（bool，默认 false，RequireRestart=false）、`SiegeBattleSize`（int，200–4000，默认 1000）、`DiagnosticLogging`（bool，默认 false）。分组用 MCM 分组特性：常规（Enabled、BattleSize）、实验（EnableExperimentalHighTier、提示文字）、攻城与出城迎击（EnableSiegeAndSally、SiegeBattleSize，提示未认证时无效）、诊断（DiagnosticLogging）。使用 `MCM.Abstractions.Attributes.v2` 的 `SettingPropertyBoolAttribute` / `SettingPropertyIntegerAttribute` 与 `MCM.Abstractions.Base.Global.AttributeGlobalSettings<T>`；类与命名空间以本机 `MCMv5.dll` 5.13.1.0 的反射结果为准（已确认这些类型存在）。
- [ ] 实验开关的 `HintText` 必须写明：“3001–4000 为实验档，可能崩溃/卡顿，需重启并在进入游戏后再次确认；正式档 3000 稳定验收通过前不开放”。`EnableSiegeAndSally` 的提示写明“对应场景未通过验收前开启也走原版”。MCM 的 `RequireRestart=true` 之外，运行时 `SettingsService` 必须把“当前开关 vs 进程启动快照 `BootCapabilities.BootTierLimit`”的比较结果提供给 UI/通知，不能只依赖 MCM 标签。
- [ ] **持久化权威链：** MCM 负责写设置文件；`SettingsService.Refresh()` 读取当前 MCM 设置值，并用 `SettingsFileReader` 只读审计 MCM 落盘文件中的原始字段，把“缺失/非数字/越界”等原始问题交给 `SettingsSanitizer`。若 MCM 绑定实例与文件内容不一致，或文件解析失败，按失败关闭：运行时取清洗后的安全值（非法字段回退默认），写 `SettingsLoadIssue` 日志，不把异常冒到游戏。绝不由本模组代码直接写设置文件，所有正常设置修改走 MCM。
- [ ] 为 `SettingsFileReader` 按 MCM 5.13.1 的全局设置格式实现只读解析与往返测试样本；`FormatType="xml"` 等假定在 Task 5 的最小入口加载后由 MCM 往返探针确认（见 Task 5 的 `mcm-contract.md`）。如果实机格式或字段名与假定不符，以探针结果为准修订读取器与格式声明，不改设置项的语义/default。
- [ ] 外部编辑非法值的实机测试在 Task 5 入口可用后进行，并允许连同 Task 10 A2 一并补实机证据：手工把测试配置中 `BattleSize` 改为 `abc`、`199`、`4001`、删除字段、将 `Enabled` 改为非 bool；启动后不崩溃，运行时按清洗结果工作、日志含字段与原因。每次先备份、测完恢复合法默认。MCM 若在加载阶段自行重置文件，也要确认最终运行时值符合失败关闭并记录证据。Task 4 阶段先用 `SettingsFileReaderTests` 固定解析与非法值行为。
- [ ] 诊断开关立即生效：`DiagnosticLogging` 属性变化后下一次日志调用即采用新值；业务数字（`BattleSize`、`SiegeBattleSize`、`Enabled`、`EnableSiegeAndSally`）在下一场新战斗时取新快照，不改变已经构造的刷兵对象/进行中的战斗。
- [ ] 实验档二次确认：`ExperimentalConsent` 在进程启动读到的 `EnableExperimentalHighTier=true` 且 `profile.ExperimentalReleased=true` 时，于玩家首次进入存档/可交互界面时用游戏 Inquiry（`InformationManager.ShowInquiry` 或本机验证可用的等价原生 Inquiry）显示风险说明并要求确认；确认前本会话按正式档上限（默认 3000，若已下调则按实际 `StandardMax`）工作并写日志，确认后本会话才允许 3001–4000 并标注“实验档”。拒绝则本会话保持正式档上限、不得显示为已生效；MCM 的 `RequireRestart=true` 标签与此确认共同构成两道门。不得在没有任何提示时自动把 4000 当正式档运行。确认调用若失败，按拒绝处理（失败关闭）。
- [ ] 运行 `FreeBattleSize/scripts/test.ps1` 全绿，记录 `SettingsFileReader`/清洗与 `SettingsService` 可脱离游戏验证的逻辑输出。
- [ ] Commit：`git add FreeBattleSize/src/FreeBattleSize/Configuration FreeBattleSize/src/FreeBattleSize.Core/SettingsFileReader.cs FreeBattleSize/tests/FreeBattleSize.Core.Tests/SettingsFileReaderTests.cs`；说明 `feat: add MCM settings and experimental consent gate`。

**验收退出：** 设置类、`SettingsService`、`ExperimentalConsent` 与 `SettingsFileReader` 实现完成且可编译，相关纯逻辑单测全绿；MCM 页六项实际显示/修改/落盘/重启读回与非法外部编辑的实机验证由 Task 5 的启动冒烟关闭（必须在进入 Task 6 之前完成），实验档需重启的逻辑由 Task 3 单测固定、实际重启与二次确认交互由 Task 12 关闭。所有写入只经 MCM 落到本模组自己的全局设置文件，模组代码不直接写设置文件。

## Task 5: 运行时入口、锁定构建身份、冲突检测、日志与提示底座

**目的：** 在任何原生/托管补丁之前，先把“什么环境允许运行、失败如何可见、结果如何留证”做成可验证的底座。本任务结束时模组能加载、能自我识别、能写自己的日志和显示提示，但不改人数。

**Files:**
- Read（先用 Mono.Cecil/ILSpy 只读反射，结果写入证据）：`TaleWorlds.MountAndBlade.dll`、`TaleWorlds.ModuleManager.dll`、`TaleWorlds.Engine.dll`、`TaleWorlds.Native.dll`、`MCMv5.dll`、`0Harmony.dll`
- Create `FreeBattleSize/src/FreeBattleSize/SubModule.cs`
- Create `FreeBattleSize/src/FreeBattleSize/Runtime/RuntimeComposition.cs`（启动装配、服务生命周期，不依赖静态可变全局状态做决策）
- Create `FreeBattleSize/src/FreeBattleSize/Compatibility/BuildIdentity.cs`、`LockedBuildFingerprint.cs`、`CompatibilityGuard.cs`、`ConflictDetector.cs`
- Create `FreeBattleSize/src/FreeBattleSize/Logging/ModLogger.cs`、`LogPaths.cs`
- Create `FreeBattleSize/src/FreeBattleSize/Feedback/UserNotifier.cs`
- Create `FreeBattleSize/src/FreeBattleSize.Core/Diagnostics/DecisionLogFormatter.cs`、`UserNoticeText.cs`（纯文案/格式化，可单测）
- Create `FreeBattleSize/module/SubModule.xml`（工程根下单一源，不放在 csproj 源码目录内）
- Create `FreeBattleSize/scripts/collect-baseline.ps1`（只读采集版本/哈希/硬件/已装模块）、`FreeBattleSize/scripts/deploy-dev.ps1`（仅显式传 `-Apply` 时复制到游戏 `Modules\FreeBattleSize`）
- Create tests `FreeBattleSize/tests/FreeBattleSize.Core.Tests/DecisionLogFormatterTests.cs`、`UserNoticeTextTests.cs`（与已有 `SettingsFileReaderTests.cs` 同目录）
- Create 证据：`docs/superpowers/evidence/free-battle-size/api-contract.md`、`locked-build.md`、`runtime-smoke.md`、`mcm-contract.md`

**接口（名称可随本机 API 验证微调，但职责与失败语义不变）：**
```csharp
public enum CompatibilityStatus { Supported, UnsupportedBuild, KnownConflict, Indeterminate }
public sealed class CompatibilityResult {
    public CompatibilityStatus Status { get; }
    public IReadOnlyList<string> Reasons { get; }
    public BuildIdentity Identity { get; }
}

public interface ICompatibilityGuard { CompatibilityResult EvaluateAtBoot(); }
public interface IConflictDetector { IReadOnlyList<KnownConflict> FindActiveConflicts(); }

public interface IModLogger {
    void Summary(string eventName, string message);                 // 始终记录的关键事件
    void Diagnostic(string eventName, Func<string> detail);         // DiagnosticLogging 开时才求值/落盘
    void Error(string eventName, Exception ex, string message);     // 完整堆栈仅 DiagnosticLogging 开时落盘
}
public interface IUserNotifier {
    void Show(UserNotice notice);                                   // 中文可见消息；失败只记日志，不抛到游戏
    void ShowOncePerProcess(string key, UserNotice notice);
}
```

**已核实/待验证边界：**
- 已知 `SubModule.cs` 是游戏加载的入口；`OnSubModuleLoad`、`OnGameStart`/`OnGameEnd` 等生命周期签名、`MBAPI.IMBAgent`、`InformationManager` 显示消息、模块是否启用查询的准确 API 尚未在本机运行时验证，必须先反射/编译确认，禁止凭记忆写错 API 后把编译失败或静默不加载当作“没事”。
- 硬件只确认 CPU 为 AMD Ryzen 7 9800X3D；内存、显卡、画面设置留待 `collect-baseline.ps1`/系统查询补录，禁止猜测。
- 已知本机模块版本以规格 §6.1 为准；最终指纹必须来自实际文件哈希和已验证版本字段。`TaleWorlds.MountAndBlade.dll` 的 FileVersion 曾显示 1.0.0.0，不能拿它冒充游戏构建号。

**步骤：**

- [ ] 先做 `api-contract.md`：用 Mono.Cecil 检查 `SubModule` 基类可重写方法、`MBAPI.IMBAgent.GetMaximumNumberOfAgents()` 的确切声明与调用时机、`ModuleHelper`/模块列表查询 API、`InformationManager` 可用提示方法、`HarmonyInstance.Create`/`Patch`/`UnpatchAll` 的签名；记录每个符号的所在程序集、完整类型名、可见性与验证方式。任何找不到的 API 记录为未知，不凭猜测继续写相关代码。
- [ ] 写 `collect-baseline.ps1` 并在只读模式下运行：记录游戏路径、游戏主程序/Native/托管 DLL/衣谷与依赖模块关键文件的 SHA-256、文件大小、模块版本、已安装模块清单、当前启动器勾选状态（只读解析）、NuGet/gcc/dotnet 版本、CPU/内存/显卡/驱动与 OS 版本。硬件与画面设置中无法自动取得的字段标为“待人工补录”，不伪造。结果写 `locked-build.md`，`LockedBuildFingerprint.cs` 的期望值只从这份记录生成或核对。
- [ ] **兼容性守卫：** `BuildIdentity` 至少包含游戏锁定版本、Native DLL SHA-256、MountAndBlade 托管 DLL SHA-256、衣谷三国 DLL/关键数据指纹、锁定依赖版本（Harmony/MCM/ButterLib/UIExtenderEx）。`CompatibilityGuard` 用实际加载路径计算并与指纹精确比较：任一关键项不符、文件不可读、模块被其他位置同名加载、或无法判定 → `UnsupportedBuild`/`Indeterminate`（按不支持处理）。不提供“忽略版本”的正式开关。把判定结果写 Summary 日志。
- [ ] **冲突检测：** `ConflictDetector` 读取实际启用的模块列表；已知冲突表至少含 `Limitless`，只把“启用中”的列入冲突（已安装但未启用不算），并核对本机是否有其他已安装的已知原生容量/人数补丁模组，发现新候选须有版本/证据再纳入，不凭名字猜测。读不到启用列表 → 按 `Indeterminate` 失败关闭。判定为 `KnownConflict` 时给出可见提示“检测到 Limitless 与本模组互斥，请二选一；本模组本次不生效”，不安装任何原生或 Harmony 补丁；游戏应能正常启动。
- [ ] **日志：** 路径在启动时确定并写入 Summary 日志。优先使用游戏用户配置目录下独立 `FreeBattleSize` 日志夹（如 `Documents\Mount and Blade II Bannerlord\Configs\ModLogs\FreeBattleSize\`，最终以本机可写性与目录存在为准），绝不得写到 `Saves`、游戏安装目录或共享 Steam 云存档路径。每次启动一个带 UTC 时间戳的文件（或按天轮转并追加），UTF-8；线程安全；失败时降级为不写磁盘，不让 `IOException` 冒到游戏。Summary 级别始终记录：模组版本、锁定/实际身份判定、冲突结果、原生安装回执摘要、Harmony 安装结果、每场目标/非目标战斗的决策摘要、所有回退/压值原因。`DiagnosticLogging=true` 时额外写入详细构造参数、候选场景信号、容量字段、异常堆栈；闭时不构造昂贵详情字符串。日志绝不记录存档二进制内容或用户账号信息。日志开关即时生效且 `IModLogger` 每次调用读即时值。
- [ ] **提示：** `UserNotifier` 用 `api-contract.md` 验证过的可见消息 API（例如 `InformationManager` 的消息/提示），只在主线程可交互时调用；一次失败/抛错只记 Summary 错误，绝不从通知路径抛到游戏。文案集中在 `UserNoticeText` 可单测；数字用 invariant 格式。去重策略：启动类（冲突/不支持）每进程一次；每场新战斗的压值/实验档提示每场一次（即使文案同于上一场也要再次提示“本场已压低”）。`ShowOncePerProcess` 的键为稳定字符串。 
- [ ] **子模块与装配：** `SubModule` 启动时创建 `RuntimeComposition`，按“日志 → 采集身份/配置 → 兼容性 → 冲突 → （由 Task 6/7 接入）原生安装 → Harmony 安装”的顺序执行；Task 5 阶段后两步为空操作。`OnSubModuleUnloaded`/`OnGameEnd` 仅释放自有资源（日志 flush、停止遥测），不得移除原版模块或写存档。此阶段在用户批准部署前不得往游戏目录写任何东西；`deploy-dev.ps1` 先校验目标解析为 `...\Modules\FreeBattleSize` 且源产物在工作区内，拒绝覆盖未知目录。 
- [ ] **SubModule.xml：** 按本机可工作的模组清单格式编写，Id/Name 为 `FreeBattleSize`，版本从 `Directory.Build.props` 单一来源写入或由打包脚本校验一致；声明必需的官方模块、Harmony、MCM 依赖以确立加载顺序，不声明依赖 Limitless/FastMode/ExceptionSentry。SubModule 类类型指向 `FreeBattleSize.SubModule`，程序集只在模块自己的 `bin\Win64_Shipping_Client`。先用 `deploy-dev.ps1 -Apply`（需用户批准该次游戏目录写入）部署最小文件集做启动冒烟。
- [ ] **MCM 往返契约探针（关闭 Task 4 的运行期验收）：** 用已加载的最小入口打开本模组 MCM 设置页，确认六个条目显示及默认值/范围/提示文字；逐项改值 → 退出/关闭设置页让 MCM 落盘 → 核对实际文件路径、格式、字段名、写入值与重启后读回一致；再以备份后的测试配置做一次外部非法编辑（`BattleSize=abc`/`199`/`4001`/缺字段、`Enabled` 非 bool）并恢复默认。记录原值、操作、日志与结果到 `mcm-contract.md`。若 `FormatType="xml"`、字段名或属性 API 与 Task 4 假定不符，按实测修订 Task 4 的读取与设置声明（保留语义/default），重跑相关单测并把修订记入证据；在进入 Task 6 前这些运行期项必须闭合或如实标为阻塞，不得声称通过。
- [ ] **启动冒烟（先不装任何补丁）：** 启动游戏到主菜单 → 加载 `D:\dsh-work\.testdata\FreeBattleSize\Saves\` 里的测试档副本进入大地图 → 退出；确认：模组被加载且无加载错误；日志含版本/身份/冲突判定；当前已禁用的 Limitless 不误报冲突；六个设置可在 MCM 列表中实际看到且默认读值正确（修改/落盘/重启读回由 `mcm-contract.md` 证据覆盖）；游戏正常退出，记录到 `runtime-smoke.md`（命令/截屏路径/日志路径/检查人）。若某轮仅验证加载，该轮不宣称 MCM 持久化通过，须按上一项完成 `mcm-contract.md` 后在 Task 6 前关闭。
- [ ] 运行 `FreeBattleSize/scripts/test.ps1` 全绿；检查日志无混入测试存档路径；`git status` 确认未提交任何存档/日志/二进制。
- [ ] Commit：显式 `git add` 本任务源码、脚本、清单与证据文档；说明 `feat: add FreeBattleSize runtime entry, compatibility guard and logging`。

**验收退出：** 不装任何原版/第三方文件修改的前提下，模组入口被游戏真实加载；支持/不匹配/冲突三种判定有静默失败防线与可读证据；日志和提示可用；MCM 配置页面可见。未批准写入或尚未实测的部分只能标注为“未验证”，不能写成已通过。

## Task 6: 原生容量层产品化（仅按 Task 1 的 GO 报告实现）

**前置门：** Task 1 报告必须为 `GO` 且已获用户确认进入实现。原生补丁的精确地址、原始字节、安装顺序、安全执行时机、读回与回滚方式只以该报告为准；报告没有证明的内容不得猜测，遇到新缺口先回 Task 1 补证或停下问用户。

**目的：** 把已验证的探针实现为可发布、可诊断、失败关闭的原生容量层。本任务只负责“启动时把引擎 Agent 容量按启动档位抬到要求并校验”，还不改写任何战斗人数。

**Files:**
- Read：`docs/superpowers/evidence/free-battle-size/01-native-feasibility.md`、`tools/native-spike/` 的最终版本
- Create `FreeBattleSize/native/FreeBattleSize.Native/include/fbs_native.h`
- Create `FreeBattleSize/native/FreeBattleSize.Native/src/free_battle_size_native.c`（导出/参数校验/回执/幂等/回滚编排）
- Create `FreeBattleSize/native/FreeBattleSize.Native/src/bannerlord_1_4_8_patch.c` 与同名 `.h`（报告锁定的 RVA、签名、字节、trampoline/全局补丁清单；命名可随报告微调但必须单列锁定版本）
- Create `FreeBattleSize/src/FreeBattleSize/Native/NativeLoader.cs`、`NativeBridge.cs`、`NativeCapacityService.cs`
- Create `FreeBattleSize/src/FreeBattleSize.Core/Native/NativeContract.cs`、`NativeReceiptValidator.cs`
- Create `FreeBattleSize/tests/FreeBattleSize.Core.Tests/NativeReceiptValidatorTests.cs`
- Update `FreeBattleSize/src/FreeBattleSize/Runtime/RuntimeComposition.cs`
- Update `FreeBattleSize/scripts/build-native.ps1`、`FreeBattleSize/scripts/build.ps1`、`FreeBattleSize/scripts/test.ps1`（构建产物与测试覆盖原生）
- Create 证据 `docs/superpowers/evidence/free-battle-size/native-integration.md`

**契约（C ABI，使用标量/输出参数避免跨编译器结构体对齐差异）：**
```c
uint32_t fbs_native_abi_version(void); /* 产品 ABI 版本，与托管期望值精确匹配 */

/* 返回 0=本次安装成功，1=此前已成功安装（幂等），负值为失败码。
 * required = 2 * tier_limit + margin_agents（32 位溢出即拒绝）。
 * 仅当锁定版本/代码签名/原字节/执行环境全部校验通过且全部补丁点写入并回读成功后返回 0 或 1；
 * 任何中途失败必须逆序回滚已写点并恢复页保护，返回负值，不留下半安装状态。 */
int32_t fbs_native_install(uint32_t tier_limit, uint32_t margin_agents,
    uint32_t* out_capacity_before, uint32_t* out_capacity_after,
    uint32_t* out_applied_sites, uint32_t* out_failure_code);

uint32_t fbs_native_readback_capacity(void); /* 安装后的实际引擎容量读回，失败返回 0 */
/* 仅诊断/测试使用：逆序恢复原字节并回读；正常产品路径不调用。 */
int32_t fbs_native_rollback(uint32_t* out_restored_sites);
```

`NativeReceiptValidator` 是纯逻辑：输入安装返回值、ABI、要求容量、回执容量、托管侧 `MBAPI.IMBAgent.GetMaximumNumberOfAgents()` 读回、margin；只有 `status ∈ {0,1}`、ABI 匹配、未溢出、回执容量等于托管读回且 `readback >= required(tier_limit, margin)` 时才返回 `NativeReady=true`。失败返回稳定错误码和可读原因，`ValidatedAgentCapacity=0` 或实际未通过值不得标 ready。

**步骤：**

- [ ] 先复读 GO 报告，把要落成代码的每个原生点整理为 `patch_plan` 表（RVA、文件/内存基址取得方式、原字节、写入方式、回读、依赖顺序、并发假设）；若报告依赖“游戏尚未调用过容量 getter/分配器”这一时机，明确写出并设计验证，不靠假设。保留 Task 1 探针作对照，产品源码可复用其已审查函数但不直接引用 `tools/` 目录产物。
- [ ] `fbs_native_install` 自校验：PE 架构为 x64；模块基址来自当前进程真实主模块；锁定文件签名/哈希与嵌入常量一致（由 Task 1 确定具体校验对象）；每个补丁点实际字节与原字节逐一比对；`tier_limit` 只能是 3000 或 4000，`margin_agents` 为已固化常量且 `required` 不溢出。任一不满足先返回负码，零内存写入。错误码枚举化并同步到托管错误文案表，禁止只有“失败”一个笼统值。
- [ ] 内存写入只在进程内：按报告顺序对目标页 `VirtualProtect` 为可写→写入→刷新指令缓存（若报告需要）→恢复原页保护；每步后核对读回。安装器用进程内一次性幂等保护（重复调用返回 1 且不二次改写）；假定调用线程与游戏启动线程的关系以 Task 1 报告/实测为准，若存在并发访问风险用一次性互斥并在报告中记录。不写磁盘上的任何游戏文件，不创建持久化缓存，不使用环境变量/配置文件决定是否绕过签名。
- [ ] 失败回滚：若第 N 个点写入后回读失败或抛错，逆序恢复 1..N 到原字节，逐点读回原字节并恢复页保护，记录 `restored_sites` 到 `out_failure_code`/日志可读的摘要。若回滚自身失败，返回专门的严重失败码，托管层写 Error 并提示用户重启游戏，绝不再尝试额外补写。`fbs_native_rollback` 仅用于 Task 8/E1 诊断验证，产品 Release 代码不调用它。
- [ ] 托管加载：不依赖 `DllImport("FreeBattleSize.Native")` 的隐式搜索路径。`NativeLoader` 用 `typeof(SubModule).Assembly.Location` 推出本模组 `Win64_Shipping_Client` 目录，校验 `FreeBattleSize.Native.dll` 存在且哈希/文件名符合锁定产物后，以绝对路径 `LoadLibraryExW` 加载，`GetProcAddress` 取得全部入口并转委托；任何 `DllNotFound`/`BadImageFormat`/`EntryPointNotFound`/权限错误都被捕获为不可用，不重试加载其他路径的同名 DLL。加载成功后持有句柄直到进程结束，不调用 `FreeLibrary`。
- [ ] `NativeCapacityService.Initialize(RuntimeComposition, bootTierLimit, marginAgents)`：仅在兼容性 `Supported` 且无已知冲突时调用。`bootTierLimit` 在进档前读取 MCM 已落盘的 `EnableExperimentalHighTier` 并按 `ReleaseProfile` 计算：只有 `ExperimentalReleased=true` 且开关为 true 才请求 4000，否则 3000；实验二次确认（Task 4）不阻止启动时预留 4000 容量，它只决定本会话能否把生效应值放到 >3000（见 Task 3/7），避免确认后还要重启。Task 6 阶段 `ExperimentalReleased=false`，因此实际只会请求 3000。
- [ ] 安装时机只使用 Task 1 验证过的早期启动回调（由 `api-contract.md` 与 GO 报告确定）。安装后立即通过 `MBAPI.IMBAgent.GetMaximumNumberOfAgents()` 读回并交给 `NativeReceiptValidator`；同时确认 `DefaultBattleMissionAgentSpawnLogic.MaxNumberOfAgentsForMission` 的静态缓存尚未被提前初始化或等于新读回值（按 Task 1 报告验证方法）。若读回不符或低于要求：`NativeReady=false`，Summary 记录失败码与前后值，提示“原生容量未就绪，本模组不改变战场人数”，游戏按原版继续。
- [ ] 生成 `BootCapabilities` 并保存在 `RuntimeComposition`：`BootTierLimit` 为启动时请求值，`NativeReady` 为验证结果，`ValidatedAgentCapacity` 为实际读回，`MarginAgents` 为固化余量。Task 7 之后每场构造决策均使用同一个不可变实例；不得因配置改动在进程内重建/重装原生层。若 `Enabled=false` 启动，Task 6 仍按上述规则安装原生容量（以便用户本会话内重新启用 `Enabled` 时下一场即可用，符合“下一场新战斗生效”）；`Enabled=false` 只由 Task 3 策略停用托管改写，原生补丁彻底不加载只能通过游戏启动前取消勾选模组。已知冲突/身份不支持时不调用 `fbs_native_install`。
- [ ] 单元测试 `NativeReceiptValidatorTests`：成功/幂等成功均 ready；ABI 不符、负状态、要求溢出、读回为 0、回执与托管读回不一致、读回低于要求、负 margin、tier 非 3000/4000 → 全部不 ready 且错误码稳定。用 `dotnet test` 实跑记录。
- [ ] 原生层最小化的自测（可编译的 C 测试或诊断导出）：x64 构建成功且导出表含上述符号；用独立测试调用验证 `margin`/`tier` 溢出拒绝为纯函数；真实补丁点的签名/回滚校验在游戏内由 GO 探针已覆盖，产品版需在本次真机冒烟中复验。不要给产品 DLL 添加任何测试后门或环境变量开关。
- [ ] 真机冒烟（用户批准更新 `Modules\FreeBattleSize` 后）：Release 原生 DLL 与托管模块部署 → 启动到主菜单/进测试档前检查 Summary 日志含 `native installed`、前后容量、要求容量、回执状态；确保未到进档/首战前容量已抬高；以默认 1000 进一场野战并返回大地图/退出，确认未改动任何战斗人数（Task 7 未装适配）且无崩溃。若 Task 1 报告要求特定启动屏或时机，按报告执行并记录截屏/日志。结果写入 `native-integration.md`。
- [ ] Commit：`git add FreeBattleSize/native FreeBattleSize/src/FreeBattleSize/Native FreeBattleSize/src/FreeBattleSize.Core/Native FreeBattleSize/src/FreeBattleSize/Runtime/RuntimeComposition.cs FreeBattleSize/tests/FreeBattleSize.Core.Tests/NativeReceiptValidatorTests.cs FreeBattleSize/scripts docs/superpowers/evidence/free-battle-size/native-integration.md`；说明 `feat: add self-verifying native agent capacity layer`。

**验收退出：** 产品 Release 的原生层在锁定构建上能安全安装、读回满足 `2*tier+margin` 且失败关闭；不匹配/失败时无半安装；真机默认 1000 行为正常；尚无任何超过原版的人数生效证据（那属于 Task 7/10）。

## Task 7: 场景识别与最小 Harmony 适配（唯一改写 `_battleSize` 的地方）

**目的：** 在原生容量层已就绪后，只对经实测能可靠识别的“玩家参与的战役野战”构造实例，把 Task 3 决策的生效值写入 `DefaultBattleMissionAgentSpawnLogic._battleSize`。这是整个模组唯一改写战斗人数的托管路径。

**Files:**
- Create `FreeBattleSize/src/FreeBattleSize/Scenarios/ScenarioClassifier.cs`（读取 `Mission.Current`/游戏状态/`BattleSizeType` 的已验证信号）
- Create `FreeBattleSize/src/FreeBattleSize/Patches/SpawnLogicAdapter.cs`、`PatchInstaller.cs`（Harmony ID、目标解析、安装/移除）
- Create `FreeBattleSize/src/FreeBattleSize/Runtime/BattleApplicationRegistry.cs`（进程内弱引用记录已应用实例，供 Summary/遥测读取；不进入存档）
- Update `FreeBattleSize/src/FreeBattleSize/Runtime/RuntimeComposition.cs`
- Create 证据 `docs/superpowers/evidence/free-battle-size/scenario-probe.md`、`managed-adapter.md`、`logs/task7-*`

**关键基线（锁定版本已反编译确认，实施前用 Cecil 再核对成员令牌）：**

```csharp
// TaleWorlds.MountAndBlade.DefaultBattleMissionAgentSpawnLogic
// 目标构造：(IMissionTroopSupplier[] suppliers, BattleSideEnum playerSide, Mission.BattleSizeType battleSizeType)
private int _battleSize; // 元数据 readonly；构造后仅本适配器经反射改写
public int BattleSize => _battleSize;
public int MaxNumberOfAgentsForMission => ... MBAPI.IMBAgent.GetMaximumNumberOfAgents() ... // 静态缓存
public int MaxNumberOfTroopsForMission => MaxNumberOfAgentsForMission / 2;
```

**步骤：**

- [ ] 静态确认目标：用 Mono.Cecil 核对构造函数参数类型序列、`_battleSize` 字段名/类型/IsInitOnly、`BattleSize` getter 返回该字段、`Mission.BattleSizeType` 实际枚举成员及其整数值、Harmony 2.4.2 的方法解析方式；将结果写入 `managed-adapter.md`。若字段名、签名或枚举与基线不符，视为锁定构建不匹配，不安装补丁。
- [ ] **先只观察、不改写。** 在开发构建中给目标构造函数装只读探针（或 `DiagnosticLogging` 下的日志分支），对每次构造记录：`battleSizeType` 原始名称/值、`Mission.Current` 是否存在及其可读场景/模式信号、当前游戏状态类型、调用时所在线程、构造前后 `BattleSize` 与 `MaxNumberOfAgentsForMission` 读回、`suppliers` 长度与可读的兵源摘要。不要记录无意义的巨大对象图，不做任何字段写入。 
- [ ] 用测试档逐个进入并抓取：① 战役中玩家加入的普通野战（含坐骑/多波增援前至少一场）；② 自定义战斗；③ 竞技场；④ 训练场；⑤ 藏身处/盗匪巢穴；⑥ 攻城（进攻方）与守城（防守方）；⑦ 出城迎击；⑧ 村民劫掠/其他会构造该类的非目标场景（有哪些就记录哪些，未构造也记录）；⑨ AI 对 AI 自动结算不进入任务的观察。每类记录时间、截图/日志路径、是否调用目标构造、各候选信号值。将可知/未知类别写入 `scenario-probe.md` 真值表；无法进入的场景标“未取得实机样本”，不得凭空填值。
- [ ] **选正允许清单。** 仅当已实证的信号对“玩家参与的战役野战”形成稳定且唯一的组合，并且能排除自定义、竞技场、训练场、藏身处、攻城/守城/出城迎击、劫掠等所有已知非目标时，才在 `ScenarioClassifier` 中放行为 `FieldBattle`。不能用单一 `battleSizeType` 猜测自定义/战役差异；若同一枚举值同时覆盖目标与任一非目标且没有其他可靠正信号可区分，则该类返回 `Unsupported`。读取不到必要上下文、枚举未知、信号组合不在已验证表、信号抛错 → `Unsupported`（宁可不生效）。`Siege`/`SallyOut` 可在样本支持时分别返回对应枚举，但默认 `ReleaseProfile.SiegeAndSallyReleased=false` 使策略不覆盖；`FieldBattle` 之外一律不覆盖。
- [ ] **安装补丁：** 仅在 `CompatibilityGuard=Supported`、无已知冲突、`BootCapabilities.NativeReady=true` 且 Task 5 装配完成后，用 `new Harmony("FreeBattleSize.Adapter")`（唯一稳定 ID）以显式 `MethodInfo`（`AccessTools.Constructor(...)` 或等价已验证 API）安装 `SpawnLogicAdapter.Postfix`；不使用特性扫描以免误补丁其他重载。安装失败/目标不存在/重复安装异常：记录 Error，`RuntimeComposition` 标记 `AdapterInstalled=false`，不重试、不继续任何人数改写。只有这一个原方法被补丁；不补 `BannerlordConfig` getter、`MissionBattleSideSpawnContext`、`Init`、增援、AI、结算或任何其他类型。原生未就绪/冲突时不安装此补丁。
- [ ] **Postfix 入口：** 签名与该构造函数参数一致（含 `__instance`、`battleSizeType`，需要时用已验证的 Harmony 注入参数）；整个方法体包在最外层 `try/catch(Exception)` 中，异常只写 Summary/Error 日志并返回，绝不再抛回原版构造。不捕获/隐藏 `StackOverflowException` 等不可捕获错误（那属于 Bug 不能靠 catch 宣称稳定）。适配器无状态：不写 `Campaign` 对象、不写任何存档/文件（除日志/提示）、不在静态里按战斗缓存配置结果。
- [ ] **决策与写入顺序（每次构造只执行一次）：**
  1. `SettingsService.Current` 取清洗后的快照；`scenario = ScenarioClassifier.Classify(...)`；调用 `BattleSizePolicy.Decide(settings, bootCapabilities, scenario, ReleaseProfile.Current, conflictDetected:false)`。`bootCapabilities` 是 Task 6 的不可变实例；若 `AdapterInstalled=false` 本方法不会被调用。
  2. 记录 Summary 决策事件：`battleId`（进程内自增/随机 ID，非存档字段）、requested、tierLimit、safeTroops、effective、override、experimental、originalBattleSize、reasons。`DiagnosticLogging=true` 另记场景信号/构造参数。关闭时也要记录决策摘要与所有回退/压值原因。
  3. 若 `Override=false`：直接返回，不改字段，不显示“已生效”提示。`Disabled` 属于用户正常关闭，Summary 可记一次级别；其余回退原因记录并按需提示（如未就绪已由启动提示）。绝不把 `Effective` 当作已应用值写进遥测。
  4. 若 `Override=true`：先读取原字段值 `original`。若 `decision.Effective == original`，只需回读确认并记录；若不同，使用缓存的 `FieldInfo`（或已验证的 `FieldRef`；Mono 下以实测允许的方式为准）写入 `effective`，立即读回。写入抛错或读回不等于 `effective` → 尝试把 `original` 写回（若此前已成功写入）并读回确认；记录 Error，提示“本场未能应用，已回退原版人数”，不再做其他修改。只有确认读回等于生效值才标记本场已应用。
  5. 成功应用后，`BattleApplicationRegistry` 记录该实例的原始值/生效应值/场景/原因，供 Task 8 遥测验证“实际读回与生效值一致”；不跨战斗复用。若 `effective < requested` 或 `decision.Experimental`，通过 `UserNotifier` 每场提示一次（含压到多少/实验警告）；若原因含 `RequiresRestart` 且当前开关与启动档不一致，提示“需重启后生效，本场仍按 X”。若 `effective == requested` 且在正式档内，不刷提示。
- [ ] 边界确认：`Enabled`/`BattleSize`/`SiegeBattleSize`/`EnableSiegeAndSally` 在战斗进行中改变，不得触发已存在实例更新；Postfix 只在构造时运行一次。用户回到大地图改值并进入下一场新战斗时使用新快照。`DiagnosticLogging` 切换立即影响后续日志。`Enabled=false` 启动且稍后改回 true：原生已安装、补丁已装，下一场即可按策略生效，无需重启；实验开关改动仍需重启（启动档位固定）。
- [ ] 单元测试可测部分：场景枚举/文案/原因映射（`UserNoticeText`）、`BattleSizePolicy` 组合矩阵已在 Task 3 覆盖；为适配器外层封装抽出纯函数 `AdapterPlan.Build(logger?,...)`（输入场景/设置/启动能力/原值→输出是否写、写什么、原始错误如何表示）并测试“Override=false 永不写”“写回失败恢复原值”的逻辑分支；真实反射/Harmony 路径由实机冒烟验证，不能以模拟单测代替。
- [ ] **早期功能冒烟（不是最终 A4/B 验收）：** 用户批准更新测试模块后，在测试档准备足够兵力的野战，先后用 MCM 设 1000（默认不改人数）与 1500/2000 中至少一个 >1000 的值进入新野战；检查 Summary/遥测（先可用手工日志读回）：目标实例 `BattleSize` 等于生效值、实际人类士兵峰值超过 1000 且不超过生效值、达到生效后能正常结束战斗并回大地图；在自定义战斗/竞技场/藏身处至少确认不被改写（若样本已可得）。失败不继续升级档位，保留日志与现象再调试。记录到 `managed-adapter.md`，明确标“开发冒烟，不计入正式验收通过”。
- [ ] 运行测试与构建；确认没有游戏原文件被改；`git status` 仅预期源码/证据。
- [ ] Commit：`git add FreeBattleSize/src/FreeBattleSize/Scenarios FreeBattleSize/src/FreeBattleSize/Patches FreeBattleSize/src/FreeBattleSize/Runtime FreeBattleSize/tests docs/superpowers/evidence/free-battle-size/scenario-probe.md docs/superpowers/evidence/free-battle-size/managed-adapter.md`；说明 `feat: add guarded scenario classifier and spawn logic adapter`。

**验收退出：** 只有经实证的正允许场景会被改写，未知/非目标保持原版；写入有回读与失败恢复；没有在未证明场景下出现人数被改的记录；开发冒烟证明整条“配置→策略→Harmony→生效值”路径能跑通，但正式验收尚未宣称通过。

## Task 8: 仅诊断构建的遥测、性能统计与故障注入

**目的：** 让 A/B/C/D/E 验收能用客观日志与数值判定，而不是凭“看起来能跑”。诊断能力仅存在于 `FBS_DIAGNOSTIC` 编译变体，发布包不得含任何遥测/注入代码。

**Files:**
- Create `FreeBattleSize/src/FreeBattleSize/Diagnostics/TelemetrySession.cs`、`MissionTelemetryBehaviour.cs`、`TelemetryCsvWriter.cs`、`FaultInjection.cs`
- Create `FreeBattleSize/src/FreeBattleSize.Core/Diagnostics/FrameTimeStats.cs`、`TelemetrySchema.cs`
- Create `FreeBattleSize/tests/FreeBattleSize.Core.Tests/FrameTimeStatsTests.cs`、`TelemetryCsvTests.cs`
- Update `FreeBattleSize/src/FreeBattleSize/FreeBattleSize.csproj`（`Diagnostics` 条件编译/诊断配置）、`FreeBattleSize/scripts/build.ps1`（`-Diagnostic` 输出到独立 `artifacts/diag/`，不改 Release 产物）
- Create 证据 `docs/superpowers/evidence/free-battle-size/diagnostics.md`

**遥测（只在诊断构建启用，只读）：**

```text
每次目标战斗一个 battle CSV（另有同名 json/meta 头可读）：
  meta: schemaTag, 模组版本/提交, 游戏版本, UTC开始/结束, 场景, 是否接管, requested,
        tierLimit, safeTroops, effective, originalBattleSize, finalBattleSize,
        experimental, reasons, validatedAgentCapacity, marginAgents, 采样口径版本
  sample: utc, realtimeSeconds, missionElapsed, totalAgents, humanAgents,
          aliveHumanAgents, aliveHumanSideA, aliveHumanSideB, mountAgents,
          occupiedSlotsIfAvailable, workingSetBytes
  summary: peakAliveHumanAgents, peakTotalAgents, frameCount, meanFps, low1PercentFps,
           maxFrameMs, framesOver1000ms, battleEndedNormally, endReason/settlement
```

- [ ] **口径先验证后固定：** 在锁定 DLL 上确认 `Mission`/`Agent` 可读字段（人类 vs 坐骑、存活、阵营、`Mission.Agents` 是否含已死/未上场的保留实体等），在 `diagnostics.md` 写明用于“同时参战人类士兵”的精确布尔表达式与探针证据。士兵口径按人类 Agent 计算，不含坐骑；玩家/英雄若与原版部署计数有系统差异，单独列出原始分类计数并在报告中说明，不用它来掩盖受管人数超限。普通 1000 基线先跑一场校准采样，确认无因枚举/暂停误计。
- [ ] **只读接入：** 用 `api-contract.md` 已验证的 `MissionBehavior`/mission 生命周期接入诊断采样，不新增 `CampaignBehavior`，不修改任务/角色/战役对象，不写存档。只在诊断构建由 `RuntimeComposition` 装配；遥测异常自己捕获并停用本会话采样，不影响游戏战斗。采样间隔约 250ms（峰值采样粒度写入证据；若峰值高频抖动风险大，可提高到 100ms，但不得给 Release 增加开销）。每场结束/退出时 flush；崩溃时至少有周期性已落盘片段。写 `FreeBattleSize` 自己的 diagnostic 子目录，UTF-8/InvariantCulture，字段含逗号/换行时正确转义。
- [ ] **帧时间与性能：** 诊断构建在每个活跃任务帧用高分辨率计时读取帧间隔，剔除暂停、加载、菜单和游戏未渲染间隔；用不可变纯函数 `FrameTimeStats` 统计：`meanFps = frameCount / totalMeasuredSeconds`；`low1PercentFps = 1 / (最慢 ceil(frameCount*1%) 帧的帧时间均值)`（至少取 1 帧；精确到测试定义），另记 `maxFrameMs`、超过 1000ms 的帧数与总时长。B2 的 30/20 门槛使用实际有效战斗测量窗口的汇总，不接受把部署等待、暂停菜单或低负载跑图混入改善数值；若使用外部工具复核，记录工具/版本/原始文件，不以外推代替实测。内存：每约 5 秒采样 `WorkingSet64`/Private Bytes，记录基线（进战前热身之后）到战末趋势与是否 OOM/崩溃；显存由可用系统计数器或人工工具记录，取不到就写“未取得”，不编造。 
- [ ] `FrameTimeStatsTests`：等间隔 10ms 帧均值 100 FPS、1% low 口径与慢帧排序正确；非整除 1% 帧数向上取整；混入 1s 以上长帧计入最大帧/卡顿计数；少于 1 帧/总时长 0 返回“无数据”而非除零；平均与低帧用 doubles 计算并做容差断言。`TelemetryCsvTests`：中文字段/逗号/双引号/换行的 RFC4180 转义、invariant 小数、schema 列顺序稳定。记录测试输出。
- [ ] **Summary 应用证据：** 诊断构建把 Task 7 的 `BattleApplicationRegistry` 与 `MissionTelemetryBehaviour` 关联：CSV meta 写入 `originalBattleSize`、`finalBattleSize`（从实例 `BattleSize` 实时读取）和 policy `effective`。验收时以“读回值、峰值人类存活数、总 Agent 数”三者对照，而不是只看策略函数返回值。实际峰值确认要发生在首波投入之后而不是加载瞬间。若一次战斗没有产生 telemetry，该场不算验收证据。
- [ ] **故障注入（全部编译期隔离）：**
  - `FaultInjection` 文件、环境变量名、解析和所有注入分支必须在 `#if FBS_DIAGNOSTIC` 内；Release 编译不包含该类型，且不读任何 `FBS_DIAG_*` 环境变量。环境变量只在诊断构建进程启动时解析一次，未知值记日志忽略。发布构建不提供任何绕过签名/读回的魔法开关。
  - `FBS_DIAG_FAULT=adapter-throw`：Task 7 适配器计算完计划、尚未写字段前抛出测试用 `InvalidOperationException`，必须被适配器外层 catch 捕获；用于 E3（原始字段保持原版值、战斗继续、日志见错误但无游戏崩溃）。 
  - `FBS_DIAG_FAULT=capacity-clamp:<safeTroops>`：只在诊断会话把用于策略的 `ValidatedAgentCapacity` 换成 `2*safeTroops + marginAgents`（要求 safeTroops∈[200, tierLimit-1]），用于 E2 的可复现护栏测试：请求 3000、注入 safe=2200，应实际压到 2200 且可见提示，不硬超配，CSV 记 injected 标记。它模拟“读回容量已验证但低于请求上限”；正式运行不得设置此变量。 
  - `FBS_DIAG_FAULT=identity-mismatch`：在兼容性守卫处模拟锁定指纹/版本不符，用于 E1 的身份门；同时另构建一个只改错原生期望签名的诊断 Native DLL 变体（C 编译宏，仅诊断用）验证真正 `fbs_native_install` 在签名检查失败时零写入返回错误。两种变体分别记录，不混称。 
  - `FBS_DIAG_FAULT=harmony-install-error`：模拟 Harmony 安装失败，确认不安装适配器且游戏按原版；可选 `native-readback-low` 模拟托管层读回校验失败。每个故障都只影响对应门，不产生真实存档格式改动。
- [ ] `FreeBattleSize/scripts/build.ps1 -Diagnostic` 必须产出独立目录/文件名可区分（例如 `FreeBattleSize/artifacts/diag/`，程序集含诊断符号的可验证标记）；正常 `FreeBattleSize/scripts/build.ps1` 默认 Release 不定义 `FBS_DIAGNOSTIC`。构建日志与产物路径写 `diagnostics.md`。 
- [ ] **诊断冒烟：** 部署诊断构建到自有测试模块目录（用户批准），用测试档进行一场 1000 或开发用 1500 野战：确认 `telemetry` CSV meta/sample/summary 写出、字段正确、实例读回与策略值相符、峰值计数合理；看日志大小与帧率无异常影响。结果（含实际字段样本、路径）写 `diagnostics.md`。这证明工具可用，不是正式验收结论。
- [ ] Commit：`git add FreeBattleSize/src/FreeBattleSize/Diagnostics FreeBattleSize/src/FreeBattleSize.Core/Diagnostics FreeBattleSize/tests/FreeBattleSize.Core.Tests/FrameTimeStatsTests.cs FreeBattleSize/tests/FreeBattleSize.Core.Tests/TelemetryCsvTests.cs FreeBattleSize/src/FreeBattleSize/FreeBattleSize.csproj FreeBattleSize/scripts/build.ps1 docs/superpowers/evidence/free-battle-size/diagnostics.md`；说明 `feat: add diagnostic-only telemetry and fault injection`。

**验收退出：** 诊断构建可量化人数峰值、总 Agent、帧率与内存趋势，并可按名复现 E2/E3/E1 注入；Release 构建不含诊断代码（严格验证在 Task 9）。该任务本身不关闭任何用户验收项。

## Task 9: Release 打包、安装/卸载脚本、静态门禁与使用文档

**目的：** 产生第一个可交给正式验收的只读行为发布候选：包内容最小、可复现、无诊断后门；安装/卸载只动自建目录；D6 的静态证明可重跑。

**Files:**
- Update `FreeBattleSize/module/SubModule.xml`（Task 5 在工程根建立的单一清单源；占位版本从 `Directory.Build.props` 注入，不另存第二份清单）
- Create `FreeBattleSize/scripts/pack.ps1`、`verify-static.ps1`、`install.ps1`、`uninstall.ps1`（开发期 `deploy-dev.ps1` 复用同一 staging 逻辑，不再各自拼包）
- Create `FreeBattleSize/README.md`（面向用户的安装/设置/日志/已知限制/故障排查初稿；性能与最终支持范围待 Task 10–12 实测后回填，不提前写“已通过”）
- Create `FreeBattleSize/docs/static-allowlist.txt`（经人工审查的只读游戏 API 引用/允许写文件位置白名单；每一项需理由）
- Create 证据 `docs/superpowers/evidence/free-battle-size/static-audit.md`、`release-artifact.md`
- Update `FreeBattleSize/.gitignore`（忽略 `artifacts/`，证据中的大型 dump/原始导出若要入库只在体积允许时；入库证据清单/摘要，原始日志归档位置写明）

**步骤：**

- [ ] `pack.ps1` 固定流程：清理/重建专用 staging → 运行测试与 Release 构建（真实退出码）→ 仅复制白名单产物到 `FreeBattleSize/artifacts/staging/FreeBattleSize/`：`SubModule.xml`、`bin/Win64_Shipping_Client/FreeBattleSize.dll`、`FreeBattleSize.Core.dll`、`FreeBattleSize.Native.dll`（以及验证所需的纯文本 README，不含游戏 DLL、MCM/Harmony、PDB、诊断 DLL/CSV/日志、源代码）→ 输出 `FreeBattleSize/artifacts/release/FreeBattleSize-<version>.zip` 与 SHA-256 清单。`SubModule.xml` 的 Id/Name/版本与程序集/包名在打包时断言一致；`DLLName`/类类型按实机加载成功形式。
- [ ] **Release 隔离：** `pack.ps1` 默认引用 Release 构建；`verify-static.ps1` 用 Mono.Cecil/CLI metadata 检查打包的 `FreeBattleSize.dll` 不含 `TelemetrySession`、`MissionTelemetryBehaviour`、`TelemetryCsvWriter`、`FaultInjection` 等诊断类型/成员，metadata 用户字符串不含诊断开关标记 `FBS_DIAGNOSTIC`、`FBS_DIAG_FAULT` 以及故障注入值 `adapter-throw`/`capacity-clamp`/`identity-mismatch`；`FreeBattleSize.Core.dll` 也不含 `FBS_DIAGNOSTIC` 条件代码的产物（若纯统计类型只在诊断编译时编入）。若某类型因共享签名仍被保留导致扫描误报，不得简单加白；改为拆分诊断程序集/条件编译到类型不存在后再过门。
- [ ] **静态存档/兼容门（D6）：** 扫描 Release 两个托管程序集的 TypeDefinition/MemberReference/用户字符串与源码写入点：硬失败名单含 `SaveableTypeDefiner`、`CampaignBehavior`、`SyncData`、`SaveManager`（本模组引用/定义皆禁止），以及非白名单的 `TaleWorlds.CampaignSystem`/`TaleWorlds.SaveSystem` 成员引用。所有引用必须逐条审阅为只读并在白名单附理由；改动后重跑，不允许用宽泛前缀白名单掩盖新写入。源码扫描所有文件/流/注册表/进程写入点，预期只有 `ModLogger`、`LogPaths`、诊断 `TelemetryCsvWriter`（仅诊断构建）、打包/安装脚本；MCM 设置写盘由 MCM 框架负责，本模组不直接写设置文件。人工审查必须枚举所有会改状态的位置：原生内存补丁点（Task 1 清单）、`_battleSize` 反射赋值、Harmony 注册、日志文件；并确认没有任何战役对象赋值、集合变更、事件持久化、自定义 `SyncData` 或 `.sav` 访问。把自动扫描结果（命令、退出码、0 命中/白名单数）与人工审查结论、代码提交哈希写入 `static-audit.md`；无有效扫描退出码不得记为通过。
- [ ] **原生与元数据检查：** 对 Release `FreeBattleSize.Native.dll` 检查为 x64、导出表恰为契约函数（+ 若必须的编译辅助导出则写明理由）、无调试测试开关/读取 `FBS_DIAG` 的字符串；确认 `build-native.ps1` Release 不定义 `FBS_DIAGNOSTIC`/篡改签名宏。检查最终 `SubModule.xml` 可 XML 解析、依赖项只引用已存在/要求的模块，不声明 Limitless/FastMode/ExceptionSentry 为依赖。 
- [ ] `install.ps1`：仅接受经打包校验的候选（显式参数指定包路径/期望 SHA-256），解析目标必须是 `<GameDir>\Modules\FreeBattleSize`；首次安装前若目标已存在，先列明将替换的自建文件/备份位置，不能在未获用户当次批准时覆盖游戏目录。`Modules\FreeBattleSize` 之外一个字节都不写。脚本输出安装前后文件清单与哈希，供证据引用。安装后实际从该目录加载 Release 候选做一次 1000 基线启动冒烟，确认 Summary 日志显示 Release 版本/提交且不出现诊断采样字样。
- [ ] `uninstall.ps1`：先解析并显示绝对目标确认位于 `<GameDir>\Modules\FreeBattleSize`；只删除本模组已知清单内的文件/空目录，不用递归通配删除未知内容；遇到未知文件或重解析点停止并报告，不强行删。可选 `-RemoveSettings` 仅在用户明确批准时处理 MCM 配置目录下本模组的设置文件；默认保留设置。绝不触碰 `Saves`、启动器文件、其他模块。脚本不自动恢复 Limitless/启动器选项。
- [ ] **打包冒烟证据：** 记录最终 zip 的 SHA-256、文件清单（含大小/哈希）、`SubModule.xml` 快照、测试/构建退出码、静态扫描输出、Release 启动冒烟日志位置；写入 `release-artifact.md`。确认 `git status` 不被产物污染（产物/缓存 ignored）。 
- [ ] README 初稿写清：适用游戏/衣谷版本与依赖、仅单人战役野战范围、正式/实验默认与风险、安装到 `Modules\FreeBattleSize`、如何在启动器启用、MCM 设置位置与六项默认、何时需重启、日志位置与如何反馈问题、卸载步骤、已知不兼容与未验证项链接到证据台账。不得出现“无限人数/全场景生效/不会崩”等超出规格措辞；此时不对外宣称验收已通过。
- [ ] Commit：`git add FreeBattleSize/scripts/pack.ps1 FreeBattleSize/scripts/verify-static.ps1 FreeBattleSize/scripts/install.ps1 FreeBattleSize/scripts/uninstall.ps1 FreeBattleSize/scripts/deploy-dev.ps1 FreeBattleSize/README.md FreeBattleSize/module FreeBattleSize/docs/static-allowlist.txt docs/superpowers/evidence/free-battle-size/static-audit.md docs/superpowers/evidence/free-battle-size/release-artifact.md`；说明 `chore: add release packaging and static safety gates`。

**验收退出：** 存在可复现的 Release 候选包；所有自动门禁以真实退出码全绿；诊断/故障注入未进入候选；安装/卸载边界检查、静态存档证明与 README 初稿就绪。正式验收（Task 10–12）尚未执行，不在此宣称通过。

## Task 10: 正式档阶梯实机验收（1000→1500→2000→2500→3000）

**目的：** 在最终候选提交的 Release 与同 Commit 的诊断测试变体上，按规格 §10 实测正式档功能、稳定性和性能。本任务是**证据采集与判定**，不是“跑完就算通过”：任一门不达标都停止升级并如实记账。

**产物：**
- Create/Update `docs/superpowers/evidence/free-battle-size/README.md`：验收总台账（A1–A8、B1–B4、C1–C4、D1–D6、E1–E3 每项：状态 `未执行/阻塞/失败/通过`、结论、证据链接、产物哈希、验证者、时间、备注）。状态只有规格门槛全部被证据满足才可写“通过”。
- Create `docs/superpowers/evidence/free-battle-size/formal-*.md` 与原始遥测/日志/清单/截图目录；每个正式档位至少一份能复核的记录。
- Update `FreeBattleSize/README.md` 中实测支持范围/已知问题（只写现有证据，不提前宣称最终发布）。

**测试前置与公平性：**
- [ ] 补录测试机规格（内存大小/通道、显卡型号/驱动、显示分辨率/刷新率、游戏画质/人数相关设置、MOD 列表与版本）；保存 `collect-baseline.ps1` 与系统查询原始输出，无法取得的字段注明。正式性能只在“当前测试机 + 记录的画面设置”下比较，同一批性能对比不中途改画质/后台负载/驱动；每次跑前关闭无关高负载程序并记录。
- [ ] 冻结一个候选 Commit/Release 产物哈希与其同 Commit 的诊断构建哈希。任何代码/余量/发布门/依赖变化 → 新产物哈希；旧哈希上的结果保留但不得冒充新产物结论，受影响项必须重测。实际计数与帧时间用诊断变体记录（文件内写明 `buildKind=diagnostic`）；关键 Release 冒烟用 Release 包另测。验收记录同时列两者哈希与差异说明（仅诊断编译开关），不把诊断结果写成由 Release 测得。
- [ ] 准备测试存档副本：从 `.testdata\FreeBattleSize\Saves` 取已备份的衣谷三国旧档，复制到游戏实际可读的 Saves 下**独立测试名**再加载；原存档与旧备份只读保存，测试名不得覆盖原件；每次原始文件哈希前后核对。需要大量兵力/全骑/悬殊兵力的场景，在测试副本上用游戏内正常方式或仅测试使用的控制台/内置功能准备，记录手段；若某项无法在不改存档结构的前提下布置，标“阻塞/未验证”，不伪造。存档目录是工作区外，任何写入/复制需用户批准。
- [ ] 创建可复用的单场记录模板并写入台账：编号/验收项、候选哈希、开始结束时间、场景与游戏状态、是否新档/旧档、MCM 六设置原值、实际生效值、场景是否接管、操作步骤、预期、实际观测、证据路径（日志、battle CSV、截图/视频、崩溃/游戏日志位置）、判定与验证者。失败场次同样记录，不删改；不把“没崩溃一次”当作 B1 通过。

**步骤（严格按档位顺序，先通过再上一档）：**

- [ ] **原始基线（A1 对照）：** 在不启用本模组的衣谷三国基线环境，用测试副本以原版 1000 野战取至少一场基准：记录实际同时参战人数峰值、战斗流程表现、同窗口性能。然后启用本模组保持默认 `Enabled=true, BattleSize=1000, 实验关, 攻城关, DiagnosticLogging=false`，在新的同条件野战取至少三场：实际人数上限与原版基线一致（不因安装而超过或低于原版默认档）、战役行为无可观察回归。记录 A1；这是 B4 的第一档 1000。
- [ ] 对当前档位 `T`（依次 1000、1500、2000、2500、3000）：用 MCM 把 `BattleSize` 设为 `T`（1000 用默认），确认设置经 MCM 落盘且下一场新战斗读取到请求值；进入新的玩家参与战役野战（衣谷三国测试档、双方可用兵力充足）；从诊断 CSV 确认 `finalBattleSize == effective == requested == T`、`override=true`、实际同时存活人类士兵峰值与总请求关系符合 A2/A4（T=2000 时必须 **>1000** 且 ≤2000；T=3000 时必须 **>2000** 且 ≤3000；其余档位记录真实峰值，不达到请求/上一档时查清是兵力不足还是 Bug，不伪造峰值）。记录截图/日志。
- [ ] **B1 每档稳定性：** 每个正式档位（含 1000）至少完成 **3 场代表性野战**，其中至少 1 场持续约 20 分钟以上或包含多波增援的长时战斗（记录实际时长/波次，不足则补测）。逐场核对：0 次崩溃、0 次无限加载、0 次增援/刷兵死锁（等待是否有合理进展）、0 次无法结束战斗；每场能正常结束/结算、退回大地图并再次进场；模组 Summary 无新增未处理异常或归因本模组的错误。将每场结果逐条列入台账。出现任一失败 → 本档不通过，停止向更高档推进，保留日志/崩栈/复现步骤，转入根因修复。 
- [ ] **A4 真实突破与上限：** 以 2000 档、3000 档的充足兵力场次确认上述“同时存活人类士兵分别超过 1000、超过 2000，且总士兵不超过请求值”；同时对照 CSV 中 `finalBattleSize`、有效值与实际计数。仅达到等于前值不算突破。记录哪一场、采样峰值时间、截图/CSV。若峰值计数口径含玩家/英雄等非部署实体，按 Task 8 校准口径分别列出；验收判定只用未被系统性高估的同一口径。 
- [ ] **B2 性能与资源（每档测量、3000 是正式上限硬门槛）：** 在每个档位的有效战斗窗口统计 `meanFps`、`low1PercentFps`（Task 8 定义）、最大帧时间、>1000ms 帧数、是否持续操作冻结/反复卡顿，以及 WorkingSet/显存趋势、是否 OOM。对候选正式上限（目标 3000）要求 **平均 FPS ≥30、1% low ≥20 FPS、无持续操作冻结或超过 1 秒的反复卡顿**；内存/显存随战斗无无界增长或 OOM。门槛不放宽；若 3000 任一项不达标，记录失败并下调正式上限为**所有正式验收条件都通过的最高档**（至少完成该档的 B1/B2/功能验证），同步把该决定与证据写入台账/README/待改 UI 配置，获用户确认后改 `ReleaseProfile.StandardMax`、重打包并对新产物复跑受影响项。若 1000 以上某档失败，不得把更高档写成正式支持；若 3000 以外更低档也被评估，按相同阈值判。性能结果与测量工具/窗口/画质截图一并保存；不得把暂停、部署等待、跑图或更轻场景混入有效战斗窗口提升数字。
- [ ] **A2 边界值与非法输入：** 在同一候选上实测 `BattleSize` 200、500（以及阶梯中已覆盖的 1000、1500、2000、2500、3000）均经 MCM 接受且生效值/上限正确；200/500 档进入野战确认 `finalBattleSize=requested`、实际不超过请求、战斗可结束。对 `<200`、`>4000`、非数字、缺失字段：引用 Task 5 的 MCM 往返/外部非法编辑实测（`mcm-contract.md`）与 Task 4 的 `SettingsFileReaderTests`/清洗单测证据确认不崩溃、回退安全默认并记录原因；若当时证据不足，在本任务补实机。记录到 A2。 
- [ ] **A5 可用兵力不足：** 在测试副本布置一方仅少量可用兵力，另一方充足，请求 3000（或当前正式上限），玩家参战。确认该方同时生成/累计投入不超过其可用兵力（按口径记录双方峰值与兵源情况），不凭空刷兵，不卡加载/不出现增援死锁，能正常结束、结算并回大地图。失败即记录 Bug，不能当作通过。
- [ ] **A6 骑兵最坏情况：** 准备全骑或高比例骑兵编成（测试副本内完成，记录兵种构成与比例），在最高正式上限或 3000 档（若正式上限下调则在新上限重测）打代表性野战。从 CSV/日志确认骑手+坐骑+其他实体的总 Agent 峰值不超过 `ValidatedAgentCapacity`，无生成失败、无异常掉兵/卡死，结算正常。若接近/超出余量，按 Task 1/6 重新固化 `marginAgents` 并出新产物、重跑受影响档位，不能靠临时改大跳过验收记录。
- [ ] **A7 动态调整（数值部分）：** 在一场进行中的野战，通过本机验证可用的 MCM 入口把 `BattleSize` 改为另一合法值（若 MCM 在战斗中无法打开，记录为阻塞并保持该子项未通过，不能以“设计不会改”替代实测）；确认当前实例 `finalBattleSize` 与战斗人数仍为原值。结束回大地图后把值改为新合法值，进入下一场新战斗确认按新值生效（不需要重启）；再改回或改另一值重复至少一次。记录操作时间线、CSV 证据。实验开关部分在 Task 12 完成完整 A3/A7 重启语义测试；Task 10 只记录正式数值调整结果。
- [ ] 每个档位通过后更新台账与简要记录（可单场一提交或每档一提交，按实际）。本任务不更改产品行为去“迎合”测试；所有缺陷修复都走代码修改、单测、重新打包、新哈希记录，不能直接改证据或放宽阈值。 

**验收退出：** 1000→1500→2000→2500→3000 逐档的 B1/B4 与适用 A1/A2/A4/A5/A6/A7（数值）有原始证据；3000（或经用户确认下调后的最高正式档）满足 B2。A3 的实验部分、A8/C/D/E 留给 Task 11/12 并在总台账保持未通过/未执行，不得提前写总体完成。

## Task 11: 兼容矩阵、场景门禁、存档启停与失败回退验收

**前置：** Task 10 的正式档已通过；若 Task 10 触发修复/新产物，本任务所有实机项使用同一最终候选哈希重做，不混用旧产物证据。本任务全程只用测试档副本；所有对游戏目录/启动器/Saves 的写操作逐次取得用户批准并记录前后哈希或清单。

**产物：** 更新总台账 `docs/superpowers/evidence/free-battle-size/README.md` 与 `compat-*.md`、`save-*.md`、`fallback-*.md` 及对应原始日志/CSV/截图/清单，关闭或如实标记 A8、C1–C4、D1–D5、E1–E3（D6 引用 Task 9 静态证据并在本任务重跑确认）；A7 的实验开关重启语义若需重测在 Task 12 一并完成。

**步骤：**

- [ ] **C1 四组矩阵：** 在同一候选/锁定依赖上分别跑：① 仅原版 + 基础依赖库（不启用衣谷、不装本模组）；② 原版 + 本模组；③ 衣谷三国基线（不启用本模组）；④ 衣谷三国 + 本模组。每组核心 smoke：正常启动进正确存档/新建档、进入大地图、进行至少一场有代表性的野战并正常结算/回大地图、正常保存并重载测试档、退出无异常；记录实际设置（3000 或当前正式上限）与结果。无衣谷配置需要非衣谷测试档，只用测试副本/新建测试档，不拿衣谷档硬套。每组检查游戏日志/模组日志无归因本模组的新错误。记录 C1。
- [ ] **C2 衣谷三国代表性内容（衣谷 + 本模组配置）：** 在衣谷三国测试档中完成：衣谷专属兵种可征募、编成；带其参与超过原版上限（至少 >1000，达当前正式上限）的大规模野战；战后检查经验、伤亡、战利品、影响力/士气等结算与无模组/正常预期一致（记录可观察指标与前后截图/游戏日志），大地图时间正常推进，保存重载成功；抽查家族、派系、城镇、物品栏等代表性数据与正常游玩演化相符，无异常突变。对比测试前后衣谷三国模块文件哈希未变。只用观察和记录，不读取/修改受保护进程内存来改数据。记录 C2；主观观测项写清验证者/证据，不把不可验证的“无任何影响”写成已证明。
- [ ] **C3 冲突防护：** 先记录 Limitless 当前为禁用。获批后仅在启动器/其配置中同时启用 Limitless 与 FreeBattleSize，启动并进测试档：确认 Limitless 实际加载、本模组 Summary 记录 `KnownConflict` 与 `Limitless`、可见提示二选一；确认没有 `native installed` 成功记录、没有 Harmony 适配改写（diag CSV 若有也不显示本模组接管）、游戏仍正常启动与普通战斗；不存在双重原生补丁。测试后把 Limitless 恢复禁用并验证 FreeBattleSize 单独启动重新可用。不得修改 Limitless 文件。记录 C3。
- [ ] **A8 / C4 未接管场景（Release 或诊断构建，需能读实例/决策证据）：** 保持 `Enabled=true`、`BattleSize` 设为 3000（或当前正式上限，明显高于原版 1000），逐类进入并记录：竞技场、训练场、藏身处/盗匪巢穴、自定义战斗、村民劫掠或实际存在的其他特殊场景、攻城（攻方与守方）、出城迎击；对攻城/出城迎击分别测 `EnableSiegeAndSally=false` 和 `=true` + `SiegeBattleSize=3000` 两种，因 `ReleaseProfile.SiegeAndSallyReleased=false` 均必须原版。证据：场景截图/名称、日志中该场是否构造目标类/是否 `override=true`、实际人数或原版对比（没有接管记录且行为与基线一致）。任意未知/歧义场景必须拒绝。AI 对 AI 自动结算不进入任务，记录其观察。多人模式：验证模组不在多人进程/多人战斗生效（按其加载归属与实机可用性；若本环境无法进入多人场景，则如实标“未验证/阻塞”，不得写 C4 全通过或擅自宣称支持多人）。记录 A8/C4。
- [ ] **D1 已有存档中途启用：** 取备份的衣谷三国旧档复制成测试副本；先在未启用本模组时正常保存一个基准点（另存测试名）。安装/启用本模组后不改旧档结构直接读取旧测试档进大地图；打一场超过原版上限的野战（如 2000 档/当前正式档）正常结算；保存到新的测试档名，退出再读回成功、继续游玩正常。记录 D1 与文件清单/哈希。
- [ ] **D2 启用期间反复存读：** 启用期间对测试档连续保存并重载至少 3 轮，覆盖不同人数档位（如 1000、2000、当前正式上限）与不同野战场景；每轮检查无缺模组/坏档/数据丢失、势力/部队/物品等前后一致（正常时间演化除外）。验证存档中没有本模组自定义数据类型：结合静态证明、模组移除后可读性；若本机有可信的只读存档检查工具可额外检查，没有就明确写证据边界，不伪造解密结果。记录 D2 与所有测试档路径/哈希。
- [ ] **D3 中途禁用：** 模组启用时保存退出；仅通过启动器取消勾选 FreeBattleSize（不删除模组目录），重启后直接读取该测试档成功并可继续游玩；进行野战确认人数回到原版（不超原版基线）、无本模组接管日志；衣谷三国内容/部队/物品/家族/城镇等与存档时相符（除正常时间推进），无残留依赖或归因错误/缺模组警告。记录 D3。测试后按需恢复启用状态。
- [ ] **D4 彻底卸载与重装：** 用 `uninstall.ps1`（用户批准）删除 `Modules\FreeBattleSize` 内本模组文件及空目录，并分别在“保留设置”与“删除可选设置文件（`-RemoveSettings`）”两种情况下读取 D3 存档：成功且表现与从未安装一致；可观察存档相关行为不因设置是否存在而变。再重新安装 Release 候选，确认无特殊迁移、默认/设置读取正常且能进测试档。不得触碰其他模块或原档。记录 D4。
- [ ] **D5 强制崩溃恢复：** 在模组开启高人数战斗（如当前正式上限）且使用独立测试档/专用游戏进程时，记录进程 ID 与时间，强制终止该进程模拟崩溃（不得误杀其他实例）；重启游戏，读取此前正常保存的存档及游戏自动存档，确认可加载继续游玩、无本模组导致的坏档或缺失数据。保留崩溃时间、模组日志尾部、游戏崩溃/自动存档日志位置与恢复结果。记录 D5；若自动存档回到更早节点属游戏正常行为，如实记录，不混淆为模组损坏。
- [ ] **E1 原生/构建不匹配失败关闭：** ① 用诊断变体 `FBS_DIAG_FAULT=identity-mismatch`（只影响该测试进程）启动，或使用仅诊断的锁定指纹失配变体；确认 `UnsupportedBuild` 日志、无原生安装尝试成功、无 Harmony 安装/无任何人数改写；仍能进大地图并完成普通野战（请求 2000 也保持原版）。② 构建仅诊断的原生期望签名篡改变体并同步托管指纹到该变体文件哈希，使调用真正进入 `fbs_native_install`；确认返回签名失败码、前后容量读回一致/未写入、托管标 `NativeReady=false`、不装 Harmony、游戏正常启动进档野战。测试后移除变体 DLL，恢复正式候选文件并校验哈希。记录 E1 两路证据，不能只写“代码会检查”。
- [ ] **E2 护栏压值可见：** 用诊断构建设置 `FBS_DIAG_FAULT=capacity-clamp:2200`，MCM 请求 3000 进入目标野战。预期：策略 `safeTroops=2200`、生效应值 2200、实例 `finalBattleSize` 读回 2200、实际人类峰值不超过 2200（不是 3000）、屏幕/消息有明确“被安全容量压到 2200”提示，游戏正常结算退出；CSV 标记 injected。同时引用 Task 3 单测的通用压值分支。记录 E2（明确该次为故障注入验证，不冒充真实容量不足自然发生）。
- [ ] **E3 适配层异常回退：** 用诊断构建设置 `FBS_DIAG_FAULT=adapter-throw`，请求 1500（或当前合法更高值）进入目标野战。预期：异常在适配器内部被捕获，日志含 Error 与诊断堆栈（仅诊断开详细时），实例 `_battleSize` 保持原版值（CSV original==final==原版，不显示已应用），无游戏崩溃，战斗按原版人数正常结束/结算并回大地图，随后正常保存/重载测试档成功，非战斗界面无异常。记录 E3。同时可运行 `harmony-install-error`/`native-readback-low` 诊断故障各一次核对相应失败关闭，列为补充证据。
- [ ] 所有故障/冲突/卸载测试后恢复到干净测试环境：移除诊断变体，重装 Release 候选并核对文件哈希，确认 LIMITLESS 恢复禁用，清理临时环境变量，只保留证据文件。重跑 `verify-static.ps1`/单测或引用 Task 9 但确认候选未变；若期间修改了任何产品代码，则候选哈希更新，必须重跑受影响验收项而非沿用旧通过。更新总台账与 README 已知问题/验证结果；未实测项标未验证。
- [ ] Commit：`git add docs/superpowers/evidence/free-battle-size FreeBattleSize/README.md`（以及实际新增的测试脚本/修复代码若有）；说明 `docs: record compatibility, save lifecycle and fallback acceptance`。

**验收退出：** C1–C4、D1–D5、E1–E3、A8 均有可复核实机或静态证据；不可达/缺失项如实标阻塞/未验证，不能把未执行当通过。只有全部适用项通过，才允许进入 Task 12 的实验档开放或最终正式发布。

## Task 12: 实验档开放与 4000 硬门槛（仅在正式档全通过且用户明确同意后）

**目的：** 正式档 200–3000 通过全部门槛之后，才评估是否开放 3001–4000 实验档。实验档不是“更高档的默认福利”：它必须在最坏情况 4000 下通过不崩、不卡死、可退场、可重载的硬门，仍允许帧率低于正式门槛但必须记录并醒目标注风险。用户不同意或 B3 不通过，最终交付保持 `ExperimentalReleased=false`，只发布正式档。

**前置：** Task 10 与 Task 11 全部通过，最终候选 `ReleaseProfile.StandardMax` 已按实测确认（目标 3000，不达标则只能是实际全部通过的最高档），所有证据绑定当前产物哈希。产品默认仍为 1000、实验开关 `false`、攻城开关 `false`、`ExperimentalReleased=false`。向用户汇总正式档实测人数/性能、残存问题和实验档风险，明确询问“是否同意开始实验档验收并开放”；取得肯定答复前不修改发布门，不打开任何 >3000 的实机测试。

**产物：** `docs/superpowers/evidence/free-battle-size/experimental-*.md` 及原始日志/CSV/截图、更新台账与 `FreeBattleSize/README.md`；更新 `ReleaseProfile` 的提交、对应单测与最终候选哈希清单。

**步骤：**

- [ ] **入口材料与批准记录：** 写下正式档结论、目标机器规格/画质、准备实测的 4000 场景、已知风险与“实验档可能崩溃/卡顿、不属稳定承诺”。记录用户批准时间与原话要点。若用户不批准或选择仅正式版，停止本任务，不设置任何实验开关、不把 flag 改为 true，直接进入最终交付核对。
- [ ] **准备实验预览候选：** 仅把 `FreeBattleSize/src/FreeBattleSize.Core/ReleaseProfile.cs` 中 `ExperimentalReleased` 改为 `true`（`SiegeAndSallyReleased` 仍为 `false`，`StandardMax` 与所有余量/门槛不变）；更新纯策略/配置界面测试期望：未开用户开关仍不可用 >正式上限，正式档行为不因该常量改变。提交 `feat: enable experimental release gate for acceptance`。由该提交同时构建 Release 与诊断变体并冻结两者哈希；后续把实际通过的这个候选（若期间修复则更新哈希重测）作为最终含实验档的候选，不另做未经验证的“发布构建”。
- [ ] **A3 用户开关关闭：** 先在实验开关 false 的情况下验证请求 3001–4000 的门禁。通过 MCM 尝试把 `BattleSize` 设 3500：若界面拒绝保存，记录其明确提示与单测/存盘行为；为验证运行时压值，可在游戏关闭时仅修改本模组自己的全局设置文件（外部编辑也是规格允许的来源，记录原值、改法、备份），写入合法字段 3500。启动并进入足够兵力的玩家野战：确认启动档仍为普通档、日志显示 requested=3500、tierLimit=正式上限（不将 >3000 字段标为可用）、effective/final=正式上限（目标 3000）、实际士兵峰值≤正式上限且有合理接近/不因实验请求超配；MCM/游戏内可见提示“实验档未启用，已压到正式上限”，CSV/日志含原因。若界面接受保存，则直接以它保存的值完成同一验证。记录 A3 第一分支。
- [ ] **A3 开启、确认与生效：** 用 MCM 把 `EnableExperimentalHighTier` 设为 true：记录 MCM 中可见的实验警告与 `RequireRestart` 提示，保存后界面必须写“需重启后才生效”，不要把保存成功显示为已生效。在重启前的当前会话（若此前未开启）确认即使开关已存 true，野战仍按当前启动档对应的正式上限压值并提示需重启，不预留也不生效 4000 档。保存退出并按用户批准重启游戏；启动日志应显示启动档 4000、原生容量按 `2×4000+余量` 预留并读回通过。进入游戏后按 Task 4 固化的会话二次确认（`ExperimentalConsent`，此时 MCM 开关保持 true）：先测试拒绝/取消路径——本会话保持正式上限、提示实验档未确认，日志记录未确认，不把设置文件改回 false；随后对新会话/重新触发的确认走确认路径，才允许 3001–4000。用 MCM 依次设置并实战至少 `3001`（实验下边界）与 `4000`（上边界）：都有足够可用兵力；确认 requested=effective=final 分别为 3001/4000、override=true、experimental=true、原生已按 4000 档预留，3001 场实际人数不超过 3001，4000 场实际同时存活人类士兵峰值 **>3000 且≤4000**（若兵力/时间限制无法达到 >3000，查清原因并在达成前不算实验档生效证据）；界面/日志始终标“实验档”，不静默。保存重载一次确认设置与会话行为正常。记录 A3 第二分支、确认/拒绝与边界值。
- [ ] **A3 关闭与重启语义：** 在 MCM 把 `EnableExperimentalHighTier` 关回 false 并确认：界面立刻提示需要重启，当前进程仍按启动快照工作但不得显示为“已恢复普通档”；按用户批准保存退出重载/重启（若要求重启才回退，则记录提示与当前场仍按旧快照的实际观测；重启后必须回普通档）。重启后保留一个 3001–4000 的 `BattleSize` 值（例如 3500/4000，仅测试配置）进入野战：必须回压到正式上限并显示提示、不再按实验生效，启动日志档位回 3000 且不再按 4000 请求/预留。测后恢复测试设置为安全默认或约定值。记录 A3 关闭分支。附：对仍为 `ExperimentalReleased=false` 的 Task 10 候选已有单测/静态证明即使配置开关 true 也不得放开，引用其证据，必要时在最终候选反证不存在绕过发布门的路径。
- [ ] **B3 最坏情况 4000 硬门槛（同 Commit 诊断构建收集数据 + Release 冒烟/存读）：** 在衣谷三国测试副本、`Enabled=true`、`BattleSize=4000`、实验开关已开并完成所需二次确认、充足兵力的条件，完成**至少 3 场玩家参与的野战**，其中至少 1 场持续约 20 分钟以上或含多波增援的长时战斗，记录每场实际时长/波次/双方兵力与 CSV。逐场硬判据同 B1：0 崩溃、0 无限加载、0 死锁或无法结束，每场能正常结束/结算/回大地图并重新进场，Summary 无新增未处理/归因本模组的错误；核对实际总 Agent 峰值≤`ValidatedAgentCapacity`，人类士兵峰值 >3000 且≤4000，effective/final=4000，CSV 标注实验。性能虽可低于正式档门槛（30/20 不是实验档放行硬门），仍须按 Task 8 同口径记录每场 meanFps、1% low、最大帧时间、>1000ms 帧数、持续冻结/反复卡顿观感、WorkingSet/显存趋势与 OOM；明显不可玩的持续冻结/崩溃仍是硬失败并如实记录。至少一次在实验 4000 设置下正常保存、退出、重载该测试档并继续游玩/再进一场野战，无数据丢失或坏档，记录文件哈希。
- [ ] **B3 判定处理：** 若任意硬项失败：实验档不开放。停止升压，保留原始证据/复现步骤，必要时登记缺陷；只有修复后新候选才可重测。若无法在预算内修复或用户不愿继续，将 `ExperimentalReleased` 改回 false（或丢弃该提交）重建最终正式-only 候选，核对等值于正式通过行为，并在 README/台账清楚写“实验档未开放/未验证原因”。不得以“只是实验档”放宽硬门，不得把失败场次删掉写成通过。
- [ ] **实验档通过后的风险披露：** 仅当上述全部硬项通过，更新 `FreeBattleSize/README.md`：正式支持仍是当前 `StandardMax`（目标 3000），3001–4000 必须显式开开关+重启确认，标“实验、不保证稳定”；写入本机实测 4000 的帧率/内存/卡顿/已知限制、建议配置与最坏情况数据，不把一次通过外推到所有硬件/所有场景。确认 MCM/游戏内提示与日志在每次实验生效时都保留“实验”标识，实验失效/压值时提示正确。再次向用户报告实测结果并取得“同意在正式发布中包含实验档”的明确决定；同意则保留 flag true 并提交；拒绝则回退 flag false 重建正式-only 最终包。用户决定与证据入档。
- [ ] **最终候选一致性与回归：** 最终交付必须就是通过验收的那个候选哈希；若通过后又修改任何产品代码/版本/依赖/打包内容，生成新哈希并重测受影响项，不可沿用旧结果。至少对最终候选亲自重跑：全部自动测试/`verify-static.ps1` 真实退出码；Release 包哈希核对与诊断隔离检查；默认 1000 的启动进档/结算/存读 smoke；正式最高档（当前 StandardMax）一场代表性野战的 requested/effective/final、实际人类峰值≤上限且不低于 Task 10 已通过时该档的突破门槛（标准 3000 档须>2000；若按实测下调，沿用通过时的最高档突破门槛）、及同口径性能不低于正式门槛的回归证据（若性能跌出门槛，按 Task 10 规则处理，不能发布）；一次启用期保存与无模组重载；确认 Limitless 仍禁用、诊断/故障注入不在 Release、无新增未批准文件。记录最终候选与 Task 10/11 候选的 diff 仅发布门等已审变更，以及哪些旧证据仍适用、哪些已在新候选复测。若实验档未开放，则正式-only 候选的上述核对同样完成。
- [ ] 更新台账最终状态与 README（正式档/实验档各自状态、下载/安装/启用/调人数/关闭卸载说明、已知问题、未验证项），只写有证据的结论。Commit：`docs: record experimental tier acceptance and release decision`；若修改 flag 的代码提交尚未包含测试更新一并审阅，不混入无关改动。

**验收退出：** 用户决定、A3 各分支、B3 三场以上硬证据、风险披露、最终候选哈希与回归核对齐全。实验档开放=PASS 全满足且用户同意；否则明确“实验档未开放”，不影响已通过的正式档交付，但不得暗示支持 3001–4000。

## Task 13（可选后续轨道，不阻塞首个野战正式版）: 攻城、守城、出城迎击的分组验收与开放

**定位：** 规格要求分阶段开放。首版交付只承诺玩家参与的野战；攻城/守城/出城迎击代码可识别且共用同一改写路径，但 `ReleaseProfile.SiegeAndSallyReleased` 保持 `false`，开关打开也走原版。**本节只有用户在本计划获批后另行明确批准“进入第二阶段”才执行**，优先级低于交付并验证野战正式版；不将下列未执行项写成首版缺陷或无证据承诺。

**若用户批准第二阶段，进入门槛与步骤：**

- [ ] 先冻结首版正式通过的候选与证据；不把攻城试验混入正式档记录。单独分支/提交处理 `SiegeAndSallyReleased`，并先审查分类器对攻方、守方、出城迎击的实机真值表；若任一无法与野战/其他场景可靠区分，该类保持 Unsupported，宁可不开放。一次只放行一种场景（或先明确分组策略并写下理由与验收范围），不可用一个场景的证据代替另一个。
- [ ] 为每类计划开放场景补纯策略测试与实机开发冒烟：`EnableSiegeAndSally` 默认 false 时保持原版；profile 未放开且开关 true 仍原版；审核通过后才允许使用 `SiegeBattleSize`，同一档位限制（正式/实验规则一致）。测试足够兵力下请求 2000/当前正式上限时该场景能突破原版 1000 并正确结算，同时记录所有未开放场景仍原版。
- [ ] 每类场景按规格逐项补验收：基线对照（无模组/默认 1000 与原版一致）；边界/高人数实际生成与上限；城墙攻防、守方、出城迎击各自的增援、AI 攻城器械、破门/登城/撤退/结算等正常流程；不得改变兵种/装备/士气/增援比例/伤害/经验/战利品/战役规则。每类在最坏目标档至少 3 场（含 1 场长时/多波）0 崩溃/无限加载/死锁/无法结束、正常退场回图；同口径性能用诊断构建记录，正式档需满足 30/20/无持续卡顿；实验档仍走 B3 稳定性并醒目标注；实际峰值与 Agent 总量护栏按同类口径验证；全骑/可用兵力不足/混合侧情形按风险补测。每类做一次启用期间存读、中途禁用/卸载重载（复用并扩展 Task 11 D 项证据）。所有验证只读观察，测试档副本，逐次批准写操作。
- [ ] 仅当要开放的每个场景验收全部通过并获用户明确同意后，才把对应发布门写入 `ReleaseProfile`、更新 MCM 提示/README 与台账，产出新候选哈希并对其复跑受影响项。若任何一类失败，只回退/保持该类不开放，不在 README 写支持。实验档若尚未开放，攻城设置仍不得绕过正式上限或借攻城绕过实验门。

**本计划首轮执行范围：** Task 1–12，其中 Task 1 的 NO-GO 会阻止后续开发；Task 12 仅在 Task 10/11 通过且用户同意时进行；Task 13 待用户另行批准。
