# FreeBattleSize v0.2.11 科技人物页"飞鸽传书"远程对话：离线契约测试与部署

- 日期：2026-12-25
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.2.10（骑术封顶生成时机修复，提交 `10bf76b`）。此前全部验证仍为离线/Harmony 契约测试，用户尚未回报实机游戏日志。

## 1. 背景、结论与方案

- 需求：从百科全书的人物页面与任意 NPC"飞鸽传书"——不开任务、不走近就能远程对话；尽量不要出 bug，不与衣谷三国冲突。
- 调研结论：
  - 对话路径采用 `CampaignMapConversation.OpenConversation`（原版"普通地图对话"，衣谷 `TKProactiveConversationSchedulerBehavior.Open` 证明可用），**不**采用 Telepathy 式伪造 `PlayerEncounter` + `CampaignMission.OpenConversationMission` 的任务路径（状态伪造多、易出问题）。
  - UI 注入采用 UIExtenderEx 3.0.3（模块清单新增 `<DependedModule Id="Bannerlord.UIExtenderEx" />`，按字母序排在 `Bannerlord.Harmony` 后）：
    - 预置件：`[PrefabExtension("EncyclopediaHeroPage", "descendant::TextWidget[@Text='@SkillsText']")]` 以 `InsertType.Prepend` 在"技能"标题前插入一个 `ButtonWidget`。同时注册 `"YiguEncyclopediaHeroPage"` 作为兜底（该文件名是衣谷 `GUI/Prefabs/_Overrides/.../YiguEncyclopediaHeroPage.xml` 预置件；而实际加载的影片名由 `DefaultEncyclopediaHeroPage.GetViewFullyQualifiedName()` 返回 `"EncyclopediaHeroPage"`，UIExtenderEx 按加载文件名匹配补丁，两份文档都含 `@SkillsText` 锚点，双注册在任一情形下按钮都会出现，未命中的注册无副作用）。
    - mixin：`[ViewModelMixin("RefreshValues")]` 挂 `EncyclopediaHeroPageVM`，取 `vm.Obj as Hero`；暴露四个 `TaleWorlds.Library.DataSourceProperty`（`FbsRemoteTalkVisible/Enabled/Text/Hint`）与唯一 `[DataSourceMethod] ExecuteFbsRemoteTalk`。所有标识 `Fbs` 前缀，避免与衣谷自身的百科 mixin/预置件命名冲突；不引用衣谷任何类型。
  - 时序：点击只做校验与排队；`FbsRemoteTalkCampaignBehavior`（`InitializeGameStarter` 注入，与衣谷主动对话调度器同一钩子）在 `CampaignEvents.TickEvent` 里先关闭百科，随后在与衣谷 `TKProactiveConversationSchedulerBehavior.IsMapConversationReleased()` 完全相同的"地图对话空闲"守卫条件（MapState、无 Mission/CampaignMission、MapScreen 就绪且为顶屏、对话管理器空闲、无对话视图/PlayerEncounter/围攻/攻城/菜单/存档/时间锁/逃出菜单/百科/军团-城镇-招募-选项管理/婚姻-继承-事件弹窗/覆盖菜单/询问/场景通知）全部满足时开一次对话；不合适就等，30 秒墙钟超时自动取消并记日志。点击处理器从不直接动屏幕或对话。
  - 失败关闭：UIExtenderEx 注册失败只让按钮不可见（`REMOTE_TALK_UI_FAILED`），战斗人数/技能/骑术/坐骑/槽位各层不受影响；行为注入失败只记日志；`Tick` 全程 try/catch，异常清空排队并记 `REMOTE_TALK_*ERROR`。
- 结果：617 项离线契约测试全部通过（新增 71 项、原有 546 项回归全过）；已部署并逐文件校验 SHA-256；**尚未实机验证**。

## 2. 实现要点

