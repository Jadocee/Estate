#!/usr/bin/env bash
# Moves a host from its old checkout to its directory of this repository, as
# docs/monorepo-migration.md describes: copies what git does not hold from the
# old checkout, then runs the host's own steps from the new one, and stops at
# the first that fails. The old checkout is left as it was, so a move that
# stops part way goes back by that page's steps, run from the old checkout.
#
#   tools/migrate.sh <gateway|standby|media|apps|personal> [--from DIR]
#                    [--dry-run] [--no-handover]
#
#   --from DIR      the old checkout, by default /opt/gateway, /opt/standby or
#                   /opt/<vm>
#   --dry-run       say what would be copied and run, and change nothing
#   --no-handover   the Pi, with failover on: keep DNS_VIP through the move,
#                   for a standby that does not answer, the LAN's DNS pausing
#                   while AdGuard and Unbound are recreated
#
# The Zero and each VM run it from their old checkout's `make migrate`, which
# first makes the sparse clone it runs from. Run it as the account that owns
# this checkout, as each setup.sh is run: the steps call sudo for what needs
# root. Run again, it keeps what it copied, and any edit made to it since,
# and runs the steps from the first, each of which is safe to repeat.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"

usage() { sed -n '8,16p' "$0" | sed 's/^# \{0,1\}//'; }
die() { printf '%s\n' "$@" >&2; exit 1; }
say() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
note() { printf '    %s\n' "$@"; }

DIR=""
FROM=""
DRY_RUN=0
HANDOVER=1
ARGS=("$@")
while [[ $# -gt 0 ]]; do
  case "$1" in
    gateway|standby|media|apps|personal)
      [[ -z "${DIR}" ]] || die "One directory at a time."
      DIR="$1" ;;
    --from) FROM="${2:?--from needs the old checkout}"; shift ;;
    --dry-run) DRY_RUN=1 ;;
    --no-handover) HANDOVER=0 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
  shift
done
[[ -n "${DIR}" ]] || { usage >&2; exit 2; }
[[ -n "${FROM}" ]] || FROM="/opt/${DIR}"
if [[ -d "${FROM}" ]]; then FROM="$(cd "${FROM}" && pwd -P)"; fi
NEW="${ROOT}/${DIR}"
RESUME="${ROOT}/tools/migrate.sh ${ARGS[*]}"

# In a dry run each change is said, not made.
act() {
  if [[ ${DRY_RUN} -eq 1 ]]; then note "would run: $*"; else "$@"; fi
}

[[ ${EUID} -ne 0 ]] ||
  die "Run this as the account that owns ${ROOT}, not as root: the steps call sudo themselves."
git -C "${ROOT}" rev-parse --git-dir >/dev/null 2>&1 || die "${ROOT} is not a git checkout."
if [[ ! -d "${NEW}" && "$(git -C "${ROOT}" config --get core.sparseCheckout || true)" == true ]]; then
  act git -C "${ROOT}" sparse-checkout add "${DIR}"
fi
[[ -d "${NEW}" || ${DRY_RUN} -eq 1 ]] || die "${NEW} is missing from this checkout."
[[ "${FROM}" != "${NEW}" ]] || die "--from names this checkout's own ${DIR}/: name the old one."

ENV_NEW="${NEW}/.env"
ENV_OLD="${FROM}/.env"
[[ -f "${ENV_NEW}" || -f "${ENV_OLD}" ]] ||
  die "Neither ${ENV_OLD} nor ${ENV_NEW} exists, so there is no .env to move."
# Read as written, as load_env reads it, from the copy once there is one.
env_value() {
  local file="${ENV_NEW}"
  [[ -f "${file}" ]] || file="${ENV_OLD}"
  sed -n "s/^$1=//p" "${file}" | tail -n 1
}

