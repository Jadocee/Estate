#!/usr/bin/env bash
# Applies config/static/adguard/ to AdGuard Home: the blocklists in
# filters.tsv, and the robot vacuum's rules, from IOT_VACUUM_HOST and
# vacuum.txt (docs/09-iot.md §8.3).
#
#   adguard-filters.sh                the blocklists, then the vacuum's rules:
#                                     setup's filters step, make adguard-filters
#   adguard-filters.sh --rules        the vacuum's rules alone: make reload's
#                                     filters step, since they follow .env
#   adguard-filters.sh --check        whether AdGuard holds the vacuum's rules
#                                     and applies them, as OK and FAIL lines,
#                                     asking nothing at a terminal: smoke.sh
#   adguard-filters.sh --report       what the vacuum asked AdGuard over the
#                                     last DAYS days, 7 unless set, name by
#                                     name against vacuum.txt: make
#                                     vacuum-report
#   adguard-filters.sh --print-rules  the vacuum's rules as AdGuard is to hold
#                                     them, asking AdGuard nothing: validate.sh
#
# AdGuard owns its own configuration file and rewrites it, so seeding
# AdGuardHome.yaml would fight it for ownership. This uses the API instead,
# which means it runs AFTER the setup wizard rather than before it.
#
# The blocklists are idempotent and additive: a list already present is left
# alone, and a list disabled in the UI stays disabled. A list deleted in the UI
# is missing by URL and is added again, so disable rather than delete, or
# comment it out in filters.tsv. The file is the default set, not an enforced
# one. The one list this disables is a copy of AdGuard's own filter_1 at the
# list's source address, while filter_1 is enabled too (docs/decisions.md,
# The blocklist file is a default set, and the standby a replica).
#
# The vacuum's rules converge instead: one block of Custom filtering rules,
# between a BEGIN and an END comment, written whole at each run and removed
# once IOT_VACUUM_HOST is empty, the rules around it, the operator's own, left as
# they are. The standby sync carries the block to the standby with the rest.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

usage() { echo "Usage: $0 [--rules | --check | --report | --print-rules]" >&2; exit 2; }
MODE=all
case "${1:-}" in
  "") ;;
  --rules) MODE=rules ;;
  --check) MODE=check ;;
  --report) MODE=report ;;
  --print-rules) MODE=print ;;
  *) usage ;;
