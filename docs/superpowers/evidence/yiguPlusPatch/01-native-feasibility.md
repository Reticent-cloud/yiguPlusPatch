# FreeBattleSize — Task 1 原生容量层可行性门禁

**判定：`NO-GO`（截至 2026-12-21 本报告定稿）**

这不是 FreeBattleSize 产品实现，也不是可发布补丁。本文只记录在锁定构建 **Bannerlord 1.4.8.119303** 上，以只读静态证据和**仅进程内存**候选补丁取得的 Task 1 尖刺结论。四项硬判据中 ②、③ 未闭合，④ 仅部分验证，因此技术门禁结论为 `NO-GO`。controller 记录：用户随后明确要求继续产品实现；这属于用户对 Task 1 门禁的显式覆盖决定，不改变本报告的实测判定。Task 1 期间 `FreeBattleSize/` 产品目录零改动。探针与证据保留供复核；诊断模块不得作为正常游玩模组启用。

> 结论先行：`MBAPI.IMBAgent.GetMaximumNumberOfAgents()` 的返回值**不是独立容量开关**。把它的 getter 改成 8160 后，托管层会读到并缓存 8160，但原生侧已确认的容量初始化、槽位表与分配扫描仍以 **2040** 为静态边界。仅改 getter 预计只是“报告了更大的数字”，不能证明引擎实际能安全分配 8160 个 Agent。实机 smoke 确实载入独立测试存档副本并完成一场野战：1000 名士兵 + 351 匹坐骑 = 1351 个 Agent，API/logic 峰值读回 8160，结算后内存回滚成功——但这仍是原版 1000 士兵档位，不是 1500 士兵突破，也不是 3000 档容量证明。后续必须定位并验证真正控制容量与槽位分配的原生数据流，或改用其他架构；Task 1 不把猜测或用户覆盖决定写成 GO。

---

## 1. 范围、权限与交付边界

