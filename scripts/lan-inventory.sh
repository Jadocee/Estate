#!/usr/bin/env bash
# Who is on the LAN, and what does being there grant them.
#
#   sudo ./scripts/lan-inventory.sh              report, and diff against the baseline
#   sudo ./scripts/lan-inventory.sh --baseline   record the current set as the baseline
#   sudo ./scripts/lan-inventory.sh --strict     a new address, or a source that
#                                                could not run, exits non-zero
#
# AGENTS.md §7.11: seven rendered enumerations treat presence on ${LAN_SUBNET}
# as a credential, and nothing recorded who held it or could notice a new
# holder. This is the record. It does not decide membership - the router's DHCP
# does that - it reports it, and says what each address is thereby entitled to.
#
# The grants are PARSED from the templates, never hardcoded here. A second copy
# of that list would drift from the first, which is the failure this repository
# keeps finding; if someone widens `lan-only`, the next run says so because it
# read the file. A template whose shape changed enough to break the parse is
# reported as a failure rather than an empty grant list.
#
# WHAT IT CANNOT SEE, and why that is not fixable here: the Pi is not the LAN's
# default gateway, so LAN traffic never crosses it. A device that never queries
# AdGuard and never addresses the Pi leaves no trace on this host at all. Every
# source below is a device volunteering something, not the Pi observing the
# segment. docs/02-networking.md records the same limit for DNS.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

MODE=report
STRICT=0
for arg in "$@"; do
  case "${arg}" in
    --baseline) MODE=baseline ;;
    --strict) STRICT=1 ;;
    -h|--help) sed -n '2,8p' "$0" | sed 's/^# *//'; exit 0 ;;
    *) echo "Unknown argument: ${arg}" >&2; exit 1 ;;
  esac
done

STATE_DIR=/var/lib/gateway-inventory
BASELINE="${STATE_DIR}/baseline.tsv"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

fail=0
skipped=()
pass() { printf 'ok    %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n' "$1"; fail=1; }
note() { printf 'note  %s\n' "$1"; }
# A source that could not run is not a source that found nothing: with AdGuard
# unreachable this reports an empty LAN and exits 0, which reads as "no new
# devices" and is vacuously true. Under --strict that is a failure, the same
# rule smoke.sh applies.
skip() { printf 'SKIP  %s\n' "$1"; skipped+=("$1"); return 0; }
need() { command -v "$1" >/dev/null 2>&1; }

# One line per sighting: address <TAB> source <TAB> detail. The same address
# from several sources is several lines; the report merges them, and keeping
# them separate is what lets it say HOW a device was seen.
SIGHTINGS="${WORK}/sightings.tsv"
: > "${SIGHTINGS}"

