# Droid Tune

[Russian documentation](README.ru.md)

[![CI](https://img.shields.io/github/actions/workflow/status/D1spell-tech/droid-tune/ci.yml?branch=main&label=CI)](https://github.com/D1spell-tech/droid-tune/actions/workflows/ci.yml) [![License](https://img.shields.io/github/license/D1spell-tech/droid-tune)](LICENSE) [![Android](https://img.shields.io/badge/Android-Termux-3DDC84?logo=android&logoColor=white)](https://termux.dev/) [![Bash](https://img.shields.io/badge/Bash-CLI-4EAA25?logo=gnubash&logoColor=white)](https://www.gnu.org/software/bash/) [![Windows](https://img.shields.io/badge/Windows-CMD-0078D4?logo=windows&logoColor=white)](https://learn.microsoft.com/windows-server/administration/windows-commands/windows-commands) [![Profile](https://img.shields.io/badge/profile-Xiaomi%2014T%20%7C%20HyperOS%203%20%7C%20Android%2016-FF6900)](registry/xiaomi14t_hyperos3.json)

Droid Tune is an experimental Android diagnostics and tuning toolkit focused on Xiaomi devices running HyperOS. The primary engine is Bash; Windows has a separate CMD entry point. Device access is provided through ADB, Shizuku (rish) or root.

> **Current profile target:** Xiaomi 14T (degas), HyperOS 3, Android 16. The package catalogue has not been validated as a universal Xiaomi / Redmi / POCO debloat list.

## Current features

- Read-only diagnostics for battery state and estimated drain, RAM and memory pressure, CPU load and top processes, wakelocks, job quotas, thermal status / exposed sensors, storage fullness and available eMMC / UFS health descriptors.
- Package recommendations based on a curated TSV catalogue.
- Package actions (safe_to_remove, disable_only, critical) with an additional hard-coded critical-package guard.
- Local snapshots of package state, original AppOps modes and selected settings before changes.
- Restore from a chosen snapshot.
- Read-back verification after package, AppOps and settings changes; unconfirmed operations are reported as failures.
- Restore verifies the resulting package, AppOps and settings state and returns a non-zero exit code if restoration is incomplete.
- Dry-run mode and optional Private DNS, disabling mobile-data-always-on, dex compilation and overlay settings.

Droid Tune does **not** flash firmware, unlock the bootloader, write partitions or use Fastboot.

## Compatibility

| Environment | Entry point | Access |
|---|---|---|
| Android / Termux | optimize.sh | Shizuku (rish) or root |
| Linux / macOS | optimize.sh | ADB |
| Windows | windows/optimize.cmd | ADB |

A real apply is gated to Xiaomi 14T (degas), Android 16 and HyperOS 3 with official-build markers: Xiaomi brand/fingerprint, user build, release-keys and green Verified Boot. The version is labelled HyperOS only when these markers pass. These local properties are a cautious compatibility signal, not remote cryptographic attestation from Xiaomi. Other Xiaomi / Redmi / POCO models are not implicitly supported by this package list. --allow-unsupported-device bypasses the gate; use it only after reviewing every package action for that model and ROM. Diagnose remains read-only on unrecognised devices.

## Quick start

Clone the repository and enter its directory before following the platform-specific instructions:

```sh
git clone https://github.com/D1spell-tech/droid-tune.git
cd droid-tune
```

### Termux + Shizuku

1. Install required command-line tools:

   ```sh
   pkg update && pkg install -y git bash coreutils grep sed gawk
   ```

2. Enable Wireless debugging, start Shizuku and grant Termux access.
3. Run a read-only diagnosis and preview:

   ```sh
   chmod +x optimize.sh
   ./optimize.sh diagnose
   ./optimize.sh apply --dry-run
   ```

4. Review the report and proposed package actions. Run a real apply only when you understand the changes:

   ```sh
   ./optimize.sh apply
   ```

The script looks for rish in PATH, ~/rish, ~/bin/rish and $PREFIX/bin/rish. If needed, obtain it from the official [Shizuku rish directory](https://github.com/RikkaApps/Shizuku/tree/master/rish), not from third-party mirrors.

### Root

```sh
chmod +x optimize.sh
./optimize.sh diagnose
./optimize.sh apply --dry-run
./optimize.sh apply
```

### Linux / macOS with ADB

Install Android Platform Tools, enable USB debugging and accept the device RSA prompt:

```sh
./optimize.sh diagnose
./optimize.sh apply --dry-run
./optimize.sh apply --serial=DEVICE_SERIAL
```

ADB_SERIAL can be used instead of --serial. The connection check uses the selected serial too.

### Windows with ADB

Add adb.exe to PATH, or place it in platform-tools under the repository root:

```bat
windows\optimize.cmd diagnose
windows\optimize.cmd apply --dry-run
windows\optimize.cmd apply
windows\optimize.cmd restore snapshots\SNAPSHOT_ID
```

Set ADB_SERIAL to select a device. Windows currently supports the ADB workflow, --dry-run, --dns HOST, --trim-caches, --disable-mobile-data-always-on and --allow-unsupported-device. Bash-only options --compile and --force-overlay-disable are not available in CMD. The app freezer is probed read-only and is not enabled automatically.

## Commands and options

| Command / option | Behaviour |
|---|---|
| diagnose | Read-only inspection and package recommendations; default command. |
| apply | Snapshot, package actions, selected AppOps restrictions and settings changes. |
| restore SNAPSHOT_DIR | Restore recorded package states, AppOps modes and settings. |
| --dry-run | Preview without changing the device. Local diagnostic and snapshot files may still be written. |
| --mode | Force the Bash transport (adb, shizuku or root). |
| --serial=SERIAL | Select the ADB device. |
| --dns | Set Android Private DNS (Bash: --dns=HOST; Windows: --dns HOST). Omitted by default; current DNS is left unchanged. |
| --disable-mobile-data-always-on | Set `global mobile_data_always_on=0`. This does not disable cellular data, but may slow the handover from Wi-Fi to mobile data. Opt-in; unchanged by default. |
| --allow-unsupported-device | Bypass the current Xiaomi 14T compatibility gate. This does not make the Xiaomi package list universal; it still runs the same profile and requires manual review. |
| --compile | Run cmd package compile -m speed-profile -a (Bash only; may take time and increase device temperature). |
| --force-overlay-disable | Set disable_hw_overlay=1 (Bash only; opt-in). |
| --trim-caches | Explicitly request pm trim-caches; disabled by default because caches are recreated and may make first launches slower. |
| NO_COLOR=1 | Disable coloured output. |

## Diagnostic reports

Both entry points write raw, read-only measurements under `diagnostics/`. Windows prints a compact colour-coded console summary; the full assessment and history stay in `assessment.txt`, `history_summary.txt` and `history.csv`. Raw process / CPU data is kept in separate diagnostic files instead of being dumped into the console. Start with `assessment.txt`, then inspect the source files as needed:

- `battery.txt`, `battery_sysfs.txt`, `battery_drain.txt` — charge level, temperature, Android health/status, readable cycle / full-charge capacity fields, and Android's estimated power-use breakdown.
- `meminfo.txt`, `pressure_memory.txt` — RAM totals and Linux memory-pressure stall information (PSI), when exposed by the build.
- `cpu_summary.txt`, `cpuinfo.txt`, `top.txt`, `processes.txt` — load average, logical core count, CPU-consuming processes and a process snapshot.
- `thermalservice.txt`, `thermal_zones.txt` — Android thermal status and sensor readings exposed by the kernel / thermal service.
- `storage.txt`, `storage_health.txt` — data partition usage and any readable eMMC / UFS lifetime descriptors.
- Existing power and background-activity reports include `wakelocks.txt`, `jobscheduler_quota.txt` and `activity_processes.txt`.
- `history.csv` and `history_summary.txt` accumulate repeated snapshots and show observation count plus mean / minimum / maximum.

The overall condition score in `assessment.txt` is a transparent heuristic over the metrics that were actually readable. Its data-coverage value is essential: unavailable sensors or sysfs fields are excluded rather than treated as zero. It is not a percentage of how "optimized" the phone is, a hardware-health certification, or a before/after benchmark. Process count and RAM occupancy alone are not considered problems. See [docs/ASSESSMENT.md](docs/ASSESSMENT.md) for weights, thresholds and limitations.

ADB / Shizuku may not be allowed to read battery capacity, cycle count, thermal zones or storage-health descriptors on every firmware. Such fields are explicitly shown as unavailable; root may expose more, but availability is device- and kernel-dependent. The diagnostic command does not change settings or kill processes.

## Important limitations

- registry/packages.tsv is the runtime catalogue used by Bash and CMD. A package name match does not make an action safe on every ROM.
- registry/xiaomi14t_hyperos3.json stores descriptive profile metadata; the scripts read the TSV, not JSON. See [docs/REGISTRY.md](docs/REGISTRY.md).
- A snapshot is not a full device backup and cannot restore user data.
- pm trim-caches is opt-in (--trim-caches); it clears recreatable app caches, which the snapshot cannot restore.
- The current CMD/Bash packages.tsv profile is still Xiaomi 14T-specific. --allow-unsupported-device bypasses the gate but does not select a safe profile for another OEM.
- No CPU/GPU frequency, governor, scheduler or thermal-limit changes are applied. The app-freezer state is only probed; it is not changed automatically.
- Optional package compilation changes generated optimisation artefacts and is not undone by restore.
- The diagnostic score is an inspection aid, not proof of optimization or a before/after benchmark. Successful execution does not prove that battery life or performance improved.
- After applying changes, reboot and verify calls, SMS, mobile data, Wi-Fi, Bluetooth, NFC, notifications, camera, banking apps and Xiaomi-specific features you rely on.

When unsure, run diagnose, inspect diagnostics/recommendations.txt, then use apply --dry-run. Do not apply a change merely because a package appears in the catalogue.

## Repository layout

```text
.github/workflows/ci.yml   CI checks
docs/                     Architecture, registry and assessment documentation
diagnostics/              Generated local reports (ignored)
lib/                      Bash modules, including read-only assessment
registry/                 Runtime TSV catalogue and profile metadata
snapshots/                Local rollback data (ignored)
tests/                    Offline regression tests
windows/                  Windows ADB entry point and diagnostics.ps1
optimize.sh               Bash CLI entry point
README.md / README.ru.md  Project documentation
```

## Development

Requirements for offline checks: Bash and jq.

```sh
bash -n optimize.sh lib/*.sh tests/run.sh
bash tests/run.sh
```

When available, also run:

```sh
shellcheck --severity=error optimize.sh lib/*.sh tests/run.sh
```

See [CONTRIBUTING.md](CONTRIBUTING.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/REGISTRY.md](docs/REGISTRY.md), [docs/ASSESSMENT.md](docs/ASSESSMENT.md) and [SUPPORT.md](SUPPORT.md).

## Roadmap

Planned, not yet implemented:

- Additional device-specific profiles with explicit compatibility and risk metadata.
- Repeatable before/after measurements for selected metrics.
- Deeper battery, thermal and storage diagnostics where reliable device data is available.
- Structured reports and broader regression coverage for both entry points.

## Support development

See [FUNDING.md](FUNDING.md) for cryptocurrency contribution addresses and transfer information.

## Credits

The project is independently implemented. Its diagnostic-and-remediation direction was inspired by [android-doctor](https://github.com/knowamit/android-doctor).

The curated package catalogue was cross-checked against the package dataset from [Universal Android Debloater Next Generation (UAD-ng)](https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation), specifically [`resources/assets/uad_lists.json`](https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation/blob/61fda8ba7b07aff0fb1351e705455ae3961fb868/resources/assets/uad_lists.json) at pinned commit [`61fda8b`](https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation/commit/61fda8ba7b07aff0fb1351e705455ae3961fb868) (2026-11-21). At that revision, 21 of the 28 package identifiers in the current Droid Tune TSV are present in the upstream dataset; the remaining entries are profile-specific additions or aliases not found in that snapshot. UAD-ng is a reference for package data, not a runtime dependency, and Droid Tune does not ship the UAD-ng application.

**Important distinction:** UAD-ng's upstream removal labels (`Recommended`, `Advanced`, `Expert`, `Unsafe`) are not the same as Droid Tune's local actions (`safe_to_remove`, `disable_only`, `critical`). The local actions and critical-package guard are Droid Tune policy; a label from UAD-ng is not an instruction to remove a package on this device. The upstream repository declares GPL-3.0; its license text is preserved in [`licenses/UAD-NG-GPL-3.0.txt`](licenses/UAD-NG-GPL-3.0.txt).

## License

Droid Tune's own code is licensed under the GNU General Public License v3.0 only (`GPL-3.0-only`). See [LICENSE](LICENSE). The upstream UAD-ng dataset is also distributed under GPL-3.0; its original license text is preserved separately in [licenses/UAD-NG-GPL-3.0.txt](licenses/UAD-NG-GPL-3.0.txt).

## Disclaimer

Device behaviour differs by model, region, carrier and firmware build. Changes can disable features you rely on. Back up important data first and use only actions whose consequences you understand. Provided without warranty.
