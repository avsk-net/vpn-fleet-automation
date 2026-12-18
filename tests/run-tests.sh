#!/usr/bin/env bash
# End-to-end tests in a disposable privileged systemd container (Ubuntu 24.04).
# Needs: docker, ansible-core + collections from requirements.yml (in PATH or ./.venv).
# Usage: tests/run-tests.sh [--keep]     (--keep leaves the container running for inspection)
set -uo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
for v in .venv ../.venv; do [ -x $v/bin/ansible-playbook ] && { export PATH="$(readlink -f $v/bin):$PATH"; break; }; done
export ANSIBLE_INVENTORY=tests/inventory.yml ANSIBLE_NOCOLOR=1
C=fleet-lab IMG=${FLEET_TEST_IMAGE:-jrei/systemd-ubuntu:24.04}
pass=0; fail=0
ok()   { printf '  \e[32mPASS\e[0m %s\n' "$1"; pass=$((pass+1)); }
bad()  { printf '  \e[31mFAIL\e[0m %s\n' "$1"; fail=$((fail+1)); }
check(){ local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
in_c() { docker exec $C bash -c "$1"; }
f()    { ./fleet "$@" --yes > /tmp/fleet-test.out 2>&1; cp /tmp/fleet-test.out "/tmp/fleet-test-$1.out"; }
cleanup() { [ "${1:-}" = "--keep" ] || docker rm -f $C >/dev/null 2>&1; }
trap 'cleanup "${KEEP:-}"' EXIT; [ "${1:-}" = "--keep" ] && KEEP=--keep

echo "== setup: container $C ($IMG)"
docker rm -f $C >/dev/null 2>&1
docker run -d --name $C --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw "$IMG" >/dev/null || exit 1
sleep 3
in_c 'export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -qq ocserv nginx libnginx-mod-stream iptables openssl python3 jq iproute2 >/dev/null 2>&1' || { echo "package install failed"; exit 1; }
docker cp tests/fixtures/ocserv.conf $C:/etc/ocserv/ocserv.conf
docker cp tests/fixtures/nginx.conf $C:/etc/nginx/nginx.conf
docker cp tests/fixtures/firewall-baseline.sh $C:/usr/local/sbin/firewall-baseline.sh
in_c 'mkdir -p /etc/ocserv/ssl && cd /etc/ocserv/ssl && openssl req -x509 -newkey rsa:2048 -nodes -days 40 -subj /CN=lab -keyout key.pem -out cert.pem 2>/dev/null && cat cert.pem key.pem > combined.pem
      touch /etc/ocserv/ocpasswd; systemctl restart ocserv nginx; /usr/local/sbin/firewall-baseline.sh
      iptables -t nat -A POSTROUTING -s 192.168.50.5/32 -m comment --comment per-user-snat -j SNAT --to-source 10.9.9.9'
snat() { in_c 'iptables -t nat -S POSTROUTING | grep -q per-user-snat'; }

echo "== read-only"
f discover all; check "discover writes inventory.csv with ocserv on 4439" grep -q '^fleet-lab,.*,1,4439,' out/inventory.csv
check "discover writes detected.yml groups on a full run" grep -q 'has_ocserv' inventory/detected.yml
git checkout -q -- inventory/detected.yml 2>/dev/null || printf '# Overwritten by `./fleet discover`.\nall:\n  children: {}\n' > inventory/detected.yml
f health fleet-lab; check "health writes a row to health.csv" grep -q '^fleet-lab,' out/health.csv

echo "== ocserv port"
f ocserv-port fleet-lab 5443
check "ocserv.conf tcp-port updated"        in_c 'grep -q "^tcp-port = 5443" /etc/ocserv/ocserv.conf'
check "nginx upstream follows"               in_c 'grep -q "127.0.0.1:5443;" /etc/nginx/nginx.conf'
check "ocserv listening on new port"         in_c 'ss -lntH | grep -q ":5443 "'
check "firewall drop-in written"             in_c 'grep -q 5443 /etc/firewall.d/50-fleet-ocserv.conf'
check "live rule added and persisted"        in_c 'iptables -C INPUT -p tcp -m tcp --dport 5443 -j ACCEPT && grep -q "dport 5443" /etc/iptables/rules.v4'
check "per-user SNAT untouched"              snat
f ocserv-port fleet-lab 5443; check "re-run is a no-op (changed=0)" grep -q 'changed=0' /tmp/fleet-test.out
./fleet ocserv-port fleet-lab 6443 --check > /tmp/fleet-test.out 2>&1
check "--check shows a diff ..."             grep -q '^+tcp-port = 6443' /tmp/fleet-test.out
check "... and changes nothing"              in_c 'grep -q "^tcp-port = 5443" /etc/ocserv/ocserv.conf'
f ocserv-port fleet-lab 70000; check "invalid port rejected up front" grep -q 'must be 1-65535' /tmp/fleet-test.out
in_c 'cp /etc/nginx/nginx.conf /tmp/ngx.ok; echo "garbage;" >> /etc/nginx/nginx.conf'
f ocserv-port fleet-lab 6000
check "failed change is rolled back"         in_c 'grep -q "^tcp-port = 5443" /etc/ocserv/ocserv.conf && systemctl is-active --quiet ocserv'
in_c 'cp /tmp/ngx.ok /etc/nginx/nginx.conf; systemctl reload nginx'

echo "== firewall"
f fw-open fleet-lab udp 9443
check "fw-open: live + drop-in"              in_c 'iptables -C INPUT -p udp -m udp --dport 9443 -j ACCEPT && grep -q 9443 /etc/firewall.d/60-fleet-extra.conf'
f fw-open fleet-lab udp 9443; check "fw-open is idempotent" grep -q 'changed=0' /tmp/fleet-test.out
f fw-close fleet-lab udp 9443
check "fw-close removes it"                  in_c '! iptables -C INPUT -p udp -m udp --dport 9443 -j ACCEPT 2>/dev/null'
f fw-close fleet-lab tcp 80; check "closing a baseline port warns" grep -q 'opened by the firewall baseline' /tmp/fleet-test.out
check "per-user SNAT still untouched"        snat
in_c '/usr/local/sbin/firewall-baseline.sh'
check "fleet ports survive a baseline rebuild" in_c 'iptables -C INPUT -p tcp -m tcp --dport 5443 -j ACCEPT'

echo "== run / script"
f run fleet-lab 'echo hello-from-$(hostname)'; check "run executes the command" grep -q 'hello-from-' /tmp/fleet-test.out
printf '#!/bin/bash\necho "script args: $*"\n' > /tmp/fleet-demo.sh
f script fleet-lab /tmp/fleet-demo.sh a b; check "script is pushed and run with args" grep -q 'script args: a b' /tmp/fleet-test.out
check "server-side log kept"                 in_c 'ls /var/log/fleet/ | grep -q script-'

echo "== sing-box (stub CLI)"
f singbox-install fleet-lab
check "singbox-install adds host_vars nodes" in_c 'jq -e ".nodes[]|select(.port==4048)" /var/lib/singbox-stub.json'
f singbox fleet-lab rotate vless-reality-4048 --port 4049
check "rotate --port: firewall follows"      in_c 'iptables -C INPUT -p tcp -m tcp --dport 4049 -j ACCEPT && ! iptables -C INPUT -p tcp -m tcp --dport 4048 -j ACCEPT 2>/dev/null'
check "state fetched back (params.json)"     grep -q 4049 out/singbox/fleet-lab/params.json
check "client file fetched (master.json)"    python3 -c 'import json;json.load(open("out/singbox/fleet-lab/master.json"))'
f singbox fleet-lab doctor; check "read-only subcommand runs" grep -q 'doctor: no errors' /tmp/fleet-test.out

echo "== provision / cert (stub installer)"
f provision fleet-lab
check "provision ships bundle + runs script" grep -q 'provision called with: --server-id 1 --protocols openconnect --domain lab.example.com' /tmp/fleet-test.out
check "provision verifies services"          bash -c "grep -A1 'Verify the services' /tmp/fleet-test.out | grep -q '^ok:' && grep -q 'failed=0' /tmp/fleet-test.out"
f cert fleet-lab lab.example.com
check "cert switches ocserv to the new cert" in_c 'grep -q "/lab.example.com/fullchain.pem" /etc/ocserv/ocserv.conf && systemctl is-active --quiet ocserv'

echo; echo "== $pass passed, $fail failed"
rm -rf out logs; [ $fail -eq 0 ]
