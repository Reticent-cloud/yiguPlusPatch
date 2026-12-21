# FreeBattleSize v0.2.5：技能上限改挂不被衣谷守卫摘除的入口（离线契约测试与部署）

- 日期：2026-12-21
- 适用环境：《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包；Bannerlord.Harmony 2.4.2；MCMv5
- 前置提交：`3a830b5`（v0.2.4）。本节所有测试均为离线反射/Harmony 契约测试，**未启动游戏、未做游戏内实测**；实机验收仍待用户在存档中完成。

## 1. 现象与根因

- 用户实机反馈：v0.2.4 部署后角色技能面板仍封顶在 330（上一轮用户截图）。
- 根因（源码核对，非推测）：衣谷三国整合包的冲突守卫 `HarmonyTargetGuard`（编译产物见研究目录 `yigu-research\yigu-project\YiGu.ThreeKingdoms.Modules.ModConflictGuard\HarmonyTargetGuard.cs`）在 `Enforce`（L90 起）遍历 `Harmony.GetAllPatchedMethods()`，对每个被补丁的方法调用 `ProtectedFeature(item, list2)`（L198 起）：
  - L212–L216：方法上有衣谷自己（非 guard-only）的补丁时返回该功能，且不在 `SharedMethods` 中即受保护；
  - L217–L220：`ModelBases().TryGetValue(declaringType, out var value)` 命中所有 GameModel 基类方法（包括 `DefaultCharacterDevelopmentModel.CalculateLearningLimit`）即返回保护功能；
  - L221–L228：世界行动、`KingdomDecision` 派生类、`RebellionsCampaignBehavior`、战斗 AI 相关类型受保护；
  - 其余返回 null（不保护）。
  - L119–L123：返回 null 直接 `continue`；否则 L125–L137 对非衣谷补丁，若不是 observer 就 `RemoveForeign` 摘除。
  - `ModConflictNoticeBehavior` L33/L95 与 `ModConflictGuardSubModule` L181/L239 会调用 `HarmonyTargetGuard.Enforce`。
- v0.2.4 的 `CalculateLearningLimitPostfix` 正好挂在 `DefaultCharacterDevelopmentModel.CalculateLearningLimit`（GameModel 基类方法的具体实现）上，因此会被衣谷守卫当作外部模组冲突补丁摘除。这是 v0.2.4 在衣谷环境不生效的原因，即便 `runtime.log` 里当时记录了 `SKILL_CAP_PATCH_OK ... method=DefaultCharacterDevelopmentModel.CalculateLearningLimit`（那是安装当刻，之后被摘除）。

## 2. v0.2.5 机制（被动避开守卫，不改衣谷任何文件）

不再触碰任何 GameModel。改挂衣谷当前版本不保护的入口（均已对衣谷反编译源码核对：`HeroDeveloper.GetFocusFactor(SkillObject)` 上没有衣谷补丁、`HeroDeveloper` 不在 ModelBases/世界行动/战斗 AI 列表；`SkillVM` / `CampaignUIHelper` 无衣谷补丁且不在保护列表）：

| 钩子 | 作用 | 位置 |
|---|---|---|
| `HeroDeveloper.GetFocusFactor(SkillObject)` postfix | 玩法真实经验增益（`AddSkillXp` 每次加经验调用一次 `GetFocusFactor`） | `src/SkillCapPatches.cs` `GetFocusFactorPostfix` |
| `SkillVM.RefreshWithCurrentValues()` postfix | 角色技能面板的学习率、是否可学、当前学习率文字、上限显示 | `RefreshWithCurrentValuesPostfix` |
| `CampaignUIHelper.GetLearningRateTooltip(...)` postfix | 学习率提示条与说明 | `GetLearningRateTooltipPostfix` |
| `CampaignUIHelper.GetLearningLimitTooltip(...)` postfix | 学习上限提示条与说明 | `GetLearningLimitTooltipPostfix` |

规则（仅玩家主角，按引用 `Hero.MainHero` 判定；同伴/领主/AI 一律原版）：