# The host step holds SSH to keys alone only once a key the estate's policy
# takes is in place (tools/host-baseline.sh): ML-DSA-44, Ed25519, ECDSA or
# RSA of 3072 bits or more, and not behind a forced command, which runs that
# alone. The smoke test fails until then, so a host with none would move and
# then fail its last step.
key_in_place() {
  local file="${HOME}/.ssh/authorized_keys" line key prefix out
  local re='(^|[[:blank:]])((ssh-ed25519|ssh-mldsa44-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)[[:blank:]]+AAAA[0-9A-Za-z+/]+=*)([[:blank:]]|$)'
  [[ -f "${file}" && ! -L "${file}" ]] || return 1
  while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ "${line}" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "${line}" =~ ${re} ]] || continue
    key="${BASH_REMATCH[2]}"
    prefix="${line%%"${key}"*}"
    [[ "${prefix,,}" == *command=* ]] && continue
    out="$(ssh-keygen -l -f /dev/stdin <<<"${key}" 2>/dev/null)" || continue
    case "${out##*(}" in
      "ED25519)" | "ED25519-SK)" | "ECDSA)" | "ECDSA-SK)" | "MLDSA44-ED25519)") return 0 ;;
      "RSA)") [[ "${out%% *}" =~ ^[0-9]+$ ]] && (( ${out%% *} >= 3072 )) && return 0 ;;
    esac
  done <"${file}"
  return 1
}
keys="$(env_value ADMIN_SSH_KEYS)"
if [[ -z "${keys//[[:space:]|]/}" ]] && ! key_in_place; then
  edit="${ENV_NEW}"
  [[ -f "${edit}" ]] || edit="${ENV_OLD}"
  die "ADMIN_SSH_KEYS is empty, and ${HOME}/.ssh/authorized_keys holds no key SSH's policy takes" \
      "(ML-DSA-44, Ed25519, ECDSA or RSA of 3072 bits or more): the host step would leave SSH as it is," \
      "and the move would end on a failing smoke test. Put your public key in ADMIN_SSH_KEYS" \
      "in ${edit}, then run this again."
fi

FAILOVER=0
if [[ "${DIR}" == gateway && ( -n "$(env_value DNS_VIP)" || -n "$(env_value STANDBY_LAN_IP)" ) ]]; then
  FAILOVER=1
fi

say "Moving ${DIR} from ${FROM} to ${NEW}, at $(git -C "${ROOT}" log -1 --format='%h %s')"

# Copied once, never over a copy already there: on a second run that copy may
# hold the edit that let the first get further. Each is written aside and
# renamed into place, so an interrupted copy is never taken for a whole one.
# '.tmp' is ignored in every directory.
place() {
  install -m "$3" "$1" "$2.tmp"
  mv -f "$2.tmp" "$2"
}
copy_once() {
  local src="$1" dst="$2" mode="$3"
  if [[ -e "${dst}" ]]; then
    if [[ ! -e "${src}" ]]; then
      note "${dst}: there already, and ${src} is gone"
    elif cmp -s "${src}" "${dst}"; then
      note "${dst}: copied before"
    else
      note "${dst}: kept, as it differs from ${src}"
    fi
    return 0
  fi
  [[ -f "${src}" ]] || die "${src} is missing, so ${dst} cannot be made from it."
  [[ -r "${src}" ]] || die "${src} is not readable by $(id -un), who runs the move: chown it to that account."
  if [[ ${DRY_RUN} -eq 1 ]]; then
    note "would copy ${src} to ${dst}, mode ${mode}"
  else
    place "${src}" "${dst}" "${mode}"
    note "${dst}: copied from ${src}"
  fi
}

# One line of .env rewritten in place, through a file only its owner can read.
set_env_value() {
  local file="$1" key="$2" value="$3" tmp
  tmp="$(mktemp --suffix=.tmp "${file}.XXXXXX")"
  KEY="${key}" VALUE="${value}" awk 'BEGIN { k = ENVIRON["KEY"] "=" }
    index($0, k) == 1 { print k ENVIRON["VALUE"]; next } { print }' "${file}" >"${tmp}"
  mv "${tmp}" "${file}"
}

say "What git does not hold"
copy_once "${ENV_OLD}" "${ENV_NEW}" 600
case "${DIR}" in
  standby)
    if [[ -e "${NEW}/tls" ]]; then
      note "${NEW}/tls: copied before"
    elif [[ ${DRY_RUN} -eq 1 && -d "${FROM}/tls" ]]; then
      note "would copy ${FROM}/tls to ${NEW}/tls"
    elif [[ -d "${FROM}/tls" ]]; then
      staged="${NEW}/tls.tmp"
      if [[ -e "${staged}" ]]; then rm -rf "${staged:?}"; fi
      cp -a "${FROM}/tls" "${staged}"
      mv "${staged}" "${NEW}/tls"
      note "${NEW}/tls: copied from ${FROM}/tls"
    else
      note "${FROM}/tls is missing: the adguard step makes a new certificate, which the Pi's" \
           "STANDBY_ADGUARD_CERT must then be given (gateway/docs/07-standby.md)"
    fi
    ;;
  gateway)
    # The standby's certificate the sync trusts, which .env names by path.
    cert="$(env_value STANDBY_ADGUARD_CERT)"
    if [[ "${cert}" == "${FROM}/"* ]]; then
      moved="${NEW}/${cert#"${FROM}/"}"
      copy_once "${cert}" "${moved}" 644
      act set_env_value "${ENV_NEW}" STANDBY_ADGUARD_CERT "${moved}"
    fi
    # The VMs' cut-down .env files the parity checks read, beside the old one.
    for vm in media apps personal; do
      sibling="$(dirname "${FROM}")/selfhost-${vm}/.env"
      if [[ -f "${sibling}" ]]; then
        copy_once "${sibling}" "${ROOT}/${vm}/.env" 600
      else
        note "${sibling} is missing: make validate notes ${vm}'s parity as not checked"
      fi
    done
    ;;
