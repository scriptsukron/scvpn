# Autoscript VPN — API Reference

The Go API server (`api-server`, module `github.com/scriptsukron/scvpn-api`)
listens on `127.0.0.1:9000` and is exposed through nginx at
`https://<your-domain>/api/`.

| Item | Value |
|------|-------|
| Base URL | `https://<your-domain>/api/v1` |
| Auth | `Authorization: Bearer <token>` (all routes except `/health`) |
| Content-Type | `application/json` |
| Service | `api-server.service` (see `files/api-server.service`) |
| Tokens | table `tokens` in `/etc/api/api.db` (manage via `menu-api`) |

Tokens are managed from the **REST API Panel** menu (`menu-api`) or directly in
SQLite:

```bash
sqlite3 /etc/api/api.db "SELECT id, name, token FROM tokens ORDER BY id DESC;"
```

## Routes

### Health
- `GET /api/v1/health` — no auth.

### Accounts
`{protocol}` is one of `ssh`, `vless`, `vmess`, `trojan`.

- `POST /api/v1/accounts/{protocol}` — create account.
- `GET /api/v1/accounts/{protocol}?page=1&per_page=20` — list accounts (meta: total/page/per_page).
- `GET /api/v1/accounts/{protocol}/{username}` — get account.
- `PUT /api/v1/accounts/{protocol}/{username}` — update account.
- `DELETE /api/v1/accounts/{protocol}/{username}` — soft-delete account.
- `POST /api/v1/accounts/{protocol}/{username}/renew` — body `{"days":N}`.
- `POST /api/v1/accounts/{protocol}/{username}/recovery` — re-add a deleted/suspended/expired account; optional body `{"days":N}` extends expiry (`days` is required when the account is already expired).

### Trials
- `POST /api/v1/trials/{protocol}` — body `{"duration":"30m","limit_ip":2}`.

### Config
- `GET /api/v1/config/{protocol}/{username}?domain=<optional>` — share link.
- `GET /api/v1/config/openvpn/{username}` — download `.ovpn` profile.

### Monitoring
- `GET /api/v1/status` — service status list.
- `GET /api/v1/monitor/{protocol}` — recently connected users/IPs.
- `GET /api/v1/bandwidth` — bandwidth stats.

### System
- `GET /api/v1/system/info` — system information.
- `GET /api/v1/system/services` — service statuses.
- `GET /api/v1/system/slowdns` — SlowDNS status/keys.

## Request fields

### Create account (`POST /api/v1/accounts/{protocol}`)

| Field | Rule |
|-------|------|
| `username` | 3–32 chars, `[a-zA-Z0-9_]` only |
| `password` (SSH) | non-empty, no spaces/tabs/newlines/colons |
| `secret` (VLESS/VMESS) | UUIDv4; auto-generated if omitted |
| `secret` (Trojan) | non-whitespace string; auto-generated if omitted |
| `quota` | integer GB, `0` = unlimited |
| `limit_ip` | integer, `0` = unlimited |
| `days` | integer 1–3650 (used when `duration` is empty) |
| `duration` | `<n>m` / `<n>h` / `<n>d` (e.g. `30m`, `2h`, `7d`); exact TTL |

Either `days` or `duration` must be supplied. Short durations (e.g. `30m`) are
honoured exactly (not rounded up to days).

## Response envelope

Success:
```json
{
  "success": true,
  "code": 200,
  "message": "Account retrieved successfully",
  "data": { }
}
```

Error:
```json
{
  "success": false,
  "code": 404,
  "error": {
    "type": "NOT_FOUND",
    "message": "Account not found",
    "details": []
  }
}
```

| Code | Meaning |
|------|---------|
| 200 | OK (get / list / update / delete / renew / recovery) |
| 201 | Created (create / trial) |
| 400 | Invalid input or validation failed |
| 401 | Missing/invalid Bearer token |
| 403 | Forbidden |
| 404 | Account not found |
| 409 | Username / secret already in use |
| 429 | Rate limit exceeded |
| 500 | Server-side failure |

## Database

- `/etc/xray/xray.db` — accounts table shared with the bash CLI scripts.
- `/etc/api/api.db` — `tokens`, `rate_limits`, `api_log` tables.

## Example

```bash
TOKEN="<token from /etc/api/api.db>"
curl -s -H "Authorization: Bearer $TOKEN" \
  https://<your-domain>/api/v1/accounts/vmess
```
