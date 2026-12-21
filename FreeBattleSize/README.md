# FreeBattleSize（原生容量实验分支）

《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包环境下的进程内实验模组。目标是在不改存档、不改启动器、不改磁盘上的游戏 DLL 的前提下，突破原版 1000 名士兵的战场人数限制。

> **当前状态：实验分支，不是正式发布版。**
> 0.2.1 原生容量层已在用户实机中两次完整通过 `target_battle_size=1500` 的野战：分别达到 1500 人 + 2 坐骑 / 1502 agent / 23184 ticks，以及 1500 人 + 469 坐骑 / 1969 agent / 15931 ticks，均正常结束战斗返回大地图。0.2.2 的渲染器内存池扩容也已在用户实机 `target_battle_size=1500` 回归中通过：同场生成 1500 人 + 1500 坐骑 / 3000 agent，运行 1057 ticks（约 10.4 秒）后 `MISSION_FINISH reason=end-internal`；同一进程随后又完成一场 1500 人 + 469 坐骑 / 1969 agent / 608 ticks（约 8.3 秒）的野战。随后在 `target_battle_size=2000` 下也完成两场野战：2000 人 + 2000 坐骑 / 4000 agent / 930 ticks（约 15.0 秒），以及 2000 人 + 550 坐骑 / 2550 agent / 1219 ticks（约 11.8 秒），均为 `MISSION_FINISH reason=end-internal`。**更高档位与长时稳定性仍未充分验证；早先记录均为较短场次。** 2026-12-21 晚 v0.2.5 首次实机加载并完成一场目标 4000 人的野战（`MISSION_FINISH reason=end-internal ticks=11964 elapsed=374.154 max_humans=4000 max_agents=4857`，无 `SKILL_CAP` 失败/错误行），用户反馈玩起来正常。MCM 目标人数选项已由实机日志确认：拖动产生 `CONFIG_UI_SET ... persisted=true`（最终 4000），且下一场野战以 `configured_target=4000` 生效。技能上限的四个钩子安装成功，但"330 之后继续涨经验并升级"的数值细节尚无截图或日志直接确认。**v0.2.6 新增独立的攻城/守城战场人数设置（`siege_battle_size`，默认 1000，同时用于出城迎击），只通过 222 项离线契约测试，尚未实机验证；野战行为与本版本前保持一致。**

## 版本与回退

