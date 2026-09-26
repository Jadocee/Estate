#!/usr/bin/env bash
# Completes the standby AdGuard's setup wizard and sets what the standby owns.
# Runs as the checkout's owner, after the firewall and the stack (setup.sh), and
# is idempotent: a second run changes nothing that is already right.
#
# The gateway's AGENTS.md (§5, the row on applying blocklists through the API)
# once called the wizard "a browser step nothing here can automate". At
# v0.107.79 it is one unauthenticated POST, /control/install/configure, which
# exists only until the first account is made. Here it is automated because it
# has to be: this host publishes AdGuard's port 3000 on the LAN, and whoever
# posts first owns the resolver. The firewall comes first (standby.nft forwards
# :3000 from PI_LAN_IP alone), and this script claims the wizard from the host
# itself, at STANDBY_LAN_IP:3000 - host-originated traffic takes Docker's OUTPUT
# DNAT and never meets the forward chain - then proves it is closed.
#
# Two owners, one AdGuard. The gateway owns the DNS server settings, rewrites,
# rules, allowlists, clients and the filtering switches; its sync pushes them
# here every 15 minutes. This script seeds the ones the standby needs with the
# gateway's own values, only until the *.${DOMAIN} rewrite exists (from this
# script or from the sync), so the standby answers correctly before the first
# push and a later run of this script never undoes one. The standby owns its
# blocklists, query log and statistics, and every run sets those.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

for var in STANDBY_LAN_IP PI_LAN_IP DOMAIN; do
  [[ -n "${!var:-}" ]] || { echo "${var} is unset in .env." >&2; exit 1; }
done
LISTS="${ROOT}/config/static/adguard/filters.tsv"
[[ -f "${LISTS}" ]] || { echo "Missing ${LISTS}" >&2; exit 1; }

# No prompt: the account made here is the one the gateway's .env must name, so
# it has to be written down before it exists.
if [[ -z "${ADGUARD_USER:-}" || -z "${ADGUARD_PASSWORD:-}" ]]; then
  cat >&2 <<'ERR'
ADGUARD_USER and ADGUARD_PASSWORD must both be set in .env. They become this
standby's AdGuard account, and the gateway's .env needs the same pair as
STANDBY_ADGUARD_USER and STANDBY_ADGUARD_PASSWORD for its sync.
ERR
  exit 1
fi

# Everything below talks to AdGuard from Python. The credentials reach it
# through the environment load_env exported, never through argv.
AGH_URL="http://${STANDBY_LAN_IP}:3000" LISTS="${LISTS}" python3 - <<'SETUPPY'
import base64, json, os, sys, time, urllib.error, urllib.request

base = os.environ["AGH_URL"]
user, password = os.environ["ADGUARD_USER"], os.environ["ADGUARD_PASSWORD"]
domain = os.environ["DOMAIN"].rstrip(".")
pi = os.environ["PI_LAN_IP"]
rewrite = "*." + domain
probes = ["vrrp-probe." + domain, "alive.gw-health"]
# The gateway's values for what its sync mirrors: Unbound by address, because
# AdGuard resolves an upstream hostname through Quad9, never Docker's DNS; rate
# limiting per client, where AdGuard's default /24 puts the whole LAN in one
# bucket; no minimum TTL and no optimistic cache, so nothing answers for an
# Unbound that has died - alive.gw-health's TTL of 0 stays 0.
MIRRORED = {"upstream_dns": ["172.28.1.53:53"], "ratelimit_subnet_len_ipv4": 32,
            "cache_ttl_min": 0, "cache_optimistic": False}
# The default list the wizard enables: about 183,000 rules the budget has no
# room for beside filters.tsv.
FILTER_1 = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt"
# Six hours of query log keeps a takeover's queries inspectable without a
# 90-day file on the SD card; statistics keep AdGuard's own 24 hours.
OWNED = {"querylog": {"enabled": True, "anonymize_client_ip": False, "interval": 6 * 3600 * 1000},
         "stats": {"enabled": True, "interval": 24 * 3600 * 1000}}

