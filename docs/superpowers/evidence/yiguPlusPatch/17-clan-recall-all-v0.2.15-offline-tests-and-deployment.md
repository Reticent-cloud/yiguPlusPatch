# yiguPlusPatch v0.2.15 一键召回家族成员与同伴：离线契约测试与部署

- 日期：2026-12-25
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.14（骑术等级硬上限，提交 `9f05fe4`）。用户需求：一键召回所有目前可召回的家族成员与同伴（现在逐个点击太麻烦）。

## 1. 设计：完全复用原版逐个召回的路径

原版家族界面成员页每个成员的"召回"按钮走两步（反编译 `ClanMembersVM` / `ClanLordItemVM` 确认）：

1. 资格判定：`FactionHelper.IsMainClanMemberAvailableForRecall(hero, MobileParty.MainParty, out reason)`——内部含 `IsMainClanMemberAvailableForRelocate`（成年、未带队、不在战斗、非俘虏、非出逃/停用、可担任职务、非正在赶路、非任务执行中、非巷子首领、非总督…全部原版规则），加上可见性条件（非本人、不在主部队、不在传送中——`ITeleportationCampaignBehavior.GetTargetOfTeleportingHero`）；
2. 动作：`TeleportHeroAction.ApplyDelayedTeleportToParty(hero, MobileParty.MainParty)`——**延迟传送**（按各自行程陆续抵达，行期与抵达规则与逐个点击完全一致）。

一键召回只是把"逐个点击 + 逐个确认"换成"**一次确认 + 同一路径循环**"，没有任何自有规则：

- 候选集合与家族页列表同源：`Clan.PlayerClan.AliveLords`（在世、未停用的家族领主）+ `Clan.PlayerClan.Companions.Where(IsPlayerCompanion)`；
- 逐人校验（点击时收集一遍、执行时再复核一遍），跳过者记 `RECALL_ALL_SKIP reason=..`；
- 一次确认询问框（列出人数）后逐人调用原版动作，逐人 try/catch；
- 完成后调用 `ClanMembersVM.RefreshMembersList()`（原版逐个召回后同一刷新）。

## 2. UI 注入

- 按钮位置：家族界面**成员页**左上（排序行上方）。UIExtenderEx `[PrefabExtension("ClanMembers", "descendant::ListPanel[@Id='SortButtons']")]` + `InsertType.Prepend`；影片名 `ClanMembers` 与该影片的可扩展性由衣谷自己的 `ClanMembers_OathList_Insert`（同影片、`FamilyList` 锚点）实证。
- 按钮沿用已验证的事件契约：`DoNotPassEventsToChildren="true"` + 禁用态 `HintWidget`（v0.2.12 教训），宽度取文档常量 `!Clan.Management.LeftTuple.Width`。
- `[ViewModelMixin("RefreshValues")] FbsClanMembersRecallMixin : BaseViewModelMixin<ClanMembersVM>`：`FbsRecallAllVisible/Text/Hint` 三个 `DataSourceProperty` + `[DataSourceMethod] ExecuteFbsRecallAll()`；全部 `Fbs` 前缀避免与衣谷家族页扩展冲突。
- 点击处理函数开头记 `RECALL_ALL_CLICK`（无此行 = 点击没进处理函数），随后检查功能开关与 `CampaignUIHelper.GetMapScreenActionIsEnabledWithReason`（原版地图动作可用性），无候选时弹"当前没有可召回的成员"。

## 3. 改动清单（相对 v0.2.14 / 提交 `9f05fe4`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/ClanRecall.cs` | 新增：`ClanRecall`（`ClassifyHero` / `IsFeatureUsable` / `CollectRecallable` / `RecallAll` / `RecallAllAndRefresh`）、按钮 prefab 扩展、`FbsClanMembersRecallMixin`。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | `RuntimeState.ClanRecallAllEnabled`、`clan_recall_all_enabled` 解析/缺省/默认配置、`TryApplyUiClanRecallAllEnabled`（`CLAN_RECALL_UI_SET*`，`next_use=true`）、日志字段。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | MCM `家族管理 → 一键召回家族成员与同伴`（GroupOrder 6）+ `ReconcileClanRecallAllFromRuntime`。 |
| `FreeBattleSize/build.ps1` | 新增源文件；新增 `System.ValueTuple.dll` 引用（`InquiryData` 构造函数的可选 `Func<(bool,string)>` 参数在元数据中暴露 ValueTuple，老 csc 需要显式引用）。 |
| `FreeBattleSize/module/SubModule.xml` / `config.txt` | v0.2.15、`clan_recall_all_enabled=true` 与注释。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本断言更新；新增 50 项召回契约断言。 |
| `FreeBattleSize/README.md` | 0.2.15 版本条目、MCM 用法、config 说明、日志清单、已知边界、测试结果。 |
| `docs/superpowers/evidence/free-battle-size/17-clan-recall-all-v0.2.15-offline-tests-and-deployment.md` | 本文件。 |

