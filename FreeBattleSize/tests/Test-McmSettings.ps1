[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ArtifactsDir,
    [Parameter(Mandatory = $true)]
    [string]$McmDll,
    [string]$GameBinDir = ''
)

# Offline contract tests for the v0.2.8 MCM settings page (field battle size plus a
# separate siege/defence/sally-out battle size), its config.txt persistence, the
# player skill-cap patch contract, the player riding-maneuver cap patch contract
# and the rider-removed mount-death patch contract.
# These do not start Bannerlord or touch the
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
function Get-SiegeTarget {
    $f = $rt.GetField('SiegeTarget', $static)
    if ($null -eq $f) { return $null }
    return [int]$f.GetValue($null)
}
function Get-SiegeSetting([object]$Settings) {
    $p = $Settings.GetType().GetProperty('SiegeBattleSize')
    if ($null -eq $p) { return $null }
    return [int]$p.GetValue($Settings)
}
function Set-SiegeSetting([object]$Settings, [int]$Value) {
    $p = $Settings.GetType().GetProperty('SiegeBattleSize')
    if ($null -eq $p) { return }
    [void]$p.SetValue($Settings, $Value)
}
function Get-SkillCapEnabled { return [bool](Get-Field 'SkillCapEnabled') }
function Get-RideField([string]$Name) {
    $f = $rt.GetField($Name, $static)
    if ($null -eq $f) { return $null }
    return $f.GetValue($null)
}
function Set-RideCompatField([string]$Name, $Value) {
    $f = $rt.GetField($Name, $static)
    if ($null -ne $f) { $f.SetValue($null, $Value) }
}
function Invoke-LoadConfig {
    [void]$rt.GetMethod('LoadConfig', $static).Invoke($null, @())
}

# --- Assembly and MCM schema contract ---------------------------------------
$references = @($asm.GetReferencedAssemblies() | ForEach-Object { $_.Name })
Check ($references -contains 'MCMv5') 'assembly references MCMv5'
Check ($references -contains 'TaleWorlds.CampaignSystem' -and $references -contains 'TaleWorlds.Localization') 'assembly references campaign and localization for the skill model patch'
Check ($references -contains 'TaleWorlds.CampaignSystem.ViewModelCollection' -and $references -contains 'TaleWorlds.Core.ViewModelCollection') 'assembly references the view-model collections for the skill sheet and tooltip hooks'
Check ($settingsType.IsPublic -and $settingsType.IsSealed) 'settings type is public sealed'
Check ($settingsType.BaseType.IsGenericType -and $settingsType.BaseType.GetGenericArguments()[0] -eq $settingsType) 'settings derives from AttributeGlobalSettings<T>'
Check ((Get-Field 'Version') -ceq 'free-battle-size/0.2.8-mount-death') 'runtime version is v0.2.8-mount-death'
Check ((Get-Target) -eq 1500) 'RuntimeState.Target defaults to 1500'
Check ((Get-SiegeTarget) -eq 1000) 'RuntimeState.SiegeTarget defaults to 1000'
Check ((Get-Field 'SkillCapLimit') -eq 1024) 'RuntimeState.SkillCapLimit is 1024 (engine skill table size)'
Check ((Get-SkillCapEnabled)) 'RuntimeState.SkillCapEnabled defaults to true'
Check (-not [bool](Get-Field 'SkillCapPatched')) 'RuntimeState.SkillCapPatched defaults to false before install'
Check ((Get-RideField 'RidingCapMin') -eq 100 -and (Get-RideField 'RidingCapMax') -eq 1024) 'RuntimeState riding cap range is 100..1024'
Check ((Get-RideField 'RidingCap') -eq 330) 'RuntimeState.RidingCap defaults to 330'
Check ((Get-RideField 'RidingCapEnabled') -eq $true) 'RuntimeState.RidingCapEnabled defaults to true'
Check ((Get-RideField 'RidingCapPatched') -eq $false) 'RuntimeState.RidingCapPatched defaults to false before install'

$s = [Activator]::CreateInstance($settingsType)
Check ($s.TargetBattleSize -eq 1500) 'new settings object reads runtime default 1500'
Check ((Get-SiegeSetting $s) -eq 1000) 'new settings object reads runtime siege default 1000'
Check ($s.PlayerSkillCapEnabled) 'new settings object reads runtime skill-cap default true'
$rideCapProp = $settingsType.GetProperty('PlayerRidingCap')
$rideToggleProp = $settingsType.GetProperty('PlayerRidingCapEnabled')
$hasRideUI = ($null -ne $rideCapProp -and $null -ne $rideToggleProp)
if ($hasRideUI) {
    Check ($s.PlayerRidingCap -eq 330) 'new settings object reads runtime riding cap default 330'
    Check ($s.PlayerRidingCapEnabled) 'new settings object reads runtime riding toggle default true'
}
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

