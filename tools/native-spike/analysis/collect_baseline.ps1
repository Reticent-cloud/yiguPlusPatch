param(
    [string]$GameDir = 'D:\software\steam\steamapps\common\Mount & Blade II Bannerlord',
    [string]$LauncherData = 'C:\Users\Admin\Documents\Mount and Blade II Bannerlord\Configs\LauncherData.xml',
    [string]$OutFile = ''
)

# Read-only baseline inventory. No file in the game directory is opened for write.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if ([string]::IsNullOrEmpty($OutFile)) {
    $OutFile = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\baseline-manifest.json'
}
function Get-FileEntry([string]$path, [string]$relativeTo) {
    $item = Get-Item -LiteralPath $path
    $relative = $item.FullName.Substring($relativeTo.Length).TrimStart('\')
    return [ordered]@{
        path = $relative
        length = $item.Length
        sha256 = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash
    }
}

$gameBin = Join-Path $GameDir 'bin\Win64_Shipping_Client'
$binEntries = @()
foreach ($name in @('Bannerlord.exe', 'TaleWorlds.Native.dll', 'TaleWorlds.MountAndBlade.dll')) {
    $entry = Get-FileEntry (Join-Path $gameBin $name) $GameDir
    $info = (Get-Item -LiteralPath (Join-Path $gameBin $name)).VersionInfo
    $entry['file_version'] = $info.FileVersion
    $entry['product_version'] = $info.ProductVersion
    $binEntries += $entry
}

[xml]$launcher = Get-Content -LiteralPath $LauncherData -Raw -Encoding UTF8
$modules = @()
foreach ($userMod in $launcher.UserData.SingleplayerData.ModDatas.UserModData) {
    if ([string]$userMod.IsSelected -ne 'true') { continue }
    $id = [string]$userMod.Id
    $moduleDir = Join-Path $GameDir "Modules\$id"
    $manifest = Join-Path $moduleDir 'SubModule.xml'
    if (-not (Test-Path -LiteralPath $manifest)) { throw "Selected module manifest missing: $manifest" }
    [xml]$moduleXml = Get-Content -LiteralPath $manifest -Raw -Encoding UTF8
    $manifestEntry = Get-FileEntry $manifest $moduleDir
    $dllEntries = @()
    $moduleBin = Join-Path $moduleDir 'bin\Win64_Shipping_Client'
    if (Test-Path -LiteralPath $moduleBin) {
        foreach ($dll in Get-ChildItem -LiteralPath $moduleBin -Recurse -File -Filter '*.dll') {
            $dllEntries += Get-FileEntry $dll.FullName $moduleDir
        }
    }
    $modules += [ordered]@{
        id = $id
        name = [string]$moduleXml.Module.Name.value
        manifest_version = [string]$moduleXml.Module.Version.value
        launcher_version = [string]$userMod.LastKnownVersion
        launcher_data_sha256 = (Get-FileHash -LiteralPath $LauncherData -Algorithm SHA256).Hash
        submodule_xml = $manifestEntry
        bin_dlls = $dllEntries
    }
}

$result = [ordered]@{
    observed_utc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    game_dir = $GameDir
    game_version_from_launcher = 'v1.4.8.119303'
    launcher_data_readonly = $LauncherData
    game_binaries = $binEntries
    selected_modules = $modules
}
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $OutFile) | Out-Null
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $OutFile -Encoding UTF8
Write-Output "Wrote $OutFile modules=$($modules.Count)"