failures = []


def ok(msg):
    print("OK    " + msg)


def note(msg):
    print("note  " + msg)


def fail(msg):
    print("FAIL  " + msg)
    failures.append(msg)


def die(msg):
    print("FAIL  " + msg)
    sys.exit(1)


problems = []
if len(password) < 8:
    problems.append("ADGUARD_PASSWORD has %d characters; AdGuard refuses fewer than 8" % len(password))
for name, value in (("ADGUARD_USER", user), ("ADGUARD_PASSWORD", password)):
    if "$" in value:
        problems.append("%s contains '$': the gateway passes it through Compose, which would "
                        "interpolate it, so its sync would log in with something else" % name)
if ":" in user:
    problems.append("ADGUARD_USER contains ':', which HTTP Basic authentication cannot carry")
if problems:
    for p in problems:
        print("FAIL  " + p)
    sys.exit(1)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    # A redirect is an answer in itself here: AdGuard sends every other path to
    # install.html during first run, and to the login page after it.
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect)
auth = "Basic " + base64.b64encode(("%s:%s" % (user, password)).encode()).decode()


def request(method, path, body=None, authed=True, timeout=30):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, method=method)
    if authed:
        req.add_header("Authorization", auth)
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with opener.open(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()


def text(raw):
    return raw.decode(errors="replace").strip()[:300]


def call(method, path, body=None, timeout=30):
    try:
        status, raw = request(method, path, body, timeout=timeout)
    except (urllib.error.URLError, OSError) as exc:
        die("%s %s: %s" % (method, path, getattr(exc, "reason", exc)))
    if status in (401, 403, 429):
        die("%s %s: HTTP %d - AdGuard refused ADGUARD_USER/ADGUARD_PASSWORD. After five failed "
            "logins it blocks the source for 15 minutes, so fix .env before retrying" % (method, path, status))
    if status != 200:
        die("%s %s: HTTP %d %s" % (method, path, status, text(raw)))
    if method != "GET":
        return raw
    try:
        return json.loads(raw)
    except ValueError:
        die("GET %s did not return JSON: %s" % (path, text(raw)))


def wizard_open():
    """True while AdGuard is in first run: only then is this path served, with a 200."""
    status, raw = request("GET", "/control/install/get_addresses", authed=False, timeout=10)
    if status != 200:
        return False
    try:
        return "interfaces" in json.loads(raw)
    except (ValueError, TypeError):
        die("%s:3000 answered 200 to the wizard probe, but not as AdGuard: %s" % (base, text(raw)))


# --- the wizard ----------------------------------------------------------------
# docker compose up returns before AdGuard listens.
deadline = time.monotonic() + 90
while True:
    try:
        first_run = wizard_open()
        break
    except (urllib.error.URLError, OSError) as exc:
        if time.monotonic() > deadline:
            die("AdGuard does not answer at %s (%s) - is the stack up? docker compose ps"
                % (base, getattr(exc, "reason", exc)))
        time.sleep(3)

if first_run:
    # 0.0.0.0 inside the container: the host addresses exist only in the host's
    # namespace, and which of them AdGuard is reachable on is compose.yaml's
    # ports, not this. 3000 is the port the wizard already serves, so AdGuard
    # does not restart its web server on one that is not published.
    body = {"web": {"ip": "0.0.0.0", "port": 3000}, "dns": {"ip": "0.0.0.0", "port": 53},
            "username": user, "password": password, "language": "en"}
    status, raw = request("POST", "/control/install/configure", body, authed=False, timeout=60)
    if status == 200 and text(raw) == "OK":
        ok("setup wizard completed: account %s created" % user)
    elif status == 403:
        # Most likely the stack started before the firewall, so the fresh start
        # has to come after it, or the same window opens again.
        die("the wizard closed before this script completed it - something else claimed this "
            "AdGuard. Check docker logs sb-adguardhome; to start again: docker compose down; "
            "remove and recreate the sb_adguard_conf and sb_adguard_work volumes (docker volume "
            "rm, then docker volume create); load the firewall first (make firewall), then "
            "./scripts/setup.sh --from stack")
    elif status == 422:
        die("AdGuard refused ADGUARD_PASSWORD as too weak: %s" % text(raw))
    elif status == 400:
        die("AdGuard rejected the wizard request, or could not bind 53 or 3000 inside its "
            "container: %s" % text(raw))
    elif status == 500:
        die("AdGuard could not start its DNS server or write its configuration: %s" % text(raw))
    else:
        die("POST /control/install/configure: HTTP %d %s" % (status, text(raw)))
else:
    note("setup wizard already completed; logging in")

version = call("GET", "/control/status").get("version")
ok("AdGuard %s accepts ADGUARD_USER" % version)

# --- what the gateway owns: seeded once, then left to its sync -------------------
rewrites = call("GET", "/control/rewrite/list") or []
ours = [r for r in rewrites if str(r.get("domain", "")).lower().rstrip(".") == rewrite.lower()]
dns = call("GET", "/control/dns_info")
if first_run or not ours:
    change = {k: v for k, v in MIRRORED.items() if dns.get(k) != v}
    if change:
        call("POST", "/control/dns_config", change)
        dns = call("GET", "/control/dns_info")
    for key, want in MIRRORED.items():
        if dns.get(key) == want:
            ok("%s is %s, as on the gateway" % (key, json.dumps(want)))
        else:
            fail("%s is %s after setting it to %s" % (key, json.dumps(dns.get(key)), json.dumps(want)))
    if (call("GET", "/control/rewrite/settings") or {}).get("enabled") is not True:
        call("PUT", "/control/rewrite/settings/update", {"enabled": True})
    if not ours:
        call("POST", "/control/rewrite/add", {"domain": rewrite, "answer": pi, "enabled": True})
        ours = [r for r in call("GET", "/control/rewrite/list") or []
                if str(r.get("domain", "")).lower().rstrip(".") == rewrite.lower()]
else:
    # The gateway's now. A difference here is its sync's to correct, or the
    # gateway's to fix; changing it here would only be pushed over.
    for key, want in MIRRORED.items():
        if dns.get(key) != want:
            note("%s is %s, not %s - mirrored from the gateway; change it there"
                 % (key, json.dumps(dns.get(key)), json.dumps(want)))

# Without these three the standby answers every internal name with a public
# address, whoever owns them.
wrong = [r for r in ours if r.get("answer") != pi or r.get("enabled") is False]
if ours and not wrong:
    ok("%s rewrites to %s" % (rewrite, pi))
elif not ours:
    fail("there is no %s rewrite after adding it" % rewrite)
else:
    fail("%s is rewritten to %s, not %s alone and enabled - the gateway owns rewrites: fix it "
         "there and its sync corrects this one" % (rewrite, ", ".join(
             "%s%s" % (r.get("answer"), "" if r.get("enabled") is not False else " (disabled)")
             for r in ours), pi))
if (call("GET", "/control/rewrite/settings") or {}).get("enabled") is True:
    ok("rewrites are enabled")
else:
    fail("rewrites are disabled; the gateway's sync mirrors this switch, so enable it there")
filtering = call("GET", "/control/filtering/status")
if filtering.get("enabled") is True:
    ok("filtering is enabled")
else:
    fail("filtering is disabled, which also switches rewrites off; the gateway's sync mirrors "
         "this switch, so enable it there")

# --- what the standby owns: set on every run ------------------------------------
# Read, merge, write back whole: the PUT replaces the configuration, so names
# the operator added to the ignore lists survive and only the probes are added.
for kind, want in OWNED.items():
    label = "query log" if kind == "querylog" else "statistics"
    current = call("GET", "/control/%s/config" % kind)
    ignored = list(current.get("ignored") or [])
    have = {n.lower() for n in ignored}
    ignored += [n for n in probes if n.lower() not in have]
    body = dict(current)
    body.update(want)
    body.update(ignored=ignored, ignored_enabled=True)
    if body != current:
        call("PUT", "/control/%s/config/update" % kind, body)
    after = call("GET", "/control/%s/config" % kind)
    kept = {n.lower() for n in after.get("ignored") or []}
    off = [k for k, v in want.items() if after.get(k) != v]
    lost = [n for n in probes if n.lower() not in kept]
    if off or lost or after.get("ignored_enabled") is not True:
        fail("%s: AdGuard accepted the update but holds %s" % (label, json.dumps(after, sort_keys=True)))
    else:
        ok("%s: %d h retention, ignoring %s" % (label, want["interval"] // 3600000, ", ".join(probes)))

for f in filtering.get("filters") or []:
    if f.get("url") == FILTER_1 and f.get("enabled"):
        # Each filter write rebuilds every engine; this one shrinks them.
        call("POST", "/control/filtering/set_url",
             {"url": FILTER_1, "whitelist": False,
              "data": {"name": f.get("name") or "AdGuard DNS filter", "url": FILTER_1, "enabled": False}},
             timeout=180)

present = {f.get("url", "") for key in ("filters", "whitelist_filters")
           for f in filtering.get(key) or []}
added = kept_lists = 0
with open(os.environ["LISTS"], encoding="utf-8") as fh:
    for line in fh:
        line = line.rstrip("\n")
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        name, sep, url = line.partition("\t")
        name, url = name.strip(), url.strip()
        if not sep or not url:
            fail("filters.tsv: malformed line: %s" % line)
            continue
        if url in present:
            print("  present  %s" % name)
            kept_lists += 1
            continue
        # AdGuard downloads the list before it answers, so this can take a while.
        try:
            status, raw = request("POST", "/control/filtering/add_url",
                                  {"name": name, "url": url, "whitelist": False}, timeout=180)
        except (urllib.error.URLError, OSError) as exc:
            status, raw = 0, str(getattr(exc, "reason", exc)).encode()
        if status == 200:
            print("  added    %s" % name)
            added += 1
        else:
            fail("could not add %s: HTTP %d %s" % (name, status, text(raw)))

filtering = call("GET", "/control/filtering/status")
if any(f.get("url") == FILTER_1 and f.get("enabled") for f in filtering.get("filters") or []):
    fail("the default AdGuard DNS filter is still enabled")
else:
    ok("the default AdGuard DNS filter is off")
rules = sum(int(f.get("rules_count") or 0) for f in filtering.get("filters") or [] if f.get("enabled"))
ok("blocklists: %d added, %d already present, %d rules enabled now "
   "(make smoke fails above 320000)" % (added, kept_lists, rules))

# --- the wizard must be closed, whatever happened above ----------------------------
try:
    still_open = wizard_open()
except (urllib.error.URLError, OSError) as exc:
    die("could not re-check the setup wizard: %s" % getattr(exc, "reason", exc))
if still_open:
    fail("GET /control/install/get_addresses still answers 200: the unauthenticated wizard is open")
else:
    ok("the setup wizard is closed")

if failures:
    print("\n%d problem(s) above; AdGuard is not ready to stand in for the gateway." % len(failures))
    sys.exit(1)
print("\nThe standby's AdGuard is ready. On the gateway, set STANDBY_ADGUARD_USER and\n"
      "STANDBY_ADGUARD_PASSWORD to this .env's ADGUARD_USER and ADGUARD_PASSWORD, then run\n"
      "make schedule there to install the sync, and make standby-sync for the first push.")
SETUPPY
