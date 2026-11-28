# ─── 生成参数 ────────────────────────────────────────────────
generate_params() {
    info "生成安全参数..."
    UUID=$(run_singbox generate uuid)
    SHORT_ID=$(random_hex 4)

    local keypair
    keypair=$(run_singbox generate reality-keypair)
    PRIVATE_KEY=$(echo "$keypair" | grep -i "PrivateKey" | awk '{print $NF}')
    PUBLIC_KEY=$(echo "$keypair" | grep -i "PublicKey"  | awk '{print $NF}')

    REALITY_PORT=${REALITY_PORT:-$(select_random_available_tcp_port)}
    # Reality 承载内核：singbox(默认) 或 xray。可通过环境变量 REALITY_BACKEND=xray 选择。
    REALITY_BACKEND="${REALITY_BACKEND:-singbox}"
    # 新安装先保持为空，由安装流程按连续握手结果选择；探测失败不回退默认 SNI。
    REALITY_SNI="${REALITY_SNI:-}"
    REALITY_SNI_CUSTOM=""
    WS_PORT=8080
    WS_PATH="/${SHORT_ID}"
    NODE_NAME=${NODE_NAME:-"sing-box-vps"}
    SUB_TOKEN=$(random_hex 16)
    SUBSCRIPTION_PORT=${SUBSCRIPTION_PORT:-24630}
    ARGO_DOMAIN=""
    ARGO_TOKEN=""
    ARGO_ENABLED="false"
    ARGO_BEST_CF_DOMAIN=""
    ARGO_BEST_CF_DOMAIN_IPV4=""
    ARGO_BEST_CF_DOMAIN_IPV6=""
    ARGO_CF_CACHE_DOMAIN=""
    ARGO_CF_CACHE_VERSION=""
    LINK_IPV4_SELECTION="all"
    PUBLIC_IPV4_OVERRIDE=""
    NAT_MODE="false"
    REALITY_PUBLIC_PORT="${REALITY_PORT}"

    # Hysteria2 参数
    HY2_PORT=${HY2_PORT:-${HY2_DEFAULT_PORT}}
    HY2_PASSWORD=$(random_base64 16)
    HY2_SNI="${HY2_DEFAULT_SNI}"
    HY2_MASQUERADE_URL="${HY2_DEFAULT_MASQUERADE_URL}"
    HY2_ENABLED="false"

    # 标准 SOCKS5 代理参数。默认关闭，启用后使用独立 TCP 端口与账号密码。
    SOCKS_PORT=${SOCKS_PORT:-$(select_random_available_tcp_port \
        "$REALITY_PORT" "$WS_PORT" "$SUBSCRIPTION_PORT")}
    SOCKS_PUBLIC_PORT="${SOCKS_PORT}"
    SOCKS_USERNAME="proxy-${SHORT_ID}"
    SOCKS_PASSWORD=$(random_hex 16)
    SOCKS_ENABLED="false"

    # 出站 IP 优先级，可通过环境变量 OUTBOUND_IP_STRATEGY=prefer_ipv6 等在安装时指定。
    OUTBOUND_IP_STRATEGY="${OUTBOUND_IP_STRATEGY:-default}"
    if ! is_valid_outbound_ip_strategy "$OUTBOUND_IP_STRATEGY"; then
        warn "无效的 OUTBOUND_IP_STRATEGY=${OUTBOUND_IP_STRATEGY}，已使用默认出站策略"
        OUTBOUND_IP_STRATEGY="default"
    fi

    success "参数生成完成"
}

