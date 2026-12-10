#!/bin/bash

red='\033[0;31m'
green='\033[0;32m'
blue='\033[0;34m'
yellow='\033[0;33m'
plain='\033[0m'

#Add some basic function here
function LOGD() {
    echo -e "${yellow}[DEG] $* ${plain}"
}

function LOGE() {
    echo -e "${red}[ERR] $* ${plain}"
}

function LOGI() {
    echo -e "${green}[INF] $* ${plain}"
}

function LOGW() {
    echo -e "${yellow}[WRN] $* ${plain}"
}

# Port helpers: detect listener and owning process (best effort)
is_port_in_use() {
    local port="$1"
    if command -v ss > /dev/null 2>&1; then
        ss -ltn 2> /dev/null | awk -v p=":${port}$" '$4 ~ p {exit 0} END {exit 1}'
        return
    fi
    if command -v netstat > /dev/null 2>&1; then
        netstat -lnt 2> /dev/null | awk -v p=":${port} " '$4 ~ p {exit 0} END {exit 1}'
        return
    fi
    if command -v lsof > /dev/null 2>&1; then
        lsof -nP -iTCP:${port} -sTCP:LISTEN > /dev/null 2>&1 && return 0
    fi
    return 1
}

# Simple helpers for domain/IP validation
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
        LOGI "使用 ZeroSSL 账户 (${zerossl_email}) 签发证书（约 15~90 秒）..."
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
            LOGW "检测到 Let's Encrypt 触发频率限制（429），但当前为 443 端口 TLS-ALPN-01 模式，ZeroSSL 暂不支持 TLS-ALPN-01。"
            if ! is_port_in_use 80; then
                LOGI "检测到 80 端口空闲，自动改用 80 端口 HTTP-01 并切换至 ZeroSSL 继续申请..."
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
                LOGW "请释放 80 端口（HTTP-01）或使用 DNS-01 方式通过 ZeroSSL 申请，或等待 Let's Encrypt 限频解除后重试。"
                rm -f "$issue_log"
                return "$rc"
            fi
        else
            LOGW "检测到 Let's Encrypt 触发频率限制（该域名近期签发次数过多 / 429），自动切换至 ZeroSSL 继续申请..."
        fi

        rm -rf "$HOME/.acme.sh/${primary_domain}" "$HOME/.acme.sh/${primary_domain}_ecc" 2> /dev/null

        local zerossl_email
        zerossl_email="$(acme_resolve_zerossl_email "$primary_domain")"
        LOGI "正在使用 ${zerossl_email} 注册/校验 ZeroSSL 账户并签发证书（约 15~90 秒）..."
        "$acme" --register-account -m "$zerossl_email" --server zerossl

        "$acme" --issue "${args[@]}" --server zerossl 2>&1 | tee "$issue_log"
        rc=${PIPESTATUS[0]}
        if [[ $rc -eq 0 ]]; then
            LOGI "已通过 ZeroSSL 成功签发 ${primary_domain} 证书（后续自动续期将保持使用 ZeroSSL）！"
        fi
    fi

    rm -f "$issue_log"
    return "$rc"
}

# check root
[[ $EUID -ne 0 ]] && LOGE "错误：必须使用 root 权限运行本脚本！\n" && exit 1

# Check OS and set release variable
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
echo "当前操作系统：$release"

os_version=""
os_version=$(grep "^VERSION_ID" /etc/os-release | cut -d '=' -f2 | tr -d '"' | tr -d '.')

running_in_docker="false"
if [[ -f /.dockerenv ]] || [[ "${XUI_IN_DOCKER}" == "true" ]]; then
    running_in_docker="true"
fi

# Declare Variables
if [[ "${running_in_docker}" == "true" ]]; then
    xui_folder="${XUI_MAIN_FOLDER:=/app}"
else
    xui_folder="${XUI_MAIN_FOLDER:=/usr/local/x-ui}"
fi
xui_service="${XUI_SERVICE:=/etc/systemd/system}"
log_folder="${XUI_LOG_FOLDER:=/var/log/x-ui}"
mkdir -p "${log_folder}"
iplimit_log_path="${log_folder}/3xipl.log"
iplimit_banned_log_path="${log_folder}/3xipl-banned.log"

