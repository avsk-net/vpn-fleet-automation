#!/bin/bash
# Stub sing-box management CLI implementing the subset of the contract the tests use.
# State lives in a JSON file; firewall openings go through the same drop-in mechanism.
set -e
S=/var/lib/singbox-stub.json; [ -f $S ] || echo '{"nodes":[]}' > $S
fw() { mkdir -p /etc/firewall.d; ports=$(jq -r '[.nodes[].port|tostring]|join(" ")' $S)
       echo "FW_TCP_PORTS=\"\$FW_TCP_PORTS $ports\"" > /etc/firewall.d/singbox.conf
       for p in $ports; do iptables -C INPUT -p tcp -m tcp --dport $p -j ACCEPT 2>/dev/null || iptables -I INPUT 3 -p tcp -m tcp --dport $p -j ACCEPT; done; }
case $1 in
  version) echo "singbox-cli 1.0.0";;
  install) jq --arg t "$2-$3" --arg p "$2" --argjson n "$3" '.nodes += [{tag:$t,proto:$p,port:$n}]' $S > $S.n && mv $S.n $S; fw; echo "[OK] installed $2 on $3";;
  rotate)  [ "$3" = "--port" ] || { echo "only --port supported in stub"; exit 2; }
           old=$(jq -r --arg t "$2" '.nodes[]|select(.tag==$t)|.port' $S); [ -n "$old" ] || { echo "no such tag $2"; exit 1; }
           jq --arg t "$2" --argjson n "$4" '(.nodes[]|select(.tag==$t)) |= (.port=$n|.tag=(.proto+"-"+($n|tostring)))' $S > $S.n && mv $S.n $S
           iptables -D INPUT -p tcp -m tcp --dport $old -j ACCEPT 2>/dev/null || true; fw; echo "[OK] $2 moved $old -> $4";;
  list)    jq -r '.nodes[]|"  \(.tag)  port=\(.port)"' $S;;
  params)  cat $S;;
  show-master) jq '{outbounds: [.nodes[]|{type:.proto,tag:.tag,server_port:.port}]}' $S;;
  doctor)  echo "[OK] doctor: no errors";;
  *) echo "stub: unsupported subcommand $1"; exit 2;;
esac
