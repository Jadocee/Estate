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

# Which account refused decides the repair, and the container's log says which:
# 15.4.0 logs "Creating initial user" when INIT_* seeds the account, and "Setup
# already done" when it starts on a database that already holds one.
refused() {
  local logs init
  logs="$(docker logs gw-wg-easy 2>&1)" || logs=""
  init="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' gw-wg-easy 2>/dev/null |
          sed -n 's/^INIT_PASSWORD=//p')"
  echo "wg-easy refused the login as admin with WG_ADMIN_PASSWORD." >&2
  if [[ "${logs}" == *"Creating initial user"* && "${init}" != "${WG_ADMIN_PASSWORD}" ]]; then
    cat >&2 <<'WHY'
This container created the account with another password from the one .env
holds now: INIT_* is applied once, so a WG_ADMIN_PASSWORD changed after the
first start changes nothing. make validate also names any .env line Compose
reads differently from this script.
WHY
  elif [[ "${logs}" == *"Creating initial user"* ]]; then
    cat >&2 <<'WHY'
This container created the account with this password, so it has been changed
since, in the UI or with wg-easy's CLI, or TOTP is on, which refuses Basic
authentication.
WHY
  elif [[ "${logs}" == *"Setup already done"* ]]; then
    cat >&2 <<'WHY'
This container never created the account. It started on a database that
already held one, so WG_ADMIN_PASSWORD was never applied: gw_wg_easy survived
from an earlier install: 'docker volume prune' without -a, 'docker system
prune --volumes' and 'docker compose down -v' all leave it in place. If the
others survived too, CrowdSec and Postgres still hold that install's secrets
(docs/01-install.md, Reinstalling).
WHY
  else
    cat >&2 <<'WHY'
Its log no longer says who created the account. It predates this container,
or WG_ADMIN_PASSWORD changed after the first start, or the password was changed
in the UI, or TOTP is on, which refuses Basic authentication.
WHY
  fi
  cat >&2 <<'FIX'

Put the account's password in .env as WG_ADMIN_PASSWORD, or set the account to
the one in .env, which also turns TOTP off:

  docker compose exec -it wg-easy cli db:admin:reset

With no peers worth keeping, starting wg-easy afresh works too:

  docker compose rm -sf wg-easy && docker volume rm gw_wg_easy
  sudo ./scripts/host-prep.sh && docker compose up -d wg-easy

Then run this again.
FIX
}

if ! iface="$(api GET admin/interface 2>/dev/null)"; then
  code="$(curl -sS -o /dev/null -w '%{http_code}' --config <(printf 'user = "%s"\n' "${CRED}") \
            "${API}/admin/interface" 2>/dev/null)" || true
  if [[ "${code}" == 401 ]]; then
    refused
  else
    echo "wg-easy answered ${code} when asked for its interface settings." >&2
  fi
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
