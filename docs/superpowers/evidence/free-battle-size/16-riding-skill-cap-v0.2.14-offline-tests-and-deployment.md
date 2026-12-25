# yiguPlusPatch v0.2.14 骑术等级硬上限（用户方案）：离线契约测试与部署

- 日期：2026-12-25
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.13（更名 + 骑术诊断日志，提交 `6bc3a1c`）。用户实机反馈：转圈问题仍在；提出方案"实在不行就单独把骑术的 330 限制加回去吧，骑术最高只能到 330"。

## 1. 根因（v0.2.13 诊断日志结论）

v0.2.13 的诊断直接给出答案：

```
2026-12-25T08:56:11.138Z RIDING_CAP_RECONCILE mount_index=2000 rider_index=1999 cap=330 writes_seen=0
```

**`writes_seen=0`**——在 `mount.UpdateAgentProperties()` 的整个统计更新过程中，`SetStat(DrivenProperty.MountManeuver)` 一次都没有进入过我们的拦截。也就是说 v0.2.7 的"拦截 MountManeuver 写值"思路从一开始就没接上真实的写入路径（具体写入方式与静态反编译看到的属性 setter 链不符，继续追查性价比低）。旁证齐全：衣谷 `ModConflict.log` "摘除 0 个外部模组补丁"（不是被守卫摘的）、`DefaultSkillEffects.HorseManeuver` 参数与建模一致（不是模型假设错）。

## 2. 方案变更：骑术等级硬上限（用户方案）

不再拦截单一属性，改为在**唯一收口**钳制骑术等级本身：

- **卡点**：`Hero.GetSkillValue(SkillObject)`。链路核对：战斗公式 `AgentStatCalculateModel.GetEffectiveSkill → agent.Character.GetSkillValue → Hero.GetSkillValue`；角色面板、perk 判定也走这里。`CharacterObject.GetSkillValue` 对英雄直接委托 `HeroObject.GetSkillValue`。衣谷未补丁此方法、`Hero` 不在其守卫保护面（非 GameModel/战斗 AI/世界行动），补丁不会被摘。
- **实现**（`RidingCapPatches.HeroGetSkillValuePostfix`）：仅对玩家主角、仅 `DefaultSkills.Riding`，把读数钳制到 `RuntimeState.RidingCap`（`player_riding_cap`，默认 330，范围 100–1024，1024 等于不限）。命中时记录去重日志 `RIDING_SKILL_CLAMP raw=.. capped=.. cap=..`。热路径 postfix 只做引用/枚举比较。
- **效果**：
  - 坐骑转向、速度等**全部**骑术相关数值由原版公式按 330 计算（`SandboxAgentStatCalculateModel.UpdateHorseStats` 的 `GetEffectiveSkill` 现在返回 330）——A/D 转圈过快应随之消失；
  - 角色面板骑术显示 330；
  - **升级到此为止**：`SkillCapPatches.GetFocusFactorPostfix` 在（钳制后）骑术值 ≥ 上限时返回 0，骑术不再获得经验（不再出现"骑术 903"之类与面板矛盾的升级提示）。该判断放在 skill-cap 的 `IsActive()` 门之前，学习上限开关开/关都生效；
  - 仅玩家主角；同伴与 AI 不变；**不写存档**（存档原始值不动，关闭开关或调高上限立即恢复）。
- **兜底**：v0.2.7 的坐骑操控封顶链路原样保留（含 v0.2.13 诊断），骑术钳制后它自然惰性（`RIDING_CAP_SKIP reason=riding-not-above-cap`）。
- **MCM 文案**：`骑术操控 → 限制骑术等级 / 骑术等级上限`（原"限制骑术操控 / 骑术操控等级上限"），提示改为硬上限语义。config.txt 注释同步。

## 3. 改动清单（相对 v0.2.13 / 提交 `6bc3a1c`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RidingCapPatches.cs` | 新增 `ClampRiding(int,int)`、`RidingXpStopped(int,int)` 纯函数、`HeroGetSkillValuePostfix`（主钳制）、去重日志 `RIDING_SKILL_CLAMP`；`TryInstall` 增加 `Hero.GetSkillValue` 目标（`RIDING_CAP_PATCH_OK targets=...,Hero.GetSkillValue skill_clamp=Hero.GetSkillValue`）。 |
| `FreeBattleSize/src/SkillCapPatches.cs` | `GetFocusFactorPostfix` 在 `IsActive()` 门之前加入骑术经验截止（钳制值 ≥ 上限 → `__result = 0`）。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | 骑术两项 MCM 标签/提示改为硬上限语义。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本 `yigupluspatch/0.2.14-riding-skill-cap`、默认配置注释更新。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.14、头注释与骑术注释更新。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本/标签断言更新；新增 13 项硬上限断言。 |
| `FreeBattleSize/README.md` | 0.2.14 版本条目、MCM 用法、config 说明、日志清单、已知边界、测试结果。 |
| `docs/superpowers/evidence/free-battle-size/16-riding-skill-cap-v0.2.14-offline-tests-and-deployment.md` | 本文件。 |

