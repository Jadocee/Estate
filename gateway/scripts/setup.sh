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
#   ./scripts/setup.sh --reload        apply a changed .env to a running install
#   ./scripts/setup.sh --reload --renumber
#                                      and move wg-easy's peers to WG_SUBNET
#
# A reload is the same order with the install-only steps left out: it never
# writes .env, skips the preflight and the blocklists, though not the robot
# vacuum's AdGuard rules, which follow .env, and runs the firewall step only
# when what it would install differs from what is loaded. Changing a value
# after the install is otherwise the same as installing it.
#
# Steps needing root call sudo themselves, so run this as the user who owns
# the checkout rather than as root.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
# shellcheck source=scripts/trusted-admin.sh
source "${ROOT}/scripts/trusted-admin.sh"
# shellcheck source=../tools/progress.sh
source "${ROOT}/../tools/progress.sh" ||
  { echo "tools/ is not checked out beside this directory: git -C ${ROOT}/.. sparse-checkout add tools" >&2; exit 1; }

# name|needs root|description
STEPS=(
  "packages|yes|Docker's engine and plugins at their pins, held, and Debian's packages at their floors (../tools/host-packages.sh)"
  "env|no|Create .env from the example and generate the secrets it needs"
  "preflight|no|Check the tools, Docker access without sudo, a 64-bit Docker, and that .env is private and describes this LAN"
  "validate|no|Run every pre-flight check (scripts/validate.sh)"
  "host|yes|Networks, volumes, sysctls, Docker daemon, the OS baseline (scripts/host-prep.sh)"
  "stack|no|Start the containers, and recreate any still running on an older render or config/static file"
  "authentik|no|Converge Authentik on its blueprints: every route's access, Jellyfin's client, invitations (scripts/authentik-blueprints.sh)"
  "monitors|no|Converge Uptime Kuma on its declared monitors, status page and alert channel (scripts/uptime-kuma.sh)"
  "vpn|no|Keep wg-easy's host, port, DNS, masquerade device and keepalive to .env (scripts/wg-easy-config.sh)"
  "firewall|yes|VLAN and default-drop policy, auto-reverting (scripts/dmz-setup.sh)"
  "bouncer|yes|CrowdSec decisions enforced in nftables (scripts/bouncer-setup.sh)"
  "failover|yes|Floating DNS address and standby hand-off, when configured (scripts/failover-setup.sh)"
  "schedule|yes|Log rotation, pruning, backup and its off-box copy, drill, daily smoke test, the dashboard's CrowdSec and updates summaries, standby sync, heartbeat, geoblock list (scripts/schedule.sh)"
  "filters|no|Apply the default AdGuard blocklists, and the robot vacuum's rules (scripts/adguard-filters.sh)"
  "smoke|no|Prove the running deployment actually works (scripts/smoke.sh)"
)

DRY_RUN=0
ONLY=""
FROM=""
RELOAD=0
RENUMBER=0

usage() { sed -n '2,/^[^#]/p' "$0" | sed '$d' | sed 's/^# \?//'; }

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
    --reload) RELOAD=1 ;;
    --renumber) RENUMBER=1 ;;
    --only) ONLY="${2:?--only needs a step name}"; shift ;;
    --from) FROM="${2:?--from needs a step name}"; shift ;;
    --list) list_steps; exit 0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done

# A loop, not a pipe into 'grep -q': under pipefail grep's early exit could
# fail the writer with SIGPIPE, rejecting a real step about once in a thousand.
is_step() { local e; for e in "${STEPS[@]}"; do [[ "${e%%|*}" == "$1" ]] && return 0; done; return 1; }
if [[ -n "${ONLY}" ]] && ! is_step "${ONLY}"; then
  echo "No such step: ${ONLY}" >&2; list_steps >&2; exit 1
fi
if [[ -n "${FROM}" ]] && ! is_step "${FROM}"; then
  echo "No such step: ${FROM}" >&2; list_steps >&2; exit 1
fi

# What a stopped or failed run says to resume with. It keeps this run's flags,
# so following it after a dry run is another dry run, not the real install.
RESUME="./scripts/setup.sh"
[[ ${RELOAD} -eq 1 ]] && RESUME+=" --reload"
[[ ${RENUMBER} -eq 1 ]] && RESUME+=" --renumber"
[[ ${DRY_RUN} -eq 1 ]] && RESUME+=" --dry-run"
resume_at() {
  if [[ -n "${ONLY}" ]]; then echo "${RESUME} --only $1"; else echo "${RESUME} --from $1"; fi
}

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

# First: the env step asks Docker for an earlier install's volumes, and every
# step after it runs something this installs. A changed pin moves at the next
# make reload (../tools/host-packages.txt).
step_packages() {
  local tool
  tool="$(cd "${ROOT}/.." && pwd)/tools/host-packages.sh"
  if [[ ! -x "${tool}" ]]; then
    echo "    tools/ is not checked out beside this directory: git -C ${ROOT}/.. sparse-checkout add tools" >&2
    return 1
  fi
  run as_root "${tool}" "${ROOT}"
}