$siegeProp = $settingsType.GetProperty('SiegeBattleSize')
Check ($null -ne $siegeProp -and $siegeProp.PropertyType -eq [int]) 'SiegeBattleSize is an int property'
$siegeAttr = @()
$siegeGroupAttr = @()
if ($null -ne $siegeProp) {
    $siegeAttr = @($siegeProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyIntegerAttribute' })
    $siegeGroupAttr = @($siegeProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
}
Check ($siegeAttr.Count -eq 1) 'siege property has one MCM SettingPropertyInteger attribute'
if ($siegeAttr.Count -eq 1) {
    $sa = $siegeAttr[0]
    Check ($sa.MinValue -eq 200 -and $sa.MaxValue -eq 4000) 'MCM siege range is 200..4000'
    Check ($sa.DisplayName -ceq '攻城/守城战场人数') 'MCM siege slider label'
    Check (-not $sa.RequireRestart) 'MCM siege option does not require a restart'
    Check ($sa.HintText.Contains('1000') -and $sa.HintText.Contains('2000') -and $sa.HintText.Contains('出城迎击') -and $sa.HintText.Contains('config.txt') -and $sa.HintText.Contains('下一场')) 'MCM siege hint states default, sally-out scope, persistence and next-battle effect'
}
Check ($siegeGroupAttr.Count -eq 1 -and $siegeGroupAttr[0].GroupName -ceq '战场人数' -and $siegeGroupAttr[0].GroupOrder -eq 0) 'MCM siege property group matches the battlefield-size group'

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

$rideCapAttr = @()
$rideCapGroupAttr = @()
if ($null -ne $rideCapProp) {
    $rideCapAttr = @($rideCapProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyIntegerAttribute' })
    $rideCapGroupAttr = @($rideCapProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
}
Check ($null -ne $rideCapProp -and $rideCapProp.PropertyType -eq [int]) 'PlayerRidingCap is an int property'
Check ($rideCapAttr.Count -eq 1) 'riding cap property has one MCM SettingPropertyInteger attribute'
if ($rideCapAttr.Count -eq 1) {
    $ra = $rideCapAttr[0]
    Check ($ra.MinValue -eq 100 -and $ra.MaxValue -eq 1024) 'MCM riding cap slider range is 100..1024'
    Check ($ra.DisplayName -ceq '骑术操控等级上限') 'MCM riding cap slider label'
    Check (-not $ra.RequireRestart) 'MCM riding cap option does not require a restart'
    Check ($ra.HintText.Contains('330') -and $ra.HintText.Contains('1024') -and $ra.HintText.Contains('骑术') -and $ra.HintText.Contains('config.txt') -and $ra.HintText.Contains('下一场') -and $ra.HintText.Contains('无需重启') -and $ra.HintText.Contains('同伴') -and $ra.HintText.Contains('AI') -and $ra.HintText.Contains('升级')) 'MCM riding cap hint states default, range, scope, persistence and restart policy'
}
Check ($rideCapGroupAttr.Count -eq 1 -and $rideCapGroupAttr[0].GroupName -ceq '骑术操控' -and $rideCapGroupAttr[0].GroupOrder -eq 2) 'MCM riding cap property group'

$rideToggleAttr = @()
$rideToggleGroupAttr = @()
if ($null -ne $rideToggleProp) {
    $rideToggleAttr = @($rideToggleProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyBoolAttribute' })
    $rideToggleGroupAttr = @($rideToggleProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
}
Check ($null -ne $rideToggleProp -and $rideToggleProp.PropertyType -eq [bool]) 'PlayerRidingCapEnabled is a bool property'
Check ($rideToggleAttr.Count -eq 1) 'riding cap toggle has one MCM SettingPropertyBool attribute'
if ($rideToggleAttr.Count -eq 1) {
    $rtAttr = $rideToggleAttr[0]
    Check ($rtAttr.DisplayName -ceq '限制骑术操控') 'MCM riding cap toggle label'
    Check (-not $rtAttr.RequireRestart) 'MCM riding cap toggle does not require a restart'
    Check ($rtAttr.HintText.Contains('玩家') -and $rtAttr.HintText.Contains('转向') -and $rtAttr.HintText.Contains('升级') -and $rtAttr.HintText.Contains('config.txt') -and $rtAttr.HintText.Contains('下一场') -and $rtAttr.HintText.Contains('无需重启') -and $rtAttr.HintText.Contains('同伴') -and $rtAttr.HintText.Contains('AI')) 'MCM riding toggle hint states scope, what is capped, persistence and restart policy'
}
Check ($rideToggleGroupAttr.Count -eq 1 -and $rideToggleGroupAttr[0].GroupName -ceq '骑术操控' -and $rideToggleGroupAttr[0].GroupOrder -eq 2) 'MCM riding toggle property group'

# --- Loading the shipped config --------------------------------------------
$originalText = Read-Text $cfg
Check ($originalText.Contains('# FreeBattleSize 0.2.8')) 'shipped config.txt header names 0.2.8'
Check ($originalText.Contains('player_skill_cap_enabled=true')) 'shipped config.txt contains player_skill_cap_enabled=true'
Check ($originalText.Contains('siege_battle_size=1000')) 'shipped config.txt contains siege_battle_size=1000'
Check ($originalText.Contains('player_riding_cap=330')) 'shipped config.txt contains player_riding_cap=330'
Check ($originalText.Contains('player_riding_cap_enabled=true')) 'shipped config.txt contains player_riding_cap_enabled=true'
Invoke-LoadConfig
Check ([bool](Get-Field 'Enabled')) 'shipped config.txt enables the module'
Check ((Get-Target) -eq 2000) 'shipped config.txt loads target 2000'
Check ((Get-SiegeTarget) -eq 1000) 'shipped config.txt loads siege target 1000'
Check ((Get-SkillCapEnabled)) 'shipped config.txt enables the player skill-cap lift'
Check ((Get-Field 'ModuleRoot') -ceq (Resolve-Path -LiteralPath $installed).Path) 'RuntimeState.ModuleRoot follows moved artifacts'
Check ((Get-RideField 'RidingCap') -eq 330 -and (Get-RideField 'RidingCapEnabled') -eq $true) 'shipped config.txt loads riding cap 330 and toggle true'

# --- Load clamps both targets independently --------------------------------
[IO.File]::WriteAllText($cfg, "enabled=true`r`ntarget_battle_size=9999`r`nsiege_battle_size=1`r`nplayer_skill_cap_enabled=true`r`n", [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-Target) -eq 4000) 'config target above range clamps to 4000 on load'
Check ((Get-SiegeTarget) -eq 200) 'config siege below range clamps to 200 on load'
$clampLog = Get-LogText $log
Check ($clampLog.Contains('CONFIG_RANGE_CLAMP key=target_battle_size requested=9999 min=200 max=4000')) 'target clamp log names key and bounds'
Check ($clampLog.Contains('CONFIG_RANGE_CLAMP key=siege_battle_size requested=1 min=200 max=4000')) 'siege clamp log names key and bounds'
[IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-Target) -eq 2000 -and (Get-SiegeTarget) -eq 1000) 'restoring shipped config restores both runtime targets'

# --- Riding cap config loads, clamps and defaults independently ------------
$rideSavedText = $originalText
[IO.File]::WriteAllText($cfg, $originalText.Replace('player_riding_cap=330', 'player_riding_cap=9999'), [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-RideField 'RidingCap') -eq 1024) 'config riding cap above range clamps to 1024'
Check ((Get-LogText $log).Contains('CONFIG_RANGE_CLAMP key=player_riding_cap requested=9999 min=100 max=1024')) 'riding cap high clamp log names key and bounds'
[IO.File]::WriteAllText($cfg, $originalText.Replace('player_riding_cap=330', 'player_riding_cap=50'), [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-RideField 'RidingCap') -eq 100) 'config riding cap below range clamps to 100'
Check ((Get-LogText $log).Contains('CONFIG_RANGE_CLAMP key=player_riding_cap requested=50 min=100 max=1024')) 'riding cap low clamp log names key and bounds'
[IO.File]::WriteAllText($cfg, "enabled=true`r`ntarget_battle_size=2000`r`n", [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-RideField 'RidingCap') -eq 330 -and (Get-RideField 'RidingCapEnabled') -eq $true) 'missing riding keys fall back to 330 and true'
[IO.File]::WriteAllText($cfg, $originalText.Replace('player_riding_cap_enabled=true', 'player_riding_cap_enabled=false'), [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-RideField 'RidingCapEnabled') -eq $false) 'config player_riding_cap_enabled=false disables the riding cap'
[IO.File]::WriteAllText($cfg, $rideSavedText, [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-RideField 'RidingCap') -eq 330 -and (Get-RideField 'RidingCapEnabled') -eq $true -and (Get-Target) -eq 2000) 'restoring shipped config restores riding defaults and target'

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

# --- Siege/defence/sally-out size is a separate persisted setting ----------
$siegeExpected = $originalText.Replace('siege_battle_size=1000', 'siege_battle_size=2000')
Set-SiegeSetting $s 2000
Check ((Get-SiegeSetting $s) -eq 2000) 'UI setter updates the siege property to 2000'
Check ((Get-SiegeTarget) -eq 2000) 'UI setter publishes 2000 to RuntimeState.SiegeTarget (next getter read)'
Check ((Get-Target) -eq 2000) 'siege edit leaves the field target untouched at 2000'
Check ((Read-Text $cfg) -ceq $siegeExpected) 'siege save changes only the siege value and preserves comments/other keys/line endings'
Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after siege success'
$siegeLogText = Get-LogText $log
$expectedSiegeLog = 'SIEGE_CONFIG_UI_SET old=1000 requested=2000 applied=2000 persisted=true path=' + $cfg + ' next_battle=true'
Check ($siegeLogText.Contains($expectedSiegeLog)) 'siege success log records old/new/persisted/path/next_battle'
Check ((Get-SiegeSetting ([Activator]::CreateInstance($settingsType))) -eq 2000) 'new settings instance reads updated runtime siege target'
Set-SiegeSetting $s 200
Check ((Get-SiegeSetting $s) -eq 200 -and (Get-SiegeTarget) -eq 200 -and (Read-Text $cfg).Contains('siege_battle_size=200')) 'siege lower boundary 200 persists'
Set-SiegeSetting $s 4000
Check ((Get-SiegeSetting $s) -eq 4000 -and (Get-SiegeTarget) -eq 4000 -and (Read-Text $cfg).Contains('siege_battle_size=4000')) 'siege upper boundary 4000 persists'
Set-SiegeSetting $s 5678
Check ((Get-SiegeSetting $s) -eq 4000 -and (Get-SiegeTarget) -eq 4000 -and (Read-Text $cfg).Contains('siege_battle_size=4000')) 'siege high request clamps to 4000 everywhere'
Set-SiegeSetting $s 1
Check ((Get-SiegeSetting $s) -eq 200 -and (Get-SiegeTarget) -eq 200 -and (Read-Text $cfg).Contains('siege_battle_size=200')) 'siege low request clamps to 200 everywhere'
Set-SiegeSetting $s 2000
Check ((Get-SiegeSetting $s) -eq 2000 -and (Get-SiegeTarget) -eq 2000 -and (Read-Text $cfg).Contains('siege_battle_size=2000')) 'siege can be set to 2000 again'
$s.TargetBattleSize = 1800
Check ($s.TargetBattleSize -eq 1800 -and (Get-Target) -eq 1800 -and (Get-SiegeSetting $s) -eq 2000 -and (Get-SiegeTarget) -eq 2000) 'field edit publishes 1800 without touching siege 2000'
$both1800 = $originalText.Replace('target_battle_size=2000', 'target_battle_size=1800').Replace('siege_battle_size=1000', 'siege_battle_size=2000')
Check ((Read-Text $cfg) -ceq $both1800) 'field edit while siege=2000 preserves the siege key and other bytes'
Set-SiegeSetting $s 1000
Check ((Get-SiegeSetting $s) -eq 1000 -and (Get-SiegeTarget) -eq 1000 -and (Read-Text $cfg).Contains('target_battle_size=1800') -and (Read-Text $cfg).Contains('siege_battle_size=1000')) 'siege restore to 1000 leaves field 1800 untouched'
$s.TargetBattleSize = 2000
Check ($s.TargetBattleSize -eq 2000 -and (Get-Target) -eq 2000 -and (Read-Text $cfg) -ceq $originalText) 'restoring both targets restores shipped config bytes'
Check (-not (Get-LogText $log).Contains('SIEGE_CONFIG_UI_SET_FAILED')) 'no failed siege-write log during successful round trips'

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

# --- Riding cap UI persists only its own key and keeps both targets --------
if ($hasRideUI) {
    $rideSettings = [Activator]::CreateInstance($settingsType)
    $rideSettings.PlayerRidingCap = 450
    Check ($rideSettings.PlayerRidingCap -eq 450 -and (Get-RideField 'RidingCap') -eq 450) 'riding cap UI publishes 450 to runtime'
    Check ((Read-Text $cfg) -ceq $originalText.Replace('player_riding_cap=330', 'player_riding_cap=450')) 'riding cap save changes only its value and preserves comments/newlines'
    Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after riding cap success'
    Check ((Get-LogText $log).Contains('RIDING_CAP_UI_SET old=330 requested=450 applied=450 persisted=true path=' + $cfg + ' next_battle=true')) 'riding cap success log records old/new/persisted/path/next_battle'
    Check (([Activator]::CreateInstance($settingsType)).PlayerRidingCap -eq 450) 'new settings instance reads updated runtime riding cap'
    $rideSettings.PlayerRidingCap = 100
    Check ($rideSettings.PlayerRidingCap -eq 100 -and (Read-Text $cfg).Contains('player_riding_cap=100')) 'riding cap 100 at lower bound is accepted'
    $rideSettings.PlayerRidingCap = 1024
    Check ($rideSettings.PlayerRidingCap -eq 1024 -and (Read-Text $cfg).Contains('player_riding_cap=1024')) 'riding cap 1024 at upper bound is accepted'
    $rideSettings.PlayerRidingCap = 99
    Check ($rideSettings.PlayerRidingCap -eq 100 -and (Read-Text $cfg).Contains('player_riding_cap=100')) 'riding cap 99 clamps to 100'
    $rideSettings.PlayerRidingCap = 5000
    Check ($rideSettings.PlayerRidingCap -eq 1024 -and (Read-Text $cfg).Contains('player_riding_cap=1024')) 'riding cap 5000 clamps to 1024'
    $rideSettings.PlayerRidingCap = 330
    Check ($rideSettings.PlayerRidingCap -eq 330 -and (Read-Text $cfg) -ceq $originalText) 'riding cap 330 restores shipped config bytes'

    $rideSettings.PlayerRidingCap = 500
    $s.TargetBattleSize = 1800
    Check ((Read-Text $cfg) -ceq $originalText.Replace('target_battle_size=2000', 'target_battle_size=1800').Replace('player_riding_cap=330', 'player_riding_cap=500')) 'target edit preserves riding cap 500'
    $s.TargetBattleSize = 2000
    Check ((Read-Text $cfg) -ceq $originalText.Replace('player_riding_cap=330', 'player_riding_cap=500')) 'target round trip preserves riding cap 500 bytes'
    Check ($rideSettings.PlayerRidingCap -eq 500 -and (Get-RideField 'RidingCap') -eq 500 -and (Get-Target) -eq 2000) 'riding cap 500 persists across target edits'
    $rideSettings.PlayerRidingCap = 330
    Check ((Read-Text $cfg) -ceq $originalText) 'riding cap back to 330 restores shipped bytes'

    $rideSettings.PlayerRidingCapEnabled = $false
    $rideOffText = $originalText.Replace('player_riding_cap_enabled=true', 'player_riding_cap_enabled=false')
    Check (-not $rideSettings.PlayerRidingCapEnabled -and (Get-RideField 'RidingCapEnabled') -eq $false) 'riding toggle publishes false to runtime'
    Check ((Read-Text $cfg) -ceq $rideOffText) 'riding toggle off changes only its value and preserves comments/newlines'
    Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after riding toggle success'
    Check ((Get-LogText $log).Contains('RIDING_CAP_ENABLED_UI_SET old=true requested=false applied=false persisted=true path=' + $cfg + ' next_battle=true')) 'riding toggle success log records old/new/persisted/path/next_battle'
    Check (-not ([Activator]::CreateInstance($settingsType)).PlayerRidingCapEnabled) 'new settings instance reads updated runtime riding toggle'
    $s.TargetBattleSize = 1800
    Check ((Read-Text $cfg) -ceq $rideOffText.Replace('target_battle_size=2000', 'target_battle_size=1800')) 'target edit preserves riding toggle off'
    $s.TargetBattleSize = 2000
    $rideSettings.PlayerRidingCapEnabled = $true
    Check ($rideSettings.PlayerRidingCapEnabled -and (Get-RideField 'RidingCapEnabled') -eq $true) 'riding toggle publishes true to runtime'
    Check ((Read-Text $cfg) -ceq $originalText) 'toggling riding cap back to true restores shipped bytes'
    Check (-not (Get-LogText $log).Contains('RIDING_CAP_UI_SET_FAILED')) 'riding cap success path never logs FAILED'
}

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

# --- Failed siege write keeps old live siege and old config ----------------
$beforeSiegeFailure = Read-Text $cfg
$lock = [IO.FileStream]::new($cfg, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
try {
    Set-SiegeSetting $s 3000
    Check ((Get-SiegeSetting $s) -eq 1000) 'bound siege property stays 1000 after failed write'
    Check ((Get-SiegeTarget) -eq 1000) 'runtime siege target stays 1000 after failed write'
} finally {
    $lock.Dispose()
}
Check ((Read-Text $cfg) -ceq $beforeSiegeFailure) 'config bytes unchanged after failed siege write'
Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after failed siege write'
Check ((Get-LogText $log).Contains('SIEGE_CONFIG_UI_SET_FAILED old=1000 requested=3000 applied=1000 persisted=false error=')) 'siege failure log keeps old target and marks persisted=false'
Check ((Get-Target) -eq 2000) 'field target stays 2000 after failed siege write'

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

# --- Failed riding writes keep old live choices and old config -------------
if ($hasRideUI) {
    $beforeRideFailure = Read-Text $cfg
    $lock = [IO.FileStream]::new($cfg, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $rideFailSettings = [Activator]::CreateInstance($settingsType)
        $rideFailSettings.PlayerRidingCap = 420
        Check ($rideFailSettings.PlayerRidingCap -eq 330) 'bound riding cap stays 330 after failed write'
        Check ((Get-RideField 'RidingCap') -eq 330) 'runtime riding cap stays 330 after failed write'
        $rideFailSettings.PlayerRidingCapEnabled = $false
        Check ($rideFailSettings.PlayerRidingCapEnabled -and (Get-RideField 'RidingCapEnabled') -eq $true) 'riding toggle/runtime stay true after failed write'
    } finally {
        $lock.Dispose()
    }
    Check ((Read-Text $cfg) -ceq $beforeRideFailure) 'config bytes unchanged after failed riding writes'
    Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after failed riding writes'
    Check ((Get-LogText $log).Contains('RIDING_CAP_UI_SET_FAILED old=330 requested=420 applied=330 persisted=false error=')) 'riding cap failure log keeps old value and marks persisted=false'
    Check ((Get-LogText $log).Contains('RIDING_CAP_ENABLED_UI_SET_FAILED old=true requested=false applied=true persisted=false error=')) 'riding toggle failure log keeps old value and marks persisted=false'
}

# --- Missing ModuleRoot is rejected without touching disk -------------------
$rootField = $rt.GetField('ModuleRoot', $static)
$logField = $rt.GetField('LogPath', $static)
$rootField.SetValue($null, '')
try {
    $s.TargetBattleSize = 1700
    Check ($s.TargetBattleSize -eq 2000 -and (Get-Target) -eq 2000) 'unavailable module root leaves target at 2000'
    $s.PlayerSkillCapEnabled = $false
    Check ($s.PlayerSkillCapEnabled -and (Get-SkillCapEnabled)) 'unavailable module root leaves skill-cap at true'
    Set-SiegeSetting $s 1700
    Check ((Get-SiegeSetting $s) -eq 1000 -and (Get-SiegeTarget) -eq 1000) 'unavailable module root leaves siege target at 1000'
    if ($hasRideUI) {
        $s.PlayerRidingCap = 500
        Check ($s.PlayerRidingCap -eq 330 -and (Get-RideField 'RidingCap') -eq 330) 'unavailable module root leaves riding cap at 330'
        $s.PlayerRidingCapEnabled = $false
        Check ($s.PlayerRidingCapEnabled -and (Get-RideField 'RidingCapEnabled') -eq $true) 'unavailable module root leaves riding toggle at true'
    }
} finally {
    $rootField.SetValue($null, $installed)
}
Check ((Get-LogText $log).Contains('CONFIG_UI_SET_REJECTED old=2000 requested=1700 reason=module-root-unavailable')) 'unavailable module root is logged as rejected'
Check ((Get-LogText $log).Contains('SKILL_CAP_UI_SET_REJECTED old=true requested=false reason=module-root-unavailable')) 'unavailable module root skill-cap is logged as rejected'
Check ((Get-LogText $log).Contains('SIEGE_CONFIG_UI_SET_REJECTED old=1000 requested=1700 reason=module-root-unavailable')) 'unavailable module root siege setting is logged as rejected'
Check ((Get-LogText $log).Contains('RIDING_CAP_UI_SET_REJECTED old=330 requested=500 reason=module-root-unavailable')) 'unavailable module root riding cap is logged as rejected'
Check ((Get-LogText $log).Contains('RIDING_CAP_ENABLED_UI_SET_REJECTED old=true requested=false reason=module-root-unavailable')) 'unavailable module root riding toggle is logged as rejected'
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
    Check ($t.Contains('enabled=true') -and $t.Contains('target_battle_size=2500') -and $t.StartsWith('# FreeBattleSize 0.2.8')) 'created config is enabled with 2500 and v0.2.8 comments'
    Check ($t.Contains('player_skill_cap_enabled=true') -and $t.Contains("Raise the main hero's learning limit")) 'created config ships the skill-cap lift enabled'
    Check ($t.Contains('siege_battle_size=1000') -and $t.Contains('sally-out')) 'created config ships the default siege/sally-out target 1000'
    Check ($t.Contains('player_riding_cap=330') -and $t.Contains('player_riding_cap_enabled=true')) 'created config ships default riding cap 330 enabled'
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

    # Siege key missing: append only that key, keep CRLF and other lines.
    [IO.File]::WriteAllText($freshCfg, "# custom header`r`nenabled=true`r`ntarget_battle_size=1500`r`n", [Text.UTF8Encoding]::new($false))
    Set-SiegeSetting $s 2300
    Check ((Read-Text $freshCfg) -ceq "# custom header`r`nenabled=true`r`ntarget_battle_size=1500`r`nsiege_battle_size=2300`r`n") 'missing siege key appends one line and preserves comments/other keys'
    Check ((Get-SiegeSetting $s) -eq 2300 -and (Get-SiegeTarget) -eq 2300) 'missing siege key update publishes 2300'
    Check ((Get-LogText $freshLog).Contains('SIEGE_CONFIG_UI_SET old=1000 requested=2300 applied=2300 persisted=true path=' + $freshCfg + ' next_battle=true')) 'missing siege key save logs persisted=true with path and previous target'

    # Duplicate whitespace-padded siege keys, LF with mixed CRLF line end, no trailing newline.
    $siegeDupBefore = "enabled=true`n  siege_battle_size = 1000   `r`n# middle`ntarget_battle_size=1500`nsiege_battle_size=1000"
    $siegeDupExpected = "enabled=true`n  siege_battle_size = 2200`r`n# middle`ntarget_battle_size=1500`nsiege_battle_size=2200"
    [IO.File]::WriteAllText($freshCfg, $siegeDupBefore, [Text.UTF8Encoding]::new($false))
    Set-SiegeSetting $s 2200
    Check ((Read-Text $freshCfg) -ceq $siegeDupExpected) 'all duplicate/whitespace siege lines are replaced, LF/no-tail bytes preserved'
    Check ((Get-SiegeSetting $s) -eq 2200 -and (Get-SiegeTarget) -eq 2200) 'duplicate-key siege file update publishes 2200'
    Check (@(Get-AtomicSidecars $fresh).Count -eq 0) 'siege writes leave no temp or backup files'
    Check ((Get-LogText $freshLog).Contains('SIEGE_CONFIG_UI_SET old=2300 requested=2200 applied=2200 persisted=true path=' + $freshCfg)) 'fresh siege save logs persisted=true with path'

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

    if ($hasRideUI) {
        # Riding cap with existing keys: replace only its own value.
        [IO.File]::WriteAllText($freshCfg, "enabled=true`r`nplayer_riding_cap=330`r`nplayer_riding_cap_enabled=true`r`n", [Text.UTF8Encoding]::new($false))
        $s.PlayerRidingCap = 450
        Check ((Read-Text $freshCfg) -ceq "enabled=true`r`nplayer_riding_cap=450`r`nplayer_riding_cap_enabled=true`r`n") 'riding cap updates only its own key'
        Check ($s.PlayerRidingCap -eq 450 -and (Get-RideField 'RidingCap') -eq 450) 'riding cap file update publishes 450'
        Check ((Get-LogText $freshLog).Contains('RIDING_CAP_UI_SET old=330 requested=450 applied=450 persisted=true path=' + $freshCfg + ' next_battle=true')) 'fresh riding cap save logs persisted=true with path and previous value'

        # Missing riding cap key: append only that key and keep other lines.
        [IO.File]::WriteAllText($freshCfg, "enabled=true`r`nplayer_riding_cap_enabled=true`r`n", [Text.UTF8Encoding]::new($false))
        $s.PlayerRidingCap = 560
        Check ((Read-Text $freshCfg) -ceq "enabled=true`r`nplayer_riding_cap_enabled=true`r`nplayer_riding_cap=560`r`n") 'missing riding cap appends one CRLF line and preserves other lines'
        Check ($s.PlayerRidingCap -eq 560 -and (Get-RideField 'RidingCap') -eq 560) 'missing riding cap save publishes 560'
        Check ((Get-LogText $freshLog).Contains('RIDING_CAP_UI_SET old=450 requested=560 applied=560 persisted=true path=' + $freshCfg + ' next_battle=true')) 'fresh riding cap save after missing key logs old 450'

        # Toggle off: replace only its own value.
        [IO.File]::WriteAllText($freshCfg, "enabled=true`r`nplayer_riding_cap=560`r`nplayer_riding_cap_enabled=true`r`n", [Text.UTF8Encoding]::new($false))
        $s.PlayerRidingCapEnabled = $false
        Check ((Read-Text $freshCfg) -ceq "enabled=true`r`nplayer_riding_cap=560`r`nplayer_riding_cap_enabled=false`r`n") 'riding toggle off changes only its own value'
        Check (-not $s.PlayerRidingCapEnabled -and (Get-RideField 'RidingCapEnabled') -eq $false) 'riding toggle off publishes false to runtime'
        Check ((Get-LogText $freshLog).Contains('RIDING_CAP_ENABLED_UI_SET old=true requested=false applied=false persisted=true path=' + $freshCfg + ' next_battle=true')) 'fresh riding toggle off logs old true and new false'

        # Missing toggle key: append only that key, keep cap and other lines.
        [IO.File]::WriteAllText($freshCfg, "enabled=true`r`nplayer_riding_cap=560`r`n", [Text.UTF8Encoding]::new($false))
        $s.PlayerRidingCapEnabled = $true
        Check ((Read-Text $freshCfg) -ceq "enabled=true`r`nplayer_riding_cap=560`r`nplayer_riding_cap_enabled=true`r`n") 'missing riding toggle appends one CRLF line and preserves other lines'
        Check ($s.PlayerRidingCapEnabled -and (Get-RideField 'RidingCapEnabled') -eq $true) 'missing riding toggle save publishes true'
        Check ((Get-LogText $freshLog).Contains('RIDING_CAP_ENABLED_UI_SET old=false requested=true applied=true persisted=true path=' + $freshCfg + ' next_battle=true')) 'fresh riding toggle on logs old false'

        # Duplicate whitespace-padded riding cap keys, LF-only, mixed CRLF, no trailing newline.
        $rideDupBefore = "enabled=true`n  player_riding_cap = 330   `r`n# middle`nplayer_riding_cap_enabled=true`nplayer_riding_cap=330"
        $rideDupExpected = "enabled=true`n  player_riding_cap = 620`r`n# middle`nplayer_riding_cap_enabled=true`nplayer_riding_cap=620"
        [IO.File]::WriteAllText($freshCfg, $rideDupBefore, [Text.UTF8Encoding]::new($false))
        $s.PlayerRidingCap = 620
        Check ((Read-Text $freshCfg) -ceq $rideDupExpected) 'all duplicate/whitespace riding cap lines are replaced, LF/no-tail bytes preserved'
        Check ($s.PlayerRidingCap -eq 620 -and (Get-RideField 'RidingCap') -eq 620) 'duplicate riding cap file update publishes 620'
        Check (@(Get-AtomicSidecars $fresh).Count -eq 0) 'riding writes leave no temp or backup files'

        # Duplicate whitespace-padded toggle keys, LF-only without trailing newline.
        $rideToggleDupBefore = "enabled=true`n  player_riding_cap_enabled = false   `n# middle`nplayer_riding_cap_enabled=false"
        $rideToggleDupExpected = "enabled=true`n  player_riding_cap_enabled = true`n# middle`nplayer_riding_cap_enabled=true"
        [IO.File]::WriteAllText($freshCfg, $rideToggleDupBefore, [Text.UTF8Encoding]::new($false))
        $s.PlayerRidingCapEnabled = $true
        Check ((Read-Text $freshCfg) -ceq $rideToggleDupExpected) 'all duplicate/whitespace riding toggle lines are replaced, LF/no-tail bytes preserved'
        Check ($s.PlayerRidingCapEnabled -and (Get-RideField 'RidingCapEnabled') -eq $true) 'duplicate riding toggle file update publishes true'
        Check ((Get-LogText $freshLog).Contains('RIDING_CAP_ENABLED_UI_SET old=false requested=true applied=true persisted=true path=' + $freshCfg + ' next_battle=true')) 'duplicate riding toggle save logs old false'
    }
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
if ($hasRideUI) {
    Check ($early.PlayerRidingCap -eq 330 -and $early.PlayerRidingCapEnabled) 'early settings object starts with riding cap 330 enabled'
    $reconcileRide = $settingsType.GetMethod('ReconcileRidingCapFromRuntime', $instance)
    Check ($null -ne $reconcileRide) 'ReconcileRidingCapFromRuntime exists'
    if ($null -ne $reconcileRide) {
        $rrParams = @($reconcileRide.GetParameters())
        Check ($rrParams.Count -eq 2 -and $rrParams[0].ParameterType -eq [bool] -and $rrParams[1].ParameterType -eq [int]) 'ReconcileRidingCapFromRuntime(bool,int) signature'
        [void]$reconcileRide.Invoke($early, @($false, 500))
        Check (-not $early.PlayerRidingCapEnabled -and $early.PlayerRidingCap -eq 500) 'ReconcileRidingCapFromRuntime adopts disabled/500 without writing'
        Check ((Get-RideField 'RidingCapEnabled') -eq $true -and (Get-RideField 'RidingCap') -eq 330) 'ReconcileRidingCapFromRuntime leaves runtime riding state unchanged'
        [void]$reconcileRide.Invoke($early, @($true, 330))
        Check ($early.PlayerRidingCapEnabled -and $early.PlayerRidingCap -eq 330) 'ReconcileRidingCapFromRuntime adopts enabled/330 again'
    }
}
$reconcile = $settingsType.GetMethod('ReconcileFromRuntime', $instance)
$reconcileParams = @($reconcile.GetParameters())
if ($reconcileParams.Count -eq 2) {
    [void]$reconcile.Invoke($early, @(1500, 2000))
} else {
    [void]$reconcile.Invoke($early, @(1500))
}
Check ($early.TargetBattleSize -eq 1500) 'ReconcileFromRuntime adopts loaded target 1500 without writing'
Check ((Get-SiegeSetting $early) -eq 2000) 'ReconcileFromRuntime adopts loaded siege target 2000 without writing'
Check ((Get-SiegeTarget) -eq 1000) 'ReconcileFromRuntime leaves runtime siege target unchanged'
$reconcileSkill = $settingsType.GetMethod('ReconcilePlayerSkillCapFromRuntime', $instance)
[void]$reconcileSkill.Invoke($early, @($false))
Check (-not $early.PlayerSkillCapEnabled) 'ReconcilePlayerSkillCapFromRuntime adopts false without writing'
Check ((Get-SkillCapEnabled)) 'ReconcilePlayerSkillCapFromRuntime leaves runtime state unchanged'
[void]$reconcileSkill.Invoke($early, @($true))
Check ($early.PlayerSkillCapEnabled) 'ReconcilePlayerSkillCapFromRuntime adopts true again'
Check ((Read-Text $cfg) -ceq $originalText) 'reconcile methods are read-only for config.txt'

# --- Managed battle-size prefixes route each battle type to its own target --
$managedType = $asm.GetType('FreeBattleSize.ManagedPatches', $true)
Check ($null -ne $managedType) 'ManagedPatches type exists in the built assembly'
$fieldPrefix = $managedType.GetMethod('GetRealBattleSizePrefix', $static)
$siegePrefix = $managedType.GetMethod('GetRealBattleSizeForSiegePrefix', $static)
$sallyPrefix = $managedType.GetMethod('GetRealBattleSizeForSallyOutPrefix', $static)
Check ($null -ne $fieldPrefix) 'GetRealBattleSizePrefix exists'
Check ($null -ne $siegePrefix) 'GetRealBattleSizeForSiegePrefix exists'
Check ($null -ne $sallyPrefix) 'GetRealBattleSizeForSallyOutPrefix exists'
$prefixPairs = @(
    @('GetRealBattleSizePrefix', $fieldPrefix),
    @('GetRealBattleSizeForSiegePrefix', $siegePrefix),
    @('GetRealBattleSizeForSallyOutPrefix', $sallyPrefix)
)
foreach ($pair in $prefixPairs) {
    $pm = $pair[1]
    $okShape = $false
    if ($null -ne $pm) {
        $ps = @($pm.GetParameters())
        $okShape = $pm.IsStatic -and ($ps.Count -eq 1) -and ($ps[0].Name -ceq '__result') -and
            $ps[0].ParameterType.IsByRef -and ($ps[0].ParameterType.GetElementType() -eq [int]) -and ($pm.ReturnType -eq [bool])
    }
    Check $okShape ($pair[0] + ' is a static (ref int __result) prefix returning bool')
}
$savedManagedEnabled = [bool](Get-Field 'Enabled')
$savedManagedPatched = [bool](Get-Field 'Patched')
$savedManagedTarget = Get-Target
$savedManagedSiege = Get-SiegeTarget
try {
    Set-Field 'Target' 4000
    if ($null -ne $savedManagedSiege) { Set-Field 'SiegeTarget' 2000 }
    Set-Field 'Patched' $true
    Set-Field 'Enabled' $true
    if ($null -ne $fieldPrefix) {
        $a = [object[]]@(777)
        $r = [bool]$fieldPrefix.Invoke($null, $a)
        Check ((-not $r) -and ([int]$a[0] -eq 4000)) 'active field prefix replaces the result with field target 4000'
    } else { Check $false 'active field prefix replaces the result with field target 4000' }
    if ($null -ne $siegePrefix) {
        $a = [object[]]@(777)
        $r = [bool]$siegePrefix.Invoke($null, $a)
        Check ((-not $r) -and ([int]$a[0] -eq 2000)) 'active siege prefix returns the separate siege target 2000, not field 4000'
    } else { Check $false 'active siege prefix returns the separate siege target 2000, not field 4000' }
    if ($null -ne $sallyPrefix) {
        $a = [object[]]@(777)
        $r = [bool]$sallyPrefix.Invoke($null, $a)
        Check ((-not $r) -and ([int]$a[0] -eq 2000)) 'active sally-out prefix returns the siege target 2000'
    } else { Check $false 'active sally-out prefix returns the siege target 2000' }
    Set-Field 'Enabled' $false
    foreach ($pair in $prefixPairs) {
        if ($null -eq $pair[1]) { continue }
        $a = [object[]]@(777)
        $r = [bool]$pair[1].Invoke($null, $a)
        Check ($r -and ([int]$a[0] -eq 777)) ($pair[0] + ' passes through the vanilla result when disabled')
    }
    Set-Field 'Enabled' $true
    Set-Field 'Patched' $false
    foreach ($pair in $prefixPairs) {
        if ($null -eq $pair[1]) { continue }
        $a = [object[]]@(777)
        $r = [bool]$pair[1].Invoke($null, $a)
        Check ($r -and ([int]$a[0] -eq 777)) ($pair[0] + ' passes through the vanilla result when not marked patched')
    }
    Set-Field 'Patched' $true
    if ($null -ne $siegePrefix) {
        $a = [object[]]@(777)
        $r = [bool]$siegePrefix.Invoke($null, $a)
        Check ((-not $r) -and ([int]$a[0] -eq 2000)) 'siege prefix still returns 2000 after toggles while the field target is 4000'
    } else { Check $false 'siege prefix still returns 2000 after toggles while the field target is 4000' }
} finally {
    Set-Field 'Enabled' $savedManagedEnabled
    Set-Field 'Patched' $savedManagedPatched
    Set-Field 'Target' $savedManagedTarget
    if ($null -ne $savedManagedSiege) { Set-Field 'SiegeTarget' $savedManagedSiege }
}

# --- Skill-cap patch contract (game assemblies resolved from the bin) -------
# v0.2.5 attack surface: Yigu's HarmonyTargetGuard protects the vanilla
# CharacterDevelopmentModel (model base) and strips foreign postfixes from it,
# so the lift is applied at unprotected points instead:
#   HeroDeveloper.GetFocusFactor   gameplay (called by AddSkillXp)
#   SkillVM.RefreshWithCurrentValues  character sheet numbers
#   CampaignUIHelper tooltips      character sheet explanations
$harmonyPath = Join-Path $gameRoot 'Modules\Bannerlord.Harmony\bin\Win64_Shipping_Client\0Harmony.dll'
Check ([IO.File]::Exists($harmonyPath)) 'Harmony assembly is available for the offline patch-contract check'
if ([IO.File]::Exists($harmonyPath)) {
    $hAsm = [Reflection.Assembly]::LoadFrom($harmonyPath)
    $skillType = $asm.GetType('FreeBattleSize.SkillCapPatches', $true)
    Check ($null -ne $skillType) 'SkillCapPatches type exists in the built assembly'
    $campAsm = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.CampaignSystem' } | Select-Object -First 1
    if ($null -eq $campAsm) { $campAsm = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.CampaignSystem.dll')) }
    $heroDeveloperType = $campAsm.GetType('TaleWorlds.CampaignSystem.CharacterDevelopment.HeroDeveloper', $true)
    $coreAsm = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.Core' } | Select-Object -First 1
    if ($null -eq $coreAsm) { $coreAsm = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.Core.dll')) }
    $skillObjectType = $coreAsm.GetType('TaleWorlds.Core.SkillObject', $true)
    $coreVmAsm = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.Core.ViewModelCollection' } | Select-Object -First 1
    if ($null -eq $coreVmAsm) { $coreVmAsm = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.Core.ViewModelCollection.dll')) }
    $tooltipType = $coreVmAsm.GetType('TaleWorlds.Core.ViewModelCollection.Information.TooltipProperty', $true)
    $tooltipListType = [Type]::GetType('System.Collections.Generic.List`1').MakeGenericType($tooltipType)
    $vmAsm = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.CampaignSystem.ViewModelCollection' } | Select-Object -First 1
    if ($null -eq $vmAsm) { $vmAsm = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.CampaignSystem.ViewModelCollection.dll')) }
    $skillVmType = $vmAsm.GetType('TaleWorlds.CampaignSystem.ViewModelCollection.CharacterDeveloper.SkillVM', $true)
    $helperType = $vmAsm.GetType('TaleWorlds.CampaignSystem.ViewModelCollection.CampaignUIHelper', $true)

    # Pure decision helpers: the hooks themselves need a live campaign, so the
    # over-limit band logic is kept in side-effect-free methods that are checked here.
    $rateSkillMethod = $skillType.GetMethod('RateSkillValue', $static)
    Check ($null -ne $rateSkillMethod) 'RateSkillValue helper exists'
    if ($null -ne $rateSkillMethod) {
        $rateCases = @(
            @(200, 330, 200, 'below the vanilla limit keeps the actual skill value'),
            @(330, 330, 330, 'at the vanilla limit keeps the actual skill value'),
            @(331, 330, 330, 'one point above the limit samples the rounded limit'),
            @(400, 330, 330, 'mid band above the limit samples the rounded limit'),
            @(1024, 330, 330, 'the engine table ceiling still samples the rounded limit'),
            @(1025, 330, 1025, 'past the engine table ceiling keeps the actual skill value'),
            @(1030, 1030, 1030, 'higher custom limit is respected at 1030'),
            @(1050, 1100, 1050, 'a model limit above 1024 is never lowered'),
            @(0, 0, 0, 'zero skill and zero limit stay unchanged')
        )
        foreach ($c in $rateCases) {
            $got = [int]$rateSkillMethod.Invoke($null, [object[]]@([int]$c[0], [int]$c[1]))
            Check ($got -eq $c[2]) ('RateSkillValue(' + $c[0] + ',' + $c[1] + ') = ' + $c[2] + ': ' + $c[3])
        }
    }
    $effectiveLimitMethod = $skillType.GetMethod('EffectiveLearningLimit', $static)
    Check ($null -ne $effectiveLimitMethod) 'EffectiveLearningLimit helper exists'
    if ($null -ne $effectiveLimitMethod) {
        foreach ($c in @(@(330, 1024), @(1024, 1024), @(1200, 1200))) {
            $got = [int]$effectiveLimitMethod.Invoke($null, [object[]]@([int]$c[0]))
            Check ($got -eq $c[1]) ('EffectiveLearningLimit(' + $c[0] + ') = ' + $c[1] + ' for the displayed skill sheet cap')
        }
    }
    $explainedType = $campAsm.GetType('TaleWorlds.CampaignSystem.ExplainedNumber', $true)
    $raise = $skillType.GetMethod('RaiseLearningLimit', $static)
    Check ($null -ne $raise) 'RaiseLearningLimit helper exists'
    if ($null -ne $raise) {
        $en = [Activator]::CreateInstance($explainedType, [object[]]@([single]330.4, [bool]$false, $null))
        $raiseArgs = [object[]]@($en, [single]1024, $null)
        [void]$raise.Invoke($null, $raiseArgs)
        Check ([Math]::Abs([single]$raiseArgs[0].ResultNumber - 1024) -lt 0.001) 'RaiseLearningLimit lifts a 330.4 learning limit to 1024 using a real ExplainedNumber'
        $enHigh = [Activator]::CreateInstance($explainedType, [object[]]@([single]1200, [bool]$false, $null))
        $raiseHighArgs = [object[]]@($enHigh, [single]1024, $null)
        [void]$raise.Invoke($null, $raiseHighArgs)
        Check ([Math]::Abs([single]$raiseHighArgs[0].ResultNumber - 1200) -lt 0.001) 'RaiseLearningLimit never lowers a limit already above 1024'
    }

    $focusPostfix = $skillType.GetMethod('GetFocusFactorPostfix', $static)
    $refreshPostfix = $skillType.GetMethod('RefreshWithCurrentValuesPostfix', $static)
    $rateTooltipPostfix = $skillType.GetMethod('GetLearningRateTooltipPostfix', $static)
    $limitTooltipPostfix = $skillType.GetMethod('GetLearningLimitTooltipPostfix', $static)
    Check ($null -ne $focusPostfix) 'GetFocusFactorPostfix exists (unprotected gameplay hook)'
    Check ($null -ne $refreshPostfix) 'RefreshWithCurrentValuesPostfix exists (character sheet refresh hook)'
    Check ($null -ne $rateTooltipPostfix) 'GetLearningRateTooltipPostfix exists'
    Check ($null -ne $limitTooltipPostfix) 'GetLearningLimitTooltipPostfix exists'
    Check ($null -eq $skillType.GetMethod('CalculateLearningLimitPostfix', $static)) 'the removed protected-model postfix is no longer present'

    if ($null -ne $focusPostfix) {
        $ps = @($focusPostfix.GetParameters())
        $okShape = ($ps.Count -eq 3)
        if ($okShape) {
            $okShape = ($ps[0].Name -ceq '__instance') -and ($ps[0].ParameterType.FullName -ceq $heroDeveloperType.FullName) -and
                ($ps[1].Name -ceq 'skill') -and ($ps[1].ParameterType.FullName -ceq $skillObjectType.FullName) -and
                ($ps[2].Name -ceq '__result') -and $ps[2].ParameterType.IsByRef -and ($ps[2].ParameterType.GetElementType() -eq [single])
        }
        Check $okShape 'GetFocusFactorPostfix is (HeroDeveloper __instance, SkillObject skill, ref float __result)'
        $focusArgs = [object[]]@($null, $null, [single]1.5)
        try { [void]$focusPostfix.Invoke($null, $focusArgs); $focusOffOk = ([Math]::Abs([single]$focusArgs[2] - 1.5) -lt 0.001) } catch { $focusOffOk = $false }
        Check $focusOffOk 'GetFocusFactorPostfix leaves the learning rate unchanged while not patched and without a hero'
    }
    if ($null -ne $refreshPostfix) {
        $ps = @($refreshPostfix.GetParameters())
        Check ($ps.Count -eq 1 -and $ps[0].Name -ceq '__instance' -and $ps[0].ParameterType.FullName -ceq $skillVmType.FullName) 'RefreshWithCurrentValuesPostfix is (SkillVM __instance)'
        try { [void]$refreshPostfix.Invoke($null, [object[]]@($null)); $refreshOffOk = $true } catch { $refreshOffOk = $false }
        Check $refreshOffOk 'RefreshWithCurrentValuesPostfix is a no-op without a SkillVM instance'
    }
    if ($null -ne $rateTooltipPostfix) {
        $ps = @($rateTooltipPostfix.GetParameters())
        $okShape = ($ps.Count -eq 5)
        if ($okShape) {
            $okShape = ($ps[0].Name -ceq 'characterAttributes') -and $ps[0].ParameterType.IsGenericType -and
                ($ps[0].ParameterType.GetGenericTypeDefinition().FullName -ceq 'TaleWorlds.Core.IReadOnlyPropertyOwner`1') -and
                ($ps[0].ParameterType.GetGenericArguments()[0].FullName -ceq 'TaleWorlds.Core.CharacterAttribute') -and
                ($ps[1].Name -ceq 'focusValue') -and ($ps[1].ParameterType -eq [int]) -and
                ($ps[2].Name -ceq 'skillValue') -and ($ps[2].ParameterType -eq [int]) -and
                ($ps[3].Name -ceq 'skill') -and ($ps[3].ParameterType.FullName -ceq $skillObjectType.FullName) -and
                ($ps[4].Name -ceq '__result') -and $ps[4].ParameterType.IsByRef -and ($ps[4].ParameterType.GetElementType() -eq $tooltipListType)
        }
        Check $okShape 'GetLearningRateTooltipPostfix mirrors (attributes, focusValue, skillValue, skill, ref List<TooltipProperty>)'
        $tipArgs = [object[]]@($null, 3, 500, $null, $null)
        try { [void]$rateTooltipPostfix.Invoke($null, $tipArgs); $tipOffOk = ($null -eq $tipArgs[4]) } catch { $tipOffOk = $false }
        Check $tipOffOk 'GetLearningRateTooltipPostfix leaves the tooltip unchanged while not patched'
    }
    if ($null -ne $limitTooltipPostfix) {
        $ps = @($limitTooltipPostfix.GetParameters())
        $okShape = ($ps.Count -eq 4)
        if ($okShape) {
            $okShape = ($ps[0].Name -ceq 'characterAttributes') -and $ps[0].ParameterType.IsGenericType -and
                ($ps[0].ParameterType.GetGenericTypeDefinition().FullName -ceq 'TaleWorlds.Core.IReadOnlyPropertyOwner`1') -and
                ($ps[0].ParameterType.GetGenericArguments()[0].FullName -ceq 'TaleWorlds.Core.CharacterAttribute') -and
                ($ps[1].Name -ceq 'focusValue') -and ($ps[1].ParameterType -eq [int]) -and
                ($ps[2].Name -ceq 'skill') -and ($ps[2].ParameterType.FullName -ceq $skillObjectType.FullName) -and
                ($ps[3].Name -ceq '__result') -and $ps[3].ParameterType.IsByRef -and ($ps[3].ParameterType.GetElementType() -eq $tooltipListType)
        }
        Check $okShape 'GetLearningLimitTooltipPostfix mirrors (attributes, focusValue, skill, ref List<TooltipProperty>)'
        $limArgs = [object[]]@($null, 3, $null, $null)
        try { [void]$limitTooltipPostfix.Invoke($null, $limArgs); $limOffOk = ($null -eq $limArgs[3]) } catch { $limOffOk = $false }
        Check $limOffOk 'GetLearningLimitTooltipPostfix leaves the tooltip unchanged while not patched'
    }

    $harmonyType = $hAsm.GetType('HarmonyLib.Harmony', $true)
    $harmonyId = [string](Get-Field 'HarmonyId')
    $harmony = [Activator]::CreateInstance($harmonyType, [object[]]@($harmonyId))
    $install = $skillType.GetMethod('TryInstall', $static)
    $installOk = [bool]$install.Invoke($null, [object[]]@($harmony))
    Check ($installOk -and [bool](Get-Field 'SkillCapPatched')) 'TryInstall patches HeroDeveloper.GetFocusFactor'
    $logText = Get-LogText $log
    Check ($logText.Contains('SKILL_CAP_PATCH_OK harmony=' + $harmonyId + ' method=HeroDeveloper.GetFocusFactor max=1024 scope=main-hero-only enabled=True')) 'SKILL_CAP_PATCH_OK log records the unprotected gameplay hook, limit and main-hero scope'
    Check ($logText.Contains('SKILL_CAP_UI_PATCH_OK target=SkillVM.RefreshWithCurrentValues')) 'SKILL_CAP_UI_PATCH_OK log records the SkillVM refresh hook'
    Check ($logText.Contains('SKILL_CAP_UI_PATCH_OK target=CampaignUIHelper.GetLearningRateTooltip')) 'SKILL_CAP_UI_PATCH_OK log records the learning-rate tooltip hook'
    Check ($logText.Contains('SKILL_CAP_UI_PATCH_OK target=CampaignUIHelper.GetLearningLimitTooltip')) 'SKILL_CAP_UI_PATCH_OK log records the learning-limit tooltip hook'

    $ppType = $hAsm.GetType('HarmonyLib.PatchProcessor', $true)
    $getPatchInfo = $ppType.GetMethod('GetPatchInfo', $static)
    $focusTarget = $heroDeveloperType.GetMethod('GetFocusFactor', [Type[]]@($skillObjectType))
    $focusPatches = $getPatchInfo.Invoke($null, [object[]]@($focusTarget))
    $ourFocus = @()
    if ($null -ne $focusPatches) { $ourFocus = @($focusPatches.Postfixes | Where-Object { $_.owner -ceq $harmonyId -and $_.PatchMethod -ceq $focusPostfix }) }
    Check ($null -ne $focusTarget -and $ourFocus.Count -eq 1) 'Harmony reports exactly one installed FreeBattleSize postfix on HeroDeveloper.GetFocusFactor'

    $refreshTarget = $skillVmType.GetMethod('RefreshWithCurrentValues', $instance)
    $refreshPatches = $getPatchInfo.Invoke($null, [object[]]@($refreshTarget))
    $ourRefresh = @()
    if ($null -ne $refreshPatches) { $ourRefresh = @($refreshPatches.Postfixes | Where-Object { $_.owner -ceq $harmonyId -and $_.PatchMethod -ceq $refreshPostfix }) }
    Check ($null -ne $refreshTarget -and $ourRefresh.Count -eq 1) 'Harmony reports exactly one installed FreeBattleSize postfix on SkillVM.RefreshWithCurrentValues'

    $rateTipTarget = $helperType.GetMethod('GetLearningRateTooltip', $static)
    $rateTipPatches = $getPatchInfo.Invoke($null, [object[]]@($rateTipTarget))
    $ourRateTip = @()
    if ($null -ne $rateTipPatches) { $ourRateTip = @($rateTipPatches.Postfixes | Where-Object { $_.owner -ceq $harmonyId -and $_.PatchMethod -ceq $rateTooltipPostfix }) }
    Check ($null -ne $rateTipTarget -and $ourRateTip.Count -eq 1) 'Harmony reports exactly one installed FreeBattleSize postfix on CampaignUIHelper.GetLearningRateTooltip'

    $limitTipTarget = $helperType.GetMethod('GetLearningLimitTooltip', $static)
    $limitTipPatches = $getPatchInfo.Invoke($null, [object[]]@($limitTipTarget))
    $ourLimitTip = @()
    if ($null -ne $limitTipPatches) { $ourLimitTip = @($limitTipPatches.Postfixes | Where-Object { $_.owner -ceq $harmonyId -and $_.PatchMethod -ceq $limitTooltipPostfix }) }
    Check ($null -ne $limitTipTarget -and $ourLimitTip.Count -eq 1) 'Harmony reports exactly one installed FreeBattleSize postfix on CampaignUIHelper.GetLearningLimitTooltip'

    # Negative contract: the Yigu-guarded model methods must no longer carry our hooks.
    $modelType = $campAsm.GetType('TaleWorlds.CampaignSystem.GameComponents.DefaultCharacterDevelopmentModel', $true)
    foreach ($protectedName in @('CalculateLearningLimit', 'CalculateLearningRate')) {
        $protectedMethod = $modelType.GetMethod($protectedName, $instance)
        $protectedInfo = $null
        if ($null -ne $protectedMethod) { $protectedInfo = $getPatchInfo.Invoke($null, [object[]]@($protectedMethod)) }
        $oursProtected = @()
        if ($null -ne $protectedInfo) { $oursProtected = @($protectedInfo.Postfixes | Where-Object { $_.owner -ceq $harmonyId }) }
        Check ($null -ne $protectedMethod -and $oursProtected.Count -eq 0) ('no FreeBattleSize postfix is installed on the Yigu-protected DefaultCharacterDevelopmentModel.' + $protectedName)
    }

    # With the patches installed but no live campaign/hero, every hook stays inert and silent.
    $focusArgs = [object[]]@($null, $null, [single]1.5)
    try { [void]$focusPostfix.Invoke($null, $focusArgs); $focusIdleOk = ([Math]::Abs([single]$focusArgs[2] - 1.5) -lt 0.001) } catch { $focusIdleOk = $false }
    Check $focusIdleOk 'installed GetFocusFactorPostfix returns unchanged when Campaign.Current/hero is unavailable'
    try { [void]$refreshPostfix.Invoke($null, [object[]]@($null)); $refreshIdleOk = $true } catch { $refreshIdleOk = $false }
    Check $refreshIdleOk 'installed RefreshWithCurrentValuesPostfix is inert without a SkillVM instance'
    $tipArgs = [object[]]@($null, 3, 500, $null, $null)
    try { [void]$rateTooltipPostfix.Invoke($null, $tipArgs); $tipIdleOk = ($null -eq $tipArgs[4]) } catch { $tipIdleOk = $false }
    Check $tipIdleOk 'installed GetLearningRateTooltipPostfix is inert without a hero'
    $limArgs = [object[]]@($null, 3, $null, $null)
    try { [void]$limitTooltipPostfix.Invoke($null, $limArgs); $limIdleOk = ($null -eq $limArgs[3]) } catch { $limIdleOk = $false }
    Check $limIdleOk 'installed GetLearningLimitTooltipPostfix is inert without a hero'

    # --- ManagedPatches.Install wires all three BannerlordConfig getters ----
    $mbAsm = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.MountAndBlade' } | Select-Object -First 1
    if ($null -eq $mbAsm) { $mbAsm = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.MountAndBlade.dll')) }
    $bannerConfigType = $mbAsm.GetType('TaleWorlds.MountAndBlade.BannerlordConfig', $true)
    $gField = $bannerConfigType.GetMethod('GetRealBattleSize', $static)
    $gSiege = $bannerConfigType.GetMethod('GetRealBattleSizeForSiege', $static)
    $gSally = $bannerConfigType.GetMethod('GetRealBattleSizeForSallyOut', $static)
    Check ($null -ne $gField -and $null -ne $gSiege -and $null -ne $gSally) 'three vanilla BannerlordConfig battle-size getters exist in the game bin'
    $managedInstall = $managedType.GetMethod('Install', $static)
    Check ($null -ne $managedInstall) 'ManagedPatches.Install(Harmony) exists'
    if ($null -ne $managedInstall -and $null -ne $gField -and $null -ne $gSiege -and $null -ne $gSally) {
        $bsId = 'freebattlesize.offline-siege-contract'
        $bsHarmony = [Activator]::CreateInstance($harmonyType, [object[]]@($bsId))
        $bsSavedEnabled = [bool](Get-Field 'Enabled')
        $bsSavedPatched = [bool](Get-Field 'Patched')
        $bsSavedTarget = Get-Target
        $bsSavedSiege = Get-SiegeTarget
        try {
            [void]$managedInstall.Invoke($null, [object[]]@($bsHarmony))
            Set-Field 'Target' 4000
            Set-Field 'SiegeTarget' 2000
            Set-Field 'Patched' $true
            Set-Field 'Enabled' $true
            Check ([int]$gField.Invoke($null, @()) -eq 4000) 'installed field getter returns field target 4000'
            Check ([int]$gSiege.Invoke($null, @()) -eq 2000) 'installed siege getter returns separate siege target 2000'
            Check ([int]$gSally.Invoke($null, @()) -eq 2000) 'installed sally-out getter returns siege target 2000'
            foreach ($gp in @(
                @('GetRealBattleSize', $gField, $fieldPrefix),
                @('GetRealBattleSizeForSiege', $gSiege, $siegePrefix),
                @('GetRealBattleSizeForSallyOut', $gSally, $sallyPrefix)
            )) {
                $pInfo = $getPatchInfo.Invoke($null, [object[]]@($gp[1]))
                $ours = @()
                if ($null -ne $pInfo -and $null -ne $gp[2]) { $ours = @($pInfo.Prefixes | Where-Object { $_.owner -ceq $bsId -and $_.PatchMethod -ceq $gp[2] }) }
                Check ($null -ne $gp[2] -and $ours.Count -eq 1) ('Harmony reports exactly one installed siege-layer prefix on BannerlordConfig.' + $gp[0])
            }
        } finally {
            try { $bsHarmony.UnpatchAll($bsId) } catch { }
            Set-Field 'Enabled' $bsSavedEnabled
            Set-Field 'Patched' $bsSavedPatched
            Set-Field 'Target' $bsSavedTarget
            if ($null -ne $bsSavedSiege) { Set-Field 'SiegeTarget' $bsSavedSiege }
        }
    }

    # --- Riding maneuver cap patch contract (v0.2.7) ----------------------
    $ridingType = $asm.GetType('FreeBattleSize.RidingCapPatches', $false)
    Check ($null -ne $ridingType) 'RidingCapPatches type exists in the built assembly'
    if ($null -ne $ridingType) {
        $capManeuver = $ridingType.GetMethod('CapManeuver', $static)
        Check ($null -ne $capManeuver) 'RidingCapPatches.CapManeuver pure helper exists'
        if ($null -ne $capManeuver) {
            $rp = @($capManeuver.GetParameters())
            Check ($rp.Count -eq 7 -and $rp[0].ParameterType -eq [single] -and $rp[1].ParameterType -eq [single] -and $rp[2].ParameterType -eq [int] -and $rp[3].ParameterType -eq [int] -and $rp[4].ParameterType -eq [int] -and $rp[5].ParameterType -eq [single] -and $rp[6].ParameterType -eq [single]) 'CapManeuver(float,float,int,int,int,float,float) signature'

            $noPerk = [single]$capManeuver.Invoke($null, [object[]]@([single]136.08, [single]100.0, 902, 330, 250, [single]0.0, [single]0.0004))
            Check ([Math]::Abs([double]$noPerk - 113.2) -lt 0.01) 'riding 902 with only the generic 0.0004/level term caps to 113.2 at 330'
            $saddle = [single]$capManeuver.Invoke($null, [object[]]@([single]402.25248, [single]100.0, 902, 330, 250, [single]0.3, [single]0.0004))
            Check ([Math]::Abs([double]$saddle - 140.368) -lt 0.01) 'The Way of the Saddle bonus above 250 is replaced with its value at the cap (140.368)'
            $nimble = [single]$capManeuver.Invoke($null, [object[]]@([single]431.81248, [single]100.0, 902, 330, 250, [single]0.3, [single]0.0004))
            Check ([Math]::Abs([double]$nimble - 152.768) -lt 0.01) 'Nimble Steed additive factor is preserved when scaling down to the cap (152.768)'
            $missingHarness = [single]$capManeuver.Invoke($null, [object[]]@([single]372.69248, [single]100.0, 902, 330, 250, [single]0.3, [single]0.0004))
            Check ([Math]::Abs([double]$missingHarness - 127.968) -lt 0.01) 'negative other factors are preserved when scaling down to the cap (127.968)'
            $capBelowEpic = [single]$capManeuver.Invoke($null, [object[]]@([single]402.25248, [single]100.0, 902, 240, 250, [single]0.3, [single]0.0004))
            Check ([Math]::Abs([double]$capBelowEpic - 109.6) -lt 0.01) 'a cap below the epic threshold removes the saddle bonus entirely (109.6)'
            $belowCap = [single]$capManeuver.Invoke($null, [object[]]@([single]108.0, [single]100.0, 200, 330, 250, [single]0.3, [single]0.0004))
            Check ([Math]::Abs([double]$belowCap - 108.0) -lt 0.001) 'riding below the cap leaves maneuver unchanged'
            $atCap = [single]$capManeuver.Invoke($null, [object[]]@([single]136.08, [single]100.0, 330, 330, 250, [single]0.0, [single]0.0004))
            Check ([Math]::Abs([double]$atCap - 136.08) -lt 0.001) 'riding equal to the cap leaves maneuver unchanged'
            $zeroCap = [single]$capManeuver.Invoke($null, [object[]]@([single]136.08, [single]100.0, 902, 0, 250, [single]0.0, [single]0.0004))
            Check ([Math]::Abs([double]$zeroCap - 136.08) -lt 0.001) 'non-positive cap leaves maneuver unchanged'
            $nanActual = [single]$capManeuver.Invoke($null, [object[]]@([single]::NaN, [single]100.0, 902, 330, 250, [single]0.0, [single]0.0004))
            Check ([single]::IsNaN($nanActual)) 'NaN actual maneuver is passed through unchanged'
            $noGround = [single]$capManeuver.Invoke($null, [object[]]@([single]50.0, [single]0.0, 902, 330, 250, [single]0.0, [single]0.0004))
            Check ([Math]::Abs([double]$noGround - 50.0) -lt 0.001) 'non-positive ground maneuver is passed through unchanged'
            $zeroActual = [single]$capManeuver.Invoke($null, [object[]]@([single]0.0, [single]100.0, 902, 330, 250, [single]0.0, [single]0.0004))
            Check ([Math]::Abs([double]$zeroActual) -lt 0.001) 'non-positive actual maneuver is passed through unchanged'
            $lowerActual = [single]$capManeuver.Invoke($null, [object[]]@([single]50.0, [single]100.0, 902, 330, 250, [single]0.0, [single]0.0004))
            Check ([Math]::Abs([double]$lowerActual - 50.0) -lt 0.001) 'an actual maneuver already below its ground maneuver is passed through unchanged'
            $negativeWay = [single]$capManeuver.Invoke($null, [object[]]@([single]136.08, [single]100.0, 902, 330, 250, [single]-0.3, [single]0.0004))
            Check ([Math]::Abs([double]$negativeWay - 136.08) -lt 0.001) 'a negative saddle bonus is rejected and leaves maneuver unchanged'
            $zeroFactor = [single]$capManeuver.Invoke($null, [object[]]@([single]136.08, [single]100.0, 902, 330, 250, [single]0.0, [single]0.0))
            Check ([Math]::Abs([double]$zeroFactor - 136.08) -lt 0.001) 'a non-positive maneuver factor is rejected and leaves maneuver unchanged'
        }

        $beginCtx = $ridingType.GetMethod('BeginStatsContext', $static)
        $endCtx = $ridingType.GetMethod('EndStatsContext', $static)
        $capPrefix = $ridingType.GetMethod('CapMountManeuverPrefix', $static)
        $tryRide = $ridingType.GetMethod('TryInstall', $static)
        Check ($null -ne $beginCtx -and $null -ne $endCtx -and $null -ne $capPrefix) 'riding patch entry points BeginStatsContext/EndStatsContext/CapMountManeuverPrefix exist'
        Check ($null -ne $tryRide) 'RidingCapPatches.TryInstall(Harmony) exists'
        if ($null -ne $tryRide) {
            $tryRideParams = @($tryRide.GetParameters())
            Check ($tryRideParams.Count -eq 1 -and $tryRideParams[0].ParameterType -eq $harmonyType) 'TryInstall takes one Harmony argument'
        }

        $agentType = $mbAsm.GetType('TaleWorlds.MountAndBlade.Agent', $true)
        $drivenType = $mbAsm.GetType('TaleWorlds.MountAndBlade.AgentDrivenProperties', $true)
        $drivenEnumType = $coreAsm.GetType('TaleWorlds.Core.DrivenProperty', $true)
        Check ($null -ne $agentType -and $null -ne $drivenType -and $null -ne $drivenEnumType) 'Agent/AgentDrivenProperties/DrivenProperty types exist in the game bin'
        $equipmentType = $coreAsm.GetType('TaleWorlds.Core.Equipment', $true)
        $buildDataType = $mbAsm.GetType('TaleWorlds.MountAndBlade.AgentBuildData', $true)
        $initAgent = $null
        $updateAgent = $null
        $setStat = $null
        if ($null -ne $agentType -and $null -ne $drivenType -and $null -ne $equipmentType -and $null -ne $buildDataType) {
            $initAgent = $agentType.GetMethod('InitializeAgentProperties', [Type[]]@($equipmentType, $buildDataType))
            $updateAgent = $agentType.GetMethod('UpdateAgentProperties', [Type]::EmptyTypes)
            $setStat = $drivenType.GetMethod('SetStat', [Type[]]@($drivenEnumType, [single]))
        }
        Check ($null -ne $initAgent -and $null -ne $updateAgent -and $null -ne $setStat) 'Agent.InitializeAgentProperties(Equipment,AgentBuildData), Agent.UpdateAgentProperties() and AgentDrivenProperties.SetStat(DrivenProperty,float) exist'
        $mountManeuver = [Enum]::Parse($drivenEnumType, 'MountManeuver')

        if ($null -ne $tryRide -and $null -ne $agentType -and $null -ne $drivenType -and $null -ne $setStat) {
            $rideId = 'freebattlesize.offline-riding-contract'
            $rideHarmony = [Activator]::CreateInstance($harmonyType, [object[]]@($rideId))
            $rideSavedEnabled = [bool](Get-Field 'Enabled')
            $rideSavedEnableToggle = [bool](Get-RideField 'RidingCapEnabled')
            $rideSavedCap = [int](Get-RideField 'RidingCap')
            $rideSavedPatched = [bool](Get-RideField 'RidingCapPatched')
            $rideLogMarker = 'RIDING_CAP_APPLIED agent_index=4242 riding_effective=750 cap=330 ground_maneuver=100 uncapped_maneuver='
            try {
                $installedRide = [bool]$tryRide.Invoke($null, [object[]]@($rideHarmony))
                Check $installedRide 'RidingCapPatches.TryInstall(Harmony) returns true on the real game assembly'
                Check ((Get-RideField 'RidingCapPatched') -eq $true) 'TryInstall sets RuntimeState.RidingCapPatched=true'
                Check ((Get-LogText $log).Contains('RIDING_CAP_PATCH_OK harmony=' + $rideId)) 'TryInstall logs RIDING_CAP_PATCH_OK with the Harmony instance id'

                $initInfo = $getPatchInfo.Invoke($null, [object[]]@($initAgent))
                $updateInfo = $getPatchInfo.Invoke($null, [object[]]@($updateAgent))
                $setInfo = $getPatchInfo.Invoke($null, [object[]]@($setStat))
                $initOurs = @(); $initPostOurs = @(); $updatePrefixOurs = @(); $updatePostOurs = @(); $setPrefixOurs = @()
                if ($null -ne $initInfo) {
                    $initOurs = @($initInfo.Prefixes | Where-Object { $_.owner -ceq $rideId -and $_.PatchMethod -ceq $beginCtx })
                    $initPostOurs = @($initInfo.Postfixes | Where-Object { $_.owner -ceq $rideId -and $_.PatchMethod -ceq $endCtx })
                }
                if ($null -ne $updateInfo) {
                    $updatePrefixOurs = @($updateInfo.Prefixes | Where-Object { $_.owner -ceq $rideId -and $_.PatchMethod -ceq $beginCtx })
                    $updatePostOurs = @($updateInfo.Postfixes | Where-Object { $_.owner -ceq $rideId -and $_.PatchMethod -ceq $endCtx })
                }
                if ($null -ne $setInfo) { $setPrefixOurs = @($setInfo.Prefixes | Where-Object { $_.owner -ceq $rideId -and $_.PatchMethod -ceq $capPrefix }) }
                Check ($initOurs.Count -eq 1 -and $initPostOurs.Count -eq 1) 'exactly one owned prefix and postfix are installed on Agent.InitializeAgentProperties'
                Check ($updatePrefixOurs.Count -eq 1 -and $updatePostOurs.Count -eq 1) 'exactly one owned prefix and postfix are installed on Agent.UpdateAgentProperties'
                Check ($setPrefixOurs.Count -eq 1) 'exactly one owned prefix is installed on AgentDrivenProperties.SetStat'

                $adp = [Activator]::CreateInstance($drivenType)
                [void]$setStat.Invoke($adp, [object[]]@($mountManeuver, [single]136.08))
                $passThrough = [single]$adp.GetStat($mountManeuver)
                Check ([Math]::Abs([double]$passThrough - 136.08) -lt 0.001) 'SetStat passes the value through when no Agent stats context is active'

                Set-Field 'Enabled' $true
                Set-RideCompatField 'RidingCapEnabled' $true
                Set-RideCompatField 'RidingCapPatched' $true
                Set-RideCompatField 'RidingCap' 330

                $idleAgent = [System.Runtime.Serialization.FormatterServices]::GetUninitializedObject($agentType)
                $ctxArgs = [object[]]@($idleAgent, $null)
                [void]$beginCtx.Invoke($null, $ctxArgs)
                Check ($null -eq $ctxArgs[1]) 'BeginStatsContext returns null previous context for an outer call'
                $otherAdp = [Activator]::CreateInstance($drivenType)
                [void]$setStat.Invoke($otherAdp, [object[]]@($mountManeuver, [single]136.08))
                $otherResult = [single]$otherAdp.GetStat($mountManeuver)
                Check ([Math]::Abs([double]$otherResult - 136.08) -lt 0.001) 'SetStat on another AgentDrivenProperties instance inside a stats context stays untouched'
                $nestedArgs = [object[]]@($idleAgent, $null)
                [void]$beginCtx.Invoke($null, $nestedArgs)
                Check ([object]::ReferenceEquals($nestedArgs[1], $idleAgent)) 'BeginStatsContext returns the current Agent for a nested call'
                [void]$endCtx.Invoke($null, [object[]]@($nestedArgs[1]))
                $restoredOtherAdp = [Activator]::CreateInstance($drivenType)
                [void]$setStat.Invoke($restoredOtherAdp, [object[]]@($mountManeuver, [single]136.08))
                Check ([Math]::Abs([double]([single]$restoredOtherAdp.GetStat($mountManeuver)) - 136.08) -lt 0.001) 'EndStatsContext restores the outer context'
                [void]$endCtx.Invoke($null, [object[]]@($ctxArgs[1]))
                $afterAdp = [Activator]::CreateInstance($drivenType)
                [void]$setStat.Invoke($afterAdp, [object[]]@($mountManeuver, [single]136.08))
                Check ([Math]::Abs([double]([single]$afterAdp.GetStat($mountManeuver)) - 136.08) -lt 0.001) 'SetStat passes through after the stats context has ended'

                # A real main-hero context with no rider/campaign is inert and never throws.
                $liveAgent = [System.Runtime.Serialization.FormatterServices]::GetUninitializedObject($agentType)
                $liveAdp = [Activator]::CreateInstance($drivenType)
                $rideIdleArgs = [object[]]@($liveAgent, $null)
                [void]$beginCtx.Invoke($null, $rideIdleArgs)
                try {
                    [void]$setStat.Invoke($liveAdp, [object[]]@($mountManeuver, [single]136.08))
                    $idleValue = [single]$liveAdp.GetStat($mountManeuver)
                    $idleOk = ([Math]::Abs([double]$idleValue - 136.08) -lt 0.001)
                } catch { $idleOk = $false } finally {
                    [void]$endCtx.Invoke($null, [object[]]@($rideIdleArgs[1]))
                }
                Check $idleOk 'installed cap is inert without a live campaign/rider'

                Check (-not (Get-LogText $log).Contains('RIDING_CAP_ERROR')) 'idle and wrong-context calls never log RIDING_CAP_ERROR'
            } finally {
                try { $rideHarmony.UnpatchAll($rideId) } catch { }
                Set-Field 'Enabled' $rideSavedEnabled
                Set-RideCompatField 'RidingCapEnabled' $rideSavedEnableToggle
                Set-RideCompatField 'RidingCap' $rideSavedCap
                Set-RideCompatField 'RidingCapPatched' $rideSavedPatched
            }
            $afterUninstallInfo = $getPatchInfo.Invoke($null, [object[]]@($setStat))
            $afterUninstallOurs = @()
            if ($null -ne $afterUninstallInfo) { $afterUninstallOurs = @($afterUninstallInfo.Prefixes | Where-Object { $_.owner -ceq $rideId }) }
            Check ($afterUninstallOurs.Count -eq 0) 'UnpatchAll removes the riding contract prefixes'
        }
    }
}

# --- Mount death on rider removal contract (v0.2.8) ------------------------
$killMountField = $rt.GetField('KillMountOnRiderDeath', $static)
$mountDeathPatchedField = $rt.GetField('MountDeathPatched', $static)
Check ($null -ne $killMountField) 'RuntimeState.KillMountOnRiderDeath exists'
Check ($null -ne $mountDeathPatchedField) 'RuntimeState.MountDeathPatched exists'
$rootField.SetValue($null, $installed)
$logField.SetValue($null, $log)
[IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-RideField 'KillMountOnRiderDeath') -eq $true) 'RuntimeState.KillMountOnRiderDeath defaults to true'
Check (-not [bool](Get-RideField 'MountDeathPatched')) 'RuntimeState.MountDeathPatched defaults to false before install'

$killProp = $settingsType.GetProperty('KillMountOnRiderDeath')
$hasKillUI = ($null -ne $killProp)
Check ($hasKillUI -and $killProp.PropertyType -eq [bool]) 'KillMountOnRiderDeath is a bool MCM property'
if ($hasKillUI) {
    $killBoolAttr = @($killProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyBoolAttribute' })
    $killGroupAttr = @($killProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
    Check ($killBoolAttr.Count -eq 1) 'mount-death toggle has one MCM SettingPropertyBool attribute'
    if ($killBoolAttr.Count -eq 1) {
        $kb = $killBoolAttr[0]
        Check ($kb.DisplayName -ceq '骑手退场时坐骑一并阵亡') 'MCM mount-death toggle label'
        Check (-not $kb.RequireRestart) 'MCM mount-death toggle does not require a restart'
        Check ($kb.HintText.Contains('阵亡') -and $kb.HintText.Contains('击晕') -and $kb.HintText.Contains('所有骑兵') -and $kb.HintText.Contains('包括玩家') -and $kb.HintText.Contains('关闭') -and $kb.HintText.Contains('原版') -and $kb.HintText.Contains('config.txt') -and $kb.HintText.Contains('下一场') -and $kb.HintText.Contains('无需重启')) 'MCM mount-death hint states scope, terminal states, persistence and restart policy'
    }
    Check ($killGroupAttr.Count -eq 1 -and $killGroupAttr[0].GroupName -ceq '坐骑处理' -and $killGroupAttr[0].GroupOrder -eq 3) 'MCM mount-death property group'
    $newKillSettings = [Activator]::CreateInstance($settingsType)
    Check ($newKillSettings.KillMountOnRiderDeath) 'new settings object reads runtime mount-death default true'
}

Check ($originalText.Contains('# FreeBattleSize 0.2.8')) 'shipped config.txt header names 0.2.8'
Check ($originalText.Contains('kill_mount_on_rider_death=true')) 'shipped config.txt contains kill_mount_on_rider_death=true'
Invoke-LoadConfig
Check ((Get-RideField 'KillMountOnRiderDeath') -eq $true) 'shipped config.txt loads the mount-death toggle as true'

# --- Mount-death config parsing, fallback and persistence -------------------
[IO.File]::WriteAllText($cfg, $originalText.Replace('kill_mount_on_rider_death=true', 'kill_mount_on_rider_death=false'), [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-RideField 'KillMountOnRiderDeath') -eq $false) 'config kill_mount_on_rider_death=false disables the feature'
[IO.File]::WriteAllText($cfg, $originalText.Replace('kill_mount_on_rider_death=true', 'kill_mount_on_rider_death=not-a-bool'), [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-RideField 'KillMountOnRiderDeath') -eq $true) 'invalid mount-death config value falls back to true'
[IO.File]::WriteAllText($cfg, $originalText.Replace("kill_mount_on_rider_death=true`r`n", ''), [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
Check ((Get-RideField 'KillMountOnRiderDeath') -eq $true) 'missing mount-death key keeps the default true'
[IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
$mountDefaultMethod = $rt.GetMethod('DefaultConfigText', $static)
$mountDefaultText = [string]$mountDefaultMethod.Invoke($null, @())
Check ($mountDefaultText.StartsWith('# FreeBattleSize 0.2.8') -and $mountDefaultText.Contains('kill_mount_on_rider_death=true')) 'DefaultConfigText ships the mount-death toggle true under the v0.2.8 header'

$setKillMethod = $rt.GetMethod('TryApplyUiKillMountOnRiderDeath', $static)
Check ($null -ne $setKillMethod) 'TryApplyUiKillMountOnRiderDeath(bool, out bool) exists'
$mountUiReady = ($hasKillUI -and $null -ne $setKillMethod)
if ($mountUiReady) {
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $kSettings = [Activator]::CreateInstance($settingsType)
    $kSettings.KillMountOnRiderDeath = $false
    $killOffText = $originalText.Replace('kill_mount_on_rider_death=true', 'kill_mount_on_rider_death=false')
    Check (-not $kSettings.KillMountOnRiderDeath -and (Get-RideField 'KillMountOnRiderDeath') -eq $false) 'UI mount-death toggle publishes false to runtime'
    Check ((Read-Text $cfg) -ceq $killOffText) 'mount-death UI off changes only its own value and preserves comments/line endings'
    Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after mount-death toggle success'
    Check ((Get-LogText $log).Contains('MOUNT_DEATH_UI_SET old=true requested=false applied=false persisted=true path=' + $cfg + ' next_battle=true')) 'mount-death success log records old/new/persisted/path/next_battle'
    Check (-not ([Activator]::CreateInstance($settingsType)).KillMountOnRiderDeath) 'new settings object reads updated runtime mount-death toggle'
    $kSettings.TargetBattleSize = 1800
    Check ((Read-Text $cfg) -ceq $killOffText.Replace('target_battle_size=2000', 'target_battle_size=1800')) 'target edit preserves kill_mount_on_rider_death=false'
    $kSettings.TargetBattleSize = 2000
    Check ((Read-Text $cfg) -ceq $killOffText) 'target round trip preserves kill_mount_on_rider_death=false bytes'
    $kSettings.KillMountOnRiderDeath = $true
    Check ($kSettings.KillMountOnRiderDeath -and (Get-RideField 'KillMountOnRiderDeath') -eq $true -and (Read-Text $cfg) -ceq $originalText) 'mount-death toggle back to true restores shipped config bytes'

    # Missing key: the UI appends it without rewriting unrelated lines.
    [IO.File]::WriteAllText($cfg, "enabled=true`r`n", [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $kMissing = [Activator]::CreateInstance($settingsType)
    $kMissing.KillMountOnRiderDeath = $false
    Check ((Read-Text $cfg) -ceq "enabled=true`r`nkill_mount_on_rider_death=false`r`n") 'missing mount-death key is appended once with lowercase false'
    Check (-not $kMissing.KillMountOnRiderDeath -and (Get-RideField 'KillMountOnRiderDeath') -eq $false) 'missing mount-death key update publishes false'

    # A failed write keeps both the bound value and the live runtime value.
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $lock = [IO.FileStream]::new($cfg, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $kFail = [Activator]::CreateInstance($settingsType)
        $kFail.KillMountOnRiderDeath = $false
        Check ($kFail.KillMountOnRiderDeath -and (Get-RideField 'KillMountOnRiderDeath') -eq $true) 'failed mount-death write leaves toggle/runtime true'
    } finally {
        $lock.Dispose()
    }
    Check ((Read-Text $cfg) -ceq $originalText) 'failed mount-death write leaves existing config bytes unchanged'
    Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after failed mount-death write'
    Check ((Get-LogText $log).Contains('MOUNT_DEATH_UI_SET_FAILED old=true requested=false applied=true persisted=false error=')) 'mount-death failure log keeps old value and marks persisted=false'

    # Missing module root is rejected before any disk access.
    $beforeKillReject = Read-Text $cfg
    $rootField.SetValue($null, '')
    try {
        $kReject = [Activator]::CreateInstance($settingsType)
        $kReject.KillMountOnRiderDeath = $false
        Check ($kReject.KillMountOnRiderDeath -and (Get-RideField 'KillMountOnRiderDeath') -eq $true) 'unavailable module root leaves mount-death toggle at true'
    } finally {
        $rootField.SetValue($null, $installed)
    }
    Check ((Read-Text $cfg) -ceq $beforeKillReject) 'rejected mount-death write leaves config bytes unchanged'
    Check ((Get-LogText $log).Contains('MOUNT_DEATH_UI_SET_REJECTED old=true requested=false reason=module-root-unavailable')) 'unavailable module root mount-death is logged as rejected'
}

# --- First save with no config.txt ships the mount-death default ------------
$freshMount = Join-Path $testRoot 'fresh-mount-death'
[void][IO.Directory]::CreateDirectory($freshMount)
$freshMountCfg = Join-Path $freshMount 'config.txt'
$rootField.SetValue($null, $freshMount)
$logField.SetValue($null, (Join-Path $freshMount 'logs\runtime.log'))
try {
    if ($hasKillUI) {
        $kFresh = [Activator]::CreateInstance($settingsType)
        $kFresh.TargetBattleSize = 2500
        Check ([IO.File]::Exists($freshMountCfg)) 'first save without config.txt creates config.txt for v0.2.8'
        if ([IO.File]::Exists($freshMountCfg)) {
            $freshMountText = Read-Text $freshMountCfg
            Check ($freshMountText.StartsWith('# FreeBattleSize 0.2.8') -and $freshMountText.Contains('kill_mount_on_rider_death=true')) 'first-save default config ships mount-death enabled under the v0.2.8 header'
        }
    }
} finally {
    $rootField.SetValue($null, $installed)
    $logField.SetValue($null, $log)
}

# --- Reconcile reads runtime without writing disk ---------------------------
$reconcileKill = $settingsType.GetMethod('ReconcileKillMountOnRiderDeathFromRuntime', $instance)
Check ($null -ne $reconcileKill) 'ReconcileKillMountOnRiderDeathFromRuntime(bool) exists'
if ($mountUiReady -and $null -ne $reconcileKill) {
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $kReconcile = [Activator]::CreateInstance($settingsType)
    $reconcileBefore = Read-Text $cfg
    [void]$reconcileKill.Invoke($kReconcile, [object[]]@($false))
    Check ((-not $kReconcile.KillMountOnRiderDeath) -and (Get-RideField 'KillMountOnRiderDeath') -eq $true -and (Read-Text $cfg) -ceq $reconcileBefore) 'ReconcileKillMountOnRiderDeathFromRuntime(false) updates only the settings object'
    [void]$reconcileKill.Invoke($kReconcile, [object[]]@($true))
    Check ($kReconcile.KillMountOnRiderDeath -and (Read-Text $cfg) -ceq $reconcileBefore) 'ReconcileKillMountOnRiderDeathFromRuntime(true) restores the settings object without disk writes'
}

# --- Pure policy helpers and the real Harmony hook on Mission.OnAgentRemoved -
$mountDeathType = $asm.GetType('FreeBattleSize.MountDeathPatches', $false)
Check ($null -ne $mountDeathType) 'MountDeathPatches type exists in the built assembly'
if ($null -ne $mountDeathType) {
    $agentStateType = $coreAsm.GetType('TaleWorlds.Core.AgentState', $true)
    $terminalState = $mountDeathType.GetMethod('IsTerminalRiderState', $static)
    $shouldQueue = $mountDeathType.GetMethod('ShouldQueueMount', $static)
    $shouldKill = $mountDeathType.GetMethod('ShouldKillQueuedMount', $static)
    Check ($null -ne $terminalState) 'IsTerminalRiderState(AgentState) exists'
    Check ($null -ne $shouldQueue) 'ShouldQueueMount(bool,bool,bool,bool) exists'
    Check ($null -ne $shouldKill) 'ShouldKillQueuedMount(bool,bool,bool,bool,bool) exists'
    if ($null -ne $terminalState) {
        foreach ($terminalName in @('Killed', 'Unconscious')) {
            $stateValue = [Enum]::Parse($agentStateType, $terminalName)
            Check ([bool]$terminalState.Invoke($null, [object[]]@($stateValue))) ('IsTerminalRiderState treats ' + $terminalName + ' as terminal')
        }
        foreach ($nonTerminalName in @('Active', 'Routed')) {
            $stateValue = [Enum]::Parse($agentStateType, $nonTerminalName)
            Check (-not [bool]$terminalState.Invoke($null, [object[]]@($stateValue))) ('IsTerminalRiderState ignores ' + $nonTerminalName)
        }
    }
    if ($null -ne $shouldQueue) {
        $queueCases = @(
            @($true, $true, $true, $true, $true, 'enabled human terminal rider with mount queues'),
            @($false, $true, $true, $true, $false, 'disabled feature never queues'),
            @($true, $false, $true, $true, $false, 'non-human rider never queues'),
            @($true, $true, $false, $true, $false, 'non-terminal rider state never queues'),
            @($true, $true, $true, $false, $false, 'rider without a mount never queues')
        )
        foreach ($qc in $queueCases) {
            $got = [bool]$shouldQueue.Invoke($null, [object[]]@([bool]$qc[0], [bool]$qc[1], [bool]$qc[2], [bool]$qc[3]))
            Check ($got -eq [bool]$qc[4]) ('ShouldQueueMount: ' + $qc[5])
        }
    }
    if ($null -ne $shouldKill) {
        $killCases = @(
            @($true, $true, $true, $true, $false, $true, 'enabled live same-mission unridden mount dies'),
            @($false, $true, $true, $true, $false, $false, 'disabled feature never kills a queued mount'),
            @($true, $false, $true, $true, $false, $false, 'a different or finished mission never kills'),
            @($true, $true, $false, $true, $false, $false, 'inactive mount is skipped'),
            @($true, $true, $true, $false, $false, $false, 'already dead mount is skipped'),
            @($true, $true, $true, $true, $true, $false, 'mount ridden by another living rider is skipped')
        )
        foreach ($kc in $killCases) {
            $got = [bool]$shouldKill.Invoke($null, [object[]]@([bool]$kc[0], [bool]$kc[1], [bool]$kc[2], [bool]$kc[3], [bool]$kc[4]))
            Check ($got -eq [bool]$kc[5]) ('ShouldKillQueuedMount: ' + $kc[6])
        }
    }
    $flusher = $mountDeathType.GetMethod('FlushPending', $static)
    $resetMount = $mountDeathType.GetMethod('Reset', $static)
    $pendingProp = $mountDeathType.GetProperty('PendingCount', $static)
    Check ($null -ne $flusher -and $null -ne $resetMount -and $null -ne $pendingProp) 'FlushPending/Reset/PendingCount diagnostics exist'
    if ($null -ne $resetMount) { [void]$resetMount.Invoke($null, @()) }
    if ($null -ne $pendingProp) { Check ([int]$pendingProp.GetValue($null) -eq 0) 'Reset leaves no pending mounts' }
    if ($null -ne $flusher) {
        try { [void]$flusher.Invoke($null, @()); $emptyFlushOk = $true } catch { $emptyFlushOk = $false }
        Check $emptyFlushOk 'FlushPending is a no-op with an empty queue'
    }
    $postfix = $mountDeathType.GetMethod('OnAgentRemovedPostfix', $static)
    Check ($null -ne $postfix) 'OnAgentRemovedPostfix exists'
    if ($null -ne $postfix) {
        $postfixParams = @($postfix.GetParameters())
        Check ($postfixParams.Count -eq 2 -and $postfixParams[0].Name -ceq 'affectedAgent' -and $postfixParams[0].ParameterType -eq $agentType -and $postfixParams[1].Name -ceq 'agentState' -and $postfixParams[1].ParameterType -eq $agentStateType) 'OnAgentRemovedPostfix consumes the Mission.OnAgentRemoved affectedAgent/agentState subset'
    }
    $mountInstall = $mountDeathType.GetMethod('TryInstall', $static)
    Check ($null -ne $mountInstall) 'MountDeathPatches.TryInstall(Harmony) exists'
    $missionType = $mbAsm.GetType('TaleWorlds.MountAndBlade.Mission', $true)
    $onRemovedTarget = $missionType.GetMethod('OnAgentRemoved', $instance)
    Check ($null -ne $onRemovedTarget -and @($onRemovedTarget.GetParameters()).Count -eq 4) 'Mission.OnAgentRemoved(Agent,Agent,AgentState,KillingBlow) exists'
    if ($null -ne $mountInstall -and $null -ne $onRemovedTarget) {
        $mountId = 'freebattlesize.offline-mount-death-contract'
        $mountHarmony = [Activator]::CreateInstance($harmonyType, [object[]]@($mountId))
        $mountSavedEnabled = [bool](Get-Field 'Enabled')
        $mountSavedKill = (Get-RideField 'KillMountOnRiderDeath')
        $mountSavedPatched = [bool](Get-RideField 'MountDeathPatched')
        try {
            Set-Field 'Enabled' $true
            if ($null -ne $killMountField) { $killMountField.SetValue($null, $true) }
            $mountedOk = [bool]$mountInstall.Invoke($null, [object[]]@($mountHarmony))
            Check ($mountedOk -and [bool](Get-RideField 'MountDeathPatched')) 'TryInstall reports success and marks MountDeathPatched'
            $mountLog = Get-LogText $log
            Check ($mountLog.Contains('MOUNT_DEATH_PATCH_OK harmony=' + $mountId + ' target=Mission.OnAgentRemoved')) 'MOUNT_DEATH_PATCH_OK records harmony and target'
            $mountInfo = $getPatchInfo.Invoke($null, [object[]]@($onRemovedTarget))
            $ourMountPostfixes = @()
            if ($null -ne $mountInfo) { $ourMountPostfixes = @($mountInfo.Postfixes | Where-Object { $_.owner -ceq $mountId -and $_.PatchMethod -ceq $postfix }) }
            Check ($ourMountPostfixes.Count -eq 1) 'Harmony reports exactly one installed FreeBattleSize postfix on Mission.OnAgentRemoved'
            if ($null -ne $postfix -and $null -ne $terminalState) {
                $killState = [Enum]::Parse($agentStateType, 'Killed')
                try { [void]$postfix.Invoke($null, [object[]]@($null, $killState)); $idlePostfixOk = $true } catch { $idlePostfixOk = $false }
                Check $idlePostfixOk 'installed OnAgentRemovedPostfix is inert for a null affectedAgent'
                Check (-not (Get-LogText $log).Contains('MOUNT_DEATH_QUEUE_ERROR')) 'idle postfix calls never log MOUNT_DEATH_QUEUE_ERROR'
                if ($null -ne $pendingProp) { Check ([int]$pendingProp.GetValue($null) -eq 0) 'idle postfix calls enqueue nothing' }
                try { [void]$flusher.Invoke($null, @()); $idleFlushOk = $true } catch { $idleFlushOk = $false }
                Check $idleFlushOk 'FlushPending stays inert when no live queued mount exists'
                Check (-not (Get-LogText $log).Contains('MOUNT_DEATH_KILL_ERROR')) 'empty flush never logs MOUNT_DEATH_KILL_ERROR'
            }
        } finally {
            try { $mountHarmony.UnpatchAll($mountId) } catch { }
            if ($null -ne $resetMount) { [void]$resetMount.Invoke($null, @()) }
            Set-Field 'Enabled' $mountSavedEnabled
            if ($null -ne $killMountField -and $null -ne $mountSavedKill) { $killMountField.SetValue($null, $mountSavedKill) }
            if ($null -ne $mountDeathPatchedField -and $null -ne $mountSavedPatched) { $mountDeathPatchedField.SetValue($null, $mountSavedPatched) }
        }
        $afterMountInfo = $getPatchInfo.Invoke($null, [object[]]@($onRemovedTarget))
        $afterMountOurs = @()
        if ($null -ne $afterMountInfo) { $afterMountOurs = @($afterMountInfo.Postfixes | Where-Object { $_.owner -ceq $mountId }) }
        Check ($afterMountOurs.Count -eq 0) 'UnpatchAll removes the mount-death postfix from Mission.OnAgentRemoved'
    }
}

Write-Host ("RESULT passed=" + $script:Passed + " failed=" + $script:Failed + " testRoot=" + $testRoot)
if ($script:Failed -gt 0) { exit 1 }
exit 0
