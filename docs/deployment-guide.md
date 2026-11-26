# Deployment & CI Testing Guide

## Local Testing

### Prerequisites

- Bash 4.3+ (Ubuntu 22.04+ has 5.1+)
- sudo or root access for `online` and `offline`
- Internet access, curl and GNU coreutils for `prepare`, plus GnuPG for RPM bundles
- Required base OS dependencies installed on the offline target

### Syntax Validation

Before committing, validate bash syntax:

```bash
bash -n install.sh
```

No output = syntax OK. Any errors will be printed.

### Manual Testing

#### Online Installer

**In a VM or container with internet access**:

```bash
# Test help
./install.sh --help
./install.sh online --help

# Test non-interactive installation
./install.sh --yes

# On a fresh host, test with a specific version from the repository
./install.sh --version 5:29.8.2-1~ubuntu.24.04~noble

# Test upgrade flag (after initial install)
./install.sh --upgrade

# Verify installation
docker --version
docker compose version
```

**Expected output**:
```
[INFO] Detected OS: ubuntu
[INFO] Installing prerequisites…
[INFO] Adding Docker GPG key…
[INFO] Verifying Docker GPG key fingerprint…
...
[INFO] Adding Docker APT repository…
[INFO] Installing Docker Engine…
[INFO] Enabling Docker and containerd…
[INFO] Docker installed successfully!
```

**Cleanup after test** (if you want to re-run):
```bash
# Ubuntu/Debian
sudo rm -rf /etc/apt/sources.list.d/docker.* /etc/apt/keyrings/docker.asc
sudo apt-get remove -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

# RHEL/Fedora
sudo rm -f /etc/yum.repos.d/docker-ce.repo
sudo dnf remove -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

#### Airgap Installer

**Prepare mode (on machine with internet access)**:

```bash
# Auto-detect current OS
./install.sh prepare

# Explicit OS/version/arch
./install.sh prepare --os ubuntu --os-version noble --arch amd64

# Dry-run (show what would download, don't actually download)
./install.sh prepare --os fedora --os-version 44 --arch x86_64 --dry-run

# Prepare for Raspberry Pi (armhf)
./install.sh prepare --os raspbian --os-version bookworm --arch armhf
```

**Expected output**:
```
[INFO] Reading package index: https://download.docker.com/linux/ubuntu/dists/noble/pool/stable/amd64/
[INFO] Downloading docker-ce_<version>_amd64.deb…
...
[INFO] Bundle ready at ./docker-ubuntu-noble-amd64-20260322
```

Preparation downloads the five packages concurrently, then writes the SHA256 manifest and publishes the completed bundle. Move an existing bundle aside or prepare from a new working directory.

**Install on the isolated host**

Install missing OS dependencies using local media or packages first. The offline command disables APT or DNF repositories.

```bash
# On the connected machine
scp -r install.sh docker-ubuntu-noble-amd64-20260322 user@airgap-host:/tmp/