confirm() {
    if [[ $# -gt 1 ]]; then
        echo && read -rp "$1 [默认 $2]: " temp
        if [[ "${temp}" == "" ]]; then
            temp=$2
        fi
    else
        read -rp "$1 [y/n]: " temp
    fi
    if [[ "${temp}" == "y" || "${temp}" == "Y" ]]; then
        return 0
    else
        return 1
    fi
}

confirm_restart() {
    confirm "重启面板？注意：重启面板也会同时重启 Xray" "y"
    if [[ $? == 0 ]]; then
        restart
    else
        show_menu
    fi
}

before_show_menu() {
    echo && echo -n -e "${yellow}按回车键返回主菜单: ${plain}" && read -r temp
    show_menu
}

install() {
    bash <(curl -Ls https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/install.sh)
    if [[ $? == 0 ]]; then
        if [[ $# == 0 ]]; then
            start
        else
            start 0
        fi
    fi
}

update() {
    confirm "此操作将从 tianyou-lab/x-sail-dist 更新 X-Sail 面板至最新版本，不会丢失现有数据，是否继续？" "y"
    if [[ $? != 0 ]]; then
        LOGE "已取消"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    bash <(curl -Ls https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/update.sh)
    if [[ $? == 0 ]]; then
        LOGI "更新完成，X-Sail 面板已自动重启"
        before_show_menu
    fi
}

update_dev() {
    confirm "此操作将从 tianyou-lab/x-sail-dist 更新 X-Sail 至最新开发版 (dev-latest)，不会丢失现有数据，是否继续？" "y"
    if [[ $? != 0 ]]; then
        LOGE "已取消"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    # XUI_UPDATE_TAG tells update.sh to install the dev-latest pre-release
    # instead of the latest stable tag.
    XUI_UPDATE_TAG="dev-latest" bash <(curl -Ls https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/update.sh)
    if [[ $? == 0 ]]; then
        LOGI "开发版更新完成，X-Sail 面板已自动重启"
        before_show_menu
    fi
}

replace_xui_script() {
    local url="$1"
    local use_if_modified_since="$2"
    local temp_file="/usr/bin/x-sail-temp.$$"

    rm -f "$temp_file"
    if [[ "$use_if_modified_since" == "true" ]]; then
        curl -fLRo "$temp_file" -z /usr/bin/x-sail "$url"
    else
        curl -fLRo "$temp_file" "$url"
    fi
    if [[ $? != 0 ]]; then
        rm -f "$temp_file"
        return 1
    fi

    if [[ ! -s "$temp_file" ]]; then
        rm -f "$temp_file"
        # -z above means "not modified since /usr/bin/x-sail" rather than a
        # real failure, so an empty download here is success, not an error.
        [[ "$use_if_modified_since" == "true" ]] && return 0
        return 1
    fi

    mv -f "$temp_file" /usr/bin/x-sail
    if [[ $? != 0 ]]; then
        rm -f "$temp_file"
        return 1
    fi
    chmod +x /usr/bin/x-sail
    ln -sf /usr/bin/x-sail /usr/bin/x-ui
    cp -f /usr/bin/x-sail "${xui_folder}/x-sail.sh" 2> /dev/null || true
    chmod +x "${xui_folder}/x-sail.sh" 2> /dev/null || true
    return 0
}

# The menu must match the installed panel, so update it from that release's
# tag; fall back to main only when no script is published for the version.
installed_script_url() {
    local ver
    ver=$("${xui_folder}/x-ui" -v 2> /dev/null | tr -d '[:space:]')
    if [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && curl -fsIL -o /dev/null "https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/v${ver}/x-sail.sh"; then
        echo "https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/v${ver}/x-sail.sh"
    else
        echo -e "${yellow}未找到 v${ver:-unknown} 对应标签的 x-sail.sh，将使用 main 分支${plain}" >&2
        echo "https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/x-sail.sh"
    fi
}

update_menu() {
    echo -e "${yellow}正在更新管理菜单...${plain}"
    confirm "此操作将把 x-sail 管理菜单脚本更新至最新版本，是否继续？" "y"
    if [[ $? != 0 ]]; then
        LOGE "已取消"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi

    if replace_xui_script "$(installed_script_url)" "false"; then
        echo -e "${green}管理菜单更新成功，请重新运行 x-sail。${plain}"
        exit 0
    else
        echo -e "${red}管理菜单更新失败。${plain}"
        return 1
    fi
}

legacy_version() {
    echo -n "请输入要安装的 X-Sail 版本号 (如 3.12.0):"
    read -r tag_version

    if [ -z "$tag_version" ]; then
        echo "版本号不能为空，已退出。"
        exit 1
    fi
    tag_version="${tag_version#v}"
    echo "正在从 tianyou-lab/x-sail-dist 下载并安装 v${tag_version}..."
    XUI_UPDATE_TAG="v${tag_version}" bash <(curl -Ls "https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/update.sh")
}

# Function to handle the deletion of the script file
delete_script() {
    rm -f /usr/bin/x-sail /usr/bin/x-ui "$0" 2> /dev/null || true
    exit 1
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

uninstall() {
    confirm "确定要卸载 X-Sail 面板吗？Xray 也会一并卸载！" "n"
    if [[ $? != 0 ]]; then
        if [[ $# == 0 ]]; then
            show_menu
        fi
        return 0
    fi

    if [[ $release == "alpine" ]]; then
        rc-service x-ui stop
        rc-update del x-ui
        rm /etc/init.d/x-ui -f
    else
        systemctl stop x-ui
        systemctl disable x-ui
        rm ${xui_service}/x-ui.service -f
        rm -rf -- "${xui_service}/x-ui.service.d"
        systemctl daemon-reload
        systemctl reset-failed
    fi

    local panel_used_postgres="false"
    local db_env_file
    db_env_file="$(xui_env_file_path)"
    if [[ -r "$db_env_file" ]] && grep -q '^XUI_DB_TYPE=postgres' "$db_env_file"; then
        panel_used_postgres="true"
    fi

    rm /etc/x-ui/ -rf
    rm ${xui_folder}/ -rf
    rm -f "$db_env_file"

    if [[ "$panel_used_postgres" == "true" ]] && postgresql_installed; then
        purge_postgresql
    fi

    echo ""
    echo -e "卸载成功。\n"
    echo "如需重新安装 X-Sail 面板，可执行以下命令："
    echo -e "${green}u=https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/install.sh; bash <(curl -fsSL \$u 2>/dev/null || wget -qO- \$u)${plain}"
    echo ""
    # Trap the SIGTERM signal
    trap delete_script SIGTERM
    delete_script
}

reset_user() {
    confirm "确定要重置面板的登录用户名与密码吗？" "n"
    if [[ $? != 0 ]]; then
        if [[ $# == 0 ]]; then
            show_menu
        fi
        return 0
    fi

    read -rp "请输入新的登录用户名 [直接回车将随机生成]: " config_account
    [[ -z $config_account ]] && config_account=$(gen_random_string 10)
    read -rp "请输入新的登录密码 [直接回车将随机生成]: " config_password
    [[ -z $config_password ]] && config_password=$(gen_random_string 18)

    read -rp "是否同时关闭当前已启用的两步验证 (2FA)？(y/n): " twoFactorConfirm
    if [[ $twoFactorConfirm != "y" && $twoFactorConfirm != "Y" ]]; then
        ${xui_folder}/x-ui setting -username "${config_account}" -password "${config_password}" > /dev/null 2>&1
    else
        ${xui_folder}/x-ui setting -username "${config_account}" -password "${config_password}" -resetTwoFactor=true > /dev/null 2>&1
        echo -e "已关闭两步验证 (2FA)。"
    fi

    echo -e "面板登录用户名已重置为：${green}${config_account}${plain}"
    echo -e "面板登录密码已重置为：${green}${config_password}${plain}"
    echo -e "${green}请使用新的用户名与密码登录 X-Sail 面板，并妥善牢记！${plain}"
    confirm_restart
}

gen_random_string() {
    local length="$1"
    openssl rand -base64 $((length * 2)) \
        | tr -dc 'a-zA-Z0-9' \
        | head -c "$length"
}

normalize_menu_webbasepath() {
    local path="$1" LC_ALL=C
    [[ "$path" =~ ^/?[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*/?$ ]] || return 1
    path="/${path#/}"
    printf '%s/\n' "${path%/}"
}

confirm_menu_webbasepath() {
    local answer
    while true; do
        IFS= read -rp "$1 (y/N): " answer || return 1
        answer="${answer#"${answer%%[![:space:]]*}"}"
        answer="${answer%"${answer##*[![:space:]]}"}"
        case "$answer" in
            [yY] | [yY][eE][sS]) return 0 ;;
            [nN] | [nN][oO] | '') return 1 ;;
            *) echo '请输入 y/yes 或 n/no（直接回车默认取消）。' >&2 ;;
        esac
    done
}

# The CLI can report database/getter errors with exit status zero. Require one
# absolute, normalized path record and reject reported getter failures as well.
read_menu_webbasepath() {
    local settings path
    settings=$("${xui_folder}/x-ui" setting -show 2>&1) || return 1
    path=$(awk '
        /^(Database initialization failed:|get .* failed, error info:)/ {failed = 1}
        /^webBasePath: / {count++; value = $0; sub(/^webBasePath: /, "", value)}
        END {if (failed || count != 1) exit 1; print value}
    ' <<< "$settings") || return 1
    [[ "$path" == /* && "$path" == */ ]] || return 1
    printf '%s\n' "$path"
}

reset_webbasepath() {
    echo -e "${yellow}正在修改面板访问路径 (Web Base Path)${plain}"
    if ! confirm_menu_webbasepath '确定要修改面板访问路径吗？'; then
        echo -e "${yellow}操作已取消。${plain}"
        return 0
    fi

    local selection config_webBasePath current_path saved_path settings_output
    echo '请选择访问路径设置方式：'
    echo '1. 随机生成安全的访问路径'
    echo '2. 手动输入自定义访问路径'
    echo '0. 取消'
    while true; do
        if ! read -rp '请输入选项 [0-2]: ' selection; then
            echo '操作已取消。'
            return 0
        fi
        case "$selection" in
            1)
                if ! config_webBasePath=$(gen_random_string 18) || [[ ! "$config_webBasePath" =~ ^[A-Za-z0-9]{18}$ ]]; then
                    echo '随机生成访问路径失败。' >&2
                    return 1
                fi
                config_webBasePath=$(normalize_menu_webbasepath "$config_webBasePath") || return 1
                break
                ;;
            2)
                while true; do
                    if ! IFS= read -rp '请输入自定义访问路径: ' config_webBasePath; then
                        echo '操作已取消。'
                        return 0
                    fi
                    if config_webBasePath=$(normalize_menu_webbasepath "$config_webBasePath"); then
                        break
                    fi
                    echo '无效的访问路径。仅允许字母、数字、连字符或下划线，且以单个斜杠分隔非空路径段。' >&2
                done
                break
                ;;
            0) echo '操作已取消。'; return 0 ;;
            *) echo '无效选项，请选择 0、1 或 2。' >&2 ;;
        esac
    done

    if ! current_path=$(read_menu_webbasepath); then
        echo '读取当前访问路径失败，未作任何更改。' >&2
        return 1
    fi
    if [[ "$current_path" == "$config_webBasePath" ]]; then
        echo '当前已是该访问路径，无需修改。'
        return 0
    fi
    echo -e "新的面板访问路径将为：${green}${config_webBasePath}${plain}"
    if ! confirm_menu_webbasepath '确认应用该访问路径？'; then
        echo '操作已取消。'
        return 0
    fi

    if ! settings_output=$("${xui_folder}/x-ui" setting -webBasePath "${config_webBasePath}" 2>&1) ||
        ! grep -Fxq 'Base URI path set successfully' <<< "$settings_output"; then
        printf '%s\n' "$settings_output" >&2
        echo '更新访问路径失败，面板未重启。' >&2
        return 1
    fi
    if ! saved_path=$(read_menu_webbasepath) || [[ "$saved_path" != "$config_webBasePath" ]]; then
        echo '无法校验已保存的访问路径，面板未重启。' >&2
        return 1
    fi
    echo '面板访问路径更新成功。'
    echo -e "${green}请使用 ${config_webBasePath} 访问面板。${plain}"
    restart
}

reset_config() {
    confirm "确定要重置所有面板设置吗？（账号数据不会丢失，用户名与密码保持不变）" "n"
    if [[ $? != 0 ]]; then
        if [[ $# == 0 ]]; then
            show_menu
        fi
        return 0
    fi
    ${xui_folder}/x-ui setting -reset
    echo -e "所有面板设置已重置为默认值。"
    restart
}

check_config() {
    local info=$(${xui_folder}/x-ui setting -show true)
    if [[ $? != 0 ]]; then
        LOGE "获取当前设置失败，请检查日志"
        show_menu
        return
    fi
    LOGI "${info}"

    local db_env_file
    db_env_file="$(xui_env_file_path)"
    if [[ -r "$db_env_file" ]] && grep -q '^XUI_DB_TYPE=postgres' "$db_env_file"; then
        local dsn
        dsn="$(grep -E '^XUI_DB_DSN=' "$db_env_file" | head -1 | cut -d= -f2-)"
        local dsn_safe
        dsn_safe="$(echo "$dsn" | sed -E 's|(://[^:/@]+:)[^@]+@|\1****@|')"
        echo -e "${green}数据库: PostgreSQL — ${dsn_safe}${plain}"
    else
        echo -e "${green}数据库: SQLite (/etc/x-ui/x-ui.db)${plain}"
    fi

    local existing_webBasePath=$(echo "$info" | grep -Eo 'webBasePath: .+' | awk '{print $2}')
    local existing_port=$(echo "$info" | grep -Eo 'port: .+' | awk '{print $2}')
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

    if [[ -n "$existing_cert" ]]; then
        local domain=$(basename "$(dirname "$existing_cert")")
        local cert_sans=""
        if [[ -f "$existing_cert" ]] && command -v openssl > /dev/null 2>&1; then
            cert_sans=$(openssl x509 -in "$existing_cert" -noout -ext subjectAltName 2> /dev/null \
                | grep -Eo 'DNS:[^,[:space:]]+' | cut -d: -f2)
            if [[ -n "$cert_sans" ]] && ! echo "$cert_sans" | grep -qx "$domain"; then
                domain=$(echo "$cert_sans" | head -n1)
            fi
        fi

        if [[ "$domain" =~ ^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]]; then
            echo -e "${green}面板访问地址: https://${domain}:${existing_port}${existing_webBasePath}${plain}"
        else
            echo -e "${green}面板访问地址: https://${server_ip}:${existing_port}${existing_webBasePath}${plain}"
        fi
        if [[ -n "$cert_sans" && $(echo "$cert_sans" | wc -l) -gt 1 ]]; then
            echo -e "${yellow}该证书同时覆盖域名：${plain}$(echo "$cert_sans" | grep -vx "$domain" | tr '\n' ' ')"
        fi
    else
        echo -e "${red}⚠ 警告：当前未配置 SSL 证书！${plain}"
        echo -e "${yellow}可立即为服务器 IP 免费申请 Let's Encrypt 短期证书（约 6 天有效，自动续期）。${plain}"
        read -rp "是否现在为本机 IP 申请 SSL 证书？[y/N]: " gen_ssl
        if [[ "$gen_ssl" == "y" || "$gen_ssl" == "Y" ]]; then
            stop 0 > /dev/null 2>&1
            ssl_cert_issue_for_ip
            if [[ $? -eq 0 ]]; then
                echo -e "${green}面板访问地址: https://${server_ip}:${existing_port}${existing_webBasePath}${plain}"
                start 0 > /dev/null 2>&1
            else
                LOGE "IP 证书配置失败。"
                echo -e "${yellow}稍后可通过主菜单选项 20（SSL 证书管理）重新申请。${plain}"
                start 0 > /dev/null 2>&1
            fi
        else
            echo -e "${yellow}面板访问地址: http://${server_ip}:${existing_port}${existing_webBasePath}${plain}"
            echo -e "${yellow}为了安全，建议通过主菜单选项 20（SSL 证书管理）配置 HTTPS 证书。${plain}"
        fi
    fi
}

set_port() {
    echo -n "请输入面板端口号 [1-65535]: "
    read -r port
    if [[ -z "${port}" ]]; then
        LOGD "已取消"
        before_show_menu
    else
        local output
        output=$(${xui_folder}/x-ui setting -port "${port}" 2>&1)
        echo "${output}"
        # The panel refuses a port one of its own inbounds listens on.
        if ! grep -Fxq "Port set successfully: ${port}" <<< "${output}"; then
            LOGE "端口未修改。"
            before_show_menu
            return
        fi
        echo -e "端口设置成功，请重启面板后使用新端口 ${green}${port}${plain} 访问管理界面"
        confirm_restart
    fi
}

start() {
    check_status
    if [[ $? == 0 ]]; then
        echo ""
        LOGI "面板正在运行，无需重复启动；如需重启请选择重启操作"
    else
        if [[ "${running_in_docker}" == "true" ]]; then
            LOGE "当前容器内未检测到运行中的面板进程。"
            LOGI "在 Docker 环境中，面板为容器主进程，请在宿主机重启容器："
            LOGI "  docker restart <容器名>"
            if [[ $# == 0 ]]; then
                before_show_menu
            fi
            return 0
        fi
        if [[ $release == "alpine" ]]; then
            rc-service x-ui start
        else
            systemctl start x-ui
        fi
        sleep 2
        check_status
        if [[ $? == 0 ]]; then
            LOGI "X-Sail 面板启动成功"
        else
            LOGE "面板启动失败（可能启动耗时超过 2 秒），请稍后查看日志确认"
        fi
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

stop() {
    check_status
    if [[ $? == 1 ]]; then
        echo ""
        LOGI "面板已处于停止状态，无需重复停止！"
    else
        if [[ "${running_in_docker}" == "true" ]]; then
            LOGI "在 Docker 环境中，面板为容器主进程，请在宿主机停止容器："
            LOGI "  docker stop <容器名>"
            if [[ $# == 0 ]]; then
                before_show_menu
            fi
            return 0
        fi
        if [[ $release == "alpine" ]]; then
            rc-service x-ui stop
        else
            systemctl stop x-ui
        fi
        sleep 2
        check_status
        if [[ $? == 1 ]]; then
            LOGI "X-Sail 面板与 Xray 已成功停止"
        else
            LOGE "面板停止失败（可能停止耗时超过 2 秒），请稍后查看日志确认"
        fi
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

restart() {
    if [[ "${running_in_docker}" == "true" ]]; then
        if signal_xui HUP; then
            sleep 1
            signal_xui USR1
            LOGI "已向面板与 Xray 发送重启信号。"
        else
            LOGE "未找到运行中的面板进程，无法发送重启信号。"
        fi
        sleep 2
        check_status
        if [[ $? == 0 ]]; then
            LOGI "X-Sail 面板与 Xray 重启成功"
        else
            LOGE "面板重启失败，请稍后查看日志确认"
        fi
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    if [[ $release == "alpine" ]]; then
        rc-service x-ui restart
    else
        systemctl restart x-ui
    fi
    sleep 2
    check_status
    if [[ $? == 0 ]]; then
        LOGI "X-Sail 面板与 Xray 重启成功"
    else
        LOGE "面板重启失败（可能启动耗时超过 2 秒），请稍后查看日志确认"
    fi
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

restart_xray() {
    if [[ "${running_in_docker}" == "true" ]]; then
        if signal_xui USR1; then
            LOGI "已向 Xray 发送重启信号，请稍后查看状态与日志确认"
        else
            LOGE "未找到运行中的面板进程，无法发送信号。"
        fi
        sleep 2
        show_xray_status
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    if [[ $release == "alpine" ]]; then
        rc-service x-ui reload
    else
        systemctl reload x-ui
    fi
    LOGI "已向 Xray 发送重启信号，请查看状态与日志确认"
    sleep 2
    show_xray_status
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

status() {
    if [[ "${running_in_docker}" == "true" ]]; then
        show_status
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    if [[ $release == "alpine" ]]; then
        rc-service x-ui status
    else
        systemctl status x-ui -l
    fi
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

enable() {
    if [[ "${running_in_docker}" == "true" ]]; then
        LOGI "在 Docker 环境中，开机自启由容器重启策略控制（如 docker-compose.yml 中的 'restart: unless-stopped'）。"
        LOGI "容器内无需启用系统服务。"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    if [[ $release == "alpine" ]]; then
        rc-update add x-ui default
    else
        systemctl enable x-ui
    fi
    if [[ $? == 0 ]]; then
        LOGI "已成功启用 X-Sail 开机自启"
    else
        LOGE "启用开机自启失败"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

disable() {
    if [[ "${running_in_docker}" == "true" ]]; then
        LOGI "在 Docker 环境中，开机自启由容器重启策略控制。"
        LOGI "如需关闭，请在宿主机为容器设置 'restart: no'。"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    if [[ $release == "alpine" ]]; then
        rc-update del x-ui
    else
        systemctl disable x-ui
    fi
    if [[ $? == 0 ]]; then
        LOGI "已成功取消 X-Sail 开机自启"
    else
        LOGE "取消开机自启失败"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

run_log_guard() {
    local mode="${1:-}"
    local guard_bin=""
    if [[ -x "/usr/local/bin/xui-log-guard.sh" ]]; then
        guard_bin="/usr/local/bin/xui-log-guard.sh"
    elif [[ -x "${xui_folder}/ops/xui-log-guard.sh" ]]; then
        guard_bin="${xui_folder}/ops/xui-log-guard.sh"
    fi

    if [[ -n "$guard_bin" ]]; then
        echo -e "${green}正在运行日志与磁盘守卫：${guard_bin} ${mode}${plain}"
        if [[ -n "$mode" ]]; then
            "$guard_bin" "$mode"
        else
            "$guard_bin"
        fi
        return $?
    fi

    # 回退内置巡检与清理（当宿主机尚未安装 xui-log-guard.sh 时）
    echo -e "${yellow}未找到 ${xui_folder}/ops/xui-log-guard.sh，使用内置日志巡检模式...${plain}"
    echo -e "${blue}磁盘占用（根分区 /）：${plain}"
    df -h / | sed 's/^/  /'
    echo -e "${blue}面板日志目录占用：${plain}"
    du -sh /var/log/x-ui "${xui_folder}"/*.log 2> /dev/null | sed 's/^/  /' || echo "  暂无日志文件"
    if command -v journalctl > /dev/null 2>&1; then
        echo -e "${blue}systemd journald 占用：${plain}$(journalctl --disk-usage 2> /dev/null || echo '未知')"
    fi
    if [[ "$mode" == "--dry-run" ]]; then
        echo -e "${green}✓ 只读巡检完成（未执行清理）。${plain}"
        return 0
    fi
    if [[ "$mode" == "--install" ]]; then
        echo -e "${yellow}提示：请运行 x-sail update 或 install.sh 以获取完整 xui-log-guard.sh。${plain}"
        return 1
    fi
    if command -v logrotate > /dev/null 2>&1 && [[ -f /etc/logrotate.d/x-ui ]]; then
        logrotate -f /etc/logrotate.d/x-ui 2> /dev/null || true
    fi
    if command -v journalctl > /dev/null 2>&1; then
        journalctl --vacuum-size=500M 2> /dev/null || true
    fi
    echo -e "${green}✓ 日志清理完成。${plain}"
}

show_log() {
    if [[ $release == "alpine" ]]; then
        echo -e "${green}\t1.${plain} 调试日志 (Debug Log)"
        echo -e "${green}\t2.${plain} 日志与磁盘守卫巡检（只读）"
        echo -e "${green}\t3.${plain} 立即执行日志守卫清理"
        echo -e "${green}\t0.${plain} 返回主菜单"
        read -rp "请选择选项: " choice

        case "$choice" in
            0)
                show_menu
                ;;
            1)
                grep -F 'x-ui[' /var/log/messages
                if [[ $# == 0 ]]; then
                    before_show_menu
                fi
                ;;
            2)
                run_log_guard --dry-run
                if [[ $# == 0 ]]; then
                    before_show_menu
                fi
                ;;
            3)
                run_log_guard
                if [[ $# == 0 ]]; then
                    before_show_menu
                fi
                ;;
            *)
                echo -e "${red}无效选项，请输入有效数字。${plain}\n"
                show_log
                ;;
        esac
    else
        echo -e "${green}\t1.${plain} 实时调试日志 (Debug Log)"
        echo -e "${green}\t2.${plain} 清空所有 systemd 日志"
        echo -e "${green}\t3.${plain} 日志与磁盘守卫巡检（只读检查，不清理）"
        echo -e "${green}\t4.${plain} 立即执行日志守卫清理（轮转 + journald 限额）"
        echo -e "${green}\t5.${plain} 安装 / 修复日志守卫（logrotate + 500M 限额 + 每小时 cron）"
        echo -e "${green}\t0.${plain} 返回主菜单"
        read -rp "请选择选项: " choice

        case "$choice" in
            0)
                show_menu
                ;;
            1)
                journalctl -u x-ui -e --no-pager -f -p debug
                if [[ $# == 0 ]]; then
                    before_show_menu
                fi
                ;;
            2)
                sudo journalctl --rotate
                sudo journalctl --vacuum-time=1s
                echo "已清空所有日志。"
                restart
                ;;
            3)
                run_log_guard --dry-run
                if [[ $# == 0 ]]; then
                    before_show_menu
                fi
                ;;
            4)
                run_log_guard
                if [[ $# == 0 ]]; then
                    before_show_menu
                fi
                ;;
            5)
                run_log_guard --install
                if [[ $# == 0 ]]; then
                    before_show_menu
                fi
                ;;
            *)
                echo -e "${red}无效选项，请输入有效数字。${plain}\n"
                show_log
                ;;
        esac
    fi
}

bbr_menu() {
    echo -e "${green}\t1.${plain} 启用 BBR"
    echo -e "${green}\t2.${plain} 禁用 BBR"
    echo -e "${green}\t3.${plain} 应用内核网络深度调优（按内存自动分档缓冲区 / MTU / 低抖动）"
    echo -e "${green}\t4.${plain} 回滚内核网络深度调优（删除 99-xsail-tuning.conf）"
    echo -e "${green}\t0.${plain} 返回主菜单"
    read -rp "请选择选项: " choice
    case "$choice" in
        0)
            show_menu
            ;;
        1)
            enable_bbr
            bbr_menu
            ;;
        2)
            disable_bbr
            bbr_menu
            ;;
        3)
            apply_network_tuning
            bbr_menu
            ;;
        4)
            rollback_network_tuning
            bbr_menu
            ;;
        *)
            echo -e "${red}无效选项，请输入有效数字。${plain}\n"
            bbr_menu
            ;;
    esac
}

apply_network_tuning() {
    if ! command -v sysctl > /dev/null 2>&1; then
        echo -e "${red}未找到 sysctl 命令，无法执行内核网络调优。${plain}"
        return 1
    fi
    local probe_path="${XSAIL_SYSCTL_PROBE_PATH:-/proc/sys/net/core/rmem_max}"
    if [[ ! -w "$probe_path" ]]; then
        echo -e "${yellow}当前环境内核参数只读（如容器环境），无法修改内核网络参数。${plain}"
        return 1
    fi
    local sysctl_file="${XSAIL_SYSCTL_FILE:-/etc/sysctl.d/99-xsail-tuning.conf}"
    local sysctl_dir
    sysctl_dir="$(dirname "$sysctl_file")"
    if [[ ! -d "$sysctl_dir" ]] || [[ ! -w "$sysctl_dir" ]]; then
        echo -e "${red}目录 ${sysctl_dir} 不可写，无法写入配置。${plain}"
        return 1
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

    echo -e "${green}✓ 已应用内核网络深度调优（档位：${tier_label}，配置文件：${sysctl_file}）${plain}"
}

rollback_network_tuning() {
    local sysctl_file="${XSAIL_SYSCTL_FILE:-/etc/sysctl.d/99-xsail-tuning.conf}"
    if [[ ! -f "$sysctl_file" ]]; then
        echo -e "${yellow}未检测到 ${sysctl_file}，当前未应用 X-Sail 网络深度调优。${plain}"
        return 0
    fi
    rm -f "$sysctl_file"
    sysctl --system > /dev/null 2>&1 || true
    echo -e "${green}✓ 已删除 ${sysctl_file} 并重新加载系统 sysctl 配置（部分已放大的内核参数将在重启后完全恢复默认）。${plain}"
}

disable_bbr() {

    if [[ $(sysctl -n net.ipv4.tcp_congestion_control) != "bbr" ]] || [[ ! $(sysctl -n net.core.default_qdisc) =~ ^(fq|cake)$ ]]; then
        echo -e "${yellow}当前未启用 BBR。${plain}"
        before_show_menu
    fi

    local tuning_file="${XSAIL_SYSCTL_FILE:-/etc/sysctl.d/99-xsail-tuning.conf}"
    if [ -f "$tuning_file" ]; then
        sed -i '/^net\.core\.default_qdisc[[:space:]]*=/d' "$tuning_file"
        sed -i '/^net\.ipv4\.tcp_congestion_control[[:space:]]*=/d' "$tuning_file"
    fi

    if [ -f "/etc/sysctl.d/99-bbr-x-ui.conf" ]; then
        old_settings=$(head -1 /etc/sysctl.d/99-bbr-x-ui.conf | tr -d '#')
        sysctl -w net.core.default_qdisc="${old_settings%:*}"
        sysctl -w net.ipv4.tcp_congestion_control="${old_settings#*:}"
        rm /etc/sysctl.d/99-bbr-x-ui.conf
    else
        if [ -f "/etc/sysctl.conf" ]; then
            sed -i 's/net.core.default_qdisc=fq/net.core.default_qdisc=pfifo_fast/' /etc/sysctl.conf
            sed -i 's/net.ipv4.tcp_congestion_control=bbr/net.ipv4.tcp_congestion_control=cubic/' /etc/sysctl.conf
            sysctl -p
        fi
        sysctl -w net.core.default_qdisc=pfifo_fast > /dev/null 2>&1 || true
        sysctl -w net.ipv4.tcp_congestion_control=cubic > /dev/null 2>&1 || true
    fi

    if [[ $(sysctl -n net.ipv4.tcp_congestion_control) != "bbr" ]]; then
        echo -e "${green}已成功关闭 BBR 并恢复为 CUBIC。${plain}"
    else
        echo -e "${red}关闭 BBR 失败，请检查系统 sysctl 配置。${plain}"
    fi
}

enable_bbr() {
    if [[ $(sysctl -n net.ipv4.tcp_congestion_control) == "bbr" ]] && [[ $(sysctl -n net.core.default_qdisc) =~ ^(fq|cake)$ ]]; then
        echo -e "${green}BBR 已处于启用状态！${plain}"
        before_show_menu
    fi

    if [ -d "/etc/sysctl.d/" ]; then
        {
            echo "#$(sysctl -n net.core.default_qdisc):$(sysctl -n net.ipv4.tcp_congestion_control)"
            echo "net.core.default_qdisc = fq"
            echo "net.ipv4.tcp_congestion_control = bbr"
        } > "/etc/sysctl.d/99-bbr-x-ui.conf"
        if [ -f "/etc/sysctl.conf" ]; then
            sed -i 's/^net.core.default_qdisc/# &/' /etc/sysctl.conf
            sed -i 's/^net.ipv4.tcp_congestion_control/# &/' /etc/sysctl.conf
        fi
        sysctl -p /etc/sysctl.d/99-bbr-x-ui.conf
    else
        sed -i '/net.core.default_qdisc/d' /etc/sysctl.conf
        sed -i '/net.ipv4.tcp_congestion_control/d' /etc/sysctl.conf
        echo "net.core.default_qdisc=fq" | tee -a /etc/sysctl.conf
        echo "net.ipv4.tcp_congestion_control=bbr" | tee -a /etc/sysctl.conf
        sysctl -p
    fi

    if [[ $(sysctl -n net.ipv4.tcp_congestion_control) == "bbr" ]]; then
        echo -e "${green}BBR 已成功启用！${plain}"
    else
        echo -e "${red}BBR 启用失败，请检查系统内核与配置。${plain}"
    fi
}

update_shell() {
    if replace_xui_script "$(installed_script_url)" "true"; then
        LOGI "脚本更新成功，请重新运行 x-sail"
        before_show_menu
    else
        echo ""
        LOGE "脚本下载失败，请检查本机是否可以连接 GitHub"
        before_show_menu
    fi
}

xui_pid() {
    ps -ef 2> /dev/null | grep -F "${xui_folder}/x-ui" | grep -v grep | awk 'NR==1 {print $1}'
}

signal_xui() {
    local sig="$1" pid
    pid="$(xui_pid)"
    if [[ -z "${pid}" ]]; then
        return 1
    fi
    kill -"${sig}" "${pid}" 2> /dev/null
}

# 0: running, 1: not running, 2: not installed
check_status() {
    if [[ "${running_in_docker}" == "true" ]]; then
        if [[ ! -x "${xui_folder}/x-ui" ]]; then
            return 2
        fi
        if [[ -n "$(xui_pid)" ]]; then
            return 0
        else
            return 1
        fi
    fi
    if [[ $release == "alpine" ]]; then
        if [[ ! -f /etc/init.d/x-ui ]]; then
            return 2
        fi
        if [[ $(rc-service x-ui status | grep -F 'status: started' -c) == 1 ]]; then
            return 0
        else
            return 1
        fi
    else
        if [[ ! -f ${xui_service}/x-ui.service ]]; then
            return 2
        fi
        temp=$(systemctl show --property=SubState x-ui)
        temp=${temp#SubState=}
        if [[ "${temp}" == "running" ]]; then
            return 0
        else
            return 1
        fi
    fi
}

check_enabled() {
    if [[ $release == "alpine" ]]; then
        if [[ $(rc-update show | grep -F 'x-ui' | grep default -c) == 1 ]]; then
            return 0
        else
            return 1
        fi
    else
        temp=$(systemctl is-enabled x-ui)
        if [[ "${temp}" == "enabled" ]]; then
            return 0
        else
            return 1
        fi
    fi
}

check_uninstall() {
    check_status
    if [[ $? != 2 ]]; then
        echo ""
        LOGE "面板已安装，请勿重复安装"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 1
    else
        return 0
    fi
}

check_install() {
    check_status
    if [[ $? == 2 ]]; then
        echo ""
        LOGE "请先安装面板"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 1
    else
        return 0
    fi
}

show_status() {
    check_status
    case $? in
        0)
            echo -e "面板状态: ${green}运行中${plain}"
            show_enable_status
            ;;
        1)
            echo -e "面板状态: ${yellow}未运行${plain}"
            show_enable_status
            ;;
        2)
            echo -e "面板状态: ${red}未安装${plain}"
            ;;
    esac
    show_xray_status
    show_mtproto_status
}

show_enable_status() {
    if [[ "${running_in_docker}" == "true" ]]; then
        echo -e "开机自启: ${green}由 Docker 托管${plain}"
        return
    fi
    check_enabled
    if [[ $? == 0 ]]; then
        echo -e "开机自启: ${green}是${plain}"
    else
        echo -e "开机自启: ${red}否${plain}"
    fi
}

check_xray_status() {
    count=$(ps -ef | grep "xray-linux" | grep -v "grep" | wc -l)
    if [[ count -ne 0 ]]; then
        return 0
    else
        return 1
    fi
}

show_xray_status() {
    check_xray_status
    if [[ $? == 0 ]]; then
        echo -e "Xray 状态: ${green}运行中${plain}"
    else
        echo -e "Xray 状态: ${red}未运行${plain}"
    fi
}

# show_mtproto_status reports each mtproto inbound's mtg sidecar (one process per
# inbound, run outside xray). Silent when no mtproto inbound is configured.
show_mtproto_status() {
    local cfg_dir="${xui_folder}/bin/mtproto"
    local cfgs=()
    if [[ -d "${cfg_dir}" ]]; then
        for f in "${cfg_dir}"/mtg-*.toml; do
            [[ -e "$f" ]] && cfgs+=("$f")
        done
    fi
    [[ ${#cfgs[@]} -eq 0 ]] && return

    local running
    running=$(ps -ef | grep "mtg-linux" | grep -v "grep" | grep -oE 'mtg-[0-9]+\.toml')
    for f in "${cfgs[@]}"; do
        local name id bind
        name=$(basename "$f")
        id=$(echo "${name}" | sed -E 's/mtg-([0-9]+)\.toml/\1/')
        bind=$(grep -E '^[[:space:]]*bind-to' "$f" | head -1 | cut -d'"' -f2)
        if echo "${running}" | grep -qx "${name}"; then
            echo -e "MTProto 入站 ${id} (${bind}): ${green}运行中${plain}"
        else
            echo -e "MTProto 入站 ${id} (${bind}): ${red}未运行${plain}"
        fi
    done
}

firewall_menu() {
    echo -e "${green}\t1.${plain} ${green}安装${plain} 防火墙"
    echo -e "${green}\t2.${plain} 查看放行端口列表 [编号]"
    echo -e "${green}\t3.${plain} ${green}放行${plain} 端口"
    echo -e "${green}\t4.${plain} ${red}删除${plain} 已放行端口"
    echo -e "${green}\t5.${plain} ${green}启用${plain} 防火墙"
    echo -e "${green}\t6.${plain} ${red}禁用${plain} 防火墙"
    echo -e "${green}\t7.${plain} 查看防火墙详细状态"
    echo -e "${green}\t0.${plain} 返回主菜单"
    read -rp "请选择选项: " choice
    case "$choice" in
        0)
            show_menu
            ;;
        1)
            install_firewall
            firewall_menu
            ;;
        2)
            ufw status numbered
            firewall_menu
            ;;
        3)
            open_ports
            firewall_menu
            ;;
        4)
            delete_ports
            firewall_menu
            ;;
        5)
            ufw enable
            firewall_menu
            ;;
        6)
            ufw disable
            firewall_menu
            ;;
        7)
            ufw status verbose
            firewall_menu
            ;;
        *)
            echo -e "${red}无效选项，请输入有效数字。${plain}\n"
            firewall_menu
            ;;
    esac
}

install_firewall() {
    if ! command -v ufw &> /dev/null; then
        echo "未检测到 ufw 防火墙，正在安装..."
        apt-get update
        apt-get install -y ufw
    else
        echo "ufw 防火墙已安装"
    fi

    if ufw status | grep -q "Status: active"; then
        echo "防火墙已处于启用状态"
    else
        echo "正在启用防火墙并放行常用端口..."
        ufw allow ssh
        ufw allow http
        ufw allow https
        ufw allow 2053/tcp # 面板默认端口
        ufw allow 2096/tcp # 订阅默认端口

        ufw --force enable
    fi
}

open_ports() {
    read -rp "请输入要放行的端口（如 80,443,2053 或范围 400-500）: " ports

    if ! [[ $ports =~ ^([0-9]+|[0-9]+-[0-9]+)(,([0-9]+|[0-9]+-[0-9]+))*$ ]]; then
        echo "错误：输入格式无效，请输入逗号分隔的端口号或范围（如 80,443,2053 或 400-500）。" >&2
        exit 1
    fi

    IFS=',' read -ra PORT_LIST <<< "$ports"
    for port in "${PORT_LIST[@]}"; do
        if [[ $port == *-* ]]; then
            start_port=$(echo $port | cut -d'-' -f1)
            end_port=$(echo $port | cut -d'-' -f2)
            ufw allow $start_port:$end_port/tcp
            ufw allow $start_port:$end_port/udp
        else
            ufw allow "$port"
        fi
    done

    echo "已放行以下端口："
    for port in "${PORT_LIST[@]}"; do
        if [[ $port == *-* ]]; then
            start_port=$(echo $port | cut -d'-' -f1)
            end_port=$(echo $port | cut -d'-' -f2)
            (ufw status | grep -q "$start_port:$end_port") && echo "$start_port-$end_port"
        else
            (ufw status | grep -q "$port") && echo "$port"
        fi
    done
}

delete_ports() {
    echo "当前 UFW 规则列表："
    ufw status numbered

    echo "请选择删除方式："
    echo "1) 按规则编号删除"
    echo "2) 按端口号删除"
    read -rp "请输入选项（1 或 2）: " choice

    if [[ $choice -eq 1 ]]; then
        read -rp "请输入要删除的规则编号（逗号分隔，如 1,2）: " rule_numbers

        if ! [[ $rule_numbers =~ ^([0-9]+)(,[0-9]+)*$ ]]; then
            echo "错误：输入格式无效，请输入逗号分隔的规则编号。" >&2
            exit 1
        fi

        IFS=',' read -ra RULE_NUMBERS <<< "$rule_numbers"
        for rule_number in "${RULE_NUMBERS[@]}"; do
            ufw delete "$rule_number" || echo "删除规则编号 $rule_number 失败"
        done

        echo "所选规则已删除。"

    elif [[ $choice -eq 2 ]]; then
        read -rp "请输入要删除的端口（如 80,443,2053 或范围 400-500）: " ports

        if ! [[ $ports =~ ^([0-9]+|[0-9]+-[0-9]+)(,([0-9]+|[0-9]+-[0-9]+))*$ ]]; then
            echo "错误：输入格式无效，请输入逗号分隔的端口号或范围（如 80,443,2053 或 400-500）。" >&2
            exit 1
        fi

        IFS=',' read -ra PORT_LIST <<< "$ports"
        for port in "${PORT_LIST[@]}"; do
            if [[ $port == *-* ]]; then
                start_port=$(echo $port | cut -d'-' -f1)
                end_port=$(echo $port | cut -d'-' -f2)
                ufw delete allow $start_port:$end_port/tcp
                ufw delete allow $start_port:$end_port/udp
            else
                ufw delete allow "$port"
            fi
        done

        echo "已删除以下端口规则："
        for port in "${PORT_LIST[@]}"; do
            if [[ $port == *-* ]]; then
                start_port=$(echo $port | cut -d'-' -f1)
                end_port=$(echo $port | cut -d'-' -f2)
                (ufw status | grep -q "$start_port:$end_port") || echo "$start_port-$end_port"
            else
                (ufw status | grep -q "$port") || echo "$port"
            fi
        done
    else
        echo "${red}错误：${plain}无效选项，请输入 1 或 2。" >&2
        exit 1
    fi
}

update_all_geofiles() {
    local failed=0
    update_geofiles "main" || failed=1
    update_geofiles "IR" || failed=1
    update_geofiles "RU" || failed=1
    return $failed
}

update_geofiles() {
    case "${1}" in
        "main")
            dat_files=(geoip geosite)
            dat_source="Loyalsoldier/v2ray-rules-dat"
            ;;
        "IR")
            dat_files=(geoip_IR geosite_IR)
            dat_source="FDeghy/Iran-v2ray-rules"
            ;;
        "RU")
            dat_files=(geoip_RU geosite_RU)
            dat_source="runetfreedom/russia-v2ray-rules-dat"
            ;;
        *)
            echo -e "${red}update_geofiles: 未知数据集 '${1}'${plain}"
            return 1
            ;;
    esac
    local failed=0 http_code
    for dat in "${dat_files[@]}"; do
        remote_file="${dat%%_*}"
        local dest="${xui_folder}/bin/${dat}.dat"
        local temp_file="${dest}.tmp.$$"
        rm -f "$temp_file"
        http_code=$(curl -sSfLRo "$temp_file" -z "$dest" -w '%{http_code}' \
            https://github.com/${dat_source}/releases/latest/download/${remote_file}.dat)
        if [[ $? -ne 0 ]]; then
            echo -e "${red}${dat}.dat：下载失败${plain}"
            rm -f "$temp_file"
            failed=1
        elif [[ "$http_code" == "304" ]]; then
            echo -e "${dat}.dat：已是最新版本"
            rm -f "$temp_file"
        elif [[ ! -s "$temp_file" ]]; then
            echo -e "${red}${dat}.dat：下载的文件为空${plain}"
            rm -f "$temp_file"
            failed=1
        else
            mv -f "$temp_file" "$dest"
            if [[ $? -ne 0 ]]; then
                echo -e "${red}${dat}.dat：安装失败${plain}"
                rm -f "$temp_file"
                failed=1
            else
                echo -e "${green}${dat}.dat：已更新${plain}"
                geo_updated=1
            fi
        fi
    done
    return $failed
}

run_geo_update() {
    local name="$1"
    shift
    geo_updated=0
    "$@"
    if [[ $? -ne 0 ]]; then
        echo -e "${red}部分 ${name} 更新失败，请查看上方错误提示。${plain}"
    elif [[ $geo_updated -eq 1 ]]; then
        echo -e "${green}${name} 更新成功！${plain}"
        restart
    else
        echo -e "${green}${name} 均已是最新版本，无需重启面板。${plain}"
    fi
}

update_geo() {
    echo -e "${green}\t1.${plain} Loyalsoldier 主规则库 (geoip.dat, geosite.dat)"
    echo -e "${green}\t2.${plain} FDeghy 伊朗规则库 (geoip_IR.dat, geosite_IR.dat)"
    echo -e "${green}\t3.${plain} runetfreedom 俄罗斯规则库 (geoip_RU.dat, geosite_RU.dat)"
    echo -e "${green}\t4.${plain} 更新全部规则库"
    echo -e "${green}\t0.${plain} 返回主菜单"
    read -rp "请选择选项: " choice

    case "$choice" in
        0)
            show_menu
            ;;
        1)
            run_geo_update "Loyalsoldier 规则文件" update_geofiles "main"
            ;;
        2)
            run_geo_update "FDeghy 规则文件" update_geofiles "IR"
            ;;
        3)
            run_geo_update "runetfreedom 规则文件" update_geofiles "RU"
            ;;
        4)
            run_geo_update "全部 Geo 规则文件" update_all_geofiles
            ;;
        *)
            echo -e "${red}无效选项，请输入有效数字。${plain}\n"
            update_geo
            ;;
    esac

    before_show_menu
}

install_acme() {
    local acme="$HOME/.acme.sh/acme.sh"
    local log="/tmp/acme-install.log"
    local ok=0

    if [[ -x "$acme" ]]; then
        LOGI "acme.sh 已安装。"
        return 0
    fi

    LOGI "正在安装 acme.sh（日志：${log}）..."
    : > "$log"

    if curl -fsSL --max-time 60 https://get.acme.sh -o /tmp/get-acme.sh 2>> "$log"; then
        sh /tmp/get-acme.sh >> "$log" 2>&1 && [[ -x "$acme" ]] && ok=1
        rm -f /tmp/get-acme.sh
    fi
    if [[ $ok -ne 1 ]]; then
        LOGW "官方源不可达，改用 GitHub 源码包安装 acme.sh..."
        if curl -fsSL --max-time 180 https://github.com/acmesh-official/acme.sh/archive/master.tar.gz -o /tmp/acme-master.tar.gz 2>> "$log"; then
            rm -rf /tmp/acme.sh-master
            tar xzf /tmp/acme-master.tar.gz -C /tmp >> "$log" 2>&1
            if [[ -d /tmp/acme.sh-master ]]; then
                (cd /tmp/acme.sh-master && ./acme.sh --install --home "$HOME/.acme.sh" >> "$log" 2>&1) && [[ -x "$acme" ]] && ok=1
            fi
            rm -rf /tmp/acme-master.tar.gz /tmp/acme.sh-master
        fi
    fi
    if [[ $ok -ne 1 ]] && command -v git > /dev/null 2>&1; then
        LOGW "改用 git clone 安装 acme.sh..."
        rm -rf /tmp/acme-git
        if git clone --depth=1 https://github.com/acmesh-official/acme.sh.git /tmp/acme-git >> "$log" 2>&1; then
            (cd /tmp/acme-git && ./acme.sh --install --home "$HOME/.acme.sh" >> "$log" 2>&1) && [[ -x "$acme" ]] && ok=1
            rm -rf /tmp/acme-git
        fi
    fi

    if [[ $ok -ne 1 ]]; then
        LOGE "acme.sh 安装失败，请查看 ${log}。"
        return 1
    fi
    LOGI "acme.sh 安装成功。"
    return 0
}

ssl_cert_issue_main() {
    echo -e "${green}\t1.${plain} 申请域名 SSL 证书"
    echo -e "${green}\t2.${plain} 吊销并删除证书"
    echo -e "${green}\t3.${plain} 强制续期证书"
    echo -e "${green}\t4.${plain} 查看已有域名证书"
    echo -e "${green}\t5.${plain} 为面板设置证书路径"
    echo -e "${green}\t6.${plain} 申请 IP SSL 证书（免域名 6 天短期证书，自动续期）"
    echo -e "${green}\t0.${plain} 返回主菜单"

    read -rp "请选择选项: " choice
    case "$choice" in
        0)
            show_menu
            ;;
        1)
            ssl_cert_issue
            ssl_cert_issue_main
            ;;
        2)
            local domains=$(find /root/cert/ -mindepth 1 -maxdepth 1 -type d -exec basename {} \; 2> /dev/null)
            if [ -z "$domains" ]; then
                echo "未找到可吊销的证书。"
            else
                echo "已有证书目录："
                echo "$domains"
                read -rp "请输入要吊销并删除的域名（或 ip）: " domain
                if echo "$domains" | grep -qw "$domain"; then
                    local acme_ids="${domain}"
                    if [[ "${domain}" == "ip" && -f /root/cert/ip/.xui-ip-ssl/current/config ]]; then
                        if ! ip_ssl_revoke_managed /root/cert/ip; then
                            LOGE "无法移除托管的 IP 证书。"
                            return 1
                        fi
                        acme_ids=''
                    elif [[ "${domain}" == "ip" ]]; then
                        acme_ids=$(~/.acme.sh/acme.sh --list 2> /dev/null | awk 'NR>1 {print $1}' | grep -E '^([0-9]{1,3}\.){3}[0-9]{1,3}$|:')
                    fi
                    for id in ${acme_ids}; do
                        ~/.acme.sh/acme.sh --revoke -d "${id}" 2> /dev/null
                        ~/.acme.sh/acme.sh --remove -d "${id}" 2> /dev/null
                        rm -rf ~/.acme.sh/"${id}" ~/.acme.sh/"${id}_ecc"
                    done
                    if [[ "${domain}" != "ip" || ! -d /root/cert/ip/.xui-ip-ssl ]]; then
                        rm -rf "/root/cert/${domain}"
                    fi
                    LOGI "已吊销并删除证书：${domain}"

                    local existing_cert=$(${xui_folder}/x-ui setting -getCert true | grep 'cert:' | awk -F': ' '{print $2}' | tr -d '[:space:]')
                    if [[ "${existing_cert}" == "/root/cert/${domain}/"* ]]; then
                        ${xui_folder}/x-ui cert -reset
                        LOGI "已清除面板中对 ${domain} 的证书配置，正在重启面板。"
                        restart
                    fi
                else
                    echo "输入的域名不在列表中。"
                fi
            fi
            ssl_cert_issue_main
            ;;
        3)
            local domains=$(find /root/cert/ -mindepth 1 -maxdepth 1 -type d -exec basename {} \; 2> /dev/null)
            if [ -z "$domains" ]; then
                echo "未找到可续期的证书。"
            else
                echo "已有证书目录："
                echo "$domains"
                read -rp "请输入要强制续期的域名（或 ip）: " domain
                if echo "$domains" | grep -qw "$domain"; then
                    if [[ "$domain" == ip && -f /root/cert/ip/.xui-ip-ssl/current/config ]]; then
                        if ip_ssl_scheduled /root/cert/ip renew-force; then
                            LOGI "IP 证书续期成功。"
                        else
                            LOGE "IP 证书续期失败。"
                        fi
                    else
                        ~/.acme.sh/acme.sh --renew -d ${domain} --force
                        LOGI "已强制续期域名证书：$domain"
                    fi
                else
                    echo "输入的域名不在列表中。"
                fi
            fi
            ssl_cert_issue_main
            ;;
        4)
            local domains=$(find /root/cert/ -mindepth 1 -maxdepth 1 -type d -exec basename {} \; 2> /dev/null)
            if [ -z "$domains" ]; then
                echo "/root/cert 目录下未找到证书。"
            else
                echo "已有证书列表及路径："
                for domain in $domains; do
                    local cert_path="/root/cert/${domain}/fullchain.pem"
                    local key_path="/root/cert/${domain}/privkey.pem"
                    if [[ -f "${cert_path}" && -f "${key_path}" ]]; then
                        echo -e "域名/标识: ${domain}"
                        echo -e "\t证书公钥路径: ${cert_path}"
                        echo -e "\t证书私钥路径: ${key_path}"
                    else
                        echo -e "域名/标识: ${domain} - 缺少证书或私钥文件。"
                    fi
                done
            fi
            local panel_cert=$(${xui_folder}/x-ui setting -getCert true | grep 'cert:' | awk -F': ' '{print $2}' | tr -d '[:space:]')
            if [[ -n "${panel_cert}" && "${panel_cert}" != /root/cert/* ]]; then
                echo -e "面板当前证书（自定义路径）: ${panel_cert}"
                if [[ -f "${panel_cert}" ]] && command -v openssl > /dev/null 2>&1; then
                    local panel_sans=$(openssl x509 -in "${panel_cert}" -noout -ext subjectAltName 2> /dev/null \
                        | grep -Eo 'DNS:[^,[:space:]]+' | cut -d: -f2 | tr '\n' ' ')
                    [[ -n "${panel_sans}" ]] && echo -e "\t覆盖域名: ${panel_sans}"
                fi
            fi
            ssl_cert_issue_main
            ;;
        5)
            echo -e "${green}\t1.${plain} 从 /root/cert 目录中选择已有证书"
            echo -e "${green}\t2.${plain} 手动输入自定义证书路径（如 certbot、/etc/letsencrypt/...）"
            read -rp "请选择选项: " pathChoice
            if [[ "$pathChoice" == "2" ]]; then
                read -rp "请输入证书公钥路径 (fullchain): " webCertFile
                read -rp "请输入证书私钥路径 (privkey): " webKeyFile
                if [[ -f "${webCertFile}" && -f "${webKeyFile}" ]]; then
                    ${xui_folder}/x-ui cert -webCert "$webCertFile" -webCertKey "$webKeyFile"
                    echo "已为面板设置证书路径："
                    echo "  - 证书公钥: $webCertFile"
                    echo "  - 证书私钥: $webKeyFile"
                    restart
                else
                    echo "未找到指定的证书或私钥文件。"
                fi
                ssl_cert_issue_main
                return
            fi
            local domains=$(find /root/cert/ -mindepth 1 -maxdepth 1 -type d -exec basename {} \; 2> /dev/null)
            if [ -z "$domains" ]; then
                echo "未找到可用证书。"
            else
                echo "可用证书目录："
                echo "$domains"
                read -rp "请选择要配置到面板的域名（或 ip）: " domain

                if echo "$domains" | grep -qw "$domain"; then
                    local webCertFile="/root/cert/${domain}/fullchain.pem"
                    local webKeyFile="/root/cert/${domain}/privkey.pem"

                    if [[ -f "${webCertFile}" && -f "${webKeyFile}" ]]; then
                        ${xui_folder}/x-ui cert -webCert "$webCertFile" -webCertKey "$webKeyFile"
                        echo "已为面板配置证书：$domain"
                        echo "  - 证书公钥: $webCertFile"
                        echo "  - 证书私钥: $webKeyFile"
                        if command -v ~/.acme.sh/acme.sh &> /dev/null && ~/.acme.sh/acme.sh --list 2> /dev/null | awk '{print $1}' | grep -Fxq "${domain}"; then
                            ~/.acme.sh/acme.sh --installcert --force -d "${domain}" \
                                --key-file "${webKeyFile}" \
                                --fullchain-file "${webCertFile}" \
                                --reloadcmd "x-ui restart" 2>&1 || true
                            echo "已为 ${domain} 注册 acme.sh 自动续期重载钩子。"
                        fi
                        restart
                    else
                        echo "未找到 ${domain} 对应的证书或私钥文件。"
                    fi
                else
                    echo "输入的域名不在列表中。"
                fi
            fi
            ssl_cert_issue_main
            ;;
        6)
            echo -e "${yellow}Let's Encrypt 服务器 IP SSL 证书${plain}"
            echo -e "此功能将为服务器公网 IP 签发 Let's Encrypt 短期免费证书。"
            echo -e "${yellow}证书有效期约 6 天，已配置定时任务自动续期。${plain}"
            echo -e "${yellow}请确保服务器 80 端口已放行并可从公网访问。${plain}"
            confirm "是否继续申请？" "y"
            if [[ $? == 0 ]]; then
                ssl_cert_issue_for_ip
            fi
            ssl_cert_issue_main
            ;;

        *)
            echo -e "${red}无效选项，请输入有效数字。${plain}\n"
            ssl_cert_issue_main
            ;;
    esac
}

ssl_cert_issue_for_ip() {
    local certPath="${1:-/root/cert/ip}"
    LOGI "开始为服务器 IP 自动申请 SSL 证书..."
    LOGI "使用 Let's Encrypt 短期证书模式（有效期约 6 天，自动续期）"

    local existing_webBasePath=$(${xui_folder}/x-ui setting -show true | grep -Eo 'webBasePath: .+' | awk '{print $2}')
    local existing_port=$(${xui_folder}/x-ui setting -show true | grep -Eo 'port: .+' | awk '{print $2}')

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
        if [[ "${http_code}" == "200" ]] && ip_ssl_ipv4 "$ip_result"; then
            server_ip="${ip_result}"
            break
        fi
    done

    if [[ -n "$server_ip" ]]; then
        LOGI "检测到本机公网 IPv4：${server_ip}"
        if ! confirm "确认 ${server_ip} 为本机公网 IPv4 地址？" "y"; then
            server_ip=""
        fi
    else
        LOGI "未能自动检测到本机公网 IPv4 地址。"
    fi

    while [[ -z "$server_ip" ]]; do
        read -rp "请手动输入本机公网 IPv4 地址: " server_ip
        server_ip="${server_ip// /}"
        if ! ip_ssl_ipv4 "$server_ip"; then
            LOGE "无效的 IPv4 地址，请重新输入。"
            server_ip=""
        fi
    done

    LOGI "准备为服务器 IP 签发证书：${server_ip}"

    local ipv6_addr
    ipv6_addr=$(ip_ssl_select_ipv6 1) || return 1

    if ! command -v ~/.acme.sh/acme.sh &> /dev/null; then
        LOGI "未找到 acme.sh，正在安装..."
        install_acme
        if [ $? -ne 0 ]; then
            LOGE "acme.sh 安装失败"
            return 1
        fi
    fi

    case "${release}" in
        ubuntu | debian | armbian)
            apt-get update > /dev/null 2>&1 && apt-get install socat -y > /dev/null 2>&1
            ;;
        fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol)
            dnf makecache -y > /dev/null 2>&1 && dnf -y install socat > /dev/null 2>&1
            ;;
        centos)
            if [[ "${VERSION_ID}" =~ ^7 ]]; then
                yum makecache -y > /dev/null 2>&1 && yum -y install socat > /dev/null 2>&1
            else
                dnf makecache -y > /dev/null 2>&1 && dnf -y install socat > /dev/null 2>&1
            fi
            ;;
        arch | manjaro | parch)
            pacman -Sy --noconfirm socat > /dev/null 2>&1
            ;;
        opensuse-tumbleweed | opensuse-leap)
            zypper refresh > /dev/null 2>&1 && zypper -q install -y socat > /dev/null 2>&1
            ;;
        alpine)
            apk add socat curl openssl flock dcron > /dev/null 2>&1
            ;;
        *)
            LOGW "当前系统不支持自动安装 socat，请确保已手动安装"
            ;;
    esac

    local WebPort=""
    read -rp "ACME HTTP-01 监听端口（直接回车默认 80）: " WebPort
    WebPort="${WebPort:-80}"
    if ! [[ "${WebPort}" =~ ^[0-9]+$ ]] || ((WebPort < 1 || WebPort > 65535)); then
        LOGE "端口无效，已回退至默认 80 端口。"
        WebPort=80
    fi
    LOGI "将使用 ${WebPort} 端口为 ${server_ip} 签发证书"
    if [[ "${WebPort}" -ne 80 ]]; then
        LOGI "提醒：Let's Encrypt 仍访问外部 80 端口，请确保外部 80 已转发至 ${WebPort}。"
    fi

    while true; do
        if is_port_in_use "${WebPort}"; then
            LOGI "端口 ${WebPort} 当前已被占用。"

            local alt_port=""
            read -rp "请输入其他空闲监听端口（直接回车放弃申请）: " alt_port
            alt_port="${alt_port// /}"
            if [[ -z "${alt_port}" ]]; then
                LOGE "端口 ${WebPort} 被占用，无法继续申请。"
                return 1
            fi
            if ! [[ "${alt_port}" =~ ^[0-9]+$ ]] || ((alt_port < 1 || alt_port > 65535)); then
                LOGE "端口无效。"
                return 1
            fi
            WebPort="${alt_port}"
            continue
        else
            LOGI "端口 ${WebPort} 空闲，准备开始验证。"
            break
        fi
    done

    local reloadCmd="systemctl restart x-ui 2>/dev/null || rc-service x-ui restart 2>/dev/null"

    ip_ssl_enable_openrc_cron "$release" || return 1
    if ! ip_ssl_issue_and_install "$HOME/.acme.sh/acme.sh" "$server_ip" "$ipv6_addr" "$WebPort" "$certPath" "$reloadCmd"; then
        return 1
    fi
    LOGI "证书文件安装并校验成功！"
    ~/.acme.sh/acme.sh --upgrade --auto-upgrade > /dev/null 2>&1

    local webCertFile="${certPath}/fullchain.pem"
    local webKeyFile="${certPath}/privkey.pem"

    read -rp "是否立即将该证书配置给面板使用？(y/n) [默认 y]: " setPanel
    setPanel="${setPanel:-y}"
    if [[ "$setPanel" == "y" || "$setPanel" == "Y" ]]; then
        if [[ -f "$webCertFile" && -f "$webKeyFile" ]]; then
            ${xui_folder}/x-ui cert -webCert "$webCertFile" -webCertKey "$webKeyFile"
            LOGI "已为面板应用 IP 证书：$server_ip"
            LOGI "  - 证书公钥: $webCertFile"
            LOGI "  - 证书私钥: $webKeyFile"
            LOGI "  - 有效期: 约 6 天（已自动配置定时续期）"
            echo -e "${green}面板访问地址: https://${server_ip}:${existing_port}${existing_webBasePath}${plain}"
            if [[ -n "$ipv6_addr" ]]; then
                echo -e "${green}IPv6 访问地址: https://[${ipv6_addr}]:${existing_port}${existing_webBasePath}${plain}"
            fi
            LOGI "正在重启面板以应用 SSL 证书..."
            restart
        else
            LOGE "错误：未找到 ${server_ip} 的证书或私钥文件。"
            return 1
        fi
    else
        LOGI "已跳过为面板写入证书路径。"
    fi

    return 0
}

ssl_cert_issue() {
    local existing_webBasePath=$(${xui_folder}/x-ui setting -show true | grep -Eo 'webBasePath: .+' | awk '{print $2}')
    local existing_port=$(${xui_folder}/x-ui setting -show true | grep -Eo 'port: .+' | awk '{print $2}')
    if ! command -v ~/.acme.sh/acme.sh &> /dev/null; then
        echo "未检测到 acme.sh，正在自动安装..."
        install_acme
        if [ $? -ne 0 ]; then
            LOGE "安装 acme.sh 失败，请检查日志"
            exit 1
        fi
    fi

    case "${release}" in
        ubuntu | debian | armbian)
            apt-get update > /dev/null 2>&1 && apt-get install socat -y > /dev/null 2>&1
            ;;
        fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol)
            dnf makecache -y > /dev/null 2>&1 && dnf -y install socat > /dev/null 2>&1
            ;;
        centos)
            if [[ "${VERSION_ID}" =~ ^7 ]]; then
                yum makecache -y > /dev/null 2>&1 && yum -y install socat > /dev/null 2>&1
            else
                dnf makecache -y > /dev/null 2>&1 && dnf -y install socat > /dev/null 2>&1
            fi
            ;;
        arch | manjaro | parch)
            pacman -Sy --noconfirm socat > /dev/null 2>&1
            ;;
        opensuse-tumbleweed | opensuse-leap)
            zypper refresh > /dev/null 2>&1 && zypper -q install -y socat > /dev/null 2>&1
            ;;
        alpine)
            apk add socat curl openssl > /dev/null 2>&1
            ;;
        *)
            LOGW "当前系统不支持自动安装 socat"
            ;;
    esac
    if [ $? -ne 0 ]; then
        LOGE "安装 socat 失败，请检查日志"
        exit 1
    else
        LOGI "socat 依赖就绪..."
    fi

    local domain=""
    while true; do
        read -rp "请输入您的域名: " domain
        domain="${domain// /}"

        if [[ -z "$domain" ]]; then
            LOGE "域名不能为空，请重新输入。"
            continue
        fi

        if ! is_domain "$domain"; then
            LOGE "域名格式无效：${domain}，请输入正确的域名。"
            continue
        fi

        break
    done
    LOGD "您的域名为：${domain}，正在检查证书状态..."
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
            LOGI "检测到 ${domain} 已有有效证书，将直接复用。"
            [[ -n "${certInfo}" ]] && LOGI "${certInfo}"
        else
            LOGW "检测到 ${domain} 残留不完整的 acme.sh 状态，正在清理并重新申请。"
            rm -rf ~/.acme.sh/${domain} ~/.acme.sh/${domain}_ecc
        fi
    fi
    if [[ ${cert_exists} -eq 0 ]]; then
        LOGI "域名检查通过，准备签发证书..."
    fi

    certPath="/root/cert/${domain}"
    rm -rf "$certPath"
    mkdir -p "$certPath"

    local WebPort=80
    read -rp "请输入用于 HTTP-01 验证的端口（直接回车默认 80）: " WebPort
    if [[ -z ${WebPort} ]]; then
        WebPort=80
    elif [[ ! ${WebPort} =~ ^[1-9][0-9]*$ || ${WebPort} -gt 65535 ]]; then
        LOGE "输入的端口 ${WebPort} 无效，将使用默认 80 端口。"
        WebPort=80
    fi
    LOGI "将使用端口 ${WebPort} 签发证书，请确保该端口已放行且未被占用。"

    if [[ ${cert_exists} -eq 0 ]]; then
        local listen_args=()
        local listen_flag
        listen_flag="$(acme_listen_flag)"
        [[ -n "$listen_flag" ]] && listen_args+=("$listen_flag")

        if ! acme_issue_domain_with_fallback "${domain}" -d "${domain}" "${listen_args[@]}" --standalone --httpport "${WebPort}" --force; then
            LOGE "证书签发失败，请检查 DNS 解析和日志。"
            rm -rf ~/.acme.sh/${domain} ~/.acme.sh/${domain}_ecc
            exit 1
        else
            LOGI "证书签发成功，正在安装证书..."
        fi
    else
        LOGI "使用已有证书，正在安装..."
    fi

    reloadCmd="x-ui restart"

    LOGI "默认续期重载命令 (--reloadcmd) 为：${yellow}x-ui restart"
    read -rp "是否修改续期重载命令？[y/N]: " setReloadcmd
    if [[ "$setReloadcmd" == "y" || "$setReloadcmd" == "Y" ]]; then
        echo -e "\n${green}\t1.${plain} 预设：systemctl reload nginx ; x-ui restart"
        echo -e "${green}\t2.${plain} 自定义输入命令"
        echo -e "${green}\t0.${plain} 保持默认重载命令"
        read -rp "请选择选项: " choice
        case "$choice" in
            1)
                LOGI "重载命令已设为：systemctl reload nginx ; x-ui restart"
                reloadCmd="systemctl reload nginx ; x-ui restart"
                ;;
            2)
                LOGD "建议将 x-ui restart 放在命令末尾"
                read -rp "请输入自定义 reloadcmd（如 systemctl reload nginx ; x-ui restart）: " reloadCmd
                LOGI "您的 reloadcmd 为：${reloadCmd}"
                ;;
            *)
                LOGI "保持默认 reloadcmd"
                ;;
        esac
    fi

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
        LOGI "证书安装成功，正在开启自动续期..."
    else
        LOGE "证书安装失败，已退出。"
        if [[ ${cert_exists} -eq 0 ]]; then
            rm -rf ~/.acme.sh/${domain} ~/.acme.sh/${domain}_ecc
        fi
        exit 1
    fi

    ~/.acme.sh/acme.sh --upgrade --auto-upgrade
    if [ $? -ne 0 ]; then
        LOGE "自动续期设置失败，证书详情："
        ls -lah "$certPath"/* 2> /dev/null
        chmod 600 $certPath/privkey.pem
        chmod 644 $certPath/fullchain.pem
        exit 1
    else
        LOGI "自动续期已开启，证书详情："
        ls -lah "$certPath"/* 2> /dev/null
        chmod 600 $certPath/privkey.pem
        chmod 644 $certPath/fullchain.pem
    fi

    read -rp "是否立即将该证书配置给面板使用？(y/n) [默认 y]: " setPanel
    setPanel="${setPanel:-y}"
    if [[ "$setPanel" == "y" || "$setPanel" == "Y" ]]; then
        local webCertFile="/root/cert/${domain}/fullchain.pem"
        local webKeyFile="/root/cert/${domain}/privkey.pem"

        if [[ -f "$webCertFile" && -f "$webKeyFile" ]]; then
            ${xui_folder}/x-ui cert -webCert "$webCertFile" -webCertKey "$webKeyFile"
            LOGI "已为面板配置域名证书：$domain"
            LOGI "  - 证书公钥: $webCertFile"
            LOGI "  - 证书私钥: $webKeyFile"
            echo -e "${green}面板访问地址: https://${domain}:${existing_port}${existing_webBasePath}${plain}"
            restart
        else
            LOGE "错误：未找到域名 $domain 的证书或私钥文件。"
        fi
    else
        LOGI "已跳过为面板写入证书路径。"
    fi
}

ssl_cert_issue_CF() {
    local existing_webBasePath=$(${xui_folder}/x-ui setting -show true | grep -Eo 'webBasePath: .+' | awk '{print $2}')
    local existing_port=$(${xui_folder}/x-ui setting -show true | grep -Eo 'port: .+' | awk '{print $2}')
    LOGI "****** Cloudflare DNS 泛域名证书申请说明 ******"
    LOGI "请提前准备以下信息："
    LOGI "1. Cloudflare API Token（推荐，拥有 Zone:DNS:Edit 权限）或 Global API Key + 注册邮箱。"
    LOGI "2. 需要签发泛域名证书的主域名。"
    LOGI "3. 签发完成后可直接一键配置为面板 HTTPS 证书。"
    LOGI "4. 证书将自动接入 acme.sh 定时续期。"

    confirm "确认已准备好以上信息并继续？" "y"

    if [ $? -eq 0 ]; then
        if ! command -v ~/.acme.sh/acme.sh &> /dev/null; then
            echo "未检测到 acme.sh，正在安装..."
            install_acme
            if [ $? -ne 0 ]; then
                LOGE "安装 acme.sh 失败，请检查日志。"
                exit 1
            fi
        fi

        CF_Domain=""

        LOGD "请输入域名："
        read -rp "请输入主域名（如 example.com）: " CF_Domain
        LOGD "已设置域名：${CF_Domain}"

        CF_KeyType=""
        read -rp "使用 Cloudflare API Token (t) 还是 Global API Key (g)？[默认 t]: " CF_KeyType
        CF_KeyType=${CF_KeyType:-t}

        if [[ "$CF_KeyType" == "g" || "$CF_KeyType" == "G" ]]; then
            CF_GlobalKey=""
            CF_AccountEmail=""
            LOGD "请输入 Global API Key："
            read -rp "Global API Key: " CF_GlobalKey
            LOGD "请输入 Cloudflare 注册邮箱："
            read -rp "注册邮箱: " CF_AccountEmail
            export CF_Key="${CF_GlobalKey}"
            export CF_Email="${CF_AccountEmail}"
        else
            CF_ApiToken=""
            LOGD "请输入 Cloudflare API Token："
            read -rp "API Token: " CF_ApiToken
            export CF_Token="${CF_ApiToken}"
        fi

        if [[ -n "${CF_AccountEmail:-}" && -z "${XUI_ACME_EMAIL:-}" ]]; then
            XUI_ACME_EMAIL="${CF_AccountEmail}"
        fi

        if ! acme_issue_domain_with_fallback "${CF_Domain}" --dns dns_cf -d "${CF_Domain}" -d "*.${CF_Domain}" --log --force; then
            LOGE "证书签发失败，已退出..."
            exit 1
        else
            LOGI "证书签发成功，正在安装..."
        fi

        certPath="/root/cert/${CF_Domain}"
        if [ -d "$certPath" ]; then
            rm -rf ${certPath}
        fi

        mkdir -p ${certPath}
        if [ $? -ne 0 ]; then
            LOGE "创建证书目录失败：${certPath}"
            exit 1
        fi

        reloadCmd="x-ui restart"

        LOGI "默认续期重载命令 (--reloadcmd) 为：${yellow}x-ui restart"
        read -rp "是否修改续期重载命令？[y/N]: " setReloadcmd
        if [[ "$setReloadcmd" == "y" || "$setReloadcmd" == "Y" ]]; then
            echo -e "\n${green}\t1.${plain} 预设：systemctl reload nginx ; x-ui restart"
            echo -e "${green}\t2.${plain} 自定义输入命令"
            echo -e "${green}\t0.${plain} 保持默认重载命令"
            read -rp "请选择选项: " choice
            case "$choice" in
                1)
                    LOGI "重载命令已设为：systemctl reload nginx ; x-ui restart"
                    reloadCmd="systemctl reload nginx ; x-ui restart"
                    ;;
                2)
                    LOGD "建议将 x-ui restart 放在命令末尾"
                    read -rp "请输入自定义 reloadcmd（如 systemctl reload nginx ; x-ui restart）: " reloadCmd
                    LOGI "您的 reloadcmd 为：${reloadCmd}"
                    ;;
                *)
                    LOGI "保持默认 reloadcmd"
                    ;;
            esac
        fi
        ~/.acme.sh/acme.sh --installcert --force -d ${CF_Domain} -d *.${CF_Domain} \
            --key-file ${certPath}/privkey.pem \
            --fullchain-file ${certPath}/fullchain.pem --reloadcmd "${reloadCmd}"

        if [ $? -ne 0 ]; then
            LOGE "证书安装失败，已退出..."
            exit 1
        else
            LOGI "证书安装成功，正在开启自动续期..."
        fi

        ~/.acme.sh/acme.sh --upgrade --auto-upgrade
        if [ $? -ne 0 ]; then
            LOGE "开启自动续期失败，已退出..."
            exit 1
        else
            LOGI "证书已安装并开启自动续期，证书详情如下："
            ls -lah ${certPath}/*
            chmod 600 ${certPath}/privkey.pem
            chmod 644 ${certPath}/fullchain.pem
        fi

        read -rp "是否立即将该证书配置给面板使用？(y/n) [默认 y]: " setPanel
        setPanel="${setPanel:-y}"
        if [[ "$setPanel" == "y" || "$setPanel" == "Y" ]]; then
            local webCertFile="${certPath}/fullchain.pem"
            local webKeyFile="${certPath}/privkey.pem"

            if [[ -f "$webCertFile" && -f "$webKeyFile" ]]; then
                ${xui_folder}/x-ui cert -webCert "$webCertFile" -webCertKey "$webKeyFile"
                LOGI "已为面板配置域名证书：$CF_Domain"
                LOGI "  - 证书公钥: $webCertFile"
                LOGI "  - 证书私钥: $webKeyFile"
                echo -e "${green}面板访问地址: https://${CF_Domain}:${existing_port}${existing_webBasePath}${plain}"
                restart
            else
                LOGE "错误：未找到域名 $CF_Domain 的证书或私钥文件。"
            fi
        else
            LOGI "已跳过为面板写入证书路径。"
        fi
    else
        show_menu
    fi
}

run_speedtest() {
    if ! command -v speedtest &> /dev/null; then
        if command -v snap &> /dev/null; then
            echo "正在通过 snap 安装 Speedtest..."
            snap install speedtest
        else
            local pkg_manager=""
            local speedtest_install_script=""

            if command -v dnf &> /dev/null; then
                pkg_manager="dnf"
                speedtest_install_script="https://packagecloud.io/install/repositories/ookla/speedtest-cli/script.rpm.sh"
            elif command -v yum &> /dev/null; then
                pkg_manager="yum"
                speedtest_install_script="https://packagecloud.io/install/repositories/ookla/speedtest-cli/script.rpm.sh"
            elif command -v apt-get &> /dev/null; then
                pkg_manager="apt-get"
                speedtest_install_script="https://packagecloud.io/install/repositories/ookla/speedtest-cli/script.deb.sh"
            elif command -v apt &> /dev/null; then
                pkg_manager="apt"
                speedtest_install_script="https://packagecloud.io/install/repositories/ookla/speedtest-cli/script.deb.sh"
            fi

            if [[ -z $pkg_manager ]]; then
                echo "错误：未找到可用的包管理器，请手动安装 Speedtest。"
                return 1
            else
                echo "正在通过 $pkg_manager 安装 Speedtest..."
                curl -s $speedtest_install_script | bash
                $pkg_manager install -y speedtest
            fi
        fi
    fi

    speedtest
}

run_librespeed() {
    local nc=$'\033[0m'
    local ls_user="librespeed"
    local ls_bin="/usr/local/bin/librespeed-cli"
    local action launch=0

    if [ "$(id -u)" -ne 0 ]; then
        echo -e "${red}请使用 root 权限运行（需要安装与创建运行用户）。${nc}"
        return 1
    fi

    echo -e "${yellow}请选择操作：\n1) 运行测速\n2) 安装/更新 LibreSpeed\n3) 卸载 LibreSpeed${nc}"
    read -rp "请输入选项 [1-3]: " action

    case "$action" in
        1)
            if [ -x "$ls_bin" ]; then
                launch=1
            else
                echo -e "${red}尚未安装 LibreSpeed！${nc}"
                return 1
            fi
            ;;

        2)
            echo -e "${yellow}正在安装/更新 LibreSpeed...${nc}"
            (
                set -euo pipefail

                for dep in curl jq tar sha256sum install awk; do
                    command -v "$dep" &>/dev/null || { echo -e "${red}缺少依赖工具：$dep${nc}"; exit 1; }
                done

                local arch
                case "$(uname -m)" in
                    x86_64|amd64)   arch=amd64 ;;
                    aarch64|arm64)  arch=arm64 ;;
                    armv7l|armv8l)  arch=armv7 ;;
                    armv6l)         arch=armv6 ;;
                    i386|i686)      arch=386 ;;
                    *) echo -e "${red}不支持的 CPU 架构：$(uname -m)${nc}"; exit 1 ;;
                esac

                local tmp release_json version asset url sums_url expected actual
                local curl_opts=(--proto '=https' --tlsv1.2 -fsSL)
                tmp=$(mktemp -d)
                trap 'rm -rf "$tmp"' EXIT

                release_json=$(curl "${curl_opts[@]}" "https://api.github.com/repos/librespeed/speedtest-cli/releases/latest")
                version=$(jq -r '.tag_name | ltrimstr("v")' <<<"$release_json")
                asset="librespeed-cli_${version}_linux_${arch}.tar.gz"

                url=$(jq -r --arg n "$asset" '.assets[] | select(.name==$n) | .browser_download_url' <<<"$release_json")
                [ -n "$url" ] || { echo -e "${red}未找到对应的发布包：$asset${nc}"; exit 1; }

                echo -e "${yellow}正在下载 $asset...${nc}"
                curl "${curl_opts[@]}" -o "$tmp/$asset" "$url"

                sums_url=$(jq -r '[.assets[] | select(.name | test("checksum|sha256";"i"))][0].browser_download_url // empty' <<<"$release_json")
                if [ -n "$sums_url" ]; then
                    curl "${curl_opts[@]}" -o "$tmp/checksums" "$sums_url"
                    expected=$(awk -v f="$asset" '$2==f || $2=="*" f {print $1}' "$tmp/checksums")
                else
                    expected=$(jq -r --arg n "$asset" '.assets[] | select(.name==$n) | .digest // empty' <<<"$release_json")
                    expected=${expected#sha256:}
                fi
                [ -n "$expected" ] || { echo -e "${red}未找到校验和，已中止安装。${nc}"; exit 1; }

                actual=$(sha256sum "$tmp/$asset" | awk '{print $1}')
                if [ "$actual" != "$expected" ]; then
                    echo -e "${red}校验和不匹配！\n 期望：$expected\n 实际：$actual${nc}"
                    exit 1
                fi
                echo -e "${green}校验和验证通过。${nc}"

                tar -xzf "$tmp/$asset" -C "$tmp" librespeed-cli
                install -o root -g root -m 0755 "$tmp/librespeed-cli" "$ls_bin"
                rm -f /usr/bin/librespeed-cli
            ) || { echo -e "${red}安装失败。${nc}"; return 1; }
            launch=1
            ;;

        3)
            rm -f "$ls_bin" /usr/bin/librespeed-cli
            id -u "$ls_user" &>/dev/null && userdel "$ls_user"
            echo -e "${green}已卸载 LibreSpeed！${nc}"
            ;;

        *)
            echo -e "${red}无效选项。${nc}"
            return 1
            ;;
    esac

    if [ "$launch" -eq 1 ]; then
        if ! id -u "$ls_user" &>/dev/null; then
            useradd --system --no-create-home --home-dir /nonexistent \
                    --shell "$(command -v nologin || echo /usr/sbin/nologin)" "$ls_user" \
                || { echo -e "${red}无法创建用户 $ls_user${nc}"; return 1; }
        fi
        echo -e "${green}正在启动 LibreSpeed 测速...${nc}"
        runuser -u "$ls_user" -- env -i HOME=/nonexistent PATH=/usr/bin:/bin "$ls_bin"
    fi
}

ip_validation() {
    ipv6_regex="^(([0-9a-fA-F]{1,4}:){7,7}[0-9a-fA-F]{1,4}|([0-9a-fA-F]{1,4}:){1,7}:|([0-9a-fA-F]{1,4}:){1,6}:[0-9a-fA-F]{1,4}|([0-9a-fA-F]{1,4}:){1,5}(:[0-9a-fA-F]{1,4}){1,2}|([0-9a-fA-F]{1,4}:){1,4}(:[0-9a-fA-F]{1,4}){1,3}|([0-9a-fA-F]{1,4}:){1,3}(:[0-9a-fA-F]{1,4}){1,4}|([0-9a-fA-F]{1,4}:){1,2}(:[0-9a-fA-F]{1,4}){1,5}|[0-9a-fA-F]{1,4}:((:[0-9a-fA-F]{1,4}){1,6})|:((:[0-9a-fA-F]{1,4}){1,7}|:)|fe80:(:[0-9a-fA-F]{0,4}){0,4}%[0-9a-zA-Z]{1,}|::(ffff(:0{1,4}){0,1}:){0,1}((25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9])\.){3,3}(25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9])|([0-9a-fA-F]{1,4}:){1,4}:((25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9])\.){3,3}(25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9]))$"
    ipv4_regex="^((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9][0-9]?|0)\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9][0-9]?|0)$"
}

iplimit_main() {
    echo -e "\n${green}\t1.${plain} 安装 Fail2ban 并配置 IP 限制"
    echo -e "${green}\t2.${plain} 修改封禁时长"
    echo -e "${green}\t3.${plain} 解封全部 IP"
    echo -e "${green}\t4.${plain} 查看封禁日志"
    echo -e "${green}\t5.${plain} 手动封禁指定 IP"
    echo -e "${green}\t6.${plain} 手动解封指定 IP"
    echo -e "${green}\t7.${plain} 查看实时日志"
    echo -e "${green}\t8.${plain} 查看 Fail2ban 状态"
    echo -e "${green}\t9.${plain} 重启 Fail2ban"
    echo -e "${green}\t10.${plain} 卸载 Fail2ban 与 IP 限制"
    echo -e "${green}\t0.${plain} 返回主菜单"
    read -rp "请选择选项: " choice
    case "$choice" in
        0)
            show_menu
            ;;
        1)
            echo "注意：IP 限制封禁作用于整台服务器，若多个用户共用同一中转出口，可能会误伤其他客户端。"
            confirm "是否启用 IP 限制并重启面板使其生效？" "n"
            if [[ $? == 0 ]]; then
                install_iplimit
            else
                iplimit_main
            fi
            ;;
        2)
            local preference
            if ! preference=$(read_fail2ban_preference) || [[ "$preference" == "false" ]] || ! iplimit_jail_configured; then
                LOGE "请先启用 IP 限制，再修改封禁时长。"
                iplimit_main
                return
            fi
            read -rp "请输入新的封禁时长（分钟）[默认 30]: " NUM
            if [[ $NUM =~ ^[0-9]+$ ]]; then
                create_iplimit_jails "$NUM" && fail2ban-client reload 3x-ipl
            else
                echo -e "${red}${NUM} 不是有效数字，请重试。${plain}"
            fi
            iplimit_main
            ;;
        3)
            confirm "确定要解封 IP 限制规则中的所有 IP 吗？" "y"
            if [[ $? == 0 ]]; then
                fail2ban-client reload --restart --unban 3x-ipl
                truncate -s 0 "${iplimit_banned_log_path}"
                echo -e "${green}已解封全部被封禁用户。${plain}"
                iplimit_main
            else
                echo -e "${yellow}已取消。${plain}"
            fi
            iplimit_main
            ;;
        4)
            show_banlog
            iplimit_main
            ;;
        5)
            read -rp "请输入要封禁的 IP 地址: " ban_ip
            ip_validation
            if [[ $ban_ip =~ $ipv4_regex || $ban_ip =~ $ipv6_regex ]]; then
                fail2ban-client set 3x-ipl banip "$ban_ip"
                echo -e "${green}IP 地址 ${ban_ip} 已成功封禁。${plain}"
            else
                echo -e "${red}IP 地址格式无效，请重试。${plain}"
            fi
            iplimit_main
            ;;
        6)
            read -rp "请输入要解封的 IP 地址: " unban_ip
            ip_validation
            if [[ $unban_ip =~ $ipv4_regex || $unban_ip =~ $ipv6_regex ]]; then
                fail2ban-client set 3x-ipl unbanip "$unban_ip"
                echo -e "${green}IP 地址 ${unban_ip} 已成功解封。${plain}"
            else
                echo -e "${red}IP 地址格式无效，请重试。${plain}"
            fi
            iplimit_main
            ;;
        7)
            tail -f /var/log/fail2ban.log
            iplimit_main
            ;;
        8)
            service fail2ban status
            iplimit_main
            ;;
        9)
            if [[ $release == "alpine" ]]; then
                rc-service fail2ban restart
            else
                systemctl restart fail2ban
            fi
            iplimit_main
            ;;
        10)
            remove_iplimit
            iplimit_main
            ;;
        *)
            echo -e "${red}无效选项，请输入有效数字。${plain}\n"
            iplimit_main
            ;;
    esac
}

read_fail2ban_preference() {
    (
        local envfile
        envfile=$(xui_env_file_path)
        if [[ -e "$envfile" ]]; then
            # shellcheck disable=SC1090
            source "$envfile" || return 1
        fi
        if [[ ${XUI_ENABLE_FAIL2BAN+x} ]]; then
            if [[ "$XUI_ENABLE_FAIL2BAN" == "true" ]]; then
                printf 'true\n'
            else
                printf 'false\n'
            fi
        fi
    )
}

persist_fail2ban_preference() {
    local choice="$1" envfile temp
    envfile=$(xui_env_file_path)
    if [[ -L "$envfile" ]]; then
        envfile=$(readlink -f -- "$envfile") || return 1
    fi
    mkdir -p -- "${envfile%/*}" || return 1
    temp=$(mktemp "${envfile}.XXXXXX") || return 1
    if [[ -e "$envfile" ]] && ! {
        cp -p -- "$envfile" "$temp" &&
            awk '!/^[[:space:]]*(export[[:space:]]+)?XUI_ENABLE_FAIL2BAN=/' "$envfile" > "$temp"
    }; then
        rm -f -- "$temp"
        return 1
    fi
    if ! printf 'XUI_ENABLE_FAIL2BAN=%s\n' "$choice" >> "$temp" || ! mv -f -- "$temp" "$envfile"; then
        rm -f -- "$temp"
        return 1
    fi
}

iplimit_jail_configured() {
    [[ -f /etc/fail2ban/jail.d/3x-ipl.conf ]] ||
        grep -Eq '^[[:space:]]*\[3x-ipl\]' /etc/fail2ban/jail.conf /etc/fail2ban/jail.local 2>/dev/null ||
        fail2ban-client status 3x-ipl > /dev/null 2>&1
}

setup_fail2ban_for_lifecycle() {
    local mode="$1" choice
    choice=$(read_fail2ban_preference) || return 1
    if [[ -z "$choice" ]] && iplimit_jail_configured; then
        # Preserve legacy jails, including later overrides to their enabled state.
        ensure_iplimit_ban_tools
        return
    fi
    if [[ -z "$choice" ]]; then
        choice=false
        if [[ "$mode" == "install" && "${NONINTERACTIVE:-1}" == "0" ]]; then
            echo "提示：IP 限制封禁作用于整台服务器，若多个用户共用中转节点可能互相影响。"
            if confirm "是否安装 Fail2ban 并启用 IP 限制？" "n"; then
                choice=true
            fi
        fi
    fi
    persist_fail2ban_preference "$choice" || return 1
    if [[ "$choice" == "false" ]]; then
        echo "已选择暂不启用 Fail2ban IP 限制。"
        return 0
    fi
    if command -v fail2ban-client > /dev/null 2>&1 && iplimit_jail_configured; then
        ensure_iplimit_ban_tools || return 1
        fail2ban-client status 3x-ipl > /dev/null 2>&1 || start_iplimit_jail
        return
    fi
    XUI_ENABLE_FAIL2BAN=true setup_fail2ban_iplimit
}

setup_fail2ban_iplimit() {
    if ! command -v fail2ban-client &> /dev/null; then
        echo -e "${green}未检测到 Fail2ban，正在安装...${plain}\n"

        # Install fail2ban together with nftables. Recent fail2ban packages
        # default to `banaction = nftables-multiport` in /etc/fail2ban/jail.conf,
        # but the `nftables` package isn't pulled in as a dependency on most
        # minimal server images (Debian 12+, Ubuntu 24+, fresh RHEL-family).
        # Without `nft` in PATH the default sshd jail fails to ban with
        #   stderr: '/bin/sh: 1: nft: not found'
        # even though our own 3x-ipl jail uses iptables. Bundling the binary
        # at install time prevents that confusing log spam for new installs.
        case "${release}" in
            ubuntu)
                apt-get update
                if [[ "${os_version}" -ge 2400 ]]; then
                    apt-get install python3-pip -y
                    python3 -m pip install pyasynchat --break-system-packages
                fi
                if [[ "$os_version" -ge 2200 ]]; then
                    apt-get install -y python3-systemd
                fi
                apt-get install fail2ban nftables -y
                ;;
            debian)
                apt-get update
                if [ "$os_version" -ge 12 ]; then
                    apt-get install -y python3-systemd
                fi
                apt-get install -y fail2ban nftables
                ;;
            armbian)
                apt-get update && apt-get install fail2ban nftables -y
                ;;
            fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol)
                if [[ "${release}" != "fedora" ]] && ! dnf repolist enabled 2> /dev/null | grep -qiw epel; then
                    dnf install -y epel-release \
                        || dnf install -y "https://dl.fedoraproject.org/pub/epel/epel-release-latest-$(rpm -E %rhel).noarch.rpm" \
                        || echo -e "${yellow}未能启用 EPEL 软件源，此系统上的 Fail2ban 依赖 EPEL 仓库。${plain}"
                fi
                dnf makecache -y && dnf -y install fail2ban nftables
                ;;
            centos)
                if [[ "${VERSION_ID}" =~ ^7 ]]; then
                    yum makecache -y && yum install epel-release -y
                    rpm -q firewalld &> /dev/null && had_firewalld=1 || had_firewalld=0
                    yum -y install fail2ban nftables
                    if [[ "${had_firewalld}" == "0" ]] && rpm -q firewalld &> /dev/null; then
                        systemctl disable firewalld 2> /dev/null
                        echo -e "${yellow}检测到 fail2ban 拉取了 firewalld，已自动禁用开机自启以免重启后拦截端口。${plain}\n"
                    fi
                else
                    dnf makecache -y && dnf -y install fail2ban nftables
                fi
                ;;
            arch | manjaro | parch)
                pacman -Sy --noconfirm fail2ban nftables
                ;;
            alpine)
                apk add fail2ban nftables
                ;;
            *)
                echo -e "${red}不支持当前操作系统，请手动安装 fail2ban 与 nftables。${plain}\n"
                return 1
                ;;
        esac

        if ! command -v fail2ban-client &> /dev/null; then
            echo -e "${red}Fail2ban 安装失败。${plain}\n"
            return 1
        fi

        echo -e "${green}Fail2ban 安装成功！${plain}\n"
    else
        echo -e "${yellow}Fail2ban 已安装。${plain}\n"
    fi

    echo -e "${green}正在配置 IP 限制规则...${plain}\n"

    iplimit_remove_conflicts || return 1

    if ! test -f "${iplimit_banned_log_path}"; then
        touch "$iplimit_banned_log_path" || return 1
    fi

    if ! test -f "${iplimit_log_path}"; then
        touch "$iplimit_log_path" || return 1
    fi

    create_iplimit_jails || return 1

    start_iplimit_jail || return 1

    echo -e "${green}IP 限制已安装并配置完成！${plain}\n"
    return 0
}

configure_default_sshd_backend() {
    local config_dir="$1" auth_log="$2" jail_file
    local override="$config_dir/jail.d/3x-ipl-backend.conf"
    [[ ( "$release" == "debian" && ${os_version:-0} -ge 12 ) || ( "$release" == "ubuntu" && ${os_version:-0} -ge 2200 ) ]] || return 0
    [[ ! -e "$auth_log" && ! -e "$override" && ! -L "$override" && ! -e "$config_dir/paths-overrides.local" ]] || return 0

    # Repair the distro's stock SSH jail for journal-only hosts.
    awk '
        /^[[:space:]]*\[/ { section = $0 }
        section ~ /\[DEFAULT\]/ && /^[[:space:]]*backend[[:space:]]*=[[:space:]]*auto[[:space:]]*$/ { stock_backend = 1 }
        section ~ /\[sshd\]/ && /^[[:space:]]*backend[[:space:]]*=[[:space:]]*%[(]sshd_backend[)]s[[:space:]]*$/ { stock_ssh = 1 }
        section ~ /\[sshd\]/ && /^[[:space:]]*logpath[[:space:]]*=[[:space:]]*%[(]sshd_log[)]s[[:space:]]*$/ { stock_log = 1 }
        END { exit !(stock_backend && stock_ssh && stock_log) }
    ' "$config_dir/jail.conf" 2>/dev/null || return 0

    for jail_file in "$config_dir/jail.local" "$config_dir/jail.d/"*.conf "$config_dir/jail.d/"*.local; do
        [[ -f "$jail_file" ]] || continue
        if awk '
            /^[[:space:]]*\[/ { section = $0 }
            section ~ /\[(DEFAULT|sshd)\]/ && /^[[:space:]]*(backend|logpath)[[:space:]]*=/ { custom = 1 }
            END { exit !custom }
        ' "$jail_file"; then
            return 0
        fi
    done

    if ! /usr/bin/python3 -c 'from systemd import journal' > /dev/null 2>&1; then
        apt-get install -y python3-systemd || return 1
    fi
    printf '[sshd]\nbackend = systemd\n' > "$override"
}

start_iplimit_jail() {
    if fail2ban-client ping > /dev/null 2>&1; then
        fail2ban-client reload --if-exists 3x-ipl || return 1
    else
        configure_default_sshd_backend /etc/fail2ban /var/log/auth.log || return 1
        if [[ $release == "alpine" ]]; then
            rc-service fail2ban start && rc-update add fail2ban || return 1
        else
            systemctl start fail2ban && systemctl enable fail2ban || return 1
        fi
    fi
    fail2ban-client status 3x-ipl > /dev/null 2>&1
}

apply_iplimit_preference() {
    local choice="$1"
    persist_fail2ban_preference "$choice" || {
        LOGE "无法保存 IP 限制偏好设置。"
        return 1
    }
    export XUI_ENABLE_FAIL2BAN="$choice"
}

install_iplimit() {
    if apply_iplimit_preference true && setup_fail2ban_iplimit; then
        if check_status; then restart 0; fi
    else
        LOGE "IP 限制配置未完成。"
    fi
    before_show_menu
}

iplimit_can_uninstall() {
    local status dump jails
    status=$(LC_ALL=C fail2ban-client status 2>/dev/null) || return 1
    jails=$(sed -nE 's/^.*Jail list:[[:space:]]*//p' <<< "$status")
    [[ "$jails" == "3x-ipl" ]] || return 1
    dump=$(LC_ALL=C fail2ban-client -d 2>/dev/null) || return 1
    jails=$(grep -E "^\[['\"]add['\"]," <<< "$dump")
    # Require a known dump containing only the managed jail before removing the package.
    [[ "$jails" == "['add', '3x-ipl', "* && "$jails" != *$'\n'* ]]
}

remove_iplimit_jail() {
    if fail2ban-client status 3x-ipl > /dev/null 2>&1; then
        fail2ban-client stop 3x-ipl || return 1
    fi
    iplimit_remove_conflicts || return 1
    rm -f -- /etc/fail2ban/filter.d/3x-ipl.conf /etc/fail2ban/action.d/3x-ipl.conf /etc/fail2ban/jail.d/3x-ipl.conf
}

remove_iplimit() {
    echo -e "${green}\t1.${plain} 仅移除 IP 限制规则配置"
    echo -e "${green}\t2.${plain} 彻底卸载 Fail2ban 与 IP 限制"
    echo -e "${green}\t0.${plain} 返回主菜单"
    local num uninstall_package=false
    read -rp "请选择选项（运行中的面板将自动重启生效）: " num
    case "$num" in
        1 | 2)
            if [[ "$num" == "2" ]] && iplimit_can_uninstall; then
                uninstall_package=true
            fi
            if ! apply_iplimit_preference false || ! remove_iplimit_jail; then
                LOGE "移除 IP 限制未完成。"
                return 1
            fi
            if [[ "$uninstall_package" == "true" ]]; then
                case "${release}" in
                    ubuntu | debian | armbian) apt-get remove -y fail2ban ;;
                    fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol) dnf remove -y fail2ban ;;
                    centos)
                        if [[ "${VERSION_ID}" =~ ^7 ]]; then yum remove -y fail2ban; else dnf remove -y fail2ban; fi
                        ;;
                    arch | manjaro | parch) pacman -R --noconfirm fail2ban ;;
                    alpine) apk del fail2ban ;;
                    *) false ;;
                esac || LOGE "卸载 Fail2ban 软件包失败。"
            elif [[ "$num" == "2" ]]; then
                echo "检测到 Fail2ban 还包含其他规则（或无法校验），已保留 Fail2ban 软件包本身。"
            fi
            if check_status; then restart 0; fi
            echo -e "${green}已移除 IP 限制，后续升级将保持此设置。${plain}\n"
            before_show_menu
            ;;
        0)
            show_menu
            ;;
        *)
            echo -e "${red}无效选项，请输入有效数字。${plain}\n"
            remove_iplimit
            ;;
    esac
}

show_banlog() {
    local system_log="/var/log/fail2ban.log"

    echo -e "${green}正在检查封禁日志...${plain}\n"

    if [[ $release == "alpine" ]]; then
        if [[ $(rc-service fail2ban status | grep -F 'status: started' -c) == 0 ]]; then
            echo -e "${red}Fail2ban 服务未运行！${plain}\n"
            return 1
        fi
    else
        if ! systemctl is-active --quiet fail2ban; then
            echo -e "${red}Fail2ban 服务未运行！${plain}\n"
            return 1
        fi
    fi

    if [[ -f "$system_log" ]]; then
        echo -e "${green}最近系统封禁记录（fail2ban.log）：${plain}"
        grep "3x-ipl" "$system_log" | grep -E "Ban|Unban" | tail -n 10 || echo -e "${yellow}暂无最近系统封禁记录${plain}"
        echo ""
    fi

    if [[ -f "${iplimit_banned_log_path}" ]]; then
        echo -e "${green}3X-IPL 封禁日志条目：${plain}"
        if [[ -s "${iplimit_banned_log_path}" ]]; then
            grep -v "INIT" "${iplimit_banned_log_path}" | tail -n 10 || echo -e "${yellow}暂无封禁记录${plain}"
        else
            echo -e "${yellow}封禁日志文件为空${plain}"
        fi
    else
        echo -e "${red}未找到封禁日志文件：${iplimit_banned_log_path}${plain}"
    fi

    echo -e "\n${green}当前规则状态：${plain}"
    fail2ban-client status 3x-ipl || echo -e "${yellow}无法获取规则状态${plain}"
}

iplimit_ban_tools_present() {
    command -v iptables > /dev/null 2>&1 && command -v ip6tables > /dev/null 2>&1
}

ensure_iplimit_ban_tools() {
    iplimit_ban_tools_present && return 0
    case "${release}" in
        ubuntu | debian | armbian) apt-get update && apt-get install -y iptables ;;
        fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol) dnf -y install iptables ;;
        centos)
            if [[ "${VERSION_ID}" =~ ^7 ]]; then yum -y install iptables; else dnf -y install iptables; fi
            ;;
        arch | manjaro | parch) pacman -Sy --noconfirm iptables ;;
        alpine) apk add iptables ;;
    esac
    if ! iplimit_ban_tools_present; then
        LOGE "IP 限制封禁需要 iptables 与 ip6tables，但自动安装失败。"
        return 1
    fi
    if fail2ban-client status 3x-ipl > /dev/null 2>&1; then
        fail2ban-client restart 3x-ipl > /dev/null || return 1
    fi
}

create_iplimit_jails() {
    # Use default bantime if not passed => 30 minutes
    local bantime="${1:-30}"

    ensure_iplimit_ban_tools || return 1

    cat << EOF > /etc/fail2ban/jail.d/3x-ipl.conf || return 1
[3x-ipl]
enabled=true
backend=auto
filter=3x-ipl
action=3x-ipl
logpath=${iplimit_log_path}
maxretry=1
findtime=32
bantime=${bantime}m
EOF

    cat << EOF > /etc/fail2ban/filter.d/3x-ipl.conf || return 1
[Definition]
datepattern = ^%%Y/%%m/%%d %%H:%%M:%%S
failregex   = \[LIMIT_IP\]\s*Email\s*=\s*<F-USER>.+</F-USER>\s*\|\|\s*Disconnecting OLD IP\s*=\s*<ADDR>\s*\|\|\s*Timestamp\s*=\s*\d+
ignoreregex =
EOF

    # Ports to exempt from the ban so an over-limit proxy client can never lock
    # the administrator out of SSH or the panel. The ban still covers every other
    # TCP and UDP port (including all Xray inbounds, e.g. UDP-based Hysteria2), so
    # IP-limit keeps working for inbounds added later without regenerating these files.
    local ssh_ports
    ssh_ports=$(grep -oP '^[[:space:]]*Port[[:space:]]+\K[0-9]+' /etc/ssh/sshd_config 2>/dev/null | paste -sd, -)
    [[ -z "${ssh_ports}" ]] && ssh_ports="22"
    local panel_port
    panel_port=$(${xui_folder}/x-ui setting -show true 2>/dev/null | grep -Eo 'port: .+' | awk '{print $2}')
    local exempt_ports="${ssh_ports}"
    [[ -n "${panel_port}" ]] && exempt_ports="${exempt_ports},${panel_port}"

    cat << EOF > /etc/fail2ban/action.d/3x-ipl.conf || return 1
[INCLUDES]
before = iptables-allports.conf

[Definition]
actionstart = <iptables> -N f2b-<name>
              <iptables> -A f2b-<name> -j <returntype>
              <iptables> -I <chain> -j f2b-<name>

actionstop = <iptables> -D <chain> -j f2b-<name>
             <actionflush>
             <iptables> -X f2b-<name>

actioncheck = <iptables> -n -L <chain> | grep -q 'f2b-<name>[ \t]'

actionban = <iptables> -I f2b-<name> 1 -s <ip> -p tcp -m multiport ! --dports <exemptports> -j <blocktype>
            <iptables> -I f2b-<name> 1 -s <ip> -p udp -m multiport ! --dports <exemptports> -j <blocktype>
            echo "\$(date +"%%Y/%%m/%%d %%H:%%M:%%S")   BAN   [Email] = <F-USER> [IP] = <ip> banned for <bantime> seconds." >> ${iplimit_banned_log_path}

actionunban = <iptables> -D f2b-<name> -s <ip> -p tcp -m multiport ! --dports <exemptports> -j <blocktype>
              <iptables> -D f2b-<name> -s <ip> -p udp -m multiport ! --dports <exemptports> -j <blocktype>
              echo "\$(date +"%%Y/%%m/%%d %%H:%%M:%%S")   UNBAN   [Email] = <F-USER> [IP] = <ip> unbanned." >> ${iplimit_banned_log_path}

[Init]
name = default
chain = INPUT
exemptports = ${exempt_ports}
EOF

    echo -e "${green}已生成 IP 限制规则文件，默认封禁时长为 ${bantime} 分钟。${plain}"
}

iplimit_remove_conflicts() {
    local jail_files=(
        /etc/fail2ban/jail.conf
        /etc/fail2ban/jail.local
    )

    local file temp
    for file in "${jail_files[@]}"; do
        [[ -f "$file" ]] && grep -Eq '^[[:space:]]*\[3x-ipl\]' "$file" || continue
        if [[ -L "$file" ]]; then
            file=$(readlink -f -- "$file") || return 1
        fi
        temp=$(mktemp "${file}.XXXXXX") || return 1
        if ! {
            cp -p -- "$file" "$temp" &&
                awk '/^[[:space:]]*\[/ { managed = ($0 ~ /^[[:space:]]*\[3x-ipl\]/) } !managed' "$file" > "$temp" &&
                mv -f -- "$temp" "$file"
        }; then
            rm -f -- "$temp"
            return 1
        fi
    done
}

SSH_port_forwarding() {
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

    local existing_webBasePath=$(${xui_folder}/x-ui setting -show true | grep -Eo 'webBasePath: .+' | awk '{print $2}')
    local existing_port=$(${xui_folder}/x-ui setting -show true | grep -Eo 'port: .+' | awk '{print $2}')
    local existing_listenIP=$(${xui_folder}/x-ui setting -getListen true | grep -Eo 'listenIP: .+' | awk '{print $2}')
    local existing_cert=$(${xui_folder}/x-ui setting -getCert true | grep -Eo 'cert: .+' | awk '{print $2}')
    local existing_key=$(${xui_folder}/x-ui setting -getCert true | grep -Eo 'key: .+' | awk '{print $2}')

    local config_listenIP=""
    local listen_choice=""

    if [[ -n "$existing_cert" && -n "$existing_key" ]]; then
        echo -e "${green}面板已启用 SSL 加密，无需额外配置 SSH 端口转发。${plain}"
        before_show_menu
    fi
    if [[ -z "$existing_cert" && -z "$existing_key" && (-z "$existing_listenIP" || "$existing_listenIP" == "0.0.0.0") ]]; then
        echo -e "\n${red}警告：未检测到 SSL 证书与私钥，当前面板通过纯 HTTP 暴露在公网！${plain}"
        echo "建议尽快申请 SSL 证书或启用 SSH 端口转发。"
    fi

    if [[ -n "$existing_listenIP" && "$existing_listenIP" != "0.0.0.0" && (-z "$existing_cert" && -z "$existing_key") ]]; then
        echo -e "\n${green}当前 SSH 端口转发配置：${plain}"
        echo -e "标准 SSH 命令："
        echo -e "${yellow}ssh -L 2222:${existing_listenIP}:${existing_port} root@${server_ip}${plain}"
        echo -e "\n使用密钥登录时："
        echo -e "${yellow}ssh -i <私钥路径> -L 2222:${existing_listenIP}:${existing_port} root@${server_ip}${plain}"
        echo -e "\n连接后请在浏览器访问："
        echo -e "${yellow}http://localhost:2222${existing_webBasePath}${plain}"
    fi

    echo -e "\n请选择操作："
    echo -e "${green}1.${plain} 设置监听 IP（如 127.0.0.1）"
    echo -e "${green}2.${plain} 清除监听 IP（恢复监听 0.0.0.0）"
    echo -e "${green}0.${plain} 返回主菜单"
    read -rp "请选择选项: " num

    case "$num" in
        1)
            if [[ -z "$existing_listenIP" || "$existing_listenIP" == "0.0.0.0" ]]; then
                echo -e "\n当前未限制监听 IP，请选择："
                echo -e "1. 使用默认本地回环地址 (127.0.0.1)"
                echo -e "2. 手动输入自定义监听 IP"
                read -rp "请输入选项（1 或 2）: " listen_choice

                config_listenIP="127.0.0.1"
                [[ "$listen_choice" == "2" ]] && read -rp "请输入自定义监听 IP: " config_listenIP

                ${xui_folder}/x-ui setting -listenIP "${config_listenIP}" > /dev/null 2>&1
                echo -e "${green}监听 IP 已设置为 ${config_listenIP}。${plain}"
                echo -e "\n${green}SSH 端口转发连接说明：${plain}"
                echo -e "标准 SSH 命令："
                echo -e "${yellow}ssh -L 2222:${config_listenIP}:${existing_port} root@${server_ip}${plain}"
                echo -e "\n使用密钥登录时："
                echo -e "${yellow}ssh -i <私钥路径> -L 2222:${config_listenIP}:${existing_port} root@${server_ip}${plain}"
                echo -e "\n连接后请在浏览器访问："
                echo -e "${yellow}http://localhost:2222${existing_webBasePath}${plain}"
                restart
            else
                config_listenIP="${existing_listenIP}"
                echo -e "${green}当前监听 IP 已设置为 ${config_listenIP}。${plain}"
            fi
            ;;
        2)
            local cleared
            cleared=$(${xui_folder}/x-ui setting -listenIP 0.0.0.0 2>&1)
            if grep -Fxq "listen 0.0.0.0 set successfully" <<< "${cleared}"; then
                echo -e "${green}监听 IP 已清除（恢复为 0.0.0.0）。${plain}"
                restart
            else
                echo "${cleared}"
                LOGE "清除监听 IP 失败。"
            fi
            ;;
        0)
            show_menu
            ;;
        *)
            echo -e "${red}无效选项，请输入有效数字。${plain}\n"
            SSH_port_forwarding
            ;;
    esac
}

# PostgreSQL service management (for panels configured with XUI_DB_TYPE=postgres).

postgresql_installed() {
    command -v pg_lsclusters > /dev/null 2>&1 || command -v psql > /dev/null 2>&1 || command -v postgres > /dev/null 2>&1
}

# Prints "VER CLUSTER" of the first configured cluster on Debian-style installs (e.g. "16 main").
pg_cluster_info() {
    if command -v pg_lsclusters > /dev/null 2>&1; then
        pg_lsclusters 2> /dev/null | awk '$1 ~ /^[0-9]+$/ {print $1, $2; exit}'
    fi
}

# Resolves the systemd unit used to manage the PostgreSQL server.
pg_systemd_unit() {
    local info ver cluster
    info="$(pg_cluster_info)"
    if [[ -n "$info" ]]; then
        ver="${info%% *}"
        cluster="${info##* }"
        echo "postgresql@${ver}-${cluster}"
    elif [[ -f "/usr/lib/systemd/system/postgresql-${PG_TARGET_MAJOR}.service" ]]; then
        echo "postgresql-${PG_TARGET_MAJOR}"
    else
        echo "postgresql"
    fi
}

postgresql_status() {
    if ! postgresql_installed; then
        LOGE "本机似乎未安装 PostgreSQL。"
        return 1
    fi
    if command -v pg_lsclusters > /dev/null 2>&1; then
        pg_lsclusters
    else
        systemctl status "$(pg_systemd_unit)" --no-pager
    fi
    echo ""
    if command -v ss > /dev/null 2>&1; then
        local listening
        listening=$(ss -ltnp 2> /dev/null | grep ':5432')
        if [[ -n "$listening" ]]; then
            echo -e "${green}PostgreSQL 正在监听 5432 端口：${plain}"
            echo "$listening"
        else
            echo -e "${red}未检测到 5432 端口监听，PostgreSQL 服务可能未运行。${plain}"
        fi
    fi
}

postgresql_start() {
    pg_require_installed || return 1
    if [[ $release == "alpine" ]]; then
        rc-service postgresql start
    else
        systemctl start "$(pg_systemd_unit)"
    fi
    sleep 1
    postgresql_status
}

postgresql_stop() {
    pg_require_installed || return 1
    if [[ $release == "alpine" ]]; then
        rc-service postgresql stop
    else
        systemctl stop "$(pg_systemd_unit)"
    fi
    LOGI "已发送 PostgreSQL 停止信号。"
}

postgresql_restart() {
    pg_require_installed || return 1
    if [[ $release == "alpine" ]]; then
        rc-service postgresql restart
    else
        systemctl restart "$(pg_systemd_unit)"
    fi
    sleep 1
    postgresql_status
}

postgresql_enable() {
    pg_require_installed || return 1
    if [[ $release == "alpine" ]]; then
        rc-update add postgresql default
    else
        systemctl enable "$(pg_systemd_unit)"
    fi
    if [[ $? == 0 ]]; then
        LOGI "已启用 PostgreSQL 开机自启。"
    else
        LOGE "启用 PostgreSQL 开机自启失败。"
    fi
}

postgresql_log() {
    pg_require_installed || return 1
    local info ver cluster logfile
    info="$(pg_cluster_info)"
    if [[ -n "$info" ]]; then
        ver="${info%% *}"
        cluster="${info##* }"
        logfile="/var/log/postgresql/postgresql-${ver}-${cluster}.log"
    fi
    if [[ -n "$logfile" && -f "$logfile" ]]; then
        tail -n 40 "$logfile"
    elif command -v journalctl > /dev/null 2>&1; then
        journalctl -u "$(pg_systemd_unit)" -n 40 --no-pager
    else
        LOGE "未找到 PostgreSQL 日志。"
    fi
}

pg_require_installed() {
    if ! postgresql_installed; then
        LOGE "尚未安装 PostgreSQL，请先选择本菜单选项 1 安装 PostgreSQL。"
        return 1
    fi
}

purge_postgresql() {
    echo ""
    echo -e "${yellow}该面板之前使用了 PostgreSQL 数据库。${plain}"
    echo -e "${red}警告：${plain}彻底清理将删除本机 PostgreSQL 服务及其上的${red}所有${plain}数据库（包括其他应用的数据），且无法恢复！"
    confirm "是否一并卸载 PostgreSQL 并清空所有数据？" "n"
    if [[ $? != 0 ]]; then
        LOGI "已保留 PostgreSQL 及其数据。"
        return 0
    fi

    if [[ $release == "alpine" ]]; then
        rc-service postgresql stop 2> /dev/null
        rc-update del postgresql 2> /dev/null
    else
        systemctl stop "$(pg_systemd_unit)" 2> /dev/null
        systemctl disable "$(pg_systemd_unit)" 2> /dev/null
    fi

    local pgdg_pkgs=()
    command -v rpm > /dev/null 2>&1 && mapfile -t pgdg_pkgs < <(rpm -qa --qf '%{NAME}\n' "postgresql${PG_TARGET_MAJOR}*")
    case "${release}" in
        ubuntu | debian | armbian)
            apt-get -y --purge remove 'postgresql*'
            apt-get -y autoremove --purge
            ;;
        fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol)
            dnf remove -y postgresql postgresql-server postgresql-contrib "${pgdg_pkgs[@]}"
            ;;
        centos)
            if [[ "${VERSION_ID}" =~ ^7 ]]; then
                yum remove -y postgresql postgresql-server postgresql-contrib
            else
                dnf remove -y postgresql postgresql-server postgresql-contrib "${pgdg_pkgs[@]}"
            fi
            ;;
        arch | manjaro | parch)
            pacman -Rns --noconfirm postgresql
            ;;
        opensuse-tumbleweed | opensuse-leap)
            zypper -q remove -y postgresql postgresql-server postgresql-contrib
            ;;
        alpine)
            apk del postgresql postgresql-contrib postgresql-client
            ;;
        *)
            LOGE "不支持在该发行版自动清理 PostgreSQL：${release}，请手动卸载。"
            return 1
            ;;
    esac

    rm -rf /var/lib/postgresql /var/lib/pgsql /var/lib/postgres /etc/postgresql
    LOGI "已彻底清理 PostgreSQL。"
}

