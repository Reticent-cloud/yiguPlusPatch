# yiguPlusPatch v0.3.1 RTS 左键单击移动站位、左键拖拽修改站位宽度：离线契约测试与部署

- 日期：2026-12-31
- 环境：用户实机（《骑马与砍杀2：霸主》v1.4.8.119303 + 衣谷三国整合包，Bannerlord.Harmony 2.4.2、MCMv5、Bannerlord.UIExtenderEx 3.0.3）
- 前置版本：v0.3.0（提交 `705bd84`，已部署并被用户实机试玩）。
- 用户 v0.3.0 实机反馈：
  - 左键拖拽调整部队站位方框的功能已经生效（`runtime.log` 可见大量 `RTS_DRAG_START ... menu=open` 与 `RTS_ORDER type=move_line width=.. applied_width=.. menu=open`，如 `2026-12-31T05:00:43Z`、`05:00:47Z`、`05:01:34Z`）；
  - 但第一次调整部队站位时单击左键没有作用，必须先拖拽才能设置站位/宽度；
  - 期望：**左键单击地面 = 单纯移动站位（保持当前宽度），左键拖拽 = 修改部队站位宽度**。

## 1. 根因与实现

- 根因：
  1. `RtsCameraBehavior.UpdateInput` 在 `mission.IsOrderMenuOpen` 分支只把左键交给拖拽，`HandleLeftMouseInput(mission, !overUi, false)` 的 `allowClick=false`，因此选编队后（1-8/兵牌会保持原版指挥界面打开）左键单击地面不触发任何命令；
  2. 即使指挥界面关闭，原 `HandleLeftClick` 对空地左键只做 `ClearFormationSelection`（取消选择），不会移动编队；只有超过 6px 阈值的拖拽才在松开时执行 `FinishLeftDrag` 下达 `MoveToLineSegment`。
- 修复（v0.3.1）：
  - 指挥界面打开时左键处理改为 `HandleLeftMouseInput(mission, !overUi, !overUi)`：光标压在兵牌/命令按钮等 UI 控件上仍交给原版 UI；压在空地上的单击也进入左键点击流程；
  - `HandleLeftClick` 在未点中友军/友军编队（这些仍执行选择编队行为）且 `SelectedFormations.Count > 0` 时：
    - 用 `PickGround`（优先原版 `GetProjectedMousePositionOnGround`）取点击点地面坐标；
    - 清除旧锁定冲锋目标，调用 `oc.SetOrderWithPosition(OrderType.Move, wp)` **只下达普通移动**，不修改 `FormOrder/Width`，所以保持当前正面宽度；
    - HUD 顶部提示“移动站位: (x, y)（保持宽度 X.Xm）-> 编队”约 3 秒，日志 `RTS_ORDER type=move source=lmb x=.. y=.. width=.. menu=open|closed selected=..`；
    - 若此前原版指挥界面打开，则自动 `RtsOrderUi.Close(mission)`，让结果立即可见；
    - 取不到地面点时记录 `RTS_ORDER_REJECTED reason=no-ground source=lmb`。
  - 左键按下后移动超过 6px 仍进入 `FinishLeftDrag`：松开时调用 `SetOrderWithTwoPositions(OrderType.MoveToLineSegment, start, end)` 修改站位与正面宽度（原有青色预览线/HUD 宽度读数/`RTS_ORDER type=move_line ... menu=..` 日志保持不变）。
  - 左键点击友军、友军头顶图标仍为选择编队；未选中任何编队且指挥界面关闭时，左键点空地仍取消选择；右键地面移动/锁定冲锋、中键冲锋逻辑不变。
  - HUD 第 3 行提示、`ShowHelp()`、MCM RTS 提示、`config.txt` 两行 RTS 注释同步说明“左键点地面=移动站位(保持宽度) / 左键拖拽=调整正面宽度”。

## 2. 改动清单（相对 v0.3.0 / 提交 `705bd84`）

