#!/usr/bin/env bash
set -euo pipefail

DEST="${1:-/srv/backup/gateway}"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="${DEST}/${STAMP}"
mkdir -p "${OUT}"

VOLUMES=(
  gw_traefik_acme
  gw_adguard_conf
  gw_authentik_db
  gw_authentik_media
  gw_crowdsec_config
  gw_crowdsec_data
  gw_wg_easy
)

for vol in "${VOLUMES[@]}"; do
  docker run --rm \
    -v "${vol}:/data:ro" \
    -v "${OUT}:/backup" \
    alpine:3.20 \
    tar czf "/backup/${vol}.tar.gz" -C /data .
done

docker exec gw-authentik-postgres \
  pg_dump -U authentik -d authentik | gzip > "${OUT}/authentik.sql.gz"

cp "$(dirname "$0")/../.env" "${OUT}/env.backup"
chmod 600 "${OUT}/env.backup"

find "${DEST}" -maxdepth 1 -type d -name '20*' | sort -r | tail -n +15 | xargs -r rm -rf

echo "Backup written to ${OUT}"