# RHEL-family initdb writes pg_hba.conf host rules with ident auth, which
# compares the OS username against the Postgres role and always rejects the
# randomly generated panel role over TCP (#5806). Prepend password-auth rules
# scoped to the panel database; first match wins, and md5 also accepts
# scram-sha-256-stored verifiers, so this works on every supported distro.
# Mirrors pg_ensure_hba_password_auth() from install.sh.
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

# Installs a local PostgreSQL server and creates a dedicated xui user/database.
# Progress goes to stderr; on success the connection DSN is printed to stdout so
# callers can capture it. Mirrors install_postgres_local() from install.sh, so the
# panel can be set up without re-running the remote install script.
pg_install_local() {
    local pg_user pg_pass pg_db pg_host pg_port
    pg_pass=$(gen_random_string 24)
    pg_db="xui"
    pg_host="127.0.0.1"
    pg_port="5432"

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

    sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='${pg_user}'" 2> /dev/null \
        | grep -q 1 \
        || sudo -u postgres psql -c "CREATE USER \"${pg_user}\" WITH PASSWORD '${pg_pass}';" >&2 || return 1

    sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='${pg_db}'" 2> /dev/null \
        | grep -q 1 \
        || sudo -u postgres psql -c "CREATE DATABASE \"${pg_db}\" OWNER \"${pg_user}\";" >&2 || return 1

    sudo -u postgres psql -c "ALTER USER \"${pg_user}\" WITH PASSWORD '${pg_pass}';" >&2 || return 1

    pg_ensure_hba_password_auth "${pg_db}" \
        || echo -e "${yellow}警告：未能自动更新 pg_hba.conf，PostgreSQL 可能会拒绝面板的本地密码连接。${plain}" >&2

    local pg_pass_enc
    pg_pass_enc=$(printf '%s' "${pg_pass}" | sed -e 's/%/%25/g' -e 's/:/%3A/g' -e 's/@/%40/g' -e 's|/|%2F|g' -e 's/?/%3F/g' -e 's/#/%23/g')

    echo "postgres://${pg_user}:${pg_pass_enc}@${pg_host}:${pg_port}/${pg_db}?sslmode=disable"
    return 0
}

