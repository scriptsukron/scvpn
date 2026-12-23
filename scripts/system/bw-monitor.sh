#!/usr/bin/env bash
# ========================================================
# Project: Autoscript VPN by scriptsukron
# Description: Bandwidth Usage Monitor via vnstat (JSON backend)
#              Daily / Monthly / Yearly / Top days history
# License: Apache License 2.0 (see LICENSE file)
# Repository: https://github.com/scriptsukron/scvpn
# ========================================================

[[ -f /usr/local/sbin/lib/common.sh ]] && . /usr/local/sbin/lib/common.sh

if [[ -z "${CYAN:-}" ]]; then
    NC='\033[0m'; RED='\033[0;31m'; GREEN='\033[0;32m'
    YELLOW='\033[0;33m'; PURPLE='\033[0;35m'; CYAN='\033[0;36m'
    LIGHT='\033[0;37m'
fi

bw_line() { echo -e "${CYAN}--------------------------------------------------------------${NC}"; }
bw_sec()  { echo -e "\n  ${PURPLE}>> $1${NC}"; bw_line; }

bw_fmt() {
    awk -v b="${1:-0}" 'BEGIN {
        if (b >= 1099511627776) printf "%.2f TiB", b/1099511627776
        else if (b >= 1073741824) printf "%.2f GiB", b/1073741824
        else if (b >= 1048576) printf "%.2f MiB", b/1048576
        else if (b >= 1024) printf "%.2f KiB", b/1024
        else printf "%d B", b
    }'
}

bw_iface() {
    local iface
    iface=$(ip route show default 2>/dev/null | awk '{print $5}' | head -1)
    [[ -z "$iface" ]] && iface=$(ip -o route get 8.8.8.8 2>/dev/null | awk '{print $5}' | head -1)
    echo "${iface:-eth0}"
}

bw_rows() {
    local json="$1" filter="$2" while_fmt="$3"
    jq -r "$filter" <<< "$json" 2>/dev/null | while IFS=$'\t' read -r d rx tx; do
        [[ -z "$d" ]] && continue
        printf "  %-12s %-14s %-14s %-14s\n" "$d" "$(bw_fmt "$rx")" "$(bw_fmt "$tx")" "$(bw_fmt $(( ${rx:-0} + ${tx:-0} )))"
    done
}

bw_monitor_show() {
    clear
    ui_header "BANDWIDTH MONITOR"

    local iface json
    iface=$(bw_iface)
    json=$(vnstat --json -i "$iface" 2>/dev/null)

    if [[ -z "$json" ]] || ! jq -e '.interfaces[0]' >/dev/null 2>&1 <<< "$json"; then
        echo -e "  ${RED}[ERROR]${NC} vnstat data unavailable for ${iface}."
        ui_back
        return 1
    fi

    echo -e "  Interface  : ${GREEN}${iface}${NC}"
    echo -e "  Updated    : ${GREEN}$(date '+%Y-%m-%d %H:%M:%S')${NC}"

    local rx tx
    rx=$(jq -r '.interfaces[0].traffic.total.rx // 0' <<< "$json")
    tx=$(jq -r '.interfaces[0].traffic.total.tx // 0' <<< "$json")

    bw_sec "TOTAL SUMMARY"
    echo -e "  Received      : ${GREEN}$(bw_fmt "$rx")${NC}"
    echo -e "  Transmitted   : ${GREEN}$(bw_fmt "$tx")${NC}"
    echo -e "  Total         : ${GREEN}$(bw_fmt $(( rx + tx )))${NC}"

    local DATE_JQ='def p2: tostring | if length < 2 then "0" + . else . end;
        def ymd: "\(.date.year)-\(.date.month|p2)-\(.date.day|p2)";
        def ym: "\(.date.year)-\(.date.month|p2)";'

    bw_sec "DAILY HISTORY (30 Hari)"
    printf "  ${LIGHT}%-12s %-14s %-14s %-14s${NC}\n" "Date" "RX" "TX" "Total"
    bw_line
    bw_rows "$json" "$DATE_JQ .interfaces[0].traffic.day[:30][] | [ (ymd), .rx, .tx ] | @tsv"

    bw_sec "MONTHLY HISTORY (24 Bulan)"
    printf "  ${LIGHT}%-12s %-14s %-14s %-14s${NC}\n" "Month" "RX" "TX" "Total"
    bw_line
    bw_rows "$json" "$DATE_JQ .interfaces[0].traffic.month[:24][] | [ (ym), .rx, .tx ] | @tsv"

    bw_sec "YEARLY HISTORY"
    printf "  ${LIGHT}%-12s %-14s %-14s %-14s${NC}\n" "Year" "RX" "TX" "Total"
    bw_line
    bw_rows "$json" "$DATE_JQ .interfaces[0].traffic.year[]? | [ (.date.year|tostring), .rx, .tx ] | @tsv"

    bw_sec "TOP 10 DAYS"
    printf "  ${LIGHT}%-12s %-14s %-14s %-14s${NC}\n" "Date" "RX" "TX" "Total"
    bw_line
    bw_rows "$json" "$DATE_JQ .interfaces[0].traffic.top[:10][] | [ (ymd), .rx, .tx ] | @tsv"

    echo ""
    bw_line
    echo -e "  Data source: ${CYAN}vnstat${NC}  |  Database: ${CYAN}/var/lib/vnstat/${NC}"
    bw_line
    ui_back
}

if ! command -v vnstat &>/dev/null; then
    echo -e "  ${RED}[ERROR]${NC} vnstat belum terinstall."
    echo ""
    read -rp "  Tekan [Enter] untuk kembali..."
else
    if ! command -v jq &>/dev/null; then
        echo -e "  ${RED}[ERROR]${NC} jq belum terinstall."
        echo ""
        read -rp "  Tekan [Enter] untuk kembali..."
    else
        if ! systemctl is-active --quiet vnstat 2>/dev/null; then
            systemctl start vnstat 2>/dev/null
        fi
        bw_monitor_show
    fi
fi