# ---------------------------------------------------------------------------
# AdGuard. The richest source by far - it is the one thing on this host that
# every compliant device talks to - and the one most likely to be unreachable,
# since it needs the admin credentials. It is asked at the container's address
# on gw_dns, as adguard-filters.sh explains: through Traefik, a connection from
# this host arrives from the bridge's address, and lan-only refuses it.
# ---------------------------------------------------------------------------
if [[ -z "${ADGUARD_URL:-}" ]]; then
  agh_ip="$(docker inspect -f '{{(index .NetworkSettings.Networks "gw_dns").IPAddress}}' gw-adguardhome 2>/dev/null)"
  [[ "${agh_ip}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && ADGUARD_URL="http://${agh_ip}:3000"
fi

if [[ -z "${ADGUARD_USER:-}" || -z "${ADGUARD_PASSWORD:-}" ]]; then
  if [[ -t 0 ]]; then
    echo "AdGuard's admin credentials are not in .env (ADGUARD_USER, ADGUARD_PASSWORD)."
    read -r -p "AdGuard username (blank to skip): " ADGUARD_USER
    [[ -n "${ADGUARD_USER}" ]] && { read -r -s -p "AdGuard password: " ADGUARD_PASSWORD; echo; }
  fi
fi

if [[ -z "${ADGUARD_USER:-}" || -z "${ADGUARD_PASSWORD:-}" ]]; then
  skip "AdGuard — no credentials, so the devices that only ever resolve are invisible to this run"
elif ! need curl; then
  skip "AdGuard — curl is not installed"
elif [[ -z "${ADGUARD_URL:-}" ]]; then
  bad "AdGuard — gw-adguardhome is not running on gw_dns, so the inventory below is missing its main source"
else
  COOKIES="${WORK}/cookies"
  # The credentials travel through the environment and a pipe, never argv, where
  # every local user could read them from the process list.
  export ADGUARD_USER ADGUARD_PASSWORD
  login_code="$(python3 -c 'import json, os
print(json.dumps({"name": os.environ["ADGUARD_USER"], "password": os.environ["ADGUARD_PASSWORD"]}))' |
    curl -sS --max-time 30 -o /dev/null -w '%{http_code}' -c "${COOKIES}" \
      -H 'Content-Type: application/json' --data-binary @- \
      "${ADGUARD_URL}/control/login" 2>/dev/null)"
  if [[ "${login_code}" != "200" ]]; then
    bad "AdGuard login returned ${login_code} (403: wrong ADGUARD_USER or ADGUARD_PASSWORD, 429: blocked after five failures) — the inventory below is missing its main source"
  else
    agh() { curl -sS --max-time 30 -b "${COOKIES}" "${ADGUARD_URL}$1" 2>/dev/null; }
    agh /control/clients > "${WORK}/clients.json"
    agh /control/stats   > "${WORK}/stats.json"
    if python3 - "${WORK}/clients.json" "${WORK}/stats.json" >> "${SIGHTINGS}" <<'AGHPY'
import json, sys

clients_raw, stats_raw = sys.argv[1], sys.argv[2]

def load(path):
    try:
        with open(path) as fh:
            return json.load(fh)
    except Exception as exc:                       # noqa: BLE001 - reported by rc
        sys.exit("could not parse %s: %s" % (path, exc))

clients = load(clients_raw)
stats = load(stats_raw)

# Persistent clients: the ones an operator deliberately named. `ids` may hold an
# address, a CIDR, a MAC or a ClientID - only an address identifies a host here.
for c in clients.get("clients") or []:
    for ident in c.get("ids") or []:
        print("%s\tadguard-client\t%s" % (ident, c.get("name") or "-"))

# Auto-clients: what AdGuard worked out for itself, from rDNS or /etc/hosts.
for c in clients.get("auto_clients") or []:
    ip = c.get("ip")
    if ip:
        print("%s\tadguard-auto\t%s" % (ip, c.get("name") or c.get("source") or "-"))

# top_clients is an array of single-key maps, address -> query count. This is
# the only source that proves a device actually RESOLVED, rather than merely
# being known about.
for entry in stats.get("top_clients") or []:
    for ip, count in (entry or {}).items():
        print("%s\tadguard-stats\t%s queries" % (ip, count))
AGHPY
    then
      pass "AdGuard answered: $(grep -c 'adguard-' "${SIGHTINGS}") sightings across clients, auto-clients and stats"
    else
      bad "AdGuard answered but its response could not be parsed — see the error above"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# The Pi's own neighbour table. Only devices that have exchanged traffic with
# the Pi appear, which is a small set by design - but it is the only source
# that yields a MAC, and a MAC survives a DHCP lease changing.
# ---------------------------------------------------------------------------
if ! need ip; then
  skip "neighbour table — iproute2 is not installed"
else
  ip -4 neigh show 2>/dev/null |
    awk '/lladdr/ {print $1 "\tneighbour\t" $5}' >> "${SIGHTINGS}"
  pass "neighbour table: $(grep -c 'neighbour' "${SIGHTINGS}") addresses the Pi has spoken to"
fi

# ---------------------------------------------------------------------------
# WireGuard peers. They are not on ${LAN_SUBNET}, but ${WG_SUBNET} is in six of
# the seven grants below, so a peer holds nearly everything a LAN device does.
# ---------------------------------------------------------------------------
if [[ ${EUID} -ne 0 ]]; then
  skip "WireGuard peers — needs root to read the interface"
elif ! need wg; then
  skip "WireGuard peers — the wg tool is not installed on the host"
else
  peers="$(wg show wg0 allowed-ips 2>/dev/null |
           awk '{for (i=2; i<=NF; i++) if ($i ~ /\//) {split($i, a, "/"); print a[1] "\twireguard\tpeer " substr($1,1,8) "..."}}')"
  if [[ -n "${peers}" ]]; then
    printf '%s\n' "${peers}" >> "${SIGHTINGS}"
    pass "WireGuard: $(printf '%s\n' "${peers}" | wc -l) configured peers"
  else
    note "WireGuard: no peers configured on wg0"
  fi
fi

# ---------------------------------------------------------------------------
# The report. Grants are read out of the templates so this stays a mirror of
# the configuration rather than a second copy of it.
# ---------------------------------------------------------------------------
mkdir -p "${STATE_DIR}" 2>/dev/null || true