- `FreeBattleSize/src/RemoteTalk.cs`（新增）：
  - `RemoteTalk`：`GetHeroIneligibility(Hero)` / `IsHeroTalkEligible(Hero)`（空对象→`hero-null`；`character-null`、`main-hero`、`not-alive`、`not-active`、`prisoner`、`fugitive` 一律拒绝）、`IsMapConversationReleased()`（本地复刻衣谷守卫、逐项空值检查、异常时返回 false）、`RequestTalk(hero, source)`（仅校验+排队+日志）、`Tick(dt)`（配置/资格复检→关百科→守卫→`CampaignMapConversation.OpenConversation(ConversationCharacterData(PlayerCharacter, null,...), ConversationCharacterData(hero.CharacterObject, null,...))`）、`CancelPending(reason)`、`ClearAll()`；`PendingTimeoutSeconds = 30`。
  - `FbsRemoteTalkCampaignBehavior : CampaignBehaviorBase`：`RegisterEvents()` 清空排队并挂 `CampaignEvents.TickEvent.AddNonSerializedListener`，`SyncData` 为空（不写存档）。
  - `FbsEncyclopediaHeroPageRemoteTalkPrefabExtension : PrefabExtensionInsertPatch`：两个 `[PrefabExtension]` 属性（影片名 `EncyclopediaHeroPage` / `YiguEncyclopediaHeroPage`，同一 XPath），`Type => InsertType.Prepend`，`[PrefabExtensionXmlNode(false)] GetPrefabExtension()` 返回内联构建的 `ButtonWidget Id="FbsRemoteTalkButton"`（`Brush="Popup.Done.Button.NineGrid"`、子级 `TextWidget Brush="Popup.Button.Text" Text="@FbsRemoteTalkText"` 与 `HintWidget DataSource="{FbsRemoteTalkHint}"`）。
  - `FbsEncyclopediaHeroPageRemoteTalkMixin : BaseViewModelMixin<EncyclopediaHeroPageVM>`：`[ViewModelMixin("RefreshValues")]`，构造取 `vm.Obj as Hero` 并 `OnRefresh()`；`SetField` 触发变更通知；提示文案按"功能关闭/可接收/不在人世/被俘或在逃"分支。
  - `RemoteTalkUi`：`UIExtender.Create("FreeBattleSize")` → `Register(typeof(FreeBattleSizeSubModule).Assembly)` → `Enable()`；`Shutdown()` 时 `Deregister()`。
- `FreeBattleSize/src/FreeBattleSizeSubModule.cs`：
  - `RuntimeState.Version = "free-battle-size/0.2.11-remote-talk"`；新增 `EncyclopediaRemoteTalkEnabled`（默认 true）、`encyclopedia_remote_talk_enabled` 解析（格式错误保持默认 true）、`DefaultConfigText`（头注释 0.2.11 + 新键注释块）、`TryApplyUiEncyclopediaRemoteTalkEnabled`（persist-then-publish，`REMOTE_TALK_UI_SET` / `_FAILED` / `_REJECTED`，`next_use=true`）。
  - `OnSubModuleLoad` 末尾（`Enabled` 时）`RemoteTalkUi.TryRegister()`；新增 `InitializeGameStarter(Game, IGameStarter)` 在 `CampaignGameStarter` 中 `AddBehavior(new FbsRemoteTalkCampaignBehavior())`；`OnSubModuleUnloaded` 清空排队并 `RemoteTalkUi.Shutdown()`；`SUBMODULE_LOAD` / `GAME_READY` / `SUBMODULE_UNLOADED` 增加 `encyclopedia_remote_talk_enabled=..`。
