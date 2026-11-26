#!/bin/bash
# Install Docker from official repositories or a prepared airgap bundle.
set -o pipefail

readonly DOCKER_PACKAGES=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
readonly APT_KEY_FINGERPRINT="9DC8 5822 9FC7 DD38 854A E2D8 8D81 803C 0EBF CD88"
readonly RPM_KEY_FINGERPRINT="060A 61C5 1B55 8A7F 742B 77AA C52F EB6B 621E 9F35"
readonly CURL_OPTS=(-fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15)

# Resources created by online mode and cleaned up on exit.
TMP_KEY=""
CREATED_FILES=()

log()  { printf '\033[1;32m[INFO]\033[0m  %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m  %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

# curl with retries and a hard time limit: fetch <max-seconds> <curl args…>
fetch() {
    local max="$1"; shift
    curl "${CURL_OPTS[@]}" --max-time "$max" "$@"
}

# Option parsing: ensure an option that takes a value actually has one.
need_value() {
    [[ $# -ge 2 && -n "$2" && "$2" != -* ]] || die "Option $1 requires a value. Use --help for usage."
}

usage() {
    cat <<EOF
Usage:
  $0 [online] [OPTIONS]             Install Docker online (default).
  $0 prepare [OPTIONS]              Download packages for an airgapped host.
  $0 offline [OPTIONS] <directory>  Install from a prepared directory.

Online:
  -y, --yes           Accept package-manager prompts (the default).
  --version <ver>     Pin docker-ce and docker-ce-cli to a repository version.
  --upgrade           Allow installation over an existing Docker installation.

Prepare:
  --os <os>           Target OS: ubuntu, debian, raspbian, fedora, centos, rhel.
  --os-version <ver>  Target codename (APT) or major version (DNF).
  --arch <arch>       Target architecture. Default: host architecture.
  --dry-run           Read the package index and list downloads without writing files.

Offline:
  --allow-unverified  Allow a bundle without checksums.sha256.
                      OS dependencies must already be available locally.

All modes:
  -h, --help          Show this help message.
EOF
    exit 0
}

require_root() {
    if (( EUID != 0 )); then
        sudo -v || die "This mode requires root or sudo privileges."
    fi
}

as_root() {
    if (( EUID == 0 )); then
        "$@"
    else
        sudo "$@"
    fi
}

enable_docker() {
    command -v docker >/dev/null || die "Installation failed: Docker CLI is missing."
    log "Enabling Docker and containerd…"
    as_root systemctl enable --now docker containerd || die "Failed to enable Docker and containerd."

    if (( EUID != 0 )); then
        local user
        user=$(id -un) || die "Could not determine the current user."
        as_root groupadd -f docker || die "Failed to create the docker group."
        as_root usermod -aG docker "$user" || die "Failed to add $user to the docker group."
        warn "The docker group has root-equivalent privileges."
        warn "Log out and back in (or run 'newgrp docker') to apply the group change."
    fi
}

package_family() {
    case "$1" in
        ubuntu|debian|raspbian) printf '%s\n' deb ;;
        rhel|centos|fedora) printf '%s\n' rpm ;;
        *) return 1 ;;
    esac
}

# verify_key_fingerprint <keyfile> <expected fingerprint> — dies unless the file
# holds exactly one primary key with the expected fingerprint.
verify_key_fingerprint() {
    local keyfile="$1" expected="${2// /}" actual
    command -v gpg >/dev/null 2>&1 || die "gpg is required to verify the Docker key fingerprint."
    log "Verifying Docker GPG key fingerprint…"
    actual=$(gpg --show-keys --with-colons "$keyfile" 2>/dev/null \
        | awk -F: '/^pub:/{n++} /^fpr:/ && !f{fp=$10; f=1} END{if (n==1) print fp}') || die "Could not read Docker GPG key: $keyfile"
    [[ "$actual" == "$expected" ]] || die "GPG fingerprint mismatch! Expected: $2, Got: ${actual:-<none>}"
    log "GPG fingerprint verified: $2"
}

# Online installation

track_new() {
    [[ -e "$1" || -L "$1" ]] || CREATED_FILES+=("$1")
}

