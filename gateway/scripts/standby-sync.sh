#!/usr/bin/env bash
# Mirrors this Pi's AdGuard settings to the standby's, and decides whether that
# worked. gateway-standby-sync.service runs it every 15 minutes (schedule.sh).
#
#   ./scripts/standby-sync.sh                    one guarded, verified push
#   FORCE=1 ./scripts/standby-sync.sh            push over changes made on the standby, accept its blocklists
#   ./scripts/standby-sync.sh --check-log FILE   apply only the tool-log rules to FILE
#
# adguardhome-sync does the pushing, and exits 0 whatever happened: an origin
# it could not log in to, a standby that was off, an action abandoned half way.
# So its exit status decides nothing here. The push is held while this Pi looks
# wrong, refused while the standby carries changes the push would erase or
# blocklists that changed since the last push, judged by the tool's own log,
# and then checked by reading both AdGuards back section by section. Each of
# those fails the unit, which is what OnFailure= reports.
#
# This Pi owns what is mirrored; the standby owns its blocklists, query log and
# statistics. Edit the Pi, never the standby (docs/07-standby.md).
#
# The standby is reached over HTTPS on 3443 only, trusting STANDBY_ADGUARD_CERT,
# the certificate its adguard-setup.sh made, and nothing else: here and in the
# tool's container alike. A certificate that does not verify fails the run;
# nothing falls back to plain HTTP.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

STATE_DIR=/var/lib/gateway-standby-sync
SNAPSHOT="${STATE_DIR}/last.json"
HEALTH="${ROOT}/config/static/keepalived/dns-health.sh"

ok()   { printf 'OK    %s\n' "$1"; }
note() { printf 'note  %s\n' "$1"; }
die()  { printf 'FAIL  %s\n' "$1" >&2; exit 1; }

