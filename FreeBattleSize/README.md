# FreeBattleSize（原生容量实验分支）

《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包环境下的进程内实验模组。目标是在不改存档、不改启动器、不改磁盘上的游戏 DLL 的前提下，突破原版 1000 名士兵的战场人数限制。

> **当前状态：实验分支，不是正式发布版。**
> 0.2.1 原生容量层已在用户实机中两次完整通过 `target_battle_size=1500` 的野战：分别达到 1500 人 + 2 坐骑 / 1502 agent / 23184 ticks，以及 1500 人 + 469 坐骑 / 1969 agent / 15931 ticks，均正常结束战斗返回大地图。0.2.2 的渲染器内存池扩容也已在用户实机 `target_battle_size=1500` 回归中通过：同场生成 1500 人 + 1500 坐骑 / 3000 agent，进入 `mission_mode=Battle` 并运行 1057 ticks（约 10.4 秒），随后 `MISSION_FINISH reason=end-internal`、`GAME_READY patched=True`；同一进程随后又完成一场 1500 人 + 469 坐骑 / 1969 agent / 608 ticks（约 8.3 秒）的野战，返回主菜单后 `SUBMODULE_UNLOADED patched=True` 正常卸载。更高的 2000/3000/4000 档尚未实机验证；0.2.2 这两次是较短回归，不是长时稳定性验证。

## 版本与回退

- **0.1.1 安全回退**：保留在 git 提交 `985ae2d`。它只调整托管层请求并把上限保持在原版安全值 1000，不改原生字节。当前实验分支的原生层**不是** 0.1.1；若要回到 0.1.1，需要从该提交重新构建/部署，或在启动器禁用本模组并恢复旧构建。
- **0.2.1（已实机验证 1500 档）**：提交 `9d5d77a`。在游戏主菜单加载完整 1702 条原生补丁，将原生 agent 容量从 2040 提到 8160；托管层把野战请求设为 `target_battle_size`。补丁只存在于进程内存，退出即失效。
- **0.2.2（实验档，1500 回归已通过）**：提交 `fd0c7b8`。在 0.2.1 基础上增加三组渲染器内存池扩容，为更高 agent 数准备；已在 1500 档 3000 总 agent 的野战回归中通过。缺少原版 patcher 的线程挂起屏障与完整回退，暂不应视为稳定版。

## 使用

1. 启动器启用 `Bannerlord.Harmony` 与 `FreeBattleSize`。不要同时启用 `Limitless` 等修改 Agent 容量的模组。
2. 编辑 `Modules/FreeBattleSize/config.txt`，重启游戏生效：

   ```ini
   enabled=true
   target_battle_size=1500
   ```

   `target_battle_size` 允许 200..4000，越界会被夹到范围；**只有 1500 档经过实机完整验证**（0.2.1 两场、0.2.2 两场短回归含 3000-agent），更高数值是实验档。`enabled=false` 会跳过原生补丁和托管覆盖。

3. 主菜单出现后模块才安装原生补丁。日志位于 `Modules/FreeBattleSize/logs/runtime.log`：`NATIVE_INSTALL rc=0` 表示补丁与自检完成，`MISSION_TICK` 中的 `humans`、`mounts`、`agents`、`max_agents` 是实测值，`MISSION_FINISH` 表示战斗正常结束。

## 已知边界

- 实验性原生补丁可能造成崩溃或未定义行为；高人数档请使用备份存档测试，出现异常先用任务管理器结束游戏并恢复已验证版本。
- 当前验证范围是玩家**野战**；攻城、守城、自定义战斗、多人、开启动画/尸体等其它原版 patcher 特性组合均未验证。
- 托管层的骑乘占位保护、槽预算与 UI 上限补丁尚未移植；v0.2.2 的内存池提交也缺少线程屏障与完整回退。
- 不写存档、不改 `BannerlordConfig.txt`、不改启动器配置、不改官方模块文件。运行时仅修改本进程内存中的 `TaleWorlds.Native.dll` 代码/数据，并写入模块自己的 `logs/runtime.log`。

## 构建

```powershell
pwsh -File FreeBattleSize/build.ps1 -OutputDir <输出目录>
```

构建使用 Windows 内置 C# 编译器与已安装的游戏/Harmony 程序集，生成托管 `FreeBattleSize.dll`、原生 `FreeBattleSize.Native.dll`、模块清单、默认配置与 SHA-256 `build-manifest.json`。部署到游戏目录属于工作区外写入，应先备份并校验哈希。
