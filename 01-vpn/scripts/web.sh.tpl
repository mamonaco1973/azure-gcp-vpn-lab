#!/bin/bash
# ==============================================================================
# web.sh — "Hello from <cloud>" on port 80
#
# The VM has no internet path, so nothing is installed: python3's built-in
# file server, already on the Ubuntu image, serves one line of text.
# ==============================================================================

set -euo pipefail

mkdir -p /opt/azure-gcp-vpn/www
echo "Hello from ${cloud}" > /opt/azure-gcp-vpn/www/index.html

cat > /etc/systemd/system/azure-gcp-vpn-web.service <<'UNIT'
[Unit]
Description=VPN lab web page
After=network-online.target

[Service]
ExecStart=/usr/bin/python3 -m http.server 80 --directory /opt/azure-gcp-vpn/www
Restart=always

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now azure-gcp-vpn-web.service

touch /opt/azure-gcp-vpn/ready
