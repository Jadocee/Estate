#!/usr/bin/env bash
# qBittorrent's seeding, as QBITTORRENT_SEED_RATIO declares: one share ratio
# limit, then Stop. The default, 0, stops each torrent the moment it
# completes, so nothing is seeded; the *arrs then import the download by
# moving it, and remove the torrent (docs/03-services.md, seeding).
#
#   ./scripts/qbittorrent-seeding.sh           converge through qBittorrent's API
#   ./scripts/qbittorrent-seeding.sh --check   compare, change nothing
#
# Both seeding-time limits stay off. Sonarr and Radarr give a torrent its
# indexer's Seed Ratio and Seed Time from Prowlarr and leave what an indexer
# does not set to these globals, the inactive limit always, so a global time
# limit would cut a private tracker's seeding short however its indexer is
# set. Stop, never Remove: a torrent removed as it completes is gone before an
# *arr can import it.
#
# Then what the limit cannot see. A force-started torrent, which no share
# limit stops, fails while it seeds; and with the limit at 0, so does a private
# indexer in Prowlarr without a Seed Ratio, whose every download would be a
# hit-and-run.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

mode=converge
case "${1:-}" in
  --check) mode=check ;;
  '') ;;
  *) echo "usage: $0 [--check]" >&2; exit 2 ;;
esac
load_env "${ROOT}/.env"

# Absent means the default, 0; present and empty means no limit.
ratio="${QBITTORRENT_SEED_RATIO-0}"
if [[ -n "${ratio}" && ! "${ratio}" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
  echo "QBITTORRENT_SEED_RATIO must be a share ratio such as 0 or 1.5, or empty for no limit" >&2
  exit 2
fi
if [[ "$(docker inspect -f '{{.State.Running}}' media-qbittorrent 2>/dev/null)" != true ]]; then
  echo "FAIL  media-qbittorrent is not running: docker compose up -d qbittorrent" >&2
  exit 1
fi

api_out="$(QBT="http://${VM_MEDIA_HOST}:8080/api/v2" QBT_KEY="${QBITTORRENT_API_KEY}" \
  PROWLARR="http://${VM_MEDIA_HOST}:9696/api/v1" PROWLARR_KEY="${PROWLARR_API_KEY}" \
  MODE="${mode}" RATIO="${ratio}" python3 - <<'PY'
import json, os, urllib.error, urllib.parse, urllib.request

env = os.environ
ratio = float(env["RATIO"]) if env["RATIO"] else None

def call(url, headers, form=None):
    request = urllib.request.Request(url, headers=headers,
                                     data=None if form is None else urllib.parse.urlencode(form).encode())
    with urllib.request.urlopen(request, timeout=20) as response:
        raw = response.read()
    return json.loads(raw) if raw.strip() else None

qbt = lambda path, form=None: call(env["QBT"] + path, {"Authorization": "Bearer " + env["QBT_KEY"]}, form)

def names(found):
    found = [" ".join(str(n).split()) for n in found]
    return ", ".join(found[:3]) + (" and %d more" % (len(found) - 3) if len(found) > 3 else "")

# What .env declares, in qBittorrent's own names. 0 is Stop.
want = {"max_ratio_enabled": ratio is not None, "max_seeding_time_enabled": False,
        "max_inactive_seeding_time_enabled": False, "max_ratio_act": 0}
off_ratio = lambda value: ratio is not None and abs(float(value) - ratio) > 1e-9
differs = lambda have: sorted([k for k, v in want.items() if have.get(k) != v] +
                              (["max_ratio"] if off_ratio(have.get("max_ratio", -1)) else []))
policy = ("stops each torrent the moment it completes" if ratio == 0
          else "stops each torrent at share ratio %g" % ratio if ratio is not None
          else "seeds every torrent without limit")

def share_limits():
    wrong = differs(qbt("/app/preferences"))
    if not wrong:
        print("OK    qBittorrent %s" % policy)
    elif env["MODE"] == "check":
        print("FAIL  qBittorrent's share limits differ from .env in: %s" % ", ".join(wrong))
        return
    else:
        qbt("/app/setPreferences", {"json": json.dumps(dict(want, **({} if ratio is None else {"max_ratio": ratio})))})
        kept = differs(qbt("/app/preferences"))
        if kept:
            print("FAIL  qBittorrent did not keep: %s" % ", ".join(kept))
            return
        print("SET   qBittorrent's %s: it now %s" % (", ".join(wrong), policy))
    if ratio is None:
        return
    # A torrent that has just completed seeds for up to ten seconds, until
    # qBittorrent's next pass over its share limits.
    seeding = [t for t in qbt("/torrents/info") if t.get("state") in ("uploading", "stalledUP", "queuedUP", "forcedUP")]
    forced = [t.get("name") for t in seeding if t.get("force_start")]
    own = [t.get("name") for t in seeding if not t.get("force_start") and (
           off_ratio(t.get("max_ratio", -1)) or t.get("max_seeding_time", -1) >= 0
           or t.get("max_inactive_seeding_time", -1) >= 0)]
    if forced:
        print("FAIL  %d force-started torrent(s) seed on, since no share limit stops one: %s. Stop them, and keep"
              " the *arrs' qBittorrent client at Initial State Started" % (len(forced), names(forced)))
    if own:
        print("note  %d torrent(s) seed to limits of their own, an indexer's Seed Ratio or a category's: %s"
              % (len(own), names(own)))

# With nothing seeded, a private tracker's torrent seeds only to the Seed Ratio
# its indexer hands it through the *arrs.
def private_indexers():
    seed_ratio = lambda i: next((f.get("value") for f in i.get("fields", [])
                                 if f.get("name") == "torrentBaseSettings.seedRatio"), None)
    private = [i for i in call(env["PROWLARR"] + "/indexer", {"X-Api-Key": env["PROWLARR_KEY"]})
               if i.get("enable") and str(i.get("protocol")).lower() == "torrent"
               and str(i.get("privacy")).lower() == "private"]
    bare = [i.get("name") for i in private
            if not (isinstance(seed_ratio(i), (int, float)) and seed_ratio(i) > 0)]
    if bare:
        print("FAIL  %d private indexer(s) in Prowlarr give no Seed Ratio, so each of their torrents would stop as it"
              " completes, a hit-and-run: %s. Set one on each: Prowlarr, Indexers, edit, Seed Ratio"
              % (len(bare), names(bare)))
    elif private:
        print("OK    Prowlarr's %d private indexer(s) each give their torrents a Seed Ratio to seed to" % len(private))

def attempt(app, key, step):
    try:
        step()
    except urllib.error.HTTPError as exc:
        print("FAIL  %s answered HTTP %d%s" % (app, exc.code, " - %s is refused" % key if exc.code in (401, 403) else ""))
    except (urllib.error.URLError, OSError, ValueError) as exc:
        print("FAIL  %s's API could not be used: %s" % (app, exc))

attempt("qBittorrent", "QBITTORRENT_API_KEY", share_limits)
if ratio == 0:
    attempt("Prowlarr", "PROWLARR_API_KEY", private_indexers)
PY
)"
printf '%s\n' "${api_out}"
! grep -q '^FAIL' <<<"${api_out}"
