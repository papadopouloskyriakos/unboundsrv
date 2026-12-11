#!/usr/bin/env bash
# SSH to the phone over its USB network link (172.16.42.2).
#
# With LAPTOP unset this runs on the machine the phone is plugged into. With LAPTOP set
# (user@host, or several separated by spaces) it hops through that machine with `nc`, for when
# you work from somewhere else and its sshd forbids TCP forwarding.
#
# Settings come from the environment or from ~/.config/unboundsrv/env (plain VAR=value lines):
#   KEY           private key for the phone and the hop     (default ~/.ssh/id_ed25519)
#   PHONE         login on the phone                        (default root@172.16.42.2, the rescue shell;
#                                                            use <user>@172.16.42.2 once Ubuntu runs)
#   LAPTOP        hop host(s), first one that answers wins  (default: none, connect directly)
#   LAPTOP_ALIAS  HostKeyAlias for the hop, if it has several addresses
#   KH            known_hosts file for the phone            (default ~/.config/unboundsrv/known_hosts)
set -euo pipefail
ENVF="${UNBOUND_ENV:-$HOME/.config/unboundsrv/env}"
# shellcheck disable=SC1090
if [ -r "$ENVF" ]; then set -a; . "$ENVF"; set +a; fi
KEY="${KEY:-$HOME/.ssh/id_ed25519}"
PHONE="${PHONE:-root@172.16.42.2}"
KH="${KH:-$HOME/.config/unboundsrv/known_hosts}"
mkdir -p "$(dirname "$KH")"
SSH=(ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=15
     -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$KH")
if [ -z "${LAPTOP:-}" ]; then exec "${SSH[@]}" "$PHONE" "$@"; fi
HOP=(ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=6)
[ -z "${LAPTOP_ALIAS:-}" ] || HOP+=(-o "HostKeyAlias=$LAPTOP_ALIAS")
VIA=""
for a in $LAPTOP; do
  if "${HOP[@]}" "$a" true 2>/dev/null; then VIA="$a"; break; fi
done
[ -n "$VIA" ] || { echo "phone-ssh: none of the hop hosts answer: $LAPTOP" >&2; exit 1; }
exec "${SSH[@]}" -o ProxyCommand="${HOP[*]} $VIA nc %h %p 2>/dev/null" "$PHONE" "$@"
