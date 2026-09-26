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

# AdGuard's admin port is not published on the host - only 53 is - so the API is
# reached through Traefik. --resolve pins the name to the Pi so this works even
# when AdGuard is not yet answering DNS for its own hostname.
ADGUARD_URL="${ADGUARD_URL:-https://dns.${DOMAIN}}"
RESOLVE=()
[[ "${ADGUARD_URL}" == "https://dns.${DOMAIN}" ]] &&
  RESOLVE=(--resolve "dns.${DOMAIN}:443:${PI_LAN_IP}")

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
  local args=(-sS --max-time 30 -b "${COOKIES}" -c "${COOKIES}" "${RESOLVE[@]}"
              -X "${method}" "${ADGUARD_URL}${path}")
  [[ -n "${body}" ]] && args+=(-H 'Content-Type: application/json' -d "${body}")
  curl "${args[@]}"
}

login_code="$(curl -sS --max-time 30 -o /dev/null -w '%{http_code}' -c "${COOKIES}" \
  "${RESOLVE[@]}" -H 'Content-Type: application/json' \
  -d "$(python3 -c 'import json,sys; print(json.dumps({"name":sys.argv[1],"password":sys.argv[2]}))' \
        "${ADGUARD_USER}" "${ADGUARD_PASSWORD}")" \
  "${ADGUARD_URL}/control/login" 2>/dev/null)"

case "${login_code}" in
  200) ;;
  000) cat >&2 <<ERR
Could not reach AdGuard at ${ADGUARD_URL}.

If the stack is not up yet, start it first. If AdGuard's setup wizard has not
been run, run it now — this script configures blocklists, not the instance:
  https://dns.${DOMAIN}
ERR
       exit 1 ;;
  40*) echo "AdGuard rejected the credentials (HTTP ${login_code})." >&2; exit 1 ;;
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
download. These lists total roughly 61 MB of rules, most of it HaGeZi's Threat
Intelligence Feeds — watch AdGuard's memory on a 4 GB Pi.
NOTE
exit $(( failed > 0 ? 1 : 0 ))
