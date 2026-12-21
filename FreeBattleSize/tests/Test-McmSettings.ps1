[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ArtifactsDir,
    [Parameter(Mandatory = $true)]
    [string]$McmDll,
    [string]$GameBinDir = ''
)

# Offline contract tests for the v0.2.4 MCM settings page, its config.txt persistence
# and the player skill-cap patch contract. These do not start Bannerlord or touch the
# installed mod. Run with Windows PowerShell 5.1 (powershell.exe -File ...): the suite
# loads the game's Harmony 2.4.2 into the test process, and that Harmony build rejects
# the CoreCLR host of pwsh 7 (PlatformNotSupportedException). The file is UTF-8 with BOM
# so Windows PowerShell reads its Chinese UI strings correctly.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:Passed = 0
$script:Failed = 0

function Check([bool]$Condition, [string]$Name, [string]$Detail = '') {
    if ($Condition) {
        $script:Passed++
        Write-Host ("PASS " + $Name)
    } else {
        $script:Failed++
        Write-Host ("FAIL " + $Name + $(if ($Detail) { " :: " + $Detail } else { '' }))
    }
}

function Read-Text([string]$Path) {
    return [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
}

function Get-AtomicSidecars([string]$Directory) {
    # -Filter 'config.txt.*' also matches config.txt because of legacy Windows
    # wildcard rules; enumerate and match exact sidecar names instead.
    return @(Get-ChildItem -LiteralPath $Directory -Force -File | Where-Object {
        $_.Name.StartsWith('config.txt.', [StringComparison]::Ordinal)
    })
}

function Get-LogText([string]$Path) {
    if (-not [IO.File]::Exists($Path)) { return '' }
    return Read-Text $Path
}

$artifacts = (Resolve-Path -LiteralPath $ArtifactsDir).Path
$mcmPath = (Resolve-Path -LiteralPath $McmDll).Path
$modulesIndex = $mcmPath.IndexOf('\Modules\', [StringComparison]::OrdinalIgnoreCase)
if ($modulesIndex -le 0) { throw "Cannot derive game root from -McmDll path: $mcmPath" }
$gameRoot = $mcmPath.Substring(0, $modulesIndex)
if ([string]::IsNullOrWhiteSpace($GameBinDir)) {
    $GameBinDir = Join-Path $gameRoot 'bin\Win64_Shipping_Client'
}
if (-not [IO.Directory]::Exists($GameBinDir)) { throw "GameBinDir not found: $GameBinDir" }
$script:GameBinProbe = (Resolve-Path -LiteralPath $GameBinDir).Path
Check ($PSVersionTable.PSEdition -eq 'Desktop') 'offline suite runs on .NET Framework (Harmony host requirement)'

# The game assemblies (CampaignSystem, Core, ObjectSystem, Localization...) are
# resolved from the game bin when the skill-cap patch type is inspected.
$resolveHandler = [ResolveEventHandler] {
    param($sender, $eventArgs)
    try {
        $shortName = ([Reflection.AssemblyName]::new($eventArgs.Name)).Name + '.dll'
        $probe = Join-Path $script:GameBinProbe $shortName
        if ([IO.File]::Exists($probe)) { return [Reflection.Assembly]::LoadFrom($probe) }
    } catch { }
    return $null
}
[AppDomain]::CurrentDomain.add_AssemblyResolve($resolveHandler)

$stagingDll = Join-Path $artifacts 'bin\Win64_Shipping_Client\FreeBattleSize.dll'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('fbs-mcm-offline-' + [Guid]::NewGuid().ToString('N'))
$installed = Join-Path $testRoot 'installed'
[void][IO.Directory]::CreateDirectory($testRoot)
Copy-Item -LiteralPath $artifacts -Destination $installed -Recurse
$dll = Join-Path $installed 'bin\Win64_Shipping_Client\FreeBattleSize.dll'
$cfg = Join-Path $installed 'config.txt'
$log = Join-Path $installed 'logs\runtime.log'

Write-Host ("TestRoot=" + $testRoot)
$mcmAsm = [Reflection.Assembly]::LoadFrom($mcmPath)
$asm = [Reflection.Assembly]::LoadFrom($dll)
$rt = $asm.GetType('FreeBattleSize.RuntimeState', $true)
$settingsType = $asm.GetType('FreeBattleSize.FreeBattleSizeSettings', $true)
$static = [Reflection.BindingFlags]'Static,Public,NonPublic'
$instance = [Reflection.BindingFlags]'Instance,Public,NonPublic'

function Get-Field([string]$Name) {
    return $rt.GetField($Name, $static).GetValue($null)
}
function Set-Field([string]$Name, $Value) {
    $rt.GetField($Name, $static).SetValue($null, $Value)
}
function Get-Target { return [int](Get-Field 'Target') }
function Get-SkillCapEnabled { return [bool](Get-Field 'SkillCapEnabled') }
function Invoke-LoadConfig {
    [void]$rt.GetMethod('LoadConfig', $static).Invoke($null, @())
}

# --- Assembly and MCM schema contract ---------------------------------------
$references = @($asm.GetReferencedAssemblies() | ForEach-Object { $_.Name })
Check ($references -contains 'MCMv5') 'assembly references MCMv5'
Check ($references -contains 'TaleWorlds.CampaignSystem' -and $references -contains 'TaleWorlds.Localization') 'assembly references campaign and localization for the skill model patch'
Check ($settingsType.IsPublic -and $settingsType.IsSealed) 'settings type is public sealed'
Check ($settingsType.BaseType.IsGenericType -and $settingsType.BaseType.GetGenericArguments()[0] -eq $settingsType) 'settings derives from AttributeGlobalSettings<T>'
Check ((Get-Field 'Version') -ceq 'free-battle-size/0.2.4-skill-cap') 'runtime version is v0.2.4-skill-cap'
Check ((Get-Target) -eq 1500) 'RuntimeState.Target defaults to 1500'
Check ((Get-Field 'SkillCapLimit') -eq 1024) 'RuntimeState.SkillCapLimit is 1024 (engine skill table size)'
Check ((Get-SkillCapEnabled)) 'RuntimeState.SkillCapEnabled defaults to true'
Check (-not [bool](Get-Field 'SkillCapPatched')) 'RuntimeState.SkillCapPatched defaults to false before install'

$s = [Activator]::CreateInstance($settingsType)
Check ($s.TargetBattleSize -eq 1500) 'new settings object reads runtime default 1500'
Check ($s.PlayerSkillCapEnabled) 'new settings object reads runtime skill-cap default true'
Check ($s.Id -ceq 'FreeBattleSize') 'MCM settings Id'
Check ($s.DisplayName -ceq 'FreeBattleSize 战场人数') 'MCM display name'
Check ($s.FolderName -ceq 'FreeBattleSize') 'MCM folder name'
Check ($s.FormatType -ceq 'none') 'MCM format is none (no second JSON source of truth)'
$prop = $settingsType.GetProperty('TargetBattleSize')
$integerAttr = @($prop.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyIntegerAttribute' })
$groupAttr = @($prop.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
Check ($integerAttr.Count -eq 1) 'target property has one MCM SettingPropertyInteger attribute'
if ($integerAttr.Count -eq 1) {
    $a = $integerAttr[0]
    Check ($a.MinValue -eq 200 -and $a.MaxValue -eq 4000) 'MCM slider range is 200..4000'
    Check ($a.DisplayName -ceq '目标战场人数') 'MCM slider label'
    Check (-not $a.RequireRestart) 'MCM option does not require a restart'
    Check ($a.HintText.Contains('1500') -and $a.HintText.Contains('2000') -and $a.HintText.Contains('config.txt') -and $a.HintText.Contains('下一场野战')) 'MCM hint states tested tiers, persistence and next-battle effect'
}
Check ($groupAttr.Count -eq 1 -and $groupAttr[0].GroupName -ceq '战场人数') 'MCM property group'

$skillProp = $settingsType.GetProperty('PlayerSkillCapEnabled')
Check ($null -ne $skillProp -and $skillProp.PropertyType -eq [bool]) 'PlayerSkillCapEnabled is a bool property'
$boolAttr = @($skillProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyBoolAttribute' })
$skillGroupAttr = @($skillProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
Check ($boolAttr.Count -eq 1) 'skill-cap property has one MCM SettingPropertyBool attribute'
if ($boolAttr.Count -eq 1) {
    $b = $boolAttr[0]
    Check ($b.DisplayName -ceq '突破玩家技能上限') 'MCM skill-cap toggle label'
    Check (-not $b.RequireRestart) 'MCM skill-cap toggle does not require a restart'
    Check ($b.HintText.Contains('1024') -and $b.HintText.Contains('330') -and $b.HintText.Contains('主角') -and $b.HintText.Contains('config.txt') -and $b.HintText.Contains('无需重启') -and $b.HintText.Contains('同伴') -and $b.HintText.Contains('AI')) 'MCM skill-cap hint states limit, main-hero scope, persistence and restart policy'
}
Check ($skillGroupAttr.Count -eq 1 -and $skillGroupAttr[0].GroupName -ceq '技能上限' -and $skillGroupAttr[0].GroupOrder -eq 1) 'MCM skill-cap property group'
Check ($mcmAsm.GetName().Name -eq 'MCMv5') 'MCMv5 assembly loaded by tests'

# --- Loading the shipped config --------------------------------------------
$originalText = Read-Text $cfg
Check ($originalText.Contains('player_skill_cap_enabled=true')) 'shipped config.txt contains player_skill_cap_enabled=true'
Invoke-LoadConfig
Check ([bool](Get-Field 'Enabled')) 'shipped config.txt enables the module'
Check ((Get-Target) -eq 2000) 'shipped config.txt loads target 2000'
Check ((Get-SkillCapEnabled)) 'shipped config.txt enables the player skill-cap lift'
Check ((Get-Field 'ModuleRoot') -ceq (Resolve-Path -LiteralPath $installed).Path) 'RuntimeState.ModuleRoot follows moved artifacts'
$s.TargetBattleSize = 1500
Check ($s.TargetBattleSize -eq 1500) 'UI setter updates bound property to 1500'
Check ((Get-Target) -eq 1500) 'UI setter publishes 1500 to RuntimeState.Target (next getter read)'
$expected = $originalText.Replace('target_battle_size=2000', 'target_battle_size=1500')
Check ((Read-Text $cfg) -ceq $expected) 'atomic save changes only target value and preserves comments/enabled/line endings'
Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after success'
$logText = Get-LogText $log
$expectedLog = 'CONFIG_UI_SET old=2000 requested=1500 applied=1500 persisted=true path=' + $cfg + ' next_battle=true'
Check ($logText.Contains($expectedLog)) 'success log records old/new/persisted/path/next_battle'
Check (([Activator]::CreateInstance($settingsType)).TargetBattleSize -eq 1500) 'new settings instance reads updated runtime target'

# --- Boundaries, clamping, repeated writes --------------------------------
$s.TargetBattleSize = 200
Check ($s.TargetBattleSize -eq 200 -and (Get-Target) -eq 200 -and (Read-Text $cfg).Contains('target_battle_size=200')) 'lower boundary 200 persists'
$s.TargetBattleSize = 4000
Check ($s.TargetBattleSize -eq 4000 -and (Get-Target) -eq 4000 -and (Read-Text $cfg).Contains('target_battle_size=4000')) 'upper boundary 4000 persists'
$s.TargetBattleSize = 5678
Check ($s.TargetBattleSize -eq 4000 -and (Get-Target) -eq 4000 -and (Read-Text $cfg).Contains('target_battle_size=4000')) 'out-of-range high request clamps to 4000 everywhere'
$s.TargetBattleSize = 1
Check ($s.TargetBattleSize -eq 200 -and (Get-Target) -eq 200 -and (Read-Text $cfg).Contains('target_battle_size=200')) 'out-of-range low request clamps to 200 everywhere'
$s.TargetBattleSize = 2000
Check ($s.TargetBattleSize -eq 2000 -and (Read-Text $cfg) -ceq $originalText) 'switching back to 2000 restores shipped config bytes'
Check (-not (Get-LogText $log).Contains('CONFIG_UI_SET_FAILED')) 'no failed-write log during successful round trips'

# --- Skill-cap toggle persists and restores only its own key --------------
$s.PlayerSkillCapEnabled = $false
Check (-not $s.PlayerSkillCapEnabled -and -not (Get-SkillCapEnabled)) 'UI toggle publishes false to runtime'
$expectedSkillOff = $originalText.Replace('player_skill_cap_enabled=true', 'player_skill_cap_enabled=false')
Check ((Read-Text $cfg) -ceq $expectedSkillOff) 'skill-cap save changes only its value and preserves comments/newlines'
Check ((Get-Target) -eq 2000 -and (Read-Text $cfg).Contains('target_battle_size=2000')) 'skill-cap save keeps the target value'
Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after skill-cap success'
$expectedSkillLog = 'SKILL_CAP_UI_SET old=true requested=false applied=false persisted=true path=' + $cfg + ' next_skill_gain=true'
Check ((Get-LogText $log).Contains($expectedSkillLog)) 'skill-cap success log records old/new/persisted/path'
Check (-not ([Activator]::CreateInstance($settingsType)).PlayerSkillCapEnabled) 'new settings instance reads updated runtime skill-cap'
$s.TargetBattleSize = 1800
Check ((Read-Text $cfg).Contains('target_battle_size=1800') -and (Read-Text $cfg).Contains('player_skill_cap_enabled=false')) 'target edit preserves skill-cap=false'
$s.TargetBattleSize = 2000
Check ((Read-Text $cfg) -ceq $expectedSkillOff) 'target round trip preserves skill-cap=false bytes'
$s.PlayerSkillCapEnabled = $true
Check ($s.PlayerSkillCapEnabled -and (Get-SkillCapEnabled)) 'UI toggle publishes true to runtime'
Check ((Read-Text $cfg) -ceq $originalText) 'toggling skill-cap back to true restores shipped config bytes'

# --- Failed write keeps old live target and old config ---------------------
$beforeFailure = Read-Text $cfg
$lock = [IO.FileStream]::new($cfg, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
try {
    $s.TargetBattleSize = 3000
    Check ($s.TargetBattleSize -eq 2000) 'bound property stays 2000 after failed write'
    Check ((Get-Target) -eq 2000) 'runtime target stays 2000 after failed write'
} finally {
    $lock.Dispose()
}
Check ((Read-Text $cfg) -ceq $beforeFailure) 'config bytes unchanged after failed write'
Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after failed write'
$logText = Get-LogText $log
Check ($logText.Contains('CONFIG_UI_SET_FAILED old=2000 requested=3000 applied=2000 persisted=false error=')) 'failure log keeps old target and marks persisted=false'

# --- Failed skill-cap write keeps old live state and old config ------------
$beforeSkillFailure = Read-Text $cfg
$lock = [IO.FileStream]::new($cfg, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
try {
    $s.PlayerSkillCapEnabled = $false
    Check ($s.PlayerSkillCapEnabled) 'bound skill-cap stays true after failed write'
    Check ((Get-SkillCapEnabled)) 'runtime skill-cap stays true after failed write'
} finally {
    $lock.Dispose()
}
Check ((Read-Text $cfg) -ceq $beforeSkillFailure) 'config bytes unchanged after failed skill-cap write'
Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after failed skill-cap write'
Check ((Get-LogText $log).Contains('SKILL_CAP_UI_SET_FAILED old=true requested=false applied=true persisted=false error=')) 'skill-cap failure log keeps old state and marks persisted=false'

# --- Missing ModuleRoot is rejected without touching disk -------------------
$rootField = $rt.GetField('ModuleRoot', $static)
$logField = $rt.GetField('LogPath', $static)
$rootField.SetValue($null, '')
try {
    $s.TargetBattleSize = 1700
    Check ($s.TargetBattleSize -eq 2000 -and (Get-Target) -eq 2000) 'unavailable module root leaves target at 2000'
    $s.PlayerSkillCapEnabled = $false
    Check ($s.PlayerSkillCapEnabled -and (Get-SkillCapEnabled)) 'unavailable module root leaves skill-cap at true'
} finally {
    $rootField.SetValue($null, $installed)
}
Check ((Get-LogText $log).Contains('CONFIG_UI_SET_REJECTED old=2000 requested=1700 reason=module-root-unavailable')) 'unavailable module root is logged as rejected'
Check ((Get-LogText $log).Contains('SKILL_CAP_UI_SET_REJECTED old=true requested=false reason=module-root-unavailable')) 'unavailable module root skill-cap is logged as rejected'
Check ((Read-Text $cfg) -ceq $beforeFailure) 'rejected write leaves existing config bytes unchanged'

# --- First save with no config.txt creates enabled defaults ----------------
$fresh = Join-Path $testRoot 'fresh-module'
[void][IO.Directory]::CreateDirectory($fresh)
$freshCfg = Join-Path $fresh 'config.txt'
$freshLog = Join-Path $fresh 'logs\runtime.log'
$rootField.SetValue($null, $fresh)
$logField.SetValue($null, $freshLog)
try {
    $s.TargetBattleSize = 2500
    Check ($s.TargetBattleSize -eq 2500 -and (Get-Target) -eq 2500) 'first UI save without config.txt publishes 2500'
    Check ([IO.File]::Exists($freshCfg)) 'first UI save without config.txt creates it'
    $t = Read-Text $freshCfg
    Check ($t.Contains('enabled=true') -and $t.Contains('target_battle_size=2500') -and $t.StartsWith('# FreeBattleSize 0.2.4')) 'created config is enabled with 2500 and v0.2.4 comments'
    Check ($t.Contains('player_skill_cap_enabled=true') -and $t.Contains("Raise the main hero's learning limit")) 'created config ships the skill-cap lift enabled'
    Check ((Get-LogText $freshLog).Contains('CONFIG_UI_SET old=2000 requested=2500 applied=2500 persisted=true')) 'first-save log uses previous in-memory target'

    # Missing target key: keep all bytes and append one CRLF line.
    [IO.File]::WriteAllText($freshCfg, "# custom header`r`nenabled=false`r`n", [Text.UTF8Encoding]::new($false))
    $s.TargetBattleSize = 1700
    Check ((Read-Text $freshCfg) -ceq "# custom header`r`nenabled=false`r`ntarget_battle_size=1700`r`n") 'missing target appends one line and preserves enabled=false/comments'

    # LF-only file without trailing newline: append a newline, the key and a final newline.
    [IO.File]::WriteAllText($freshCfg, "enabled=true`n# custom tail", [Text.UTF8Encoding]::new($false))
    $s.TargetBattleSize = 1800
    Check ((Read-Text $freshCfg) -ceq "enabled=true`n# custom tail`ntarget_battle_size=1800`n") 'missing target with LF and no trailing newline is appended cleanly'

    # Duplicate whitespace-padded keys: replace every value while preserving prefixes and everything else.
    $dupBefore = "# head`nenabled=false`n  target_battle_size = 1234   `r`n# middle`ntarget_battle_size=1500`n# tail`n"
    $dupExpected = "# head`nenabled=false`n  target_battle_size = 1900`r`n# middle`ntarget_battle_size=1900`n# tail`n"
    [IO.File]::WriteAllText($freshCfg, $dupBefore, [Text.UTF8Encoding]::new($false))
    $s.TargetBattleSize = 1900
    Check ((Read-Text $freshCfg) -ceq $dupExpected) 'all duplicate/whitespace target lines are replaced, other bytes preserved'
    Check ($s.TargetBattleSize -eq 1900 -and (Get-Target) -eq 1900) 'duplicate-key file update publishes 1900'
    Check (@(Get-AtomicSidecars $fresh).Count -eq 0) 'fresh-module writes leave no temp or backup files'

    # Skill-cap key missing: append only that key, keep CRLF and other lines.
    [IO.File]::WriteAllText($freshCfg, "# custom header`r`nenabled=true`r`ntarget_battle_size=1500`r`n", [Text.UTF8Encoding]::new($false))
    $s.PlayerSkillCapEnabled = $false
    Check ((Read-Text $freshCfg) -ceq "# custom header`r`nenabled=true`r`ntarget_battle_size=1500`r`nplayer_skill_cap_enabled=false`r`n") 'missing skill-cap key appends one lowercase false line'
    $s.TargetBattleSize = 1600
    Check ((Read-Text $freshCfg) -ceq "# custom header`r`nenabled=true`r`ntarget_battle_size=1600`r`nplayer_skill_cap_enabled=false`r`n") 'target edit after missing skill-cap key preserves both values'
    $s.PlayerSkillCapEnabled = $true
    Check ((Read-Text $freshCfg) -ceq "# custom header`r`nenabled=true`r`ntarget_battle_size=1600`r`nplayer_skill_cap_enabled=true`r`n") 'skill-cap toggle true replaces only its value'
    Check ($s.PlayerSkillCapEnabled -and (Get-SkillCapEnabled) -and $s.TargetBattleSize -eq 1600) 'fresh skill-cap edits publish runtime state'

    # Duplicate whitespace-padded skill-cap keys, LF-only without trailing newline.
    $skillDupBefore = "enabled=true`n  player_skill_cap_enabled = true   `n# middle`ntarget_battle_size=1500`nplayer_skill_cap_enabled=true"
    $skillDupExpected = "enabled=true`n  player_skill_cap_enabled = false`n# middle`ntarget_battle_size=1500`nplayer_skill_cap_enabled=false"
    [IO.File]::WriteAllText($freshCfg, $skillDupBefore, [Text.UTF8Encoding]::new($false))
    $s.PlayerSkillCapEnabled = $false
    Check ((Read-Text $freshCfg) -ceq $skillDupExpected) 'all duplicate/whitespace skill-cap lines are replaced, LF/no-tail bytes preserved'
    Check (@(Get-AtomicSidecars $fresh).Count -eq 0) 'skill-cap writes leave no temp or backup files'
    Check ((Get-LogText $freshLog).Contains('SKILL_CAP_UI_SET old=true requested=false applied=false persisted=true path=' + $freshCfg)) 'fresh skill-cap save logs persisted=true with path'
} finally {
    $rootField.SetValue($null, $installed)
    $logField.SetValue($null, $log)
}

# --- Early-constructed MCM settings object reconciles after LoadConfig ------
Invoke-LoadConfig
Check ((Get-Target) -eq 2000) 'reloaded shipped config returns runtime target to 2000'
Check ((Get-SkillCapEnabled)) 'reloaded shipped config returns runtime skill-cap to true'
$early = [Activator]::CreateInstance($settingsType)
Check ($early.TargetBattleSize -eq 2000) 'early settings object starts at 2000'
Check ($early.PlayerSkillCapEnabled) 'early settings object starts with skill-cap true'
$reconcile = $settingsType.GetMethod('ReconcileFromRuntime', $instance)
[void]$reconcile.Invoke($early, @(1500))
Check ($early.TargetBattleSize -eq 1500) 'ReconcileFromRuntime adopts loaded target 1500 without writing'
$reconcileSkill = $settingsType.GetMethod('ReconcilePlayerSkillCapFromRuntime', $instance)
[void]$reconcileSkill.Invoke($early, @($false))
Check (-not $early.PlayerSkillCapEnabled) 'ReconcilePlayerSkillCapFromRuntime adopts false without writing'
Check ((Get-SkillCapEnabled)) 'ReconcilePlayerSkillCapFromRuntime leaves runtime state unchanged'
[void]$reconcileSkill.Invoke($early, @($true))
Check ($early.PlayerSkillCapEnabled) 'ReconcilePlayerSkillCapFromRuntime adopts true again'
Check ((Read-Text $cfg) -ceq $originalText) 'reconcile methods are read-only for config.txt'

# --- Skill-cap patch contract (game assemblies resolved from the bin) -------
$harmonyPath = Join-Path $gameRoot 'Modules\Bannerlord.Harmony\bin\Win64_Shipping_Client\0Harmony.dll'
Check ([IO.File]::Exists($harmonyPath)) 'Harmony assembly is available for the offline patch-contract check'
if ([IO.File]::Exists($harmonyPath)) {
    $hAsm = [Reflection.Assembly]::LoadFrom($harmonyPath)
    $skillType = $asm.GetType('FreeBattleSize.SkillCapPatches', $true)
    Check ($null -ne $skillType) 'SkillCapPatches type exists in the built assembly'
    $postfixMethod = $skillType.GetMethod('CalculateLearningLimitPostfix', $static)
    Check ($null -ne $postfixMethod) 'CalculateLearningLimitPostfix exists'
    if ($null -ne $postfixMethod) {
        $ps = @($postfixMethod.GetParameters())
        $okShape = ($ps.Count -eq 2)
        if ($okShape) {
            $okShape = $ps[0].ParameterType.IsByRef -and ($ps[0].ParameterType.GetElementType().FullName -ceq 'TaleWorlds.CampaignSystem.ExplainedNumber') -and $ps[1].ParameterType.IsGenericType
            if ($okShape) {
                $okShape = ($ps[1].ParameterType.GetGenericTypeDefinition().FullName -ceq 'TaleWorlds.Core.IReadOnlyPropertyOwner`1') -and ($ps[1].ParameterType.GetGenericArguments()[0].FullName -ceq 'TaleWorlds.Core.CharacterAttribute')
            }
        }
        Check $okShape 'postfix is (ref ExplainedNumber __result, IReadOnlyPropertyOwner<CharacterAttribute> characterAttributes)'
    }
    $campAsm = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.CampaignSystem' } | Select-Object -First 1
    if ($null -eq $campAsm) { $campAsm = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.CampaignSystem.dll')) }
    $explainedType = $campAsm.GetType('TaleWorlds.CampaignSystem.ExplainedNumber', $true)
    $raise = $skillType.GetMethod('RaiseLearningLimit', $static)
    $en = [Activator]::CreateInstance($explainedType, [object[]]@([single]330.4, [bool]$false, $null))
    $raiseArgs = [object[]]@($en, [single]1024, $null)
    [void]$raise.Invoke($null, $raiseArgs)
    Check ([Math]::Abs([single]$raiseArgs[0].ResultNumber - 1024) -lt 0.001) 'RaiseLearningLimit lifts a 330.4 learning limit to 1024 using a real ExplainedNumber'
    $enHigh = [Activator]::CreateInstance($explainedType, [object[]]@([single]1200, [bool]$false, $null))
    $raiseHighArgs = [object[]]@($enHigh, [single]1024, $null)
    [void]$raise.Invoke($null, $raiseHighArgs)
    Check ([Math]::Abs([single]$raiseHighArgs[0].ResultNumber - 1200) -lt 0.001) 'RaiseLearningLimit never lowers a limit already above 1024'

    # Disabled/unpatched guards: with SkillCapPatched=false the postfix must not change the result.
    $enOff = [Activator]::CreateInstance($explainedType, [object[]]@([single]300, [bool]$false, $null))
    $offArgs = [object[]]@($enOff, $null)
    [void]$postfixMethod.Invoke($null, $offArgs)
    Check ([Math]::Abs([single]$offArgs[0].ResultNumber - 300) -lt 0.001) 'postfix leaves the learning limit unchanged while not patched'

    $harmonyType = $hAsm.GetType('HarmonyLib.Harmony', $true)
    $harmonyId = [string](Get-Field 'HarmonyId')
    $harmony = [Activator]::CreateInstance($harmonyType, [object[]]@($harmonyId))
    $install = $skillType.GetMethod('TryInstall', $static)
    $installOk = [bool]$install.Invoke($null, [object[]]@($harmony))
    Check ($installOk -and [bool](Get-Field 'SkillCapPatched')) 'TryInstall patches DefaultCharacterDevelopmentModel.CalculateLearningLimit'
    Check ((Get-LogText $log).Contains('SKILL_CAP_PATCH_OK harmony=' + $harmonyId + ' method=DefaultCharacterDevelopmentModel.CalculateLearningLimit max=1024 scope=main-hero-only enabled=True')) 'SKILL_CAP_PATCH_OK log records the patch target, limit and main-hero scope'
    $modelType = $campAsm.GetType('TaleWorlds.CampaignSystem.GameComponents.DefaultCharacterDevelopmentModel', $true)
    $targetMethod = $modelType.GetMethod('CalculateLearningLimit')
    $ppType = $hAsm.GetType('HarmonyLib.PatchProcessor', $true)
    $getPatchInfo = $ppType.GetMethod('GetPatchInfo', $static)
    $patches = $getPatchInfo.Invoke($null, [object[]]@($targetMethod))
    $ourPostfixes = @($patches.Postfixes | Where-Object { $_.owner -ceq $harmonyId -and $_.PatchMethod -ceq $postfixMethod })
    Check ($null -ne $patches -and $ourPostfixes.Count -eq 1) 'Harmony reports exactly one installed FreeBattleSize postfix on CalculateLearningLimit'

    # With the patch installed but no live campaign, the postfix still returns safely unchanged.
    $enIdle = [Activator]::CreateInstance($explainedType, [object[]]@([single]300, [bool]$false, $null))
    $idleArgs = [object[]]@($enIdle, $null)
    [void]$postfixMethod.Invoke($null, $idleArgs)
    Check ([Math]::Abs([single]$idleArgs[0].ResultNumber - 300) -lt 0.001) 'installed postfix returns unchanged when Campaign.Current is unavailable'
}

Write-Host ("RESULT passed=" + $script:Passed + " failed=" + $script:Failed + " testRoot=" + $testRoot)
if ($script:Failed -gt 0) { exit 1 }
exit 0