# Installs the PostgreSQL client tools (pg_dump/pg_restore) used by in-panel backup.
pg_ensure_client() {
    if command -v pg_dump > /dev/null 2>&1 && command -v pg_restore > /dev/null 2>&1; then
        return 0
    fi
    echo -e "${yellow}正在安装 PostgreSQL 客户端工具（pg_dump/pg_restore）...${plain}" >&2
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

# Prints the major version of the installed pg_restore, or nothing when absent.
pg_client_major() {
    command -v pg_restore > /dev/null 2>&1 || return 1
    pg_restore --version 2> /dev/null | grep -oE '[0-9]+' | head -n 1
}

# Installs or upgrades the PostgreSQL client tools (pg_dump/pg_restore) so their
# major version is at least $1 (e.g. 17); with no argument any installed version
# is accepted. Falls back to the official PostgreSQL package repository when the
# distribution one is too old. Restoring a panel backup made by a newer pg_dump
# needs this:   x-ui pgclient <major>
pg_upgrade_client() {
    local want="$1" have
    if [[ -n "$want" && ! "$want" =~ ^[0-9]+$ ]]; then
        LOGE "无效的 PostgreSQL 主版本号 '${want}'（请输入如 17 的数字）。"
        return 1
    fi
    have=$(pg_client_major)
    if [[ -n "$have" ]]; then
        if [[ -z "$want" || "$have" -ge "$want" ]]; then
            LOGI "PostgreSQL 客户端工具已安装（版本 ${have}）。"
            return 0
        fi
        LOGI "当前 PostgreSQL 客户端版本为 ${have}，需要 ${want} 或更高版本。"
    fi
    if [[ "${running_in_docker}" == "true" ]]; then
        LOGI "提示：容器内安装的软件包在容器重建后会失效。"
    fi
    case "${release}" in
        ubuntu | debian | armbian)
            apt-get update >&2 || return 1
            if [[ -z "$want" ]]; then
                apt-get install -y -q postgresql-client >&2 || return 1
            elif ! apt-get install -y -q "postgresql-client-${want}" >&2; then
                LOGI "系统默认源中无 postgresql-client-${want}，正在添加官方 PostgreSQL apt 源..."
                apt-get install -y -q postgresql-common ca-certificates gnupg >&2 || return 1
                /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y >&2 || return 1
                apt-get install -y -q "postgresql-client-${want}" >&2 || return 1
            fi
            ;;
        fedora | amzn | virtuozzo | rhel | almalinux | rocky | ol | centos)
            local pkg_mgr="dnf"
            command -v dnf > /dev/null 2>&1 || pkg_mgr="yum"
            if [[ -z "$want" ]]; then
                "$pkg_mgr" install -y -q postgresql >&2 || return 1
            elif ! "$pkg_mgr" install -y -q "postgresql${want}" >&2; then
                local elver
                elver=$(rpm -E %rhel 2> /dev/null)
                if [[ ! "$elver" =~ ^[0-9]+$ ]]; then
                    LOGE "无法识别 Enterprise Linux 版本号，请手动安装 PostgreSQL ${want} 客户端工具。"
                    return 1
                fi
                LOGI "当前仓库中无 postgresql${want}，正在添加官方 PostgreSQL yum 源..."
                "$pkg_mgr" install -y "https://download.postgresql.org/pub/repos/yum/reporpms/EL-${elver}-$(uname -m)/pgdg-redhat-repo-latest.noarch.rpm" >&2 || return 1
                if [[ "$pkg_mgr" == "dnf" ]]; then
                    dnf -qy module disable postgresql >&2 || true
                fi
                "$pkg_mgr" install -y -q "postgresql${want}" >&2 || return 1
            fi
            ;;
        arch | manjaro | parch)
            pacman -Sy --noconfirm postgresql >&2 || return 1
            ;;
        opensuse-tumbleweed | opensuse-leap)
            if [[ -z "$want" ]] || ! zypper -q install -y "postgresql${want}" >&2; then
                zypper -q install -y postgresql >&2 || return 1
            fi
            ;;
        alpine)
            if [[ -z "$want" ]] || ! apk add --no-cache "postgresql${want}-client" >&2; then
                apk add --no-cache postgresql-client >&2 || return 1
            fi
            ;;
        *)
            LOGE "不支持的系统 '${release}'，请手动安装 PostgreSQL 客户端工具。"
            return 1
            ;;
    esac
    hash -r 2> /dev/null
    have=$(pg_client_major)
    if [[ -n "$want" && ( -z "$have" || "$have" -lt "$want" ) && -x "/usr/pgsql-${want}/bin/pg_restore" ]]; then
        ln -sf "/usr/pgsql-${want}/bin/pg_dump" /usr/local/bin/pg_dump
        ln -sf "/usr/pgsql-${want}/bin/pg_restore" /usr/local/bin/pg_restore
        hash -r 2> /dev/null
        have=$(pg_client_major)
    fi
    if [[ -z "$have" ]]; then
        LOGE "安装后仍未找到 pg_dump/pg_restore。"
        return 1
    fi
    if [[ -n "$want" && "$have" -lt "$want" ]]; then
        LOGE "安装后的 PostgreSQL 客户端版本为 ${have}，低于要求的 ${want}，请手动安装。"
        return 1
    fi
    LOGI "PostgreSQL 客户端工具已就绪（版本 ${have}）。"
    return 0
}