LAN_SUBNET="${LAN_SUBNET}" ADMIN_SUBNET="${ADMIN_SUBNET}" WG_SUBNET="${WG_SUBNET}" \
DMZ_SUBNET="${DMZ_SUBNET}" DOCKER_SUBNET="${DOCKER_SUBNET}" MODE="${MODE}" \
python3 - "${ROOT}" "${SIGHTINGS}" "${BASELINE}" <<'REPORTPY'
import ipaddress, os, pathlib, re, sys

root, sightings_path, baseline_path = sys.argv[1], sys.argv[2], sys.argv[3]
mode = os.environ["MODE"]
subnets = {k: os.environ[k] for k in
           ("LAN_SUBNET", "ADMIN_SUBNET", "WG_SUBNET", "DMZ_SUBNET", "DOCKER_SUBNET")}

def net(var):
    try:
        return ipaddress.ip_network(subnets[var], strict=False)
    except Exception:                              # noqa: BLE001
        return None

# --- the grants, parsed from the files that actually impose them -------------
# Each entry: label -> (path, extractor). The extractor returns the set of
# ${VAR} names the file lists. Returning an empty set is a PARSE FAILURE and is
# reported as such: an empty grant list would otherwise read as "this address is
# entitled to nothing", which is the opposite of the truth.
def read(rel):
    p = pathlib.Path(root) / rel
    return p.read_text() if p.exists() else ""

