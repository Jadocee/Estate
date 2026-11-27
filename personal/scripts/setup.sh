#!/usr/bin/env bash
# The install order, and the only place it exists. Run as the operator, not
# as root: the steps that need root escalate one by one, so .env stays the
# operator's and docker compose never runs as root.
#
#   ./scripts/setup.sh                 every step, in order
#   ./scripts/setup.sh --list          the steps
#   ./scripts/setup.sh --from STEP     resume after fixing something
#   ./scripts/setup.sh --only STEP     run one step
#   ./scripts/setup.sh --dry-run       print what would run
#   ./scripts/setup.sh --reload        apply a changed .env to the running stack
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
# shellcheck source=../tools/progress.sh
source "${ROOT}/../tools/progress.sh" ||
  { echo "tools/ is not checked out beside this directory: git -C ${ROOT}/.. sparse-checkout add tools" >&2; exit 1; }

STEPS=(packages preflight env validate host firewall stack household schedule backup smoke)
declare -A WHAT=(
  [packages]="Docker's engine and plugins at their pins, held, and Debian's packages at their floors (root)"
  [preflight]="the tools, the docker group, and that .env describes this host"
  [env]="generate every empty secret in .env, never one a database already holds"
  [validate]="scripts/validate.sh"
  [host]="the account, the trees, Docker's daemon.json, the networks and the OS baseline (root)"
  [firewall]="table inet personal, with a 120-second revert unless kept (root)"
  [stack]="pull the images, build the household job's, and start everything COMPOSE_PROFILES enables"
  [household]="with HOUSEHOLD_MIRROR=true, check that both budgets hold the shared model"
  [schedule]="the backup, off-VM copy, drill, smoke and household timers (root)"
  [backup]="an archive now, which smoke requires and the first drill reads (root)"
  [smoke]="prove the running stack works and does not leak (root)"
)
RELOAD_STEPS=(packages env validate host firewall stack household schedule)

mode=all from="" only="" dry=false
while (( $# )); do
  case "$1" in
    --list) for s in "${STEPS[@]}"; do printf '  %-10s %s\n' "${s}" "${WHAT[${s}]}"; done; exit 0 ;;
    --from) from="${2:?--from needs a step}"; shift ;;
    --only) only="${2:?--only needs a step}"; shift ;;
    --dry-run) dry=true ;;
    --reload) mode=reload ;;
    *) echo "unknown option: $1 (see --list)" >&2; exit 2 ;;
  esac
  shift
done

if [[ $EUID -eq 0 ]]; then
  echo "Run this as the operator, not with sudo: .env must stay yours, and the" >&2
  echo "steps that need root ask for it themselves." >&2
  exit 1
fi

as_root() { sudo "$@"; }

# --- steps ------------------------------------------------------------------
# First: every later step runs something this installs. A changed pin moves
# at the next make reload (../tools/host-packages.txt).
step_packages() {
  local tool
  tool="$(cd "${ROOT}/.." && pwd)/tools/host-packages.sh"
  if [[ ! -x "${tool}" ]]; then
    echo "tools/ is not checked out beside this directory: git -C ${ROOT}/.. sparse-checkout add tools" >&2
    return 1
  fi
  as_root "${tool}" "${ROOT}"
}

