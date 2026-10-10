#!/usr/bin/env bash
# The household ledger's job (tools/household, docs/06-household.md), run
# through Compose as the stack's account, with personal_apps its only network:
#
#   ./scripts/household.sh build               build personal-household:26.10.0
#                                              from tools/household's lock file
#   ./scripts/household.sh converge            create what either budget lacks
#                                              of the model, and put back the
#                                              rules the job owns
#   ./scripts/household.sh check               report where either budget
#                                              differs from it, change nothing
#   ./scripts/household.sh mirror [--dry-run]  copy each partner's shares into
#                                              the other's IOU account, then
#                                              check the two agree
#   ./scripts/household.sh balance             say who owes whom
#
# make household, make household-check, make mirror and make settle run these;
# personal-household.timer runs mirror every 15 minutes while HOUSEHOLD_MIRROR
# is true (scripts/schedule.sh), and a failure, the two IOU accounts
# disagreeing included, reaches ALERT_URL through personal-alert@.service.
#
# The job runs with --no-deps: Compose would otherwise start Actual for it, or
# recreate it whenever .env has changed since the last make up, and a timer
# that restarts the budget server every 15 minutes because someone edited
# .env and did not reload is a worse failure than the one it avoids. Actual
# must be running and healthy instead, which is checked first. The job's own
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
  echo "usage: $0 build | converge | check | mirror [--dry-run] | balance" >&2
  exit 2
}
command="${1:-}"
(( $# )) && shift
case "${command}" in
  build|converge|check|balance) (( $# == 0 )) || usage ;;
  mirror) [[ $# -eq 0 || ( $# -eq 1 && "$1" == --dry-run ) ]] || usage ;;
  *) usage ;;
esac
load_env "${ROOT}/.env"

say() { printf '%-5s %s\n' "$1" "$2"; }

if [[ "${command}" == build ]]; then
  # Docker pulls the base image itself. npm ci, a step of the build, fetches
  # the lock file's packages from npm's registry, better-sqlite3's prebuilt
  # binary inside its own, over docker0, which table inet personal holds to
  # personal_direct's rule - DNS_SERVERS and the internet, no other host at
  # home - and Proxmox's firewall grants the internet like any egress.
  exec docker compose --profile jobs build household
fi

# What each command needs, as the job itself checks it, so that a missing
# value is named here without starting a container. Every command opens both
# budgets by name with the bot's token; converge builds the rules, which name
# the accounts, the split and the settlement text; the mirror starts at the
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

# A stopped container keeps the last health it had, so its state is read first.
state="$(docker inspect -f '{{if .State.Running}}{{if .State.Health}}{{.State.Health.Status}}{{else}}running{{end}}{{else}}{{.State.Status}}{{end}}' personal-actual 2>/dev/null || true)"
if [[ "${state}" != healthy ]]; then
  say FAIL "personal-actual is ${state:-not there}, so the household job has nothing to reach: make up, and wait for it to be healthy" >&2
  exit 1
fi

args=("${command}" "$@")
[[ "${command}" == check ]] && args=(converge --check)
# -T: no terminal, so the output is the same lines under make and under the
# timer. Compose builds the image first if it is missing.
exec docker compose --profile jobs run --rm --no-deps -T household "${args[@]}"
