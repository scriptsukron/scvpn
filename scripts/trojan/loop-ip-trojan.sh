#!/usr/bin/env bash
# ========================================================
# Project: Autoscript VPN by scriptsukron
# Description: Service entrypoint for TROJAN IP-limit enforcement
# License: Apache License 2.0 (see LICENSE file)
# Repository: https://github.com/scriptsukron/scvpn
# ========================================================
exec /usr/local/sbin/limit-ip-trojan