- `FreeBattleSize/src/FbsMcmSettings.cs`：新增 `飞鸽传书 → 飞鸽传书远程对话`（`SettingPropertyBool`，GroupOrder 5，RequireRestart=false）、`ReconcileEncyclopediaRemoteTalkFromRuntime(bool)`；`McmOptionHost` 两处日志与对账补上该值。
- `FreeBattleSize/build.ps1`：新增引用 `Bannerlord.UIExtenderEx.dll`（`Modules\Bannerlord.UIExtenderEx\bin\Win64_Shipping_Client`）、`SandBox.View.dll`（`Modules\SandBox\bin\Win64_Shipping_Client`）、`TaleWorlds.ScreenSystem.dll`、`TaleWorlds.GauntletUI.PrefabSystem.dll`（gameBin）、`TaleWorlds.MountAndBlade.View.dll`（`Modules\Native\bin\Win64_Shipping_Client`，`MapScreen : ScreenBase, IMapStateHandler, IGameStateListener, IChatLogHandlerScreen` 需要）；源文件列表加入 `src/RemoteTalk.cs`。
- `FreeBattleSize/module/SubModule.xml`：`<Version value="v0.2.11" />`，新增 `<DependedModule Id="Bannerlord.UIExtenderEx" />`。
- `FreeBattleSize/module/config.txt`：头注释 0.2.11，新增 `encyclopedia_remote_talk_enabled=true` 与注释块。

## 3. 改动清单（相对 v0.2.10 / 提交 `10bf76b`）

| 文件 | 改动 |
|---|---|
| `FreeBattleSize/src/RemoteTalk.cs` | 新增：排队/守卫/开对话控制器、campaign behavior、mixin、prefab 扩展、UIExtenderEx 注册器。 |
| `FreeBattleSize/src/FreeBattleSizeSubModule.cs` | `RuntimeState` 新字段/解析/默认配置/UI 写入方法；`InitializeGameStarter` 注入行为；卸载清理；日志字段。 |
| `FreeBattleSize/src/FbsMcmSettings.cs` | MCM `飞鸽传书` 组与开关、对账方法、MCM 日志字段。 |
| `FreeBattleSize/build.ps1` | 新增 5 个程序集引用与新源文件。 |
| `FreeBattleSize/module/SubModule.xml` | 版本 v0.2.11、依赖 Bannerlord.UIExtenderEx。 |
| `FreeBattleSize/module/config.txt` | 头注释 0.2.11、新增 `encyclopedia_remote_talk_enabled=true`。 |
| `FreeBattleSize/tests/Test-McmSettings.ps1` | 版本字符串改 0.2.11；程序集解析器扩展模块 bin 目录；新增 71 项断言（配置/MCM/控制器/守卫/mixin/prefab XML 绑定一致性）。仍为 UTF-8 with BOM（EF BB BF 已核对）。 |
| `FreeBattleSize/README.md` | 状态栏、版本与回退、MCM 用法、config 说明、日志清单、已知边界、测试结果更新。 |
| `docs/superpowers/evidence/free-battle-size/13-remote-talk-v0.2.11-offline-tests-and-deployment.md` | 本文件。 |