# 仅供新安装使用；旧配置加载不应用这些默认值。
prompt_install_protocols() {
    local network_mode="$1" choice default_argo protocol selected_argo selected_socks selected_hy2 valid
    local -a protocols=()
    case "$network_mode" in
        ipv4-only|dual-stack) default_argo="false" ;;
        ipv6-only) default_argo="true" ;;
        *) warn "未确认网络类型，无法设置安装默认协议"; return 1 ;;
    esac
    while true; do
        menu_header "安装节点 / 2. 选择协议"
        menu_section "基础协议"
        echo "  网络类型: ${network_mode}"
        echo "  [✓] Reality (基础功能)"
        menu_section "可选协议 · 可多选，如 1,3"
        menu_item 1 "Argo 隧道"
        menu_item 2 "SOCKS5 代理"
        menu_item 3 "Hysteria2" "UDP 直连"
        menu_item 4 "仅 Reality" "不启用可选协议"
        [[ "$network_mode" == "ipv6-only" ]] && echo "  本地只有 IPv4 时需启用 Argo，并使用 Argo 节点。"
        echo "  Enter 使用推荐组合 ($( [[ "$default_argo" == true ]] && printf 'Reality + Argo' || printf '仅 Reality' ))。"
        menu_back "取消安装"
        prompt_read choice "  请选择协议: " || return 1
        choice="${choice//[[:space:]]/}"
        choice="${choice//，/,}"
        selected_argo=false; selected_socks=false; selected_hy2=false
        case "$choice" in
            "") selected_argo="$default_argo" ;;
            0) return 1 ;;
            4) ;;
            *)
                if [[ ! "$choice" =~ ^[123](,[123]){0,2}$ ]]; then
                    warn "请选择 1、2、3 的组合，或输入 4 仅使用 Reality"
                    continue
                fi
                IFS=, read -r -a protocols <<< "$choice"
                valid=true
                for protocol in "${protocols[@]}"; do
                    case "$protocol" in
                        1) [[ "$selected_argo" == true ]] && valid=false; selected_argo=true ;;
                        2) [[ "$selected_socks" == true ]] && valid=false; selected_socks=true ;;
                        3) [[ "$selected_hy2" == true ]] && valid=false; selected_hy2=true ;;
                    esac
                done
                if [[ "$valid" != true ]]; then
                    warn "同一协议只需选择一次"
                    continue
                fi
                ;;
        esac
        ARGO_ENABLED="$selected_argo"
        SOCKS_ENABLED="$selected_socks"
        HY2_ENABLED="$selected_hy2"
        return 0
    done
}

detect_install_network() {
    local choice
    while true; do
        reset_public_ip_cache
        if refresh_public_ip_stack; then
            INSTALL_NETWORK_MODE="$IP_STACK_MODE"
            return 0
        fi
        warn "公网网络检测失败，请重试或手动指定类型。"
        menu_header "安装节点 / 2. 网络类型"
        menu_section "检测失败 · 手动指定或重试"
        menu_item 1 "重新检测"
        menu_item 2 "IPv4-only"
        menu_item 3 "IPv6-only"
        menu_item 4 "双栈"
        menu_back "取消安装"
        prompt_menu_choice choice "  请选择: " "0 1 2 3 4" || return 1
        case "$choice" in
            0) return 1 ;;
            1) continue ;;
            2) INSTALL_NETWORK_MODE="ipv4-only"; return 0 ;;
            3) INSTALL_NETWORK_MODE="ipv6-only"; return 0 ;;
            4) INSTALL_NETWORK_MODE="dual-stack"; return 0 ;;
            *) warn "请输入 1-4" ;;
        esac
    done
}

# ─── TLS 证书生成 (Hysteria2) ────────────────────────────────
generate_tls_cert() {
    local key_file="${CONFIG_DIR}/server.key"
    local cert_file="${CONFIG_DIR}/server.crt"

    is_hy2_enabled || return 0

    if [[ -f "$key_file" && -f "$cert_file" ]]; then
        info "TLS 证书已存在，跳过生成"
        return
    fi

    if ! command -v openssl &>/dev/null; then
        HY2_ENABLED="false"
        warn "未检测到 openssl，跳过 Hysteria2 证书生成；本次部署将仅启用 Reality / Argo"
        return 0
    fi

    info "生成自签 TLS 证书 (Hysteria2)..."
    if ! openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
        -keyout "$key_file" -out "$cert_file" \
        -days 3650 -nodes -subj "/CN=${HY2_SNI}" 2>/dev/null; then
        HY2_ENABLED="false"
        warn "Hysteria2 证书生成失败；本次部署将仅启用 Reality / Argo"
        return 0
    fi
    chmod 600 "$key_file" "$cert_file"
    HY2_ENABLED="true"
    success "TLS 自签证书已生成 (有效期 10 年)"
}

is_hy2_enabled() {
    [[ "${HY2_ENABLED:-false}" == "true" ]]
}

is_socks_enabled() {
    [[ "${SOCKS_ENABLED:-false}" == "true" ]]
}

