# Changelog

Notable project changes are recorded here.

## Unreleased

- Added bilingual project documentation and separate architecture, registry, contribution, support and security guidance.
- Added offline regression tests and GitHub Actions checks for Bash and the Windows command-line entry point.
- Fixed snapshot handling so the first recorded AppOps / settings value is retained and restore does not overwrite it with default.
- Made snapshot directory names collision-resistant.
- Made ADB serial selection apply to the connection-state check.
- Added a compatibility gate for apply operations limited to the Xiaomi 14T (degas) / HyperOS 3 / Android 16 profile.
- Made Private DNS opt-in instead of changing it automatically.
- Fixed Windows ADB discovery when adb.exe is present in the repository's platform-tools directory.
- Expanded read-only diagnostics for battery, CPU/processes, RAM pressure, thermal sensors and storage health.
- Added a coverage-aware current-state heuristic report; it never treats unreadable metrics as failures and does not claim a before/after performance gain.
- Restricted the HyperOS label and default apply profile to Xiaomi builds with production / release-key / Verified Boot markers.
- Reworked the Windows compatibility gate to avoid CMD block parsing errors and to recognise the Xiaomi 14T market name when the product model is a numeric code.
- Added named thermal-sensor readings where the kernel or Android thermal service exposes them, plus top CPU-consumer snapshots and readable storage-health descriptors.
- Shortened the Windows console output to a colour-coded summary; detailed process data and history remain in diagnostic files.
- Added a thermalservice fallback for live sensor readings when kernel thermal sysfs is not readable, and corrected the zero-match package-catalogue count.
- Documented and pinned the UAD-ng package-list reference and preserved its GPL-3.0 license text separately from Droid Tune's MIT license.
- Added docs/ASSESSMENT.md describing the heuristic score, coverage and local history limitations.