# All API work and every comparison, in one place. Credentials reach it through
# the environment load_env exported, never through argv.
syncpy() {
  python3 - "$@" <<'SYNCPY'
import base64, json, os, ssl, sys, urllib.error, urllib.request

SIDES = {
    "origin": ("SYNC_ORIGIN_URL", "ADGUARD_USER", "ADGUARD_PASSWORD", "this Pi"),
    "replica": ("SYNC_REPLICA_URL", "STANDBY_ADGUARD_USER", "STANDBY_ADGUARD_PASSWORD", "the standby"),
}
# The DNS server settings adguardhome-sync pushes whole, narrowed to the ones
# that change what a client is answered.
DNS_FIELDS = ("upstream_dns", "upstream_mode", "bootstrap_dns", "ratelimit",
              "ratelimit_subnet_len_ipv4", "cache_size", "cache_ttl_min",
              "cache_ttl_max", "cache_optimistic", "blocking_mode", "dnssec_enabled",
              "protection_enabled", "edns_cs_enabled")
BAD_LEVELS = ("ERROR", "DPANIC", "PANIC", "FATAL")


def check_log(path):
    problems, done = [], False
    with open(path, errors="replace") as fh:
        for raw in fh:
            line = raw.strip()
            if "Versions do not match" in line:
                problems.append("AdGuard versions differ between this Pi and the standby")
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            if not isinstance(entry, dict):
                continue
            level = str(entry.get("level", "")).upper()
            msg = str(entry.get("msg", ""))
            if level in BAD_LEVELS:
                detail = entry.get("error")
                problems.append("%s logged: %s%s" % (level, msg, " (%s)" % detail if detail else ""))
            elif level == "INFO" and msg == "Sync done":
                done = True
    if not done:
        problems.append("no 'Sync done' at INFO: the tool never finished a clean pass")
    for p in problems:
        print("FAIL  " + p, file=sys.stderr)
    if problems:
        return 1
    print("OK    the tool's log shows a clean pass")
    return 0


def fetch(side):
    url_var, user_var, pw_var, label = SIDES[side]
    base = os.environ[url_var].rstrip("/") + "/control"
    auth = "Basic " + base64.b64encode(
        ("%s:%s" % (os.environ[user_var], os.environ[pw_var])).encode()).decode()
    handlers = [urllib.request.ProxyHandler({})]
    if side == "replica":
        if not base.startswith("https://"):
            sys.exit("%s: %s is not https - its password never travels in plain HTTP" % (label, base))
        try:
            pinned = ssl.create_default_context(cafile=os.environ["STANDBY_ADGUARD_CERT"])
        except (OSError, ssl.SSLError) as exc:
            sys.exit("%s: cannot load STANDBY_ADGUARD_CERT: %s" % (label, exc))
        handlers.append(urllib.request.HTTPSHandler(context=pinned))
    opener = urllib.request.build_opener(*handlers)

    def get(path):
        req = urllib.request.Request(base + path)
        req.add_header("Authorization", auth)
        try:
            with opener.open(req, timeout=15) as resp:
                raw = resp.read()
        except urllib.error.HTTPError as exc:
            hint = ""
            if exc.code in (401, 403):
                hint = " - %s rejected %s/%s" % (label, user_var, pw_var)
            sys.exit("%s: GET %s: HTTP %d%s" % (label, path, exc.code, hint))
        except (urllib.error.URLError, OSError) as exc:
            sys.exit("%s: GET %s: %s" % (label, path, getattr(exc, "reason", exc)))
        try:
            return json.loads(raw)
        except ValueError:
            sys.exit("%s: GET %s did not return JSON - is its setup wizard done?" % (label, path))

    status = get("/status") or {}
    rewrites = get("/rewrite/list") or []
    rewrite_settings = get("/rewrite/settings") or {}
    filtering = get("/filtering/status") or {}
    clients = (get("/clients") or {}).get("clients") or []
    blocked = get("/blocked_services/get") or {}
    access = get("/access/list") or {}
    dns = get("/dns_info") or {}

    # Sorted wherever AdGuard's order carries no meaning, so a snapshot compares
    # equal to itself across runs. A rewrite with no enabled field predates
    # v0.107.68 and is enabled.
    snap = {
        "version": status.get("version"),
        "sections": {
            "rewrites": sorted([r.get("domain", ""), r.get("answer", ""),
                                r.get("enabled", True) is not False] for r in rewrites),
            "rewrite_settings": {"enabled": rewrite_settings.get("enabled")},
            "user_rules": [r for r in filtering.get("user_rules") or [] if r.strip()],
            "whitelist_filters": sorted([f.get("url", ""), bool(f.get("enabled"))]
                                        for f in filtering.get("whitelist_filters") or []),
            "filtering": {"enabled": filtering.get("enabled"),
                          "interval": filtering.get("interval")},
            "clients": sorted([c.get("name", ""), sorted(c.get("ids") or [])] for c in clients),
            "blocked_services": sorted(blocked.get("ids") or []),
            "access_lists": {k: sorted(access.get(k) or [])
                             for k in ("allowed_clients", "disallowed_clients", "blocked_hosts")},
            "dns_info": {k: dns.get(k) for k in DNS_FIELDS},
        },
    }
    # The standby's own blocklists, which the push never touches. Outside
    # "sections", so they are never held against this Pi's; recorded so that
    # one added with the standby's password is seen at the next run.
    if side == "replica":
        snap["standby_lists"] = sorted([f.get("url", ""), bool(f.get("enabled"))]
                                       for f in filtering.get("filters") or [])
    return snap


def load(path):
    try:
        with open(path) as fh:
            snap = json.load(fh)
        snap["sections"]
        return snap
    except (OSError, ValueError, KeyError, TypeError) as exc:
        sys.exit("cannot read %s (%s)" % (path, exc))


def show(value):
    return json.dumps(value, sort_keys=True)


def describe(name, a, b, la, lb):
    if isinstance(a, dict) and isinstance(b, dict):
        return ["%s.%s: %s %s, %s %s" % (name, k, la, show(a.get(k)), lb, show(b.get(k)))
                for k in sorted(set(a) | set(b)) if a.get(k) != b.get(k)]
    if isinstance(a, list) and isinstance(b, list):
        ka, kb = [show(x) for x in a], [show(x) for x in b]
        out = []
        for side, mine, theirs in ((la, ka, kb), (lb, kb, ka)):
            only = [x for x in mine if x not in theirs]
            if only:
                more = " (+%d more)" % (len(only) - 5) if len(only) > 5 else ""
                out.append("%s: only on %s: %s%s" % (name, side, ", ".join(only[:5]), more))
        return out or ["%s: the same entries in a different order" % name]
    return ["%s: %s %s, %s %s" % (name, la, show(a), lb, show(b))]


def rewrite_guard(path):
    snap = load(path)
    want = "*." + os.environ["DOMAIN"].lower().rstrip(".")
    answer = os.environ["PI_LAN_IP"]
    for domain, ans, enabled in snap["sections"]["rewrites"]:
        if domain.lower().rstrip(".") == want and ans == answer and enabled:
            print("OK    this Pi rewrites %s to %s" % (want, answer))
            return 0
    print("FAIL  this Pi has no enabled rewrite %s -> %s; pushing would delete the "
          "standby's, and neither node would answer internal names" % (want, answer),
          file=sys.stderr)
    return 1


# AdGuard's own install default for the access lists at v1.0.0, as at
# v0.107.80 - it refuses these three server-identity queries - observed on a
# fresh instance (internal/dnsforward/dnsforward.go L64). Anything
# else there was put there by someone.
FRESH_ACCESS = {"allowed_clients": [], "disallowed_clients": [],
                "blocked_hosts": sorted(["version.bind", "id.server", "hostname.bind"])}


def seeded(snap):
    # Exactly what adguard-setup.sh leaves on a fresh install: the wildcard
    # rewrite, no rules, allowlists, clients or services, and AdGuard's default
    # access lists.
    s = snap["sections"]
    want = ["*." + os.environ["DOMAIN"].lower().rstrip("."), os.environ["PI_LAN_IP"], True]
    rewrites = [[str(d).lower().rstrip("."), a, e] for d, a, e in s.get("rewrites") or []]
    access = {k: sorted(v or []) for k, v in (s.get("access_lists") or {}).items()}
    return (rewrites == [want] and not s.get("user_rules") and not s.get("whitelist_filters")
            and not s.get("clients") and not s.get("blocked_services")
            and access == FRESH_ACCESS)


def diverged(last_path, standby_path, pi_path):
    last, standby, pi = load(last_path), load(standby_path), load(pi_path)
    lines = []
    for name, now in sorted(standby["sections"].items()):
        before = last["sections"].get(name)
        # A change the push would not erase is no reason to refuse: the standby
        # already holds exactly what this Pi is about to send.
        if now != before and now != pi["sections"].get(name):
            lines += describe(name, now, before, "the standby now", "the last push")
    # Down to the seeds when the last push left more: rebuilt, or its volume
    # reset, so the record describes the old standby and the new one has no
    # mirrored settings of its own to protect. Losing only part is refused.
    if lines and seeded(standby) and not seeded(last):
        print("note  the standby holds only adguard-setup.sh's seeds and the last push left more: "
              "it looks freshly built, with no mirrored settings of its own to protect")
        lines = []
    # Never pushed, so there is no Pi side to weigh: any change since the last
    # push is refused until FORCE=1 records it, fresh-looking standby or not.
    before_lists = last.get("standby_lists")
    if before_lists is None:
        print("note  the last push recorded none of the standby's blocklists; they are "
              "compared from this push on")
    elif standby.get("standby_lists") != before_lists:
        lines += describe("blocklists", standby.get("standby_lists") or [], before_lists,
                          "the standby now", "the last push")
    for line in lines:
        print("diff  " + line, file=sys.stderr)
    return 1 if lines else 0


def compare(pi_path, standby_path):
    pi, standby = load(pi_path), load(standby_path)
    lines = []
    if pi.get("version") != standby.get("version"):
        lines.append("AdGuard version: this Pi %s, the standby %s"
                     % (pi.get("version"), standby.get("version")))
    for name in sorted(set(pi["sections"]) | set(standby["sections"])):
        a, b = pi["sections"].get(name), standby["sections"].get(name)
        if a != b:
            lines += describe(name, a, b, "this Pi", "the standby")
    for line in lines:
        print("FAIL  " + line, file=sys.stderr)
    if lines:
        return 1
    print("OK    the standby matches this Pi in every mirrored section, on %s" % pi.get("version"))
    return 0


def save(src, dest):
    snap = load(src)
    tmp = dest + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as fh:
        json.dump(snap, fh, sort_keys=True, indent=1)
        fh.flush()
        os.fsync(fh.fileno())
    os.chmod(tmp, 0o600)
    os.replace(tmp, dest)
    return 0


def main(argv):
    cmd, args = argv[0], argv[1:]
    if cmd == "check-log":
        return check_log(args[0])
    if cmd == "snapshot":
        snap = fetch(args[0])
        with open(args[1], "w") as fh:
            json.dump(snap, fh, sort_keys=True)
        return 0
    if cmd == "rewrite-guard":
        return rewrite_guard(args[0])
    if cmd == "diverged":
        return diverged(*args[:3])
    if cmd == "compare":
        return compare(*args[:2])
    if cmd == "save":
        return save(*args[:2])
    sys.exit("unknown command %s" % cmd)


sys.exit(main(sys.argv[1:]))
SYNCPY
}

