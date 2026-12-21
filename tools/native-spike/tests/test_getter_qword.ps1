# Host-side regression test for the little-endian eight-byte getter layout.
# It loads only the pure layout oracle; it never installs or rolls back a patch.
$ErrorActionPreference = 'Stop'
$dll = Join-Path $PSScriptRoot '..\build\FreeBattleSize.NativeSpike\bin\Win64_Shipping_Client\fbs_native_probe.dll'
$dll = (Resolve-Path -LiteralPath $dll).Path
if (-not ('FbsProbeLayout' -as [type])) {
    Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public delegate ulong FbsGetterQwordOracle(uint imm);
public static class FbsProbeLayout {
    // The export is bound by NativeLibrary.GetExport below.
}
'@
}
# Load the exact staged DLL by absolute path and bind its pure layout oracle.
$handle = [System.Runtime.InteropServices.NativeLibrary]::Load($dll)
if ($handle -eq [IntPtr]::Zero) { throw "NativeLibrary.Load failed: $dll" }
$export = [System.Runtime.InteropServices.NativeLibrary]::GetExport($handle, 'fbs_probe_getter_qword')
$oracle = [System.Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($export, [FbsGetterQwordOracle])
function To-HexBytes([uint64]$qword) {
    $bytes = [BitConverter]::GetBytes($qword)
    return (($bytes | ForEach-Object { $_.ToString('X2') }) -join ' ')
}
function Assert-Qword([uint32]$imm, [uint64]$expected, [string]$expectedBytes) {
    $actual = $oracle.Invoke($imm)
    $bytes = To-HexBytes $actual
    if ($actual -ne $expected -or $bytes -ne $expectedBytes) {
        throw ("layout mismatch imm={0}: qword=0x{1:X16} bytes={2}; expected qword=0x{3:X16} bytes={4}" -f $imm,$actual,$bytes,$expected,$expectedBytes)
    }
    Write-Output ("PASS imm={0} qword=0x{1:X16} bytes={2}" -f $imm,$actual,$bytes)
}
# PowerShell parses 0xCCCCC3000007F8B8 as a negative Int64, so spell the
# UInt64 values in decimal and print the qword as 0x… below.
Assert-Qword 2040 14757384483754211512 'B8 F8 07 00 00 C3 CC CC'
Assert-Qword 8160 14757384483755778232 'B8 E0 1F 00 00 C3 CC CC'
Write-Output 'All getter qword layout tests passed.'
