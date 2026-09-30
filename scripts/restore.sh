#!/usr/bin/env bash
# Restores a backup, or proves one can be restored without touching the running
# gateway.
#
#   ./scripts/restore.sh --drill              verify the newest backup
#   ./scripts/restore.sh --drill --from DIR   verify a specific one
#   ./scripts/restore.sh --from DIR --yes     actually restore it
#       add --no-standby                      ...even when no standby can take DNS
#
# The drill is the point. An untested backup is a belief, not a recovery plan,
# and the failure it hides — an Authentik dump that cannot be replayed — is
# only discovered on the day it is needed. Run it from a timer, weekly.
#
# A real restore stops AdGuard, so it hands DNS_VIP to the standby first and
# refuses when the standby does not answer: without it every LAN client loses
# DNS for the whole restore, which has to be asked for with --no-standby. With
# failover off there is no standby to ask, and the restore says so and goes on.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

DEST="${BACKUP_DEST:-/srv/backup/gateway}"
FROM=""
DRILL=0
ASSUME_YES=0
NO_STANDBY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --drill) DRILL=1 ;;
    --yes|-y) ASSUME_YES=1 ;;
    --no-standby) NO_STANDBY=1 ;;
    --from) FROM="${2:?--from needs a directory}"; shift ;;
    --dest) DEST="${2:?--dest needs a directory}"; shift ;;
    -h|--help) sed -n '2,17p' "$0" | sed 's/^# \?//'; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
  shift
done

# backup.sh creates this tree as root at mode 0700, so an operator running the
# drill unprivileged cannot read it. Say that, rather than reporting no backup:
# under pipefail a denied find used to kill the script before any message.
[[ -d "${DEST}" ]] || { echo "No backup directory at ${DEST}." >&2; exit 1; }
if [[ ! -r "${DEST}" || ! -x "${DEST}" ]]; then
  echo "Cannot read ${DEST} as $(id -un) — the backup tree is root-owned." >&2
  echo "Run this with sudo (make backup, make drill and make restore all do)." >&2
  exit 1
fi

if [[ -z "${FROM}" ]]; then
  FROM="$(find "${DEST}" -maxdepth 1 -type d -name '20*' | sort -r | head -n1)"
  [[ -n "${FROM}" ]] || { echo "No backup found under ${DEST}." >&2; exit 1; }
fi
if [[ ! -r "${FROM}" ]]; then
  echo "Cannot read ${FROM} as $(id -un) — run with sudo." >&2
  exit 1
fi
[[ -f "${FROM}/MANIFEST" ]] || { echo "${FROM} has no MANIFEST — not a backup." >&2; exit 1; }

# shellcheck disable=SC1091
mapfile -t VOLUMES < <(sed -n 's/^volumes=//p' "${FROM}/MANIFEST" | tr ' ' '\n' | sed '/^$/d')
PG_IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*\(postgres:[^[:space:]]*\)$/\1/p' \
            "${ROOT}/stacks/identity.yaml" | head -n1)"
: "${PG_IMAGE:=postgres:18-alpine}"
# The mount target moves with the major: 18 refuses to start with a volume at
# 16's /var/lib/postgresql/data. Read from the same file as the image, so a
# drill cannot pair one major's image with another's path.
PG_MOUNT="$(sed -n 's/^[[:space:]]*-[[:space:]]*authentik-db:\(\/[^[:space:]:]*\).*$/\1/p' \
            "${ROOT}/stacks/identity.yaml" | head -n1)"
: "${PG_MOUNT:=/var/lib/postgresql}"

fail=0
step() { printf '\n==> %s\n' "$1"; }
ok()   { printf '    ok    %s\n' "$1"; }
err()  { printf '    FAIL  %s\n' "$1"; fail=1; }

echo "Backup:   ${FROM}"
sed 's/^/          /' "${FROM}/MANIFEST"

step "Verifying checksums"
if (cd "${FROM}" && sha256sum --quiet -c SHA256SUMS); then
  ok "every artefact matches SHA256SUMS"
else
  err "checksum mismatch — the backup is damaged"
  exit 1
fi

