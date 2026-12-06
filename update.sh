#!/bin/bash

red='\033[0;31m'
green='\033[0;32m'
blue='\033[0;34m'
yellow='\033[0;33m'
plain='\033[0m'

xui_folder="${XUI_MAIN_FOLDER:=/usr/local/x-ui}"
xui_service="${XUI_SERVICE:=/etc/systemd/system}"
xsail_repo="${XSAIL_REPO:=tianyou-lab/x-sail-dist}"
update_work_dir=""

# Don't edit this config
b_source="${BASH_SOURCE[0]}"
while [ -h "$b_source" ]; do
    b_dir="$(cd -P "$(dirname "$b_source")" > /dev/null 2>&1 && pwd || pwd -P)"
    b_source="$(readlink "$b_source")"
    [[ $b_source != /* ]] && b_source="$b_dir/$b_source"
done
cur_dir="$(cd -P "$(dirname "$b_source")" > /dev/null 2>&1 && pwd || pwd -P)"
script_name=$(basename "$0")

# Check command exist function
_command_exists() {
    type "$1" &> /dev/null
}

# Fail, log and exit script function
_fail() {
    local msg=${1}
    echo -e "${red}${msg}${plain}"
    exit 2
}

# Records this run's outcome for the panel's web updater to poll, since it
# launches this script detached and has no other way to learn whether it
# finished. Written to a fixed path outside XUI_MAIN_FOLDER so it survives
# the update regardless of what happens to that folder. The EXIT trap below
# covers every exit path in this file, including the bare `exit 1`/`exit 2`
# calls that don't go through _fail.
xui_update_run_id="${XUI_UPDATE_RUN_ID:-0}"
[[ "${xui_update_run_id}" =~ ^[0-9]+$ ]] || xui_update_run_id="0"
xui_update_status_file="${XUI_UPDATE_STATUS_FILE:-/etc/x-ui/update-status.json}"

_write_update_status() {
    local state="$1"
    local exit_code="$2"
    local status_dir
    status_dir="$(dirname "${xui_update_status_file}")"
    mkdir -p "${status_dir}" > /dev/null 2>&1
    local tmp_file="${xui_update_status_file}.tmp.$$"
    printf '{"runId":"%s","state":"%s","exitCode":%s,"finishedAt":%s}\n' \
        "${xui_update_run_id}" "${state}" "${exit_code}" "$(date +%s)" > "${tmp_file}" 2> /dev/null
    mv -f "${tmp_file}" "${xui_update_status_file}" > /dev/null 2>&1
}

_report_update_exit() {
    local code=$?
    if [[ -n "${update_work_dir}" && -d "${update_work_dir}" ]]; then
        rm -rf "${update_work_dir}" > /dev/null 2>&1 || true
    fi
    if [[ "${code}" -eq 0 ]]; then
        _write_update_status "success" "0"
    else
        _write_update_status "failed" "${code}"
    fi
}
trap _report_update_exit EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

# check root
[[ $EUID -ne 0 ]] && _fail "FATAL ERROR: Please run this script with root privilege."

if _command_exists curl; then
    curl_bin=$(which curl)
else
    _fail "ERROR: Command 'curl' not found."
fi
# The panel sets XUI_UPDATE_PROXY to its egress bridge's socks5h URL for the GitHub downloads.
# The IP lookups use plain curl so they still report this server's own address.
[[ -n "${XUI_UPDATE_PROXY}" ]] && curl_bin="${curl_bin} --proxy ${XUI_UPDATE_PROXY}"

# Check OS and set release variable
if [[ -f /etc/os-release ]]; then
    source /etc/os-release
    release=$ID
elif [[ -f /usr/lib/os-release ]]; then
    source /usr/lib/os-release
    release=$ID
else
    _fail "Failed to check the system OS, please contact the author!"
fi
echo "The OS release is: $release"

arch() {
    case "$(uname -m)" in
        x86_64 | x64 | amd64) echo 'amd64' ;;
        i*86 | x86) echo '386' ;;
        armv8* | armv8 | arm64 | aarch64) echo 'arm64' ;;
        armv7* | armv7 | arm) echo 'armv7' ;;
        armv6* | armv6) echo 'armv6' ;;
        armv5* | armv5) echo 'armv5' ;;
        s390x) echo 's390x' ;;
        *) echo -e "${red}Unsupported CPU architecture!${plain}" && rm -f "${cur_dir}/${script_name}" > /dev/null 2>&1 && exit 2 ;;
    esac
}

echo "Arch: $(arch)"

gen_random_string() {
    local length="$1"
    openssl rand -base64 $((length * 2)) \
        | tr -dc 'a-zA-Z0-9' \
        | head -c "$length"
}

xui_env_file_path() {
    case "${release}" in
        ubuntu | debian | armbian)
            echo "/etc/default/x-ui"
            ;;
        arch | manjaro | parch | alpine)
            echo "/etc/conf.d/x-ui"
            ;;
        *)
            echo "/etc/sysconfig/x-ui"
            ;;
    esac
}

load_xui_env() {
    local env_file
    env_file="$(xui_env_file_path)"
    if [[ -r "$env_file" ]]; then
        set -a
        # shellcheck disable=SC1090
        source "$env_file"
        set +a
    fi
}

install_base() {
    echo -e "${green}Updating and install dependency packages...${plain}"
    case "${release}" in
        ubuntu | debian | armbian)
            apt-get update > /dev/null 2>&1 && apt-get install -y -q cron curl tar tzdata socat openssl > /dev/null 2>&1
            ;;
        fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol)
            dnf makecache -y > /dev/null 2>&1 && dnf install -y -q cronie curl tar tzdata socat openssl > /dev/null 2>&1
            ;;
        centos)
            if [[ "${VERSION_ID}" =~ ^7 ]]; then
                yum makecache -y > /dev/null 2>&1 && yum install -y -q cronie curl tar tzdata socat openssl > /dev/null 2>&1
            else
                dnf makecache -y > /dev/null 2>&1 && dnf install -y -q cronie curl tar tzdata socat openssl > /dev/null 2>&1
            fi
            ;;
        arch | manjaro | parch)
            pacman -Sy --noconfirm cronie curl tar tzdata socat openssl > /dev/null 2>&1
            ;;
        opensuse-tumbleweed | opensuse-leap)
            zypper refresh > /dev/null 2>&1 && zypper -q install -y cron curl tar timezone socat openssl > /dev/null 2>&1
            ;;
        alpine)
            apk update > /dev/null 2>&1 && apk add dcron curl tar tzdata socat openssl > /dev/null 2>&1
            ;;
        *)
            apt-get update > /dev/null 2>&1 && apt install -y -q cron curl tar tzdata socat openssl > /dev/null 2>&1
            ;;
    esac
}

config_after_update() {
    local panel_needs_restart=0

    echo -e "${yellow}x-ui settings:${plain}"
    ${xui_folder}/x-ui setting -show true

    # Properly detect empty cert by checking if cert: line exists and has content after it
    local existing_cert=$(${xui_folder}/x-ui setting -getCert true 2> /dev/null | grep 'cert:' | awk -F': ' '{print $2}' | tr -d '[:space:]')
    local settings existing_webBasePath
    if ! settings=$("${xui_folder}/x-ui" setting -show true) ||
        ! existing_webBasePath=$(printf '%s\n' "$settings" | awk '
            /^get .* failed, error info:/ { failed = 1 }
            /^hasDefaultCredential: (true|false)$/ { credentials++ }
            /^port: [0-9]+$/ { ports++ }
            /^webBasePath:/ { paths++; sub(/^webBasePath: ?/, ""); path = $0 }
            END {
                if (failed || credentials != 1 || ports != 1 || paths != 1 || (path != "" && path !~ /^\//)) exit 1
                print path
            }'); then
        echo -e "${red}Unable to read webBasePath; leaving existing settings unchanged.${plain}" >&2
        return 1
    fi
    existing_webBasePath=${existing_webBasePath#/}
    local existing_port=$(printf '%s\n' "$settings" | awk '/^port: / {print $2}')

    # Get server IP
    local URL_lists=(
        "https://api4.ipify.org"
        "https://ipv4.icanhazip.com"
        "https://v4.api.ipinfo.io/ip"
        "https://ipv4.myexternalip.com/raw"
        "https://4.ident.me"
        "https://check-host.net/ip"
    )
    local server_ip=""
    for ip_address in "${URL_lists[@]}"; do
        local response=$(curl -s -w "\n%{http_code}" --max-time 3 "${ip_address}" 2> /dev/null)
        local http_code=$(echo "$response" | tail -n1)
        local ip_result=$(echo "$response" | head -n-1 | tr -d '[:space:]"')
        if [[ "${http_code}" == "200" && "${ip_result}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            server_ip="${ip_result}"
            break
        fi
    done

    # Only used to print the access URL; never prompt, the web updater has no TTY.
    if [[ -z "$server_ip" ]]; then
        server_ip=$(hostname -I 2> /dev/null | awk '{print $1}')
        server_ip="${server_ip:-<server-ip>}"
    fi

    # Only an unset or default root path needs initialization.
    if [[ -z "$existing_webBasePath" ]]; then
        echo -e "${yellow}WebBasePath is missing or set to root. Generating a new one...${plain}"
        local config_webBasePath=$(gen_random_string 18)
        ${xui_folder}/x-ui setting -webBasePath "${config_webBasePath}"
        existing_webBasePath="${config_webBasePath}"
        panel_needs_restart=1
        echo -e "${green}New WebBasePath: ${config_webBasePath}${plain}"
    fi

    # An update only updates the panel: TLS stays exactly as configured. Set it up
    # explicitly from the x-ui menu (SSL Certificate Management).
    local access_scheme="http" access_host="${server_ip}"
    if [[ -n "$existing_cert" ]]; then
        access_scheme="https"
        access_host=$(basename "$(dirname "$existing_cert")")
    fi
    echo ""
    echo -e "${green}═══════════════════════════════════════════${plain}"
    echo -e "${green}     Panel Access Information              ${plain}"
    echo -e "${green}═══════════════════════════════════════════${plain}"
    echo -e "${green}Access URL: ${access_scheme}://${access_host}:${existing_port}/${existing_webBasePath}${plain}"
    echo -e "${green}═══════════════════════════════════════════${plain}"
    if [[ -z "$existing_cert" ]]; then
        echo -e "${yellow}No SSL certificate is configured; the panel is served over HTTP.${plain}"
        echo -e "${yellow}Run 'x-ui' and choose SSL Certificate Management to set one up.${plain}"
    fi

    if [[ "$panel_needs_restart" -eq 1 ]]; then
        echo -e "${yellow}Restarting panel to apply the new web base path...${plain}"
        systemctl restart x-ui 2> /dev/null || rc-service x-ui restart 2> /dev/null
    fi
}

# Delegate only to releases that can honor and persist the administrator's choice.
setup_fail2ban() {
    if [[ ! -x /usr/bin/x-ui ]] || ! grep -Fq 'setup_fail2ban_for_lifecycle()' /usr/bin/x-ui; then
        echo -e "${yellow}This release does not support the persistent IP Limit setup policy. Skipping automatic setup.${plain}"
        return 0
    fi
    if ! /usr/bin/x-ui setup-fail2ban update; then
        echo -e "${yellow}Fail2ban setup did not finish. Use the IP Limit menu to check its configuration.${plain}"
    fi
    return 0
}

# The hardened unit makes /usr, /boot, /efi and /etc read-only. The panel's own
# updater is expected to escape that sandbox by running this script through a
# transient systemd-run unit; when systemd-run is unavailable it starts this
# script as a plain child instead, and that child inherits the sandbox and then
# cannot write anything this update needs. Say so once, up front, instead of
# dying partway through with "Failed to download x-ui".
require_writable_update_paths() {
    local dir probe
    for dir in "${xui_folder%/*}" "/usr/bin"; do
        [[ -n "$dir" && -d "$dir" ]] || continue
        probe="${dir}/.x-ui-write-test.$$"
        # A real write test rather than [[ -w ]]: this runs as root, where a
        # permission bit means little and the test only reflects the file mode
        # and the mount flags, not an immutable attribute or a full filesystem.
        if ! : > "$probe" 2> /dev/null; then
            _fail "ERROR: ${dir} is not writable for this process (read-only mount, attribute or full filesystem). The panel's fallback updater cannot run inside the hardened systemd sandbox; update from the panel UI (which uses systemd-run) or run 'x-ui update' in a shell."
        fi
        rm -f "$probe"
    done
}

# Major version of the local systemd, 0 when it cannot be determined. The
# SystemCallFilter=@system-service group only exists from systemd 239 on (other
# @-named groups exist since 231); on older versions an unknown group is not
# ignored safely, the filter stays in force and leaves a whitelist the panel
# cannot run under.
_xui_systemd_major_version() {
    local version=""
    if command -v systemctl > /dev/null 2>&1; then
        version="$(systemctl --version 2>/dev/null | awk 'NR == 1 {print $2}')"
    fi
    if [[ ! "$version" =~ ^[0-9]+$ ]]; then
        echo 0
        return 0
    fi
    echo "$version"
}

# The shipped units list hardening that older systemd does not know: the
# directive is logged and ignored at load time rather than rejected, so the
# panel still starts, only without that protection. Each entry is the systemd
# release that introduced the directive (systemd.exec(5)); everything else in
# the unit predates the oldest systemd install.sh supports (CentOS 7 has 219).
# SystemCallFilter= is listed because the drop-in only writes it from 239 on.
_xui_warn_unsupported_hardening() {
    local version entry missing=""
    version="$(_xui_systemd_major_version)"
    [[ "$version" -gt 0 ]] || return 0
    for entry in RestrictRealtime:231 ReadWritePaths:231 ProtectKernelTunables:232 \
        ProtectKernelModules:232 RestrictNamespaces:233 LockPersonality:235 \
        SystemCallFilter:239 ProtectHostname:242 RestrictSUIDSGID:242 \
        ProtectKernelLogs:244 ProtectClock:245; do
        if [[ "$version" -lt "${entry##*:}" ]]; then
            missing="${missing:+$missing, }${entry%%:*} (${entry##*:})"
        fi
    done
    [[ -n "$missing" ]] || return 0
    echo -e "${yellow}Note: systemd ${version} ignores part of the hardening in x-ui.service; the panel still starts.${plain}"
    echo "      Not applied, needs a newer systemd: ${missing}."
    if [[ "$version" -lt 231 ]]; then
        echo "      The panel's folders stay writable through ReadWriteDirectories=, the alias this script installs."
    fi
    echo "      The rest of the hardening is in force. Upgrade systemd to apply the above."
    return 0
}

# ProtectSystem=full makes /usr, /boot, /efi and /etc read-only. ProtectSystem=
# strict would make the whole hierarchy read-only (only the kernel API
# filesystems stay as they are), and that would break the panel's own use of
# /tmp. The panel's stores are configurable (XUI_DB_FOLDER, XUI_LOG_FOLDER,
# XUI_BIN_FOLDER), and XUI_MAIN_FOLDER is the folder install.sh/update.sh place
# the files in -- the unit's WorkingDirectory on a stock install, and what a
# relative XUI_BIN_FOLDER is resolved against. So a hard-coded list in the unit
# either misses a relocated store -- the panel then cannot write its own SQLite
# database and sits in a Restart=on-failure loop -- or forces the operator to
# edit a file that every install/update overwrites from the release tarball.
# install.sh and update.sh therefore regenerate the drop-in from the folders
# actually in use, and the unit's own ReadWritePaths only carry the
# plain-install defaults. A relocated store means re-running install or update:
# the drop-in is only written here.
_xui_service_write_paths_dropin() {
    # $1 is the env file to resolve the XUI_* folders from; callers pass nothing
    # and get the OS-specific path the unit itself uses.
    local env_file="${1:-}"
    local dropin_dir dropin temp_file
    local db_folder log_folder bin_folder main_folder
    local path line="" whitespace_paths="" seen_paths="" escaped_path

    if [[ -z "$env_file" ]]; then
        env_file="$(xui_env_file_path)"
    fi
    if [[ -r "$env_file" ]]; then
        set -a
        # shellcheck disable=SC1090
        source "$env_file"
        set +a
    fi

    # XUI_* wins over the script's own default: the unit hands that same env
    # file to the panel through EnvironmentFile=, so these are the folders it
    # will actually use.
    main_folder="${XUI_MAIN_FOLDER:-${xui_folder}}"
    db_folder="${XUI_DB_FOLDER:-/etc/x-ui}"
    log_folder="${XUI_LOG_FOLDER:-/var/log/x-ui}"
    # An empty XUI_BIN_FOLDER resolves to "bin" relative to the panel's working
    # directory, which the unit sets to the main folder.
    bin_folder="${XUI_BIN_FOLDER:-bin}"
    if [[ "$bin_folder" != /* ]]; then
        bin_folder="${main_folder%/}/${bin_folder#./}"
    fi

    for path in "$db_folder" "$log_folder" "$bin_folder" "$main_folder"; do
        [[ "$path" == /* ]] || continue
        # ReadWritePaths= is a whitespace-separated list, and a folder whose
        # name contains whitespace cannot be written into it without relying on
        # quoting. A wrong entry makes systemd reject the whole drop-in and the
        # panel would not start, so leave such a folder out and say so instead.
        if [[ "$path" != "${path//[[:space:]]/}" ]]; then
            whitespace_paths="${whitespace_paths:+$whitespace_paths }$path"
            continue
        fi
        case " $seen_paths " in
            *" $path "*) continue ;;
        esac
        seen_paths="${seen_paths}${seen_paths:+ }$path"
        # systemd expands %-specifiers in unit files, so a folder name carrying
        # a literal % has to be written as %%, or the entry stops naming the
        # folder systemd is meant to keep writable.
        escaped_path="${path//%/%%}"
        line="${line} -${escaped_path}"
    done
    if [[ -n "$whitespace_paths" ]]; then
        echo "Warning: these folders contain whitespace and were left out of" >&2
        echo "         10-xui-sandbox.conf: $whitespace_paths" >&2
        echo "         The panel cannot write to them under the unit's sandbox." >&2
    fi
    line="${line# }"
    [[ -n "$line" ]] || return 1

    dropin_dir="${xui_service}/x-ui.service.d"
    dropin="${dropin_dir}/10-xui-sandbox.conf"
    temp_file="${dropin}.tmp.$$"

    mkdir -p "$dropin_dir" || return 1
    cat > "$temp_file" << EOF
# Regenerated by install.sh/update.sh on every install and update: edits here
# are lost, and the list only reflects the XUI_* variables read from
# ${env_file} at that moment. Re-run install/update after moving a store.
# It lists the folders the panel writes to. Put local additions in their own
# drop-in, for example 20-x-ui-local.conf, which nothing here touches.
[Service]
ReadWritePaths=${line}
ReadWriteDirectories=${line}
EOF
    if [[ "$(_xui_systemd_major_version)" -ge 239 ]]; then
        cat >> "$temp_file" << 'EOF'
# @system-service needs systemd >= 239; on older versions the unknown group
# would leave the panel with a filter it cannot start under (x-ui.service.*).
SystemCallFilter=@system-service
SystemCallErrorNumber=EPERM
EOF
    fi
    if [[ ! -s "$temp_file" ]]; then
        rm -f "$temp_file"
        return 1
    fi
    chmod 644 "$temp_file"
    mv -f "$temp_file" "$dropin" || { rm -f "$temp_file"; return 1; }
    if command -v systemctl > /dev/null 2>&1; then
        systemctl daemon-reload > /dev/null 2>&1 || true
    fi
    return 0
}

# Lands a systemd unit file at ${xui_service}/x-ui.service via a temp file +
# atomic mv, so a failed cp/curl or an interrupted mv never leaves a
# truncated unit file at the live path -- systemd would then fail to parse
# it on the next daemon-reload/start. Same pattern already used for
# /usr/bin/x-ui elsewhere in this script. source_is_url picks cp (from a
# file already extracted from the release tarball) vs curl (GitHub fallback).
_install_xui_service_unit() {
    local source="$1"
    local source_is_url="$2"
    local dest="${xui_service}/x-ui.service"
    local temp_file="${dest}.tmp.$$"

    rm -f "$temp_file"
    if [[ "$source_is_url" == "true" ]]; then
        ${curl_bin} -fLRo "$temp_file" "$source" > /dev/null 2>&1
    else
        cp -f "$source" "$temp_file" > /dev/null 2>&1
    fi
    if [[ $? -ne 0 ]]; then
        rm -f "$temp_file"
        return 1
    fi
    if [[ ! -s "$temp_file" ]]; then
        rm -f "$temp_file"
        return 1
    fi
    mv -f "$temp_file" "$dest"
    if [[ $? -ne 0 ]]; then
        rm -f "$temp_file"
        return 1
    fi
    if ! _xui_service_write_paths_dropin; then
        echo -e "${yellow}Warning: could not refresh ${xui_service}/x-ui.service.d/10-xui-sandbox.conf.${plain}"
        echo -e "${yellow}If XUI_DB_FOLDER or XUI_LOG_FOLDER points outside /etc/x-ui and /var/log/x-ui, the panel may not be able to write to it under ProtectSystem=full.${plain}"
    fi
    _xui_warn_unsupported_hardening
    return 0
}

# Older tags predate some of these files (x-ui.rc arrived in v2.8.4). Serving
# main's copy against an old binary is the mismatch this pinning exists to
# prevent, so probe before the old install is removed and refuse the tag.
require_repo_files() {
    local ref="$1" name status
    shift
    [[ "${ref}" == "main" ]] && return 0
    for name in "$@"; do
        status=$(${curl_bin} -sIL --retry 3 --connect-timeout 15 -o /dev/null -w '%{http_code}' "https://raw.githubusercontent.com/${xsail_repo}/${ref}/${name}")
        if [[ "${status}" != "200" ]]; then
            _fail "ERROR: ${name} is not available for ${ref} in ${xsail_repo} (HTTP ${status}). The current installation is untouched."
        fi
    done
}

# Downloads the matching X-Sail release archive into $work_dir, trying our
# canonical versioned naming first and falling back to legacy archive names.
download_xsail_archive() {
    local tag="$1"
    local arch_name="$2"
    local work_dir="$3"
    local base_url="https://github.com/${xsail_repo}/releases/download/${tag}"
    local candidates=(
        "X-Sail-${tag}-linux-${arch_name}.tar.gz"
        "X-Sail-linux-${arch_name}.tar.gz"
        "x-sail-linux-${arch_name}.tar.gz"
        "x-ui-linux-${arch_name}.tar.gz"
    )
    local asset http_code target
    for asset in "${candidates[@]}"; do
        target="${work_dir}/${asset}"
        rm -f "${target}"
        http_code=$(${curl_bin} -sL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 600 -o "${target}" -w '%{http_code}' "${base_url}/${asset}" 2> /dev/null)
        if [[ "${http_code}" == "200" && -s "${target}" ]]; then
            DOWNLOADED_ASSET="${asset}"
            DOWNLOADED_ARCHIVE="${target}"
            return 0
        fi
        rm -f "${target}"
    done
    return 1
}

# Verifies SHA256 using <asset>.sha256 first, falling back to SHA256SUMS.
# A checksum mismatch or transport error always aborts before stopping x-ui.
verify_xsail_checksum() {
    local tag="$1"
    local asset="$2"
    local archive="$3"
    local work_dir="$4"
    local base_url="https://github.com/${xsail_repo}/releases/download/${tag}"
    local sidecar_file="${work_dir}/${asset}.sha256"
    local sums_file="${work_dir}/SHA256SUMS"
    local expected_sha256="" actual_sha256="" sidecar_code="" sums_code=""

    rm -f "${sidecar_file}" "${sums_file}"
    sidecar_code=$(${curl_bin} -sL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 60 -o "${sidecar_file}" -w '%{http_code}' "${base_url}/${asset}.sha256" 2> /dev/null)
    if [[ "${sidecar_code}" == "200" && -s "${sidecar_file}" ]]; then
        expected_sha256=$(awk 'NR == 1 {print tolower($1)}' "${sidecar_file}")
    elif [[ "${sidecar_code}" == "404" ]]; then
        rm -f "${sidecar_file}"
        sums_code=$(${curl_bin} -sL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 60 -o "${sums_file}" -w '%{http_code}' "${base_url}/SHA256SUMS" 2> /dev/null)
        if [[ "${sums_code}" == "200" && -s "${sums_file}" ]]; then
            expected_sha256=$(awk -v f="${asset}" '{gsub(/^\*/, "", $2); if ($2 == f || $2 == "./" f) {print tolower($1); exit}}' "${sums_file}")
        elif [[ "${sums_code}" != "404" ]]; then
            _fail "ERROR: Failed to download SHA256SUMS for ${asset} (HTTP ${sums_code})"
        fi
    else
        _fail "ERROR: Failed to download the checksum for ${asset} (HTTP ${sidecar_code})"
    fi

    if [[ -z "${expected_sha256}" ]]; then
        echo -e "${yellow}No checksum published for ${asset} in ${tag}, skipping verification${plain}"
        return 0
    fi

    actual_sha256=$(sha256sum "${archive}" | awk '{print tolower($1)}')
    if [[ ! "${expected_sha256}" =~ ^[0-9a-f]{64}$ || "${expected_sha256}" != "${actual_sha256}" ]]; then
        _fail "ERROR: Checksum mismatch for ${asset}: expected ${expected_sha256:-<none>}, got ${actual_sha256}"
    fi
    echo -e "${green}Checksum verified (${asset}): ${actual_sha256}${plain}"
}

