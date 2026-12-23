#!/usr/bin/env bash
# ========================================================
# Project: Autoscript VPN by scriptsukron
# Description: Shared common helpers (colors, validation, IO)
# License: Apache License 2.0 (see LICENSE file)
# Repository: https://github.com/scriptsukron/scvpn
# ========================================================
# Source this file:  . /usr/local/sbin/lib/common.sh
# Guard against double-sourcing.
[[ -n "${__AS_COMMON_LOADED:-}" ]] && return 0
__AS_COMMON_LOADED=1

# --- Paths ---
export AS_ETC="/etc/xray"
export AS_DB="${AS_ETC}/xray.db"
export AS_CONFIG="${AS_ETC}/config.json"
export AS_DOMAIN_FILE="${AS_ETC}/domain"
export AS_BOTKEY="${AS_ETC}/bot.key"
export AS_CHATID="${AS_ETC}/client.id"
export AS_CLOUD_VAULT_URL="${AS_ETC}/cloudvault.url"
export AS_AUTOBACKUP_TYPE="${AS_ETC}/autobackup.type"
export AS_LIBDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

get_cloud_vault_url() {
  if [[ -s "$AS_CLOUD_VAULT_URL" ]]; then
    cat "$AS_CLOUD_VAULT_URL" 2>/dev/null
  else
    echo ""
  fi
}

get_autobackup_type() {
  if [[ -s "$AS_AUTOBACKUP_TYPE" ]]; then
    cat "$AS_AUTOBACKUP_TYPE" 2>/dev/null
  else
    echo "zip"
  fi
}

download_cloudvault_archive() {
  local cv_url="$1"
  local cv_code="$2"
  local dest="$3"
  local target_url="${cv_url}/api/file/${cv_code}"

  info "Downloading backup archive from Cloud Vault (${cv_url})..."
  local cookie_file="/tmp/cv_cookie_$$.txt"
  rm -f "$cookie_file" "$dest"

  curl -sSL -c "$cookie_file" -b "$cookie_file" -o "$dest" "$target_url"

  if [[ ! -s "$dest" ]]; then
    err "Failed to download file from Cloud Vault (empty response)."
    rm -f "$cookie_file"
    return 1
  fi

  if grep -qi '<html' "$dest" || grep -qi '<!DOCTYPE' "$dest"; then
    local gdrive_id
    gdrive_id=$(grep -o 'name="id" value="[^"]*"' "$dest" | head -n1 | cut -d'"' -f4)
    if [[ -n "$gdrive_id" ]]; then
      info "Detected Google Drive virus scan warning, following download confirmation..."
      curl -sSL -c "$cookie_file" -b "$cookie_file" -o "$dest" "https://drive.usercontent.google.com/download?id=${gdrive_id}&export=download&confirm=t"
    fi
  fi

  rm -f "$cookie_file"

  if ! head -c 4 "$dest" 2>/dev/null | grep -q 'PK'; then
    err "Downloaded content is not a valid zip archive (Cloud Vault/Google Drive returned HTML or error)."
    return 1
  fi

  return 0
}


