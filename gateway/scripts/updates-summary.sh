#!/usr/bin/env bash
# The admin dashboard's Updates group: which pins have a newer release at least
# three days old, in this checkout and in the VMs' checkouts beside it, written
# as one file that Homepage serves itself and its customapi widgets read
# (config/templates/homepage/services.yaml.tmpl). Run every six hours by
# gateway-updates-summary.timer (scripts/schedule.sh).
#
# Each directory's own check-tags.sh decides, as check-tags.sh --json
# --min-age 3, so each keeps its own holds. A release counts from its
# registry's date: one younger than three days is left off the dashboard until
# it is that old, which a release withdrawn or replaced in its first days never
# is, and one that cannot be dated is listed as not checked, never as an update.
# make check-tags still shows every release at once. Of the one document each
# prints, this reads min_age_days, which must be the three asked for, and each
# pin's name, status (update, waiting, current, held, rebuilt or unverified),
# pin, candidate and major. A pin rebuilt under its tag, its tag naming another
# image than its digest, is no release: it is counted in one row of its own,
# for the weekly digest refresh to take, and in no figure.
#
# Each check runs as the user who owns its checkout, the code being theirs, with
# no supplementary group, so not Docker's, and none of this environment: what
# it reads from the registries is parsed with no more than that user's rights,
# and root alone writes what it reports.
#
#   updates-summary.sh          write the summary from the registries as they are now
#   updates-summary.sh --seed   write a placeholder where there is no summary
#                               yet. Homepage serves only the files its public
#                               directory held when it started, and answers
#                               404 for one written later, so host-prep.sh
#                               makes sure the file is there first
#
# A VM whose address .env leaves empty is not set up yet (docs/08-proxmox.md
# §13): its directory is not checked and its pins are in no figure, so the
# totals are this Pi's and the VMs' it fronts. A checkout that is missing, or
# whose check fails, shows as not checked, with why, and the rest are written
# all the same. The file is replaced by a rename,
# never rewritten in place, so Homepage serves either the old summary or the
# new one, never half of one.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root

MODE=summary
case "${1:-}" in
  "") ;;
  --seed) MODE=seed ;;
  *) echo "Usage: $0 [--seed]" >&2; exit 1 ;;
esac

MIN_AGE=3
VOLUME=gw_dashboard_updates
OUT="$(volume_path "${VOLUME}" 2>/dev/null)" ||
  { echo "Volume ${VOLUME} does not exist — run scripts/host-prep.sh first." >&2; exit 1; }
FILE="${OUT}/updates.json"
# Homepage reads the directory as nobody.
chmod 0755 "${OUT}"

SUMMARY_PY="$(cat <<'PY'
import datetime, json, os, sys

mode, path, min_age = sys.argv[1], sys.argv[2], int(sys.argv[3])
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
DASH = "\u2013"
HOSTS = ("gateway", "media", "apps", "personal")
# Rows a tile shows, five to a row at 1280 pixels: past it, the last says how
# many more make check-tags lists.
ROWS, WIDTH = 6, 30


def iso(t):
    return t.isoformat().replace("+00:00", "Z")


def shown(pin, cand):
    """The candidate without a suffix it shares with the pin, such as
    -slim-rootless or -alpine, which the update leaves as it is."""
    same = 0
    while same < min(len(pin), len(cand)) and pin[-1 - same] == cand[-1 - same]:
        same += 1
    tail = cand[len(cand) - same:]
    cut = tail.find("-")
    if cut >= 0 and len(tail) - cut > 1 and not any(c.isdigit() for c in tail[cut:]):
        return cand[:len(cand) - len(tail) + cut]
    return cand


def row(name, label, mark=""):
    """A row cut with its label to one line of a tile, keeping its mark."""
    room = WIDTH - len(label) - len(mark)
    if len(name) > room:
        name = name[:max(room - 1, 4)].rstrip() + "\u2026"
    return {"name": name + mark, "label": label}


def read(host, work):
    """The pins one check reported, or why there are none, short for its tile
    and in full for the journal."""
    def text(suffix):
        try:
            return open(os.path.join(work, host + suffix), encoding="utf-8", errors="replace").read().strip()
        except OSError:
            return ""
    if text(".why"):
        return None, text(".why"), text(".why")
    rc, out = text(".rc"), text(".json")
    if rc == "124":
        return None, "timed out", "check-tags.sh ran past ten minutes"
    try:
        doc = json.loads(out)
        pins = doc["pins"]
        if not isinstance(pins, list):
            raise ValueError
    except (ValueError, KeyError, TypeError):
        if out and not out.startswith("{"):
            return None, "no --json option", "its check-tags.sh printed text: it predates --json"
        err = (text(".err").splitlines() or ["exit status " + (rc or "unknown")])[-1]
        return None, "check failed", "check-tags.sh failed: " + err[:200]
    if doc.get("min_age_days") != min_age:
        return None, "no --min-age option", "its check-tags.sh reports min_age_days %r" % doc.get("min_age_days")
    return [p for p in pins if isinstance(p, dict)], "", ""