step "Checking each volume archive is readable and non-empty"
for vol in "${VOLUMES[@]}"; do
  archive="${FROM}/${vol}.tar.gz"
  if [[ ! -f "${archive}" ]]; then
    err "${vol}: archive missing"
    continue
  fi
  # The listing is captured rather than piped. `tar tzf ... | grep -q PATTERN`
  # inverts under pipefail: grep exits at the first match, tar takes SIGPIPE and
  # exits 141, and the pipeline reports failure - so an archive that DOES carry
  # the thing being looked for reads as clean. That is the wrong way round for
  # every assertion below.
  mapfile -t members < <(tar tzf "${archive}")
  entries=${#members[@]}
  if [[ "${entries}" -lt 2 ]]; then
    err "${vol}: archive contains ${entries} entries"
  else
    ok "${vol}: ${entries}+ entries"
  fi

  # backup.sh excludes each live SQLite database from its archive and snapshots
  # it separately. If an exclusion is ever dropped, the archive silently goes
  # back to carrying a torn copy that restores and is wrong - so the absence is
  # asserted here rather than trusted.
  sqlite_in_volume=""
  case "${vol}" in
    gw_crowdsec_data) sqlite_in_volume=crowdsec.db ;;
    gw_wg_easy)       sqlite_in_volume=wg-easy.db ;;
  esac
  if [[ -n "${sqlite_in_volume}" ]]; then
    hot=0
    for member in "${members[@]}"; do
      if [[ "${member}" == *"${sqlite_in_volume}"* ]]; then hot=1; break; fi
    done
    if [[ "${hot}" -eq 1 ]]; then
      err "${vol}: archive carries a hot copy of ${sqlite_in_volume} — see backup.sh"
    else
      ok "${vol}: no hot copy of ${sqlite_in_volume} in the archive"
    fi
  fi
done

# ---------------------------------------------------------------------------
# The CrowdSec database is beside the archives, not inside one: a rollback-
# journal SQLite database copied while the LAPI writes produces a file that
# opens and is wrong. Checked in both modes, because a real restore should
# refuse a damaged snapshot as readily as a drill should report one.
# ---------------------------------------------------------------------------
step "Checking the CrowdSec database snapshot"
manifest_db="$(sed -n 's/^crowdsec_db=//p' "${FROM}/MANIFEST")"
if [[ -z "${manifest_db}" ]]; then
  err "MANIFEST has no crowdsec_db line — this backup predates the snapshot and"
  printf '      its gw_crowdsec_data archive contains an unverifiable hot copy\n'
elif [[ "${manifest_db}" == absent* ]]; then
  ok "no CrowdSec database existed when this backup was taken"
elif [[ ! -f "${FROM}/crowdsec.db" ]]; then
  err "MANIFEST records '${manifest_db}' but crowdsec.db is not in the backup"
# 2>&1 because every verdict below is reported through sys.exit(), which writes
# to stderr - without it a failing check would set fail=1 and print no reason.
elif ! summary="$(python3 - "${FROM}/crowdsec.db" 2>&1 <<'VERIFY'
import sqlite3, sys

# mode=ro: a snapshot has no journal to replay, and a verification step has no
# business being able to write to the thing it is verifying. It also cannot
# create a missing file, so a wrong path fails here instead of reporting an
# empty database as sound.
try:
    con = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)

    verdict = con.execute("PRAGMA integrity_check").fetchone()[0]
    if verdict != "ok":
        sys.exit(f"integrity_check: {verdict}")

    violations = con.execute("PRAGMA foreign_key_check").fetchall()
    if violations:
        sys.exit(f"foreign_key_check: {len(violations)} violations")

    present = {r[0] for r in con.execute(
        "select name from sqlite_master where type = 'table'")}
    # The four the gateway cannot be rebuilt without: who is banned, why, which
    # agent reported it, and which bouncers are registered to enforce it.
    missing = {"alerts", "decisions", "machines", "bouncers"} - present
    if missing:
        sys.exit("tables missing: " + ", ".join(sorted(missing)))

    counts = {t: con.execute(f"select count(*) from {t}").fetchone()[0]
              for t in ("decisions", "machines", "bouncers")}
