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
BODY="$(mktemp)"
trap 'rm -f "${COOKIES}" "${BODY}"' EXIT

api() {  # api METHOD PATH [JSON] [SECONDS]: the body goes to ${BODY}, the HTTP status to stdout
  local method="$1" path="$2" body="${3:-}" max="${4:-30}"
  local args=(-sS --max-time "${max}" -o "${BODY}" -w '%{http_code}'
              -b "${COOKIES}" -c "${COOKIES}" -X "${method}" "${ADGUARD_URL}${path}")
  [[ -n "${body}" ]] && args+=(-H 'Content-Type: application/json' -d "${body}")
  : >"${BODY}"
  curl "${args[@]}"
}

# Every URL AdGuard holds, or a failure. A list read from an error page would
# be empty, and every list would then be posted again as though it were new.
listed_urls() {
  local code
  code="$(api GET /control/filtering/status)"
  if [[ "${code}" != 200 ]]; then
    echo "Could not read AdGuard's blocklists: HTTP ${code} $(head -c 200 "${BODY}")" >&2
    return 1
  fi
  python3 -c '
import json, sys
try:
    with open(sys.argv[1]) as f:
        d = json.load(f)
except (OSError, ValueError):
    sys.exit(1)
if not isinstance(d, dict) or "enabled" not in d:
    sys.exit(1)
for key in ("filters", "whitelist_filters"):
    for f in (d.get(key) or []):
        if isinstance(f, dict):
            print(f.get("url", ""))
' "${BODY}" || { echo "AdGuard's blocklist status is not the JSON v0.107.79 serves." >&2; return 1; }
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

existing="$(listed_urls)" || exit 1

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
  # AdGuard v0.107.79 downloads the list inside this request, with a client
  # that gives up after five minutes, and answers 200 "OK <n> rules" only once
  # it holds the list. Every refusal is a 400 carrying the reason
  # (internal/filtering/http.go L65-L184; internal/home/httpclient.go L73-L77
  # and web.go L41). So the wait outlasts AdGuard's own, and a request cut off
  # before its answer is judged by what AdGuard holds afterwards.
  code="$(api POST /control/filtering/add_url "${payload}" 320)"
  response="$(head -c 300 "${BODY}")"
  if [[ "${code}" == 200 && "${response}" == "OK "* ]]; then
    printf '  added    %s (%s)\n' "${name}" "${response#OK }"
    added=$((added + 1))
  elif [[ "${code}" != 4* ]] && grep -qxF "${url}" <<<"$(listed_urls 2>/dev/null)"; then
    printf '  added    %s (HTTP %s, but AdGuard now holds it)\n' "${name}" "${code}"
    added=$((added + 1))
  else
    printf '  FAILED   %s\n           HTTP %s %s\n' "${name}" "${code}" "${response:-no response}" >&2
    failed=$((failed + 1))
  fi
done < "${LISTS}"

echo
echo "${added} added, ${present} already present, ${failed} failed."
[[ ${added} -gt 0 ]] && cat <<'NOTE'

AdGuard downloaded each list as it was added, and the counts above are its own.
These lists total roughly 65 MB of rules, most of it HaGeZi's Threat
Intelligence Feeds — watch AdGuard's memory on a 4 GB Pi.
NOTE
[[ ${failed} -gt 0 ]] && cat >&2 <<'NOTE'

AdGuard refuses a list it cannot download, so a FAILED list is not loaded.
Check that its URL is still live and that the Pi reaches it, then run this again.
NOTE
exit $(( failed > 0 ? 1 : 0 ))
