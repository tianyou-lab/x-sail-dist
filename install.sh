#!/bin/bash
# X-Sail v3.12+ 一键安装脚本（中文汉化增强版）
# 用法：
#   u=https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/install.sh; bash <(curl -fsSL $u 2>/dev/null || wget -qO- $u)
# 可选环境变量：
#   PANEL_PORT / XUI_PANEL_PORT   面板端口（不填则随机生成空闲端口）
#   WEB_PATH / XUI_WEB_BASE_PATH  面板访问路径（不填则随机生成 18 位路径）
#   USERNAME / XUI_USERNAME       面板用户名（不填则随机生成）
#   PASSWORD / XUI_PASSWORD       面板密码（不填则随机生成）
#   DOMAIN / XUI_DOMAIN           自动申请证书的域名（指定后默认走域名证书模式）
#   SKIP_CERT=1                   跳过 SSL 证书配置（等价于 XUI_SSL_MODE=none）
#   SKIP_HARDEN=1                 跳过日志治理配置（logrotate / journald / 巡检脚本）
#   SKIP_BBR=1                    跳过自动启用 BBR
#   XUI_DB_TYPE=sqlite|postgres   数据库类型（默认 sqlite）
#   XUI_DB_DSN=...                外部 PostgreSQL DSN
#   XUI_SSL_MODE=domain|ip|none   非交互模式下的 SSL 方式
#   XUI_NONINTERACTIVE=1          强制非交互模式
#   TOKEN / GH_TOKEN              私有仓库访问令牌（可选）

red='\033[0;31m'
green='\033[0;32m'
blue='\033[0;34m'
yellow='\033[0;33m'
plain='\033[0m'

xui_folder="${XUI_MAIN_FOLDER:=/usr/local/x-ui}"
xui_service="${XUI_SERVICE:=/etc/systemd/system}"
xsail_repo="${XSAIL_REPO:=tianyou-lab/x-sail-dist}"
CRED_FILE="${CRED_FILE:-/root/x-sail-credentials.txt}"
GH_TOKEN="${TOKEN:-${GH_TOKEN:-}}"

# 兼容旧版 X-Sail 安装脚本环境变量
[[ -z "${XUI_PANEL_PORT:-}" && -n "${PANEL_PORT:-}" ]] && XUI_PANEL_PORT="${PANEL_PORT}"
[[ -z "${XUI_PANEL_PORT:-}" && -n "${XUI_PORT:-}" ]] && XUI_PANEL_PORT="${XUI_PORT}"
[[ -z "${XUI_WEB_BASE_PATH:-}" && -n "${WEB_PATH:-}" ]] && XUI_WEB_BASE_PATH="${WEB_PATH}"
[[ -z "${XUI_USERNAME:-}" && -n "${USERNAME:-}" ]] && XUI_USERNAME="${USERNAME}"
[[ -z "${XUI_PASSWORD:-}" && -n "${PASSWORD:-}" ]] && XUI_PASSWORD="${PASSWORD}"
[[ -z "${XUI_DOMAIN:-}" && -n "${DOMAIN:-}" ]] && XUI_DOMAIN="${DOMAIN}"
if [[ -z "${XUI_SSL_MODE:-}" ]]; then
    if [[ "${SKIP_CERT:-0}" == "1" ]]; then
        XUI_SSL_MODE="none"
    elif [[ -n "${XUI_DOMAIN:-}" ]]; then
        XUI_SSL_MODE="domain"
    fi
fi

# 检查 root 权限
[[ $EUID -ne 0 ]] && echo -e "${red}致命错误：${plain}请使用 root 权限运行本脚本！\n" && exit 1

# 检测操作系统发行版
if [[ -f /etc/os-release ]]; then
    source /etc/os-release
    release=$ID
elif [[ -f /usr/lib/os-release ]]; then
    source /usr/lib/os-release
    release=$ID
else
    echo "无法检测系统发行版，请联系维护者！" >&2
    exit 1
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
        *) echo -e "${red}不支持的 CPU 架构！${plain}" && rm -f "$(realpath "$0")" && exit 1 ;;
    esac
}

echo -e "${green}系统架构：${plain}$(arch)"

# Non-interactive mode: triggered explicitly via XUI_NONINTERACTIVE=1, or
# implicitly when stdin is not a TTY (e.g. `curl ... | bash`, cloud-init).
# In this mode every prompt below is replaced by an env var or a sane default.
if [[ "${XUI_NONINTERACTIVE:-0}" == "1" ]] || [[ ! -t 0 ]]; then
    NONINTERACTIVE=1
else
    NONINTERACTIVE=0
fi
export NONINTERACTIVE

# Simple helpers
is_ipv4() {
    [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] && return 0 || return 1
}
# BEGIN GENERATED IP SSL HELPERS
# shellcheck shell=bash
# Shared IP-certificate helpers, embedded into both standalone entry points.
# Keep this file free of top-level work and optional runtime dependencies.