## 4. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize/tests/Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.2.11-remote-talk -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=617 failed=0`（exit 0）。原始日志：`docs/superpowers/evidence/free-battle-size/raw/v0.2.11-offline-tests.log`（SHA-256 `E8D6F2586F6AB75D4B28AEE2E76B7717C225DBB3979816E371355144D499FA0B`）。
- 相对 v0.2.10 的 546 项新增 71 项，覆盖：
  - 配置契约：`encyclopedia_remote_talk_enabled` 默认 true、shipped config 含新键、`false` 禁用、格式错误回退 true、缺键保持默认、`DefaultConfigText` 在 0.2.11 头下含新键；
  - MCM 契约：`EncyclopediaRemoteTalkEnabled` 为 bool、单个 `SettingPropertyBool`、标签"飞鸽传书远程对话"、`RequireRestart=false`、提示含功能/入口/持久化/免重启、分组"飞鸽传书" order 5、新实例读默认；
  - 持久化契约：`TryApplyUiEncyclopediaRemoteTalkEnabled` 存在；UI 置 false 只改自身行并保留注释/换行、无残留临时/备份文件、成功日志 `REMOTE_TALK_UI_SET old=true requested=false applied=false persisted=true path=.. next_use=true`、置回 true 恢复原字节；缺键只追加一行小写 false；写盘失败（文件被锁）值/运行时保持 true 且配置字节不变、日志 `_FAILED ... applied=true persisted=false`；模块根不可用拒绝且日志 `_REJECTED ... reason=module-root-unavailable`；无配置首存生成 0.2.11 头默认配置含新键；`ReconcileEncyclopediaRemoteTalkFromRuntime(bool)` 只改设置对象不落盘；
  - 控制器/守卫契约：`RemoteTalk` 类型与 `GetHeroIneligibility`/`IsHeroTalkEligible`/`RequestTalk`/`Tick`/`IsMapConversationReleased`/`ClearAll`/`HasPendingRequest` 存在；`GetHeroIneligibility(null) == "hero-null"`、`IsHeroTalkEligible(null) == false`、`RequestTalk(null)` 永不抛错且记 `REMOTE_TALK_REQUEST_IGNORED source=test hero=null reason=hero-null`、被拒请求不入队、无排队时 `Tick` 惰性、无战役时守卫为假；
  - UI 契约：行为类型派生自 `CampaignBehaviorBase` 且实现 `RegisterEvents`/`SyncData`；mixin 具 `ViewModelMixin("RefreshValues")`、四个 `TaleWorlds.Library.DataSourceProperty`（`FbsRemoteTalkVisible/Enabled/Text/Hint`）、唯一 `DataSourceMethod` 为 `ExecuteFbsRemoteTalk`；prefab 类有两个 `PrefabExtension` 属性（两个影片名、XPath 均含 `SkillsText`）、插入类型 Prepend、内容为单个 `ButtonWidget`（Id/Command.Click/IsVisible/IsEnabled/Text/HintWidget DataSource 逐一核对），且按钮 XML 的全部绑定名与 mixin 的 DataSource 属性一一对应。
  - 原有 546 项回归全部通过。
- **未验证**：离线测试无法启动游戏，未验证按钮实际渲染、UIExtenderEx 对 `EncyclopediaHeroPage` 的实际打点、远程对话流程与衣谷共存（详见第 6 节）。

## 5. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File FreeBattleSize\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.2.11-remote-talk`。
- staging 文件哈希：

