# Code Standards & Contribution Guide

## Bash Conventions

The installer uses Bash for mode-specific argument parsing, arrays, and process handling.

### Strict Mode & Error Handling

The script sets `pipefail` so a failed command propagates through a pipeline. Use explicit `||` or `if` checks for operations that can fail. Use `die` for fatal errors and `warn` for recoverable conditions.

### Variable Management

**Readonly constants** — prevent accidental mutation:
```bash
readonly DOCKER_PACKAGES=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
readonly APT_KEY_FINGERPRINT="9DC8 5822 9FC7 DD38 854A E2D8 8D81 803C 0EBF CD88"
readonly RPM_KEY_FINGERPRINT="060A 61C5 1B55 8A7F 742B 77AA C52F EB6B 621E 9F35"
```

Keep options local to `run_online`, `run_prepare`, or `run_offline`. Pass values to the helper that uses them. Online cleanup tracks the temporary key and newly created repository files.

**Local variables** — always use `local` in functions:
```bash
install_docker_apt() {
    local os="$1"
    local pkgs=()
    # ...
}
```

**Command substitution** — prefer `$()` over backticks:
```bash
family=$(package_family "$os") || die "Unsupported operating system: $os"
```

### Quoting & Expansion

**Quote all variables** — prevent word splitting:
```bash
die "$@"                                 # Preserves argument list
sudo install -m 0755 -d "$1"            # Path with spaces
```

**Quote arrays in loops** — preserve elements:
```bash
for pkg in "${DOCKER_PACKAGES[@]}"; do  # Not $DOCKER_PACKAGES
    packages+=("$pkg")
done
```

**Prefer string literals over variable expansion** when static:
```bash
printf '\033[1;32m[INFO]\033[0m  %s\n' "$*"    # Color codes as literals
```

### Conditionals

Use Bash conditionals for string comparisons and file tests.
```bash
[[ -f /etc/os-release ]] || die "File not found"
[[ "$actual_fp" == "$expected_fp" ]] || die "Mismatch"
[[ $# -lt 1 ]] && die "No args"
```

Check the exit status of commands that need to succeed before installation can proceed.
```bash
as_root apt-get update || die "Failed to update APT package lists."
```

### Functions

**Function naming** — snake_case, prefixed by action:
```bash
package_family()
install_docker_apt()
verify_key_fingerprint()
run_online()
run_prepare()
run_offline()
```

**Function documentation** — comments above definition:
```bash
# ── Helpers ──────────────────────────────────────────────────────────
# Install Docker using apt (Debian-based distros)
install_docker_apt() {
    local os="$1"
    ...
}
```

**Early return pattern** — exit on validation failures:
```bash
require_root() {
    if (( EUID != 0 )); then
        sudo -v || die "This mode requires root or sudo privileges."
    fi
}
```

### Logging

The installer uses color-coded output.
```bash
log()  { printf '\033[1;32m[INFO]\033[0m  %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m  %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }
```

**Stderr routing** — warnings/errors go to stderr:
```bash
warn "This is a warning" >&2
die "This is fatal"     # >&2 redundant in die()
```

**Progress messages** — use `log()`:
```bash
log "Detecting OS…"
log "Installing prerequisites…"
log "Downloading $file…"
```

### Trap & Cleanup

Online installation uses `cleanup_online` to remove the temporary key on exit and any repository files created by a failed run. Bundle preparation uses `cleanup_bundle` to stop outstanding downloads and remove temporary files if publication fails. Limit cleanup to resources owned by the current invocation.

### Portability

Use the `#!/bin/bash` shebang and maintain compatibility with Bash 4.3+.

**Test on at least** the oldest supported distro (Ubuntu 22.04 → Bash 5.1).

---

## Code Organization

### File Structure

```
install.sh
  1. Shebang + set options
  2. ── Constants
  3. ── Shared logging, usage, privilege, and validation helpers
  4. ── Online installation
  5. ── Bundle preparation
  6. ── Offline installation
  7. ── main() command dispatch
```

### Section Markers