step_preflight() {
  local missing=()
  for tool in docker nft python3 curl sudo ip age; do
    command -v "${tool}" >/dev/null || missing+=("${tool}")
  done
  if (( ${#missing[@]} )); then
    echo "Missing: ${missing[*]}. The packages step installs them: ./scripts/setup.sh --only packages" >&2
    return 1
  fi
  local v
  v="$(docker compose version --short 2>/dev/null || true)"
  if [[ -z "${v}" ]]; then
    echo "docker compose (v2) is missing." >&2; return 1
  fi
  if ! python3 - "${v}" <<'VER'
import sys
parts = [int(x) for x in sys.argv[1].lstrip("v").split(".")[:2]]
sys.exit(0 if parts >= [2, 20] else 1)
VER
  then
    echo "docker compose ${v} is too old: depends_on 'restart' and 'required' need 2.20." >&2
    return 1
  fi
  if ! docker info >/dev/null 2>&1; then
    echo "$(id -un) cannot reach the Docker socket. Membership of the docker group" >&2
    echo "is root-equivalent, which is why nothing here grants it for you:" >&2
    echo "  sudo usermod -aG docker $(id -un)   # then log in again" >&2
    return 1
  fi
  if [[ ! -f .env ]]; then
    cp .env.example .env
    chmod 600 .env
    echo "Created .env from .env.example. Fill it in, then run this again." >&2
    return 1
  fi
  load_env .env
  # A file that agrees with itself can still describe another network.
  # Matched in the shell, not by ip into grep -q: under pipefail, grep leaving
  # at its first match can cost ip a SIGPIPE, which would refuse a sound host.
  if [[ "$(ip -4 -o addr show dev "${LAN_IF}" 2>/dev/null)" != *" ${VM_PERSONAL_HOST}/"* ]]; then
    echo "${LAN_IF} does not hold ${VM_PERSONAL_HOST} on this host:" >&2
    ip -4 -br addr >&2
    echo "Every port binds to VM_PERSONAL_HOST and the firewall filters LAN_IF, so both must be this VM's." >&2
    return 1
  fi
  if [[ -n "${BACKUP_OFFBOX_REMOTE:-}" ]] && ! command -v rclone >/dev/null; then
    echo "BACKUP_OFFBOX_REMOTE is set, and rclone, which copies each archive there, is missing: ./scripts/setup.sh --only packages installs it." >&2
    return 1
  fi
  echo "Preflight passed: $(docker --version), compose ${v}, ${LAN_IF} holds ${VM_PERSONAL_HOST}."
}

# A secret bound to state a database already holds is never replaced: the
# database was made with the old one, or encrypted what it holds with it, and
# a new one would not open it. Anything else is generated when empty.
step_env() {
  load_env .env
  local changed=0
  gen() {
    python3 - "$1" <<'GEN'
import secrets, string, sys
kind = sys.argv[1]
alnum = string.ascii_letters + string.digits
if kind == "hex":
    print(secrets.token_hex(16))
elif kind == "hex32":
    print(secrets.token_hex(32))
else:
    print("".join(secrets.choice(alnum) for _ in range(int(kind))))
GEN
  }
  put() {
    local key="$1" value="$2"
    # In the environment, which /proc shows only to this account and root. As
    # an argument, every local account could read it while python ran.
    PUT_VALUE="${value}" python3 - .env "${key}" <<'PUT'
import os, sys
path, key = sys.argv[1:]
value = os.environ["PUT_VALUE"]
lines = open(path).read().splitlines()
for i, line in enumerate(lines):
    if line.startswith(key + "="):
        lines[i] = f"{key}={value}"
        break
else:
    lines.append(f"{key}={value}")
open(path, "w").write("\n".join(lines) + "\n")
PUT
    # load_env exported the empty value, and the stack step's Compose takes
    # this process's environment over .env.
    export "${key}=${value}"
    changed=1
  }
  # Whether an app has left state at the path, asked as root and answered in
  # words: sudo exits 1 when it cannot authenticate, as test does for a
  # missing path, so no answer stops the step.
  state() {
    local answer
    answer="$(as_root sh -c "if $1; then echo yes; else echo no; fi" sh "$2")" || true
    case "${answer}" in
      yes|no) echo "${answer}" ;;
      *) echo "sudo failed, so whether $2 holds state is unknown. Nothing was generated over it." >&2
         return 1 ;;
    esac
  }
  # A secret a database took, or encrypted its data with, when it was made:
  # generated only while that database's data directory is empty. Each is
  # needed whether or not its service runs, as Compose reads every stack file.
  bound() {
    local key="$1" dir="$2" kind="$3" why="$4" held
    [[ -z "${!key:-}" ]] || return 0
    held="$(state '[ -n "$(ls -A "$1" 2>/dev/null)" ]' "${CONFIG_ROOT}/${dir}")" || return 1
    if [[ "${held}" == yes ]]; then
      echo "${CONFIG_ROOT}/${dir} holds a database, and ${key} is empty: ${why}" >&2
      echo "Put the old value back from the .env it was made with. Each archive holds one, encrypted" >&2
      echo "(docs/05-operations.md, Backups). Or remove that directory to start the database afresh." >&2
      return 1
    fi
    put "${key}" "$(gen "${kind}")"
    echo "generated ${key}"
  }
  unbound() {
    local key="$1" kind="$2"
    [[ -z "${!key:-}" ]] || return 0
    put "${key}" "$(gen "${kind}")"
    echo "generated ${key}"
  }

  # Hex, as it sits inside Ghostfolio's DATABASE_URL, where anything else
  # would need escaping.
  bound GHOSTFOLIO_DB_PASSWORD ghostfolio-db hex \
    "Postgres took it when it made the database, and no other opens it."
  bound GHOSTFOLIO_ACCESS_TOKEN_SALT ghostfolio-db hex32 \
    "Ghostfolio hashed each account's security token with it, and another refuses every one."
  unbound GHOSTFOLIO_REDIS_PASSWORD hex
  unbound GHOSTFOLIO_JWT_SECRET 48
  # Thirty-two characters, the length Laravel's AES-256-CBC takes as it is.
  bound MONICA_APP_KEY monica-db 32 \
    "Monica encrypted the second factors and address-book passwords with it, and another opens none."
  bound MONICA_DB_PASSWORD monica-db 32 \
    "MariaDB took it when it made the database, and no other opens it."
  bound MONICA_DB_ROOT_PASSWORD monica-db 32 \
    "MariaDB gave it to root when it made the database. Monica never signs in as root: a new value set by hand starts the stack, and root keeps the old one."
  unbound MONICA_HASH_SALT 32

  chmod 600 .env
  (( changed )) || echo "Every secret is already set."
}

step_validate() { ./scripts/validate.sh; }
step_host() { as_root ./scripts/host-prep.sh; }
step_firewall() {
  if [[ "${mode}" == reload ]] && as_root ./scripts/firewall.sh --check; then
    return 0
  fi
  as_root ./scripts/firewall.sh
}
step_stack() {
  docker compose pull --quiet
  # The household job's image is built here from tools/household. No registry
  # holds it, so the pull passes over it. Every time, not once: its tag names
  # the server it was built for, not the job's own code, and a cached build
  # that nothing changed takes seconds. Otherwise the timer would build it in
  # the middle of a run, or run code older than the checkout.
  ./scripts/household.sh build
  # Wallos's image, and the job's again, pulled from the estate's registry
  # where CI published them for exactly these files, else built here
  # (tools/images.sh), and built here where tools/ is not checked out.
  if [[ -x "${ROOT}/../tools/images.sh" ]]; then "${ROOT}/../tools/images.sh" "${ROOT}"; else docker compose build --quiet; fi
  # Compose counts a service whose profile is off as declared, not orphaned
  # (isOrphaned, pkg/compose/containers.go), so --remove-orphans leaves its
  # container running on the configuration it last had. A service no stack
  # file declares any more is an orphan, which --remove-orphans removes and
  # rm refuses by name. A run of the household job is a one-off, never
  # started by up, and left to finish.
  local enabled declared svc off=()
  enabled="$(docker compose config --services)" || return 1
  declared="$(docker compose --profile '*' config --services)" || return 1
  while IFS= read -r svc; do
    if grep -qxF "${svc}" <<<"${declared}" && ! grep -qxF "${svc}" <<<"${enabled}"; then off+=("${svc}"); fi
  done < <(docker ps -a --filter label=com.docker.compose.project=personal --filter label=com.docker.compose.oneoff=False \
             --format '{{.Label "com.docker.compose.service"}}' | sort -u)
  if (( ${#off[@]} )); then
    echo "Removing what COMPOSE_PROFILES no longer enables: ${off[*]}"
    docker compose rm -s -f "${off[@]}"
  fi
  # Compose recreates whatever a changed .env or stack file touched. It
  # cannot see daemon.json: a container live-restore kept running through
  # host-prep's restart of Docker keeps the DNS servers it started with, which
  # the firewall stops admitting once DNS_SERVERS changes.
  local since name started stale=() recreate=()
  since="$(stat -c %Y /etc/docker/daemon.json 2>/dev/null || echo 0)"
  while read -r name started; do
    if (( $(date -d "${started}" +%s) < since )); then stale+=("${name#/}"); fi
  done < <(docker ps -q --filter label=com.docker.compose.project=personal --filter label=com.docker.compose.oneoff=False |
             xargs -r docker inspect -f '{{.Name}} {{.State.StartedAt}}')
  if (( ${#stale[@]} )); then
    echo "Started before Docker's daemon.json last changed, so recreated: ${stale[*]}"
    recreate=(--force-recreate)
  fi
  docker compose up -d --remove-orphans "${recreate[@]}" --wait --wait-timeout 600
}
# The mirror copies each partner's shares through rules and accounts the
# converge made. On budgets without them it has nothing right to copy. The
# check changes nothing, and make household, which does, is the owner's to
# run: it writes into both partners' budgets.
step_household() {
  load_env .env
  if [[ "${HOUSEHOLD_MIRROR:-false}" != true ]]; then
    echo "HOUSEHOLD_MIRROR is not true, so there is no mirror to prepare (docs/06-household.md)."
    return 0
  fi
  local rc=0
  ./scripts/household.sh check || rc=$?
  case "${rc}" in
    0) ;;
    2) echo "HOUSEHOLD_MIRROR is true, and .env lacks what the line above names (docs/06-household.md)." >&2
       return 1 ;;
    *) echo "The mirror needs both budgets to hold the shared model, and the check above says they do" >&2
       echo "not, or could not ask. make household makes what is missing in both and corrects the" >&2
       echo "rules it owns, deleting nothing. make household-check then says whether they agree." >&2
       return 1 ;;
  esac
}
step_schedule() { as_root ./scripts/schedule.sh; }
# smoke.sh fails while BACKUP_DEST holds no archive, and the first night's is
# up to a day away: without this, every first install would end in that
# failure. Not a --reload step, which changes nothing worth an archive.
step_backup() { as_root ./scripts/backup.sh; }
step_smoke() { as_root ./scripts/smoke.sh; }

# --- run --------------------------------------------------------------------
if [[ "${mode}" == reload ]]; then
  run=("${RELOAD_STEPS[@]}")
else
  run=("${STEPS[@]}")
fi
# Each name is looked for in a here-string, not piped from printf: grep -q
# leaving at its first match can cost printf a SIGPIPE, and under pipefail a
# step that exists would then read as unknown, now and then.
steps="$(printf '%s\n' "${run[@]}")"
if [[ -n "${only}" ]]; then
  grep -qxF -- "${only}" <<<"${steps}" || { echo "No step '${only}' (see --list)." >&2; exit 2; }
  run=("${only}")
elif [[ -n "${from}" ]]; then
  grep -qxF -- "${from}" <<<"${steps}" || { echo "No step '${from}' (see --list)." >&2; exit 2; }
  while [[ "${run[0]}" != "${from}" ]]; do run=("${run[@]:1}"); done
fi

step_failed() {
  progress_fail "stopped at ${s}"
  echo "Step '${s}' failed. Fix it, then: ./scripts/setup.sh --from ${s}$([[ "${mode}" == reload ]] && echo ' --reload')" >&2
}
progress_start "${#run[@]}"
for s in "${run[@]}"; do
  progress_step "${s}" "${WHAT[${s}]}"
  ${dry} && continue
  # Called bare: as a condition, set -e would be off for the whole step, and
  # a command failing part-way through it would pass unnoticed.
  trap step_failed EXIT
  "step_${s}"
  trap - EXIT
done
progress_end "done"