if mode == "seed":
    doc = {"generated": iso(now), "available": DASH, "major": DASH, "unchecked": DASH}
    doc.update({h: [{"name": "Not checked yet", "label": ""}] for h in HOSTS})
else:
    work, fronted = sys.argv[4], set(sys.argv[5].split())
    doc = {"generated": iso(now)}
    available = major = unchecked = waiting = 0
    for host in HOSTS:
        if host not in fronted:
            doc[host] = [row("No VM yet", "not set")]
            continue
        pins, why, detail = read(host, work)
        if pins is None:
            unchecked += 1
            doc[host] = [row("Not checked", why)]
            print("%s: not checked, %s" % (host, detail), file=sys.stderr)
            continue
        rows, later, rebuilt = [], [], 0
        for p in pins:
            name, status = str(p.get("name") or "unnamed"), p.get("status")
            if status == "update":
                available += 1
                major += bool(p.get("major"))
                label = shown(str(p.get("pin") or ""), str(p.get("candidate") or "?"))
                rows.append(row(name, label, " (major)" if p.get("major") else ""))
            elif status == "unverified":
                unchecked += 1
                later.append(row(name, "not checked"))
            elif status == "waiting":
                waiting += 1
            elif status == "rebuilt":
                rebuilt += 1
        if rebuilt:
            later.append(row("Rebuilt under their tags" if rebuilt > 1 else "Rebuilt under its tag",
                             "%d pin%s" % (rebuilt, "s" if rebuilt > 1 else "")))
        rows += later
        if len(rows) > ROWS:
            rows = rows[:ROWS - 1] + [row("and %d more" % (len(rows) - ROWS + 1), "make check-tags")]
        doc[host] = rows or [row("Up to date", "%d pins" % len(pins))]
    doc.update({"available": "{:,}".format(available), "major": "{:,}".format(major),
                "unchecked": "{:,}".format(unchecked)})
    print("%d update(s), %d of them major; %d newer release(s) under %d days, not shown; %d not checked"
          % (available, major, waiting, min_age, unchecked))

tmp = os.path.join(os.path.dirname(path), ".updates.json.tmp")
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(doc, f, ensure_ascii=False, indent=1)
    f.write("\n")
os.chmod(tmp, 0o644)
os.replace(tmp, path)
PY
)"

if [[ "${MODE}" == seed ]]; then
  [[ -s "${FILE}" ]] || python3 -I -c "${SUMMARY_PY}" seed "${FILE}" "${MIN_AGE}"
  exit 0
fi

command -v setpriv >/dev/null ||
  { echo "setpriv is required, from util-linux: apt install util-linux" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

# One check, as the checkout's owner. Bounded, as everything a timer runs here
# is, and fed no terminal. The redirections are opened here, as root, so the
# check writes nowhere of its own choosing.
check() {
  local host="$1" repo="$2" owner rc
  if [[ ! -x "${repo}/scripts/check-tags.sh" ]]; then
    echo "no checkout" >"${work}/${host}.why"
    return 0
  fi
  owner="$(stat -c '%u:%g' "${repo}")"
  timeout 600 setpriv --reuid="${owner%:*}" --regid="${owner#*:}" --clear-groups --no-new-privs \
    env -i PATH=/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 HOME=/nonexistent \
    "${repo}/scripts/check-tags.sh" --json --min-age "${MIN_AGE}" \
    </dev/null >"${work}/${host}.json" 2>"${work}/${host}.err" && rc=0 || rc=$?
  echo "${rc}" >"${work}/${host}.rc"
}

# The VMs' directories where make validate looks for them: beside this one, or
# where MEDIA_REPO, APPS_REPO and PERSONAL_REPO say, which schedule.sh carries
# into the unit from .env. Each only while .env gives its VM an address, read
# here as that one value: nothing else in .env reaches this script or the
# checks. Those it runs run at once.
env_value() { sed -n "s/^${1}=//p" "${ROOT}/.env" 2>/dev/null | tail -n 1; }
fronted="gateway"
check gateway "${ROOT}" &
for vm in media apps personal; do
  [[ -n "$(env_value "VM_${vm^^}_HOST")" ]] || continue
  fronted+=" ${vm}"
  repo_var="${vm^^}_REPO"
  check "${vm}" "${!repo_var:-${ROOT}/../${vm}}" &
done
wait

python3 -I -c "${SUMMARY_PY}" summary "${FILE}" "${MIN_AGE}" "${work}" "${fronted}"
