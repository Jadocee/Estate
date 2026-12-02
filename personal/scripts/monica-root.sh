#!/usr/bin/env bash
# Gives MariaDB's root the password .env holds, MONICA_DB_ROOT_PASSWORD, for
# a database whose root still has an older one: the value lost from .env and
# a new one set by hand, as docs/05-operations.md says. MariaDB reads
# MARIADB_ROOT_PASSWORD only when its data directory is first made, so the
# new value starts the stack while root keeps the old.
#
# This is MariaDB's own reset. The server is started once as the service
# runs it, its image, account and read-only root, but without its grant
# tables and with no network, on a socket in this run's own tmpfs, where
# nothing else reaches it. The grant tables are loaded again, root's
# password is set as the image's first start set it, root signs in with it,
# and the server stops. Monica and its scheduler stop with the database for
# that minute and start again after, whatever the reset did. Monica's own
# account and its data are not touched.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"
[[ -n "${MONICA_DB_ROOT_PASSWORD:-}" ]] ||
  { echo "MONICA_DB_ROOT_PASSWORD is empty in .env: set the value root is to have first" >&2; exit 1; }
[[ -d "${CONFIG_ROOT}/monica-db/mysql" ]] ||
  { echo "${CONFIG_ROOT}/monica-db holds no database, so there is no root to reset" >&2; exit 1; }
# No backup dumps the database while it is down, nor a drill or a restore
# runs beside this.
backup_lock 0

# Run in the container by bash, from the image's entrypoint, which runs
# anything but the server as it is given. The password is read from the
# service's environment and reaches the server on stdin, never on a command
# line, escaped as the image's entrypoint escapes it
# (docker_sql_escape_string_literal).
reset="$(cat <<'RESET'
set -eu
s=/run/mysqld/reset.sock
mariadbd --skip-grant-tables --skip-networking --socket="$s" --log-error=/tmp/reset.log &
pid=$!
tries=0
until mariadb --socket="$s" -e "SELECT 1" >/dev/null 2>&1; do
  if ! kill -0 "$pid" 2>/dev/null || (( ++tries > 60 )); then
    echo "the server did not start without its grant tables:" >&2
    tail -n 20 /tmp/reset.log >&2
    kill "$pid" 2>/dev/null
    exit 1
  fi
  sleep 1
done
pw="${MARIADB_ROOT_PASSWORD//\\/\\\\}"
pw="${pw//$'\n'/\\n}"
pw="${pw//\'/\\\'}"
printf "FLUSH PRIVILEGES;\nSET PASSWORD FOR 'root'@'localhost' = PASSWORD('%s');\n" "$pw" | mariadb --socket="$s"
got="$(MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb --socket="$s" -u root -N -e "SELECT CURRENT_USER()")"
MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb-admin --socket="$s" -u root shutdown
wait "$pid"
[[ "$got" == root@localhost ]] || { echo "root did not sign in with the new password" >&2; exit 1; }
echo "root@localhost signs in with MONICA_DB_ROOT_PASSWORD"
RESET
)"

held=()
for svc in monica monica-scheduler monica-db; do
  [[ -e "$(stack_unit_dir)/personal-${svc}.container" ]] && held+=("${svc}")
done
(( ${#held[@]} == 0 )) || "${ROOT}/../tools/stack.sh" "${ROOT}" down "${held[@]}"
rc=0
stack_run -- monica-db bash -c "${reset}" || rc=$?
if (( ${#held[@]} )); then
  "${ROOT}/../tools/stack.sh" "${ROOT}" up "${held[@]}" || rc=1
fi
if (( rc != 0 )); then
  echo "FAIL root's password was NOT reset. The database runs as before, root on its old password." >&2
  exit "${rc}"
fi
echo "Done: root's password is MONICA_DB_ROOT_PASSWORD's, and Monica's database runs again."
