# FreeBattleSize v0.2.2 原生容量层：1500 档 3000-agent 野战回归

日期：2026-12-21（Asia/Hong_Kong）。游戏：Mount & Blade II: Bannerlord v1.4.8.119303 + 衣谷三国整合包。版本：`free-battle-size/0.2.2-native-core`（git `fd0c7b8`）。操作者：用户自行启动、进入并结束游戏；Root 仅只读日志和模块文件，未启动或操控游戏。

## 结论

**v0.2.2 在 `target_battle_size=1500` 的两次野战回归中通过。** 首次实测同场生成 1500 名士兵与 1500 匹马（3000 个活动 agent），并进入真实战斗阶段。活动 agent 总数 3000 高于原版 2040 agent 槽位，验证了 v0.2.2 新增的三组渲染器池扩容能支撑超过原版总量与 v0.2.1 实测坐骑数的负载。同一进程随后又完成一场 1500 人 + 469 坐骑的野战并正常卸载退出，说明同一进程内可连续完成多个任务且补丁保持正常。

| 项目 | 实测 |
|---|---|
| 启动 PID | 47244 |
| 版本 | `free-battle-size/0.2.2-native-core` |
| 目标配置 | `target_battle_size=1500` |
| 原生安装 | `NATIVE_LOADED ... abi=1 patch_count=1702 native_capacity=8160`；`NATIVE_INSTALL rc=0 patch_count=1702 native_capacity=8160 failed_index=-1 failed_stage=0` |
| 人类士兵峰值 | 1500 |
| 坐骑峰值 | 1500 |
| Agent 总数峰值 | 3000 |
| 首次 3000 agent 采样 | tick 2，elapsed 0.072 s，`mission_mode=Deployment` |
| 战斗模式采样 | tick 749 elapsed 5.974 s、tick 1031 elapsed 10.004 s，`mission_mode=Battle`，均 3000 agents |
| 结束 | `MISSION_FINISH reason=end-internal ticks=1057 elapsed=10.432 ... patch_kept_for_next_battle=true` |
| 返回 | `GAME_READY enabled=True patched=True native_installed=True target=1500`，进程仍响应 |
| 第二次野战（同进程） | `09:13:59.004Z MISSION_EARLY_START target=1500`；`09:14:14.710Z MISSION_FINISH reason=end-internal ticks=608 elapsed=8.313 created_humans=1500 created_mounts=469 agents=1969 max_agents=1969 humans=1500 max_humans=1500 mounts=469 max_mounts=469 others=0 active_humans=1500 ... configured_target=1500 mission_mode=Battle ... patch_kept_for_next_battle=true`；`09:14:17.084Z GAME_READY ... patched=True native_installed=True target=1500`；`09:14:20.295Z SUBMODULE_UNLOADED patched=True` |

**边界：** 两次分别只持续约 10.4 秒 / 1057 ticks 与 8.3 秒 / 608 ticks，属短回归；它们验证了 3000 agent 的同场创建、渲染部署及战斗阶段运行、正常结束返回主菜单，以及同一进程内连续第二场与正常卸载，但不构成长时间稳定性或性能结论。更高档 2000/3000/4000 在本篇记录的 1500 回归当时尚未验证；其后同一版本的 2000 档两场实机记录另见 [`04-native-core-v0.2.2-2000-tier-two-field-battles.md`](04-native-core-v0.2.2-2000-tier-two-field-battles.md)（3000/4000 仍未验证）。v0.2.2 仍缺少原版 patcher 的线程挂起屏障与完整回退，是实验版；v0.2.1 的 142 秒两场完整野战仍是更长的稳定运行参照，v0.1.1 仍是 1000 上限安全回退。

## 原始日志

首次战斗结束后的快照：[`raw/v0.2.2-first-field-battle.log`](raw/v0.2.2-first-field-battle.log)，105339 字节，SHA-256 `0B3A9E454B2F2684E4F472030674A87B5BE17CA3DA0096B8F98FE0DF4CF7ACB1`。

