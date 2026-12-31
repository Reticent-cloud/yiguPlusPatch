# yiguPlusPatch v0.3.2 战斗结束引用清理与去分配：离线契约测试与部署

- 日期：2026-12-31
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.3.1（提交 `a6db1d5`，已部署并实机使用；v0.3.1 大地图日志见证据 29）。
- 触发：用户反馈大战后回到大地图行动仍持续卡顿，怀疑战斗资源未清理、被静态引用持续占用；要求先给本 mod 补引用清理与去分配。

## 1. 审计发现与实现

审计了本 mod 所有 Mission 生命周期内的静态/缓存引用：

1. `RtsDestinationMarkers` 的落点/旗帜实体列表在 `Reset` 时只 `SetVisibilityExcludeParents(false)` 并清空列表，**没有从场景移除实体**；战斗中多次按 F10 关闭/开启 RTS 会在场景里不断累积隐藏的 `GameEntity` 与 `MetaMesh` 组件，任务结束时也依赖场景整体销毁，而不是由本 mod 主动释放。
2. `FbsRtsHudMixin.Current` 是静态引用，仅依赖 UIExtenderEx 的 `OnFinalize` 清零；任务结束时没有确定性解除，且 mixin 缓存了阵型/字符串/兵牌列表。
3. `RtsCameraBehavior.CleanupOnMissionEnd` 未清除 `_lastCommandFormation`、`_lastCommanderPosition`、输入帧状态；虽然 `_activeInstance`、`_rtsControlledAgent`、`_commanderAgent`、`_targetFormation`、`_highlightedAgents`、`_chargeTargets` 原本已有清理/置空，但引用卫生不完整。
4. `RidingCapPatches.Reset` 只重置坐骑重算索引，没有清空线程静态 `_statsAgent`、`_forcePlayerContext` 与日志去重键；`HeroGetSkillValuePostfix` 在主队骑术被钳制时**每次调用都会拼接字符串 key**（`raw|cap`）做日志去重，属于大地图/战斗中不可避免的热路径分配。
5. `SkillCapPatches._mainHeroSheetAttributes` 静态保存角色页属性所有者对象引用，没有任务结束/卸载清理。
6. RTS HUD 每帧更新都会新建 `List<Formation>`、`List<string>` 并调用 `ToArray()`，且每个兵牌每帧重新生成 `FormationLabel` 与快捷键 `ToString()` 字符串，属于战斗内不必要的 GC 压力。

v0.3.2 修复：

- `RtsDestinationMarkers.Reset(Mission)`：当 Mission 非空时对落点/旗帜 `GameEntity` 调用 `GameEntity.Remove(0)` 从场景移除，再清理 `DotEntities`/`DotMeshes`/`FlagEntities` 与 4 个材质引用、拖拽预览状态；异常逐实体 `try/catch` 失败开放。新增 `TrackedEntityCount`/`TrackedMeshCount` 诊断属性与 `ClearReferences()`（只丢引用、不碰场景，用于模块卸载时场景可能已销毁的情况）。空 Mission 下 Reset 仍保持离线安全的惰性行为。
- `RtsHud.cs`：`FbsRtsHudMixin.DetachMission()` 解除静态 `Current`（若是自己）并清空 `_fbsFormationScratch`/`_fbsSelectedScratch`/`_fbsTargetScratch`、清空兵牌列表、复位可见/提示/状态字段；`OnFinalize` 复用同一方法；新增 `RtsHud.DetachMission()` 静态入口与 `RtsHud.HasCurrentMixin` 诊断属性。`FbsRtsHudCardVM.Initialize(Formation)` 只在编队重建时生成 `FbsCardLabel`/`FbsCardKey`，`UpdateFrom` 只更新兵种图标/人数/选中状态，不再每帧生成字符串。
- `RtsHud.cs` 的 `UpdateFrom`：编队、已选名称、目标名称改复用 3 个 scratch 列表；不可见时清空这些列表释放 Formation 引用；`string.Join` 直接接受 `List<string>`，不再每帧 `ToArray()`。
- `RtsCamera.cs`：`CleanupOnMissionEnd` 改用 `RtsHud.DetachMission()`，并清除 `_lastCommandFormation`、`_lastCommanderPosition`、`_hasLastCommanderPosition`、`_lastInputFrame`、`_lastInputTime`；记录一次 `RTS_CLEANUP hud=.. markers_removed=.. markers_left=.. meshes_left=.. charge_targets=.. highlights=..` 诊断行（`_missionCleanupLogged` 防止重复记录）。
- `RidingCapPatches.cs`：`HeroGetSkillValuePostfix` 和 `BlockRidingLevelFromXpPrefix` 的日志去重改为整数比较（`_lastSkillClampRaw/_lastSkillClampCap`、`_lastXpBlockChange/_lastXpBlockCap`），热路径不再构造字符串 key；`Reset()` 清空 `_statsAgent`、`_forcePlayerContext`、全部去重状态与 `_writesSeen`。
- `SkillCapPatches.cs`：新增 `Reset()` 清空 `_mainHeroSheetAttributes` 与 `_heroItemField`。
- `yiguPlusPatchSubModule.cs`：`BattleSizeObserver.Finish` 追加 `SkillCapPatches.Reset()`、`RtsHud.DetachMission()`；`OnSubModuleUnloaded` 追加 `RtsHud.DetachMission()`、`RtsDestinationMarkers.ClearReferences()`、`SkillCapPatches.Reset()`；版本更新为 `yigupluspatch/0.3.2-mission-cleanup`，默认配置头更新为 0.3.2。

