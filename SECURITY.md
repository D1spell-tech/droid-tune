# Security policy

## Reporting a vulnerability

Do not publish an unpatched security issue, exploit details or sensitive device output in a public issue. Use GitHub's private vulnerability reporting feature for this repository when it is enabled. If private reporting is unavailable, contact the repository maintainer through GitHub and request a private disclosure channel.

## Sensitive information

Diagnostic output and snapshots may reveal device model, software build, installed packages, system configuration and identifiers. Review files before sharing them.

Never commit or publish:

- ADB private keys, Shizuku pairing data or root credentials.
- Device backups, personal files or application data.
- Unredacted device serials, IP / MAC addresses or other personal identifiers.

## Scope

Droid Tune is a local device-management utility. A successful diagnostic or rollback run is not a security audit and does not guarantee that the device is safe or correctly configured.