- **0.1.1 安全回退**：保留在 git 提交 `985ae2d`。它只调整托管层请求并把上限保持在原版安全值 1000，不改原生字节。当前实验分支的原生层**不是** 0.1.1；若要回到 0.1.1，需要从该提交重新构建/部署，或在启动器禁用本模组并恢复旧构建。
- **0.2.1（已实机验证 1500 档）**：提交 `9d5d77a`。在游戏主菜单加载完整 1702 条原生补丁，将原生 agent 容量从 2040 提到 8160；托管层把野战请求设为 `target_battle_size`。补丁只存在于进程内存，退出即失效。
- **0.2.2（实验档，1500 回归已通过）**：提交 `fd0c7b8`。在 0.2.1 基础上增加三组渲染器内存池扩容，为更高 agent 数准备；已在 1500 档 3000 总 agent 的野战回归中通过。缺少原版 patcher 的线程挂起屏障与完整回退，暂不应视为稳定版。
- **0.2.3（设置界面，待实机验证）**：在 0.2.2 之上加入 MCMv5 全局设置页面，用于在游戏内修改目标战场人数；修改经临时文件 + `File.Replace` 原子写回 `Modules/FreeBattleSize/config.txt`，下一场野战生效，无需重启游戏（`enabled` 开关仍由手动编辑 config.txt 控制）。MCM 保持可选：未安装或未就绪时仍按 config.txt 工作。默认配置的 `target_battle_size=2000`。
- **0.2.4（已被 v0.2.5 取代）**：在 0.2.3 之上新增"技能上限 → 突破玩家技能上限"开关（默认开启）。只对**玩家主角**把原版学习上限提高到引擎技能表上限 1024：原版 `DefaultCharacterDevelopmentModel.CalculateLearningLimit` 的公式（(属性-1)×10 + 专注×30，属性上限 10、专注上限 5）最高只给到 240；衣谷三国提高属性后该动态上限可以是 330 等更高值，但都低于 1024。补丁通过 Harmony postfix 只修改主传播放的 `ExplainedNumber` 结果，让 `CalculateLearningRate` 不再因"超过学习上限"加负因子而归零，因此在 330 之后仍可获得技能经验并继续升级，最高升到引擎自身实际可达的 1023 级（技能表长度 1024，原版 `GetSkillLevelChange` 只到 1023）。同伴、领主与 AI 保持原版上限。关闭开关立即恢复原版学习上限；开关原子写回 `config.txt` 的 `player_skill_cap_enabled` 行，无需重启。若技能补丁安装失败只记录 `SKILL_CAP_PATCH_FAILED` 并退回原版行为，不影响战场人数功能；`enabled=false` 仍同时不安装任何补丁。**实机反馈仍封顶 330：该 postfix 挂在 GameModel 上会被衣谷 `HarmonyTargetGuard` 摘除，v0.2.5 已改挂其它入口。**
- **0.2.5（技能上限改用不被衣谷守卫摘除的入口，已首次实机野战）**：v0.2.4 把 postfix 挂在 `DefaultCharacterDevelopmentModel.CalculateLearningLimit` 上；衣谷三国的 `HarmonyTargetGuard` 在 `Game.OnGameInitialization` 等时机会把挂在所有 `GameModel` 基类方法上的外部模组补丁摘除（`ProtectedFeature` → `ModelBases()`），因此 v0.2.4 的补丁在游戏内不能生效（用户实机仍停在 330）。v0.2.5 **不再触碰任何 GameModel**，改为挂在衣谷守卫不保护的入口：`HeroDeveloper.GetFocusFactor`（`AddSkillXp` 每次加技能经验都会调用的学习率）加 postfix 作为玩法生效点；`SkillVM.RefreshWithCurrentValues` 与 `CampaignUIHelper.GetLearningRateTooltip` / `GetLearningLimitTooltip` 加 postfix 同步角色面板的学习率、上限与提示。规则：仅玩家主角；先按当前模型算取整后的原版学习上限 `L`，若技能值 `v > L` 且 `v ≤ 1024`，就用同一模型在技能值 `L` 处采样学习率；其余情况完全沿用原版。等价于把上限视为 1024：超限惩罚消失，但属性、专注、原版经验曲线与衣谷星象/氏族系数仍由模型决定；已经超过 1024 的技能回退原版公式（技能表之外不保证）。同伴与 AI 始终原版。关闭开关立即恢复原版；`player_skill_cap_enabled` 仍原子写回 `config.txt`。**v0.2.5 已通过 145 项离线契约测试，并于 2026-12-21 19:14–19:22（本地时间）首次实机加载并完成一场目标 4000 人的野战：日志 `SUBMODULE_LOAD version=free-battle-size/0.2.5-skill-cap`、`SKILL_CAP_PATCH_OK ... method=HeroDeveloper.GetFocusFactor max=1024 scope=main-hero-only`、三条 `SKILL_CAP_UI_PATCH_OK`、`GAME_READY ... skill_cap_patched=True skill_cap_limit=1024`，`MISSION_FINISH reason=end-internal ticks=11964 elapsed=374.154 max_humans=4000 max_agents=4857`，整场无 `SKILL_CAP_*FAILED/ERROR`；用户反馈玩起来正常。330 之后继续涨经验的数值细节尚无截图或日志直接确认。**
- **0.2.6（攻城/守城独立战场人数，已通过离线测试、待实机验证）**：在 0.2.5 之上新增 `siege_battle_size`（200–4000，默认 1000），只控制攻城战、守城战与出城迎击（SallyOut）每方上阵士兵目标；`target_battle_size` 继续控制野战。托管层在 `BannerlordConfig.GetRealBattleSize` 上装 prefix 返回野战目标，并新增 `BannerlordConfig.GetRealBattleSizeForSiege`、`BannerlordConfig.GetRealBattleSizeForSallyOut` 两个 prefix 返回攻城目标；复用同一原生容量层（当前上限 8160 agent），未改任何原生字节。MCM 新增 `战场人数 → 攻城/守城战场人数`，原子写回 `config.txt` 的 `siege_battle_size` 行，下一场攻城/守城/出城迎击生效，无需重启；`enabled=false` 时与野战一样不安装、不生效。**仅通过 222 项离线契约测试，尚未实机验证攻城、守城或出城迎击；推荐攻城/守城先用 2000 或更低尝试，4000 尚无人实测过该场景。**