说明：原有 `MountDeathPatches.Reset`、`AgentSlotBudgetPatches.Reset`（会清空 `_planMission` 对 Mission 的引用）、`RidingCapPatches.Reset` 已在 `BattleSizeObserver.Finish` 中调用；本次保留并补强 `RidingCapPatches.Reset`，确保 Mount/AgentBudget/SkillCap/RTS 全链路在任务结束时释放引用。未修改 Native DLL，也未触碰衣谷 `HarmonyTargetGuard` 保护目标。

## 2. 改动清单（相对 v0.3.1 / 提交 `a6db1d5`）

| 文件 | 改动 |
|---|---|
| `yiguPlusPatch/src/RtsHud.cs` | HUD 静态引用确定性解除；兵牌/列表/字符串去分配；新增 `DetachMission`/`HasCurrentMixin`。 |
| `yiguPlusPatch/src/RtsOrderMarkers.cs` | Reset 真正移除场景实体并清引用；新增 `TrackedEntityCount`/`TrackedMeshCount`/`ClearReferences`。 |
| `yiguPlusPatch/src/RtsCamera.cs` | 任务结束清理补齐指挥/阵型/输入状态与 `RTS_CLEANUP` 日志；调用 `RtsHud.DetachMission()`。 |
| `yiguPlusPatch/src/RidingCapPatches.cs` | 热路径日志去重整数化（零字符串分配）；Reset 清空 `_statsAgent` 等全部状态。 |
| `yiguPlusPatch/src/SkillCapPatches.cs` | 新增 `Reset()` 清空角色页 UI 引用。 |
| `yiguPlusPatch/src/yiguPlusPatchSubModule.cs` | 版本 `0.3.2-mission-cleanup`；Finish/卸载增加清理；默认配置头 0.3.2。 |
| `yiguPlusPatch/module/SubModule.xml` / `config.txt` | v0.3.2；配置头 0.3.2。 |
| `yiguPlusPatch/tests/Test-McmSettings.ps1` | 版本/配置头期望更新；新增 16 项清理/去分配断言，总 1007 项；BOM 保持 `EF BB BF`。 |
| `yiguPlusPatch/README.md` | 状态/测试结果/证据链接更新。 |
| `docs/superpowers/evidence/yiguPlusPatch/30-mission-cleanup-v0.3.2-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/yiguPlusPatch/raw/v0.3.2-offline-tests.log` | 原始测试日志（62094 字节，SHA-256 `DF096E4E04FFA86C54E24141256EF30C7D4B7E57CD891CD85BF7AAB5E812BB32`）。 |

## 3. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File yiguPlusPatch\tests\Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.3.2-mission-cleanup -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=1007 failed=0`（exit 0）。原始日志：62094 字节，SHA-256 `DF096E4E04FFA86C54E24141256EF30C7D4B7E57CD891CD85BF7AAB5E812BB32`。测试脚本 BOM 验证 `EF BB BF`。
- 新增断言覆盖：`RtsHud.DetachMission`/`HasCurrentMixin` 空安全与清空静态引用；`FbsRtsHudMixin.DetachMission` 与 `FbsRtsHudCardVM.Initialize`；`RtsDestinationMarkers.TrackedEntityCount`/`TrackedMeshCount`/`ClearReferences` 以及源码中存在 `entity.Remove(0)`；`RtsCameraBehavior` 清理调用与 `RTS_CLEANUP` 日志；`RidingCapPatches` 不再保留 `_lastSkillClampKey`/`_lastXpBlockKey`，Reset 清零整数去重状态；`SkillCapPatches.Reset`；RTS HUD scratch 列表/兵牌初始化去分配。
- **未验证（离线无法启动游戏）**：`GameEntity.Remove(0)` 在实机 Mission 结束/退出 RTS 时的表现；`RTS_CLEANUP` 实际日志是否 `hud=detached markers_left=0 meshes_left=0`；大战后大地图卡顿是否明显缓解（需要用户实机观察，若仍卡顿则需禁用 mod 对比确认主因是否在衣谷/EA 对象图/GC，而不是本 mod 的引用残留）。

