# FreeBattleSize v0.2.1 原生容量层：1500 档两次野战证据

日期：2026-12-21（Asia/Hong_Kong）。游戏：Mount & Blade II: Bannerlord v1.4.8.119303 + 衣谷三国整合包。版本：`free-battle-size/0.2.1-native-core`（git `9d5d77a`）。

## 结论

**1500 档通过。** 两次由用户启动并完成的野战均在真实任务中生成 1500 名士兵，并在大量坐骑下继续稳定运行，最终正常结束战斗返回大地图后退出。这里的证据来自用户实际运行留下的原始日志，不是 agent 自己启动或操控游戏；agent 只读收集日志。

| 运行 | 进程 PID | 人类士兵峰值 | 坐骑峰值 | Agent 总数峰值 | 持续时间 | 结束 |
|---|---:|---:|---:|---:|---|---|
| 第一次 | 42624 | 1500 | 2 | 1502 | 23184 ticks / 123.617 s | `MISSION_FINISH reason=end-internal` → `GAME_READY` → `SUBMODULE_UNLOADED` |
| 第二次 | 42224 | 1500 | 469 | 1969 | 15931 ticks / 142.037 s | 同上 |

两次均显示 `vanilla_agent_limit=8160`、`configured_target=1500`、`is_field_battle=True`、`mission_mode=Battle`。这是单侧请求目标 1500；坐骑额外占用 agent 槽位。第二次总 agent 1969 仍低于原版 2040 槽，但人类数已超过原版 1000，且混合骑乘负载下正常完成。更高目标档与 4000 档没有被这两次运行验证。

## 原始日志

原始合并日志：[`raw/v0.2.1-two-field-battles.log`](raw/v0.2.1-two-field-battles.log)，大小 97123 字节，SHA-256 `F131533D135DD339DEDEFF3867F46D4356D708BC9693041D696112E335AC9087`。它是模块自己的 `Modules/FreeBattleSize/logs/runtime.log` 的完整副本，包含恰好两次 v0.2.1 `SUBMODULE_LOAD`、两次 `MISSION_FINISH` 与两次 `SUBMODULE_UNLOADED`。

关键行摘录：

```text
2026-12-21T08:59:24.517Z SUBMODULE_LOAD version=free-battle-size/0.2.1-native-core pid=42624 enabled=True target=1500 mode=native-core-pending
2026-12-21T08:59:31.621Z NATIVE_INSTALL rc=0 patch_count=1702 native_capacity=8160 failed_index=-1 failed_stage=0
2026-12-21T08:59:31.622Z GAME_READY enabled=True patched=True native_installed=True target=1500
...
2026-12-21T09:04:27.828Z MISSION_FINISH reason=end-internal ticks=23184 elapsed=123.617 created_humans=1500 created_mounts=2 agents=1502 max_agents=1502 humans=1500 max_humans=1500 mounts=2 max_mounts=2 others=0 active_humans=1500 vanilla_agent_limit=8160 managed_troop_ceiling=4080 configured_target=1500 mission_mode=Battle is_field_battle=True is_naval_battle=False mission_ended=True patch_kept_for_next_battle=true
2026-12-21T09:04:29.276Z GAME_READY enabled=True patched=True native_installed=True target=1500
2026-12-21T09:04:31.509Z SUBMODULE_UNLOADED patched=True

2026-12-21T09:04:58.166Z SUBMODULE_LOAD version=free-battle-size/0.2.1-native-core pid=42224 enabled=True target=1500 mode=native-core-pending
2026-12-21T09:05:04.109Z NATIVE_INSTALL rc=0 patch_count=1702 native_capacity=8160 failed_index=-1 failed_stage=0
...
2026-12-21T09:09:13.530Z MISSION_FINISH reason=end-internal ticks=15931 elapsed=142.037 created_humans=1500 created_mounts=469 agents=1969 max_agents=1969 humans=1500 max_humans=1500 mounts=469 max_mounts=469 others=0 active_humans=1500 vanilla_agent_limit=8160 managed_troop_ceiling=4080 configured_target=1500 mission_mode=Battle is_field_battle=True is_naval_battle=False mission_ended=True patch_kept_for_next_battle=true
2026-12-21T09:09:15.538Z GAME_READY enabled=True patched=True native_installed=True target=1500
2026-12-21T09:09:18.544Z SUBMODULE_UNLOADED patched=True
```

`MISSION_TICK` 采样显示第一次在 `ticks=19771 elapsed=105.384` 时 `max_humans=1500 max_agents=1502`，之后仍继续运行到 `ticks=23184` 正常结束；第二次在 `ticks=15856 elapsed=141.109` 时 `max_humans=1500 max_agents=1969`，随后 `ticks=15931` 正常结束。`AGENT_CREATED` 事件达到 1500 人、2 坐骑。

## 构建与安全边界

- 构建：`build-v0.2.1`；托管 `FreeBattleSize.dll` SHA-256 `64AE7221B07D230C5C344DC0644477D15B5FB146CEAFDCB643A34B075DCD4444`，原生 `FreeBattleSize.Native.dll` SHA-256 `84388A0B843437EED119E07E99BE1E7727095F79BCB920FED693276C917BFE29`（103516 字节），部署前已与构建清单核对。
- 原生层验证 1702 条原始指令字节后写入 8160 槽布局；补丁位于进程内存，`SUBMODULE_UNLOADED` 后随进程结束消失。它不是 0.1.1 的托管层安全回退；0.1.1 保留在提交 `985ae2d`，可回退到 1000 上限的托管层版本。
- 限制：没有证据证明 2000/3000/4000 档稳定；没有验证攻城、自定义战斗、多人、骑乘槽预算保护或动画/尸体等特性组合。0.2.2 的渲染器池扩容只做过静态审查和编译，不包含在本证据的通过结论内。