cleanup_online() {
    local status=$?
    if [[ -n "$TMP_KEY" ]]; then rm -f -- "$TMP_KEY"; fi
    if (( status != 0 && ${#CREATED_FILES[@]} > 0 )); then
        warn "Removing repository files created by this run…"
        as_root rm -f -- "${CREATED_FILES[@]}" || true
    fi
}

download_key() {
    local url="$1"
    TMP_KEY=$(mktemp) || die "Could not create a temporary key file."
    fetch 30 "$url" -o "$TMP_KEY" || die "Failed to download GPG key from $url"
}

# Distro-packaged Docker/container packages that conflict with docker-ce.
check_conflicts() {
    local os="$1" p
    local installed=() remove_cmd
    case "$os" in
        ubuntu|debian|raspbian)
            for p in docker.io docker-compose docker-compose-v2 docker-doc docker-buildx podman-docker containerd runc; do
                # shellcheck disable=SC2016  # ${db:…} is a dpkg-query format, not a shell expansion
                [[ "$(dpkg-query -W -f='${db:Status-Abbrev}' "$p" 2>/dev/null)" == ii* ]] && installed+=("$p")
            done
            remove_cmd="sudo apt-get remove" ;;
        rhel|centos|fedora)
            for p in docker docker-client docker-client-latest docker-common docker-latest docker-latest-logrotate docker-logrotate docker-engine podman runc; do
                rpm -q "$p" >/dev/null 2>&1 && installed+=("$p")
            done
            remove_cmd="sudo dnf remove" ;;
        *) return 0 ;;
    esac
    [[ ${#installed[@]} -eq 0 ]] && return 0
    die "Conflicting packages are installed: ${installed[*]}
Remove them first (this may also remove containers/images they manage):
  ${remove_cmd} ${installed[*]}"
}

install_docker_apt() {
    local os="$1" codename="$2" arch
    shift 2
    [[ -n "$codename" ]] || die "OS codename not found in /etc/os-release."
    arch=$(dpkg --print-architecture) || die "Could not determine APT architecture."
    log "Installing prerequisites…"
    as_root apt-get update || die "Failed to update APT package lists."
    as_root apt-get install -y --no-install-recommends ca-certificates curl gnupg || die "Failed to install APT prerequisites."

    log "Adding Docker GPG key…"
    download_key "https://download.docker.com/linux/${os}/gpg"
    verify_key_fingerprint "$TMP_KEY" "$APT_KEY_FINGERPRINT"
    as_root install -m 0755 -d /etc/apt/keyrings || die "Failed to create APT keyring directory."
    track_new /etc/apt/keyrings/docker.asc
    as_root install -m 0644 "$TMP_KEY" /etc/apt/keyrings/docker.asc || die "Failed to install Docker GPG key."

    log "Adding Docker APT repository…"
    if [[ "$os" == "raspbian" ]]; then
        track_new /etc/apt/sources.list.d/docker.list
        printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/%s %s stable\n' \
            "$arch" "$os" "$codename" | \
            as_root tee /etc/apt/sources.list.d/docker.list >/dev/null || die "Failed to configure Docker APT repository."
    else
        track_new /etc/apt/sources.list.d/docker.sources
        as_root tee /etc/apt/sources.list.d/docker.sources <<EOF >/dev/null || die "Failed to configure Docker APT repository."
Types: deb
URIs: https://download.docker.com/linux/${os}
Suites: $codename
Components: stable
Architectures: $arch
Signed-By: /etc/apt/keyrings/docker.asc
EOF
    fi

    log "Installing Docker Engine…"
    as_root apt-get update || die "Failed to update APT package lists."
    as_root apt-get install -y "$@" || die "Failed to install Docker packages."
}

install_docker_dnf() {
    local os="$1"
    shift
    local repo_url="https://download.docker.com/linux/$os/docker-ce.repo"
    local repo_file=/etc/yum.repos.d/docker-ce.repo
    local plugin=dnf-plugins-core
    local -a prerequisites=()
    [[ "$os" == fedora ]] && plugin=dnf5-plugins
    [[ -f "$repo_file" ]] || prerequisites+=("$plugin")
    command -v curl >/dev/null 2>&1 || prerequisites+=(curl)
    command -v gpg >/dev/null 2>&1 || prerequisites+=(gnupg2)
    if (( ${#prerequisites[@]} > 0 )); then
        log "Installing DNF prerequisites…"
        as_root dnf install -y "${prerequisites[@]}" || die "Failed to install DNF prerequisites."
    fi

    log "Importing Docker RPM GPG key…"
    download_key "https://download.docker.com/linux/${os}/gpg"
    verify_key_fingerprint "$TMP_KEY" "$RPM_KEY_FINGERPRINT"
    as_root rpm --import "$TMP_KEY" || die "Failed to import Docker GPG key."

    if [[ -f "$repo_file" ]]; then
        log "Using existing Docker DNF repository…"
    else
        track_new "$repo_file"
        if [[ "$os" == fedora ]]; then
            as_root dnf config-manager addrepo --from-repofile "$repo_url" || die "Failed to configure Docker DNF repository."
        else
            as_root dnf config-manager --add-repo "$repo_url" || die "Failed to configure Docker DNF repository."
        fi
    fi

    log "Installing Docker Engine…"
    as_root dnf install -y "$@" || die "Failed to install Docker packages."
}

run_online() {
    local version="" upgrade=false
    while (( $# > 0 )); do
        case "$1" in
            -y|--yes) shift ;;
            --version) need_value "$@"; version="$2"; shift 2 ;;
            --upgrade) upgrade=true; shift ;;
            -h|--help) usage ;;
            *) die "Unknown online option: $1. Use --help for usage." ;;
        esac
    done

    local ID="" UBUNTU_CODENAME="" VERSION_CODENAME=""
    [[ -r /etc/os-release ]] || die "/etc/os-release not found. Unsupported system."
    # shellcheck source=/dev/null
    source /etc/os-release || die "Failed to read /etc/os-release."
    local family
    family=$(package_family "$ID") || die "Unsupported operating system: $ID"
    log "Detected OS: $ID"
    check_conflicts "$ID"
    if command -v docker >/dev/null 2>&1; then
        [[ "$upgrade" == true ]] || die "Docker is already installed. Uninstall it first or use --upgrade."
        warn "Upgrading existing Docker installation…"
    fi
    require_root

    local packages=("${DOCKER_PACKAGES[@]}") separator="-"
    [[ "$family" == deb ]] && separator="="
    if [[ -n "$version" ]]; then
        packages[0]="docker-ce${separator}${version}"
        packages[1]="docker-ce-cli${separator}${version}"
    fi

    (
        trap cleanup_online EXIT
        case "$family" in
            deb) install_docker_apt "$ID" "${UBUNTU_CODENAME:-$VERSION_CODENAME}" "${packages[@]}" ;;
            rpm) install_docker_dnf "$ID" "${packages[@]}" ;;
        esac
    ) || exit "$?"

    enable_docker
    log "Docker installed successfully!"
}

# Bundle preparation

latest_package_files() {
    local family="$1" package_pattern separator candidates pkg file
    local -a files=()
    package_pattern=$(IFS='|'; printf '%s' "${DOCKER_PACKAGES[*]}")
    package_pattern=${package_pattern//./[.]}
    case "$family" in
        deb) separator="_" ;;
        rpm) separator="-" ;;
    esac

    # Select candidate filenames from the index and sort by version once.
    candidates=$(LC_ALL=C grep -oE "href=\"(${package_pattern})${separator}[0-9][A-Za-z0-9_.+~%:-]*[.]${family}\"" \
        | cut -d'"' -f2 | LC_ALL=C sort -Vr) || return 1
    for pkg in "${DOCKER_PACKAGES[@]}"; do
        while IFS= read -r file; do
            if [[ "$file" == "$pkg$separator"[0-9]* ]]; then
                files+=("$file")
                break
            fi
        done <<< "$candidates"
    done
    if (( ${#files[@]} != ${#DOCKER_PACKAGES[@]} )); then
        return 1
    fi
    printf '%s\n' "${files[@]}"
}

cleanup_bundle() {
    local stage="$1" pid
    shift
    for pid in $(jobs -pr); do kill "$pid" 2>/dev/null || true; done
    wait
    [[ -n "$stage" && -d "$stage" && ! -L "$stage" ]] || return 0
    (cd "$stage" && rm -f -- "$@" docker.gpg checksums.sha256)
    rmdir -- "$stage" 2>/dev/null || true
}

# Write the complete bundle into a private sibling directory before publishing it.
download_bundle() {
    local destination="$1" base_url="$2" key_url="$3"
    shift 3
    local -a pids=()
    local file i failed=false
    # Keep cleanup state available to the script's EXIT trap.
    bundle_files=("$@")
    [[ ! -e "$destination" && ! -L "$destination" ]] || die "Bundle already exists: $destination"
    bundle_stage=$(mktemp -d "./.$destination.XXXXXX") || die "Could not create a temporary bundle directory."
    trap 'cleanup_bundle "$bundle_stage" "${bundle_files[@]}"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    for file in "${bundle_files[@]}"; do
        log "Downloading $file…"
        curl "${CURL_OPTS[@]}" --max-time 600 "$base_url$file" -o "$bundle_stage/$file" &
        pids+=("$!")
    done
    for i in "${!pids[@]}"; do
        if ! wait "${pids[i]}"; then
            warn "Download failed: ${bundle_files[i]}"
            failed=true
        fi
    done
    [[ "$failed" == false ]] || die "Bundle preparation failed."

    if [[ -n "$key_url" ]]; then
        fetch 30 "$key_url" -o "$bundle_stage/docker.gpg" || die "Failed to download Docker RPM key."
        verify_key_fingerprint "$bundle_stage/docker.gpg" "$RPM_KEY_FINGERPRINT"
        bundle_files+=(docker.gpg)
    fi
    (cd "$bundle_stage" && sha256sum -- "${bundle_files[@]}" > checksums.sha256) || die "Failed to generate bundle checksums."
    chmod 0755 "$bundle_stage" || die "Could not set bundle directory permissions."
    mv -nT -- "$bundle_stage" "./$destination" && [[ ! -d "$bundle_stage" ]] || die "Could not publish bundle: $destination"
    trap - EXIT INT TERM
    log "Bundle ready at ./$destination"
}

run_prepare() {
    local os="" version="" arch="" dry_run=false
    while (( $# > 0 )); do
        case "$1" in
            --os) need_value "$@"; os="$2"; shift 2 ;;
            --os-version) need_value "$@"; version="$2"; shift 2 ;;
            --arch) need_value "$@"; arch="$2"; shift 2 ;;
            --dry-run) dry_run=true; shift ;;
            -h|--help) usage ;;
            *) die "Unknown prepare option: $1. Use --help for usage." ;;
        esac
    done

    if [[ -z "$os" || -z "$version" ]]; then
        local ID="" VERSION_ID="" VERSION_CODENAME="" UBUNTU_CODENAME=""
        [[ -r /etc/os-release ]] || die "Provide --os and --os-version to prepare a bundle."
        # shellcheck source=/dev/null
        source /etc/os-release || die "Failed to read /etc/os-release."
        os="${os:-$ID}"
        if [[ -z "$version" && "$os" == "$ID" ]]; then
            case "$os" in
                ubuntu|debian|raspbian) version="${UBUNTU_CODENAME:-$VERSION_CODENAME}" ;;
                *) version="${VERSION_ID%%.*}" ;;
            esac
        fi
    fi

    local family
    family=$(package_family "$os") || die "Unsupported operating system: $os"
    [[ -n "$version" ]] || die "Provide --os-version for $os."
    [[ -n "$arch" ]] || arch=$(uname -m) || die "Could not determine the host architecture."
    [[ "$version" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$arch" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] \
        || die "Invalid OS version or architecture."
    command -v curl >/dev/null || die "curl is required for prepare."

    # Keep the established bundle directory naming convention across both families.
    local deb_arch="$arch" rpm_arch="$arch"
    case "$arch" in
        x86_64) deb_arch=amd64 ;;
        amd64) rpm_arch=x86_64 ;;
        aarch64) deb_arch=arm64 ;;
        arm64) rpm_arch=aarch64 ;;
        ppc64le) deb_arch=ppc64el ;;
        ppc64el) rpm_arch=ppc64le ;;
        armv[67]*) deb_arch=armhf ;;
    esac

    local repo="https://download.docker.com/linux/$os" base_url key_url=""
    case "$family" in
        deb) base_url="$repo/dists/$version/pool/stable/$deb_arch/" ;;
        rpm) base_url="$repo/$version/$rpm_arch/stable/Packages/"; key_url="$repo/gpg" ;;
    esac

    local files file
    log "Reading package index: $base_url"
    files=$(fetch 30 "$base_url" | latest_package_files "$family") \
        || die "Could not find all Docker packages at $base_url. Check the target OS, version and architecture."
    local -a package_files=()
    mapfile -t package_files <<< "$files"

    if [[ "$dry_run" == true ]]; then
        for file in "${package_files[@]}"; do log "[DRY RUN] Would download $file"; done
        if [[ -n "$key_url" ]]; then log "[DRY RUN] Would download and verify $key_url"; fi
        return 0
    fi

    local today
    today=$(date +%Y%m%d) || die "Could not determine the current date."
    download_bundle "docker-$os-$version-$deb_arch-$today" "$base_url" "$key_url" "${package_files[@]}"
}

