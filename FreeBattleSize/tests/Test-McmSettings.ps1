[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ArtifactsDir,
    [Parameter(Mandatory = $true)]
    [string]$McmDll
)

# Offline contract tests for the v0.2.3 MCM settings page and its config.txt
# persistence. These do not start Bannerlord or touch the installed mod.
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
function Invoke-LoadConfig {
    [void]$rt.GetMethod('LoadConfig', $static).Invoke($null, @())
}

# --- Assembly and MCM schema contract ---------------------------------------
$references = @($asm.GetReferencedAssemblies() | ForEach-Object { $_.Name })
Check ($references -contains 'MCMv5') 'assembly references MCMv5'
Check ($settingsType.IsPublic -and $settingsType.IsSealed) 'settings type is public sealed'
Check ($settingsType.BaseType.IsGenericType -and $settingsType.BaseType.GetGenericArguments()[0] -eq $settingsType) 'settings derives from AttributeGlobalSettings<T>'
Check ((Get-Field 'Version') -ceq 'free-battle-size/0.2.3-mcm-options') 'runtime version is v0.2.3-mcm-options'
Check ((Get-Target) -eq 1500) 'RuntimeState.Target defaults to 1500'

$s = [Activator]::CreateInstance($settingsType)
Check ($s.TargetBattleSize -eq 1500) 'new settings object reads runtime default 1500'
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
Check ($mcmAsm.GetName().Name -eq 'MCMv5') 'MCMv5 assembly loaded by tests'

# --- Loading the shipped config --------------------------------------------
$originalText = Read-Text $cfg
Invoke-LoadConfig
Check ([bool](Get-Field 'Enabled')) 'shipped config.txt enables the module'
Check ((Get-Target) -eq 2000) 'shipped config.txt loads target 2000'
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

# --- Missing ModuleRoot is rejected without touching disk -------------------
$rootField = $rt.GetField('ModuleRoot', $static)
$logField = $rt.GetField('LogPath', $static)
$rootField.SetValue($null, '')
try {
    $s.TargetBattleSize = 1700
    Check ($s.TargetBattleSize -eq 2000 -and (Get-Target) -eq 2000) 'unavailable module root leaves target at 2000'
} finally {
    $rootField.SetValue($null, $installed)
}
Check ((Get-LogText $log).Contains('CONFIG_UI_SET_REJECTED old=2000 requested=1700 reason=module-root-unavailable')) 'unavailable module root is logged as rejected'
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
    Check ($t.Contains('enabled=true') -and $t.Contains('target_battle_size=2500') -and $t.StartsWith('# FreeBattleSize 0.2.3')) 'created config is enabled with 2500 and v0.2.3 comments'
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
} finally {
    $rootField.SetValue($null, $installed)
    $logField.SetValue($null, $log)
}

# --- Early-constructed MCM settings object reconciles after LoadConfig ------
Invoke-LoadConfig
Check ((Get-Target) -eq 2000) 'reloaded shipped config returns runtime target to 2000'
$early = [Activator]::CreateInstance($settingsType)
Check ($early.TargetBattleSize -eq 2000) 'early settings object starts at 2000'
$reconcile = $settingsType.GetMethod('ReconcileFromRuntime', $instance)
[void]$reconcile.Invoke($early, @(1500))
Check ($early.TargetBattleSize -eq 1500) 'ReconcileFromRuntime adopts loaded target 1500 without writing'
Check ((Read-Text $cfg) -ceq $originalText) 'ReconcileFromRuntime is read-only for config.txt'

Write-Host ("RESULT passed=" + $script:Passed + " failed=" + $script:Failed + " testRoot=" + $testRoot)
if ($script:Failed -gt 0) { exit 1 }
exit 0