# On the airgap host
sudo /tmp/install.sh offline /tmp/docker-ubuntu-noble-amd64-20260322
```

When using a release archive, extract it, enter the bundle directory, and run `sudo ./install.sh offline .`.

**Expected output**:
```
[INFO] Verifying SHA256 checksums…
[INFO] Installing local DEB packages…
...
[INFO] Enabling Docker and containerd…
[INFO] Docker installed successfully (offline)!
```

---

## CI Testing

### Workflow File

**Location**: `.github/workflows/test-install.yml`

**Triggers**:
- Push to main
- Pull request to main
- Manual dispatch (GitHub UI > "Run workflow")

### Matrix

The workflow tests the unified script across 14 Linux distributions: one `distros` job per OS (16 jobs including arm64) plus a ShellCheck `lint` job.

#### APT Distros (6 jobs)

| Distro | Version | Image | Package Manager |
|--------|---------|-------|---|
| Ubuntu | 22.04 (Jammy) | ubuntu:22.04 | apt |
| Ubuntu | 24.04 (Noble) | ubuntu:24.04 | apt |
| Ubuntu | 26.04 LTS (Resolute) | ubuntu:26.04 | apt |
| Ubuntu | 26.10 (Stonking) | ubuntu:26.10 | apt |
| Debian | 12 (Bookworm) | debian:12 | apt |
| Debian | 13 (Trixie) | debian:13 | apt |

#### DNF Distros (8 jobs)

| Distro | Version | Image | Package Manager |
|--------|---------|-------|---|
| RHEL | 8 | registry.access.redhat.com/ubi8/ubi | dnf |
| RHEL | 9 | registry.access.redhat.com/ubi9/ubi | dnf |
| RHEL | 10 | registry.access.redhat.com/ubi10/ubi | dnf |
| CentOS Stream | 9 | quay.io/centos/centos:stream9 | dnf |
| CentOS Stream | 10 | quay.io/centos/centos:stream10 | dnf |
| Fedora | 43 | fedora:43 | dnf |
| Fedora | 44 | fedora:44 | dnf |
| Fedora | 45 | fedora:45 | dnf |

Two extra jobs (Ubuntu 24.04 arm64, Fedora 44 aarch64) run the same steps on the native
`ubuntu-24.04-arm` runner.

RHEL 10's UBI image omits `iptables-nft` and `container-selinux`. Before the
install steps, the job adds CentOS Stream 10 `BaseOS`/`AppStream`
repos (binary-compatible with RHEL 10) so those runtime deps resolve. The repo
is written with `gpgcheck=0`, which is test-only.

A separate `lint` job checks syntax, ShellCheck, executability, help in each mode, and rejection of an offline command with a missing directory. All actions are pinned by commit SHA.

### What Each Job Does

Every `distros` job runs, in a fresh container:

1. **Install prerequisites**:
   ```bash
   apt-get update && apt-get install -y --no-install-recommends curl ca-certificates  # APT
   dnf install -y --allowerasing curl gnupg2                                         # DNF
   ```

2. **Download script**:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/[owner]/docker-installer/[commit]/install.sh \
     -o /tmp/install.sh
   chmod +x /tmp/install.sh
   ```