esac
[[ $# -le 1 ]] || usage

load_env "${ROOT}/.env"

LISTS="${ROOT}/config/static/adguard/filters.tsv"
NAMES="${ROOT}/config/static/adguard/vacuum.txt"
[[ -f "${LISTS}" ]] || { echo "Missing ${LISTS}" >&2; exit 1; }
[[ -f "${NAMES}" ]] || { echo "Missing ${NAMES}" >&2; exit 1; }

# The vacuum's block, its reading back, and its report. AdGuard v1.0.2's
# urlfilter (v0.23.4) decides among the rules that match a name by
# $important first, then by exception over block (rules/network.go
# L440-L495), so the block refuses the vacuum everything, ahead of any
# exception anyone else's rules make, and each name of vacuum.txt is an
# important exception, which outranks it. An exception is what lets a name
# through whatever it is a CNAME for: AdGuard checks the targets in an answer
# against the rules unless an exception allowed the question
# (internal/dnsforward/process.go L562-L564, filter.go L132-L136), and
# Roborock's brokers are CNAMEs for AWS. $denyallow, the other way to write
# it, leaves the question to no rule, so the targets meet the block. A
# rule's pattern of '*' passes urlfilter's check of rules too wide to load
# only with a restriction such as $client (rules/network.go L295-L327).
RULES_PY="$(cat <<'PY'
import datetime, glob, ipaddress, json, os, re, sys

BEGIN = "! BEGIN selfhost-gateway vacuum"
END = "! END selfhost-gateway vacuum"
NOTE = ("! Written from IOT_VACUUM_HOST and config/static/adguard/vacuum.txt by the gateway's "
        "make reload, which undoes an edit here (docs/09-iot.md section 8.3)")
LABEL = re.compile(r"(?!-)[a-z0-9-]{1,63}(?<!-)")


def names(path):
    """vacuum.txt's names, in order, or exit 1 naming each line it cannot take."""
    out, problems = [], []
    with open(path, encoding="utf-8") as f:
        for n, raw in enumerate(f, 1):
            line = raw.split("#", 1)[0].strip()
            if not line:
                continue
            labels = line.split(".")
            if (len(line) > 253 or len(labels) < 2 or labels[-1].isdigit()
                    or not all(LABEL.fullmatch(l) for l in labels)):
                problems.append("line %d, %r, is not a host name in lower case, such as roborock.com" % (n, line))
            elif line in out:
                problems.append("line %d names %s again" % (n, line))
            else:
                out.append(line)
    for name in out:
        above = [o for o in out if name.endswith("." + o)]
        if above:
            problems.append("%s is under %s, which already lets it through" % (name, above[0]))
    if not out and not problems:
        problems.append("it names nothing, so the vacuum would resolve nothing, its cloud included")
    if problems:
        sys.exit("config/static/adguard/vacuum.txt: " + "; ".join(problems))
    return out


def block(path, host):
    allowed = names(path)
    if not host:
        return []
    try:
        ok = str(ipaddress.IPv4Address(host)) == host
    except ValueError:
        ok = False
    if not ok:
        sys.exit("IOT_VACUUM_HOST %r is not an IPv4 address written as four plain numbers, "
                 "such as 192.168.30.20" % host)
    return ([BEGIN, NOTE, "*$client=%s,important" % host]
            + ["@@||%s^$client=%s,important" % (n, host) for n in allowed] + [END])


def held(path):
    """AdGuard's user rules, and where the block lies in them: (rules, start, end)."""
    with open(path) as f:
        d = json.load(f)
    # An instance with no rules answers null, as Go writes an empty slice.
    if not isinstance(d, dict) or not isinstance(d.get("user_rules") or [], list):
        raise ValueError
    rules = [str(r) for r in d.get("user_rules") or []]
    starts = [i for i, r in enumerate(rules) if r.strip().startswith(BEGIN)]
    ends = [i for i, r in enumerate(rules) if r.strip() == END]
    if not starts and not ends:
        return rules, None, None
    if len(starts) == 1 and len(ends) == 1 and starts[0] < ends[0]:
        return rules, starts[0], ends[0]
    raise LookupError("AdGuard's Custom filtering rules hold %d BEGIN and %d END marks of the vacuum's "
                      "block, not one of each in that order: put them right in Filters, Custom "
                      "filtering rules, then run this again" % (len(starts), len(ends)))


def address(lines):
    for line in lines:
        m = re.match(r"\*\$client=([0-9.]+),", line)
        if m:
            return m.group(1)
    return "an address"


def main(argv):
    cmd = argv[1]
    if cmd == "block":
        print(json.dumps(block(argv[2], argv[3])))
        return 0
    want = json.loads(argv[3]) if cmd in ("merge", "held") else None
    if cmd in ("merge", "held"):
        try:
            rules, start, end = held(argv[2])
        except LookupError as e:
            print(e)
            return 3
        except (OSError, ValueError):
            return 1
        mine = rules[start:end + 1] if start is not None else []
        if cmd == "merge":
            if mine == want:
                print("present" if want else "none")
                return 0
            if start is None:
                new, kind = rules + want, "added"
            else:
                new, kind = rules[:start] + want + rules[end + 1:], "replaced" if want else "removed"
            print("%s\t%s" % (kind, json.dumps({"rules": new})))
            return 0
        if mine == want:
            if want:
                print("OK    AdGuard holds the vacuum's rules for %s: every name refused it but %d, "
                      "and those under them" % (address(want), len(want) - 4))
            return 0
        if not want:
            print("FAIL  AdGuard still holds the vacuum's rules, for %s, though IOT_VACUUM_HOST is "
                  "empty: make reload removes them" % address(mine))
        elif not mine:
            print("FAIL  AdGuard holds no rules for the vacuum at %s, so it resolves anything: "
                  "make reload writes them" % address(want))
        else:
            print("FAIL  AdGuard's rules for the vacuum are not what IOT_VACUUM_HOST and vacuum.txt "
                  "give: edited in its UI, or either changed since: make reload writes them")
        return 1
    if cmd == "judge":
        # A check_host answer: "ok", or what AdGuard did instead.
        with open(argv[2]) as f:
            d = json.load(f)
        reason, want_rule = d.get("reason", ""), argv[4]
        texts = [str(r.get("text", "")) for r in d.get("rules") or [] if isinstance(r, dict)]
        first = texts[0] if texts else ""
        if argv[3] == "refused":
            good = reason == "FilteredBlackList" and first == want_rule
        elif argv[3] == "allowed":
            good = reason == "NotFilteredWhiteList" or reason.startswith("Rewritten")
        else:
            good = "$client=%s," % want_rule not in first
        print("ok" if good else "%s%s" % (reason or "no answer", (" by " + first) if first else ""))
        return 0
    if cmd == "oldest":
        # The next page's older_than, or nothing once the log or the days run out.
        with open(argv[2]) as f:
            d = json.load(f)
        oldest = d.get("oldest") or ""
        if oldest and oldest != argv[4] and when(oldest) >= when(argv[3]):
            print(oldest)
        return 0
    if cmd == "report":
        return report(*argv[2:])
    return 2


def when(stamp):
    """An RFC 3339 time, AdGuard's nanoseconds cut to what Python reads."""
    stamp = re.sub(r"(\.\d{6})\d+", r"\1", stamp.replace("Z", "+00:00"))
    return datetime.datetime.fromisoformat(stamp)


def report(pages, host, days, names_path, since, config_path, clients_path):
    allowed = names(names_path)
    covered = lambda q: any(q == n or q.endswith("." + n) for n in allowed)
    cutoff = when(since)
    asked, first, last, total = {}, None, None, 0
    for page in sorted(glob.glob(os.path.join(pages, "page-*.json"))):
        with open(page) as f:
            for e in json.load(f).get("data") or []:
                if e.get("client") != host:
                    continue
                t = when(e.get("time", ""))
                if t < cutoff:
                    continue
                q = str((e.get("question") or {}).get("name", "")).lower().rstrip(".")
                rules = [str(r.get("text", "")) for r in e.get("rules") or [] if isinstance(r, dict)]
                reason = e.get("reason", "")
                if reason == "FilteredBlackList" and rules and rules[0].startswith("*$client=%s," % host):
                    did = "refused, its rule"
                elif reason == "FilteredBlackList" or reason.startswith("Filtered"):
                    did = "refused, a list"
                else:
                    did = "answered"
                total += 1
                first = t if first is None or t < first else first
                last = t if last is None or t > last else last
                seen = asked.setdefault(q, {"count": 0, "last": t, "did": did})
                seen["count"] += 1
                if t >= seen["last"]:
                    seen["last"], seen["did"] = t, did
    with open(config_path) as f:
        config = json.load(f)
    with open(clients_path) as f:
        clients = json.load(f).get("clients") or []
    mine = [c for c in clients if any(i == host or ("/" in i and ipaddress.ip_address(host) in
                                                    ipaddress.ip_network(i, strict=False))
                                      for i in c.get("ids") or [])]
    if not asked:
        print("AdGuard's query log holds no query from %s in the last %s days. Why it may not:" % (host, days))
        if config.get("enabled") is False:
            print("  - the query log is off (Settings, General settings)")
        if config.get("anonymize_client_ip"):
            print("  - it anonymises client addresses, so no entry names %s" % host)
        for c in mine:
            if c.get("ignore_querylog"):
                print("  - the persistent client %r keeps its queries out of the log" % c.get("name"))
        print("  - the robot is not at %s, or asks another resolver (docs/09-iot.md section 8.2)" % host)
        return 0
    span = "%s to %s" % (first.astimezone().strftime("%Y-%m-%d %H:%M"), last.astimezone().strftime("%Y-%m-%d %H:%M"))
    print("What %s asked AdGuard, %s: %d queries for %d names." % (host, span, total, len(asked)))
    for title, keep in (("Not in vacuum.txt, so refused it while its rules are on:", False),
                        ("In vacuum.txt, so allowed:", True)):
        rows = sorted(((q, s) for q, s in asked.items() if covered(q) == keep),
                      key=lambda r: (-r[1]["count"], r[0]))
        print()
        print(title)
        if not rows:
            print("  none")
            continue
        print("  %7s  %-16s  %-17s  %s" % ("queries", "last asked", "last answer", "name"))
        for q, s in rows:
            print("  %7d  %-16s  %-17s  %s" % (s["count"], s["last"].astimezone().strftime("%Y-%m-%d %H:%M"),
                                               s["did"], q or "(the root)"))
    print()
    print("A name the robot needs, and is refused, goes in config/static/adguard/vacuum.txt,")
    print("and make reload writes it. 'refused, a list' is a blocklist's, which an exception")
    print("in vacuum.txt overrides for the robot alone.")
    retention = config.get("interval")
    if isinstance(retention, (int, float)) and retention < int(days) * 86400000:
        print("AdGuard keeps %g days of query log, fewer than the %s asked for." % (retention / 86400000, days))
    return 0


sys.exit(main(sys.argv))
PY
)"

if ! want="$(python3 -I -c "${RULES_PY}" block "${NAMES}" "${IOT_VACUUM_HOST:-}" 2>&1)"; then
  [[ "${MODE}" == check ]] && { printf 'FAIL  %s\n' "${want}"; exit 0; }
  printf '%s\n' "${want}" >&2
  exit 1
fi
if [[ "${MODE}" == print ]]; then
  python3 -I -c 'import json, sys
rules = json.load(sys.stdin)
if rules:
    print("\n".join(rules))' <<<"${want}"
  exit 0
fi

# The AdGuard DNS filter at two addresses: as filter_1, which AdGuard's setup
# wizard enables (v1.0.2 internal/home/config.go L311-L316), and at its
# source address, which filters.tsv named until October 2026. HostlistsRegistry
# compiles filter_1 from that source alone (its
# filters/general/filter_1_DnsFilter/configuration.json), and both held the
# same 177,794 rules on 2026-10-03, but AdGuard tells lists apart by exact URL
# (internal/filtering/filter.go L181-L195), so it loaded both. validate.sh
# reads both addresses from here.
FILTER_1="https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt"
DNS_FILTER_SOURCE="https://adguardteam.github.io/AdGuardSDNSFilter/Filters/filter.txt"

# --check speaks only in OK, FAIL and note lines, for smoke.sh to relay.
checked() {
  [[ "${MODE}" == check ]] || return 1
  printf '%s  %s\n' "$1" "$2"
  exit 0
}

# AdGuard's admin port is published nowhere, and through Traefik this would
# need Traefik, its certificate and the rewrite AdGuard serves for its name.
# So the API is asked at the address AdGuard fixes on gw_dns
# (stacks/dns.yaml), as smoke.sh and failover-setup.sh do. ADGUARD_URL
# overrides it for a run from another machine.
if [[ -z "${ADGUARD_URL:-}" ]]; then
  agh_ip="$(stack_fixed_address adguardhome gw_dns 2>/dev/null)"
  if [[ ! "${agh_ip}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    checked FAIL "the stacks give gw-adguardhome no address on gw_dns, so the vacuum's rules were not read"
    echo "The stacks give gw-adguardhome no address on gw_dns: make validate says why." >&2
    exit 1
  fi
  ADGUARD_URL="http://${agh_ip}:3000"
fi

if [[ -z "${ADGUARD_USER:-}" || -z "${ADGUARD_PASSWORD:-}" ]]; then
  checked note "ADGUARD_USER and ADGUARD_PASSWORD are not in .env, so the vacuum's rules are unchecked"
  cat <<'ASK'
AdGuard's admin credentials are not in .env (ADGUARD_USER, ADGUARD_PASSWORD).
They are the ones you set in the setup wizard. Enter them for this run, or add
them to .env so setup.sh's filters step can apply lists unattended.
ASK
  # With no terminal the reads meet end of input. Logging in with nothing would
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

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
COOKIES="${WORK}/cookies"
BODY="${WORK}/body"
: >"${COOKIES}"

api() {  # api METHOD PATH [JSON] [SECONDS]: the body goes to ${BODY}, the HTTP status to stdout
  local method="$1" path="$2" body="${3:-}" max="${4:-30}"
  local args=(-sS --max-time "${max}" -o "${BODY}" -w '%{http_code}'
              -b "${COOKIES}" -c "${COOKIES}" -X "${method}" "${ADGUARD_URL}${path}")
  # --data-binary, so a body given as @file is read from it whole, newlines
  # and all: a long list of the operator's rules would pass the limit on an
  # argument's length.
  [[ -n "${body}" ]] && args+=(-H 'Content-Type: application/json' --data-binary "${body}")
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
# JSON v1.0.2 serves. The AdGuard DNS filter is present at either address,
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
    { echo "AdGuard's blocklist status is not the JSON v1.0.2 serves." >&2; return 1; }
}

# Each enabled copy of the AdGuard DNS filter at its source address while
# filter_1 is enabled, nothing otherwise, or a failure. Never the other way
# round: a filter_1 disabled on purpose leaves the other copy as the list.
dns_filter_twice() {
  read_status || return 1
  python3 -c "${STATUS_PY}" twice "${BODY}" "${FILTER_1}" "${DNS_FILTER_SOURCE}" ||
    { echo "AdGuard's blocklist status is not the JSON v1.0.2 serves." >&2; return 1; }
}

# The credentials travel through the environment and a pipe, never argv, where
# every local user could read them from the process list.
export ADGUARD_USER ADGUARD_PASSWORD
login_code="$(python3 -c 'import json, os
print(json.dumps({"name": os.environ["ADGUARD_USER"], "password": os.environ["ADGUARD_PASSWORD"]}))' |
  curl -sS --max-time 30 -o /dev/null -w '%{http_code}' -c "${COOKIES}" \
    -H 'Content-Type: application/json' --data-binary @- \
    "${ADGUARD_URL}/control/login" 2>/dev/null)"

# AdGuard v1.0.2 answers a login four ways: 302 before its setup wizard, when
# every path but the wizard's redirects to it, 403 for a wrong name or password,
# 429 once an address has failed five times, for block_auth_min (15 minutes by
# default), and 200 with a session cookie.
[[ "${login_code}" == 200 ]] ||
  checked FAIL "AdGuard refused the login with HTTP ${login_code}, so the vacuum's rules were not read: make adguard-filters says why"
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

# --- the vacuum's rules -------------------------------------------------------
host="${IOT_VACUUM_HOST:-}"
PROBE=vacuum-probe.invalid

# What AdGuard decides for a name, asked as a client would ask it, judged by
# RULES_PY's judge: "ok", or what it did instead. With no client, AdGuard's
# settings for everyone.
decides() {  # decides NAME CLIENT EXPECT RULE
  local q="name=$1" code
  [[ -n "$2" ]] && q+="&client=$2"
  code="$(api GET "/control/filtering/check_host?${q}")"
  [[ "${code}" == 200 ]] || { echo "HTTP ${code} from check_host"; return 0; }
  python3 -I -c "${RULES_PY}" judge "${BODY}" "$3" "$4" 2>/dev/null || echo "an answer that is not v1.0.2's JSON"
}

# AdGuard rebuilds its engine after a write in the background
# (internal/filtering/http.go L356-L358, EnableFilters(true)), which with this
# Pi's 65 MB of lists takes a while, so the first answer is waited for.
# Then each name of vacuum.txt is allowed it, and nobody else is touched.
applied() {
  local tries=0 limit=60 verdict name code
  local block_rule="*\$client=${host},important"
  [[ "${MODE}" == check ]] && limit=1
  until verdict="$(decides "${PROBE}" "${host}" refused "${block_rule}")"; [[ "${verdict}" == ok ]]; do
    tries=$((tries + 1))
    if (( tries >= limit )); then
      echo "AdGuard does not refuse ${host} ${PROBE}, a name outside vacuum.txt: ${verdict}."
      code="$(api GET /control/clients)"
      if [[ "${code}" == 200 ]] && python3 -I -c '
import ipaddress, json, sys
host = ipaddress.ip_address(sys.argv[2])
for c in json.load(open(sys.argv[1])).get("clients") or []:
    ids = c.get("ids") or []
    if any(i == sys.argv[2] or ("/" in i and host in ipaddress.ip_network(i, strict=False)) for i in ids) \
       and c.get("use_global_settings") is False and c.get("filtering_enabled") is False:
        print("The persistent client %r has settings of its own with filtering off, so no rule "
              "reaches it: turn filtering on there (Settings, Client settings)." % c.get("name"))
        sys.exit(0)
sys.exit(1)' "${BODY}" "${host}"; then
        :
      else
        echo "AdGuard holds the rules and has not applied them: its log says whether its engine refused one."
      fi
      return 1
    fi
    sleep 2
  done
  while IFS= read -r name; do
    verdict="$(decides "${name}" "${host}" allowed "")"
    [[ "${verdict}" == ok ]] || { echo "AdGuard does not let ${host} resolve ${name}: ${verdict}."; return 1; }
  done < <(python3 -I -c 'import json, re, sys
for r in json.loads(sys.argv[1]):
    m = re.match(r"@@\|\|([^^]+)\^", r)
    if m:
        print(m.group(1))' "${want}")
  verdict="$(decides "${PROBE}" "" untouched "${host}")"
  [[ "${verdict}" == ok ]] || { echo "The vacuum's rule reaches beyond ${host}: ${verdict}."; return 1; }
  return 0
}

if [[ "${MODE}" == check ]]; then
  read_status || checked FAIL "could not read AdGuard's rules: HTTP $(head -c 120 "${BODY}")"
  verdict="$(python3 -I -c "${RULES_PY}" held "${BODY}" "${want}")"
  case $? in
    0) [[ -n "${verdict}" ]] && printf '%s\n' "${verdict}" ;;
    3) checked FAIL "${verdict}" ;;
    1) [[ -n "${verdict}" ]] || verdict="FAIL  AdGuard's rules are not the JSON v1.0.2 serves"
       printf '%s\n' "${verdict}"
       exit 0 ;;
  esac
  [[ -n "${host}" ]] || exit 0
  if why="$(applied)"; then
    printf 'OK    AdGuard refuses %s a name outside vacuum.txt, lets it resolve each name in it, and touches no one else\n' "${host}"
  else
    printf 'FAIL  %s\n' "${why//$'\n'/ }"
  fi
  exit 0
