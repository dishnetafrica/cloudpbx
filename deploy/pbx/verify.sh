#!/usr/bin/env bash
# DishNet Cloud PBX — read-only post-install verification.
#   sudo bash deploy/pbx/verify.sh
# Output contains no secrets and is safe to paste into chat or a ticket.
set -uo pipefail
cd "$(dirname "$0")" && . ./lib.sh
require_root
load_env
HOST=${CLOUDPBX_HOSTNAME:-}
fail=0
pass() { printf 'PASS  %s\n' "$*"; }
wrn()  { printf 'WARN  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; fail=1; }

say "# DishNet Cloud PBX verify — $(hostname) — $(date -u +%FT%TZ)"
[[ -f /etc/cloudpbx/versions ]] && sed 's/^/INFO  /' /etc/cloudpbx/versions

# Services
for s in freeswitch nginx postgresql fail2ban; do
  systemctl is-active --quiet "$s" && pass "service $s active" || bad "service $s not active"
done
systemctl is-active --quiet event_guard && pass "service event_guard active (SIP brute-force blocking)" || bad "service event_guard not active"
systemctl is-active --quiet snmpd && bad "snmpd running (installer default community 'public')" || pass "snmpd not running"
systemctl is-active --quiet cloudpbx-tls-renew.timer && pass "TLS renewal timer active" || wrn "TLS renewal timer not active (run tls.sh)"

# Listening sockets: only these may listen on a non-loopback address
allowed_public="^(22|80|443|5060|5061|5080|5081${CLOUDPBX_ADMIN_VPN_PORT:+|$CLOUDPBX_ADMIN_VPN_PORT})\$"
while read -r proto addr; do
  port=${addr##*:}; ip=${addr%:*}; ip=${ip#[}; ip=${ip%]}
  case $ip in 127.*|::1) continue ;; esac
  if [[ $port =~ $allowed_public ]]; then :; else bad "unexpected listener $proto $addr"; fi
done < <(ss -Hlntu | awk '{print $1, $5}' | grep -vE ':(1[6-9][0-9]{3}|2[0-9]{4}|3[0-2][0-9]{3})$')
pass "listener check done (RTP ports excluded)"
ss -Hlnt '( sport = :8021 )' | awk '{print $4}' | grep -qvE '^(127\.0\.0\.1|\[::1\]):8021$' && bad "event socket 8021 listens beyond loopback" || pass "event socket 8021 loopback only"
ss -Hlnt '( sport = :5432 )' | awk '{print $4}' | grep -qvE '^(127\.0\.0\.1|\[::1\]):5432$' && bad "PostgreSQL listens beyond loopback" || pass "PostgreSQL loopback only"

# Secrets and permissions
grep -q 'value="ClueCon"' /etc/freeswitch/autoload_configs/event_socket.conf.xml && bad "event socket still uses default password" || pass "event socket password changed"
m=$(stat -c '%a %U:%G' /etc/fusionpbx/config.conf); [[ $m == "640 root:www-data" ]] && pass "config.conf $m" || bad "config.conf $m (want 640 root:www-data)"
for f in /etc/cron.daily/fusionpbx-backup /etc/cron.daily/fusionpbx-maintenance; do
  [[ -e $f ]] || continue; m=$(stat -c '%a' "$f"); [[ $m == 700 ]] && pass "$f $m" || bad "$f mode $m (contains DB password; want 700)"
done
pgh=$(find /etc/postgresql -path '*/main/pg_hba.conf' 2>/dev/null | head -1)
[[ -n $pgh ]] && { grep -E '^[[:space:]]*host' "$pgh" | grep -qw trust && bad "pg_hba.conf has 'trust' host rules" || pass "pg_hba.conf: no trust host rules"; }

# Firewall
iptables -S INPUT | grep -q -- '-P INPUT DROP' && pass "IPv4 INPUT policy DROP" || bad "IPv4 INPUT policy not DROP"
ip6tables -S INPUT | grep -q -- '-P INPUT DROP' && pass "IPv6 INPUT policy DROP" || bad "IPv6 INPUT policy not DROP"
open_to_all() { iptables -S INPUT | grep -E -- "--dport $1 -j ACCEPT" | grep -qv -- ' -s '; }
open_to_all 443 && bad "port 443 (web UI) open to everyone" || pass "port 443 restricted to ${CLOUDPBX_ADMIN_ALLOW:-allowlist}"
if [[ ${CLOUDPBX_SSH_OPEN:-no} == yes ]]; then
  pa=$(sshd -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2}')
  [[ $pa == no ]] && pass "SSH open to all, keys only" || wrn "SSH open to all AND password login enabled — switch to keys"
  systemctl is-active --quiet fail2ban && pass "fail2ban protects SSH" || bad "fail2ban not running while SSH is open"
else
  open_to_all 22 && bad "port 22 open to everyone" || pass "port 22 restricted to allowlist"
fi
if [[ -n ${CLOUDPBX_ADMIN_VPN_PORT:-} ]]; then
  systemctl is-active --quiet wg-quick@wg-admin && pass "admin VPN wg-admin up on UDP ${CLOUDPBX_ADMIN_VPN_PORT}" || bad "admin VPN wg-admin not running"
  say "INFO  admin VPN peers: $(wg show wg-admin peers 2>/dev/null | wc -l)"
fi
for p in 7443 1194; do iptables -S INPUT | grep -q -- "--dport $p " && bad "port $p open" || pass "port $p closed"; done
iptables -S INPUT | grep -q -- '-j sip-auth-fail' && pass "event_guard chains hooked" || bad "event_guard chains missing"

# FreeSWITCH
if fs_cli -x status >/dev/null 2>&1; then
  pass "fs_cli connects"
  fs_cli -x "sofia status" | grep -E 'internal|external' | sed 's/^/INFO  /'
  fs_cli -x "sofia status profile internal" | grep -qE 'TLS-BIND-URL.*:5061' && pass "SIP TLS on 5061" || bad "SIP TLS 5061 not bound on profile internal"
  n=$(fs_cli -x "show registrations count" | grep -oE '^[0-9]+' | head -1); say "INFO  registrations: ${n:-?}"
else bad "fs_cli cannot connect (check /root/.fs_cli_conf)"; fi

# TLS certificate
if [[ -n $HOST ]]; then
  end=$(echo | openssl s_client -connect 127.0.0.1:5061 -servername "$HOST" 2>/dev/null | openssl x509 -noout -enddate -subject 2>/dev/null)
  if [[ $end == *"$HOST"* ]]; then
    exp=$(date -d "$(sed -n 's/^notAfter=//p' <<<"$end")" +%s); days=$(( (exp - $(date +%s)) / 86400 ))
    (( days > 14 )) && pass "SIP TLS cert for $HOST, $days days left" || bad "SIP TLS cert expires in $days days"
  else bad "SIP TLS cert on 5061 is not for $HOST"; fi
fi

say ""
[[ $fail -eq 0 ]] && say "RESULT: PASS" || say "RESULT: FAIL"
exit $fail