# ─── 端口 / 防火墙检查 ───────────────────────────────────────
validate_port() {
    local port=$1
    local label=$2

    if [[ ! "$port" =~ ^[0-9]+$ ]]; then
        warn "${label} 端口必须是数字: ${port}"
        return 1
    fi
    port="${port#"${port%%[!0]*}"}"
    port="${port:-0}"
    if (( ${#port} > 5 )) || (( 10#$port < 1 || 10#$port > 65535 )); then
        warn "${label} 端口超出范围 (1-65535): ${port}"
        return 1
    fi
    return 0
}

get_port_listeners() {
    local port=$1
    local proto=$2

    if command -v ss &>/dev/null; then
        if [[ "$proto" == "tcp" ]]; then
            ss -H -ltnp "( sport = :${port} )" 2>/dev/null || true
        else
            ss -H -lunp "( sport = :${port} )" 2>/dev/null || true
        fi
        return 0
    fi

    if command -v netstat &>/dev/null; then
        if [[ "$proto" == "tcp" ]]; then
            netstat -lntp 2>/dev/null | awk -v p=":${port}$" '$4 ~ p'
        else
            netstat -lnup 2>/dev/null | awk -v p=":${port}$" '$4 ~ p'
        fi
        return 0
    fi

    if command -v lsof &>/dev/null; then
        if [[ "$proto" == "tcp" ]]; then
            lsof -nP -iTCP:"$port" -sTCP:LISTEN 2>/dev/null || true
        else
            lsof -nP -iUDP:"$port" 2>/dev/null || true
        fi
        return 0
    fi

    warn "未找到 ss/netstat/lsof，跳过 ${proto^^} 端口占用检查"
    return 0
}

verify_reality_local_listener() {
    local listeners
    if ! command -v ss &>/dev/null && ! command -v netstat &>/dev/null && ! command -v lsof &>/dev/null; then
        warn "无法检测 Reality 本机监听端口：缺少 ss/netstat/lsof"
        return 1
    fi
    listeners=$(get_port_listeners "$REALITY_PORT" tcp)
    if [[ -z "$listeners" ]]; then
        warn "Reality 未在本机 ${REALITY_PORT}/TCP 监听"
        return 1
    fi
}

select_random_available_tcp_port() {
    local candidate listeners reserved conflict

    for _ in $(seq 1 100); do
        candidate=$((10000 + (((RANDOM << 15) | RANDOM) % 55536)))
        case "$candidate" in
            24630) continue ;;
        esac
        conflict=false
        for reserved in "$@"; do
            if [[ -n "$reserved" && "$candidate" == "$reserved" ]]; then
                conflict=true
                break
            fi
        done
        [[ "$conflict" == "false" ]] || continue
        listeners=$(get_port_listeners "$candidate" tcp 2>/dev/null || true)
        [[ -z "$listeners" ]] || continue
        printf '%s\n' "$candidate"
        return 0
    done

    # 极端环境下无法读取监听表时仍给出稳定的高位默认值，后续端口校验会再次确认。
    printf '28805\n'
}

assert_port_available() {
    local port=$1
    local proto=$2
    local label=$3
    local listeners

    listeners=$(get_port_listeners "$port" "$proto")
    if [[ -n "$listeners" ]]; then
        warn "${label} 需要的 ${proto^^} 端口 ${port} 已被占用:"
        echo "$listeners" | head -n 3
        return 1
    fi
    success "${label} 使用的 ${proto^^} 端口 ${port} 当前可绑定"
    return 0
}

detect_firewall_backend() {
    local ufw_status
    local iptables_input

    if command -v ufw &>/dev/null; then
        ufw_status=$(ufw status 2>/dev/null | head -n 1 || true)
        if [[ "$ufw_status" =~ [Ss]tatus:\ active ]]; then
            echo "ufw"
            return 0
        fi
    fi

    if command -v firewall-cmd &>/dev/null; then
        if [[ "$(firewall-cmd --state 2>/dev/null || true)" == "running" ]]; then
            echo "firewalld"
            return 0
        fi
    fi

    if command -v iptables &>/dev/null; then
        iptables_input=$(iptables -S INPUT 2>/dev/null || true)
        if [[ -n "$iptables_input" ]] && echo "$iptables_input" | grep -Eq '^-P INPUT (DROP|REJECT)$|^-A INPUT '; then
            echo "iptables"
            return 0
        fi
    fi

    echo "none"
}

firewall_backend_label() {
    case "$1" in
        ufw) echo "UFW" ;;
        firewalld) echo "firewalld" ;;
        iptables) echo "iptables" ;;
        *) echo "none" ;;
    esac
}

firewall_port_open() {
    local backend=$1
    local port=$2
    local proto=$3

    case "$backend" in
        ufw)
            ufw status 2>/dev/null | grep -Eq "(^|[[:space:]])${port}/${proto}([[:space:]]|$).*ALLOW"
            ;;
        firewalld)
            firewall-cmd --query-port="${port}/${proto}" 2>/dev/null | grep -qx 'yes' || \
                firewall-cmd --permanent --query-port="${port}/${proto}" 2>/dev/null | grep -qx 'yes'
            ;;
        iptables)
            iptables -C INPUT -p "$proto" --dport "$port" -j ACCEPT 2>/dev/null
            ;;
        none)
            return 1
            ;;
        *)
            return 1
            ;;
    esac
}

