#!/usr/bin/env bash
# ========================================================
# Project: Autoscript VPN by scriptsukron
# Description: SSH IP-limit enforcement (all live SSH entry paths)
# License: Apache License 2.0 (see LICENSE file)
# Repository: https://github.com/scriptsukron/scvpn
# ========================================================
# Counts distinct client IPs across direct OpenSSH, direct Dropbear and
# ssh-ws sessions (ssh_live_sessions in lib/account.sh), then disconnects
# users that exceed their limit.
# ========================================================
. /usr/local/sbin/lib/account.sh

db_init

declare -A USER_IPS=()
while IFS='|' read -r user ip src; do
  [[ -z "$user" || -z "$ip" ]] && continue
  case " ${USER_IPS[$user]:-} " in
    *" $ip "*) ;;
    *) USER_IPS[$user]="${USER_IPS[$user]:-} $ip" ;;
  esac
done < <(ssh_live_sessions)

while IFS='|' read -r user limit; do
  [[ -z "$user" ]] && continue
  [[ "$limit" =~ ^[0-9]+$ ]] || continue
  (( limit > 0 )) || continue
  ip_str="${USER_IPS[$user]:-}"
  [[ -z "$ip_str" ]] && continue
  read -ra ips <<< "$ip_str"
  cnt=${#ips[@]}
  if (( cnt > limit )); then
    pkill -KILL -u "$user" 2>/dev/null
    db_audit "ip_limit_kick" "ssh" "$user" "ips=${cnt}/${limit}"
    tg_send "<b>[ SSH IP LIMIT ]</b>%0AUsername: <code>${user}</code>%0AIPs: ${cnt}/${limit}%0AAction: sessions terminated"
  fi
done < <(db_query "SELECT username, limit_ip FROM accounts
                   WHERE protocol='ssh' AND status='active';")
exit 0