| staging 文件（相对输出目录） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.11 + UIExtenderEx 依赖） | 1074 | `7064FB3B4E2E7087EE1B9E8FA0D149DBEA1994A2680AD3103315C8020396DBB5` |
| `config.txt`（模组默认 target 2000 / siege 1000 + 新键） | 1915 | `F10B0F1DAC7A103FDE868E90079E3CCF32F71FF29C9201BC0868B7B9713AA151` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll`（托管） | 78848 | `83EFF24B01C81604F20D0C41C343E095662EB2A77CD69EEA8B8E0CAFF786F161` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（staging 重编译产物，未部署） | 105255 | `2F20EE4AD4A0BE26AB19D2D639E3CD7D9CEF35D0A9F159E04FD2913F8A3416B6` |
| `build-manifest.json` | 725 | `649516BB18683ED30E4708CC560ED0A6BB50BAF4DABACB462EE76290CBEF1719` |

- **Native DLL 未替换**：原生源码未改动，staging 重编译的 Native 哈希与已安装 `9BF2...` 不同（gcc 产物含构建差异），部署保留已安装 Native。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v0211.ps1`（执行前断言 v0.2.10 已安装哈希；备份；config.txt 仅改头注释并追加新键块、其余逐行核对不变；拷贝 SubModule.xml / FreeBattleSize.dll / build-manifest.json / README.md；重写 `install-manifest.json`；最终逐项回读校验）；输出存 `D:\dsh-work\FreeBattleSize-research\deploy-v0211.log`。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.11-remote-talk-20261225\FreeBattleSize`（`BACKUP_OK files=12 bytes=3235716`，逐文件字节/哈希与部署前一致）。
- 目标：`D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\FreeBattleSize`。已安装文件实测哈希（与 `install-manifest.json` 一致）：

| 已安装文件（相对模块目录） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.2.11） | 1074 | `7064FB3B4E2E7087EE1B9E8FA0D149DBEA1994A2680AD3103315C8020396DBB5` |
| `config.txt`（用户值 target 4000 / siege 2000 / riding 330 / 槽位 4800，头注释 0.2.11，追加 `encyclopedia_remote_talk_enabled=true`） | 1887 | `F968D8CAAD6575C77BE117DD15C67864E9BCDBC18B3E9D9AA66BF8D3A697A25C` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 78848 | `83EFF24B01C81604F20D0C41C343E095662EB2A77CD69EEA8B8E0CAFF786F161` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll`（保留 v0.2.10 已验证文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json`（staging 原件） | 725 | `649516BB18683ED30E4708CC560ED0A6BB50BAF4DABACB462EE76290CBEF1719` |
| `README.md`（更新至 v0.2.11） | 45563 | `9B566757739DB5903F55EA654E2E2B35F1A3EB8F1506D0909D82A369C74E134C` |
| `install-manifest.json`（权威安装清单） | 1121 | `EB9F7BEFE8CFDF45E0A785A1556728B6468F2058FAEA162A625A67681B6B4DFC` |

- 部署前后 5 个 `logs\*.log` 文件路径/字节/SHA-256 全部一致（`runtime.log` 仍为 `C5CC0BD7...`），用户日志未被触碰。

## 6. 未验证、残余风险与回滚

- **未实机验证**：本次为纯离线契约测试 + 部署（用户尚未回报任何实机游戏日志）。按钮在衣谷人物页上的实际渲染位置/样式、UIExtenderEx 3.0.3 对实际加载影片的打点、`CampaignMapConversation.OpenConversation` 打开远程 NPC 后的对话树/头像/结算是否与走近对话一致、与衣谷 `TKProactiveConversationSchedulerBehavior` 等其它主动对话源同时触发时的行为，均未实机验证；`IsMapConversationReleased` 仅在无战役下被离线调用。
- 远程对话本质是"隔空对话"：与位置相关的任务/脚本若假定双方同地，可能出现非常规对话内容——这属于本功能的预期形态，非崩溃类风险。
- 观察点：启动日志应出现 `REMOTE_TALK_UI_READY module=FreeBattleSize movies=EncyclopediaHeroPage,YiguEncyclopediaHeroPage anchor=@SkillsText` 与 `REMOTE_TALK_BEHAVIOR_ADDED ...` / `REMOTE_TALK_BEHAVIOR_READY`；点击后应有 `REMOTE_TALK_REQUEST ... queued=true` → `REMOTE_TALK_ENCYCLOPEDIA_CLOSED ...` → `REMOTE_TALK_OPEN ... via=CampaignMapConversation.OpenConversation`。若按钮不出现请回报 `REMOTE_TALK_UI_*` 行；点击无对话请回报 `REMOTE_TALK_CANCELLED reason=..` 或 `REMOTE_TALK_*ERROR` 行。
- 回滚：`encyclopedia_remote_talk_enabled=false` 写回 `config.txt` 并重启即完全关闭本功能（战斗功能不受影响）；整版本回滚可恢复备份目录 `backups\FreeBattleSize-before-v0.2.11-remote-talk-20261225\FreeBattleSize`。
- 若衣谷/游戏版本变化导致 `EncyclopediaHeroPageVM`、`@SkillsText` 锚点或 `CampaignMapConversation` 变化，prefab/mixin 注册失败只影响本按钮，失败均记录日志、不影响其它层。
