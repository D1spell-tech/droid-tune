# Architecture

## Project goals

Droid Tune is a local Android inspection and tuning utility. Its current design favours a small shell-based runtime, explicit package actions, local snapshots and a manual review step before device changes.

The project has two entry points:

- optimize.sh — primary Bash CLI for Termux, Linux and macOS.
- windows/optimize.cmd — Windows ADB implementation.

They share the package catalogue and snapshot file conventions, but are separate implementations. Changes to shared behaviour should be reflected in both.

## Runtime flow

```text
CLI arguments
    |
    v
Transport selection (ADB / Shizuku rish / root)
    |
    v
Read-only diagnostics
    |
    +---- diagnose --------------------> report and exit
    |
    v
Compatibility gate (apply only)
    |
    v
Snapshot original package / AppOps / settings state
    |
    v
Apply catalogue actions and selected settings
    |
    v
Summary + snapshot path + restore command
```

restore selects a previously created snapshot and uses the stored original values. It does not rerun the optimisation catalogue.

The assessment module reads only existing diagnostic files. It writes assessment.txt plus local history.csv and history_summary.txt; it never changes device state.

## Bash modules

| File | Responsibility |
|---|---|
| optimize.sh | Argument parsing, top-level workflow, summary and compatibility gate. |
| lib/common.sh | Logging, input validation, transport discovery, remote command execution and ADB device selection. |
| lib/diagnostics.sh | Read-only device properties, official-build markers, battery / CPU / memory / thermal / storage probes, package inventory and recommendations. |
| lib/assessment.sh | Data-coverage-aware heuristic assessment and local history statistics built only from available diagnostic fields. |
| lib/actions.sh | Critical-package guard, catalogue parsing, package actions, background AppOps and optional tweaks. |
| lib/snapshot.sh | Snapshot creation, original-state capture and rollback. |

## Windows entry point

windows/optimize.cmd implements the ADB route for Windows. It reads the same registry/packages.tsv, captures the diagnostic source files and calls windows/diagnostics.ps1 to produce assessment.txt and local history statistics. It offers diagnose, apply, restore and --dry-run.

The CMD script is not a wrapper around Bash. It is a second implementation, so parity must be verified explicitly. Options implemented only by Bash are identified in the README.

## Data and generated files

- registry/packages.tsv is the runtime package catalogue.
- registry/xiaomi14t_hyperos3.json contains descriptive metadata for the named profile.
- diagnostics/ contains raw read-only measurements and assessment.txt. Unreadable vendor sysfs nodes remain unavailable.
- windows/diagnostics.ps1 mirrors the Bash assessment and history summary for the Windows entry point.
- docs/ASSESSMENT.md documents score weights, data coverage and interpretation limits.
- snapshots/ contains rollback data.

Generated diagnostics and snapshots are ignored by Git. They may contain device-specific information and should not be committed or shared without review.

## Reversibility boundary

The snapshot stores only the state the project explicitly captures: package installation / enabled state, recorded AppOps modes and selected settings. It is not a complete Android backup.

Cache trimming discards recreatable cache contents; package compilation changes generated optimisation artefacts. Neither is reconstructed by restore. Any new device mutation must be classified as reversible or non-reversible in the documentation and should capture its original value before changing it whenever restoration is technically possible.
