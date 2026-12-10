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
[[ $EUID -ne 0 ]] && _fail "致命错误：请使用 root 权限运行本脚本。"

if _command_exists curl; then
    curl_bin=$(which curl)
else
    _fail "错误：未找到 curl 命令。"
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
    _fail "无法检测系统发行版，请联系维护者！"
fi
echo -e "${green}检测到操作系统：${plain}${release}"

arch() {
    case "$(uname -m)" in
        x86_64 | x64 | amd64) echo 'amd64' ;;
        i*86 | x86) echo '386' ;;
        armv8* | armv8 | arm64 | aarch64) echo 'arm64' ;;
        armv7* | armv7 | arm) echo 'armv7' ;;
        armv6* | armv6) echo 'armv6' ;;
        armv5* | armv5) echo 'armv5' ;;
        s390x) echo 's390x' ;;
        *) echo -e "${red}不支持的 CPU 架构！${plain}" && rm -f "${cur_dir}/${script_name}" > /dev/null 2>&1 && exit 2 ;;
    esac
}

echo -e "${green}系统架构：${plain}$(arch)"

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
    echo -e "${green}正在检查并更新基础依赖包...${plain}"
    case "${release}" in
        ubuntu | debian | armbian)
            apt-get update > /dev/null 2>&1 && apt-get install -y -q cron curl tar tzdata socat openssl iptables > /dev/null 2>&1
            ;;
        fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol)
            dnf makecache -y > /dev/null 2>&1 && dnf install -y -q cronie curl tar tzdata socat openssl iptables > /dev/null 2>&1
            ;;
        centos)
            if [[ "${VERSION_ID}" =~ ^7 ]]; then
                yum makecache -y > /dev/null 2>&1 && yum install -y -q cronie curl tar tzdata socat openssl iptables > /dev/null 2>&1
            else
                dnf makecache -y > /dev/null 2>&1 && dnf install -y -q cronie curl tar tzdata socat openssl iptables > /dev/null 2>&1
            fi
            ;;
        arch | manjaro | parch)
            pacman -Sy --noconfirm cronie curl tar tzdata socat openssl iptables > /dev/null 2>&1
            ;;
        opensuse-tumbleweed | opensuse-leap)
            zypper refresh > /dev/null 2>&1 && zypper -q install -y cron curl tar timezone socat openssl iptables > /dev/null 2>&1
            ;;
        alpine)
            apk update > /dev/null 2>&1 && apk add dcron curl tar tzdata socat openssl iptables > /dev/null 2>&1
            ;;
        *)
            apt-get update > /dev/null 2>&1 && apt install -y -q cron curl tar tzdata socat openssl iptables > /dev/null 2>&1
            ;;
    esac
}

config_after_update() {
    local panel_needs_restart=0

    echo -e "${yellow}当前 X-Sail 面板设置：${plain}"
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
        echo -e "${red}无法读取 webBasePath，保留现有设置未作修改。${plain}" >&2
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
        server_ip="${server_ip:-<服务器IP>}"
    fi

    # Only an unset or default root path needs initialization.
    if [[ -z "$existing_webBasePath" ]]; then
        echo -e "${yellow}检测到访问路径为空或根路径，正在生成新的安全随机路径...${plain}"
        local config_webBasePath=$(gen_random_string 18)
        ${xui_folder}/x-ui setting -webBasePath "${config_webBasePath}"
        existing_webBasePath="${config_webBasePath}"
        panel_needs_restart=1
        echo -e "${green}新访问路径: /${config_webBasePath}${plain}"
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
    echo -e "${green}     X-Sail 面板访问信息                   ${plain}"
    echo -e "${green}═══════════════════════════════════════════${plain}"
    echo -e "${green}面板访问地址: ${access_scheme}://${access_host}:${existing_port}/${existing_webBasePath}${plain}"
    echo -e "${green}═══════════════════════════════════════════${plain}"
    if [[ -z "$existing_cert" ]]; then
        echo -e "${yellow}当前未配置 SSL 证书，面板使用 HTTP 访问。${plain}"
        echo -e "${yellow}可运行 'x-sail' 并选择「SSL 证书管理」随时配置证书。${plain}"
    fi

    if [[ "$panel_needs_restart" -eq 1 ]]; then
        echo -e "${yellow}正在重启面板以应用新访问路径...${plain}"
        systemctl restart x-ui 2> /dev/null || rc-service x-ui restart 2> /dev/null
    fi
}

