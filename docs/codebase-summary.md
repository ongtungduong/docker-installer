# Codebase Summary

## File Manifest

### Root Script

| File | Purpose |
|------|---------|
| `install.sh` | Executable installer with `online` (default), `prepare`, and `offline` modes |

### CI & Documentation

| File | Purpose |
|---|---|
| `.github/workflows/test-install.yml` | Automated test matrix: 6 APT distros, 8 DNF distros, and 2 additional arm64 jobs |
| `.github/workflows/release.yml` | On tag `v*` / manual dispatch: builds 28 airgap `.tar.gz` bundles (14 distros × amd64/arm64) and publishes a GitHub Release |
| `README.md` | User-facing quick start guide |
| `docs/project-overview-pdr.md` | Requirements, architecture, roadmap |
| `docs/codebase-summary.md` | This file |
| `docs/code-standards.md` | Bash conventions and contribution guidelines |
| `docs/system-architecture.md` | Technical deep dive: OS detection, package flows |

---

## Installer entry points

| Function | Role |
| --- | --- |
| `main` | Dispatch the first argument to a mode or default to `online` |
| `run_online` | Check the host and pass the selected packages to the APT or DNF installer |
| `run_prepare` | Resolve the target, select the latest packages and preview or build the bundle |
| `download_bundle` | Download into a temporary directory, write checksums and publish the completed bundle |
| `run_offline` | Validate a bundle and install its local packages with repositories disabled |
| `enable_docker` | Enable Docker and containerd and configure group access for a non-root caller |

The script keeps argument state local to each mode. It enables `pipefail` and handles critical command failures explicitly. See [System Architecture](system-architecture.md) for the installation flows.

## CI Test Matrix

### test-install.yml Configuration

One `distros` job per OS (matrix of 16: 14 distros + arm64 on Ubuntu 24.04 and Fedora 44), plus a ShellCheck `lint` job.

**APT**: Ubuntu 22.04/24.04/26.04/26.10, Debian 12/13
**DNF**: RHEL 8/9/10, CentOS Stream 9/10, Fedora 43/44/45

**Total: 14 distros, 16 install jobs**

### Test Steps

Each `distros` job starts in a fresh container and runs the offline install first.

1. Install curl and either ca-certificates (APT) or gnupg2 (DNF), then download the script for the current commit
2. (RHEL 10 only) enable CentOS Stream 10 base repos for Docker's runtime deps
3. Mock systemctl (return 0) so services "enable" in container
4. Run `install.sh prepare` with the target OS, version and architecture. Install the base OS dependencies, confirm Docker is absent, then run `install.sh offline "$bundle"`.
5. Verify `docker --version` and `docker compose version`
6. Remove Docker packages before the online installation
7. Run `install.sh --yes` (online), verify again

Cleanup and the online install run even if the offline steps failed. The workflow can report the outcome of both modes in one run.

### Why Mock systemctl?

Container images lack systemd; mocking systemctl prevents service enable failures while still validating package installation logic.