pg_write_env() {
    local dsn="$1" envfile
    envfile="$(xui_env_file_path)"
    install -d -m 755 "$(dirname "$envfile")"
    touch "$envfile"
    sed -i '/^XUI_DB_TYPE=/d; /^XUI_DB_DSN=/d' "$envfile"
    {
        echo "XUI_DB_TYPE=postgres"
        echo "XUI_DB_DSN=${dsn}"
    } >> "$envfile"
    chmod 600 "$envfile"
}

pg_install_server_action() {
    if postgresql_installed; then
        LOGI "检测到本机已安装 PostgreSQL。"
        confirm "是否仍要执行初始化（确保 xui 数据库与账号存在）？" "n" || return 0
    fi
    LOGI "正在安装 PostgreSQL 服务端并创建专用数据库与账号..."
    local dsn
    dsn=$(pg_install_local)
    if [[ $? -ne 0 || -z "$dsn" ]]; then
        LOGE "PostgreSQL 安装失败。"
        return 1
    fi
    PG_LAST_DSN="$dsn"
    pg_ensure_client || LOGE "未能安装 pg_dump/pg_restore（面板内数据库备份功能可能不可用）。"
    echo ""
    LOGI "PostgreSQL 已安装就绪。"
    echo -e "${green}连接 DSN：${plain}${dsn}"
    echo -e "${yellow}请选择菜单选项 2，将现有 SQLite 数据迁移并切换至 PostgreSQL。${plain}"
}