## 使用

1. 启动器启用 `Bannerlord.Harmony`、`Bannerlord.MBOptionScreen`（MCM v5）与 `FreeBattleSize`。不要同时启用 `Limitless` 等修改 Agent 容量的模组。
2. **游戏内修改（v0.2.3 起）**：在主菜单或游戏中打开 Mod Options（MCM），选择 **FreeBattleSize 战场人数**，可见两组选项：
   - **战场人数 → 目标战场人数**：可设 200–4000 的整数。确认后立即原子写回 `Modules/FreeBattleSize/config.txt` 的 `target_battle_size` 行（保留注释与其他项），**下一场野战生效，无需重启游戏**；已在进行的战斗不变。
   - **战场人数 → 攻城/守城战场人数**（v0.2.6）：可设 200–4000 的整数，默认 1000。确认后立即原子写回 `config.txt` 的 `siege_battle_size` 行，**下一场攻城战、守城战和出城迎击生效，无需重启游戏**；已在进行的战斗不变。它与野战人数互不影响（例如野战 4000、攻城/守城 2000），出城迎击沿用这个攻城/守城人数。
   - **技能上限 → 突破玩家技能上限**：开/关。默认开启（`player_skill_cap_enabled=true`），只影响玩家主角的学习上限（提高到 1024），同伴与 AI 不变。切换后立即生效（关闭即恢复原版学习上限）并写回 `config.txt` 的同名行；技能补丁本身在载入时随模组安装一次，切换不需要重启。
   MCM 不另存 JSON/XML（`FormatType="none"`），config.txt 始终是唯一持久化来源，界面只是编辑这些值。写盘失败、模块目录不可用或数值越界被夹取时，会以 `CONFIG_UI_SET*` / `SIEGE_CONFIG_UI_SET*` / `SKILL_CAP_UI_SET*` 日志记录，失败时保留旧值。
3. **手动编辑回退**：也可以直接编辑 `Modules/FreeBattleSize/config.txt`，保存后重启游戏生效：

   ```ini
   enabled=true
   target_battle_size=2000
   siege_battle_size=1000
   player_skill_cap_enabled=true
   ```

   `target_battle_size` 允许 200..4000，越界会被夹到范围；**1500 与 2000 档经过实机验证**（0.2.1 1500 两场、0.2.2 1500 两场短回归、0.2.2 2000 两场短场次）；2026-12-21 v0.2.5 又完成一场目标 4000 人的野战（`configured_target=4000`，`max_humans=4000`、`max_agents=4857`，约 374 秒后 `MISSION_FINISH reason=end-internal`），4000 档仅此一场，更高数值与长时稳定性仍未验证。`siege_battle_size`（v0.2.6）同样允许 200..4000，默认 1000，越界会被夹到范围，格式错误则忽略并使用默认值；未经该项设置时旧配置文件按默认 1000 处理。攻城/守城/出城迎击场景尚未实机验证。`player_skill_cap_enabled=false` 回收玩家主角的技能上限提升（手动编辑后需重启游戏，因 `config.txt` 只在新子模块加载时读取一次）。`enabled=false` 会跳过原生补丁、战斗人数托管覆盖和技能上限补丁（此时 MCM 界面仍显示已加载的数值，但改它不会解除禁用）。