1. 用当前生效的 `CharacterDevelopmentModel` 计算主英雄某技能的取整后原版学习上限 `L = Round(model.CalculateLearningLimit(...).ResultNumber)`；计算实际学习率时传入 `hero.CharacterAttributes`（衣谷 `TKCharacterDevelopmentModel.CalculateLearningRate` L35 用 `characterAttributes == Hero.MainHero.CharacterAttributes` 识别主英雄以应用心/尾星座与氏族爵位系数，见 `yigu-project\YiGu.ThreeKingdoms.Modules.TKModels.GameModels\TKCharacterDevelopmentModel.cs` L35–L60）。
2. 若技能值 `v` 满足 `L < v ≤ 1024`，改用同一模型在技能值 `L` 处采样 `CalculateLearningRate`，把返回值作为 `GetFocusFactor` 的结果（于是不再吃原版“超过学习上限”的 `-1 - 0.1*(v-L)` 惩罚因子）；其余情况（`v ≤ L`、`v > 1024`、`L ≥ 1024`）完全沿用原版。
3. 面板：`FullLearningRateLevel = (L < 1024 ? 1024 : L)`；当 `L < v ≤ 1024` 时用采样学习率覆盖 `LearningRate`、`CanLearnSkill = Math.Round(rate,2) > 0.0`、`str_learning_rate_COUNT` 文字。注意 `SkillVM` 中的 `_heroItem.CharacterAttributes` 是 `CharacterDeveloperHeroItemVM` 自建的 `PropertyOwner<CharacterAttribute>`（反编译 `CharacterDeveloperHeroItemVM.cs` L20/L74），与 `Hero.CharacterAttributes` 不是同一引用，因此计算上限用 `heroItem.CharacterAttributes`、计算学习率用 `hero.CharacterAttributes`，并在刷新时缓存主英雄的 sheet owner 供 tooltip 判定（`_mainHeroSheetAttributes`）。
4. tooltip：仅当传入的 `characterAttributes` 是 `Hero.MainHero.CharacterAttributes` 或已缓存的主英雄 sheet owner 时重建；学习率 tooltip 在超限带内以采样值重新调用 `model.CalculateLearningRate(..., includeDescriptions: true)` 并 `CampaignUIHelper.GetTooltipForAccumulatingPropertyWithResult`；学习上限 tooltip 对 `model.CalculateLearningLimit(..., includeDescriptions:true)` 的结果调用 `RaiseLearningLimit(ref adjusted, 1024, 说明文本)` 再加一行说明。
5. 纯函数 `RateSkillValue(skillValue, roundedVanillaLimit)` / `EffectiveLearningLimit(roundedVanillaLimit)` / `RaiseLearningLimit(ref ExplainedNumber, float, TextObject)` 独立出来供离线测试。

开关与失败策略：
- `RuntimeState.SkillCapEnabled`（MCM 开关 `player_skill_cap_enabled`，默认 true）在每次钩子触发时检查，关闭立即返回原版行为；`enabled=false` 下不安装（`TryInstall` 不会被调用）。
- `IsActive()` 要求 `Enabled && SkillCapEnabled && SkillCapPatched && Campaign.Current != null`。
- `TryInstall` 先装玩法钩子 `HeroDeveloper.GetFocusFactor`；失败记录 `SKILL_CAP_PATCH_FAILED reason=method-not-found target=HeroDeveloper.GetFocusFactor` 或异常并 `SkillCapPatched=false`，退回原版，不影响战场人数。玩法钩子成功后分别尝试三个 UI 钩子（`InstallUiHook` 各自 try/catch，失败只记 `SKILL_CAP_UI_PATCH_FAILED target=... reason=...`，不关闭玩法钩子）。
- 成功日志：`SKILL_CAP_PATCH_OK harmony=freebattlesize.experimental.v0 method=HeroDeveloper.GetFocusFactor max=1024 scope=main-hero-only enabled=True`；UI 成功日志 `SKILL_CAP_UI_PATCH_OK target=SkillVM.RefreshWithCurrentValues`、`target=CampaignUIHelper.GetLearningRateTooltip`、`target=CampaignUIHelper.GetLearningLimitTooltip`。每个 postfix 内整体 try/catch 只写日志，不向游戏抛出。

## 3. 改动清单（相对 v0.2.4 提交 3a830b5）

