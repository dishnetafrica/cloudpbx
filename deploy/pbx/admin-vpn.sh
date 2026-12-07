#!/usr/bin/env bash
# DishNet Cloud PBX — private WireGuard VPN for staff access to the FusionPBX web UI.
#
# Why: staff connect over Starlink (CGNAT, no fixed public IP), so an IP allowlist
# cannot work. Each staff laptop gets its own WireGuard key; the web UI (443) is
# reachable only from the VPN subnet. SSH stays reachable for DigitalOcean's
# web console (see CLOUDPBX_SSH_OPEN).
#
#   sudo bash deploy/pbx/admin-vpn.sh setup [--apply]            # create wg-admin on the PBX
#   sudo bash deploy/pbx/admin-vpn.sh add-peer NAME PUBKEY [--apply]
#   sudo bash deploy/pbx/admin-vpn.sh list
#
# The staff member's private key is generated in their WireGuard app and never
# leaves the laptop; only its public key is given to add-peer.
set -euo pipefail
cd "$(dirname "$0")" && . ./lib.sh
require_root
load_env

IF=wg-admin
CONF=/etc/wireguard/$IF.conf
NET=${CLOUDPBX_ADMIN_VPN_NET:-10.99.0}       # /24; the PBX is .1
PORT=${CLOUDPBX_ADMIN_VPN_PORT:-51820}
valid_port "$PORT" || die "CLOUDPBX_ADMIN_VPN_PORT invalid"
[[ $NET =~ ^10\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || die "CLOUDPBX_ADMIN_VPN_NET must look like 10.99.0"

cmd=${1:-}; shift || true
name=""; pub=""
if [[ $cmd == add-peer ]]; then name=${1:-}; pub=${2:-}; shift 2 || true; fi
parse_mode "${1:-}"

public_ip() { ip -4 -o addr show dev eth0 scope global | awk '{print $4}' | cut -d/ -f1 | grep -vE '^10\.' | head -1; }

case $cmd in
setup)
  say "# admin VPN setup — mode: $([[ $APPLY -eq 1 ]] && echo APPLY || echo DRY-RUN)"
  if [[ -f $CONF ]]; then say "  $CONF exists — nothing to do"; exit 0; fi
  run apt-get install -y wireguard-tools
  if [[ $APPLY -eq 1 ]]; then
    install -d -m 700 /etc/wireguard
    umask 077
    key=$(wg genkey)
    printf '# DishNet Cloud PBX admin VPN — managed by deploy/pbx/admin-vpn.sh\n[Interface]\nAddress = %s.1/24\nListenPort = %s\nPrivateKey = %s\n' "$NET" "$PORT" "$key" > "$CONF"
    unset key
    chmod 600 "$CONF"
    say "  [do]   wrote $CONF (private key not printed)"
  else
    plan "write $CONF: Address $NET.1/24, ListenPort $PORT, new private key"
  fi
  run systemctl enable --now "wg-quick@$IF"
  say ""
  say "Next: in /etc/cloudpbx/cloudpbx.env set CLOUDPBX_ADMIN_ALLOW=$NET.0/24 and"
  say "CLOUDPBX_ADMIN_VPN_PORT=$PORT, then add each staff laptop with add-peer."
  ;;
add-peer)
  [[ -f $CONF ]] || die "run 'setup --apply' first"
  [[ $name =~ ^[a-z0-9][a-z0-9-]{1,30}$ ]] || die "NAME: lowercase letters, digits, dashes (e.g. james-macbook)"
  [[ $pub =~ ^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$ ]] || die "PUBKEY is not a WireGuard public key"
  grep -qF "PublicKey = $pub" "$CONF" && die "this key is already a peer"
  grep -qE "^# peer $name\$" "$CONF" && die "a peer named $name already exists"
  n=2; while grep -qF "AllowedIPs = $NET.$n/32" "$CONF"; do n=$((n+1)); done
  (( n <= 254 )) || die "VPN subnet full"
  if [[ $APPLY -eq 1 ]]; then
    printf '\n# peer %s\n[Peer]\nPublicKey = %s\nAllowedIPs = %s.%s/32\n' "$name" "$pub" "$NET" "$n" >> "$CONF"
    wg set "$IF" peer "$pub" allowed-ips "$NET.$n/32"
    say "  [do]   added $name as $NET.$n"
  else
    plan "add peer $name ($pub) as $NET.$n"
  fi
  spub=$(wg show "$IF" public-key 2>/dev/null || echo "<server public key — run setup --apply first>")
  cat <<CFG

=== Paste into the WireGuard app on $name (keep the PrivateKey line the app generated) ===
[Interface]
PrivateKey = (already in your app — do not change)
Address = $NET.$n/32

[Peer]
PublicKey = $spub
Endpoint = $(public_ip):$PORT
AllowedIPs = $NET.1/32
PersistentKeepalive = 25
=== Then open https://$NET.1 (certificate warning is expected: it is issued for
    ${CLOUDPBX_HOSTNAME:-the PBX hostname}) and log in as admin@${CLOUDPBX_HOSTNAME:-<hostname>} ===
CFG
  ;;
list)
  [[ -f $CONF ]] || die "admin VPN not set up"
  grep -E '^# peer |^AllowedIPs' "$CONF" | paste - - | awk '{print $3, $6}'
  wg show "$IF" latest-handshakes 2>/dev/null | sed 's/^/handshake: /'
  ;;
*) die "usage: admin-vpn.sh setup|add-peer NAME PUBKEY|list [--apply]" ;;
esac