def nft_set(text, name):
    # The element list is full of ${VAR} tokens, so a [^}]* capture would stop at
    # the brace inside the FIRST variable and return nothing. Anchor on the brace
    # that closes the line instead. (The empty result was caught by the parse
    # check below, which is what that check is for.)
    block = re.search(r"set\s+%s\s*\{(.*?)\n\s*\}" % name, text, re.S)
    if not block:
        return set()
    m = re.search(r"elements\s*=\s*\{(.*?)\}\s*$", block.group(1), re.M)
    return set(re.findall(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}", m.group(1))) if m else set()

def yaml_list_after(text, key):
    m = re.search(re.escape(key) + r"\s*:\s*\n((?:\s*(?:#[^\n]*)?\n|\s*-\s*[^\n]*\n)+)", text)
    return set(re.findall(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}", m.group(1))) if m else set()

def middleware_range(text, name):
    m = re.search(re.escape(name) + r":\s*\n\s*ipAllowList:\s*\n\s*sourceRange:\s*\n((?:\s*-\s*[^\n]*\n)+)", text)
    return set(re.findall(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}", m.group(1))) if m else set()

def squid_allowed(text):
    acl = dict(re.findall(r"^acl\s+(\S+)\s+src\s+\$\{([A-Za-z_][A-Za-z0-9_]*)\}", text, re.M))
    return {acl[n] for n in re.findall(r"^http_access\s+allow\s+(\S+)", text, re.M) if n in acl}

nft  = read("config/templates/nftables/gateway.nft.tmpl")
mid  = read("config/templates/traefik/dynamic/middlewares.yaml.tmpl")
csec = read("config/templates/traefik/dynamic/crowdsec.yaml.tmpl")
wl   = read("config/templates/crowdsec/whitelists.yaml.tmpl")
sq   = read("config/templates/squid/gateway.conf.tmpl")

GRANTS = [
    ("trusted_admin",     "sshd on 22 and wg-easy's UI on 51821", nft_set(nft, "trusted_admin")),
    ("lan-only",          "every chain-internal route",           middleware_range(mid, "lan-only")),
    ("admin-only",        "chain-admin routes, with a session",   middleware_range(mid, "admin-only")),
    ("crowdsec-whitelist","never earns a CrowdSec decision",      yaml_list_after(wl, "cidr")),
    ("clientTrustedIPs",  "skips the IP bouncer AND the WAF",     yaml_list_after(csec, "clientTrustedIPs")),
    ("forwardedHeaders",  "may declare its own client address",   yaml_list_after(csec, "forwardedHeadersTrustedIPs")),
    ("squid",             "the forward proxy is offered",         squid_allowed(sq)),
]

broken = [label for label, _, members in GRANTS if not members]
if broken:
    print("FAIL  could not read the membership of: %s" % ", ".join(broken))
    print("      The grant columns below would understate what an address holds, so they are")
    print("      not printed. A template's shape changed; fix the parse in this script.")
    sys.exit(1)

# --- merge the sightings ------------------------------------------------------
seen = {}
for line in pathlib.Path(sightings_path).read_text().splitlines():
    parts = line.split("\t")
    if len(parts) != 3:
        continue
    addr, source, detail = parts
    addr = addr.strip()
    try:
        ipaddress.ip_address(addr)                 # CIDRs, MACs and ClientIDs are not hosts
    except ValueError:
        continue
    rec = seen.setdefault(addr, {"sources": {}, "names": set()})
    rec["sources"][source] = detail
    if source in ("adguard-client", "adguard-auto") and detail not in ("-", ""):
        rec["names"].add(detail)

def where(addr):
    ip = ipaddress.ip_address(addr)
    for var in ("ADMIN_SUBNET", "LAN_SUBNET", "WG_SUBNET", "DMZ_SUBNET", "DOCKER_SUBNET"):
        n = net(var)
        if n and ip.version == n.version and ip in n:
            return var
    return None

def grants_for(addr):
    ip = ipaddress.ip_address(addr)
    held = []
    for label, _, members in GRANTS:
        for var in members:
            n = net(var)
            if n and ip.version == n.version and ip in n:
                held.append(label)
                break
    return held

# --- baseline -----------------------------------------------------------------
current = set(seen)
if mode == "baseline":
    try:
        pathlib.Path(baseline_path).parent.mkdir(parents=True, exist_ok=True)
        pathlib.Path(baseline_path).write_text("".join(sorted(a + "\n" for a in current)))
        print("\nBaseline written: %d addresses at %s" % (len(current), baseline_path))
        print("Later runs report what has appeared or gone since.")
    except Exception as exc:                       # noqa: BLE001
        print("FAIL  could not write the baseline (%s) — run with sudo" % exc)
        sys.exit(1)
    sys.exit(0)

# --- report -------------------------------------------------------------------
label_w = max((len(a) for a in current), default=8)
print("\nInventory — %d addresses" % len(current))
if not current:
    print("  nothing was seen at all. With AdGuard skipped above that is expected, not reassuring.")

for addr in sorted(current, key=lambda a: (where(a) or "zz", ipaddress.ip_address(a))):
    rec = seen[addr]
    zone = where(addr)
    name = sorted(rec["names"])[0] if rec["names"] else "-"
    print("\n  %-*s  %-22s %s" % (label_w, addr, name[:22], "in ${%s}" % zone if zone else "outside every declared subnet"))
    print("      seen by: %s" % ", ".join("%s (%s)" % (s, d) for s, d in sorted(rec["sources"].items())))
    held = grants_for(addr)
    print("      grants:  %s" % (", ".join(held) if held else "none — no declared subnet contains it"))

# --- what changed -------------------------------------------------------------
baseline = pathlib.Path(baseline_path)
if not baseline.exists():
    print("\nNo baseline yet. Record one with --baseline, and later runs will report")
    print("what has appeared since — which is the half of §7.11 a list alone does not close.")
else:
    known = {l.strip() for l in baseline.read_text().splitlines() if l.strip()}
    new, gone = sorted(current - known), sorted(known - current)
    print("\nSince the baseline (%d addresses):" % len(known))
    if not new and not gone:
        print("  no change.")
    for addr in new:
        held = grants_for(addr)
        print("  NEW   %-*s  %s" % (label_w, addr,
              "holds " + ", ".join(held) if held else "in no declared subnet"))
    for addr in gone:
        print("  GONE  %-*s" % (label_w, addr))
    if new:
        print("\n  A new address is not necessarily a new device: the router serves DHCP, so a")
        print("  renewed lease reads as one arrival and one departure. Reserving the addresses")
        print("  that matter (docs/05-router.md §1) is what makes this signal trustworthy.")
        sys.exit(2)
REPORTPY
report_rc=$?
[[ ${report_rc} -eq 1 ]] && fail=1

echo
echo "What this cannot see"
echo "  The Pi is not the LAN's default gateway, so LAN traffic never crosses it."
echo "  Every source above is a device volunteering something — a DNS query, a packet"
echo "  addressed to the Pi, a VPN handshake. A device that does none of those is"
echo "  absent from this list and present on the LAN, holding every grant shown above."
echo "  Nothing on this host can close that gap; only the router sees the segment."

if [[ ${#skipped[@]} -gt 0 ]]; then
  echo
  echo "${#skipped[@]} source(s) did not run — the inventory is narrower than it looks:"
  printf '  - %s\n' "${skipped[@]}"
fi

if [[ ${STRICT} -eq 1 ]]; then
  [[ ${report_rc} -eq 2 ]] && fail=1
  [[ ${#skipped[@]} -gt 0 ]] && fail=1
fi
exit "${fail}"
