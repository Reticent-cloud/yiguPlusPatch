param(
    [string]$GameDir = 'D:\software\steam\steamapps\common\Mount & Blade II Bannerlord',
    [string]$Csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe',
    [string]$Gcc = '',
    [string]$OutputDir = ''
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $PSScriptRoot 'artifacts\FreeBattleSize'
}
$binOut = Join-Path $OutputDir 'bin\Win64_Shipping_Client'
New-Item -ItemType Directory -Path $binOut -Force | Out-Null

foreach ($leaf in @('SubModule.xml', 'config.txt')) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot "module\$leaf") -Destination (Join-Path $OutputDir $leaf) -Force
}
$manifestPath = Join-Path $OutputDir 'SubModule.xml'
$manifestXml = [xml](Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8)
# The launcher parses <Version> with System.Version after removing the leading "v".
# A SemVer suffix such as "-experimental" makes module discovery fail with
# "Input string was not in a correct format" before any managed assembly loads.
$versionText = [string]$manifestXml.Module.Version.value
$parsedVersion = $null
if ($versionText -notmatch '^v\d+(\.\d+){1,3}$' -or
    -not [Version]::TryParse($versionText.TrimStart('v'), [ref]$parsedVersion)) {
    throw "Invalid SubModule.xml Version '$versionText': use a numeric dotted version such as v0.1.0 (no prerelease suffix)."
}

$gameBin = Join-Path $GameDir 'bin\Win64_Shipping_Client'
$harmony = Join-Path $GameDir 'Modules\Bannerlord.Harmony\bin\Win64_Shipping_Client\0Harmony.dll'
$mcm = Join-Path $GameDir 'Modules\Bannerlord.MBOptionScreen\bin\Win64_Shipping_Client\MCMv5.dll'
$sandboxBin = Join-Path $GameDir 'Modules\SandBox\bin\Win64_Shipping_Client'
$nativeBin = Join-Path $GameDir 'Modules\Native\bin\Win64_Shipping_Client'
$uiExtender = Join-Path $GameDir 'Modules\Bannerlord.UIExtenderEx\bin\Win64_Shipping_Client\Bannerlord.UIExtenderEx.dll'
$netstandard = Join-Path (Split-Path -Parent $Csc) 'netstandard.dll'
$netstandardDir = Split-Path -Parent $Csc
# InquiryData's optional Func<(bool, string)> parameters surface ValueTuple in
# metadata; the old csc needs an explicit System.ValueTuple reference.
$valuetuple = Join-Path $netstandardDir 'System.ValueTuple.dll'
$outDll = Join-Path $binOut 'FreeBattleSize.dll'
$cscArgs = @(
    '/nologo', '/target:library', '/platform:x64', '/optimize+', '/debug-', "/out:$outDll",
    "/reference:$netstandard",
    "/reference:$valuetuple",
    '/codepage:65001'
)
foreach ($ref in @(
    $harmony,
    $mcm,
    $uiExtender,
    (Join-Path $gameBin 'TaleWorlds.MountAndBlade.dll'),
    (Join-Path $gameBin 'TaleWorlds.Core.dll'),
    (Join-Path $gameBin 'TaleWorlds.SaveSystem.dll'),
    (Join-Path $gameBin 'TaleWorlds.CampaignSystem.dll'),
    (Join-Path $gameBin 'TaleWorlds.CampaignSystem.ViewModelCollection.dll'),
    (Join-Path $gameBin 'TaleWorlds.Core.ViewModelCollection.dll'),
    (Join-Path $gameBin 'TaleWorlds.Localization.dll'),
    (Join-Path $gameBin 'TaleWorlds.ObjectSystem.dll'),
    (Join-Path $gameBin 'TaleWorlds.Library.dll'),
    (Join-Path $gameBin 'TaleWorlds.DotNet.dll'),
    (Join-Path $gameBin 'TaleWorlds.Engine.dll'),
    (Join-Path $gameBin 'TaleWorlds.InputSystem.dll'),
    (Join-Path $gameBin 'TaleWorlds.MountAndBlade.ViewModelCollection.dll'),
    (Join-Path $gameBin 'TaleWorlds.ScreenSystem.dll'),
    (Join-Path $gameBin 'TaleWorlds.GauntletUI.PrefabSystem.dll'),
    (Join-Path $nativeBin 'TaleWorlds.MountAndBlade.View.dll'),
    (Join-Path $sandboxBin 'SandBox.View.dll')
)) {
    if (-not (Test-Path -LiteralPath $ref)) { throw "Missing reference: $ref" }
    $cscArgs += "/reference:$ref"
}
$cscArgs += (Join-Path $PSScriptRoot 'src\FreeBattleSizeSubModule.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\FbsMcmSettings.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\SkillCapPatches.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\RidingCapPatches.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\MountDeathPatches.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\AgentSlotBudgetPatches.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\RemoteTalk.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\ClanRecall.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\ClanArmyJoinBlock.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\RtsCamera.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\RtsHud.cs')
$cscArgs += (Join-Path $PSScriptRoot 'src\RtsOrderMarkers.cs')
& $Csc @cscArgs
if ($LASTEXITCODE -ne 0) { throw "csc failed with exit code $LASTEXITCODE" }

if ([string]::IsNullOrWhiteSpace($Gcc)) {
    $gccCommand = Get-Command gcc.exe -ErrorAction SilentlyContinue
    if ($null -eq $gccCommand) { throw 'gcc.exe not found; pass -Gcc <absolute path>' }
    $Gcc = $gccCommand.Source
}
$nativeSource = Join-Path $PSScriptRoot 'native\fbs_capacity.c'
$nativeTable = Join-Path $PSScriptRoot 'native\fbs_patch_table.inc'
if (-not (Test-Path -LiteralPath $nativeTable -PathType Leaf)) {
    throw "Missing native patch table: $nativeTable. Run tools/generate_patch_table.py first."
}
$nativeOut = Join-Path $binOut 'FreeBattleSize.Native.dll'
& $Gcc -shared -O2 -Wall -Wextra -Werror -o $nativeOut $nativeSource
if ($LASTEXITCODE -ne 0) { throw "gcc failed with exit code $LASTEXITCODE" }

$manifest = @()
foreach ($rel in @('SubModule.xml', 'config.txt', 'bin\Win64_Shipping_Client\FreeBattleSize.dll', 'bin\Win64_Shipping_Client\FreeBattleSize.Native.dll')) {
    $path = Join-Path $OutputDir $rel
    $manifest += [ordered]@{
        path = $rel.Replace('\', '/')
        bytes = (Get-Item -LiteralPath $path).Length
        sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }
}
$manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $OutputDir 'build-manifest.json') -Encoding UTF8
$manifest | ForEach-Object { "$($_.sha256)  $($_.bytes)  $($_.path)" }
