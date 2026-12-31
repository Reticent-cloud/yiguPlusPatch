[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ArtifactsDir,
    [Parameter(Mandatory = $true)]
    [string]$McmDll,
    [string]$GameBinDir = ''
)

# Offline contract tests for the v0.2.18 MCM settings page (field battle size plus a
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
# resolved from the game bin when the skill-cap patch type is inspected. The
# remote-talk UI types additionally resolve SandBox.View, TaleWorlds.MountAndBlade.View
# and Bannerlord.UIExtenderEx from their module bin directories.
$script:ResolveDirs = @(
    $script:GameBinProbe,
    (Join-Path $gameRoot 'Modules\Native\bin\Win64_Shipping_Client'),
    (Join-Path $gameRoot 'Modules\SandBox\bin\Win64_Shipping_Client'),
    (Join-Path $gameRoot 'Modules\Bannerlord.UIExtenderEx\bin\Win64_Shipping_Client'),
    (Join-Path $gameRoot 'Modules\Bannerlord.Harmony\bin\Win64_Shipping_Client')
)
$resolveHandler = [ResolveEventHandler] {
    param($sender, $eventArgs)
    try {
        $shortName = ([Reflection.AssemblyName]::new($eventArgs.Name)).Name + '.dll'
        foreach ($dir in $script:ResolveDirs) {
            $probe = Join-Path $dir $shortName
            if ([IO.File]::Exists($probe)) { return [Reflection.Assembly]::LoadFrom($probe) }
        }
    } catch { }
    return $null
}
[AppDomain]::CurrentDomain.add_AssemblyResolve($resolveHandler)

$stagingDll = Join-Path $artifacts 'bin\Win64_Shipping_Client\yiguPlusPatch.dll'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('fbs-mcm-offline-' + [Guid]::NewGuid().ToString('N'))
$installed = Join-Path $testRoot 'installed'
[void][IO.Directory]::CreateDirectory($testRoot)
Copy-Item -LiteralPath $artifacts -Destination $installed -Recurse
$dll = Join-Path $installed 'bin\Win64_Shipping_Client\yiguPlusPatch.dll'
$cfg = Join-Path $installed 'config.txt'
$log = Join-Path $installed 'logs\runtime.log'

Write-Host ("TestRoot=" + $testRoot)
$mcmAsm = [Reflection.Assembly]::LoadFrom($mcmPath)
$asm = [Reflection.Assembly]::LoadFrom($dll)
$rt = $asm.GetType('yiguPlusPatch.RuntimeState', $true)
$settingsType = $asm.GetType('yiguPlusPatch.yiguPlusPatchSettings', $true)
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
Check ($references -contains 'Bannerlord.UIExtenderEx') 'assembly references Bannerlord.UIExtenderEx for the remote-talk encyclopedia UI'
Check ($references -contains 'SandBox.View' -and $references -contains 'TaleWorlds.ScreenSystem') 'assembly references SandBox.View and TaleWorlds.ScreenSystem for the map-conversation guard'
Check ($settingsType.IsPublic -and $settingsType.IsSealed) 'settings type is public sealed'
Check ($settingsType.BaseType.IsGenericType -and $settingsType.BaseType.GetGenericArguments()[0] -eq $settingsType) 'settings derives from AttributeGlobalSettings<T>'
Check ((Get-Field 'Version') -ceq 'yigupluspatch/0.3.3-rts-near-self-move') 'runtime version is yigupluspatch/0.3.3-rts-near-self-move'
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
Check ($s.Id -ceq 'yiguPlusPatch') 'MCM settings Id'
Check ($s.DisplayName -ceq 'yiguPlusPatch 衣谷增强补丁') 'MCM display name'
Check ($s.FolderName -ceq 'yiguPlusPatch') 'MCM folder name'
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
    Check ($ra.DisplayName -ceq '骑术等级上限') 'MCM riding cap slider label'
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
    Check ($rtAttr.DisplayName -ceq '限制骑术等级') 'MCM riding cap toggle label'
    Check (-not $rtAttr.RequireRestart) 'MCM riding cap toggle does not require a restart'
    Check ($rtAttr.HintText.Contains('玩家') -and $rtAttr.HintText.Contains('转向') -and $rtAttr.HintText.Contains('升级') -and $rtAttr.HintText.Contains('config.txt') -and $rtAttr.HintText.Contains('下一场') -and $rtAttr.HintText.Contains('无需重启') -and $rtAttr.HintText.Contains('同伴') -and $rtAttr.HintText.Contains('AI')) 'MCM riding toggle hint states scope, what is capped, persistence and restart policy'
}
Check ($rideToggleGroupAttr.Count -eq 1 -and $rideToggleGroupAttr[0].GroupName -ceq '骑术操控' -and $rideToggleGroupAttr[0].GroupOrder -eq 2) 'MCM riding toggle property group'

