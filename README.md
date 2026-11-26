# Docker Installer for Linux

A single bash script (`install.sh`) to install the latest Docker Engine and Docker Compose on Linux servers, with three modes for online and airgapped deployments.

## Quick Start

**Online (requires internet)**

```bash
curl -fsSL https://raw.githubusercontent.com/ongtungduong/docker-installer/main/install.sh | bash
```

**Airgap**

1. On a connected Linux machine, run `./install.sh prepare`.
2. Transfer `install.sh` and the generated bundle directory to the target.
3. On the target, run `./install.sh offline <bundle-directory>`.

## Features

- **Online Installation (default)**: Installs Docker directly via the official APT or DNF repositories.
- **Prepare** downloads the five Docker packages concurrently and publishes the bundle once all files are ready. **Offline** installs those packages with repositories disabled.
- **GPG Verification**: Validates Docker's official GPG fingerprint (apt and dnf) and aborts on mismatch.
- **SHA256 Checksums**: Integrity checking for offline packages (required unless `--allow-unverified`).
- **Automated Testing**: CI matrix validates on 14 Linux distributions (plus arm64 coverage on Ubuntu 24.04 and Fedora 44).

## Prerequisites

- Root or sudo privileges for `online` and `offline`.
- `prepare` needs internet access, curl, GNU coreutils, and GnuPG for RPM bundles.
- Bash 4.3+ (standard on all supported distros)
- For `online`, remove any conflicting packages reported by the installer first. Use `--upgrade` for an existing Docker CE installation.
- For `offline`, install any required base OS dependencies on the target before running the script.

## Usage

### 1. Online Installation

Run `./install.sh` or `./install.sh online` to install from Docker's repository.

```bash
bash <(curl -sSL https://raw.githubusercontent.com/ongtungduong/docker-installer/main/install.sh)
```

#### Flags

| Flag | Description | Example |
| ---- | ----------- | ------- |
| `-y, --yes` | Accept package-manager prompts. This is the default. | `--yes` |
| `--version <ver>` | Pin `docker-ce` and `docker-ce-cli` to this package version. Use a value such as `5:29.8.2-1~ubuntu.24.04~noble` for APT or `29.8.2-1.el9` for DNF. | `--version 5:29.8.2-1~ubuntu.24.04~noble` |
| `--upgrade` | Upgrade Docker if already installed (instead of aborting). | `--upgrade` |
| `-h, --help` | Show help message. | `--help` |

#### Examples

```bash
# Non-interactive install (useful for scripts/CI)
bash <(curl -sSL https://raw.githubusercontent.com/ongtungduong/docker-installer/main/install.sh) --yes

# Install a specific Docker version
./install.sh --version 5:29.8.2-1~ubuntu.24.04~noble

# Upgrade existing Docker installation
./install.sh --upgrade --yes
```

#### Supported Distributions

| OS                  | Versions                                  | Architecture | Package Manager |
| ------------------- | ----------------------------------------- | ------------ | --------------- |
| **Ubuntu**          | 22.04 LTS, 24.04 LTS, 26.04 LTS, 26.10    | amd64, arm64 | apt             |
| **Debian**          | 12, 13                                   | amd64, arm64, armhf | apt         |
| **Raspberry Pi OS** | 11, 12 (32-bit armhf is deprecated by Docker; Engine v28 is the last supported major) | armhf | apt |
| **RHEL**            | 8, 9, 10                                  | x86_64, aarch64 | dnf            |
| **CentOS Stream**   | 9, 10                                     | x86_64, aarch64 | dnf            |
| **Fedora**          | 43, 44, 45                                  | x86_64, aarch64 | dnf            |

Docker also publishes s390x (Ubuntu, RHEL) and ppc64le (Ubuntu, Debian, Fedora, CentOS) packages; `prepare` passes these architectures through, but this repo's CI covers amd64 and arm64 only.

**Total CI coverage**: one job per distribution (14 + 2 arm64), each running a real end-to-end airgap install followed by an online install = 16 install jobs, plus a ShellCheck lint job.

### 2. Airgapped Installation (Offline)

#### Option A: Download a prebuilt bundle (easiest)