update_x-ui() {
    local requested_tag="${1:-}"
    local arch_name
    arch_name="$(arch)"

    cd "${xui_folder%/*}/" || _fail "ERROR: Parent directory of ${xui_folder} is missing"

    load_xui_env

    if [ -f "${xui_folder}/x-ui" ]; then
        current_xui_version=$(${xui_folder}/x-ui -v)
        echo -e "${green}Current X-Sail version: ${current_xui_version}${plain}"
    else
        _fail "ERROR: Current X-Sail binary not found at ${xui_folder}/x-ui"
    fi

    echo -e "${green}Checking X-Sail release from ${xsail_repo}...${plain}"

    # Positional arg or XUI_UPDATE_TAG targets a specific release tag (e.g.
    # v3.12.1 or dev-latest). Empty resolves the latest stable release.
    if [[ -n "${requested_tag}" ]]; then
        tag_version="${requested_tag}"
        echo -e "${green}Using requested tag: ${tag_version}${plain}"
    elif [[ -n "${XUI_UPDATE_TAG}" ]]; then
        tag_version="${XUI_UPDATE_TAG}"
        echo -e "${green}Using update tag: ${tag_version}${plain}"
    else
        tag_version=$(${curl_bin} -Ls "https://api.github.com/repos/${xsail_repo}/releases/latest" 2> /dev/null | grep '"tag_name":' | sed -E 's/.*"([^"]+)".*/\1/')
        if [[ -z "$tag_version" ]]; then
            _fail "ERROR: Failed to fetch X-Sail latest release from ${xsail_repo}; please check GitHub API access"
        fi
    fi
    echo -e "Target X-Sail version: ${tag_version} (arch: ${arch_name}), preparing update..."

    script_ref="${tag_version}"
    if [[ "${tag_version}" == "dev-latest" ]]; then
        script_ref="main"
    fi

    update_work_dir="$(mktemp -d "${xui_folder%/*}/.x-sail-update.XXXXXX")" || _fail "ERROR: Failed to create staging directory"

    DOWNLOADED_ASSET=""
    DOWNLOADED_ARCHIVE=""
    if ! download_xsail_archive "${tag_version}" "${arch_name}" "${update_work_dir}"; then
        _fail "ERROR: Failed to download X-Sail ${tag_version} (${arch_name}) from https://github.com/${xsail_repo}/releases/tag/${tag_version}"
    fi
    echo -e "${green}Downloaded ${DOWNLOADED_ASSET}${plain}"

    verify_xsail_checksum "${tag_version}" "${DOWNLOADED_ASSET}" "${DOWNLOADED_ARCHIVE}" "${update_work_dir}"

    # Extract and validate archive layout BEFORE stopping the running service,
    # so a corrupt or incompatible tarball leaves the live panel untouched.
    local extract_dir="${update_work_dir}/extract"
    mkdir -p "${extract_dir}"
    if ! tar -xzf "${DOWNLOADED_ARCHIVE}" -C "${extract_dir}" > /dev/null 2>&1; then
        _fail "ERROR: Failed to extract ${DOWNLOADED_ASSET}; existing installation is untouched"
    fi

    local src_dir=""
    local cand
    for cand in "${extract_dir}/X-Sail" "${extract_dir}/x-ui" "${extract_dir}/x-sail" "${extract_dir}"; do
        if [[ -s "${cand}/x-ui" ]]; then
            src_dir="${cand}"
            break
        fi
    done
    if [[ -z "${src_dir}" ]]; then
        _fail "ERROR: Archive ${DOWNLOADED_ASSET} does not contain an x-ui binary; existing installation is untouched"
    fi
    chmod +x "${src_dir}/x-ui" > /dev/null 2>&1

    # Download Alpine init script before stopping x-ui (in case egress proxy stops with x-ui).
    if [[ $release == "alpine" ]]; then
        echo -e "${green}Downloading startup unit x-ui.rc...${plain}"
        xui_rc_temp="/etc/init.d/x-ui.tmp.$$"
        rm -f "${xui_rc_temp}"
        ${curl_bin} -fLRo "${xui_rc_temp}" "https://raw.githubusercontent.com/${xsail_repo}/${script_ref}/x-ui.rc" > /dev/null 2>&1 || \
            ${curl_bin} -fLRo "${xui_rc_temp}" "https://raw.githubusercontent.com/${xsail_repo}/main/x-ui.rc" > /dev/null 2>&1
        if [[ ! -s "${xui_rc_temp}" ]]; then
            rm -f "${xui_rc_temp}"
            _fail "ERROR: Failed to download startup unit x-ui.rc from ${xsail_repo}"
        fi
    fi

    if [[ ! -d "${xui_folder}" ]]; then
        _fail "ERROR: X-Sail directory ${xui_folder} not found."
    fi

    echo -e "${green}Stopping x-ui...${plain}"
    if [[ $release == "alpine" ]]; then
        if [ -f "/etc/init.d/x-ui" ]; then
            rc-service x-ui stop > /dev/null 2>&1
            rc-update del x-ui > /dev/null 2>&1
        else
            _fail "ERROR: x-ui service unit not installed."
        fi
    else
        if [ -f "${xui_service}/x-ui.service" ]; then
            systemctl stop x-ui > /dev/null 2>&1
            systemctl disable x-ui > /dev/null 2>&1
        else
            _fail "ERROR: x-ui systemd unit not installed."
        fi
    fi

    # Stop leftover sidecars so the restarted panel spawns clean instances.
    pkill -f 'mtg-linux-[^ ]* run ' > /dev/null 2>&1 || true
    pkill -f 'tuic-server.*-c .*bin/tuic/tuic_[0-9]+\.json' > /dev/null 2>&1 || true

    # Keep a temporary backup of the previous binary for rollback on migration failure.
    cp -f "${xui_folder}/x-ui" "${update_work_dir}/x-ui.prev" > /dev/null 2>&1 || true

    echo -e "${green}Installing new X-Sail ${tag_version} files...${plain}"
    mkdir -p "${xui_folder}/bin"

    if ! cp -f "${src_dir}/x-ui" "${xui_folder}/x-ui"; then
        cp -f "${update_work_dir}/x-ui.prev" "${xui_folder}/x-ui" > /dev/null 2>&1 || true
        _fail "ERROR: Failed to install new x-ui binary"
    fi
    chmod +x "${xui_folder}/x-ui"

    # Update shipped bin/ assets while preserving existing config.json and any extra geo files.
    if [[ -d "${src_dir}/bin" ]]; then
        local f base
        for f in "${src_dir}/bin/"*; do
            [[ -e "$f" ]] || continue
            base="$(basename "$f")"
            [[ "$base" == "config.json" ]] && continue
            rm -rf "${xui_folder}/bin/${base}"
            cp -a "$f" "${xui_folder}/bin/${base}"
        done
    fi

    # ARM32 naming convention expected by internal/xray/process.go.
    if [[ "${arch_name}" == "armv5" || "${arch_name}" == "armv6" || "${arch_name}" == "armv7" ]]; then
        if [[ -f "${xui_folder}/bin/xray-linux-${arch_name}" ]]; then
            mv -f "${xui_folder}/bin/xray-linux-${arch_name}" "${xui_folder}/bin/xray-linux-arm32" > /dev/null 2>&1
            chmod +x "${xui_folder}/bin/xray-linux-arm32" > /dev/null 2>&1
        fi
        if [[ -f "${xui_folder}/bin/mtg-linux-${arch_name}" ]]; then
            mv -f "${xui_folder}/bin/mtg-linux-${arch_name}" "${xui_folder}/bin/mtg-linux-arm" > /dev/null 2>&1
            chmod +x "${xui_folder}/bin/mtg-linux-arm" > /dev/null 2>&1
        fi
    fi

    chmod +x "${xui_folder}/x-ui" "${xui_folder}/bin/xray-linux-"* > /dev/null 2>&1 || true
    chmod +x "${xui_folder}/bin/mtg-linux-"* > /dev/null 2>&1 || true
    chmod +x "${xui_folder}/bin/tuic-server" > /dev/null 2>&1 || true

    # Copy service templates and ops scripts if present in the tarball.
    local template
    for template in x-ui.service x-ui.service.debian x-ui.service.arch x-ui.service.rhel; do
        if [[ -f "${src_dir}/${template}" && ! "${xui_folder}/${template}" -ef "${xui_service}/x-ui.service" ]]; then
            cp -f "${src_dir}/${template}" "${xui_folder}/${template}"
        fi
    done
    if [[ -d "${src_dir}/ops" ]]; then
        mkdir -p "${xui_folder}/ops"
        cp -a "${src_dir}/ops/." "${xui_folder}/ops/"
        chmod +x "${xui_folder}/ops/"*.sh > /dev/null 2>&1 || true
    fi

    # Install matching x-ui.sh CLI menu script when bundled.
    if [[ -s "${src_dir}/x-ui.sh" ]]; then
        echo -e "${green}Installing x-ui.sh script...${plain}"
        cp -f "${src_dir}/x-ui.sh" "${xui_folder}/x-ui.sh"
        local xui_script_temp="/usr/bin/x-ui-temp.$$"
        if ! cp -f "${src_dir}/x-ui.sh" "${xui_script_temp}" || ! mv -f "${xui_script_temp}" /usr/bin/x-ui; then
            rm -f "${xui_script_temp}"
            _fail "ERROR: Failed to install /usr/bin/x-ui script"
        fi
        chmod +x "${xui_folder}/x-ui.sh" /usr/bin/x-ui > /dev/null 2>&1
    fi

    mkdir -p /var/log/x-ui > /dev/null 2>&1
    chown -R root:root "${xui_folder}" > /dev/null 2>&1

    if [ -f "${xui_folder}/bin/config.json" ]; then
        chmod 640 "${xui_folder}/bin/config.json" > /dev/null 2>&1
    fi

    # Run database schema migrations before restarting the service.
    echo -e "${green}Migrating database...${plain}"
    if ! "${xui_folder}/x-ui" migrate; then
        if [[ -s "${update_work_dir}/x-ui.prev" ]]; then
            echo -e "${yellow}Migration failed, restoring previous x-ui binary...${plain}"
            cp -f "${update_work_dir}/x-ui.prev" "${xui_folder}/x-ui"
            chmod +x "${xui_folder}/x-ui"
            if [[ $release == "alpine" ]]; then
                rc-update add x-ui > /dev/null 2>&1 || true
                rc-service x-ui start > /dev/null 2>&1 || true
            else
                systemctl enable x-ui > /dev/null 2>&1 || true
                systemctl start x-ui > /dev/null 2>&1 || true
            fi
        fi
        if [[ $release == "alpine" ]]; then
            rm -f "${xui_rc_temp}"
        fi
        _fail "ERROR: Database migration failed; previous binary was restored."
    fi
    setup_fail2ban

    cd "${xui_folder}" || true

    if [[ $release == "alpine" ]]; then
        echo -e "${green}Installing startup unit x-ui.rc...${plain}"
        mv -f "${xui_rc_temp}" /etc/init.d/x-ui
        if [[ $? -ne 0 ]]; then
            rm -f "${xui_rc_temp}"
            _fail "ERROR: Failed to install startup unit x-ui.rc"
        fi
        chmod +x /etc/init.d/x-ui > /dev/null 2>&1
        chown root:root /etc/init.d/x-ui > /dev/null 2>&1
        rc-update add x-ui > /dev/null 2>&1
        rc-service x-ui start > /dev/null 2>&1
    else
        service_installed=false
        if [ -f "${src_dir}/x-ui.service" ]; then
            echo -e "${green}Installing systemd unit...${plain}"
            if _install_xui_service_unit "${src_dir}/x-ui.service" "false"; then
                service_installed=true
            fi
        else
            case "${release}" in
                ubuntu | debian | armbian)
                    if [ -f "${src_dir}/x-ui.service.debian" ]; then
                        echo -e "${green}Installing debian-like systemd unit...${plain}"
                        if _install_xui_service_unit "${src_dir}/x-ui.service.debian" "false"; then
                            service_installed=true
                        fi
                    fi
                    ;;
                arch | manjaro | parch)
                    if [ -f "${src_dir}/x-ui.service.arch" ]; then
                        echo -e "${green}Installing arch-like systemd unit...${plain}"
                        if _install_xui_service_unit "${src_dir}/x-ui.service.arch" "false"; then
                            service_installed=true
                        fi
                    fi
                    ;;
                *)
                    if [ -f "${src_dir}/x-ui.service.rhel" ]; then
                        echo -e "${green}Installing rhel-like systemd unit...${plain}"
                        if _install_xui_service_unit "${src_dir}/x-ui.service.rhel" "false"; then
                            service_installed=true
                        fi
                    fi
                    ;;
            esac
        fi

        # If archive omitted unit files, refresh sandbox drop-in and keep existing unit intact.
        if [ "$service_installed" = false ]; then
            if [ -f "${xui_service}/x-ui.service" ]; then
                echo -e "${yellow}Using existing ${xui_service}/x-ui.service and refreshing sandbox drop-in...${plain}"
                _xui_service_write_paths_dropin || true
            else
                case "${release}" in
                    ubuntu | debian | armbian)
                        service_unit_url="https://raw.githubusercontent.com/${xsail_repo}/main/x-ui.service.debian"
                        ;;
                    arch | manjaro | parch)
                        service_unit_url="https://raw.githubusercontent.com/${xsail_repo}/main/x-ui.service.arch"
                        ;;
                    *)
                        service_unit_url="https://raw.githubusercontent.com/${xsail_repo}/main/x-ui.service.rhel"
                        ;;
                esac
                if ! _install_xui_service_unit "$service_unit_url" "true"; then
                    _fail "ERROR: Failed to install x-ui.service"
                fi
            fi
        fi

        chown root:root "${xui_service}/x-ui.service" > /dev/null 2>&1
        chmod 644 "${xui_service}/x-ui.service" > /dev/null 2>&1
        systemctl daemon-reload > /dev/null 2>&1
        systemctl enable x-ui > /dev/null 2>&1
        systemctl start x-ui > /dev/null 2>&1
        if ! systemctl is-active --quiet x-ui; then
            _fail "ERROR: x-ui service failed to start after update"
        fi
    fi

    config_after_update

    echo -e "${green}X-Sail ${tag_version}${plain} updating finished, it is running now..."
    echo -e ""
    echo -e "┌───────────────────────────────────────────────────────┐
│  ${blue}X-Sail (x-ui) 控制菜单命令:${plain}                           │
│                                                       │
│  ${blue}x-ui${plain}              - 打开管理菜单                      │
│  ${blue}x-ui start${plain}        - 启动面板                          │
│  ${blue}x-ui stop${plain}         - 停止面板                          │
│  ${blue}x-ui restart${plain}      - 重启面板                          │
│  ${blue}x-ui status${plain}       - 查看运行状态                      │
│  ${blue}x-ui settings${plain}     - 查看当前面板设置                  │
│  ${blue}x-ui log${plain}          - 查看运行日志                      │
│  ${blue}x-ui update${plain}       - 从 ${xsail_repo} 更新 │
│  ${blue}x-ui legacy${plain}       - 安装指定版本                      │
│  ${blue}x-ui uninstall${plain}    - 卸载面板                          │
└───────────────────────────────────────────────────────┘"
}

echo -e "${green}Running X-Sail updater (${xsail_repo})...${plain}"
require_writable_update_paths
install_base
update_x-ui "$1"
