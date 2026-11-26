# Docker installer agent guide

This repository has one executable, `install.sh`. It installs Docker online, prepares an airgap bundle on a connected host, or installs a bundle on an offline host.

## Sources of truth

| Question | Read first |
| --- | --- |
| Which command, flags, or defaults apply? | [install.sh](install.sh). Read `usage`, then `run_online`, `run_prepare`, or `run_offline`. |
| What values match the target OS? | The [target table](README.md#target-operating-systems). Check `package_family` and `run_prepare` in the script for aliases and output naming. |
| Where does the repo test installation? | The `distros` matrix in [test-install.yml](.github/workflows/test-install.yml). Check the run for the relevant commit before reporting a pass. |
| Which prebuilt bundle can I download? | The `build` matrix in [release.yml](.github/workflows/release.yml) describes planned targets. Check the published assets for the requested tag. |
| Does Docker offer the packages? | The package index selected by `run_prepare`. Use Docker's installation docs when the question is about current upstream support. |

## Answer a usage request

1. Identify the mode. Use `./install.sh [online]` for online installation, `./install.sh prepare` to create a bundle, and `./install.sh offline <bundle-directory>` to install one. `--version` and `--upgrade` apply to online mode.
2. For a named bundle target, give a command with `--os`, `--os-version`, and `--arch`. Use the DEB codename or RPM major version from the target table. Spell out any architecture assumption and avoid relying on defaults from the preparation host.
3. Match each claim to the evidence. `prepare --dry-run` checks package selection from the index. A successful `prepare` verifies bundle creation. An installation test verifies whether the bundle installs on the target. Legacy rows in the target table record package selection for the listed architecture only.
4. When explaining offline installation, tell the reader to transfer the generated directory and the script. Use the path printed by `prepare`. The target needs Bash 4.3+, systemd, root or sudo access, APT or DNF, and any required OS dependencies available locally. Bundles include Docker packages and checksums. Use the default checksum verification.

Return the command first, followed by where to run it and any relevant limits. State which checks actually ran. For a usage question, use help or a dry run when verification is needed. Run installs only when requested.

## Validate changes

For installer changes, run `bash -n install.sh` and `shellcheck install.sh`. For documentation changes, check flags against `./install.sh --help` on Bash 4.3+ and compare affected target rows with the workflow matrices.