esac

# What else the old checkout holds beyond its last commit, said rather than
# copied: the page lists all a host needs, so the rest is the operator's call.
# A tracked file changed there is a fix the new checkout does not carry.
status="$(git -C "${FROM}" status --porcelain --ignored 2>/dev/null || true)"
changed="$(grep -vE '^(!!|\?\?) ' <<<"${status}" | cut -c4- || true)"
left="$(sed -nE 's/^(!!|\?\?) //p' <<<"${status}" |
        grep -vxE '\.env|tls/|standby-adguard\.crt|config/rendered/.*|(.*/)?__pycache__/' || true)"
if [[ -n "${changed}" ]]; then
  note "WARNING: changed in ${FROM} and never committed, so not in ${NEW}:"
  while IFS= read -r path; do note "  ${path}"; done <<<"${changed}"
fi
if [[ -n "${left}" ]]; then
  note "Left in ${FROM}, outside git and not copied:"
  while IFS= read -r path; do note "  ${path}"; done <<<"${left}"
fi

# Asked once, before the first step, by the rules the steps' own commands meet:
# 'sudo -v' asks a password of an account that runs them without one when any
# of its sudoers entries wants one (verifypw all, sudo's default).
[[ ${DRY_RUN} -eq 1 ]] || sudo true

HANDED=0
stop_at() {
  printf '\nStopped at %s, in %s.\n' "$1" "${NEW}" >&2
  printf '%s\n' "${FROM} is as it was. Fix the cause, then run the move again:" "  ${RESUME}" >&2
  if [[ ${HANDED} -eq 1 ]]; then
    echo "DNS is with the standby until then. make reclaim in ${NEW} once this Pi is sound." >&2
  fi
  if [[ "${DIR}" == standby ]]; then
    echo "To go back instead: make up, then make schedule, in ${FROM}." >&2
  else
    echo "To go back instead: make reload in ${FROM}." >&2
  fi
  exit 1
}
trap 'stop_at "an interrupt"' INT TERM HUP

# Each from the new checkout, as its page gives them.
step() {
  say "$*"
  if [[ ${DRY_RUN} -eq 1 ]]; then note "would run in ${NEW}: $*"; return 0; fi
  (cd "${NEW}" && "$@") || stop_at "'$*'"
}

case "${DIR}" in
  media|apps|personal)
    step make validate
    step make reload
    step make smoke
    ;;
  standby)
    step make validate
    step ./scripts/setup.sh --only packages
    step ./scripts/setup.sh --only host
    step make up
    step make schedule
    step make smoke
    ;;
  gateway)
    step make validate
    if [[ ${FAILOVER} -eq 1 && ${HANDOVER} -eq 1 ]]; then
      step make handover
      HANDED=1
    elif [[ ${FAILOVER} -eq 1 ]]; then
      note "--no-handover: the Pi keeps DNS_VIP, and the LAN's DNS pauses while AdGuard and Unbound are recreated"
    fi
    step make reload
    step make smoke
    if [[ ${HANDED} -eq 1 ]]; then
      step make reclaim
      HANDED=0
    fi
    ;;
esac

[[ ${DRY_RUN} -eq 0 ]] || exit 0

# A unit, keepalived's configuration or anything else under /etc that still
# names the old checkout runs from it until it goes, and fails after.
from_re="$(printf '%s' "${FROM}" | sed 's/[][\.*^$+?(){}|]/\\&/g')"
stale="$(grep -rlE -- "${from_re}(/|[[:space:]\"']|\$)" /etc 2>/dev/null || true)"
say "Moved: ${NEW} runs this host"
if [[ -n "${stale}" ]]; then
  note "These still name ${FROM}, and ${NEW} does not rewrite them. Each needs" \
       "moving or removing before ${FROM} goes:"
  while IFS= read -r path; do note "  ${path}"; done <<<"${stale}"
fi
cat <<DONE
    Leave ${FROM} one night. The next morning, every unit's last run should be
    green (systemctl list-units --all, docs/monorepo-migration.md, Afterwards),
    and then ${FROM} can go.
DONE