4. 主菜单出现后模块才安装原生补丁。日志位于 `Modules/FreeBattleSize/logs/runtime.log`：`NATIVE_INSTALL rc=0` 表示补丁与自检完成，`MISSION_TICK` 中的 `humans`、`mounts`、`agents`、`max_agents` 是实测值，`MISSION_FINISH` 表示战斗正常结束；日志在界面改人数时追加 `CONFIG_UI_SET old=.. requested=.. applied=.. persisted=true .. next_battle=true` 或 `CONFIG_UI_SET_FAILED old=.. requested=.. persisted=false error=..`；启动时 `MCM_SETTINGS_READY` / `MCM_SETTINGS_NOT_READY` / `MCM_SETTINGS_UNAVAILABLE` 记录 MCM 挂接状态。v0.2.6 起 `SUBMODULE_LOAD` / `GAME_READY` / `CONFIG_MISSING` 含 `siege_target=..`，`PATCH_OK` 列出三个 getter（`GetRealBattleSize=>Target`、`GetRealBattleSizeForSiege=>SiegeTarget`、`GetRealBattleSizeForSallyOut=>SiegeTarget`），`MISSION_INIT` / `MISSION_TICK` / `MISSION_EARLY_START` / `MISSION_AFTER_START` / `MISSION_FINISH` / `MISSION_END` 的快照含 `configured_siege_target=..`；攻城人数界面写入记录为 `SIEGE_CONFIG_UI_SET old=.. requested=.. applied=.. persisted=true path=.. next_battle=true` 或 `SIEGE_CONFIG_UI_SET_FAILED ...` / `SIEGE_CONFIG_UI_SET_REJECTED ...`，越界夹取记录为 `CONFIG_RANGE_CLAMP key=siege_battle_size ...`（野战仍为 `key=target_battle_size`）。v0.2.5 技能补丁的玩法安装记录为 `SKILL_CAP_PATCH_OK harmony=.. method=HeroDeveloper.GetFocusFactor max=1024 scope=main-hero-only enabled=..`，UI 同步安装记录为 `SKILL_CAP_UI_PATCH_OK target=SkillVM.RefreshWithCurrentValues` / `target=CampaignUIHelper.GetLearningRateTooltip` / `target=CampaignUIHelper.GetLearningLimitTooltip`；失败记录为 `SKILL_CAP_PATCH_FAILED ...` 或 `SKILL_CAP_UI_PATCH_FAILED target=.. reason=..`（UI 失败不影响玩法钩子）。技能开关写入记录为 `SKILL_CAP_UI_SET old=.. requested=.. applied=.. persisted=true path=.. next_skill_gain=true` 或 `SKILL_CAP_UI_SET_FAILED ...` / `SKILL_CAP_UI_SET_REJECTED ...`。

## 已知边界

