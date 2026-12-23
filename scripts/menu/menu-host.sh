#!/usr/bin/env bash
# ========================================================
# Project: Autoscript VPN by scriptsukron
# Description: Domain & Certificate manager (strict lowercase domain,
#              multi-tier SSL engine ported from @autoscript)
# Developed for Rocky Linux 9
# ========================================================
[[ -f /usr/local/sbin/lib/common.sh ]] && . /usr/local/sbin/lib/common.sh

cert() {
    clear
    ui_header "RENEW SSL CERTIFICATE"

    local domain
    domain=$(cat /etc/xray/domain 2>/dev/null | tr -d '\r\n')
    if [[ -z "$domain" ]]; then
        err "No domain configured in /etc/xray/domain."
        read -n 1 -s -r -p " Press any key to return..."
        menu
        return
    fi
    if ! domain_validate_or_error "$domain"; then
        ui_rule
        read -n 1 -s -r -p " Press any key to return..."
        menu
        return
    fi

    echo -e " ${WHITE}Current domain:${NC} ${GREEN}${domain}${NC}"
    ui_rule
    info "Starting SSL certificate issuance / renewal for ${domain}..."
    obtain_ssl_certificates "$domain"
    local ocr=$?

    info "Restarting services..."
    systemctl restart haproxy >/dev/null 2>&1 || true
    systemctl restart nginx >/dev/null 2>&1 || true
    systemctl restart xray >/dev/null 2>&1 || true
    sleep 1

    local svc failed=0
    for svc in haproxy nginx xray; do
        if systemctl is-active --quiet "$svc"; then
            ok "Service '$svc' active."
        else
            err "Service '$svc' failed to start."
            failed=1
        fi
    done

    if [[ "$ocr" -ne 0 || "$failed" -ne 0 ]]; then
        err "Certificate renewal finished with errors. Check: journalctl -u haproxy -n 20"
    else
        ok "Certificate renewal finished successfully."
        echo -e " ${WHITE}Certificate:${NC}"
        openssl x509 -in /etc/xray/xray.crt -noout -subject -issuer -dates 2>/dev/null | sed 's/^/   /'
    fi

    ui_rule
    read -n 1 -s -r -p " Press any key to back on menu..."
    menu
}

addhost() {
    clear
    ui_header "CHANGE DOMAIN / HOST"
    echo -e " Current domain:"
    echo -e " ${GREEN}$(cat /etc/xray/domain 2>/dev/null)${NC}"
    echo ""
    IFS= read -r -p " New Domain/Host (lowercase only): " host
    echo ""

    if [[ -z "$host" ]]; then
        warn "No change made."
        ui_rule
        read -n 1 -s -r -p " Press any key to return..."
        menu
        return
    fi

    if ! domain_validate_or_error "$host"; then
        ui_rule
        read -n 1 -s -r -p " Press any key to return..."
        menu
        return
    fi

    if change_domain_apply "$host"; then
        ok "Domain changed to: $host"
    else
        err "Failed to change domain to: $host"
    fi
    ui_rule
    read -n 1 -s -r -p " Press any key to return..."
    menu
}

menu1() {
    clear
    ui_header "DOMAIN & CERTIFICATE"
    ui_opt 1 "Change Hostname / Domain / Subdomain"
    ui_opt 2 "Renew Certificate (current domain)"
    ui_rule
    ui_opt 0 "Back to Menu"
    ui_foot
    read -rp " Select option : " ope
    case $ope in
        1) addhost ;;
        2) cert ;;
        0|x|X) menu ;;
        *) clear ; menu1 ;;
    esac
}

menu1
