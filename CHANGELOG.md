# Changelog

Notable project changes are recorded here.

## Unreleased

- Added bilingual project documentation and separate architecture, registry, contribution, support and security guidance.
- Added offline regression tests and GitHub Actions checks for Bash and the Windows command-line entry point.
- Fixed snapshot handling so the first recorded AppOps / settings value is retained and restore does not overwrite it with default.
- Made snapshot directory names collision-resistant.
- Made ADB serial selection apply to the connection-state check.
- Added a compatibility gate for apply operations on Xiaomi / Redmi / POCO with HyperOS 3 and Android 16.
- Made Private DNS opt-in instead of changing it automatically.
- Fixed Windows ADB discovery when adb.exe is present in the repository's platform-tools directory.
