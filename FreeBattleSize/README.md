# FreeBattleSize 0.1（实验性托管层构建）

这是《骑马与砍杀2：霸主》v1.4.8.119303 的进程内模组。它通过 Harmony 调整**托管层**的战场人数请求，不发散原生字节、不改游戏 DLL、不改启动器、不写存档。

> **重要：实验性，不是已通过安全门槛的正式版。** Task 1 的证据确认原生 Agent 表仍以 2040 为边界，仅提高托管层容量读数没有得到完整扩容证明。因此本构建只把托管层请求提高到用户指定值，保留原生 getter 原样，并输出诊断日志供实测判断。目标越高、骑兵越多，实际 Agent（人 + 坐骑）越可能接近或超过 2040。

## 已安装后的使用

1. 启动器里启用 `FreeBattleSize`（它依赖 `Bannerlord.Harmony`，该模块需同时启用）。
2. 默认请求双方合计 1500 人。进入玩家野战即可生效；设置不写回游戏配置。
3. 查看 `<游戏目录>/Modules/FreeBattleSize/logs/runtime.log`：`PATCH_OK` 表示模组已加载；`MISSION_TICK` 中的 `humans`、`mounts`、`agents`、`max_agents` 是实测值；`MISSION_FINISH` 表示战斗正常离开；出现 `CAPACITY_WARNING` 表示已超过观测到的原生 2040 边界，应降低目标。

## 调整配置

编辑 `Modules/FreeBattleSize/config.txt`，重启游戏生效：

```ini
enabled=true
target_battle_size=1500
```

- `target_battle_size` 允许 200..1500，越界会被夹到范围内。默认 1500 是首个实测候选；若实机出现生成异常、卡死或崩溃，请依次尝试 1400 → 1300 → 1200 → 1100，并回传 `logs/runtime.log` 和游戏 `rgl_log`。
- `enabled=false` 可随时停用全部补丁，也可直接在启动器禁用本模组。
- 当前只承诺调整玩家**野战**的托管层请求；攻城/守城/出城迎击的 `_battleSize` 来源不同，本构建没有提高它们。
- 不要同时启用 `Limitless` 等修改 Agent 容量的模组。

## 从源码重建

```powershell
pwsh -File FreeBattleSize/build.ps1
pwsh -File FreeBattleSize/install.ps1
```

构建使用 Windows 内置 C# 编译器与已安装的游戏/Harmony 程序集；产物在 `FreeBattleSize/artifacts/FreeBattleSize/` 并带 SHA-256 清单。安装脚本拒绝覆盖已有安装。
