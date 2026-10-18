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
# filters.tsv. The file is the default set, not an enforced one. The one list
# this disables is a copy of AdGuard's own filter_1 at the list's source
# address, while filter_1 is enabled too (AGENTS.md §7.22).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

LISTS="${ROOT}/config/static/adguard/filters.tsv"
[[ -f "${LISTS}" ]] || { echo "Missing ${LISTS}" >&2; exit 1; }

# The AdGuard DNS filter at two addresses: as filter_1, which AdGuard's setup
# wizard enables (v0.107.79 internal/home/config.go L551-L556), and at its
# source address, which filters.tsv named until October 2026. HostlistsRegistry
# compiles filter_1 from that source alone (its
# filters/general/filter_1_DnsFilter/configuration.json), and both held the
# same 177,794 rules on 2026-10-03, but AdGuard tells lists apart by exact URL
# (internal/filtering/filter.go L181-L195), so it loaded both. validate.sh
# reads both addresses from here.
FILTER_1="https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt"
DNS_FILTER_SOURCE="https://adguardteam.github.io/AdGuardSDNSFilter/Filters/filter.txt"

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
them to .env so setup.sh's filters step can apply lists unattended.
ASK
  # With no terminal the reads meet end of input; logging in with nothing would
  # spend one of the five failed logins AdGuard allows this host, which
  # smoke.sh and standby-sync.sh share, and blame the wizard's account.
  if ! read -r -p "AdGuard username: " ADGUARD_USER || [[ -z "${ADGUARD_USER}" ]] ||
     ! read -r -s -p "AdGuard password: " ADGUARD_PASSWORD || [[ -z "${ADGUARD_PASSWORD}" ]]; then
    echo
    echo "No AdGuard credentials given, so nothing was asked of AdGuard. Set ADGUARD_USER and" >&2
    echo "ADGUARD_PASSWORD in .env, or run 'make adguard-filters' at a terminal." >&2
    exit 1
  fi
  echo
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

# AdGuard's blocklist status into ${BODY}, or a failure.
read_status() {
  local code
  code="$(api GET /control/filtering/status)"
  [[ "${code}" == 200 ]] && return 0
  echo "Could not read AdGuard's blocklists: HTTP ${code} $(head -c 200 "${BODY}")" >&2
  return 1
}

# AdGuard's blocklist status, read from argv[2], or exit 1 for anything but the
# JSON v0.107.79 serves. The AdGuard DNS filter is present at either address,
# enabled or not, so "urls" names filter_1 whenever AdGuard holds either: a
# filter_1 deleted beside a copy at the source address, or that copy turned
# off, is not added back. "twice" gives the set_url payload and a label for
# each enabled copy at the source address while filter_1 is enabled. Addresses
# are compared as validate.sh compares them: scheme and host in any case,
# without a default port, query or fragment.
STATUS_PY="$(cat <<'PY'
import json, re, sys

mode, path, filter_1, source = sys.argv[1:5]


def same(url):
    url = re.sub(r"[?#].*", "", url, flags=re.S)
    m = re.match(r"[A-Za-z][A-Za-z0-9+.-]*://[^/]*", url)
    if not m:
        return url
    head = m.group(0).lower()
    head = re.sub(r"^(https://.*):443$", r"\1", head)
    head = re.sub(r"^(http://.*):80$", r"\1", head)
    return head + url[m.end():]


try:
    with open(path) as f:
        d = json.load(f)
except (OSError, ValueError):
    sys.exit(1)
if not isinstance(d, dict) or "enabled" not in d:
    sys.exit(1)
blocks = [f for f in (d.get("filters") or []) if isinstance(f, dict)]
allows = [f for f in (d.get("whitelist_filters") or []) if isinstance(f, dict)]
held = [(f, same(str(f.get("url", "")))) for f in blocks]
held = [(f, at) for f, at in held if at in (same(filter_1), same(source))]
if mode == "urls":
    for f in blocks + allows:
        print(f.get("url", ""))
    if held:
        print(filter_1)
