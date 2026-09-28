#!/usr/bin/env bash
# Applies the blocklists in config/static/adguard/filters.tsv to AdGuard Home.
#
# AdGuard owns its own configuration file and rewrites it, so seeding
# AdGuardHome.yaml would fight it for ownership. This uses the API instead,
# which means it runs AFTER the setup wizard rather than before it.
#
# Idempotent and additive: a list already present is left alone, and a list
# disabled in the UI stays disabled. A list deleted in the UI is missing by URL
# and is added again, so disable rather than delete, or comment it out in
# filters.tsv. The file is the default set, not an enforced one.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

LISTS="${ROOT}/config/static/adguard/filters.tsv"
[[ -f "${LISTS}" ]] || { echo "Missing ${LISTS}" >&2; exit 1; }

# AdGuard's admin port is published nowhere, and Traefik is no way in from this
# host: with userland-proxy off, Docker masquerades a connection from the host
# to its own published port to the bridge's address (observed on Docker
# 29.3.1), and lan-only answers that address 403 before AdGuard sees the
# password. So the API is asked at the container's address on gw_dns, as
# smoke.sh and failover-setup.sh do. ADGUARD_URL overrides it for a run from
# another machine.
if [[ -z "${ADGUARD_URL:-}" ]]; then
  agh_ip="$(docker inspect -f '{{(index .NetworkSettings.Networks "gw_dns").IPAddress}}' gw-adguardhome 2>/dev/null)"
  if [[ ! "${agh_ip}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "gw-adguardhome is not running on gw_dns. Start the stack first: make up" >&2
    exit 1
  fi
  ADGUARD_URL="http://${agh_ip}:3000"
fi

if [[ -z "${ADGUARD_USER:-}" || -z "${ADGUARD_PASSWORD:-}" ]]; then
  cat <<'ASK'
AdGuard's admin credentials are not in .env (ADGUARD_USER, ADGUARD_PASSWORD).
They are the ones you set in the setup wizard. Enter them for this run, or add
them to .env so the schedule and setup can apply lists unattended.
ASK
  read -r -p "AdGuard username: " ADGUARD_USER
  read -r -s -p "AdGuard password: " ADGUARD_PASSWORD; echo
fi

COOKIES="$(mktemp)"
trap 'rm -f "${COOKIES}"' EXIT

api() {  # api METHOD PATH [JSON]
  local method="$1" path="$2" body="${3:-}"
  local args=(-sS --max-time 30 -b "${COOKIES}" -c "${COOKIES}"
              -X "${method}" "${ADGUARD_URL}${path}")
  [[ -n "${body}" ]] && args+=(-H 'Content-Type: application/json' -d "${body}")
  curl "${args[@]}"
}

# The credentials travel through the environment and a pipe, never argv, where
# every local user could read them from the process list.
export ADGUARD_USER ADGUARD_PASSWORD
login_code="$(python3 -c 'import json, os
print(json.dumps({"name": os.environ["ADGUARD_USER"], "password": os.environ["ADGUARD_PASSWORD"]}))' |
  curl -sS --max-time 30 -o /dev/null -w '%{http_code}' -c "${COOKIES}" \
    -H 'Content-Type: application/json' --data-binary @- \
    "${ADGUARD_URL}/control/login" 2>/dev/null)"

# AdGuard v0.107.79 answers a login four ways: 302 before its setup wizard, when
# every path but the wizard's redirects to it; 403 for a wrong name or password;
# 429 once an address has failed five times, for block_auth_min (15 minutes by
# default); and 200 with a session cookie.
case "${login_code}" in
  200) ;;
  000) cat >&2 <<ERR
Could not reach AdGuard at ${ADGUARD_URL}. Its admin interface must listen on
port 3000, the port Traefik, the healthcheck and every script use.
ERR
       exit 1 ;;
  302) cat >&2 <<ERR
AdGuard's setup wizard has not been run, so there is no account yet. This
script configures blocklists, not the instance: run the wizard first
(docs/01-install.md, Post-install), then this again.
ERR
       exit 1 ;;
  403) cat >&2 <<'ERR'
AdGuard refused ADGUARD_USER and ADGUARD_PASSWORD: they are not the account the
setup wizard created. The name is case-sensitive. make validate names any .env
line that the scripts read differently from what was typed.
ERR
       exit 1 ;;
  429) echo "AdGuard is refusing logins from this host after five failures, for 15 minutes by default. Correct the values, wait, then run this again." >&2
       exit 1 ;;
  *)   echo "Unexpected response from AdGuard login: HTTP ${login_code}" >&2; exit 1 ;;
esac

existing="$(api GET /control/filtering/status | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except ValueError:
    sys.exit(0)
for key in ("filters", "whitelist_filters"):
    for f in (d.get(key) or []):
        print(f.get("url", ""))
')"

added=0 present=0 failed=0
while IFS=$'\t' read -r name url; do
  [[ -z "${name}" || "${name}" == \#* ]] && continue
  [[ -n "${url}" ]] || { echo "  malformed line: ${name}" >&2; failed=$((failed + 1)); continue; }

  if grep -qxF "${url}" <<<"${existing}"; then
    printf '  present  %s\n' "${name}"
    present=$((present + 1))
    continue
  fi

  payload="$(python3 -c 'import json,sys; print(json.dumps({"name":sys.argv[1],"url":sys.argv[2],"whitelist":False}))' \
             "${name}" "${url}")"
  if response="$(api POST /control/filtering/add_url "${payload}")" &&
     ! grep -qi 'error\|cannot\|failed' <<<"${response}"; then
    printf '  added    %s\n' "${name}"
    added=$((added + 1))
  else
    printf '  FAILED   %s\n           %s\n' "${name}" "${response:-no response}" >&2
    failed=$((failed + 1))
  fi
done < "${LISTS}"

echo
echo "${added} added, ${present} already present, ${failed} failed."
[[ ${added} -gt 0 ]] && cat <<'NOTE'

AdGuard downloads each new list now. Give it a minute, then check
Filters > DNS blocklists for the rule counts; a list showing 0 rules did not
download. These lists total roughly 65 MB of rules, most of it HaGeZi's Threat
Intelligence Feeds — watch AdGuard's memory on a 4 GB Pi.
NOTE
exit $(( failed > 0 ? 1 : 0 ))