# ─── 防火墙放行 ──────────────────────────────────────────────
open_firewall() {
    local port=$1
    local backend=$2
    shift 2 || true
    local protocol
    local protocols=("$@")

    if [[ -z "${backend:-}" ]]; then
        backend=$(detect_firewall_backend)
    fi
    if [[ ${#protocols[@]} -eq 0 ]]; then
        protocols=(tcp udp)
    fi

    if [[ "$backend" == "none" ]]; then
        warn "未检测到启用中的 UFW / firewalld / iptables 规则，跳过本机自动放行端口 ${port}"
        return 0
    fi

    info "检测到防火墙方案: $(firewall_backend_label "$backend")，检查端口 ${port} 放行状态"

    for protocol in "${protocols[@]}"; do
        if firewall_port_open "$backend" "$port" "$protocol"; then
            info "端口 ${port}/${protocol} 已放行"
            continue
        fi

        info "放行端口 ${port}/${protocol}..."
        case "$backend" in
            ufw)
                ufw allow "${port}/${protocol}" >/dev/null 2>&1
                ;;
            firewalld)
                firewall-cmd --permanent --add-port="${port}/${protocol}" >/dev/null 2>&1
                firewall-cmd --reload >/dev/null 2>&1
                ;;
            iptables)
                iptables -C INPUT -p "$protocol" --dport "$port" -j ACCEPT 2>/dev/null || \
                    iptables -I INPUT -p "$protocol" --dport "$port" -j ACCEPT >/dev/null 2>&1
                ;;
        esac

        if firewall_port_open "$backend" "$port" "$protocol"; then
            success "端口 ${port}/${protocol} 已通过 $(firewall_backend_label "$backend") 放行"
        else
            warn "端口 ${port}/${protocol} 放行失败，请手动检查 $(firewall_backend_label "$backend") 规则"
            return 1
        fi
    done

    return 0
}

open_service_ports() {
    local backend
    backend=$(detect_firewall_backend)

    [[ -n "${REALITY_PORT:-}" ]] && open_firewall "$REALITY_PORT" "$backend" tcp || return 1
    if is_hy2_enabled && [[ -n "${HY2_PORT:-}" ]]; then
        open_firewall "$HY2_PORT" "$backend" udp || return 1
    fi
    if is_socks_enabled && [[ -n "${SOCKS_PORT:-}" ]]; then
        open_firewall "$SOCKS_PORT" "$backend" tcp || return 1
    fi
    return 0
}

validate_service_ports() {
    local old_reality_port=${1:-}
    local old_hy2_port=${2:-}
    local old_subscription_port=${3:-}
    local should_open_firewall=${4:-true}
    local old_socks_port=${5:-}

    validate_port "${REALITY_PORT:-}" "Reality" || return 1
    if argo_enabled; then
        validate_port "${WS_PORT:-}" "VLESS-WS" || return 1
    fi
    if is_hy2_enabled; then
        validate_port "${HY2_PORT:-}" "Hysteria2" || return 1
    fi
    if is_socks_enabled; then
        validate_port "${SOCKS_PORT:-}" "SOCKS5" || return 1
    fi
    if argo_enabled; then
        validate_port "${SUBSCRIPTION_PORT:-}" "订阅服务" || return 1
    fi

    if argo_enabled && [[ "${REALITY_PORT}" == "${WS_PORT}" ]]; then
        warn "Reality 端口 ${REALITY_PORT}/TCP 与 VLESS-WS 内部端口 ${WS_PORT}/TCP 冲突"
        return 1
    fi
    if argo_enabled && [[ "${SUBSCRIPTION_PORT}" == "${REALITY_PORT}" || "${SUBSCRIPTION_PORT}" == "${WS_PORT}" ]]; then
        warn "订阅服务端口 ${SUBSCRIPTION_PORT}/TCP 与现有 TCP 服务端口冲突"
        return 1
    fi
    if is_socks_enabled; then
        if [[ "${SOCKS_PORT}" == "${REALITY_PORT}" ]]; then
            warn "SOCKS5 端口 ${SOCKS_PORT}/TCP 与 Reality 端口冲突"
            return 1
        fi
        if argo_enabled && [[ "${SOCKS_PORT}" == "${WS_PORT}" || "${SOCKS_PORT}" == "${SUBSCRIPTION_PORT}" ]]; then
            warn "SOCKS5 端口 ${SOCKS_PORT}/TCP 与现有 TCP 服务端口冲突"
            return 1
        fi
    fi

    if [[ -z "$old_reality_port" || "$REALITY_PORT" != "$old_reality_port" ]]; then
        assert_port_available "$REALITY_PORT" "tcp" "Reality" || return 1
    else
        info "Reality 端口未变化，跳过占用检查"
    fi

    if is_hy2_enabled && [[ -z "$old_hy2_port" || "$HY2_PORT" != "$old_hy2_port" ]]; then
        assert_port_available "$HY2_PORT" "udp" "Hysteria2" || return 1
    elif is_hy2_enabled; then
        info "Hysteria2 端口未变化，跳过占用检查"
    fi

    if argo_enabled && [[ -z "$old_reality_port" ]]; then
        assert_port_available "$WS_PORT" "tcp" "VLESS-WS" || return 1
    fi

    if argo_enabled; then
        if [[ -z "$old_subscription_port" || "$SUBSCRIPTION_PORT" != "$old_subscription_port" ]]; then
            assert_port_available "$SUBSCRIPTION_PORT" "tcp" "订阅服务" || return 1
        else
            info "订阅服务端口未变化，跳过占用检查"
        fi
    fi

    if is_socks_enabled; then
        if [[ -z "$old_socks_port" || "$SOCKS_PORT" != "$old_socks_port" ]]; then
            assert_port_available "$SOCKS_PORT" "tcp" "SOCKS5" || return 1
        else
            info "SOCKS5 端口未变化，跳过占用检查"
        fi
    fi

    if [[ "$should_open_firewall" == "true" ]]; then
        open_service_ports || return 1
    fi
    return 0
}