# Delegate only to releases that can honor and persist the administrator's choice.
setup_fail2ban() {
    local cli="/usr/bin/x-sail"
    [[ -x "$cli" ]] || cli="/usr/bin/x-ui"
    if [[ ! -x "$cli" ]] || ! grep -Fq 'setup_fail2ban_for_lifecycle()' "$cli"; then
        echo -e "${yellow}当前版本不支持持久化 IP 限制策略，已跳过自动配置。${plain}"
        return 0
    fi
    if ! "$cli" setup-fail2ban update; then
        echo -e "${yellow}Fail2ban 配置未完成，可稍后在 x-sail 菜单「IP 限制管理」中检查。${plain}"
    fi
    return 0
}

require_writable_update_paths() {
    local dir probe
    for dir in "${xui_folder%/*}" "/usr/bin"; do
        [[ -n "$dir" && -d "$dir" ]] || continue
        probe="${dir}/.x-ui-write-test.$$"
        if ! : > "$probe" 2> /dev/null; then
            _fail "错误：当前进程无法写入 ${dir}（可能处于只读挂载、不可变属性或 systemd 沙箱内）。请在面板页面升级（使用 systemd-run）或在终端执行 'x-sail update'。"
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
    echo -e "${yellow}提示：当前 systemd ${version} 会忽略 x-ui.service 中的部分沙箱加固项，不影响面板正常启动。${plain}"
    echo "      以下选项需要更高版本的 systemd：${missing}。"
    if [[ "$version" -lt 231 ]]; then
        echo "      面板目录通过 ReadWriteDirectories= 保持可写。"
    fi
    echo "      其余安全加固项均已生效。"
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
        echo "警告：以下目录名包含空格，已从 10-xui-sandbox.conf 中跳过：$whitespace_paths" >&2
        echo "      在 systemd 沙箱下，面板可能无法向这些目录写入。" >&2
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
        echo -e "${yellow}警告：无法刷新 ${xui_service}/x-ui.service.d/10-xui-sandbox.conf。${plain}"
        echo -e "${yellow}如修改过 XUI_DB_FOLDER 或 XUI_LOG_FOLDER，请检查目录可写权限。${plain}"
    fi
    _xui_warn_unsupported_hardening
    return 0
}

require_repo_files() {
    local ref="$1" name status
    shift
    [[ "${ref}" == "main" ]] && return 0
    for name in "$@"; do
        status=$(${curl_bin} -sIL --retry 3 --connect-timeout 15 -o /dev/null -w '%{http_code}' "https://raw.githubusercontent.com/${xsail_repo}/${ref}/${name}")
        if [[ "${status}" != "200" ]]; then
            _fail "错误：${xsail_repo} 的 ${ref} 版本缺少文件 ${name}（HTTP ${status}），现有安装未受影响。"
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
            _fail "错误：下载 ${asset} 的 SHA256SUMS 校验文件失败（HTTP ${sums_code}）"
        fi
    else
        _fail "错误：下载 ${asset} 的校验文件失败（HTTP ${sidecar_code}）"
    fi

    if [[ -z "${expected_sha256}" ]]; then
        echo -e "${yellow}版本 ${tag} 未发布 ${asset} 的校验文件，跳过校验${plain}"
        return 0
    fi

    actual_sha256=$(sha256sum "${archive}" | awk '{print tolower($1)}')
    if [[ ! "${expected_sha256}" =~ ^[0-9a-f]{64}$ || "${expected_sha256}" != "${actual_sha256}" ]]; then
        _fail "错误：${asset} SHA256 校验不匹配：期望 ${expected_sha256:-<无>}，实际 ${actual_sha256}"
    fi
    echo -e "${green}安装包 SHA256 校验通过（${asset}）：${actual_sha256}${plain}"
}

