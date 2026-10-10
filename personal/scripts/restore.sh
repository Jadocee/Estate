#!/usr/bin/env bash
# Restores CONFIG_ROOT from a backup.sh archive, or proves one would restore.
#
#   --drill [ARCHIVE]   non-destructive: unpack the newest archive (or the one
#                       named) into a scratch directory, check every checksum,
#                       open every SQLite database, read every Postgres dump to
#                       its end, and load every MariaDB dump into a throwaway
#                       server, counting what came back. Run weekly by
#                       personal-drill.timer.
#   ARCHIVE             stop the stack, move CONFIG_ROOT aside, unpack the
#                       archive in its place with the owners it recorded,
#                       load the database dumps into fresh servers, and start
#                       the stack again.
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
archive="${1:-}"
if [[ -z "${archive}" ]]; then
  archive="$(find "${BACKUP_DEST}" -maxdepth 1 -name 'personal-*.tar.gz' | sort | tail -n1)"
  [[ -n "${archive}" ]] || { echo "No backup found in ${BACKUP_DEST}." >&2; exit 1; }
  [[ "${mode}" == "drill" ]] || { echo "Name the archive to restore; the newest is ${archive}." >&2; exit 2; }
fi
[[ -f "${archive}" ]] || { echo "${archive} does not exist." >&2; exit 1; }

# The image a stack file pins, so a dump is read by the server that wrote it
# or a later one, and never by an older one that cannot: a drill pinned apart
# from the stack fails every week from the day the stack moves a major. Taken
# from the stack files rather than written here twice.
pinned() {
  local found
  found="$(grep -hoE "^[[:space:]]+image:[[:space:]]*${1//./\\.}:[^[:space:]#]+" "${ROOT}"/stacks/*.yaml |
           sed -E 's/^[[:space:]]+image:[[:space:]]*//' | sort -u)"
  if [[ -z "${found}" || "${found}" == *$'\n'* ]]; then
    echo "FAIL the stacks pin $1 $(grep -c . <<<"${found}") times, not once: the dumps are unchecked" >&2
    exit 1
  fi
  printf '%s\n' "${found}"
}

# Unpacked beside the archives, where backup.sh stages: on Debian 13 /tmp is a
# tmpfs of half the VM's memory (systemd's tmp.mount), smaller than an archive
# can grow, and held in RAM beside the running stack.
scratch="$(mktemp -d "${BACKUP_DEST}/.unpack-XXXXXX")"
restoring=false
mirror_was=false
# The household timer, if the restore stopped it, is started again on every
# way out but one that leaves CONFIG_ROOT half a restore: before the tree is
# moved - a refusal, a down that failed - nothing it reads has changed, and
# after the restore finishes it is whole. Half a restore keeps it stopped
# until a run of this finishes it.
finish() {
  rm -rf "${scratch}"
  if ! ${restoring}; then
    ! ${mirror_was} || systemctl start personal-household.timer
    return 0
  fi
  echo "The restore did not finish: ${CONFIG_ROOT} is part of one, which backup.sh refuses to" >&2
  echo "archive, and the tree it replaced is at ${aside}. Run this again to finish it." >&2
  ! ${mirror_was} || echo "personal-household.timer stays stopped until then." >&2
}
trap finish EXIT
tar -C "${scratch}" -xzf "${archive}"
(cd "${scratch}" && sha256sum --quiet -c MANIFEST) || { echo "FAIL checksums in ${archive}" >&2; exit 1; }

# Every snapshot opens and has an owner to go back to; every owner names a
# snapshot. A restore that met one without would leave it root's, and its
# container locked out of it.
python3 - "${scratch}/sqlite" "${scratch}/OWNERS" <<'CHECK'
import os, sqlite3, sys, urllib.parse
root, owners_file = sys.argv[1:]
bad, count, found = 0, 0, set()
for dirpath, _, files in os.walk(root):
    for name in files:
        path = os.path.join(dirpath, name)
        found.add("./" + os.path.relpath(path, root))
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
owned = set()
try:
    for line in open(owners_file):
        uid, gid, mode, rel = line.rstrip("\n").split(" ", 3)
        int(uid), int(gid), int(mode, 8)
        owned.add(rel)
except (OSError, ValueError) as exc:
    print(f"FAIL OWNERS does not read as owner lines: {exc}", file=sys.stderr)
    bad += 1
for rel in sorted(found - owned):
    print(f"FAIL {rel} has no owner in OWNERS", file=sys.stderr)
    bad += 1
