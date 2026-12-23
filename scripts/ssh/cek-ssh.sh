#!/usr/bin/env bash
# ========================================================
# Project: Autoscript VPN by scriptsukron
# Description: SSH live login monitor (all SSH entry paths)
# License: Apache License 2.0 (see LICENSE file)
# Repository: https://github.com/scriptsukron/scvpn
# ========================================================
# Sources (see ssh_live_sessions in lib/account.sh):
#   - direct OpenSSH sessions (22/3303) via ss + /var/log/secure
#   - direct Dropbear sessions (109) via ss + /var/log/secure
#   - ssh-ws WebSocket sessions via ssh-ws API (127.0.0.1:8081)
# ========================================================
. /usr/local/sbin/lib/account.sh

db_init

declare -A USER_IPLIST=() SESS_CNT=() SRC_LIST=()
while IFS='|' read -r user ip src; do
  [[ -z "$user" || -z "$ip" ]] && continue
  SESS_CNT[$user]=$(( ${SESS_CNT[$user]:-0} + 1 ))
  case " ${USER_IPLIST[$user]:-} " in
    *" $ip "*) ;;
    *) USER_IPLIST[$user]="${USER_IPLIST[$user]:-} $ip" ;;
  esac
  key="${user}|${ip}"
  if [[ -z "${SRC_LIST[$key]:-}" ]]; then
    SRC_LIST[$key]="$src"
  elif [[ ",${SRC_LIST[$key]}," != *",${src},"* ]]; then
    SRC_LIST[$key]="${SRC_LIST[$key]},${src}"
  fi
done < <(ssh_live_sessions)

clear
ui_header "SSH LIVE SESSION MONITOR"

shown=0
live_total=0
while IFS='|' read -r user limit; do
  [[ -z "$user" ]] && continue
  ip_str="${USER_IPLIST[$user]:-}"
  [[ -z "$ip_str" ]] && continue
  read -ra ips <<< "$ip_str"
  cnt=${#ips[@]}
  [[ "$cnt" -le 0 ]] && continue

  shown=$((shown + 1))
  live_total=$((live_total + ${SESS_CNT[$user]:-0}))
  if [[ "$limit" == "0" ]]; then
    limd="Unlimited"
  else
    limd="$limit"
  fi
  ipcol="$GREEN"
  if [[ "$limd" != "Unlimited" ]] && (( cnt > limit )); then
    ipcol="$RED"
  fi

  ui_rule
  ui_kv "Username" "$user" "$CYAN"
  ui_kv "Login IP" "${cnt} / ${limd} IP" "$ipcol"
  printf " ${WHITE}%-12s${NC} :\n" "Active IPs"
  for one in "${ips[@]}"; do
    srcs="${SRC_LIST["${user}|${one}"]:-ssh}"
    echo -e "                ${GREEN}- ${one}${NC} ${GRAY}(${srcs})${NC}"
  done
  if [[ "$ipcol" == "$RED" ]]; then
    echo -e "                ${RED}[!] EXCEEDS IP LIMIT${NC}"
  fi
done < <(db_query "SELECT username, limit_ip FROM accounts
                   WHERE protocol='ssh' AND status='active'
                   ORDER BY username;")

ui_rule
if [[ $shown -eq 0 ]]; then
  echo -e " ${YELLOW}No SSH users with active connections.${NC}"
fi
echo -e " Total live sessions : ${GREEN}${live_total}${NC}"
ui_foot
ui_back
menu
