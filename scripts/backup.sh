#!/usr/bin/env bash
# Snapshots the state that cannot be rebuilt from this repository.
#
# Losing gw_authentik_db means recreating every provider, application and flow
# by hand, so the Postgres dump is the artefact that matters most. Everything
# written here is verified by scripts/restore.sh --drill.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

DEST="${1:-${BACKUP_DEST:-/srv/backup/gateway}}"
[[ "${DEST}" == /* ]] || { echo "Destination must be an absolute path." >&2; exit 1; }

# Checked before anything is written. The CrowdSec snapshot below needs it, and
# discovering a missing interpreter after ten minutes of tarring means the ERR
# trap deletes the whole run for a reason that was knowable at the start.
python3 -c 'import sqlite3' 2>/dev/null || {
  echo "python3 with the sqlite3 module is required — apt install python3" >&2
  echo "It takes the CrowdSec database snapshot; a tar of it is not restorable." >&2
  exit 1
}

STAMP="$(date +%Y%m%d-%H%M%S)"
# Staged under a name the drill's '20*' glob cannot match, and renamed into
# place only once the manifest and checksums are written. An interrupted run
# used to leave a half-finished directory that looked like the newest backup.
OUT="${DEST}/.partial-${STAMP}"
FINAL="${DEST}/${STAMP}"
mkdir -p "${OUT}"
chmod 700 "${DEST}" "${OUT}"
trap 'rm -rf "${OUT}"' ERR INT TERM

# gw_authentik_db is deliberately absent: tarring a live Postgres data directory
# produces a torn copy that is worse than useless, because it looks restorable.
# The pg_dump below is the artefact that matters, and restore.sh empties the
# volume so the image initdbs before replaying it.
VOLUMES=(
  gw_traefik_acme
  gw_adguard_conf
  gw_adguard_work
  gw_authentik_media
  gw_authentik_templates
  gw_crowdsec_config
  gw_crowdsec_data
  gw_wg_easy
)

# What tar must not pick up, per volume. gw_crowdsec_data holds a live SQLite
# database; see the snapshot below for why copying it here is worse than not
# copying it at all. The pattern is unanchored so both busybox tar (which walks
# every path component) and GNU tar match it, and the '*' covers the journal and
# any -wal/-shm alongside it: restoring a journal without its database, or a
# database without its journal, is its own corruption.
declare -A VOL_EXCLUDE=(
  [gw_crowdsec_data]='crowdsec.db*'
)

for vol in "${VOLUMES[@]}"; do
  exclude=()
  [[ -n "${VOL_EXCLUDE[${vol}]:-}" ]] && exclude=( --exclude="${VOL_EXCLUDE[${vol}]}" )
  docker run --rm \
    -v "${vol}:/data:ro" \
    -v "${OUT}:/backup" \
    alpine:3.24 \
    tar czf "/backup/${vol}.tar.gz" -C /data "${exclude[@]}" .
done

# CrowdSec's SQLite database is the one artefact here that a tar cannot copy
# safely, and the reason is specific to how it is configured: the agent IMAGE's
# own config file (upstream build/docker/config.yaml, use_wal: false - not the
# software default, which turns WAL on for a local filesystem) puts the
# database in rollback-journal mode, that line is copied into
# gw_crowdsec_config on first start and never overwritten after, and so the
# writer edits the main file in place. A tar reading it while the LAPI writes
# catches pages from two different transactions. That was measured rather than
# assumed — five of six hot copies of a live database were unopenable, while
# every online-backup snapshot was clean.
#
# The failure this closes is not "the database is lost", it is worse: a torn
# copy is a file that exists, has the right size, and restores. §7.6(b).
#
# There is no sqlite3 binary in the CrowdSec image and cscli has no export, so
# this runs on the host against the volume's real path. The agent's DSN carries
# _busy_timeout=100000, so a writer arriving mid-copy waits rather than erroring.
CROWDSEC_DB_STATE='absent — no database in gw_crowdsec_data at backup time'
EXTRA_ARTEFACTS=()
CROWDSEC_DATA="$(volume_path gw_crowdsec_data)"
if [[ -f "${CROWDSEC_DATA}/crowdsec.db" ]]; then
  python3 - "${CROWDSEC_DATA}/crowdsec.db" "${OUT}/crowdsec.db" <<'SNAPSHOT'
import sqlite3, sys

src_path, dst_path = sys.argv[1], sys.argv[2]

# mode=rw, not sqlite3.connect(path). The plain form CREATES a missing file, so
# a wrong path would produce a valid, empty database that passes every check the
# drill makes — the exact class of silent pass this snapshot exists to remove.
# rw rather than ro because only a writable open may replay a hot journal.
src = sqlite3.connect(f"file:{src_path}?mode=rw", uri=True, timeout=180)
dst = sqlite3.connect(dst_path)

# pages=-1 copies the whole database under a single read lock. Copying it in
# increments releases the lock between steps and any write in the gap restarts
# the copy from the beginning, which on a busy LAPI can loop until the timeout.
src.backup(dst, pages=-1)

verdict = dst.execute("PRAGMA integrity_check").fetchone()[0]
src.close()
dst.close()
if verdict != "ok":
    sys.exit(f"the snapshot failed integrity_check: {verdict}")
SNAPSHOT
  chmod 600 "${OUT}/crowdsec.db"
  CROWDSEC_DB_STATE='crowdsec.db (SQLite online backup, integrity_check ok)'
  EXTRA_ARTEFACTS=(./crowdsec.db)
fi

# --clean --if-exists so the dump can be replayed over a populated database
# without dropping it first, which is what makes the restore drill repeatable.
docker exec gw-authentik-postgres \
  pg_dump --clean --if-exists -U authentik -d authentik | gzip > "${OUT}/authentik.sql.gz"

# The major that wrote the dump. pg_dump output replays forward, never back -
# 18's sets transaction_timeout, which 16 rejects - so restore.sh can refuse a
# dump from a newer major before it stops anything.
pg_major=$(( $(docker exec gw-authentik-postgres psql -tAX -U authentik -d authentik -c 'show server_version_num') / 10000 ))

# .env is never archived in plaintext: it holds the Cloudflare token, the
# Postgres password and the Authentik secret key, and a backup directory is a
# far weaker place to keep them than the gateway itself.
if [[ -n "${BACKUP_AGE_RECIPIENT:-}" ]] && command -v age >/dev/null; then
  age -r "${BACKUP_AGE_RECIPIENT}" -o "${OUT}/env.age" "${ROOT}/.env"
  chmod 600 "${OUT}/env.age"
  env_state="encrypted to ${BACKUP_AGE_RECIPIENT}"
else
  sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' "${ROOT}/.env" > "${OUT}/env.variables"
  env_state="omitted — only variable names recorded"
  echo "WARNING: .env was not archived. Set BACKUP_AGE_RECIPIENT (and install age)" >&2
  echo "         to include it encrypted, or keep .env safe somewhere deliberately." >&2
fi

cat > "${OUT}/MANIFEST" <<MANIFEST
created=${STAMP}
host=$(hostname)
domain=${DOMAIN}
authentik_tag=${AUTHENTIK_TAG}
volumes=${VOLUMES[*]}
postgres_dump=authentik.sql.gz
postgres_major=${pg_major}
crowdsec_db=${CROWDSEC_DB_STATE}
env=${env_state}
MANIFEST

# Checksums cover the manifest too: a truncated volume list would otherwise let
# the drill verify fewer archives than the backup actually contains and still
# report a pass.
( cd "${OUT}" && sha256sum ./*.tar.gz ./authentik.sql.gz "${EXTRA_ARTEFACTS[@]}" MANIFEST > SHA256SUMS )

# Only now does it become a backup, as far as the drill is concerned.
mv "${OUT}" "${FINAL}"
OUT="${FINAL}"
trap - ERR INT TERM

# Keep 15: tail -n +N starts printing at the Nth line, so deleting from +16
# leaves fifteen. The documented count and this number must agree.
find "${DEST}" -maxdepth 1 -type d -name '20*' | sort -r | tail -n +16 | xargs -r rm -rf

echo "Backup written to ${OUT}"
echo "Verify it with: ./scripts/restore.sh --drill --from ${OUT}"
