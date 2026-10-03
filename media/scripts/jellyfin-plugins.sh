#!/usr/bin/env bash
# Jellyfin's pinned plugins, besides single sign-on's (jellyfin-sso.sh):
#   Intro Skipper - finds each episode's intro, recap, preview and credits by
#                   their audio and black frames, and records them as Jellyfin's
#                   own media segments, which its clients then offer to skip
#
#   sudo ./scripts/jellyfin-plugins.sh           install and converge
#   sudo ./scripts/jellyfin-plugins.sh --check   report drift, change nothing
#
# JELLYFIN_INTRO_SKIPPER=false removes it instead. Jellyfin restarts once when
# anything changed. With JELLYFIN_API_KEY set, Jellyfin's own account of the
# plugin is read back: loaded, at the pinned version, and enabled.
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

# Root even for --check: the plugins live under CONFIG_ROOT, which is 0750.
require_root
load_env "${ROOT}/.env"

# The pin. A new release is a decision: read its changelog, then move the
# version and both hashes together: the archive's, and its assemblies' as
# plugin_assemblies in scripts/lib.sh takes it, which a converge prints when
# it differs. Each build targets one Jellyfin release, INTRO_SKIPPER_ABI, and
# Jellyfin refuses a build for a newer release than its own: validate.sh
# compares it with the Jellyfin image, and check-tags.sh reports only builds
# the pinned Jellyfin can load.
INTRO_SKIPPER_VERSION=1.10.11.24
INTRO_SKIPPER_SHA256=719c7131455bb12461ed88cdbdec8bca02fd2ae406e7c4cbf0e18e458d8d5755
INTRO_SKIPPER_ASSEMBLIES=8b3da6970b590e1e7b3def3611fba011bb2cda7414a45f9cbcdc245302b8cf23
INTRO_SKIPPER_ABI=10.11.11.0
INTRO_SKIPPER_GUID=c83d86bb-a1e0-4c35-a113-e2101cf4ee6b
INTRO_SKIPPER_URL="https://github.com/intro-skipper/intro-skipper/releases/download/10.11/v${INTRO_SKIPPER_VERSION}/intro-skipper-v${INTRO_SKIPPER_VERSION}.zip"

wanted="${JELLYFIN_INTRO_SKIPPER:-true}"
if [[ "${wanted}" != true && "${wanted}" != false ]]; then
  echo "JELLYFIN_INTRO_SKIPPER must be true or false" >&2
  exit 2
fi
plugins="${CONFIG_ROOT}/jellyfin/data/plugins"
fail=0 restart=0

if [[ "$(docker inspect -f '{{.State.Running}}' media-jellyfin 2>/dev/null)" != true ]]; then
  echo "FAIL  media-jellyfin is not running: docker compose up -d jellyfin" >&2
  exit 1
fi

# --- the plugin files -----------------------------------------------------------
if [[ "${wanted}" == true ]]; then
  installed=0
  jellyfin_plugin "${mode}" "${plugins}" "Intro Skipper" "${INTRO_SKIPPER_VERSION}" \
    "${INTRO_SKIPPER_SHA256}" "${INTRO_SKIPPER_URL}" IntroSkipper.dll "${INTRO_SKIPPER_ASSEMBLIES}" || installed=$?
  case "${installed}" in
    0) ;;
    10) restart=1 ;;
    *) fail=1 ;;
  esac
  # Its audio analysis fingerprints with Chromaprint, which Jellyfin's own
  # FFmpeg carries; without it, every analysis fails at once.
  # Docker counts a paused container, or one in a restart loop, as running, and
  # refuses it exec (daemon/exec.go, getActiveContainer).
  rc=0
  muxers="$(timeout -k 5 30 docker exec media-jellyfin /usr/lib/jellyfin-ffmpeg/ffmpeg -hide_banner -muxers \
             </dev/null 2>&1)" || rc=$?
  if (( rc != 0 )); then
    echo "FAIL  Jellyfin's FFmpeg could not be asked for its muxers (exit ${rc}${muxers:+: $(tail -n 1 <<<"${muxers}")})"
    fail=1
  elif grep -qw chromaprint <<<"${muxers}"; then
    echo "OK    Jellyfin's FFmpeg has Chromaprint, which Intro Skipper's audio analysis needs"
  else
    echo "FAIL  Jellyfin's FFmpeg lacks Chromaprint, so Intro Skipper's analysis would fail at once"
    fail=1
  fi