prompt_port_value() {
    local __var_name=$1
    local label=$2
    local current=$3
    local prompt=$4
    local allow_cancel=${5:-false}
    local input candidate

    while true; do
        prompt_read input "$prompt" || return 1
        if [[ "$allow_cancel" == true && "$input" == 0 ]]; then return 1; fi
        candidate="${input:-$current}"
        if validate_port "$candidate" "$label"; then
            candidate="${candidate#"${candidate%%[!0]*}"}"
            printf -v "$__var_name" '%s' "$candidate"
            return 0
        fi
        warn "请重新输入 ${label} 端口"
    done
}

prompt_hy2_port() {
    prompt_port_value "$1" "Hysteria2" "$HY2_PORT" \
        "  本机 UDP 端口 [${HY2_PORT}]，输入 0 返回: " true
}

show_port_confirmation() {
    menu_header "${PORT_CONFIRM_TITLE:-安装节点 / 3. 端口确认}"
    menu_section "本机监听"
    echo -e "  Reality:      ${BOLD}${REALITY_PORT}/TCP${NC}"
    if ! is_hy2_enabled; then
        echo -e "  Hysteria2:    ${DIM}未启用${NC}"
    elif [[ "${HY2_PORT}" == "${REALITY_PORT}" ]]; then
        echo -e "  Hysteria2:    ${BOLD}${HY2_PORT}/UDP${NC} ${DIM}(与 Reality 共用端口号，协议不同)${NC}"
    else
        echo -e "  Hysteria2:    ${BOLD}${HY2_PORT}/UDP${NC}"
    fi
    if is_socks_enabled; then
        echo -e "  SOCKS5:       ${BOLD}${SOCKS_PORT}/TCP${NC}"
    else
        echo -e "  SOCKS5:       ${DIM}未启用${NC}"
    fi
    if argo_enabled; then
        menu_section "订阅"
        echo -e "  订阅服务:     ${BOLD}${SUBSCRIPTION_PORT}/TCP${NC} ${DIM}(仅本机/Argo 使用)${NC}"
    fi
    menu_section "本机防火墙"
    echo -e "  监听端口: ${BOLD}${REALITY_PORT}/TCP${NC}$(is_hy2_enabled && printf ', %s/UDP' "$HY2_PORT")$(is_socks_enabled && printf ', %s/TCP' "$SOCKS_PORT")"
    echo ""
}

confirm_port_selection() {
    local input

    show_port_confirmation
    while true; do
        prompt_read input "  按 Enter 确认，输入 0 返回修改: " || return 1
        case "$input" in
            "") return 0 ;;
            0|r|R) return 1 ;;
            *) warn "请按 Enter 确认，或输入 0 返回修改" ;;
        esac
    done
}

public_ipv4_override_label() {
    if [[ -n "${PUBLIC_IPV4_OVERRIDE:-}" ]]; then
        printf '%s' "$PUBLIC_IPV4_OVERRIDE"
    else
        printf '自动检测'
    fi
}

prompt_public_ipv4_override_optional() {
    local input

    while true; do
        prompt_read input "  请输入用于直连链接的公网 IPv4 (留空跳过): " || return 1
        [[ -z "$input" ]] && return 1
        if is_valid_public_ipv4_for_link "$input"; then
            PUBLIC_IPV4_OVERRIDE="$input"
            LINK_IPV4_SELECTION="all"
            reset_public_ip_cache
            success "已设置直连公网 IPv4 覆盖: ${PUBLIC_IPV4_OVERRIDE}"
            return 0
        fi
        warn "无效的公网 IPv4。请勿填写私网、回环、CGNAT、多播或保留地址。"
    done
}

