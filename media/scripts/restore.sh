#!/usr/bin/env bash
# Restores CONFIG_ROOT from a backup.sh archive, or proves one would restore.
#
#   --drill [ARCHIVE]   non-destructive: unpack the newest archive (or the one
#                       named) into a scratch directory, check every checksum,
#                       open every database, and list every Postgres dump.
#                       Run weekly by media-drill.timer.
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
if [[ "${1:-}" == "--drill" ]]; then
  mode=drill
  shift
fi
archive="${1:-}"
if [[ -z "${archive}" ]]; then
  archive="$(find "${BACKUP_DEST}" -maxdepth 1 -name 'media-*.tar.gz' | sort | tail -n1)"
  [[ -n "${archive}" ]] || { echo "No backup found in ${BACKUP_DEST}." >&2; exit 1; }
  [[ "${mode}" == "drill" ]] || { echo "Name the archive to restore; the newest is ${archive}." >&2; exit 2; }
fi
[[ -f "${archive}" ]] || { echo "${archive} does not exist." >&2; exit 1; }

scratch="$(mktemp -d)"
trap 'rm -rf "${scratch}"' EXIT
tar -C "${scratch}" -xzf "${archive}"
(cd "${scratch}" && sha256sum --quiet -c MANIFEST) || { echo "FAIL checksums in ${archive}" >&2; exit 1; }

python3 - "${scratch}/sqlite" <<'CHECK'
import os, sqlite3, sys
root, bad, count = sys.argv[1], 0, 0
for dirpath, _, files in os.walk(root):
    for name in files:
        path = os.path.join(dirpath, name)
        try:
            db = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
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
  # pg_restore --list reads the whole table of contents without a server.
  docker run --rm -v "${dump}:/dump:ro" --network none docker.io/library/postgres:18.6-alpine \
    pg_restore --list /dump >/dev/null || { echo "FAIL $(basename "${dump}") does not parse" >&2; exit 1; }
  echo "postgres: $(basename "${dump}") parses"
done
tar -tf "${scratch}/config.tar" >/dev/null || { echo "FAIL config.tar does not list" >&2; exit 1; }

if [[ "${mode}" == "drill" ]]; then
  echo "drill passed: $(basename "${archive}")"
  exit 0
fi

# ------------------------------------------------------------------ restore
echo "Restoring $(basename "${archive}") over ${CONFIG_ROOT}."
read -r -p "Type 'restore' to stop the stack and replace CONFIG_ROOT: " answer
[[ "${answer}" == "restore" ]] || { echo "Not restored."; exit 1; }

cd "${ROOT}"
docker compose down
aside="${CONFIG_ROOT}.pre-restore-$(date +%Y%m%d-%H%M%S)"
mv "${CONFIG_ROOT}" "${aside}"
install -d -o "${PUID}" -g "${PGID}" -m 0750 "${CONFIG_ROOT}"
tar -C "${CONFIG_ROOT}" -xf "${scratch}/config.tar"
cp -a "${scratch}/sqlite/." "${CONFIG_ROOT}/"
chown -R "${PUID}:${PGID}" "${CONFIG_ROOT}"
./scripts/host-prep.sh >/dev/null
echo "Previous tree kept at ${aside}."

# The Postgres data directories were never archived: a tar of a live one is
# torn. Each server starts empty and takes its dump.
restore_pg() {
  local service="$1" container="$2" dump="$3"
  shift 3
  [[ -f "${dump}" ]] || return 0
  docker compose up -d "${service}"
  local tries=0
  until docker exec "${container}" pg_isready -q "$@" 2>/dev/null; do
    (( ++tries < 60 )) || { echo "FAIL ${container}'s Postgres never became ready" >&2; exit 1; }
    sleep 5
  done
  docker exec -i "${container}" pg_restore --clean --if-exists "$@" < "${dump}"
  echo "postgres: $(basename "${dump}") restored"
}
restore_pg jellystat-db media-jellystat-db "${scratch}/postgres/jellystat.dump" -U jfstat -d jfstat
restore_pg dispatcharr media-dispatcharr "${scratch}/postgres/dispatcharr.dump" \
  -h /var/run/postgresql -U dispatch -d dispatcharr

if [[ -n "${SUDO_USER:-}" ]] && command -v sudo >/dev/null; then
  sudo -u "${SUDO_USER}" docker compose up -d
else
  docker compose up -d
fi
echo "Restored. Check the apps, then remove ${aside} once satisfied."
