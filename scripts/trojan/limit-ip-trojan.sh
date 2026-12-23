#!/usr/bin/env bash
# ========================================================
# Project: Autoscript VPN by scriptsukron
# Description: TROJAN IP-limit enforcement loop (DB-driven, grace threshold)
# License: Apache License 2.0 (see LICENSE file)
# Repository: https://github.com/scriptsukron/scvpn
# ========================================================
. /usr/local/sbin/lib/account.sh
db_init

LOG="/var/log/xray/access.log"
VIOLATION_THRESHOLD=3
declare -A strikes

while true; do
  while IFS='|' read -r user limit; do
    [[ -z "$user" ]] && continue
    [[ "$limit" -le 0 ]] && continue

    # Unique /24 networks in recent accepted connections (NAT tolerant).
    nets=$(awk -v user="$user" '
      /accepted/ {
        ok=0;
        for (i=1; i<NF; i++) if ($i=="email:" && $(i+1)==user) { ok=1; break }
        if (!ok) next;
        ip="";
        for (i=1; i<=NF; i++) if ($i=="from" && i<NF) { ip=$(i+1); break }
        sub(/^(tcp|udp):/, "", ip);
        if (ip ~ /^\[.*\]:[0-9]+$/) { sub(/^\[/, "", ip); sub(/\]:[0-9]+$/, "", ip) }
        else { sub(/:[0-9]+$/, "", ip) }
        if (ip ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) { split(ip, o, "."); print o[1]"."o[2]"."o[3] }
      }
    ' "$LOG" 2>/dev/null | tail -n 100 | sort -u | wc -l)

    if [[ "$nets" -gt "$limit" ]]; then
      strikes[$user]=$(( ${strikes[$user]:-0} + 1 ))
      if [[ "${strikes[$user]}" -ge "$VIOLATION_THRESHOLD" ]]; then
        acc_xray_suspend "trojan" "$user" "iplimit"
        tg_send "<b>[ TROJAN IP LIMIT ]</b>%0AUsername: <code>${user}</code>%0AIPs: ${nets}/${limit}%0AStatus: suspended"
        unset 'strikes[$user]'
      fi
    else
      unset 'strikes[$user]'
    fi
  done < <(db_query "SELECT username, limit_ip FROM accounts WHERE protocol='trojan' AND status='active';")
  sleep 30
done
