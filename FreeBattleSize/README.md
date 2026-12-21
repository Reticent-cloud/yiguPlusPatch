# FreeBattleSize（原生容量实验分支）

《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包环境下的进程内实验模组。目标是在不改存档、不改启动器、不改磁盘上的游戏 DLL 的前提下，突破原版 1000 名士兵的战场人数限制。

> **当前状态：实验分支，不是正式发布版。**
> 0.2.1 原生容量层已在用户实机中两次完整通过 `target_battle_size=1500` 的野战：分别达到 1500 人 + 2 坐骑 / 1502 agent / 23184 ticks，以及 1500 人 + 469 坐骑 / 1969 agent / 15931 ticks，均正常结束战斗返回大地图。0.2.2 的渲染器内存池扩容也已在用户实机 `target_battle_size=1500` 回归中通过：同场生成 1500 人 + 1500 坐骑 / 3000 agent，运行 1057 ticks（约 10.4 秒）后 `MISSION_FINISH reason=end-internal`；同一进程随后又完成一场 1500 人 + 469 坐骑 / 1969 agent / 608 ticks（约 8.3 秒）的野战。随后在 `target_battle_size=2000` 下也完成两场野战：2000 人 + 2000 坐骑 / 4000 agent / 930 ticks（约 15.0 秒），以及 2000 人 + 550 坐骑 / 2550 agent / 1219 ticks（约 11.8 秒），均为 `MISSION_FINISH reason=end-internal`。**更高档位尚未实机验证；以上均为较短场次，不是长时稳定性验证。** 0.2.3 的 MCM 设置页面与 0.2.4 新增的玩家技能上限补丁目前都只通过离线测试，尚未经过游戏内实测。

## 版本与回退

- **0.1.1 安全回退**：保留在 git 提交 `985ae2d`。它只调整托管层请求并把上限保持在原版安全值 1000，不改原生字节。当前实验分支的原生层**不是** 0.1.1；若要回到 0.1.1，需要从该提交重新构建/部署，或在启动器禁用本模组并恢复旧构建。
- **0.2.1（已实机验证 1500 档）**：提交 `9d5d77a`。在游戏主菜单加载完整 1702 条原生补丁，将原生 agent 容量从 2040 提到 8160；托管层把野战请求设为 `target_battle_size`。补丁只存在于进程内存，退出即失效。
- **0.2.2（实验档，1500 回归已通过）**：提交 `fd0c7b8`。在 0.2.1 基础上增加三组渲染器内存池扩容，为更高 agent 数准备；已在 1500 档 3000 总 agent 的野战回归中通过。缺少原版 patcher 的线程挂起屏障与完整回退，暂不应视为稳定版。
- **0.2.3（设置界面，待实机验证）**：在 0.2.2 之上加入 MCMv5 全局设置页面，用于在游戏内修改目标战场人数；修改经临时文件 + `File.Replace` 原子写回 `Modules/FreeBattleSize/config.txt`，下一场野战生效，无需重启游戏（`enabled` 开关仍由手动编辑 config.txt 控制）。MCM 保持可选：未安装或未就绪时仍按 config.txt 工作。默认配置的 `target_battle_size=2000`。
- **0.2.4（技能上限 + MCM 设置，待实机验证）**：在 0.2.3 之上新增"技能上限 → 突破玩家技能上限"开关（默认开启）。只对**玩家主角**把原版学习上限提高到引擎技能表上限 1024：原版 `DefaultCharacterDevelopmentModel.CalculateLearningLimit` 的公式（(属性-1)×10 + 专注×30，属性上限 10、专注上限 5）最高只给到 240；衣谷三国提高属性后该动态上限可以是 330 等更高值，但都低于 1024。补丁通过 Harmony postfix 只修改主传播放的 `ExplainedNumber` 结果，让 `CalculateLearningRate` 不再因"超过学习上限"加负因子而归零，因此在 330 之后仍可获得技能经验并继续升级，最高升到引擎自身实际可达的 1023 级（技能表长度 1024，原版 `GetSkillLevelChange` 只到 1023）。同伴、领主与 AI 保持原版上限。关闭开关立即恢复原版学习上限；开关原子写回 `config.txt` 的 `player_skill_cap_enabled` 行，无需重启。若技能补丁安装失败只记录 `SKILL_CAP_PATCH_FAILED` 并退回原版行为，不影响战场人数功能；`enabled=false` 仍同时不安装任何补丁。**此功能尚未实机验证，需用户在自己的存档中确认 330 之后仍会涨经验升级。**

## 使用