else
  mapfile -t present < <(find "${plugins}" -mindepth 1 -maxdepth 1 -type d -name 'Intro Skipper_*' 2>/dev/null)
  if (( ${#present[@]} == 0 )); then
    echo "OK    Intro Skipper is not installed, as JELLYFIN_INTRO_SKIPPER=false declares"
  elif [[ "${mode}" == check ]]; then
    echo "FAIL  Intro Skipper is installed, and JELLYFIN_INTRO_SKIPPER=false - make plugins"
    fail=1
  else
    rm -rf "${present[@]}"
    echo "SET   removed Intro Skipper, as JELLYFIN_INTRO_SKIPPER=false declares"
    restart=1
  fi
fi

if (( restart )); then
  echo "      restarting Jellyfin to load the change"
  docker restart media-jellyfin >/dev/null
  jellyfin_wait_healthy
fi

# --- what Jellyfin has made of it ------------------------------------------------
# Only once the files are right: until it restarts, Jellyfin goes on running
# whatever it loaded at its last start.
(( fail == 0 )) || exit 1
if [[ -z "${JELLYFIN_API_KEY:-}" ]]; then
  echo "skip  JELLYFIN_API_KEY is empty, so Jellyfin's own account of its plugins was not read"
  exit "${fail}"
fi
api_out="$(API="http://${VM_MEDIA_HOST}:8096" KEY="${JELLYFIN_API_KEY}" WANTED="${wanted}" \
  GUID="${INTRO_SKIPPER_GUID}" VERSION="${INTRO_SKIPPER_VERSION}" ABI="${INTRO_SKIPPER_ABI}" python3 - <<'PY'
import json, os, sys, time, urllib.error, urllib.request

env = os.environ
said = False

# Jellyfin answers 503 for a while after it starts, even once /health passes,
# and this runs straight after restarting it.
def call(path):
    global said
    deadline = time.monotonic() + 120
    while True:
        request = urllib.request.Request(env["API"] + path,
                                         headers={"Authorization": 'MediaBrowser Token="%s"' % env["KEY"]})
        try:
            with urllib.request.urlopen(request, timeout=20) as response:
                return json.loads(response.read())
        except urllib.error.HTTPError as exc:
            if exc.code != 503 or time.monotonic() > deadline:
                raise
        except (urllib.error.URLError, ConnectionError):
            if time.monotonic() > deadline:
                raise
        if not said:
            print("      Jellyfin is not answering yet; waiting up to two minutes for its API", file=sys.stderr)
            said = True
        time.sleep(5)

guid = env["GUID"].replace("-", "").lower()
try:
    found = [p for p in call("/Plugins") if str(p.get("Id", "")).replace("-", "").lower() == guid]
except urllib.error.HTTPError as exc:
    print("FAIL  Jellyfin answered HTTP %d to /Plugins%s"
          % (exc.code, " - JELLYFIN_API_KEY is refused: Dashboard -> API Keys" if exc.code == 401 else ""))
    sys.exit()
except (urllib.error.URLError, OSError, ValueError) as exc:
    print("FAIL  Jellyfin's API could not be used: %s" % exc)
    sys.exit()

if env["WANTED"] == "false":
    print("FAIL  Jellyfin still lists Intro Skipper %s" % found[0].get("Version") if found
          else "OK    Jellyfin lists no Intro Skipper")
    sys.exit()
if not found:
    print("FAIL  Jellyfin does not list Intro Skipper; its log says why: docker compose logs jellyfin")
    sys.exit()
status, version = found[0].get("Status"), found[0].get("Version")
if status == "Active" and version == env["VERSION"]:
    print("OK    Jellyfin runs Intro Skipper %s" % version)
elif status == "Restart":
    print("FAIL  Intro Skipper waits for Jellyfin to restart, after a change in its dashboard:"
          " docker restart media-jellyfin")
elif status == "Disabled":
    print("FAIL  Intro Skipper is disabled in Jellyfin's dashboard: enable it under Dashboard > Plugins,"
          " or set JELLYFIN_INTRO_SKIPPER=false")
elif status in ("NotSupported", "Malfunctioned"):
    print("FAIL  Jellyfin could not load Intro Skipper %s (%s): this build needs Jellyfin %s, or a later"
          " release in the same line" % (version, status, env["ABI"]))
else:
    print("FAIL  Jellyfin lists Intro Skipper %s as %s; %s and Active were expected"
          % (version, status, env["VERSION"]))
PY
)"
printf '%s\n' "${api_out}"
[[ "${api_out}" != *FAIL* ]] || fail=1
exit "${fail}"