Use short headings to mark each mode.
```bash
# Online installation
# Bundle preparation
# Offline installation
```

---

## Testing & Validation

### Local Testing

**Before submitting PR**:

1. **Syntax check**:
   ```bash
   bash -n install.sh
   ```

2. **Manual test on supported OS**:
   ```bash
   # Online
   ./install.sh --help
   ./install.sh --version 5:29.8.2-1~ubuntu.24.04~noble
   
   # Airgap prepare (dry-run)
   ./install.sh prepare --dry-run
   
   # Airgap install (with prepared directory)
   ./install.sh offline ./docker-ubuntu-noble-amd64-20260322
   ```

3. **ShellCheck (optional but recommended)**:
   ```bash
   shellcheck install.sh
   ```

### CI Testing

CI runs all 14 distros via `.github/workflows/test-install.yml`. Before pushing:

- Ensure no breaking changes to flag parsing
- No new OS detection logic without testing logic for fallback
- Checksum generation/verification must be idempotent

---

## Contribution Guidelines

### Submitting Changes

1. **Fork the repository** and create a feature branch
2. **Edit script** following conventions above
3. **Syntax check** locally: `bash -n install.sh`
4. **Commit with conventional message**:
   ```
   feat(install): add --config flag for daemon.json
   fix(airgap): handle symlinks in package dir
   docs: clarify airgap workflow for arm64
   ```
5. **Push and open PR**. CI runs offline and online installs in each matrix job.
6. **Wait for all jobs to pass** before merge

### Code Review Focus

Reviewers check for:

| Aspect | Criteria |
|--------|----------|
| **Safety** | Error paths reach the relevant cleanup trap. |
| **Portability** | Test changes on both APT and DNF distributions. |
| **Compatibility** | Verify that behavior and supported platforms match the intended CLI change. |
| **Clarity** | Use clear variable names and comments that explain intent. |

### Avoiding Common Pitfalls

| Mistake | How to Catch |
|---------|---|
| **Unquoted variables** | `shellcheck -x` |
| **Subshells in loops** | Check whether variable changes need to reach the caller. |
| **Missing `local`** | Check declarations of mode and helper variables. |
| **System writes** | Route package manager and repository changes through `as_root`. |
| **Missing cleanup** | Review the online and bundle preparation traps. |
| **Architecture aliases** | Verify DEB and RPM repository names in `run_prepare`. |
| **Mode state** | Check that flags are scoped to the function that parses them. |

---

## Future Refactoring Considerations

### Potential Improvements (defer unless needed)

1. **Extract OS detection to a function map**:
   ```bash
   declare -A OS_INSTALLERS=(
       [ubuntu]="install_docker_apt"
       [rhel]="install_docker_dnf"
   )
   ```
   Trade-off: adds indirection, doesn't reduce LOC significantly.

2. **Airgap mode auto-detection** (can we infer OS from package dir name?):
   ```bash
   docker-ubuntu-noble-amd64-20260320  # Parse and auto-detect
   ```
   Trade-off: fragile parsing, but could improve UX.

Only refactor when adding new behavior, not for abstract "cleanliness."

---

## Documentation in Code

### Comments Style

**Explain intent, not obvious behavior**:
```bash
# Good
# APT pins a package with "=". DNF uses "-".
if [[ -n "$version" ]]; then
    # Build version-pinned package list
```

**Bad**
```bash
# Loop through packages and add version
for pkg in "${DOCKER_PACKAGES[@]}"; do
```

### Function Headers

Document public/shared functions:
```bash
# ── Helpers ──────────────────────────────────────────────────────────
# Resolve the package family for a supported OS ID.
package_family() {
    ...
}
```

## Summary

**Core principles**:
- **Clarity over brevity** — readable bash beats golfed bash
- **Fail-safe defaults** — cleanup trap, readonly constants, local variables
- **Explicit error handling** — die() for fatal, warn() for recoverable
- **Tested paths** — all 14 distros, 2 modes, covered in CI
- **No surprises** — consistent formatting, predictable flow

Contributions that respect these principles will integrate smoothly.