fi

# Each page of the query log naming the vacuum, newest first, until the days
# or the log run out. A quoted term matches an address whole
# (internal/querylog/searchcriterion.go L66-L79), and each page continues
# from the oldest entry the last one read (search.go L145-L172). It names no
# limit: AdGuard then answers 500 entries a page and reads at most 50,000 of
# the log for them (searchparams.go L11-L15, search.go L229). From v1.0.1, a
# limit or an offset lifts that bound, so a page short of 500 reads to the
# end of the log (http.go L349-L366).
if [[ "${MODE}" == report ]]; then
  [[ -n "${host}" ]] || {
    echo "IOT_VACUUM_HOST is empty: set it in .env to the robot's reserved address (docs/09-iot.md" >&2
    echo "section 8.2, step 6). The report reads the query log alone, so it can run before make reload." >&2
    exit 1
  }
  days="${DAYS:-7}"
  [[ "${days}" =~ ^[1-9][0-9]{0,3}$ ]] || { echo "DAYS is a whole number of days, such as 7." >&2; exit 2; }
  since="$(date -u -d "-${days} days" +%Y-%m-%dT%H:%M:%SZ)"
  for ep in querylog/config clients; do
    code="$(api GET "/control/${ep}")"
    [[ "${code}" == 200 ]] || { echo "Could not read /control/${ep}: HTTP ${code}" >&2; exit 1; }
    cp "${BODY}" "${WORK}/${ep//\//_}.json"
  done
  older="" page=0
  while (( page < 400 )); do
    q="search=%22${host}%22"
    [[ -n "${older}" ]] && q+="&older_than=$(python3 -I -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "${older}")"
    code="$(api GET "/control/querylog?${q}" "" 120)"
    [[ "${code}" == 200 ]] || { echo "Could not read AdGuard's query log: HTTP ${code}" >&2; exit 1; }
    page=$((page + 1))
    cp "${BODY}" "${WORK}/page-$(printf '%04d' "${page}").json"
    older="$(python3 -I -c "${RULES_PY}" oldest "${BODY}" "${since}" "${older}")" || exit 1
    [[ -n "${older}" ]] || break
  done
  python3 -I -c "${RULES_PY}" report "${WORK}" "${host}" "${days}" "${NAMES}" "${since}" \
    "${WORK}/querylog_config.json" "${WORK}/clients.json"
  exit $?
