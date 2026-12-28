# yiguPlusPatch v0.2.16 禁止家族部队加入其他领主的军团：离线契约测试与部署

- 日期：2026-12-26
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.15（一键召回家族成员与同伴，提交 `8b535e4`）。用户需求：加一个不让我的家族部队加入阵营其他领主建立的军团的功能。

## 1. 原版机制与拦截点

反编译确认原版 AI 建军征召链路：

- `AiPartyThinkBehavior` → `Kingdom.CreateArmy(armyLeader, targetSettlement, armyType, possibleArmyMembers)` → `new Army(...)`（构造函数内 `LeaderParty.Army = this`）→ `army.Gather(targetSettlement, partiesToCallToArmy)` → `foreach (item in partiesToCallToArmy) item.Army = this;`；
- `possibleArmyMembers` 由 `DefaultArmyManagementCalculationModel.CanLordCreateArmy` 计算：遍历全王国 `WarPartyComponents`，只跳过 `IsMainParty`（玩家主力）与国王等，**玩家家族成员/同伴带领的部队（"家族部队"）是候选**，会被其他领主建军时一并征召；
- 衣谷历史主线 `HistoricalMainlineBehavior` 也直接调用 `Kingdom.CreateArmy`（另一条建军来源）；
- 衣谷对 `Army` 的补丁只有 `IsWaitingForArmyMembers` / `FindBestGatheringSettlementAndMoveTheLeader` / `OnSettlementOwnerChanged`，**未补丁 `MobileParty.Army` setter，也不在其守卫保护面**。

**拦截点选择**：`MobileParty.Army` 的 setter（`set_Army(Army)`）——所有加入路径（AI 建军 Gather 循环、衣谷历史主线、将来任何 `party.Army = army`）都经过它，是唯一收口。注意 `Army` 构造函数里 `LeaderParty.Army = this` 早于 `ArmyOwner` 赋值，因此判定必须用 `value.LeaderParty.LeaderHero.Clan`，不能用 `value.ArmyOwner`。打包在 `DefaultArmyManagementCalculationModel.CanLordCreateArmy` 上的方案被否决：那是 GameModel 方法，落在衣谷 `HarmonyTargetGuard` 的保护面（v0.2.4 教训）。

## 2. 规则（fail-open）

Harmony prefix `ClanArmyJoinBlock.ArmySetterPrefix(MobileParty __instance, Army value)`（`CLAN_ARMY_BLOCK_PATCH_OK harmony=.. target=MobileParty.set_Army prefix=ArmySetterPrefix`）：

- 前置守卫：功能关/未安装/`value == null`（脱离军团永远允许）/`Clan.PlayerClan == null` → 放行；
- 快路径：`__instance.LeaderHero?.Clan != 玩家家族` → 放行（不是我的家族部队，绝不触碰）；
- 纯决策函数 `ShouldBlockJoin(partyIsMainParty, partyIsPlayerClanParty, armyIsPlayerClanArmy, alreadyInSameArmy)`：
  - 玩家主力部队（`IsMainParty`）→ 放行（玩家自己加入任何军团都是手动操作）；
  - 军团长属于玩家家族（玩家自己的军团 / 自家成员建立的军团）→ 放行；
  - 已在同一军团（no-op）→ 放行；
  - 其余（玩家家族成员/同伴部队 + 其他领主为军团长的军团）→ **拦截**：prefix 返回 false 跳过原 setter，`OnAddPartyInternal` 不执行，军团成员列表保持一致；
- 拦截记录去重日志 `CLAN_ARMY_JOIN_BLOCKED party=.. party_leader=.. army_leader=..`；任何异常记 `CLAN_ARMY_BLOCK_ERROR` 并返回 true（fail-open，绝不破坏军团管理）。
- 未做"强制踢出已在外国军团中的家族部队"：那会触发原版退军团的影响力/凝聚力路径与潜在连锁状态问题；该类部队待所在军团自然解散后不会再被征召（README 已注明）。

## 3. 改动清单（相对 v0.2.15 / 提交 `8b535e4`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/ClanArmyJoinBlock.cs` | 新增：`ShouldBlockJoin` 纯函数、`ArmySetterPrefix`、`TryInstall`（patch `MobileParty.Army` setter）。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | `RuntimeState.ClanArmyJoinBlockEnabled/Patched`、`clan_army_join_block_enabled` 解析/缺省/默认配置、`TryApplyUiClanArmyJoinBlockEnabled`（`CLAN_ARMY_BLOCK_UI_SET*`）、`OnSubModuleLoad` 安装、卸载/异常清理、日志字段。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | MCM `家族管理 → 禁止家族部队加入其他领主的军团`（GroupOrder 6）+ `ReconcileClanArmyJoinBlockFromRuntime`。 |
| `FreeBattleSize/build.ps1` | 新增源文件 `src\ClanArmyJoinBlock.cs`。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.16、`clan_army_join_block_enabled=true` 与注释。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本断言更新；新增 43 项军团拦截契约断言。 |
| `FreeBattleSize/README.md` | 0.2.16 版本条目、MCM 用法、config 说明、日志清单、已知边界、测试结果。 |
| `docs/superpowers/evidence/free-battle-size/18-clan-army-join-block-v0.2.16-offline-tests-and-deployment.md` | 本文件。 |

