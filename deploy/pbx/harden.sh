#!/usr/bin/env bash
# DishNet Cloud PBX — post-install hardening. Run after install.sh. Idempotent.
#
#   sudo bash deploy/pbx/harden.sh             # DRY RUN
#   sudo bash deploy/pbx/harden.sh --apply
#
# What it changes (each step is explained in docs/phase2-runbook.md §6):
#   1. stops and disables snmpd (the installer enables it with community "public")
#   2. file modes: /etc/fusionpbx/config.conf 640 root:www-data; DB-password cron files 700
#   3. replaces the default event-socket password "ClueCon" with a random one
#      (event_socket.conf.xml + switch.event_socket.password in config.conf + /root/.fs_cli_conf)
#   4. firewall: HTTPS (and SSH unless CLOUDPBX_SSH_OPEN=yes) only from CLOUDPBX_ADMIN_ALLOW, carrier ports only from
#      CLOUDPBX_CARRIER_ALLOW, applied with iptables-apply (auto-reverts in 60 s
#      unless you confirm from a NEW SSH session — protects against lock-out);
#      IPv6 inbound closed (the installer leaves it open; all services are IPv4)
#   5. unattended security updates (no automatic reboot)
# It never touches sshd configuration, SIP profiles, or the DigitalOcean cloud firewall.
# Every file it replaces is first copied to /var/backups/cloudpbx/<stamp>/.
set -euo pipefail
cd "$(dirname "$0")" && . ./lib.sh
parse_mode "${1:-}"
require_root
load_env

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
BK=/var/backups/cloudpbx/$STAMP
CONF=/etc/fusionpbx/config.conf
ESL_XML=/etc/freeswitch/autoload_configs/event_socket.conf.xml
RULES=/etc/iptables/rules.v4

say "# DishNet Cloud PBX hardening — $(hostname) — $STAMP — mode: $([[ $APPLY -eq 1 ]] && echo APPLY || echo DRY-RUN)"

[[ -f $CONF && -f $ESL_XML ]] || die "FusionPBX/FreeSWITCH not installed (run install.sh first)"
valid_cidr_list "${CLOUDPBX_ADMIN_ALLOW:-}" || die "CLOUDPBX_ADMIN_ALLOW missing/invalid — refusing (it controls who can SSH in)"
valid_cidr_list "${CLOUDPBX_CARRIER_ALLOW:-}" 1 || die "CLOUDPBX_CARRIER_ALLOW invalid"
SSH_OPEN=${CLOUDPBX_SSH_OPEN:-no}
[[ $SSH_OPEN == yes || $SSH_OPEN == no ]] || die "CLOUDPBX_SSH_OPEN must be yes or no"
VPN_PORT=${CLOUDPBX_ADMIN_VPN_PORT:-}
[[ -z $VPN_PORT ]] || valid_port "$VPN_PORT" || die "CLOUDPBX_ADMIN_VPN_PORT invalid"
if [[ -n $VPN_PORT ]] && ! systemctl is-active --quiet wg-quick@wg-admin; then
  die "CLOUDPBX_ADMIN_VPN_PORT is set but the admin VPN is not running — run admin-vpn.sh setup --apply first"
fi

backup() { local f; for f in "$@"; do [[ -e $f ]] && run install -D -m 600 "$f" "$BK$f"; done; return 0; }

say "## 1. SNMP"
if systemctl is-enabled --quiet snmpd 2>/dev/null || systemctl is-active --quiet snmpd 2>/dev/null; then
  run systemctl disable --now snmpd
else say "  snmpd already disabled"; fi

say "## 2. file modes"
run chown root:www-data "$CONF"
run chmod 640 "$CONF"
for f in /etc/cron.daily/fusionpbx-backup /etc/cron.daily/fusionpbx-maintenance; do
  [[ -e $f ]] && run chmod 700 "$f"
done