1. 启动器启用 `Bannerlord.Harmony`、`Bannerlord.MBOptionScreen`（MCM v5）与 `FreeBattleSize`。不要同时启用 `Limitless` 等修改 Agent 容量的模组。
2. **游戏内修改（v0.2.3 起）**：在主菜单或游戏中打开 Mod Options（MCM），选择 **FreeBattleSize 战场人数**，可见两组选项：
   - **战场人数 → 目标战场人数**：可设 200–4000 的整数。确认后立即原子写回 `Modules/FreeBattleSize/config.txt` 的 `target_battle_size` 行（保留注释与其他项），**下一场野战生效，无需重启游戏**；已在进行的战斗不变。
   - **技能上限 → 突破玩家技能上限**：开/关。默认开启（`player_skill_cap_enabled=true`），只影响玩家主角的学习上限（提高到 1024），同伴与 AI 不变。切换后立即生效（关闭即恢复原版学习上限）并写回 `config.txt` 的同名行；技能补丁本身在载入时随模组安装一次，切换不需要重启。
   MCM 不另存 JSON/XML（`FormatType="none"`），config.txt 始终是唯一持久化来源，界面只是编辑这些值。写盘失败、模块目录不可用或数值越界被夹取时，会以 `CONFIG_UI_SET*` / `SKILL_CAP_UI_SET*` 日志记录，失败时保留旧值。
3. **手动编辑回退**：也可以直接编辑 `Modules/FreeBattleSize/config.txt`，保存后重启游戏生效：

   ```ini
   enabled=true
   target_battle_size=2000
   player_skill_cap_enabled=true
   ```

   `target_battle_size` 允许 200..4000，越界会被夹到范围；**1500 与 2000 档经过实机验证**（0.2.1 1500 两场、0.2.2 1500 两场短回归、0.2.2 2000 两场短场次），更高数值是实验档。`player_skill_cap_enabled=false` 回收玩家主角的技能上限提升（手动编辑后需重启游戏，因 `config.txt` 只在新子模块加载时读取一次）。`enabled=false` 会跳过原生补丁、战斗人数托管覆盖和技能上限补丁（此时 MCM 界面仍显示已加载的数值，但改它不会解除禁用）。

4. 主菜单出现后模块才安装原生补丁。日志位于 `Modules/FreeBattleSize/logs/runtime.log`：`NATIVE_INSTALL rc=0` 表示补丁与自检完成，`MISSION_TICK` 中的 `humans`、`mounts`、`agents`、`max_agents` 是实测值，`MISSION_FINISH` 表示战斗正常结束；日志在界面改人数时追加 `CONFIG_UI_SET old=.. requested=.. applied=.. persisted=true .. next_battle=true` 或 `CONFIG_UI_SET_FAILED old=.. requested=.. persisted=false error=..`；启动时 `MCM_SETTINGS_READY` / `MCM_SETTINGS_NOT_READY` / `MCM_SETTINGS_UNAVAILABLE` 记录 MCM 挂接状态。技能补丁的安装记录为 `SKILL_CAP_PATCH_OK harmony=.. method=DefaultCharacterDevelopmentModel.CalculateLearningLimit max=1024 scope=main-hero-only enabled=..` 或 `SKILL_CAP_PATCH_FAILED ...`；技能开关写入记录为 `SKILL_CAP_UI_SET old=.. requested=.. applied=.. persisted=true path=.. next_skill_gain=true` 或 `SKILL_CAP_UI_SET_FAILED ...` / `SKILL_CAP_UI_SET_REJECTED ...`。

## 已知边界

- 实验性原生补丁可能造成崩溃或未定义行为；高人数档请使用备份存档测试，出现异常先用任务管理器结束游戏并恢复已验证版本。
- 当前验证范围是玩家**野战**；攻城、守城、自定义战斗、多人、开启动画/尸体等其它原版 patcher 特性组合均未验证。
- 托管层的骑乘占位保护、槽预算与 UI 上限补丁尚未移植；v0.2.2 的内存池提交也缺少线程屏障与完整回退。
- v0.2.3 的 MCM 页面只在离线反射测试中验证（程序集引用、设置类发现属性、整数范围/默认值、原子替换与失败回退）；**游戏内菜单是否出现、改值后下一场是否生效、以及第三方 UI 行为仍需用户实机确认**。MCM 页面暴露目标人数与技能上限开关两项；`enabled` 不改。
- v0.2.4 的技能上限提升只在离线测试中验证（1024 常量、MCM 布尔选项元数据、真实 `ExplainedNumber` 的 330.4→1024 数值行为、Harmony 2.4.2 实际安装到 `DefaultCharacterDevelopmentModel.CalculateLearningLimit` 并在补丁表可见、关闭时补丁不修改结果、配置写回成功/失败/回退）；**游戏内是否真的在 330 后继续涨经验升级、会不会与衣谷三国或其它模型覆盖冲突，尚未实机验证**。静态依据是：衣谷三国的 `TKCharacterDevelopmentModel.CalculateLearningRate` 先调用基类实现再乘星座系数；它没有覆盖 `CalculateLearningLimit`。若其它模组覆盖了 `CalculateLearningLimit` 或改用不同的技能模型，本补丁可能不生效而退回原版。提升的是学习上限而非直接加技能值；每个技能的属性/专注上限、经验曲线与学习率公式仍由原版与衣谷三国的模型决定，升级速度不做保证；最高等级以原版技能表实际可达的 1023 为限。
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

测试脚本必须保存为 UTF-8 with BOM，否则 Windows PowerShell 会按本地代码页误读其中的中文 UI 字符串。