except sqlite3.Error as exc:
    # A torn copy usually fails here rather than at integrity_check: it does not
    # open at all. Reported as one line, because a traceback in the drill output
    # buries the six other checks around it.
    sys.exit(f"{type(exc).__name__}: {exc}")

print("%d tables; %d decisions, %d machines, %d bouncers" % (
    len(present), counts["decisions"], counts["machines"], counts["bouncers"]))
VERIFY
)"; then
  err "crowdsec.db is not restorable: ${summary}"
else
  ok "crowdsec.db: ${summary}"
fi

# wg-easy's database, the same way: beside the archive, verified in both modes.
# It holds the server's private key and every peer's, so a backup that cannot
# replay it cannot bring back a single tunnel.
step "Checking the wg-easy database snapshot"
manifest_wg="$(sed -n 's/^wg_easy_db=//p' "${FROM}/MANIFEST")"
if [[ -z "${manifest_wg}" ]]; then
  ok "no wg_easy_db line — this backup predates wg-easy 15, whose state was a JSON file in the archive"
elif [[ "${manifest_wg}" == absent* ]]; then
  ok "no wg-easy database existed when this backup was taken"
elif [[ ! -f "${FROM}/wg-easy.db" ]]; then
  err "MANIFEST records '${manifest_wg}' but wg-easy.db is not in the backup"
elif ! wg_summary="$(python3 - "${FROM}/wg-easy.db" 2>&1 <<'VERIFY'
import sqlite3, sys

try:
    con = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
    verdict = con.execute("PRAGMA integrity_check").fetchone()[0]
    if verdict != "ok":
        sys.exit(f"integrity_check: {verdict}")
    present = {r[0] for r in con.execute(
        "select name from sqlite_master where type = 'table'")}
    missing = {"general_table", "users_table", "interfaces_table", "clients_table",
               "user_configs_table", "hooks_table"} - present
    if missing:
        sys.exit("tables missing: " + ", ".join(sorted(missing)))
    users = con.execute("select count(*) from users_table").fetchone()[0]
    step = con.execute("select setup_step from general_table").fetchone()[0]
    clients = con.execute("select count(*) from clients_table").fetchone()[0]
    # The migration seeds '---default---'; Startup() replaces it with a real
    # key only after setup has been marked done.
    keyed = con.execute("select count(*) from interfaces_table where name = 'wg0' "
                        "and private_key not in ('', '---default---') and length(private_key) = 44").fetchone()[0]
except sqlite3.Error as exc:
    sys.exit(f"{type(exc).__name__}: {exc}")

# A database whose setup never finished restores a wizard that creates the
# administrator for whoever reaches it first; one with no server key restores
# a tunnel no peer can reach.
if users == 0 or step != 0:
    sys.exit(f"setup incomplete (setup_step {step}, {users} users) - it would restore an open setup wizard")
if keyed == 0:
    sys.exit("no interface private key")
print(f"{users} user(s), {clients} peer(s), server key present")
VERIFY
)"; then
  err "wg-easy.db is not restorable: ${wg_summary}"
else
  ok "wg-easy.db: ${wg_summary}"
fi

