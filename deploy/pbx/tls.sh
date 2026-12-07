#!/usr/bin/env bash
# DishNet Cloud PBX — Let's Encrypt certificate for CLOUDPBX_HOSTNAME (web UI + SIP TLS).
#
#   sudo bash deploy/pbx/tls.sh            # DRY RUN
#   sudo bash deploy/pbx/tls.sh --apply
#
# First issuance uses the official installer's debian/resources/letsencrypt.sh
# (dehydrated, HTTP-01 on port 80), answering its two prompts from the env file.
# That script does not schedule renewals, so this one also installs
# cloudpbx-tls-renew.timer (daily; see tls-renew.sh).
set -euo pipefail
cd "$(dirname "$0")" && . ./lib.sh
parse_mode "${1:-}"
require_root
load_env

HOST=${CLOUDPBX_HOSTNAME:-}; EMAIL=${CLOUDPBX_LE_EMAIL:-}
valid_fqdn "$HOST" || die "CLOUDPBX_HOSTNAME missing/invalid"
valid_email "$EMAIL" || die "CLOUDPBX_LE_EMAIL missing/invalid"
SRC=/usr/src/fusionpbx-install.sh/debian/resources
[[ -x $SRC/letsencrypt.sh || -f $SRC/letsencrypt.sh ]] || die "$SRC/letsencrypt.sh not found (run install.sh first)"

say "# DishNet Cloud PBX TLS — $HOST — mode: $([[ $APPLY -eq 1 ]] && echo APPLY || echo DRY-RUN)"

if [[ -f /etc/dehydrated/certs/$HOST/fullchain.pem ]]; then
  say "  certificate for $HOST already exists — skipping first issuance"
else
  if [[ $APPLY -eq 1 ]]; then
    printf '  [do]   %s/letsencrypt.sh (domain %s, HTTP-01)\n' "$SRC" "$HOST"
    printf '%s\n%s\n' "$HOST" "$EMAIL" | ( cd "$SRC" && sh ./letsencrypt.sh )
    [[ -f /etc/dehydrated/certs/$HOST/fullchain.pem ]] || die "issuance failed (is port 80 reachable from the internet and DNS correct?)"
  else
    plan "printf '<host>\\n<email>\\n' | sh $SRC/letsencrypt.sh   # issues cert, configures nginx + /etc/freeswitch/tls"
  fi
fi

run install -m 755 ./tls-renew.sh /usr/local/sbin/cloudpbx-tls-renew
run install -m 644 ./systemd/cloudpbx-tls-renew.service ./systemd/cloudpbx-tls-renew.timer /etc/systemd/system/
run install -d -m 755 /etc/cloudpbx
if [[ $APPLY -eq 1 ]]; then
  grep -q '^CLOUDPBX_HOSTNAME=' "$CLOUDPBX_ENV_FILE" 2>/dev/null || die "$CLOUDPBX_ENV_FILE must contain CLOUDPBX_HOSTNAME (the renewal timer reads it)"
fi
run systemctl daemon-reload
run systemctl enable --now cloudpbx-tls-renew.timer
say "Done. Check: systemctl list-timers cloudpbx-tls-renew.timer"
