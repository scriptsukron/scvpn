#!/usr/bin/env bash
# ========================================================
# Project: Autoscript VPN by scriptsukron
# Description: REST API server & token management menu
# License: Apache License 2.0 (see LICENSE file)
# Repository: https://github.com/scriptsukron/scvpn
# ========================================================
[[ -f /usr/local/sbin/lib/common.sh ]] && . /usr/local/sbin/lib/common.sh

API_DB="/etc/api/api.db"
API_SERVICE="api-server"

api_restart() {
  systemctl daemon-reload 2>/dev/null
  systemctl enable "$API_SERVICE" >/dev/null 2>&1
  systemctl restart "$API_SERVICE" >/dev/null 2>&1
}

api_ensure_db() {
  mkdir -p /etc/api 2>/dev/null
  chmod 700 /etc/api 2>/dev/null
  sqlite3 "$API_DB" "
    CREATE TABLE IF NOT EXISTS tokens (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      token TEXT NOT NULL UNIQUE,
      created_at INTEGER NOT NULL DEFAULT (strftime('%s','now')),
      last_used INTEGER NOT NULL DEFAULT 0
    );" >/dev/null 2>&1
}

api_sql_escape() { printf "%s" "$1" | sed "s/'/''/g"; }

api_insert_token() {
  local name="$1" token="$2" n t
  api_ensure_db
  n=$(api_sql_escape "$name")
  t=$(api_sql_escape "$token")
  sqlite3 "$API_DB" "INSERT INTO tokens(name, token) VALUES('${n}', '${t}');" 2>/dev/null
}

api_generate() {
  clear
  local newkey name
  newkey="scvpn_$(openssl rand -hex 32)"
  name="menu-$(date +%Y%m%d-%H%M%S)"
  if ! api_insert_token "$name" "$newkey"; then
    err "Failed to save new token to ${API_DB}."
    read -n 1 -s -r -p "Press any key to return..."
    return 1
  fi
  api_restart
  clear
  ok "New API token generated."
  ui_rule
  echo -e " ${YELLOW}Name${NC}  : ${name}"
  echo -e " ${YELLOW}Token${NC} :"
  echo -e " ${newkey}"
  ui_rule
  echo -e " ${CYAN}Usage:${NC} curl -H 'Authorization: Bearer ${newkey}' http://127.0.0.1:9000/api/v1/health"
  ui_rule
  read -n 1 -s -r -p "Press any key to return to menu..."
}

api_add_manual() {
  clear
  ui_header "ADD TOKEN MANUALLY"
  read -rp " Input Name  : " name
  read -rp " Input Token : " token
  [[ -n "$name" ]] || name="manual"
  if [[ ! "$token" =~ ^[A-Za-z0-9._-]{8,256}$ ]]; then
    err "Token must be 8-256 chars: letters, numbers, dot, underscore, dash."
    read -n 1 -s -r -p "Press any key to return..."
    return 1
  fi
  if ! api_insert_token "$name" "$token"; then
    err "Failed to add token (duplicate or database error)."
    read -n 1 -s -r -p "Press any key to return..."
    return 1
  fi
  api_restart
  ok "Token added successfully."
  read -n 1 -s -r -p "Press any key to return to menu..."
}

api_list() {
  clear
  ui_header "API TOKENS"
  if [[ ! -f "$API_DB" ]]; then
    warn "API database not found at ${API_DB}. Generate a token first."
  else
    sqlite3 -header -column -cmd ".timeout 5000" "$API_DB" "
      SELECT id, name, token,
             datetime(created_at,'unixepoch','localtime') AS created,
             CASE WHEN last_used > 0
                  THEN datetime(last_used,'unixepoch','localtime')
                  ELSE '-' END AS last_used
      FROM tokens ORDER BY id DESC;" 2>/dev/null || warn "No tokens found."
  fi
  ui_rule
  echo -e " Bearer tokens are stored in ${API_DB} (table: tokens)."
  ui_rule
  read -n 1 -s -r -p "Press any key to return to menu..."
}

api_revoke() {
  clear
  ui_header "REVOKE API TOKEN"
  if [[ ! -f "$API_DB" ]]; then
    warn "API database not found."
    read -n 1 -s -r -p "Press any key to return..."
    return 1
  fi
  sqlite3 -header -column "$API_DB" "SELECT id, name, substr(token,1,16)||'...' AS token FROM tokens ORDER BY id DESC;" 2>/dev/null
  ui_rule
  read -rp " Token ID to revoke (empty to cancel): " tid
  [[ -z "$tid" ]] && return 0
  [[ "$tid" =~ ^[0-9]+$ ]] || { err "Invalid ID."; read -n 1 -s -r -p "Press any key..."; return 1; }
  sqlite3 "$API_DB" "DELETE FROM tokens WHERE id=${tid};" 2>/dev/null
  ok "Token ID ${tid} revoked (if it existed)."
  read -n 1 -s -r -p "Press any key to return to menu..."
}

api_enable() {
  clear
  api_restart
  if systemctl is-active --quiet "$API_SERVICE"; then
    ok "API server is running."
  else
    warn "API server failed to start. Check: journalctl -u ${API_SERVICE}"
  fi
  read -n 1 -s -r -p "Press any key to return to menu..."
}

api_disable() {
  clear
  systemctl stop "$API_SERVICE" >/dev/null 2>&1
  systemctl disable "$API_SERVICE" >/dev/null 2>&1
  ok "API server disabled and stopped."
  read -n 1 -s -r -p "Press any key to return to menu..."
}

api_detail() {
  while true; do
    clear
    local state="OFFLINE" statecol="$RED" domain
    systemctl is-active --quiet "$API_SERVICE" && { state="ONLINE"; statecol="$GREEN"; }
    domain=$(cat /etc/xray/domain 2>/dev/null || echo "not set")

    ui_header "REST API PANEL"
    ui_kv "Status" "$state" "$statecol"
    ui_kv "Service" "${API_SERVICE}.service (127.0.0.1:9000)"
    ui_kv "Domain" "$domain"
    ui_kv "Token DB" "$API_DB"
    ui_rule
    echo -e " ${WHITE}Endpoints:${NC}"
    echo -e "   https://${domain}/api/v1/health"
    echo -e "   https://${domain}/api/v1/status"
    echo -e "   https://${domain}/api/v1/accounts/{protocol}"
    echo -e "   http://127.0.0.1:9000/api/v1/health"
    ui_rule
    ui_opt 1 "Generate New Token"
    ui_opt 2 "List Tokens"
    ui_opt 3 "Add Manual Token"
    ui_opt 4 "Revoke Token by ID"
    ui_opt 5 "Enable / Restart API"
    ui_opt 6 "Disable API"
    ui_rule
    ui_opt 0 "Back to Main Menu"
    ui_foot
    read -rp " Select option [0-6]: " opw

    case "$opw" in
      1) api_generate ;;
      2) api_list ;;
      3) api_add_manual ;;
      4) api_revoke ;;
      5) api_enable ;;
      6) api_disable ;;
      0|x|X) clear ; menu ;;
      *) err "Invalid option."; sleep 1 ;;
    esac
  done
}

api_detail
