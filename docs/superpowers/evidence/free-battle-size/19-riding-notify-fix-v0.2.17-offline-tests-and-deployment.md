# yiguPlusPatch v0.2.17 修复骑术硬上限的"骑术技能+N，现为 330"提示：离线契约测试与部署（待完成）

- 日期：2026-12-26
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.16（禁止家族部队加入其他领主的军团，提交 `0b79f2d`）。用户截图反馈提示 bug：**"黄天的骑术技能+693，现为330。"**

## 1. 根因

反编译链路（`TaleWorlds.CampaignSystem` + `SandBox.DefaultNotificationsCampaignBehavior`）：

1. `HeroDeveloper.AddSkillXp(skill, xp)`：`skillXp = GetSkillXp(skill)`（存档里原始骑术 1023 级对应的 XP）→ `skillLevelChange = CharacterDevelopmentModel.GetSkillLevelChange(Hero, skill, skillXp)`；
2. `DefaultCharacterDevelopmentModel.GetSkillLevelChange`：以 **`hero.GetSkillValue(skill)`**（被 v0.2.14 的 `Hero.GetSkillValue` postfix 钳到 330）为当前等级，从该等级起按 XP 门槛逐级数到 XP 允许的等级 → 330 起数到 1023 → 返回 **693**；
3. `ChangeSkillLevelFromXpChange(skill, 693, shouldNotify)`：`Hero.SetSkillValue(skill, 330+693=1023)`（原始值净变化 0）并触发 `CampaignEvents.HeroGainedSkill(Hero, Riding, +693, shouldNotify)`；
4. `SandBox.CampaignBehaviors.DefaultNotificationsCampaignBehavior.OnHeroGainedSkill`：用 `GAINED_POINTS=change(693)` + `UPDATED_SKILL_LEVEL=hero.GetSkillValue(skill)(330)` 生成 `str_skill_gained_notification` → **"黄天的骑术技能+693，现为330。"**

即 v0.2.14 的读取钳制与 `HeroDeveloper` 基于原始 XP 的升级结算不一致：每次骑术经验结算都会算出 +693 并重复弹提示、重复触发 `OnHeroGainedSkill` 监听器。`GetFocusFactorPostfix` 对骑术返回 0 只能阻止 XP 增长，不能阻止这条基于已有 XP 的等级差计算。

## 2. 修复

- `RidingCapPatches.BlockRidingLevelFromXpPrefix(HeroDeveloper __instance, SkillObject skill, int changeAmount)`：Harmony 前缀挂在 `HeroDeveloper.ChangeSkillLevelFromXpChange(SkillObject, int, bool)`（private instance，`AccessTools.Method` 获取）。当功能开启、`__instance.Hero == Hero.MainHero`、`skill == DefaultSkills.Riding`、且（被钳制的）骑术读数已达上限（`RidingXpStopped(hero.GetSkillValue(skill), cap)`）时 **返回 false 跳过原方法**：不写回原始值、不触发 `OnHeroGainedSkill` → 提示与事件刷屏消失。其余英雄/技能/未达上限一律放行；异常记 `RIDING_XP_BLOCK_ERROR` 并放行（fail-open）。
- 判定复用已注册的 `Hero.GetSkillValue` postfix 读数（330），与 v0.2.14 的 `SkillCapPatches.GetFocusFactorPostfix` 骑术零经验判断同源。
- 合法性：`HeroDeveloper` 不在衣谷 `HarmonyTargetGuard` 保护面（非 GameModel/战斗 AI/世界行动/王国决策），衣谷对 `HeroDeveloper` 无任何 Harmony 补丁（与已实机生效的 `HeroDeveloper.GetFocusFactor` 补丁同属一个类）。
- 日志：首次跳过记录去重 `RIDING_XP_GAIN_BLOCKED change=693 cap=330`；`RIDING_CAP_PATCH_OK` targets 增加 `HeroDeveloper.ChangeSkillLevelFromXpChange`。
- 版本 `yigupluspatch/0.2.17-riding-notify-fix`、`SubModule.xml` v0.2.17、配置头注释 0.2.17（无新增配置键）。