for rel in sorted(owned - found):
    print(f"FAIL OWNERS names {rel}, which the archive does not hold", file=sys.stderr)
    bad += 1
print(f"sqlite: {count} databases open and pass integrity_check, each with its owner")
sys.exit(1 if bad or count == 0 else 0)
CHECK

pg_image="$(pinned docker.io/library/postgres)"
mariadb_image="$(pinned docker.io/library/mariadb)"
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
  docker run --rm -v "${dump}:/dump:ro" --network none "${pg_image}" \
    sh -c 'pg_restore --file=/dev/null /dump; s=$?; [ "$s" -eq 1 ] && s=3; exit "$s"' || rc=$?
  case "${rc}" in
    0) echo "postgres: $(basename "${dump}") parses" ;;
    3) echo "FAIL $(basename "${dump}") does not parse" >&2; exit 1 ;;
    *) echo "FAIL docker could not run pg_restore (exit ${rc}): $(basename "${dump}") is unchecked" >&2; exit 1 ;;
  esac
done

# A MariaDB dump is SQL, which only a server reads to its end: each is loaded
# into a server of the stack's pin, made for the purpose with no network and
# nothing kept, and every table is counted. As in the Postgres check, the
# load's refusal is 3 and a server that never answered 4, statuses the
# Docker CLI never gives its own failures. A dump cut short at a statement's
# end loads cleanly; its last line, which mariadb-dump writes once every table
# is out, is what says it is whole.
# shellcheck disable=SC2016  # expanded inside the container, by its sh
mariadb_drill='set -u
s=/run/mysqld/mysqld.sock
mariadb-install-db --user=mysql --datadir=/var/lib/mysql --skip-test-db >/tmp/install.log 2>&1 ||
  { tail -n 5 /tmp/install.log >&2; exit 4; }
mariadbd --datadir=/var/lib/mysql --socket="$s" --skip-networking --log-error=/tmp/server.log 2>/dev/null &
i=0
until mariadb-admin --socket="$s" ping >/dev/null 2>&1; do
  i=$((i + 1)); [ "$i" -lt 60 ] || { tail -n 5 /tmp/server.log >&2; exit 4; }; sleep 1
done
mariadb --socket="$s" -e "CREATE DATABASE restored" || exit 4
mariadb --socket="$s" restored < /dump.sql || exit 3
mariadb --socket="$s" -N -B -e "SELECT table_name FROM information_schema.tables
  WHERE table_schema = '"'"'restored'"'"' AND table_type = '"'"'BASE TABLE'"'"'" > /tmp/tables || exit 4