ip_ssl_ipv4() {
    local value="$1" octet
    local -a octets
    [[ "$value" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    IFS=. read -r -a octets <<< "$value"
    for octet in "${octets[@]}"; do
        [[ "$octet" =~ ^(0|[1-9][0-9]{0,2})$ ]] && ((10#$octet <= 255)) || return 1
    done
}

ip_ssl_expand_ipv6() {
    local value="$1" prefix tail group count missing i
    local -a octets left=() right=() groups=()
    if [[ "$value" == *.* ]]; then
        tail="${value##*:}"
        ip_ssl_ipv4 "$tail" || return 1
        [[ "$value" == *:* ]] || return 1
        IFS=. read -r -a octets <<< "$tail"
        printf -v tail '%x:%x' "$((10#${octets[0]} * 256 + 10#${octets[1]}))" "$((10#${octets[2]} * 256 + 10#${octets[3]}))"
        value="${value%:*}:$tail"
    fi
    [[ "$value" =~ ^[[:xdigit:]:]+$ && "$value" != *:::* ]] || return 1
    [[ "$value" != :* || "$value" == ::* ]] || return 1
    [[ "$value" != *: || "$value" == *:: ]] || return 1
    if [[ "$value" == *::* ]]; then
        prefix="${value%%::*}"
        tail="${value#*::}"
        [[ "$tail" != *::* ]] || return 1
        [[ -z "$prefix" ]] || IFS=: read -r -a left <<< "$prefix"
        [[ -z "$tail" ]] || IFS=: read -r -a right <<< "$tail"
        count=$((${#left[@]} + ${#right[@]}))
        ((count < 8)) || return 1
        missing=$((8 - count))
        groups=("${left[@]}")
        for ((i = 0; i < missing; i++)); do groups+=(0); done
        groups+=("${right[@]}")
    else
        [[ "$value" != :* && "$value" != *: ]] || return 1
        IFS=: read -r -a groups <<< "$value"
        ((${#groups[@]} == 8)) || return 1
    fi
    for group in "${groups[@]}"; do
        [[ "$group" =~ ^[[:xdigit:]]{1,4}$ ]] || return 1
    done
    for ((i = 0; i < 8; i++)); do
        ((i == 0)) || printf ':'
        printf '%04x' "$((16#${groups[i]}))"
    done
    printf '\n'
}

is_ipv6() { ip_ssl_expand_ipv6 "$1" > /dev/null; }

ip_ssl_public_ipv6() {
    local expanded first second
    expanded=$(ip_ssl_expand_ipv6 "$1") || return 1
    first="${expanded%%:*}"
    second="${expanded#*:}"; second="${second%%:*}"
    ((16#$first >= 0x2000 && 16#$first <= 0x3fff)) || return 1
    # Exclude protocol assignments, documentation and deprecated 6to4 space.
    [[ "$first" != 2002 ]] || return 1
    [[ "$first:$second" != 2001:0db8 ]] || return 1
    [[ "$first" != 2001 ]] || ((16#$second >= 0x0200)) || return 1
    [[ "$first" != 3fff ]] || ((16#$second >= 0x1000)) || return 1
}

ip_ssl_detect_ipv6() {
    command -v ip > /dev/null 2>&1 || return 0
    local source preferred='' line cidr address expanded label rank i
    local -a fields stable=() privacy=() chosen=()
    local -A seen=()
    # This consults the kernel route table; it sends no packet to the target.
    source=$(ip -6 route get 2606:4700:4700::1111 2> /dev/null | awk '{for(i=1;i<NF;i++)if($i=="src"){print $(i+1);exit}}') || source=''
    if [[ -n "$source" ]]; then preferred=$(ip_ssl_expand_ipv6 "$source") || preferred=''; fi
    while IFS= read -r line; do
        [[ " $line " == *' scope global '* ]] || continue
        case " $line " in
            *' tentative '*|*' optimistic '*|*' deprecated '*|*' dadfailed '*|*' detached '*|*' preferred_lft 0sec '*) continue ;;
        esac
        IFS=' ' read -r -a fields <<< "$line"
        cidr=''
        for ((i=0; i+1<${#fields[@]}; i++)); do
            if [[ "${fields[i]}" == inet6 ]]; then cidr="${fields[i+1]}"; break; fi
        done
        [[ "$cidr" =~ ^([^/]+)/([0-9]{1,3})$ ]] || continue
        ((10#${BASH_REMATCH[2]} <= 128)) || continue
        address="${BASH_REMATCH[1]}"
        ip_ssl_public_ipv6 "$address" || continue
        expanded=$(ip_ssl_expand_ipv6 "$address") || continue
        if [[ -n "${seen[$expanded]:-}" ]]; then
            [[ "${seen[$expanded]}" == temporary && " $line " != *' temporary '* ]] || continue
        fi
        label=stable; rank=1
        if [[ "$expanded" == "$preferred" ]]; then label='default route'; rank=0; fi
        if [[ " $line " == *' temporary '* ]]; then
            seen[$expanded]=temporary
            privacy+=("$rank"$'\t'"$address"$'\t'"temporary")
        else
            seen[$expanded]=stable
            stable+=("$rank"$'\t'"$address"$'\t'"$label")
        fi
    done < <(ip -o -6 addr show up scope global 2> /dev/null || true)
    if ((${#stable[@]})); then chosen=("${stable[@]}"); else chosen=("${privacy[@]}"); fi
    ((${#chosen[@]})) || return 0
    printf '%s\n' "${chosen[@]}" | LC_ALL=C sort -t $'\t' -k1,1n -k2,2 | cut -f2-
}

ip_ssl_select_ipv6() {
    local interactive="$1" configured="${2:-}" row address answer selection i
    local -a candidates=() labels=()
    if [[ -n "$configured" ]]; then
        if ! ip_ssl_public_ipv6 "$configured"; then
            printf '无效的公网 IPv6 地址 (XUI_SSL_IPV6): %s\n' "$configured" >&2
            return 1
        fi
        printf '%s\n' "$configured"
        return 0
    fi
    [[ "$interactive" == 1 ]] || return 0
    printf '正在检测公网 IPv6 地址...\n' >&2
    while IFS=$'\t' read -r address row; do
        [[ -n "$address" ]] || continue
        candidates+=("$address"); labels+=("$row")
    done < <(ip_ssl_detect_ipv6)
    address=''
    if ((${#candidates[@]} == 1)); then
        address="${candidates[0]}"
        printf '\n检测到公网 IPv6 (%s):\n%s\n' "${labels[0]}" "$address" >&2
    elif ((${#candidates[@]} > 1)); then
        printf '\n检测到多个公网 IPv6 候选地址:\n' >&2
        for ((i=0;i<${#candidates[@]};i++)); do printf '%d) %s (%s)\n' "$((i+1))" "${candidates[i]}" "${labels[i]}" >&2; done
        while true; do
            printf '请选择编号、输入 m 手动填写，或直接回车跳过: ' >&2
            IFS= read -r selection || selection=''
            [[ -n "$selection" ]] || return 0
            [[ "$selection" != m && "$selection" != M ]] || break
            if [[ "$selection" =~ ^[0-9]{1,5}$ ]] && ((10#$selection >= 1 && 10#$selection <= ${#candidates[@]})); then
                address="${candidates[10#$selection-1]}"; break
            fi
            printf '无效选项，请重新输入。\n' >&2
        done
    else
        printf '未检测到可用的公网 IPv6 地址。\n' >&2
    fi
    if [[ -n "$address" ]]; then
        if [[ "${labels[*]}" == *temporary* ]]; then
            printf '注意：临时 IPv6 地址可能会变动，续期时需确保该地址仍然可达。\n' >&2
        fi
        while true; do
            printf '是否将 %s 一并加入 SSL 证书？[y/N]: ' "$address" >&2
            IFS= read -r answer || answer=''
            case "$answer" in
                y|Y) printf '%s\n' "$address"; return 0 ;;
                n|N|'') break ;;
                *) printf '请输入 y 或 n。\n' >&2 ;;
            esac
        done
    fi
    while true; do
        printf '手动输入公网 IPv6 地址（直接回车跳过）: ' >&2
        IFS= read -r address || address=''
        address="${address#"${address%%[![:space:]]*}"}"
        address="${address%"${address##*[![:space:]]}"}"
        [[ -n "$address" ]] || return 0
        if ip_ssl_public_ipv6 "$address"; then printf '%s\n' "$address"; return 0; fi
        printf '无效的公网 IPv6 地址。请输入单个地址（不含子网掩码或接口后缀）。\n' >&2
    done
}

ip_ssl_dual_stack_probe() (
    local port="$1" probe_dir pid4='' pid6='' attempt body4 body6 serve
    local marker="xui-acme-$$-$RANDOM"
    [[ "$port" =~ ^[0-9]{1,5}$ ]] && ((10#$port >= 1 && 10#$port <= 65535)) || return 1
    command -v socat > /dev/null 2>&1 && command -v curl > /dev/null 2>&1 || return 1
    probe_dir=$(mktemp -d) || return 1
    trap '[[ -z "$pid4" ]] || { kill "$pid4" 2>/dev/null || true; wait "$pid4" 2>/dev/null || true; }; [[ -z "$pid6" ]] || { kill "$pid6" 2>/dev/null || true; wait "$pid6" 2>/dev/null || true; }; rm -rf -- "$probe_dir"' EXIT
    serve="sleep 0.1; echo 'HTTP/1.0 200 OK'; echo 'Content-Length\: ${#marker}'; echo ''; printf '%s' '$marker'"
    socat "TCP4-LISTEN:$port,crlf,reuseaddr,fork" "SYSTEM:$serve" > /dev/null 2>"$probe_dir/v4.log" &
    pid4=$!
    socat "TCP6-LISTEN:$port,crlf,reuseaddr,fork,ipv6only=1" "SYSTEM:$serve" > /dev/null 2>"$probe_dir/v6.log" &
    pid6=$!
    for ((attempt=0;attempt<10;attempt++)); do
        body4=$(curl --noproxy '*' -4 --silent --fail --connect-timeout 1 --max-time 2 "http://127.0.0.1:$port/" 2> /dev/null) || body4=''
        body6=$(curl --noproxy '*' -6 --silent --fail -g --connect-timeout 1 --max-time 2 "http://[::1]:$port/" 2> /dev/null) || body6=''
        [[ "$body4" != "$marker" || "$body6" != "$marker" ]] || return 0
        if ! kill -0 "$pid4" 2> /dev/null || ! kill -0 "$pid6" 2> /dev/null; then break; fi
        sleep 0.1
    done
    return 1
)

ip_ssl_prepare_listener() {
    local acme="$1" port="$2" ipv6="${3:-}" line version='' major minor patch
    IP_SSL_LISTEN_ARGS=(--listen-v4)
    [[ -n "$ipv6" ]] || return 0
    while IFS= read -r line; do
        if [[ "$line" =~ ^v?([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})($|[^0-9]) ]]; then
            major="${BASH_REMATCH[1]}"; minor="${BASH_REMATCH[2]}"; patch="${BASH_REMATCH[3]}"
            if ((10#$major > 3 || (10#$major == 3 && (10#$minor > 1 || (10#$minor == 1 && 10#$patch >= 5))))); then version=1; fi
            break
        fi
    done < <("$acme" --version 2> /dev/null)
    if [[ -z "$version" ]]; then
        printf '双栈 IP 证书需要 acme.sh 3.1.5 或更高版本，请先升级 acme.sh 后重试。\n' >&2
        return 1
    fi
    if ! ip_ssl_dual_stack_probe "$port"; then
        printf '无法在端口 %s 上同时通过 IPv4 与 IPv6 提供 HTTP-01 验证，请检查 socat、IPv6 支持与端口占用（未发起证书申请）。\n' "$port" >&2
        return 1
    fi
    # Consumed as an array by the standalone installer and menu entry points.
    # shellcheck disable=SC2034
    IP_SSL_LISTEN_ARGS=(--listen-v4 --listen-v6)
}

ip_ssl_shell_quote() {
    local value="$1"
    value="${value//\'/\'\\\'\'}"
    printf "'%s'" "$value"
}

ip_ssl_enable_openrc_cron() {
    [[ "$1" == alpine ]] || return 0
    if rc-service crond status >/dev/null 2>&1; then return 0; fi
    if ! rc-update add dcron default || ! rc-service dcron start; then
        printf '无法启用 OpenRC 的 cron 服务以支持 IP 证书自动续期。\n' >&2
        return 1
    fi
}

# The public paths always resolve through one generation pointer after migration.
ip_ssl_link() {
    local state="$1" target="$2" link="$3"
    rm -f -- "$state/pending/link" &&
        ln -s -- "$target" "$state/pending/link" &&
        mv -Tf -- "$state/pending/link" "$link"
}

ip_ssl_lock() {
    local dir="$1" state="$1/.xui-ip-ssl"
    command -v flock >/dev/null || { printf 'IP 证书管理需要 flock 工具，请先安装后重试。\n' >&2; return 1; }
    umask 077
    mkdir -p -- "$dir" || return 1
    [[ -d "$dir" && ! -L "$dir" && -O "$dir" ]] || return 1
    chmod go-w -- "$dir" || return 1
    [[ ! -L "$state" ]] && mkdir -p -- "$state" && [[ -O "$state" ]] && chmod 700 -- "$state" || return 1
    exec 9>>"$state/lock" || return 1
    flock -x 9
}

# An old cron can have sourced a legacy config already. Check on both sides
# of retiring its entries. Managed renewals always take the destination lock.
ip_ssl_legacy_busy() {
    local acme="$1" cmdline arg found action
    for cmdline in /proc/[0-9]*/cmdline; do
        [[ -r "$cmdline" ]] || continue
        found=0 action=0
        {
            while IFS= read -r -d '' arg; do
                if [[ "$arg" == "$acme" ]]; then
                    found=1
                elif ((found)); then
                    case "$arg" in
                        --cron|--renew|--renew-all|--renewAll|--renewall|--issue|--install-cert|--installcert|--deploy) action=1 ;;
                    esac
                fi
            done
        } < "$cmdline" 2>/dev/null || continue
        if ((found && action)); then return 0; fi
    done
    return 1
}

ip_ssl_retire_legacy() {
    local state="$1" acme="$2" ipv4="$3" dir="$4" gen="$5" home="$6"
    local entry name conf value destination destinations
    local -a retire=()
    for entry in "$home"/*; do
        [[ -d "$entry" && ! -L "$entry" ]] || continue
        name="${entry##*/}"
        ip_ssl_ipv4 "${name%_ecc}" || continue
        conf="$entry/${name%_ecc}.conf"
        [[ -f "$conf" ]] || continue
        # Retire every legacy IP entry sharing this destination, including an older primary IP.
        destinations=$(sed -n "s/^Le_Real\(FullChain\|Cert\|Key\|CACert\)Path='\(.*\)'$/\2/p" "$conf") || return 1
        while IFS= read -r value; do
            case "${value##*/}" in fullchain.pem|privkey.pem) ;; *) continue ;; esac
            destination=$(cd -P -- "${value%/*}" 2>/dev/null && pwd -P) || continue
            if [[ "$destination" == "$dir" ]]; then
                retire+=("$name")
                break
            fi
        done <<< "$destinations"
    done
    # Retire unfinished orders for this IP. A completed cert without saved
    # destinations may be in use directly by another service.
    for name in "$ipv4" "${ipv4}_ecc"; do
        entry="$home/$name"
        conf="$entry/$ipv4.conf"
        [[ -d "$entry" && ! -L "$entry" ]] || continue
        [[ ! -s "$entry/fullchain.cer" && ! -s "$entry/$ipv4.cer" ]] || continue
        if [[ ! -f "$conf" ]] || ! grep -Eq "^Le_(Real(Cert|Key|CACert|FullChain)Path|(Pre|Post|Renew|Deploy)Hook|ReloadCmd)='[^']+" "$conf"; then
            retire+=("$name")
        fi
    done
    ((${#retire[@]})) || return 0
    # A scheduled runner must be able to restore retired entries after SIGKILL.
    ip_ssl_schedule "$state" "${acme%/*}" || return 1
    if ip_ssl_legacy_busy "$acme"; then
        printf '请等待现有 acme.sh 进程结束后再重试 IP 证书配置。\n' >&2
        return 1
    fi
    for name in "${retire[@]}"; do
        [[ -d "$home/$name" ]] || continue
        # Journal before the same-directory rename so a crash can restore it.
        printf '%s\n' "$name" >> "$state/pending/legacy" &&
            mv -T -- "$home/$name" "$home/.xui-retired-$gen-$name" || return 1
    done
    if ip_ssl_legacy_busy "$acme"; then
        printf '迁移期间检测到其他 acme.sh 任务启动，请待其结束后重试。\n' >&2
        return 1
    fi
}

ip_ssl_recover() {
    local dir="$1" state="$1/.xui-ip-ssl" pending="$1/.xui-ip-ssl/pending"
    local gen home='' current='' entry held file name failed=0 previous=''
    # These directories are unpublished work or journals already detached from recovery.
    if ! rm -rf -- "$state/pending-init" "$state/pending-cleanup"; then
        printf '无法清理临时 IP 证书目录 %s。\n' "$state" >&2
        return 1
    fi
    [[ -e "$pending" || -L "$pending" ]] || return 0
    if [[ ! -d "$pending" || -L "$pending" || ! -f "$pending/generation" ]] ||
        ! IFS= read -r gen < "$pending/generation" || [[ ! "$gen" =~ ^gen\.[a-zA-Z0-9]+$ ]]; then
        printf 'IP 证书代次日志无效，请保留恢复文件于 %s。\n' "$pending" >&2
        return 1
    fi
    current=$(readlink -- "$state/current") || current=''
    if [[ -f "$pending/home" ]] && ! IFS= read -r home < "$pending/home"; then
        printf 'IP 证书日志中的 ACME 目录无效，请保留恢复文件于 %s。\n' "$pending" >&2
        return 1
    fi

    if [[ "$current" == "$gen" ]]; then
        # Commit is the pointer swap. Never roll back a committed generation.
        if [[ -f "$pending/legacy" ]]; then
            while IFS= read -r entry; do
                ip_ssl_ipv4 "${entry%_ecc}" && [[ -n "$home" ]] &&
                    rm -rf -- "$home/.xui-retired-$gen-$entry" || failed=1
            done < "$pending/legacy"
        fi
        if [[ -f "$state/$gen/previous" ]]; then IFS= read -r previous < "$state/$gen/previous" || failed=1; fi
        for entry in "$state"/gen.*; do
            name="${entry##*/}"
            [[ "$name" != "$gen" && "$name" != "$previous" ]] || continue
            rm -rf -- "$entry" || failed=1
        done
    else
        if [[ -f "$pending/live-changing" ]]; then
            for file in fullchain.pem privkey.pem; do
                if [[ -e "$pending/live/$file" || -L "$pending/live/$file" ]]; then
                    rm -f -- "$pending/restore" &&
                        cp -a -- "$pending/live/$file" "$pending/restore" &&
                        mv -Tf -- "$pending/restore" "$dir/$file" || failed=1
                else
                    rm -f -- "$dir/$file" || failed=1
                fi
            done
        fi
        # Keep stock cron away from the public paths until the original file
        # types are restored. A failed restore may still leave a live alias.
        if ((!failed)) && [[ -f "$pending/legacy" ]]; then
            while IFS= read -r entry; do
                if ! ip_ssl_ipv4 "${entry%_ecc}" || [[ -z "$home" ]]; then failed=1; continue; fi
                held="$home/.xui-retired-$gen-$entry"
                if [[ -e "$held" ]]; then
                    if [[ -e "$home/$entry" || -L "$home/$entry" ]] ||
                        ! mv -T -- "$held" "$home/$entry"; then
                        printf 'ACME 恢复副本仍保留在 %s\n' "$held" >&2
                        failed=1
                    fi
                elif [[ ! -d "$home/$entry" ]]; then
                    failed=1
                fi
            done < "$pending/legacy"
        fi
        if ((!failed)); then rm -rf -- "${state:?}/${gen:?}" || failed=1; fi
    fi
    if ((failed)); then
        printf 'IP 证书恢复未能完成，请保留恢复文件于 %s 并在排查错误后重试。\n' "$pending" >&2
        return 1
    fi
    # Remove the journal from the recovery path before deleting any of its files.
    if ! rm -f -- "$state/staging/fullchain.pem" "$state/staging/privkey.pem" ||
        ! mv -T -- "$pending" "$state/pending-cleanup"; then
        printf '无法分离 IP 证书恢复日志 %s\n' "$pending" >&2
        return 1
    fi
    if ! rm -rf -- "$state/pending-cleanup"; then
        printf '无法删除临时 IP 证书恢复日志 %s\n' "$state/pending-cleanup" >&2
        return 1
    fi
}

ip_ssl_aliases() {
    local dir="$1" state="$1/.xui-ip-ssl" pending="$1/.xui-ip-ssl/pending"
    local file seed
    if [[ -f "$state/current/config" ]]; then
        for file in fullchain.pem privkey.pem; do
            [[ "$(readlink -- "$dir/$file")" == ".xui-ip-ssl/current/$file" ]] || return 1
        done
        return 0
    fi
    # The seed contains the original bytes, so converting either alias first
    # still exposes the same pair. The journal keeps the original file types.
    seed=$(mktemp -d "$state/gen.XXXXXX") || return 1
    for file in fullchain.pem privkey.pem; do
        if [[ -e "$pending/live/$file" || -L "$pending/live/$file" ]]; then
            # Follow the original live symlink relative to its own directory.
            cp -pL -- "$dir/$file" "$seed/$file" || return 1
        fi
    done
    ip_ssl_link "$state" "${seed##*/}" "$state/current" &&
        touch "$pending/live-changing" || return 1
    for file in fullchain.pem privkey.pem; do
        ip_ssl_link "$state" ".xui-ip-ssl/current/$file" "$dir/$file" || return 1
    done
}

ip_ssl_validate_pair() {
    local chain="$1" key="$2" ipv4="$3" ipv6="$4" cert_pub key_pub
    [[ -s "$chain" && -s "$key" ]] &&
        openssl crl2pkcs7 -nocrl -certfile "$chain" -out /dev/null &&
        openssl verify -purpose sslserver -untrusted "$chain" -verify_ip "$ipv4" "$chain" >/dev/null || return 1
    [[ -z "$ipv6" ]] || openssl verify -purpose sslserver -untrusted "$chain" -verify_ip "$ipv6" "$chain" >/dev/null || return 1
    cert_pub=$(openssl x509 -in "$chain" -pubkey -noout) &&
        key_pub=$(openssl pkey -in "$key" -passin pass: -pubout) &&
        [[ -n "$cert_pub" && "$cert_pub" == "$key_pub" ]]
}

ip_ssl_reload() {
    local gen="$1" reload="$2"
    if sh -c "$reload" 9>&-; then
        rm -f -- "$gen/reload-pending" ||
            printf '无法清除 IP 证书重载标记。\n' >&2
    else
        printf '有效证书已安装，但面板重载失败，将在下次 IP 证书定时任务中自动重试。\n' >&2
    fi
}

ip_ssl_schedule() (
    local state="$1" home="$2" command line existing
    [[ "$state" != *[$'\n\r%']* ]] || return 1
    # Different destinations share the user's crontab, but can order and stage in parallel.
    exec 8>>"$home/.xui-ip-crontab.lock" && flock -x 8 || return 1
    command=$(ip_ssl_shell_quote "$state/renew-v1")
    line="19 * * * * $command # x-ui managed IP certificate"
    if ! existing=$(LC_ALL=C crontab -l 2>&1); then
        case "$existing" in
            *"no crontab for "*|*"No such file or directory"*) existing='' ;;
            *) printf '无法读取 crontab: %s\n' "$existing" >&2; return 1 ;;
        esac
    fi
    if grep -Fxq -- "$line" <<< "$existing"; then return 0; fi
    { printf '%s\n' "$existing"; printf '%s\n' "$line"; } | crontab -
)

ip_ssl_account_config() (
    local home="$1" cert_home="$2" ACCOUNT_CONF_PATH=''
    # acme.sh sources account.conf after parsing --cert-home, so a saved
    # CERT_HOME overrides the command line. Keep this override private.
    if [[ -f "$home/account.conf" ]]; then
        # shellcheck disable=SC1091
        source "$home/account.conf" || return 1
    fi
    local original="${ACCOUNT_CONF_PATH:-$home/account.conf}"
    if [[ -f "$original" ]]; then cat -- "$original" || return 1; fi
    printf '\nCERT_HOME=%s\n' "$(ip_ssl_shell_quote "$cert_home")"
)

ip_ssl_legacy_home() (
    local home="$1" ACCOUNT_CONF_PATH='' CERT_HOME=''
    if [[ -f "$home/account.conf" ]]; then
        # shellcheck disable=SC1091
        source "$home/account.conf" || return 1
    fi
    if [[ -n "$ACCOUNT_CONF_PATH" && -f "$ACCOUNT_CONF_PATH" ]]; then
        # shellcheck disable=SC1090
        source "$ACCOUNT_CONF_PATH" || return 1
    fi
    printf '%s\n' "${CERT_HOME:-$home}"
)

ip_ssl_transaction() (
    local action="$1" acme="$2" ipv4="$3" ipv6="$4" port="$5" dir="$6" reload="$7"
    local state="$dir/.xui-ip-ssl" pending="$dir/.xui-ip-ssl/pending" home="${acme%/*}"
    local work gen file previous rc legacy_home stage="$state/staging" pending_init="$state/pending-init"
    local -a scope domains=(-d "$ipv4")
    mkdir -- "$pending_init" || return 1
    # Recovery runs under the caller's flock, including on normal exit.
    trap 'rc=$?; ip_ssl_recover "$dir" || rc=1; exit "$rc"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP

    # Publish only a journal with a complete generation record.
    work=$(mktemp -d "$pending_init/gen.XXXXXX") || return 1
    gen="${work##*/}"
    printf '%s\n' "$gen" > "$pending_init/generation" &&
        mkdir -- "$work/acme" "$pending_init/live" &&
        mv -T -- "$pending_init" "$pending" &&
        mv -T -- "$pending/$gen" "$state/$gen" || return 1
    work="$state/$gen"
    if [[ "$action" == issue ]]; then
        legacy_home=$(ip_ssl_legacy_home "$home") || return 1
        [[ "$legacy_home" == /* && "$legacy_home" != *[$'\n\r']* ]] || return 1
        printf '%s\n' "$legacy_home" > "$pending/home" &&
            ip_ssl_retire_legacy "$state" "$acme" "$ipv4" "$dir" "$gen" "$legacy_home" || return 1
    fi
    for file in fullchain.pem privkey.pem; do
        [[ ! -e "$dir/$file" && ! -L "$dir/$file" ]] ||
            cp -a -- "$dir/$file" "$pending/live/$file" || return 1
    done
    if [[ -f "$state/current/config" ]]; then
        previous=$(readlink -- "$state/current") &&
            printf '%s\n' "$previous" > "$work/previous" || return 1
    fi
    if [[ "$action" != issue ]]; then
        cp -a -- "$state/current/acme/." "$work/acme/" || return 1
    fi
    [[ ! -L "$stage" ]] && mkdir -p -- "$stage" && chmod 700 -- "$stage" &&
        rm -f -- "$stage/fullchain.pem" "$stage/privkey.pem" || return 1
    ip_ssl_account_config "$home" "$work/acme" > "$pending/account.conf" || return 1
    scope=(--home "$home" --cert-home "$work/acme" --accountconf "$pending/account.conf")
    # acme.sh saves destinations in single quotes. A fixed private working
    # directory makes relative install paths safe even with a quoted parent.
    cd -- "$state" || return 1
    if [[ "$action" == issue ]]; then
        [[ -z "$ipv6" ]] || domains+=(-d "$ipv6")
        if ! "$acme" --issue "${scope[@]}" "${domains[@]}" --keylength ec-256 --standalone "${IP_SSL_LISTEN_ARGS[@]}" \
            --server letsencrypt --certificate-profile shortlived --days 6 --httpport "$port" --force; then
            printf 'IP 证书签发失败，请确认所选地址的外部 80 端口已放行并可访问。\n' >&2
            return 1
        fi
    else
        rc=0
        local -a force=()
        [[ "$action" != renew-force ]] || force=(--force)
        "$acme" --renew "${scope[@]}" -d "$ipv4" --ecc "${force[@]}" || rc=$?
        # acme.sh uses 2 when a certificate is not due for renewal.
        if ((rc == 2)); then return 0; fi
        ((rc == 0)) || return "$rc"
    fi
    # A renewal may already have copied to staging. Require both outputs from
    # this explicit install so an incomplete copy cannot reuse an older file.
    rm -f -- "$stage/fullchain.pem" "$stage/privkey.pem" || return 1
    if ! "$acme" --installcert "${scope[@]}" --ecc -d "$ipv4" --key-file staging/privkey.pem \
        --fullchain-file staging/fullchain.pem --reloadcmd ""; then
        printf '无法暂存 IP 证书与私钥文件。\n' >&2
        return 1
    fi
    if ! ip_ssl_validate_pair "$stage/fullchain.pem" "$stage/privkey.pem" "$ipv4" "$ipv6"; then
        printf '暂存的 IP 证书未通过 SAN、有效期或私钥匹配校验。\n' >&2
        return 1
    fi
    cp -- "$stage/privkey.pem" "$work/privkey.pem" &&
        cp -- "$stage/fullchain.pem" "$work/fullchain.pem" &&
        chmod 600 -- "$work/privkey.pem" && chmod 644 -- "$work/fullchain.pem" &&
        printf 'managed_acme=%q\nmanaged_ipv4=%q\nmanaged_ipv6=%q\nmanaged_reload=%q\n' "$acme" "$ipv4" "$ipv6" "$reload" > "$work/config" &&
        touch "$work/reload-pending" || return 1
    if [[ "$action" == issue ]]; then ip_ssl_schedule "$state" "$home" || return 1; fi
    ip_ssl_aliases "$dir" &&
        ip_ssl_link "$state" "$gen" "$state/current" || return 1
    ip_ssl_reload "$work" "$reload"
)

ip_ssl_scheduled() (
    local dir="$1" state="$1/.xui-ip-ssl" action="${2:-renew}"
    local managed_acme managed_ipv4 managed_ipv6 managed_reload
    ip_ssl_lock "$dir" && ip_ssl_recover "$dir" || return 1
    [[ -f "$state/current/config" ]] || return 0
    # This file is generated with Bash quoting under the private state directory.
    # shellcheck disable=SC1091
    source "$state/current/config" || return 1
    if [[ -f "$state/current/reload-pending" ]]; then ip_ssl_reload "$state/current" "$managed_reload"; fi
    ip_ssl_transaction "$action" "$managed_acme" "$managed_ipv4" "$managed_ipv6" '' "$dir" "$managed_reload"
)

ip_ssl_revoke_managed() (
    local dir="$1" state="$1/.xui-ip-ssl" managed_acme managed_ipv4 gen account
    ip_ssl_lock "$dir" && ip_ssl_recover "$dir" || return 1
    [[ -f "$state/current/config" ]] || return 1
    # shellcheck disable=SC1091
    source "$state/current/config" || return 1
    account=$(mktemp "$state/.account.XXXXXX") || return 1
    trap 'rm -f -- "$account"' EXIT
    ip_ssl_account_config "${managed_acme%/*}" "$state/current/acme" > "$account" || return 1
    "$managed_acme" --revoke --home "${managed_acme%/*}" --cert-home "$state/current/acme" --accountconf "$account" -d "$managed_ipv4" --ecc ||
        printf 'CA 吊销失败，继续清理本地续期状态与证书文件。\n' >&2
    # Keep the lock inode and inert scheduled runner for later issuance.
    rm -f -- "$state/current" "$dir/fullchain.pem" "$dir/privkey.pem" || return 1
    for gen in "$state"/gen.*; do rm -rf -- "$gen" || return 1; done
)

ip_ssl_write_runner() {
    local state="$1" temp
    temp=$(mktemp "$state/.runner.XXXXXX") || return 1
    if {
        printf '#!/bin/bash\n# x-ui managed IP certificate deployment v1\n'
        # The OpenRC service commands live in /sbin on Alpine.
        # shellcheck disable=SC2016
        printf 'export PATH="${PATH:+$PATH:}/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"\n'
        declare -f ip_ssl_ipv4 ip_ssl_shell_quote ip_ssl_link ip_ssl_lock ip_ssl_legacy_busy \
            ip_ssl_retire_legacy ip_ssl_recover ip_ssl_aliases ip_ssl_validate_pair ip_ssl_reload \
            ip_ssl_schedule ip_ssl_account_config ip_ssl_legacy_home ip_ssl_transaction ip_ssl_scheduled
        # shellcheck disable=SC2016
        printf '\nip_ssl_scheduled "$(cd -- "$(dirname -- "$0")/.." && pwd -P)"\n'
    } > "$temp" && chmod 700 -- "$temp" && mv -Tf -- "$temp" "$state/renew-v1"; then
        return 0
    fi
    rm -f -- "$temp" || printf '无法删除未完成的续期辅助脚本 %s\n' "$temp" >&2
    return 1
}

ip_ssl_issue_and_install() (
    local acme="$1" ipv4="$2" ipv6="$3" port="$4" dir="$5" reload="$6"
    if ! ip_ssl_ipv4 "$ipv4" || { [[ -n "$ipv6" ]] && ! ip_ssl_public_ipv6 "$ipv6"; }; then
        printf '无效的 IP 证书地址，未发送 ACME 请求。\n' >&2
        return 1
    fi
    [[ "$port" =~ ^[0-9]{1,5}$ ]] && ((10#$port >= 1 && 10#$port <= 65535)) || return 1
    [[ "$acme" == /* && "$acme" != *[$'\n\r']* && "$dir" == /* && "$dir" != *[$'\n\r%']* ]] || return 1
    command -v crontab >/dev/null || { printf 'IP 证书自动续期需要 crontab 工具。\n' >&2; return 1; }
    ip_ssl_lock "$dir" && dir=$(cd -- "$dir" && pwd -P) && acme=$(readlink -f -- "$acme") &&
        ip_ssl_recover "$dir" || return 1
    ip_ssl_prepare_listener "$acme" "$port" "$ipv6" &&
        ip_ssl_write_runner "$dir/.xui-ip-ssl" &&
        ip_ssl_transaction issue "$acme" "$ipv4" "$ipv6" "$port" "$dir" "$reload"
)
# END GENERATED IP SSL HELPERS
is_ip() {
    is_ipv4 "$1" || is_ipv6 "$1"
}
is_domain() {
    [[ "$1" =~ ^([A-Za-z0-9](-*[A-Za-z0-9])*\.)+(xn--[a-z0-9]{2,}|[A-Za-z]{2,})$ ]] && return 0 || return 1
}

# acme.sh's standalone server binds IPv4 by default; --listen-v6 makes it
# v6-only, which breaks HTTP-01 validation when the domain's A record points
# at this host's IPv4 (#4994). Only force IPv6 when the host has no global
# IPv4 address at all.
acme_listen_flag() {
    if ip -4 addr show scope global 2> /dev/null | grep -q "inet "; then
        echo ""
    else
        echo "--listen-v6"
    fi
}

# Detect Let's Encrypt ACME rate limit errors from acme.sh output.
acme_output_is_rate_limited() {
    local log_file="$1"
    [[ -f "$log_file" ]] && grep -Eiq \
        'urn:ietf:params:acme:error:rateLimited|rateLimited|too many (certificates|failed authorizations|new orders|registrations)|"status":[[:space:]]*429|HTTP/[0-9.]+[[:space:]]+429' \
        "$log_file"
}

# Resolve an email address for ZeroSSL ACME EAB account registration.
acme_resolve_zerossl_email() {
    local domain="$1"
    if [[ -n "${XUI_ACME_EMAIL:-}" ]]; then
        printf '%s' "${XUI_ACME_EMAIL}"
        return 0
    fi
    local account_conf="$HOME/.acme.sh/account.conf"
    if [[ -f "$account_conf" ]]; then
        local saved=""
        saved=$(awk -F= '/^[[:space:]]*ACCOUNT_EMAIL=/{val=$2; gsub(/^["'\'']|["'\'']$/, "", val); print val; exit}' "$account_conf" 2> /dev/null)
        if [[ -n "$saved" && "$saved" == *@* ]]; then
            printf '%s' "$saved"
            return 0
        fi
    fi
    printf 'admin@%s' "${domain#\*.}"
}

# Issue a domain certificate via Let's Encrypt first; if Let's Encrypt rejects
# due to rate limits (HTTP 429 / urn:ietf:params:acme:error:rateLimited),
# automatically switch to ZeroSSL, register an ACME account, and retry.
# Usage: acme_issue_domain_with_fallback <primary_domain> <acme_issue_args...>
acme_issue_domain_with_fallback() {
    local primary_domain="$1"
    shift
    local acme="$HOME/.acme.sh/acme.sh"
    local issue_log
    issue_log="$(mktemp "${TMPDIR:-/tmp}/xsail-acme-issue.XXXXXX")"

    local args=("$@")
    local has_alpn=0
    local arg
    for arg in "${args[@]}"; do
        if [[ "$arg" == "--alpn" ]]; then
            has_alpn=1
            break
        fi
    done

    local rc=0
    if [[ "${XUI_ACME_SERVER:-}" == "zerossl" ]]; then
        local zerossl_email
        zerossl_email="$(acme_resolve_zerossl_email "$primary_domain")"
        echo -e "${green}使用 ZeroSSL 账户 (${zerossl_email}) 签发证书（约 15~90 秒）...${plain}"
        "$acme" --register-account -m "$zerossl_email" --server zerossl
        "$acme" --issue "${args[@]}" --server zerossl 2>&1 | tee "$issue_log"
        rc=${PIPESTATUS[0]}
        rm -f "$issue_log"
        return "$rc"
    fi

    "$acme" --set-default-ca --server letsencrypt --force > /dev/null 2>&1
    [[ -n "${XUI_ACME_EMAIL:-}" ]] && "$acme" --register-account --server letsencrypt -m "${XUI_ACME_EMAIL}" > /dev/null 2>&1

    "$acme" --issue "${args[@]}" --server letsencrypt 2>&1 | tee "$issue_log"
    rc=${PIPESTATUS[0]}

    if [[ $rc -eq 0 ]]; then
        rm -f "$issue_log"
        return 0
    fi

    if acme_output_is_rate_limited "$issue_log"; then
        if [[ $has_alpn -eq 1 ]]; then
            echo -e "${yellow}检测到 Let's Encrypt 触发频率限制（429），但当前为 443 端口 TLS-ALPN-01 模式，ZeroSSL 暂不支持 TLS-ALPN-01。${plain}"
            if ! is_port_in_use 80; then
                echo -e "${green}检测到 80 端口空闲，自动改用 80 端口 HTTP-01 并切换至 ZeroSSL 继续申请...${plain}"
                local filtered=()
                local skip_next=0
                for arg in "${args[@]}"; do
                    if [[ $skip_next -eq 1 ]]; then
                        skip_next=0
                        continue
                    fi
                    if [[ "$arg" == "--alpn" ]]; then
                        continue
                    fi
                    if [[ "$arg" == "--tlsport" ]]; then
                        skip_next=1
                        continue
                    fi
                    filtered+=("$arg")
                done
                args=("${filtered[@]}" --standalone --httpport 80)
            else
                echo -e "${yellow}请释放 80 端口（HTTP-01）或使用 DNS-01 方式通过 ZeroSSL 申请，或等待 Let's Encrypt 限频解除后重试。${plain}"
                rm -f "$issue_log"
                return "$rc"
            fi
        else
            echo -e "${yellow}检测到 Let's Encrypt 触发频率限制（该域名近期签发次数过多 / 429），自动切换至 ZeroSSL 继续申请...${plain}"
        fi

        rm -rf "$HOME/.acme.sh/${primary_domain}" "$HOME/.acme.sh/${primary_domain}_ecc" 2> /dev/null

        local zerossl_email
        zerossl_email="$(acme_resolve_zerossl_email "$primary_domain")"
        echo -e "${green}正在使用 ${zerossl_email} 注册/校验 ZeroSSL 账户并签发证书（约 15~90 秒）...${plain}"
        "$acme" --register-account -m "$zerossl_email" --server zerossl

        "$acme" --issue "${args[@]}" --server zerossl 2>&1 | tee "$issue_log"
        rc=${PIPESTATUS[0]}
        if [[ $rc -eq 0 ]]; then
            echo -e "${green}已通过 ZeroSSL 成功签发 ${primary_domain} 证书（后续自动续期将保持使用 ZeroSSL）！${plain}"
        fi
    fi

    rm -f "$issue_log"
    return "$rc"
}

# Port helpers
is_port_in_use() {
    local port="$1"
    if command -v ss > /dev/null 2>&1; then
        ss -ltn 2> /dev/null | awk -v p=":${port}$" '$4 ~ p {found = 1} END {exit !found}'
        return
    fi
    if command -v netstat > /dev/null 2>&1; then
        netstat -lnt 2> /dev/null | awk -v p=":${port}$" '$4 ~ p {found = 1} END {exit !found}'
        return
    fi
    if command -v lsof > /dev/null 2>&1; then
        lsof -nP -iTCP:${port} -sTCP:LISTEN > /dev/null 2>&1 && return 0
    fi
    return 1
}

normalize_panel_port() {
    local port="$1"
    [[ "$port" =~ ^[0-9]+$ ]] || return 1
    # Strip leading zeros before bounding the length and doing arithmetic:
    # Bash and the Go flag parser otherwise interpret leading zeros as octal.
    port="${port#"${port%%[!0]*}"}"
    [[ -n "$port" && ${#port} -le 5 ]] || return 1
    ((10#$port <= 65535)) || return 1
    printf '%s\n' "$port"
}

# Print only the selected decimal port to stdout; prompts/notices use stderr.
select_panel_port() {
    local confirm=n port attempt
    if [[ "$NONINTERACTIVE" == 1 ]]; then
        [[ -z "${XUI_PANEL_PORT+x}" ]] || confirm=y
    elif [[ -n "${XUI_PANEL_PORT:-}" ]]; then
        confirm=y
    else
        while true; do
            if ! IFS= read -rp "是否自定义面板端口？（直接回车将随机生成安全端口）[y/N]: " confirm; then
                echo '无法读取端口确认输入，已中止安装。' >&2
                return 1
            fi
            confirm="${confirm#"${confirm%%[![:space:]]*}"}"
            confirm="${confirm%"${confirm##*[![:space:]]}"}"
            case "${confirm,,}" in
                y | yes) break ;;
                n | no | '') confirm=n; break ;;
                *) echo '请输入 y 或 n（直接回车默认不自定义）。' >&2 ;;
            esac
        done
    fi

    if [[ "$confirm" == n ]]; then
        for ((attempt = 0; attempt < 100; attempt++)); do
            if ! port=$(shuf -i 1024-62000 -n 1); then
                echo '随机生成面板端口失败。' >&2
                return 1
            fi
            if port=$(normalize_panel_port "$port") && ! is_port_in_use "$port"; then
                echo "已随机生成面板端口: $port" >&2
                printf '%s\n' "$port"
                return 0
            fi
        done
        echo '未能找到可用的随机端口，已中止安装。' >&2
        return 1
    fi

    while true; do
        if [[ "$NONINTERACTIVE" == 1 || -n "${XUI_PANEL_PORT:-}" ]]; then
            port="$XUI_PANEL_PORT"
        elif ! read -rp '请输入自定义面板端口 [1-65535]: ' port; then
            echo '无法读取自定义面板端口，已中止安装。' >&2
            return 1
        fi
        if ! port=$(normalize_panel_port "$port"); then
            echo '端口无效，请输入 1 到 65535 之间的数字。' >&2
            unset XUI_PANEL_PORT
        elif is_port_in_use "$port"; then
            echo "端口 $port 已被占用，请更换其他端口。" >&2
            unset XUI_PANEL_PORT
        else
            echo "已设置面板端口为: $port" >&2
            printf '%s\n' "$port"
            return 0
        fi
        [[ "$NONINTERACTIVE" != 1 ]] || return 1
    done
}

install_base() {
    echo -e "${green}[1/6] 检查并安装基础依赖...${plain}"
    case "${release}" in
        ubuntu | debian | armbian)
            apt-get update && apt-get install -y -q cron curl tar tzdata socat ca-certificates openssl iptables
            ;;
        fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol)
            dnf makecache -y && dnf install -y -q cronie curl tar tzdata socat ca-certificates openssl iptables
            ;;
        centos)
            if [[ "${VERSION_ID}" =~ ^7 ]]; then
                yum makecache -y && yum install -y cronie curl tar tzdata socat ca-certificates openssl iptables
            else
                dnf makecache -y && dnf install -y -q cronie curl tar tzdata socat ca-certificates openssl iptables
            fi
            ;;
        arch | manjaro | parch)
            pacman -Sy --noconfirm cronie curl tar tzdata socat ca-certificates openssl iptables
            ;;
        opensuse-tumbleweed | opensuse-leap)
            zypper refresh && zypper -q install -y cron curl tar timezone socat ca-certificates openssl iptables
            ;;
        alpine)
            apk update && apk add dcron curl tar tzdata socat ca-certificates openssl flock iptables
            ;;
        *)
            apt-get update && apt-get install -y -q cron curl tar tzdata socat ca-certificates openssl iptables
            ;;
    esac
}

gen_random_string() {
    local length="$1"
    openssl rand -base64 $((length * 2)) \
        | tr -dc 'a-zA-Z0-9' \
        | head -c "$length"
}

# prompt_or_default VARNAME "prompt text" "default" [ENV_NAME]
# Interactive: read into VARNAME. Non-interactive: VARNAME = ${ENV_NAME:-default}.
# ENV_NAME defaults to VARNAME when omitted. Keeps every interactive prompt
# string byte-for-byte identical to the original `read -rp`.
prompt_or_default() {
    local __var="$1" __prompt="$2" __default="$3" __env="${4:-$1}"
    if [[ "$NONINTERACTIVE" == "1" ]]; then
        printf -v "$__var" '%s' "${!__env:-$__default}"
    else
        # shellcheck disable=SC2229
        read -rp "$__prompt" "$__var"
    fi
}

# write_install_result <user> <pass> <port> <webpath> <scheme> <host> <token> <dbtype> [server_ip]
# Persists a parseable, root-only credentials file consumed by cloud-init/MOTD.
# Values are written with printf '%q' so a pinned password/username containing
# spaces, quotes, $(...) or backticks is shell-escaped and the file stays safely
# source-able (consumers do '. install-result.env'). For the alphanumeric random
# values gen_random_string emits, %q is a no-op. This is a DIFFERENT file from the
# Postgres env file (/etc/default/x-ui).
write_install_result() {
    local u="$1" p="$2" port="$3" wbp="$4" scheme="$5" host="$6" token="$7" dbtype="$8"
    local srv_ip="${9:-${INSTALL_FINAL_IP:-$host}}"
    local result_file="/etc/x-ui/install-result.env"
    local cred_file="${CRED_FILE:-/root/x-sail-credentials.txt}"
    local url_host="${host:-SERVER_IP_UNKNOWN}"
    local ip_host="${srv_ip:-${url_host}}"
    local clean_wbp="${wbp#/}"
    clean_wbp="${clean_wbp%/}"
    local display_path="/"
    [[ -n "$clean_wbp" ]] && display_path="/${clean_wbp}/"
    local primary_url="${scheme}://${url_host}:${port}${display_path}"
    local http_url="http://${ip_host}:${port}${display_path}"
    install -d -m 700 /etc/x-ui 2> /dev/null
    local prev_umask
    prev_umask=$(umask)
    umask 077
    if ! {
        printf 'XUI_USERNAME=%q\n' "$u"
        printf 'XUI_PASSWORD=%q\n' "$p"
        printf 'XUI_PANEL_PORT=%q\n' "$port"
        printf 'XUI_WEB_BASE_PATH=%q\n' "$clean_wbp"
        printf 'XUI_ACCESS_URL=%q\n' "$primary_url"
        printf 'XUI_API_TOKEN=%q\n' "$token"
        printf 'XUI_DB_TYPE=%q\n' "$dbtype"
    } > "$result_file"; then
        umask "$prev_umask"
        echo -e "${yellow}警告：无法写入 ${result_file}。${plain}" >&2
        return 1
    fi
    chmod 600 "$result_file" 2> /dev/null
    chown root:root "$result_file" 2> /dev/null || true

    # 同时保存人类可读的中文凭据汇总文件（兼容旧版安装习惯）
    if {
        cat << CREDEOF
========================================
X-Sail 面板登录凭据
========================================
生成时间: $(date '+%Y-%m-%d %H:%M:%S')

用户名:   ${u}
密码:     ${p}
端口:     ${port}
访问路径: ${display_path}
数据库:   ${dbtype}
API Token: ${token}

========================================
登录地址:
========================================
CREDEOF
        if [[ "$scheme" == "https" ]]; then
            echo "HTTPS: ${primary_url}"
            echo "HTTP:  ${http_url}"
        else
            echo "HTTP:  ${primary_url}"
        fi
        cat << CREDEOF

========================================
安全提示:
========================================
1. 请妥善保管此文件（权限 600，仅 root 可读）
2. 首次登录后建议及时修改密码
3. 如忘记凭据，可执行 x-sail 菜单（选 7）重置
4. 查看凭据命令: cat ${cred_file}
========================================
CREDEOF
    } > "$cred_file" 2> /dev/null; then
        chmod 600 "$cred_file" 2> /dev/null
        chown root:root "$cred_file" 2> /dev/null || true
        echo -e "${green}登录凭据已保存至 ${cred_file} 与 ${result_file}（权限 600）${plain}"
    else
        echo -e "${green}安装结果已保存至 ${result_file}（权限 600）${plain}"
    fi
    umask "$prev_umask"
}

# RHEL-family initdb writes pg_hba.conf host rules with ident auth, which
# compares the OS username against the Postgres role and always rejects the
# randomly generated panel role over TCP (#5806). Prepend password-auth rules
# scoped to the panel database; first match wins, and md5 also accepts
# scram-sha-256-stored verifiers, so this works on every supported distro.
pg_ensure_hba_password_auth() {
    local pg_db="$1"
    local hba_file
    hba_file=$(sudo -u postgres psql -tAc 'SHOW hba_file' 2> /dev/null | tr -d '[:space:]')
    [[ -n "${hba_file}" && -f "${hba_file}" ]] || return 0
    grep -Eq "^host[[:space:]]+${pg_db}[[:space:]]" "${hba_file}" && return 0
    local tmp
    tmp=$(mktemp) || return 1
    {
        echo "# Added by 3x-ui: allow password logins for the panel database."
        echo "host    ${pg_db}    all    127.0.0.1/32    md5"
        echo "host    ${pg_db}    all    ::1/128         md5"
        cat "${hba_file}"
    } > "${tmp}" || {
        rm -f "${tmp}"
        return 1
    }
    cat "${tmp}" > "${hba_file}" || {
        rm -f "${tmp}"
        return 1
    }
    rm -f "${tmp}"
    sudo -u postgres psql -tAc 'SELECT pg_reload_conf()' > /dev/null 2>&1 || true
}

# New installs get this PostgreSQL major from the official PGDG repository; distros or
# CPU architectures PGDG does not build for fall back to the distribution's own package.
PG_TARGET_MAJOR=18

pg_has_debian_cluster() {
    command -v pg_lsclusters > /dev/null 2>&1 && [[ -n "$(pg_lsclusters -h 2> /dev/null)" ]]
}

# Installs postgresql-${PG_TARGET_MAJOR} from apt.postgresql.org. On failure it removes the
# repository it added, so an unsupported release cannot break later `apt-get update` runs.
pg_apt_install_pgdg_server() {
    local list added_lists=()
    for list in /etc/apt/sources.list.d/pgdg.list /etc/apt/sources.list.d/pgdg.sources; do
        [[ -e "${list}" ]] || added_lists+=("${list}")
    done
    if apt-get install -y -q postgresql-common ca-certificates gnupg >&2 \
        && /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y >&2 \
        && apt-get install -y -q "postgresql-${PG_TARGET_MAJOR}" >&2; then
        return 0
    fi
    for list in "${added_lists[@]}"; do
        rm -f "${list}"
    done
    apt-get update >&2 || true
    echo -e "${yellow}当前系统暂不支持官方源 PostgreSQL ${PG_TARGET_MAJOR}，改为安装系统默认软件源中的 PostgreSQL。${plain}" >&2
    return 1
}

# Installs postgresql${PG_TARGET_MAJOR}-server from the PGDG yum repository (EL 8+ only); on
# failure it undoes the repository and module changes it made. The caller runs initdb.
pg_el_install_pgdg_server() {
    local elver
    elver=$(rpm -E %rhel 2> /dev/null)
    [[ "${elver}" =~ ^[0-9]+$ && "${elver}" -ge 8 ]] && command -v dnf > /dev/null 2>&1 || return 1
    [[ -f /var/lib/pgsql/data/PG_VERSION ]] && return 1
    local added_repo=false
    if ! rpm -q pgdg-redhat-repo > /dev/null 2>&1; then
        if dnf install -y -q "https://download.postgresql.org/pub/repos/yum/reporpms/EL-${elver}-$(uname -m)/pgdg-redhat-repo-latest.noarch.rpm" >&2; then
            added_repo=true
            dnf -qy module disable postgresql > /dev/null 2>&1 || true
        fi
    fi
    if rpm -q pgdg-redhat-repo > /dev/null 2>&1 \
        && dnf install -y -q "postgresql${PG_TARGET_MAJOR}-server" "postgresql${PG_TARGET_MAJOR}-contrib" >&2; then
        return 0
    fi
    if [[ "${added_repo}" == "true" ]]; then
        dnf -qy module reset postgresql > /dev/null 2>&1 || true
        dnf remove -y -q pgdg-redhat-repo >&2 || true
    fi
    echo -e "${yellow}当前系统暂不支持官方源 PostgreSQL ${PG_TARGET_MAJOR}，改为安装系统默认软件源中的 PostgreSQL。${plain}" >&2
    return 1
}

install_postgres_local() {
    local pg_user pg_pass
    pg_pass=$(gen_random_string 24)
    local pg_db="xui"
    local pg_host="127.0.0.1"
    local pg_port="5432"

    local pg_service="postgresql"
    case "${release}" in
        ubuntu | debian | armbian)
            apt-get update >&2 || return 1
            if pg_has_debian_cluster || ! pg_apt_install_pgdg_server; then
                apt-get install -y -q postgresql >&2 || return 1
            fi
            ;;
        fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol | centos)
            if [[ "${release}" != "fedora" && "${release}" != "amzn" ]] && pg_el_install_pgdg_server; then
                pg_service="postgresql-${PG_TARGET_MAJOR}"
                [[ -f "/var/lib/pgsql/${PG_TARGET_MAJOR}/data/PG_VERSION" ]] \
                    || "/usr/pgsql-${PG_TARGET_MAJOR}/bin/postgresql-${PG_TARGET_MAJOR}-setup" initdb >&2 || return 1
            else
                if [[ "${release}" == "centos" && "${VERSION_ID}" =~ ^7 ]]; then
                    yum install -y postgresql-server postgresql-contrib >&2 || return 1
                else
                    dnf install -y -q postgresql-server postgresql-contrib >&2 || return 1
                fi
                [[ -d /var/lib/pgsql/data && -f /var/lib/pgsql/data/PG_VERSION ]] || postgresql-setup --initdb >&2 || return 1
            fi
            ;;
        arch | manjaro | parch)
            pacman -Sy --noconfirm postgresql >&2 || return 1
            if [[ ! -f /var/lib/postgres/data/PG_VERSION ]]; then
                sudo -u postgres initdb -D /var/lib/postgres/data >&2 || return 1
            fi
            ;;
        opensuse-tumbleweed | opensuse-leap)
            zypper -q install -y postgresql-server postgresql-contrib >&2 || return 1
            if [[ ! -f /var/lib/pgsql/data/PG_VERSION ]]; then
                install -d -o postgres -g postgres -m 700 /var/lib/pgsql/data >&2 || return 1
                su - postgres -c "initdb -D /var/lib/pgsql/data" >&2 || return 1
            fi
            ;;
        alpine)
            apk add --no-cache postgresql postgresql-contrib >&2 || return 1
            if [[ ! -f /var/lib/postgresql/data/PG_VERSION ]]; then
                /etc/init.d/postgresql setup >&2 || return 1
            fi
            rc-update add postgresql default >&2 2> /dev/null || true
            rc-service postgresql start >&2 || return 1
            ;;
        *)
            echo -e "${red}暂不支持在该发行版上自动安装 PostgreSQL：${release}${plain}" >&2
            return 1
            ;;
    esac

    if [[ "${release}" != "alpine" ]]; then
        systemctl enable --now "${pg_service}" >&2 || return 1
    fi

    # Wait briefly for the server to accept connections.
    local i
    for i in 1 2 3 4 5; do
        sudo -u postgres psql -tAc 'SELECT 1' > /dev/null 2>&1 && break
        sleep 1
    done

    local existing_owner=""
    existing_owner=$(sudo -u postgres psql -tAc \
        "SELECT pg_catalog.pg_get_userbyid(datdba) FROM pg_database WHERE datname='${pg_db}'" 2> /dev/null \
        | tr -d '[:space:]')
    if [[ -n "${existing_owner}" && "${existing_owner}" != "postgres" ]]; then
        pg_user="${existing_owner}"
    else
        pg_user=$(gen_random_string 8)
    fi

    # Idempotent role/db creation. Identifiers are double-quoted because a
    # random username may start with a digit, which Postgres rejects unquoted.
    sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='${pg_user}'" 2> /dev/null \
        | grep -q 1 \
        || sudo -u postgres psql -c "CREATE USER \"${pg_user}\" WITH PASSWORD '${pg_pass}';" >&2 || return 1

    sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='${pg_db}'" 2> /dev/null \
        | grep -q 1 \
        || sudo -u postgres psql -c "CREATE DATABASE \"${pg_db}\" OWNER \"${pg_user}\";" >&2 || return 1

    sudo -u postgres psql -c "ALTER USER \"${pg_user}\" WITH PASSWORD '${pg_pass}';" >&2 || return 1

    pg_ensure_hba_password_auth "${pg_db}" \
        || echo -e "${yellow}警告：未能自动更新 pg_hba.conf，PostgreSQL 可能会拒绝面板的本地密码连接（ident 认证）。${plain}" >&2

    local pg_pass_enc
    pg_pass_enc=$(printf '%s' "${pg_pass}" | sed -e 's/%/%25/g' -e 's/:/%3A/g' -e 's/@/%40/g' -e 's|/|%2F|g' -e 's/?/%3F/g' -e 's/#/%23/g')

    if [[ -n "${PG_CRED_FILE:-}" ]]; then
        local prev_umask
        prev_umask=$(umask)
        umask 077
        if ! cat > "${PG_CRED_FILE}" << EOF; then
PG_USER=${pg_user}
PG_PASS=${pg_pass}
PG_HOST=${pg_host}
PG_PORT=${pg_port}
PG_DB=${pg_db}
EOF
            umask "${prev_umask}"
            echo -e "${red}无法写入 PostgreSQL 临时凭据文件 ${PG_CRED_FILE}${plain}" >&2
            return 1
        fi
        umask "${prev_umask}"
    fi

    echo "postgres://${pg_user}:${pg_pass_enc}@${pg_host}:${pg_port}/${pg_db}?sslmode=disable"
    return 0
}

ensure_pg_client() {
    if command -v pg_dump > /dev/null 2>&1 && command -v pg_restore > /dev/null 2>&1; then
        return 0
    fi
    echo -e "${yellow}正在安装 PostgreSQL 客户端工具（pg_dump/pg_restore），用于面板内数据库备份与恢复...${plain}" >&2
    case "${release}" in
        ubuntu | debian | armbian)
            apt-get update >&2 && apt-get install -y -q postgresql-client >&2 || return 1
            ;;
        fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol)
            dnf install -y -q postgresql >&2 || return 1
            ;;
        centos)
            if [[ "${VERSION_ID}" =~ ^7 ]]; then
                yum install -y postgresql >&2 || return 1
            else
                dnf install -y -q postgresql >&2 || return 1
            fi
            ;;
        arch | manjaro | parch)
            pacman -Sy --noconfirm postgresql >&2 || return 1
            ;;
        opensuse-tumbleweed | opensuse-leap)
            zypper -q install -y postgresql >&2 || return 1
            ;;
        alpine)
            apk add --no-cache postgresql-client >&2 || return 1
            ;;
        *)
            return 1
            ;;
    esac
    command -v pg_dump > /dev/null 2>&1 && command -v pg_restore > /dev/null 2>&1
}

# 多源安装 acme.sh（get.acme.sh 在部分网络下不可用，自动回退 GitHub 源码包 / git clone）
install_acme() {
    local account_email="${1:-${XUI_ACME_EMAIL:-}}"
    local acme="$HOME/.acme.sh/acme.sh"
    local log="/tmp/acme-install.log"
    local ok=0

    if [[ -x "$acme" ]]; then
        echo -e "${green}检测到已安装 acme.sh：${acme}${plain}"
        return 0
    fi

    echo -e "${green}正在安装 acme.sh（安装日志：${log}）...${plain}"
    : > "$log"

    # 方式 1：官方一键脚本
    if curl -fsSL --max-time 60 https://get.acme.sh -o /tmp/get-acme.sh 2>> "$log"; then
        if [[ -n "$account_email" ]]; then
            sh /tmp/get-acme.sh email="$account_email" >> "$log" 2>&1 && [[ -x "$acme" ]] && ok=1
        else
            sh /tmp/get-acme.sh >> "$log" 2>&1 && [[ -x "$acme" ]] && ok=1
        fi
        rm -f /tmp/get-acme.sh
    else
        echo "[WARN] 无法下载 https://get.acme.sh" >> "$log"
    fi

    # 方式 2：GitHub 源码包兜底
    if [[ $ok -ne 1 ]]; then
        echo -e "${yellow}官方源不可达，改用 GitHub 源码包安装 acme.sh...${plain}"
        if curl -fsSL --max-time 180 https://github.com/acmesh-official/acme.sh/archive/master.tar.gz -o /tmp/acme-master.tar.gz 2>> "$log"; then
            rm -rf /tmp/acme.sh-master
            tar xzf /tmp/acme-master.tar.gz -C /tmp >> "$log" 2>&1
            if [[ -d /tmp/acme.sh-master ]]; then
                if [[ -n "$account_email" ]]; then
                    (cd /tmp/acme.sh-master && ./acme.sh --install --home "$HOME/.acme.sh" --accountemail "$account_email" >> "$log" 2>&1) && [[ -x "$acme" ]] && ok=1
                else
                    (cd /tmp/acme.sh-master && ./acme.sh --install --home "$HOME/.acme.sh" >> "$log" 2>&1) && [[ -x "$acme" ]] && ok=1
                fi
            fi
            rm -rf /tmp/acme-master.tar.gz /tmp/acme.sh-master
        else
            echo "[WARN] 无法下载 acme.sh GitHub 源码包" >> "$log"
        fi
    fi

    # 方式 3：git clone 兜底
    if [[ $ok -ne 1 ]] && command -v git > /dev/null 2>&1; then
        echo -e "${yellow}源码包安装失败，改用 git clone 安装 acme.sh...${plain}"
        rm -rf /tmp/acme-git
        if git clone --depth=1 https://github.com/acmesh-official/acme.sh.git /tmp/acme-git >> "$log" 2>&1; then
            if [[ -n "$account_email" ]]; then
                (cd /tmp/acme-git && ./acme.sh --install --home "$HOME/.acme.sh" --accountemail "$account_email" >> "$log" 2>&1) && [[ -x "$acme" ]] && ok=1
            else
                (cd /tmp/acme-git && ./acme.sh --install --home "$HOME/.acme.sh" >> "$log" 2>&1) && [[ -x "$acme" ]] && ok=1
            fi
            rm -rf /tmp/acme-git
        fi
    fi

    if [[ $ok -ne 1 ]]; then
        echo -e "${red}acme.sh 安装失败：无法访问 get.acme.sh 与 github.com${plain}"
        echo "----- 安装日志（末尾 15 行）-----"
        tail -n 15 "$log" 2> /dev/null
        echo "------------------------------"
        return 1
    fi
    echo -e "${green}acme.sh 安装成功！${plain}"
    return 0
}

# 校验域名 DNS A 记录是否已解析到本机公网 IP（避免白等 Let's Encrypt 报错）
check_domain_dns() {
    local domain="$1"
    local server_ip="${2:-}"
    local domain_ip=""

    if [[ -z "$server_ip" ]]; then
        server_ip=$(curl -fsS --max-time 6 https://api4.ipify.org 2> /dev/null || curl -fsS --max-time 6 https://ipv4.icanhazip.com 2> /dev/null || true)
    fi
    if [[ -z "$server_ip" ]]; then
        echo -e "${yellow}无法获取本机公网 IP，跳过 DNS 预检${plain}"
        return 0
    fi
    if command -v dig > /dev/null 2>&1; then
        domain_ip=$(dig +short A "$domain" @8.8.8.8 2> /dev/null | grep -Eo '^[0-9.]+$' | tail -n1)
    fi
    if [[ -z "$domain_ip" ]] && command -v nslookup > /dev/null 2>&1; then
        domain_ip=$(nslookup "$domain" 8.8.8.8 2> /dev/null | awk '/^Address: /{print $2}' | grep -Eo '^[0-9.]+$' | tail -n1)
    fi
    if [[ -z "$domain_ip" ]] && command -v getent > /dev/null 2>&1; then
        domain_ip=$(getent ahostsv4 "$domain" 2> /dev/null | awk '{print $1; exit}')
    fi
    if [[ -z "$domain_ip" ]]; then
        echo -e "${yellow}未解析到 ${domain} 的 IPv4 A 记录，请确认已在 DNS 服务商添加解析。${plain}"
        if [[ "$NONINTERACTIVE" != "1" ]]; then
            local ans=""
            read -rp "是否仍然继续申请证书？[y/N]: " ans
            [[ "$ans" =~ ^[Yy]$ ]] && return 0
            return 1
        fi
        return 0
    fi
    echo -e "${green}DNS 校验：本机 IP = ${server_ip}，域名解析 IP = ${domain_ip}${plain}"
    if [[ "$server_ip" == "$domain_ip" ]]; then
        echo -e "${green}✓ DNS 解析正确！${plain}"
        return 0
    fi
    echo -e "${yellow}警告：域名解析 IP (${domain_ip}) 与本机公网 IP (${server_ip}) 不一致，直接申请大概率会失败（若套了 Cloudflare 橙云代理，请先关闭代理后再申请）。${plain}"
    if [[ "$NONINTERACTIVE" != "1" ]]; then
        local ans=""
        read -rp "是否仍然继续申请证书？[y/N]: " ans
        [[ "$ans" =~ ^[Yy]$ ]] && return 0
        return 1
    fi
    return 0
}

setup_ssl_certificate() {
    local domain="$1"
    local server_ip="$2"
    local existing_port="$3"
    local existing_webBasePath="$4"

    echo -e "${green}正在配置 SSL 证书...${plain}"

    if ! command -v ~/.acme.sh/acme.sh &> /dev/null; then
        install_acme "admin@${domain}"
        if [ $? -ne 0 ]; then
            echo -e "${yellow}acme.sh 安装失败，跳过 SSL 证书配置${plain}"
            return 1
        fi
    fi

    local certPath="/root/cert/${domain}"
    mkdir -p "$certPath"

    echo -e "${green}正在为 ${domain} 申请 SSL 证书...${plain}"
    echo -e "${yellow}提示：请确保 80 端口已放行且外网可访问${plain}"

    local listen_args=()
    local listen_flag
    listen_flag="$(acme_listen_flag)"
    [[ -n "$listen_flag" ]] && listen_args+=("$listen_flag")

    acme_issue_domain_with_fallback "${domain}" -d "${domain}" "${listen_args[@]}" --standalone --httpport 80 --force

    if [ $? -ne 0 ]; then
        echo -e "${yellow}为 ${domain} 签发证书失败${plain}"
        echo -e "${yellow}请确认 80 端口已放行，稍后可通过运行 x-sail 菜单重新申请${plain}"
        rm -rf ~/.acme.sh/${domain} ~/.acme.sh/${domain}_ecc 2> /dev/null
        rm -rf "$certPath" 2> /dev/null
        return 1
    fi

    ~/.acme.sh/acme.sh --installcert --force -d ${domain} \
        --key-file /root/cert/${domain}/privkey.pem \
        --fullchain-file /root/cert/${domain}/fullchain.pem \
        --reloadcmd "systemctl restart x-ui || rc-service x-ui restart" > /dev/null 2>&1

    if [ $? -ne 0 ]; then
        echo -e "${yellow}安装证书文件失败${plain}"
        return 1
    fi

    ~/.acme.sh/acme.sh --upgrade --auto-upgrade > /dev/null 2>&1
    chmod 600 $certPath/privkey.pem 2> /dev/null
    chmod 644 $certPath/fullchain.pem 2> /dev/null

    local webCertFile="/root/cert/${domain}/fullchain.pem"
    local webKeyFile="/root/cert/${domain}/privkey.pem"

    if [[ -f "$webCertFile" && -f "$webKeyFile" ]]; then
        ${xui_folder}/x-ui cert -webCert "$webCertFile" -webCertKey "$webKeyFile" > /dev/null 2>&1
        echo -e "${green}SSL 证书安装并配置成功！${plain}"
        return 0
    else
        echo -e "${yellow}未找到证书文件${plain}"
        return 1
    fi
}

# Issue Let's Encrypt IP certificate with shortlived profile (~6 days validity)
# Requires acme.sh and port 80 open for HTTP-01 challenge
setup_ip_certificate() {
    local ipv4="$1"
    local ipv6="${2:-}"
    local certDir="${3:-/root/cert/ip}"
    if ! ip_ssl_ipv4 "$ipv4" || { [[ -n "$ipv6" ]] && ! ip_ssl_public_ipv6 "$ipv6"; }; then
        printf '无效的 IP 证书地址。\n' >&2
        return 1
    fi

    echo -e "${green}正在配置 Let's Encrypt IP 证书（短期证书模式）...${plain}"
    echo -e "${yellow}提示：IP 证书有效期约 6 天，已配置定时任务自动续期。${plain}"
    echo -e "${yellow}默认使用 80 端口进行 HTTP-01 验证；若使用其他端口，需确保外部 80 端口已转发到该端口。${plain}"

    if ! command -v ~/.acme.sh/acme.sh &> /dev/null; then
        install_acme
        if [ $? -ne 0 ]; then
            echo -e "${red}acme.sh 安装失败${plain}"
            return 1
        fi
    fi

    local reloadCmd="systemctl restart x-ui 2>/dev/null || rc-service x-ui restart 2>/dev/null"

    local WebPort=""
    prompt_or_default WebPort "ACME HTTP-01 监听端口（直接回车默认 80）: " "80" XUI_ACME_HTTP_PORT
    WebPort="${WebPort:-80}"
    if ! [[ "${WebPort}" =~ ^[0-9]+$ ]] || ((WebPort < 1 || WebPort > 65535)); then
        echo -e "${red}输入的端口无效，已回退至默认 80 端口。${plain}"
        WebPort=80
    fi
    echo -e "${green}将使用 ${WebPort} 端口进行独立验证。${plain}"
    if [[ "${WebPort}" -ne 80 ]]; then
        echo -e "${yellow}提醒：Let's Encrypt 仍会访问外部 80 端口，请确保外部 80 已转发至 ${WebPort}。${plain}"
    fi

    while true; do
        if is_port_in_use "${WebPort}"; then
            echo -e "${yellow}端口 ${WebPort} 当前已被占用。${plain}"

            local alt_port=""
            if [[ "$NONINTERACTIVE" == "1" ]]; then
                echo -e "${red}端口 ${WebPort} 被占用，非交互模式下无法继续申请。${plain}"
                return 1
            fi
            read -rp "请输入其他空闲监听端口（直接回车放弃申请）: " alt_port
            alt_port="${alt_port// /}"
            if [[ -z "${alt_port}" ]]; then
                echo -e "${red}端口 ${WebPort} 被占用，已中止 IP 证书申请。${plain}"
                return 1
            fi
            if ! [[ "${alt_port}" =~ ^[0-9]+$ ]] || ((alt_port < 1 || alt_port > 65535)); then
                echo -e "${red}输入的端口无效。${plain}"
                return 1
            fi
            WebPort="${alt_port}"
            continue
        else
            echo -e "${green}端口 ${WebPort} 空闲，准备开始申请证书。${plain}"
            break
        fi
    done

    ip_ssl_enable_openrc_cron "$release" || return 1
    if [[ -n "${XUI_ACME_EMAIL:-}" ]]; then
        ~/.acme.sh/acme.sh --register-account --server letsencrypt -m "${XUI_ACME_EMAIL}" \
            || echo -e "${yellow}未能使用 ${XUI_ACME_EMAIL} 注册 Let's Encrypt 账户，继续无邮箱申请。${plain}"
    fi
    if ! ip_ssl_issue_and_install "$HOME/.acme.sh/acme.sh" "$ipv4" "$ipv6" "$WebPort" "$certDir" "$reloadCmd"; then
        return 1
    fi
    echo -e "${green}证书文件安装并校验成功！${plain}"
    ~/.acme.sh/acme.sh --upgrade --auto-upgrade > /dev/null 2>&1

    echo -e "${green}正在为面板写入证书路径...${plain}"
    ${xui_folder}/x-ui cert -webCert "${certDir}/fullchain.pem" -webCertKey "${certDir}/privkey.pem"

    if [ $? -ne 0 ]; then
        echo -e "${yellow}警告：自动写入面板证书路径失败，证书文件位于：${plain}"
        echo -e "  证书公钥: ${certDir}/fullchain.pem"
        echo -e "  证书私钥: ${certDir}/privkey.pem"
    else
        echo -e "${green}面板证书路径配置成功！${plain}"
    fi

    echo -e "${green}IP 证书已安装并配置完成！${plain}"
    echo -e "${green}证书有效期约 6 天，已自动接入 x-ui IP 证书定时续期任务。${plain}"
    return 0
}

# Comprehensive domain SSL certificate issuance via acme.sh (with DNS check & concise flow)
ssl_cert_issue() {
    local server_ip="${1:-}"
    local existing_webBasePath=$(${xui_folder}/x-ui setting -show true | grep 'webBasePath:' | awk -F': ' '{print $2}' | tr -d '[:space:]' | sed 's#^/##')
    local existing_port=$(${xui_folder}/x-ui setting -show true | grep 'port:' | awk -F': ' '{print $2}' | tr -d '[:space:]')

    local domain=""
    if [[ "$NONINTERACTIVE" == "1" || -n "${XUI_DOMAIN:-}" ]]; then
        domain="${XUI_DOMAIN// /}"
        if [[ -z "$domain" ]] || ! is_domain "$domain"; then
            echo -e "${red}域名证书模式需要有效的域名（当前值：'${XUI_DOMAIN:-}'）。${plain}"
            return 1
        fi
        echo -e "${green}使用指定域名：${domain}${plain}"
    else
        while true; do
            read -rp "请输入已解析到本机的域名（如 panel.example.com，直接回车跳过）: " domain
            domain="${domain// /}"

            if [[ -z "$domain" ]]; then
                echo -e "${yellow}未输入域名，已取消域名证书申请。${plain}"
                return 1
            fi

            if ! is_domain "$domain"; then
                echo -e "${red}域名格式不正确：${domain}，请重新输入。${plain}"
                continue
            fi

            if ! check_domain_dns "$domain" "$server_ip"; then
                continue
            fi

            break
        done
    fi

    if ! command -v ~/.acme.sh/acme.sh &> /dev/null; then
        install_acme "admin@${domain}" || return 1
    fi

    echo -e "${green}正在检查域名 ${domain} 的已有证书状态...${plain}"
    SSL_ISSUED_DOMAIN="${domain}"

    local cert_exists=0
    if ~/.acme.sh/acme.sh --list 2> /dev/null | awk '{print $1}' | grep -Fxq "${domain}"; then
        local acmeCertDir=""
        if [[ -s ~/.acme.sh/${domain}_ecc/fullchain.cer && -s ~/.acme.sh/${domain}_ecc/${domain}.key ]]; then
            acmeCertDir=~/.acme.sh/${domain}_ecc
        elif [[ -s ~/.acme.sh/${domain}/fullchain.cer && -s ~/.acme.sh/${domain}/${domain}.key ]]; then
            acmeCertDir=~/.acme.sh/${domain}
        fi
        if [[ -n "${acmeCertDir}" ]]; then
            cert_exists=1
            local certInfo=$(~/.acme.sh/acme.sh --list 2> /dev/null | grep -F "${domain}")
            echo -e "${yellow}检测到 ${domain} 已有有效证书，将直接复用。${plain}"
            [[ -n "${certInfo}" ]] && echo "$certInfo"
        else
            echo -e "${yellow}检测到 ${domain} 残留不完整的 acme.sh 状态，正在清理并重新申请...${plain}"
            rm -rf ~/.acme.sh/${domain} ~/.acme.sh/${domain}_ecc
        fi
    fi
    if [[ ${cert_exists} -eq 0 ]]; then
        echo -e "${green}域名 ${domain} 检查通过，准备申请证书...${plain}"
    fi

    certPath="/root/cert/${domain}"
    rm -rf "$certPath"
    mkdir -p "$certPath"

    local WebPort="${XUI_ACME_HTTP_PORT:-80}"
    if [[ ! ${WebPort} =~ ^[1-9][0-9]*$ || ${WebPort} -gt 65535 ]]; then
        echo -e "${yellow}端口 ${WebPort} 无效，自动回退至默认 80 端口。${plain}"
        WebPort=80
    fi

    echo -e "${yellow}临时停止面板以释放端口并申请证书...${plain}"
    systemctl stop x-ui 2> /dev/null || rc-service x-ui stop 2> /dev/null

    local use_alpn=0
    if [[ ${cert_exists} -eq 0 ]] && is_port_in_use "${WebPort}"; then
        echo -e "${yellow}检测到端口 ${WebPort} 当前被占用。${plain}"
        if [[ "${WebPort}" == "80" ]] && ! is_port_in_use 443; then
            echo -e "${green}检测到 443 端口空闲，自动切换为 TLS-ALPN-01 (443) 模式申请证书！${plain}"
            use_alpn=1
        elif [[ "$NONINTERACTIVE" != "1" ]]; then
            local alt_port=""
            read -rp "请输入其他用于 HTTP-01 验证的空闲端口（直接回车放弃申请）: " alt_port
            alt_port="${alt_port// /}"
            if [[ -z "${alt_port}" || ! "${alt_port}" =~ ^[1-9][0-9]*$ || "${alt_port}" -gt 65535 ]]; then
                echo -e "${red}端口 ${WebPort} 被占用且未提供有效备用端口，已中止申请。${plain}"
                systemctl start x-ui 2> /dev/null || rc-service x-ui start 2> /dev/null
                return 1
            fi
            WebPort="${alt_port}"
        else
            echo -e "${red}端口 ${WebPort} 被占用，非交互模式下无法继续申请。${plain}"
            systemctl start x-ui 2> /dev/null || rc-service x-ui start 2> /dev/null
            return 1
        fi
    fi

    if [[ ${cert_exists} -eq 0 ]]; then
        local listen_args=()
        local listen_flag
        listen_flag="$(acme_listen_flag)"
        [[ -n "$listen_flag" ]] && listen_args+=("$listen_flag")

        local issue_rc=0
        if [[ "$use_alpn" == "1" ]]; then
            echo -e "${green}正在通过 443 端口 (ALPN) 向 Let's Encrypt 申请证书（约 10~60 秒）...${plain}"
            acme_issue_domain_with_fallback "${domain}" -d "${domain}" "${listen_args[@]}" --alpn --tlsport 443 --force
            issue_rc=$?
        else
            echo -e "${green}正在通过 ${WebPort} 端口向 Let's Encrypt 申请证书（约 10~60 秒）...${plain}"
            acme_issue_domain_with_fallback "${domain}" -d "${domain}" "${listen_args[@]}" --standalone --httpport "${WebPort}" --force
            issue_rc=$?
        fi
        if [ $issue_rc -ne 0 ]; then
            echo -e "${red}证书签发失败，请检查 DNS 解析与 80/443 端口放行情况。${plain}"
            rm -rf ~/.acme.sh/${domain} ~/.acme.sh/${domain}_ecc
            systemctl start x-ui 2> /dev/null || rc-service x-ui start 2> /dev/null
            return 1
        else
            echo -e "${green}证书签发成功，正在安装证书...${plain}"
        fi
    else
        echo -e "${green}正在安装已有证书...${plain}"
    fi

    local reloadCmd="${XUI_ACME_RELOADCMD:-systemctl restart x-ui || rc-service x-ui restart}"

    local installOutput=""
    installOutput=$(~/.acme.sh/acme.sh --installcert --force -d ${domain} \
        --key-file /root/cert/${domain}/privkey.pem \
        --fullchain-file /root/cert/${domain}/fullchain.pem --reloadcmd "${reloadCmd}" 2>&1)
    local installRc=$?
    echo "${installOutput}"

    local installWroteFiles=0
    if echo "${installOutput}" | grep -q "Installing key to:" && echo "${installOutput}" | grep -q "Installing full chain to:"; then
        installWroteFiles=1
    fi

    if [[ -f "/root/cert/${domain}/privkey.pem" && -f "/root/cert/${domain}/fullchain.pem" && (${installRc} -eq 0 || ${installWroteFiles} -eq 1) ]]; then
        echo -e "${green}证书安装成功，正在开启自动续期...${plain}"
    else
        echo -e "${red}证书安装失败，已中止。${plain}"
        if [[ ${cert_exists} -eq 0 ]]; then
            rm -rf ~/.acme.sh/${domain} ~/.acme.sh/${domain}_ecc
        fi
        systemctl start x-ui 2> /dev/null || rc-service x-ui start 2> /dev/null
        return 1
    fi

    ~/.acme.sh/acme.sh --upgrade --auto-upgrade > /dev/null 2>&1 || true
    chmod 600 $certPath/privkey.pem 2> /dev/null
    chmod 644 $certPath/fullchain.pem 2> /dev/null
    echo -e "${green}已开启 acme.sh 自动续期（续期后自动重启面板），证书目录：/root/cert/${domain}/${plain}"

    systemctl start x-ui 2> /dev/null || rc-service x-ui start 2> /dev/null

    local webCertFile="/root/cert/${domain}/fullchain.pem"
    local webKeyFile="/root/cert/${domain}/privkey.pem"

    if [[ -f "$webCertFile" && -f "$webKeyFile" ]]; then
        ${xui_folder}/x-ui cert -webCert "$webCertFile" -webCertKey "$webKeyFile" > /dev/null 2>&1
        echo -e "${green}✓ 已自动为面板启用 HTTPS 证书！${plain}"
        echo -e "  证书文件: ${webCertFile}"
        echo -e "  私钥文件: ${webKeyFile}"
        echo -e "${green}HTTPS 访问地址: https://${domain}:${existing_port}/${existing_webBasePath}${plain}"
        systemctl restart x-ui 2> /dev/null || rc-service x-ui restart 2> /dev/null
    else
        echo -e "${red}错误：未找到域名 ${domain} 的证书或私钥文件。${plain}"
        return 1
    fi

    return 0
}

# Reusable interactive SSL setup (domain or IP)
# Sets global `SSL_HOST` to the chosen domain/IP for Access URL usage
prompt_and_setup_ssl() {
    local panel_port="$1"
    local web_base_path="$2"
    local server_ip="$3"

    local ssl_choice=""
    SSL_SCHEME="https"
    SSL_CERT_MODE="none"

    echo -e "${yellow}请选择 SSL 证书配置方式：${plain}"
    echo -e "${green}1.${plain} Let's Encrypt 域名证书（90 天有效，自动续期，推荐有域名时使用）"
    echo -e "${green}2.${plain} Let's Encrypt IP 证书（免域名，6 天有效，自动续期）"
    echo -e "${green}3.${plain} 使用已有自定义证书（手动填写证书路径）"
    echo -e "${green}4.${plain} 跳过 SSL（纯 HTTP，仅建议配合反代 / SSH 隧道或稍后在面板内配置）"
    echo -e "${blue}说明：${plain}选项 1 与 2 需放行 80 端口（域名模式在 80 被占时可自动尝试 443 ALPN）。"
    if [[ "$NONINTERACTIVE" == "1" ]]; then
        case "${XUI_SSL_MODE:-none}" in
            domain) ssl_choice="1" ;;
            ip) ssl_choice="2" ;;
            none | "") ssl_choice="4" ;;
            *)
                echo -e "${yellow}未知的 XUI_SSL_MODE='${XUI_SSL_MODE}'，默认跳过 SSL（HTTP 模式）。${plain}"
                ssl_choice="4"
                ;;
        esac
    elif [[ "${SKIP_CERT:-0}" == "1" ]]; then
        echo -e "${yellow}检测到 SKIP_CERT=1，自动跳过 SSL 证书配置。${plain}"
        ssl_choice="4"
    elif [[ -n "${XUI_DOMAIN:-}" ]]; then
        echo -e "${green}检测到已指定域名 ${XUI_DOMAIN}，自动选择选项 1（域名证书）。${plain}"
        ssl_choice="1"
    else
        read -rp "请选择 [1-4]（直接回车默认选 2 申请 IP 证书）: " ssl_choice
        ssl_choice="${ssl_choice// /}" # Trim whitespace

        # Default to 2 (IP cert) if input is empty or invalid (not 1, 3 or 4)
        if [[ "$ssl_choice" != "1" && "$ssl_choice" != "3" && "$ssl_choice" != "4" ]]; then
            ssl_choice="2"
        fi
    fi

    case "$ssl_choice" in
        1)
            echo -e "${green}已选择 Let's Encrypt 域名证书模式...${plain}"
            if ssl_cert_issue "${server_ip}"; then
                local cert_domain="${SSL_ISSUED_DOMAIN}"
                if [[ -z "${cert_domain}" ]]; then
                    cert_domain=$(~/.acme.sh/acme.sh --list 2> /dev/null | tail -1 | awk '{print $1}')
                fi

                if [[ -n "${cert_domain}" ]]; then
                    SSL_HOST="${cert_domain}"
                    SSL_CERT_MODE="acme_domain"
                    echo -e "${green}✓ 域名 SSL 证书配置成功：${cert_domain}${plain}"
                else
                    echo -e "${yellow}SSL 证书可能已签发，但未能提取域名信息${plain}"
                    SSL_HOST="${server_ip}"
                    SSL_CERT_MODE="acme_domain"
                fi
            else
                echo -e "${red}域名 SSL 证书配置失败，面板仍可通过 HTTP 访问，稍后可运行 x-sail 菜单重新申请。${plain}"
                SSL_SCHEME="http"
                SSL_HOST="${server_ip}"
                SSL_CERT_MODE="none"
            fi
            ;;
        2)
            echo -e "${green}已选择 Let's Encrypt IP 证书模式（6 天短期证书，自动续期）...${plain}"

            if [[ "$NONINTERACTIVE" != "1" ]]; then
                local ip_confirm=""
                read -rp "确认 ${server_ip} 为本机公网 IPv4 地址？[直接回车默认 Y]: " ip_confirm
                if [[ -n "$ip_confirm" && "$ip_confirm" != "y" && "$ip_confirm" != "Y" ]]; then
                    server_ip=""
                    while [[ -z "$server_ip" ]]; do
                        read -rp "请手动输入本机公网 IPv4 地址: " server_ip
                        server_ip="${server_ip// /}"
                        if ! ip_ssl_ipv4 "$server_ip"; then
                            echo -e "${red}无效的 IPv4 地址，请重新输入。${plain}"
                            server_ip=""
                        fi
                    done
                fi
            fi

            local ipv6_addr
            if ! ip_ssl_ipv4 "$server_ip"; then
                echo -e "${red}✗ IP 证书配置失败：公网 IPv4 地址无效，稍后可在 x-sail 菜单中重新申请。${plain}"
                SSL_SCHEME="http"
                SSL_HOST="${server_ip}"
            elif ! ipv6_addr=$(ip_ssl_select_ipv6 "$((1 - NONINTERACTIVE))" "${XUI_SSL_IPV6:-}"); then
                # A refused address neither shrinks the requested certificate nor aborts the install.
                echo -e "${red}✗ IP 证书配置失败：请修正 XUI_SSL_IPV6 后在 x-sail 菜单中重新申请。${plain}"
                SSL_SCHEME="http"
                SSL_HOST="${server_ip}"
            else
                # Stop panel if running (port 80 needed)
                if [[ $release == "alpine" ]]; then
                    rc-service x-ui stop > /dev/null 2>&1
                else
                    systemctl stop x-ui > /dev/null 2>&1
                fi

                if setup_ip_certificate "${server_ip}" "${ipv6_addr}"; then
                    SSL_HOST="${server_ip}"
                    SSL_CERT_MODE="acme_ip"
                    echo -e "${green}✓ Let's Encrypt IP 证书配置成功！${plain}"
                else
                    echo -e "${red}✗ IP 证书配置失败，请检查所选地址的 80 端口是否放行。${plain}"
                    SSL_SCHEME="http"
                    SSL_HOST="${server_ip}"
                    SSL_CERT_MODE="none"
                fi
            fi
            ;;
        3)
            echo -e "${green}已选择使用已有自定义证书...${plain}"
            local custom_cert=""
            local custom_key=""
            local custom_domain=""

            read -rp "请输入该证书对应的域名（直接回车则使用服务器 IP）: " custom_domain
            custom_domain="${custom_domain// /}"

            while true; do
                read -rp "请输入证书公钥文件绝对路径（如 /root/cert/xxx/fullchain.pem）: " custom_cert
                custom_cert=$(echo "$custom_cert" | tr -d '"' | tr -d "'")

                if [[ -f "$custom_cert" && -r "$custom_cert" && -s "$custom_cert" ]]; then
                    break
                elif [[ ! -f "$custom_cert" ]]; then
                    echo -e "${red}错误：文件不存在，请重新输入。${plain}"
                elif [[ ! -r "$custom_cert" ]]; then
                    echo -e "${red}错误：文件不可读，请检查权限。${plain}"
                else
                    echo -e "${red}错误：文件为空，请重新输入。${plain}"
                fi
            done

            while true; do
                read -rp "请输入证书私钥文件绝对路径（如 /root/cert/xxx/privkey.pem）: " custom_key
                custom_key=$(echo "$custom_key" | tr -d '"' | tr -d "'")

                if [[ -f "$custom_key" && -r "$custom_key" && -s "$custom_key" ]]; then
                    break
                elif [[ ! -f "$custom_key" ]]; then
                    echo -e "${red}错误：文件不存在，请重新输入。${plain}"
                elif [[ ! -r "$custom_key" ]]; then
                    echo -e "${red}错误：文件不可读，请检查权限。${plain}"
                else
                    echo -e "${red}错误：文件为空，请重新输入。${plain}"
                fi
            done

            ${xui_folder}/x-ui cert -webCert "$custom_cert" -webCertKey "$custom_key" > /dev/null 2>&1

            if [[ -n "$custom_domain" ]]; then
                SSL_HOST="$custom_domain"
            else
                SSL_HOST="${server_ip}"
            fi
            SSL_CERT_MODE="custom"

            echo -e "${green}✓ 自定义证书路径已写入面板。${plain}"
            echo -e "${yellow}提示：自定义证书需由您自行负责后续续期。${plain}"

            systemctl restart x-ui > /dev/null 2>&1 || rc-service x-ui restart > /dev/null 2>&1
            ;;
        4)
            echo ""
            echo -e "${yellow}⚠ 已选择跳过 SSL，面板将以纯 HTTP 方式运行。${plain}"
            echo -e "${yellow}建议后续在面板设置中上传证书、运行 x-sail 菜单 20 申请证书，或前置 Nginx/Caddy 反代。${plain}"
            echo ""

            SSL_SCHEME="http"
            SSL_HOST="${server_ip}"

            local bind_local=""
            if [[ "$NONINTERACTIVE" == "1" || "${SKIP_CERT:-0}" == "1" ]]; then
                bind_local="n"
            else
                read -rp "是否仅绑定本地 127.0.0.1（仅通过 SSH 隧道或本机反代访问）？[y/N]: " bind_local
            fi
            if [[ "$bind_local" == "y" || "$bind_local" == "Y" ]]; then
                ${xui_folder}/x-ui setting -listenIP "127.0.0.1" > /dev/null 2>&1
                SSL_HOST="127.0.0.1"
                echo -e "${green}✓ 面板已限制仅监听 127.0.0.1，外网无法直接访问。${plain}"
                echo ""
                echo -e "${green}在本地终端建立 SSH 隧道后访问面板：${plain}"
                echo -e "  密码登录方式："
                echo -e "  ${yellow}ssh -L 2222:127.0.0.1:${panel_port} root@${server_ip}${plain}"
                echo -e "  密钥登录方式："
                echo -e "  ${yellow}ssh -i <私钥路径> -L 2222:127.0.0.1:${panel_port} root@${server_ip}${plain}"
                echo -e "  建立隧道后在浏览器打开："
                echo -e "  ${yellow}http://localhost:2222/${web_base_path}${plain}"
                echo ""
                echo -e "${yellow}或者使用 Nginx / Caddy 反向代理到 127.0.0.1:${panel_port}。${plain}"
            else
                echo -e "${yellow}面板将监听所有网卡（HTTP），可通过 http://${server_ip}:${panel_port}/${web_base_path} 访问。${plain}"
            fi

            systemctl restart x-ui > /dev/null 2>&1 || rc-service x-ui restart > /dev/null 2>&1
            echo -e "${green}✓ 已跳过 SSL 证书配置。${plain}"
            ;;
        *)
            echo -e "${red}无效选项，已跳过 SSL 证书配置。${plain}"
            SSL_SCHEME="http"
            SSL_HOST="${server_ip}"
            ;;
    esac
}

config_after_install() {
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
    local existing_hasDefaultCredential=$(printf '%s\n' "$settings" | awk '/^hasDefaultCredential: / {print $2}')
    local existing_port=$(printf '%s\n' "$settings" | awk '/^port: / {print $2}')
    local existing_cert=$(${xui_folder}/x-ui setting -getCert true | grep 'cert:' | awk -F': ' '{print $2}' | tr -d '[:space:]')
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

    if [[ -z "$server_ip" ]]; then
        if [[ "$NONINTERACTIVE" == "1" ]]; then
            server_ip="${XUI_SERVER_IP:-}"
        else
            echo -e "${yellow}未能自动检测到本机公网 IPv4 地址。${plain}"
            while [[ -z "$server_ip" ]]; do
                read -rp "请手动输入本机公网 IPv4 地址: " server_ip
                server_ip="${server_ip// /}"
                if [[ ! "$server_ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
                    echo -e "${red}无效的 IPv4 地址，请重新输入。${plain}"
                    server_ip=""
                fi
            done
        fi
    fi

    INSTALL_FINAL_IP="${server_ip}"
    INSTALL_FINAL_USER=""
    INSTALL_FINAL_PASS=""
    INSTALL_FINAL_SUBPATH=""
    INSTALL_FINAL_API_TOKEN=""
    INSTALL_FINAL_DB_LABEL=""
    INSTALL_FINAL_SCHEME="http"
    INSTALL_FINAL_HOST="${server_ip}"
    INSTALL_FINAL_CERT_MODE="none"
    INSTALL_WAS_FRESH=0

    if [[ -z "$existing_webBasePath" ]]; then
        if [[ "$existing_hasDefaultCredential" == "true" ]]; then
            local config_webBasePath="${XUI_WEB_BASE_PATH:-$(gen_random_string 18)}"
            local config_username="${XUI_USERNAME:-$(gen_random_string 10)}"
            local config_password="${XUI_PASSWORD:-$(gen_random_string 10)}"
            local config_port=""

            local db_label="SQLite (/etc/x-ui/x-ui.db)"
            echo ""
            echo -e "${green}═══════════════════════════════════════════${plain}"
            echo -e "${green}     数据库选择（直接回车默认 SQLite）      ${plain}"
            echo -e "${green}═══════════════════════════════════════════${plain}"
            echo -e "  1) SQLite     （默认推荐，适合 500 用户以内，轻量免维护）"
            echo -e "  2) PostgreSQL （适合高并发 / 多节点场景）"
            if [[ "$NONINTERACTIVE" == "1" ]]; then
                if [[ "${XUI_DB_TYPE:-sqlite}" == "postgres" ]]; then
                    db_choice="2"
                else
                    db_choice="1"
                fi
            else
                read -rp "请选择 [默认 1]: " db_choice
                db_choice="${db_choice:-1}"
            fi
            if [[ "$db_choice" == "2" ]]; then
                local xui_env_file
                xui_env_file=$(xui_env_file_path)

                local xui_dsn=""
                local pg_mode=""
                local pg_local_installed=0
                while [[ -z "$xui_dsn" ]]; do
                    if [[ "$NONINTERACTIVE" == "1" ]]; then
                        if [[ -n "${XUI_DB_DSN:-}" ]]; then
                            xui_dsn="${XUI_DB_DSN}"
                            db_label="PostgreSQL（外部实例）"
                            break
                        fi
                        echo -e "${yellow}正在本机自动安装 PostgreSQL（非交互模式）...${plain}"
                        local pg_cred_file
                        pg_cred_file=$(mktemp 2> /dev/null) || pg_cred_file=$(mktemp -t x-ui-pg-creds.XXXXXXXX)
                        if [[ -n "${pg_cred_file}" ]] && xui_dsn=$(PG_CRED_FILE="${pg_cred_file}" install_postgres_local); then
                            pg_local_installed=1
                            if [[ -r "${pg_cred_file}" ]]; then
                                # shellcheck disable=SC1090
                                source "${pg_cred_file}"
                            fi
                            rm -f "${pg_cred_file}"
                            db_label="PostgreSQL (${PG_USER}@${PG_HOST}:${PG_PORT}/${PG_DB})"
                            break
                        fi
                        rm -f "${pg_cred_file}"
                        echo -e "${red}非交互模式下 PostgreSQL 安装失败，已中止安装。${plain}"
                        echo -e "${yellow}可通过 XUI_DB_DSN 指定外部数据库，或使用 XUI_DB_TYPE=sqlite。${plain}"
                        exit 1
                    fi
                    echo ""
                    echo -e "  1) 在本机自动安装 PostgreSQL 并创建专用数据库/账号（推荐）"
                    echo -e "  2) 连接已有外部 PostgreSQL 服务（手动输入 DSN）"
                    read -rp "请选择 [默认 1]: " pg_mode
                    pg_mode="${pg_mode:-1}"
                    if [[ "$pg_mode" == "2" ]]; then
                        while [[ -z "$xui_dsn" ]]; do
                            read -rp "请输入 PostgreSQL DSN（如 postgres://user:pass@host:port/dbname?sslmode=disable）: " xui_dsn
                            xui_dsn="${xui_dsn// /}"
                        done
                        db_label="PostgreSQL（外部实例）"
                    else
                        echo -e "${yellow}正在安装并初始化 PostgreSQL，请稍候...${plain}"
                        local pg_cred_file
                        pg_cred_file=$(mktemp 2> /dev/null) || pg_cred_file=$(mktemp -t x-ui-pg-creds.XXXXXXXX)
                        if [[ -z "${pg_cred_file}" ]]; then
                            echo -e "${red}无法创建临时凭据文件。${plain}"
                            xui_dsn=""
                            continue
                        fi
                        if xui_dsn=$(PG_CRED_FILE="${pg_cred_file}" install_postgres_local); then
                            pg_local_installed=1
                            if [[ -r "${pg_cred_file}" ]]; then
                                # shellcheck disable=SC1090
                                source "${pg_cred_file}"
                            fi
                            rm -f "${pg_cred_file}"
                            db_label="PostgreSQL (${PG_USER}@${PG_HOST}:${PG_PORT}/${PG_DB})"
                        else
                            rm -f "${pg_cred_file}"
                            echo ""
                            echo -e "${red}PostgreSQL 安装失败。${plain}"
                            echo -e "  1) 重试本机安装"
                            echo -e "  2) 改用外部 PostgreSQL DSN"
                            echo -e "  3) 中止安装"
                            echo -e "  4) 回退使用 SQLite"
                            read -rp "请选择 [默认 1]: " pg_fail
                            pg_fail="${pg_fail:-1}"
                            case "$pg_fail" in
                                2) pg_mode="2" ;;
                                3)
                                    echo -e "${red}已中止安装。${plain}"
                                    exit 1
                                    ;;
                                4)
                                    db_choice="1"
                                    xui_dsn=""
                                    break
                                    ;;
                                *) xui_dsn="" ;;
                            esac
                        fi
                    fi
                done
                if [[ -n "$xui_dsn" ]]; then
                    install -d -m 755 "$(dirname "$xui_env_file")"
                    umask 077
                    cat > "$xui_env_file" << EOF
XUI_DB_TYPE=postgres
XUI_DB_DSN=${xui_dsn}
EOF
                    chmod 600 "$xui_env_file"
                    umask 022
                    export XUI_DB_TYPE=postgres
                    export XUI_DB_DSN="${xui_dsn}"
                    ensure_pg_client || echo -e "${yellow}⚠ 未能安装 pg_dump/pg_restore，面板内数据库备份与恢复需先手动安装 postgresql-client。${plain}"
                fi
            fi

            config_port=$(select_panel_port) || exit 1
            INSTALL_FINAL_PORT="${config_port}"

            local config_subPath="${XUI_SUB_PATH:-$(gen_random_string 16 | tr '[:upper:]' '[:lower:]')}"
            local config_subJsonPath="${XUI_SUB_JSON_PATH:-$(gen_random_string 16 | tr '[:upper:]' '[:lower:]')}"
            local config_subClashPath="${XUI_SUB_CLASH_PATH:-$(gen_random_string 16 | tr '[:upper:]' '[:lower:]')}"
            config_subPath="${config_subPath#/}"; config_subPath="${config_subPath%/}"
            config_subJsonPath="${config_subJsonPath#/}"; config_subJsonPath="${config_subJsonPath%/}"
            config_subClashPath="${config_subClashPath#/}"; config_subClashPath="${config_subClashPath%/}"

            local settings_output settings_status=0
            settings_output=$("${xui_folder}/x-ui" setting -username "${config_username}" -password "${config_password}" -port "${config_port}" -webBasePath "${config_webBasePath}" -subPath "/${config_subPath}/" -subJsonPath "/${config_subJsonPath}/" -subClashPath "/${config_subClashPath}/" 2>&1) || settings_status=$?
            printf '%s\n' "$settings_output"
            # Released CLIs may print a settings/database error and still exit 0.
            # Require all three existing success messages before claiming success.
            if [[ "$settings_status" != 0 ]] ||
                ! grep -Fxq "Port set successfully: ${config_port}" <<< "$settings_output" ||
                ! grep -Fxq 'Username and password updated successfully' <<< "$settings_output" ||
                ! grep -Fxq 'Base URI path set successfully' <<< "$settings_output"; then
                echo '写入面板初始配置失败，已中止安装。' >&2
                exit 1
            fi

            echo ""
            echo -e "${green}═══════════════════════════════════════════${plain}"
            echo -e "${green}     SSL 证书配置（推荐开启 HTTPS）         ${plain}"
            echo -e "${green}═══════════════════════════════════════════${plain}"
            echo -e "${yellow}强烈建议启用 HTTPS 加密访问；Let's Encrypt 现已同时支持域名证书与 IP 证书！${plain}"
            echo ""

            prompt_and_setup_ssl "${config_port}" "${config_webBasePath}" "${server_ip}"

            # Retrieve the API token for display
            local config_apiToken=$(${xui_folder}/x-ui setting -getApiToken | grep -Eo 'apiToken: .+' | awk '{print $2}')

            # Display final credentials and access information
            local display_wbp="${config_webBasePath#/}"
            echo ""
            echo -e "${green}═══════════════════════════════════════════${plain}"
            echo -e "${green}     X-Sail 面板安装与初始化完成！          ${plain}"
            echo -e "${green}═══════════════════════════════════════════${plain}"
            echo -e "${green}登录用户名:  ${config_username}${plain}"
            echo -e "${green}登录密码:    ${config_password}${plain}"
            echo -e "${green}面板端口:    ${config_port}${plain}"
            echo -e "${green}访问路径:    /${display_wbp}${plain}"
            echo -e "${green}订阅路径:    /${config_subPath}/${plain}"
            echo -e "${green}数据库类型:  ${db_label}${plain}"
            echo -e "${green}面板地址:    ${SSL_SCHEME}://${SSL_HOST}:${config_port}/${display_wbp}${plain}"
            echo -e "${green}API Token:   ${config_apiToken}${plain}"
            echo -e "${green}═══════════════════════════════════════════${plain}"
            echo -e "${yellow}⚠ 重要提示：请妥善保存以上随机生成的登录凭据！${plain}"
            if [[ "$SSL_SCHEME" == "https" ]]; then
                echo -e "${green}✓ SSL 证书已启用并自动配置续期${plain}"
            else
                echo -e "${yellow}⚠ 当前为 HTTP 访问模式；如需 HTTPS，可运行 x-sail 菜单 20 或在面板设置中配置证书。${plain}"
            fi

            if [[ "$db_choice" == "2" ]]; then
                echo ""
                echo -e "${green}PostgreSQL 备份与恢复已内置于面板中：${plain}"
                echo -e "  ${blue}${SSL_SCHEME}://${SSL_HOST}:${config_port}/${display_wbp}${plain} → 备份与恢复"
                echo -e "${yellow}  备份会导出 pg_dump .dump 文件；恢复会通过 pg_restore 自动还原。${plain}"
            fi

            if [[ "$db_choice" == "2" && "$pg_local_installed" == "1" ]]; then
                echo ""
                echo -e "${green}═══════════════════════════════════════════${plain}"
                echo -e "${green}     PostgreSQL 数据库凭据                 ${plain}"
                echo -e "${green}═══════════════════════════════════════════${plain}"
                echo -e "${green}数据库名:   ${PG_DB}${plain}"
                echo -e "${green}用户名:     ${PG_USER}${plain}"
                echo -e "${green}密码:       ${PG_PASS}${plain}"
                echo -e "${green}地址:       ${PG_HOST}${plain}"
                echo -e "${green}端口:       ${PG_PORT}${plain}"
                echo -e "${green}DSN:        ${xui_dsn}${plain}"
                echo -e "${green}环境文件:   ${xui_env_file}${plain}"
                echo -e "${green}-------------------------------------------${plain}"
                echo -e "${green}本机连接命令：${plain}"
                echo -e "  ${blue}sudo -u postgres psql -d ${PG_DB}${plain}      （以 postgres 超级用户连接）"
                echo -e "  ${blue}PGPASSWORD='${PG_PASS}' psql -h ${PG_HOST} -p ${PG_PORT} -U ${PG_USER} -d ${PG_DB}${plain}"
                echo -e "${green}═══════════════════════════════════════════${plain}"
                echo -e "${yellow}⚠ 面板从 ${xui_env_file} 读取以上凭据，请妥善保存密码。${plain}"
                unset PG_USER PG_PASS PG_HOST PG_PORT PG_DB
            fi

            # Persist machine-parseable & human-readable credentials files.
            : "${SSL_SCHEME:=https}"
            : "${SSL_HOST:=${server_ip}}"
            local db_type_out="sqlite"
            [[ "$db_choice" == "2" ]] && db_type_out="postgres"
            INSTALL_FINAL_USER="${config_username}"
            INSTALL_FINAL_PASS="${config_password}"
            INSTALL_FINAL_PORT="${config_port}"
            INSTALL_FINAL_WEBPATH="${display_wbp}"
            INSTALL_FINAL_SUBPATH="${config_subPath}"
            INSTALL_FINAL_API_TOKEN="${config_apiToken}"
            INSTALL_FINAL_DB_LABEL="${db_label}"
            INSTALL_FINAL_SCHEME="${SSL_SCHEME}"
            INSTALL_FINAL_HOST="${SSL_HOST}"
            INSTALL_FINAL_CERT_MODE="${SSL_CERT_MODE:-none}"
            INSTALL_WAS_FRESH=1
            write_install_result "${config_username}" "${config_password}" "${config_port}" \
                "${display_wbp}" "${SSL_SCHEME}" "${SSL_HOST}" "${config_apiToken}" "${db_type_out}"
        else
            INSTALL_FINAL_PORT="${existing_port}"
            local config_webBasePath=$(gen_random_string 18)
            INSTALL_FINAL_WEBPATH="${config_webBasePath}"
            echo -e "${yellow}检测到访问路径为空或根路径，正在自动生成安全随机路径...${plain}"
            ${xui_folder}/x-ui setting -webBasePath "${config_webBasePath}"
            echo -e "${green}新访问路径: /${config_webBasePath}${plain}"

            if [[ -z "${existing_cert}" ]]; then
                echo ""
                echo -e "${green}═══════════════════════════════════════════${plain}"
                echo -e "${green}     SSL 证书配置（推荐开启 HTTPS）         ${plain}"
                echo -e "${green}═══════════════════════════════════════════${plain}"
                echo -e "${yellow}Let's Encrypt 现已同时支持域名证书与 IP 证书！${plain}"
                echo ""
                prompt_and_setup_ssl "${existing_port}" "${config_webBasePath}" "${server_ip}"
                INSTALL_FINAL_SCHEME="${SSL_SCHEME:-http}"
                INSTALL_FINAL_HOST="${SSL_HOST:-${server_ip}}"
                INSTALL_FINAL_CERT_MODE="${SSL_CERT_MODE:-none}"
                echo -e "${green}面板地址: ${INSTALL_FINAL_SCHEME}://${INSTALL_FINAL_HOST}:${existing_port}/${config_webBasePath}${plain}"
            else
                local cert_host="${server_ip}"
                if [[ "${existing_cert}" =~ ^/root/cert/([^/]+)/ ]] && [[ "${BASH_REMATCH[1]}" != "ip" ]]; then
                    cert_host="${BASH_REMATCH[1]}"
                fi
                INSTALL_FINAL_SCHEME="https"
                INSTALL_FINAL_HOST="${cert_host}"
                INSTALL_FINAL_CERT_MODE="existing"
                echo -e "${green}面板地址: https://${cert_host}:${existing_port}/${config_webBasePath}${plain}"
            fi
        fi
    else
        INSTALL_FINAL_PORT="${existing_port}"
        INSTALL_FINAL_WEBPATH="${existing_webBasePath}"
        if [[ "$existing_hasDefaultCredential" == "true" ]]; then
            local config_username="${XUI_USERNAME:-$(gen_random_string 10)}"
            local config_password="${XUI_PASSWORD:-$(gen_random_string 10)}"

            echo -e "${yellow}检测到默认登录凭据，正在强制生成安全随机账号密码...${plain}"
            ${xui_folder}/x-ui setting -username "${config_username}" -password "${config_password}"
            echo -e "已生成新的随机登录凭据："
            echo -e "###############################################"
            echo -e "${green}登录用户名: ${config_username}${plain}"
            echo -e "${green}登录密码:   ${config_password}${plain}"
            echo -e "###############################################"

            local config_apiToken
            config_apiToken=$(${xui_folder}/x-ui setting -getApiToken | grep -Eo 'apiToken: .+' | awk '{print $2}')
            : "${SSL_SCHEME:=https}"
            : "${SSL_HOST:=${server_ip}}"
            INSTALL_FINAL_USER="${config_username}"
            INSTALL_FINAL_PASS="${config_password}"
            INSTALL_FINAL_API_TOKEN="${config_apiToken}"
            INSTALL_WAS_FRESH=1
            write_install_result "${config_username}" "${config_password}" "${existing_port}" \
                "${existing_webBasePath}" "${SSL_SCHEME}" "${SSL_HOST}" "${config_apiToken}" "${XUI_DB_TYPE:-sqlite}"
        else
            echo -e "${green}已检测到现有的用户名、密码与访问路径，保持不变。${plain}"
        fi

        existing_cert=$(${xui_folder}/x-ui setting -getCert true | grep 'cert:' | awk -F': ' '{print $2}' | tr -d '[:space:]')
        if [[ -z "$existing_cert" ]]; then
            echo ""
            echo -e "${green}═══════════════════════════════════════════${plain}"
            echo -e "${green}     SSL 证书配置（推荐开启 HTTPS）         ${plain}"
            echo -e "${green}═══════════════════════════════════════════${plain}"
            echo -e "${yellow}Let's Encrypt 现已同时支持域名证书与 IP 证书！${plain}"
            echo ""
            prompt_and_setup_ssl "${existing_port}" "${existing_webBasePath}" "${server_ip}"
            INSTALL_FINAL_SCHEME="${SSL_SCHEME:-http}"
            INSTALL_FINAL_HOST="${SSL_HOST:-${server_ip}}"
            INSTALL_FINAL_CERT_MODE="${SSL_CERT_MODE:-none}"
            echo -e "${green}面板地址: ${INSTALL_FINAL_SCHEME}://${INSTALL_FINAL_HOST}:${existing_port}/${existing_webBasePath}${plain}"
        else
            local cert_host="${server_ip}"
            if [[ "${existing_cert}" =~ ^/root/cert/([^/]+)/ ]] && [[ "${BASH_REMATCH[1]}" != "ip" ]]; then
                cert_host="${BASH_REMATCH[1]}"
            fi
            INSTALL_FINAL_SCHEME="https"
            INSTALL_FINAL_HOST="${cert_host}"
            INSTALL_FINAL_CERT_MODE="existing"
            echo -e "${green}已检测到 SSL 证书配置，无需重复配置。${plain}"
        fi
    fi
}

xui_env_file_path() {
    case "$release" in
        ubuntu | debian | armbian) printf '/etc/default/x-ui\n' ;;
        arch | manjaro | parch | alpine) printf '/etc/conf.d/x-ui\n' ;;
        *) printf '/etc/sysconfig/x-ui\n' ;;
    esac
}

load_xui_env() {
    local envfile="${1:-}"
    [[ -n "$envfile" ]] || envfile=$(xui_env_file_path)
    if [[ -r "$envfile" ]]; then
        set -a
        # shellcheck disable=SC1090
        source "$envfile"
        set +a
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
    if ! "$cli" setup-fail2ban "${1:-install}"; then
        echo -e "${yellow}Fail2ban 配置未完成，可稍后在 x-sail 菜单「IP 限制管理」中检查。${plain}"
    fi
    return 0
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

    load_xui_env "$env_file"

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
        curl -fLRo "$temp_file" "$source" > /dev/null 2>&1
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

# resolve_latest_tag prints the latest stable release tag. It prefers the web
# releases/latest redirect, which is not subject to the unauthenticated API's
# 60 req/h-per-IP limit that trips shared CI/CGNAT addresses (the install then
# fails with "Failed to fetch x-ui version"), and falls back to the API.
resolve_latest_tag() {
    local url tag
    url=$(curl -sSLI -o /dev/null -w '%{url_effective}' --retry 5 --retry-delay 3 --connect-timeout 15 --max-time 60 "https://github.com/${xsail_repo}/releases/latest" 2>/dev/null)
    tag=${url##*/tag/}
    if [[ "$tag" != "$url" && -n "$tag" && "$tag" != "latest" ]]; then
        echo "$tag"
        return 0
    fi
    curl -Ls --retry 5 --retry-delay 3 --connect-timeout 15 --max-time 60 "https://api.github.com/repos/${xsail_repo}/releases/latest" | grep '"tag_name":' | sed -E 's/.*"([^"]+)".*/\1/'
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
        http_code=$(curl -sL --retry 5 --retry-delay 3 --connect-timeout 15 --speed-limit 1 --speed-time 300 -o "${target}" -w '%{http_code}' "${base_url}/${asset}" 2>/dev/null)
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
    sidecar_code=$(curl -sL --retry 3 --retry-delay 3 --connect-timeout 15 --max-time 60 -o "${sidecar_file}" -w '%{http_code}' "${base_url}/${asset}.sha256" 2>/dev/null)
    if [[ "${sidecar_code}" == "200" && -s "${sidecar_file}" ]]; then
        expected_sha256=$(awk 'NR == 1 {print tolower($1)}' "${sidecar_file}")
    elif [[ "${sidecar_code}" == "404" ]]; then
        rm -f "${sidecar_file}"
        sums_code=$(curl -sL --retry 3 --retry-delay 3 --connect-timeout 15 --max-time 60 -o "${sums_file}" -w '%{http_code}' "${base_url}/SHA256SUMS" 2>/dev/null)
        if [[ "${sums_code}" == "200" && -s "${sums_file}" ]]; then
            expected_sha256=$(awk -v f="${asset}" '{gsub(/^\*/, "", $2); if ($2 == f || $2 == "./" f) {print tolower($1); exit}}' "${sums_file}")
        elif [[ "${sums_code}" != "404" ]]; then
            echo -e "${red}下载 ${asset} 的 SHA256SUMS 校验文件失败（HTTP ${sums_code}）${plain}"
            exit 1
        fi
    else
        echo -e "${red}下载 ${asset} 的校验文件失败（HTTP ${sidecar_code}）${plain}"
        exit 1
    fi

    if [[ -z "${expected_sha256}" ]]; then
        echo -e "${yellow}版本 ${tag} 未发布 ${asset} 的校验文件，跳过校验${plain}"
        return 0
    fi

    actual_sha256=$(sha256sum "${archive}" | awk '{print tolower($1)}')
    if [[ ! "${expected_sha256}" =~ ^[0-9a-f]{64}$ || "${expected_sha256}" != "${actual_sha256}" ]]; then
        echo -e "${red}${asset} SHA256 校验不匹配：期望 ${expected_sha256:-<无>}，实际 ${actual_sha256}${plain}"
        exit 1
    fi
    echo -e "${green}安装包 SHA256 校验通过（${asset}）：${actual_sha256}${plain}"
}

install_x-ui() {
    local requested_tag="${1:-${GH_TAG:-}}"
    local arch_name
    arch_name="$(arch)"

    cd "${xui_folder%/*}/" || exit 1
    local fail2ban_mode=install
    if [[ -x "${xui_folder}/x-ui" ]]; then
        fail2ban_mode=update
    fi
    load_xui_env

    echo -e "${green}[2/6] 获取并下载 X-Sail 安装包...${plain}"
    # Resolve target release tag from tianyou-lab/x-sail-dist
    if [[ -z "${requested_tag}" || "${requested_tag}" == "latest" ]]; then
        tag_version=$(resolve_latest_tag)
        if [[ -z "$tag_version" ]]; then
            echo -e "${red}无法从 ${xsail_repo} 获取 X-Sail 最新版本号，请检查 GitHub 网络连通性${plain}"
            exit 1
        fi
        echo -e "${green}检测到 X-Sail 最新版本：${tag_version}，开始下载安装...${plain}"
    else
        tag_version="${requested_tag}"
        if [[ "$tag_version" == "dev" || "$tag_version" == "dev-latest" ]]; then
            tag_version="dev-latest"
            echo -e "${yellow}正在安装滚动开发版（tag: dev-latest）...${plain}"
        fi
        echo -e "${green}准备从 ${xsail_repo} 安装 X-Sail ${tag_version}...${plain}"
    fi

    local script_ref="${tag_version}"
    if [[ "${tag_version}" == "dev-latest" ]]; then
        script_ref="main"
    fi

    local install_work_dir
    install_work_dir="$(mktemp -d "${xui_folder%/*}/.x-sail-install.XXXXXX")" || {
        echo -e "${red}创建临时安装目录失败${plain}"
        exit 1
    }
    local custom_bin_backup=""
    trap '[[ -n "${install_work_dir:-}" ]] && rm -rf "${install_work_dir}"; [[ -n "${custom_bin_backup:-}" ]] && rm -rf "${custom_bin_backup}"' EXIT INT TERM

    DOWNLOADED_ASSET=""
    DOWNLOADED_ARCHIVE=""
    if ! download_xsail_archive "${tag_version}" "${arch_name}" "${install_work_dir}"; then
        echo -e "${red}下载 X-Sail ${tag_version} (${arch_name}) 失败：https://github.com/${xsail_repo}/releases/tag/${tag_version}${plain}"
        exit 1
    fi
    echo -e "${green}已下载安装包：${DOWNLOADED_ASSET}${plain}"
    verify_xsail_checksum "${tag_version}" "${DOWNLOADED_ASSET}" "${DOWNLOADED_ARCHIVE}" "${install_work_dir}"

    echo -e "${green}[3/6] 解压并部署 X-Sail 主程序与 Xray 内核...${plain}"
    # Extract and validate archive layout BEFORE touching any existing installation
    local extract_dir="${install_work_dir}/extract"
    mkdir -p "${extract_dir}"
    if ! tar -xzf "${DOWNLOADED_ARCHIVE}" -C "${extract_dir}"; then
        echo -e "${red}解压 ${DOWNLOADED_ASSET} 失败，现有安装未受影响${plain}"
        exit 1
    fi

    local src_dir="" cand
    for cand in "${extract_dir}/X-Sail" "${extract_dir}/x-ui" "${extract_dir}/x-sail" "${extract_dir}"; do
        if [[ -s "${cand}/x-ui" ]]; then
            src_dir="${cand}"
            break
        fi
    done
    if [[ -z "${src_dir}" ]]; then
        echo -e "${red}安装包 ${DOWNLOADED_ASSET} 中缺少 x-ui 主程序，现有安装未受影响${plain}"
        exit 1
    fi

    # 优先获取仓库最新中文版 x-sail.sh，不可达时回退使用安装包内置的 x-sail.sh / x-ui.sh
    local xui_script_temp="/usr/bin/x-sail-temp.$$"
    rm -f "${xui_script_temp}"
    if ! curl -fsSL --connect-timeout 10 --max-time 30 -o "${xui_script_temp}" "https://raw.githubusercontent.com/${xsail_repo}/main/x-sail.sh" 2> /dev/null || [[ ! -s "${xui_script_temp}" ]]; then
        rm -f "${xui_script_temp}"
        if [[ -s "${src_dir}/x-sail.sh" ]]; then
            cp -f "${src_dir}/x-sail.sh" "${xui_script_temp}"
        elif [[ -s "${src_dir}/x-ui.sh" ]]; then
            cp -f "${src_dir}/x-ui.sh" "${xui_script_temp}"
        else
            curl -fLRo "${xui_script_temp}" "https://raw.githubusercontent.com/${xsail_repo}/${script_ref}/x-sail.sh"
        fi
    fi
    if [[ ! -s "${xui_script_temp}" ]]; then
        rm -f "${xui_script_temp}"
        echo -e "${red}准备 x-sail.sh 管理脚本失败${plain}"
        exit 1
    fi

    # Stop x-ui service and preserve admin-placed custom files in bin/
    if [[ -e "${xui_folder}/" ]]; then
        if [[ $release == "alpine" ]]; then
            rc-service x-ui stop 2>/dev/null || true
        else
            systemctl stop x-ui 2>/dev/null || true
        fi
        pkill -f 'mtg-linux-[^ ]* run ' > /dev/null 2>&1 || true
        pkill -f 'tuic-server.*-c .*bin/tuic/tuic_[0-9]+\.json' > /dev/null 2>&1 || true

        if [[ -d "${xui_folder}/bin" ]]; then
            custom_bin_backup="${xui_folder%/*}/x-ui-bin-backup.$$"
            rm -rf "${custom_bin_backup}"
            if ! mv "${xui_folder}/bin" "${custom_bin_backup}"; then
                custom_bin_backup=""
                echo -e "${yellow}未能备份原有 bin/ 目录，本次升级将不保留其中自定义文件${plain}"
            fi
        fi
        rm -rf "${xui_folder}"
    fi

    mkdir -p "${xui_folder}"
    cp -a "${src_dir}/." "${xui_folder}/"
    cp -f "${xui_script_temp}" "${xui_folder}/x-sail.sh" 2> /dev/null || true
    ln -sf x-sail.sh "${xui_folder}/x-ui.sh" 2> /dev/null || true
    cd "${xui_folder}" || exit 1
    if [[ ! -s x-ui ]]; then
        rm -f "${xui_script_temp}"
        echo -e "${red}安装目录 ${xui_folder} 中缺少 x-ui 主程序${plain}"
        exit 1
    fi
    chmod +x x-ui
    [[ -f x-sail.sh ]] && chmod +x x-sail.sh
    [[ -d ops ]] && chmod +x ops/*.sh > /dev/null 2>&1 || true

    # Check the system's architecture and rename the file accordingly.
    if [[ $(arch) == "armv5" || $(arch) == "armv6" || $(arch) == "armv7" ]]; then
        mv bin/xray-linux-$(arch) bin/xray-linux-arm32
        chmod +x bin/xray-linux-arm32
        if [[ -f bin/mtg-linux-$(arch) ]]; then
            mv bin/mtg-linux-$(arch) bin/mtg-linux-arm
            chmod +x bin/mtg-linux-arm
        fi
    fi
    chmod +x x-ui bin/xray-linux-$(arch)
    if [[ -f bin/mtg-linux-arm ]]; then
        chmod +x bin/mtg-linux-arm
    elif [[ -f bin/mtg-linux-$(arch) ]]; then
        chmod +x bin/mtg-linux-$(arch)
    fi

    if [[ -n "${custom_bin_backup}" ]]; then
        local restored_custom_bin=()
        while IFS= read -r -d '' f; do
            local rel="${f#"${custom_bin_backup}"/}"
            case "${rel}" in
                config.json | mtproto | mtproto/* | tuic | tuic/* | tuic-server | tuic-server-*) continue ;;
            esac
            if [[ ! -e "bin/${rel}" ]]; then
                mkdir -p "bin/$(dirname "${rel}")"
                cp -a "${f}" "bin/${rel}"
                restored_custom_bin+=("${rel}")
            fi
        done < <(find "${custom_bin_backup}" \( -type f -o -type l \) -print0)
        rm -rf "${custom_bin_backup}"
        custom_bin_backup=""
        if [[ ${#restored_custom_bin[@]} -gt 0 ]]; then
            echo -e "${green}已自动还原 bin/ 中的自定义文件：${restored_custom_bin[*]}${plain}"
        fi
    fi
    [[ -n "${install_work_dir:-}" ]] && rm -rf "${install_work_dir}"
    install_work_dir=""
    trap - EXIT INT TERM

    rm -f bin/tuic-server bin/tuic-server-* > /dev/null 2>&1 || true
    rm -rf bin/tuic > /dev/null 2>&1 || true

    # Install x-sail CLI and keep /usr/bin/x-ui symlink for backward compatibility
    mv -f "${xui_script_temp}" /usr/bin/x-sail
    if [[ $? -ne 0 ]]; then
        rm -f "${xui_script_temp}"
        echo -e "${red}安装 /usr/bin/x-sail 管理脚本失败${plain}"
        exit 1
    fi
    chmod +x /usr/bin/x-sail
    ln -sf /usr/bin/x-sail /usr/bin/x-ui
    mkdir -p /var/log/x-ui
    echo -e "${green}[4/6] 初始化面板参数、凭据与 SSL 证书...${plain}"
    config_after_install
    if ! "${xui_folder}/x-ui" migrate; then
        echo -e "${red}错误：数据库迁移失败，已中止安装。${plain}" >&2
        exit 1
    fi
    setup_fail2ban "$fail2ban_mode"

    # Etckeeper compatibility
    if [ -d "/etc/.git" ]; then
        if [ -f "/etc/.gitignore" ]; then
            if ! grep -q "x-ui/x-ui.db" "/etc/.gitignore"; then
                echo "" >> "/etc/.gitignore"
                echo "x-ui/x-ui.db" >> "/etc/.gitignore"
                echo -e "${green}已将 x-ui.db 添加至 /etc/.gitignore（兼容 etckeeper）${plain}"
            fi
        else
            echo "x-ui/x-ui.db" > "/etc/.gitignore"
            echo -e "${green}已创建 /etc/.gitignore 并添加 x-ui.db（兼容 etckeeper）${plain}"
        fi
    fi

    echo -e "${green}[5/6] 配置并启动系统服务...${plain}"
    if [[ $release == "alpine" ]]; then
        xui_rc_temp="/etc/init.d/x-ui.tmp.$$"
        rm -f "${xui_rc_temp}"
        curl -fLRo "${xui_rc_temp}" "https://raw.githubusercontent.com/${xsail_repo}/${script_ref}/x-ui.rc" || \
            curl -fLRo "${xui_rc_temp}" "https://raw.githubusercontent.com/${xsail_repo}/main/x-ui.rc"
        if [[ $? -ne 0 ]]; then
            rm -f "${xui_rc_temp}"
            echo -e "${red}下载 x-ui.rc 启动脚本失败${plain}"
            exit 1
        fi
        if [[ ! -s "${xui_rc_temp}" ]]; then
            rm -f "${xui_rc_temp}"
            echo -e "${red}下载的 x-ui.rc 为空${plain}"
            exit 1
        fi
        mv -f "${xui_rc_temp}" /etc/init.d/x-ui
        if [[ $? -ne 0 ]]; then
            rm -f "${xui_rc_temp}"
            echo -e "${red}安装 x-ui.rc 失败${plain}"
            exit 1
        fi
        chmod +x /etc/init.d/x-ui
        rc-update add x-ui
        rc-service x-ui restart
    else
        # Install systemd service file
        service_installed=false

        if [ -f "x-ui.service" ]; then
            echo -e "${green}正在安装安装包内置的 x-ui.service...${plain}"
            if _install_xui_service_unit "x-ui.service" "false"; then
                service_installed=true
            fi
        fi

        if [ "$service_installed" = false ]; then
            case "${release}" in
                ubuntu | debian | armbian)
                    if [ -f "x-ui.service.debian" ]; then
                        echo -e "${green}正在安装 Debian/Ubuntu systemd 服务单元...${plain}"
                        if _install_xui_service_unit "x-ui.service.debian" "false"; then
                            service_installed=true
                        fi
                    fi
                    ;;
                arch | manjaro | parch)
                    if [ -f "x-ui.service.arch" ]; then
                        echo -e "${green}正在安装 Arch systemd 服务单元...${plain}"
                        if _install_xui_service_unit "x-ui.service.arch" "false"; then
                            service_installed=true
                        fi
                    fi
                    ;;
                *)
                    if [ -f "x-ui.service.rhel" ]; then
                        echo -e "${green}正在安装 RHEL/CentOS systemd 服务单元...${plain}"
                        if _install_xui_service_unit "x-ui.service.rhel" "false"; then
                            service_installed=true
                        fi
                    fi
                    ;;
            esac
        fi

        # If service file not found in tar.gz, download from GitHub
        if [ "$service_installed" = false ]; then
            echo -e "${yellow}安装包内未包含服务文件，尝试从 GitHub 下载...${plain}"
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
                echo -e "${red}无法从 GitHub (${script_ref}) 安装 x-ui.service，且安装包中也未携带该文件${plain}"
                exit 1
            fi
            service_installed=true
        fi

        if [ "$service_installed" = true ]; then
            echo -e "${green}正在启用并启动 x-ui systemd 服务...${plain}"
            chown root:root ${xui_service}/x-ui.service > /dev/null 2>&1
            chmod 644 ${xui_service}/x-ui.service > /dev/null 2>&1
            systemctl daemon-reload
            systemctl enable x-ui
            systemctl restart x-ui
        else
            echo -e "${red}安装 x-ui.service 文件失败${plain}"
            exit 1
        fi
    fi

    echo -e "${green}X-Sail ${tag_version}${plain} 已安装完成并成功启动！"
    echo -e ""
    echo -e "┌───────────────────────────────────────────────────────┐
│  ${blue}X-Sail 常用管理命令（兼容 x-ui 命令）：${plain}               │
│                                                       │
│  ${blue}x-sail${plain}              - 打开中文交互式管理菜单          │
│  ${blue}x-sail start${plain}        - 启动面板                        │
│  ${blue}x-sail stop${plain}         - 停止面板                        │
│  ${blue}x-sail restart${plain}      - 重启面板                        │
│  ${blue}x-sail status${plain}       - 查看运行状态                    │
│  ${blue}x-sail settings${plain}     - 查看当前面板配置与地址          │
│  ${blue}x-sail enable${plain}       - 启用开机自启                    │
│  ${blue}x-sail disable${plain}      - 禁用开机自启                    │
│  ${blue}x-sail log${plain}          - 查看面板日志                    │
│  ${blue}x-sail banlog${plain}       - 查看 Fail2ban 封禁日志          │
│  ${blue}x-sail update${plain}       - 一键升级至最新版本              │
│  ${blue}x-sail legacy${plain}       - 安装指定历史版本                │
│  ${blue}x-sail install${plain}      - 重新安装                        │
│  ${blue}x-sail uninstall${plain}    - 卸载面板                        │
└───────────────────────────────────────────────────────┘"
}

# 自动放行本机活动防火墙上的面板端口，并提醒云服务器放行安全组
configure_panel_firewall() {
    local port="${INSTALL_FINAL_PORT:-}"
    if [[ -z "$port" && -x "${xui_folder}/x-ui" ]]; then
        port=$("${xui_folder}/x-ui" setting -show true 2> /dev/null | awk '/^port: / {print $2}')
    fi
    [[ -n "$port" ]] || return 0

    if command -v ufw > /dev/null 2>&1 && ufw status 2> /dev/null | grep -q "Status: active"; then
        ufw allow "${port}/tcp" > /dev/null 2>&1 && echo -e "${green}✓ ufw 防火墙已自动放行面板端口 ${port}/tcp${plain}"
    elif command -v firewall-cmd > /dev/null 2>&1 && firewall-cmd --state > /dev/null 2>&1; then
        firewall-cmd --permanent --add-port="${port}/tcp" > /dev/null 2>&1
        firewall-cmd --reload > /dev/null 2>&1 && echo -e "${green}✓ firewalld 防火墙已自动放行面板端口 ${port}/tcp${plain}"
    else
        echo -e "${yellow}提示：未检测到运行中的本机防火墙；若使用云服务器，请务必在控制台安全组放行 TCP 端口 ${port}。${plain}"
    fi
}

# 日志治理：logrotate + journald 500M 上限 + 每小时巡检守卫（防日志打满磁盘）
setup_log_hardening() {
    if [[ "${SKIP_HARDEN:-0}" == "1" ]]; then
        echo -e "${yellow}检测到 SKIP_HARDEN=1，已跳过日志治理配置。${plain}"
        return 0
    fi
    if [[ -d /etc/logrotate.d ]]; then
        cat > /etc/logrotate.d/x-ui << 'XUILR'
# X-Sail / Xray 日志轮转
# xray 持续持有日志文件描述符，必须使用 copytruncate
/usr/local/x-ui/*.log /var/log/x-ui/*.log {
    size 50M
    rotate 5
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
    su root root
}
XUILR
        chmod 644 /etc/logrotate.d/x-ui 2> /dev/null || true
    fi

    if command -v systemctl > /dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
        mkdir -p /etc/systemd/journald.conf.d
        cat > /etc/systemd/journald.conf.d/99-xui-limit.conf << 'XUIJD'
[Journal]
SystemMaxUse=500M
SystemMaxFileSize=50M
SystemMaxFiles=10
XUIJD
        chmod 644 /etc/systemd/journald.conf.d/99-xui-limit.conf 2> /dev/null || true
        systemctl restart systemd-journald > /dev/null 2>&1 || true
        journalctl --vacuum-size=500M > /dev/null 2>&1 || true
    fi

    if [[ -s "${xui_folder}/ops/xui-log-guard.sh" ]]; then
        cp -f "${xui_folder}/ops/xui-log-guard.sh" /usr/local/bin/xui-log-guard.sh
        chmod 755 /usr/local/bin/xui-log-guard.sh
        if command -v crontab > /dev/null 2>&1; then
            (crontab -l 2> /dev/null | grep -v xui-log-guard; echo '7 * * * * /usr/local/bin/xui-log-guard.sh >/dev/null 2>&1') | crontab - 2> /dev/null || true
        fi
    fi
    echo -e "${green}✓ 日志治理已完成（logrotate + journald 500M 限额 + 每小时磁盘巡检）${plain}"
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

# 自动启用 TCP BBR 拥塞控制与内核网络调优（支持 SKIP_BBR=1 / SKIP_NET_TUNING=1 跳过）
setup_bbr() {
    setup_network_tuning
    if [[ "${SKIP_BBR:-0}" == "1" ]]; then
        echo -e "${yellow}检测到 SKIP_BBR=1，已跳过 BBR 配置。${plain}"
        return 0
    fi
    local current_cc
    current_cc="$(sysctl -n net.ipv4.tcp_congestion_control 2> /dev/null || true)"
    if [[ "$current_cc" == "bbr" ]]; then
        echo -e "${green}✓ 系统已启用 BBR 加速${plain}"
        return 0
    fi
    if [[ -n "$current_cc" && "$current_cc" != "cubic" && "$current_cc" != "reno" ]]; then
        echo -e "${green}✓ 检测到已启用自定义拥塞控制（${current_cc}），已保留${plain}"
        return 0
    fi
    modprobe tcp_bbr 2> /dev/null || true
    if [[ -d /etc/sysctl.d ]]; then
        cat > /etc/sysctl.d/99-bbr-x-ui.conf << 'BBREOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
BBREOF
        sysctl -p /etc/sysctl.d/99-bbr-x-ui.conf > /dev/null 2>&1 || true
    elif [[ -f /etc/sysctl.conf ]]; then
        grep -q '^net.core.default_qdisc=fq' /etc/sysctl.conf 2> /dev/null || echo 'net.core.default_qdisc=fq' >> /etc/sysctl.conf
        grep -q '^net.ipv4.tcp_congestion_control=bbr' /etc/sysctl.conf 2> /dev/null || echo 'net.ipv4.tcp_congestion_control=bbr' >> /etc/sysctl.conf
        sysctl -p > /dev/null 2>&1 || true
    fi
    local cc
    cc="$(sysctl -n net.ipv4.tcp_congestion_control 2> /dev/null || true)"
    if [[ "$cc" == "bbr" ]]; then
        echo -e "${green}✓ 已自动启用 BBR 拥塞控制加速${plain}"
    else
        echo -e "${yellow}提示：当前内核未开启 BBR（当前：${cc:-未知}），不影响面板使用。${plain}"
    fi
}

# 安装末尾统一汇总输出面板登录信息（新装与重装均在屏幕最底部清晰展示）
print_install_summary() {
    local port="${INSTALL_FINAL_PORT:-}"
    local wbp="${INSTALL_FINAL_WEBPATH:-}"
    local srv_ip="${INSTALL_FINAL_IP:-}"
    local scheme="${INSTALL_FINAL_SCHEME:-http}"
    local host="${INSTALL_FINAL_HOST:-}"
    local cert_mode="${INSTALL_FINAL_CERT_MODE:-none}"
    local user="${INSTALL_FINAL_USER:-}"
    local pass="${INSTALL_FINAL_PASS:-}"
    local sub_path="${INSTALL_FINAL_SUBPATH:-}"
    local api_token="${INSTALL_FINAL_API_TOKEN:-}"
    local db_label="${INSTALL_FINAL_DB_LABEL:-}"
    local cred_file="${CRED_FILE:-/root/x-sail-credentials.txt}"
    local result_file="/etc/x-ui/install-result.env"
    local has_real_creds=0

    if [[ -z "$port" || -z "$wbp" ]] && [[ -x "${xui_folder}/x-ui" ]]; then
        local show_out=""
        show_out=$("${xui_folder}/x-ui" setting -show true 2> /dev/null || true)
        [[ -z "$port" ]] && port=$(printf '%s\n' "$show_out" | awk '/^port: / {print $2; exit}')
        [[ -z "$wbp" ]] && wbp=$(printf '%s\n' "$show_out" | awk '/^webBasePath: / {sub(/^webBasePath: ?/, ""); print; exit}')
    fi
    [[ -n "$port" ]] || port="2053"
    wbp="${wbp#/}"
    wbp="${wbp%/}"
    local web_path="/"
    [[ -n "$wbp" ]] && web_path="/${wbp}/"

    if [[ -z "$srv_ip" ]]; then
        srv_ip=$(curl -fsS --max-time 5 https://api4.ipify.org 2> /dev/null || curl -fsS --max-time 5 https://ipv4.icanhazip.com 2> /dev/null || echo "YOUR_SERVER_IP")
    fi
    [[ -n "$host" ]] || host="$srv_ip"

    # 重装/二次运行保留已有凭据时，优先从上次安装记录恢复明文账号密码（仅端口与路径一致时）
    if [[ -n "$user" && -n "$pass" ]]; then
        has_real_creds=1
    elif [[ -r "$result_file" ]]; then
        local saved_vals=""
        saved_vals=$(
            set +e
            # shellcheck disable=SC1090
            source "$result_file" 2> /dev/null
            printf '%s\n%s\n%s\n%s\n%s\n' \
                "${XUI_PANEL_PORT:-}" "${XUI_WEB_BASE_PATH:-}" \
                "${XUI_USERNAME:-}" "${XUI_PASSWORD:-}" "${XUI_API_TOKEN:-}"
        )
        local s_port s_wbp s_user s_pass s_token
        {
            IFS= read -r s_port
            IFS= read -r s_wbp
            IFS= read -r s_user
            IFS= read -r s_pass
            IFS= read -r s_token
        } <<< "$saved_vals"
        s_wbp="${s_wbp#/}"
        s_wbp="${s_wbp%/}"
        if [[ "$s_port" == "$port" && "$s_wbp" == "$wbp" && -n "$s_user" && -n "$s_pass" ]]; then
            user="$s_user"
            pass="$s_pass"
            [[ -z "$api_token" && -n "$s_token" ]] && api_token="$s_token"
            has_real_creds=1
        fi
    fi

    # 刷新凭据文件（含最新 HTTPS/HTTP 地址；若重装且未知密码且已有旧凭据文件，不覆盖旧密码）
    local db_type_out="${XUI_DB_TYPE:-sqlite}"
    if [[ "$has_real_creds" == "1" ]]; then
        write_install_result "$user" "$pass" "$port" "$wbp" "$scheme" "$host" "$api_token" "$db_type_out" "$srv_ip" > /dev/null 2>&1 || true
    elif [[ ! -s "$cred_file" ]]; then
        local prev_umask
        prev_umask=$(umask)
        umask 077
        {
            cat << CREDEOF
========================================
X-Sail 面板登录信息
========================================
生成时间: $(date '+%Y-%m-%d %H:%M:%S')

用户名:   （沿用现有账号）
密码:     （沿用现有密码，遗忘请运行 x-sail 选 7 重置）
端口:     ${port}
访问路径: ${web_path}

========================================
登录地址:
========================================
CREDEOF
            if [[ "$scheme" == "https" ]]; then
                echo "HTTPS: https://${host}:${port}${web_path}"
                echo "HTTP:  http://${srv_ip}:${port}${web_path}"
            else
                echo "HTTP:  http://${host}:${port}${web_path}"
            fi
            cat << CREDEOF

========================================
安全提示:
========================================
1. 请妥善保管此文件（权限 600，仅 root 可读）
2. 如忘记凭据，可执行 x-sail 菜单（选 7）重置
3. 查看命令: cat ${cred_file}
========================================
CREDEOF
        } > "$cred_file" 2> /dev/null || true
        chmod 600 "$cred_file" 2> /dev/null || true
        chown root:root "$cred_file" 2> /dev/null || true
        umask "$prev_umask"
    fi

    local https_url="https://${host}:${port}${web_path}"
    local http_url="http://${srv_ip}:${port}${web_path}"
    [[ "$host" == "127.0.0.1" ]] && http_url="http://127.0.0.1:${port}${web_path}"

    echo ""
    echo -e "${green}=========== 安装完成 ===========${plain}"
    echo -e "${green}X-Sail 面板和 Xray 启动成功！${plain}"
    echo "----------------------------------------------"
    echo -e "${yellow}---->>> 以下为面板重要信息，请自行记录保存 <<<----${plain}"
    echo "================================="
    echo "📋 面板登录信息："
    echo ""
    if [[ "$scheme" == "https" ]]; then
        echo -e "🌐 HTTPS登录地址: ${green}${https_url}${plain}"
        echo -e "🌐 备用HTTP地址:  ${blue}${http_url}${plain}"
        case "$cert_mode" in
            acme_domain)
                echo -e "${green}✅ SSL证书已自动申请并配置（acme.sh 自动续期）${plain}"
                ;;
            acme_ip)
                echo -e "${green}✅ IP SSL 证书已自动申请并配置（约 6 天有效，定时自动续期）${plain}"
                ;;
            custom)
                echo -e "${green}✅ 已配置自定义 SSL 证书${plain}"
                ;;
            existing)
                echo -e "${green}✅ 已复用现有 SSL 证书配置${plain}"
                ;;
            *)
                echo -e "${green}✅ SSL证书已配置${plain}"
                ;;
        esac
        echo -e "${green}✅ 可直接复制上述HTTPS地址登录面板${plain}"
    else
        echo -e "🌐 HTTP登录地址:  ${green}${http_url}${plain}"
        if [[ "$host" == "127.0.0.1" ]]; then
            echo -e "${yellow}⚠️  面板当前仅监听 127.0.0.1，请通过 SSH 隧道或本机反代访问${plain}"
        else
            echo -e "${yellow}⚠️  未配置SSL证书，建议使用HTTPS访问（可运行 x-sail 选 20 申请）${plain}"
        fi
    fi
    echo ""
    if [[ "$has_real_creds" == "1" ]]; then
        echo -e "🔐 用户名:   ${green}${user}${plain}"
        echo -e "🔑 密码:     ${green}${pass}${plain}"
    else
        echo -e "🔐 用户名:   ${yellow}（沿用已有账号）${plain}"
        echo -e "🔑 密码:     ${yellow}（沿用已有密码，遗忘可运行 x-sail 选 7 重置）${plain}"
    fi
    echo -e "🔌 面板端口: ${green}${port}${plain}"
    echo -e "🔗 访问路径: ${green}${web_path}${plain}"
    [[ -n "$sub_path" ]] && echo -e "📡 订阅路径: ${green}/${sub_path}/${plain}"
    [[ -n "$db_label" ]] && echo -e "🗄️  数据库:   ${green}${db_label}${plain}"
    [[ -n "$api_token" ]] && echo -e "🪪 API Token: ${green}${api_token}${plain}"
    echo "================================="
    echo ""
    echo -e "${yellow}⚠️  重要提示：${plain}"
    if [[ "${INSTALL_WAS_FRESH:-0}" == "1" ]]; then
        echo "1. 以上凭据为随机生成，请立即保存！"
    else
        echo "1. 已有面板凭据已保持不变，请妥善保管！"
    fi
    echo -e "2. 凭据已保存到: ${green}${cred_file}${plain}（查看命令：cat ${cred_file}）"
    echo "3. 丢失凭据可通过 x-sail 命令重置（执行 x-sail 选 7）"
    echo -e "4. 云服务器请在控制台安全组放行端口 ${yellow}${port}（TCP）${plain}"
    echo "================================="

    # 版权信息
    echo ""
    echo "============================================="
    echo " 版权声明:"
    echo " 1. 允许自由使用和修改"
    echo " 2. 禁止用于非法活动"
    echo " 3. 二次发布需保留此声明"
    echo "============================================="
    echo "感谢使用 X-Sail 面板自动化安装工具"
    echo "版权声明: 禁止用于商业用途"

    # 开发者信息
    echo "============================================="
    echo "脚本名称: X-Sail 面板自动化安装工具"
    echo "贡献者: 天道酬勤  欢迎TK交流VX：wzhr000"
    echo "版本: ${tag_version:-v3.12.6}"
    echo "============================================="
    echo -e "${green}安装完成！请访问面板进行配置，终端输入 x-sail 可随时打开管理菜单（兼容 x-ui）${plain}"
}

echo -e "${green}=============================================${plain}"
echo -e "${green}     欢迎使用 X-Sail 面板一键安装脚本        ${plain}"
echo -e "${green}=============================================${plain}"
install_base
install_x-ui "$1"
echo -e "${green}[6/6] 配置防火墙放行、日志治理与 BBR 加速...${plain}"
configure_panel_firewall
setup_log_hardening
setup_bbr
print_install_summary