migrate_to_postgres() {
    if [[ ! -x "${xui_folder}/x-ui" ]]; then
        LOGE "尚未安装 x-ui。"
        return 1
    fi
    echo ""
    echo -e "${yellow}此操作将把当前 SQLite 数据复制到 PostgreSQL 数据库，${plain}"
    echo -e "${yellow}随后将面板切换至 PostgreSQL 并自动重启。${plain}"
    echo -e "${red}目标库中已有的面板数据表将被清空并覆盖！${plain}"
    confirm "确认继续？" "n" || return 0

    local dsn="" pg_mode
    if [[ -n "$PG_LAST_DSN" ]]; then
        echo -e "检测到本次会话中刚创建的 PostgreSQL 数据库："
        echo -e "  ${green}${PG_LAST_DSN}${plain}"
        confirm "是否直接迁移到此数据库？" "y" && dsn="$PG_LAST_DSN"
    fi

    if [[ -z "$dsn" ]]; then
        echo ""
        echo -e "${green}\t1.${plain} 在本机安装 PostgreSQL 并创建专用数据库/账号（推荐）"
        echo -e "${green}\t2.${plain} 使用已有外部 PostgreSQL 服务（手动输入 DSN）"
        read -rp "请选择 [默认 1]: " pg_mode
        pg_mode="${pg_mode:-1}"
        if [[ "$pg_mode" == "2" ]]; then
            while [[ -z "$dsn" ]]; do
                read -rp "请输入 PostgreSQL DSN（如 postgres://user:pass@host:port/dbname?sslmode=disable）: " dsn
                dsn="${dsn// /}"
            done
        else
            LOGI "正在本机安装 PostgreSQL（请稍候）..."
            dsn=$(pg_install_local)
            if [[ $? -ne 0 || -z "$dsn" ]]; then
                LOGE "PostgreSQL 安装失败，已中止迁移。"
                return 1
            fi
            PG_LAST_DSN="$dsn"
        fi
    fi

    pg_ensure_client || LOGE "未能安装 pg_dump/pg_restore（面板内数据库备份/恢复可能不可用）。"

    LOGI "正在停止面板以保证数据一致性..."
    stop 0 > /dev/null 2>&1

    echo ""
    LOGI "正在将数据迁移至 PostgreSQL..."
    if ! ${xui_folder}/x-ui migrate-db --dsn "$dsn"; then
        LOGE "迁移失败，面板未切换至 PostgreSQL。"
        start 0 > /dev/null 2>&1
        return 1
    fi

    pg_write_env "$dsn"
    LOGI "已将数据库配置写入 $(xui_env_file_path) (XUI_DB_TYPE=postgres)。"
    LOGI "正在重启面板并启用 PostgreSQL..."
    restart 0
    sleep 1
    if check_status; then
        LOGI "迁移完成！面板现已运行在 PostgreSQL 上。"
    else
        LOGE "面板未能正常启动，请查看日志（主菜单选项 17）。原有 SQLite 数据完好无损。"
    fi
}

