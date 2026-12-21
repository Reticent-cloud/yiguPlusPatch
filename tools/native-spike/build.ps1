param(
    [string]$GameDir = 'D:\software\steam\steamapps\common\Mount & Blade II Bannerlord',
    [string]$Gcc = '',
    [string]$Csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
)

$ErrorActionPreference = 'Stop'
$sourceDir = Join-Path $PSScriptRoot 'src'
$manifest = Join-Path $PSScriptRoot 'module\FreeBattleSize.NativeSpike\SubModule.xml'
$moduleOut = Join-Path $PSScriptRoot 'build\FreeBattleSize.NativeSpike'
$binOut = Join-Path $moduleOut 'bin\Win64_Shipping_Client'
New-Item -ItemType Directory -Path $binOut -Force | Out-Null

# Validate the diagnostic manifest before staging it.
$null = [xml](Get-Content -LiteralPath $manifest -Raw -Encoding UTF8)
Copy-Item -LiteralPath $manifest -Destination (Join-Path $moduleOut 'SubModule.xml') -Force

# Native probe: a tiny in-memory getter patch with signature checking and
# in-process rollback. It is built with a generic Windows C compiler.
if ([string]::IsNullOrEmpty($Gcc)) {
    $gccCommand = Get-Command gcc.exe -ErrorAction SilentlyContinue
    if ($null -eq $gccCommand) {
        $gccCandidate = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Recurse -Filter gcc.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -eq $gccCandidate) { throw 'gcc.exe not found; pass -Gcc <absolute path>' }
        $Gcc = $gccCandidate.FullName
    } else {
        $Gcc = $gccCommand.Source
    }
}
$nativeOut = Join-Path $binOut 'fbs_native_probe.dll'
& $Gcc -shared -O2 -Wall -Wextra -Werror -o $nativeOut (Join-Path $sourceDir 'fbs_native_probe.c')
if ($LASTEXITCODE -ne 0) { throw "gcc failed with exit code $LASTEXITCODE" }

# Managed diagnostic SubModule, kept on C# 5 so the in-box compiler is enough.
$gameBin = Join-Path $GameDir 'bin\Win64_Shipping_Client'
$references = @(
    'TaleWorlds.MountAndBlade.dll',
    'TaleWorlds.Core.dll',
    'TaleWorlds.Library.dll',
    'TaleWorlds.DotNet.dll',
    'TaleWorlds.Engine.dll'
)
$managedOut = Join-Path $binOut 'FreeBattleSize.NativeSpike.dll'
$netstandard = Join-Path (Split-Path -Parent $Csc) 'netstandard.dll'
if (-not (Test-Path -LiteralPath $netstandard)) { throw "Missing netstandard facade: $netstandard" }
$cscArgs = @(
    '/nologo',
    '/target:library',
    '/platform:x64',
    '/optimize-',
    '/debug-',
    "/out:$managedOut",
    "/reference:$netstandard"
)
foreach ($name in $references) {
    $path = Join-Path $gameBin $name
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing game reference: $path" }
    $cscArgs += "/reference:$path"
}
$cscArgs += (Join-Path $sourceDir 'NativeSpikeSubModule.cs')
& $Csc @cscArgs
if ($LASTEXITCODE -ne 0) { throw "csc failed with exit code $LASTEXITCODE" }

$hashFile = Join-Path $PSScriptRoot 'build\build-sha256.txt'
$lines = @()
foreach ($file in @(
    (Join-Path $moduleOut 'SubModule.xml'),
    $nativeOut,
    $managedOut
)) {
    $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    $length = (Get-Item -LiteralPath $file).Length
    $lines += "$hash  $length  $($file.Substring($PSScriptRoot.Length + 1).Replace('\','/'))"
}
Set-Content -LiteralPath $hashFile -Value $lines -Encoding UTF8
Get-Content -LiteralPath $hashFile