say "## 3. event socket password"
if grep -q 'name="password" value="ClueCon"' "$ESL_XML"; then
  backup "$CONF" "$ESL_XML" /root/.fs_cli_conf
  if [[ $APPLY -eq 1 ]]; then
    pw=$(random_alnum 32)
    sed -i -E 's|(<param name="password" value=")[^"]*(")|\1'"$pw"'\2|' "$ESL_XML"
    set_conf_key "$CONF" switch.event_socket.password "$pw"
    install -m 600 /dev/null /root/.fs_cli_conf
    printf '[default]\npassword => %s\n' "$pw" > /root/.fs_cli_conf
    unset pw
    say "  [do]   new random password set in $ESL_XML, $CONF, /root/.fs_cli_conf (not printed)"
    # FreeSWITCH reads the ESL password at start; FusionPBX services read config.conf at start.
    run systemctl restart freeswitch
    mapfile -t units < <(grep -l 'WorkingDirectory=/var/www/fusionpbx' /etc/systemd/system/*.service 2>/dev/null | xargs -r -n1 basename)
    for u in "${units[@]}"; do run systemctl restart "$u"; done
  else
    plan "generate random ESL password -> $ESL_XML, $CONF (switch.event_socket.password), /root/.fs_cli_conf"
    plan "restart freeswitch and the FusionPBX PHP services"
  fi
else
  say "  ESL password already changed"
fi
grep -q 'name="listen-ip" value="127.0.0.1"' "$ESL_XML" && say "  ESL listens on 127.0.0.1 only" || warn "ESL listen-ip is not 127.0.0.1 — check $ESL_XML"

say "## 4. firewall"
RULES6=/etc/iptables/rules.v6
tmp=$(mktemp); tmp6=$(mktemp); trap 'rm -f "$tmp" "$tmp6"' EXIT
render_rules_v4 "$CLOUDPBX_ADMIN_ALLOW" "${CLOUDPBX_CARRIER_ALLOW:-}" "$SSH_OPEN" "$VPN_PORT" > "$tmp"
render_rules_v6 > "$tmp6"
iptables-restore --test < "$tmp" || die "generated IPv4 rules rejected by iptables-restore --test"
ip6tables-restore --test < "$tmp6" || die "generated IPv6 rules rejected by ip6tables-restore --test"
ssh_src=${SSH_CONNECTION:-}; ssh_src=${ssh_src%% *}
if [[ -n $ssh_src ]]; then
  [[ $ssh_src == *:* ]] && die "you are connected over IPv6 ($ssh_src); SSH over IPv4 instead — IPv6 inbound is about to be closed"
  if [[ $SSH_OPEN == yes ]]; then
    say "  SSH stays open to all (CLOUDPBX_SSH_OPEN=yes) — your session from $ssh_src is safe"
  else
    ip_in_list "$ssh_src" "$CLOUDPBX_ADMIN_ALLOW" || die "your SSH source $ssh_src is not in CLOUDPBX_ADMIN_ALLOW — refusing to lock you out. Connect via the VPN/allowed IP, or add it."
    say "  your SSH source $ssh_src is in CLOUDPBX_ADMIN_ALLOW"
  fi
fi
if [[ -f $RULES ]] && cmp -s "$tmp" "$RULES"; then
  say "  IPv4 rules unchanged"
else
  if [[ -f $RULES ]]; then diff -u "$RULES" "$tmp" | sed 's/^/    /' || true; fi
  backup "$RULES"
  if [[ $APPLY -eq 1 ]]; then
    say "  iptables-apply: open a SECOND SSH session now and confirm it works, then answer 'y' within 60 s."
    install -m 600 "$tmp" "$RULES.new"
    iptables-apply -t 60 "$RULES.new" || { rm -f "$RULES.new"; die "not confirmed — previous rules restored"; }
    mv "$RULES.new" "$RULES"          # loaded at boot by netfilter-persistent
    if systemctl is-enabled --quiet event_guard 2>/dev/null; then run systemctl restart event_guard; fi
  else
    plan "iptables-apply -t 60 $RULES.new (auto-reverts unless confirmed), then install as $RULES"
  fi
fi
if [[ -f $RULES6 ]] && cmp -s "$tmp6" "$RULES6"; then
  say "  IPv6 rules unchanged"
else
  backup "$RULES6"
  run install -m 600 "$tmp6" "$RULES6"
  if [[ $APPLY -eq 1 ]]; then ip6tables-restore < "$RULES6"; say "  [do]   ip6tables-restore < $RULES6"; else plan "ip6tables-restore < $RULES6"; fi
fi

if [[ $SSH_OPEN == yes ]]; then
  pa=$(sshd -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2}')
  [[ $pa == no ]] && say "  sshd: password login disabled (keys only) — good for open SSH" \
    || warn "sshd allows PASSWORD login while SSH is open to the internet. fail2ban bans after 6 failures, but switch to SSH keys soon (runbook §6a)."
fi

say "## 5. unattended security updates"
if dpkg -s unattended-upgrades >/dev/null 2>&1 && [[ -f /etc/apt/apt.conf.d/20auto-upgrades ]]; then
  say "  already enabled"
else
  run apt-get install -y unattended-upgrades
  if [[ $APPLY -eq 1 ]]; then
    printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > /etc/apt/apt.conf.d/20auto-upgrades
    say "  [do]   enabled (Debian security origin only, default; no automatic reboot)"
  else plan "write /etc/apt/apt.conf.d/20auto-upgrades"; fi
fi

say ""
say "Done. Backups: $BK. Next: sudo bash deploy/pbx/tls.sh, then deploy/pbx/verify.sh."