postgresql_menu() {
    echo -e "${green}\t1.${plain} ${green}安装${plain} PostgreSQL（服务端 + 客户端 + xui 数据库）"
    echo -e "${green}\t2.${plain} 迁移 SQLite ${green}->${plain} PostgreSQL"
    echo -e "${green}\t3.${plain} 查看状态（集群与 5432 端口）"
    echo -e "${green}\t4.${plain} ${green}启动${plain} PostgreSQL"
    echo -e "${green}\t5.${plain} ${red}停止${plain} PostgreSQL"
    echo -e "${green}\t6.${plain} 重启 PostgreSQL"
    echo -e "${green}\t7.${plain} ${green}启用${plain} 开机自启"
    echo -e "${green}\t8.${plain} 查看 PostgreSQL 日志"
    echo -e "${green}\t9.${plain} 转换 SQLite ${green}.db <-> .dump${plain}"
    echo -e "${green}\t10.${plain} 安装/升级客户端工具 (pg_dump/pg_restore)"
    echo -e "${green}\t0.${plain} 返回主菜单"
    read -rp "请选择选项: " choice
    case "$choice" in
        0)
            show_menu
            ;;
        1)
            pg_install_server_action
            postgresql_menu
            ;;
        2)
            migrate_to_postgres
            postgresql_menu
            ;;
        3)
            postgresql_status
            postgresql_menu
            ;;
        4)
            postgresql_start
            postgresql_menu
            ;;
        5)
            postgresql_stop
            postgresql_menu
            ;;
        6)
            postgresql_restart
            postgresql_menu
            ;;
        7)
            postgresql_enable
            postgresql_menu
            ;;
        8)
            postgresql_log
            postgresql_menu
            ;;
        9)
            migrate_db_prompt
            postgresql_menu
            ;;
        10)
            read -rp "所需的 PostgreSQL 主版本号（直接回车表示任意版本）: " pg_client_ver
            pg_upgrade_client "$pg_client_ver"
            postgresql_menu
            ;;
        *)
            echo -e "${red}无效选项，请输入有效数字。${plain}\n"
            postgresql_menu
            ;;
    esac
}

migrate_db() {
    local input="$1" output="$2"
    local default_db="/etc/x-ui/x-ui.db"
    local bin="${xui_folder}/x-ui"

    [[ -z "$input" ]] && input="$default_db"

    if [[ ! -x "$bin" ]]; then
        LOGE "未找到 X-Sail 主程序：${bin}，请确认面板已安装。"
        return 1
    fi

    if ! "$bin" migrate-db -h 2>&1 | grep -q -- '-dump'; then
        LOGE "当前 X-Sail 版本暂不支持 .db <-> .dump 转换。"
        LOGE "请先升级面板（x-sail update）。"
        return 1
    fi

    if [[ ! -f "$input" ]]; then
        LOGE "未找到输入文件：${input}"
        echo -e "用法：${green}x-sail migrateDB [file.db|file.dump] [output]${plain}"
        return 1
    fi

    local mode
    case "$input" in
        *.db | *.sqlite | *.sqlite3)
            mode="dump"
            ;;
        *.dump | *.sql)
            mode="restore"
            ;;
        *)
            if head -c 16 "$input" | grep -q "SQLite format 3"; then
                mode="dump"
            else
                mode="restore"
            fi
            ;;
    esac

    if [[ "$mode" == "dump" ]]; then
        [[ -z "$output" ]] && output="${input%.*}.dump"
        if [[ -f "$output" ]]; then
            confirm "输出文件 ${output} 已存在并将被覆盖，是否继续？" "n" || return 0
        fi
        LOGI "正在将 SQLite 数据库导出为 SQL 文本："
        echo -e "  ${green}${input}${plain} -> ${green}${output}${plain}"
        if "$bin" migrate-db --src "$input" --dump "$output"; then
            LOGI "导出完成：${output}。"
        else
            LOGE "导出失败。"
            return 1
        fi
    else
        [[ -z "$output" ]] && output="${input%.*}.db"
        if [[ "$output" == "$default_db" ]] && check_status > /dev/null 2>&1; then
            LOGE "面板运行期间拒绝覆盖正在使用的数据库（${default_db}）。"
            LOGE "请先停止面板（x-sail stop）或指定其他输出路径。"
            return 1
        fi
        if [[ -f "$output" ]]; then
            confirm "输出文件 ${output} 已存在并将被覆盖，是否继续？" "n" || return 0
            rm -f "$output"
        fi
        LOGI "正在从 SQL 文本重建 SQLite 数据库："
        echo -e "  ${green}${input}${plain} -> ${green}${output}${plain}"
        if "$bin" migrate-db --restore "$input" --out "$output"; then
            LOGI "恢复完成，已生成 ${output}。"
        else
            LOGE "恢复失败。"
            rm -f "$output"
            return 1
        fi
    fi
}

migrate_db_prompt() {
    local default_db="/etc/x-ui/x-ui.db"
    local input output
    echo -e "在 SQLite ${green}.db${plain} 与可移植 ${green}.dump${plain} 文件间互相转换（自动识别转换方向）。"
    read -rp "输入文件路径 [${default_db}]: " input
    input="${input:-$default_db}"
    read -rp "输出文件路径（留空则在同目录自动命名）: " output
    migrate_db "$input" "$output"
}