## 4. 构建与部署验证

- staging 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File yiguPlusPatch\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.3.2-mission-cleanup`
- 仓库默认产物已重建：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File yiguPlusPatch\build.ps1`，`artifacts\yiguPlusPatch\SubModule.xml` 为 `v0.3.2`，配置头 `0.3.2`。
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.3.2） | 1067 | `44FEEBE9235DAAF2EB6558C36A435630C452B607D87B07C65049D2E61B5500EA` |
| `config.txt`（默认值 + 0.3.2 头） | 3688 | `AA197FABA377FDFC788B8BF6ABDAE124EBD5795B899F0C2DDF903527D692AE68` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.dll` | 172544 | `2A08558E8025D99394C52E2DEFB35DF8D84399A121B77A7A34E24797B055185D` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.Native.dll`（重编译产物，**未部署**） | 105255 | `B252131224E87091FA797F781F925C4C427B3AC149012CFA9875E914DB30AD2E` |
| `build-manifest.json` | 724 | `451F8C86B4AC42BE5700AC08D384E536740E7D2F863BD15702E3E3DBBF64C63F` |

- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v032.ps1`（进程检查含 `Bannerlord`/`TaleWorlds.MountAndBlade.Launcher`；断言安装前 v0.3.1 哈希；全目录备份；仅将配置头 `0.3.1` 改为 `0.3.2` 并逐行校验其它行/用户值完全不变，硬断言 `target_battle_size=3200`/`siege_battle_size=2000`/`rts_camera_enabled=true`；拷贝 SubModule.xml/yiguPlusPatch.dll/build-manifest.json/README.md；重写 install-manifest；逐项回读 + logs 逐文件哈希不变）。日志 `D:\dsh-work\FreeBattleSize-research\deploy-v032.log`（`BACKUP_OK files=12 bytes=6723608`、`DEPLOY_OK`）。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.3.2-mission-cleanup-20261231\yiguPlusPatch`。
- 已安装文件实测哈希（`Modules\yiguPlusPatch`）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.3.2） | 1067 | `44FEEBE9235DAAF2EB6558C36A435630C452B607D87B07C65049D2E61B5500EA` |
| `config.txt`（用户值全保留 + 0.3.2 头） | 3641 | `03AABD483FBB225FB36D6D4DC606A4662358FD29F6CF7996492A638C01EBEEF0` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.dll` | 172544 | `2A08558E8025D99394C52E2DEFB35DF8D84399A121B77A7A34E24797B055185D` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 724 | `451F8C86B4AC42BE5700AC08D384E536740E7D2F863BD15702E3E3DBBF64C63F` |
| `README.md` | 116031 | `75EDAAC2DCF439BCE96EA6D32322A16178A8BC763D1530851C90B250D6AC5F66` |
| `install-manifest.json` | 1116 | `87AB27F1E058CC46670D9A1911C70DA2476049B4A4BE0D921D0BA13A38ACE051` |

- 配置关键值核对：`enabled=true`、`target_battle_size=3200`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留，仅配置头行从 0.3.1 改为 0.3.2。
- 部署前后 6 个 `logs\*` 文件路径/字节/SHA-256 全部一致（含用户 v0.3.0 实机试玩日志 `runtime.log` 6306206 字节 / `B4263987E49F67D51FEA28992061548F68519CA1B731E2A4F46BBD2B366F51A3`），用户日志未被触碰。

## 5. 实机验证建议与回滚

- 启动后进野战按 F10，选中编队：
  - 多次右键移动/左键单击/左键拖拽，生成落点/旗帜/目标框/连线；
  - 按 F10 退出 RTS 再进入几次（旧版本会在场景里累积隐藏标记实体）；
  - 结束战斗回到大地图，在 `Modules\yiguPlusPatch\logs\runtime.log` 检查是否有 `RTS_CLEANUP hud=detached markers_removed=<N> markers_left=0 meshes_left=0 charge_targets=0 highlights=0`；
  - 若任务结束前按过 F10 退出 RTS，`markers_removed` 是退出时移除数，任务结束的 `RTS_CLEANUP` 可能为 `markers_removed=0`（因为已提前清理）。
- 观察大战后大地图是否仍持续卡顿；若仍卡顿，请记录当时任务管理器里 Bannerlord 内存占用，并按之前建议临时禁用 `yiguPlusPatch` 加载同一存档对比，以确认是否还需要继续追衣谷/游戏本体对象图/GC 或存档收集问题。
- 回滚：恢复 `backups\FreeBattleSize-before-v0.3.2-mission-cleanup-20261231\yiguPlusPatch`（保留用户配置与日志），或从提交 `a6db1d5` 重新构建 v0.3.1。