Each release ships a
`.tar.gz` per distro and architecture (amd64 + arm64), containing the
Docker packages, `checksums.sha256` (plus `docker.gpg` for RPM bundles), and `install.sh`. [GitHub Releases](https://github.com/ongtungduong/docker-installer/releases)

```bash
# On the offline server (example: Ubuntu 24.04 amd64)
tar -xzf docker-ubuntu-noble-amd64.tar.gz
cd docker-ubuntu-noble-amd64
sudo ./install.sh offline .
```

Verify a download against the release's `SHA256SUMS.txt` before transferring (see Security Notes).

#### Option B: Prepare packages yourself

#### Step 1: Prepare Packages

Run `prepare` on an internet-connected machine. It defaults to the host's OS, version, and architecture. When targeting a different OS, pass its version or codename explicitly.

```bash
# Auto-detect current OS and download packages
./install.sh prepare

# Or specify target OS, version, and architecture explicitly
./install.sh prepare --os ubuntu --os-version noble --arch amd64

# Preview what would be downloaded (dry-run)
./install.sh prepare --os fedora --os-version 44 --arch x86_64 --dry-run
```

The output directory is named like `docker-ubuntu-noble-amd64-20260322/`. If that path already exists, `prepare` exits with an error. Move it aside or run the command from a different working directory. The bundle contains these files.

- Five packages named `docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-buildx-plugin`, and `docker-compose-plugin`
- `checksums.sha256`, the integrity manifest for the packages and bundled key
- `docker.gpg` for RPM bundles, with its fingerprint verified during preparation

#### Step 2: Transfer to Offline Server

Copy `install.sh` and the prepared directory to the target server.

```bash
scp -r install.sh docker-ubuntu-noble-amd64-20260322/ user@offline-server:/tmp/
```

#### Step 3: Install on Offline Server

On the airgapped server, install any required base OS dependencies from local media or packages before running the installer.

```bash
/tmp/install.sh offline /tmp/docker-ubuntu-noble-amd64-20260322
```

The script performs these steps.

1. Verify SHA256 checksums against `checksums.sha256`. Use `--allow-unverified` to install without a manifest. A manifest that is present must pass validation. If the RPM bundle contains `docker.gpg`, the installer imports the key and verifies the RPMs.
2. Install the local `.deb` or `.rpm` packages with repositories disabled.
3. Enable Docker & containerd services to start on boot.
4. Add the invoking user to the docker group when the script is run as a non-root user.

#### Prepare and offline options

| Mode | Flag | Description | Example |
| ---- | ---- | ----------- | ------- |
| Prepare | `--os <os>` | Target OS. Use ubuntu, debian, raspbian, rhel, centos, or fedora. | `--os ubuntu` |
| Prepare | `--os-version <ver>` | Target codename for APT or major version for DNF. | `--os-version noble` |
| Prepare | `--arch <arch>` | Target architecture. Defaults to the host architecture. | `--arch amd64` |
| Prepare | `--dry-run` | Read the package index and list downloads without writing files. | `prepare --dry-run` |
| Offline | `--allow-unverified` | Allow a missing `checksums.sha256` for packages you verified separately. | `offline --allow-unverified <dir>` |
| Both | `-h, --help` | Show help. | `--help` |

#### Supported Architectures

| OS                  | Architectures                   |
| ------------------- | ------------------------------- |
| **Ubuntu**          | amd64 (x86_64), arm64 (aarch64), ppc64le, s390x |
| **Debian**          | amd64, arm64, armhf, ppc64le    |
| **Raspberry Pi OS** | armhf (32-bit ARM)              |
| **RHEL**            | x86_64, aarch64, s390x          |
| **CentOS Stream**   | x86_64, aarch64, ppc64le        |
| **Fedora**          | x86_64, aarch64, ppc64le        |

## Verification

After installation, verify Docker is working:

```bash
docker --version
docker compose version
```

On a connected host, run `docker run hello-world` to also test pulling and running an image. On an isolated host, use an image already available locally. Log out and back in to apply new docker group permissions.

## Security Notes

- **The docker group has root-equivalent privileges.** Members can mount the host filesystem into a container. The installer adds the invoking user when run as a non-root user and prints a warning.
- **Firewall bypass**: ports published by containers bypass `ufw`/`firewalld` rules. Docker supports only `iptables-nft` and `iptables-legacy` (rules created with native nft are unsupported). Restrict published ports via the `DOCKER-USER` chain.
- **Airgap authenticity**: DEB bundles carry checksums only (integrity, not authenticity); RPM bundles additionally carry the repo key and are signature-checked on install. Verify the downloaded bundle against the release `SHA256SUMS.txt`, and keep `--allow-unverified` for packages you vetted yourself.
- **Pin the installer when using `curl | bash`**: replace `main` in the URL with a release tag or commit SHA so the script cannot change under you.

## Documentation

For more information:
- **Project Overview & Requirements**: See `docs/project-overview-pdr.md`
- **System Architecture & Technical Deep Dive**: See `docs/system-architecture.md`
- **Code Standards & Contributing**: See `docs/code-standards.md`
- **Deployment & CI Testing**: See `docs/deployment-guide.md`
- **Project Roadmap**: See `docs/project-roadmap.md`

## Troubleshooting

| Issue | Solution |
| ----- | -------- |
| **"Docker is already installed" (online)** | Use `./install.sh online --upgrade` to update the existing installation. |
| **Permission denied on docker commands** | User not in docker group; log out and back in, or `newgrp docker` |
| **"gpg" missing** | Install GnuPG on the connected machine to prepare RPM bundles. Offline installation uses GnuPG when available to check the bundled RPM key fingerprint. |
| **"Conflicting packages found"** | Remove the listed packages (the message prints the command), then re-run; the installer never removes them automatically |
| **"checksums.sha256 not found" (airgap)** | Re-run `prepare` or use a release bundle; pass `--allow-unverified` only for packages you verified yourself |
| **Checksum mismatch (airgap)** | Download the release again or generate a fresh bundle with `prepare`. |
| **Offline APT/DNF install failed** | Check that the bundle matches the target OS and architecture. Install missing OS dependencies locally and retry. |
| **Failed to enable Docker and containerd** | Run on a Linux host with systemd. CI mocks service activation inside containers. |

## Disclaimer

This script uses official Docker endpoints and procedures. Always exercise caution when installing packages or executing scripts from the web. Use on untested operating systems at your own risk.

## License

See LICENSE file in repository.
