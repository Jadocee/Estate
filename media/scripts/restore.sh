#!/usr/bin/env bash
# Restores CONFIG_ROOT from a backup.sh archive, or proves one would restore.
#
#   --drill [ARCHIVE]   non-destructive: unpack the newest archive (or the one
#                       named) into a scratch directory, check every checksum,
#                       open every database, and read every Postgres dump to
#                       its end. Run weekly by media-drill.timer.
#   ARCHIVE             stop the stack, move CONFIG_ROOT aside, unpack the
#                       archive in its place, reload the Postgres dumps into
#                       fresh servers, and start the stack again.
#
# An untested backup is a belief: the drill is what turns the nightly archive
# into evidence, and it runs unattended because it touches nothing live.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

mode=restore
minutes=0
if [[ "${1:-}" == "--drill" ]]; then
  mode=drill
  minutes=30
  shift
fi
# Before the archive is chosen. The timers can overlap, and a drill refused
# would fail for nothing, so it waits, half its unit's TimeoutStartSec, and
# then takes the archive a backup it waited for has written. A restore is a
# person's to run again, and refuses: one queued behind another is never
# wanted.
backup_lock "${minutes}"
# Made here as backup.sh makes it, since only a backup makes it otherwise: on
# a VM rebuilt from nothing, a restore or a drill of an archive fetched back
# from elsewhere comes before any backup, and unpacks in here.
install -d -m 0700 "${BACKUP_DEST}"
archive="${1:-}"
if [[ -z "${archive}" ]]; then
  archive="$(find "${BACKUP_DEST}" -maxdepth 1 -name 'media-*.tar.gz' | sort | tail -n1)"
  [[ -n "${archive}" ]] || { echo "No backup found in ${BACKUP_DEST}." >&2; exit 1; }
  [[ "${mode}" == "drill" ]] || { echo "Name the archive to restore; the newest is ${archive}." >&2; exit 2; }
fi
[[ -f "${archive}" ]] || { echo "${archive} does not exist." >&2; exit 1; }

# Unpacked beside the archives, where backup.sh stages: on Debian 13 /tmp is a
# tmpfs of half the VM's memory (systemd's tmp.mount), smaller than an archive
# can grow, and held in RAM beside the running stack.
scratch="$(mktemp -d "${BACKUP_DEST}/.unpack-XXXXXX")"
trap 'rm -rf "${scratch}"' EXIT
tar -C "${scratch}" -xzf "${archive}"
(cd "${scratch}" && sha256sum --quiet -c MANIFEST) || { echo "FAIL checksums in ${archive}" >&2; exit 1; }

python3 - "${scratch}/sqlite" <<'CHECK'
import os, sqlite3, sys, urllib.parse
root, bad, count = sys.argv[1], 0, 0
for dirpath, _, files in os.walk(root):
    for name in files:
        path = os.path.join(dirpath, name)
        try:
            # Quoted as backup.sh quotes it: a ? or # would end the path.
            db = sqlite3.connect(f"file:{urllib.parse.quote(path)}?mode=ro", uri=True)
            verdict = db.execute("PRAGMA integrity_check").fetchone()[0]
            tables = db.execute("SELECT count(*) FROM sqlite_master WHERE type='table'").fetchone()[0]
            db.close()
            if verdict != "ok" or tables == 0:
                raise sqlite3.DatabaseError(f"{verdict}, {tables} tables")
            count += 1
        except sqlite3.Error as exc:
            print(f"FAIL {os.path.relpath(path, root)}: {exc}", file=sys.stderr)
            bad += 1
print(f"sqlite: {count} databases open and pass integrity_check")
sys.exit(1 if bad or count == 0 else 0)
CHECK

