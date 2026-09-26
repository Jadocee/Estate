#!/usr/bin/env bash
# The gateway's install order, in one place.
#
# Bringing this deployment up means running six things in an order that
# matters: the bouncer cannot register before the LAPI is published, keepalived
# cannot hear the standby before the firewall admits VRRP, the schedule needs
# the volumes to exist, and the firewall must not be applied before there is
# something to protect. That order used to live only in docs/01-install.md,
# where it could drift from the scripts it describes.
#
# Every step is idempotent and re-runnable. Run the whole thing, or one step:
#
#   ./scripts/setup.sh                 all steps, in order
#   ./scripts/setup.sh --list          what the steps are
#   ./scripts/setup.sh --only stack    just one
#   ./scripts/setup.sh --from bouncer  that step and everything after it
#   ./scripts/setup.sh --dry-run       print what would run, change nothing
#
# Steps needing root call sudo themselves, so run this as the user who owns
# the checkout rather than as root.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

# name|needs root|description
STEPS=(
  "env|no|Create .env from the example and generate the secrets it needs"
  "preflight|no|Check the host has docker, compose, nft, logrotate and python3"
  "validate|no|Run every pre-flight check (scripts/validate.sh)"
  "host|yes|Networks, volumes, sysctls, Docker daemon (scripts/host-prep.sh)"
  "stack|no|Start the containers (docker compose up -d)"
  "vpn|no|Set wg-easy's masquerade device and peer keepalive (scripts/wg-easy-config.sh)"
  "firewall|yes|VLAN and default-drop policy, auto-reverting (scripts/dmz-setup.sh)"
  "bouncer|yes|CrowdSec decisions enforced in nftables (scripts/bouncer-setup.sh)"
  "failover|yes|Floating DNS address and standby hand-off (scripts/failover-setup.sh)"
  "schedule|yes|Log rotation, pruning, backup, drill, standby sync (scripts/schedule.sh)"
  "filters|no|Apply the default AdGuard blocklists (scripts/adguard-filters.sh)"
  "smoke|no|Prove the running deployment actually works (scripts/smoke.sh)"
)

DRY_RUN=0
ONLY=""
FROM=""

usage() { sed -n '2,20p' "$0" | sed 's/^# \?//'; }

list_steps() {
  printf '%-10s %-5s %s\n' STEP ROOT DESCRIPTION
  local entry name root desc
  for entry in "${STEPS[@]}"; do
    IFS='|' read -r name root desc <<<"${entry}"
    printf '%-10s %-5s %s\n' "${name}" "${root}" "${desc}"
  done
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --only) ONLY="${2:?--only needs a step name}"; shift ;;
    --from) FROM="${2:?--from needs a step name}"; shift ;;
    --list) list_steps; exit 0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done

step_names() { local e; for e in "${STEPS[@]}"; do echo "${e%%|*}"; done; }
if [[ -n "${ONLY}" ]] && ! step_names | grep -qx "${ONLY}"; then
  echo "No such step: ${ONLY}" >&2; list_steps >&2; exit 1
fi
if [[ -n "${FROM}" ]] && ! step_names | grep -qx "${FROM}"; then
  echo "No such step: ${FROM}" >&2; list_steps >&2; exit 1
fi