# Offline installation

verify_bundle() {
    local allow_unverified="$1"
    shift
    if [[ ! -e checksums.sha256 && ! -L checksums.sha256 ]]; then
        [[ "$allow_unverified" == true ]] || die "No checksums.sha256 found. Use --allow-unverified only for packages you verified separately."
        warn "Installing without a checksum manifest."
        return
    fi
    [[ -f checksums.sha256 && ! -L checksums.sha256 ]] || die "Invalid checksum manifest."

    local entry file
    local -A listed=()
    local checksum_line='^[[:xdigit:]]{64} [ *]([^/]+)$'
    while IFS= read -r entry || [[ -n "$entry" ]]; do
        [[ "$entry" =~ $checksum_line ]] || die "Invalid checksum entry: $entry"
        file="${BASH_REMATCH[1]}"
        [[ -f "$file" && ! -L "$file" ]] || die "Invalid bundle file: $file"
        listed["$file"]=1
    done < checksums.sha256
    for file in "$@"; do
        [[ ${listed[$file]:-} ]] || die "No checksum recorded for $file"
    done

    log "Verifying SHA256 checksums…"
    sha256sum --check --strict --quiet checksums.sha256 </dev/null || die "Bundle checksum verification failed."
}

install_local_debs() (
    offline_apt_config=$(mktemp -d) || die "Could not create an offline APT configuration."
    trap 'rm -f -- "$offline_apt_config/sources.list"; rmdir -- "$offline_apt_config"' EXIT
    : > "$offline_apt_config/sources.list" || die "Could not create an empty APT source list."
    as_root apt-get -o Dir::Etc::sourcelist="$offline_apt_config/sources.list" \
        -o Dir::Etc::sourceparts="$offline_apt_config" install -y --no-remove "$@" \
        || die "Offline APT install failed. Check the bundle architecture and install required OS dependencies first."
)