# 查看已保存的面板登录凭据（优先 /root/x-sail-credentials.txt，兼容旧文件与 install-result.env）
show_saved_credentials() {
    local found=0
    local cred_file=""
    for cand in /root/x-sail-credentials.txt /root/x-panel-credentials.txt; do
        if [[ -s "$cand" ]]; then
            cred_file="$cand"
            found=1
            echo -e "${green}已找到凭据文件：${cred_file}${plain}"
            echo ""
            cat "$cred_file"
            echo ""
            break
        fi
    done

    if [[ "$found" -eq 0 && -s "/etc/x-ui/install-result.env" ]]; then
        found=1
        echo -e "${green}未找到文本凭据文件，以下从 /etc/x-ui/install-result.env 读取：${plain}"
        echo "================================="
        (
            # shellcheck disable=SC1091
            source /etc/x-ui/install-result.env 2> /dev/null
            echo -e "🌐 登录地址: ${green}${XUI_ACCESS_URL:-未知}${plain}"
            echo -e "🔐 用户名:   ${green}${XUI_USERNAME:-未知}${plain}"
            echo -e "🔑 密码:     ${green}${XUI_PASSWORD:-未知}${plain}"
            echo -e "🔌 面板端口: ${green}${XUI_PANEL_PORT:-未知}${plain}"
            echo -e "🔗 访问路径: ${green}/${XUI_WEB_BASE_PATH:-}${plain}"
            [[ -n "${XUI_API_TOKEN:-}" ]] && echo -e "🪪 API Token: ${green}${XUI_API_TOKEN}${plain}"
        )
        echo "================================="
    fi

    if [[ "$found" -eq 0 ]]; then
        LOGW "未检测到已保存的本地凭据文件（/root/x-sail-credentials.txt 或 /etc/x-ui/install-result.env）。"
        echo -e "${yellow}提示：${plain}"
        echo -e "  1. 可执行 ${green}x-sail settings${plain}（或菜单 11）查看当前端口、访问路径与证书地址"
        echo -e "  2. 如忘记账号密码，可在主菜单选择 ${green}7. 重置用户名与密码${plain}"
    else
        echo -e "${yellow}提示：若安装后在网页内修改过密码/端口/路径，请以面板实时配置（x-sail settings）为准。${plain}"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

# 一键面板与节点诊断（服务/Xray/端口/入站/Reality密钥与回退/证书/防火墙/目标可达性/磁盘与错误日志）
run_panel_diagnostics() {
    local db_file="/etc/x-ui/x-ui.db"
    local db_env_file
    db_env_file="$(xui_env_file_path)"
    local is_pg=0
    if [[ -r "$db_env_file" ]] && grep -q '^XUI_DB_TYPE=postgres' "$db_env_file"; then
        is_pg=1
    fi

    local arch_name xray_bin=""
    arch_name="$(arch)"
    if [[ "$arch_name" == "armv5" || "$arch_name" == "armv6" || "$arch_name" == "armv7" ]]; then
        xray_bin="${xui_folder}/bin/xray-linux-arm32"
    else
        xray_bin="${xui_folder}/bin/xray-linux-${arch_name}"
    fi
    if [[ ! -x "$xray_bin" ]]; then
        xray_bin=$(find "${xui_folder}/bin" -maxdepth 1 -type f -name 'xray-linux-*' -perm -111 2> /dev/null | head -n 1 || true)
    fi

    _diag_ok()   { echo -e "${green}[OK]${plain} $*"; }
    _diag_warn() { echo -e "${yellow}[WARN]${plain} $*"; }
    _diag_err()  { echo -e "${red}[FAIL]${plain} $*"; }
    _diag_info() { echo -e "${blue}[INFO]${plain} $*"; }

    _diag_sql() {
        local sql="$1"
        [[ -f "$db_file" ]] || return 0
        if command -v sqlite3 > /dev/null 2>&1; then
            sqlite3 -noheader "$db_file" "$sql" 2> /dev/null
        elif command -v python3 > /dev/null 2>&1; then
            python3 - "$db_file" "$sql" << 'PY' 2> /dev/null
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
for row in con.execute(sys.argv[2]):
    print("|".join("" if v is None else str(v) for v in row))
PY
        fi
    }

    echo ""
    echo -e "${green}==================== X-Sail 一键诊断 ====================${plain}"
    echo "诊断时间: $(date '+%F %T %Z')"

    local pub_ip=""
    pub_ip=$(curl -fsS --max-time 6 https://api4.ipify.org 2> /dev/null || curl -fsS --max-time 6 https://ipv4.icanhazip.com 2> /dev/null || true)

    echo ""
    echo "---- 1. 面板服务与 SSL 证书 ----"
    if [[ "$release" == "alpine" ]]; then
        rc-service x-ui status > /dev/null 2>&1 && _diag_ok "x-ui 服务运行中 (OpenRC)" || _diag_err "x-ui 服务未运行"
    elif command -v systemctl > /dev/null 2>&1; then
        systemctl is-active x-ui > /dev/null 2>&1 && _diag_ok "x-ui 服务运行中 (systemd)" || _diag_err "x-ui 服务未运行"
    fi
    "${xui_folder}/x-ui" -v 2> /dev/null | sed 's/^/    版本: /'
    local show_out panel_port web_path cert_path
    show_out=$("${xui_folder}/x-ui" setting -show true 2> /dev/null | sed 's/\x1b\[[0-9;]*m//g' || true)
    panel_port=$(printf '%s\n' "$show_out" | awk '/^port:/ {print $2; exit}')
    web_path=$(printf '%s\n' "$show_out" | awk '/^webBasePath:/ {sub(/^webBasePath: ?/, ""); print; exit}')
    cert_path=$("${xui_folder}/x-ui" setting -getCert true 2> /dev/null | awk -F': ' '/^cert:/ {print $2; exit}' | tr -d '[:space:]')
    [[ -n "$panel_port" ]] && _diag_ok "面板端口: ${panel_port}   访问路径: ${web_path:-/}"
    if [[ "$is_pg" -eq 1 ]]; then
        _diag_info "数据库模式: PostgreSQL"
    else
        _diag_info "数据库模式: SQLite (${db_file})"
    fi
    if [[ -n "$cert_path" && -f "$cert_path" ]]; then
        if command -v openssl > /dev/null 2>&1; then
            local cert_end
            cert_end=$(openssl x509 -in "$cert_path" -noout -enddate 2> /dev/null | cut -d= -f2 || true)
            _diag_ok "SSL 证书已配置: ${cert_path}（到期: ${cert_end:-未知}）"
        else
            _diag_ok "SSL 证书已配置: ${cert_path}"
        fi
    else
        _diag_warn "未配置面板 SSL 证书（可运行 x-sail 选 20 申请）"
    fi

    echo ""
    echo "---- 2. Xray 内核 ----"
    local xray_pid=""
    xray_pid=$(pgrep -f 'xray-linux' | head -n 1 || true)
    if [[ -n "$xray_pid" ]]; then
        _diag_ok "xray 进程运行中 (PID ${xray_pid})"
    else
        _diag_err "xray 进程未运行"
    fi
    if [[ -n "$xray_bin" && -x "$xray_bin" && -f "${xui_folder}/bin/config.json" ]]; then
        local xray_test_log="/tmp/xsail-xray-test.$$.log"
        if "$xray_bin" -test -c "${xui_folder}/bin/config.json" > "$xray_test_log" 2>&1; then
            _diag_ok "xray 配置校验通过 (${xray_bin})"
        else
            _diag_err "xray 配置校验失败："
            tail -n 5 "$xray_test_log" | sed 's/^/      /'
        fi
        rm -f "$xray_test_log"
    else
        _diag_warn "未找到 xray 二进制或 bin/config.json，跳过配置校验"
    fi

    echo ""
    echo "---- 3. 监听端口 ----"
    if command -v ss > /dev/null 2>&1; then
        ss -lntp 2> /dev/null | awk 'NR==1 || /xray|x-ui/' | sed 's/^/    /'
    else
        _diag_warn "系统缺少 ss 命令，跳过端口监听检查"
    fi

    echo ""
    echo "---- 4. 入站与 Reality 参数 ----"
    local inb_rows=""
    if [[ "$is_pg" -eq 1 ]]; then
        _diag_info "当前为 PostgreSQL 模式，入站详情请在面板 Web 界面或 PostgreSQL 管理菜单中查看"
    else
        inb_rows=$(_diag_sql "SELECT id||'|'||port||'|'||protocol||'|'||ifnull(remark,'')||'|'||ifnull(json_extract(stream_settings,'\$.network'),'')||'|'||ifnull(json_extract(stream_settings,'\$.security'),'')||'|'||ifnull(json_extract(stream_settings,'\$.realitySettings.target'),'')||'|'||ifnull(json_extract(stream_settings,'\$.realitySettings.serverNames'),'')||'|'||ifnull(json_extract(stream_settings,'\$.realitySettings.shortIds'),'') FROM inbounds WHERE enable=1;")
        if [[ -z "$inb_rows" ]]; then
            _diag_warn "未读取到已启用的入站配置（可能尚未创建节点，或缺少 sqlite3/python3）"
        else
            printf '    %-4s %-7s %-8s %-12s %-8s %-8s %s\n' ID 端口 协议 备注 网络 安全 伪装目标
            while IFS='|' read -r id port proto remark net sec target snis sids; do
                printf '    %-4s %-7s %-8s %-12s %-8s %-8s %s\n' "$id" "$port" "$proto" "$remark" "$net" "$sec" "$target"
                [[ -n "${snis:-}" ]] && echo "         serverNames: ${snis}"
                [[ -n "${sids:-}" ]] && echo "         shortIds   : ${sids}"
            done <<< "$inb_rows"
        fi

        echo ""
        echo "---- 4b. Reality 密钥与客户端 UUID 核对 ----"
        if command -v python3 > /dev/null 2>&1 && [[ -f "$db_file" ]]; then
            python3 - "$db_file" "${xray_bin:-}" << 'PY'
import sqlite3, json, subprocess, sys
db, xray = sys.argv[1], sys.argv[2]
con = sqlite3.connect(db)
rows = con.execute("SELECT id, port, remark, settings, stream_settings FROM inbounds WHERE enable=1").fetchall()
found_reality = False
for i, port, remark, settings, ss in rows:
    try:
        d = json.loads(ss or '{}')
        s = json.loads(settings or '{}')
    except Exception:
        continue
    if d.get('security') != 'reality':
        continue
    found_reality = True
    rs = d.get('realitySettings') or {}
    priv = rs.get('privateKey') or ''
    stored_pub = (rs.get('settings') or {}).get('publicKey') or ''
    derived = ''
    if priv and xray:
        try:
            out = subprocess.run([xray, 'x25519', '-i', priv], capture_output=True, text=True, timeout=10).stdout
            for line in out.splitlines():
                low = line.lower()
                if low.startswith('password:') or low.startswith('public key'):
                    derived = line.split(':', 1)[1].strip()
        except Exception:
            pass
    print(f"  入站 #{i} 端口 {port} 备注 {remark}  目标 {rs.get('target')}")
    print(f"    SNI        : {rs.get('serverNames')}")
    print(f"    shortIds   : {rs.get('shortIds')}")
    print(f"    pbk(推导)  : {derived or '推导失败'}")
    print(f"    pbk(配置)  : {stored_pub}")
    if derived and stored_pub and derived != stored_pub:
        print("    ⚠ 推导公钥与配置不一致，建议在面板里重新生成密钥！")
    for c in (s.get('clients') or []):
        print(f"    客户端     : email={c.get('email')} uuid={c.get('id')} flow={c.get('flow', '')}")
if not found_reality:
    print("  当前无已启用的 Reality 入站。")
PY
        else
            _diag_warn "缺少 python3 或数据库文件，跳过密钥推导校验"
        fi

        echo ""
        echo "---- 5. Reality 回退自测（本机公网 IP 自连）----"
        if [[ -n "$pub_ip" && -n "$inb_rows" ]] && command -v openssl > /dev/null 2>&1; then
            local tested_reality=0
            while IFS='|' read -r id port proto remark net sec target snis sids; do
                [[ "$sec" != "reality" ]] && continue
                tested_reality=1
                local sni
                sni=$(echo "$snis" | tr -d '[]" ' | cut -d, -f1)
                [[ -z "$sni" ]] && continue
                local out
                out=$(timeout 12 openssl s_client -connect "${pub_ip}:${port}" -servername "$sni" < /dev/null 2>&1 | grep -E 'subject=|Verify return code|alert' | head -2 | tr '\n' ' ')
                if echo "$out" | grep -q 'subject='; then
                    _diag_ok "端口 ${port} (SNI ${sni}) Reality 回退正常 → ${out}"
                else
                    _diag_err "端口 ${port} (SNI ${sni}) Reality 回退失败 → ${out:-连接超时或被拦截}"
                fi
            done <<< "$inb_rows"
            [[ "$tested_reality" -eq 0 ]] && _diag_info "无启用中的 Reality 入站，跳过回退自测"
        else
            _diag_warn "缺少公网 IP、入站信息或 openssl，跳过回退自测"
        fi
    fi

    echo ""
    echo "---- 6. 本机防火墙 ----"
    if command -v ufw > /dev/null 2>&1 && ufw status 2> /dev/null | grep -q 'Status: active'; then
        _diag_ok "ufw 已启用"
        ufw status 2> /dev/null | sed -n '3,15p' | sed 's/^/    /'
    else
        _diag_info "ufw 未启用（未启用 = 本机不拦截，仍需确认云服务器安全组）"
    fi
    if command -v firewall-cmd > /dev/null 2>&1 && firewall-cmd --state > /dev/null 2>&1; then
        _diag_ok "firewalld 运行中"
        firewall-cmd --list-ports 2> /dev/null | sed 's/^/    已放行: /'
    fi
    command -v iptables > /dev/null 2>&1 && iptables -S INPUT 2> /dev/null | head -3 | sed 's/^/    iptables: /'

    echo ""
    echo "---- 7. Reality 常见伪装目标可达性（服务器侧）----"
    local bad_targets=0
    local target_spec h p
    for target_spec in tesla.com:443 sega.com:443 apple.com:443 icloud.com:443 lovelive-anime.jp:443 meta.com:443; do
        h="${target_spec%%:*}"
        p="${target_spec##*:}"
        if timeout 5 bash -c "cat < /dev/null > /dev/tcp/${h}/${p}" 2> /dev/null; then
            _diag_ok "${target_spec} 可达"
        else
            _diag_err "${target_spec} 不可达"
            bad_targets=$((bad_targets + 1))
        fi
    done

    echo ""
    echo "---- 8. 出网连通性、时间与磁盘 ----"
    curl -fsS -o /dev/null --max-time 8 https://www.google.com 2> /dev/null && _diag_ok "google.com 可访问" || _diag_warn "google.com 不可访问"
    _diag_info "服务器时间: $(date '+%F %T %Z')   公网 IP: ${pub_ip:-未知}"
    local root_pct
    root_pct=$(df -P / 2> /dev/null | awk 'NR==2 {print $5}')
    _diag_info "根分区使用率: ${root_pct:-未知}   journald: $(journalctl --disk-usage 2> /dev/null | grep -oE '[0-9.]+[KMG]' | head -1 || echo '未知')"

    echo ""
    echo "---- 9. 最近错误日志（最多 8 条）----"
    if command -v journalctl > /dev/null 2>&1; then
        local err_lines
        err_lines=$(journalctl -u x-ui -n 150 --no-pager 2> /dev/null | grep -iE 'error|failed|panic|refused|timeout|reality' | tail -n 8 || true)
        if [[ -n "$err_lines" ]]; then
            printf '%s\n' "$err_lines" | sed 's/^/    /'
        else
            _diag_ok "最近 150 条日志无明显错误"
        fi
    else
        _diag_info "系统无 journalctl，跳过日志扫描"
    fi

    echo ""
    echo -e "${green}==================== 诊断结论 ====================${plain}"
    local sample_ip="${pub_ip:-<服务器IP>}"
    local sample_port="${panel_port:-443}"
    if [[ "$bad_targets" -gt 0 ]]; then
        _diag_warn "有 ${bad_targets} 个 Reality 常见目标不可达：创建节点时请避开不可达域名。"
    else
        _diag_ok "服务器侧基础检查完成。若客户端仍无法连接，请按以下顺序排查："
    fi
    echo "  A. 云服务器控制台安全组是否放行了面板端口与节点入站端口（TCP/UDP）"
    echo "  B. 在本地测试端口连通性："
    echo "       Windows:     Test-NetConnection ${sample_ip} -Port ${sample_port}"
    echo "       macOS/Linux: nc -zv ${sample_ip} ${sample_port}"
    echo "  C. 检查客户端与服务器时间偏差（需小于 60 秒）"
    echo "  D. 确认客户端核心支持 Reality / Vision（v2rayN 6.x+ / v2rayNG 1.8+ / mihomo / sing-box）"
    echo "=================================================="

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

# Cloudflare WARP Socks5 / WireProxy 管理（宿主机级代理；面板 Web 端也内置了 WARP 出站）
warp_cloudflare() {
    echo ""
    echo -e "${green}════════ Cloudflare WARP Socks5 管理 ════════${plain}"
    echo -e "${yellow}提示：X-Sail Web 面板已内置 WARP 出站；此处用于管理宿主机 WireProxy Socks5 代理。${plain}"
    echo -e "${green}\t1.${plain} 安装 WARP Socks5 代理 (WireProxy)"
    echo -e "${green}\t2.${plain} 切换账户类型 (free / plus / team)"
    echo -e "${green}\t3.${plain} 开启 / 关闭 WireProxy"
    echo -e "${green}\t4.${plain} 查看 WARP 状态"
    echo -e "${green}\t5.${plain} 卸载 WARP"
    echo -e "${green}\t0.${plain} 返回主菜单"
    read -rp "请输入选项 [0-5]: " choice
    case "$choice" in
        0)
            show_menu
            return
            ;;
        1)
            bash <(curl -fsSL https://raw.githubusercontent.com/hamid-gh98/x-ui-scripts/main/install_warp_proxy.sh)
            ;;
        2)
            if command -v warp > /dev/null 2>&1; then
                warp a
            else
                LOGW "尚未安装 warp 命令，请先选择 1 安装 WARP Socks5 代理。"
            fi
            ;;
        3)
            if command -v warp > /dev/null 2>&1; then
                warp y
            else
                LOGW "尚未安装 warp 命令，请先选择 1 安装 WARP Socks5 代理。"
            fi
            ;;
        4)
            if command -v warp > /dev/null 2>&1; then
                warp status 2> /dev/null || warp s 2> /dev/null || systemctl status wireproxy --no-pager 2> /dev/null || true
            else
                LOGW "尚未安装 warp 命令，请先选择 1 安装 WARP Socks5 代理。"
            fi
            ;;
        5)
            if command -v warp > /dev/null 2>&1; then
                warp u
            else
                LOGW "未检测到已安装的 WARP。"
            fi
            ;;
        *)
            LOGE "无效选项，请输入 0-5 之间的数字。"
            ;;
    esac
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

show_usage() {
    echo -e "┌────────────────────────────────────────────────────────────────┐
│  ${blue}X-Sail 面板管理命令用法 (兼容 x-ui 命令):${plain}                      │
│                                                                │
│  ${blue}x-sail${plain}                     - 进入交互式中文管理菜单            │
│  ${blue}x-sail start${plain}               - 启动面板                         │
│  ${blue}x-sail stop${plain}                - 停止面板                         │
│  ${blue}x-sail restart${plain}             - 重启面板                         │
│  ${blue}x-sail restart-xray${plain}        - 重启 Xray                        │
│  ${blue}x-sail status${plain}              - 查看运行状态                     │
│  ${blue}x-sail settings${plain}            - 查看当前配置信息                 │
│  ${blue}x-sail enable${plain}              - 启用开机自启                     │
│  ${blue}x-sail disable${plain}             - 禁用开机自启                     │
│  ${blue}x-sail log${plain}                 - 查看日志与日志守卫               │
│  ${blue}x-sail log-guard${plain}           - 执行日志与磁盘守卫巡检/清理      │
│  ${blue}x-sail banlog${plain}              - 查看 Fail2ban 封禁日志           │
│  ${blue}x-sail creds${plain}               - 查看已保存的面板登录凭据         │
│  ${blue}x-sail diag${plain}                - 一键面板与节点连接诊断           │
│  ${blue}x-sail warp${plain}                - Cloudflare WARP Socks5 管理      │
│  ${blue}x-sail update${plain}              - 更新面板                         │
│  ${blue}x-sail update-dev${plain}          - 更新至 Dev 最新提交版            │
│  ${blue}x-sail update-all-geofiles${plain} - 更新全部 Geo 规则文件            │
│  ${blue}x-sail migrateDB [file]${plain}    - 转换 SQLite .db <-> .dump        │
│  ${blue}x-sail pgclient [ver]${plain}      - 升级 pg_dump/pg_restore 工具     │
│  ${blue}x-sail legacy${plain}              - 安装指定历史版本                 │
│  ${blue}x-sail install${plain}             - 安装面板                         │
│  ${blue}x-sail uninstall${plain}           - 卸载面板                         │
└────────────────────────────────────────────────────────────────┘"
}

show_menu() {
    echo -e "
╔────────────────────────────────────────────────╗
│  ${green}X-Sail 面板管理脚本（基于 v3.12）${plain}              │
│  ${green}0.${plain} 退出脚本                                   │
│────────────────────────────────────────────────│
│  ${green}1.${plain} 安装面板                                   │
│  ${green}2.${plain} 更新面板                                   │
│  ${green}3.${plain} 更新至 Dev 通道（最新提交）                │
│  ${green}4.${plain} 更新管理菜单                               │
│  ${green}5.${plain} 安装历史版本                               │
│  ${green}6.${plain} 卸载面板                                   │
│────────────────────────────────────────────────│
│  ${green}7.${plain} 重置用户名与密码                           │
│  ${green}8.${plain} 修改访问路径 (Web Base Path)               │
│  ${green}9.${plain} 重置面板设置                               │
│  ${green}10.${plain} 修改面板端口                              │
│  ${green}11.${plain} 查看当前面板设置                          │
│────────────────────────────────────────────────│
│  ${green}12.${plain} 启动面板                                  │
│  ${green}13.${plain} 停止面板                                  │
│  ${green}14.${plain} 重启面板                                  │
│  ${green}15.${plain} 仅重启 Xray                               │
│  ${green}16.${plain} 查看运行状态                              │
│  ${green}17.${plain} 日志管理（含日志与磁盘守卫）              │
│────────────────────────────────────────────────│
│  ${green}18.${plain} 启用开机自启                              │
│  ${green}19.${plain} 禁用开机自启                              │
│────────────────────────────────────────────────│
│  ${green}20.${plain} SSL 证书管理（含域名与 6 天 IP 证书）     │
│  ${green}21.${plain} Cloudflare DNS 泛域名证书                 │
│  ${green}22.${plain} IP 限制管理 (Fail2ban)                    │
│  ${green}23.${plain} 防火墙管理                                │
│  ${green}24.${plain} SSH 端口转发管理                          │
│  ${green}25.${plain} PostgreSQL 数据库管理                     │
│────────────────────────────────────────────────│
│  ${green}26.${plain} BBR 拥塞控制管理                          │
│  ${green}27.${plain} 更新 Geo 规则文件                         │
│  ${green}28.${plain} Speedtest 测速 (Ookla)                    │
│  ${green}29.${plain} Librespeed 测速                           │
│────────────────────────────────────────────────│
│  ${green}30.${plain} 查看已保存的面板凭据                      │
│  ${green}31.${plain} 一键面板与节点诊断                        │
│  ${green}32.${plain} Cloudflare WARP Socks5 管理               │
╚────────────────────────────────────────────────╝
"
    show_status
    echo && read -rp "请输入选项 [0-32]: " num

    case "${num}" in
        0)
            exit 0
            ;;
        1)
            check_uninstall && install
            ;;
        2)
            check_install && update
            ;;
        3)
            check_install && update_dev
            ;;
        4)
            check_install && update_menu
            ;;
        5)
            check_install && legacy_version
            ;;
        6)
            check_install && uninstall
            ;;
        7)
            check_install && reset_user
            ;;
        8)
            check_install && reset_webbasepath
            ;;
        9)
            check_install && reset_config
            ;;
        10)
            check_install && set_port
            ;;
        11)
            check_install && check_config
            ;;
        12)
            check_install && start
            ;;
        13)
            check_install && stop
            ;;
        14)
            check_install && restart
            ;;
        15)
            check_install && restart_xray
            ;;
        16)
            check_install && status
            ;;
        17)
            check_install && show_log
            ;;
        18)
            check_install && enable
            ;;
        19)
            check_install && disable
            ;;
        20)
            ssl_cert_issue_main
            ;;
        21)
            ssl_cert_issue_CF
            ;;
        22)
            iplimit_main
            ;;
        23)
            firewall_menu
            ;;
        24)
            SSH_port_forwarding
            ;;
        25)
            postgresql_menu
            ;;
        26)
            bbr_menu
            ;;
        27)
            update_geo
            ;;
        28)
            run_speedtest
            ;;
        29)
            run_librespeed
            ;;
        30)
            show_saved_credentials
            ;;
        31)
            check_install && run_panel_diagnostics
            ;;
        32)
            warp_cloudflare
            ;;
        *)
            LOGE "请输入正确的数字选项 [0-32]"
            ;;
    esac
}

if [[ $# -gt 0 ]]; then
    case $1 in
        "start")
            check_install 0 && start 0
            ;;
        "stop")
            check_install 0 && stop 0
            ;;
        "restart")
            check_install 0 && restart 0
            ;;
        "restart-xray")
            check_install 0 && restart_xray 0
            ;;
        "status")
            check_install 0 && status 0
            ;;
        "settings")
            check_install 0 && check_config 0
            ;;
        "enable")
            check_install 0 && enable 0
            ;;
        "disable")
            check_install 0 && disable 0
            ;;
        "log")
            check_install 0 && show_log 0
            ;;
        "log-guard")
            run_log_guard "${2:-}"
            ;;
        "banlog")
            check_install 0 && show_banlog 0
            ;;
        "creds")
            show_saved_credentials 0
            ;;
        "diag")
            check_install 0 && run_panel_diagnostics 0
            ;;
        "warp")
            warp_cloudflare 0
            ;;
        "setup-fail2ban")
            setup_fail2ban_for_lifecycle "${2:-update}"
            ;;
        "update")
            check_install 0 && update 0
            ;;
        "update-dev")
            check_install 0 && update_dev 0
            ;;
        "legacy")
            check_install 0 && legacy_version 0
            ;;
        "install")
            check_uninstall 0 && install 0
            ;;
        "uninstall")
            check_install 0 && uninstall 0
            ;;
        "update-all-geofiles")
            geo_updated=0
            if check_install 0 && update_all_geofiles 0; then
                [[ $geo_updated -eq 0 ]] || restart 0
            fi
            ;;
        "migrateDB")
            migrate_db "$2" "$3"
            ;;
        "pgclient")
            pg_upgrade_client "$2"
            ;;
        *) show_usage ;;
    esac
else
    show_menu
fi
