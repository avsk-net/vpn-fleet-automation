#!/bin/bash
# Minimal flush-and-rebuild firewall baseline (models a typical hand-maintained VPN firewall).
# Extra ports come from drop-ins: FW_TCP_PORTS / FW_UDP_PORTS in /etc/firewall.d/*.conf
iptables -t nat -F; iptables -F; iptables -X
iptables -A INPUT -i lo -j ACCEPT
iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A INPUT -p tcp -m tcp --dport 22 -j ACCEPT
iptables -A INPUT -p tcp -m tcp --dport 80 -j ACCEPT
iptables -A INPUT -p tcp -m tcp --dport 443 -j ACCEPT
iptables -A INPUT -p tcp -m tcp --dport 4439 -j ACCEPT
iptables -A INPUT -p tcp -m tcp --dport 4437 -j ACCEPT
FW_TCP_PORTS=""; FW_UDP_PORTS=""
for f in /etc/firewall.d/*.conf; do [ -f "$f" ] && . "$f"; done
for p in $FW_TCP_PORTS; do iptables -C INPUT -p tcp -m tcp --dport $p -j ACCEPT 2>/dev/null || iptables -A INPUT -p tcp -m tcp --dport $p -j ACCEPT; done
for p in $FW_UDP_PORTS; do iptables -C INPUT -p udp -m udp --dport $p -j ACCEPT 2>/dev/null || iptables -A INPUT -p udp -m udp --dport $p -j ACCEPT; done
iptables -A INPUT -j REJECT
iptables -t nat -A POSTROUTING -s 192.168.0.0/16 -j MASQUERADE
mkdir -p /etc/iptables && iptables-save > /etc/iptables/rules.v4