- `FreeBattleSize/src/SkillCapPatches.cs`：删除 `CalculateLearningLimitPostfix`；实现上述四个 postfix、纯函数、`TryInstall` 与 `InstallUiHook`。
- `FreeBattleSize/build.ps1`：新增引用 `TaleWorlds.CampaignSystem.ViewModelCollection.dll`、`TaleWorlds.Core.ViewModelCollection.dll`（均在游戏 `bin\Win64_Shipping_Client`）。
- `FreeBattleSize/src/FreeBattleSizeSubModule.cs`：`RuntimeState.Version` → `free-battle-size/0.2.5-skill-cap`；`DefaultConfigText()` 头注释 → `# FreeBattleSize 0.2.5 native-core with in-game MCM options.`。
- `FreeBattleSize/src/FbsMcmSettings.cs`：技能开关提示改为“技能学习入口不再受学习上限惩罚，学习上限提高到引擎硬上限 1024（最高可升到 1023 级）…”，保留 `1024/330/主角/config.txt/无需重启/同伴/AI` 关键词。
- `FreeBattleSize/module/SubModule.xml`：`<Version value="v0.2.5" />`（仍是纯数字点分版本，启动器 `System.Version` 可解析）。
- `FreeBattleSize/module/config.txt`：头注释 `# FreeBattleSize 0.2.5 native-core with in-game MCM options.`，键值不变（`enabled=true`、`target_battle_size=1500`、`player_skill_cap_enabled=true`）。
- `FreeBattleSize/tests/Test-McmSettings.ps1`：移除对 `CalculateLearningLimitPostfix` 的检查，新增 v0.2.5 契约检查（见下）。
- `FreeBattleSize/README.md`：新增 0.2.5 版本说明、更新日志行、已知边界与教训。

## 4. 测试证据（TDD）

- RED：先改测试契约、未改实现时运行：`RESULT passed=102 failed=23`，退出码 1（失败项含新引用缺失、版本号、四个 postfix 存在性、`CalculateLearningLimitPostfix` 已移除、四条 `SKILL_CAP_*` 日志、四个目标上的 Harmony postfix 计数、保护模型上不再有本模组 postfix、空闲钩子不变）。原始日志 `raw/v0.2.5-red-tests.log`。
- 实现后 GREEN：以 Windows PowerShell 5.1 运行（Harmony 2.4.2 在 pwsh 7 CoreCLR 报 `PlatformNotSupportedException`；脚本保存为 UTF-8 with BOM）：
  `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\FreeBattleSize\tests\Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.5-skill-cap -McmDll <...>\Modules\Bannerlord.MBOptionSystem\bin\Win64_Shipping_Client\MCMv5.dll`
  实际为 `Modules\Bannerlord.MBOptionScreen\...\MCMv5.dll`。结果：`RESULT passed=145 failed=0`，退出码 0。原始日志 `raw/v0.2.5-offline-tests.log`。
- 新增断言要点：
  1. 程序集引用 `TaleWorlds.CampaignSystem.ViewModelCollection` 与 `TaleWorlds.Core.ViewModelCollection`；版本 `free-battle-size/0.2.5-skill-cap`；新建配置文件头为 `# FreeBattleSize 0.2.5`。
  2. 纯函数 `RateSkillValue` 9 组边界（L=330：200/330 不变，331/400/1024→330，1025 不变；L=1030、v=1030 不变；L=1100、v=1050 不变；0,0→0）；`EffectiveLearningLimit`：330→1024、1024→1024、1200→1200；真实 `ExplainedNumber(330.4)` 经 `RaiseLearningLimit` 到 1024，1200 不被降低。
  3. 反射签名：`GetFocusFactorPostfix(HeroDeveloper __instance, SkillObject skill, ref float __result)`；`RefreshWithCurrentValuesPostfix(SkillVM __instance)`；两个 tooltip postfix 的参数类型/名称（`IReadOnlyPropertyOwner<CharacterAttribute> characterAttributes`、`int focusValue`、`int skillValue`/`skill`、`SkillObject skill`、`ref List<TooltipProperty> __result`）。
  4. 在真实 Harmony 2.4.2 上 `TryInstall` 返回 true 且 `SkillCapPatched=true`；日志含 `SKILL_CAP_PATCH_OK harmony=<id> method=HeroDeveloper.GetFocusFactor max=1024 scope=main-hero-only enabled=True` 与三条 `SKILL_CAP_UI_PATCH_OK target=...`。
  5. `PatchProcessor.GetPatchInfo` 对 `HeroDeveloper.GetFocusFactor`、`SkillVM.RefreshWithCurrentValues`、`CampaignUIHelper.GetLearningRateTooltip`、`CampaignUIHelper.GetLearningLimitTooltip` 各自恰有 1 个本 Harmony 实例安装的对应 postfix。
  6. 反向契约：`DefaultCharacterDevelopmentModel.CalculateLearningLimit` 与 `CalculateLearningRate` 上没有任何本 Harmony 实例的 postfix。
  7. 已安装但无战役/无 hero/无 VM 时四个钩子均原样返回（`__result` 不变或保持 null），不抛异常。
  8. 原 v0.2.3/v0.2.4 的配置持久化、原子替换、读写锁失败回退、MCM 元数据、`enabled=false` 等 102 项断言全部保留并通过。