update_x-ui() {
    local requested_tag="${1:-}"
    local arch_name
    arch_name="$(arch)"

    cd "${xui_folder%/*}/" || _fail "错误：${xui_folder} 的父目录不存在"

    load_xui_env

    if [ -f "${xui_folder}/x-ui" ]; then
        current_xui_version=$(${xui_folder}/x-ui -v)
        echo -e "${green}当前 X-Sail 版本：${current_xui_version}${plain}"
    else
        _fail "错误：未找到当前 X-Sail 主程序 ${xui_folder}/x-ui"
    fi

    echo -e "${green}正在从 ${xsail_repo} 检查 X-Sail 发布版本...${plain}"

    # Positional arg or XUI_UPDATE_TAG targets a specific release tag (e.g.
    # v3.12.1 or dev-latest). Empty resolves the latest stable release.
    if [[ -n "${requested_tag}" ]]; then
        tag_version="${requested_tag}"
        echo -e "${green}使用指定版本标签：${tag_version}${plain}"
    elif [[ -n "${XUI_UPDATE_TAG}" ]]; then
        tag_version="${XUI_UPDATE_TAG}"
        echo -e "${green}使用目标更新标签：${tag_version}${plain}"
    else
        tag_version=$(${curl_bin} -Ls "https://api.github.com/repos/${xsail_repo}/releases/latest" 2> /dev/null | grep '"tag_name":' | sed -E 's/.*"([^"]+)".*/\1/')
        if [[ -z "$tag_version" ]]; then
            _fail "错误：无法从 ${xsail_repo} 获取 X-Sail 最新版本，请检查 GitHub 网络访问"
        fi
    fi
    echo -e "${green}目标 X-Sail 版本：${tag_version}（架构：${arch_name}），准备升级...${plain}"

    script_ref="${tag_version}"
    if [[ "${tag_version}" == "dev-latest" ]]; then
        script_ref="main"
    fi

    update_work_dir="$(mktemp -d "${xui_folder%/*}/.x-sail-update.XXXXXX")" || _fail "错误：创建临时升级目录失败"

    DOWNLOADED_ASSET=""
    DOWNLOADED_ARCHIVE=""
    if ! download_xsail_archive "${tag_version}" "${arch_name}" "${update_work_dir}"; then
        _fail "错误：下载 X-Sail ${tag_version} (${arch_name}) 失败：https://github.com/${xsail_repo}/releases/tag/${tag_version}"
    fi
    echo -e "${green}已下载安装包：${DOWNLOADED_ASSET}${plain}"

    verify_xsail_checksum "${tag_version}" "${DOWNLOADED_ASSET}" "${DOWNLOADED_ARCHIVE}" "${update_work_dir}"

    # Extract and validate archive layout BEFORE stopping the running service,
    # so a corrupt or incompatible tarball leaves the live panel untouched.
    local extract_dir="${update_work_dir}/extract"
    mkdir -p "${extract_dir}"
    if ! tar -xzf "${DOWNLOADED_ARCHIVE}" -C "${extract_dir}" > /dev/null 2>&1; then
        _fail "错误：解压 ${DOWNLOADED_ASSET} 失败，现有面板未受影响"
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
        _fail "错误：安装包 ${DOWNLOADED_ASSET} 中缺少 x-ui 主程序，现有面板未受影响"
    fi
    chmod +x "${src_dir}/x-ui" > /dev/null 2>&1

    # Download Alpine init script before stopping x-ui (in case egress proxy stops with x-ui).
    if [[ $release == "alpine" ]]; then
        echo -e "${green}正在下载 OpenRC 启动脚本 x-ui.rc...${plain}"
        xui_rc_temp="/etc/init.d/x-ui.tmp.$$"
        rm -f "${xui_rc_temp}"
        ${curl_bin} -fLRo "${xui_rc_temp}" "https://raw.githubusercontent.com/${xsail_repo}/${script_ref}/x-ui.rc" > /dev/null 2>&1 || \
            ${curl_bin} -fLRo "${xui_rc_temp}" "https://raw.githubusercontent.com/${xsail_repo}/main/x-ui.rc" > /dev/null 2>&1
        if [[ ! -s "${xui_rc_temp}" ]]; then
            rm -f "${xui_rc_temp}"
            _fail "错误：无法从 ${xsail_repo} 下载启动脚本 x-ui.rc"
        fi
    fi

    if [[ ! -d "${xui_folder}" ]]; then
        _fail "错误：未找到 X-Sail 安装目录 ${xui_folder}。"
    fi

    echo -e "${green}正在停止 x-ui 服务...${plain}"
    if [[ $release == "alpine" ]]; then
        if [ -f "/etc/init.d/x-ui" ]; then
            rc-service x-ui stop > /dev/null 2>&1
            rc-update del x-ui > /dev/null 2>&1
        else
            _fail "错误：未安装 x-ui 服务启动脚本。"
        fi
    else
        if [ -f "${xui_service}/x-ui.service" ]; then
            systemctl stop x-ui > /dev/null 2>&1
            systemctl disable x-ui > /dev/null 2>&1
        else
            _fail "错误：未安装 x-ui systemd 服务单元。"
        fi
    fi

    # Stop leftover sidecars so the restarted panel spawns clean instances.
    pkill -f 'mtg-linux-[^ ]* run ' > /dev/null 2>&1 || true
    pkill -f 'tuic-server.*-c .*bin/tuic/tuic_[0-9]+\.json' > /dev/null 2>&1 || true

    # Keep a temporary backup of the previous binary for rollback on migration failure.
    cp -f "${xui_folder}/x-ui" "${update_work_dir}/x-ui.prev" > /dev/null 2>&1 || true

    echo -e "${green}正在部署新版 X-Sail ${tag_version} 文件...${plain}"
    mkdir -p "${xui_folder}/bin"

    if ! cp -f "${src_dir}/x-ui" "${xui_folder}/x-ui"; then
        cp -f "${update_work_dir}/x-ui.prev" "${xui_folder}/x-ui" > /dev/null 2>&1 || true
        _fail "错误：安装新版 x-ui 主程序失败"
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

    # Install matching x-sail.sh CLI menu script (prefer latest main x-sail.sh, fall back to bundled x-sail.sh / x-ui.sh).
    local xui_script_src=""
    local xui_script_dl="${update_work_dir}/x-sail.sh.dl"
    local xui_script_code=""
    xui_script_code=$(${curl_bin} -sL --connect-timeout 10 --max-time 30 -o "${xui_script_dl}" -w '%{http_code}' "https://raw.githubusercontent.com/${xsail_repo}/main/x-sail.sh" 2> /dev/null || true)
    if [[ "${xui_script_code}" == "200" && -s "${xui_script_dl}" ]]; then
        xui_script_src="${xui_script_dl}"
    elif [[ -s "${src_dir}/x-sail.sh" ]]; then
        xui_script_src="${src_dir}/x-sail.sh"
    elif [[ -s "${src_dir}/x-ui.sh" ]]; then
        xui_script_src="${src_dir}/x-ui.sh"
    fi
    if [[ -n "${xui_script_src}" ]]; then
        echo -e "${green}正在更新 x-sail.sh 管理菜单脚本...${plain}"
        cp -f "${xui_script_src}" "${xui_folder}/x-sail.sh"
        ln -sf x-sail.sh "${xui_folder}/x-ui.sh" 2> /dev/null || true
        local xui_script_temp="/usr/bin/x-sail-temp.$$"
        if ! cp -f "${xui_script_src}" "${xui_script_temp}" || ! mv -f "${xui_script_temp}" /usr/bin/x-sail; then
            rm -f "${xui_script_temp}"
            _fail "错误：安装 /usr/bin/x-sail 脚本失败"
        fi
        chmod +x "${xui_folder}/x-sail.sh" /usr/bin/x-sail > /dev/null 2>&1
        ln -sf /usr/bin/x-sail /usr/bin/x-ui > /dev/null 2>&1 || true
    fi

    mkdir -p /var/log/x-ui > /dev/null 2>&1
    chown -R root:root "${xui_folder}" > /dev/null 2>&1

    if [ -f "${xui_folder}/bin/config.json" ]; then
        chmod 640 "${xui_folder}/bin/config.json" > /dev/null 2>&1
    fi

    # Run database schema migrations before restarting the service.
    echo -e "${green}正在迁移数据库...${plain}"
    if ! "${xui_folder}/x-ui" migrate; then
        if [[ -s "${update_work_dir}/x-ui.prev" ]]; then
            echo -e "${yellow}数据库迁移失败，正在回滚至升级前的 x-ui 主程序...${plain}"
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
        _fail "错误：数据库迁移失败，已恢复旧版主程序。"
    fi
    setup_fail2ban

    cd "${xui_folder}" || true

    if [[ $release == "alpine" ]]; then
        echo -e "${green}正在安装 OpenRC 启动脚本 x-ui.rc...${plain}"
        mv -f "${xui_rc_temp}" /etc/init.d/x-ui
        if [[ $? -ne 0 ]]; then
            rm -f "${xui_rc_temp}"
            _fail "错误：安装启动脚本 x-ui.rc 失败"
        fi
        chmod +x /etc/init.d/x-ui > /dev/null 2>&1
        chown root:root /etc/init.d/x-ui > /dev/null 2>&1
        rc-update add x-ui > /dev/null 2>&1
        rc-service x-ui start > /dev/null 2>&1
    else
        service_installed=false
        if [ -f "${src_dir}/x-ui.service" ]; then
            echo -e "${green}正在安装 systemd 服务单元...${plain}"
            if _install_xui_service_unit "${src_dir}/x-ui.service" "false"; then
                service_installed=true
            fi
        else
            case "${release}" in
                ubuntu | debian | armbian)
                    if [ -f "${src_dir}/x-ui.service.debian" ]; then
                        echo -e "${green}正在安装 Debian/Ubuntu systemd 服务单元...${plain}"
                        if _install_xui_service_unit "${src_dir}/x-ui.service.debian" "false"; then
                            service_installed=true
                        fi
                    fi
                    ;;
                arch | manjaro | parch)
                    if [ -f "${src_dir}/x-ui.service.arch" ]; then
                        echo -e "${green}正在安装 Arch systemd 服务单元...${plain}"
                        if _install_xui_service_unit "${src_dir}/x-ui.service.arch" "false"; then
                            service_installed=true
                        fi
                    fi
                    ;;
                *)
                    if [ -f "${src_dir}/x-ui.service.rhel" ]; then
                        echo -e "${green}正在安装 RHEL/CentOS systemd 服务单元...${plain}"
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
                echo -e "${yellow}继续使用现有 ${xui_service}/x-ui.service 并刷新沙箱 drop-in 配置...${plain}"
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
                    _fail "错误：安装 x-ui.service 失败"
                fi
            fi
        fi

        chown root:root "${xui_service}/x-ui.service" > /dev/null 2>&1
        chmod 644 "${xui_service}/x-ui.service" > /dev/null 2>&1
        systemctl daemon-reload > /dev/null 2>&1
        systemctl enable x-ui > /dev/null 2>&1
        systemctl start x-ui > /dev/null 2>&1
        if ! systemctl is-active --quiet x-ui; then
            _fail "错误：升级后 x-ui 服务启动失败"
        fi
    fi

    config_after_update

    echo -e "${green}X-Sail ${tag_version}${plain} 已升级完成并正在运行！"
    echo -e ""
    echo -e "┌───────────────────────────────────────────────────────┐
│  ${blue}X-Sail 常用管理命令（兼容 x-ui 命令）：${plain}               │
│                                                       │
│  ${blue}x-sail${plain}              - 打开管理菜单                    │
│  ${blue}x-sail start${plain}        - 启动面板                        │
│  ${blue}x-sail stop${plain}         - 停止面板                        │
│  ${blue}x-sail restart${plain}      - 重启面板                        │
│  ${blue}x-sail status${plain}       - 查看运行状态                    │
│  ${blue}x-sail settings${plain}     - 查看当前面板设置                │
│  ${blue}x-sail log${plain}          - 查看运行日志                    │
│  ${blue}x-sail update${plain}       - 从 ${xsail_repo} 更新 │
│  ${blue}x-sail legacy${plain}       - 安装指定版本                    │
│  ${blue}x-sail uninstall${plain}    - 卸载面板                        │
└───────────────────────────────────────────────────────┘"
}

# 按内存自动分档配置内核网络调优（支持 SKIP_NET_TUNING=1 / SKIP_BBR=1）
setup_network_tuning() {
    if [[ "${SKIP_NET_TUNING:-0}" == "1" ]]; then
        echo -e "${yellow}检测到 SKIP_NET_TUNING=1，已跳过内核网络调优。${plain}"
        return 0
    fi
    if ! command -v sysctl > /dev/null 2>&1; then
        echo -e "${yellow}提示：未找到 sysctl 命令，已跳过内核网络调优。${plain}"
        return 0
    fi

    local probe_path="${XSAIL_SYSCTL_PROBE_PATH:-/proc/sys/net/core/rmem_max}"
    if [[ ! -w "$probe_path" ]]; then
        echo -e "${yellow}提示：当前环境内核参数只读（如容器环境），已跳过网络调优，不影响面板运行。${plain}"
        return 0
    fi

    local sysctl_file="${XSAIL_SYSCTL_FILE:-/etc/sysctl.d/99-xsail-tuning.conf}"
    local sysctl_dir
    sysctl_dir="$(dirname "$sysctl_file")"
    if [[ ! -d "$sysctl_dir" ]] || [[ ! -w "$sysctl_dir" ]]; then
        echo -e "${yellow}提示：目录 ${sysctl_dir} 不可写，已跳过网络调优持久化。${plain}"
        return 0
    fi

    local mem_kb="${XSAIL_MEM_KB:-}"
    if [[ -z "$mem_kb" ]] && [[ -r /proc/meminfo ]]; then
        mem_kb="$(awk '/^MemTotal:/ {print $2; exit}' /proc/meminfo 2> /dev/null || true)"
    fi
    [[ "$mem_kb" =~ ^[0-9]+$ ]] || mem_kb=1048576

    local buf_max buf_def tcp_rmem_def tcp_wmem_def tcp_buf_max somaxconn backlog conntrack_max tier_label
    if (( mem_kb <= 524288 )); then
        buf_max=8388608
        buf_def=212992
        tcp_rmem_def=131072
        tcp_wmem_def=65536
        tcp_buf_max=4194304
        somaxconn=1024
        backlog=4096
        conntrack_max=65536
        tier_label="<=512MB (8MB UDP / 4MB TCP)"
    elif (( mem_kb <= 1572864 )); then
        buf_max=16777216
        buf_def=212992
        tcp_rmem_def=131072
        tcp_wmem_def=65536
        tcp_buf_max=8388608
        somaxconn=2048
        backlog=8192
        conntrack_max=131072
        tier_label="<=1.5GB (16MB UDP / 8MB TCP)"
    else
        buf_max=16777216
        buf_def=262144
        tcp_rmem_def=131072
        tcp_wmem_def=65536
        tcp_buf_max=16777216
        somaxconn=4096
        backlog=16384
        conntrack_max=262144
        tier_label=">=2GB (16MB UDP / 16MB TCP)"
    fi

    local tmp_file="${sysctl_file}.tmp.$$"
    {
        echo "# Managed by X-Sail network tuning (tier: ${tier_label})"
        echo "# Delete this file and run 'sysctl --system' to roll back."
        echo "net.core.rmem_max = ${buf_max}"
        echo "net.core.wmem_max = ${buf_max}"
        echo "net.core.rmem_default = ${buf_def}"
        echo "net.core.wmem_default = ${buf_def}"
        echo "net.ipv4.tcp_rmem = 4096 ${tcp_rmem_def} ${tcp_buf_max}"
        echo "net.ipv4.tcp_wmem = 4096 ${tcp_wmem_def} ${tcp_buf_max}"
        echo "net.ipv4.tcp_moderate_rcvbuf = 1"
        echo "net.ipv4.tcp_window_scaling = 1"
        echo "net.ipv4.tcp_slow_start_after_idle = 0"
        echo "net.ipv4.tcp_mtu_probing = 0"
        echo "net.ipv4.tcp_notsent_lowat = 4294967295"
        echo "net.ipv4.tcp_ecn = 0"
        echo "net.ipv4.tcp_fastopen = 3"
        echo "net.core.somaxconn = ${somaxconn}"
        echo "net.core.netdev_max_backlog = ${backlog}"
    } > "$tmp_file"

    local bbr_fq_enabled=0
    if [[ "${SKIP_BBR:-0}" != "1" ]]; then
        modprobe tcp_bbr 2> /dev/null || true
        local avail_cc current_cc current_qdisc
        avail_cc="$(sysctl -n net.ipv4.tcp_available_congestion_control 2> /dev/null || true)"
        current_cc="$(sysctl -n net.ipv4.tcp_congestion_control 2> /dev/null || true)"
        current_qdisc="$(sysctl -n net.core.default_qdisc 2> /dev/null || true)"
        # Preserve custom non-default congestion controls (e.g. bbrplus/bbr2/bbr3/hybla) and cake qdisc.
        if [[ -n "$current_cc" && "$current_cc" != "cubic" && "$current_cc" != "reno" && "$current_cc" != "bbr" ]]; then
            :
        elif [[ "$current_qdisc" == "cake" ]]; then
            if [[ " ${avail_cc} " == *" bbr "* ]] || [[ "$current_cc" == "bbr" ]]; then
                echo "net.ipv4.tcp_congestion_control = bbr" >> "$tmp_file"
            fi
        elif [[ " ${avail_cc} " == *" bbr "* ]] || [[ "$current_cc" == "bbr" ]]; then
            {
                echo "net.core.default_qdisc = fq"
                echo "net.ipv4.tcp_congestion_control = bbr"
            } >> "$tmp_file"
            bbr_fq_enabled=1
        fi
    fi

    local conntrack_proc="${XSAIL_CONNTRACK_PROC:-/proc/sys/net/netfilter/nf_conntrack_max}"
    if [[ -w "$conntrack_proc" ]]; then
        {
            echo "net.netfilter.nf_conntrack_max = ${conntrack_max}"
            echo "net.netfilter.nf_conntrack_udp_timeout = 30"
            echo "net.netfilter.nf_conntrack_udp_timeout_stream = 120"
        } >> "$tmp_file"
    fi

    mv -f "$tmp_file" "$sysctl_file"
    chmod 644 "$sysctl_file" 2> /dev/null || true

    # Apply the whole file first; if an older kernel rejects a single key, fall back per-key.
    if ! sysctl -p "$sysctl_file" > /dev/null 2>&1; then
        while IFS='=' read -r k v; do
            k="${k//[[:space:]]/}"
            [[ -z "$k" || "$k" == \#* ]] && continue
            v="$(printf '%s' "$v" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
            sysctl -w "${k}=${v}" > /dev/null 2>&1 || true
        done < "$sysctl_file"
    fi

    # Apply fq on the active default egress interface immediately without rebooting.
    if [[ "$bbr_fq_enabled" == "1" ]] && [[ "${XSAIL_SKIP_TC_APPLY:-0}" != "1" ]] && command -v tc > /dev/null 2>&1 && command -v ip > /dev/null 2>&1; then
        modprobe sch_fq 2> /dev/null || true
        local default_iface qdisc_dump
        default_iface="$(ip route show default 2> /dev/null | awk '/default/ {for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')"
        if [[ -n "$default_iface" ]]; then
            qdisc_dump="$(tc qdisc show dev "$default_iface" 2> /dev/null || true)"
            if grep -q '^qdisc mq ' <<< "$qdisc_dump"; then
                if ! grep -q '^qdisc fq ' <<< "$qdisc_dump"; then
                    tc qdisc replace dev "$default_iface" root fq 2> /dev/null || true
                    tc qdisc replace dev "$default_iface" root mq 2> /dev/null || true
                fi
            elif ! grep -q '^qdisc fq ' <<< "$qdisc_dump"; then
                tc qdisc replace dev "$default_iface" root fq 2> /dev/null || true
            fi
        fi
    fi

    local cc
    cc="$(sysctl -n net.ipv4.tcp_congestion_control 2> /dev/null || true)"
    echo -e "${green}✓ 已完成内核网络调优（档位：${tier_label}，拥塞控制：${cc:-未知}）${plain}"
}

echo -e "${green}正在启动 X-Sail 升级脚本（${xsail_repo}）...${plain}"
require_writable_update_paths
install_base
update_x-ui "$1"
setup_network_tuning