elif any(f.get("enabled") is True and at == same(filter_1) for f, at in held):
    for f, at in held:
        if f.get("enabled") is True and at == same(source):
            name = f.get("name") or "AdGuard DNS filter"
            payload = {"url": f["url"], "whitelist": False, "data": {"name": name, "url": f["url"], "enabled": False}}
            print(json.dumps(payload) + "\t" + " ".join(("%s at %s" % (name, f["url"])).split()))
PY
)"

# Every URL AdGuard holds, or a failure. A list read from an error page would
# be empty, and every list would then be posted again as though it were new.
listed_urls() {
  read_status || return 1
  python3 -c "${STATUS_PY}" urls "${BODY}" "${FILTER_1}" "${DNS_FILTER_SOURCE}" ||
    { echo "AdGuard's blocklist status is not the JSON v0.107.79 serves." >&2; return 1; }
}

# Each enabled copy of the AdGuard DNS filter at its source address while
# filter_1 is enabled, nothing otherwise, or a failure. Never the other way
# round: a filter_1 disabled on purpose leaves the other copy as the list.
dns_filter_twice() {
  read_status || return 1
  python3 -c "${STATUS_PY}" twice "${BODY}" "${FILTER_1}" "${DNS_FILTER_SOURCE}" ||
    { echo "AdGuard's blocklist status is not the JSON v0.107.79 serves." >&2; return 1; }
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
line that the scripts read differently from what was typed. A forgotten
password is set anew in AdGuard's own file (docs/01-install.md, Post-install,
step 1).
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

# Disabling is a filter write that unloads the copy and downloads nothing
# (internal/filtering/filter.go L146-L160), and a disabled list is neither
# refreshed nor loaded (L286, L680). Judged, like an add, by what AdGuard holds
# afterwards.
disabled=0 undisabled=0
if ! twice="$(dns_filter_twice)"; then
  undisabled=1
else
  while IFS=$'\t' read -r payload copy; do
    [[ -n "${payload}" ]] || continue
    code="$(api POST /control/filtering/set_url "${payload}" 180)"
    response="$(head -c 300 "${BODY}")"
    if [[ "${code}" != 4* ]] && after="$(dns_filter_twice 2>/dev/null)" &&
       ! grep -qxF "${payload}"$'\t'"${copy}" <<<"${after}"; then
      printf '  disabled %s, a second copy of filter_1\n' "${copy}"
      disabled=$((disabled + 1))
    else
      printf '  FAILED   to disable %s, a second copy of filter_1\n           HTTP %s %s\n' \
        "${copy}" "${code}" "${response:-no response}" >&2
      undisabled=$((undisabled + 1))
    fi
  done <<<"${twice}"
fi

echo
echo "${added} added, ${present} already present, ${disabled} disabled, $((failed + undisabled)) failed."
[[ ${added} -gt 0 ]] && cat <<'NOTE'

AdGuard downloaded each list as it was added, and the counts above are its own.
These lists total roughly 65 MB of rules, most of it HaGeZi's Threat
Intelligence Feeds — watch AdGuard's memory on a 4 GB Pi.
NOTE
[[ ${disabled} -gt 0 ]] && cat <<'NOTE'

AdGuard holds the AdGuard DNS filter as filter_1. Each copy at the list's
source address, which filters.tsv named until October 2026, is disabled now
and may be deleted in Filters, DNS blocklists: nothing adds one back.
NOTE
[[ ${failed} -gt 0 ]] && cat >&2 <<'NOTE'

AdGuard refuses a list it cannot download, so a FAILED list is not loaded.
Check that its URL is still live and that the Pi reaches it, then run this again.
NOTE
[[ ${undisabled} -gt 0 ]] && cat >&2 <<NOTE

AdGuard may still load the AdGuard DNS filter twice: as filter_1, and at
${DNS_FILTER_SOURCE}.
Disable the second in Filters, DNS blocklists, or run this again.
NOTE
exit $(( failed + undisabled > 0 ? 1 : 0 ))