| 文件 | 改动 |
|---|---|
| `yiguPlusPatch/src/RtsCamera.cs` | 指挥界面打开分支允许左键单击；`HandleLeftClick` 新增选中编队左键点地面普通移动（保持宽度、提示/日志/关闭指挥界面）；`ShowHelp()` 更新。 |
| `yiguPlusPatch/src/RtsHud.cs` | HUD 第 3 行提示改为“左键点地面=移动站位(保持宽度) / 左键拖拽地面=调整正面宽度”。 |
| `yiguPlusPatch/src/FbsMcmSettings.cs` | RTS MCM 提示补充左键单击移动与拖拽改宽说明。 |
| `yiguPlusPatch/src/yiguPlusPatchSubModule.cs` | 版本 `yigupluspatch/0.3.1-rts-lmb-click-move`；默认配置头 0.3.1 与两行 RTS 注释更新。 |
| `yiguPlusPatch/module/SubModule.xml` / `config.txt` | v0.3.1；配置头 0.3.1 与两行 RTS 注释更新。 |
| `yiguPlusPatch/tests/Test-McmSettings.ps1` | 版本/配置头期望更新为 0.3.1；既有配置注释断言保留通过；BOM 保持 `EF BB BF`。 |
| `yiguPlusPatch/README.md` | 状态、RTS 用法、测试结果与证据链接更新。 |
| `docs/superpowers/evidence/yiguPlusPatch/29-rts-lmb-click-move-v0.3.1-offline-tests-and-deployment.md` | 本文件。 |
| `docs/superpowers/evidence/yiguPlusPatch/raw/v0.3.1-offline-tests.log` | 原始测试日志（60984 字节，SHA-256 `12D84E0BDEA08FABFC614C14439266CDF25BCDC4456758CF5B61F2B0F0170AE8`）。 |

## 3. 离线验证证据（Windows PowerShell 5.1）

- 命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File yiguPlusPatch\tests\Test-McmSettings.ps1 -ArtifactsDir D:\dsh-work\FreeBattleSize-research\build-v0.3.1-rts-lmb-click-move -McmDll D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll`
- 结果：`RESULT passed=991 failed=0`（exit 0）。原始日志：60984 字节，SHA-256 `12D84E0BDEA08FABFC614C14439266CDF25BCDC4456758CF5B61F2B0F0170AE8`。测试脚本 BOM 验证 `EF BB BF`。
- 已有 991 项回归全过（版本/配置头断言更新为 v0.3.1）。
- **未验证（离线无法启动游戏）**：左键单击移动的实机手感、是否保持当前宽度且不重置朝向、原版指挥界面打开/关闭两种状态下的单击移动与 UI 点击区分、以及连续单击移动/拖拽改宽交替使用的表现；详见 README 已知边界。

## 4. 构建与部署验证

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File yiguPlusPatch\build.ps1 -OutputDir D:\dsh-work\FreeBattleSize-research\build-v0.3.1-rts-lmb-click-move`
- staging 文件哈希：

| staging 文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.3.1） | 1067 | `2B2C642D08B3A42618AF2B33480A6DA7C3BCFFE86FAAEC8B0DDB95753C12DCD6` |
| `config.txt`（默认值 + 0.3.1 头/注释） | 3688 | `F83A16843EA5A81C6722F9ABAD4B015A3DBABB7B9300D02BBBC9DBD72B365DF8` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.dll` | 171008 | `A54D90E8CE3524CFBAE66CE65D13CEBBE6EDE7F732626FE6FE7F6F443E64E854` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.Native.dll`（重编译产物，**未部署**） | 105255 | `30F84168155B6F2B58B107320C4DC8E6BA5A159CA3ABCDDB52219AB40A8DF434` |
| `build-manifest.json` | 724 | `502BBC2432025EFA522CB9AF0F05893CF536C55C477B5663F9FAF424CC23A1A3` |

