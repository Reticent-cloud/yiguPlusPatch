# FreeBattleSize v0.2.4 玩家技能上限：离线契约测试与部署记录

日期：2026-12-21（Asia/Hong_Kong）。版本：`free-battle-size/0.2.4-skill-cap`。性质：**离线验证并已部署到游戏模块目录，尚未游戏内实测**。操作者：Root 在本机完成实现、离线测试、构建与文件部署；未自行启动游戏、未触碰玩家存档。

## 需求与选型

用户需求（2026-12-21）："再加一个突破玩家330技能上限的功能，现在封顶330，我希望到了330依然能获得经验给技能升级"。

经确认的规格：

- 新上限取引擎技能表硬上限 **1024**（`Engine.MaxSkillLevels` = 1024；实际最高可升到 **1023 级**，见下）。
- 仅对 **玩家主角** 生效；同伴与 AI 保持原版权限。
- 提供独立的 MCM 开关（分组"技能上限"），**默认开启**；写盘失败或补丁安装失败时保持/退回原版行为，不影响战斗人数功能。
- 与 `target_battle_size` 使用同一份 `config.txt` 原子写盘机制，互不破坏。

## 机制依据（ILSpy 反编译 1.3.15 与安装的原生程序集）

- `DefaultCharacterDevelopmentModel.CalculateLearningLimit(characterAttributes, focus, skill, includeDescriptions)` 的基础学习上限公式为 `(属性值 - 1) * 10 + 专注点 * 30`（属性上限 10、专注 5 → 原版基础约 240）；衣谷整合包改动了相关数值使实际封顶在 330。不同技能/天赋对返回值有 AddFactor 修正，因此补丁作用于**最终结果**而不是只改公式里的常量。
- `CalculateLearningRate(...)` 在 `skillValue > Round(CalculateLearningLimit(...))` 时加入 `-1 - 0.1 * (skillValue - limit)` 的因子，超过学习上限后经验增长归零——这正是 330 后拿不到经验的原因。
- `Engine.MaxSkillLevels = 1024`；`DefaultCharacterDevelopmentModel._xpRequiredForSkillLevel` 长度为 1024；`GetSkillLevelChange` 循环 `for (i = 0; i < 1024 - skillValue; i++) { num2 = skillValue + i; if (num2 < 1023) { ... } }` → 经验足够时可升到 1023，1023 之后不再产生等级提升。
- `TKCharacterDevelopmentModel.CalculateLearningRate` 先调用基类 `DefaultCharacterDevelopmentModel.CalculateLearningRate(...)` 再乘以星座系数，未覆盖 `CalculateLearningLimit`；`Hero.CharacterAttributes` 每次返回同一 `_characterAttributes` 引用，因此用 `ReferenceEquals(characterAttributes, Hero.MainHero.CharacterAttributes)` 判定主申是可行的。
- `HeroDeveloper.GetFocusFactor` → `CalculateLearningRate`；`AddSkillXp` 累加 `skillXp` 后由 `GetSkillLevelChange` 提升技能等级。

## 实现要点

- 新增 `FreeBattleSize/src/SkillCapPatches.cs`（C# 5 语法，旧 csc 编译）：
  - `RuntimeState` 新增字段：`SkillCapLimit = 1024`、`SkillCapEnabled`（默认 true）、`SkillCapPatched`（默认 false）。
  - `CalculateLearningLimitPostfix(ref ExplainedNumber __result, IReadOnlyPropertyOwner<CharacterAttribute> characterAttributes)`：仅在 `RuntimeState.Enabled && SkillCapEnabled && SkillCapPatched`、`Campaign.Current != null`、`Hero.MainHero != null` 且属性容器就是主申的 `CharacterAttributes`（引用相等）时生效；内部 `try/catch` 记 `SKILL_CAP_PATCH_ERROR`，绝不抛出。
  - `RaiseLearningLimit(ref ExplainedNumber result, float limit, TextObject description)`：若 `result.ResultNumber < 1024` 则 `result.Add(1024 - ResultNumber, "FreeBattleSize 技能上限")`；已高于 1024 的值不降低（纯数值助手，便于离线测试）。
  - `TryInstall(Harmony harmony)`：钉住方法签名 `CalculateLearningLimit(IReadOnlyPropertyOwner<CharacterAttribute>, int, SkillObject, bool)`；找不到方法时置 `SkillCapPatched=false` 并记 `SKILL_CAP_PATCH_FAILED reason=method-not-found`；找到后打 postfix 并记 `SKILL_CAP_PATCH_OK harmony=<id> method=DefaultCharacterDevelopmentModel.CalculateLearningLimit max=1024 scope=main-hero-only enabled=<bool>`；异常路径同样保持 `SkillCapPatched=false` 并记 `SKILL_CAP_PATCH_FAILED`。
  - 只修改返回值对象，不写存档、不改磁盘上的游戏程序集。
