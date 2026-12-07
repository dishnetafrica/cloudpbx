#!/usr/bin/env bash
# DishNet Cloud PBX — measure round-trip time from a customer site to candidate
# DigitalOcean regions (decision D-CP12). Run at 2–3 customer sites, at busy and
# quiet hours, and paste the summary. Needs only ping (mtr optional).
#
#   bash tools/latency-test.sh                  # default targets below
#   bash tools/latency-test.sh 203.0.113.10 …   # or test-Droplet IPs / hostnames
#
# Default targets are DigitalOcean's public per-region speed-test hosts. If one does
# not resolve, create a small test Droplet in that region and pass its IP instead.
set -uo pipefail
targets=("$@")
[[ ${#targets[@]} -gt 0 ]] || targets=(speedtest-fra1.digitalocean.com speedtest-lon1.digitalocean.com speedtest-ams3.digitalocean.com speedtest-blr1.digitalocean.com)
COUNT=${COUNT:-50}

echo "# latency test — site: ${SITE:-<set SITE=name>} — $(date -u +%FT%TZ) — $COUNT pings each"
printf '%-36s %8s %8s %8s %8s %6s\n' target min avg max jitter loss
for t in "${targets[@]}"; do
  out=$(ping -c "$COUNT" -i 0.2 -W 2 "$t" 2>&1) || true
  loss=$(grep -oE '[0-9.]+% packet loss' <<<"$out" | cut -d% -f1)
  rtt=$(grep -E 'rtt|round-trip' <<<"$out" | awk -F'= ' '{print $2}' | cut -d' ' -f1)
  if [[ -z $rtt ]]; then printf '%-36s %s\n' "$t" "no reply / not resolvable"; continue; fi
  IFS=/ read -r mn av mx md <<<"$rtt"
  printf '%-36s %8s %8s %8s %8s %5s%%\n' "$t" "$mn" "$av" "$mx" "$md" "${loss:-?}"
done
if command -v mtr >/dev/null; then
  echo; echo "# route to first target"; mtr -rwc 20 "${targets[0]}" 2>&1 | tail -n +2
fi
echo
echo "Guide (one-way ≈ avg/2): avg < 200 ms good, 200–300 ms acceptable, > 300 ms poor for voice;"
echo "jitter (mdev) < 30 ms and loss < 1% wanted."
