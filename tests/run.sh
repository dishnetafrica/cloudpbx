#!/usr/bin/env bash
# shellcheck disable=SC2016  # literal $ strings are intentional test data
# Unit tests for deploy/pbx/lib.sh and static checks of the deploy scripts.
#   bash tests/run.sh            (no root needed)
#   RUN_IPTABLES=1 sudo -E bash tests/run.sh   (also validates rules with iptables-restore --test)
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=../deploy/pbx/lib.sh
. "$ROOT/deploy/pbx/lib.sh"
n=0; bad=0
ok()   { n=$((n+1)); if "$@"; then :; else bad=$((bad+1)); printf 'FAIL: %s\n' "$*"; fi; }
nok()  { n=$((n+1)); if "$@" 2>/dev/null; then bad=$((bad+1)); printf 'FAIL (expected false): %s\n' "$*"; fi; }
eq()   { n=$((n+1)); [[ $1 == "$2" ]] || { bad=$((bad+1)); printf 'FAIL: %s\n  got:  %q\n  want: %q\n' "$3" "$1" "$2"; }; }
has()  { n=$((n+1)); grep -qF -- "$2" <<<"$1" || { bad=$((bad+1)); printf 'FAIL: %s: missing %q\n' "$3" "$2"; }; }
lacks(){ n=$((n+1)); grep -qF -- "$2" <<<"$1" && { bad=$((bad+1)); printf 'FAIL: %s: unexpected %q\n' "$3" "$2"; }; return 0; }

# --- validation
ok  valid_fqdn sip.dishnetuganda.com
ok  valid_fqdn acme.sip.dishnetuganda.com
nok valid_fqdn localhost
nok valid_fqdn 'sip.dishnetuganda.com;rm -rf /'
nok valid_fqdn SIP.DISHNET.COM
nok valid_fqdn -bad.example.com
ok  valid_email noc@dishnetuganda.com
nok valid_email 'noc@dishnet uganda.com'
ok  valid_ipv4 165.227.89.92
nok valid_ipv4 256.1.1.1
nok valid_ipv4 01.2.3.4
nok valid_ipv4 1.2.3
ok  valid_cidr 10.20.0.0/24
ok  valid_cidr 165.227.89.92
nok valid_cidr 0.0.0.0/0
nok valid_cidr 10.0.0.0/33
nok valid_cidr '10.0.0.0/24 -j ACCEPT'
ok  valid_cidr_list '165.227.89.92, 41.210.1.0/24'
nok valid_cidr_list ''
ok  valid_cidr_list '' 1
nok valid_cidr_list '1.2.3.4,0.0.0.0/0'
eq  "$(split_list ' a ,, b,c ')" $'a\nb\nc' "split_list trims and drops empties"

# --- ip matching (lock-out guard)
ok  ip_in_cidr 165.227.89.92 165.227.89.92
ok  ip_in_cidr 41.210.1.77 41.210.1.0/24
nok ip_in_cidr 41.210.2.77 41.210.1.0/24
ok  ip_in_cidr 10.255.255.255 10.0.0.0/8
ok  ip_in_list 41.210.1.5 '165.227.89.92,41.210.1.0/28'
nok ip_in_list 41.210.1.50 '165.227.89.92,41.210.1.0/28'
nok ip_in_list 1.2.3.4 ''

# --- firewall rendering
r=$(render_rules_v4 '165.227.89.92,41.210.1.0/28' '')
has   "$r" ':INPUT DROP [0:0]' "v4 default drop"
has   "$r" ':FORWARD DROP [0:0]' "v4 forward drop"
has   "$r" '-A INPUT -s 165.227.89.92 -p tcp --dport 22 -j ACCEPT' "ssh from hub"
has   "$r" '-A INPUT -s 41.210.1.0/28 -p tcp --dport 443 -j ACCEPT' "https from office"
lacks "$r" '-A INPUT -p tcp --dport 22 -j ACCEPT' "ssh not open to all"
lacks "$r" '-A INPUT -p tcp --dport 443 -j ACCEPT' "https not open to all"
lacks "$r" '7443' "wss closed"
lacks "$r" '1194' "openvpn closed"
lacks "$r" '5080' "carrier ports closed when no carriers"
has   "$r" '-A INPUT -p udp --dport 5060:5061 -j ACCEPT' "sip udp open"
has   "$r" '-A INPUT -p tcp --dport 5060:5061 -j ACCEPT' "sip tcp/tls open"
has   "$r" '-A INPUT -p udp --dport 16384:32768 -j ACCEPT' "rtp open"
has   "$r" '-A INPUT -j sip-auth-fail' "event_guard hook"
has   "$r" 'friendly-scanner' "scanner drop"
first_jump=$(grep -n -- '-A INPUT' <<<"$r" | head -1)
has   "$first_jump" 'sip-auth-ip' "event_guard chain evaluated first"
eq    "$(grep -c '^COMMIT$' <<<"$r")" 2 "two tables committed"
r=$(render_rules_v4 '165.227.89.92' '196.0.0.10,196.0.0.11')
has   "$r" '-A INPUT -s 196.0.0.10 -p udp --dport 5080:5081 -j ACCEPT' "carrier 1"
has   "$r" '-A INPUT -s 196.0.0.11 -p tcp --dport 5080:5081 -j ACCEPT' "carrier 2"
r=$(render_rules_v4 '10.99.0.0/24' '' yes 51820)
has   "$r" '-A INPUT -p tcp --dport 22 -j ACCEPT' "ssh open when SSH_OPEN=yes"
lacks "$r" '-s 10.99.0.0/24 -p tcp --dport 22' "no redundant per-cidr ssh rule"
has   "$r" '-A INPUT -s 10.99.0.0/24 -p tcp --dport 443 -j ACCEPT' "web UI only from admin VPN"
lacks "$r" '-A INPUT -p tcp --dport 443 -j ACCEPT' "web UI never open to all"
has   "$r" '-A INPUT -p udp --dport 51820 -j ACCEPT' "admin VPN port open"
r=$(render_rules_v4 '10.99.0.0/24' '' no '')
lacks "$r" '51820' "no VPN port unless configured"
lacks "$r" '-A INPUT -p tcp --dport 22 -j ACCEPT' "ssh closed to all by default"
ok  valid_port 51820
nok valid_port 0
nok valid_port 70000
nok valid_port '51820;x'
k=$(head -c 32 /dev/urandom | base64); export k
ok  eval '[[ $k =~ ^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$ ]]'
r6=$(render_rules_v6)
has   "$r6" ':INPUT DROP [0:0]' "v6 default drop"
has   "$r6" '-A INPUT -p ipv6-icmp -j ACCEPT' "v6 icmp for neighbour discovery"
lacks "$r6" 'dport' "v6 opens no service port"

