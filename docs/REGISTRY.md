# Package registry

## Runtime source

registry/packages.tsv is the runtime source consumed by both optimize.sh and windows/optimize.cmd.

Format:

```text
package.name|action|short description
```

Lines beginning with # and empty lines are ignored. Do not use | inside a description.

Allowed actions:

| Action | Meaning |
|---|---|
| safe_to_remove | Attempt pm uninstall -k --user 0; fallbacks may disable the package or restrict its background AppOps. |
| disable_only | Keep the package installed and disable it for Android user 0. |
| critical | Do not act on this package. The Bash and Windows implementations also maintain a hard-coded critical list. |

The hard-coded guard is an independent safety layer. When adding a critical package, update both lib/actions.sh:is_critical() and windows/optimize.cmd:ISCRIT.

## Profile metadata

registry/xiaomi14t_hyperos3.json is descriptive metadata for the current Xiaomi 14T / HyperOS 3 profile. The Bash and CMD runtime currently read packages.tsv, not JSON. The JSON file records the profile identity, package descriptions and aliases; it must not be presented as a second runtime source.

The aliases_in_tsv field documents aliases that exist in the TSV but are intentionally not duplicated in the JSON packages array. The top-level `uad_ng_reference` object records the pinned upstream commit, the UAD-ng removal label for each matched package identifier, and entries not present in that upstream snapshot. It is descriptive only: the current runtime does not parse those labels or enforce UAD-ng's Recommended / Advanced / Expert / Unsafe gates.

## Adding or changing an entry

1. Confirm the exact package name on a physical device.
2. Identify the owning feature and whether disabling / removing it breaks a feature that users may rely on.
3. Test the proposed action on the documented model and firmware build.
4. Record the original state and verify that the snapshot restore path works.
5. Update packages.tsv; update the profile JSON and aliases when applicable.
6. Run bash tests/run.sh and bash -n optimize.sh lib/*.sh tests/run.sh.
7. Update the README if compatibility, defaults or user-visible behaviour changes.

Do not infer safety from package names, forum lists or the fact that a package is absent on one model. Keep the catalogue conservative and prefer disable_only when reversibility or side effects are uncertain.
