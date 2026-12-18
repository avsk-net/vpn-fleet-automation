#!/bin/bash
# Stub cert script: <email> <domain>. Issues a self-signed cert instead of ACME and points ocserv at it.
set -e
email=$1; domain=$2; d=/etc/ssl/fleet-lab/$domain
mkdir -p $d
openssl req -x509 -newkey rsa:2048 -nodes -days 90 -subj "/CN=$domain" -keyout $d/privkey.pem -out $d/fullchain.pem 2>/dev/null
sed -i "s|^server-cert.*|server-cert = $d/fullchain.pem|; s|^server-key.*|server-key = $d/privkey.pem|" /etc/ocserv/ocserv.conf
systemctl restart ocserv
echo "certificate for $domain installed (contact $email)"
