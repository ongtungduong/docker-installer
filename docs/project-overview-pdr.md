# Docker Installer — Project Overview & PDR

## Project Purpose

Provide fast, reliable shell-script tooling to install Docker Engine and dependencies on Linux servers in two deployment scenarios:
- **Online environments**: Direct installation via official Docker repositories
- **Airgap/offline environments**: Package preparation on internet-connected machines, then offline installation on isolated systems

## Goals

1. **Simplify Docker setup** — Single command to install, no manual repository configuration or GPG key steps
2. **Support standard Linux distributions** — Cover 14 distro versions in CI across APT and DNF
3. **Secure by default** — GPG fingerprint verification, SHA256 checksum validation in offline mode
4. **Self-service deployment** — No custom packaging, artifact hosting, or infrastructure beyond GitHub
5. **Automate testing** — Run offline and online installations in every CI distro job

## Non-Goals

- Kubernetes cluster provisioning or orchestration
- Docker daemon configuration tuning (users adjust `/etc/docker/daemon.json` if needed)
- Network access for airgap-prepared systems during installation (assumption: transferring packages is user's responsibility)
- Support for ancient distro versions (dropped Ubuntu <22.04, RHEL <8, etc.)

## Target Users

- **DevOps/SRE teams** automating server provisioning in cloud environments
- **Infrastructure engineers** setting up isolated/airgap networks in regulated environments
- **Developers** rapidly spinning up Docker-enabled VMs for testing
- **CI/CD platforms** bootstrapping Docker before running containerized workloads

## Success Criteria

| Criterion | Measure |
|-----------|---------|
| Installation speed | <90 seconds on modern hardware |
| Script structure | One readable script with a dedicated function for each mode |
| GPG/checksum verification | Reject a mismatched fingerprint when checked and reject any checksum mismatch |
| Distro support | All 16 install jobs pass before merge, covering 14 distro versions and two additional arm64 jobs |
| Error recovery | Cleanup traps remove temporary artifacts and repository files created by failed installations |
| User experience | One command for online installation. For airgap, prepare a bundle, transfer it with the installer, then run offline installation. |

## Architecture Overview

### Single-Script, Multi-Mode Model

**`install.sh`**

- Unified installer supporting both online and offline deployment
- **Online mode** (default): Uses official Docker repositories, detects OS (`/etc/os-release`), selects apt or dnf, adds Docker GPG key, configures repository, installs packages, manages systemd services and user group permissions. Supports `--yes`, `--version`, `--upgrade` flags.
- **Prepare** (`prepare`): Detects or accepts the target OS, version, and architecture. Downloads packages concurrently and publishes a checksummed bundle.
- **Offline** (`offline <dir>`): Verifies and installs local packages using APT or DNF with repositories disabled. Required OS dependencies must already be installed.
- **Preview** (`prepare --dry-run`): Reads the repository index and lists selected files without writing a bundle.

### Package List

The installer uses five Docker packages.

- `docker-ce` — Docker Engine
- `docker-ce-cli` — Docker CLI
- `containerd.io` — Container runtime
- `docker-buildx-plugin` — BuildKit plugin
- `docker-compose-plugin` — Docker Compose v2

### Security Model

| Component | Mechanism |
|-----------|-----------|
| **apt** | GPG key verification using Docker's official fingerprint `9DC8 5822 9FC7 DD38 854A E2D8 8D81 803C 0EBF CD88` |
| **dnf** | RPM key downloaded and verified against `060A 61C5 1B55 8A7F 742B 77AA C52F EB6B 621E 9F35` (dies on mismatch), then `rpm --import` |
| **Airgap** | Preparation writes SHA256 checksums. `--allow-unverified` permits installation when the manifest is absent. RPM bundles also include a fingerprint-verified `docker.gpg`. |

## Supported Platforms

### APT (Debian-based)

| Distribution | Versions | Arch |
|---|---|---|
| Ubuntu | 22.04 LTS, 24.04 LTS, 26.04 LTS, 26.10 | amd64, arm64 |
| Debian | 12 (Bookworm), 13 (Trixie) | amd64, armhf, arm64 |
| Raspberry Pi OS | 11, 12 (32-bit armhf deprecated by Docker; v28 is the last supported major) | armhf |

### DNF (Red Hat-based)

| Distribution | Versions | Arch |
|---|---|---|
| RHEL | 8, 9, 10 | x86_64, aarch64 |
| CentOS Stream | 9, 10 | x86_64, aarch64 |
| Fedora | 43, 44, 45 | x86_64, aarch64 |

**Total: 14 distros + 2 arm64 = 16 CI install jobs (each runs airgap then online install)** (plus a ShellCheck lint job). Docker also lists s390x and ppc64le for some distros; the script passes these through in `prepare`, CI covers amd64/arm64 only.

## Failure Modes & Recovery

| Mode | Cause | Recovery |
|---|---|---|
| **GPG verification fails** | Fingerprint mismatch | The script exits. Its cleanup trap removes temporary artifacts and any online repository files created by this run. |
| **Package download fails** | Network issue or distro/arch mismatch | Prepare reports failed downloads and discards its temporary files before exiting |
| **Checksum mismatch** | Corrupted/tampered package | Install mode dies; checksums.sha256 prevents accidental installation |
| **Offline APT/DNF fails** | Missing OS dependencies, wrong architecture, or package conflict | Resolve the reported dependencies or use the bundle for the correct target |
| **systemctl enable fails** | systemd is unavailable or a service fails to start | The script exits with an error. Inspect systemd before retrying on the target. |

## Release Process

1. Edit `install.sh` locally
2. Run through full CI matrix on PR (`test-install.yml`, 16 install jobs)
3. All jobs pass → merge to main
4. Rolling installs: users curl `install.sh` directly from `main`
5. Tagged installs (optional): pushing a `v*` tag runs `release.yml`, which
   builds 28 airgap bundles (14 distros × amd64/arm64) and publishes them as
   GitHub Release assets with `SHA256SUMS.txt`

## Future Roadmap

### Potential Enhancements

- **zypper support** — SUSE Linux Enterprise, openSUSE (low priority, small user base)
- **Arch support** — Pacman package manager
- **ARM detection** — Better automatic architecture mapping for edge devices
- **Docker version pinning in airgap** — Allow `prepare --version X.Y.Z` to lock specific releases
- **Systemd socket activation** — Configure Docker to start on-demand
- **Audit logging** — Log installation decisions and commands to syslog

### Known Limitations

- Airgap prepare requires internet access; no mirror support
- Airgap DEB bundles provide integrity (checksums) but not authenticity; verify the release `SHA256SUMS.txt`
- Configure custom Docker daemon settings in `/etc/docker/daemon.json`
- No automatic Docker storage driver selection for exotic setups (LVM, ZFS, etc.)