# --- Colors ---
export NC='\033[0m'
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[1;33m'
export BLUE='\033[0;34m'
export CYAN='\033[0;36m'
export WHITE='\033[1;37m'
export BICyan='\033[1;96m'
export BIWhite='\033[1;97m'
export GRAY='\033[0;90m'

# --- Adaptive width (tidy on small phone terminals: Termux/PuTTY) ---
# Detects the real terminal width and clamps it to a readable range so boxes
# never wrap on narrow screens nor stretch too wide on desktops.
ui_width() {
  local c
  c=$(tput cols 2>/dev/null)
  [[ "$c" =~ ^[0-9]+$ ]] || c="${COLUMNS:-56}"
  (( c < 30 )) && c=30
  (( c > 56 )) && c=56
  echo "$c"
}
# Repeat a character N times (portable, no seq/printf-pattern surprises).
ui_rep() { local ch="$1" n="$2" out=""; while (( n > 0 )); do out+="$ch"; ((n--)); done; printf '%s' "$out"; }

# Modern, widely-supported light rule (U+2500). Renders cleanly on phone
# terminals (Termux), PuTTY, and desktop terminals alike.
line() { echo -e "${CYAN}$(ui_rep '─' "$(ui_width)")${NC}"; }
ok()    { echo -e "${GREEN}[OK]${NC} $1"; }
info()  { echo -e "${BLUE}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
err()   { echo -e "${RED}[ERROR]${NC} $1"; }

# --- Consistent UI primitives (used by every menu/script) ---
# A single modern horizontal rule (the one separator style used everywhere).
ui_rule() { echo -e "${CYAN}$(ui_rep '─' "$(ui_width)")${NC}"; }
# A heavier rule used to frame headers (top/bottom of a panel).
ui_edge() { echo -e "${BICyan}$(ui_rep '━' "$(ui_width)")${NC}"; }
# Centered title framed by heavy rules (clean, width-adaptive, no side bars so
# it never breaks on narrow phone terminals). Arg: title text.
ui_header() {
  local t="$1" w; w=$(ui_width)
  local deco="• ${t} •"
  (( ${#deco} > w )) && deco="${t}"
  (( ${#deco} > w )) && deco="${deco:0:w}"
  local pad=$(( (w - ${#deco}) / 2 )); (( pad < 0 )) && pad=0
  ui_edge
  printf "${BICyan}%*s%s${NC}\n" "$pad" "" "$deco"
  ui_edge
}
ui_sep()  { ui_rule; }
ui_foot() { ui_edge; }
# Centered title line only (no rules around it). Arg: title.
ui_center() {
  local t="$1" w; w=$(ui_width)
  (( ${#t} > w )) && t="${t:0:w}"
  local pad=$(( (w - ${#t}) / 2 )); (( pad < 0 )) && pad=0
  printf "${WHITE}%*s%s${NC}\n" "$pad" "" "$t"
}
# Section label (left aligned, bright). Arg: text.
ui_label() { echo -e " ${BIWhite}» $1${NC}"; }
# A numbered menu option row. Args: number text.
ui_opt() { printf "  ${BICyan}%2s${NC} ${WHITE}│${NC} %s\n" "$1" "$2"; }
# Standard "back to menu" prompt used everywhere.
ui_back() { echo ""; read -n 1 -s -r -p " Press any key to return..."; }
# Aligned "label : value" row used by all detail/output panels.
# Args: label value [value-color]
ui_kv() {
  local label="$1" value="$2" vcol="${3:-$GREEN}"
  printf " ${WHITE}%-12s${NC} ${CYAN}:${NC} ${vcol}%s${NC}\n" "$label" "$value"
}
# Service status row: name left, colored bracketed badge after a colon.
# Args: name badge(pre-colored string)
ui_status() { printf " ${WHITE}%-12s${NC} ${CYAN}:${NC} %b\n" "$1" "$2"; }

# --- Service status helpers (used by menu + status checker) ---
# Returns 0 if the unit is active.
svc_active() { systemctl is-active --quiet "$1" 2>/dev/null; }
# Bracketed colored ON/OFF badge for a single unit. Arg: unit name.
svc_badge() {
  if svc_active "$1"; then echo -e "${GREEN}[ ON ]${NC}"; else echo -e "${RED}[ OFF ]${NC}"; fi
}
# Combined SSH tunnel badge (dropbear + ssh-ws). 3 states:
#   both up   -> green [ ON ]
#   one up    -> yellow [ WARN ]
#   none up   -> red [ OFF ]
ssh_stack_badge() {
  local a=0 b=0
  svc_active dropbear && a=1
  svc_active ssh-ws  && b=1
  if   (( a==1 && b==1 )); then echo -e "${GREEN}[ ON ]${NC}"
  elif (( a==1 || b==1 )); then echo -e "${YELLOW}[ WARN ]${NC}"
  else echo -e "${RED}[ OFF ]${NC}"
  fi
}

# --- Domain / IP ---
get_domain() { cat "$AS_DOMAIN_FILE" 2>/dev/null || echo "not set"; }
get_ip() {
  if [[ -s /root/.ip ]]; then cat /root/.ip
  else hostname -I | awk '{print $1}'
  fi
}

# --- Validation (strict allowlists) ---
valid_username() { [[ "$1" =~ ^[a-zA-Z0-9_]{3,32}$ ]]; }
# Linux useradd NAME_REGEX on Rocky/RHEL: lowercase start, then [a-z0-9_-].
valid_ssh_username() { [[ "$1" =~ ^[a-z_][a-z0-9_]{2,31}$ ]]; }
valid_prefix()   { [[ "$1" =~ ^[a-zA-Z0-9_]{1,16}$ ]]; }
valid_number()   { [[ "$1" =~ ^[0-9]+$ ]]; }
valid_days()     { [[ "$1" =~ ^[0-9]+$ ]] && (( $1 >= 1 && $1 <= 3650 )); }
valid_duration() { [[ "$1" =~ ^[0-9]+[mhd]$ ]]; }
valid_uuid()     { [[ "$1" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; }
valid_password() {
  # Non-empty, no whitespace/control/colon (safe for chpasswd and configs)
  [[ -n "$1" ]] || return 1
  [[ "$1" == *[$'\n\r\t :']* ]] && return 1
  return 0
}
# STRICT lowercase domain allowlist (LDH labels). Uppercase is rejected,
# never normalized: invalid input must fail loudly.
valid_domain() {
  local d="$1"
  [[ -n "$d" && ${#d} -le 253 ]] || return 1
  [[ "$d" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$ ]]
}

# Validate user-entered domain and print the exact reason on failure.
domain_validate_or_error() {
  local d="$1"
  if [[ -z "$d" ]]; then
    err "Domain cannot be empty."; return 1
  fi
  if [[ "$d" == *[A-Z]* ]]; then
    err "Domain must be lowercase: uppercase letters are not allowed ($d)."; return 2
  fi
  if [[ "$d" =~ [[:space:]] ]]; then
    err "Domain must not contain whitespace ($d)."; return 3
  fi
  if ! valid_domain "$d"; then
    err "Invalid domain format: $d (lowercase letters, digits, hyphen; valid TLD)."; return 4
  fi
  return 0
}

gen_uuid() { cat /proc/sys/kernel/random/uuid; }
gen_pass() { tr -dc 'A-Za-z0-9' </dev/urandom | head -c "${1:-10}"; }

# Resolve the nologin shell path and ensure it is registered in /etc/shells.
# On Rocky Linux 9 the binary is /usr/sbin/nologin (with /sbin -> /usr/sbin).
# PAM's pam_shells rejects logins whose shell is not listed in /etc/shells,
# which surfaces to SSH/WS clients as "incorrect username or password".
ensure_nologin_shell() {
  local sh=""
  if [[ -x /usr/sbin/nologin ]]; then sh=/usr/sbin/nologin
  elif [[ -x /sbin/nologin ]]; then sh=/sbin/nologin
  fi
  [[ -z "$sh" ]] && { echo ""; return 1; }
  touch /etc/shells 2>/dev/null
  # Register both common paths so either resolves.
  grep -qxF "$sh" /etc/shells 2>/dev/null || echo "$sh" >> /etc/shells
  if [[ "$sh" == /usr/sbin/nologin ]] && [[ -e /sbin/nologin ]]; then
    grep -qxF "/sbin/nologin" /etc/shells 2>/dev/null || echo "/sbin/nologin" >> /etc/shells
  fi
  echo "$sh"
  return 0
}

# --- Duration -> seconds ---
duration_to_seconds() {
  local d="$1" v="${1%?}" u="${1: -1}"
  case "$u" in
    m) echo $(( v * 60 ));;
    h) echo $(( v * 3600 ));;
    d) echo $(( v * 86400 ));;
    *) echo 0;;
  esac
}

# --- Telegram ---
# Returns 0 if both bot token and chat id are configured.
tg_is_configured() {
  [[ -s "$AS_BOTKEY" && -s "$AS_CHATID" ]]
}

# Escape a string for Telegram HTML parse_mode. Per Telegram docs only &, <, >
# must be escaped (and & must be done first). Raw '&' inside vless/trojan
# share-links was making the API reject messages with HTTP 400.
html_escape() {
  local s="$1"
  s=${s//&/&amp;}
  s=${s//</&lt;}
  s=${s//>/&gt;}
  printf '%s' "$s"
}

# Low-level Telegram sendMessage. Args: body [parse_mode]. Echoes raw response.
_tg_raw() {
  local body="$1" mode="$2" token chat
  token=$(cat "$AS_BOTKEY" 2>/dev/null)
  chat=$(cat "$AS_CHATID" 2>/dev/null)
  [[ -z "$token" || -z "$chat" ]] && return 1
  local args=(-s --max-time 25 -X POST
    "https://api.telegram.org/bot${token}/sendMessage"
    -d chat_id="${chat}" -d disable_web_page_preview="true")
  [[ -n "$mode" ]] && args+=(-d parse_mode="$mode")
  args+=(--data-urlencode "text=${body}")
  curl "${args[@]}" 2>/dev/null
}

# Extract a numeric "retry_after" from a 429 response (default 2s).
_tg_retry_after() {
  local n; n=$(printf '%s' "$1" | grep -o '"retry_after":[0-9]\+' | grep -o '[0-9]\+')
  [[ "$n" =~ ^[0-9]+$ ]] && echo "$n" || echo 2
}

# Send a Telegram message. Tries HTML first; on rate-limit (429) it honours
# retry_after and retries; if HTML parsing still fails it falls back to plain
# text (tags stripped) so the content is delivered regardless. Returns 0 only
# when Telegram confirms "ok":true.
tg_send() {
  local text="$1" resp
  tg_is_configured || return 1
  # Accept both real newlines and literal %0A markers in the message body.
  text=${text//%0A/$'\n'}

  resp=$(_tg_raw "$text" "HTML")
  if [[ "$resp" == *'"error_code":429'* ]]; then
    sleep "$(_tg_retry_after "$resp")"
    resp=$(_tg_raw "$text" "HTML")
  fi
  [[ "$resp" == *'"ok":true'* ]] && return 0

  # Fallback: deliver as plain text (strip HTML tags) so it never silently drops.
  local plain; plain=$(printf '%s' "$text" | sed -e 's/<[^>]*>//g')
  resp=$(_tg_raw "$plain" "")
  if [[ "$resp" == *'"error_code":429'* ]]; then
    sleep "$(_tg_retry_after "$resp")"
    resp=$(_tg_raw "$plain" "")
  fi
  [[ "$resp" == *'"ok":true'* ]]
}

# --- Require root ---
require_root() {
  if [[ $EUID -ne 0 ]]; then err "This must be run as root."; exit 1; fi
}

# --- SSL Certificate Engine (Multi-Tier Fallback & Dual-Stack Pre-Flight) ---
# Scheme ported from @autoscript:
#   Tier 1: acme.sh (Let's Encrypt CA, ECC ec-256, standalone port 80, dual-stack --listen-v6)
#   Tier 2: certbot (standalone fallback)
#   Tier 3: acme.sh (ZeroSSL CA fallback)
#   Tier 4: restore previous valid cert if it still covers the domain,
#           otherwise emergency self-signed ECDSA (services never crash)
# Never deletes existing /etc/xray/xray.crt|key before a replacement succeeds.
obtain_ssl_certificates() {
  local domain="${1:-}"
  [[ -z "$domain" ]] && domain=$(get_domain | tr -d '\r\n')
  domain_validate_or_error "$domain" || return 1

  info "Initiating SSL certificate issuance for: ${domain}"
  mkdir -p /etc/xray /etc/haproxy
  printf '%s\n' "$domain" > /etc/xray/domain

  # Backup existing certificate pair so a failed renewal never leaves services
  # without a usable cert (this was the root cause of nginx/haproxy failures).
  local cert_backup=""
  if [[ -s /etc/xray/xray.crt && -s /etc/xray/xray.key ]]; then
    cert_backup=$(mktemp -d /tmp/scvpn-cert-backup.XXXXXX)
    cp -a /etc/xray/xray.crt "$cert_backup/xray.crt"
    cp -a /etc/xray/xray.key "$cert_backup/xray.key"
  fi

  # 1. Free port 80 for standalone ACME challenges.
  systemctl stop nginx haproxy httpd apache2 >/dev/null 2>&1 || true
  if command -v fuser >/dev/null 2>&1; then
    fuser -k 80/tcp >/dev/null 2>&1 || true
  fi

  # 2. Dual-Stack Pre-Flight Check (IPv4 & IPv6)
  local dns_v4_list="" dns_v6_list="" has_v6_kernel=0 v6_match=0 acme_v6_flag=""
  if [[ -f /proc/net/if_inet6 ]] && python3 -c "import socket; s=socket.socket(socket.AF_INET6, socket.SOCK_STREAM); s.close()" 2>/dev/null; then
    has_v6_kernel=1
  fi
  if command -v python3 >/dev/null 2>&1; then
    local dns_res
    dns_res=$(python3 - "$domain" <<'PY' 2>/dev/null || true
import socket, sys, ipaddress
domain = sys.argv[1].strip()
v4, v6 = [], []
try:
    v4 = sorted({r[4][0] for r in socket.getaddrinfo(domain, 80, socket.AF_INET)})
except Exception:
    pass
try:
    v6 = sorted({r[4][0] for r in socket.getaddrinfo(domain, 80, socket.AF_INET6)})
except Exception:
    pass
v6_matched = False
try:
    with open('/proc/net/if_inet6') as f:
        local_v6 = []
        for l in f:
            if not l.strip():
                continue
            h = l.split()[0]
            try:
                local_v6.append(ipaddress.ip_address(':'.join(h[i:i+4] for i in range(0, 32, 4))))
            except Exception:
                pass
    for a in v6:
        if ipaddress.ip_address(a) in local_v6:
            v6_matched = True
            break
except Exception:
    pass
print(' '.join(v4))
print(' '.join(v6))
print(1 if v6_matched else 0)
PY
)
    dns_v4_list=$(printf '%s\n' "$dns_res" | sed -n '1p')
    dns_v6_list=$(printf '%s\n' "$dns_res" | sed -n '2p')
    v6_match=$(printf '%s\n' "$dns_res" | sed -n '3p')
  fi

  info "Pre-Flight DNS A (IPv4): ${dns_v4_list:-none}"
  if [[ -n "$dns_v6_list" ]]; then
    info "Pre-Flight DNS AAAA (IPv6): ${dns_v6_list}"
    if [[ "$has_v6_kernel" -eq 1 ]]; then
      acme_v6_flag="--listen-v6"
      if [[ "$v6_match" == "1" ]]; then
        ok "Dual-Stack verified: domain IPv6 points to this host."
      else
        warn "Dual-Stack notice: domain has AAAA record but no exact local IPv6 match; ACME may fail if IPv6 is unrouted."
      fi
    else
      warn "Domain has AAAA record but kernel IPv6 is disabled; ACME may fail on IPv6-first validation."
    fi
  fi

  # 3. Lightweight acme.sh dependencies
  dnf install -y socat lsof --skip-broken >/dev/null 2>&1 || true

  local acme_bin=""
  if [[ -x /root/.acme.sh/acme.sh ]]; then
    acme_bin="/root/.acme.sh/acme.sh"
  elif [[ -x "$HOME/.acme.sh/acme.sh" ]]; then
    acme_bin="$HOME/.acme.sh/acme.sh"
  elif command -v acme.sh >/dev/null 2>&1; then
    acme_bin="$(command -v acme.sh)"
  fi

  local acme_email
  acme_email="admin-$(head -c 4 /dev/urandom | od -An -tu2 | tr -d ' \n')@${domain}"

  if [[ -z "$acme_bin" ]]; then
    info "Installing standalone acme.sh client..."
    if curl -sSL https://get.acme.sh 2>/dev/null | sh -s email="$acme_email" >/dev/null 2>&1; then
      :
    elif wget -qO- https://get.acme.sh 2>/dev/null | sh -s email="$acme_email" >/dev/null 2>&1; then
      :
    fi
    if [[ -x /root/.acme.sh/acme.sh ]]; then
      acme_bin="/root/.acme.sh/acme.sh"
    elif [[ -x "$HOME/.acme.sh/acme.sh" ]]; then
      acme_bin="$HOME/.acme.sh/acme.sh"
    fi
  fi

  local cert_issued=0

  # Tier 1: acme.sh Let's Encrypt CA
  if [[ -n "$acme_bin" && -x "$acme_bin" ]]; then
    info "[Tier 1] Requesting Let's Encrypt ECC certificate via acme.sh..."
    "$acme_bin" --register-account -m "$acme_email" --agree-tos >/dev/null 2>&1 || true
    "$acme_bin" --set-default-ca --server letsencrypt >/dev/null 2>&1 || true

    local -a issue_cmd=("$acme_bin" --issue -d "$domain" --standalone)
    [[ -n "$acme_v6_flag" ]] && issue_cmd+=("$acme_v6_flag")
    issue_cmd+=(-k ec-256 --force)

    if "${issue_cmd[@]}" >/tmp/scvpn_acme_tier1.log 2>&1; then
      if "$acme_bin" --installcert -d "$domain" \
            --fullchainpath /etc/xray/xray.crt \
            --keypath /etc/xray/xray.key --ecc >/dev/null 2>&1 \
         && [[ -s /etc/xray/xray.crt && -s /etc/xray/xray.key ]]; then
        cert_issued=1
        ok "Certificate issued via acme.sh (Let's Encrypt)."
      fi
    elif [[ -n "$acme_v6_flag" ]]; then
      if "$acme_bin" --issue -d "$domain" --standalone -k ec-256 --force >>/tmp/scvpn_acme_tier1.log 2>&1; then
        if "$acme_bin" --installcert -d "$domain" \
              --fullchainpath /etc/xray/xray.crt \
              --keypath /etc/xray/xray.key --ecc >/dev/null 2>&1 \
           && [[ -s /etc/xray/xray.crt && -s /etc/xray/xray.key ]]; then
          cert_issued=1
          ok "Certificate issued via acme.sh (Let's Encrypt, IPv4 mode)."
        fi
      fi
    fi
  fi

  # Tier 2: certbot standalone fallback
  if [[ "$cert_issued" -eq 0 ]]; then
    info "[Tier 2] Checking certbot standalone fallback..."
    if ! command -v certbot >/dev/null 2>&1; then
      dnf install -y certbot --skip-broken >/dev/null 2>&1 || true
    fi
    if command -v certbot >/dev/null 2>&1; then
      info "[Tier 2] Requesting certificate via certbot..."
      if certbot certonly --standalone --preferred-challenges http --agree-tos \
            --email "$acme_email" -d "$domain" --non-interactive --force-renewal \
            >/tmp/scvpn_certbot_tier2.log 2>&1; then
        if [[ -f "/etc/letsencrypt/live/$domain/fullchain.pem" && -f "/etc/letsencrypt/live/$domain/privkey.pem" ]]; then
          cp -f "/etc/letsencrypt/live/$domain/fullchain.pem" /etc/xray/xray.crt
          cp -f "/etc/letsencrypt/live/$domain/privkey.pem" /etc/xray/xray.key
          cert_issued=1
          ok "Certificate issued via certbot."
        fi
      fi
    fi
  fi

  # Tier 3: acme.sh ZeroSSL CA fallback
  if [[ "$cert_issued" -eq 0 && -n "$acme_bin" && -x "$acme_bin" ]]; then
    info "[Tier 3] Requesting ECC certificate via acme.sh (ZeroSSL CA fallback)..."
    "$acme_bin" --set-default-ca --server zerossl >/dev/null 2>&1 || true
    "$acme_bin" --register-account -m "$acme_email" --server zerossl >/dev/null 2>&1 || true
    if "$acme_bin" --issue -d "$domain" --standalone -k ec-256 --force >/tmp/scvpn_acme_tier3.log 2>&1; then
      if "$acme_bin" --installcert -d "$domain" \
            --fullchainpath /etc/xray/xray.crt \
            --keypath /etc/xray/xray.key --ecc >/dev/null 2>&1 \
         && [[ -s /etc/xray/xray.crt && -s /etc/xray/xray.key ]]; then
        cert_issued=1
        ok "Certificate issued via acme.sh (ZeroSSL)."
      fi
    fi
  fi

  # Tier 4: restore previous cert if valid for this domain, else emergency self-signed
  if [[ "$cert_issued" -eq 0 ]]; then
    warn "[Tier 4] Automated ACME validation failed for ${domain}."
    warn "Likely causes: DNS propagation delay or port 80 blocked by firewall/provider."
    for lf in /tmp/scvpn_acme_tier1.log /tmp/scvpn_certbot_tier2.log /tmp/scvpn_acme_tier3.log; do
      [[ -s "$lf" ]] && { echo "  --- $lf ---"; tail -n 3 "$lf" | sed 's/^/  /'; }
    done

    if [[ -n "$cert_backup" && -s "$cert_backup/xray.crt" ]] \
       && openssl x509 -in "$cert_backup/xray.crt" -noout -checkhost "$domain" 2>/dev/null | grep -q "does match"; then
      cp -a "$cert_backup/xray.crt" /etc/xray/xray.crt
      cp -a "$cert_backup/xray.key" /etc/xray/xray.key
      cert_issued=1
      warn "Restored previous valid certificate (still covers ${domain})."
    else
      info "Generating emergency self-signed ECDSA certificate so services stay up..."
      openssl ecparam -name prime256v1 -genkey -noout -out /etc/xray/xray.key 2>/dev/null
      openssl req -new -x509 -key /etc/xray/xray.key -out /etc/xray/xray.crt -days 30 \
        -subj "/CN=${domain}" >/dev/null 2>&1
      if [[ -s /etc/xray/xray.crt && -s /etc/xray/xray.key ]]; then
        cert_issued=1
        warn "Emergency self-signed certificate generated; HTTPS will not be trusted until renewal succeeds."
      fi
    fi
  fi

  [[ -n "$cert_backup" ]] && rm -rf "$cert_backup"

  if [[ "$cert_issued" -eq 0 ]] || ! openssl x509 -in /etc/xray/xray.crt -noout >/dev/null 2>&1 || [[ ! -s /etc/xray/xray.key ]]; then
    err "Certificate files invalid after issuance for ${domain}."
    return 1
  fi

  # Sync certificates atomically for HAProxy (and noobzvpns if present).
  chmod 644 /etc/xray/xray.crt
  chmod 600 /etc/xray/xray.key
  cat /etc/xray/xray.crt /etc/xray/xray.key > /etc/haproxy/haproxy.pem.tmp
  chmod 600 /etc/haproxy/haproxy.pem.tmp
  mv -f /etc/haproxy/haproxy.pem.tmp /etc/haproxy/haproxy.pem

  if [[ -d /etc/noobzvpns ]]; then
    cp -f /etc/xray/xray.crt /etc/noobzvpns/cert.pem
    cp -f /etc/xray/xray.key /etc/noobzvpns/key.pem
    chmod 600 /etc/noobzvpns/key.pem /etc/noobzvpns/cert.pem 2>/dev/null || true
  fi
  return 0
}

# Change domain + reissue certificate using the @autoscript scheme.
# Domain input is strictly validated (lowercase only, errors on uppercase).
change_domain_apply() {
  local new_domain="$1"
  domain_validate_or_error "$new_domain" || return 1

  local old_domain
  old_domain=$(cat /etc/xray/domain 2>/dev/null | tr -d '\r\n')

  local dns4 dns6
  dns4=$(getent ahostsv4 "$new_domain" 2>/dev/null | awk '{print $1}' | sort -u | tr '\n' ' ')
  dns6=$(getent ahostsv6 "$new_domain" 2>/dev/null | awk '{print $1}' | sort -u | tr '\n' ' ')
  if [[ -n "$dns4" ]]; then
    info "DNS A for $new_domain: $dns4"
  else
    warn "DNS A record for $new_domain not resolved yet."
  fi
  [[ -n "$dns6" ]] && info "DNS AAAA for $new_domain: $dns6"

  local ts old_re
  ts=$(date +%Y%m%d-%H%M%S)
  mkdir -p /etc/xray
  [[ -f /etc/xray/domain ]] && cp -a /etc/xray/domain "/tmp/scvpn-domain.$ts.bak"
  [[ -f /etc/nginx/scvpn.conf ]] && cp -a /etc/nginx/scvpn.conf "/tmp/scvpn-nginx.$ts.bak"

  printf '%s\n' "$new_domain" > /etc/xray/domain

  if [[ -f /etc/nginx/scvpn.conf ]]; then
    if [[ -n "$old_domain" && "$old_domain" != "$new_domain" ]]; then
      old_re="${old_domain//./\\.}"
      sed -i "s|${old_re}|${new_domain}|g" /etc/nginx/scvpn.conf 2>/dev/null || true
    fi
    # Always enforce server_name to the exact new domain.
    sed -i -E "s|^([[:space:]]*server_name[[:space:]]+)[^;]+;|\1${new_domain};|" /etc/nginx/scvpn.conf 2>/dev/null || true
  fi
  if [[ -f /var/www/html/index.html && -n "$old_domain" && "$old_domain" != "$new_domain" ]]; then
    old_re="${old_domain//./\\.}"
    sed -i "s|${old_re}|${new_domain}|g" /var/www/html/index.html 2>/dev/null || true
  fi

  if ! nginx -t >/dev/null 2>&1; then
    err "nginx config test failed after domain update:"
    nginx -t 2>&1 | tail -n 5
    [[ -f "/tmp/scvpn-domain.$ts.bak" ]] && cp -a "/tmp/scvpn-domain.$ts.bak" /etc/xray/domain
    [[ -f "/tmp/scvpn-nginx.$ts.bak" ]] && cp -a "/tmp/scvpn-nginx.$ts.bak" /etc/nginx/scvpn.conf
    return 1
  fi

  obtain_ssl_certificates "$new_domain"
  local ocr=$?

  # Always bring services back up (obtain stops haproxy/nginx for ACME).
  systemctl restart haproxy >/dev/null 2>&1 || true
  systemctl restart nginx >/dev/null 2>&1 || true
  systemctl restart xray >/dev/null 2>&1 || true
  sleep 1

  local rc=0 svc
  for svc in haproxy nginx xray; do
    if ! systemctl is-active --quiet "$svc"; then
      err "Service '$svc' failed to start after changing domain to $new_domain."
      rc=1
    fi
  done

  if [[ "$ocr" -ne 0 ]]; then
    err "Certificate issuance failed for $new_domain."
    return 1
  fi
  if [[ "$rc" -eq 0 ]]; then
    ok "Domain active: $new_domain (SSL synced, haproxy/nginx/xray running)."
  else
    err "Domain kept at $new_domain but a service failed. Check: journalctl -u haproxy -n 20"
  fi
  return "$rc"
}
