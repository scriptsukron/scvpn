# Autoscript VPN

## Supported Protocols

- **SSH**: OpenSSH + Dropbear (SSH-over-WebSocket)
- **VLESS**: WebSocket (TLS / non-TLS) via Xray-core
- **VMESS**: WebSocket (TLS / non-TLS) via Xray-core
- **Trojan**: WebSocket (TLS / non-TLS) via Xray-core
- **OpenVPN**: TCP 1194

## Ports

| Service | Port | Notes |
|---------|------|-------|
| OpenSSH | 22, 3303 | Management |
| Dropbear | 109 | SSH |
| HTTP | 80 | HAProxy → Nginx |
| HTTPS / TLS | 443 | HAProxy → Nginx → Xray/SSH-WS |
| BadVPN / UDPGW | 7300/udp | Provided by SSH-WS |
| OpenVPN | 1194/tcp | |

## VPS Requirements

- OS: **Rocky Linux 9** (x86_64)
- Root Access
- Domain / Subdomain pointed to server IP

## Installation Code

```shell
dnf install epel-release -y ; dnf update -y ; dnf install wget curl openssl screen -y ; mkdir -p /run/screen ; chmod 700 /run/screen ; curl -sSL -o install.sh https://raw.githubusercontent.com/scriptsukron/scvpn/main/install.sh || wget -q -O install.sh https://raw.githubusercontent.com/scriptsukron/scvpn/main/install.sh ; chmod +x install.sh ; screen -S autoscript ./install.sh ; if [ $? -ne 0 ]; then rm -f install.sh; fi
```
