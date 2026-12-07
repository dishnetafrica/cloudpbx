#!/usr/bin/env bash
# DishNet Cloud PBX — daily certificate renewal (installed as /usr/local/sbin/cloudpbx-tls-renew).
# Renews with dehydrated when < 32 days remain (dehydrated default). When the certificate
# changed, it rebuilds /etc/freeswitch/tls exactly as the official letsencrypt.sh does,
# reloads nginx, and restarts the SIP profile "internal" only when no calls are up;
# otherwise it retries the restart on the next run.
set -euo pipefail
ENV=/etc/cloudpbx/cloudpbx.env
HOST=$(sed -n 's/^CLOUDPBX_HOSTNAME=//p' "$ENV" | tr -d '"' | head -1)
[[ $HOST =~ ^[a-z0-9.-]+$ ]] || { echo "bad CLOUDPBX_HOSTNAME in $ENV" >&2; exit 1; }
CERTS=/etc/dehydrated/certs/$HOST
TLS=/etc/freeswitch/tls
PENDING=/var/lib/cloudpbx/sip-tls-restart-pending
mkdir -p /var/lib/cloudpbx

/usr/local/sbin/dehydrated --cron --alias "$HOST" --preferred-chain "ISRG Root X1" --algo rsa \
  --config /etc/dehydrated/config --out /etc/dehydrated/certs --challenge http-01

if ! cmp -s "$CERTS/fullchain.pem" "$TLS/fullchain.pem"; then
  echo "certificate changed — updating $TLS"
  cat "$CERTS/fullchain.pem" "$CERTS/privkey.pem" > "$TLS/all.pem.new"
  mv "$TLS/all.pem.new" "$TLS/all.pem"
  for f in cert.pem chain.pem fullchain.pem privkey.pem; do cp "$CERTS/$f" "$TLS/$f"; done
  chown -R www-data:www-data "$TLS"; chmod 600 "$TLS"/*.pem
  /usr/sbin/nginx -t && /usr/sbin/nginx -s reload
  touch "$PENDING"
fi

if [[ -e $PENDING ]]; then
  calls=$(fs_cli -x "show calls count" 2>/dev/null | grep -oE '^[0-9]+' | head -1 || true)
  if [[ ${calls:-x} == 0 ]]; then
    fs_cli -x "sofia profile internal restart" && rm -f "$PENDING"
    echo "SIP profile internal restarted with the new certificate"
  else
    echo "SIP TLS restart postponed: ${calls:-unknown} active calls"
  fi
fi
