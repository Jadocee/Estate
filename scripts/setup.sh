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
  "preflight|no|Check the tools, Docker access without sudo, a 64-bit Docker, and .env against this LAN"
  "validate|no|Run every pre-flight check (scripts/validate.sh)"
  "host|yes|Networks, volumes, sysctls, Docker daemon (scripts/host-prep.sh)"
  "stack|no|Start the containers (docker compose up -d)"
  "vpn|no|Set wg-easy's masquerade device and peer keepalive (scripts/wg-easy-config.sh)"
  "firewall|yes|VLAN and default-drop policy, auto-reverting (scripts/dmz-setup.sh)"
  "bouncer|yes|CrowdSec decisions enforced in nftables (scripts/bouncer-setup.sh)"
  "failover|yes|Floating DNS address and standby hand-off, when configured (scripts/failover-setup.sh)"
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

  # The secrets below are new, and an earlier install's volumes keep state bound
  # to that install's: wg-easy's account to its WG_ADMIN_PASSWORD, Postgres's
  # role to its PG_PASS, CrowdSec's bouncers to its two keys. Each would refuse
  # the new value later, in a step that cannot see why. The volumes outlive
  # 'docker volume prune' without -a and 'docker system prune --volumes', which
  # leave named volumes alone, and 'docker compose down -v', which never removes
  # an external one.
  local vol kept=()
  if docker volume ls -q >/dev/null 2>&1; then
    for vol in gw_wg_easy gw_authentik_db gw_crowdsec_data; do
      docker volume inspect "${vol}" >/dev/null 2>&1 && kept+=("${vol}")
    done
  else
    printf '    note: Docker is not reachable yet, so volumes from an earlier install were not looked for\n'
  fi
  if [[ ${#kept[@]} -gt 0 ]]; then
    if [[ ${DRY_RUN} -eq 1 ]]; then
      printf '    would stop: %s survive from an earlier install\n' "${kept[*]}"
      return 0
    fi
    cat <<LEFT
    These volumes survive from an earlier install: ${kept[*]}
    They hold that install's secrets and .env would get new ones, which
    wg-easy, Postgres and CrowdSec would each refuse. Either put back the .env
    that made them and resume:

      ./scripts/setup.sh --from preflight

    or remove them and run this step again:

      docker ps -aq --filter name=^gw- | xargs -r docker rm -f
      docker volume rm ${kept[*]}

    Only these need to go. Keeping gw_traefik_acme keeps the certificate, which
    Let's Encrypt reissues for the same names only five times a week.
LEFT
    return 1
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
  [[ ${missing} -eq 0 ]] || { echo "    Install the missing tools and re-run." >&2; return 1; }
  echo "    prerequisites present"
  docker_access_ok || return $?
  docker_arch_ok || return 1
  lan_matches_env
}

# Every step that runs docker does so as this user, and so do the make targets
# after the install. A fresh install run under sudo instead creates .env, at
# mode 600, owned by root, and every later command as this user cannot read it.
# The way in is the socket's group, which Docker documents as root-equivalent,
# so it is offered, never assumed - and membership reaches only sessions that
# start after it, which is why the run stops once it is granted.
docker_access_ok() {
  local sock=/var/run/docker.sock me grp reply
  docker info >/dev/null 2>&1 && return 0
  if [[ ! -S "${sock}" ]]; then
    echo "    WARNING: the Docker daemon is not answering on ${sock}; 'systemctl status docker'"
    return 0
  fi
  if [[ -w "${sock}" ]]; then
    echo "    WARNING: ${sock} is open to this user, but the daemon did not answer; 'docker info' says why"
    return 0
  fi
  me="$(id -un)"
  grp="$(stat -c %G "${sock}")"
  if [[ "${grp}" == root || "${grp}" == UNKNOWN ]]; then
    echo "    ${sock} belongs to group ${grp}, which is not one to join. Docker from its" >&2
    echo "    own Debian repository makes it root:docker, mode 660." >&2
    return 1
  fi
  if [[ " $(id -nG "${me}") " == *" ${grp} "* ]]; then
    echo "    ${me} is in the ${grp} group, but this session began before it was. Log out and"
    echo "    back in, or run 'newgrp ${grp}', then resume: ./scripts/setup.sh --from preflight"
    return 10
  fi
  if [[ ${DRY_RUN} -eq 1 ]]; then
    printf '    would offer: usermod -aG %s %s\n' "${grp}" "${me}"
    return 0
  fi
  echo "    ${me} cannot reach ${sock}, which is open to the ${grp} group only."
  echo "    Membership is root-equivalent: whatever runs as ${me} can then drive Docker,"
  echo "    and through it the host, with no sudo password and no sudo log."
  read -r -p "    Add ${me} to the ${grp} group? [y/N] " reply || reply=""
  if [[ "${reply}" != [yY] ]]; then
    echo "    Not added. The stack step and every make target that runs docker need it." >&2
    return 1
  fi
  as_root usermod -aG "${grp}" "${me}" || return 1
  echo "    Added. It reaches sessions that start from now: log out and back in, or run"
  echo "    'newgrp ${grp}', then resume: ./scripts/setup.sh --from preflight"
  return 10
}

# Every pin publishes linux/arm64, and wg-easy 15 and Authentik publish nothing
# for 32-bit ARM. Docker on a 32-bit OS asks for linux/arm/v7, and the pull then
# fails as "no match for platform in manifest: not found" - which reads as a
# wrong image name rather than the wrong operating system.
docker_arch_ok() {
  local arch
  arch="$(docker version --format '{{.Server.Arch}}' 2>/dev/null)"
  case "${arch}" in
    arm64|amd64)
      echo "    Docker pulls linux/${arch} images" ;;
    "")
      echo "    WARNING: Docker's architecture not checked — the daemon did not answer" ;;
    *)
      echo "    Docker runs as linux/${arch}. wg-easy 15 and Authentik publish only arm64" >&2
      echo "    and amd64 images, so their pulls fail with 'not found' whatever the tag." >&2
      echo "    Install the 64-bit Raspberry Pi OS." >&2
      return 1 ;;
  esac
}