while IFS= read -r t; do
  n="$(mariadb --socket="$s" -N -B -e "SELECT COUNT(*) FROM \`restored\`.\`$t\`")" || exit 4
  printf "%s\t%s\n" "$n" "$t"
done < /tmp/tables'
for dump in "${scratch}"/mariadb/*.sql; do
  [[ -e "${dump}" ]] || continue
  [[ "$(tail -n 1 "${dump}")" == "-- Dump completed"* ]] ||
    { echo "FAIL $(basename "${dump}") stops short of its end" >&2; exit 1; }
  # The dump has the mode the umask of whoever ran backup.sh gave it, which
  # for one run by hand may be 0640 or 0600, root's: the server reads it as
  # 999. The scratch directory is root's alone, so this shows it to no one.
  chmod 0644 "${dump}"
  rc=0
  counts="$(docker run --rm --network none --user 999:999 --read-only --cap-drop ALL \
              --security-opt no-new-privileges:true --tmpfs /var/lib/mysql:uid=999,gid=999,mode=0700 \
              --tmpfs /run/mysqld:uid=999,gid=999 --tmpfs /tmp:uid=999,gid=999 \
              -v "${dump}:/dump.sql:ro" --entrypoint sh "${mariadb_image}" \
              -c "${mariadb_drill}")" || rc=$?
  case "${rc}" in
    0) ;;
    3) echo "FAIL $(basename "${dump}") does not load" >&2; exit 1 ;;
    *) echo "FAIL docker could not load $(basename "${dump}") into a server (exit ${rc}): it is unchecked" >&2; exit 1 ;;
  esac
  # Every table the dump makes came back, and every one it fills holds rows.
  COUNTS="${counts}" python3 - "${dump}" <<'TABLES' || exit 1
import os, re, sys
text = open(sys.argv[1], encoding="utf-8", errors="replace").read()
made = set(re.findall(r"(?m)^CREATE TABLE `([^`]+)`", text))
filled = set(re.findall(r"(?m)^INSERT INTO `([^`]+)`", text))
rows = {}
for line in os.environ["COUNTS"].splitlines():
    n, _, table = line.partition("\t")
    rows[table] = int(n)
bad = [f"{t} was not made" for t in sorted(made - rows.keys())]
bad += [f"{t} came back empty" for t in sorted(filled) if rows.get(t, 0) == 0]
if not filled:
    bad.append("it fills no table at all")
for b in bad:
    print(f"FAIL {os.path.basename(sys.argv[1])}: {b}", file=sys.stderr)
print(f"mariadb: {os.path.basename(sys.argv[1])} loads: {len(rows)} tables, {sum(rows.values())} rows")
sys.exit(1 if bad else 0)
TABLES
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
# The household mirror's timer would fail every fifteen minutes with Actual
# down, and its job would write a budget the moment Actual came back, before
# the restore had finished. Stopped here, and started again by finish.
# Enabled, not active, says whether it runs: a restore that failed stopped it,
# and the one that finishes after it starts it again.
if [[ "$(systemctl is-enabled personal-household.timer 2>/dev/null)" == enabled ]]; then
  mirror_was=true
  systemctl stop personal-household.timer personal-household.service
fi
# A run of a job - make mirror, make settle - is no service's container, and
# down leaves it running with its mount of the tree.
runs="$(docker ps --filter label=com.docker.compose.project=personal --filter label=com.docker.compose.oneoff=True \
          --format '{{.Names}}' | paste -sd ' ' -)"
if [[ -n "${runs}" ]]; then
  echo "A run of the stack's jobs is in progress: ${runs}. Nothing was changed; run this again once it ends." >&2
  exit 1
fi
# Every profile's services, so none keeps a mount of the tree being moved.
docker compose --profile '*' down
still="$(docker ps --filter label=com.docker.compose.project=personal --format '{{.Names}}' | paste -sd ' ' -)"
if [[ -n "${still}" ]]; then
  echo "FAIL containers of the stack are still running, so nothing was moved: ${still}" >&2
  echo "     The rest of the stack was stopped; make up starts it again." >&2
  exit 1
fi
aside="${CONFIG_ROOT}.pre-restore-$(date +%Y%m%d-%H%M%S)"
# From here until the stack is back, CONFIG_ROOT is half a restore. backup.sh
# refuses while this exists, so the tree never becomes the newest archive;
# it stays if this fails, and running the restore again finishes it. The line
# a failed one left stays too: the tree it set aside held the stack as it was
# before any restore, and this one sets aside only what that one left.
RESTORE_STATE=/var/lib/selfhost-personal/restore-unfinished
install -d -m 0700 "${RESTORE_STATE%/*}"
earlier="$(cat "${RESTORE_STATE}" 2>/dev/null || true)"
{
  printf 'archive %s, previous tree at %s, started %s\n' "${archive}" "${aside}" "$(date -Is)"
  [[ -z "${earlier}" ]] || printf '%s\n' "${earlier}"
} > "${RESTORE_STATE}.new"
mv "${RESTORE_STATE}.new" "${RESTORE_STATE}"
restoring=true
mv "${CONFIG_ROOT}" "${aside}"
install -d -o "${PUID}" -g "${PGID}" -m 0750 "${CONFIG_ROOT}"
# Each file and directory with the owner and mode it had, by number, as
# backup.sh recorded them: 33 for linkding's and Monica's, the stack's for the
# rest. A blanket chown would lock out whichever container writes as another.
tar -C "${CONFIG_ROOT}" --numeric-owner --same-owner --same-permissions -xf "${scratch}/config.tar"
# The snapshots, each where its live database was, as the owner and mode
# OWNERS gives it. Into the tree just unpacked, walked by descriptor and never
# through a link: it is as the containers left it, links included.
python3 - "${CONFIG_ROOT}" "${scratch}/sqlite" "${scratch}/OWNERS" <<'PLACE'
import os, shutil, sys
root, snaps, owners_file = sys.argv[1:]
top = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
placed = 0
for line in open(owners_file):
    uid, gid, mode, rel = line.rstrip("\n").split(" ", 3)
    parts = rel[2:].split("/")
    fd = os.dup(top)
    try:
        for name in parts[:-1]:
            below = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            os.close(fd)
            fd = below
        # config.tar left out the live file and its journals, so nothing is
        # there; something that is was not put there by this restore.
        out = os.open(parts[-1], os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=fd)
    except OSError as exc:
        sys.exit(f"FAIL {rel}: {exc.strerror} - its snapshot was not put back")
    finally:
        os.close(fd)
    with open(os.path.join(snaps, *parts), "rb") as src, os.fdopen(out, "wb") as dst:
        shutil.copyfileobj(src, dst)
        os.fchown(dst.fileno(), int(uid), int(gid))
        os.fchmod(dst.fileno(), int(mode, 8))
    placed += 1
print(f"sqlite: {placed} databases put back, each as its owner")
PLACE
recorded="$(stat -c %u:%g "${CONFIG_ROOT}")"
if [[ "${recorded}" != "${PUID}:${PGID}" ]]; then
  echo "note: the archive's CONFIG_ROOT belonged to ${recorded}, and PUID:PGID is ${PUID}:${PGID} now."
  echo "      Its files keep the owners they had; host-prep.sh puts each tree's top back below."
fi
./scripts/host-prep.sh >/dev/null
echo "Previous tree kept at ${aside}."

# The database data directories were never archived: a tar of a live one is
# torn. Each server starts empty and takes its dump once it has settled. The
# image's first start answers on its socket from a temporary server it then
# stops (docker-entrypoint.sh, docker_temp_server_start, in both images),
# which listens on no TCP address, so each probe asks over TCP. Only the
# database's own container is started, so its app reads nothing until the
# load is done.
# shellcheck disable=SC2016  # its single-quoted scripts run in the container
restore_db() {
  local container="$1" engine="$2" user="$3" db="$4" name="$5" profile="$6"
  local service="${container#personal-}" dump probe tries=0
  case "${engine}" in
    postgres) dump="${scratch}/postgres/${name}.dump"
              probe=(pg_isready -q -h 127.0.0.1 -U "${user}" -d "${db}") ;;
    mariadb)  dump="${scratch}/mariadb/${name}.sql"
              probe=(sh -c 'MYSQL_PWD="${MARIADB_PASSWORD}" mariadb -h 127.0.0.1 -u "$1" -e "SELECT 1" "$2"' sh "${user}" "${db}") ;;
  esac
  [[ -f "${dump}" ]] || return 0
  # Named, a service starts whether its profile is on or not.
  docker compose up -d "${service}"
  until docker exec "${container}" "${probe[@]}" >/dev/null 2>&1; do
    (( ++tries < 60 )) || { echo "FAIL ${container} never settled: ${probe[*]}" >&2; exit 1; }
    sleep 5
  done
  case "${engine}" in
    # One transaction, so a load that fails commits nothing.
    postgres)
      docker exec -i "${container}" pg_restore --clean --if-exists --single-transaction -U "${user}" -d "${db}" < "${dump}" ||
        { echo "FAIL $(basename "${dump}") did not load, and none of it was committed" >&2; exit 1; } ;;
    # MariaDB commits each table's definition as it makes it, so a load that
    # fails leaves the tables it reached; running the restore again starts
    # from an empty server.
    mariadb)
      docker exec -i "${container}" sh -c 'MYSQL_PWD="${MARIADB_PASSWORD}" exec mariadb -u "$1" "$2"' sh "${user}" "${db}" < "${dump}" ||
        { echo "FAIL $(basename "${dump}") did not load completely" >&2; exit 1; } ;;
  esac
  echo "${engine}: $(basename "${dump}") restored"
  # A database whose profile is off is loaded all the same, ready for the
  # day it is on, and not left running.
  if [[ -n "${profile}" ]] && ! profile_on "${profile}"; then
    docker compose rm -s -f "${service}"
  fi
}
for row in "${PERSONAL_DATABASES[@]}"; do
  IFS='|' read -r container engine user db name profile <<<"${row}"
  restore_db "${container}" "${engine}" "${user}" "${db}" "${name}" "${profile}"
done

if [[ -n "${SUDO_USER:-}" ]] && command -v sudo >/dev/null; then
  sudo -u "${SUDO_USER}" docker compose up -d
else
  docker compose up -d
fi
rm -f "${RESTORE_STATE}"
# finish starts personal-household.timer again, as it was.
restoring=false
echo "Restored. Check the apps, then remove ${aside} once satisfied."
if [[ -n "${earlier}" ]]; then
  echo "An earlier restore that did not finish set aside the tree before it, which holds the stack"
  echo "as it was before either: ${earlier//$'\n'/; }"
fi