step_env() {
  if [[ -f .env ]]; then
    skip ".env already exists — not touching it"
    return 0
  fi

  # The secrets below are new, and an earlier install's volumes keep state bound
  # to that install's: wg-easy's account to its WG_ADMIN_PASSWORD, Postgres's
  # role to its PG_PASS, CrowdSec's bouncers to its two keys, Uptime Kuma's
  # account to its UPTIME_KUMA_PASSWORD. Each would refuse the new value later,
  # in a step that cannot see why. The volumes outlive 'docker volume prune'
  # without -a and 'docker system prune --volumes', which leave named volumes
  # alone, and 'docker compose down -v', which never removes an external one.
  # Unable to ask Docker is not the same as Docker having none, so Docker
  # access comes first here, offered as the preflight offers it.
  local vol vols kept=()
  if ! vols="$(docker volume ls -q 2>/dev/null)"; then
    docker_access_ok env || return $?
    if ! vols="$(docker volume ls -q 2>/dev/null)"; then
      if [[ ${DRY_RUN} -eq 1 ]]; then
        printf '    would stop: Docker is not answering, so volumes from an earlier install cannot be looked for\n'
        return 0
      fi
      cat >&2 <<'NODOCKER'
    Docker is not answering, so whether an earlier install's volumes survive
    cannot be checked, and secrets generated over them would be refused later.
    Install or start Docker ('systemctl status docker'), then run this step again.
NODOCKER
      return 1
    fi
  fi
  for vol in gw_wg_easy gw_authentik_db gw_crowdsec_data gw_uptime_kuma; do
    grep -qx "${vol}" <<<"${vols}" && kept+=("${vol}")
  done
  if [[ ${#kept[@]} -gt 0 ]]; then
    if [[ ${DRY_RUN} -eq 1 ]]; then
      printf '    would stop: %s survive from an earlier install\n' "${kept[*]}"
      return 0
    fi
    cat <<LEFT
    These volumes survive from an earlier install: ${kept[*]}
    They hold that install's secrets and .env would get new ones, which
    wg-easy, Postgres, CrowdSec and Uptime Kuma would each refuse. Either put
    back the .env that made them and resume:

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

  # Made at 600 rather than narrowed to it: a reader that opened it while it
  # was wider would keep that descriptor, and read the secrets written below.
  ( umask 077 && cp .env.example .env ) || { rm -f .env; return 1; }
  chmod 600 .env

  # Generated here so the placeholders validate.sh rejects are never the thing
  # standing between a fresh checkout and a working gateway.
  # The bootstrap password is safe to generate here: this step refuses above
  # while gw_authentik_db survives, and on any other database it does nothing.
  local secret pg csb csf wgpw akpw jf hm ac gf wl ld kuma value written=0
  # Nothing below stops on its own failure, and a half-written .env is skipped
  # by the next run, so every failure removes it. An empty
  # AUTHENTIK_BOOTSTRAP_PASSWORD is the dangerous one: Authentik would start
  # with its initial-setup flow open to the first visitor.
  if ! command -v openssl >/dev/null || ! command -v python3 >/dev/null; then
    rm -f .env
    echo "    openssl and python3 generate the secrets; install them and run this step again" >&2
    return 1
  fi
  secret="$(openssl rand -base64 60 | tr -d '\n')"
  pg="$(openssl rand -base64 36 | tr -d '\n')"
  csb="$(openssl rand -hex 32)"
  csf="$(openssl rand -hex 32)"
  wgpw="$(openssl rand -base64 24 | tr -d '\n')"
  akpw="$(openssl rand -base64 24 | tr -d '\n')"
  jf="$(openssl rand -hex 32)"
  hm="$(openssl rand -hex 32)"
  ac="$(openssl rand -hex 32)"
  gf="$(openssl rand -hex 32)"
  wl="$(openssl rand -hex 32)"
  ld="$(openssl rand -hex 32)"
  kuma="$(openssl rand -base64 24 | tr -d '\n')"
  # On stdin, one per line, by printf, a builtin: in an argument each would
  # be readable from /proc by every local user while python ran.
  printf '%s\n' "$secret" "$pg" "$csb" "$csf" "$wgpw" "$akpw" "$jf" "$hm" "$ac" "$gf" "$wl" "$ld" "$kuma" |
    python3 -c '
import sys, re, pathlib
secret, pg, csb, csf, wgpw, akpw, jf, hm, ac, gf, wl, ld, kuma = sys.stdin.read().split("\n")[:13]
p = pathlib.Path(".env"); s = p.read_text()
for key, value in (("AUTHENTIK_SECRET_KEY", secret), ("PG_PASS", pg),
                   ("CROWDSEC_BOUNCER_KEY", csb),
                   ("CROWDSEC_FIREWALL_BOUNCER_KEY", csf),
                   ("WG_ADMIN_PASSWORD", wgpw),
                   ("AUTHENTIK_BOOTSTRAP_PASSWORD", akpw),
                   ("JELLYFIN_OIDC_CLIENT_SECRET", jf),
                   ("HOMARR_OIDC_CLIENT_SECRET", hm),
                   ("ACTUAL_OIDC_CLIENT_SECRET", ac),
                   ("GHOSTFOLIO_OIDC_CLIENT_SECRET", gf),
                   ("WALLOS_OIDC_CLIENT_SECRET", wl),
                   ("LINKDING_OIDC_CLIENT_SECRET", ld),
                   ("UPTIME_KUMA_PASSWORD", kuma)):
    s = re.sub(r"(?m)^%s=.*$" % key, lambda _: "%s=%s" % (key, value), s)
p.write_text(s)
' && written=1
  for value in "$secret" "$pg" "$csb" "$csf" "$wgpw" "$akpw" "$jf" "$hm" "$ac" "$gf" "$wl" "$ld" "$kuma"; do
    [[ -n "${value}" ]] || written=0
  done
  # And the pair Dozzle and its agents authenticate each other with, by the
  # script that makes one for an older .env too.
  if [[ ${written} -eq 1 ]] && ! ./scripts/dozzle-pair.sh >/dev/null; then
    written=0
  fi
  if [[ ${written} -ne 1 ]] || grep -q 'generate-with' .env ||
     ! grep -qE '^AUTHENTIK_BOOTSTRAP_PASSWORD=.' .env ||
     ! grep -qE '^DOZZLE_AGENT_KEY=.' .env; then
    rm -f .env
    echo "    the secrets were not all generated and written, so .env was removed; run this step again" >&2
    return 1
  fi

  cat <<'NEXT'
    .env created at mode 600, with the thirteen generated secrets and Dozzle's
    certificate pair filled in.
    Note three of them now: WG_ADMIN_PASSWORD is wg-easy's login as 'admin',
    AUTHENTIK_BOOTSTRAP_PASSWORD is Authentik's as 'akadmin', and
    UPTIME_KUMA_PASSWORD is Uptime Kuma's as 'admin'. Two more go into
    media/.env when you install that: JELLYFIN_OIDC_CLIENT_SECRET
    as JELLYFIN_SSO_CLIENT_SECRET, and HOMARR_OIDC_CLIENT_SECRET as
    HOMARR_SSO_CLIENT_SECRET. Four go into personal/.env when you
    install that, each <APP>_OIDC_CLIENT_SECRET as <APP>_SSO_CLIENT_SECRET for
    ACTUAL, GHOSTFOLIO, WALLOS and LINKDING. DOZZLE_AGENT_CERT and
    DOZZLE_AGENT_KEY go into media/.env as they are, for its logs
    profile, with that VM's address and 7007 in DOZZLE_REMOTE_AGENTS here
    (docs/03-security.md, "Dozzle's agents"). Each VM's COMPOSE_PROFILES comes
    back here: the media VM's as MEDIA_PROFILES, the apps VM's as
    APPS_PROFILES and the personal VM's as PERSONAL_PROFILES.

    Still to do by hand, because only you know them:
      DOMAIN, ACME_EMAIL, CF_DNS_API_TOKEN
      LAN_IF, LAN_SUBNET, PI_LAN_IP, ROUTER_IP
      WG_HOST

    Leave PROXMOX_HOST, each VM_*_HOST and the DMZ's two hosts empty until
    each runs; set them then, and make reload (docs/08-proxmox.md §13).

    Then re-run: ./scripts/setup.sh --from preflight
NEXT
  return 10   # stop the run: the operator has to edit .env before anything else
}

step_preflight() {
  local missing=0 tool
  env_private || return 1
  for tool in docker python3; do
    command -v "${tool}" >/dev/null || { echo "    missing: ${tool}"; missing=1; }
  done
  docker compose version >/dev/null 2>&1 ||
    { echo "    missing: docker compose (v2 plugin)"; missing=1; }
  if command -v python3 >/dev/null && ! python3 -c 'import yaml' 2>/dev/null; then
    echo "    missing: PyYAML, which the validate, authentik and monitors steps read YAML with: sudo apt install python3-yaml"
    missing=1
  fi
  # Needed by later steps rather than this one, so they are reported now
  # instead of failing halfway through a firewall change.
  for tool in nft logrotate; do
    command -v "${tool}" >/dev/null ||
      echo "    WARNING: ${tool} absent — the firewall and schedule steps need it"
  done
  # The failover step installs dig, and with failover off nothing does, while
  # the schedule step installs no timer at all without it once HEARTBEAT_URL
  # is set. A subshell, so .env never reaches the steps after this one.
  if ! command -v dig >/dev/null && [[ -f .env ]] &&
     ( load_env "${ROOT}/.env"
       [[ -n "${HEARTBEAT_URL:-}" && -z "${DNS_VIP:-}${STANDBY_LAN_IP:-}" ]] ); then
    echo "    WARNING: dig absent — the schedule step needs it for HEARTBEAT_URL: sudo apt install bind9-dnsutils"
  fi
  [[ ${missing} -eq 0 ]] || { echo "    Install the missing tools and re-run." >&2; return 1; }
  echo "    prerequisites present"
  docker_access_ok || return $?
  docker_arch_ok || return 1
  lan_matches_env
}

# .env holds every secret here. The env step makes it 600, but a restore
# decrypted with a redirect, or a copy from another machine, leaves it at the
# umask, readable by every local account, and an install resumed from here
# never passes the env step again. No other account has a reason to read it.
env_private() {
  local mode
  [[ -f .env ]] || return 0
  mode="$(stat -L -c %a .env)" || return 1
  (( 8#${mode} & 8#077 )) || return 0
  if [[ ${DRY_RUN} -eq 1 ]]; then
    printf '    would run: chmod 600 .env, which other local accounts can read at mode %s\n' "${mode}"
  elif chmod 600 .env 2>/dev/null; then
    echo "    .env was mode ${mode}, readable by other local accounts; it is 600 now"
  else
    echo "    .env is mode ${mode}, readable by other local accounts, and belongs to $(stat -L -c %U .env)," >&2
    echo "    not $(id -un), who runs every later step: sudo chown $(id -un): .env && chmod 600 .env" >&2
    return 1
  fi
}

# Every step that runs docker does so as this user, and so do the make targets
# after the install. A fresh install run under sudo instead creates .env, at
# mode 600, owned by root, and every later command as this user cannot read it.
# The way in is the socket's group, which Docker documents as root-equivalent,
# so it is offered, never assumed - and membership reaches only sessions that
# start after it, which is why the run stops once it is granted, saying to
# resume at the step that asked.
docker_access_ok() {
  local from="${1:-preflight}" sock=/var/run/docker.sock me grp reply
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
    echo "    back in, or run 'newgrp ${grp}', then resume: $(resume_at "${from}")"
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
  echo "    'newgrp ${grp}', then resume: $(resume_at "${from}")"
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
step_bouncer()  { run as_root ./scripts/bouncer-setup.sh; }
step_failover() { run as_root ./scripts/failover-setup.sh; }
step_schedule() { run as_root ./scripts/schedule.sh; }

step_authentik() { run ./scripts/authentik-blueprints.sh; }
step_monitors()  { run ./scripts/uptime-kuma.sh; }

step_vpn() {
  if [[ ${RENUMBER} -eq 1 ]]; then
    run ./scripts/wg-easy-config.sh --renumber
  else
    run ./scripts/wg-easy-config.sh
  fi
}

# config-render rewrites every file on each 'up', but 'up' recreates only the
# services whose own Compose configuration changed. The others go on with what
# they read at their last start: Squid, Vector and CrowdSec with all of it, and
# Traefik with its static file and, for its decision stream, the LAPI key - its
# routes it watches, and each rebuild of them re-reads the key for AppSec alone
# (bouncer.go at plugin v1.8.2 starts the stream once per process). So a
# changed .env or template reached the routes and nothing else, and after a
# plain 'make up' it still does. The stack step recreates each reader whose
# files now differ from what it started with. That is recorded in READ_RECORD
# at the end of every stack step, against the container and the moment it
# started. A reader started since by anything else - a reboot, 'make up',
# 'make restart' - read what its files held just before this 'up', provided
# nothing rewrote them after it started; otherwise what it read is not known,
# and it is recreated. Each tree is named after the service that reads it.
READERS=(traefik squid vector crowdsec)
READ_RECORD="${ROOT}/config/rendered/.readers"
# Each file a service mounts from config/static, as service|path under it.
# Read at the service's start like a render, and no 'up' recreates it for a
# changed one, since a bind mount's contents are not part of Compose's model:
# acquis.yaml changed by a 'git pull' reached CrowdSec only at its next
# restart, and so did the socket proxies' configurations and Unbound's. Each
# counts as part of its service's tree, which makes that service a reader
# too, Homepage of config/rendered/homepage as well as its header; validate.sh
# fails a file mounted from config/static missing here.
STATIC_READS=(
  "crowdsec|crowdsec/acquis.yaml"
  "docker-socket-proxy|socket-proxy/haproxy.cfg.template"
  "dashboard-socket-proxy|socket-proxy/dashboard.cfg"
  "dozzle-socket-proxy|socket-proxy/dozzle.cfg"
  "dozzle|dozzle/dozzle.yml"
  "homepage|homepage/purplecoral-header.jpg"
  "unbound|unbound/unbound.conf"
)
# Every reader the stack step follows, the rendered trees' first, and the
# files STATIC_READS gives each, as rendered_state names them, between spaces.
TRACKED=("${READERS[@]}")
declare -A STATIC_OF=()
for entry in "${STATIC_READS[@]}"; do
  [[ " ${TRACKED[*]} " == *" ${entry%%|*} "* ]] || TRACKED+=("${entry%%|*}")
  STATIC_OF[${entry%%|*}]+=" ./${entry#*|} "
done

# One line per rendered file, its hash and path, then one per file, '@', its
# mtime in seconds and as a date to the nanosecond, and its path. Nothing when
# config-render could not be read, so the caller's check of that still holds.
rendered_state() {
  local out
  out="$(docker compose run --rm --no-deps -T config-render sh -c '
    cd /out && find . -type f ! -name ".*" ! -name "*.rendering" | sort > /tmp/files &&
      xargs -r sha256sum < /tmp/files && xargs -r stat -c "@ %Y %y %n" < /tmp/files' 2>/dev/null </dev/null)"
  [[ -n "${out}" ]] || return 0
  printf '%s\n' "${out}"
  (cd "${ROOT}/config/static" && for f in "${STATIC_READS[@]#*|}"; do
     sha256sum "${f}" | sed 's|  |  ./|'; stat -c '@ %Y %y ./%n' "${f}"; done)
}

# A reader's tree in a rendered_state listing, without Traefik's dynamic
# routes, which it watches: its files below its own name and those
# STATIC_READS gives it, the hash of them, and its newest mtime in
# nanoseconds, nineteen digits compared as strings so awk loses none of them.
tree_hash() {
  awk -v t="./$2/" -v s="${STATIC_OF[$2]:-}" '$1 != "@" &&
      (index($2, t) == 1 && $2 !~ /^\.\/traefik\/dynamic\// || index(s, " " $2 " ")) {print $1, $2}' <<<"$1" |
    sha256sum | cut -d' ' -f1
}
tree_written() {
  awk -v t="./$2/" -v s="${STATIC_OF[$2]:-}" '$1 == "@" &&
      (index($6, t) == 1 && $6 !~ /^\.\/traefik\/dynamic\// || index(s, " " $6 " ")) {
      f = $4; sub(/^[^.]*\.?/, "", f); v = $2 substr(f "000000000", 1, 9) ""
      if (m == "" || v > m) m = v
    } END {print (m == "" ? 0 : m)}' <<<"$1"
}

# Each reader has now read this render: started by the 'up', recreated, or
# found to be on it already.
record_readers() {
  local line
  while IFS= read -r line; do
    [[ -z "${line}" ]] || printf '%s %s\n' "${line}" "$(tree_hash "$2" "${line%% *}")"
  done <<<"$1"
}

reader_state() {
  local svc id
  for svc in "${TRACKED[@]}"; do
    id="$(docker compose ps -a -q "${svc}" 2>/dev/null)"
    [[ -n "${id}" ]] && printf '%s %s\n' "${svc}" "$(docker inspect -f '{{.Id}} {{.State.StartedAt}}' "${id}" 2>/dev/null)"
  done
}

# The bridges host-prep.sh declares that the loaded table inet gateway does
# not name, one per line; nothing when it names them all or is not loaded.
# forward drops every bridge it does not name, the traffic between containers
# on one bridge included, so containers moved onto a new network by the stack
# step would be cut off until the firewall step, four steps on, loaded rules
# that name it, and for good if those rules were then reverted.
bridges_unknown() {
  local loaded bridge
  loaded="$(as_root nft list table inet gateway 2>/dev/null)" || return 0
  while IFS= read -r bridge; do
    grep -qF "\"${bridge}\"" <<<"${loaded}" || echo "${bridge}"
  done < <(sed -n 's/^  "[^|]*|[^|]*|[^|]*|\([^"]*\)"$/\1/p' scripts/host-prep.sh)
}

step_stack() {
  local before after state_before state_after line svc seen start_ns active stale=() why=() unknown
  if [[ ${DRY_RUN} -eq 1 ]]; then
    printf '    would run: scripts/secret-files.sh, docker compose up -d, then recreate any of %s still running on older files, the firewall step first if the loaded ruleset does not name every bridge\n' "${TRACKED[*]}"
    return 0
  fi
  # The host step writes them too, but --only stack and --from stack leave it out.
  as_root ./scripts/secret-files.sh || return 1
  unknown="$(bridges_unknown | xargs)"
  if [[ -n "${unknown}" ]]; then
    echo "    the loaded ruleset does not name ${unknown}, so it would drop the traffic of their containers: the firewall step comes first"
    step_firewall || return
  fi
  before="$(rendered_state)"
  state_before="$(reader_state)"
  # Uptime Kuma's image is made from images/uptime-kuma: pulled from the
  # estate's registry where CI published it for exactly these files, else
  # built here (tools/images.sh), and built here where tools/ is not checked
  # out. Every time, not once: its tag names the upstream release, not the
  # Dockerfile, and a pull or a build that nothing changed takes seconds.
  if [[ -x "${ROOT}/../tools/images.sh" ]]; then "${ROOT}/../tools/images.sh" "${ROOT}" || return 1; else docker compose build --quiet || return 1; fi
  docker compose up -d || return 1
  # Compose leaves a container running when its profile is switched off, down
  # included, so a DDNS updater whose token was cleared would go on writing
  # WG_HOST with it.
  active="$(docker compose config --services 2>/dev/null)" || active=""
  if [[ -n "${active}" ]] && ! grep -qx cloudflare-ddns <<<"${active}" &&
     docker inspect gw-cloudflare-ddns >/dev/null 2>&1; then
    echo "    removing gw-cloudflare-ddns: COMPOSE_PROFILES no longer names ddns"
    docker rm -f gw-cloudflare-ddns >/dev/null || return 1
  fi
  after="$(rendered_state)"
  if [[ -z "${after}" ]]; then
    echo "    could not read what config-render wrote: docker compose run --rm config-render ls -R /out" >&2
    return 1
  fi
  state_after="$(reader_state)"
  for svc in "${TRACKED[@]}"; do
    line="$(grep "^${svc} " <<<"${state_after}")"
    # Absent, or started by this 'up', after config-render had finished.
    [[ -z "${line}" || "${line}" != "$(grep "^${svc} " <<<"${state_before}")" ]] && continue
    seen="$(awk -v k="${line}" '$1 " " $2 " " $3 == k {print $4}' "${READ_RECORD}" 2>/dev/null)"
    if [[ -z "${seen}" && -n "${before}" ]]; then
      start_ns="$(date -d "${line##* }" +%s%N 2>/dev/null)"
      if [[ "${start_ns}" =~ ^[0-9]{19}$ && "$(tree_written "${before}" "${svc}")" -le ${start_ns} ]]; then
        seen="$(tree_hash "${before}" "${svc}")"
      fi
    fi
    if [[ -z "${seen}" ]]; then
      stale+=("${svc}"); why+=("${svc}: started before its files were last written, and what it read then is not recorded")
    elif [[ "${seen}" != "$(tree_hash "${after}" "${svc}")" ]]; then
      stale+=("${svc}"); why+=("${svc}: its configuration changed since it started")
    fi
  done
  if [[ ${#stale[@]} -eq 0 ]]; then
    echo "    every service that reads a render or a file from config/static has read the current one"
  else
    printf '    %s\n' "${why[@]}"
    echo "    recreating ${stale[*]}"
    docker compose up -d --force-recreate --no-deps "${stale[@]}" || return 1
    state_after="$(reader_state)"
  fi
  if ! { record_readers "${state_after}" "${after}" > "${READ_RECORD}.new" &&
         mv -f "${READ_RECORD}.new" "${READ_RECORD}"; } 2>/dev/null; then
    echo "    note: ${READ_RECORD} could not be written, so the next stack step may recreate a reader that is already current"
  fi
}

# In a reload, and in an install once the stack step has run it already, the
# firewall step runs only when what it would install differs from what is
# installed, or the ruleset is not loaded. Applying it asks for 'keep' within
# 120 seconds and reloads every rule, a cost worth paying for a change and not
# for a re-run. 'make dmz' applies it regardless. A subshell, so .env never
# reaches the environment later steps inherit.
firewall_current() {
  (
    load_env "${ROOT}/.env"
    trusted_admin_lan || exit 1
    stage="$(mktemp -d)"
    trap 'rm -rf "${stage}"' EXIT
    render_trees "${ROOT}" "${stage}" nftables network >/dev/null || exit 1
    cat "${stage}/nftables/gateway.nft" > "${stage}/candidate"
    for part in standby iot geo; do
      if [[ -f "${stage}/nftables/${part}.nft" ]]; then
        cat "${stage}/nftables/${part}.nft" >> "${stage}/candidate"
      fi
    done
    same=0
    if cmp -s "${stage}/candidate" /etc/nftables.conf; then
      same=1
    else
      echo "    /etc/nftables.conf differs from what .env renders:"
      diff -U1 /etc/nftables.conf "${stage}/candidate" 2>&1 | sed -n '1,80p' | sed 's/^/      /'
    fi
    for unit in "${stage}"/network/*; do
      installed="/etc/systemd/network/$(basename "${unit}")"
      if ! cmp -s "${unit}" "${installed}"; then
        echo "    ${installed} differs from what .env renders:"
        diff -U1 "${installed}" "${unit}" 2>&1 | sed -n '1,40p' | sed 's/^/      /'
        same=0
      fi
    done
    # Without nftables.service's own stop, an nftables upgrade flushes Docker's
    # tables and every ban; an install from before dmz-setup.sh wrote it lacks it.
    for f in "gateway-stop.nft|/etc/nftables-gateway-stop.nft" \
             "nftables.service.d/gateway.conf|/etc/systemd/system/nftables.service.d/gateway.conf"; do
      if ! cmp -s "${ROOT}/config/static/nftables/${f%%|*}" "${f#*|}"; then
        echo "    ${f#*|} is missing or differs from config/static/nftables/${f%%|*}"
        same=0
      fi
    done
    if [[ ${same} -eq 1 ]] && ! as_root nft list table inet gateway >/dev/null 2>&1; then
      echo "    the installed ruleset matches, but table inet gateway is not loaded"
      same=0
    fi
    # A DROP dockerd left on iptables' FORWARD policy is dmz-setup.sh's to set back.
    if [[ ${same} -eq 1 ]] && grep -qx -- '-P FORWARD DROP' <<<"$(as_root iptables -S FORWARD 2>/dev/null)"; then
      echo "    the installed ruleset is loaded, but iptables' FORWARD policy is DROP, which drops the DMZ's forwarded traffic"
      same=0
    fi
    [[ ${same} -eq 1 ]]
  )
}

# Set once dmz-setup.sh has run here. The stack step runs the firewall step
# ahead of itself when the loaded ruleset leaves out a bridge, and an install's
# own firewall step, four steps on, would otherwise apply the same rules again
# and ask for 'keep' a second time.
FIREWALL_RAN=0

step_firewall() {
  if [[ ${RELOAD} -eq 1 && ${DRY_RUN} -eq 1 ]]; then
    printf '    would run, if what it installs differs from what is loaded: as_root ./scripts/dmz-setup.sh\n'
    return 0
  fi
  if [[ ${RELOAD} -eq 1 || ${FIREWALL_RAN} -eq 1 ]] && firewall_current; then
    skip "the ruleset and the network units already match .env, and the ruleset is loaded"
    return 0
  fi
  run as_root ./scripts/dmz-setup.sh || return
  [[ ${DRY_RUN} -eq 1 ]] || FIREWALL_RAN=1
  # The DDNS updater's last cycle ran under the ruleset this one replaced - on
  # the reload that first loads gw-ddns's rules, a first cycle that reached
  # nothing - and its next is five minutes away, after the smoke step reads it.
  # Restarted, it runs one now.
  if [[ ${DRY_RUN} -eq 0 && "$(docker inspect -f '{{.State.Running}}' gw-cloudflare-ddns 2>/dev/null)" == true ]]; then
    echo "    restarting gw-cloudflare-ddns, so its next cycle runs under this ruleset"
    docker restart gw-cloudflare-ddns >/dev/null || return 1
  fi
}

# Blocklists need AdGuard's admin account, which only exists once the setup
# wizard has been run - and that is a browser step this script cannot do. So
# this never fails the install; it either applies them or explains when to.
# A reload leaves the blocklists as the owner keeps them and writes only the
# vacuum's rules, which follow .env's IOT_VACUUM_HOST (docs/09-iot.md §8.3).
step_filters() {
  local args=() what="blocklists and the vacuum's rules"
  [[ ${RELOAD} -eq 1 ]] && args=(--rules) what="the vacuum's rules"
  if [[ ! -f .env ]] || ! grep -qE '^[[:space:]]*ADGUARD_USER=.' .env; then
    skip "AdGuard credentials not in .env — run 'make adguard-filters' after the wizard"
    return 0
  fi
  if [[ ${DRY_RUN} -eq 1 ]]; then
    printf '    would run: ./scripts/adguard-filters.sh%s\n' "${args[*]/#/ }"
    return 0
  fi
  ./scripts/adguard-filters.sh "${args[@]}" ||
    echo "    ${what} not applied, for the reason above — make adguard-filters applies them once it is put right"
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
  # on acme.json, and, as root or where sudo does not ask, on wg-easy's TOTP,
  # which needs a code from the operator's authenticator, so no script here
  # turns it on, and which goes on only after the vpn step above. The install
  # has already happened by this point either way.
  ./scripts/smoke.sh ||
    echo "    smoke test not clean — finish the post-install steps in docs/01-install.md, then 'make smoke'"
  return 0
}

# --- driver -----------------------------------------------------------------

SELECTED=()
started=0
[[ -z "${FROM}" ]] && started=1
for entry in "${STEPS[@]}"; do
  name="${entry%%|*}"
  [[ -n "${FROM}" && "${name}" == "${FROM}" ]] && started=1
  [[ ${started} -eq 1 ]] || continue
  [[ -z "${ONLY}" || "${ONLY}" == "${name}" ]] || continue
  [[ ${RELOAD} -eq 1 && " env preflight " == *" ${name} "* ]] && continue
  SELECTED+=("${entry}")
done

if [[ ${RELOAD} -eq 1 ]]; then
  echo "Applying .env to the running install. The env and preflight steps belong to an"
  echo "install and are left out, and the filters step writes the vacuum's rules alone."
fi
status=0

progress_start "${#SELECTED[@]}"
for entry in "${SELECTED[@]}"; do
  IFS='|' read -r name needs_root desc <<<"${entry}"

  label="${name}"
  [[ "${needs_root}" == "yes" ]] && label+=" (needs root)"
  progress_step "${label}" "${desc}"
  "step_${name}"
  rc=$?

  if [[ ${rc} -eq 10 ]]; then
    progress_end "paused after ${name}"
    echo "Stopping here — the next step needs your input."
    exit 0
  fi
  if [[ ${rc} -ne 0 ]]; then
    progress_fail "stopped at ${name}"
    echo "Step '${name}' failed (exit ${rc}). Fix it, then resume with:" >&2
    echo "  $(resume_at "${name}")" >&2
    status=1
    break
  fi
done
[[ ${status} -eq 0 ]] && progress_end "done"

if [[ ${status} -eq 0 && ${RELOAD} -eq 1 ]]; then
  cat <<'RELOADED'

Reload complete. What .env also names, and no script here can change:

  Router      PI_LAN_IP: its reservation, the WireGuard forward, the
              advertised DNS and the static route to the DMZ. WG_PORT: the
              one UDP forward. DMZ_SUBNET: the static route (docs/05-router.md)
  Public DNS  WG_HOST: an A record at the WAN address, DNS-only, which
              gw-cloudflare-ddns keeps while CF_DDNS_API_TOKEN is set; its
              proxy status stays as you leave it. DOMAIN: no address records
              at all, publicly
  AdGuard     DOMAIN or PI_LAN_IP: the *.<domain> rewrite, and a WG_HOST outside
              DOMAIN, if peers at home should reach wg0 directly
              (docs/01-install.md, Changing .env after the install)
  Jellyfin    DOMAIN or JELLYFIN_OIDC_CLIENT_SECRET: the same value in
              media/.env, then its make sso
  Homarr      DOMAIN or HOMARR_OIDC_CLIENT_SECRET: the same value in
              media/.env, as HOMARR_SSO_CLIENT_SECRET for the
              secret, then its make reload
  Personal VM DOMAIN, or ACTUAL_, GHOSTFOLIO_, WALLOS_ or
              LINKDING_OIDC_CLIENT_SECRET: the same value in
              personal/.env, each as <APP>_SSO_CLIENT_SECRET for
              the secret, then its make reload
  VMs         DOMAIN, PI_LAN_IP, ADMIN_SUBNET or a VM's address
              (VM_APPS_HOST, VM_MEDIA_HOST, VM_PERSONAL_HOST): the same value
              in each VM's .env, then its make reload; a VM's address also
              needs the router's reservation, outside its DHCP pool
  Uptime Kuma UPTIME_KUMA_PASSWORD: the admin account's password, changed
              in Kuma's settings too, or the monitors step is refused
  Devices     DMZ hosts after a changed DMZ_PI_IP or PI_LAN_IP; WireGuard peers
              after a changed WG_HOST, WG_PORT, PI_LAN_IP or WG_SUBNET, which the
              vpn step lists above; an administrator's own device, given an
              address inside a changed WG_ADMIN_SUBNET in wg-easy
RELOADED
elif [[ ${status} -eq 0 ]]; then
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
                     make adguard-filters            (default blocklists, and
                                                      the vacuum's rules)
                     sudo ./scripts/failover-setup.sh (with failover on: probe
                                                       names out of the log)
                     make smoke                      (DNS should pass now)
  2. Router    docs/05-router.md — the WireGuard forward and nothing else,
               DHCP DNS = <PI_LAN_IP> alone
               (<DNS_VIP> alone once failover is on), VLAN 20, static route.
               Change the DNS only after step 1: until then the Pi answers none
  3. wg-easy   https://vpn.<domain> — log in as admin, open Account,
               Enable Two Factor Authentication, then change the password
               there and leave WG_ADMIN_PASSWORD in .env as it is; sudo make
               smoke and the daily run fail until both are done. After that no
               script can write to it: make reload names any value to set by
               hand (docs/01-install.md)
  4. Authentik https://auth.<domain> — sign in as akadmin with
               AUTHENTIK_BOOTSTRAP_PASSWORD and enrol a second factor; the
               routes, groups and Jellyfin's client are already there.
               make invite adds someone to the household (docs/01-install.md)
  5. Standby   optional, and off while DNS_VIP and STANDBY_LAN_IP are empty.
               To turn it on: set both, then make reload; then build
               standby/ on a Pi Zero 2 W, put its AdGuard
               account in .env as STANDBY_ADGUARD_USER and
               STANDBY_ADGUARD_PASSWORD, copy its tls/adguard.crt here and
               name it as STANDBY_ADGUARD_CERT, and make reload again.
               docs/07-standby.md §8

Then confirm the parts that fail silently:

  https://status.<domain>  Uptime Kuma, as admin with UPTIME_KUMA_PASSWORD:
                        every route, service and scheduled job, alerting
                        through ALERT_URL
  make smoke            does the running deployment actually work
  make failover-status  with failover on: who holds <DNS_VIP>, and does the
                        standby answer
  make cache-report     is anything using the proxy
  make drill            does the newest backup actually restore
  systemctl list-timers 'gateway-*'
DONE
fi
exit "${status}"