- `FreeBattleSize/src/FreeBattleSizeSubModule.cs`：
  - 版本号升为 `free-battle-size/0.2.4-skill-cap`；`LoadConfig()` 重置技能状态并解析可选键 `player_skill_cap_enabled`（缺失时用默认 true）；`SUBMODULE_LOAD`、`GAME_READY`、`OnSubModuleUnloaded` 日志带技能字段。
  - 在战斗补丁安装之后独立调用 `SkillCapPatches.TryInstall(_harmony)`；失败只影响技能功能；卸载时 `UnpatchAll` 后置 `SkillCapPatched=false`。
  - 新增 `TryApplyUiSkillCap(bool requested, out bool applied)`：加锁 → 模块根不可用则拒绝写盘并保持旧值（`SKILL_CAP_UI_SET_REJECTED`）→ 通过 `WriteConfigAtomic` 仅改写 `player_skill_cap_enabled` 行 → 成功后发布运行时值并记 `SKILL_CAP_UI_SET ... persisted=true next_skill_gain=true`；失败回滚内存并记 `SKILL_CAP_UI_SET_FAILED ... persisted=false error=...`。与 `TryApplyUiTarget` 共用 `WriteConfigAtomic`/`UpdateConfigText`，互不破坏对方的键。
  - `DefaultConfigText()` 与 `UpdateConfigText()` 支持缺失键追加、保留原换行（CRLF/LF/无尾换行）与注释。
- `FreeBattleSize/src/FbsMcmSettings.cs`：新增 `[SettingPropertyBool("突破玩家技能上限", Order=1, RequireRestart=false, HintText=...)] [SettingPropertyGroup("技能上限", GroupOrder=1)]` 属性 `PlayerSkillCapEnabled`，setter 调 `TryApplyUiSkillCap`，仅在值变更或被拒绝后 `OnPropertyChanged`；`ReconcilePlayerSkillCapFromRuntime(bool)` 供 `McmOptionHost.ReconcileFromRuntime` 只读对齐；`MCM_SETTINGS_READY`/`MCM_SETTINGS_NOT_READY` 日志增加 `skill_cap=` 字段。Hint 说明：仅玩家主角、上限提到 1024（可升到 1023 级）、330 后仍可获经验升级、关闭立即恢复原版、同伴与 AI 不受影响、修改写回 `config.txt`、无需重启。
- `FreeBattleSize/build.ps1`：增加引用 `TaleWorlds.CampaignSystem.dll`、`TaleWorlds.Localization.dll`、`TaleWorlds.ObjectSystem.dll`，源文件增加 `src\SkillCapPatches.cs`。
- `FreeBattleSize/module/SubModule.xml` 版本 v0.2.4；`FreeBattleSize/module/config.txt` 为 0.2.4 注释头，追加两行技能说明注释和 `player_skill_cap_enabled=true`（仍保留 `enabled=true`、`target_battle_size=2000`）。
- `FreeBattleSize/README.md` 已更新到 v0.2.4（功能状态、MCM 两组选项、手动 `config.txt` 键、日志标签、已知边界、构建与离线测试命令及 Windows PowerShell 5.1/BOM 说明）。

## 离线契约测试

测试脚本 `FreeBattleSize/tests/Test-McmSettings.ps1` 已从 v0.2.3 的 53 项扩充为 **108 项**，全部在临时副本上反射执行 staging 真实构建产物，不启动游戏、不改已安装模块或玩家存档。

命令（在仓库根执行）：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '.\FreeBattleSize\tests\Test-McmSettings.ps1' `
  -ArtifactsDir 'D:\dsh-work\FreeBattleSize-research\build-v0.2.4-skill-cap' `
  -McmDll 'D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll'
