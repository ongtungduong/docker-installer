# System Architecture

## Mode routing

`main` dispatches on the first argument. Help and mode-specific option validation run before installation or downloads.

| Command | Entry point | Flow |
| --- | --- | --- |
| `./install.sh [online]` | `run_online` | Configure Docker's repository, install with APT or DNF, then enable services |
| `./install.sh prepare` | `run_prepare` | Resolve the target, select and download packages, then publish a checksummed bundle |
| `./install.sh offline <directory>` | `run_offline` | Verify the bundle, install with repositories disabled, then enable services |

## Online

The installer reads `/etc/os-release` and checks for conflicting packages. `--upgrade` allows an existing Docker installation. `--version` pins `docker-ce` and `docker-ce-cli` using APT's `=` or DNF's `-` package syntax.

APT uses a DEB822 source on Ubuntu and Debian and a legacy source on Raspberry Pi OS. DNF uses the distro's config-manager syntax. Both paths verify the repository key against Docker's expected fingerprint. On package installation failure, the exit trap removes repository files created by this run and the temporary key.

## Prepare

The target can be supplied with `--os`, `--os-version`, and `--arch`. The host provides defaults. A different target OS requires its own codename or version. Architecture aliases map to the repository's DEB or RPM naming.

The installer reads the Docker stable index once and sorts matching package filenames by version. `--dry-run` lists the selected files without creating a directory. Normal preparation downloads the five Docker packages concurrently to a private temporary directory. For RPM it verifies and adds `docker.gpg`. It writes `checksums.sha256` before atomically publishing the bundle. If the destination already exists, the installer reports an error and preserves the existing bundle.

## Offline

The bundle contains one package format. The installer checks that each package has a manifest entry and verifies the listed files with SHA256. `--allow-unverified` permits a missing manifest. A present manifest must pass validation.

APT installs local DEB files with its repository sources disabled. DNF installs local RPM files with all repositories disabled and cache-only mode enabled. If the bundle includes an RPM key, the installer checks its fingerprint when GnuPG is available, imports the key, and verifies the RPMs. Install required base OS dependencies on the target before running the script.

Both installation modes enable Docker and containerd with systemd. When invoked by a non-root user, the script uses sudo and adds that user to the docker group.

## CI Test Matrix

**File**: `.github/workflows/test-install.yml`

| Stage | Count | Coverage |
|-------|-------|----------|
| **lint** (ShellCheck) | 1 | `install.sh` |
| **distros** (airgap prepare + offline install, then online install) | 16 | 14 distros + arm64 on Ubuntu 24.04 and Fedora 44 (`ubuntu-24.04-arm` runner) |
| **Total install jobs** | 16 | one job per OS |

Each `distros` job starts in a fresh container and tests offline installation before configuring the Docker repository for the online test.

1. Install curl and either ca-certificates (APT) or gnupg2 (DNF)
2. Download script from current commit
3. (RHEL 10 only) enable CentOS Stream 10 base repos so UBI can resolve Docker's runtime deps
4. Mock systemctl (containers don't have it)
5. Run full prepare: `install.sh prepare --os … --os-version … --arch …`
6. Install the local packages' base OS dependencies, confirm Docker is absent, then run `install.sh offline "$bundle"` and verify `docker --version` and `docker compose version`
7. Remove docker-ce packages (script refuses to install over existing Docker)
8. Run `install.sh --yes` (online mode), verify again

Cleanup and the online install run even if the offline steps failed (`if: !cancelled()`). The workflow can report the outcome of both modes in one run.

**Fail-fast**: false (all jobs run even if one fails, to expose all distro issues)