## 4. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.15-clan-recall-all -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=682 failed=0`（exit 0）。原始日志：`docs/superpowers/evidence/free-battle-size/raw/v0.2.15-offline-tests.log`（SHA-256 `22D46023734078930CABB2832DCFA83E8717C12B4E6E2D0A470F026C0B0B2669`）。
- 相对 v0.2.14 的 632 项新增 50 项：`clan_recall_all_enabled` 默认/读取/格式错误/缺省回退/首建默认、MCM 属性/分组（家族管理 order 6）/标签/提示/写回/失败回滚/模块根拒绝、`ReconcileClanRecallAllFromRuntime`、`ClassifyHero(null)=hero-null`、`IsFeatureUsable` 无战役为假、`CollectRecallable` 无战役收 0 人不抛错、`RecallAll` 空表惰性、`FbsClanMembersRecallMixin`（RefreshValues 钩子 + 三个 DataSource 属性 + 唯一 `ExecuteFbsRecallAll`）、prefab 合同（影片 `ClanMembers` + `SortButtons` 锚点 + Prepend + 按钮 Id/Command/IsVisible/事件契约/提示禁用/标签绑定 + 绑定名交叉核对）；原有 632 项回归全过。
- **未验证**：家族页按钮实际渲染位置、确认弹窗、逐人延迟传送实机表现、与衣谷家族页扩展（桃园结义 Oath 行）的布局共存。

## 5. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.15-clan-recall-all`。
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.15） | 1072 | `DE6707990033574089DCA1BADB89501850F3D7BCA7717874E19C5879E0298519` |
| `config.txt`（默认 + 新键块） | 2205 | `37DB071EAF668CB922CAEFDF002310FBE30B43B1A41F4FE2395A5C0E745F89E7` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 90624 | `E095526A26210C1D6FA320C223A5BCDB1F525CBA0AFA4CB8D17AD3F19A7A99EB` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（重编译产物，未部署） | 105255 | `D196D66A24A8AD07BAD1B9D404790E1D60B367103F918A00E3618EB3357C1BBF` |
| `build-manifest.json` | 725 | `6E872B86BA7F0B206F6A8A91DC106131E49350C132BFC07221FCDBD58A744B7D` |

- **Native DLL 未替换**（原生源码未改，保留 `9BF2...`）。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0215.ps1`（断言 v0.2.14 已安装哈希 → 全目录备份 → config 仅改头注释并追加 `clan_recall_all_enabled` 块（逐行核对）→ 拷贝 4 个文件 → 重写 install-manifest → 逐项回读 + logs 逐文件哈希不变）；输出存 `D:\dsh-work\FreeBattleSize-research\deploy-v0215.log`。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.15-clan-recall-all-20261225\yiguPlusPatch`（`BACKUP_OK files=12 bytes=3326001`，逐文件一致）。
- 目标：`D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\yiguPlusPatch`。已安装文件实测哈希（与 `install-manifest.json` 一致）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.15） | 1072 | `DE6707990033574089DCA1BADB89501850F3D7BCA7717874E19C5879E0298519` |
| `config.txt`（用户值全保留，新增召回键） | 2173 | `49FDE95E8569738F4D0C38A5809DE5FE45527D31CCC3A9DCCB2CC762D5756E84` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 90624 | `E095526A26210C1D6FA320C223A5BCDB1F525CBA0AFA4CB8D17AD3F19A7A99EB` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 725 | `6E872B86BA7F0B206F6A8A91DC106131E49350C132BFC07221FCDBD58A744B7D` |
| `README.md` | 57866 | `F2A510EFDDD43FE0000BE9CFCA0B00284B2B579ECB92AC04937777724867509E` |
| `install-manifest.json` | 1117 | `80EF13EEA3C1DC00974B26510241E48BA96044E808D440F8396DADE1F30D5FAC` |

- 部署前后 5 个 `logs\*.log` 文件路径/字节/SHA-256 全部一致，用户日志未被触碰。

## 6. 复测建议与回滚

- **复测**：进游戏（载入存档）→ 打开家族界面 → 成员页左上应有"一键召回成员"按钮 → 点击 → 确认"全部召回"。预期被召回者按各自行程陆续入队；`runtime.log` 依次出现 `RECALL_ALL_CLICK` → `RECALL_ALL_REQUEST source=clan-members recallable=N` → 逐人 `RECALL_ALL_HERO ... result=recalled`（被跳过者 `RECALL_ALL_SKIP ... reason=..`）→ `RECALL_ALL_DONE requested=N recalled=M`。
- **判据**：无 `RECALL_ALL_CLICK` 行 = 点击没进处理函数（回报即可）；有 CLICK 无 REQUEST = 功能/地图状态拒绝（`RECALL_ALL_REQUEST_IGNORED reason=..`）；有 REQUEST 全部 SKIP = 看 `reason=`（若与逐个点击的可召回状态不一致请回报）。
- 同时请顺带复测 v0.2.14 的骑术硬上限（面板显示 330、A/D 转圈手感、`RIDING_SKILL_CLAMP raw=.. capped=.. cap=..`）。
- 回滚：`clan_recall_all_enabled=false` 即隐藏按钮；整版本回滚恢复 `backups\FreeBattleSize-before-v0.2.15-clan-recall-all-20261225\yiguPlusPatch`。