3. **(RHEL 10 only) Enable CentOS Stream 10 base repos**, then **mock systemctl**
   (containers don't have systemd):
   ```bash
   printf '#!/bin/bash\nexit 0\n' > /usr/local/bin/systemctl && chmod +x /usr/local/bin/systemctl
   ```
   This stub allows `systemctl enable --now` to succeed without a real systemd daemon.

4. **Test offline installation first**. Run `/tmp/install.sh prepare` with the matrix OS, version and architecture in a fresh working directory. Use the base OS repositories to preinstall dependencies required by the local packages, confirm Docker is still absent, then run `/tmp/install.sh offline "$bundle"` with the prepared directory. Verify `docker --version` and `docker compose version`.

5. **Remove Docker** (`apt-get purge` / `rpm -e --nodeps` of docker-ce, docker-ce-cli,
   containerd.io, docker-buildx-plugin, docker-compose-plugin), because the script
   refuses to install over an existing Docker.

6. **Online install**, then verify again:
   ```bash
   /tmp/install.sh --yes
   ```

Steps 5–6 run even if the airgap steps failed (`if: ${{ !cancelled() }}`), so one run
reports both modes.

### CI Environment Variables

| Variable | Value | Used For |
|----------|-------|----------|
| `SCRIPT_URL` | `https://raw.githubusercontent.com/${{github.repository}}/${{github.sha}}/install.sh` | Download the installer from the commit under test |

### Fail-Fast Setting

```yaml
strategy:
  fail-fast: false
```

This means:
- If Ubuntu 22.04 job fails, other jobs still run
- Allows you to see all failing distros at once
- Useful for identifying distro-specific issues

### Local CI Simulation

To test locally before pushing:

#### Option 1: Run in Docker

```bash
# Test on Ubuntu 24.04
docker run -it -v $PWD:/work ubuntu:24.04 bash
cd /work
apt-get update && apt-get install -y --no-install-recommends curl ca-certificates
./install.sh --help

# Test on Fedora 44
docker run -it -v $PWD:/work fedora:44 bash
cd /work
dnf install -y --allowerasing curl gnupg2
./install.sh --help

# Test airgap prepare
./install.sh prepare --dry-run
```

#### Option 2: Act (GitHub Actions locally)

Install [act](https://github.com/nektos/act):

```bash
act push --job distros
```

This runs the actual workflow steps in Docker containers locally.

#### Option 3: Manual Script Testing

For quick validation without full CI:

```bash
# Syntax check
bash -n install.sh

# Dry-run prepare
./install.sh prepare --dry-run

# Run on current OS (requires sudo)
# ./install.sh --yes
```

---

## CI Troubleshooting

### Common Failures

| Symptom | Cause | Fix |
|---------|-------|-----|
| **Prepare cannot find all Docker packages** | Distro/version/architecture mismatch or an unavailable package index | Verify the target parameters and inspect the index URL from the logs |
| **DNF: "No matching packages found"** | Distro/version/arch mismatch | Verify RPM URL exists; check Fedora version support |
| **GPG verification fails** | GnuPG is missing or the fingerprint differs from the expected value | Check the prerequisites or confirm Docker's published fingerprint before changing it |
| **systemctl: command not found** | Container lacks systemd | CI job mocks systemctl; ensure mock is in place |
| **Offline APT/DNF install failed** | Missing OS dependencies, wrong bundle, or package conflict | Inspect APT or DNF output and verify that the target dependencies are installed |
| **docker --version fails** | Docker CLI package failed to install | Inspect the package manager output |
| **Permission denied in package manager** | Insufficient privileges | Verify the job runs as root or uses sudo |

### Debugging CI Failures

1. **Check GitHub Actions logs**: https://github.com/[owner]/docker-installer/actions
2. **Click failed job** → scroll to failing step
3. **Look for error lines** in `Run Docker` or `Install Docker` steps
4. **Re-run job** (button in GitHub UI) after pushing a fix

### Testing a Fix Before Full CI

```bash
# Edit script locally
# Test syntax
bash -n install.sh

# Test in container matching failing distro
docker run -it -v $PWD:/work [failed-image] bash
cd /work
./install.sh --help

# If OK, commit and push
git add .
git commit -m "fix: [issue]"
git push origin [branch]

# Full CI runs automatically; watch at GitHub Actions tab
```

---

## Deployment Process

### Release Flow

1. **Create PR** with changes to `install.sh`
2. **CI validates** all 14 distros, 16 install jobs (push to PR triggers `test-install.yml`)
3. **Code review** + approval
4. **Merge to main** (fast-forward or squash merge)
5. **Rolling installs**: users can still curl directly from main branch:
   ```bash
   curl -sSL https://raw.githubusercontent.com/ongtungduong/docker-installer/main/install.sh | bash
   ```
6. **Tagged release** (optional, for airgap users): pushing a `v*` tag (or manual
   dispatch with a `version` input) runs `.github/workflows/release.yml`, which:
   - Builds 28 airgap bundles (14 distros × amd64/arm64), each a
     `.tar.gz` with the Docker packages, `checksums.sha256` (plus `docker.gpg` for
     RPM bundles), `install.sh`,
     and an `INSTALL.txt`
   - Fails the release if fewer than all 28 bundles built (`build` jobs are
     read-only; only the `release` job has `contents: write`, and it attests build
     provenance for the bundles)
   - Generates `SHA256SUMS.txt` and publishes everything as GitHub Release assets

### Versioning Strategy

The URL for `main` tracks the latest installer. Tagged release archives include the installer from that workflow run. Record CLI changes and migration instructions in the README.

### Rollback

If a commit breaks things:

1. **Identify the bad commit** (GitHub Actions log shows which commit failed)
2. **Revert on main**: `git revert [bad-commit]`
3. **CI validates revert** (all 14 distros)
4. **Users automatically get fixed version** on next curl

---

## Performance Notes

### Install Speed

Typical install time (network-dependent):
- **Online mode**: 60–90 seconds (apt/dnf + package download)
- **Airgap prepare** downloads five packages concurrently from the Docker CDN. Transfer speed and the largest package govern download time.
- **Airgap install** installs the local packages through APT or DNF with repositories disabled.

### Network Usage

- **Online install**: ~300–400 MB (full Docker packages + dependencies)
- **Airgap prepare**: Same ~300–400 MB, but happens once on central machine
- **Airgap install**: 0 MB network (all local)

---

## Maintenance

### Regular Tasks

| Task | Frequency | Owner |
|------|-----------|-------|
| Test on new distro versions | Each Ubuntu/Fedora release (~6 months) | Maintainer |
| Verify Docker GPG fingerprint unchanged | Annually | Maintainer |
| Check for deprecated package manager flags (apt, dnf) | Annually | Maintainer |
| Review GitHub Actions deprecation warnings | On CI failure | Maintainer |

### Adding New Distro Support

1. **Identify package manager** (apt, dnf, zypper, pacman, etc.)
2. **Update `package_family` and the online installer** for the distro.
3. **Update `run_prepare`** if the Docker CDN uses a different layout. Check that `run_offline` can install the corresponding package type.
4. **Add the distro and version to the test matrix** in `.github/workflows/test-install.yml`. Update the release matrix and expected bundle count if the workflow should publish archives for that distro.
5. **Test locally** in a container for that distro.
6. **Merge when all CI jobs pass.**
