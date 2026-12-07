#!/usr/bin/env bash
# DishNet Cloud PBX — install FusionPBX + FreeSWITCH on a fresh Debian 12/13 Droplet
# using the OFFICIAL FusionPBX installer, pinned to a reviewed commit.
#
#   sudo bash deploy/pbx/install.sh            # DRY RUN: prints what it would do
#   sudo bash deploy/pbx/install.sh --apply    # installs (FreeSWITCH compiles: 30–60 min)
#
# Settings come from /etc/cloudpbx/cloudpbx.env (see cloudpbx.env.example).
# The full installer log, which contains the generated FusionPBX admin password,
# is written to /root/cloudpbx-install-<stamp>.log (mode 600). Never paste that
# file into chat or a ticket; paste the summary this script prints instead.
#
# Rollback: this targets a FRESH server. If anything is wrong, destroy and
# re-create the Droplet (the Reserved IP and DNS stay) and start again.
set -euo pipefail
cd "$(dirname "$0")" && . ./lib.sh
parse_mode "${1:-}"
require_root
load_env

# Never prompt: upstream's pre-install.sh sets DEBIAN_FRONTEND, which this wrapper
# replaces; apt-listchanges would otherwise open a pager and wait for a key.
export DEBIAN_FRONTEND=noninteractive APT_LISTCHANGES_FRONTEND=none NEEDRESTART_MODE=a

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
SRC=/usr/src/fusionpbx-install.sh
LOG=/root/cloudpbx-install-$STAMP.log
HOST=${CLOUDPBX_HOSTNAME:-}

say "# DishNet Cloud PBX install — $(hostname) — $STAMP — mode: $([[ $APPLY -eq 1 ]] && echo APPLY || echo DRY-RUN)"

say "## 0. preflight"
if ! bash ./preflight.sh; then
  [[ $APPLY -eq 1 ]] && die "preflight failed; nothing was changed"
  warn "preflight failed — fix it before --apply (continuing the dry run)"
fi

say "## 1. fetch the official installer at the pinned commit"
plan "installer: $CLOUDPBX_FPI_REPO @ $CLOUDPBX_FPI_COMMIT; FusionPBX branch $CLOUDPBX_FUSIONPBX_BRANCH"
run apt-get update
run apt-get install -y git lsb-release ca-certificates
if [[ -d $SRC/.git ]]; then
  run git -C "$SRC" fetch --quiet origin
else
  run git clone --quiet "$CLOUDPBX_FPI_REPO" "$SRC"
fi
run git -C "$SRC" -c advice.detachedHead=false checkout --quiet "$CLOUDPBX_FPI_COMMIT"

say "## 2. set the installer's documented options (debian/resources/config.sh)"
# Only keys that exist in upstream config.sh are changed. Everything else keeps
# the upstream default (FreeSWITCH compiled from source, so no SignalWire token,
# switch_tls=true, PostgreSQL from the official repo, random passwords).
declare -A OPTS=(
  [domain_name]="$HOST"
  [system_branch]="$CLOUDPBX_FUSIONPBX_BRANCH"
  [application_transcribe]=false
  [application_speech]=false
  [application_language_model]=false
  [application_edit]=false
)
CFG=$SRC/debian/resources/config.sh
for k in "${!OPTS[@]}"; do
  if [[ $APPLY -eq 1 ]]; then
    grep -qE "^$k=" "$CFG" || die "upstream config.sh has no '$k' — installer changed; review before continuing"
    sed -i -E "s|^$k=[^[:space:]#]*|$k=${OPTS[$k]}|" "$CFG"
    printf '  [do]   %s=%s\n' "$k" "${OPTS[$k]}"
  else
    plan "config.sh: $k=${OPTS[$k]}"
  fi
done

say "## 3. run the official installer (output -> $LOG, mode 600)"
if [[ $APPLY -eq 1 ]]; then
  install -m 600 /dev/null "$LOG"
  ( cd "$SRC/debian" && ./install.sh ) </dev/null >>"$LOG" 2>&1 || die "official installer failed — see $LOG (contains secrets: do not paste it; paste 'tail -50' after removing passwords)"
else
  plan "cd $SRC/debian && ./install.sh </dev/null >> $LOG 2>&1   (non-interactive)"
  say "  While it runs: watch progress with  tail -f $LOG  in another window; do not type"
  say "  into the install window. Detach from tmux with Ctrl+B then D."
fi

say "## 4. record versions"
if [[ $APPLY -eq 1 ]]; then
  install -d -m 755 /etc/cloudpbx
  {
    echo "installed_utc=$STAMP"
    echo "fusionpbx_install_sh_commit=$(git -C "$SRC" rev-parse HEAD)"
    echo "fusionpbx_branch=$CLOUDPBX_FUSIONPBX_BRANCH"
    echo "fusionpbx_commit=$(git -C /var/www/fusionpbx rev-parse HEAD 2>/dev/null || echo unknown)"
    echo "freeswitch_version=$(/usr/bin/freeswitch -version 2>/dev/null | head -1 || echo unknown)"
    echo "postgresql=$(psql --version 2>/dev/null || echo unknown)"
  } > /etc/cloudpbx/versions
  cat /etc/cloudpbx/versions
else
  plan "write /etc/cloudpbx/versions"
fi

say ""
say "Next: sudo bash deploy/pbx/harden.sh (dry run), then --apply. Do not open the web UI"
say "to the internet. The admin login is in $LOG ('username:' / 'password:' lines);"
say "change that password at first login and keep it out of chat."