run_offline() (
    local directory="" allow_unverified=false
    while (( $# > 0 )); do
        case "$1" in
            --allow-unverified) allow_unverified=true ;;
            -h|--help) usage ;;
            -*) die "Unknown offline option: $1. Use --help for usage." ;;
            *)
                [[ -z "$directory" && -n "$1" ]] || die "Offline mode requires exactly one package directory."
                directory="$1"
                ;;
        esac
        shift
    done
    [[ -n "$directory" ]] || die "Offline mode requires a package directory. Use --help for usage."
    CDPATH='' cd -- "$directory" || die "Cannot open package directory: $directory"

    shopt -s nullglob
    local -a debs=(*.deb) rpms=(*.rpm) files=()
    local file
    if (( ${#debs[@]} > 0 && ${#rpms[@]} > 0 )); then
        die "Bundle contains both .deb and .rpm packages."
    elif (( ${#debs[@]} > 0 )); then
        files=("${debs[@]}")
    elif (( ${#rpms[@]} > 0 )); then
        files=("${rpms[@]}")
        if [[ -e docker.gpg || -L docker.gpg ]]; then files+=(docker.gpg); fi
    else
        die "No .deb or .rpm packages found in $directory."
    fi
    for file in "${files[@]}"; do
        [[ -f "$file" && ! -L "$file" ]] || die "Invalid bundle file: $file"
    done
    verify_bundle "$allow_unverified" "${files[@]}"
    require_root

    if (( ${#debs[@]} > 0 )); then
        log "Installing local DEB packages…"
        install_local_debs "${debs[@]/#/./}" || exit "$?"
    else
        if [[ -f docker.gpg ]]; then
            if command -v gpg >/dev/null; then
                verify_key_fingerprint docker.gpg "$RPM_KEY_FINGERPRINT"
            else
                warn "gpg is missing. The bundled key fingerprint could not be verified."
            fi
            as_root rpm --import ./docker.gpg || die "Failed to import the bundled Docker key."
            rpm -K "${rpms[@]/#/./}" || die "RPM verification failed."
        else
            warn "No docker.gpg in bundle. RPM signatures were not verified by the installer."
        fi
        log "Installing local RPM packages…"
        as_root dnf --cacheonly --disablerepo='*' install -y "${rpms[@]/#/./}" \
            || die "Offline DNF install failed. Check the bundle architecture and install required OS dependencies first."
    fi

    enable_docker
    log "Docker installed successfully (offline)!"
)

main() {
    if (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 3) )); then
        die "Bash 4.3 or newer is required (found $BASH_VERSION)."
    fi
    case "${1:-}" in
        online) shift; run_online "$@" ;;
        prepare) shift; run_prepare "$@" ;;
        offline) shift; run_offline "$@" ;;
        *) run_online "$@" ;;
    esac
}

main "$@"