## 4. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.16-clan-army-block -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=725 failed=0`（exit 0）。原始日志：`docs/superpowers/evidence/free-battle-size/raw/v0.2.16-offline-tests.log`（SHA-256 `5152138B48DCDF05467F3B340FEBF59A26C46DDD4647D4D723B54AB29CBAFEB1`）。
- 相对 v0.2.15 的 682 项新增 43 项：`clan_army_join_block_enabled` 默认/读取/格式错误/缺省回退/首建默认、`ClanArmyJoinBlockPatched` 默认 false、MCM 属性/分组（家族管理 order 6）/标签/提示/写回/失败回滚/模块根拒绝、`ReconcileClanArmyJoinBlockFromRuntime`、`ShouldBlockJoin` 五组决策（主力永不拦、非家族不拦、自家军团放行、同军团 no-op 放行、家族部队 + 外族军团拦截）、`ArmySetterPrefix` 签名 `(MobileParty __instance, Army value)` 与无对象 fail-open；原有 682 项回归全过。
- **未验证**：离线没有真实 `Army`/`MobileParty` 实例，未验证实机中 AI 领主建军时对家族部队的实际拦截、衣谷历史主线建军路径是否同样被拦截、MCM 切换即时生效。

## 5. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.16-clan-army-block`。
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.16） | 1072 | `1BA38463E3746A7BE99A39D8D10AAB8C20C47F24BBA5F1570CC2A1BF282CE387` |
| `config.txt`（默认 + 新键块） | 2425 | `68545D47A87514513378A53CE1318DDDE418F512192D5D4F89EB0EB994423BA4` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 95232 | `5D1CB4EBAF9F0FD11246187EE439B99DE3F7C9571292D37CF641C3433EB500A4` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，未部署） | 105255 | `6AA17A528EF4E317359F44B3B3059FB2164BFEBAC5BAB1238EAD0FF0D367AFD9` |
| `build-manifest.json` | 725 | `60A5655D905991C968D3401C6423CD606DD1D851DB067BFBA0A178D989851573` |

- **Native DLL 未替换**（原生源码未改，保留 `9BF2...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0216.ps1`（断言 v0.2.15 已安装哈希 → 全目录备份 → config 仅改头注释并追加 `clan_army_join_block_enabled` 块（逐行核对）→ 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变）；输出存 `D:\dsh-work\FreeBattleSize-research\deploy-v0216.log`。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.16-clan-army-block-20261226\yiguPlusPatch`（`BACKUP_OK files=12 bytes=3711134`，逐文件一致）。
- 目标：`D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\yiguPlusPatch`。已安装文件实测哈希（与 `install-manifest.json` 一致）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.16） | 1072 | `1BA38463E3746A7BE99A39D8D10AAB8C20C47F24BBA5F1570CC2A1BF282CE387` |
| `config.txt`（用户值全保留，新增军团拦截键） | 2390 | `CEFC1311F9017CB045354C2E1E24E2190F0B50282EB7EF5DD6FE8FCFB1FEB461` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 95232 | `5D1CB4EBAF9F0FD11246187EE439B99DE3F7C9571292D37CF641C3433EB500A4` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 725 | `60A5655D905991C968D3401C6423CD606DD1D851DB067BFBA0A178D989851573` |
| `README.md` | 62688 | `E7D39622146334FBC9E94960BC595A805B53833CA19ACEC14C9DFBE59754F938` |
| `install-manifest.json` | 1117 | `471B7107A2747C468CA3A769C4B8C783F74CD681CD16E7B30ED36EEBD76A5274` |

- 部署前后 5 个 `logs\*.log` 文件路径/字节/SHA-256 全部一致，用户日志未被触碰。

## 6. 复测建议与回滚

- **复测**：进存档，等阵营里其他领主新建立军团（或触发大军团集结），观察你的家族部队是否仍被拉入其他领主的军团；`runtime.log` 应出现 `CLAN_ARMY_BLOCK_PATCH_OK ... target=MobileParty.set_Army`，每次拦截出现 `CLAN_ARMY_JOIN_BLOCKED party=.. party_leader=.. army_leader=..`。你自己用影响力创建军团时仍应能照常征召家族部队。
- **判据**：无 `CLAN_ARMY_BLOCK_PATCH_OK` 行 → 补丁未装（看 `CLAN_ARMY_BLOCK_PATCH_FAILED`）；有 `CLAN_ARMY_BLOCK_ERROR` → fail-open 放行，请回报该行。
- 回滚：`clan_army_join_block_enabled=false`（MCM 或 config.txt 改后重启）即恢复原版征召；整版本回滚恢复 `backups\FreeBattleSize-before-v0.2.16-clan-army-block-20261226\yiguPlusPatch`。