```

结果：`RESULT passed=108 failed=0 testRoot=C:\Users\Admin\AppData\Local\Temp\fbs-mcm-offline-b82fbb8515e54d72b695f7fecde41bbe`，exit 0。原始测试输出（110 行）见 `docs/superpowers/evidence/free-battle-size/raw/v0.2.4-offline-tests.log`。

覆盖分组（均为对编译产物真实代码的反射调用，非另写模拟）：

1. 程序集与版本：`RuntimeState.Version` 为 `free-battle-size/0.2.4-skill-cap`；`SkillCapLimit=1024`；`SkillCapEnabled` 默认 true、`SkillCapPatched` 默认 false；新设置对象读出默认 true；发布 `config.txt` 含 `player_skill_cap_enabled=true`。
2. MCM 元数据：`PlayerSkillCapEnabled` 为 bool 属性且恰有一个 `SettingPropertyBoolAttribute`；标签、分组、`RequireRestart=false`、提示文本覆盖上限/仅主角/持久化/重启策略。
3. 持久化与原子性：技能开关 false/true 往返只改目标值，注释、`enabled`、`target_battle_size`、换行逐字节保留；写到 false 后重读为 false 且 `target_battle_size` 不变；往返回 true 后发布默认文件字节完全一致；成功后无 `.tmp/.bak` 等残留；成功日志字段 old/new/persisted/path 完整。
4. 失败与拒绝路径：持有 `config.txt` 读锁时切换技能开关失败——绑定属性、运行时值、磁盘字节均保持 true，无残留文件，日志 `SKILL_CAP_UI_SET_FAILED ... persisted=false`；`ModuleRoot` 不可用时请求被拒、运行时保持 true、日志 `SKILL_CAP_UI_SET_REJECTED`、不触盘。
5. 缺键与新建：`ToSettings()` 返回的默认配置含 `player_skill_cap_enabled=true`；运行时当前 `config.txt` 缺失该键时保存会按原换行风格追加一行小写键且保留 `target_battle_size`；冷启动读取新配置可正确回位。
6. 多行与边界：重复/带空格的多个技能键全部被替换且其他字节保留；CRLF、LF、无末尾换行三种风格均正确往返；`ReconcilePlayerSkillCapFromRuntime` 只改内存/通知不写盘。
7. 补丁契约：构建产物中存在 `SkillCapPatches` 类型，`CalculateLearningLimitPostfix` 签名为 `(ref ExplainedNumber, IReadOnlyPropertyOwner<CharacterAttribute>)`；用真实 `ExplainedNumber(330.4)` 经 `RaiseLearningLimit` 提升到 1024；1200 不被降低；未打补丁时 postfix 保持原值；在真实的 Harmony 2.4.2 上 `TryInstall` 返回 true，`PatchProcessor.GetPatchInfo(DefaultCharacterDevelopmentModel.CalculateLearningLimit)` 中恰有 1 个该 Harmony 实例的 postfix 且方法正确；`Campaign.Current` 不可用时已安装 postfix 原样返回不抛错。
8. 原 v0.2.3 的 53 项断言全部保留（版本号/注释头预期同步更新到 0.2.4）。

调试记录（属工具/测试脚本坑，不涉及产品实现弱化）：

- 构建 csc 为旧编译器（C# 5），不支持 `nameof`/字符串插值；补充引用 `TaleWorlds.ObjectSystem.dll` 后才解析 `MBObjectBase` 基类。
- Harmony 2.4.2 在 pwsh 7（.NET CoreCLR）上抛 `System.PlatformNotSupportedException: CoreCLR version ... is not supported`，所以**完整套件必须用 Windows PowerShell 5.1（.NET Framework 4.8）运行**；脚本保存为 UTF-8 with BOM，否则 WinPS 5.1 会按 ANSI 误读中文断言字符串。
- 扩充断言并同步版本/注释头预期后，最终一次运行 108/108 通过，原始日志见上。

## 构建与部署

构建命令 `pwsh -NoProfile -File '.\FreeBattleSize\build.ps1' -OutputDir 'D:\dsh-work\FreeBattleSize-research\build-v0.2.4-skill-cap'`，exit 0。最终 staging 与部署后游戏模块文件的 SHA-256 与字节数（逐项回读一致；`build-manifest.json` 与 `README.md` 也逐字节一致）：

| 文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml` | 991 | `652133F8F1C5844B7A776220B34B1A3B4A9D249BD4859C593F9906EFA4220E2D` |
| `config.txt` | 518 | `4B4DAAC284377530689BC475BEECE8E4B1B4F4AF514E4C288E72400F775F4F69` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 26624 | `C65CF26179091E54B6F2DE776475A8C50F36F56FB43408FF42813ECD7A7944D5` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll` | 105255 | `3716F4CC3DFCC5BF66970262ACB26CCD7A3BBE8055123D2CE5CB48E42212B352` |

部署：先确认无 Bannerlord 进程在运行，再整体备份旧 v0.2.3 模块目录（含 5 个日志共 12 个文件）到 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.4-skill-cap-20261221\FreeBattleSize`（备份 DLL SHA-256 与 v0.2.3 记录一致）；然后复制 staging 的 `SubModule.xml`、`config.txt`、`build-manifest.json`、`README.md` 与两个 DLL 覆盖 `D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\FreeBattleSize`，重写该目录 `install-manifest.json`（四文件绝对路径/字节/SHA-256），`logs/` 未动（`runtime.log` 仍是上一次 v0.2.3 用户会话的日志）。发布 `config.txt` 为 `enabled=true`、`target_battle_size=2000`、`player_skill_cap_enabled=true`。

