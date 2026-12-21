# FreeBattleSize v0.2.3 MCM 设置：离线契约测试与部署记录

日期：2026-12-21（Asia/Hong_Kong）。版本：`free-battle-size/0.2.3-mcm-options`。性质：**离线验证，尚未游戏内实测**。操作者：Root 在本机运行离线测试并部署文件；未自行启动游戏。

## 结论

v0.2.3 新增 MCMv5 全局设置页（`FreeBattleSizeSettings : AttributeGlobalSettings<FreeBattleSizeSettings>`）把一个整数选项"目标战场人数"（200–4000，分组"战场人数"）写回模块 `config.txt` 的 `target_battle_size` 行，不重启即可在下一场野战生效。离线契约测试加载真实安装的 `MCMv5.dll` 与 staging 构建产物，53/53 通过（exit 0）。游戏内 MCM 菜单显示、用户实际点击改值、以及下一场野战按新值出人 **尚未验证**，待用户自行启动游戏确认并回传 `logs/runtime.log`。

## 实现要点

- 选项声明在 `FreeBattleSize/src/FbsMcmSettings.cs`：`SettingPropertyInteger("目标战场人数", 200, 4000, "0", Order=0, RequireRestart=false, HintText=...)`；`FormatType="none"`（MCM 不另存 JSON/XML，唯一事实来源仍是模块 `config.txt`）；setter 调 `RuntimeState.TryApplyUiTarget`。
- `TryApplyUiTarget`（`FreeBattleSize/src/FreeBattleSizeSubModule.cs`）：加锁、夹取到 200..4000、仅重写 `config.txt` 的 `target_battle_size` 行并保留注释/`enabled`/换行；写临时文件后原子替换（`File.Replace` 带备份，或新文件 `File.Move`），回读校验；回读不一致时恢复备份或删除新文件，再抛错；成功才发布 `RuntimeState.Target` 并记 `CONFIG_UI_SET old=.. requested=.. applied=.. persisted=true path=.. next_battle=true`；失败保持旧值并记 `CONFIG_UI_SET_FAILED ... persisted=false error=...`；模块目录不可用记 `CONFIG_UI_SET_REJECTED ... reason=module-root-unavailable` 且不触盘。
- `OnSubModuleLoad` 在日志与 `enabled` 检查之后尝试让 MCM 设置实例与已加载的 `RuntimeState.Target` 对齐，记 `MCM_SETTINGS_READY`/`MCM_SETTINGS_NOT_READY`/`MCM_SETTINGS_UNAVAILABLE`；MCM 缺失或未就绪不影响 `config.txt` 回退。`enabled` 仍需手动编辑，未暴露到 UI。
- 构建 `FreeBattleSize/build.ps1` 增加安装目录 MCM `MCMv5.dll` 的引用与 `src/FbsMcmSettings.cs`；`module/SubModule.xml` 只改版本号；`module/config.txt` 注释更新为 0.2.3、`target_battle_size=2000`。

## 离线测试

命令（在仓库根执行）：

```powershell
pwsh -NoProfile -File '.\FreeBattleSize\tests\Test-McmSettings.ps1' `
  -ArtifactsDir 'D:\dsh-work\FreeBattleSize-research\build-v0.2.3-mcm' `
  -McmDll 'D:\software\steam\steamapps\common\Mount & Blade II Bannerlord\Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll'
```

结果：`RESULT passed=53 failed=0 testRoot=C:\Users\Admin\AppData\Local\Temp\fbs-mcm-offline-16abcbcaaf84482280d36cebba221fa3`，exit 0。测试把 staging 目录复制到临时目录后加载其中的 `FreeBattleSize.dll`（及真实 `MCMv5.dll`），不启动游戏、不改已安装模块或玩家存档、不访问其配置；`logs/runtime.log`、`config.txt` 的读写都发生在临时副本。

覆盖断言分组（均直接反射调用编译产物的真实代码，非另写模拟实现）：

