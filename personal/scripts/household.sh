#!/usr/bin/env bash
# The household ledger's job (tools/household, docs/06-household.md), run
# once each time in the stack's account's rootless Podman, with personal_apps
# its only network, from the service the stacks declare (../tools/podman.sh,
# stack_run). Root, which hands the job its environment in a file only the
# account reads:
#
#   ./scripts/household.sh build               build personal-household:26.11.0
#                                              from tools/household's lock file
#   ./scripts/household.sh converge            create what either budget lacks
#                                              of the model, and put back the
#                                              rules the job owns
#   ./scripts/household.sh check               report where either budget
#                                              differs from it, change nothing
#   ./scripts/household.sh mirror [--dry-run]  copy each partner's shares into
#                                              the other's IOU account, then
#                                              check the two agree. While
#                                              HOUSEHOLD_UP is true, fetch
#                                              and import Up's feed first
#   ./scripts/household.sh feeds [--dry-run]   fetch each fed partner's Up
#                                              transactions and import them,
#                                              and nothing else
#   ./scripts/household.sh balance             say who owes whom
#
# make household, make household-check, make mirror, make feeds and make
# settle run these. personal-household.timer runs mirror every 15 minutes
# while HOUSEHOLD_MIRROR is true (scripts/schedule.sh), and a failure, the two
# IOU accounts disagreeing included, reaches ALERT_URL through
# personal-alert@.service.
#
# Up's feed is two containers, by what each holds (docs/06-household.md,
# section 11): up-fetch, on personal_direct with the Up tokens and no Actual
# token, writes CONFIG_ROOT/household/feeds. Then the job, on personal_apps
# with Actual's token and no Up token, imports what is there. A fetch that
# fails is reported in the exit status, and the import and the mirror run all
# the same on what earlier fetches brought.
#
# The job starts nothing it depends on, as Compose's --no-deps did: Actual
# started for it, or restarted whenever .env has changed since the last make
# up, would have a timer restart the budget server every 15 minutes because
# someone edited .env and did not reload, a worse failure than the one it
# avoids. Actual must be running and healthy instead, which is checked
# first. The job's own
# exit status is this script's: 0, 1 for any failure or difference, 2 for a
# configuration that cannot work, 75 when another run held its lock
# throughout. Nothing it prints carries an amount or a payee but balance's own
# answer, as the timer's journal keeps every line.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

usage() {
  echo "usage: $0 build | converge | check | mirror [--dry-run] | feeds [--dry-run] | balance" >&2
  exit 2
}
command="${1:-}"
(( $# )) && shift
case "${command}" in
  build|converge|check|balance) (( $# == 0 )) || usage ;;
  mirror|feeds) [[ $# -eq 0 || ( $# -eq 1 && "$1" == --dry-run ) ]] || usage ;;
  *) usage ;;
esac
require_root
load_env "${ROOT}/.env"

say() { printf '%-5s %s\n' "$1" "$2"; }

# The job's image, from the estate's registry where CI published it for
# exactly these files, else built here, in the account's own images
# (../tools/images.sh). The build pulls its base image itself. npm ci, a step
# of it, fetches the lock file's packages from npm's registry,
# better-sqlite3's prebuilt binary inside its own, as the account's own
# connections, which table inet personal holds to the resolvers and the
# internet, no other host at home, and Proxmox's firewall grants the
# internet like any egress.
build() { COMPOSE_PROFILES="jobs" "${ROOT}/../tools/images.sh" "${ROOT}"; }
if [[ "${command}" == build ]]; then
  build
  exit
fi

# What each command needs, as the job itself checks it, so that a missing
# value is named here without starting a container. Every command opens both
# budgets by name with the bot's token. Converge builds the rules, which name
# the accounts, the split and the settlement text. The mirror starts at the
# cut-over date, and first splits what the rules left whole on those accounts
# by that split. The job then checks each value's shape.
need=(HOUSEHOLD_TOKEN HOUSEHOLD_A_NAME HOUSEHOLD_A_BUDGET HOUSEHOLD_B_NAME HOUSEHOLD_B_BUDGET)
case "${command}" in
  converge|check)
    need+=(HOUSEHOLD_SPLIT HOUSEHOLD_A_ACCOUNTS HOUSEHOLD_A_SETTLE_MATCH HOUSEHOLD_B_ACCOUNTS HOUSEHOLD_B_SETTLE_MATCH) ;;
  mirror) need+=(HOUSEHOLD_SINCE HOUSEHOLD_SPLIT HOUSEHOLD_A_ACCOUNTS HOUSEHOLD_B_ACCOUNTS) ;;
esac
missing=()
for var in "${need[@]}"; do
  [[ -n "${!var:-}" ]] || missing+=("${var}")
done
if (( ${#missing[@]} )); then
  say FAIL "${command} needs ${missing[*]} in .env: docs/06-household.md, section 3, says where each comes from" >&2
  exit 2
fi
fetch=false
if [[ "${command}" == feeds || ( "${command}" == mirror && "${HOUSEHOLD_UP:-false}" == true ) ]]; then
  fetch=true
  if [[ -z "${HOUSEHOLD_A_UP_TOKEN:-}${HOUSEHOLD_B_UP_TOKEN:-}" ]]; then
    say FAIL "Up's feed needs HOUSEHOLD_A_UP_TOKEN or HOUSEHOLD_B_UP_TOKEN in .env: docs/06-household.md, section 11, says where each comes from" >&2
    exit 2
  fi
fi

# A stopped container keeps the last health it had, so its state is read first.
state="$(pm inspect -f '{{if .State.Running}}{{if .State.Health}}{{.State.Health.Status}}{{else}}running{{end}}{{else}}{{.State.Status}}{{end}}' personal-actual 2>/dev/null || true)"
if [[ "${state}" != healthy ]]; then
  say FAIL "personal-actual is ${state:-not there}, so the household job has nothing to reach: make up, and wait for it to be healthy" >&2
  exit 1
fi

# The job's image, up-fetch's too, built first if it is missing, as Compose
# built it.
image="$(COMPOSE_PROFILES="jobs" python3 -I "${STACK_TOOLS}/quadlet.py" config "${ROOT}" --format json |
  python3 -I -c 'import json, sys; print(json.load(sys.stdin)["services"]["household"]["image"])')"
pm image exists "localhost/${image}" || build >&2

fetched=0
if [[ "${fetch}" == true ]]; then
  # host-prep.sh makes the feeds' tree. This makes it for an install from
  # before the feed, as the stack's account, which up-fetch writes as.
  feeds="${CONFIG_ROOT}/household/feeds"
  [[ -d "${feeds}" ]] || install -d -o "${PUID}" -g "${PGID}" -m 0750 "${feeds}"
  # up-fetch is never pulled: it is the job's own image, which make household
  # builds.
  stack_run up-fetch || fetched=$?
fi

args=("${command}" "$@")
[[ "${command}" == check ]] && args=(converge --check)
# No terminal, so the output is the same lines under make and under the
# timer.
ran=0
stack_run household "${args[@]}" || ran=$?
# The job's status first, then the fetch's: a fetch that failed fails the
# run, though the job's own work went on.
(( ran )) && exit "${ran}"
exit "${fetched}"
