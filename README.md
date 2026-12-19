# Droid Tune

[Russian documentation](README.ru.md)

Droid Tune is an experimental Android diagnostics and tuning toolkit focused on Xiaomi devices running HyperOS. The primary engine is Bash; Windows has a separate CMD entry point. Device access is provided through ADB, Shizuku (rish) or root.

> **Current profile target:** Xiaomi 14T (degas), HyperOS 3, Android 16. The package catalogue has not been validated as a universal Xiaomi / Redmi / POCO debloat list.

## Current features

- Read-only collection of device properties, Android version, memory and storage information, installed packages, selected process / power diagnostics and system settings.
- Package recommendations based on a curated TSV catalogue.
- Package actions (safe_to_remove, disable_only, critical) with an additional hard-coded critical-package guard.
- Local snapshots of package state, original AppOps modes and selected settings before changes.
- Restore from a chosen snapshot.
- Dry-run mode and optional Private DNS, dex compilation and overlay settings.

Droid Tune does **not** flash firmware, unlock the bootloader, write partitions or use Fastboot.

## Compatibility

| Environment | Entry point | Access |
|---|---|---|
| Android / Termux | optimize.sh | Shizuku (rish) or root |
| Linux / macOS | optimize.sh | ADB |
| Windows | windows/optimize.cmd | ADB |

A real apply is gated to the exact profile target: Xiaomi 14T (degas), HyperOS 3 and Android 16. Other Xiaomi / Redmi / POCO models are not implicitly supported by this package list. The option --allow-unsupported-device bypasses the gate; use it only after checking every proposed package action for that model and ROM. Diagnose remains read-only and can inspect an unrecognised device.

## Quick start

### Termux + Shizuku

1. Install required command-line tools:

   ```sh
   pkg update && pkg install -y bash coreutils grep sed gawk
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

Set ADB_SERIAL to select a device. Windows currently supports the ADB workflow, --dry-run, --dns HOST and --allow-unsupported-device. Bash-only options --compile and --force-overlay-disable are not available in CMD.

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
| --allow-unsupported-device | Bypass the Xiaomi / HyperOS / Android compatibility gate. |
| --compile | Run cmd package compile -m speed-profile -a (Bash only; may take time and increase device temperature). |
| --force-overlay-disable | Set disable_hw_overlay=1 (Bash only; opt-in). |
| NO_COLOR=1 | Disable coloured output. |

## Important limitations

- registry/packages.tsv is the runtime catalogue used by Bash and CMD. A package name match does not make an action safe on every ROM.
- registry/xiaomi14t_hyperos3.json stores descriptive profile metadata; the scripts read the TSV, not JSON. See [docs/REGISTRY.md](docs/REGISTRY.md).
- A snapshot is not a full device backup and cannot restore user data.
- pm trim-caches clears recreatable app caches. The snapshot cannot restore their contents.
- Optional package compilation changes generated optimisation artefacts and is not undone by restore.
- The current diagnostic report is an inspection aid, not a hardware-health score or a before/after benchmark. Successful execution does not prove that battery life or performance improved.
- After applying changes, reboot and verify calls, SMS, mobile data, Wi-Fi, Bluetooth, NFC, notifications, camera, banking apps and Xiaomi-specific features you rely on.

When unsure, run diagnose, inspect diagnostics/recommendations.txt, then use apply --dry-run. Do not apply a change merely because a package appears in the catalogue.

## Repository layout

```text
.github/workflows/ci.yml   CI checks
docs/                     Architecture and registry documentation
diagnostics/              Generated local reports (ignored)
lib/                      Bash modules
registry/                 Runtime TSV catalogue and profile metadata
snapshots/                Local rollback data (ignored)
tests/                    Offline regression tests
windows/                  Windows ADB entry point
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

See [CONTRIBUTING.md](CONTRIBUTING.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/REGISTRY.md](docs/REGISTRY.md) and [SUPPORT.md](SUPPORT.md).

## Roadmap

Planned, not yet implemented:

- Additional device-specific profiles with explicit compatibility and risk metadata.
- Repeatable before/after measurements for selected metrics.
- Deeper battery, thermal and storage diagnostics where reliable device data is available.
- Structured reports and broader regression coverage for both entry points.

## Support development

See [FUNDING.md](FUNDING.md) for cryptocurrency contribution addresses and transfer information.

## Credits

The project is independently implemented. Its diagnostic-and-remediation direction was inspired by [android-doctor](https://github.com/knowamit/android-doctor). Droid Tune uses its own Bash / CMD implementation, package catalogue, safety rules and snapshot format.

## License

MIT. See [LICENSE](LICENSE).

## Disclaimer

Device behaviour differs by model, region, carrier and firmware build. Changes can disable features you rely on. Back up important data first and use only actions whose consequences you understand. Provided without warranty.