- 额外源码核对（非运行证据）：反编译的 `SkillVM.RefreshWithCurrentValues` L718–L735 与 `CampaignUIHelper.GetLearningRateTooltip` L1295 / `GetLearningLimitTooltip` L1322 参数名、调用形态与实现假设一致；`SkillVM` 构造器 L647–L648 先设 `_heroItem` 与 `Skill`，L674 再调 `RefreshWithCurrentValues`，故 postfix 在构造期间访问安全；属性 `CanLearnSkill`(L186)、`LearningRate`(L339)、`FullLearningRateLevel`(L390)、`CurrentLearningRateText`(L526)、`CurrentFocusLevel`(L543) 均为公开可写属性；`_heroItem` 为私有只读字段（L26）。

## 5. 构建与部署

构建命令：`pwsh -NoProfile -File '.\FreeBattleSize\build.ps1' -OutputDir 'D:\dsh-work\FreeBattleSize-research\build-v0.2.5-skill-cap'`，exit 0。staging SHA-256 与字节数（与部署后逐项回读一致）：

| 文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml` | 991 | `B552D1CCDDB6A4FCD3CB127BA128C698B969792EC956FCF54E37355140B4F79A` |
| `config.txt` | 518 | `3FFB3E4D0E34F0EE023C5A14CF8ECAA67F8151EF0FCAC087CC2C1B9B4680D30A` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 30720 | `5FFB8684192499B453C160FEE899CE3811EAF1549F980D96B66907A3A0CE65CE` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll` | 105255 | `923E75EB1472ECF22FD1BDF5648C32CC61166A31F2D970C0B901F8563321C366` |
| `build-manifest.json`（构建生成，仅列前四项） | 644 | `6D38A453914A43E5F276196BEF95DD799C9A0FA86AB911E80973F06CD9A2D71E` |
| `README.md`（工作树复制到模块） | 13225 | `C41EF7329B584442F343B75B8EF3D2FAFE6BBD52D116439A427CFF3C2537D311` |

原生 DLL 与 v0.2.4 字节完全相同（未改原生层）；托管 DLL 由 26624 字节变为 30720 字节。

