# FreeBattleSize v0.2.2 原生容量层：2000 档两场野战

日期：2026-12-21（Asia/Hong_Kong）。游戏：Mount & Blade II: Bannerlord v1.4.8.119303 + 衣谷三国整合包。版本：`free-battle-size/0.2.2-native-core`（与 `03-native-core-v0.2.2-3000-agent-regression.md` 同一构建）。操作者：用户自行启动、进入并结束游戏；Root 仅只读部署模块日志与配置文件，未启动或操控游戏、未碰存档。

## 结论

**v0.2.2 在 `target_battle_size=2000` 下由用户实机完成两场野战。** 两场都在 `MISSION_TICK` 中同时存在 2000 名人类士兵（高于原版 1000 士兵上限，也高于前档 1500），第一场同时生成 2000 名人类 + 2000 坐骑 = 4000 个活动 agent，第二场 2000 名人类 + 550 坐骑 = 2550 个活动 agent；两场都进入 `mission_mode=Battle`、以 `MISSION_FINISH reason=end-internal` 结束并返回主菜单，随后 `SUBMODULE_UNLOADED patched=True`。至此 1500 与 2000 两档均有实机证据；更高档（3000/4000）仍未实机验证。

## 证据来源

完整会话快照：[`raw/v0.2.2-2000-tier-two-field-battles.log`](raw/v0.2.2-2000-tier-two-field-battles.log)，129932 字节，SHA-256 `D5EA59A59EAA52442D6D746757F58A5F33CCCC3522A8640641696AA1E7515569`。它与用户退出后部署模块 `logs/runtime.log` 逐字节一致，未改动；保留 v0.2.1 1500 两场、v0.2.2 1500 两场的历史日志在前，本篇只取其中 `target=2000` 的第三段（PID 47016）。

## 实测

| 项目 | 实测 |
|---|---|
| 启动 | `09:18:07.271Z SUBMODULE_LOAD version=free-battle-size/0.2.2-native-core pid=47016 enabled=True target=2000 mode=native-core-pending` |
| 原生安装 | `09:18:12.809Z NATIVE_LOADED ... abi=1 patch_count=1702 native_capacity=8160`；`09:18:12.813Z NATIVE_INSTALL rc=0 patch_count=1702 native_capacity=8160 failed_index=-1 failed_stage=0`；`GAME_READY enabled=True patched=True native_installed=True target=2000` |
| 第一场开始 | `09:26:40.062Z MISSION_EARLY_START target=2000` |
| 第一场峰值 | `09:26:43.554Z MISSION_TICK ticks=2 elapsed=0.072 agents=4000 max_agents=4000 humans=2000 max_humans=2000 mounts=2000 max_mounts=2000 active_humans=2000 ... mission_mode=Deployment` |
| 第一场结束 | `09:27:00.215Z MISSION_FINISH reason=end-internal ticks=930 elapsed=14.971 created_humans=2000 created_mounts=2000 agents=4000 max_agents=4000 humans=2000 max_humans=2000 mounts=2000 max_mounts=2000 others=0 active_humans=2000 vanilla_agent_limit=8160 managed_troop_ceiling=4080 configured_target=2000 mission_mode=Battle is_field_battle=True is_naval_battle=False mission_ended=True patch_kept_for_next_battle=true` |
| 第一场后 | `09:27:01.724Z GAME_READY enabled=True patched=True native_installed=True target=2000` |
| 第二场（同进程） | `09:27:48.037Z MISSION_EARLY_START target=2000`；战斗阶段多次采样 2550 agent（如 `09:28:05.022Z MISSION_TICK ticks=1181 elapsed=11.113 agents=2550 max_agents=2550 humans=2000 max_humans=2000 mounts=550 max_mounts=550 ... configured_target=2000 mission_mode=Battle`） |
| 第二场结束 | `09:28:08.402Z MISSION_FINISH reason=end-internal ticks=1219 elapsed=11.778 created_humans=2000 created_mounts=550 agents=2550 max_agents=2550 humans=2000 max_humans=2000 mounts=550 max_mounts=550 others=0 active_humans=2000 vanilla_agent_limit=8160 managed_troop_ceiling=4080 configured_target=2000 mission_mode=Battle is_field_battle=True is_naval_battle=False mission_ended=True patch_kept_for_next_battle=true` |
| 返回与卸载 | `09:28:10.486Z GAME_READY enabled=True patched=True native_installed=True target=2000`；`09:28:15.100Z SUBMODULE_UNLOADED patched=True` |

日志行中 `max_agents` 是随同 `max_humans`/`max_mounts` 的峰值字段，两场峰值分别为 4000 与 2550；活动 agent 总数 4000 高于原版 2040 agent 槽位，也高于 1500 档实测的 3000。表中 `...` 为省略的重复字段，完整行见原始日志。

## 边界

- 两场分别约 15.0 秒 / 930 ticks 与 11.8 秒 / 1219 ticks，是短回归；证明 2000 士兵与相应坐骑能同场创建、部署、进入战斗并正常结束，不构成长时间稳定性或性能结论。
- v0.2.2 仍缺少原版 patcher 的线程挂起屏障与完整回退，属实验版；首次部署曾出现的问题见更早证据，此处不重述。
- 3000、4000 档未实机验证；v0.2.3 只增加了 MCM 设置页与 config.txt 原子写回，其原生容量层与 v0.2.2 相同，且 v0.2.3 的 MCM 功能仅通过离线契约测试，尚待游戏内实测。
- 安全回退仍是 v0.1.1（恢复原版 1000 上限行为）。

## 与 03 的关系

`03-native-core-v0.2.2-3000-agent-regression.md` 记录同一版本的 1500 档两场，其"更高档 2000/3000/4000 尚未验证"是当时状态。本篇补充其后同一版本串行进行的 2000 档两场；03 的正文不改写，仅在此交叉引用。