## 4. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.14-riding-skill-cap -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=632 failed=0`（exit 0）。原始日志：`docs/superpowers/evidence/free-battle-size/raw/v0.2.14-offline-tests.log`（SHA-256 `33B17E894F5AB63A7059593D1097EA226E65C97EC1ADC15242E616E458C27B97`）。
- 相对 v0.2.13 的 619 项新增 13 项：`ClampRiding(902,330)=330`、`(330,330)=330`、`(100,330)=100`、`(500,0)=500`、`(500,-1)=500`；`RidingXpStopped(330,330)=true`、`(329,330)=false`、`(500,0)=false`；`HeroGetSkillValuePostfix` 存在、签名 `(Hero,SkillObject,ref int __result)`、无主角时惰性不抛错不改值；MCM 两项标签。原有 619 项回归全过。
- **未验证**：实机面板显示 330、A/D 转向手感、经验确实停止、帧率（`Hero.GetSkillValue` 为热路径，postfix 仅两次比较 + 去重日志）。

## 5. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.14-riding-skill-cap`。
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.14） | 1072 | `0ACF8B50B6B83E37BC067AE7518DF66253775BE841E9AA8FF0C2C54AF80FC8BF` |
| `config.txt`（默认 + 注释更新） | 1909 | `8184BBFE2450787D104DA95C12C619B065B41BEA37CAE54AB7F83C04E3498A75` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 81408 | `2B52DBB4DD2A62AA2F41C6859F44E7D3917FE40A5D4FBC9AD14D7BBC2B78F45F` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，未部署） | 105255 | `ECC95A67F49A3C9ED84302E001078C3AA8024BE4284B24A7533A5832386253C5` |
| `build-manifest.json` | 725 | `4F1AB6DA18B310E8EB4414CC3C8406AE62DA99A317C6192F09D91FC5BC232AAB` |

- **Native DLL 未替换**（原生源码未改，保留 `9BF2...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0214.ps1`（断言 v0.2.13 已安装哈希 → 全目录备份 → config 仅改 3 行：头注释 + 骑术两行注释（逐行核对只允许这 3 行变化）→ 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变）；输出存 `D:\dsh-work\FreeBattleSize-research\deploy-v0214.log`。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.14-riding-skill-cap-20261225\yiguPlusPatch`（`BACKUP_OK files=12 bytes=3305293`，逐文件一致）。
- 目标：`D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\yiguPlusPatch`。已安装文件实测哈希（与 `install-manifest.json` 一致）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.14） | 1072 | `0ACF8B50B6B83E37BC067AE7518DF66253775BE841E9AA8FF0C2C54AF80FC8BF` |
| `config.txt`（用户值 4000/2000/330/4800 全保留，注释更新） | 1881 | `634D3FF439C577D87251DABEA7DF9B505D12264FD67DE46FC4CA8A34DE164A51` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 81408 | `2B52DBB4DD2A62AA2F41C6859F44E7D3917FE40A5D4FBC9AD14D7BBC2B78F45F` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 725 | `4F1AB6DA18B310E8EB4414CC3C8406AE62DA99A317C6192F09D91FC5BC232AAB` |
| `README.md` | 53087 | `5C1005F31714B1623D03D32B8856B53BCF1FED137A8CD109BD251310147D9369` |
| `install-manifest.json` | 1117 | `2E2BC681501CB73077CA93E91156533A877A13EE7E6FA209172680D5FE734717` |

- 部署前后 5 个 `logs\*.log` 文件路径/字节/SHA-256 全部一致，用户日志未被触碰。

## 6. 复测建议与回滚

- **复测**：进战场 → 打开角色面板确认骑术显示 330/330（不再 902）→ 上马 A/D 转两圈。预期转圈速度回到 330 骑术的手感。`runtime.log` 应出现 `RIDING_CAP_PATCH_OK ... targets=...,Hero.GetSkillValue skill_clamp=Hero.GetSkillValue` 与首次钳制 `RIDING_SKILL_CLAMP raw=902 capped=330 cap=330`。
- **判据**：有 `RIDING_SKILL_CLAMP` 但仍快速转圈 → 说明转向另有控制量（原生层），下一步查原生转向参数；无 `RIDING_SKILL_CLAMP` → 汇报即可（钳制未命中）。
- 回滚：`player_riding_cap_enabled=false`（或把上限调到 1024）即恢复完整骑术效果；整版本回滚恢复 `backups\FreeBattleSize-before-v0.2.14-riding-skill-cap-20261225\yiguPlusPatch`。