if [[ ${RUN_IPTABLES:-0} == 1 ]]; then
  ok bash -c "$(declare -f split_list render_rules_v4); render_rules_v4 '165.227.89.92,41.210.1.0/28' '196.0.0.10' | iptables-restore --test"
  ok bash -c "$(declare -f split_list render_rules_v4); render_rules_v4 '10.99.0.0/24' '' yes 51820 | iptables-restore --test"
  ok bash -c "$(declare -f render_rules_v6); render_rules_v6 | ip6tables-restore --test"
fi

# --- config.conf editing
t=$(mktemp)
printf 'switch.conf.dir = /etc/freeswitch\n' > "$t"
set_conf_key "$t" switch.event_socket.password Abc123
eq "$(grep -c 'switch.event_socket.password' "$t")" 1 "key appended once"
set_conf_key "$t" switch.event_socket.password Xyz789
eq "$(grep 'switch.event_socket.password' "$t")" 'switch.event_socket.password = Xyz789' "key replaced"
nok bash -c ". '$ROOT/deploy/pbx/lib.sh'; set_conf_key '$t' k 'a;b'"
rm -f "$t"
pw=$(random_alnum 32); eq "${#pw}" 32 "random length"; ok eval '[[ $pw =~ ^[A-Za-z0-9]+$ ]]'

# --- env loading accepts only CLOUDPBX_ KEY=VALUE lines
t=$(mktemp)
printf '# c\nCLOUDPBX_HOSTNAME=sip.dishnetuganda.com\nCLOUDPBX_LE_EMAIL="noc@dishnetuganda.com"\n' > "$t"
eq "$(env -u CLOUDPBX_HOSTNAME -u CLOUDPBX_LE_EMAIL bash -c ". '$ROOT/deploy/pbx/lib.sh'; load_env '$t'; echo \$CLOUDPBX_HOSTNAME \$CLOUDPBX_LE_EMAIL")" \
   "sip.dishnetuganda.com noc@dishnetuganda.com" "env file loaded, quotes stripped"
printf 'CLOUDPBX_X=1\n$(touch /tmp/pwned)\n' > "$t"
nok bash -c ". '$ROOT/deploy/pbx/lib.sh'; load_env '$t'"
eq "$(CLOUDPBX_HOSTNAME=override.example.com bash -c ". '$ROOT/deploy/pbx/lib.sh'; printf 'CLOUDPBX_HOSTNAME=file.example.com\n' > '$t'; load_env '$t'; echo \$CLOUDPBX_HOSTNAME")" \
   "override.example.com" "environment overrides file"
rm -f "$t"

# --- static checks on the scripts
for f in "$ROOT"/deploy/pbx/*.sh; do ok bash -n "$f"; done
inst=$(cat "$ROOT/deploy/pbx/install.sh")
has   "$inst" 'CLOUDPBX_FPI_COMMIT' "installer pinned"
lacks "$inst" 'curl | sh' "no pipe-to-shell"
has   "$inst" 'DEBIAN_FRONTEND=noninteractive' "installer never prompts"
has   "$inst" './install.sh ) </dev/null' "installer gets no keyboard input"
h=$(cat "$ROOT/deploy/pbx/harden.sh")
has   "$h" 'iptables-apply -t 60' "firewall applied with auto-revert"
has   "$h" 'ip_in_list "$ssh_src"' "lock-out guard"
grep -q 'PrivateKey = %s' "$ROOT/deploy/pbx/admin-vpn.sh" && ok true
lacks "$(grep -n 'say\|printf' "$ROOT/deploy/pbx/admin-vpn.sh" | grep -v 'PrivateKey = %s' | grep -v 'already in your app')" '$key' "admin VPN never prints the server private key"
lacks "$h" 'sshd_config' "harden never edits sshd"
nok   grep -rEn '(password|passwd)[[:space:]]*=[[:space:]]*[A-Za-z0-9]{8,}' "$ROOT/deploy"

printf '%d checks, %d failed\n' "$n" "$bad"
exit $(( bad > 0 ))