1. 程序集引用 `MCMv5`；设置类型 `public sealed` 且基类为 `AttributeGlobalSettings<FreeBattleSizeSettings>`；`RuntimeState.Version` 为 `free-battle-size/0.2.3-mcm-options`，`RuntimeState.Target` 默认 1500（与发布 config 的 2000 区分）。
2. MCM 元数据：`Id=FreeBattleSize`、`DisplayName=FreeBattleSize 战场人数`、`FolderName=FreeBattleSize`、`FormatType=none`；属性上有且仅有一个 `SettingPropertyIntegerAttribute`、`MinValue=200`、`MaxValue=4000`、`DisplayName=目标战场人数`、`RequireRestart=false`、提示文本说明已验证档位/写回 config.txt/下一场野战生效；一个 `SettingPropertyGroupAttribute` 分组"战场人数"。
3. 发布 config.txt：`enabled=true`、`target_battle_size=2000`、`ModuleRoot` 随移动后的目录解析。
4. 成功写回：setter 同时更新绑定属性与 `RuntimeState.Target`；原子替换后仅目标值变化，注释/`enabled`/换行逐字节保留；无残留临时/备份文件；成功日志字段完整。
5. 边界与夹取：200、4000 可写；5678→4000、1→200，绑定属性/运行时/磁盘一致；多次往返回到 2000 后文件与原始字节相同；成功写回不产生失败日志。
6. 写盘失败（持有 config.txt 读锁时请求 3000）：绑定属性与运行时保持 2000，磁盘文件字节不变，无残留副作用文件，日志 `CONFIG_UI_SET_FAILED old=2000 requested=3000 applied=2000 persisted=false error=...`。
7. 模块根目录不可用：请求 1700 被拒，绑定属性/运行时保持 2000，盘上文件不变，日志 `CONFIG_UI_SET_REJECTED old=2000 requested=1700 reason=module-root-unavailable`。
8. 首次保存时没有 config.txt：创建含 `enabled=true`、`target_battle_size=2500`、`# FreeBattleSize 0.2.3` 注释的默认文件，旧内存目标作为日志 old；缺键时保留其余字节并按原换行风格追加一行；LF 且无尾换行也干净追加；重复/带空格的多个目标键全部被替换且其他字节保留；无残留副作用文件。
9. 早期创建的设置实例在配置重载后由 `ReconcileFromRuntime` 对齐（只改内存与通知，不写盘）。

调试记录：首次运行 50 通过、3 失败，原因是测试助手用 `Get-ChildItem -Filter 'config.txt.*'` 枚举原子替换残留文件时，Windows 旧式通配规则把 `config.txt` 本身也匹配进来；改为 `Get-AtomicSidecars`（按名字前缀 `config.txt.` 精确筛选）后 53/53 通过，并为脚本加 `Set-StrictMode -Version Latest`。属测试代码缺陷，不涉及产品实现弱化。

## 构建与部署

构建命令 `pwsh -NoProfile -File '.\FreeBattleSize\build.ps1' -OutputDir 'D:\dsh-work\FreeBattleSize-research\build-v0.2.3-mcm'`，exit 0。最终 staging 与部署后游戏模块文件的 SHA-256 与字节数（逐项回读一致）：

| 文件（相对模块根） | 字节 | SHA-256 |
|---|---:|---|
| `SubModule.xml` | 991 | `CFC56E24D8094BB3870199CB0CDFBD5E9D41A0CE6761747FB44C182F07369991` |
| `config.txt` | 321 | `9FC8EB45084C09256E3268788BB3C96DB2DC2470702215BAF98CB576E4586E7E` |
| `bin/Win64_Shipping_Client/FreeBattleSize.dll` | 21504 | `6090FC19E9E8277A92ACDE49DE8712C25663B9EC8392F719C096BBC72A6D5522` |
| `bin/Win64_Shipping_Client/FreeBattleSize.Native.dll` | 105255 | `F18282C660EDE9A5EADB5C51F67CFF984BE7C819EC5B0B6421349C7C0669A6A8` |

部署：确认无 Bannerlord 进程在运行后，先整体备份旧模块目录到 `D:\dsh-work\FreeBattleSize-research\backups\FreeBattleSize-before-v0.2.3-mcm-20261221\FreeBattleSize`；再复制 staging 的四个文件、`build-manifest.json` 与新版 `README.md` 覆盖游戏模块目录，按 manifest 逐项校验部署后哈希一致；游戏模块目录的 `install-manifest.json` 按新四文件（绝对路径/字节/SHA-256）重写；`logs/` 保持不动。发布 `config.txt` 为 `enabled=true`、`target_battle_size=2000`（已验证档位）。

## 未验证与边界

- 游戏内 MCM 菜单是否显示 FreeBattleSize 选项、分组与提示文本；拖动/输入改值后是否按预期调用 setter；写盘失败时 MCM UI 是否给出反馈或保持显示旧值——均未实机验证。
- 改动目标人数后，下一场野战是否按新值出人并完备记录 `configured_target`——需用户至少跑一场确认；v0.2.2 的 2000 档实测只证明该版本原生层在该档可用。
- 与第三方 UI 修改项、其他 mod 设置页的相互影响未测；MCM 未安装/未启用时的行为只在代码与离线观察上推断，未在游戏内验证。
- 3000/4000 仍为未实机验证的高档；v0.2.2 已知边界（无原版 patcher 的线程挂起屏障与完整回退、实验版、超时短测）继续适用。v0.1.1 仍是 1000 上限安全回退。
