# FreeBattleSize native feasibility spike (diagnostic only)

This directory is **not** a game mod release and must not be enabled for normal play.
It exists to obtain the Task 1 native-feasibility gate evidence on the locked
Bannerlord 1.4.8.119303 installation.

## What the probe does

- Native C library (`src/fbs_native_probe.c`) checks the locked
  `TaleWorlds.Native.dll` SHA-256 (managed side) and the eight-byte aligned
  getter at RVA `0x6F93B0` (`B8 F8 07 00 00 C3 CC CC`, i.e. `mov eax,0x7f8; ret`).
- In `smoke` and `request1500` modes only, it installs an in-memory eight-byte
  immediate patch (`mov eax,<candidate>; ret`), checks the raw bytes before and
  after, and later restores the saved original qword if the state is unchanged.
  Nothing in the game directory or config files is written by the probe.
- `request1500` additionally sets the slot to 1500 and selects it in the live
  process through reflection: `BannerlordConfig._battleSizes[6]` and the selected battle-size
  index. This is a runtime-only diagnostic request, not a persisted setting.
- Mission callbacks count agents and log periodic snapshots so the gate can
  compare requested tier, capacity getter, spawned agents and mission stability.
- The managed diagnostic writes only a text log (path supplied by
  `FBS_SPIKE_LOG` or its default under the test-data logs directory).

## Build (inside the worktree)

Prerequisites: the locked game installation, MinGW gcc on `PATH` (or `-Gcc`),
and the in-box .NET Framework 4.8 `csc.exe`. The build is deterministic here
in the sense of fixed inputs and `/debug-`/`/optimize-`; byte identity across
compiler runs is not claimed beyond the recorded `build/build-sha256.txt`.

```powershell
./tools/native-spike/build.ps1
Get-Content ./tools/native-spike/build/build-sha256.txt
./tools/native-spike/tests/test_getter_qword.ps1
```

Outputs are ignored by Git under `tools/native-spike/build/`:
`FreeBattleSize.NativeSpike/SubModule.xml`, `fbs_native_probe.dll`, and
`FreeBattleSize.NativeSpike.dll`.

The getter-layout test loads only the pure `fbs_probe_getter_qword` oracle
export and checks the full eight-byte little-endian values, including both
`0xCC` padding bytes. It never installs a patch.

## Deployment and launch (outside workspace; explicit approval required)

Copy the staged `tools/native-spike/build/FreeBattleSize.NativeSpike/` tree to a
**new** directory `<game>\Modules\FreeBattleSize.NativeSpike\`. Do not edit
official, Yigu, or existing mod files. Record a hash manifest of the new module
and of protected files before and after, and remove only that new directory
when the diagnostic run is finished.

The approved diagnostic module was loaded through Bannerlord's singleplayer
module list argument; launcher selections and config files were not edited.
Set `FBS_SPIKE_MODE` and `FBS_SPIKE_LOG` in the launching process environment:

```powershell
$env:FBS_SPIKE_MODE = 'baseline'   # or 'smoke' / 'request1500'
$env:FBS_SPIKE_LOG = 'D:\dsh-work\.testdata\FreeBattleSize\Logs\fbs-native-spike-baseline.log'
```

Module argument used for the approved run (keep the diagnostic module last):

```text
/singleplayer _MODULES_*Bannerlord.Harmony*Bannerlord.ButterLib*Bannerlord.UIExtenderEx*Bannerlord.MBOptionScreen*Native*SandBoxCore*BirthAndDeath*CustomBattle*Sandbox*StoryMode*YiGuThreeKingdoms*FreeBattleSize.NativeSpike*_MODULES_ /faststart
```

For `baseline`, stay at the main menu: the probe checks hash/bytes and logs
`BASELINE_ONLY` without loading the native DLL or writing memory. For `smoke`,
enter an unmodified saved battle and record the mission. For `request1500`,
load the battle, verify the in-memory 1500 battle-size override is logged,
collect the mission snapshot, then end/leave the
battle so the probe rolls back. The probe also has in-process install/rollback
self-tests before its final install.

## Read-only baseline inventory

```powershell
./tools/native-spike/analysis/collect_baseline.ps1
```

This writes `evidence/baseline-manifest.json` with the launcher's selected
modules, real manifest versions, `SubModule.xml` hashes and all
`bin\Win64_Shipping_Client\*.dll` hashes, plus the three key game binaries.
It never writes into the game directory or launcher config.

## Evidence to read

- `evidence/baseline-manifest.json` — locked installation and module hashes.
- `evidence/tool-versions.txt` — decompiler/compiler provenance.
- `docs/superpowers/evidence/free-battle-size/raw/` — approved live-run logs,
  manifests and post-run hashes (only when the live gate was actually run).
- `docs/superpowers/evidence/free-battle-size/01-native-feasibility.md` —
  gate decision and the four hard criteria with exact evidence references.

## Key log events

`HASH_CHECK`, `ORIGINAL_READBACK`, `INSTALL_SELFTEST`, `ROLLBACK_SELFTEST`,
`INSTALL_FINAL`, `BASELINE_ONLY` / `SMOKE_READY` / `REQUEST_READY`,
`REQUEST_OVERRIDE`, `MISSION_INIT`, `MISSION_INIT_STATE`, `MISSION_TICK`,
`AGENT_CREATED`, `AGENT_BUILT`, `MISSION_FINISH`.

Do not claim a gate criterion passed unless the corresponding raw log and
post-run hash manifest exist and show it.