会话最终完整快照（推荐引用）：[`raw/v0.2.2-full-session-two-field-battles.log`](raw/v0.2.2-full-session-two-field-battles.log)，111668 字节，SHA-256 `53F4C0C97C9E91002A4652C1F1D12B977E6BAE1B993E2CCD5474DBE2C5A3EAF0`，419 行。它是部署模块 `runtime.log` 在用户退出游戏后的完整未改副本；保留历史 v0.2.1 两场日志在前，v0.2.2 段包含恰好 1 次 `SUBMODULE_LOAD`、2 次 `MISSION_FINISH`、2 次 `GAME_READY` 与 1 次 `SUBMODULE_UNLOADED patched=True`。第一份快照保持原样不覆盖。

关键摘录：

```text
2026-12-21T09:10:43.934Z SUBMODULE_LOAD version=free-battle-size/0.2.2-native-core pid=47244 enabled=True target=1500 mode=native-core-pending
2026-12-21T09:10:50.420Z NATIVE_LOADED path=...\FreeBattleSize.Native.dll abi=1 patch_count=1702 native_capacity=8160
2026-12-21T09:10:50.424Z NATIVE_INSTALL rc=0 patch_count=1702 native_capacity=8160 failed_index=-1 failed_stage=0
2026-12-21T09:10:50.424Z GAME_READY enabled=True patched=True native_installed=True target=1500
2026-12-21T09:12:41.650Z MISSION_EARLY_START target=1500
2026-12-21T09:12:45.325Z MISSION_TICK ticks=2 elapsed=0.072 agents=3000 max_agents=3000 humans=1500 max_humans=1500 mounts=1500 max_mounts=1500 others=0 active_humans=1500 vanilla_agent_limit=8160 managed_troop_ceiling=4080 configured_target=1500 mission_mode=Deployment is_field_battle=True is_naval_battle=False mission_ended=False
2026-12-21T09:12:51.385Z MISSION_TICK ticks=749 elapsed=5.974 agents=3000 max_agents=3000 humans=1500 max_humans=1500 mounts=1500 max_mounts=1500 others=0 active_humans=1500 vanilla_agent_limit=8160 managed_troop_ceiling=4080 configured_target=1500 mission_mode=Battle is_field_battle=True is_naval_battle=False mission_ended=False
2026-12-21T09:12:55.412Z MISSION_TICK ticks=1031 elapsed=10.004 agents=3000 max_agents=3000 humans=1500 max_humans=1500 mounts=1500 max_mounts=1500 others=0 active_humans=1500 vanilla_agent_limit=8160 managed_troop_ceiling=4080 configured_target=1500 mission_mode=Battle is_field_battle=True is_naval_battle=False mission_ended=False
2026-12-21T09:12:57.277Z MISSION_FINISH reason=end-internal ticks=1057 elapsed=10.432 created_humans=1500 created_mounts=1500 agents=3000 max_agents=3000 humans=1500 max_humans=1500 mounts=1500 max_mounts=1500 others=0 active_humans=1500 vanilla_agent_limit=8160 managed_troop_ceiling=4080 configured_target=1500 mission_mode=Battle is_field_battle=True is_naval_battle=False mission_ended=True patch_kept_for_next_battle=true
2026-12-21T09:12:58.613Z GAME_READY enabled=True patched=True native_installed=True target=1500
```

## 部署记录与后续

- 部署前从 `build-v0.2.2` 复制四个模块文件到游戏模块目录并核对 SHA-256；与 v0.2.1 备份分别保管。部署结果在进度账本 `.superpowers/sdd/2026-12-21-free-battle-size/progress.md`。
- 本证据只覆盖 `target_battle_size=1500`；后续 2000 档以新进程实测的两场结果见 [`04-native-core-v0.2.2-2000-tier-two-field-battles.md`](04-native-core-v0.2.2-2000-tier-two-field-battles.md)。
