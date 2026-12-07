#!/usr/bin/env bash
# DishNet Cloud PBX — read-only preflight for a NEW PBX Droplet.
#   sudo bash deploy/pbx/preflight.sh
# Changes nothing. Prints PASS/WARN/FAIL lines that are safe to paste (no secrets).
set -uo pipefail
cd "$(dirname "$0")" && . ./lib.sh
require_root
load_env

fail=0
pass() { printf 'PASS  %s\n' "$*"; }
wrn()  { printf 'WARN  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; fail=1; }

for c in ip ss getent df awk; do command -v "$c" >/dev/null || { echo "FAIL  required command $c missing (apt-get install -y iproute2)"; exit 1; }; done

say "# DishNet Cloud PBX preflight — $(hostname) — $(date -u +%FT%TZ)"

# OS
. /etc/os-release
case "${ID:-}-${VERSION_ID:-}" in
  debian-12|debian-13) pass "OS $PRETTY_NAME" ;;
  *) bad "OS $PRETTY_NAME — FusionPBX's installer supports Debian 12/13 only" ;;
esac
[[ $(uname -m) == x86_64 ]] && pass "arch x86_64" || bad "arch $(uname -m)"

# Resources
mem_mb=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
if   (( mem_mb >= 7500 )); then pass "RAM ${mem_mb} MB"
elif (( mem_mb >= 3800 )); then wrn  "RAM ${mem_mb} MB — enough for the lab, 8 GB recommended for the pilot"
else bad "RAM ${mem_mb} MB — FreeSWITCH is compiled from source; need ≥ 4 GB"; fi
cpus=$(nproc); (( cpus >= 2 )) && pass "vCPU $cpus" || bad "vCPU $cpus (need ≥ 2)"
free_gb=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
(( free_gb >= 30 )) && pass "disk free ${free_gb} GB" || bad "disk free ${free_gb} GB (need ≥ 30)"

# Not already installed
[[ -e /var/www/fusionpbx || -e /etc/freeswitch ]] && bad "FusionPBX/FreeSWITCH already present — this preflight is for a fresh server" || pass "no existing FusionPBX/FreeSWITCH"

# Settings
host=${CLOUDPBX_HOSTNAME:-}
valid_fqdn "$host" && pass "CLOUDPBX_HOSTNAME=$host" || bad "CLOUDPBX_HOSTNAME missing/invalid (set it in $CLOUDPBX_ENV_FILE)"
valid_email "${CLOUDPBX_LE_EMAIL:-}" && pass "CLOUDPBX_LE_EMAIL set" || bad "CLOUDPBX_LE_EMAIL missing/invalid"
valid_cidr_list "${CLOUDPBX_ADMIN_ALLOW:-}" 2>/dev/null && pass "CLOUDPBX_ADMIN_ALLOW=${CLOUDPBX_ADMIN_ALLOW}" || bad "CLOUDPBX_ADMIN_ALLOW missing/invalid (SSH/HTTPS allowlist; 0.0.0.0/0 refused)"
valid_cidr_list "${CLOUDPBX_CARRIER_ALLOW:-}" 1 2>/dev/null && pass "CLOUDPBX_CARRIER_ALLOW=${CLOUDPBX_CARRIER_ALLOW:-<empty: 5080-5081 closed>}" || bad "CLOUDPBX_CARRIER_ALLOW invalid"

# Public IPv4 on the interface (DigitalOcean: no 1:1 NAT)
pub=$(ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1 | grep -vE '^(10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)' | head -1)
[[ -n $pub ]] && pass "public IPv4 on interface: $pub" || bad "no public IPv4 on any interface"
# DigitalOcean: the VPC address is on eth1; eth0 also carries a 10.x "anchor" address.
priv=$(ip -4 -o addr show dev eth1 scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -1)
[[ -n $priv ]] || priv=$(ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1 | grep -E '^(10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)' | head -1)
[[ -n $priv ]] && pass "VPC address: $priv" || wrn "no private VPC address (needed later for the integration service)"

# DNS
if [[ -n $host ]]; then
  dns=$(getent ahostsv4 "$host" | awk '{print $1}' | sort -u | tr '\n' ' ')
  if [[ -z $dns ]]; then bad "DNS: $host does not resolve"
  elif [[ " $dns " == *" $pub "* ]]; then pass "DNS: $host -> $dns"
  else bad "DNS: $host -> $dns, but this server's public IP is ${pub:-?}"; fi
  wc=$(getent ahostsv4 "pbx-preflight-test.$host" | awk '{print $1}' | sort -u | tr '\n' ' ')
  [[ " $wc " == *" $pub "* ]] && pass "DNS: wildcard *.$host -> this server" || wrn "DNS: wildcard *.$host not pointing here (needed for tenant domains in Phase 3)"
fi

# Ports that must be free
for p in 80 443 5060 5061 5080 8021 5432; do
  if ss -Hlntu "( sport = :$p )" | grep -q .; then bad "port $p already in use"; else pass "port $p free"; fi
done

# Time
if timedatectl show -p NTPSynchronized --value 2>/dev/null | grep -q yes; then pass "clock NTP-synchronised"; else wrn "clock not NTP-synchronised (SIP digest/TLS need correct time)"; fi

# Outbound reachability needed by the installer
command -v curl >/dev/null || bad "curl not installed (apt-get install -y curl)"
for u in https://github.com https://apt.postgresql.org https://deb.debian.org; do
  if curl -fsS -o /dev/null --max-time 10 "$u"; then pass "reach $u"; else bad "cannot reach $u"; fi
done

say ""
[[ $fail -eq 0 ]] && say "RESULT: PASS — ready for install.sh" || say "RESULT: FAIL — fix the FAIL lines first"
exit $fail
