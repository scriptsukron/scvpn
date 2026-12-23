#!/usr/bin/env bash
# ========================================================
# Project: Autoscript VPN by scriptsukron
# Description: Recover (restore) deleted/suspended TROJAN account
# License: Apache License 2.0 (see LICENSE file)
# Repository: https://github.com/scriptsukron/scvpn
# ========================================================
. /usr/local/sbin/lib/account.sh

require_root
db_init

clear
line
echo -e "${WHITE}  RECOVERY TROJAN ACCOUNT${NC}"
line
printf "%-20s %-22s %-10s\n" "USERNAME" "EXPIRED" "STATUS"
echo "------------------------------------------------------------"
total=0
while IFS='|' read -r u e s; do
  [[ -z "$u" ]] && continue
  printf "%-20s %-22s %-10s\n" "$u" "$e" "$s"
  total=$((total+1))
done < <(db_query "SELECT username, datetime(expired_at,'unixepoch','localtime'), status
                   FROM accounts WHERE protocol='trojan' AND status IN ('deleted','suspended','expired')
                   ORDER BY updated_at DESC;")
line
if [[ $total -eq 0 ]]; then
  warn "No recoverable TROJAN accounts."
  read -n 1 -s -r -p "Press any key to menu..."; menu; exit 0
fi

read -rp "Enter username to recover: " user
read -rp "New expiry (days from now): " days
if ! valid_username "$user"; then err "Invalid username."; read -n1 -s -r -p "Press any key..."; menu; exit 1; fi
if ! valid_days "$days"; then err "Days must be 1-3650."; read -n1 -s -r -p "Press any key..."; menu; exit 1; fi

cnt=$(db_query "SELECT COUNT(*) FROM accounts WHERE protocol='trojan' AND username='$(sql_escape "$user")' AND status IN ('deleted','suspended','expired');")
[[ "$cnt" -gt 0 ]] || { err "Not a recoverable account."; read -n1 -s -r -p "Press any key..."; menu; exit 1; }

# Refuse if username already active again (avoid collisions).
if cfg_client_exists "$user"; then
  err "An active client with this username already exists."; read -n1 -s -r -p "Press any key..."; menu; exit 1
fi

uuid=$(db_query "SELECT secret FROM accounts WHERE protocol='trojan' AND username='$(sql_escape "$user")' AND status IN ('deleted','suspended','expired') ORDER BY updated_at DESC LIMIT 1;")
new_epoch=$(( $(date +%s) + days * 86400 ))
if cfg_add_client "trojan" "$user" "$uuid"; then
  db_exec "UPDATE accounts SET status='active', expired_at=${new_epoch}, updated_at=strftime('%s','now')
           WHERE protocol='trojan' AND username='$(sql_escape "$user")';"
  db_audit "recover" "trojan" "$user" "+${days}d"
  systemctl restart xray.service >/dev/null 2>&1
  ok "Recovered '$user' (expires in ${days} days)."
else
  err "Failed to restore into config."
fi
line
read -n 1 -s -r -p "Press any key to menu..."
menu