## 3. 改动清单（相对 v0.2.16 / 提交 `0b79f2d`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RidingCapPatches.cs` | 新增 `BlockRidingLevelFromXpPrefix`、`_lastXpBlockKey`、`TryInstall` 增加 `HeroDeveloper.ChangeSkillLevelFromXpChange` 目标与日志。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | 版本串/默认配置头 0.2.17。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.17、头注释。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本断言更新；新增 3 项断言。 |
| `FreeBattleSize/README.md` | 0.2.17 版本条目、MCM 说明、日志清单、已知边界、测试结果。 |
| `docs/superpowers/evidence/free-battle-size/19-riding-notify-fix-v0.2.17-offline-tests-and-deployment.md` | 本文件。 |

## 4. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.17-riding-notify-fix -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=728 failed=0`（exit 0）。原始日志：`docs/superpowers/evidence/free-battle-size/raw/v0.2.17-offline-tests.log`（SHA-256 `EF23C652B353BE62B695FB43352F8013A556EC2845A381216703E4AE9E4FD02E`）。
- 相对 v0.2.16 的 725 项新增 3 项：`BlockRidingLevelFromXpPrefix` 存在、签名 `(HeroDeveloper __instance, SkillObject skill, int changeAmount)`、无对象 fail-open；原有 725 项回归全过。
- **未验证**：离线没有真实 `HeroDeveloper` 的 XP 结算循环，未验证实机中提示消失。

## 5. 构建与部署

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.17-riding-notify-fix`。
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.17） | 1072 | `CA952BD90EE4E3DDF24E9231C432DE2E396687B22EAC44636525A3FE04D8E564` |
| `config.txt`（默认 + 头注释 0.2.17） | 2425 | `D4735F0967BF2CE3C760F46CAE91F8AA511EF1E90E680B1703FA438044248163` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 95744 | `8FA1E2898C9693A22B5C68D49DCB1AC6CFC74011FA7EB3E00067A7F83C1E8ED6` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，未部署） | 105255 | `49FEF45CB39294C0533FFE31A9579D3C0E161AEBAD83AED2BCCF92264B169C0F` |

- **部署已完成（2026-12-26，启动器关闭后重跑）**：首次执行 `deploy-v0217.ps1` 时 `TaleWorlds.MountAndBlade.Launcher`（进程 6904）占用已安装的 `FreeBattleSize.dll` 导致 DLL 拷贝失败；当时已回滚 `SubModule.xml` / `config.txt` 到一致的 v0.2.16 状态（中止备份保留为 `backups\FreeBattleSize-before-v0.2.17-riding-notify-fix-20261226-aborted-launcher-lock\`），并给部署脚本的进程检查加上 `TaleWorlds.MountAndBlade.Launcher`。用户关闭启动器后重跑：`BACKUP_OK files=12 bytes=4336362 dir=backups\FreeBattleSize-before-v0.2.17-riding-notify-fix-20261226\yiguPlusPatch` → `DEPLOY_OK`；config 仅改头注释到 0.2.17、逐行核对；4 个文件部署 + install-manifest 重写；logs 5 个文件哈希部署前后一致。输出存 `D:\dsh-work\FreeBattleSize-research\deploy-v0217.log`。
- 已安装文件实测哈希（与 `install-manifest.json` 一致）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.17） | 1072 | `CA952BD90EE4E3DDF24E9231C432DE2E396687B22EAC44636525A3FE04D8E564` |
| `config.txt`（用户值全保留，仅头注释改 0.2.17） | 2390 | `3D69648CFD5E2D141CC67E9FA072457D0CFE4E43EDB0543CC4FAA1D5E76A3C9B` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 95744 | `8FA1E2898C9693A22B5C68D49DCB1AC6CFC74011FA7EB3E00067A7F83C1E8ED6` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 725 | `A1FD2435909026F26F93712149C97E894CF0EC4D58D271EC763246BBE34A86CB` |
| `README.md` | 65981 | `62A95892C4A8E7F8407F79E370B8B5CE02322C4CFA153733D8958F48D3DFACE6` |
| `install-manifest.json` | 1117 | `A7DD92C25E6ECAB3BA9668651D6C5B839A8F406C5EB0B6A2CEF5D5011B277A23` |

## 6. 复测建议与回滚

- 部署完成后进游戏继续玩：骑术结算时不应再出现"骑术技能+N，现为330"的提示；`runtime.log` 应出现 `RIDING_CAP_PATCH_OK ... targets=...,Hero.GetSkillValue,HeroDeveloper.ChangeSkillLevelFromXpChange` 与首次 `RIDING_XP_GAIN_BLOCKED change=693 cap=330`。
- 回滚：`player_riding_cap_enabled=false` 即恢复完整骑术（与提示）；整版本回滚恢复 v0.2.16 备份。