for dump in "${scratch}"/postgres/*.dump; do
  [[ -e "${dump}" ]] || continue
  # Writing the script it would run, pg_restore reads every block of the dump
  # without a server; --list reads only the table of contents, which a dump
  # cut short still has. Its refusal, exit 1, leaves the container with 3, a
  # status the Docker CLI never gives its own failures: 1 when it cannot reach
  # the daemon, 125 to 127 when it cannot pull the image or start the container
  # (docker/cli v29.6.2, run.go). Any other status, pg_restore missing or
  # killed among them, leaves the dump unread.
  rc=0
  docker run --rm -v "${dump}:/dump:ro" --network none docker.io/library/postgres:18.7-alpine \
    sh -c 'pg_restore --file=/dev/null /dump; s=$?; [ "$s" -eq 1 ] && s=3; exit "$s"' || rc=$?
  case "${rc}" in
    0) echo "postgres: $(basename "${dump}") parses" ;;
    3) echo "FAIL $(basename "${dump}") does not parse" >&2; exit 1 ;;
    *) echo "FAIL docker could not run pg_restore (exit ${rc}): $(basename "${dump}") is unchecked" >&2; exit 1 ;;
  esac
done
tar -tf "${scratch}/config.tar" >/dev/null || { echo "FAIL config.tar does not list" >&2; exit 1; }

if [[ "${mode}" == "drill" ]]; then
  echo "drill passed: $(basename "${archive}")"
  exit 0
fi

# ------------------------------------------------------------------ restore
# A trailing slash would put the aside inside the tree it moves, and mv would
# refuse it with the stack already down.
CONFIG_ROOT="$(realpath -ms "${CONFIG_ROOT}")"
echo "Restoring $(basename "${archive}") over ${CONFIG_ROOT}."
read -r -p "Type 'restore' to stop the stack and replace CONFIG_ROOT: " answer
[[ "${answer}" == "restore" ]] || { echo "Not restored."; exit 1; }

cd "${ROOT}"
docker compose down
aside="${CONFIG_ROOT}.pre-restore-$(date +%Y%m%d-%H%M%S)"
mv "${CONFIG_ROOT}" "${aside}"
install -d -o "${PUID}" -g "${PGID}" -m 0750 "${CONFIG_ROOT}"
tar -C "${CONFIG_ROOT}" -xf "${scratch}/config.tar"
# Every directory keeps the mode config.tar recorded, not the one backup.sh's
# umask gave its copy among the snapshots.
cp -a --no-preserve=mode "${scratch}/sqlite/." "${CONFIG_ROOT}/"
chown -R "${PUID}:${PGID}" "${CONFIG_ROOT}"
./scripts/host-prep.sh >/dev/null
echo "Previous tree kept at ${aside}."

# The Postgres data directories were never archived: a tar of a live one is
# torn. Each server starts empty and takes its dump once its container has
# settled, which pg_isready does not say. The Postgres image's initdb answers
# on the socket from a temporary server it then stops (docker-entrypoint.sh,
# docker_temp_server_start); Dispatcharr's entrypoint starts its server, then
# makes the database and migrates it under set -e (v0.33.0,
# docker/entrypoint.sh), and a load that overlaps the migration takes the
# container down with it. One transaction, so a load that fails commits
# nothing; then a restart, so Dispatcharr serves nothing it read from the
# empty database.
restore_pg() {
  local service="$1" container="$2" dump="$3" probe tries=0
  read -ra probe <<< "$4"
  shift 4
  [[ -f "${dump}" ]] || return 0
  docker compose up -d "${service}"
  until docker exec "${container}" "${probe[@]}" >/dev/null 2>&1; do
    (( ++tries < 60 )) || { echo "FAIL ${container} never settled: ${probe[*]}" >&2; exit 1; }
    sleep 5
  done
  docker exec -i "${container}" pg_restore --clean --if-exists --single-transaction "$@" < "${dump}" ||
    { echo "FAIL $(basename "${dump}") did not load, and none of it was committed" >&2; exit 1; }
  docker compose restart "${service}"
  echo "postgres: $(basename "${dump}") restored"
}
# The temporary server listens on no TCP address.
restore_pg jellystat-db media-jellystat-db "${scratch}/postgres/jellystat.dump" \
  "pg_isready -q -h 127.0.0.1 -U jfstat -d jfstat" -U jfstat -d jfstat
# uWSGI starts only once migrate and collectstatic have succeeded. The probe
# runs without a shell, whose command line pgrep -f would match.
restore_pg dispatcharr media-dispatcharr "${scratch}/postgres/dispatcharr.dump" \
  "pgrep -f bin/uwsgi" -h /var/run/postgresql -U dispatch -d dispatcharr

# A database restored from before the homarr profile was on has no account,
# and Homarr would offer its onboarding to the first person through Authentik.
if [[ -n "${SUDO_USER:-}" ]] && command -v sudo >/dev/null; then
  sudo -u "${SUDO_USER}" "${ROOT}/scripts/homarr.sh" --bootstrap
  sudo -u "${SUDO_USER}" docker compose up -d
else
  "${ROOT}/scripts/homarr.sh" --bootstrap
  docker compose up -d
fi
echo "Restored. Check the apps, then remove ${aside} once satisfied."
