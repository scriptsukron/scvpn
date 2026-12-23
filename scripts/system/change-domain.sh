#!/usr/bin/env bash
# ========================================================
# Project: Autoscript VPN by scriptsukron
# Description: Change VPN domain + reissue SSL certificate
#              (strict lowercase input; @autoscript multi-tier scheme)
# Developed for Rocky Linux 9
# ========================================================
[[ -f /usr/local/sbin/lib/common.sh ]] && . /usr/local/sbin/lib/common.sh

clear
ui_header "CHANGE DOMAIN"

old_domain=$(cat /etc/xray/domain 2>/dev/null | tr -d '\r\n')
echo -e " ${WHITE}Current Domain:${NC} ${GREEN}${old_domain:-not set}${NC}"
IFS= read -r -p " Enter New Domain (lowercase only): " new_domain
echo ""

if ! domain_validate_or_error "$new_domain"; then
    echo ""
    read -n 1 -s -r -p " Press any key to return to menu..."
    menu
    exit 1
fi

if change_domain_apply "$new_domain"; then
    ok "Domain changed to: $new_domain"
else
    err "Failed to change domain to: $new_domain"
fi

echo ""
read -n 1 -s -r -p " Press any key to return to menu..."
menu
