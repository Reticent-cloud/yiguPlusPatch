param(
    [string]$GameDir = 'D:\software\steam\steamapps\common\Mount & Blade II Bannerlord',
    [string]$SourceDir = ''
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($SourceDir)) {
    $SourceDir = Join-Path $PSScriptRoot 'artifacts\FreeBattleSize'
}
$target = Join-Path $GameDir 'Modules\FreeBattleSize'
if (Test-Path -LiteralPath $target) {
    throw "Install target already exists: $target. Refusing to overwrite an existing installation."
}

$files = @(
    @{ Rel = 'SubModule.xml'; Dir = '' },
    @{ Rel = 'config.txt'; Dir = '' },
    @{ Rel = 'bin\Win64_Shipping_Client\FreeBattleSize.dll'; Dir = 'bin\Win64_Shipping_Client' },
    @{ Rel = 'bin\Win64_Shipping_Client\FreeBattleSize.Native.dll'; Dir = 'bin\Win64_Shipping_Client' }
)
foreach ($f in $files) {
    $src = Join-Path $SourceDir $f.Rel
    if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw "Missing staged file: $src" }
}
$null = New-Item -ItemType Directory -Path $target -Force
$records = @()
foreach ($f in $files) {
    $src = Join-Path $SourceDir $f.Rel
    $dst = Join-Path $target $f.Rel
    $parent = Split-Path -Parent $dst
    if (-not (Test-Path -LiteralPath $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    Copy-Item -LiteralPath $src -Destination $dst
    $hash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
    if ($hash -ne (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash) { throw "Hash mismatch after copy: $dst" }
    $records += [ordered]@{ path = $dst; bytes = (Get-Item -LiteralPath $dst).Length; sha256 = $hash }
}
$records | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $target 'install-manifest.json') -Encoding UTF8
$records | ForEach-Object { "$($_.sha256)  $($_.bytes)  $($_.path)" }