# --- Loading the shipped config --------------------------------------------
$originalText = Read-Text $cfg
Check ($originalText.Contains('# yiguPlusPatch 0.3.3')) 'shipped config.txt header names 0.2.18'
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
    Check ($t.Contains('enabled=true') -and $t.Contains('target_battle_size=2500') -and $t.StartsWith('# yiguPlusPatch 0.3.3')) 'created config is enabled with 2500 and v0.2.18 comments'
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
$managedType = $asm.GetType('yiguPlusPatch.ManagedPatches', $true)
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
    $skillType = $asm.GetType('yiguPlusPatch.SkillCapPatches', $true)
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
    Check ($null -ne $focusTarget -and $ourFocus.Count -eq 1) 'Harmony reports exactly one installed yiguPlusPatch postfix on HeroDeveloper.GetFocusFactor'

    $refreshTarget = $skillVmType.GetMethod('RefreshWithCurrentValues', $instance)
    $refreshPatches = $getPatchInfo.Invoke($null, [object[]]@($refreshTarget))
    $ourRefresh = @()
    if ($null -ne $refreshPatches) { $ourRefresh = @($refreshPatches.Postfixes | Where-Object { $_.owner -ceq $harmonyId -and $_.PatchMethod -ceq $refreshPostfix }) }
    Check ($null -ne $refreshTarget -and $ourRefresh.Count -eq 1) 'Harmony reports exactly one installed yiguPlusPatch postfix on SkillVM.RefreshWithCurrentValues'

    $rateTipTarget = $helperType.GetMethod('GetLearningRateTooltip', $static)
    $rateTipPatches = $getPatchInfo.Invoke($null, [object[]]@($rateTipTarget))
    $ourRateTip = @()
    if ($null -ne $rateTipPatches) { $ourRateTip = @($rateTipPatches.Postfixes | Where-Object { $_.owner -ceq $harmonyId -and $_.PatchMethod -ceq $rateTooltipPostfix }) }
    Check ($null -ne $rateTipTarget -and $ourRateTip.Count -eq 1) 'Harmony reports exactly one installed yiguPlusPatch postfix on CampaignUIHelper.GetLearningRateTooltip'

    $limitTipTarget = $helperType.GetMethod('GetLearningLimitTooltip', $static)
    $limitTipPatches = $getPatchInfo.Invoke($null, [object[]]@($limitTipTarget))
    $ourLimitTip = @()
    if ($null -ne $limitTipPatches) { $ourLimitTip = @($limitTipPatches.Postfixes | Where-Object { $_.owner -ceq $harmonyId -and $_.PatchMethod -ceq $limitTooltipPostfix }) }
    Check ($null -ne $limitTipTarget -and $ourLimitTip.Count -eq 1) 'Harmony reports exactly one installed yiguPlusPatch postfix on CampaignUIHelper.GetLearningLimitTooltip'

    # Negative contract: the Yigu-guarded model methods must no longer carry our hooks.
    $modelType = $campAsm.GetType('TaleWorlds.CampaignSystem.GameComponents.DefaultCharacterDevelopmentModel', $true)
    foreach ($protectedName in @('CalculateLearningLimit', 'CalculateLearningRate')) {
        $protectedMethod = $modelType.GetMethod($protectedName, $instance)
        $protectedInfo = $null
        if ($null -ne $protectedMethod) { $protectedInfo = $getPatchInfo.Invoke($null, [object[]]@($protectedMethod)) }
        $oursProtected = @()
        if ($null -ne $protectedInfo) { $oursProtected = @($protectedInfo.Postfixes | Where-Object { $_.owner -ceq $harmonyId }) }
        Check ($null -ne $protectedMethod -and $oursProtected.Count -eq 0) ('no yiguPlusPatch postfix is installed on the Yigu-protected DefaultCharacterDevelopmentModel.' + $protectedName)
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
        $bsId = 'yigupluspatch.offline-siege-contract'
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
    $ridingType = $asm.GetType('yiguPlusPatch.RidingCapPatches', $false)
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

        # --- Riding skill hard cap, the v0.2.18 primary mechanism -------------
        $clampRiding = $ridingType.GetMethod('ClampRiding', $static)
        Check ($null -ne $clampRiding) 'RidingCapPatches.ClampRiding pure helper exists'
        if ($null -ne $clampRiding) {
            Check ([int]$clampRiding.Invoke($null, [object[]]@(902, 330)) -eq 330) 'ClampRiding(902,330) returns 330'
            Check ([int]$clampRiding.Invoke($null, [object[]]@(330, 330)) -eq 330) 'ClampRiding(330,330) returns 330'
            Check ([int]$clampRiding.Invoke($null, [object[]]@(100, 330)) -eq 100) 'ClampRiding(100,330) keeps 100'
            Check ([int]$clampRiding.Invoke($null, [object[]]@(500, 0)) -eq 500) 'ClampRiding(500,0) passes through for a non-positive cap'
            Check ([int]$clampRiding.Invoke($null, [object[]]@(500, -1)) -eq 500) 'ClampRiding(500,-1) passes through for a negative cap'
        }
        $xpStopped = $ridingType.GetMethod('RidingXpStopped', $static)
        Check ($null -ne $xpStopped) 'RidingCapPatches.RidingXpStopped pure helper exists'
        if ($null -ne $xpStopped) {
            Check ([bool]$xpStopped.Invoke($null, [object[]]@(330, 330))) 'RidingXpStopped(330,330) stops Riding experience at the cap'
            Check (-not [bool]$xpStopped.Invoke($null, [object[]]@(329, 330))) 'RidingXpStopped(329,330) keeps learning below the cap'
            Check (-not [bool]$xpStopped.Invoke($null, [object[]]@(500, 0))) 'RidingXpStopped(500,0) never stops experience for a non-positive cap'
        }
        $skillClampPostfix = $ridingType.GetMethod('HeroGetSkillValuePostfix', $static)
        Check ($null -ne $skillClampPostfix) 'RidingCapPatches.HeroGetSkillValuePostfix exists (primary Riding clamp)'
        if ($null -ne $skillClampPostfix) {
            $scParams = @($skillClampPostfix.GetParameters())
            Check ($scParams.Count -eq 3 -and $scParams[2].Name -ceq '__result' -and $scParams[2].ParameterType.IsByRef -and ($scParams[2].ParameterType.GetElementType() -eq [int])) 'HeroGetSkillValuePostfix is (Hero __instance, SkillObject skill, ref int __result)'
            $scArgs = @($null, $null, [int]902)
            try { [void]$skillClampPostfix.Invoke($null, $scArgs); $scOk = $true } catch { $scOk = $false }
            Check ($scOk -and [int]$scArgs[2] -eq 902) 'HeroGetSkillValuePostfix is a no-op without a main hero and never throws'
        }
        $levelBlockPrefix = $ridingType.GetMethod('BlockRidingLevelFromXpPrefix', $static)
        Check ($null -ne $levelBlockPrefix) 'RidingCapPatches.BlockRidingLevelFromXpPrefix exists (v0.2.18 notification fix)'
        if ($null -ne $levelBlockPrefix) {
            $lbp = @($levelBlockPrefix.GetParameters())
            Check ($lbp.Count -eq 3 -and $lbp[0].Name -ceq '__instance' -and $lbp[1].Name -ceq 'skill' -and $lbp[2].Name -ceq 'changeAmount') 'BlockRidingLevelFromXpPrefix is (HeroDeveloper __instance, SkillObject skill, int changeAmount)'
            try {
                $lbResult = [bool]$levelBlockPrefix.Invoke($null, [object[]]@($null, $null, 693))
                Check $lbResult 'BlockRidingLevelFromXpPrefix is fail-open without a hero developer'
            } catch {
                Check $false 'BlockRidingLevelFromXpPrefix is fail-open without a hero developer' $_.Exception.Message
            }
        }

        $eligibleRider = $ridingType.GetMethod('IsEligiblePlayerRider', $static)
        Check ($null -ne $eligibleRider) 'RidingCapPatches.IsEligiblePlayerRider pure helper exists'
        if ($null -ne $eligibleRider) {
            $erParams = @($eligibleRider.GetParameters())
            Check ($erParams.Count -eq 3 -and $erParams[0].ParameterType -eq [bool] -and $erParams[1].ParameterType -eq [bool] -and $erParams[2].ParameterType -eq [bool]) 'IsEligiblePlayerRider(bool,bool,bool) signature'
            $erNone = [bool]$eligibleRider.Invoke($null, [object[]]@($false, $false, $false))
            Check (-not $erNone) 'a non-main AI rider that is not the player character is ineligible'
            $erMain = [bool]$eligibleRider.Invoke($null, [object[]]@($true, $false, $false))
            Check $erMain 'the main agent is eligible even before controller or character checks'
            $erController = [bool]$eligibleRider.Invoke($null, [object[]]@($false, $true, $false))
            Check $erController 'a player-controlled rider is eligible before MainAgent is assigned'
            $erCharacter = [bool]$eligibleRider.Invoke($null, [object[]]@($false, $false, $true))
            Check $erCharacter 'the player character riding a spawned mount is eligible before the rider Build assigns MainAgent'
        }

        $reconcileRide = $ridingType.GetMethod('ReconcileMainAgentMount', $static)
        $resetRide = $ridingType.GetMethod('Reset', $static)
        Check ($null -ne $reconcileRide) 'RidingCapPatches.ReconcileMainAgentMount exists for the post-spawn safety net'
        Check ($null -ne $resetRide) 'RidingCapPatches.Reset exists for mission lifecycle cleanup'
        if ($null -ne $resetRide) {
            try { [void]$resetRide.Invoke($null, @()); $resetRideOk = $true } catch { $resetRideOk = $false }
            Check $resetRideOk 'RidingCapPatches.Reset is a safe no-op outside a mission'
        }
        $rideClampRawField = $ridingType.GetField('_lastSkillClampRaw', $static)
        $rideClampCapField = $ridingType.GetField('_lastSkillClampCap', $static)
        $rideXpChangeField = $ridingType.GetField('_lastXpBlockChange', $static)
        $rideXpCapField = $ridingType.GetField('_lastXpBlockCap', $static)
        $rideStatsAgentField = $ridingType.GetField('_statsAgent', $static)
        Check ($null -ne $rideClampRawField -and $null -ne $rideClampCapField -and $null -ne $rideXpChangeField -and $null -ne $rideXpCapField -and $null -ne $rideStatsAgentField) 'RidingCapPatches keeps integer dedup/thread-static cleanup fields'
        Check ($null -eq $ridingType.GetField('_lastSkillClampKey', $static) -and $null -eq $ridingType.GetField('_lastXpBlockKey', $static)) 'RidingCapPatches hot clamp/XP dedup no longer allocates string keys'
        if ($null -ne $resetRide -and $null -ne $rideClampRawField -and $null -ne $rideClampCapField -and $null -ne $rideXpChangeField -and $null -ne $rideXpCapField) {
            $rideClampRawField.SetValue($null, 1023)
            $rideClampCapField.SetValue($null, 330)
            $rideXpChangeField.SetValue($null, 693)
            $rideXpCapField.SetValue($null, 330)
            try { [void]$resetRide.Invoke($null, @()) } catch { }
            Check ([int]$rideClampRawField.GetValue($null) -eq [int]::MinValue -and [int]$rideClampCapField.GetValue($null) -eq [int]::MinValue -and [int]$rideXpChangeField.GetValue($null) -eq [int]::MinValue -and [int]$rideXpCapField.GetValue($null) -eq [int]::MinValue) 'RidingCapPatches.Reset clears hot-path dedup state and string keys'
        }
        if ($null -ne $reconcileRide) {
            $rcSavedEnabled = [bool](Get-Field 'Enabled')
            $rcSavedToggle = [bool](Get-RideField 'RidingCapEnabled')
            $rcSavedPatched = [bool](Get-RideField 'RidingCapPatched')
            try {
                Set-Field 'Enabled' $true
                Set-RideCompatField 'RidingCapEnabled' $true
                Set-RideCompatField 'RidingCapPatched' $true
                $rcBefore = Get-LogText $log
                try { [void]$reconcileRide.Invoke($null, @()); $reconcileIdleOk = $true } catch { $reconcileIdleOk = $false }
                $rcAfter = Get-LogText $log
                Check $reconcileIdleOk 'ReconcileMainAgentMount is a safe no-op without a live mission'
                Check (-not $rcAfter.Contains('RIDING_CAP_RECONCILE_ERROR')) 'ReconcileMainAgentMount without a mission never logs RIDING_CAP_RECONCILE_ERROR'
                Check (-not $rcAfter.Substring($rcBefore.Length).Contains('RIDING_CAP_RECONCILE ')) 'ReconcileMainAgentMount without a mission does not log a reconcile line'
            } finally {
                Set-Field 'Enabled' $rcSavedEnabled
                Set-RideCompatField 'RidingCapEnabled' $rcSavedToggle
                Set-RideCompatField 'RidingCapPatched' $rcSavedPatched
            }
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
            $rideId = 'yigupluspatch.offline-riding-contract'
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

# --- Mount death on rider removal contract (v0.2.18) ------------------------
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

Check ($originalText.Contains('# yiguPlusPatch 0.3.3')) 'shipped config.txt header names 0.2.18'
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
Check ($mountDefaultText.StartsWith('# yiguPlusPatch 0.3.3') -and $mountDefaultText.Contains('kill_mount_on_rider_death=true')) 'DefaultConfigText ships the mount-death toggle true under the v0.2.18 header'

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
        Check ([IO.File]::Exists($freshMountCfg)) 'first save without config.txt creates config.txt for v0.2.18'
        if ([IO.File]::Exists($freshMountCfg)) {
            $freshMountText = Read-Text $freshMountCfg
            Check ($freshMountText.StartsWith('# yiguPlusPatch 0.3.3') -and $freshMountText.Contains('kill_mount_on_rider_death=true')) 'first-save default config ships mount-death enabled under the v0.2.18 header'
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
$mountDeathType = $asm.GetType('yiguPlusPatch.MountDeathPatches', $false)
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
        $mountId = 'yigupluspatch.offline-mount-death-contract'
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
            Check ($ourMountPostfixes.Count -eq 1) 'Harmony reports exactly one installed yiguPlusPatch postfix on Mission.OnAgentRemoved'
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

# --- Agent slot budget contract (v0.2.18) -------------------------------------
$budgetMinField = $rt.GetField('AgentSlotBudgetMin', $static)
$budgetMaxField = $rt.GetField('AgentSlotBudgetMax', $static)
$maxAgentsField = $rt.GetField('MaxAgentSlots', $static)
$budgetEnabledField = $rt.GetField('AgentSlotBudgetEnabled', $static)
$budgetPatchedField = $rt.GetField('AgentSlotBudgetPatched', $static)
Check ($null -ne $budgetMinField -and $null -ne $budgetMaxField) 'RuntimeState agent-slot budget range fields exist'
Check ($null -ne $maxAgentsField -and $null -ne $budgetEnabledField -and $null -ne $budgetPatchedField) 'RuntimeState agent-slot budget state fields exist'
if ($null -ne $budgetMinField -and $null -ne $budgetMaxField) {
    Check ([int]$budgetMinField.GetValue($null) -eq 400 -and [int]$budgetMaxField.GetValue($null) -eq 8160) 'agent-slot budget range is 400..8160'
}
$rootField.SetValue($null, $installed)
$logField.SetValue($null, $log)
[IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
if ($null -ne $maxAgentsField -and $null -ne $budgetEnabledField -and $null -ne $budgetPatchedField) {
    Check ([int]$maxAgentsField.GetValue($null) -eq 4800) 'RuntimeState.MaxAgentSlots defaults to 4800'
    Check ([bool]$budgetEnabledField.GetValue($null)) 'RuntimeState.AgentSlotBudgetEnabled defaults to true'
    Check (-not [bool]$budgetPatchedField.GetValue($null)) 'RuntimeState.AgentSlotBudgetPatched defaults to false before install'
}

$budgetToggleProp = $settingsType.GetProperty('AgentSlotBudgetEnabled')
$budgetMaxProp = $settingsType.GetProperty('MaxAgentSlots')
Check ($null -ne $budgetToggleProp -and $budgetToggleProp.PropertyType -eq [bool]) 'AgentSlotBudgetEnabled is a bool MCM property'
Check ($null -ne $budgetMaxProp -and $budgetMaxProp.PropertyType -eq [int]) 'MaxAgentSlots is an int MCM property'
if ($null -ne $budgetToggleProp) {
    $bta = @($budgetToggleProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyBoolAttribute' })
    $btg = @($budgetToggleProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
    Check ($bta.Count -eq 1) 'agent-slot budget toggle has one MCM SettingPropertyBool attribute'
    if ($bta.Count -eq 1) {
        Check ($bta[0].DisplayName -ceq '启用 Agent 槽位预算') 'MCM agent-slot budget toggle label'
        Check (-not $bta[0].RequireRestart) 'MCM agent-slot budget toggle does not require a restart'
        $bh = [string]$bta[0].HintText
        Check ($bh.Contains('骑兵') -and $bh.Contains('步兵') -and $bh.Contains('4800') -and $bh.Contains('3200') -and $bh.Contains('config.txt') -and $bh.Contains('下一场') -and $bh.Contains('无需重启')) 'MCM agent-slot budget toggle hint states costs, defaults, persistence and restart policy'
    }
    Check ($btg.Count -eq 1 -and $btg[0].GroupName -ceq '性能预算' -and $btg[0].GroupOrder -eq 4) 'MCM agent-slot budget toggle group is 性能预算 order 4'
    $nbSettings = [Activator]::CreateInstance($settingsType)
    Check ($nbSettings.AgentSlotBudgetEnabled) 'new settings object reads runtime agent-slot budget toggle default true'
}
if ($null -ne $budgetMaxProp) {
    $bma = @($budgetMaxProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyIntegerAttribute' })
    $bmg = @($budgetMaxProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
    Check ($bma.Count -eq 1) 'max agent slots has one MCM SettingPropertyInteger attribute'
    if ($bma.Count -eq 1) {
        Check ($bma[0].MinValue -eq 400 -and $bma[0].MaxValue -eq 8160) 'MCM max agent slots range is 400..8160'
        Check ($bma[0].DisplayName -ceq '最大 Agent 槽位预算') 'MCM max agent slots label'
        Check (-not $bma[0].RequireRestart) 'MCM max agent slots does not require a restart'
        $mh = [string]$bma[0].HintText
        Check ($mh.Contains('4800') -and $mh.Contains('3200') -and $mh.Contains('骑兵') -and $mh.Contains('2') -and $mh.Contains('步兵') -and $mh.Contains('1') -and $mh.Contains('config.txt') -and $mh.Contains('下一场') -and $mh.Contains('无需重启')) 'MCM max agent slots hint states default, preset, costs, persistence and restart policy'
    }
    Check ($bmg.Count -eq 1 -and $bmg[0].GroupName -ceq '性能预算' -and $bmg[0].GroupOrder -eq 4) 'MCM max agent slots group is 性能预算 order 4'
    $nbSettings2 = [Activator]::CreateInstance($settingsType)
    Check ($nbSettings2.MaxAgentSlots -eq 4800) 'new settings object reads runtime max agent slots default 4800'
}

if ($null -ne $maxAgentsField -and $null -ne $budgetEnabledField) {
    Check ($originalText.Contains('# yiguPlusPatch 0.3.3')) 'shipped config.txt header names 0.2.18'
    Check ($originalText.Contains('agent_slot_budget_enabled=true') -and $originalText.Contains('max_agent_slots=4800')) 'shipped config.txt contains enabled agent-slot budget at 4800'
    Invoke-LoadConfig
    Check ([bool]$budgetEnabledField.GetValue($null) -and [int]$maxAgentsField.GetValue($null) -eq 4800) 'shipped config.txt loads agent-slot budget enabled at 4800'
    Check ((Get-RideField 'KillMountOnRiderDeath') -eq $true -and (Get-RideField 'RidingCap') -eq 330) 'loading v0.2.18 config preserves earlier defaults'

    [IO.File]::WriteAllText($cfg, $originalText.Replace('max_agent_slots=4800', 'max_agent_slots=9999'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([int]$maxAgentsField.GetValue($null) -eq 8160) 'max_agent_slots above range clamps to 8160 on load'
    Check ((Get-LogText $log).Contains('CONFIG_RANGE_CLAMP key=max_agent_slots requested=9999 min=400 max=8160')) 'max_agent_slots clamp log names key and bounds'
    [IO.File]::WriteAllText($cfg, $originalText.Replace('max_agent_slots=4800', 'max_agent_slots=1'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([int]$maxAgentsField.GetValue($null) -eq 400) 'max_agent_slots below range clamps to 400 on load'
    [IO.File]::WriteAllText($cfg, $originalText.Replace('max_agent_slots=4800', 'max_agent_slots=not-a-number'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([int]$maxAgentsField.GetValue($null) -eq 4800) 'invalid max_agent_slots falls back to default 4800'
    [IO.File]::WriteAllText($cfg, $originalText.Replace("max_agent_slots=4800`r`n", ''), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([int]$maxAgentsField.GetValue($null) -eq 4800) 'missing max_agent_slots keeps default 4800'
    [IO.File]::WriteAllText($cfg, $originalText.Replace('agent_slot_budget_enabled=true', 'agent_slot_budget_enabled=false'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check (-not [bool]$budgetEnabledField.GetValue($null)) 'agent_slot_budget_enabled=false disables the feature'
    [IO.File]::WriteAllText($cfg, $originalText.Replace('agent_slot_budget_enabled=true', 'agent_slot_budget_enabled=maybe'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([bool]$budgetEnabledField.GetValue($null)) 'invalid agent_slot_budget_enabled falls back to true'
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $budgetDefaultText = [string]$rt.GetMethod('DefaultConfigText', $static).Invoke($null, @())
    Check ($budgetDefaultText.StartsWith('# yiguPlusPatch 0.3.3') -and $budgetDefaultText.Contains('agent_slot_budget_enabled=true') -and $budgetDefaultText.Contains('max_agent_slots=4800')) 'DefaultConfigText ships the agent-slot budget under the v0.2.18 header'
}

$setBudgetToggle = $rt.GetMethod('TryApplyUiAgentSlotBudgetEnabled', $static)
$setBudgetMax = $rt.GetMethod('TryApplyUiMaxAgentSlots', $static)
Check ($null -ne $setBudgetToggle) 'TryApplyUiAgentSlotBudgetEnabled(bool, out bool) exists'
Check ($null -ne $setBudgetMax) 'TryApplyUiMaxAgentSlots(int, out int) exists'
$budgetUiReady = ($null -ne $budgetToggleProp -and $null -ne $budgetMaxProp -and $null -ne $setBudgetToggle -and $null -ne $setBudgetMax -and $null -ne $maxAgentsField -and $null -ne $budgetEnabledField)
if ($budgetUiReady) {
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $bs = [Activator]::CreateInstance($settingsType)
    $budgetToggleProp.SetValue($bs, $false)
    $budgetOffText = $originalText.Replace('agent_slot_budget_enabled=true', 'agent_slot_budget_enabled=false')
    Check ((-not $budgetToggleProp.GetValue($bs)) -and (-not [bool]$budgetEnabledField.GetValue($null))) 'UI agent-slot toggle publishes false to runtime'
    Check ((Read-Text $cfg) -ceq $budgetOffText) 'UI agent-slot toggle off changes only its own value and preserves comments/line endings'
    Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after agent-slot toggle success'
    Check ((Get-LogText $log).Contains('AGENT_SLOT_BUDGET_UI_SET old=true requested=false applied=false persisted=true path=' + $cfg + ' next_battle=true')) 'agent-slot toggle success log records old/new/persisted/path/next_battle'
    Check (-not [bool]$budgetEnabledField.GetValue($null)) 'runtime agent-slot toggle reflects UI false'
    $bs2 = [Activator]::CreateInstance($settingsType)
    Check (-not $bs2.AgentSlotBudgetEnabled) 'new settings object reads updated runtime agent-slot toggle'
    $budgetToggleProp.SetValue($bs, $true)
    Check (([bool]$budgetToggleProp.GetValue($bs)) -and [bool]$budgetEnabledField.GetValue($null) -and (Read-Text $cfg) -ceq $originalText) 'agent-slot toggle back to true restores shipped config bytes'

    $bs.MaxAgentSlots = 6000
    $budget6000Text = $originalText.Replace('max_agent_slots=4800', 'max_agent_slots=6000')
    Check (($budgetMaxProp.GetValue($bs) -eq 6000) -and ([int]$maxAgentsField.GetValue($null) -eq 6000)) 'UI max agent slots publishes 6000 to runtime'
    Check ((Read-Text $cfg) -ceq $budget6000Text) 'max agent slots UI changes only its own value and preserves comments/line endings'
    Check ((Get-LogText $log).Contains('MAX_AGENT_SLOTS_UI_SET old=4800 requested=6000 applied=6000 persisted=true path=' + $cfg + ' next_battle=true')) 'max agent slots success log records old/new/persisted/path/next_battle'
    $bs.TargetBattleSize = 1800
    Check ((Read-Text $cfg) -ceq $budget6000Text.Replace('target_battle_size=2000', 'target_battle_size=1800')) 'target edit preserves max_agent_slots=6000'
    $bs.TargetBattleSize = 2000
    $bs.MaxAgentSlots = 99999
    Check (([int]$maxAgentsField.GetValue($null) -eq 8160) -and ((Read-Text $cfg).Contains('max_agent_slots=8160'))) 'max agent slots UI clamps above range to 8160 before persisting'
    $bs.MaxAgentSlots = 1
    Check (([int]$maxAgentsField.GetValue($null) -eq 400) -and ((Read-Text $cfg).Contains('max_agent_slots=400'))) 'max agent slots UI clamps below range to 400 before persisting'
    $bs.MaxAgentSlots = 4800
    Check (((Read-Text $cfg) -ceq $originalText) -and ([int]$maxAgentsField.GetValue($null) -eq 4800)) 'max agent slots back to 4800 restores shipped config bytes'

    # Missing keys are appended once with lowercase values.
    [IO.File]::WriteAllText($cfg, "enabled=true`r`n", [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $bMissing = [Activator]::CreateInstance($settingsType)
    $bMissing.MaxAgentSlots = 5000
    Check ((Read-Text $cfg) -ceq "enabled=true`r`nmax_agent_slots=5000`r`n") 'missing max_agent_slots key is appended once'
    $bMissing.AgentSlotBudgetEnabled = $false
    Check ((Read-Text $cfg) -ceq "enabled=true`r`nmax_agent_slots=5000`r`nagent_slot_budget_enabled=false`r`n") 'missing agent_slot_budget_enabled key is appended once with lowercase false'

    # A failed write keeps both the bound value and the live runtime value.
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $lock = [IO.FileStream]::new($cfg, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $bFail = [Activator]::CreateInstance($settingsType)
        $bFail.AgentSlotBudgetEnabled = $false
        $bFail.MaxAgentSlots = 5000
        Check (([bool]$budgetToggleProp.GetValue($bFail)) -and [bool]$budgetEnabledField.GetValue($null)) 'failed agent-slot toggle write leaves toggle/runtime true'
        Check (([int]$budgetMaxProp.GetValue($bFail) -eq 4800) -and ([int]$maxAgentsField.GetValue($null) -eq 4800)) 'failed max agent slots write leaves value/runtime 4800'
    } finally {
        $lock.Dispose()
    }
    Check ((Read-Text $cfg) -ceq $originalText) 'failed agent-slot writes leave existing config bytes unchanged'
    Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after failed agent-slot writes'
    Check ((Get-LogText $log).Contains('AGENT_SLOT_BUDGET_UI_SET_FAILED old=true requested=false applied=true persisted=false error=')) 'agent-slot toggle failure log keeps old value and marks persisted=false'
    Check ((Get-LogText $log).Contains('MAX_AGENT_SLOTS_UI_SET_FAILED old=4800 requested=5000 applied=4800 persisted=false error=')) 'max agent slots failure log keeps old value and marks persisted=false'

    # Missing module root is rejected before any disk access.
    $beforeBudgetReject = Read-Text $cfg
    $rootField.SetValue($null, '')
    try {
        $bReject = [Activator]::CreateInstance($settingsType)
        $bReject.AgentSlotBudgetEnabled = $false
        $bReject.MaxAgentSlots = 5000
        Check (([bool]$budgetToggleProp.GetValue($bReject)) -and [bool]$budgetEnabledField.GetValue($null)) 'unavailable module root leaves agent-slot toggle true'
        Check (([int]$budgetMaxProp.GetValue($bReject) -eq 4800) -and ([int]$maxAgentsField.GetValue($null) -eq 4800)) 'unavailable module root leaves max agent slots at 4800'
    } finally {
        $rootField.SetValue($null, $installed)
    }
    Check ((Read-Text $cfg) -ceq $beforeBudgetReject) 'rejected agent-slot writes leave config bytes unchanged'
    Check ((Get-LogText $log).Contains('AGENT_SLOT_BUDGET_UI_SET_REJECTED old=true requested=false reason=module-root-unavailable')) 'unavailable module root agent-slot toggle is logged as rejected'
    Check ((Get-LogText $log).Contains('MAX_AGENT_SLOTS_UI_SET_REJECTED old=4800 requested=5000 reason=module-root-unavailable')) 'unavailable module root max agent slots is logged as rejected'

    # First save without config.txt ships the v0.2.18 defaults.
    $freshBudget = Join-Path $testRoot 'fresh-agent-slot-budget'
    [void][IO.Directory]::CreateDirectory($freshBudget)
    $freshBudgetCfg = Join-Path $freshBudget 'config.txt'
    $rootField.SetValue($null, $freshBudget)
    $logField.SetValue($null, (Join-Path $freshBudget 'logs\runtime.log'))
    try {
        $bFresh = [Activator]::CreateInstance($settingsType)
        $bFresh.TargetBattleSize = 2500
        Check ([IO.File]::Exists($freshBudgetCfg)) 'first save without config.txt creates config.txt for v0.2.18'
        if ([IO.File]::Exists($freshBudgetCfg)) {
            $bFreshText = Read-Text $freshBudgetCfg
            Check ($bFreshText.StartsWith('# yiguPlusPatch 0.3.3') -and $bFreshText.Contains('agent_slot_budget_enabled=true') -and $bFreshText.Contains('max_agent_slots=4800')) 'first-save default config ships agent-slot budget defaults under the v0.2.18 header'
        }
    } finally {
        $rootField.SetValue($null, $installed)
        $logField.SetValue($null, $log)
        [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
        Invoke-LoadConfig
    }

    $reconcileBudget = $settingsType.GetMethod('ReconcileAgentSlotBudgetFromRuntime', $instance)
    Check ($null -ne $reconcileBudget) 'ReconcileAgentSlotBudgetFromRuntime(bool,int) exists'
    if ($null -ne $reconcileBudget) {
        $bRec = [Activator]::CreateInstance($settingsType)
        $bRecBefore = Read-Text $cfg
        [void]$reconcileBudget.Invoke($bRec, [object[]]@($false, 6000))
        Check ((-not [bool]$budgetToggleProp.GetValue($bRec)) -and ([int]$budgetMaxProp.GetValue($bRec) -eq 6000) -and [bool]$budgetEnabledField.GetValue($null) -and [int]$maxAgentsField.GetValue($null) -eq 4800 -and (Read-Text $cfg) -ceq $bRecBefore) 'ReconcileAgentSlotBudgetFromRuntime updates only the settings object without disk/runtime writes'
        [void]$reconcileBudget.Invoke($bRec, [object[]]@($true, 4800))
        Check (([bool]$budgetToggleProp.GetValue($bRec)) -and ([int]$budgetMaxProp.GetValue($bRec) -eq 4800) -and (Read-Text $cfg) -ceq $bRecBefore) 'ReconcileAgentSlotBudgetFromRuntime restores the settings object without disk writes'
    }
} elseif ($null -eq $setBudgetToggle -or $null -eq $setBudgetMax) {
    Write-Host 'SKIP agent-slot UI contract because new runtime/settings members are absent in this build'
}

# --- Pure agent-slot budget planner helpers ---------------------------------
$budgetType = $asm.GetType('yiguPlusPatch.AgentSlotBudgetPatches', $false)
Check ($null -ne $budgetType) 'AgentSlotBudgetPatches type exists in the built assembly'
if ($null -ne $budgetType) {
    $slotCost = $budgetType.GetMethod('ComputeSlotCost', $static)
    $prefixCosts = $budgetType.GetMethod('BuildPrefixCosts', $static)
    $planCounts = $budgetType.GetMethod('PlanInitialCounts', $static)
    $maxAffordable = $budgetType.GetMethod('FindMaxAffordableCount', $static)
    Check ($null -ne $slotCost) 'ComputeSlotCost(bool,bool) exists'
    Check ($null -ne $prefixCosts) 'BuildPrefixCosts(bool[]) exists'
    Check ($null -ne $planCounts) 'PlanInitialCounts(int[],int[][],int) exists'
    Check ($null -ne $maxAffordable) 'FindMaxAffordableCount(int[],int) exists'
    if ($null -ne $slotCost) {
        $costCases = @(
            @($true, $true, 2, 'mounted troop spawned with horse costs 2'),
            @($true, $false, 1, 'mounted troop spawned without horse costs 1'),
            @($false, $true, 1, 'foot troop never gets a horse slot'),
            @($false, $false, 1, 'foot troop without horse costs 1')
        )
        foreach ($cc in $costCases) {
            $got = [int]$slotCost.Invoke($null, [object[]]@([bool]$cc[0], [bool]$cc[1]))
            Check ($got -eq [int]$cc[2]) ('ComputeSlotCost: ' + $cc[3])
        }
    }
    if ($null -ne $prefixCosts) {
        $mounted = [bool[]]@($true, $false, $true, $true)
        $pre = [int[]]$prefixCosts.Invoke($null, [object[]]@(,$mounted))
        Check (($pre.Length -eq 5) -and ($pre[0] -eq 0) -and ($pre[1] -eq 2) -and ($pre[2] -eq 3) -and ($pre[3] -eq 5) -and ($pre[4] -eq 7)) 'BuildPrefixCosts turns mount flags into cumulative slot costs'
        $emptyPre = [int[]]$prefixCosts.Invoke($null, [object[]]@(,[bool[]]@()))
        Check (($emptyPre.Length -eq 1) -and $emptyPre[0] -eq 0) 'BuildPrefixCosts returns [0] for an empty list'
    }
    if ($null -ne $maxAffordable) {
        $pre = [int[]]@(0, 2, 3, 5, 7)
        $affCases = @(@(-1, 0), @(0, 0), @(1, 0), @(2, 1), @(3, 2), @(4, 2), @(5, 3), @(6, 3), @(7, 4), @(100, 4))
        foreach ($ac in $affCases) {
            $got = [int]$maxAffordable.Invoke($null, [object[]]@($pre, [int]$ac[0]))
            Check ($got -eq [int]$ac[1]) ('FindMaxAffordableCount with remaining ' + $ac[0] + ' returns ' + $ac[1])
        }
    }
    if ($null -ne $planCounts) {
        $prefixCache = @{}
        $makePrefixes = {
            param([bool[]]$First, [bool[]]$Second)
            $pair = [int[][]]::new(2)
            $pair[0] = [int[]]$prefixCosts.Invoke($null, [object[]]@(,$First))
            $pair[1] = [int[]]$prefixCosts.Invoke($null, [object[]]@(,$Second))
            return ,$pair
        }
        $foot800 = [bool[]]::new(800)
        $cav800 = [bool[]]::new(800)
        for ($i = 0; $i -lt 800; $i++) { $cav800[$i] = $true }
        $pre800Foot = [int[][]]::new(2)
        $pre800Foot[0] = [int[]]$prefixCosts.Invoke($null, [object[]]@(,$foot800))
        $pre800Foot[1] = [int[]]$prefixCosts.Invoke($null, [object[]]@(,$foot800))
        $got = [int[]]$planCounts.Invoke($null, [object[]]@([int[]]@(800, 800), $pre800Foot, [int]4800))
        Check (($got[0] -eq 800) -and ($got[1] -eq 800)) 'PlanInitialCounts leaves 800v800 cavalry (cost 3200) unchanged within 4800'

        $cav2000 = [bool[]]::new(2000)
        for ($i = 0; $i -lt 2000; $i++) { $cav2000[$i] = $true }
        $preCav2000 = [int[][]]::new(2)
        $preCav2000[0] = [int[]]$prefixCosts.Invoke($null, [object[]]@(,$cav2000))
        $preCav2000[1] = [int[]]$prefixCosts.Invoke($null, [object[]]@(,$cav2000))
        $got = [int[]]$planCounts.Invoke($null, [object[]]@([int[]]@(2000, 2000), $preCav2000, [int]4800))
        Check (($got[0] -eq 1200) -and ($got[1] -eq 1200)) 'PlanInitialCounts scales 2000v2000 cavalry to 1200v1200 (4800 slots)'
        $gotLow = [int[]]$planCounts.Invoke($null, [object[]]@([int[]]@(2000, 2000), $preCav2000, [int]3200))
        Check (($gotLow[0] -eq 800) -and ($gotLow[1] -eq 800)) 'PlanInitialCounts scales 2000v2000 cavalry to 800v800 at the 3200 safe preset'
        $gotHigh = [int[]]$planCounts.Invoke($null, [object[]]@([int[]]@(2000, 2000), $preCav2000, [int]8160))
        Check (($gotHigh[0] -eq 2000) -and ($gotHigh[1] -eq 2000)) 'PlanInitialCounts leaves 2000v2000 cavalry unchanged at budget 8160'

        $preMixed = [int[][]]::new(2)
        $preMixed[0] = [int[]]@(0, 2, 3, 5)
        $preMixed[1] = [int[]]@(0, 0)
        $got = [int[]]$planCounts.Invoke($null, [object[]]@([int[]]@(3, 0), $preMixed, [int]4))
        Check (($got[0] -eq 2) -and ($got[1] -eq 0)) 'PlanInitialCounts uses cumulative costs for mixed mounted/foot formations'
        $preAsym = [int[][]]::new(2)
        $preAsym[0] = [int[]]@(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10)
        $preAsym[1] = [int[]]@(0, 1, 2, 3, 4, 5)
        $got = [int[]]$planCounts.Invoke($null, [object[]]@([int[]]@(10, 5), $preAsym, [int]10))
        Check (($got[0] -eq 7) -and ($got[1] -eq 3)) 'PlanInitialCounts floors each side proportionally (10:5 at budget 10 becomes 7:3)'
        $preZero = [int[][]]::new(2)
        $preZero[0] = [int[]]@(0, 2, 3, 5, 7, 9, 11)
        $preZero[1] = [int[]]@(0, 2, 3, 5, 7, 9, 11)
        $gotZero = [int[]]$planCounts.Invoke($null, [object[]]@([int[]]@(5, 5), $preZero, [int]0))
        Check (($gotZero[0] -eq 0) -and ($gotZero[1] -eq 0)) 'PlanInitialCounts with zero budget produces zero initial troops'
        $preAsym2 = [int[][]]::new(2)
        $preAsym2[0] = [int[]]@(0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 34, 36, 38, 40, 42)
        $preAsym2[1] = [int[]]@(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65)
        $gotAsym = [int[]]$planCounts.Invoke($null, [object[]]@([int[]]@(20, 50), $preAsym2, [int]40))
        $costAsym = $preAsym2[0][$gotAsym[0]] + $preAsym2[1][$gotAsym[1]]
        Check (($costAsym -le 40) -and ($gotAsym[0] -lt 20) -and ($gotAsym[1] -lt 50)) 'PlanInitialCounts asymmetric sides stay within budget'
    }
}

# --- Reflection and real Harmony contract for SpawnTroops prefix ------------
$budgetPrefix = $null
if ($null -ne $budgetType) {
    $budgetPrefix = $budgetType.GetMethod('SpawnTroopsPrefix', $static)
    $budgetInstall = $budgetType.GetMethod('TryInstall', $static)
    $budgetReset = $budgetType.GetMethod('Reset', $static)
    Check ($null -ne $budgetPrefix) 'SpawnTroopsPrefix exists'
    Check ($null -ne $budgetInstall) 'AgentSlotBudgetPatches.TryInstall(Harmony) exists'
    Check ($null -ne $budgetReset) 'AgentSlotBudgetPatches.Reset() exists'
    $slotContextType = $mbAsm.GetType('TaleWorlds.MountAndBlade.MissionBattleSideSpawnContext', $true)
    $spawnTarget = $null
    if ($null -ne $slotContextType) { $spawnTarget = $slotContextType.GetMethod('SpawnTroops', $instance) }
    Check ($null -ne $spawnTarget -and @($spawnTarget.GetParameters()).Count -eq 2) 'MissionBattleSideSpawnContext.SpawnTroops(int,bool) exists'
    if ($null -ne $spawnTarget) {
        $sp = @($spawnTarget.GetParameters())
        Check ($sp[0].Name -ceq 'number' -and $sp[1].Name -ceq 'isReinforcement') 'SpawnTroops parameter names match the Harmony prefix'
    }
    if ($null -ne $budgetPrefix) {
        $bp = @($budgetPrefix.GetParameters())
        Check ($bp.Count -eq 3 -and $bp[0].ParameterType -eq $slotContextType -and $bp[1].ParameterType.IsByRef -and $bp[1].ParameterType.GetElementType() -eq [int] -and $bp[2].ParameterType -eq [bool]) 'SpawnTroopsPrefix consumes context, ref number, isReinforcement'
    }
    if ($null -ne $budgetInstall -and $null -ne $spawnTarget -and $null -ne $budgetPrefix) {
        $budgetId = 'yigupluspatch.offline-agent-slot-budget-contract'
        $budgetHarmony = [Activator]::CreateInstance($harmonyType, [object[]]@($budgetId))
        $bSavedEnabled = [bool](Get-Field 'Enabled')
        $bSavedPatched = $false
        if ($null -ne $budgetPatchedField) { $bSavedPatched = [bool]$budgetPatchedField.GetValue($null) }
        try {
            Set-Field 'Enabled' $true
            $bi = [bool]$budgetInstall.Invoke($null, [object[]]@($budgetHarmony))
            Check ($bi -and [bool]$budgetPatchedField.GetValue($null)) 'TryInstall reports success and marks AgentSlotBudgetPatched'
            $budgetLog = Get-LogText $log
            Check ($budgetLog.Contains('AGENT_BUDGET_PATCH_OK harmony=' + $budgetId + ' target=MissionBattleSideSpawnContext.SpawnTroops prefix=SpawnTroopsPrefix')) 'AGENT_BUDGET_PATCH_OK records harmony and target'
            $budgetInfo = $getPatchInfo.Invoke($null, [object[]]@($spawnTarget))
            $ourPrefixes = @()
            if ($null -ne $budgetInfo) { $ourPrefixes = @($budgetInfo.Prefixes | Where-Object { $_.owner -ceq $budgetId -and $_.PatchMethod -ceq $budgetPrefix }) }
            Check ($ourPrefixes.Count -eq 1) 'Harmony reports exactly one installed yiguPlusPatch prefix on MissionBattleSideSpawnContext.SpawnTroops'
            try {
                $bpArgs = [object[]]@($null, [int]7, $false)
                [void]$budgetPrefix.Invoke($null, $bpArgs)
                $idlePatched = [bool]$budgetPatchedField.GetValue($null)
                Check (([int]$bpArgs[1] -eq 7) -and $idlePatched -and -not (Get-LogText $log).Contains('AGENT_BUDGET_ERROR')) 'installed SpawnTroopsPrefix is inert for a null context and never logs AGENT_BUDGET_ERROR'
            } catch {
                Check $false 'installed SpawnTroopsPrefix is inert for a null context and never logs AGENT_BUDGET_ERROR' $_.Exception.Message
            }
            if ($null -ne $budgetReset) {
                try { [void]$budgetReset.Invoke($null, @()); $resetOk = $true } catch { $resetOk = $false }
                Check $resetOk 'AgentSlotBudgetPatches.Reset is callable'
                $scaledProp = $budgetType.GetProperty('PlanScaled', $static)
                $allowedProp = $budgetType.GetProperty('ReinforcementsAllowed', $static)
                $blockedProp = $budgetType.GetProperty('ReinforcementsBlocked', $static)
                Check ($null -ne $scaledProp -and [bool]$scaledProp.GetValue($null) -eq $false) 'Reset leaves PlanScaled false'
                Check ($null -ne $allowedProp -and [int]$allowedProp.GetValue($null) -eq 0) 'Reset leaves ReinforcementsAllowed zero'
                Check ($null -ne $blockedProp -and [int]$blockedProp.GetValue($null) -eq 0) 'Reset leaves ReinforcementsBlocked zero'
            }
        } finally {
            try { $budgetHarmony.UnpatchAll($budgetId) } catch { }
            if ($null -ne $budgetReset) { try { [void]$budgetReset.Invoke($null, @()) } catch { } }
            Set-Field 'Enabled' $bSavedEnabled
            if ($null -ne $budgetPatchedField) { $budgetPatchedField.SetValue($null, $bSavedPatched) }
        }
        $afterBudgetInfo = $getPatchInfo.Invoke($null, [object[]]@($spawnTarget))
        $afterBudgetOurs = @()
        if ($null -ne $afterBudgetInfo) { $afterBudgetOurs = @($afterBudgetInfo.Prefixes | Where-Object { $_.owner -ceq $budgetId }) }
        Check ($afterBudgetOurs.Count -eq 0) 'UnpatchAll removes the agent-slot budget prefix from SpawnTroops'
    }
}


# --- Flying-pigeon letter remote-talk contract (v0.2.18) --------------------------
$remoteField = $rt.GetField('EncyclopediaRemoteTalkEnabled', $static)
Check ($null -ne $remoteField) 'RuntimeState.EncyclopediaRemoteTalkEnabled exists'
$rootField.SetValue($null, $installed)
$logField.SetValue($null, $log)
[IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
if ($null -ne $remoteField) {
    Check ([bool]$remoteField.GetValue($null)) 'RuntimeState.EncyclopediaRemoteTalkEnabled defaults to true'
    Check ($originalText.Contains('encyclopedia_remote_talk_enabled=true')) 'shipped config.txt contains encyclopedia_remote_talk_enabled=true'
    Check ([bool]$remoteField.GetValue($null)) 'shipped config.txt loads the remote-talk toggle as true'

    [IO.File]::WriteAllText($cfg, $originalText.Replace('encyclopedia_remote_talk_enabled=true', 'encyclopedia_remote_talk_enabled=false'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check (-not [bool]$remoteField.GetValue($null)) 'config encyclopedia_remote_talk_enabled=false disables the feature'
    [IO.File]::WriteAllText($cfg, $originalText.Replace('encyclopedia_remote_talk_enabled=true', 'encyclopedia_remote_talk_enabled=maybe'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([bool]$remoteField.GetValue($null)) 'invalid encyclopedia_remote_talk_enabled falls back to true'
    [IO.File]::WriteAllText($cfg, $originalText.Replace("encyclopedia_remote_talk_enabled=true`r`n", ''), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([bool]$remoteField.GetValue($null)) 'missing encyclopedia_remote_talk_enabled keeps the default true'
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $remoteDefaultText = [string]$rt.GetMethod('DefaultConfigText', $static).Invoke($null, @())
    Check ($remoteDefaultText.StartsWith('# yiguPlusPatch 0.3.3') -and $remoteDefaultText.Contains('encyclopedia_remote_talk_enabled=true')) 'DefaultConfigText ships the remote-talk toggle under the v0.2.18 header'
}

$remoteProp = $settingsType.GetProperty('EncyclopediaRemoteTalkEnabled')
Check ($null -ne $remoteProp -and $remoteProp.PropertyType -eq [bool]) 'EncyclopediaRemoteTalkEnabled is a bool MCM property'
$remoteAttr = @()
$remoteGroupAttr = @()
if ($null -ne $remoteProp) {
    $remoteAttr = @($remoteProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyBoolAttribute' })
    $remoteGroupAttr = @($remoteProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
    Check ($remoteAttr.Count -eq 1) 'remote-talk toggle has one MCM SettingPropertyBool attribute'
    if ($remoteAttr.Count -eq 1) {
        Check ($remoteAttr[0].DisplayName -ceq '飞鸽传书远程对话') 'MCM remote-talk toggle label'
        Check (-not $remoteAttr[0].RequireRestart) 'MCM remote-talk toggle does not require a restart'
        $rh = [string]$remoteAttr[0].HintText
        Check ($rh.Contains('飞鸽传书') -and $rh.Contains('百科') -and $rh.Contains('config.txt') -and $rh.Contains('无需重启')) 'MCM remote-talk toggle hint states the feature, entry point, persistence and restart policy'
    }
    Check ($remoteGroupAttr.Count -eq 1 -and $remoteGroupAttr[0].GroupName -ceq '飞鸽传书' -and $remoteGroupAttr[0].GroupOrder -eq 5) 'MCM remote-talk property group is 飞鸽传书 order 5'
    $remoteNew = [Activator]::CreateInstance($settingsType)
    Check ($remoteNew.EncyclopediaRemoteTalkEnabled) 'new settings object reads runtime remote-talk default true'
}

$setRemoteTalk = $rt.GetMethod('TryApplyUiEncyclopediaRemoteTalkEnabled', $static)
Check ($null -ne $setRemoteTalk) 'TryApplyUiEncyclopediaRemoteTalkEnabled(bool, out bool) exists'
$remoteUiReady = ($null -ne $remoteProp -and $null -ne $setRemoteTalk -and $null -ne $remoteField)
if ($remoteUiReady) {
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $rs = [Activator]::CreateInstance($settingsType)
    $remoteProp.SetValue($rs, $false)
    $remoteOffText = $originalText.Replace('encyclopedia_remote_talk_enabled=true', 'encyclopedia_remote_talk_enabled=false')
    Check ((-not $remoteProp.GetValue($rs)) -and (-not [bool]$remoteField.GetValue($null))) 'UI remote-talk toggle publishes false to runtime'
    Check ((Read-Text $cfg) -ceq $remoteOffText) 'UI remote-talk toggle off changes only its own value and preserves comments/line endings'
    Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after remote-talk toggle success'
    Check ((Get-LogText $log).Contains('REMOTE_TALK_UI_SET old=true requested=false applied=false persisted=true path=' + $cfg + ' next_use=true')) 'remote-talk toggle success log records old/new/persisted/path/next_use'
    Check (-not [bool]$remoteField.GetValue($null)) 'runtime remote-talk toggle reflects UI false'
    $rs2 = [Activator]::CreateInstance($settingsType)
    Check (-not $rs2.EncyclopediaRemoteTalkEnabled) 'new settings object reads updated runtime remote-talk toggle'
    $remoteProp.SetValue($rs, $true)
    Check (([bool]$remoteProp.GetValue($rs)) -and [bool]$remoteField.GetValue($null) -and (Read-Text $cfg) -ceq $originalText) 'remote-talk toggle back to true restores shipped config bytes'

    # Missing keys are appended once with lowercase values.
    [IO.File]::WriteAllText($cfg, "enabled=true`r`n", [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $rMissing = [Activator]::CreateInstance($settingsType)
    $rMissing.EncyclopediaRemoteTalkEnabled = $false
    Check ((Read-Text $cfg) -ceq "enabled=true`r`nencyclopedia_remote_talk_enabled=false`r`n") 'missing encyclopedia_remote_talk_enabled key is appended once with lowercase false'

    # A failed write keeps both the bound value and the live runtime value.
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $rLock = [IO.FileStream]::new($cfg, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $rFail = [Activator]::CreateInstance($settingsType)
        $rFail.EncyclopediaRemoteTalkEnabled = $false
        Check (([bool]$remoteProp.GetValue($rFail)) -and [bool]$remoteField.GetValue($null)) 'failed remote-talk write leaves toggle/runtime true'
    } finally {
        $rLock.Dispose()
    }
    Check ((Read-Text $cfg) -ceq $originalText) 'failed remote-talk write leaves existing config bytes unchanged'
    Check (@(Get-AtomicSidecars $installed).Count -eq 0) 'no temp or backup files remain after failed remote-talk write'
    Check ((Get-LogText $log).Contains('REMOTE_TALK_UI_SET_FAILED old=true requested=false applied=true persisted=false error=')) 'remote-talk toggle failure log keeps old value and marks persisted=false'

    # Missing module root is rejected before any disk access.
    $beforeRemoteReject = Read-Text $cfg
    $rootField.SetValue($null, '')
    try {
        $rReject = [Activator]::CreateInstance($settingsType)
        $rReject.EncyclopediaRemoteTalkEnabled = $false
        Check (([bool]$remoteProp.GetValue($rReject)) -and [bool]$remoteField.GetValue($null)) 'unavailable module root leaves remote-talk toggle true'
    } finally {
        $rootField.SetValue($null, $installed)
    }
    Check ((Read-Text $cfg) -ceq $beforeRemoteReject) 'rejected remote-talk write leaves config bytes unchanged'
    Check ((Get-LogText $log).Contains('REMOTE_TALK_UI_SET_REJECTED old=true requested=false reason=module-root-unavailable')) 'unavailable module root remote-talk toggle is logged as rejected'

    # First save without config.txt ships the v0.2.18 defaults.
    $freshRemote = Join-Path $testRoot 'fresh-remote-talk'
    [void][IO.Directory]::CreateDirectory($freshRemote)
    $freshRemoteCfg = Join-Path $freshRemote 'config.txt'
    $rootField.SetValue($null, $freshRemote)
    $logField.SetValue($null, (Join-Path $freshRemote 'logs\runtime.log'))
    try {
        $rFresh = [Activator]::CreateInstance($settingsType)
        $rFresh.TargetBattleSize = 2500
        Check ([IO.File]::Exists($freshRemoteCfg)) 'first save without config.txt creates config.txt for v0.2.18'
        if ([IO.File]::Exists($freshRemoteCfg)) {
            $rFreshText = Read-Text $freshRemoteCfg
            Check ($rFreshText.StartsWith('# yiguPlusPatch 0.3.3') -and $rFreshText.Contains('encyclopedia_remote_talk_enabled=true')) 'first-save default config ships remote-talk enabled under the v0.2.18 header'
        }
    } finally {
        $rootField.SetValue($null, $installed)
        $logField.SetValue($null, $log)
        [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
        Invoke-LoadConfig
    }

    $reconcileRemote = $settingsType.GetMethod('ReconcileEncyclopediaRemoteTalkFromRuntime', $instance)
    Check ($null -ne $reconcileRemote) 'ReconcileEncyclopediaRemoteTalkFromRuntime(bool) exists'
    if ($null -ne $reconcileRemote) {
        $rRec = [Activator]::CreateInstance($settingsType)
        $rRecBefore = Read-Text $cfg
        [void]$reconcileRemote.Invoke($rRec, [object[]]@($false))
        Check ((-not [bool]$remoteProp.GetValue($rRec)) -and [bool]$remoteField.GetValue($null) -and (Read-Text $cfg) -ceq $rRecBefore) 'ReconcileEncyclopediaRemoteTalkFromRuntime updates only the settings object without disk/runtime writes'
        [void]$reconcileRemote.Invoke($rRec, [object[]]@($true))
        Check (([bool]$remoteProp.GetValue($rRec)) -and (Read-Text $cfg) -ceq $rRecBefore) 'ReconcileEncyclopediaRemoteTalkFromRuntime restores the settings object without disk writes'
    }
} elseif ($null -eq $setRemoteTalk) {
    Write-Host 'SKIP remote-talk UI contract because new runtime/settings members are absent in this build'
}

# --- Remote talk controller and guard contract --------------------------------
$remoteTalkType = $asm.GetType('yiguPlusPatch.RemoteTalk', $false)
Check ($null -ne $remoteTalkType) 'RemoteTalk type exists in the built assembly'
if ($null -ne $remoteTalkType) {
    $ineligibleMethod = $remoteTalkType.GetMethod('GetHeroIneligibility', $static)
    $eligibleMethod = $remoteTalkType.GetMethod('IsHeroTalkEligible', $static)
    $requestMethod = $remoteTalkType.GetMethod('RequestTalk', $static)
    $tickMethod = $remoteTalkType.GetMethod('Tick', $static)
    $guardMethod = $remoteTalkType.GetMethod('IsMapConversationReleased', $static)
    $clearMethod = $remoteTalkType.GetMethod('ClearAll', $static)
    $hasPendingProp = $remoteTalkType.GetProperty('HasPendingRequest', $static)
    Check ($null -ne $ineligibleMethod -and $null -ne $eligibleMethod) 'GetHeroIneligibility/IsHeroTalkEligible exist'
    Check ($null -ne $requestMethod -and $null -ne $tickMethod -and $null -ne $guardMethod) 'RequestTalk/Tick/IsMapConversationReleased exist'
    Check ($null -ne $clearMethod -and $null -ne $hasPendingProp) 'ClearAll/HasPendingRequest exist'
    if ($null -ne $clearMethod) { [void]$clearMethod.Invoke($null, @()) }
    if ($null -ne $ineligibleMethod) {
        Check (([string]$ineligibleMethod.Invoke($null, [object[]]@($null))) -ceq 'hero-null') 'GetHeroIneligibility(null) rejects with hero-null'
    }
    if ($null -ne $eligibleMethod) {
        Check (-not [bool]$eligibleMethod.Invoke($null, [object[]]@($null))) 'IsHeroTalkEligible(null) is false'
    }
    if ($null -ne $requestMethod) {
        try {
            [void]$requestMethod.Invoke($null, [object[]]@($null, 'test'))
            Check $true 'RequestTalk(null) never throws'
        } catch {
            Check $false 'RequestTalk(null) never throws' $_.Exception.Message
        }
        Check ((Get-LogText $log).Contains('REMOTE_TALK_REQUEST_IGNORED source=test hero=null reason=hero-null')) 'RequestTalk(null) logs REMOTE_TALK_REQUEST_IGNORED with the reason'
        if ($null -ne $hasPendingProp) {
            Check (-not [bool]$hasPendingProp.GetValue($null)) 'rejected request never becomes pending'
        }
    }
    if ($null -ne $tickMethod) {
        try {
            [void]$tickMethod.Invoke($null, [object[]]@([single]0.01))
            Check $true 'Tick is a no-op without a pending request'
        } catch {
            Check $false 'Tick is a no-op without a pending request' $_.Exception.Message
        }
    }
    if ($null -ne $guardMethod) {
        try {
            # Outside a campaign (Campaign.Current is null) the guard must refuse.
            Check (-not [bool]$guardMethod.Invoke($null, @())) 'IsMapConversationReleased is false outside a campaign'
        } catch {
            Check $false 'IsMapConversationReleased is false outside a campaign' $_.Exception.Message
        }
    }
}

# --- Remote talk UI (mixin/prefab) contract ----------------------------------
$uiExtenderPath = Join-Path $gameRoot 'Modules\Bannerlord.UIExtenderEx\bin\Win64_Shipping_Client\Bannerlord.UIExtenderEx.dll'
Check ([IO.File]::Exists($uiExtenderPath)) 'UIExtenderEx assembly is available for the remote-talk UI contract check'
if ([IO.File]::Exists($uiExtenderPath)) {
    $uixAsm = [Reflection.Assembly]::LoadFrom($uiExtenderPath)
    $prefabType = $asm.GetType('yiguPlusPatch.FbsEncyclopediaHeroPageRemoteTalkPrefabExtension', $false)
    $mixinType = $asm.GetType('yiguPlusPatch.FbsEncyclopediaHeroPageRemoteTalkMixin', $false)
    $behaviorType = $asm.GetType('yiguPlusPatch.FbsRemoteTalkCampaignBehavior', $false)
    Check ($null -ne $prefabType) 'FbsEncyclopediaHeroPageRemoteTalkPrefabExtension type exists'
    Check ($null -ne $mixinType) 'FbsEncyclopediaHeroPageRemoteTalkMixin type exists'
    Check ($null -ne $behaviorType) 'FbsRemoteTalkCampaignBehavior type exists'

    if ($null -ne $behaviorType) {
        $behaviorBaseAsm = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.CampaignSystem' } | Select-Object -First 1
        if ($null -eq $behaviorBaseAsm) { $behaviorBaseAsm = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.CampaignSystem.dll')) }
        $campaignBehaviorBase = $behaviorBaseAsm.GetType('TaleWorlds.CampaignSystem.CampaignBehaviorBase', $true)
        Check ($campaignBehaviorBase.IsAssignableFrom($behaviorType)) 'remote-talk behavior derives from CampaignBehaviorBase'
        Check ($null -ne $behaviorType.GetMethod('RegisterEvents', $instance) -and $null -ne $behaviorType.GetMethod('SyncData', $instance)) 'remote-talk behavior implements RegisterEvents and SyncData'
    }

    if ($null -ne $mixinType) {
        $mixinAttr = @($mixinType.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'ViewModelMixinAttribute' })
        Check ($mixinAttr.Count -eq 1) 'mixin has one ViewModelMixin attribute'
        if ($mixinAttr.Count -eq 1) {
            Check ($mixinAttr[0].RefreshMethodName -ceq 'RefreshValues') 'mixin refreshes on EncyclopediaHeroPageVM.RefreshValues'
        }
        $dsProps = @($mixinType.GetProperties($instance) | Where-Object {
            @($_.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'DataSourceProperty' }).Count -gt 0
        })
        $dsNames = @($dsProps | ForEach-Object { $_.Name })
        Check ($dsNames -contains 'FbsRemoteTalkVisible' -and $dsNames -contains 'FbsRemoteTalkEnabled' -and $dsNames -contains 'FbsRemoteTalkText' -and $dsNames -contains 'FbsRemoteTalkHint') 'mixin exposes the four Fbs-prefixed DataSource properties'
        $dsMethods = @($mixinType.GetMethods($instance) | Where-Object {
            @($_.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'DataSourceMethodAttribute' }).Count -gt 0
        })
        Check ($dsMethods.Count -eq 1 -and $dsMethods[0].Name -ceq 'ExecuteFbsRemoteTalk') 'mixin exposes ExecuteFbsRemoteTalk as the only DataSourceMethod'
    }

    if ($null -ne $prefabType) {
        $prefabAttrs = @($prefabType.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'PrefabExtensionAttribute' })
        Check ($prefabAttrs.Count -eq 2) 'prefab extension registers for both hero-page movies'
        $movies = @($prefabAttrs | ForEach-Object { $_.Movie })
        $xpaths = @($prefabAttrs | ForEach-Object { $_.XPath })
        Check ($movies -contains 'EncyclopediaHeroPage' -and $movies -contains 'YiguEncyclopediaHeroPage') 'prefab extension covers the vanilla and YiGu hero-page movie names'
        Check (@($xpaths | Where-Object { $_ -match 'SkillsText' }).Count -eq 2) 'both prefab registrations anchor on the @SkillsText header'

        $prefabInstance = [Activator]::CreateInstance($prefabType)
        $typeProp = $prefabType.GetProperty('Type')
        Check ($null -ne $typeProp -and [string]$typeProp.GetValue($prefabInstance) -ceq 'Prepend') 'prefab insert type is Prepend (sibling before the skills header)'
        $contentMethod = $prefabType.GetMethod('GetPrefabExtension', $instance)
        Check ($null -ne $contentMethod) 'prefab extension exposes GetPrefabExtension'
        if ($null -ne $contentMethod) {
            $buttonNode = $contentMethod.Invoke($prefabInstance, @())
            Check ($null -ne $buttonNode -and $buttonNode.Name -ceq 'ButtonWidget') 'prefab content is one ButtonWidget root'
            if ($null -ne $buttonNode) {
                Check ($buttonNode.GetAttribute('Id') -ceq 'FbsRemoteTalkButton') 'button Id is FbsRemoteTalkButton'
                Check ($buttonNode.GetAttribute('Command.Click') -ceq 'ExecuteFbsRemoteTalk') 'button click binds ExecuteFbsRemoteTalk'
                Check ($buttonNode.GetAttribute('IsVisible') -ceq '@FbsRemoteTalkVisible' -and $buttonNode.GetAttribute('IsEnabled') -ceq '@FbsRemoteTalkEnabled') 'button visibility/enabled bind the mixin properties'
                $textNode = $buttonNode.SelectSingleNode('.//TextWidget')
                $hintNode = $buttonNode.SelectSingleNode('.//HintWidget')
                Check ($null -ne $textNode -and $textNode.GetAttribute('Text') -ceq '@FbsRemoteTalkText') 'button label binds FbsRemoteTalkText'
                Check ($null -ne $hintNode -and $hintNode.GetAttribute('DataSource') -ceq '{FbsRemoteTalkHint}') 'button hint binds FbsRemoteTalkHint'
                # Event-routing contract: without these two attributes the hint child
                # covers the button and swallows the click (v0.2.11 field bug).
                Check ($buttonNode.GetAttribute('DoNotPassEventsToChildren') -ceq 'true') 'button sets DoNotPassEventsToChildren so children cannot swallow the click'
                Check ($null -ne $hintNode -and $hintNode.GetAttribute('IsEnabled') -ceq 'false') 'hint widget is disabled so it never blocks input (vanilla hover-hint pattern)'
                if ($null -ne $mixinType) {
                    $dsPropNames = @($mixinType.GetProperties($instance) | Where-Object {
                        @($_.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'DataSourceProperty' }).Count -gt 0
                    } | ForEach-Object { $_.Name })
                    $bound = @('FbsRemoteTalkVisible', 'FbsRemoteTalkEnabled', 'FbsRemoteTalkText', 'FbsRemoteTalkHint')
                    $missingBindings = @($bound | Where-Object { $dsPropNames -notcontains $_ })
                    Check ($missingBindings.Count -eq 0) 'every binding in the button XML has a mixin DataSource property'
                }
            }
        }
    }
}


# --- One-click clan recall contract (v0.2.18) -------------------------------
$recallField = $rt.GetField('ClanRecallAllEnabled', $static)
Check ($null -ne $recallField) 'RuntimeState.ClanRecallAllEnabled exists'
$rootField.SetValue($null, $installed)
$logField.SetValue($null, $log)
[IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
if ($null -ne $recallField) {
    Check ([bool]$recallField.GetValue($null)) 'RuntimeState.ClanRecallAllEnabled defaults to true'
    Check ($originalText.Contains('clan_recall_all_enabled=true')) 'shipped config.txt contains clan_recall_all_enabled=true'

    [IO.File]::WriteAllText($cfg, $originalText.Replace('clan_recall_all_enabled=true', 'clan_recall_all_enabled=false'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check (-not [bool]$recallField.GetValue($null)) 'config clan_recall_all_enabled=false disables the feature'
    [IO.File]::WriteAllText($cfg, $originalText.Replace('clan_recall_all_enabled=true', 'clan_recall_all_enabled=maybe'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([bool]$recallField.GetValue($null)) 'invalid clan_recall_all_enabled falls back to true'
    [IO.File]::WriteAllText($cfg, $originalText.Replace("clan_recall_all_enabled=true`r`n", ''), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([bool]$recallField.GetValue($null)) 'missing clan_recall_all_enabled keeps the default true'
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $recallDefaultText = [string]$rt.GetMethod('DefaultConfigText', $static).Invoke($null, @())
    Check ($recallDefaultText.StartsWith('# yiguPlusPatch 0.3.3') -and $recallDefaultText.Contains('clan_recall_all_enabled=true')) 'DefaultConfigText ships the recall-all toggle under the v0.2.18 header'
}

$recallProp = $settingsType.GetProperty('ClanRecallAllEnabled')
Check ($null -ne $recallProp -and $recallProp.PropertyType -eq [bool]) 'ClanRecallAllEnabled is a bool MCM property'
if ($null -ne $recallProp) {
    $recallAttr = @($recallProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyBoolAttribute' })
    $recallGroupAttr = @($recallProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
    Check ($recallAttr.Count -eq 1) 'recall-all toggle has one MCM SettingPropertyBool attribute'
    if ($recallAttr.Count -eq 1) {
        Check ($recallAttr[0].DisplayName -ceq '一键召回家族成员与同伴') 'MCM recall-all toggle label'
        Check (-not $recallAttr[0].RequireRestart) 'MCM recall-all toggle does not require a restart'
        $raHint = [string]$recallAttr[0].HintText
        Check ($raHint.Contains('召回') -and $raHint.Contains('家族') -and $raHint.Contains('同伴') -and $raHint.Contains('config.txt') -and $raHint.Contains('无需重启')) 'MCM recall-all toggle hint states the feature, scope, persistence and restart policy'
    }
    Check ($recallGroupAttr.Count -eq 1 -and $recallGroupAttr[0].GroupName -ceq '家族管理' -and $recallGroupAttr[0].GroupOrder -eq 6) 'MCM recall-all property group is 家族管理 order 6'
    $recallNew = [Activator]::CreateInstance($settingsType)
    Check ($recallNew.ClanRecallAllEnabled) 'new settings object reads runtime recall-all default true'
}

$setRecallAll = $rt.GetMethod('TryApplyUiClanRecallAllEnabled', $static)
Check ($null -ne $setRecallAll) 'TryApplyUiClanRecallAllEnabled(bool, out bool) exists'
$recallUiReady = ($null -ne $recallProp -and $null -ne $setRecallAll -and $null -ne $recallField)
if ($recallUiReady) {
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $ra1 = [Activator]::CreateInstance($settingsType)
    $recallProp.SetValue($ra1, $false)
    Check ((-not $recallProp.GetValue($ra1)) -and (-not [bool]$recallField.GetValue($null))) 'UI recall-all toggle publishes false to runtime'
    Check ((Read-Text $cfg) -ceq $originalText.Replace('clan_recall_all_enabled=true', 'clan_recall_all_enabled=false')) 'UI recall-all toggle off changes only its own value and preserves comments/line endings'
    Check ((Get-LogText $log).Contains('CLAN_RECALL_UI_SET old=true requested=false applied=false persisted=true path=' + $cfg + ' next_use=true')) 'recall-all toggle success log records old/new/persisted/path/next_use'
    $recallProp.SetValue($ra1, $true)
    Check (([bool]$recallProp.GetValue($ra1)) -and [bool]$recallField.GetValue($null) -and (Read-Text $cfg) -ceq $originalText) 'recall-all toggle back to true restores shipped config bytes'

    [IO.File]::WriteAllText($cfg, "enabled=true`r`n", [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $raMissing = [Activator]::CreateInstance($settingsType)
    $raMissing.ClanRecallAllEnabled = $false
    Check ((Read-Text $cfg) -ceq "enabled=true`r`nclan_recall_all_enabled=false`r`n") 'missing clan_recall_all_enabled key is appended once with lowercase false'

    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $raLock = [IO.FileStream]::new($cfg, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $raFail = [Activator]::CreateInstance($settingsType)
        $raFail.ClanRecallAllEnabled = $false
        Check (([bool]$recallProp.GetValue($raFail)) -and [bool]$recallField.GetValue($null)) 'failed recall-all write leaves toggle/runtime true'
    } finally {
        $raLock.Dispose()
    }
    Check ((Read-Text $cfg) -ceq $originalText) 'failed recall-all write leaves existing config bytes unchanged'
    Check ((Get-LogText $log).Contains('CLAN_RECALL_UI_SET_FAILED old=true requested=false applied=true persisted=false error=')) 'recall-all toggle failure log keeps old value and marks persisted=false'

    $beforeRecallReject = Read-Text $cfg
    $rootField.SetValue($null, '')
    try {
        $raReject = [Activator]::CreateInstance($settingsType)
        $raReject.ClanRecallAllEnabled = $false
        Check (([bool]$recallProp.GetValue($raReject)) -and [bool]$recallField.GetValue($null)) 'unavailable module root leaves recall-all toggle true'
    } finally {
        $rootField.SetValue($null, $installed)
    }
    Check ((Read-Text $cfg) -ceq $beforeRecallReject) 'rejected recall-all write leaves config bytes unchanged'
    Check ((Get-LogText $log).Contains('CLAN_RECALL_UI_SET_REJECTED old=true requested=false reason=module-root-unavailable')) 'unavailable module root recall-all toggle is logged as rejected'

    $freshRecall = Join-Path $testRoot 'fresh-clan-recall'
    [void][IO.Directory]::CreateDirectory($freshRecall)
    $freshRecallCfg = Join-Path $freshRecall 'config.txt'
    $rootField.SetValue($null, $freshRecall)
    $logField.SetValue($null, (Join-Path $freshRecall 'logs\runtime.log'))
    try {
        $raFresh = [Activator]::CreateInstance($settingsType)
        $raFresh.TargetBattleSize = 2500
        Check ([IO.File]::Exists($freshRecallCfg)) 'first save without config.txt creates config.txt for v0.2.18'
        if ([IO.File]::Exists($freshRecallCfg)) {
            $raFreshText = Read-Text $freshRecallCfg
            Check ($raFreshText.StartsWith('# yiguPlusPatch 0.3.3') -and $raFreshText.Contains('clan_recall_all_enabled=true')) 'first-save default config ships recall-all enabled under the v0.2.18 header'
        }
    } finally {
        $rootField.SetValue($null, $installed)
        $logField.SetValue($null, $log)
        [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
        Invoke-LoadConfig
    }

    $reconcileRecall = $settingsType.GetMethod('ReconcileClanRecallAllFromRuntime', $instance)
    Check ($null -ne $reconcileRecall) 'ReconcileClanRecallAllFromRuntime(bool) exists'
    if ($null -ne $reconcileRecall) {
        $raRec = [Activator]::CreateInstance($settingsType)
        $raRecBefore = Read-Text $cfg
        [void]$reconcileRecall.Invoke($raRec, [object[]]@($false))
        Check ((-not [bool]$recallProp.GetValue($raRec)) -and [bool]$recallField.GetValue($null) -and (Read-Text $cfg) -ceq $raRecBefore) 'ReconcileClanRecallAllFromRuntime updates only the settings object without disk/runtime writes'
    }
}

# --- Recall-all controller and UI contract ----------------------------------
$recallLogicType = $asm.GetType('yiguPlusPatch.ClanRecall', $false)
Check ($null -ne $recallLogicType) 'ClanRecall type exists in the built assembly'
if ($null -ne $recallLogicType) {
    $classifyMethod = $recallLogicType.GetMethod('ClassifyHero', $static)
    $featureMethod = $recallLogicType.GetMethod('IsFeatureUsable', $static)
    $collectMethod = $recallLogicType.GetMethod('CollectRecallable', $static)
    $recallAllMethod = $recallLogicType.GetMethod('RecallAll', $static)
    Check ($null -ne $classifyMethod -and $null -ne $featureMethod) 'ClassifyHero/IsFeatureUsable exist'
    Check ($null -ne $collectMethod -and $null -ne $recallAllMethod) 'CollectRecallable/RecallAll exist'
    if ($null -ne $classifyMethod) {
        Check (([string]$classifyMethod.Invoke($null, [object[]]@($null, $null, $null))) -ceq 'hero-null') 'ClassifyHero(null) rejects with hero-null'
    }
    if ($null -ne $featureMethod) {
        Check (-not [bool]$featureMethod.Invoke($null, @())) 'IsFeatureUsable is false outside a campaign'
    }
    if ($null -ne $collectMethod) {
        $recallCampAsm = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.CampaignSystem' } | Select-Object -First 1
        if ($null -eq $recallCampAsm) { $recallCampAsm = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.CampaignSystem.dll')) }
        $recallHeroType = $recallCampAsm.GetType('TaleWorlds.CampaignSystem.Hero', $true)
        $heroListType = [Type]::GetType('System.Collections.Generic.List`1').MakeGenericType($recallHeroType)
        $heroList = [Activator]::CreateInstance($heroListType)
        try {
            $collected = [int]$collectMethod.Invoke($null, [object[]]@(,$heroList))
            Check ($collected -eq 0) 'CollectRecallable collects nothing outside a campaign and never throws'
        } catch {
            Check $false 'CollectRecallable collects nothing outside a campaign and never throws' $_.Exception.Message
        }
        try {
            $recalledNone = [int]$recallAllMethod.Invoke($null, [object[]]@(,$heroList))
            Check ($recalledNone -eq 0) 'RecallAll on an empty list is a no-op and never throws'
        } catch {
            Check $false 'RecallAll on an empty list is a no-op and never throws' $_.Exception.Message
        }
    }
}

$recallUiType = $asm.GetType('yiguPlusPatch.FbsClanMembersRecallPrefabExtension', $false)
$recallMixinType = $asm.GetType('yiguPlusPatch.FbsClanMembersRecallMixin', $false)
Check ($null -ne $recallUiType) 'FbsClanMembersRecallPrefabExtension type exists'
Check ($null -ne $recallMixinType) 'FbsClanMembersRecallMixin type exists'
if ($null -ne $recallMixinType) {
    $rmAttr = @($recallMixinType.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'ViewModelMixinAttribute' })
    Check ($rmAttr.Count -eq 1 -and $rmAttr[0].RefreshMethodName -ceq 'RefreshValues') 'recall mixin refreshes on ClanMembersVM.RefreshValues'
    $rmProps = @($recallMixinType.GetProperties($instance) | Where-Object {
        @($_.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'DataSourceProperty' }).Count -gt 0
    } | ForEach-Object { $_.Name })
    Check ($rmProps -contains 'FbsRecallAllVisible' -and $rmProps -contains 'FbsRecallAllText' -and $rmProps -contains 'FbsRecallAllHint') 'recall mixin exposes the three Fbs-prefixed DataSource properties'
    $rmMethods = @($recallMixinType.GetMethods($instance) | Where-Object {
        @($_.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'DataSourceMethodAttribute' }).Count -gt 0
    })
    Check ($rmMethods.Count -eq 1 -and $rmMethods[0].Name -ceq 'ExecuteFbsRecallAll') 'recall mixin exposes ExecuteFbsRecallAll as the only DataSourceMethod'
}
if ($null -ne $recallUiType) {
    $ruAttrs = @($recallUiType.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'PrefabExtensionAttribute' })
    Check ($ruAttrs.Count -eq 1 -and $ruAttrs[0].Movie -ceq 'ClanMembers' -and ([string]$ruAttrs[0].XPath).Contains('SortButtons')) 'recall prefab extension targets the ClanMembers movie anchored on the sort row'
    $ruInstance = [Activator]::CreateInstance($recallUiType)
    $ruTypeProp = $recallUiType.GetProperty('Type')
    Check ($null -ne $ruTypeProp -and [string]$ruTypeProp.GetValue($ruInstance) -ceq 'Prepend') 'recall prefab insert type is Prepend'
    $ruContent = $recallUiType.GetMethod('GetPrefabExtension', $instance)
    if ($null -ne $ruContent) {
        $ruNode = $ruContent.Invoke($ruInstance, @())
        Check ($null -ne $ruNode -and $ruNode.Name -ceq 'ButtonWidget' -and $ruNode.GetAttribute('Id') -ceq 'FbsRecallAllButton') 'recall prefab content is one ButtonWidget with id FbsRecallAllButton'
        if ($null -ne $ruNode) {
            Check ($ruNode.GetAttribute('Command.Click') -ceq 'ExecuteFbsRecallAll') 'recall button click binds ExecuteFbsRecallAll'
            Check ($ruNode.GetAttribute('IsVisible') -ceq '@FbsRecallAllVisible') 'recall button visibility binds the mixin property'
            Check ($ruNode.GetAttribute('DoNotPassEventsToChildren') -ceq 'true') 'recall button sets DoNotPassEventsToChildren so children cannot swallow the click'
            $ruHint = $ruNode.SelectSingleNode('.//HintWidget')
            $ruText = $ruNode.SelectSingleNode('.//TextWidget')
            Check ($null -ne $ruHint -and $ruHint.GetAttribute('DataSource') -ceq '{FbsRecallAllHint}' -and $ruHint.GetAttribute('IsEnabled') -ceq 'false') 'recall hint binds FbsRecallAllHint and never blocks input'
            Check ($null -ne $ruText -and $ruText.GetAttribute('Text') -ceq '@FbsRecallAllText') 'recall button label binds FbsRecallAllText'
        }
    }
}


# --- No foreign-army joins for clan parties contract (v0.2.18) ---------------
$armyBlockField = $rt.GetField('ClanArmyJoinBlockEnabled', $static)
$armyBlockPatchedField = $rt.GetField('ClanArmyJoinBlockPatched', $static)
Check ($null -ne $armyBlockField) 'RuntimeState.ClanArmyJoinBlockEnabled exists'
Check ($null -ne $armyBlockPatchedField) 'RuntimeState.ClanArmyJoinBlockPatched exists'
$rootField.SetValue($null, $installed)
$logField.SetValue($null, $log)
[IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
if ($null -ne $armyBlockField -and $null -ne $armyBlockPatchedField) {
    Check ([bool]$armyBlockField.GetValue($null)) 'RuntimeState.ClanArmyJoinBlockEnabled defaults to true'
    Check (-not [bool]$armyBlockPatchedField.GetValue($null)) 'RuntimeState.ClanArmyJoinBlockPatched defaults to false before install'
    Check ($originalText.Contains('clan_army_join_block_enabled=true')) 'shipped config.txt contains clan_army_join_block_enabled=true'

    [IO.File]::WriteAllText($cfg, $originalText.Replace('clan_army_join_block_enabled=true', 'clan_army_join_block_enabled=false'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check (-not [bool]$armyBlockField.GetValue($null)) 'config clan_army_join_block_enabled=false disables the feature'
    [IO.File]::WriteAllText($cfg, $originalText.Replace('clan_army_join_block_enabled=true', 'clan_army_join_block_enabled=maybe'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([bool]$armyBlockField.GetValue($null)) 'invalid clan_army_join_block_enabled falls back to true'
    [IO.File]::WriteAllText($cfg, $originalText.Replace("clan_army_join_block_enabled=true`r`n", ''), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([bool]$armyBlockField.GetValue($null)) 'missing clan_army_join_block_enabled keeps the default true'
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $armyBlockDefaultText = [string]$rt.GetMethod('DefaultConfigText', $static).Invoke($null, @())
    Check ($armyBlockDefaultText.StartsWith('# yiguPlusPatch 0.3.3') -and $armyBlockDefaultText.Contains('clan_army_join_block_enabled=true')) 'DefaultConfigText ships the army-block toggle under the v0.2.18 header'
}

$armyBlockProp = $settingsType.GetProperty('ClanArmyJoinBlockEnabled')
Check ($null -ne $armyBlockProp -and $armyBlockProp.PropertyType -eq [bool]) 'ClanArmyJoinBlockEnabled is a bool MCM property'
if ($null -ne $armyBlockProp) {
    $abAttr = @($armyBlockProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyBoolAttribute' })
    $abGroupAttr = @($armyBlockProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
    Check ($abAttr.Count -eq 1) 'army-block toggle has one MCM SettingPropertyBool attribute'
    if ($abAttr.Count -eq 1) {
        Check ($abAttr[0].DisplayName -ceq '禁止家族部队加入其他领主的军团') 'MCM army-block toggle label'
        Check (-not $abAttr[0].RequireRestart) 'MCM army-block toggle does not require a restart'
        $abHint = [string]$abAttr[0].HintText
        Check ($abHint.Contains('家族部队') -and $abHint.Contains('军团') -and $abHint.Contains('config.txt') -and $abHint.Contains('无需重启')) 'MCM army-block toggle hint states the feature, scope, persistence and restart policy'
    }
    Check ($abGroupAttr.Count -eq 1 -and $abGroupAttr[0].GroupName -ceq '家族管理' -and $abGroupAttr[0].GroupOrder -eq 6) 'MCM army-block property group is 家族管理 order 6'
    $abNew2 = [Activator]::CreateInstance($settingsType)
    Check ($abNew2.ClanArmyJoinBlockEnabled) 'new settings object reads runtime army-block default true'
}

$setArmyBlock = $rt.GetMethod('TryApplyUiClanArmyJoinBlockEnabled', $static)
Check ($null -ne $setArmyBlock) 'TryApplyUiClanArmyJoinBlockEnabled(bool, out bool) exists'
$armyBlockUiReady = ($null -ne $armyBlockProp -and $null -ne $setArmyBlock -and $null -ne $armyBlockField)
if ($armyBlockUiReady) {
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $ab1 = [Activator]::CreateInstance($settingsType)
    $armyBlockProp.SetValue($ab1, $false)
    Check ((-not $armyBlockProp.GetValue($ab1)) -and (-not [bool]$armyBlockField.GetValue($null))) 'UI army-block toggle publishes false to runtime'
    Check ((Read-Text $cfg) -ceq $originalText.Replace('clan_army_join_block_enabled=true', 'clan_army_join_block_enabled=false')) 'UI army-block toggle off changes only its own value and preserves comments/line endings'
    Check ((Get-LogText $log).Contains('CLAN_ARMY_BLOCK_UI_SET old=true requested=false applied=false persisted=true path=' + $cfg + ' next_use=true')) 'army-block toggle success log records old/new/persisted/path/next_use'
    $armyBlockProp.SetValue($ab1, $true)
    Check (([bool]$armyBlockProp.GetValue($ab1)) -and [bool]$armyBlockField.GetValue($null) -and (Read-Text $cfg) -ceq $originalText) 'army-block toggle back to true restores shipped config bytes'

    [IO.File]::WriteAllText($cfg, "enabled=true`r`n", [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $abMissing = [Activator]::CreateInstance($settingsType)
    $abMissing.ClanArmyJoinBlockEnabled = $false
    Check ((Read-Text $cfg) -ceq "enabled=true`r`nclan_army_join_block_enabled=false`r`n") 'missing clan_army_join_block_enabled key is appended once with lowercase false'

    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $abLock = [IO.FileStream]::new($cfg, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $abFail = [Activator]::CreateInstance($settingsType)
        $abFail.ClanArmyJoinBlockEnabled = $false
        Check (([bool]$armyBlockProp.GetValue($abFail)) -and [bool]$armyBlockField.GetValue($null)) 'failed army-block write leaves toggle/runtime true'
    } finally {
        $abLock.Dispose()
    }
    Check ((Read-Text $cfg) -ceq $originalText) 'failed army-block write leaves existing config bytes unchanged'
    Check ((Get-LogText $log).Contains('CLAN_ARMY_BLOCK_UI_SET_FAILED old=true requested=false applied=true persisted=false error=')) 'army-block toggle failure log keeps old value and marks persisted=false'

    $beforeAbReject = Read-Text $cfg
    $rootField.SetValue($null, '')
    try {
        $abReject = [Activator]::CreateInstance($settingsType)
        $abReject.ClanArmyJoinBlockEnabled = $false
        Check (([bool]$armyBlockProp.GetValue($abReject)) -and [bool]$armyBlockField.GetValue($null)) 'unavailable module root leaves army-block toggle true'
    } finally {
        $rootField.SetValue($null, $installed)
    }
    Check ((Read-Text $cfg) -ceq $beforeAbReject) 'rejected army-block write leaves config bytes unchanged'
    Check ((Get-LogText $log).Contains('CLAN_ARMY_BLOCK_UI_SET_REJECTED old=true requested=false reason=module-root-unavailable')) 'unavailable module root army-block toggle is logged as rejected'

    $freshAb = Join-Path $testRoot 'fresh-clan-army-block'
    [void][IO.Directory]::CreateDirectory($freshAb)
    $freshAbCfg = Join-Path $freshAb 'config.txt'
    $rootField.SetValue($null, $freshAb)
    $logField.SetValue($null, (Join-Path $freshAb 'logs\runtime.log'))
    try {
        $abFresh = [Activator]::CreateInstance($settingsType)
        $abFresh.TargetBattleSize = 2500
        Check ([IO.File]::Exists($freshAbCfg)) 'first save without config.txt creates config.txt for v0.2.18'
        if ([IO.File]::Exists($freshAbCfg)) {
            $abFreshText = Read-Text $freshAbCfg
            Check ($abFreshText.StartsWith('# yiguPlusPatch 0.3.3') -and $abFreshText.Contains('clan_army_join_block_enabled=true')) 'first-save default config ships army-block enabled under the v0.2.18 header'
        }
    } finally {
        $rootField.SetValue($null, $installed)
        $logField.SetValue($null, $log)
        [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
        Invoke-LoadConfig
    }

    $reconcileAb = $settingsType.GetMethod('ReconcileClanArmyJoinBlockFromRuntime', $instance)
    Check ($null -ne $reconcileAb) 'ReconcileClanArmyJoinBlockFromRuntime(bool) exists'
    if ($null -ne $reconcileAb) {
        $abRec = [Activator]::CreateInstance($settingsType)
        $abRecBefore = Read-Text $cfg
        [void]$reconcileAb.Invoke($abRec, [object[]]@($false))
        Check ((-not [bool]$armyBlockProp.GetValue($abRec)) -and [bool]$armyBlockField.GetValue($null) -and (Read-Text $cfg) -ceq $abRecBefore) 'ReconcileClanArmyJoinBlockFromRuntime updates only the settings object without disk/runtime writes'
    }
}

$armyBlockType = $asm.GetType('yiguPlusPatch.ClanArmyJoinBlock', $false)
Check ($null -ne $armyBlockType) 'ClanArmyJoinBlock type exists in the built assembly'
if ($null -ne $armyBlockType) {
    $shouldBlock = $armyBlockType.GetMethod('ShouldBlockJoin', $static)
    $armySetterPrefix = $armyBlockType.GetMethod('ArmySetterPrefix', $static)
    Check ($null -ne $shouldBlock) 'ClanArmyJoinBlock.ShouldBlockJoin pure helper exists'
    Check ($null -ne $armySetterPrefix) 'ClanArmyJoinBlock.ArmySetterPrefix prefix exists'
    if ($null -ne $shouldBlock) {
        $sbp = @($shouldBlock.GetParameters())
        Check ($sbp.Count -eq 4 -and $sbp[0].ParameterType -eq [bool] -and $sbp[1].ParameterType -eq [bool] -and $sbp[2].ParameterType -eq [bool] -and $sbp[3].ParameterType -eq [bool]) 'ShouldBlockJoin(bool,bool,bool,bool) signature'
        Check (-not [bool]$shouldBlock.Invoke($null, [object[]]@($true, $true, $false, $false))) 'the player main party is never blocked even from a foreign army'
        Check (-not [bool]$shouldBlock.Invoke($null, [object[]]@($false, $false, $false, $false))) 'a party outside the player clan is never blocked'
        Check (-not [bool]$shouldBlock.Invoke($null, [object[]]@($false, $true, $true, $false))) 'a clan party joining a player-clan army is allowed'
        Check (-not [bool]$shouldBlock.Invoke($null, [object[]]@($false, $true, $false, $true))) 'an already-in-army no-op is allowed'
        Check ([bool]$shouldBlock.Invoke($null, [object[]]@($false, $true, $false, $false))) 'a player-clan party joining another clan army is blocked'
    }
    if ($null -ne $armySetterPrefix) {
        $asp = @($armySetterPrefix.GetParameters())
        Check ($asp.Count -eq 2 -and $asp[0].Name -ceq '__instance' -and $asp[1].Name -ceq 'value') 'ArmySetterPrefix is (MobileParty __instance, Army value)'
        try {
            $apResult = [bool]$armySetterPrefix.Invoke($null, [object[]]@($null, $null))
            Check $apResult 'ArmySetterPrefix is fail-open without a party'
        } catch {
            Check $false 'ArmySetterPrefix is fail-open without a party' $_.Exception.Message
        }
    }
}


# --- RTS free camera contract (v0.2.18) --------------------------------------
$rtsField = $rt.GetField('RtsCameraEnabled', $static)
Check ($null -ne $rtsField) 'RuntimeState.RtsCameraEnabled exists'
$rootField.SetValue($null, $installed)
$logField.SetValue($null, $log)
[IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
Invoke-LoadConfig
if ($null -ne $rtsField) {
    Check ([bool]$rtsField.GetValue($null)) 'RuntimeState.RtsCameraEnabled defaults to true'
    Check ($originalText.Contains('rts_camera_enabled=true') -and $originalText.Contains('# Command: Backspace or F1-F9 opens the vanilla order interface') -and $originalText.Contains('# Time: T pause, [ slow motion, ] fast forward, = normal.') -and $originalText.Contains('same-formation ally is taken over') -and $originalText.Contains('Order UI + always-on markers: fail-open Harmony patches') -and $originalText.Contains('12500m far clip') -and $originalText.Contains('target box shows only while moving, hides on arrival') -and $originalText.Contains('also works with the order interface open') -and $originalText.Contains('only charges that formation until destroyed') -and $originalText.Contains('Overhead formation icons stay visible in RTS view without holding Alt') -and $originalText.Contains('LMB drag on ground resizes formation footprint/standing line') -and $originalText.Contains('RMB enemy or enemy formation icon = locked charge with red target box/link and HUD confirmation')) 'shipped config.txt contains rts_camera_enabled and the v0.2.23 always-on-markers/drag/resize/charge-feedback comments'

    [IO.File]::WriteAllText($cfg, $originalText.Replace('rts_camera_enabled=true', 'rts_camera_enabled=false'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check (-not [bool]$rtsField.GetValue($null)) 'config rts_camera_enabled=false disables the feature'
    [IO.File]::WriteAllText($cfg, $originalText.Replace('rts_camera_enabled=true', 'rts_camera_enabled=maybe'), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([bool]$rtsField.GetValue($null)) 'invalid rts_camera_enabled falls back to true'
    [IO.File]::WriteAllText($cfg, $originalText.Replace("rts_camera_enabled=true`r`n", ''), [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    Check ([bool]$rtsField.GetValue($null)) 'missing rts_camera_enabled keeps the default true'
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $rtsDefaultText = [string]$rt.GetMethod('DefaultConfigText', $static).Invoke($null, @())
    Check ($rtsDefaultText.StartsWith('# yiguPlusPatch 0.3.3') -and $rtsDefaultText.Contains('rts_camera_enabled=true') -and $rtsDefaultText.Contains('Command: Backspace or F1-F9 opens the vanilla order interface') -and $rtsDefaultText.Contains('Time: T pause') -and $rtsDefaultText.Contains('same-formation ally') -and $rtsDefaultText.Contains('Order UI + always-on markers: fail-open Harmony patches') -and $rtsDefaultText.Contains('12500m far clip') -and $rtsDefaultText.Contains('target box shows only while moving, hides on arrival') -and $rtsDefaultText.Contains('also works with the order interface open') -and $rtsDefaultText.Contains('Overhead formation icons stay visible in RTS view without holding Alt') -and $rtsDefaultText.Contains('LMB drag on ground resizes formation footprint/standing line')) 'DefaultConfigText ships the v0.2.23 RTS camera/vanilla-order/HUD/markers/drag-resize/charge-feedback defaults'
}

$rtsProp = $settingsType.GetProperty('RtsCameraEnabled')
Check ($null -ne $rtsProp -and $rtsProp.PropertyType -eq [bool]) 'RtsCameraEnabled is a bool MCM property'
if ($null -ne $rtsProp) {
    $rtsAttr = @($rtsProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyBoolAttribute' })
    $rtsGroupAttr = @($rtsProp.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'SettingPropertyGroupAttribute' })
    Check ($rtsAttr.Count -eq 1) 'RTS-camera toggle has one MCM SettingPropertyBool attribute'
    if ($rtsAttr.Count -eq 1) {
        Check ($rtsAttr[0].DisplayName -ceq 'RTS 自由视角与指挥系统（战斗按 F10 切换）') 'MCM RTS-camera toggle label'
        Check (-not $rtsAttr[0].RequireRestart) 'MCM RTS-camera toggle does not require a restart'
        $rtsHint = [string]$rtsAttr[0].HintText
        Check ($rtsHint.Contains('F10') -and $rtsHint.Contains('WASD') -and $rtsHint.Contains('右键拖动') -and $rtsHint.Contains('F1-F9') -and $rtsHint.Contains('原版指挥') -and $rtsHint.Contains('常驻') -and $rtsHint.Contains('兵牌') -and $rtsHint.Contains('暂停') -and $rtsHint.Contains('阵亡') -and $rtsHint.Contains('接管') -and $rtsHint.Contains('config.txt') -and $rtsHint.Contains('无需重启')) 'MCM RTS-camera toggle hint states hotkeys, vanilla order UI, persistent cards, takeover/time controls, persistence and restart policy'
    }
    Check ($rtsGroupAttr.Count -eq 1 -and $rtsGroupAttr[0].GroupName -ceq 'RTS 自由视角与指挥' -and $rtsGroupAttr[0].GroupOrder -eq 7) 'MCM RTS-camera property group is RTS 自由视角与指挥 order 7'
    $rtsNew2 = [Activator]::CreateInstance($settingsType)
    Check ($rtsNew2.RtsCameraEnabled) 'new settings object reads runtime RTS-camera default true'
}

$setRts = $rt.GetMethod('TryApplyUiRtsCameraEnabled', $static)
Check ($null -ne $setRts) 'TryApplyUiRtsCameraEnabled(bool, out bool) exists'
$rtsUiReady = ($null -ne $rtsProp -and $null -ne $setRts -and $null -ne $rtsField)
if ($rtsUiReady) {
    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $rts1 = [Activator]::CreateInstance($settingsType)
    $rtsProp.SetValue($rts1, $false)
    Check ((-not $rtsProp.GetValue($rts1)) -and (-not [bool]$rtsField.GetValue($null))) 'UI RTS-camera toggle publishes false to runtime'
    Check ((Read-Text $cfg) -ceq $originalText.Replace('rts_camera_enabled=true', 'rts_camera_enabled=false')) 'UI RTS-camera toggle off changes only its own value and preserves comments/line endings'
    Check ((Get-LogText $log).Contains('RTS_CAMERA_UI_SET old=true requested=false applied=false persisted=true path=' + $cfg + ' next_use=true')) 'RTS-camera toggle success log records old/new/persisted/path/next_use'
    $rtsProp.SetValue($rts1, $true)
    Check (([bool]$rtsProp.GetValue($rts1)) -and [bool]$rtsField.GetValue($null) -and (Read-Text $cfg) -ceq $originalText) 'RTS-camera toggle back to true restores shipped config bytes'

    [IO.File]::WriteAllText($cfg, "enabled=true`r`n", [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $rtsMissing = [Activator]::CreateInstance($settingsType)
    $rtsMissing.RtsCameraEnabled = $false
    Check ((Read-Text $cfg) -ceq "enabled=true`r`nrts_camera_enabled=false`r`n") 'missing rts_camera_enabled key is appended once with lowercase false'

    [IO.File]::WriteAllText($cfg, $originalText, [Text.UTF8Encoding]::new($false))
    Invoke-LoadConfig
    $rtsLock = [IO.FileStream]::new($cfg, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $rtsFail = [Activator]::CreateInstance($settingsType)
        $rtsFail.RtsCameraEnabled = $false
        Check (([bool]$rtsProp.GetValue($rtsFail)) -and [bool]$rtsField.GetValue($null)) 'failed RTS-camera write leaves toggle/runtime true'
    } finally {
        $rtsLock.Dispose()
    }
    Check ((Read-Text $cfg) -ceq $originalText) 'failed RTS-camera write leaves existing config bytes unchanged'
    Check ((Get-LogText $log).Contains('RTS_CAMERA_UI_SET_FAILED old=true requested=false applied=true persisted=false error=')) 'RTS-camera toggle failure log keeps old value and marks persisted=false'

    $beforeRtsReject = Read-Text $cfg
    $rootField.SetValue($null, '')
    try {
        $rtsReject = [Activator]::CreateInstance($settingsType)
        $rtsReject.RtsCameraEnabled = $false
        Check (([bool]$rtsProp.GetValue($rtsReject)) -and [bool]$rtsField.GetValue($null)) 'unavailable module root leaves RTS-camera toggle true'
    } finally {
        $rootField.SetValue($null, $installed)
    }
    Check ((Read-Text $cfg) -ceq $beforeRtsReject) 'rejected RTS-camera write leaves config bytes unchanged'
    Check ((Get-LogText $log).Contains('RTS_CAMERA_UI_SET_REJECTED old=true requested=false reason=module-root-unavailable')) 'unavailable module root RTS-camera toggle is logged as rejected'

    $reconcileRts = $settingsType.GetMethod('ReconcileRtsCameraFromRuntime', $instance)
    Check ($null -ne $reconcileRts) 'ReconcileRtsCameraFromRuntime(bool) exists'
    if ($null -ne $reconcileRts) {
        $rtsRec = [Activator]::CreateInstance($settingsType)
        $rtsRecBefore = Read-Text $cfg
        [void]$reconcileRts.Invoke($rtsRec, [object[]]@($false))
        Check ((-not [bool]$rtsProp.GetValue($rtsRec)) -and [bool]$rtsField.GetValue($null) -and (Read-Text $cfg) -ceq $rtsRecBefore) 'ReconcileRtsCameraFromRuntime updates only the settings object without disk/runtime writes'
    }
}

$rtsMathType = $asm.GetType('yiguPlusPatch.RtsCameraMath', $false)
$rtsBehaviorType = $asm.GetType('yiguPlusPatch.RtsCameraBehavior', $false)
Check ($null -ne $rtsMathType) 'RtsCameraMath type exists in the built assembly'
Check ($null -ne $rtsBehaviorType) 'RtsCameraBehavior type exists in the built assembly'
if ($null -ne $rtsMathType) {
    $clampPitch = $rtsMathType.GetMethod('ClampPitch', $static)
    $clampDist = $rtsMathType.GetMethod('ClampDistance', $static)
    $normYaw = $rtsMathType.GetMethod('NormalizeYaw', $static)
    $fwdX = $rtsMathType.GetMethod('ForwardX', $static)
    $fwdY = $rtsMathType.GetMethod('ForwardY', $static)
    $rightX = $rtsMathType.GetMethod('RightX', $static)
    $rightY = $rtsMathType.GetMethod('RightY', $static)
    $camX = $rtsMathType.GetMethod('CameraPosX', $static)
    $camY = $rtsMathType.GetMethod('CameraPosY', $static)
    $camZ = $rtsMathType.GetMethod('CameraPosZ', $static)
    $panSpeed = $rtsMathType.GetMethod('PanSpeed', $static)
    $yawLook = $rtsMathType.GetMethod('YawFromLook', $static)
    $yawMouse = $rtsMathType.GetMethod('YawAfterMouse', $static)
    $pitchMouse = $rtsMathType.GetMethod('PitchAfterMouse', $static)
    $distScroll = $rtsMathType.GetMethod('DistanceAfterScroll', $static)
    $cameraProjectionConsts = @(
        @('FieldOfViewDegrees', 65.0),
        @('NearClipPlane', 0.1),
        @('FarClipPlane', 12500.0),
        @('DefaultAspect', 1.7777778)
    )
    foreach ($projSpec in $cameraProjectionConsts) {
        $pf = $rtsMathType.GetField([string]$projSpec[0], $static)
        Check ($null -ne $pf -and $pf.IsLiteral -and [Math]::Abs([double]$pf.GetRawConstantValue() - [double]$projSpec[1]) -lt 0.0001) ('RtsCameraMath.' + $projSpec[0] + ' is ' + $projSpec[1])
    }
    Check ($null -ne $clampPitch -and $null -ne $clampDist -and $null -ne $normYaw) 'camera clamp/normalize helpers exist'
    Check ($null -ne $fwdX -and $null -ne $fwdY -and $null -ne $rightX -and $null -ne $rightY) 'forward/right basis helpers exist'
    Check ($null -ne $camX -and $null -ne $camY -and $null -ne $camZ -and $null -ne $panSpeed) 'camera position and pan helpers exist'
    Check ($null -ne $yawLook -and $null -ne $yawMouse -and $null -ne $pitchMouse -and $null -ne $distScroll) 'yaw/pitch/zoom input helpers exist'
    if ($null -ne $clampPitch -and $null -ne $clampDist -and $null -ne $normYaw) {
        Check ([Math]::Abs([double]([single]$clampPitch.Invoke($null, [object[]]@([single]0.1))) - 0.25) -lt 0.0001) 'ClampPitch clamps low pitch to 0.25'
        Check ([Math]::Abs([double]([single]$clampPitch.Invoke($null, [object[]]@([single]9.0))) - 1.40) -lt 0.0001) 'ClampPitch clamps high pitch to 1.40'
        Check ([Math]::Abs([double]([single]$clampPitch.Invoke($null, [object[]]@([single]0.8))) - 0.8) -lt 0.0001) 'ClampPitch keeps an in-range pitch'
        Check ([Math]::Abs([double]([single]$clampPitch.Invoke($null, [object[]]@([single]::NaN))) - 0.85) -lt 0.0001) 'ClampPitch falls back to default for NaN'
        Check ([Math]::Abs([double]([single]$clampDist.Invoke($null, [object[]]@([single]1.0))) - 10.0) -lt 0.0001) 'ClampDistance clamps low distance to 10'
        Check ([Math]::Abs([double]([single]$clampDist.Invoke($null, [object[]]@([single]999.0))) - 260.0) -lt 0.0001) 'ClampDistance clamps high distance to 260'
        Check ([Math]::Abs([double]([single]$clampDist.Invoke($null, [object[]]@([single]50.0))) - 50.0) -lt 0.0001) 'ClampDistance keeps an in-range distance'
        Check ([Math]::Abs([double]([single]$normYaw.Invoke($null, [object[]]@([single]4.0))) - (4.0 - 2.0 * [Math]::PI)) -lt 0.001) 'NormalizeYaw wraps 4.0 to 4.0-2*pi'
        Check ([Math]::Abs([double]([single]$normYaw.Invoke($null, [object[]]@([single](-4.0)))) - (2.0 * [Math]::PI - 4.0)) -lt 0.001) 'NormalizeYaw wraps -4.0 to 2*pi-4.0'
    }
    if ($null -ne $fwdX -and $null -ne $fwdY -and $null -ne $rightX -and $null -ne $rightY) {
        Check ([Math]::Abs([double]([single]$fwdX.Invoke($null, [object[]]@([single]0.0))) - 1.0) -lt 0.0001 -and [Math]::Abs([double]([single]$fwdY.Invoke($null, [object[]]@([single]0.0)))) -lt 0.0001) 'yaw 0 faces +x'
        Check ([Math]::Abs([double]([single]$fwdX.Invoke($null, [object[]]@([single]([Math]::PI / 2.0))))) -lt 0.0001 -and [Math]::Abs([double]([single]$fwdY.Invoke($null, [object[]]@([single]([Math]::PI / 2.0)))) - 1.0) -lt 0.0001) 'yaw pi/2 faces +y'
        Check ([Math]::Abs([double]([single]$rightX.Invoke($null, [object[]]@([single]0.0)))) -lt 0.0001 -and [Math]::Abs([double]([single]$rightY.Invoke($null, [object[]]@([single]0.0))) + 1.0) -lt 0.0001) 'yaw 0 right is -y'
        Check ([Math]::Abs([double]([single]$rightX.Invoke($null, [object[]]@([single]([Math]::PI / 2.0)))) - 1.0) -lt 0.0001 -and [Math]::Abs([double]([single]$rightY.Invoke($null, [object[]]@([single]([Math]::PI / 2.0))))) -lt 0.0001) 'yaw pi/2 right is +x'
    }
    if ($null -ne $camX -and $null -ne $camY -and $null -ne $camZ) {
        Check ([Math]::Abs([double]([single]$camX.Invoke($null, [object[]]@([single]0.0, [single]0.0, [single]0.0, [single]30.0))) + 30.0) -lt 0.001) 'flat view at yaw 0 places the camera 30 behind the focus on x'
        Check ([Math]::Abs([double]([single]$camZ.Invoke($null, [object[]]@([single]5.0, [single]([Math]::PI / 2.0), [single]10.0))) - 15.0) -lt 0.001) 'pitch pi/2 raises the camera by the distance above focus z'
        Check ([Math]::Abs([double]([single]$camX.Invoke($null, [object[]]@([single]0.0, [single]0.0, [single]([Math]::PI / 2.0), [single]10.0)))) -lt 0.001) 'pitch pi/2 puts the camera straight above the focus'
        Check ([Math]::Abs([double]([single]$camY.Invoke($null, [object[]]@([single]5.0, [single]([Math]::PI / 2.0), [single]0.0, [single]30.0))) + 25.0) -lt 0.001) 'flat view at yaw pi/2 places the camera 30 behind the focus on y'
    }
    if ($null -ne $panSpeed) {
        Check ([Math]::Abs([double]([single]$panSpeed.Invoke($null, [object[]]@([single]38.0, $false))) - 20.36) -lt 0.01) 'PanSpeed scales with distance (38 -> 20.36)'
        Check ([Math]::Abs([double]([single]$panSpeed.Invoke($null, [object[]]@([single]38.0, $true))) - 71.26) -lt 0.01) 'Shift multiplies pan speed by 3.5'
    }
    if ($null -ne $yawLook) {
        Check ([Math]::Abs([double]([single]$yawLook.Invoke($null, [object[]]@([single]0.0, [single]0.0)))) -lt 0.0001) 'YawFromLook(0,0) is 0'
        Check ([Math]::Abs([double]([single]$yawLook.Invoke($null, [object[]]@([single]0.0, [single]1.0))) - [Math]::PI / 2.0) -lt 0.001) 'YawFromLook(0,1) is pi/2'
    }
    if ($null -ne $yawMouse -and $null -ne $pitchMouse -and $null -ne $distScroll) {
        Check ([Math]::Abs([double]([single]$yawMouse.Invoke($null, [object[]]@([single]0.0, [single]100.0))) + 0.22) -lt 0.01) 'mouse X rotates yaw (100px -> -0.22 rad)'
        Check ([Math]::Abs([double]([single]$pitchMouse.Invoke($null, [object[]]@([single]0.85, [single](-100.0)))) - 0.63) -lt 0.01) 'mouse Y tilts pitch (100px up -> 0.63 rad)'
        Check ([Math]::Abs([double]([single]$distScroll.Invoke($null, [object[]]@([single]38.0, [single]120.0))) - 28.0) -lt 0.01) 'one wheel notch (raw 120) brings the camera closer (38 -> 28)'
        Check ([Math]::Abs([double]([single]$distScroll.Invoke($null, [object[]]@([single]38.0, [single]60.0))) - 33.0) -lt 0.01) 'half-notch raw scroll moves half as much (38 -> 33)'
        Check ([Math]::Abs([double]([single]$distScroll.Invoke($null, [object[]]@([single]38.0, [single]12000.0))) - 10.0) -lt 0.01) 'wheel zoom clamps at minimum distance'
        Check ([Math]::Abs([double]([single]$distScroll.Invoke($null, [object[]]@([single]38.0, [single](-12000.0)))) - 260.0) -lt 0.01) 'wheel zoom clamps at maximum distance'
    }
}
if ($null -ne $rtsBehaviorType) {
    $missionBehaviorAsm = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.MountAndBlade' } | Select-Object -First 1
    if ($null -eq $missionBehaviorAsm) { $missionBehaviorAsm = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.MountAndBlade.dll')) }
    $missionBehaviorType = $missionBehaviorAsm.GetType('TaleWorlds.MountAndBlade.MissionBehavior', $true)
    Check ($missionBehaviorType.IsAssignableFrom($rtsBehaviorType)) 'RtsCameraBehavior derives from MissionBehavior'
    Check ($null -ne $rtsBehaviorType.GetMethod('OnMissionTick', $instance) -and $null -ne $rtsBehaviorType.GetMethod('OnEndMission', $instance)) 'RtsCameraBehavior overrides OnMissionTick and OnEndMission'
    $onAgentRemovedMethod = $rtsBehaviorType.GetMethod('OnAgentRemoved', $instance)
    Check ($null -ne $onAgentRemovedMethod -and $onAgentRemovedMethod.DeclaringType -eq $rtsBehaviorType) 'RtsCameraBehavior overrides OnAgentRemoved for commander-fallen tracking'
    $rtsBehaviorMethods = @(
        'CheckCommanderAndTakeover', 'AssignCommander', 'ManualTakeover',
        'TogglePause', 'ToggleSlowMotion', 'ToggleFastForward', 'ResetTimeControl',
        'IssueContextOrder', 'IssueSimpleOrder', 'SelectFormation', 'RefreshHighlights',
        'SyncCommanderOwnership', 'PickAgent', 'PickGround', 'PickFormationByScreen', 'ApplyContourToFormation',
        'PickEnemyFormationForCursor', 'TryOrderChargeFromOrderMenu', 'ConsiderFormationSamplesForScreenPick',
        'ConsiderAnchorForScreenPick', 'ApplyCamera', 'PickFormationMarkerByPixel', 'ConsiderFormationMarkerPixel',
        'FinishLeftDrag', 'BuildAlertText', 'SetNotice', 'ResetMouseInput', 'HandleLeftMouseInput'
    )
    $instanceOrStatic = $instance -bor $static
    foreach ($methodName in $rtsBehaviorMethods) {
        Check ($null -ne $rtsBehaviorType.GetMethod($methodName, $instanceOrStatic)) ('RtsCameraBehavior.' + $methodName + ' exists')
    }
}

# --- RTS command / takeover / time-control contract (v0.2.19) -----------------
$rtsCommandMathType = $asm.GetType('yiguPlusPatch.RtsCommandMath', $false)
$rtsMouseLayerType = $asm.GetType('yiguPlusPatch.RtsMouseLayer', $false)
Check ($null -ne $rtsCommandMathType) 'RtsCommandMath type exists in the built assembly'
Check ($null -ne $rtsMouseLayerType) 'RtsMouseLayer type exists in the built assembly'
if ($null -ne $rtsCommandMathType) {
    $slowFactorField = $rtsCommandMathType.GetField('SlowMotionFactor', $static)
    $pickRadiusField = $rtsCommandMathType.GetField('PickRadiusNormalized', $static)
    $dragThresholdField = $rtsCommandMathType.GetField('DragThresholdPixels', $static)
    Check ($null -ne $slowFactorField -and $slowFactorField.IsLiteral -and [Math]::Abs([double]([single]$slowFactorField.GetRawConstantValue()) - 0.25) -lt 0.0001) 'SlowMotionFactor is 0.25'
    Check ($null -ne $pickRadiusField -and $pickRadiusField.IsLiteral -and [Math]::Abs([double]([single]$pickRadiusField.GetRawConstantValue()) - 0.12) -lt 0.0001) 'PickRadiusNormalized is 0.12'
    Check ($null -ne $dragThresholdField -and $dragThresholdField.IsLiteral -and [Math]::Abs([double]([single]$dragThresholdField.GetRawConstantValue()) - 6.0) -lt 0.0001) 'DragThresholdPixels is 6'

    $clampRealDelta = $rtsCommandMathType.GetMethod('ClampRealDelta', $static)
    $digitToFormation = $rtsCommandMathType.GetMethod('FormationIndexFromDigit', $static)
    $isAllDigit = $rtsCommandMathType.GetMethod('IsAllFormationsDigit', $static)
    $screenDistSq = $rtsCommandMathType.GetMethod('ScreenDistanceSquared', $static)
    $withinPick = $rtsCommandMathType.GetMethod('IsWithinPickRadius', $static)
    $worldDistSq = $rtsCommandMathType.GetMethod('DistanceSquared2D', $static)
    $formationLabel = $rtsCommandMathType.GetMethod('FormationLabel', $static)
    Check ($null -ne $clampRealDelta -and $null -ne $digitToFormation -and $null -ne $isAllDigit) 'real-delta/digit helpers exist'
    Check ($null -ne $screenDistSq -and $null -ne $withinPick -and $null -ne $worldDistSq -and $null -ne $formationLabel) 'pick/distance/label helpers exist'
    if ($null -ne $clampRealDelta) {
        Check ([Math]::Abs([double]([single]$clampRealDelta.Invoke($null, [object[]]@([single]0.05))) - 0.05) -lt 0.0001) 'ClampRealDelta keeps 0.05'
        Check ([Math]::Abs([double]([single]$clampRealDelta.Invoke($null, [object[]]@([single]0.5))) - 0.1) -lt 0.0001) 'ClampRealDelta clamps 0.5 to 0.1'
        Check ([Math]::Abs([double]([single]$clampRealDelta.Invoke($null, [object[]]@([single](-1.0))))) -lt 0.0001) 'ClampRealDelta clamps negative delta to 0'
        Check ([Math]::Abs([double]([single]$clampRealDelta.Invoke($null, [object[]]@([single]::NaN)))) -lt 0.0001) 'ClampRealDelta turns NaN into 0'
    }
    if ($null -ne $digitToFormation) {
        Check ([int]$digitToFormation.Invoke($null, [object[]]@(1)) -eq 0) 'FormationIndexFromDigit(1) is 0'
        Check ([int]$digitToFormation.Invoke($null, [object[]]@(8)) -eq 7) 'FormationIndexFromDigit(8) is 7'
        Check ([int]$digitToFormation.Invoke($null, [object[]]@(0)) -eq -1) 'FormationIndexFromDigit(0) is -1 (all key is separate)'
        Check ([int]$digitToFormation.Invoke($null, [object[]]@(9)) -eq -1) 'FormationIndexFromDigit(9) is -1'
    }
    if ($null -ne $isAllDigit) {
        Check ([bool]$isAllDigit.Invoke($null, [object[]]@(0))) 'IsAllFormationsDigit(0) is true'
        Check (-not [bool]$isAllDigit.Invoke($null, [object[]]@(1))) 'IsAllFormationsDigit(1) is false'
    }
    if ($null -ne $screenDistSq) {
        Check ([Math]::Abs([double]([single]$screenDistSq.Invoke($null, [object[]]@([single]0.5, [single]0.5, [single]0.6, [single]0.5, [single]2.0))) - 0.04) -lt 0.0001) 'ScreenDistanceSquared scales horizontal distance by aspect'
    }
    if ($null -ne $withinPick) {
        Check ([bool]$withinPick.Invoke($null, [object[]]@([single]0.01, [single]0.12))) 'IsWithinPickRadius accepts inside radius'
        Check ([bool]$withinPick.Invoke($null, [object[]]@([single]0.0144, [single]0.12))) 'IsWithinPickRadius accepts boundary'
        Check (-not [bool]$withinPick.Invoke($null, [object[]]@([single]0.0145, [single]0.12))) 'IsWithinPickRadius rejects outside radius'
    }
    if ($null -ne $worldDistSq) {
        Check ([Math]::Abs([double]([single]$worldDistSq.Invoke($null, [object[]]@([single]0.0, [single]0.0, [single]3.0, [single]4.0))) - 25.0) -lt 0.0001) 'DistanceSquared2D is squared planar distance'
    }
    if ($null -ne $formationLabel) {
        Check ([string]$formationLabel.Invoke($null, [object[]]@(0)) -ceq '步兵') 'FormationLabel(0) is 步兵'
        Check ([string]$formationLabel.Invoke($null, [object[]]@(3)) -ceq '骑射') 'FormationLabel(3) is 骑射'
        Check ([string]$formationLabel.Invoke($null, [object[]]@(7)) -ceq '重骑兵') 'FormationLabel(7) is 重骑兵'
        Check ([string]$formationLabel.Invoke($null, [object[]]@(99)) -ceq '编队') 'FormationLabel(unknown) is 编队'
    }
}
if ($null -ne $rtsMouseLayerType) {
    Check ($rtsMouseLayerType.BaseType.FullName -ceq 'TaleWorlds.ScreenSystem.ScreenLayer') 'RtsMouseLayer derives from ScreenLayer'
    Check ($rtsMouseLayerType.IsSealed) 'RtsMouseLayer is sealed'
    Check (@($rtsMouseLayerType.GetConstructors($instance)).Count -ge 1) 'RtsMouseLayer has an internal constructor'
}

# --- RTS vanilla order UI + persistent HUD contract (v0.2.20) -----------------
$rtsOrderUiPatchedField = $rt.GetField('RtsOrderUiPatched', $static)
Check ($null -ne $rtsOrderUiPatchedField) 'RuntimeState.RtsOrderUiPatched exists'
$orderUiPatchType = $asm.GetType('yiguPlusPatch.RtsOrderUiPatch', $false)
$orderUiHelperType = $asm.GetType('yiguPlusPatch.RtsOrderUi', $false)
$hudMixinType = $asm.GetType('yiguPlusPatch.FbsRtsHudMixin', $false)
$hudCardType = $asm.GetType('yiguPlusPatch.FbsRtsHudCardVM', $false)
$hudPrefabType = $asm.GetType('yiguPlusPatch.FbsRtsHudPrefabExtension', $false)
Check ($null -ne $orderUiPatchType) 'RtsOrderUiPatch type exists'
Check ($null -ne $orderUiHelperType) 'RtsOrderUi helper type exists'
Check ($null -ne $hudMixinType) 'FbsRtsHudMixin type exists'
Check ($null -ne $hudCardType) 'FbsRtsHudCardVM type exists'
Check ($null -ne $hudPrefabType) 'FbsRtsHudPrefabExtension type exists'

if ($null -ne $orderUiPatchType) {
    $orderUiInstall = $orderUiPatchType.GetMethod('TryInstall', $static)
    Check ($null -ne $orderUiInstall) 'RtsOrderUiPatch.TryInstall(Harmony) exists'
    if ($null -ne $orderUiInstall) {
        $orderUiInstallParams = @($orderUiInstall.GetParameters())
        Check ($orderUiInstallParams.Count -eq 1 -and $orderUiInstallParams[0].ParameterType -eq $harmonyType) 'RtsOrderUiPatch.TryInstall takes one Harmony argument'
        $orderUiHarmonyId = 'yigupluspatch.offline-rts-order-ui-contract'
        $orderUiHarmony = [Activator]::CreateInstance($harmonyType, [object[]]@($orderUiHarmonyId))
        $savedEnabledForOrderUi = [bool](Get-Field 'Enabled')
        $savedRtsForOrderUi = [bool](Get-Field 'RtsCameraEnabled')
        try {
            Set-Field 'Enabled' $true
            if ($null -ne $rtsField) { $rtsField.SetValue($null, $true) }
            $orderUiOk = [bool]$orderUiInstall.Invoke($null, [object[]]@($orderUiHarmony))
            Check $orderUiOk 'RtsOrderUiPatch.TryInstall returns true on real game assemblies'
            if ($null -ne $rtsOrderUiPatchedField) {
                Check ([bool]$rtsOrderUiPatchedField.GetValue($null)) 'TryInstall marks RuntimeState.RtsOrderUiPatched=true'
            }
            $orderUiLog = Get-LogText $log
            Check ($orderUiLog.Contains('RTS_ORDER_UI_PATCH_OK harmony=' + $orderUiHarmonyId + ' target=Agent.get_IsPlayerControlled,') -and $orderUiLog.Contains('protected_targets_untouched=MissionOrderVM.CheckCanBeOpened')) 'RTS_ORDER_UI_PATCH_OK records targets and the untouched YiGu-protected method'

            $agentTypeForUi = $mbAsm.GetType('TaleWorlds.MountAndBlade.Agent', $true)
            $isPlayerControlledGetter = $agentTypeForUi.GetProperty('IsPlayerControlled', $instance).GetGetMethod($true)
            $ipcPatches = $getPatchInfo.Invoke($null, [object[]]@($isPlayerControlledGetter))
            $ourIpcPrefixes = @()
            if ($null -ne $ipcPatches) {
                $ourIpcPrefixes = @($ipcPatches.Prefixes | Where-Object {
                    $_.owner -ceq $orderUiHarmonyId -and $_.PatchMethod.Name -ceq 'IsPlayerControlledPrefix'
                })
            }
            Check ($ourIpcPrefixes.Count -eq 1) 'Harmony has exactly one scoped prefix on Agent.get_IsPlayerControlled'

            $vmAsmForUi = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.MountAndBlade.ViewModelCollection' } | Select-Object -First 1
            if ($null -eq $vmAsmForUi) { $vmAsmForUi = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.MountAndBlade.ViewModelCollection.dll')) }
            $missionOrderVmType = $vmAsmForUi.GetType('TaleWorlds.MountAndBlade.ViewModelCollection.Order.MissionOrderVM', $true)
            $checkCanBeOpenedTarget = $missionOrderVmType.GetMethod('CheckCanBeOpened', $instance)
            $checkCanInfo = $getPatchInfo.Invoke($null, [object[]]@($checkCanBeOpenedTarget))
            $oursOnProtectedCheck = 0
            if ($null -ne $checkCanInfo) {
                $oursOnProtectedCheck = @($checkCanInfo.Prefixes | Where-Object { $_.owner -ceq $orderUiHarmonyId }).Count +
                    @($checkCanInfo.Postfixes | Where-Object { $_.owner -ceq $orderUiHarmonyId }).Count
            }
            Check ($oursOnProtectedCheck -eq 0) 'RtsOrderUiPatch never patches YiGu-protected MissionOrderVM.CheckCanBeOpened'

            foreach ($methodSpec in @(
                @('OpenToggleOrder', [Type[]]@([bool], [bool])),
                @('Update', [Type[]]@()),
                @('TrySelectOrderSet', [Type[]]@($vmAsmForUi.GetType('TaleWorlds.MountAndBlade.ViewModelCollection.Order.OrderSetVM', $true))),
                @('OnTroopFormationSelected', [Type[]]@([int])),
                @('OnTroopHighlightSelection', [Type[]]@([bool]))
            )) {
                $targetMethod = $missionOrderVmType.GetMethod($methodSpec[0], [Type[]]$methodSpec[1])
                $info = if ($null -ne $targetMethod) { $getPatchInfo.Invoke($null, [object[]]@($targetMethod)) } else { $null }
                $scopePrefixes = @()
                $scopePostfixes = @()
                if ($null -ne $info) {
                    $scopePrefixes = @($info.Prefixes | Where-Object { $_.owner -ceq $orderUiHarmonyId -and $_.PatchMethod.Name -ceq 'EnterOrderUiScope' })
                    $scopePostfixes = @($info.Postfixes | Where-Object { $_.owner -ceq $orderUiHarmonyId -and $_.PatchMethod.Name -ceq 'ExitOrderUiScope' })
                }
                Check ($scopePrefixes.Count -eq 1 -and $scopePostfixes.Count -eq 1) ('MissionOrderVM.' + $methodSpec[0] + ' is wrapped by EnterOrderUiScope/ExitOrderUiScope')
            }

            $ipcPrefixMethod = $orderUiPatchType.GetMethod('IsPlayerControlledPrefix', $static -bor $instance)
            Check ($null -ne $ipcPrefixMethod) 'RtsOrderUiPatch.IsPlayerControlledPrefix exists'
            if ($null -ne $ipcPrefixMethod) {
                $ipcParams = @($ipcPrefixMethod.GetParameters())
                Check ($ipcParams.Count -eq 2 -and $ipcParams[0].ParameterType -eq $agentTypeForUi -and $ipcParams[1].ParameterType.IsByRef -and $ipcParams[1].ParameterType.GetElementType() -eq [bool]) 'IsPlayerControlledPrefix signature is (Agent, ref bool)'
                $ipcArgs = [object[]]@($null, $false)
                $ipcResult = [bool]$ipcPrefixMethod.Invoke($null, $ipcArgs)
                Check ($ipcResult -and (-not [bool]$ipcArgs[1])) 'IsPlayerControlledPrefix fails open for a null agent'
            }
            $resetScopeMethod = $orderUiPatchType.GetMethod('ResetScope', $static)
            Check ($null -ne $resetScopeMethod) 'RtsOrderUiPatch.ResetScope exists'
            if ($null -ne $resetScopeMethod) {
                try { [void]$resetScopeMethod.Invoke($null, @()); $scopeResetOk = $true } catch { $scopeResetOk = $false }
                Check $scopeResetOk 'ResetScope is safe to call offline'
            }
        } finally {
            Set-Field 'Enabled' $savedEnabledForOrderUi
            if ($null -ne $rtsField) { $rtsField.SetValue($null, $savedRtsForOrderUi) }
        }
    }
}

if ($null -ne $orderUiHelperType) {
    $updateHelper = $orderUiHelperType.GetMethod('Update', $static)
    $closeHelper = $orderUiHelperType.GetMethod('Close', $static)
    Check ($null -ne $updateHelper -and $null -ne $closeHelper) 'RtsOrderUi.Update/Close helpers exist'
    if ($null -ne $updateHelper -and $null -ne $closeHelper) {
        try { [void]$updateHelper.Invoke($null, [object[]]@($null, $false)); $helperNullOk = $true } catch { $helperNullOk = $false }
        try { [void]$closeHelper.Invoke($null, [object[]]@($null)); if ($helperNullOk) { $helperNullOk = $true } } catch { $helperNullOk = $false }
        Check $helperNullOk 'RtsOrderUi.Update/Close are inert for a null mission'
        $isOverHelper = $orderUiHelperType.GetMethod('IsPointerOverOrderUi', $static)
        Check ($null -ne $isOverHelper) 'RtsOrderUi.IsPointerOverOrderUi exists'
        if ($null -ne $isOverHelper) {
            $ioParams = @($isOverHelper.GetParameters())
            $missionTypeForOrderUi = $mbAsm.GetType('TaleWorlds.MountAndBlade.Mission', $true)
            Check ($ioParams.Count -eq 1 -and $ioParams[0].ParameterType -eq $missionTypeForOrderUi -and $isOverHelper.ReturnType -eq [bool]) 'IsPointerOverOrderUi signature is (Mission) returning bool'
            try { $ioNull = [bool]$isOverHelper.Invoke($null, [object[]]@($null)); Check (-not $ioNull) 'IsPointerOverOrderUi is false for a null mission' } catch { Check $false 'IsPointerOverOrderUi is false for a null mission' $_.Exception.Message }
        }
    }
}

if ($null -ne $hudCardType) {
    Check ($hudCardType.BaseType.FullName -ceq 'TaleWorlds.Library.ViewModel') 'FbsRtsHudCardVM derives from ViewModel'
    $cardDsNames = @($hudCardType.GetProperties($instance) | Where-Object {
        @($_.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'DataSourceProperty' }).Count -gt 0
    } | ForEach-Object { $_.Name })
    $cardBound = @('FbsCardFormationClass', 'FbsCardLabel', 'FbsCardKey', 'FbsCardCount', 'FbsCardSelected')
    Check (@($cardBound | Where-Object { $cardDsNames -notcontains $_ }).Count -eq 0) 'FbsRtsHudCardVM exposes all five FbsCard DataSource properties'
}

$hudMixinDsNames = @()
if ($null -ne $hudMixinType) {
    $mixinAttrs = @($hudMixinType.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'ViewModelMixinAttribute' })
    Check ($mixinAttrs.Count -eq 1) 'FbsRtsHudMixin has one ViewModelMixin attribute'
    $hudMixinDsNames = @($hudMixinType.GetProperties($instance) | Where-Object {
        @($_.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'DataSourceProperty' }).Count -gt 0
    } | ForEach-Object { $_.Name })
    $hudMixinBound = @('FbsRtsHudVisible', 'FbsRtsCards', 'FbsRtsHintLine1', 'FbsRtsHintLine2', 'FbsRtsHintLine3', 'FbsRtsHintLine4', 'FbsRtsHintLine5', 'FbsRtsStatusText', 'FbsRtsAlertText')
    Check (@($hudMixinBound | Where-Object { $hudMixinDsNames -notcontains $_ }).Count -eq 0) 'FbsRtsHudMixin exposes visible/cards/five hint lines/status/alert DataSource properties'
    Check ($null -ne $hudMixinType.GetField('Current', $static)) 'FbsRtsHudMixin keeps a static Current instance'
}

if ($null -ne $hudPrefabType) {
    $hudPrefabAttrs = @($hudPrefabType.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'PrefabExtensionAttribute' })
    Check ($hudPrefabAttrs.Count -eq 1) 'FbsRtsHudPrefabExtension has one PrefabExtension attribute'
    if ($hudPrefabAttrs.Count -eq 1) {
        Check ($hudPrefabAttrs[0].Movie -ceq 'FormationMarker') 'HUD prefab extension registers for the FormationMarker movie'
        Check ([string]$hudPrefabAttrs[0].XPath -match "Widget\[@DataSource='\{Targets\}'\]") 'HUD prefab extension anchors on the Targets widget'
    }
    $hudPrefabInstance = [Activator]::CreateInstance($hudPrefabType)
    $hudTypeProp = $hudPrefabType.GetProperty('Type')
    Check ($null -ne $hudTypeProp -and [string]$hudTypeProp.GetValue($hudPrefabInstance) -ceq 'Append') 'HUD insert type is Append (sibling after Targets markers)'
    $hudContentMethod = $hudPrefabType.GetMethod('GetPrefabExtension', $instance)
    Check ($null -ne $hudContentMethod) 'HUD prefab extension exposes GetPrefabExtension'
    if ($null -ne $hudContentMethod) {
        $hudNode = $hudContentMethod.Invoke($hudPrefabInstance, @())
        Check ($null -ne $hudNode -and $hudNode.Name -ceq 'Widget' -and $hudNode.GetAttribute('Id') -ceq 'FbsRtsHud') 'HUD prefab content is one Widget Id=FbsRtsHud'
        if ($null -ne $hudNode) {
            Check ($hudNode.GetAttribute('IsVisible') -ceq '@FbsRtsHudVisible' -and $hudNode.GetAttribute('DoNotAcceptEvents') -ceq 'true') 'HUD root binds visibility and never accepts input events'
            $cardList = $hudNode.SelectSingleNode(".//ListPanel[@DataSource='{FbsRtsCards}']")
            Check ($null -ne $cardList) 'HUD contains the FbsRtsCards ListPanel'
            $classWidget = $hudNode.SelectSingleNode('.//OrderFormationClassVisualBrushWidget')
            Check ($null -ne $classWidget -and $classWidget.GetAttribute('FormationClassValue') -ceq '@FbsCardFormationClass' -and $classWidget.GetAttribute('Brush') -ceq 'Order.Troop.Icon') 'HUD card icon uses OrderFormationClassVisualBrushWidget with formation-class icon binding'
            $countWidget = $hudNode.SelectSingleNode(".//TextWidget[@IntText='@FbsCardCount']")
            $labelWidget = $hudNode.SelectSingleNode(".//TextWidget[@Text='@FbsCardLabel']")
            $keyWidget = $hudNode.SelectSingleNode(".//TextWidget[@Text='@FbsCardKey']")
            Check ($null -ne $countWidget -and $null -ne $labelWidget -and $null -ne $keyWidget) 'HUD card shows count, formation type label and hotkey number'
            $highlightWidget = $hudNode.SelectSingleNode(".//BrushWidget[@IsVisible='@FbsCardSelected']")
            Check ($null -ne $highlightWidget -and $highlightWidget.GetAttribute('Brush') -ceq 'Order.Card.Highlight.Melee') 'HUD card selected highlight binds FbsCardSelected'
            $hintNodes = @($hudNode.SelectNodes(".//TextWidget[@Text='@FbsRtsHintLine1' or @Text='@FbsRtsHintLine2' or @Text='@FbsRtsHintLine3' or @Text='@FbsRtsHintLine4' or @Text='@FbsRtsHintLine5']"))
            Check ($hintNodes.Count -eq 5) 'HUD renders all five persistent hint lines'
            $brightHintNodes = @($hintNodes | Where-Object { $_.GetAttribute('Brush') -ceq 'Order.Troop.CountText' })
            Check ($brightHintNodes.Count -eq 5) 'all five hint lines use the bright high-contrast Order.Troop.CountText brush'
            $statusNode = $hudNode.SelectSingleNode(".//TextWidget[@Text='@FbsRtsStatusText']")
            Check ($null -ne $statusNode) 'HUD renders the live FbsRtsStatusText line'
            $alertNode = $hudNode.SelectSingleNode(".//TextWidget[@Text='@FbsRtsAlertText']")
            Check ($null -ne $alertNode -and $alertNode.GetAttribute('Brush.FontSize') -ceq '30' -and $alertNode.GetAttribute('DoNotAcceptEvents') -ceq 'true') 'HUD renders the prominent FbsRtsAlertText confirmation/feedback line'
            if ($hudMixinType -ne $null -and $hudCardType -ne $null) {
                $allBoundProps = @($hudMixinDsNames + $cardDsNames)
                $boundRefs = @([regex]::Matches($hudNode.OuterXml, '@(Fbs[A-Za-z0-9]+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
                $missingHudBindings = @($boundRefs | Where-Object { $allBoundProps -notcontains $_ })
                Check ($missingHudBindings.Count -eq 0) 'every @Fbs binding in the HUD XML resolves to a mixin/card DataSource property'
            }
        }
    }
}

$nativeFormationMarkerPath = Join-Path $gameRoot 'Modules\Native\GUI\Prefabs\Mission\FormationMarker.xml'
if ([IO.File]::Exists($nativeFormationMarkerPath)) {
    [xml]$nativeMarkerXml = Get-Content -LiteralPath $nativeFormationMarkerPath -Raw -Encoding UTF8
    $nativeTargetsNodes = @($nativeMarkerXml.SelectNodes("//Widget[@DataSource='{Targets}']"))
    Check ($nativeTargetsNodes.Count -eq 1) 'HUD anchor Widget[@DataSource={Targets}] matches exactly once in vanilla FormationMarker.xml'
}
$widgetsAssemblyPath = Join-Path $gameRoot 'bin\Win64_Shipping_Client\TaleWorlds.MountAndBlade.GauntletUI.Widgets.dll'
if ([IO.File]::Exists($widgetsAssemblyPath)) {
    $widgetsAsm = [Reflection.Assembly]::LoadFrom($widgetsAssemblyPath)
    Check ($null -ne $widgetsAsm.GetType('TaleWorlds.MountAndBlade.GauntletUI.Widgets.Mission.Order.OrderFormationClassVisualBrushWidget', $false)) 'OrderFormationClassVisualBrushWidget exists for the HUD card icon'
}


# --- RTS destination markers + targeted charge lock + map-edge clamp (v0.2.21) ---
$markerMathType = $asm.GetType('yiguPlusPatch.RtsMarkerMath', $false)
$markerType = $asm.GetType('yiguPlusPatch.RtsDestinationMarkers', $false)
Check ($null -ne $markerMathType) 'RtsMarkerMath type exists'
Check ($null -ne $markerType) 'RtsDestinationMarkers type exists'
if ($null -ne $markerMathType) {
    $markerConsts = @(
        @('BoxFrontOffset', 0.5),
        @('BoxSideOffset', 0.1),
        @('MarkerHeightOffset', 1.0),
        @('DotSpacing', 1.5),
        @('PathSpacing', 2.5),
        @('ArrivedDistance', 1.5),
        @('MaxDotsPerFormation', 180),
        @('MaxPathDotsPerFormation', 80),
        @('MaxDragPreviewDots', 120)
    )
    foreach ($spec in $markerConsts) {
        $cf = $markerMathType.GetField([string]$spec[0], $static)
        Check ($null -ne $cf -and $cf.IsLiteral -and [Math]::Abs([double]$cf.GetRawConstantValue() - [double]$spec[1]) -lt 0.0001) ('RtsMarkerMath.' + $spec[0] + ' is ' + $spec[1])
    }
    $fx = $markerMathType.GetMethod('FootprintX', $static)
    $fy = $markerMathType.GetMethod('FootprintY', $static)
    $edgeCount = $markerMathType.GetMethod('EdgeDotCount', $static)
    $perimCount = $markerMathType.GetMethod('PerimeterDotCount', $static)
    $pathCount = $markerMathType.GetMethod('PathDotCount', $static)
    Check ($null -ne $fx -and $null -ne $fy) 'RtsMarkerMath.FootprintX/Y exist'
    Check ($null -ne $edgeCount -and $null -ne $perimCount -and $null -ne $pathCount) 'RtsMarkerMath dot-count helpers exist'
    if ($null -ne $fx -and $null -ne $fy) {
        Check ([Math]::Abs([double]([single]$fx.Invoke($null, [object[]]@([single]100, [single]1, [single]0, [single]2, [single]3))) - 103.0) -lt 0.001) 'FootprintX facing +x adds forward 3 (103)'
        Check ([Math]::Abs([double]([single]$fy.Invoke($null, [object[]]@([single]200, [single]1, [single]0, [single]2, [single]3))) - 198.0) -lt 0.001) 'FootprintY facing +x offsets right by -2 (198)'
        Check ([Math]::Abs([double]([single]$fx.Invoke($null, [object[]]@([single]100, [single]0, [single]1, [single]2, [single]3))) - 102.0) -lt 0.001) 'FootprintX facing +y offsets right by +2 (102)'
        Check ([Math]::Abs([double]([single]$fy.Invoke($null, [object[]]@([single]200, [single]0, [single]1, [single]2, [single]3))) - 203.0) -lt 0.001) 'FootprintY facing +y adds forward 3 (203)'
    }
    if ($null -ne $edgeCount -and $null -ne $perimCount -and $null -ne $pathCount) {
        Check ([int]$edgeCount.Invoke($null, [object[]]@([single]0, [single]1.5)) -eq 1) 'EdgeDotCount of zero length is 1'
        Check ([int]$edgeCount.Invoke($null, [object[]]@([single]3, [single]1.5)) -eq 2) 'EdgeDotCount of two spacings is 2'
        Check ([int]$edgeCount.Invoke($null, [object[]]@([single]10, [single]1.5)) -eq 7) 'EdgeDotCount 10/1.5 rounds up to 7'
        Check ([int]$perimCount.Invoke($null, [object[]]@([single]10, [single]5, [single]1.5)) -eq 22) 'PerimeterDotCount(10,5,1.5) is 22'
        Check ([int]$pathCount.Invoke($null, [object[]]@([single]10, [single]2.5)) -eq 4) 'PathDotCount(10,2.5) is 4'
        Check ([int]$pathCount.Invoke($null, [object[]]@([single]2.5, [single]2.5)) -eq 0) 'PathDotCount at exact spacing is 0'
        Check ([int]$pathCount.Invoke($null, [object[]]@([single]1, [single]2.5)) -eq 0) 'PathDotCount shorter than spacing is 0'
        Check ([int]$pathCount.Invoke($null, [object[]]@([single]5.1, [single]2.5)) -eq 2) 'PathDotCount(5.1,2.5) is 2'
    }
}
$missionTypeForMarkers = $mbAsm.GetType('TaleWorlds.MountAndBlade.Mission', $true)
if ($null -ne $markerType) {
    $markerUpdate = $markerType.GetMethod('Update', $static)
    $markerReset = $markerType.GetMethod('Reset', $static)
    Check ($null -ne $markerUpdate -and $null -ne $markerReset) 'RtsDestinationMarkers.Update/Reset exist'
    if ($null -ne $markerUpdate) {
        $muParams = @($markerUpdate.GetParameters())
        Check ($muParams.Count -eq 2 -and $muParams[0].ParameterType -eq $missionTypeForMarkers -and $muParams[1].ParameterType.Name -ceq 'OrderController') 'RtsDestinationMarkers.Update takes (Mission, OrderController)'
        try { [void]$markerUpdate.Invoke($null, [object[]]@($null, $null)); $markerNullOk = $true } catch { $markerNullOk = $false }
        Check $markerNullOk 'RtsDestinationMarkers.Update is inert for a null mission/order controller'
    }
    if ($null -ne $markerReset) {
        try { [void]$markerReset.Invoke($null, [object[]]@($null)); $markerResetOk = $true } catch { $markerResetOk = $false }
        Check $markerResetOk 'RtsDestinationMarkers.Reset is inert for a null mission'
    }
    $markerTracked = $markerType.GetProperty('TrackedEntityCount', $static)
    $markerTrackedMeshes = $markerType.GetProperty('TrackedMeshCount', $static)
    $markerClearRefs = $markerType.GetMethod('ClearReferences', $static)
    Check ($null -ne $markerTracked -and $null -ne $markerTrackedMeshes -and $null -ne $markerClearRefs) 'RtsDestinationMarkers exposes tracked counts and ClearReferences'
    if ($null -ne $markerTracked -and $null -ne $markerTrackedMeshes) {
        Check ([int]$markerTracked.GetValue($null) -eq 0 -and [int]$markerTrackedMeshes.GetValue($null) -eq 0) 'RtsDestinationMarkers tracks zero entities/meshes after Reset'
    }
    if ($null -ne $markerClearRefs) {
        try { [void]$markerClearRefs.Invoke($null, @()); $markerClearRefsOk = $true } catch { $markerClearRefsOk = $false }
        Check $markerClearRefsOk 'RtsDestinationMarkers.ClearReferences is safe to call offline'
    }
    $markerSource = Read-Text (Join-Path $PSScriptRoot '..\src\RtsOrderMarkers.cs')
    Check ($markerSource.Contains('entity.Remove(0);') -and $markerSource.Contains('ClearReferences();')) 'RtsDestinationMarkers.Reset removes scene entities instead of only hiding them'
}
if ($null -ne $rtsBehaviorType) {
    $syncCharges = $rtsBehaviorType.GetMethod('SyncTargetedCharges', $instance)
    $issueTarget = $rtsBehaviorType.GetMethod('IssueChargeWithTarget', $instance)
    $upgradeCharge = $rtsBehaviorType.GetMethod('UpgradeChargeToTarget', $instanceOrStatic)
    $clearTargets = $rtsBehaviorType.GetMethod('ClearChargeTargetsForSelected', $instance)
    $orderEnumHelper = $rtsBehaviorType.GetMethod('GetMovementOrderEnum', $instanceOrStatic)
    $clampBounds = $rtsBehaviorType.GetMethod('ClampToBoundaries', $instanceOrStatic)
    Check ($null -ne $syncCharges -and $null -ne $issueTarget -and $null -ne $upgradeCharge -and $null -ne $clearTargets -and $null -ne $orderEnumHelper) 'RtsCameraBehavior has targeted-charge lock/upgrade/sync helpers'
    Check ($null -ne $clampBounds) 'RtsCameraBehavior.ClampToBoundaries exists'
    if ($null -ne $clampBounds) {
        $cbParams = @($clampBounds.GetParameters())
        Check ($cbParams.Count -eq 3 -and $cbParams[0].ParameterType -eq $missionTypeForMarkers -and $cbParams[1].ParameterType.IsByRef -and $cbParams[1].ParameterType.GetElementType() -eq [single] -and $cbParams[2].ParameterType.IsByRef -and $cbParams[2].ParameterType.GetElementType() -eq [single]) 'ClampToBoundaries signature is (Mission, ref float, ref float)'
        $cbArgs = [object[]]@($null, [single]12.5, [single]34.5)
        try { [void]$clampBounds.Invoke($null, $cbArgs); $clampOk = ([Math]::Abs([double][single]$cbArgs[1] - 12.5) -lt 0.001 -and [Math]::Abs([double][single]$cbArgs[2] - 34.5) -lt 0.001) } catch { $clampOk = $false }
        Check $clampOk 'ClampToBoundaries is fail-open for a null mission'
    }
    $chargeTargetsField = $rtsBehaviorType.GetField('_chargeTargets', $instance)
    Check ($null -ne $chargeTargetsField -and $chargeTargetsField.FieldType.IsGenericType -and $chargeTargetsField.FieldType.GetGenericArguments()[0].Name -ceq 'Formation' -and $chargeTargetsField.FieldType.GetGenericArguments()[1].Name -ceq 'Formation') 'RtsCameraBehavior keeps a Formation->Formation charge target map'
    $isfProp = $rtsBehaviorType.GetProperty('IsRtsViewActive', $static -bor $instance)
    Check ($null -ne $isfProp) 'RtsCameraBehavior.IsRtsViewActive property exists'
    $movementOrderType = $mbAsm.GetType('TaleWorlds.MountAndBlade.MovementOrder', $true)
    $chargeToTargetFactory = $movementOrderType.GetMethod('MovementOrderChargeToTarget', $static)
    Check ($null -ne $chargeToTargetFactory -and $chargeToTargetFactory.ReturnType -eq $movementOrderType) 'vanilla MovementOrder.MovementOrderChargeToTarget exists for locked charge'
    $formationTypeForMarkers = $mbAsm.GetType('TaleWorlds.MountAndBlade.Formation', $true)
    Check ($null -ne $formationTypeForMarkers.GetMethod('SetMovementOrder', $instance) -and $null -ne $formationTypeForMarkers.GetMethod('SetTargetFormation', $instance) -and $null -ne $formationTypeForMarkers.GetMethod('GetMovementState', $instance)) 'vanilla Formation SetMovementOrder/SetTargetFormation/GetMovementState are available'
    $setCameraFrameMethods = @($missionTypeForMarkers.GetMethods($instance) | Where-Object { $_.Name -ceq 'SetCameraFrame' })
    $boundaryMethods = @($missionTypeForMarkers.GetMethods($instance) | Where-Object { $_.Name -ceq 'IsPositionInsideBoundaries' -or $_.Name -ceq 'GetClosestBoundaryPosition' })
    Check ($setCameraFrameMethods.Count -ge 1 -and $boundaryMethods.Count -ge 2) 'vanilla Mission SetCameraFrame/boundary APIs are available'
}

# --- RTS always-on markers, left-drag resize, charge feedback (v0.2.23) ------
$rtsMarkerUiPatchedField = $rt.GetField('RtsMarkerUiPatched', $static)
Check ($null -ne $rtsMarkerUiPatchedField) 'RuntimeState.RtsMarkerUiPatched exists'
Check (-not [bool](Get-Field 'RtsMarkerUiPatched')) 'RuntimeState.RtsMarkerUiPatched defaults to false'

if ($null -ne $rtsCommandMathType) {
    $markerPickNormField = $rtsCommandMathType.GetField('MarkerPickRadiusNormalized', $static)
    $markerPickMinField = $rtsCommandMathType.GetField('MinMarkerPickRadiusPixels', $static)
    $minDragLenField = $rtsCommandMathType.GetField('MinDragLineLength', $static)
    Check ($null -ne $markerPickNormField -and $markerPickNormField.IsLiteral -and [Math]::Abs([double]([single]$markerPickNormField.GetRawConstantValue()) - 0.085) -lt 0.0001) 'MarkerPickRadiusNormalized is 0.085'
    Check ($null -ne $markerPickMinField -and $markerPickMinField.IsLiteral -and [Math]::Abs([double]([single]$markerPickMinField.GetRawConstantValue()) - 40.0) -lt 0.0001) 'MinMarkerPickRadiusPixels is 40'
    Check ($null -ne $minDragLenField -and $minDragLenField.IsLiteral -and [Math]::Abs([double]([single]$minDragLenField.GetRawConstantValue()) - 1.0) -lt 0.0001) 'MinDragLineLength is 1m'
    $markerPickRadius = $rtsCommandMathType.GetMethod('MarkerPickRadiusPixels', $static)
    Check ($null -ne $markerPickRadius -and $markerPickRadius.ReturnType -eq [single]) 'RtsCommandMath.MarkerPickRadiusPixels exists'
    if ($null -ne $markerPickRadius) {
        Check ([Math]::Abs([double]([single]$markerPickRadius.Invoke($null, [object[]]@([single]1080.0))) - 91.8) -lt 0.001) 'MarkerPickRadiusPixels(1080) is 91.8px'
        Check ([Math]::Abs([double]([single]$markerPickRadius.Invoke($null, [object[]]@([single]400.0))) - 40.0) -lt 0.001) 'MarkerPickRadiusPixels clamps small screens to 40px'
        Check ([Math]::Abs([double]([single]$markerPickRadius.Invoke($null, [object[]]@([single]2000.0))) - 170.0) -lt 0.001) 'MarkerPickRadiusPixels scales for 4K/2000px height'
        Check ([Math]::Abs([double]([single]$markerPickRadius.Invoke($null, [object[]]@([single]::NaN))) - 91.8) -lt 0.001) 'MarkerPickRadiusPixels falls back to 1080p for NaN height'
    }
}

if ($null -ne $markerMathType) {
    $centeredCount = $markerMathType.GetMethod('CenteredPerimeterDotCount', $static)
    Check ($null -ne $centeredCount) 'RtsMarkerMath.CenteredPerimeterDotCount exists'
    if ($null -ne $centeredCount) {
        Check ([int]$centeredCount.Invoke($null, [object[]]@([single]10, [single]5, [single]1.5)) -eq 22) 'CenteredPerimeterDotCount(10,5,1.5) is 22'
        Check ([int]$centeredCount.Invoke($null, [object[]]@([single]0, [single]0, [single]1.5)) -eq 8) 'CenteredPerimeterDotCount has a 2-dot minimum per edge'
    }
}

if ($null -ne $markerType) {
    $setDragPreview = $markerType.GetMethod('SetDragPreview', $static)
    $clearDragPreview = $markerType.GetMethod('ClearDragPreview', $static)
    Check ($null -ne $setDragPreview -and $null -ne $clearDragPreview) 'RtsDestinationMarkers.SetDragPreview/ClearDragPreview exist'
    if ($null -ne $setDragPreview) {
        $sdp = @($setDragPreview.GetParameters())
        Check ($sdp.Count -eq 3 -and $sdp[0].ParameterType -eq [bool] -and $sdp[1].ParameterType.Name -ceq 'Vec3' -and $sdp[2].ParameterType.Name -ceq 'Vec3') 'SetDragPreview signature is (bool, Vec3, Vec3)'
    }
    if ($null -ne $clearDragPreview) {
        try { [void]$clearDragPreview.Invoke($null, @()); $clearDragOk = $true } catch { $clearDragOk = $false }
        Check $clearDragOk 'ClearDragPreview is safe to call offline'
    }
    $targetDotMatField = $markerType.GetField('_targetDotMaterial', $static)
    $dragDotMatField = $markerType.GetField('_dragDotMaterial', $static)
    $dragPreviewActiveField = $markerType.GetField('_dragPreviewActive', $static)
    Check ($null -ne $targetDotMatField -and $null -ne $dragDotMatField -and $null -ne $dragPreviewActiveField) 'RtsDestinationMarkers keeps red target/drag materials and drag preview state'
}

$rtsHudType = $asm.GetType('yiguPlusPatch.RtsHud', $false)
Check ($null -ne $rtsHudType) 'RtsHud type exists'
if ($null -ne $rtsHudType) {
    $hudUpdateOverloads = @($rtsHudType.GetMethods($static) | Where-Object { $_.Name -ceq 'Update' })
    $hudUpdate4 = @($hudUpdateOverloads | Where-Object { @($_.GetParameters()).Count -eq 4 })
    $hudUpdate3 = @($hudUpdateOverloads | Where-Object { @($_.GetParameters()).Count -eq 3 })
    Check ($hudUpdate3.Count -eq 1 -and $hudUpdate4.Count -eq 1) 'RtsHud.Update has 3-arg and 4-arg (alert) overloads'
    if ($hudUpdate4.Count -eq 1) {
        $hup = @($hudUpdate4[0].GetParameters())
        Check ($hup[0].ParameterType -eq $missionTypeForMarkers -and $hup[1].ParameterType -eq [bool] -and $hup[2].ParameterType -eq [string] -and $hup[3].ParameterType -eq [string]) 'RtsHud.Update 4-arg signature is (Mission, bool, string, string)'
        try { $hudNullRes = [bool]$hudUpdate4[0].Invoke($null, [object[]]@($null, $false, '', '')); $hudNullOk = ($null -ne $hudNullRes) } catch { $hudNullOk = $false }
        Check $hudNullOk 'RtsHud.Update 4-arg overload is fail-soft with no active mixin'
    }
    if ($null -ne $hudMixinType) {
        $mixinUpdate4 = @($hudMixinType.GetMethods($instance) | Where-Object { $_.Name -ceq 'UpdateFrom' -and @($_.GetParameters()).Count -eq 4 })
        Check ($mixinUpdate4.Count -eq 1) 'FbsRtsHudMixin.UpdateFrom has a 4-arg alert overload'
        $mixinDetach = $hudMixinType.GetMethod('DetachMission', $instance)
        Check ($null -ne $mixinDetach -and $mixinDetach.ReturnType -eq [void]) 'FbsRtsHudMixin.DetachMission exists'
        if ($null -ne $hudCardType) {
            $cardInit = $hudCardType.GetMethod('Initialize', $instance)
            Check ($null -ne $cardInit -and @($cardInit.GetParameters()).Count -eq 1 -and $cardInit.GetParameters()[0].ParameterType.Name -ceq 'Formation') 'FbsRtsHudCardVM.Initialize(Formation) caches label/key once per rebuild'
        }
    }
    $hudDetach = $rtsHudType.GetMethod('DetachMission', $static)
    $hudHasCurrent = $rtsHudType.GetProperty('HasCurrentMixin', $static)
    Check ($null -ne $hudDetach -and $hudDetach.ReturnType -eq [void] -and $null -ne $hudHasCurrent) 'RtsHud.DetachMission/HasCurrentMixin exist for deterministic mission-end cleanup'
    if ($null -ne $hudDetach -and $null -ne $hudHasCurrent) {
        try { [void]$hudDetach.Invoke($null, @()); $hudDetachOk = $true } catch { $hudDetachOk = $false }
        Check ($hudDetachOk -and -not [bool]$hudHasCurrent.GetValue($null)) 'RtsHud.DetachMission is null-safe and clears the static mixin reference'
    }
}
$rtsCleanupSource = Read-Text (Join-Path $PSScriptRoot '..\src\RtsCamera.cs')
Check ($rtsCleanupSource.Contains('RtsHud.DetachMission();') -and $rtsCleanupSource.Contains('RTS_CLEANUP') -and $rtsCleanupSource.Contains('_lastCommandFormation = null;')) 'RtsCameraBehavior mission-end cleanup detaches HUD, markers and commander references'
$skillCapType = $asm.GetType('yiguPlusPatch.SkillCapPatches', $false)
Check ($null -ne $skillCapType) 'SkillCapPatches type exists'
if ($null -ne $skillCapType) {
    $skillCapReset = $skillCapType.GetMethod('Reset', $static)
    Check ($null -ne $skillCapReset -and $skillCapReset.ReturnType -eq [void]) 'SkillCapPatches.Reset exists for cleanup'
    if ($null -ne $skillCapReset) {
        try { [void]$skillCapReset.Invoke($null, @()); $skillCapResetOk = $true } catch { $skillCapResetOk = $false }
        Check $skillCapResetOk 'SkillCapPatches.Reset is safe to call offline'
    }
}
$cleanupSource = Read-Text (Join-Path $PSScriptRoot '..\src\RtsHud.cs')
Check ($cleanupSource.Contains('_fbsFormationScratch') -and $cleanupSource.Contains('_fbsSelectedScratch') -and $cleanupSource.Contains('_fbsTargetScratch') -and $cleanupSource.Contains('card.Initialize(formations[i])')) 'RTS HUD reuses scratch lists and per-card label/key instead of allocating every frame'

$markerPatchType = $asm.GetType('yiguPlusPatch.RtsFormationMarkerPatch', $false)
Check ($null -ne $markerPatchType) 'RtsFormationMarkerPatch type exists'
if ($null -ne $markerPatchType) {
    $markerInstall = $markerPatchType.GetMethod('TryInstall', $static)
    Check ($null -ne $markerInstall) 'RtsFormationMarkerPatch.TryInstall(Harmony) exists'
    if ($null -ne $markerInstall) {
        $markerInstallParams = @($markerInstall.GetParameters())
        Check ($markerInstallParams.Count -eq 1 -and $markerInstallParams[0].ParameterType -eq $harmonyType) 'RtsFormationMarkerPatch.TryInstall takes one Harmony argument'
        $gauntletPath = Join-Path $gameRoot 'Modules\Native\bin\Win64_Shipping_Client\TaleWorlds.MountAndBlade.GauntletUI.dll'
        if ([IO.File]::Exists($gauntletPath)) { [void][Reflection.Assembly]::LoadFrom($gauntletPath) }
        $markerHarmonyId = 'yigupluspatch.offline-rts-marker-ui-contract'
        $markerHarmony = [Activator]::CreateInstance($harmonyType, [object[]]@($markerHarmonyId))
        $savedMarkerPatched = if ($null -ne $rtsMarkerUiPatchedField) { [bool]$rtsMarkerUiPatchedField.GetValue($null) } else { $false }
        try {
            if ($null -ne $rtsMarkerUiPatchedField) { $rtsMarkerUiPatchedField.SetValue($null, $false) }
            $markerOk = [bool]$markerInstall.Invoke($null, [object[]]@($markerHarmony))
            Check $markerOk 'RtsFormationMarkerPatch.TryInstall returns true on real game assemblies'
            if ($null -ne $rtsMarkerUiPatchedField) {
                Check ([bool]$rtsMarkerUiPatchedField.GetValue($null)) 'TryInstall marks RuntimeState.RtsMarkerUiPatched=true'
            }
            $markerUiLog = Get-LogText $log
            Check ($markerUiLog.Contains('RTS_MARKER_UI_PATCH_OK harmony=' + $markerHarmonyId + ' target=MissionGauntletFormationMarker.OnMissionScreenTick mode=always-on-in-rts protected_targets_untouched=MissionFormationMarkerVM.RefreshFormationMarkers')) 'RTS_MARKER_UI_PATCH_OK records target and the untouched YiGu-protected method'

            $markerViewType = $null
            foreach ($loadedAsm in [AppDomain]::CurrentDomain.GetAssemblies()) {
                if ($loadedAsm.GetName().Name -eq 'TaleWorlds.MountAndBlade.GauntletUI') {
                    $markerViewType = $loadedAsm.GetType('TaleWorlds.MountAndBlade.GauntletUI.Mission.Singleplayer.MissionGauntletFormationMarker', $false)
                    if ($null -ne $markerViewType) { break }
                }
            }
            Check ($null -ne $markerViewType) 'vanilla MissionGauntletFormationMarker type is loadable for the contract check'
            if ($null -ne $markerViewType) {
                $tickMethod = $markerViewType.GetMethod('OnMissionScreenTick', $instance)
                $tickInfo = if ($null -ne $tickMethod) { $getPatchInfo.Invoke($null, [object[]]@($tickMethod)) } else { $null }
                $ourMarkerPrefixes = @()
                if ($null -ne $tickInfo) {
                    $ourMarkerPrefixes = @($tickInfo.Prefixes | Where-Object { $_.owner -ceq $markerHarmonyId -and $_.PatchMethod.Name -ceq 'Prefix' })
                }
                Check ($ourMarkerPrefixes.Count -eq 1) 'Harmony has exactly one RtsFormationMarkerPatch prefix on MissionGauntletFormationMarker.OnMissionScreenTick'
            }
            $vmAsmForMarker = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'TaleWorlds.MountAndBlade.ViewModelCollection' } | Select-Object -First 1
            if ($null -eq $vmAsmForMarker) { $vmAsmForMarker = [Reflection.Assembly]::LoadFrom((Join-Path $script:GameBinProbe 'TaleWorlds.MountAndBlade.ViewModelCollection.dll')) }
            $markerVmType = $vmAsmForMarker.GetType('TaleWorlds.MountAndBlade.ViewModelCollection.HUD.FormationMarker.MissionFormationMarkerVM', $true)
            $refreshMarkersMethod = $markerVmType.GetMethod('RefreshFormationMarkers', $instance)
            $refreshInfo = $getPatchInfo.Invoke($null, [object[]]@($refreshMarkersMethod))
            $oursOnRefresh = 0
            if ($null -ne $refreshInfo) {
                $oursOnRefresh = @($refreshInfo.Prefixes | Where-Object { $_.owner -ceq $markerHarmonyId }).Count + @($refreshInfo.Postfixes | Where-Object { $_.owner -ceq $markerHarmonyId }).Count
            }
            Check ($oursOnRefresh -eq 0) 'RtsFormationMarkerPatch never patches YiGu-protected MissionFormationMarkerVM.RefreshFormationMarkers'
            $markerPrefixMethod = $markerPatchType.GetMethod('Prefix', $static -bor $instance)
            Check ($null -ne $markerPrefixMethod) 'RtsFormationMarkerPatch.Prefix exists'
            if ($null -ne $markerPrefixMethod) {
                $mpp = @($markerPrefixMethod.GetParameters())
                Check ($mpp.Count -eq 2 -and $mpp[0].Name -ceq '__instance' -and $mpp[1].Name -ceq 'dt') 'Prefix signature is (object __instance, float dt)'
                try {
                    $prefixOpen = [bool]$markerPrefixMethod.Invoke($null, [object[]]@($null, [single]0.016))
                    Check $prefixOpen 'Prefix fails open when the RTS view is inactive or instance is null'
                } catch {
                    Check $false 'Prefix fails open when the RTS view is inactive or instance is null' $_.Exception.Message
                }
            }
        } finally {
            try { $markerHarmony.UnpatchAll($markerHarmonyId) } catch { }
            if ($null -ne $rtsMarkerUiPatchedField) { $rtsMarkerUiPatchedField.SetValue($null, $savedMarkerPatched) }
        }
    }
}

if ($null -ne $rtsBehaviorType) {
    $lmbFields = @('_lmbDown', '_lmbDragging', '_lmbStartPixelX', '_lmbStartPixelY', '_lmbHasStartGround', '_lmbStartGround', '_lmbHasCurrentGround', '_lmbCurrentGround')
    $missingLmbFields = @($lmbFields | Where-Object { $null -eq $rtsBehaviorType.GetField($_, $instance) })
    Check ($missingLmbFields.Count -eq 0) 'RtsCameraBehavior keeps left-drag press/drag/ground state fields'
    $noticeFields = @('_noticeText', '_noticeUntil')
    $missingNoticeFields = @($noticeFields | Where-Object { $null -eq $rtsBehaviorType.GetField($_, $instance) })
    Check ($missingNoticeFields.Count -eq 0) 'RtsCameraBehavior keeps notice text/expiry fields for HUD confirmation'
    $finishLeftDrag = $rtsBehaviorType.GetMethod('FinishLeftDrag', $instance)
    Check ($null -ne $finishLeftDrag) 'RtsCameraBehavior.FinishLeftDrag exists'
    if ($null -ne $finishLeftDrag) {
        $fldParams = @($finishLeftDrag.GetParameters())
        Check ($fldParams.Count -eq 1 -and $fldParams[0].ParameterType -eq $missionTypeForMarkers) 'FinishLeftDrag signature is (Mission)'
    }
    $pickMarker = $rtsBehaviorType.GetMethod('PickFormationMarkerByPixel', $instance)
    Check ($null -ne $pickMarker) 'RtsCameraBehavior.PickFormationMarkerByPixel exists'
    if ($null -ne $pickMarker) {
        $pmp = @($pickMarker.GetParameters())
        Check ($pmp.Count -eq 4 -and $pmp[0].ParameterType -eq $missionTypeForMarkers -and $pmp[1].ParameterType.Name -ceq 'OrderController' -and $pmp[2].ParameterType -eq [bool] -and $pmp[3].ParameterType.Name -ceq 'Vec2') 'PickFormationMarkerByPixel signature is (Mission, OrderController, bool, Vec2)'
    }
    $setNotice = $rtsBehaviorType.GetMethod('SetNotice', $instance)
    Check ($null -ne $setNotice) 'RtsCameraBehavior.SetNotice exists'
    if ($null -ne $setNotice) {
        $snp = @($setNotice.GetParameters())
        Check ($snp.Count -eq 2 -and $snp[0].ParameterType -eq [string] -and $snp[1].ParameterType -eq [single]) 'SetNotice signature is (string, float)'
    }
    $buildAlert = $rtsBehaviorType.GetMethod('BuildAlertText', $instance)
    Check ($null -ne $buildAlert -and $buildAlert.ReturnType -eq [string]) 'RtsCameraBehavior.BuildAlertText returns string'
    $windowManagerType = $mbAsm.GetType('TaleWorlds.MountAndBlade.MBWindowManager', $true)
    Check ($null -ne $windowManagerType.GetMethod('WorldToScreenInsideUsableArea', $static)) 'vanilla MBWindowManager.WorldToScreenInsideUsableArea exists for icon picking'
    $orderControllerType = $mbAsm.GetType('TaleWorlds.MountAndBlade.OrderController', $true)
    $setTwoMethods = @($orderControllerType.GetMethods($instance) | Where-Object { $_.Name -ceq 'SetOrderWithTwoPositions' })
    $orderTypeType = $mbAsm.GetType('TaleWorlds.MountAndBlade.OrderType', $true)
    Check ($setTwoMethods.Count -ge 1 -and ([Enum]::GetNames($orderTypeType) -contains 'MoveToLineSegment')) 'vanilla SetOrderWithTwoPositions + OrderType.MoveToLineSegment are available for left-drag resize'
    $formationTypeForDrag = $mbAsm.GetType('TaleWorlds.MountAndBlade.Formation', $true)
    Check ($null -ne $formationTypeForDrag.GetProperty('CachedMedianPosition', $instance) -and $null -ne $formationTypeForDrag.GetMethod('GetMovementState', $instance)) 'vanilla Formation.CachedMedianPosition/GetMovementState are available for marker feedback'
    $handleLmb = $rtsBehaviorType.GetMethod('HandleLeftMouseInput', $instance)
    Check ($null -ne $handleLmb) 'RtsCameraBehavior.HandleLeftMouseInput exists'
    if ($null -ne $handleLmb) {
        $hlp = @($handleLmb.GetParameters())
        Check ($hlp.Count -eq 3 -and $hlp[0].ParameterType -eq $missionTypeForMarkers -and $hlp[1].ParameterType -eq [bool] -and $hlp[2].ParameterType -eq [bool]) 'HandleLeftMouseInput signature is (Mission, bool allowDrag, bool allowClick)'
    }
    $isFormationSelected = $rtsBehaviorType.GetMethod('IsFormationSelected', $static)
    Check ($null -ne $isFormationSelected -and $isFormationSelected.ReturnType -eq [bool]) 'RtsCameraBehavior.IsFormationSelected exists'
    if ($null -ne $isFormationSelected) {
        $ifsp = @($isFormationSelected.GetParameters())
        Check ($ifsp.Count -eq 2 -and $ifsp[0].ParameterType.Name -ceq 'OrderController' -and $ifsp[1].ParameterType.Name -ceq 'Formation') 'IsFormationSelected signature is (OrderController, Formation)'
        try { $ifsNull = -not [bool]$isFormationSelected.Invoke($null, [object[]]@($null, $null)); $ifsNullOk = $true } catch { $ifsNullOk = $false; $ifsNull = $false }
        Check ($ifsNullOk -and $ifsNull) 'IsFormationSelected is false for null inputs'
    }
    $issueLmbMove = $rtsBehaviorType.GetMethod('IssueLeftClickMove', $instance)
    Check ($null -ne $issueLmbMove -and $issueLmbMove.ReturnType -eq [bool]) 'RtsCameraBehavior.IssueLeftClickMove exists'
    if ($null -ne $issueLmbMove) {
        $ilmParams = @($issueLmbMove.GetParameters())
        Check ($ilmParams.Count -eq 4 -and $ilmParams[0].ParameterType -eq $missionTypeForMarkers -and $ilmParams[1].ParameterType.Name -ceq 'OrderController' -and $ilmParams[2].ParameterType -eq [bool] -and $ilmParams[3].ParameterType -eq [string]) 'IssueLeftClickMove signature is (Mission, OrderController, bool, string)'
    }
    $nearSelfSource = Read-Text (Join-Path $PSScriptRoot '..\src\RtsCamera.cs')
    Check ($nearSelfSource.Contains('IssueLeftClickMove(mission, oc, menuWasOpen, "own-agent")') -and $nearSelfSource.Contains('IssueLeftClickMove(mission, oc, menuWasOpen, "own-formation")') -and $nearSelfSource.Contains('IsFormationSelected(oc, pickedFormation)') -and $nearSelfSource.Contains('IsFormationSelected(oc, ownFormation)')) 'HandleLeftClick routes clicks on already-selected own troops/icons to a left-click move order'
    Check ($nearSelfSource.Contains('trigger=" + (trigger ?? "ground")') -and $nearSelfSource.Contains('RTS_ORDER type=move source=lmb x=')) 'Left-click move logs distinguish own-agent/own-formation/ground triggers'
    $hudSourceForNear = Read-Text (Join-Path $PSScriptRoot '..\src\RtsHud.cs')
    $mcmSourceForNear = Read-Text (Join-Path $PSScriptRoot '..\src\FbsMcmSettings.cs')
    Check ($hudSourceForNear.Contains('左键点地面/己方已选编队=移动') -and $mcmSourceForNear.Contains('左键单击地面或己方已选编队')) 'HUD and MCM hints mention left-click on already-selected own formation moves too'
    $viewDllPath = Join-Path $gameRoot 'Modules\Native\bin\Win64_Shipping_Client\TaleWorlds.MountAndBlade.View.dll'
    if ([IO.File]::Exists($viewDllPath)) {
        $viewAsmForDrag = [Reflection.Assembly]::LoadFrom($viewDllPath)
        $placerType = $viewAsmForDrag.GetType('TaleWorlds.MountAndBlade.View.MissionViews.Order.OrderTroopPlacer', $false)
        $suspendProp = if ($null -ne $placerType) { $placerType.GetProperty('SuspendTroopPlacer', $instance) } else { $null }
        Check ($null -ne $suspendProp -and $suspendProp.PropertyType -eq [bool] -and $null -ne $suspendProp.GetSetMethod($true)) 'vanilla OrderTroopPlacer.SuspendTroopPlacer has a public setter for RTS drag suppression'
    }
}

Write-Host ("RESULT passed=" + $script:Passed + " failed=" + $script:Failed + " testRoot=" + $testRoot)
if ($script:Failed -gt 0) { exit 1 }
exit 0
