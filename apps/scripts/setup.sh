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

# The media VM's order without its VPN and media steps: nothing here is
# seeded before it starts, and no app is configured through its API after.
# A first backup comes before the smoke test, which media's does not ask for.
STEPS=(packages preflight env validate host firewall stack schedule backup smoke)
declare -A WHAT=(
  [packages]="Docker's engine and plugins at their pins, held, and Debian's packages at their floors (root)"
  [preflight]="the tools, the docker group, and that .env describes this host"
  [env]="generate every empty secret in .env"
  [validate]="scripts/validate.sh"
  [host]="the account, the trees, bridge filtering, Docker's daemon.json, the networks and the OS baseline (root)"
  [firewall]="table inet apps, with a 120-second revert unless kept (root)"
  [stack]="pull the images, build BentoPDF's, and start everything COMPOSE_PROFILES enables"
  [schedule]="the backup, drill and smoke timers, and the off-box push once configured (root)"
  [backup]="the first archive, so the smoke test finds one (root)"
  [smoke]="prove the running stack works and does not leak (root)"
)
RELOAD_STEPS=(packages env validate host firewall stack schedule)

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
  for tool in docker nft python3 curl sudo ip; do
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
  # compose.yaml is made of include: entries, each with its env_file, and
  # 2.20.3 is the release Docker's guide to the include element names; its
  # Compose file reference gives 2.20.0.
  if ! python3 - "${v}" <<'VER'
import re, sys
parts = [int(x) for x in re.findall(r"\d+", sys.argv[1])[:3]]
sys.exit(0 if parts >= [2, 20, 3] else 1)
VER
  then
    echo "docker compose ${v} is too old: compose.yaml's include needs 2.20.3." >&2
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
  if [[ "$(ip -4 -o addr show dev "${LAN_IF}" 2>/dev/null)" != *" ${VM_APPS_HOST}/"* ]]; then
    echo "${LAN_IF} does not hold ${VM_APPS_HOST} on this host:" >&2
    ip -4 -br addr >&2
    echo "Every port binds to VM_APPS_HOST and the firewall filters LAN_IF, so both must be this VM's." >&2
    return 1
  fi
  echo "Preflight passed: $(docker --version), compose ${v}, ${LAN_IF} holds ${VM_APPS_HOST}."
}

# Both secrets here sign something short-lived and are bound to nothing an
# app has stored: SEARXNG_SECRET signs the image proxy's links, and a new one
# breaks only the thumbnails of a results page already open;
# CONVERTX_JWT_SECRET signs ConvertX's sign-in cookie, and a new one signs
# everyone out. So each is generated whenever it is empty, without the check
# media/ makes for a secret an app's state was created with. A secret
# added here later that IS bound to state - a database password, a key that
# encrypts stored data - must stop instead, as media's step_env does, naming
# the way out.
step_env() {
  load_env .env
  local changed=0
  gen() {
    python3 - "$1" <<'GEN'
import secrets, sys
kind = sys.argv[1]
if kind == "hex32":
    print(secrets.token_hex(32))
else:
    sys.exit(f"no generator for {kind!r}")
GEN
  }
  put() {
    local key="$1" value="$2"
    # In the environment, which /proc shows only to this account and root; as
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

  local key
  for key in SEARXNG_SECRET CONVERTX_JWT_SECRET; do
    [[ -z "${!key:-}" ]] || continue
    put "${key}" "$(gen hex32)"
    echo "generated ${key}"
  done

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
  # Resumed with --from, no earlier step has read .env into this process.
  load_env .env
  docker compose pull --quiet
  # The images made here over upstream's (images/): pulled from the estate's
  # registry where CI published them for exactly these files and this
  # .env's DOMAIN, else built here (tools/images.sh), and built here where
  # tools/ is not checked out; the pull above passes over them. Every time,
  # not once: a tag names the upstream release, not the packages or the
  # origin it was built with, and a pull or a build that nothing changed
  # takes seconds.
  if [[ -x "${ROOT}/../tools/images.sh" ]]; then "${ROOT}/../tools/images.sh" "${ROOT}"; else docker compose build --quiet; fi
  # Compose counts a service whose profile is off as declared, not orphaned
  # (isOrphaned, pkg/compose/containers.go), so --remove-orphans leaves its
  # container running on the configuration it last had. A service no stack
  # file declares any more is an orphan, which --remove-orphans removes and
  # rm refuses by name.
  local enabled declared svc off=()
  enabled="$(docker compose config --services)" || return 1
  declared="$(docker compose --profile '*' config --services)" || return 1
  while IFS= read -r svc; do
    if grep -qxF "${svc}" <<<"${declared}" && ! grep -qxF "${svc}" <<<"${enabled}"; then off+=("${svc}"); fi
  done < <(docker ps -a --filter label=com.docker.compose.project=apps \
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
  done < <(docker ps -q --filter name=^apps- | xargs -r docker inspect -f '{{.Name}} {{.State.StartedAt}}')
  if (( ${#stale[@]} )); then
    echo "Started before Docker's daemon.json last changed, so recreated: ${stale[*]}"
    recreate=(--force-recreate)
  fi
  docker compose up -d --remove-orphans "${recreate[@]}" --wait --wait-timeout 600
  # ConvertX makes its first account for whoever opens it first and refuses
  # every one after (stacks/extras.yaml), so the window is said out loud
  # while it is open. Nothing claims it from here: the account's password
  # would then live in .env, and the gateway's sign-in already keeps the
  # page to the household. From this host the published port is reached
  # without crossing the forward chain, and directly, as smoke.sh reaches it:
  # a proxy in the operator's environment - the Pi's Squid, say, set for apt -
  # would answer in ConvertX's place, and the window would pass unsaid.
  if profile_on convert; then
    local answer
    answer="$(curl -s --noproxy '*' -o /dev/null -m 10 -w '%{http_code} %{redirect_url}' "http://${VM_APPS_HOST}:8085/" || true)"
    if [[ "${answer}" == "302 "*"/setup" ]]; then
      echo "ConvertX has no account yet, and its first visitor makes the only one there will be."
      echo "Open https://convert.${DOMAIN}/ now and make it (docs/02-install.md)."
    fi
  fi
}
step_schedule() { as_root ./scripts/schedule.sh; }
# smoke.sh fails while BACKUP_DEST holds no archive from the last 26 hours,
# and the timer's first is tonight's. Not a reload step: a running stack has
# one.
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