- 实验性原生补丁可能造成崩溃或未定义行为；高人数档请使用备份存档测试，出现异常先用任务管理器结束游戏并恢复已验证版本。
- 当前已验证范围是玩家**野战**；v0.2.6 新增的攻城/守城/出城迎击人数请求只通过离线测试，**尚未实机验证**（包括与掩护撤退/逃脱战斗的交互）；自定义战斗、多人、开启动画/尸体等其它原版 patcher 特性组合均未验证。攻城/守城可以先尝试 2000，4000 尚无该场景实测证据，异常时恢复 v0.2.5 备份并回报日志。
- 托管层的骑乘占位保护、槽预算与 UI 上限补丁尚未移植；v0.2.2 的内存池提交也缺少线程屏障与完整回退。
- v0.2.3 的 MCM 页面只在离线反射测试中验证（程序集引用、设置类发现属性、整数范围/默认值、原子替换与失败回退）；**游戏内菜单是否出现、改值后下一场是否生效、以及第三方 UI 行为仍需用户实机确认**。MCM 页面暴露目标人数与技能上限开关两项；`enabled` 不改。
- v0.2.4 的教训（已由用户实机现象与衣谷源码共同定位）：衣谷三国的 `HarmonyTargetGuard.Enforce`（`ModConflictNoticeBehavior` / 子模块在游戏初始化等时机调用）会对 `Harmony.GetAllPatchedMethods()` 逐个调用 `ProtectedFeature`；凡声明类型是 `ModelBases()` 中的 GameModel（含 `CharacterDevelopmentModel` 基类方法的具体实现如 `DefaultCharacterDevelopmentModel.CalculateLearningLimit`）就返回保护功能并在非 observer 情况下 `RemoveForeign` 摘掉外部模组补丁。v0.2.4 恰好挂在被保护的模型方法上，所以不能在衣谷环境下生效。
- v0.2.5 的技能上限提升已通过 145 项离线契约测试（版本/引用、MCM 开关元数据与持久化、纯函数决策表、真实 `ExplainedNumber` 的 330.4→1024、Harmony 2.4.2 实际安装 4 个 postfix 且 `DefaultCharacterDevelopmentModel.CalculateLearningLimit` / `CalculateLearningRate` 上没有任何本模组 postfix、安装后无战役/无主角时各钩子惰性不改值、`enabled=false` 等原有 0.2.3/0.2.4 行为），并已完成首次实机加载与一场野战（v0.2.5、目标 4000 人；四个钩子安装日志齐全、`GAME_READY skill_cap_patched=True`、整场无 `SKILL_CAP_*FAILED/ERROR`、用户反馈正常；技能开关未在本次日志中被切换）。**但仍缺直接证据确认超过 330 后实际继续获得经验并升级、面板/提示数值与玩法一致；与其它修改 `HeroDeveloper.GetFocusFactor` 或视图层的模组相互影响也未实机验证**。静态依据：衣谷 `HarmonyTargetGuard.ProtectedFeature` 只保护衣谷自身被打补丁的方法、GameModel 基类方法、世界行动、王国决策与战斗 AI 相关类型；`HeroDeveloper` 是角色运行时（非 GameModel、`HeroDeveloper.GetFocusFactor(SkillObject)` 上无衣谷补丁），`SkillVM` / `CampaignUIHelper` 也不在保护范围内。若未来衣谷版本把保护范围扩大到这些类型或其它模组也补丁同一方法，结果可能变化；此时以 `runtime.log` 的 `SKILL_CAP_PATCH_OK` / `SKILL_CAP_UI_PATCH_*` 行与衣谷冲突日志为准。本实现不直接加技能值；每个技能的属性/专注上限、经验曲线与学习率公式仍由原版与衣谷三国的模型决定，升级速度不做保证；超过引擎技能表（>1024）后又回到原版的学习率公式，不保证继续升级。衣谷若有逻辑以 `GetFocusFactor(...) < 某阈值`（例如 0.1）判断“已经学不动”并给训练突破机会，超过原版上限后我们的返回值为正，这类事件将不再触发——这是本方案的已知副作用。
- v0.2.6 的攻城/守城人数设置已通过 222 项离线契约测试（相对 v0.2.5 的 145 项新增 77 项：`siege_battle_size` 默认 1000、200..4000 夹取、格式错误与旧配置缺省回退、MCM 新设置项属性/范围/分组/默认值/提示、修改后原子写回并仅改 `siege_battle_size` 行、写盘失败保持旧值、`enabled=false` 拒绝写入、运行时 `SiegeTarget` 同步；反射核对三个 getter 及其 prefix 签名；真实 Harmony 2.4.2 安装三个 prefix 且 `GetRealBattleSize` 上仍恰有一个本模组 prefix；空闲/禁用时三个 prefix 都原样返回不改 `__result`；`SUBMODULE_LOAD` / `PATCH_OK` / `MISSION_*` 日志字段）。**局限**：离线测试没有真实游戏任务/规模分配器，验证的是“请求值由哪一个 getter 给出”与持久化契约，不能证明攻城/守城/出城迎击任务实际按该值生成、不能证明衣谷对这三处的其它补丁/界面会配合，也未验证与衣谷守卫的行为差异。若启动日志出现 `PATCH_FAILED_DISABLED`（缺少所需 getter 时三个 prefix 全部不生效），或 `PATCH_OK` 的 getter 行不全，或进入攻城后 `MISSION_INIT` 的 `configured_siege_target` 不符合设置，请回报该行。
- 不写存档、不改 `BannerlordConfig.txt`、不改启动器配置、不改官方模块文件。运行时仅修改本进程内存中的 `TaleWorlds.Native.dll` 代码/数据，并写入模块自己的 `logs/runtime.log`。

## 构建

```powershell
pwsh -File FreeBattleSize/build.ps1 -OutputDir <输出目录>
```

构建使用 Windows 内置 C# 编译器与已安装的游戏/Harmony/MCM 程序集，生成托管 `FreeBattleSize.dll`、原生 `FreeBattleSize.Native.dll`、模块清单、默认配置与 SHA-256 `build-manifest.json`。部署到游戏目录属于工作区外写入，应先备份并校验哈希。离线测试请用 Windows PowerShell 5.1 运行（游戏自带的 Harmony 2.4.2 在 pwsh 7 的 CoreCLR 宿主上会报 `System.PlatformNotSupportedException`，与模块无关）：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 `
  -ArtifactsDir <输出目录> -McmDll <MCMv5.dll 路径>
```

测试脚本必须保存为 UTF-8 with BOM，否则 Windows PowerShell 会按本地代码页误读其中的中文 UI 字符串。v0.2.6 全套离线结果为 `RESULT passed=222 failed=0`（exit 0；离线证据见 `docs/superpowers/evidence/free-battle-size/08-siege-size-v0.2.6-offline-tests-and-deployment.md`）。
