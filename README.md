# Docker Installer for Linux

Install Docker Engine, Buildx, and Compose from Docker's official repositories or from a local bundle.

Repository navigation and verification rules for agents are in [AGENTS.md](AGENTS.md).

## Target operating systems

Use these values with `prepare`. Add `--dry-run` to check package selection for a target.

| Target OS | `--os` | `--os-version` | `--arch` | Notes |
| --- | --- | --- | --- | --- |
| Ubuntu | `ubuntu` | `jammy` (22.04), `noble` (24.04), `resolute` (26.04), `stonking` (26.10) | `amd64`, `arm64` | DEB |
| Debian | `debian` | `bookworm` (12), `trixie` (13) | `amd64`, `arm64` | DEB |
| Raspberry Pi OS (32-bit) | `raspbian` | Target release codename | `armhf` | DEB. Check availability with `--dry-run`. |
| Fedora | `fedora` | `43`, `44`, `45` | `x86_64`, `aarch64` | RPM |
| CentOS Stream | `centos` | `9`, `10` | `x86_64`, `aarch64` | RPM |
| RHEL | `rhel` | `8`, `9`, `10` | `x86_64`, `aarch64` | RPM |
| Ubuntu (legacy) | `ubuntu` | `bionic` (18.04), `focal` (20.04) | `amd64` | DEB |
| Debian (legacy) | `debian` | `buster` (10), `bullseye` (11) | `amd64` | DEB |
| Fedora (legacy) | `fedora` | `42` | `x86_64` | RPM |
| CentOS Linux / CentOS Stream (legacy) | `centos` | `8` | `x86_64` | RPM |
| CentOS Linux (legacy) | `centos` | `7` | `x86_64` | RPM. Stock CentOS 7 uses Bash 4.2 and Yum. The offline installer requires Bash 4.3+ and DNF. |

Legacy rows record package selection checked with `prepare --dry-run` for the listed architecture. They are outside the [test matrix](.github/workflows/test-install.yml) and [release matrix](.github/workflows/release.yml).

## Requirements

Requires Bash 4.3+. Installation needs systemd and root or sudo access.

## Get the installer

```bash
curl -fsSLo install.sh https://raw.githubusercontent.com/ongtungduong/docker-installer/main/install.sh
chmod +x install.sh
```

## Online

```bash
./install.sh
```

Online is the default. Use `./install.sh --upgrade` for an existing Docker CE installation. Use `--version <package-version>` to pin Docker Engine and its CLI.

## Prepare an offline bundle

On a connected Linux machine with curl and GNU coreutils, set `os`, `version`, and `arch` using the target table. RPM bundles also require GnuPG.

```bash
./install.sh prepare --os "$os" --os-version "$version" --arch "$arch"
```

Run `./install.sh prepare` to use the preparation host's OS, version, and architecture. Copy the generated `docker-<os>-<version>-<arch>-<date>` directory and `install.sh` to the offline host.

## Install offline

Make sure the bundle matches the target and the required OS dependencies are already installed. Set `bundle_dir` to the directory printed by `prepare`. RPM installation uses DNF.

```bash
./install.sh offline "$bundle_dir"
```

The installer checks the bundle's SHA256 checksums and installs the local packages with repositories disabled.

If you use a prebuilt bundle, verify the archive against the release's `SHA256SUMS.txt`. Extract it, enter the extracted directory, and run `./install.sh offline .`. [GitHub Releases](https://github.com/ongtungduong/docker-installer/releases)

## Verify

```bash
docker --version
docker compose version
```

If the installer added you to the `docker` group, log out and back in to apply the change. The group has root-equivalent privileges.

Run `./install.sh --help` for all options.