- 工作树：`D:\dsh-work\.agents\worktrees\free-battle-size`，分支 `free-battle-size`，基线 `b7ea4292be04fc09b5c91ac7f9a1a6ba6e1a3926`。本任务未切分支、未向主工作区提交、未改 `FreeBattleSize/`。
- 只读证据：锁定游戏目录、模块清单与哈希来自 `tools/native-spike/evidence/baseline-manifest.json` 等文件；未修改官方、衣谷三国或既有模组文件。
- 存档：原有 52 个文件已完整复制到专用测试目录，逐文件 SHA-256 与原档一致；原始存档哈希以 `tools/native-spike/evidence/saves-before.json` 为准；副本一致性见 `saves-copy-after.json`。此后经用户额外批准，从测试目录备份新增一份独立 `C:\Users\Admin\Documents\Mount and Blade II Bannerlord\Game Saves\FBS_Task1_Copy.sav`（12,494,912 bytes，SHA-256 `9DAA3B043599AD2D396FB5E573E4754A3D40A2A1965C4331EA12EC62A78CB2CF`），未覆盖任何原档；`tools/native-spike/evidence/test-save-copy-added.json` 记录 Before 52 个原文件、After 53 个文件且原有文件全部不变。controller 报告主菜单列表截图已确认这一新增副本并被载入实际 smoke 战斗；截图本体在 controller 处，未随本任务源码提交。
- 实机写入均在工作区外，需明确批准：诊断模块部署到自建 `Modules\FreeBattleSize.NativeSpike\`，启动只通过命令行模块列表与环境变量触发诊断，**不写入** `BannerlordConfig.txt`、不保存诊断请求、不持久化补丁。部署与运行的清单/日志以 `tools/native-spike/evidence/` 和 `docs/superpowers/evidence/free-battle-size/raw/` 为准。
- 运行时补丁只写进程内 `TaleWorlds.Native.dll` 的 getter 八字节并对自身状态做回滚校验；探针不写游戏磁盘文件。

## 2. 锁定环境基线（只读清单）

完整逐文件 SHA-256、长度、版本见 `tools/native-spike/evidence/baseline-manifest.json`（采集脚本：`tools/native-spike/analysis/collect_baseline.ps1`）。摘要：

| 对象 | 版本 / 说明 | SHA-256 |
|---|---|---|
| 游戏目录 | `D:\software\steam\steamapps\common\Mount & Blade II Bannerlord` | 目录路径，不适用 |
| 游戏启动器版本 | `v1.4.8.119303`（`LauncherData.xml` 只读读取） | — |
| `bin\Win64_Shipping_Client\Bannerlord.exe` | 文件版本 1.0.0.0，139,224 bytes | `5B50B56A2E13E5D7A00FD6C6F940285BE50EEAC0391E76B90D766DD497AB56BE` |
| `bin\Win64_Shipping_Client\TaleWorlds.Native.dll` | 14,185,944 bytes | `2A5E0E0B15513EBB7052D747A621B82C50EE834553EBA283B33BBBC33766E12A` |
| `bin\Win64_Shipping_Client\TaleWorlds.MountAndBlade.dll` | 2,600,408 bytes | `19387F31557FF840D14F378F6BBDF1D58FCFF406AB9FF2294DFBB3E49A50B87E` |
| 衣谷三国模块 | id `YiGuThreeKingdoms`，name `Yigu ThreeKingdoms`，清单版本 `v 0.3.0.0`，启动器选中版本 `v0.3.0.0` | `Yigu.ThreeKingdoms.dll`：`BF82265143A2807A7F9B7E972375989E5197EB1C706D6D46057AB5D93BD24829` |
| 衣谷三国 `SubModule.xml` | — | `550E0A3DCCB63377C7366CB9607FB0090D52DB558284CC5F78E9C71DB7236161` |

依赖/加载顺序（只读清单）：`Bannerlord.Harmony` 2.4.2.248、`Bannerlord.ButterLib` 2.12.0、`Bannerlord.UIExtenderEx` 3.0.3、`Bannerlord.MBOptionScreen`（MCM v5）5.13.1、`Native`、`SandBoxCore`、`BirthAndDeath`、`CustomBattle`、`Sandbox`、`StoryMode`、`YiGuThreeKingdoms`；官方模块清单版本 `v1.4.8`/启动器版本 `v1.4.8.119303`。只读清单时 `LauncherData.xml` 的 SHA-256 为 `8638249014FCC2E1376F29AE0203412AD3A12DF4703F0000AF6BFD37D26579C4`。每个模块的实际目录、各 DLL/XML 哈希见清单，不在报告中膨胀复制。

工具版本（`tools/native-spike/evidence/tool-versions.txt`）：ILSpyCmd `9.1.0.7988`、objdump（MiTeC/GNU 输出见文件）、MinGW gcc（`build/tool-versions` 记录见 `tool-versions.txt`）、.NET Framework `csc.exe` 4.8。`tools/native-spike/build/` 是本机构建产物，已被 `.gitignore` 排除，不提交。

## 3. 原生 getter 定位与候选补丁（已由实机只读读回交叉验证）

### 3.1 托管到原生路径

既有反编译 `DefaultBattleMissionAgentSpawnLogic`（`D:\dsh-work\.tools\decompiled\TaleWorlds.MountAndBlade.DefaultBattleMissionAgentSpawnLogic.decompiled.cs`，另见 `tools/native-spike/evidence/managed-*.txt`）表明：

- `MaxNumberOfAgentsForMission` 在静态缓存 `_maxNumberOfAgentsForMissionCache == 0` 时调用 `MBAPI.IMBAgent.GetMaximumNumberOfAgents()`，随后缓存。
- `MaxNumberOfTroopsForMission => MaxNumberOfAgentsForMission / 2`。
- 目标构造函数读取 `BannerlordConfig.GetRealBattleSize*()`，再 `MathF.Min(_battleSize, MaxNumberOfTroopsForMission)`；`_battleSize` 是只读字段；`BattleSize => _battleSize`。

托管 P/Invoke `TaleWorlds.MountAndBlade.MBAPI.IMBAgent.GetMaximumNumberOfAgents` 经 `TaleWorlds.DotNet.NativeObject` / 引擎导出转发到原生 getter。实际实机验证的原生符号/模块位于 `TaleWorlds.Native.dll`（PE 默认基址 `0x180000000`）。

### 3.2 原始字节与补丁候选

| 项目 | 值 |
|---|---|
| 模块 | `TaleWorlds.Native.dll`（锁定 SHA-256 见 §2） |
| 原生 RVA | `0x6F93B0`（镜像地址：基址 `0x180000000` + RVA） |
| 原函数 | `mov eax, 0x7F8; ret;` 后面的编译器对齐填充 `int3` |
| 原始 8 字节（小端） | `B8 F8 07 00 00 C3 CC CC` |
| 原始 dword 值 | `0x000007F8 = 2040` |
| 候选新函数 | `mov eax, imm32; ret` → 对 8160：`B8 E0 1F 00 00 C3 CC CC` |
| 候选 imm32 | `0x00001FE0 = 8160` |
| 签名/前置校验 | 托管侧先校验锁定 `TaleWorlds.Native.dll` 的 SHA-256；native 侧在安装前读取 8 字节 qword 与 imm32 匹配预期 `0xCCCCC3000007F8B8`，并检查读回 imm、重写并校验回执；任何不确定失败关闭。 |
| 安装方式 | VirtualQuery/VirtualProtect 仅改进程内已加载镜像的 8 字节（含尾部填充保持原样），恢复原始保护；不写磁盘文件；不调用持久化/DLL 注入。 |
| 回滚方式 | 仅在原始 qword 仍是上次安装的预期新 qword、状态未变时恢复保存的原始 qword；否则不覆盖并报告 ROLLBACK_FAILED。 |

**修复记录（必须保留）**：首次部署的 `fbs-native-spike/1` native 探针用 `make_qword` 拼装 8 字节时把高两位做成 `00 00`（得到 `B8 F8 07 00 00 C3 CC 00`），而其自检拿实际镜像 `B8 F8 07 00 00 C3 CC CC` 比较，正确地在任何补丁安装前 `GATE_ABORT`。原始失败日志：`docs/superpowers/evidence/free-battle-size/raw/attempt-1-smoke-self-test-failure.log`。修复为显式保存/恢复**完整 8 字节**并用纯函数 oracle 对 2040/8160 两个 qword 的尾填充做回归；修复后实机见 §5。该失败不记作运行时补丁成功，也不隐藏。

### 3.3 探针内“容量”日志语义

`tools/native-spike/src/NativeSpikeSubModule.cs` 在成功安装前、后记录 `MBAPI.IMBAgent.GetMaximumNumberOfAgents()`、`DefaultBattleMissionAgentSpawnLogic.MaxNumberOfAgentsForMission` 及 `requiredAgentCapacity`。托管逻辑缓存会在初始/重新查询时按探针调用方式读取；日志中的“读回”均为实际返回值，不把读回值直接等同于可用容量（这恰是判据 ②）。

## 4. 硬判据逐项判定

| # | 硬判据 | 判定 | 证据与缺口 |
|---|---|---|---|
| ① | 进程内能把引擎容量读回抬到 `2 * 3000 + marginAgents` 以上 | **通过（仅指读回值）** | `fbs-native-spike/3` 实机 smoke（PID 38488，锁定原生文件哈希匹配）：`INSTALL_FINAL rc=0`，`api_before=2040 logic_before=2040 → api_after=8160 logic_after=8160`，读回 8 字节 `B8 E0 1F 00 00 C3 CC CC`。8160 ≥ 6064（`2*3000+64`）。这只证明返回值可抬高，实际可用容量是判据 ②，未通过。最终实机日志见 `raw/attempt-4-smoke-1000-live.log`（`raw/attempt-3-smoke-8160.log` 是同一进程启动前缀的 12 行快照）。 |
| ② | 读回值与引擎实际可分配/可使用的容量一致，有分配路径证据 | **未通过（核心阻塞）** | getter 返回常数被覆盖后读回变大，但已确认的原生构造/初始化/槽位分配扫描仍硬编码 2040（详见 §4.1）；未找到任何随 getter 增长而扩容原生表的机制。仅有 getter 读回不是实际容量证据；需要额外原生容量字段/分配路径并在实机边界证明，当前未做到。 |
| ③ | 实测超过原版 1000 士兵、总 Agent 不越界、可正常结算退出 | **未通过（仅实测原版 1000 基线，未突破 1000）** | 最终 v3 smoke 载入新增独立存档副本 `FBS_Task1_Copy.sav` 并进入野战（controller 报告开局显示 5198 vs 3146；日志 `is_field_battle=True`、`is_naval_battle=False`）。日志峰值 `humans=1000`、`mounts=351`、`agents=1351`、`others=0`、`active_humans=1000`，`api_max=logic_max=8160`，1822 ticks 后 `MISSION_FINISH reason=end-internal mission_ended=True`。没有 `request1500` 的 `_battleSizes[6]` 读回或 >1000 士兵日志，越界行为未测；因此不能声称“超过原版 1000”或“总 Agent 在原版范围外不越界”。用户后改为自行测试并指示不再运行 `request1500`，该缺口保留。 |
| ④ | 失败关闭与内存回滚路径可验证 | **部分验证（正常安装、自检、正常任务结束回滚、首次安装前失败均实测；异常分支未穷举）** | 首次探针（v1）因 qword 尾字节预期错误在安装前 `GATE_ABORT`，未修改原字节（`raw/attempt-1-smoke-self-test-failure.log`）。最终 v3 实机：`INSTALL_SELFTEST rc=0` 将 API/logic 2040→8160，`ROLLBACK_SELFTEST rc=0` 恢复原始 qword 且读回 2040，再 `INSTALL_FINAL rc=0`；正常战斗结束后 `MISSION_FINISH` → `ROLLBACK_AFTER_MISSION rc=0`，API/logic 回 2040、raw 回原 8 字节、`patched=False` → `GAME_END patched=False` → `SUBMODULE_UNLOADED`。窗口/进程在 `MISSION_FINISH` 后退出，原因未证实，不把该现象当作崩溃或正常退出原因证据。异常路径（VirtualProtect 恢复失败、写入后回读失败、回滚 rc≠0）没有被故障注入实测；且当前 managed 自检在回滚 selftest 后未显式检查 `_patched` 已清除，若回滚返回失败而进程未退出，最终安装前的 `_patched` 判定可能不可靠。正常日志路径不受此影响；缺陷保留记录，不把分支分析写成动态通过。 |

**最终判定：`NO-GO`。** 任一硬判据未闭合即 NO-GO。② 已经是结构性缺口；其余判据即使局部成立也不能把整体升级为 GO。

### 4.1 判据 ②：原生容量数据流证据

源证据（原始 objdump 输出）位于 `tools/native-spike/evidence/disasm-agent-init-1.txt`、`disasm-agent-init-2.txt`，由 `objdump -d` 对锁定 `TaleWorlds.Native.dll` 的 `.text` 反汇编；地址是默认基址 `0x180000000` 下的镜像地址，RVA = 地址 - `0x180000000`。**函数语义按控制流/常量/步长识别为“原生 Agent 池”相关函数；没有 PDB 符号命名验证，以下对函数身份用“候选/一致于”措辞。**

1. **构造/初始化（RVA `0x5CE400`，`disasm-agent-init-2.txt`）**：函数入口附近可见以 `esi = 0x7F8`（2040）为计数、每项步长 `0x230` 的初始化循环；紧接着又有 `edx = 0x7F8` 的循环按 `0x230` 步长写 `0xFFFFFFFF`，随后 `ecx = 0x7F8`、`rep stosw` 写入 2040 个 `0xFFFF` 字，并初始化相邻子对象/计数。即对象内多个与 2040 对齐的定长表在构造时一次性划定，**没有任何以 getter 返回值 8160 或动态增长为边界的路径**。
2. **析构/槽位表初始化（RVA `0x5D7DF0`，`disasm-agent-init-1.txt`）**：`ebp = 0x7F8` 的清理循环以 `0xC60` 步长遍历 2040 项；随后 `ecx = 0x7F8`、`rep stosw` 将 `[r15+0x629D00]` 的 2040 字短表置为 `−1`，计数清零。再次是固定 2040 上限。
3. **槽位查找/分配扫描（入口 RVA `0x5D8020`，`disasm-agent-init-1.txt`）**：`ebx` 从 0 递增，`imul rax, rsi, 0xC60` 定位槽，检查 `[rax+rcx+0x10] < 0` 为空闲；`cmp ebx, 0x7F8; jl` 仅扫 2040 项；全部占用时返回 `-1`（`0xFFFFFFFF`）。找到空闲后递增 `[rcx+0x62ACF0]` 计数，把槽标记写入 `[r15+rcx+0x10]`，再更新短表/链表。**这是原生分配端硬边界的直接指令证据**（调用者身份未在此任务中用调试符号/调用栈动态确认，属残余风险）。
4. **getter 本身**：仅 `mov eax,2040; ret`，没有从上述表读取实际容量；因此只改 getter 的返回值不会改变这些 2040 项分配结构的大小。更大返回值会先被托管层 `MathF.Min`/缓存当作预算，随后原生真实分配仍到 2040 为止。潜在后果是请求超过实际容量时被错误接受/截断，甚至越界访问；当前证据不足以排除异常/崩溃，所以不允许进入产品实现。
5. **尚未确认的读点**：未找到完整的 `MaxNumberOfAgentsForMission` 消费点目录、跨模块引用和原生导出全部调用方；也未验证原生任务槽位分配是否还有 2040 之外的其他池（当前所见构造/析构/分配路径高度一致，足以判未闭合，但不能宣称已经证明“必然越界”）。需要动态断点/调用栈、读取原生分配器返回值与失败行为，才能把 ② 变成通过；本任务不扩展到此实现工作。

### 4.2 容量模型、`marginAgents` 口径与缺失的完整补丁清单

- **必须达到的预算**：对任一档位上限 `tierLimit`，最坏情况按每名士兵可能占 **1 个骑手 Agent + 1 个坐骑 Agent**，另加其他实体（例如马夫/额外生成者等非玩家可控实体）的安全余量计算：
  `requiredAgentCapacity(tierLimit) = 2 * tierLimit + marginAgents`，且 `marginAgents >= 0`。
- **普通档 `tierLimit = 3000`**：最低 `required >= 6000`；本尖刺取 `marginAgents = 64`（为额外实体留出 64 个槽位，约等于 2.1% 的 3000 士兵数；是候选保守余量，不是实测安全上限），因此 `requiredAgentCapacity(3000) = 6064`。候选读回 `8160 = 4 * 2040`，从数值上高于 6064；但数值高于不等于可分配（判据 ②）。
- **Task 1 实机突破请求**：按简报只对一场明确的野战请求 **1500**（`tierLimit=1500`）；对应最低 `requiredAgentCapacity(1500) = 2 * 1500 + 64 = 3064`。探针只把这个请求写入测试进程内存，不保存；容量探针候选读回为 8160。报告须分别区分“3000 档容量目标 6064”与“1500 实机验证请求 3064”，不得把 1500 请求写成 3000 请求。
- **可执行补丁清单**：目前**不存在**满足判据 ①+② 的完整清单。仅有一个已实证/拟证的 getter 补丁项：模块 `TaleWorlds.Native.dll`、RVA `0x6F93B0`、原字节 `B8 F8 07 00 00 C3 CC CC`、新字节（候选 8160）`B8 E0 1F 00 00 C3 CC CC`、前置条件锁定构建哈希+原始字节校验、安装时机在进程初始化早期/读取容量缓存前、回执校验安装后精确 qword/imm 读回、失败回滚原始 qword。缺失：原生真正容量字段/表扩容、原生初始化与槽位分配/边界检查的补丁点、线程安全与执行顺序、回滚整组原子性。因此**不会也不得把 getter 项冒充完整候选补丁清单**。
- 若未来要继续：需要定位原生容量源（真实最大 Agent 数存放处）、校验所有分配器/槽位表和边界判断都使用它，再给出逐点签名/字节清单与回滚方案；同时保留 2 倍口径与 `marginAgents`。这只是后续工作的方向，不是 Task 1 成果。

## 5. 探针构建、测试与实机运行

### 5.1 可复现命令（工作树内）

```powershell
cd D:\dsh-work\.agents\worktrees\free-battle-size
./tools/native-spike/build.ps1
Get-Content ./tools/native-spike/build/build-sha256.txt
./tools/native-spike/tests/test_getter_qword.ps1
```

- `build.ps1` 使用本机 MinGW gcc (`-shared -O2 -Wall -Wextra -Werror`) 编译 `src/fbs_native_probe.c`，使用系统 .NET Framework 4.8 `csc.exe` 编译 `src/NativeSpikeSubModule.cs`。输出位于忽略的 `tools/native-spike/build/FreeBattleSize.NativeSpike/`（不提交二进制）。重建后请以新 `build-sha256.txt` 为准；提交的最终源哈希与实机 staging 哈希记录见 `tools/native-spike/evidence/build-staging-*.json` 与 §5.3。
- `tests/test_getter_qword.ps1` 是纯函数 host oracle 回归（不安装补丁、不加载游戏）：分别检查 imm=2040 与 imm=8160 的完整 8 字节 qword 及尾填充 `C3 CC CC`；最终源码版本全部通过（见 §5.2）。
- 探针只用于诊断；把 staging 树复制到**新** `<game>\Modules\FreeBattleSize.NativeSpike\` 是工作区外操作，须用户批准并留前后清单；不得改官方/衣谷/已有模组。启动命令与环境变量见 `tools/native-spike/README.md`。探针默认/传入日志路径在 `D:\dsh-work\.testdata\FreeBattleSize\Logs\`；之后把相关原始日志复制到 `docs/superpowers/evidence/free-battle-size/raw/`（本任务的证据归档；不提交游戏二进制、存档或大体积 dump）。

### 5.2 最终源码版本 staging 哈希与 host 测试

最终源码版本：`ProbeVersion = fbs-native-spike/3`（含首次修复 8 字节 qword 后，再修正 `request1500` 实际把 `_battleSizes[6]` 设为 `GateRequest=1500` 而非 3000；容量模型 `TierRequest=3000` 保留仅用于日志预算目标，`GateRequiredAgents=3064`、`RequiredAgents=6064`、`ProbeCapacity=8160`）。

实际部署的 `fbs-native-spike/3` 三文件与 staging 完全匹配（`tools/native-spike/evidence/build-staging-3.json`、`deploy-v3-after.json`）：

| 部署文件 | 字节数 | SHA-256 |
|---|---:|---|
| `SubModule.xml` | 1135 | `BEED95EFBDD88D6CBCC31238317EC01C497F3DDAD73B0079D27CC9A876A15D7B` |
| `bin/Win64_Shipping_Client/fbs_native_probe.dll` | 49944 | `B3663B08890BB87CFF9C103DB4C90488CC9482578196B5FBB3469C725B889836` |
| `bin/Win64_Shipping_Client/FreeBattleSize.NativeSpike.dll` | 23552 | `7DAD992048661D805E31E79DA98ADA4CC417121D746BE696BF99C66562735946` |

对应源码 SHA-256：`src/fbs_native_probe.c` 为 `4810916E3C322C54350F573F9597C8AA761397483254672AF66C02CDE9A2DEA0`；`src/NativeSpikeSubModule.cs` 为 `991508AD9EAC1B74F0E62E2D9E75A469453A75BA11A4977FA1B17D48704A158C`。以上为提交前快照；提交以 `git show` 中源码/说明为准。

host 测试实际输出（最终源码）：

```text
PASS imm=2040 qword=0xCCCCC3000007F8B8 bytes=B8 F8 07 00 00 C3 CC CC
PASS imm=8160 qword=0xCCCCC300001FE0B8 bytes=B8 E0 1F 00 00 C3 CC CC
All getter qword layout tests passed.
```

### 5.3 实机记录

- **授权与部署**：用户在 controller 明确列明工作区外写入、诊断模块部署、命令行启动、测试存档副本、不改启动器/原始存档/既有模组等操作后批准；部署仅新建自建 `Modules\FreeBattleSize.NativeSpike\`，前后清单见 `tools/native-spike/evidence/deploy-v3-before.json` 与 `deploy-v3-after.json`，安装的三文件与 §5.2 staging 哈希一致，守卫的 `LauncherData.xml` 与 `BannerlordConfig.txt` 哈希前后未变。命令行启动 PID 38488，模块列表仅追加 `FreeBattleSize.NativeSpike`，环境变量选择 `FBS_SPIKE_MODE=smoke`；启动参数与日志路径见 `launch-smoke-v3.json`。
- **最终 smoke 原始证据**：`docs/superpowers/evidence/free-battle-size/raw/attempt-4-smoke-1000-live.log`（76 行全文，LF 换行，15261 bytes，SHA-256 `CFE34F4811EDC7A1A6FB2B075FA0CA118837051812D1C8E771ACA463C7592851`）；`tools/native-spike/evidence/live-smoke-1000.log` 另存从 `D:\dsh-work\.testdata\FreeBattleSize\Logs\native-spike-smoke1000-v2.log` 原字节复制的 CRLF 最终日志（15337 bytes，SHA-256 `B67B31197694ED1185DA4A9577125EBFCC85D1E42E7C5A9320736B709A5D89C4`）。归档的 LF 文件与字节副本逐行比较 76 行完全一致。`raw/attempt-3-smoke-8160.log` 是同一进程启动阶段 12 行前缀快照，不再是最终全文。
- **启动与读回**：日志时间为 2026-12-21T08:03:05.386Z–08:03:06.311Z：`HASH_CHECK ... match=True`；`TARGET module_base=0x7FFE282E0000 rva=0x6F93B0 address=0x7FFE289D93B0`；`ORIGINAL_READBACK api=2040 logic=2040 raw=B8 F8 07 00 00 C3 CC CC`；安装自检 2040→8160；回滚自检 8160→2040、`raw_after=B8 F8 07 00 00 C3 CC CC patched=False`；最终安装 2040→8160、`raw_after=B8 E0 1F 00 00 C3 CC CC patched=True`；`SMOKE_READY mode=smoke vanilla_battle_size_requested=True patched=True`。该探针在同一份 `TaleWorlds.Native.dll`（`HASH_CHECK match=True`）上初次修复后自检通过。
- **实机战斗与存档**：08:11:32.934Z `MISSION_BEHAVIOR_ADDED mission=57388193 patched=True mode=smoke`，随后 `MISSION_EARLY_START`、`MISSION_AFTER_START`、部署 → 战斗；`is_field_battle=True`、`is_naval_battle=False`、`others=0`。controller 报告载入的是新增独立测试副本 `FBS_Task1_Copy.sav`、开局野战显示 5198 vs 3146；原始存档前后未变，副本新增/哈希证据见 `tools/native-spike/evidence/test-save-copy-added.json`（原有 52 个文件哈希全部一致，After 为 53 个文件）。在约 12.3 秒、1822 ticks 的这段实机观察中，日志 `AGENT_CREATED/BUILT` 聚合及周期采样峰值均为 `humans=1000`、`max_humans=1000`、`mounts=351`、`max_mounts=351`、`agents=1351`、`active_humans=1000`，`api_max=8160`、`logic_max=8160`；`08:12:16.049Z MISSION_FINISH reason=end-internal ... mission_ended=True`。8160 是容量读回上限，不是实际人数；实际士兵是 **1000**，未超过原版 1000，不符合判据 ③ 的“超过原版”。
- **结算后回滚**：08:12:16.050Z `ROLLBACK_AFTER_MISSION reason=end-internal rc=0`，`api_after=2040 logic_after=2040 raw_after=B8 F8 07 00 00 C3 CC CC patched=False`；08:12:17.303Z `GAME_END mode=smoke patched=False last_rollback=rc=0 api=2040 logic=2040`；08:12:20.723Z `SUBMODULE_UNLOADED`。窗口/进程随后已退出，其原因未由日志证实，不推断为正常退出或崩溃。进程正常路径回滚有直接日志；异常路径仍未验证。
- **中止与未完成**：没有执行 `FBS_SPIKE_MODE=request1500`，因而没有 `_battleSizes[6]=1500` 实机读回、没有 >1000 士兵或 Agent 峰值、没有对越界、截断或崩溃行为做测试、没有 3000 档实战；判据 ③ 不通过，② 静态缺口仍在，④ 保持部分验证。用户随后改变执行方式为“写完 mod 加进去，由用户测试”，controller 因此停止 `request1500` 重跑且不再重启游戏；报告不补造未发生的结果。

## 6. 残余风险、未决假设与备选路线（只列选项与代价）

- **未决假设 1**：`TaleWorlds.Native.dll` 中上述 2040 项构造/析构/槽位扫描函数确属同一 Agent 池并与 getter 返回值对应的分配路径；指令结构/步长/访问模式高度一致，但无 PDB/调试调用栈，仍需动态标记确认。
- **未决假设 2**：托管 `MaxNumberOfAgentsForMission` 的所有消费点以及原生导出被哪些模块/线程读取；当前未完成全量交叉引用清单，尤其未测超过 2040 时的原生返回/异常行为。
- **未决假设 3**：`request1500` 的设计是只改 `BannerlordConfig._battleSizes[6]` 与选中索引，尚未实机验证游戏 UI/开局是否按该内存值生成 1500 士兵；由于用户在运行前改为自行测试，本次没有 `request1500` 日志或读回，③ 仍不通过。
- **已验证范围与局限**：controller 报告新增独立副本 `FBS_Task1_Copy.sav` 已在主菜单列表确认并载入，随后进入野战；截图本体由 controller 留存，本报告只转述此操作证据。原档安全由 `test-save-copy-added.json` 中复制前/后哈希一致保证；本次只到野战任务与结算，未验证战后继续大地图游玩或保存。
- **备选路线（不实施）**：A) 继续逆向原生容量字段与分配器，扩大容量并逐点验证（成本高、风险大，需新 GO 门禁）；B) 评估只提高战斗人数但受真实 2040 Agent 硬上限约束的安全档（不能声称支持 3000 档）；C) 采用任务/引擎层其他架构（如多阶段战斗分流、替换生成/Agent 池）而非改 getter，成本和兼容性风险更高。以上均需用户决策，不在 Task 1 擅自实施。
- **诊断状态与待清理项**：交付时工作区外的自建 `Modules\FreeBattleSize.NativeSpike\` 仍存在，它只是诊断模块，不能用于正常游玩；由 controller/成品流程后续清理或替换，本实施者未再触碰游戏目录。原始存档未被本实施者修改；待清理还包括 controller 新建的独立测试副本 `Game Saves\FBS_Task1_Copy.sav`（若已完成实机取证），清理不应触碰任何原有存档。官方、衣谷、已有模组与启动器配置未改。

## 7. 证据索引

- 构建 staging 哈希：`tools/native-spike/evidence/build-staging-3.json`（最终源码 staging 三文件 SHA-256/长度）。
- host 回归与工具版本：`tools/native-spike/tests/test_getter_qword.ps1`、`tools/native-spike/evidence/tool-versions.txt`。
- 只读清单：`tools/native-spike/evidence/baseline-manifest.json`、`saves-before.json`、`saves-copy-after.json`。
- 原始反汇编：`tools/native-spike/evidence/disasm-agent-init-1.txt`、`disasm-agent-init-2.txt`、`disasm-getter.txt`（如文件名存在则引用；本报告关键数字以 §4.1 所列指令为准）。
- 部署/实机清单与日志：`docs/superpowers/evidence/free-battle-size/raw/attempt-4-smoke-1000-live.log`（最终 76 行实机全文，LF 归档）；`tools/native-spike/evidence/live-smoke-1000.log`（同文 CRLF 字节副本）、`deploy-*.json`、`launch-smoke-v3.json`、`test-save-copy-added.json`；`raw/attempt-1-smoke-self-test-failure.log` 保留首次失败，`raw/attempt-3-smoke-8160.log` 保留启动前缀快照。
- 本报告：`docs/superpowers/evidence/free-battle-size/01-native-feasibility.md`。

**最终判定重申：`NO-GO`。** 未闭合的硬判据 ② 是结构性缺口，③ 仅到原版 1000 基线，④ 仅部分验证。Task 1 取证到此完成；是否在门禁未关闭的情况下继续产品实现由用户/controller 决策并另行记录，不回写为本报告的技术通过。