fi

# The block written as ${want} holds it, judged by what AdGuard holds and does
# afterwards.
converge_rules() {
  local plan rc kind code response after why
  read_status || return 1
  plan="$(python3 -I -c "${RULES_PY}" merge "${BODY}" "${want}")"
  rc=$?
  case ${rc} in
    0) ;;
    3) printf '  FAILED   the vacuum'"'"'s rules: %s\n' "${plan}" >&2; return 1 ;;
    *) echo "  FAILED   the vacuum's rules: AdGuard's rules are not the JSON v1.0.2 serves" >&2; return 1 ;;
  esac
  case "${plan}" in
    none) printf '  none     the vacuum'"'"'s rules: IOT_VACUUM_HOST is empty\n'; return 0 ;;
    present) kind=present ;;
    *) kind="${plan%%$'\t'*}"
       printf '%s' "${plan#*$'\t'}" >"${WORK}/rules.json"
       code="$(api POST /control/filtering/set_rules "@${WORK}/rules.json" 60)"
       response="$(head -c 200 "${BODY}")"
       if [[ "${code}" != 200 ]] || ! read_status ||
          ! after="$(python3 -I -c "${RULES_PY}" merge "${BODY}" "${want}")" ||
          [[ "${after}" != present && "${after}" != none ]]; then
         printf '  FAILED   the vacuum'"'"'s rules: HTTP %s %s\n' "${code}" "${response}" >&2
         return 1
       fi ;;
  esac
  if [[ -z "${host}" ]]; then
    printf '  removed  the vacuum'"'"'s rules, now that IOT_VACUUM_HOST is empty\n'
    return 0
  fi
  if ! why="$(applied)"; then
    printf '  FAILED   the vacuum'"'"'s rules are %s, but not working:\n' "${kind}" >&2
    printf '%s\n' "${why}" | sed 's/^/           /' >&2
    return 1
  fi
  printf '  %-8s the vacuum'"'"'s rules: %s may resolve %d names and those under them, nothing else\n' \
    "${kind}" "${host}" "$(( $(python3 -I -c 'import json, sys; print(len(json.loads(sys.argv[1])))' "${want}") - 4 ))"
  return 0
}

if [[ "${MODE}" == rules ]]; then
  converge_rules
  exit $?
fi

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
  # AdGuard v1.0.2 downloads the list inside this request, with a client
  # that gives up after five minutes, and answers 200 "OK <n> rules" only once
  # it holds the list. Every refusal is a 400 carrying the reason
  # (internal/filtering/http.go L66-L183, internal/home/httpclient.go L74-L78
  # and web.go L43). So the wait outlasts AdGuard's own, and a request cut off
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

unruled=0
converge_rules || unruled=1

echo
echo "${added} added, ${present} already present, ${disabled} disabled, $((failed + undisabled + unruled)) failed."
[[ ${added} -gt 0 ]] && cat <<'NOTE'

AdGuard downloaded each list as it was added, and the counts above are its own.
These lists total roughly 65 MB of rules, most of it HaGeZi's Threat
Intelligence Feeds. Watch AdGuard's memory on a 4 GB Pi.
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
exit $(( failed + undisabled + unruled > 0 ? 1 : 0 ))