prompt_public_ipv4_override() {
    local choice input

    menu_header "网络设置 / 直连公网 IPv4"
    menu_section "当前覆盖值: $(public_ipv4_override_label)"
    echo -e "  ${DIM}该值仅用于生成 Reality/Hysteria2 直连分享链接和订阅内容，不会修改服务端监听配置。${NC}"
    menu_item 1 "设置或修改覆盖 IPv4"
    menu_item 2 "清除覆盖并恢复自动检测"
    menu_back "取消"
    prompt_menu_choice choice "  请选择 [0]: " "0 1 2" 0 || return 1

    case "$choice" in
        1)
            while true; do
                prompt_read input "  请输入用于直连链接的公网 IPv4: " || return 1
                if is_valid_public_ipv4_for_link "$input"; then
                    PUBLIC_IPV4_OVERRIDE="$input"
                    LINK_IPV4_SELECTION="all"
                    reset_public_ip_cache
                    success "已设置直连公网 IPv4 覆盖: ${PUBLIC_IPV4_OVERRIDE}"
                    return 0
                fi
                warn "无效的公网 IPv4。请勿填写私网、回环、CGNAT、多播或保留地址。"
            done
            ;;
        2)
            PUBLIC_IPV4_OVERRIDE=""
            LINK_IPV4_SELECTION="all"
            reset_public_ip_cache
            success "已清除直连公网 IPv4 覆盖，恢复自动检测。"
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# 返回 1 表示取消或 EOF，返回 2 表示当前没有可用的多 IPv4 选择。
prompt_ipv4_link_selection_if_multiple() {
    local count input index ip selected all_option default_option=1 choices="0"

    if [[ -n "${PUBLIC_IPV4_OVERRIDE:-}" ]]; then
        warn "当前已设置直连公网 IPv4 覆盖，多 IPv4 链接策略暂不生效。请先清除覆盖值。"
        return 2
    fi
    refresh_public_ip_stack || return 2
    count=$(public_ipv4_candidate_count)
    if (( count <= 1 )); then
        return 2
    fi

    menu_header "多 IPv4 链接策略"
    menu_section "检测到多个 IPv4"
    echo -e "  检测到多个 IPv4: ${BOLD}$(public_ipv4_display)${NC}"
    index=1
    while IFS= read -r ip; do
        [[ -n "$ip" ]] || continue
        if [[ "$ip" == "${LINK_IPV4_SELECTION:-all}" ]]; then
            default_option=$index
        fi
        if [[ "$ip" == "${LINK_IPV4_SELECTION:-all}" ]]; then
            menu_item "$index" "仅启用 ${ip}" "当前"
        elif (( index == 1 )); then
            menu_item "$index" "仅启用 ${ip}" "推荐"
        else
            menu_item "$index" "仅启用 ${ip}"
        fi
        choices+=" $index"
        index=$((index + 1))
    done <<< "$PUBLIC_IPV4_LIST"
    all_option=$index
    menu_item "$all_option" "全部启用" "$( [[ "${LINK_IPV4_SELECTION:-all}" == all ]] && printf '当前' || true )"
    choices+=" $all_option"
    [[ "${LINK_IPV4_SELECTION:-all}" == all ]] && default_option=$all_option
    menu_back
    prompt_menu_choice input "  请选择 [${default_option}]: " "$choices" "$default_option" || return 1
    [[ "$input" == 0 ]] && return 1

    if (( input < all_option )); then
        selected=$(printf '%s\n' "$PUBLIC_IPV4_LIST" | sed -n "${input}p")
        LINK_IPV4_SELECTION="$selected"
    elif [[ "$input" == "$all_option" ]]; then
        LINK_IPV4_SELECTION="all"
    fi

    info "已选择 IPv4 链接策略: $(link_ipv4_selection_label)"
    return 0
}

show_external_access_requirements() {
    menu_section "本机监听"
    echo -e "  Reality:      ${BOLD}${REALITY_PORT}/TCP${NC}"
    if is_hy2_enabled; then
        echo -e "  Hysteria2:    ${BOLD}${HY2_PORT}/UDP${NC}"
    else
        echo -e "  Hysteria2:    ${DIM}未启用${NC}"
    fi
    if is_socks_enabled; then
        echo -e "  SOCKS5:       ${BOLD}${SOCKS_PORT}/TCP${NC}"
    else
        echo -e "  SOCKS5:       ${DIM}未启用${NC}"
    fi
    if argo_enabled; then
        echo -e "  订阅服务:     ${BOLD}127.0.0.1:${SUBSCRIPTION_PORT}/TCP${NC}"
    fi
    echo ""
}

