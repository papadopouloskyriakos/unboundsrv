#!/usr/bin/env bash
# Read-only probe of the phone through the laptop. Changes nothing on either side.
set -euo pipefail
# LAPTOP (user@host of the machine the phone is plugged into) and KEY come from the environment
# or from ~/.config/unboundsrv/env.
ENVF="${UNBOUND_ENV:-$HOME/.config/unboundsrv/env}"
# shellcheck disable=SC1090
if [ -r "$ENVF" ]; then set -a; . "$ENVF"; set +a; fi
LAPTOP="${PROBE_HOST:-${LAPTOP:?set LAPTOP=user@host}}"; LAPTOP="${LAPTOP%% *}"
KEY="${KEY:-$HOME/.ssh/id_ed25519}"
ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 "$LAPTOP" '
  echo "== usb";  lsusb -d 04e8: || echo "no Samsung device on USB"
  echo "== adb";  adb devices -l | sed 1d
  if adb get-state >/dev/null 2>&1; then
    echo "== props"
    for p in ro.product.model ro.product.device ro.build.display.id ro.build.version.release \
             ro.boot.flash.locked ro.boot.verifiedbootstate ro.boot.warranty_bit sys.oem_unlock_allowed; do
      printf "%s=%s\n" "$p" "$(adb shell getprop "$p" | tr -d "\r")"
    done
  fi
' 2>&1 | grep -viE 'authorized access|prosecuted'