say()  { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
skip() { printf '    skipped: %s\n' "$1"; }

# Root steps escalate individually rather than the whole script running as
# root, so `docker compose` still runs as the user who owns the checkout.
as_root() {
  if [[ $EUID -eq 0 ]]; then
    "$@"
  elif command -v sudo >/dev/null; then
    sudo "$@"
  else
    echo "This step needs root and sudo is not installed. Re-run as root." >&2
    return 1
  fi
}

run() {
  if [[ ${DRY_RUN} -eq 1 ]]; then
    printf '    would run: %s\n' "$*"
    return 0
  fi
  "$@"
}

# --- steps ------------------------------------------------------------------

step_env() {
  if [[ -f .env ]]; then
    skip ".env already exists — not touching it"
    return 0
  fi
  if [[ ${DRY_RUN} -eq 1 ]]; then
    printf '    would create .env from .env.example and fill in the generated secrets\n'
    return 0
  fi

  cp .env.example .env
  chmod 600 .env

  # Generated here so the placeholders validate.sh rejects are never the thing
  # standing between a fresh checkout and a working gateway.
  local secret pg csb csf wgpw
  secret="$(openssl rand -base64 60 | tr -d '\n')"
  pg="$(openssl rand -base64 36 | tr -d '\n')"
  csb="$(openssl rand -hex 32)"
  csf="$(openssl rand -hex 32)"
  wgpw="$(openssl rand -base64 24 | tr -d '\n')"
  python3 - "$secret" "$pg" "$csb" "$csf" "$wgpw" <<'PY'
import sys, re, pathlib
secret, pg, csb, csf, wgpw = sys.argv[1:6]
p = pathlib.Path(".env"); s = p.read_text()
for key, value in (("AUTHENTIK_SECRET_KEY", secret), ("PG_PASS", pg),
                   ("CROWDSEC_BOUNCER_KEY", csb),
                   ("CROWDSEC_FIREWALL_BOUNCER_KEY", csf),
                   ("WG_ADMIN_PASSWORD", wgpw)):
    s = re.sub(r"(?m)^%s=.*$" % key, "%s=%s" % (key, value), s)
p.write_text(s)
PY

  cat <<'NEXT'
    .env created at mode 600, with the five generated secrets filled in.
    WG_ADMIN_PASSWORD is wg-easy's login as 'admin' - note it now.

    Still to do by hand, because only you know them:
      DOMAIN, ACME_EMAIL, CF_DNS_API_TOKEN
      LAN_IF, LAN_SUBNET, PI_LAN_IP, ROUTER_IP
      WG_HOST

    Then re-run: ./scripts/setup.sh --from preflight
NEXT
  return 10   # stop the run: the operator has to edit .env before anything else
}

step_preflight() {
  local missing=0 tool
  for tool in docker python3; do
    command -v "${tool}" >/dev/null || { echo "    missing: ${tool}"; missing=1; }
  done
  docker compose version >/dev/null 2>&1 ||
    { echo "    missing: docker compose (v2 plugin)"; missing=1; }
  # Needed by later steps rather than this one, so they are reported now
  # instead of failing halfway through a firewall change.
  for tool in nft logrotate; do
    command -v "${tool}" >/dev/null ||
      echo "    WARNING: ${tool} absent — the firewall and schedule steps need it"
  done
  docker info >/dev/null 2>&1 ||
    echo "    WARNING: cannot talk to the Docker daemon as this user"
  [[ ${missing} -eq 0 ]] || { echo "    Install the missing tools and re-run." >&2; return 1; }
  echo "    prerequisites present"
}

step_validate() { run ./scripts/validate.sh; }
step_host()     { run as_root ./scripts/host-prep.sh; }
step_stack()    { run docker compose up -d; }
step_vpn()      { run ./scripts/wg-easy-config.sh; }
step_firewall() { run as_root ./scripts/dmz-setup.sh; }
step_bouncer()  { run as_root ./scripts/bouncer-setup.sh; }
step_failover() { run as_root ./scripts/failover-setup.sh; }
step_schedule() { run as_root ./scripts/schedule.sh; }

# Blocklists need AdGuard's admin account, which only exists once the setup
# wizard has been run - and that is a browser step this script cannot do. So
# this never fails the install; it either applies them or explains when to.
step_filters() {
  if [[ ! -f .env ]] || ! grep -qE '^[[:space:]]*ADGUARD_USER=.' .env; then
    skip "AdGuard credentials not in .env — run 'make adguard-filters' after the wizard"
    return 0
  fi
  if [[ ${DRY_RUN} -eq 1 ]]; then
    printf '    would run: ./scripts/adguard-filters.sh\n'
    return 0
  fi
  ./scripts/adguard-filters.sh ||
    echo "    blocklists not applied — run 'make adguard-filters' once AdGuard's wizard is done"
  return 0
}

step_smoke() {
  if [[ ${DRY_RUN} -eq 1 ]]; then
    printf '    would run: ./scripts/smoke.sh\n'
    return 0
  fi
  # Advisory, not fatal: several of its checks depend on the post-install
  # wizards in docs/01-install.md, which cannot be automated, so a first run
  # legitimately fails on the split-horizon rewrite and on acme.json. The
  # install has already happened by this point either way.
  ./scripts/smoke.sh ||
    echo "    smoke test not clean — finish the post-install steps in docs/01-install.md, then 'make smoke'"
  return 0
}

# --- driver -----------------------------------------------------------------

started=0
[[ -z "${FROM}" ]] && started=1
status=0

for entry in "${STEPS[@]}"; do
  IFS='|' read -r name needs_root desc <<<"${entry}"

  [[ -n "${FROM}" && "${name}" == "${FROM}" ]] && started=1
  [[ ${started} -eq 1 ]] || continue
  [[ -z "${ONLY}" || "${ONLY}" == "${name}" ]] || continue

  if [[ "${needs_root}" == "yes" ]]; then
    say "${name} (needs root): ${desc}"
  else
    say "${name}: ${desc}"
  fi
  "step_${name}"
  rc=$?

  if [[ ${rc} -eq 10 ]]; then
    echo
    echo "Stopping here — the next step needs your input."
    exit 0
  fi
  if [[ ${rc} -ne 0 ]]; then
    echo
    echo "Step '${name}' failed (exit ${rc}). Fix it, then resume with:" >&2
    echo "  ./scripts/setup.sh --from ${name}" >&2
    status=1
    break
  fi
done

if [[ ${status} -eq 0 ]]; then
  cat <<'DONE'

Setup complete. What is not automated, because it needs a browser or a router:

  1. AdGuard   https://dns.<domain>  — wizard, admin port 3000, upstream
               172.28.1.53:53 (Unbound's fixed address; unbound:53 does not
               resolve), DNS rewrite *.<domain> -> <PI_LAN_IP>, and under DNS
               settings ratelimit_subnet_len_ipv4 32 and cache_ttl_min 0
               then: put its account in .env as ADGUARD_USER/ADGUARD_PASSWORD,
                     make adguard-filters            (default blocklists)
                     sudo ./scripts/failover-setup.sh (probe names out of the log)
  2. Router    docs/05-router.md — port forwards, DHCP DNS = <DNS_VIP> and
               nothing else, VLAN 20, static route
  3. wg-easy   https://vpn.<domain> — log in as admin, enable TOTP. After
               that wg-easy-config.sh can no longer log in (docs/01-install.md)
  4. Authentik https://auth.<domain>/if/flow/initial-setup/
  5. Standby   build selfhost-gateway-backup on the Pi Zero 2 W at
               <STANDBY_LAN_IP>, put its AdGuard account in .env as
               STANDBY_ADGUARD_USER/STANDBY_ADGUARD_PASSWORD, then
               sudo ./scripts/schedule.sh   (installs the 15-minute sync)
               docs/07-standby.md

Then confirm the parts that fail silently:

  make smoke            does the running deployment actually work
  make failover-status  who holds <DNS_VIP>, and does the standby answer
  make cache-report     is anything using the proxy
  make drill            does the newest backup actually restore
  systemctl list-timers 'gateway-*'
DONE
fi
exit "${status}"
