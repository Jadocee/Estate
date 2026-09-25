#!/usr/bin/env bash
# Applies the two wg-easy settings that 15.4.0 cannot take from the
# environment, through its own API.
#
# INIT_* in stacks/access.yaml seeds host, port, CIDR, DNS and allowed IPs on
# the first start and is ignored afterwards. The masquerade device and the
# default keepalive have no INIT_* variable at all, so the database defaults
# would stand: device eth0 and keepalive 0. On a Pi whose LAN interface is not
# eth0, peer traffic is then never source-NATed and reaches nothing on the LAN.
#
# Idempotent: each value is read first and written only if it differs. Run it
# before the first peer is created - a peer copies the default keepalive when
# it is made, so a later change reaches new peers only - and before enabling
# TOTP, because wg-easy refuses Basic authentication for a TOTP account.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

API="${WG_EASY_API:-http://127.0.0.1:51821/api}"
KEEPALIVE=25
: "${WG_ADMIN_PASSWORD:?WG_ADMIN_PASSWORD must be set in .env}"
: "${LAN_IF:?LAN_IF must be set in .env}"

command -v curl >/dev/null || { echo "curl is required." >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 is required." >&2; exit 1; }

# The credential goes to curl on a file descriptor, never in argv, where every
# local user could read it from the process list. Quotes and backslashes are
# escaped for curl's config syntax; a generated password contains neither.
CRED="admin:${WG_ADMIN_PASSWORD//\\/\\\\}"
CRED="${CRED//\"/\\\"}"
api() {
  local method="$1" path="$2"
  shift 2
  curl -fsS -X "${method}" -H 'Content-Type: application/json' \
    --config <(printf 'user = "%s"\n' "${CRED}") \
    "$@" "${API}/${path}"
}

up=0
for _ in $(seq 1 60); do
  if curl -fsS -o /dev/null "${API}/information" 2>/dev/null; then up=1; break; fi
  sleep 2
done
[[ ${up} -eq 1 ]] || { echo "wg-easy is not answering on ${API} — is gw-wg-easy running?" >&2; exit 1; }

field() { python3 -c 'import json, sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"; }
with()  { python3 -c 'import json, sys; d = json.load(sys.stdin); d[sys.argv[1]] = json.loads(sys.argv[2]); print(json.dumps(d))' "$1" "$2"; }

if ! iface="$(api GET admin/interface)"; then
  echo "wg-easy refused the login. Either WG_ADMIN_PASSWORD no longer matches the" >&2
  echo "account (INIT_* applies once), or TOTP is on, which refuses Basic auth." >&2
  exit 1
fi
if [[ "$(field device <<<"${iface}")" != "${LAN_IF}" ]]; then
  with device "\"${LAN_IF}\"" <<<"${iface}" | api POST admin/interface --data-binary @- >/dev/null ||
    { echo "could not set the masquerade device" >&2; exit 1; }
  # Saving only syncs the peer list; PostUp, which holds the masquerade, runs
  # again only when the interface is restarted.
  api POST admin/interface/restart >/dev/null || { echo "could not restart wg0" >&2; exit 1; }
  echo "masquerade device set to ${LAN_IF}; wg0 restarted"
else
  echo "masquerade device already ${LAN_IF}"
fi

uc="$(api GET admin/userconfig)" || { echo "could not read wg-easy's peer defaults" >&2; exit 1; }
if [[ "$(field defaultPersistentKeepalive <<<"${uc}")" != "${KEEPALIVE}" ]]; then
  with defaultPersistentKeepalive "${KEEPALIVE}" <<<"${uc}" | api POST admin/userconfig --data-binary @- >/dev/null ||
    { echo "could not set the default keepalive" >&2; exit 1; }
  echo "default persistent keepalive set to ${KEEPALIVE}"
else
  echo "default persistent keepalive already ${KEEPALIVE}"
fi