部署：复制前确认无 Bannerlord/启动器进程运行；将旧模块目录（12 个文件，296550 字节，含 5 个旧日志）完整备份到 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.5-skill-cap-20261221\FreeBattleSize`；随后把 staging 的 `SubModule.xml`、`config.txt`、`build-manifest.json` 与两个 DLL，以及工作树 `FreeBattleSize\README.md` 复制覆盖到 `D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\FreeBattleSize`；重写 `install-manifest.json`（四项绝对路径/字节/SHA-256）；`logs/` 保留未动（其 `runtime.log` 末尾仍是 2026-12-21T10:49Z 的 v0.2.3/v0.2.4 会话记录，未含 v0.2.5 启动）。部署后的 `config.txt` 仍为 `enabled=true`、`target_battle_size=1500`、`player_skill_cap_enabled=true`。

## 6. 未验证与边界（必须随结果一起看）

- **尚未实机验证**：v0.2.5 部署后游戏未启动。以下均待用户实测：`runtime.log` 是否出现新的 `SKILL_CAP_PATCH_OK ... method=HeroDeveloper.GetFocusFactor` 与三条 `SKILL_CAP_UI_PATCH_OK`，且之后（例如衣谷守卫执行后）未被摘除；技能面板上限是否显示 1024，超限提示与学习率是否与玩法一致；超过 330 后实际能否继续获得经验并升级（升级还受经验曲线与每个技能的 1023 级引擎上限约束）；关闭开关后是否立即恢复原版。
- **守卫范围基于当前反编译源码**：若未来衣谷更新把 `HeroDeveloper`、`SkillVM`、`CampaignUIHelper` 或其被补丁方法纳入保护、或衣谷自身开始补丁 `GetFocusFactor`，本方案可能失效或被摘除；届时以日志与衣谷 ModConflict 日志为准。本模组未修改衣谷任何文件，也未阻止守卫运行。
- **不是直接加技能**：只让超限后的学习率回到“在上限处”的取值；属性/专注、经验曲线、每级所需 XP 与衣谷的星座/氏族系数仍按模型计算，升级速度不保证变快；游戏内“330”来自模型动态计算（用户实机显示值），不是引擎常量，所以门槛会随属性/专注变化。
- **>1024 回退原版**：`RateSkillValue` 在 `v > 1024` 时返回原值，原版公式在技能表之外不保证继续有正值；也就是本补丁最高只覆盖到 1024。原版 `GetSkillLevelChange` 只循环到 1023。
- **已知副作用**：衣谷若在训练/要塞等流程中以 `HeroDeveloper.GetFocusFactor(skill) < 0.1f` 之类判断“已经学不动”来发放额外突破/训练机会，超限后因返回值恢复为正值，这类事件不再触发（这是为了解除超限惩罚的必然结果）。
- **UI 同步仅覆盖原版角色技能面板的上述三类调用**：其它直接读取 `GetFocusFactor` 或另行计算学习率的衣谷界面/逻辑不在本补丁范围；`CampaignUIHelper` 的两个 tooltip 钩子失败不失衡玩法（单独 fail-soft）。
- **离线测试局限**：无真实 `Campaign.Current`/英雄/VM，不能替代运行验证；`GetFocusFactor` 的绑定依据原版参数名 `skill` 与反编译签名，若游戏版本变化需重测。Harmony postfix 以 `__result` 覆盖返回值，若另有模组也 patch 同一方法，执行顺序（Harmony 按优先级/加载顺序）可能影响最终数值。
- 回退：将备份目录整体复制回 `Modules\FreeBattleSize`（或从提交 `3a830b5` 重新构建 v0.2.4 并部署）即可恢复旧版；部署回退前先确认游戏已退出，以免占用 DLL。

## 7. 用户验收建议

1. 完全退出当前游戏，再经启动器进入存档（让 v0.2.5 模块重新加载）。
2. 查看 `Modules\FreeBattleSize\logs\runtime.log` 末尾应出现：`SUBMODULE_LOAD version=free-battle-size/0.2.5-skill-cap ... skill_cap_enabled=True`、`SKILL_CAP_PATCH_OK harmony=freebattlesize.experimental.v0 method=HeroDeveloper.GetFocusFactor max=1024 scope=main-hero-only enabled=True`、三条 `SKILL_CAP_UI_PATCH_OK target=...`。若出现 `SKILL_CAP_PATCH_FAILED` 或 `SKILL_CAP_UI_PATCH_FAILED` 请把该行及上下文发回。
3. 打开角色技能面板看已到 330 的技能：上限应显示为 1024（不再是 330），学习率不应因超限被罚到 0；随后用该技能打一场战斗或训练，确认经验继续增长并升级。
4. 可选：在 MCM 设置里临时关闭再开启 `突破玩家技能上限`，确认无需重启即时生效；若出现异常，把最新日志与该存档的复现步骤发回。

## 8. 实机反馈（追加，2026-12-21 晚；v0.2.5 首次实机）

用户反馈：“刚刚打完仗了，玩起来正常”。随后只读检查安装目录 `Modules\FreeBattleSize\logs\runtime.log`（最后写入 2026-12-21 19:22:33 本地时间；UTC 记录如下）与 `config.txt`：

- 加载：`2026-12-21T11:14:21.163Z SUBMODULE_LOAD version=free-battle-size/0.2.5-skill-cap pid=8632 enabled=True target=2000 skill_cap_enabled=True mode=native-core-pending`；`11:14:21.168Z SKILL_CAP_PATCH_OK harmony=freebattlesize.experimental.v0 method=HeroDeveloper.GetFocusFactor max=1024 scope=main-hero-only enabled=True`；`11:14:21.171Z/173Z/174Z` 三条 `SKILL_CAP_UI_PATCH_OK target=SkillVM.RefreshWithCurrentValues` / `CampaignUIHelper.GetLearningRateTooltip` / `CampaignUIHelper.GetLearningLimitTooltip`。
- 原生层与就绪：`11:14:26.464Z NATIVE_LOADED ... abi=1 patch_count=1702 native_capacity=8160`；`11:14:26.468Z NATIVE_INSTALL rc=0 patch_count=1702 native_capacity=8160 failed_index=-1 failed_stage=0`；`11:14:26.469Z GAME_READY enabled=True patched=True native_installed=True target=2000 skill_cap_enabled=True skill_cap_patched=True skill_cap_limit=1024`。
- MCM 目标人数实机生效：`11:15:05.391Z` 至 `11:15:06.833Z` 之间多次 `CONFIG_UI_SET old=.. requested=.. applied=.. persisted=true path=...\FreeBattleSize\config.txt next_battle=true`（用户拖动设置，最终 `old=3970 requested=4000 applied=4000 persisted=true`）。`config.txt` 现为 `enabled=true`、`target_battle_size=4000`、`player_skill_cap_enabled=true`。本次会话无 `SKILL_CAP_UI_SET` 行（未切换技能开关）。
- 野战：`11:15:16.253Z MISSION_TICK ticks=1 ... configured_target=4000 mission_mode=Deployment is_field_battle=True is_naval_battle=False`；整场 11964 ticks；`11:22:33.864Z MISSION_FINISH reason=end-internal ticks=11964 elapsed=374.154 created_humans=5637 created_mounts=1191 agents=1806 max_agents=4857 humans=1596 max_humans=4000 mounts=210 max_mounts=857 others=0 active_humans=1596 vanilla_agent_limit=8160 managed_troop_ceiling=4080 configured_target=4000 mission_mode=Battle is_field_battle=True is_naval_battle=False mission_ended=True patch_kept_for_next_battle=true`。整场日志（426 条 MISSION_TICK 中实际 11964 ticks 的采样行 + 其它事件）无任何 `SKILL_CAP_PATCH_FAILED` / `SKILL_CAP_UI_PATCH_FAILED` / `SKILL_CAP_*ERROR` / `CONFIG_UI_SET_FAILED`。
- 结论（截至本节）：v0.2.5 在真实游戏会话中成功加载并安装 1 个玩法 postfix + 3 个 UI postfix；原生容量层 1702 条补丁正常安装；MCM 目标人数从 2000 经界面改到 4000 原子持久化并在未重启的下一场野战以 `configured_target=4000` 生效；该场达到 `max_humans=4000`、`max_agents=4857`（`created_humans=5637` 被纪律性上限截到 4000），约 374 秒后正常结束（`end-internal`），返回大地图后未出现卸载异常；用户反馈玩法正常。这是目前最高人数档位的一场实机野战（此前最高记录为 v0.2.2 的 2000 档两场短场次），4000 档仅此一场，长时/多次稳定性仍未知。
- 仍未直接确认：运行中衣谷守卫执行后四个钩子是否仍全部保留（无守卫日志/运行时检查）；技能面板上限是否显示 1024 及超限后的学习率数值（无截图）；某个 330 技能是否实际继续获得经验并升级（本模组日志不记录技能值；用户“玩起来正常”是体验反馈，非数值证据）；技能开关的实机切换效果。`runtime.log` 目前未含 `SUBMODULE_UNLOADED` 行（游戏会话可能仍打开）。

只读检查中未修改游戏文件或配置；本次仅追加本文档与模块 README 说明。
追加说明：本次把更新后的模块 README（加入实机反馈）同步复制到安装目录；更新后 README.md 为 14716 字节，SHA-256 `CE50D69A4A263441283C50E6166A5249C41EDF10FF214F3AD3289EF37F210423`。第 5 节表中的 README 哈希是首次部署时（实机反馈记录之前）的值。重新运行离线套件仍为 `RESULT passed=145 failed=0`（exit 0）。
