#!/bin/bash
# Stub provision script: prints what a real installer would do, makes sure ocserv runs.
echo "provision called with: $*"
for step in packages ocserv firewall monitoring; do echo "[stub] $step ... ok"; sleep 1; done
systemctl restart ocserv