# host-prep.sh points this host's resolver at PI_LAN_IP and dmz-setup.sh makes
# the addressing static, both from .env. validate.sh reads only the file, so an
# .env that agrees with itself but describes another LAN - the example's, or a
# router's before it was renumbered - passes there, and fails later as image
# pulls that cannot resolve their registry. A subshell, so the values never
# reach the environment 'docker compose' inherits in later steps.
lan_matches_env() {
  (
    load_env "${ROOT}/.env"
    if [[ ! -e "/sys/class/net/${LAN_IF:-}" ]]; then
      echo "    LAN_IF '${LAN_IF:-}' is not an interface on this host; 'ip -br link' lists them" >&2
      exit 1
    fi
    HAVE="$(ip -4 -o addr show dev "${LAN_IF}" | awk '{print $4}')" \
    VIA="$(ip -4 route show default dev "${LAN_IF}" |
             awk '{for (i = 1; i < NF; i++) if ($i == "via") print $(i + 1)}')" \
    python3 - <<'PY'
import ipaddress, os, sys

env = os.environ
iface = env["LAN_IF"]
try:
    lan = ipaddress.ip_network(env.get("LAN_SUBNET", ""), strict=False)
    router = ipaddress.ip_address(env.get("ROUTER_IP", ""))
    pi = ipaddress.ip_address(env.get("PI_LAN_IP", ""))
except ValueError as e:
    print("    .env: %s" % e, file=sys.stderr)
    sys.exit(1)

have = [ipaddress.ip_interface(a) for a in env.get("HAVE", "").split()]
via = [ipaddress.ip_address(g) for g in env.get("VIA", "").split()]
ok = True
if not any(a.ip in lan for a in have):
    print("    %s has %s, but LAN_SUBNET is %s: .env describes another network"
          % (iface, ", ".join(map(str, have)) or "no IPv4 address", lan), file=sys.stderr)
    ok = False
if router not in via:
    print("    this host's default route on %s is via %s, but ROUTER_IP is %s"
          % (iface, " and ".join(map(str, via)) or "nothing", router), file=sys.stderr)
    ok = False
if not ok:
    print("    Set LAN_SUBNET, PI_LAN_IP and ROUTER_IP in .env to this network; 'ip -4 addr show %s'"
          " and 'ip route' show it." % iface, file=sys.stderr)
    sys.exit(1)
print("    %s is on LAN_SUBNET %s, routing via ROUTER_IP %s" % (iface, lan, router))
if not any(a.ip == pi for a in have):
    print("    note: PI_LAN_IP %s is not on %s yet. The firewall step assigns it, so reserve it"
          " for this Pi on the router first (docs/05-router.md, section 1)" % (pi, iface))
PY
  )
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
  # legitimately fails on AdGuard, which serves no DNS until its wizard is done,
  # and on acme.json. The install has already happened by this point either way.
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
               settings ratelimit_subnet_len_ipv4 32 and cache_ttl_min 0.
               It serves no DNS until the wizard is done, so nothing resolves
               dns.<domain> yet: put "<PI_LAN_IP> dns.<domain>" in your
               computer's hosts file, or tunnel to it (docs/01-install.md)
               then: put its account in .env as ADGUARD_USER/ADGUARD_PASSWORD,
                     make adguard-filters            (default blocklists)
                     sudo ./scripts/failover-setup.sh (with failover on: probe
                                                       names out of the log)
                     make smoke                      (DNS should pass now)
  2. Router    docs/05-router.md — port forwards, DHCP DNS = <PI_LAN_IP> alone
               (<DNS_VIP> alone once failover is on), VLAN 20, static route.
               Change the DNS only after step 1: until then the Pi answers none
  3. wg-easy   https://vpn.<domain> — log in as admin, enable TOTP. After
               that wg-easy-config.sh can no longer log in (docs/01-install.md)
  4. Authentik https://auth.<domain>/if/flow/initial-setup/
  5. Standby   optional, and off while DNS_VIP and STANDBY_LAN_IP are empty.
               To turn it on: set both, make up, make dmz, make failover;
               then build selfhost-gateway-backup on a Pi Zero 2 W, put its
               AdGuard account in .env as STANDBY_ADGUARD_USER and
               STANDBY_ADGUARD_PASSWORD, and make schedule.
               docs/07-standby.md §8

Then confirm the parts that fail silently:

  make smoke            does the running deployment actually work
  make failover-status  who holds <DNS_VIP>, and does the standby answer
  make cache-report     is anything using the proxy
  make drill            does the newest backup actually restore
  systemctl list-timers 'gateway-*'
DONE
fi
exit "${status}"