- 仓库内默认产物 `yiguPlusPatch/artifacts/yiguPlusPatch/` 已重建至 v0.3.1。
- 部署脚本：`D:\dsh-work\FreeBattleSize-research\deploy-v031.ps1`（进程检查含 `Bannerlord` / `TaleWorlds.MountAndBlade.Launcher`；断言安装前 v0.3.0 哈希；全目录备份；仅替换配置头与两行 RTS 注释并逐行过滤校验其它键/用户值不变、硬断言 `target_battle_size=3200`/`rts_camera_enabled=true`；拷贝 4 文件；重写 install-manifest；逐项回读 + logs 逐文件哈希不变）。日志 `D:\dsh-work\FreeBattleSize-research\deploy-v031.log`（`BACKUP_OK files=12 bytes=6720957`、`DEPLOY_OK`）。
- 备份：`D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.3.1-rts-lmb-click-move-20261231\yiguPlusPatch`。
- 已安装文件实测哈希（`Modules\yiguPlusPatch`）：

| 已安装文件 | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml`（v0.3.1） | 1067 | `2B2C642D08B3A42618AF2B33480A6DA7C3BCFFE86FAAEC8B0DDB95753C12DCD6` |
| `config.txt`（用户值全保留 + 0.3.1 头/注释） | 3641 | `77F363BB7E707BEA85B3C626A4803DA1C92874D826084CEACC388B8D3CED93A2` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.dll` | 171008 | `A54D90E8CE3524CFBAE66CE65D13CEBBE6EDE7F732626FE6FE7F6F443E64E854` |
| `bin/Win64_Shipping_Client/yiguPlusPatch.Native.dll`（保留原文件） | 105255 | `9BF2C4AD8A08E5FF156C3C3D0455D42E9DBD9BF3E2EA82CE6FB187191EAD98F2` |
| `build-manifest.json` | 724 | `502BBC2432025EFA522CB9AF0F05893CF536C55C477B5663F9FAF424CC23A1A3` |
| `README.md` | 114565 | `D2B55E3764271CBC4AB4A7D34E7470DCE8C8B62F763EFA1EFD0033E88FC32D0B` |
| `install-manifest.json` | 1116 | `EFAB42F1A38DC6CA3187C6FB38D6D18E4952C271D9BAD11F67909D409677E5DB` |

- 配置关键值核对：`enabled=true`、`target_battle_size=3200`、`siege_battle_size=2000`、`player_skill_cap_enabled=true`、`player_riding_cap=330`、`player_riding_cap_enabled=true`、`kill_mount_on_rider_death=true`、`max_agent_slots=4800`、`agent_slot_budget_enabled=true`、`encyclopedia_remote_talk_enabled=true`、`clan_recall_all_enabled=true`、`clan_army_join_block_enabled=true`、`rts_camera_enabled=true` 全部保留。
- 部署前后 6 个 `logs\*` 文件路径/字节/SHA-256 全部一致（含用户 v0.3.0 实机试玩日志 `runtime.log` 6306206 字节 / `B4263987E49F67D51FEA28992061548F68519CA1B731E2A4F46BBD2B366F51A3`），用户日志未被触碰。

## 5. 复测建议与回滚

- 进入野战按 F10，选中一个编队（例如按 1 或左键点选，指挥界面可开可关）：
  - **左键单击空地**：编队应直接移动到点击点，正面宽度保持不变；HUD 顶部显示“移动站位: (x, y)（保持宽度 X.Xm）”；若指挥界面开着应自动关闭；日志出现 `RTS_ORDER type=move source=lmb x=.. y=.. width=.. menu=..`。
  - **按住左键拖拽一段线再松开**：仍进入宽度修改，显示青色预览线 + “拖拽站位: 宽 X.Xm”，松开后按拖拽线放置并改宽，日志 `RTS_ORDER type=move_line ...`。
  - 左键点击友军/兵牌/头顶图标仍为选择编队；无选中时左键点空地取消选择。
  - 若单击仍无效，请回报日志中是否有 `RTS_ORDER type=move source=lmb ...` 或 `RTS_ORDER_REJECTED reason=no-ground source=lmb`，以及当时 `menu=open` 还是 `closed`。
- 回滚：恢复 `backups\FreeBattleSize-before-v0.3.1-rts-lmb-click-move-20261231\yiguPlusPatch`（保留用户配置与日志），或从提交 `705bd84` 重新构建 v0.3.0。
