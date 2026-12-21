# FreeBattleSize 0.1.1（安全回退的实验性托管层构建）

这是《骑马与砍杀2：霸主》v1.4.8.119303 的进程内模组。它通过 Harmony 调整**托管层**的战场人数请求，不修改原生字节、不改游戏 DLL、不改启动器、不写存档。

> **重要：当前版本没有增加原生容量。** 0.1.0 把托管层请求提高到 1500，实机自定义战斗在部署 1000 名骑兵（1000 人 + 1000 坐骑，共 2000 个 Agent）时发生 `TaleWorlds.Native.dll` 访问冲突崩溃。因此 0.1.1 移除了对 `MaxNumberOfTroopsForMission` 的覆盖，并把可配置上限固定为原版最高的 1000 名士兵，默认也是 1000。

## 已安装后的使用

1. 启动器里启用 `FreeBattleSize`（它依赖 `Bannerlord.Harmony`，该模块需同时启用）。
2. 默认请求双方合计 1000 人。进入玩家野战即可生效；设置不写回游戏配置。
3. 查看 `<游戏目录>/Modules/FreeBattleSize/logs/runtime.log`：`PATCH_OK` 表示模组已加载；`MISSION_TICK` 中的 `humans`、`mounts`、`agents`、`max_agents` 是实测值；`MISSION_FINISH` 表示战斗正常离开。

## 调整配置

编辑 `Modules/FreeBattleSize/config.txt`，重启游戏生效：

```ini
enabled=true
target_battle_size=1000
```

- `target_battle_size` 允许 200..1000，越界会被夹到范围内；填 1500 会记录 `CONFIG_RANGE_CLAMP` 并按 1000 运行。
- `enabled=false` 可随时停用全部补丁，也可直接在启动器禁用本模组。
- 当前只调整玩家**野战**的托管层请求；攻城/守城/出城迎击的 `_battleSize` 来源不同，本构建没有提高它们。
- 不要同时启用 `Limitless` 等修改 Agent 容量的模组。

## 版本说明

- **0.1.1**：修复 0.1.0 自定义战斗部署时原生崩溃。只保留 `BannerlordConfig.GetRealBattleSize` 的前缀；不再覆盖 `DefaultBattleMissionAgentSpawnLogic.MaxNumberOfTroopsForMission`。有效范围回到原版安全上限 1000。
- **0.1.0**：首个实验构建；已证实可加载并在自定义战斗生成 Agent，但 1500 请求会越过原生 Agent 容量并崩溃，已弃用。

## 从源码重建

```powershell
pwsh -File FreeBattleSize/build.ps1
pwsh -File FreeBattleSize/install.ps1
```

构建使用 Windows 内置 C# 编译器与已安装的游戏/Harmony 程序集；产物在 `FreeBattleSize/artifacts/FreeBattleSize/` 并带 SHA-256 清单。安装脚本拒绝覆盖已有安装。