# The log rules alone, with no .env, no root and no network, so validate.sh can
# prove on canned logs that each of them fails.
if [[ "${1:-}" == --check-log ]]; then
  [[ -n "${2:-}" && -r "${2:-}" ]] ||
    { echo "usage: standby-sync.sh --check-log FILE" >&2; exit 2; }
  if syncpy check-log "$2"; then exit 0; else exit 1; fi
fi
[[ $# -eq 0 ]] || { sed -n '2,8p' "$0" | sed 's/^# \?//' >&2; exit 2; }

require_root
load_env "${ROOT}/.env"

[[ -n "${STANDBY_LAN_IP:-}" ]] ||
  die "failover is off (STANDBY_LAN_IP is empty in .env), so there is no standby to push to"
for var in ADGUARD_USER ADGUARD_PASSWORD STANDBY_ADGUARD_USER STANDBY_ADGUARD_PASSWORD; do
  [[ -n "${!var:-}" ]] ||
    die "${var} is unset in .env; the sync needs both AdGuard accounts (schedule.sh installs it only then)"
done
# validate.sh refuses both of these too, but the timer never runs validate. The
# standby holds its own password, and this Pi's must never be on it.
[[ "${STANDBY_ADGUARD_PASSWORD}" != "${ADGUARD_PASSWORD}" ]] ||
  die "STANDBY_ADGUARD_PASSWORD equals ADGUARD_PASSWORD; the standby would hold this Pi's admin password"
[[ -n "${STANDBY_ADGUARD_CERT:-}" && -r "${STANDBY_ADGUARD_CERT}" ]] ||
  die "STANDBY_ADGUARD_CERT is unset or unreadable; the standby is reached only over HTTPS, trusting its own certificate (docs/07-standby.md §8)"
for var in STANDBY_LAN_IP PI_LAN_IP DOMAIN; do
  [[ -n "${!var:-}" ]] || die "${var} is unset in .env"
done
for tool in docker python3 dig flock; do
  command -v "${tool}" >/dev/null 2>&1 ||
    die "${tool} is not installed, so the push cannot be judged (dig: apt install bind9-dnsutils)"
done

mkdir -p "${STATE_DIR}"
chmod 0700 "${STATE_DIR}"
# One push at a time: a manual FORCE=1 run and the timer's would otherwise race
# for the same container name and the same snapshot.
exec 9>"${STATE_DIR}/lock"
flock -n 9 || die "another standby sync is running"
# Only a holder of the lock can own a run container, so one that exists now was
# left by an interrupted run and would make --name refuse this one.
docker rm -f gw-adguardhome-sync >/dev/null 2>&1 || true

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

PROBE="vrrp-probe.${DOMAIN}"

# --- preflight: never push a configuration this Pi is not itself serving -----
sh "${HEALTH}" adguard "${PI_LAN_IP}" "${PROBE}" "${PI_LAN_IP}" ||
  die "push held: this Pi's AdGuard does not answer ${PROBE} with ${PI_LAN_IP}"
ok "this Pi's AdGuard answers ${PROBE} with ${PI_LAN_IP}"

# Straight to the container over gw_dns, so the check does not depend on
# Traefik, Authentik or the certificate.
agh_ip="$(docker inspect -f '{{(index .NetworkSettings.Networks "gw_dns").IPAddress}}' \
          gw-adguardhome 2>/dev/null)" || agh_ip=""
[[ -n "${agh_ip}" && "${agh_ip}" != "<no value>" ]] ||
  die "push held: gw-adguardhome has no address on gw_dns - is the stack up?"
export SYNC_ORIGIN_URL="http://${agh_ip}:3000"
export SYNC_REPLICA_URL="https://${STANDBY_LAN_IP}:3443"

syncpy snapshot origin "${WORK}/pi.json" || die "push held: cannot read this Pi's AdGuard"
# The tool deletes every standby rewrite this Pi lacks. Without the wildcard
# here, the next push takes the standby's split horizon with it.
syncpy rewrite-guard "${WORK}/pi.json" || die "push held"
syncpy snapshot replica "${WORK}/standby.json" ||
  die "cannot read the standby's AdGuard at ${SYNC_REPLICA_URL}"

# --- divergence: a change made on the standby is lost to the next push --------
if [[ -f "${SNAPSHOT}" ]]; then
  if syncpy diverged "${SNAPSHOT}" "${WORK}/standby.json" "${WORK}/pi.json"; then
    ok "the standby holds nothing the push would erase"
  elif [[ "${FORCE:-}" == 1 ]]; then
    note "FORCE=1: pushing over the standby's own changes listed above, and recording its blocklists as they are"
  else
    die "the standby was changed since the last push (above). Make a mirrored change on this Pi instead, or discard it with: make standby-sync FORCE=1. A blocklist change is never pushed over; once it is known to be yours, the same FORCE=1 records it. If the standby was rebuilt or its AdGuard volume was reset, this record describes the old one: its first push is make standby-sync FORCE=1"
  fi
else
  note "no earlier push recorded at ${SNAPSHOT}: nothing on the standby to protect yet"
fi

# --- the push ------------------------------------------------------------------
# A clean environment, like validate.sh's compose(): the credentials reach the
# container from .env through Compose's own interpolation, never from here.
# Under systemd there is no HOME, and the Docker CLI wants one.
echo "==> adguardhome-sync"
rc=0
(cd "${ROOT}" &&
  env -i PATH="${PATH}" HOME="${HOME:-/root}" docker compose --profile standby-sync \
    run --rm --no-deps -T --name gw-adguardhome-sync adguardhome-sync) 2>&1 |
  tee "${WORK}/sync.log" || rc=$?
log_rc=0
syncpy check-log "${WORK}/sync.log" || log_rc=1

# --- record: what this push left on the standby, before it is judged ------------
# The tool may have written some or all of the standby by the time a check
# below fails. A record left at the push before would then show the Pi's next
# change as an edit on the standby, refused until FORCE=1. Before the run, the
# guard accepted every section the standby held, or FORCE=1 overrode it, so
# what it holds now is this push's doing.
read_back=0
if syncpy snapshot replica "${WORK}/standby-after.json"; then
  read_back=1
  syncpy save "${WORK}/standby-after.json" "${SNAPSHOT}"
  ok "recorded what the push left on the standby in ${SNAPSHOT}"
else
  note "the standby could not be read back, so ${SNAPSHOT} still describes the push before this one"
fi

[[ ${rc} -eq 0 ]] || die "docker compose run exited ${rc}"
[[ ${log_rc} -eq 0 ]] || die "adguardhome-sync did not complete a clean pass"

# --- post-verify: read both back, whatever the tool said ------------------------
syncpy snapshot origin "${WORK}/pi-after.json" || die "cannot read this Pi's AdGuard after the push"
[[ ${read_back} -eq 1 ]] || die "cannot read the standby's AdGuard after the push"
syncpy compare "${WORK}/pi-after.json" "${WORK}/standby-after.json" ||
  die "the standby does not match this Pi after the push"

# A mirror that matches and no longer answers is still a failure: the push
# carries upstream, rewrites and filtering switches.
sh "${HEALTH}" adguard "${STANDBY_LAN_IP}" "${PROBE}" "${PI_LAN_IP}" ||
  die "after the push the standby does not answer ${PROBE} with ${PI_LAN_IP}"
ok "the standby answers ${PROBE} with ${PI_LAN_IP}"
sh "${HEALTH}" unbound "${STANDBY_LAN_IP}" ||
  die "after the push alive.gw-health through the standby does not answer 127.0.0.53"
ok "alive.gw-health through the standby answers 127.0.0.53"
