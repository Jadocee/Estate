#!/usr/bin/env bash
# The admin dashboard's Security group: what CrowdSec saw in the last day and
# what it decides now, written as one file that Homepage serves itself and its
# customapi widgets read (config/templates/homepage/services.yaml.tmpl). Run
# every two minutes by gateway-crowdsec-summary.timer (scripts/schedule.sh).
#
# Homepage holds no credential (AGENTS.md §5). Its own CrowdSec widget signs in
# to the LAPI as a machine, and a machine can add and delete decisions. Here
# cscli runs inside gw-crowdsec on the credentials CrowdSec already holds, and
# what leaves it is counts, scenarios and source addresses, none of them a key.
#
#   crowdsec-summary.sh          write the summary from CrowdSec as it is now
#   crowdsec-summary.sh --seed   write a placeholder where there is no summary
#                                yet. Homepage serves only the files its public
#                                directory held when it started, and answers
#                                404 for one written later, so host-prep.sh
#                                makes sure the file is there first
#
# The file is replaced by a rename, never rewritten in place, so Homepage
# serves either the old summary or the new one, never half of one. A run that
# cannot read CrowdSec leaves the old one, whose time on the dashboard then
# shows its age. It exits non-zero then, which only systemctl and the journal
# report: the dashboard is a view, and CrowdSec's own outage is the smoke
# test's and the heartbeat's to raise.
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

VOLUME=gw_dashboard_security
OUT="$(volume_path "${VOLUME}" 2>/dev/null)" ||
  { echo "Volume ${VOLUME} does not exist — run scripts/host-prep.sh first." >&2; exit 1; }
FILE="${OUT}/crowdsec.json"
# Homepage reads the directory as nobody.
chmod 0755 "${OUT}"

SUMMARY_PY="$(cat <<'PY'
import collections, datetime, json, os, sys

mode, path = sys.argv[1], sys.argv[2]
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
DASH = "\u2013"


def short(name):
    """A scenario as the dashboard shows it, without crowdsecurity/'s prefix."""
    name = str(name or "unnamed")
    return name.split("/", 1)[1] if name.startswith("crowdsecurity/") else name


def count(n):
    return "{:,}".format(n)


if mode == "seed":
    doc = {"generated": now.isoformat().replace("+00:00", "Z"), "detections": DASH, "simulated": DASH,
           "appsec": DASH, "bans": DASH, "community": DASH, "scenarios": [], "sources": [], "latest": []}
else:
    alerts = json.load(open(sys.argv[3])) or []
    metrics = json.load(open(sys.argv[4])) or {}
    # An alert's kind says who raised it (cscli alerts list --kind at v1.8.2):
    # the agent's scenarios, AppSec's rules (waf), or a decision made by hand
    # or pulled from the Central API or a blocklist, which are no detection.
    elsewhere = {"cscli", "console", "capi", "papi", "lists"}
    seen = [a for a in alerts if (a.get("kind") or "crowdsec") not in elsewhere]
    detections = [a for a in seen if not a.get("simulated")]
    simulated = [a for a in seen if a.get("simulated")]

    # Active decisions by origin, as LAPI counts them for its metrics, which
    # spares listing the community blocklist's tens of thousands one by one.
    decided = collections.Counter()
    for origins in (metrics.get("decisions") or {}).values():
        for origin, actions in (origins or {}).items():
            o = str(origin).lower()
            where = "community" if o == "capi" or o.startswith("lists") else "here"
            decided[where] += sum(v for v in (actions or {}).values() if isinstance(v, int))

    def source(a):
        s = a.get("source") or {}
        value = s.get("value") or s.get("ip") or s.get("range") or "unknown"
        place = [p for p in (s.get("cn"), s.get("as_name")) if p]
        # The network's name, cut to fit a tile four to a row at 1280 pixels.
        if len(place) == 2 and len(place[1]) > 16:
            place[1] = place[1][:15].rstrip() + "\u2026"
        return " \u00b7 ".join([value] + place)

    # A scenario in simulation marked so, cut with its mark to room characters.
    def label(a, room=None):
        name, mark = short(a.get("scenario")), " (sim.)" if a.get("simulated") else ""
        if room and len(name + mark) > room + 1:
            name = name[:room - len(mark)].rstrip() + "\u2026"
        return name + mark

    def top(counter):
        return [{"name": k, "count": count(v)} for k, v in counter.most_common(5)]

    newest = sorted(seen, key=lambda a: str(a.get("created_at") or ""), reverse=True)[:5]
    doc = {
        "generated": now.isoformat().replace("+00:00", "Z"),
        "detections": count(len(detections)),
        "simulated": count(len(simulated)),
        "appsec": count(sum(1 for a in detections if a.get("kind") in ("waf", "appsec"))),
        "bans": count(decided["here"]),
        "community": count(decided["community"]),
        "scenarios": top(collections.Counter(label(a) for a in seen)),
        "sources": top(collections.Counter(source(a) for a in detections)),
        # The newest alerts by scenario, cut to fit one line beside their age in
        # a tile four to a row at 1280 pixels, which leaves no room for the
        # source as well: the Sources tile names those.
        "latest": [{"name": label(a, 23), "at": a.get("created_at")} for a in newest],
    }

tmp = os.path.join(os.path.dirname(path), ".crowdsec.json.tmp")
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(doc, f, ensure_ascii=False, indent=1)
    f.write("\n")
os.chmod(tmp, 0o644)
os.replace(tmp, path)
PY
)"

if [[ "${MODE}" == seed ]]; then
  [[ -s "${FILE}" ]] || python3 -I -c "${SUMMARY_PY}" seed "${FILE}"
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
# Bounded, as everything a timer runs here is, and fed no terminal. The last
# day's alerts carry their source and kind, and simulated ones are included,
# flagged; the metrics carry the active decisions by origin.
if ! timeout 60 docker exec gw-crowdsec cscli alerts list -o json -l 0 --since 24h \
       </dev/null >"${work}/alerts.json" 2>"${work}/err" ||
   ! timeout 60 docker exec gw-crowdsec cscli metrics show decisions -o json \
       </dev/null >"${work}/metrics.json" 2>>"${work}/err"; then
  echo "CrowdSec could not be read, so the summary stays as it was: $(tail -n 1 "${work}/err")" >&2
  exit 1
fi
python3 -I -c "${SUMMARY_PY}" summary "${FILE}" "${work}/alerts.json" "${work}/metrics.json"