# ---------------------------------------------------------------------------
# Drill: replay the Postgres dump into a throwaway instance and assert that
# Authentik's own tables come back populated. Nothing running is touched.
# ---------------------------------------------------------------------------
if [[ ${DRILL} -eq 1 ]]; then
  DRILL_CONTAINER=gw-restore-drill-postgres
  DRILL_VOLUME=gw_restore_drill_db

  cleanup_drill() {
    # -v: when the image and the mount disagree, the image's own VOLUME lands
    # on an anonymous volume, which would otherwise be left behind every week.
    docker rm -f -v "${DRILL_CONTAINER}" >/dev/null 2>&1 || true
    docker volume rm -f "${DRILL_VOLUME}" >/dev/null 2>&1 || true
  }
  trap cleanup_drill EXIT
  cleanup_drill

  step "Replaying the Authentik dump into a throwaway ${PG_IMAGE}"
  docker volume create "${DRILL_VOLUME}" >/dev/null
  docker run -d --name "${DRILL_CONTAINER}" \
    --network none \
    -e POSTGRES_DB=authentik \
    -e POSTGRES_USER=authentik \
    -e POSTGRES_PASSWORD=drill \
    -v "${DRILL_VOLUME}:${PG_MOUNT}" \
    "${PG_IMAGE}" >/dev/null

  for _ in $(seq 1 60); do
    docker exec "${DRILL_CONTAINER}" pg_isready -U authentik -d authentik >/dev/null 2>&1 && break
    sleep 1
  done
  if ! docker exec "${DRILL_CONTAINER}" pg_isready -U authentik -d authentik >/dev/null 2>&1; then
    err "the throwaway database never became ready"
    exit 1
  fi

  if gzip -dc "${FROM}/authentik.sql.gz" |
     docker exec -i "${DRILL_CONTAINER}" \
       psql -v ON_ERROR_STOP=1 -q -U authentik -d authentik >/dev/null; then
    ok "dump replayed without error"
  else
    err "the dump could not be replayed — this backup would not restore"
    exit 1
  fi

  step "Asserting the restored database is actually usable"
  query() {
    docker exec "${DRILL_CONTAINER}" psql -tAX -U authentik -d authentik -c "$1" 2>/dev/null | tr -d ' '
  }

  tables="$(query "select count(*) from information_schema.tables where table_schema='public'")"
  if [[ "${tables:-0}" -gt 50 ]]; then
    ok "${tables} tables present"
  else
    err "only ${tables:-0} tables restored — expected the full Authentik schema"
  fi

  for check in \
      "authentik_core_user:select count(*) from authentik_core_user" \
      "authentik_core_application:select count(*) from authentik_core_application" \
      "authentik_flows_flow:select count(*) from authentik_flows_flow"; do
    name="${check%%:*}"
    count="$(query "${check#*:}")"
    if [[ -z "${count}" ]]; then
      err "${name}: table absent"
    elif [[ "${count}" -eq 0 ]]; then
      err "${name}: restored but empty"
    else
      ok "${name}: ${count} rows"
    fi
  done

  cleanup_drill
  trap - EXIT

  if [[ ${fail} -eq 0 ]]; then
    echo
    echo "Drill passed: ${FROM} can be restored."
  else
    echo
    echo "Drill FAILED: ${FROM} would not restore cleanly."
  fi
  exit "${fail}"
fi

# ---------------------------------------------------------------------------
# Real restore. Destructive, and stops the gateway while it runs.
# ---------------------------------------------------------------------------
[[ ${fail} -eq 0 ]] || { echo "Refusing to restore from a backup that failed verification."; exit 1; }

cat <<WARN

This will REPLACE the contents of these volumes with the backup:

  ${VOLUMES[*]}

and replay the Authentik database over the live one. The gateway will be down
for the duration, and any change made since ${FROM##*/} is lost.
WARN

if [[ ${ASSUME_YES} -ne 1 ]]; then
  read -r -p "Type 'restore' to proceed: " answer
  [[ "${answer}" == "restore" ]] || { echo "Aborted."; exit 1; }
fi

# A dump taken from a newer Authentik than the one about to receive it is not
# restorable: upstream supports no downgrade, and nothing else here would stop
# it - the replay itself succeeds and leaves the schema ahead of the code.
# Same or older is fine; the container migrates forward on start. The drill
# replays into a throwaway Postgres and never meets this, so it gates only a
# real restore.
dump_tag="$(sed -n 's/^authentik_tag=//p' "${FROM}/MANIFEST")"
if [[ -n "${dump_tag}" && "${dump_tag}" != "${AUTHENTIK_TAG}" ]]; then
  if [[ "$(printf '%s\n%s\n' "${dump_tag}" "${AUTHENTIK_TAG}" | sort -V | tail -n1)" == "${dump_tag}" ]]; then
    echo "This backup's Authentik dump is from ${dump_tag}; .env pins ${AUTHENTIK_TAG}, which is older." >&2
    echo "Authentik does not support downgrading. Set AUTHENTIK_TAG=${dump_tag} (or newer) first." >&2
    exit 1
  fi
  echo "Note: the dump is from Authentik ${dump_tag} and ${AUTHENTIK_TAG} will migrate it forward on start."
fi

# wg-easy's schema migrates forward only, and nothing in it refuses an older
# image, so a database from a newer tag is refused here, before anything stops.
wg_pin="$(sed -n 's/^[[:space:]]*image:[[:space:]]*ghcr\.io\/wg-easy\/wg-easy:\([^[:space:]]*\)$/\1/p' \
          "${ROOT}/stacks/access.yaml" | head -n1)"
wg_dump="$(sed -n 's/^wg_easy_tag=//p' "${FROM}/MANIFEST")"
if [[ -f "${FROM}/wg-easy.db" && -z "${wg_pin}" ]]; then
  echo "Cannot read the wg-easy tag from stacks/access.yaml; refusing rather than skipping the downgrade check." >&2
  exit 1
fi
if [[ -n "${wg_dump}" && -n "${wg_pin}" && "${wg_dump}" != "${wg_pin}" &&
      "$(printf '%s\n%s\n' "${wg_dump}" "${wg_pin}" | sort -V | tail -n1)" == "${wg_dump}" ]]; then
  echo "This backup's wg-easy database is from ${wg_dump}; the stack pins ${wg_pin}, which is older." >&2
  echo "Its schema does not migrate backwards. Pin ${wg_dump} or newer first." >&2
  exit 1
fi

# pg_dump output replays into the same major or a newer one, never an older
# one: 18's dump sets transaction_timeout, which 16 rejects. Refused here,
# before the stack stops and gw_authentik_db is emptied, rather than at the
# replay, which comes after both.
dump_pg="$(sed -n 's/^postgres_major=//p' "${FROM}/MANIFEST")"
image_pg="$(sed -n 's/^postgres:\([0-9][0-9]*\).*/\1/p' <<<"${PG_IMAGE}")"
if [[ -n "${dump_pg}" && -n "${image_pg}" && "${dump_pg}" -gt "${image_pg}" ]]; then
  echo "This backup's dump was written by PostgreSQL ${dump_pg}; the stack runs ${PG_IMAGE}." >&2
  echo "A dump does not replay into an older major. Set the image to postgres:${dump_pg} or newer first." >&2
  exit 1
fi

# Stopping the stack takes AdGuard with it. Handed over, the standby answers the
# LAN throughout; if anything below fails, it keeps answering, and the exit
# message says how to take DNS back once this Pi is sound.
FAILOVER=1
[[ -z "${DNS_VIP:-}" && -z "${STANDBY_LAN_IP:-}" ]] && FAILOVER=0
if [[ ${FAILOVER} -eq 0 ]]; then
  NO_STANDBY=1
  echo
  echo "Failover is off, so no standby takes DNS: LAN DNS is down until the stack is back."
elif [[ ${NO_STANDBY} -eq 1 ]]; then
  echo
  echo "--no-standby: DNS_VIP is not handed over; LAN DNS is down until the stack is back."
else
  step "Handing DNS to the standby"
  if ! "${ROOT}/scripts/failover-ctl.sh" handover; then
    echo "The standby has not taken DNS_VIP, so the LAN would have no DNS for the whole" >&2
    echo "restore. Fix the standby (docs/07-standby.md), or accept the outage with --no-standby." >&2
    exit 1
  fi
  trap 'grep -qsx 1 /etc/keepalived/handover &&
        echo "DNS is still with the standby: make reclaim once this Pi is healthy again." >&2' EXIT
fi

step "Stopping the stack"
(cd "${ROOT}" && docker compose down)

step "Restoring volumes"
for vol in "${VOLUMES[@]}"; do
  docker volume inspect "${vol}" >/dev/null 2>&1 || docker volume create "${vol}" >/dev/null

  # The Postgres data directory is never restored from the archive. Any copy of
  # it was taken while Postgres was writing, so it is torn; the dump replayed
  # below is the authoritative artefact. Emptying the volume lets the image
  # initdb cleanly, which is exactly the state the dump expects.
  if [[ "${vol}" == gw_authentik_db ]]; then
    docker run --rm -v "${vol}:/data" alpine:3.24 \
      sh -c 'rm -rf /data/..?* /data/.[!.]* /data/* 2>/dev/null; true'
    ok "${vol}: emptied for a clean initdb (the dump is the source of truth)"
    continue
  fi

  docker run --rm \
    -v "${vol}:/data" \
    -v "${FROM}:/backup:ro" \
    alpine:3.24 \
    sh -c 'rm -rf /data/..?* /data/.[!.]* /data/* 2>/dev/null; tar xzf "/backup/'"${vol}"'.tar.gz" -C /data'
  ok "${vol}"

  # tar restores the volume root's mode from the archive, and a backup taken
  # before host-prep.sh set 0700 carries 0755, which AdGuard warns about.
  if [[ "${vol}" == gw_adguard_work ]]; then
    docker run --rm -v "${vol}:/data" alpine:3.24 chmod 0700 /data
  fi

  # The archive above deliberately has no crowdsec.db in it, so putting the
  # snapshot back is part of restoring this volume rather than an extra. Without
  # it the agent starts on an empty database: every ban is gone and every
  # bouncer - the Traefik plugin and the host firewall bouncer both - has to be
  # re-registered by hand before anything is enforced again.
  if [[ "${vol}" == gw_crowdsec_data && -f "${FROM}/crowdsec.db" ]]; then
    docker run --rm \
      -v "${vol}:/data" \
      -v "${FROM}:/backup:ro" \
      alpine:3.24 \
      sh -c 'cp /backup/crowdsec.db /data/crowdsec.db && chmod 600 /data/crowdsec.db'
    ok "${vol}: crowdsec.db restored from the SQLite snapshot"
  fi

  # Likewise wg-easy. The archive keeps wg0.conf, but wg-easy rewrites that
  # from its database on every start, so without the snapshot it is rewritten
  # from nothing.
  if [[ "${vol}" == gw_wg_easy && -f "${FROM}/wg-easy.db" ]]; then
    docker run --rm \
      -v "${vol}:/data" \
      -v "${FROM}:/backup:ro" \
      alpine:3.24 \
      sh -c 'cp /backup/wg-easy.db /data/wg-easy.db && chmod 600 /data/wg-easy.db'
    ok "${vol}: wg-easy.db restored from the SQLite snapshot"
  fi
done

step "Restoring the Authentik database"
(cd "${ROOT}" && docker compose up -d authentik-postgres)
ready=0
for _ in $(seq 1 120); do
  if docker exec gw-authentik-postgres pg_isready -U authentik -d authentik >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
if [[ "${ready}" -ne 1 ]]; then
  err "Postgres never became ready — the volumes are restored but the database is not."
  echo "      Investigate with: docker compose logs authentik-postgres" >&2
  echo "      Then re-run:      ./scripts/restore.sh --from ${FROM} --yes" >&2
  exit 1
fi
gzip -dc "${FROM}/authentik.sql.gz" |
  docker exec -i gw-authentik-postgres psql -v ON_ERROR_STOP=1 -q -U authentik -d authentik >/dev/null
ok "database replayed"

step "Bringing the gateway back up"
(cd "${ROOT}" && docker compose up -d)

if [[ ${NO_STANDBY} -eq 0 ]]; then
  trap - EXIT
  step "Taking DNS back from the standby"
  "${ROOT}/scripts/failover-ctl.sh" reclaim ||
    echo "      Could not clear the handover flag; run 'make reclaim'." >&2
fi

cat <<'DONE'

Restored. Two things are not in the backup and may need attention:

  - .env, unless BACKUP_AGE_RECIPIENT was set when the backup was taken
    (decrypt with: age -d -i <key> env.age > .env)
  - the router's configuration, which lives on the router: router.age, when
    MANIFEST records one, is its last export (age -d -i <key> router.age >
    router.cfg, then restore it in the router's UI, docs/05-router.md §11)
  - the host firewall, bouncer and floating DNS address, which live outside
    Docker:
    sudo ./scripts/dmz-setup.sh && sudo ./scripts/bouncer-setup.sh &&
      sudo ./scripts/failover-setup.sh

And, with failover on, push the restored AdGuard settings to the standby, which
also proves the restored AdGuard still accepts ADGUARD_USER/ADGUARD_PASSWORD:

  make standby-sync
DONE
