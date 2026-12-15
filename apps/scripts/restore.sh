#!/usr/bin/env bash
# Restores CONFIG_ROOT from a backup.sh archive, or proves one would restore.
#
#   --drill [ARCHIVE]   non-destructive: unpack the newest archive (or the one
#                       named) into a scratch directory, check every checksum,
#                       open every database, and hold the archive to what its
#                       own record says it must hold. Run weekly by
#                       apps-drill.timer.
#   ARCHIVE             stop the stack, move CONFIG_ROOT aside, unpack the
#                       archive in its place, and start the stack again.
#
# An untested backup is a belief: the drill is what turns the nightly archive
# into evidence, and it runs unattended because it touches nothing live.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"
require_backup_dest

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
# can come before any backup, and unpacks in here.
install -d -m 0700 "${BACKUP_DEST}"
archive="${1:-}"
if [[ -z "${archive}" ]]; then
  archive="$(find "${BACKUP_DEST}" -maxdepth 1 -name "${APPS_ARCHIVE}" | sort | tail -n1)"
  [[ -n "${archive}" ]] || { echo "No backup found in ${BACKUP_DEST}." >&2; exit 1; }
  [[ "${mode}" == "drill" ]] || { echo "Name the archive to restore. The newest is ${archive}." >&2; exit 2; }
fi
[[ -f "${archive}" ]] || { echo "${archive} does not exist." >&2; exit 1; }

# Unpacked beside the archives, where backup.sh stages: on Debian 13 /tmp is a
# tmpfs of half the VM's memory (systemd's tmp.mount), smaller than an archive
# can grow, and held in RAM beside the running stack.
scratch="$(mktemp -d "${BACKUP_DEST}/.unpack-XXXXXX")"
trap 'rm -rf "${scratch}"' EXIT
tar -C "${scratch}" -xzf "${archive}"
(cd "${scratch}" && sha256sum --quiet -c MANIFEST) || { echo "FAIL checksums in ${archive}" >&2; exit 1; }

# The checksums vouch only for what MANIFEST lists, and an archive cut down
# before it was summed would list less. backup.sh writes each of these every
# time, whatever runs: .env in one form or the other, and SearXNG's settings,
# as SearXNG always runs.
for f in config.tar PROFILES OWNERS static/searxng/settings.yml; do
  [[ -f "${scratch}/${f}" ]] || { echo "FAIL ${archive} holds no ${f}, which backup.sh writes into every archive" >&2; exit 1; }
done
[[ -f "${scratch}/env.age" || -f "${scratch}/env.names" ]] ||
  { echo "FAIL ${archive} holds .env in neither form, env.age or env.names" >&2; exit 1; }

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
sys.exit(1 if bad else 0)
CHECK

# media/ fails an archive with no database at all. Here one is
# whole without any while no optional profile is on. What stands in for that
# check is the archive's own record of the profiles it was made with: each
# database lib.sh's APPS_DATABASES ties to one of them must be among those
# just opened.
archived="$(sed -n 's/^COMPOSE_PROFILES=//p' "${scratch}/PROFILES")"
for row in "${APPS_DATABASES[@]}"; do
  profile="${row%%|*}" db="${row#*|}"
  if COMPOSE_PROFILES="${archived}" profile_on "${profile}" && [[ ! -f "${scratch}/sqlite/${db}" ]]; then
    echo "FAIL ${archive} was made with the ${profile} profile on, and holds no sqlite/${db}" >&2
    exit 1
  fi
done
echo "profiles when archived: ${archived:-none}, and every database they need is there"

# The restore below gives every file to PUID:PGID, which is right only while
# every file belonged to that account: one that did not is something a
# container writes as another, or a copy made by hand as root, and the
# restore would change its owner without a word. OWNERS names the account
# and each tree's owner, and config.tar records every file's, so both are
# held to the account, and a stranger fails the drill by name.
python3 -I - "${scratch}/OWNERS" "${scratch}/config.tar" <<'OWNERS'
import sys, tarfile
lines = open(sys.argv[1]).read().splitlines()
account = lines[0].split()[1] if lines and lines[0].startswith("account ") else None
if account is None:
    sys.exit("FAIL OWNERS names no account")
others = [line for line in lines[1:] if line.split(" ", 1)[0] != account]
for line in others:
    owner, mode, path = line.split(" ", 2)
    print(f"FAIL {path} belonged to {owner}, not the stack's account {account}: restore.sh would give it to"
          " PUID:PGID", file=sys.stderr)
strangers, count = [], 0
with tarfile.open(sys.argv[2]) as archive:
    for member in archive:
        count += 1
        if f"{member.uid}:{member.gid}" != account:
            strangers.append(f"{member.name} ({member.uid}:{member.gid})")
for name in strangers[:10]:
    print(f"FAIL config.tar holds {name}, not the stack's account {account}'s: restore.sh would give it to"
          " PUID:PGID", file=sys.stderr)
if len(strangers) > 10:
    print(f"FAIL and {len(strangers) - 10} more files of other owners in config.tar", file=sys.stderr)
if others or strangers:
    sys.exit(1)
print(f"owners: every tree, and all {count} entries in config.tar, belonged to {account}")
OWNERS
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
"${ROOT}/../tools/stack.sh" "${ROOT}" down
aside="${CONFIG_ROOT}.pre-restore-$(date +%Y%m%d-%H%M%S)"
# From here until the tree is whole, a backup would archive whatever this
# left, and the drill would pass it as the newest.
# 0755, as host-prep.sh makes it: it holds the stack's account's home, and
# 0700 would lock the account out of its own Podman for the rest of this
# restore (observed on the personal VM's, in a test host, 2026-12-01).
install -d -m 0755 "$(dirname "${APPS_RESTORE_MARKER}")"
printf 'restore of %s, started %s, old tree at %s\n' "$(basename "${archive}")" "$(date -Is)" "${aside}" \
  > "${APPS_RESTORE_MARKER}"
mv "${CONFIG_ROOT}" "${aside}"
install -d -o "${PUID}" -g "${PGID}" -m 0750 "${CONFIG_ROOT}"
tar -C "${CONFIG_ROOT}" -xf "${scratch}/config.tar"
# Every directory keeps the mode config.tar recorded, not the one backup.sh's
# umask gave its copy among the snapshots.
cp -a --no-preserve=mode "${scratch}/sqlite/." "${CONFIG_ROOT}/"
# Every container with state runs as this account (stacks/extras.yaml), and
# the drill above has held the archive to it. The snapshots were written by
# root, and PUID may have changed since.
chown -R "${PUID}:${PGID}" "${CONFIG_ROOT}"
rm -f "${APPS_RESTORE_MARKER}"
./scripts/host-prep.sh >/dev/null
echo "Previous tree kept at ${aside}."

# The settings are the checkout's, which git holds. The archive has what ran
# when it was made. One that differs is left beside its file as .bak, which
# git ignores, rather than written over a file git tracks.
while IFS= read -r -d '' f; do
  rel="${f#"${scratch}/static/"}"
  dest="${ROOT}/config/static/${rel}"
  if ! cmp -s "${f}" "${dest}"; then
    install -D -m 0644 -o "$(stat -c %u "${ROOT}")" -g "$(stat -c %g "${ROOT}")" "${f}" "${dest}.bak"
    echo "note: config/static/${rel} differs from the archive's. Its copy is config/static/${rel}.bak"
  fi
done < <(find "${scratch}/static" -type f -print0)

"${ROOT}/../tools/stack.sh" "${ROOT}" up
echo "Restored. Check the apps, then remove ${aside} once satisfied."