# ─── sing-box 配置生成 ───────────────────────────────────────
write_singbox_config() {
    # 关键变量校验: 防止空值写入配置导致 sing-box 崩溃
    local missing=""
    [[ -z "${UUID:-}" ]]        && missing+="UUID "
    [[ -z "${REALITY_PORT:-}" ]] && missing+="REALITY_PORT "
    [[ -z "${REALITY_SNI:-}" ]] && missing+="REALITY_SNI "
    [[ -z "${PRIVATE_KEY:-}" ]] && missing+="PRIVATE_KEY "
    [[ -z "${SHORT_ID:-}" ]]    && missing+="SHORT_ID "
    if argo_enabled; then
        [[ -z "${WS_PORT:-}" ]] && missing+="WS_PORT "
        [[ -z "${WS_PATH:-}" ]] && missing+="WS_PATH "
    fi
    if is_hy2_enabled; then
        [[ -z "${HY2_PORT:-}" ]]    && missing+="HY2_PORT "
        [[ -z "${HY2_PASSWORD:-}" ]] && missing+="HY2_PASSWORD "
        [[ -z "${HY2_SNI:-}" ]]     && missing+="HY2_SNI "
    fi
    if is_socks_enabled; then
        [[ -z "${SOCKS_PORT:-}" ]]     && missing+="SOCKS_PORT "
        [[ -z "${SOCKS_USERNAME:-}" ]] && missing+="SOCKS_USERNAME "
        [[ -z "${SOCKS_PASSWORD:-}" ]] && missing+="SOCKS_PASSWORD "
    fi
    if [[ -n "$missing" ]]; then
        error "配置生成失败: 以下关键变量为空: ${missing}"
    fi
    local outbound_ip_strategy="${OUTBOUND_IP_STRATEGY:-default}"
    if ! is_valid_outbound_ip_strategy "$outbound_ip_strategy"; then
        error "配置生成失败: 无效的出站 IP 优先级: ${outbound_ip_strategy}"
    fi

    local json_uuid json_reality_sni json_private_key json_short_id json_ws_path argo_inbound hy2_inbound
    local json_hy2_password json_hy2_sni json_key_path json_cert_path
    local json_socks_username json_socks_password socks_inbound
    local reality_inbound inbounds_joined inbound_part

    json_uuid=$(json_string "$UUID")
    json_reality_sni=$(json_string "$REALITY_SNI")
    json_private_key=$(json_string "$PRIVATE_KEY")
    json_short_id=$(json_string "$SHORT_ID")
    argo_inbound=""
    if argo_enabled; then
        json_ws_path=$(json_string "$WS_PATH")
        argo_inbound=$(cat << ARGO_EOF
        {
            "type": "vless",
            "tag": "vless-ws-argo",
            "listen": "127.0.0.1",
            "listen_port": ${WS_PORT},
            "users": [
                {
                    "uuid": ${json_uuid}
                }
            ],
            "transport": {
                "type": "ws",
                "path": ${json_ws_path}
            }
        }
ARGO_EOF
)
    fi
    hy2_inbound=""
    if is_hy2_enabled; then
        json_hy2_password=$(json_string "$HY2_PASSWORD")
        json_hy2_sni=$(json_string "$HY2_SNI")
        json_key_path=$(json_string "${CONFIG_DIR}/server.key")
        json_cert_path=$(json_string "${CONFIG_DIR}/server.crt")
        hy2_inbound=$(cat << HY2_EOF
        {
            "type": "hysteria2",
            "tag": "hysteria2-in",
            "listen": "::",
            "listen_port": ${HY2_PORT},
            "ignore_client_bandwidth": true,
            "users": [
                {
                    "password": ${json_hy2_password}
                }
            ],
            "tls": {
                "enabled": true,
                "server_name": ${json_hy2_sni},
                "key_path": ${json_key_path},
                "certificate_path": ${json_cert_path}
            },
            "masquerade": {
                "type": "string",
                "status_code": 404,
                "headers": {
                    "content-type": "text/plain; charset=utf-8",
                    "cache-control": "no-store"
                },
                "content": "Not Found\n"
            }
        }
HY2_EOF
)
    fi

    socks_inbound=""
    if is_socks_enabled; then
        json_socks_username=$(json_string "$SOCKS_USERNAME")
        json_socks_password=$(json_string "$SOCKS_PASSWORD")
        socks_inbound=$(cat << SOCKS_EOF
        {
            "type": "socks",
            "tag": "socks5-in",
            "listen": "::",
            "listen_port": ${SOCKS_PORT},
            "users": [
                {
                    "username": ${json_socks_username},
                    "password": ${json_socks_password}
                }
            ]
        }
SOCKS_EOF
)
    fi

    # Reality 入站：仅当 Reality 由 sing-box 自己承载时才写入。
    # REALITY_BACKEND=xray 时该入站交给 Xray-core，sing-box 让出该端口。
    reality_inbound=""
    if [[ "${REALITY_BACKEND:-singbox}" != "xray" ]]; then
        reality_inbound=$(cat << REALITY_EOF
        {
            "type": "vless",
            "tag": "vless-reality",
            "listen": "::",
            "listen_port": ${REALITY_PORT},
            "users": [
                {
                    "uuid": ${json_uuid},
                    "flow": "xtls-rprx-vision"
                }
            ],
            "tls": {
                "enabled": true,
                "server_name": ${json_reality_sni},
                "reality": {
                    "enabled": true,
                    "handshake": {
                        "server": ${json_reality_sni},
                        "server_port": 443
                    },
                    "private_key": ${json_private_key},
                    "short_id": [
                        ${json_short_id}
                    ]
                }
            }
        }
REALITY_EOF
)
    fi

    # 按顺序拼接非空入站，自动处理逗号，避免首项缺失时产生非法 JSON。
    inbounds_joined=""
    for inbound_part in "$reality_inbound" "$argo_inbound" "$hy2_inbound" "$socks_inbound"; do
        [[ -n "$inbound_part" ]] || continue
        if [[ -z "$inbounds_joined" ]]; then
            inbounds_joined="$inbound_part"
        else
            inbounds_joined="${inbounds_joined},"$'\n'"$inbound_part"
        fi
    done

    # 出站 IP 优先级：sing-box 1.12+ 已移除 direct.domain_strategy，
    # 改为 domain_resolver 指向本机系统 DNS 并携带 strategy。
    local dns_section="" direct_resolver=""
    if [[ "$outbound_ip_strategy" != "default" ]]; then
        dns_section=$(cat << DNS_EOF

    "dns": {
        "servers": [
            {
                "type": "local",
                "tag": "local"
            }
        ]
    },
DNS_EOF
)
        direct_resolver=$(cat << RESOLVER_EOF
,
            "domain_resolver": {
                "server": "local",
                "strategy": "${outbound_ip_strategy}"
            }
RESOLVER_EOF
)
    fi

    # 路由安全规则（route action 需要 sing-box 1.11+，旧内核保持原样）：
    # 拒绝 BT 与出站 SMTP 25，并拒绝经代理访问内网、链路本地、CGNAT 与云元数据地址。
    # 本机回环保持可达：sbm verify 与内核升级的运行验证都经代理访问 127.0.0.1 上的临时测试服务。
    # resolve 让域名目标也按解析结果判断；非默认出站 IP 优先级沿用同一 strategy。
    local route_section="" resolve_fields="" singbox_version=""
    if singbox_version=$(installed_singbox_version 2>/dev/null) && [[ -n "$singbox_version" ]] \
        && version_at_least "$singbox_version" 1.11.0; then
        if [[ "$outbound_ip_strategy" != "default" ]]; then
            resolve_fields=",
                \"server\": \"local\",
                \"strategy\": \"${outbound_ip_strategy}\""
        fi
        route_section=$(cat << ROUTE_EOF
,
    "route": {
        "rules": [
            {
                "action": "sniff"
            },
            {
                "protocol": "bittorrent",
                "action": "reject"
            },
            {
                "port": [25],
                "action": "reject"
            },
            {
                "action": "resolve"${resolve_fields}
            },
            {
                "ip_cidr": [
                    "10.0.0.0/8",
                    "100.64.0.0/10",
                    "169.254.0.0/16",
                    "172.16.0.0/12",
                    "192.168.0.0/16",
                    "fc00::/7",
                    "fe80::/10"
                ],
                "action": "reject"
            }
        ]
    }
ROUTE_EOF
)
    fi

    # 先写同目录临时文件并校验，通过后再原子替换；校验失败时原配置保持不变。
    local staged_config
    staged_config=$(mktemp "${CONFIG_FILE}.XXXXXX") || error "无法创建临时配置文件"
    cat > "$staged_config" << SINGBOX_EOF
{
    "log": {
        "level": "warn",
        "timestamp": true
    },
    "inbounds": [
${inbounds_joined}
    ],${dns_section}
    "outbounds": [
        {
            "type": "direct",
            "tag": "direct"${direct_resolver}
        },
        {
            "type": "block",
            "tag": "block"
        }
    ]${route_section}
}
SINGBOX_EOF

    chmod 600 "$staged_config"
    chown root:root "$staged_config"

    local check_output
    if ! check_output=$(run_singbox check -c "$staged_config" 2>&1); then
        rm -f "$staged_config"
        warn "配置校验失败，原配置未改动，详细信息:"
        echo -e "${RED}${check_output}${NC}"
        error "请检查上方错误并修复后重试"
    fi
    if ! mv -f "$staged_config" "$CONFIG_FILE"; then
        rm -f "$staged_config"
        error "配置替换失败，原配置未改动"
    fi
    success "配置校验通过"
}

systemd_hardening_block() {
    cat <<'EOF'
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ProtectHome=true
RestrictSUIDSGID=true
LockPersonality=true
MemoryDenyWriteExecute=true
SystemCallArchitectures=native
EOF
}