## 未验证与边界

- **尚未实机验证**：330 后是否实际继续获得经验、是否突破到 330 以上并升级；MCM 设置页是否显示"技能上限"分组与开关、点击/写盘失败时 UI 表现；与衣谷三国或其它修改技能公式的 mod 是否冲突；与旧存档的兼容性未做长测（补丁只改运行时返回值，不写存档结构）。
- 100% 依赖对 `DefaultCharacterDevelopmentModel.CalculateLearningLimit` 该签名前缀/后缀 patch 成功；若运行时签名不匹配会记录 `SKILL_CAP_PATCH_FAILED` 并保持原版行为（离线已确认当前安装版本签名匹配且 Harmony 能安装，但游戏内加载顺序/其它 mod 再 patch 同一方法后的组合效果未验证）。
- 最高实际可升到 1023 级是 IL 静态结论，未实机跑到；每级所需经验随等级上升，不保证可快速升满。
- v0.2.3 的 MCM 目标人数选项同样尚未实机确认；v0.2.4 部署已包含它，需用户一并确认。

## 用户验证建议

启动游戏载入存档后可直接开打或训练：在技能 330 附近观察战斗/训练结算后对应技能是否继续获得经验与升级（重点看武器/弓箭等已练到 330 的技能）。之后可在 MCM 设置中查看"技能上限"分组并切换"突破玩家技能上限"；也可直接编辑模块目录 `config.txt` 中的 `player_skill_cap_enabled=false` 后重启游戏恢复原版上限。

建议回传模块目录 `logs/runtime.log` 末尾若干行，重点搜索：`SUBMODULE_LOAD` 中的 `skill_cap_enabled=True`、`MCM_SETTINGS_READY` 中的 `skill_cap=True`、`SKILL_CAP_PATCH_OK ... max=1024`（若无此成功行而出现 `SKILL_CAP_PATCH_FAILED`，请把该行及上下文发回）；切换 MCM 开关后对应出现 `SKILL_CAP_UI_SET ... persisted=true` 或 `SKILL_CAP_UI_SET_FAILED ... persisted=false`。

## 后续（2026-12-21 晚）

v0.2.4 的 `DefaultCharacterDevelopmentModel.CalculateLearningLimit` postfix 在衣谷三国环境下会被 `HarmonyTargetGuard` 当作外部模组补丁摘除，游戏内仍封顶 330。v0.2.5 已改为挂在衣谷守卫不保护的 `HeroDeveloper.GetFocusFactor` 与角色面板/提示视图层（不再触碰任何 GameModel），并通过 145 项离线测试、已部署；游戏内效果待用户实机验证。详见 [07-skill-cap-v0.2.5-unprotected-hooks-offline-tests-and-deployment.md](07-skill-cap-v0.2.5-unprotected-hooks-offline-tests-and-deployment.md)。