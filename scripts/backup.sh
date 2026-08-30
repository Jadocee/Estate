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

for vol in "${VOLUMES[@]}"; do
  docker run --rm \
    -v "${vol}:/data:ro" \
    -v "${OUT}:/backup" \
    alpine:3.24 \
    tar czf "/backup/${vol}.tar.gz" -C /data .
done

# --clean --if-exists so the dump can be replayed over a populated database
# without dropping it first, which is what makes the restore drill repeatable.
docker exec gw-authentik-postgres \
  pg_dump --clean --if-exists -U authentik -d authentik | gzip > "${OUT}/authentik.sql.gz"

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
env=${env_state}
MANIFEST

# Checksums cover the manifest too: a truncated volume list would otherwise let
# the drill verify fewer archives than the backup actually contains and still
# report a pass.
( cd "${OUT}" && sha256sum ./*.tar.gz ./authentik.sql.gz MANIFEST > SHA256SUMS )

# Only now does it become a backup, as far as the drill is concerned.
mv "${OUT}" "${FINAL}"
OUT="${FINAL}"
trap - ERR INT TERM

# Keep 15: tail -n +N starts printing at the Nth line, so deleting from +16
# leaves fifteen. The documented count and this number must agree.
find "${DEST}" -maxdepth 1 -type d -name '20*' | sort -r | tail -n +16 | xargs -r rm -rf

echo "Backup written to ${OUT}"
echo "Verify it with: ./scripts/restore.sh --drill --from ${OUT}"
