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

# sso comes before plugins: the plugins step fails anything in Jellyfin's
# plugins directory but the pins, and the sso step is what replaces the SSO
# plugin's previous version once its pin moves.
STEPS=(packages preflight env validate host firewall seed stack seeding sso plugins dashboard transcode schedule smoke)
declare -A WHAT=(
  [packages]="Docker's engine and plugins at their pins, held, and Debian's packages at their floors (root)"
  [preflight]="the tools, the docker group, and that .env describes this host"
  [env]="generate every empty secret in .env, or adopt the one an app already holds"
  [validate]="scripts/validate.sh"
  [host]="the account, the trees, Docker's daemon.json, the networks, the secret files and the OS baseline (root)"
  [firewall]="table inet media, with a 120-second revert unless kept (root)"
  [seed]="qBittorrent's account, key and static port; Jellyfin's known proxy (root)"
  [stack]="pull the images, build Homarr's, and start everything COMPOSE_PROFILES enables"
  [seeding]="qBittorrent's share limit from .env: by default, stop each torrent as it completes"
  [sso]="Jellyfin's sign-in through Authentik, once JELLYFIN_SSO_CLIENT_SECRET is in .env (root)"
  [plugins]="Jellyfin's pinned plugins: Intro Skipper, and no other in its plugins directory (root)"
  [dashboard]="Homarr's groups, permissions, boards and integrations from config/static/homarr/dashboard.yaml, with the homarr profile on"
  [transcode]="prove the NVIDIA card inside Jellyfin, then set Jellyfin to transcode on it"
  [schedule]="the heal, backup, drill and smoke timers, and the off-box push once configured (root)"
  [smoke]="prove the running stack works and does not leak (root)"
)
RELOAD_STEPS=(packages env validate host firewall seed stack seeding sso plugins dashboard transcode schedule)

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
  if [[ "$(ip -4 -o addr show dev "${LAN_IF}" 2>/dev/null)" != *" ${VM_MEDIA_HOST}/"* ]]; then
    echo "${LAN_IF} does not hold ${VM_MEDIA_HOST} on this host:" >&2
    ip -4 -br addr >&2
    echo "Every port binds to VM_MEDIA_HOST and the firewall filters LAN_IF, so both must be this VM's." >&2
    return 1
  fi
  [[ -c /dev/net/tun ]] || { echo "/dev/net/tun is missing; gluetun needs it." >&2; return 1; }
  if [[ "${COMPOSE_FILE}" == *gpu-intel* && ! -e /dev/dri/renderD128 ]]; then
    echo "COMPOSE_FILE names compose.gpu-intel.yaml, and /dev/dri/renderD128 does not exist (docs/01-proxmox.md)." >&2
    return 1
  fi
  if [[ "${COMPOSE_FILE}" == *gpu-nvidia* ]] && ! nvidia-smi >/dev/null 2>&1; then
    echo "COMPOSE_FILE names compose.gpu-nvidia.yaml, and nvidia-smi fails on this host (docs/01-proxmox.md)." >&2
    return 1
  fi
  # Docker serves the file's device request through the toolkit: by CDI, or by its older hook.
  if [[ "${COMPOSE_FILE}" == *gpu-nvidia* ]] && ! command -v nvidia-cdi-hook >/dev/null &&
       ! command -v nvidia-container-runtime-hook >/dev/null; then
    echo "COMPOSE_FILE names compose.gpu-nvidia.yaml, and the NVIDIA Container Toolkit is not installed (docs/01-proxmox.md, section 3)." >&2
    return 1
  fi
  echo "Preflight passed: $(docker --version), compose ${v}, ${LAN_IF} holds ${VM_MEDIA_HOST}."
}

# A secret bound to state an app has already written is never replaced: the
# consumers were configured with the old one. An *arr's key is adopted from
# its config.xml instead; anything else stops, naming the way out.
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
elif kind == "qbt":
    print("qbt_" + "".join(secrets.choice(alnum) for _ in range(28)))
elif kind == "tdarr":
    print("tapi_" + secrets.token_hex(16))
else:
    print("".join(secrets.choice(alnum) for _ in range(int(kind))))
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
  # Whether an app has left state at the path, asked as root and answered in
  # words: sudo exits 1 when it cannot authenticate, as test does for a
  # missing path, so no answer stops the step.
  state() {
    local answer
    answer="$(as_root sh -c "if $1; then echo yes; else echo no; fi" sh "$2")" || true
    case "${answer}" in
      yes|no) echo "${answer}" ;;
      *) echo "sudo failed, so whether $2 holds state is unknown; nothing was generated over it." >&2
         return 1 ;;
    esac
  }

  local app key file existing held
  for pair in sonarr:SONARR_API_KEY radarr:RADARR_API_KEY prowlarr:PROWLARR_API_KEY \
              lidarr:LIDARR_API_KEY bookshelf:BOOKSHELF_API_KEY; do
    app="${pair%%:*}" key="${pair#*:}"
    [[ -z "${!key:-}" ]] || continue
    file="${CONFIG_ROOT}/${app}/config.xml"
    held="$(state '[ -e "$1" ]' "${file}")" || return 1
    if [[ "${held}" == yes ]]; then
      existing="$(as_root cat "${file}" | python3 -c 'import re,sys; m=re.search(r"<ApiKey>([0-9a-f]{32})</ApiKey>", sys.stdin.read()); print(m.group(1) if m else "")')"
      if [[ -z "${existing}" ]]; then
        echo "${file} exists and holds no API key this can adopt; set ${key} by hand." >&2
        return 1
      fi
      put "${key}" "${existing}"
      echo "adopted ${key} from ${file}"
    else
      put "${key}" "$(gen hex)"
      echo "generated ${key}"
    fi
  done

  # The *arrs store qBittorrent's password, so one its configuration holds is
  # never replaced. Its API key is stored nowhere but there, and every consumer
  # reads it from .env: the configuration's is adopted, or a new one made,
  # which the seed step then writes into it.
  file="${CONFIG_ROOT}/qbittorrent/qBittorrent/qBittorrent.conf"
  if [[ -z "${QBITTORRENT_PASSWORD:-}" ]]; then
    held="$(state '[ -e "$1" ]' "${file}")" || return 1
    if [[ "${held}" == yes ]]; then
      echo "qBittorrent already has a configuration, and .env lacks its password." >&2
      echo "Put the account you use into .env and run this again, then, with qBittorrent stopped," >&2
      echo "sudo ./scripts/seed.sh --converge. Every *arr that stores the password needs it too." >&2
      return 1
    fi
    put QBITTORRENT_PASSWORD "$(gen 24)"
    echo "generated QBITTORRENT_PASSWORD"
  fi
  if [[ -z "${QBITTORRENT_API_KEY:-}" ]]; then
    held="$(state '[ -e "$1" ]' "${file}")" || return 1
    existing=""
    if [[ "${held}" == yes ]]; then
      # Where qBittorrent reads it, as seed.sh does: [WebUI]'s APIKey, or in a
      # file 5.3.0 has not yet moved, [Preferences]' WebUI\APIKey if present.
      existing="$(as_root cat "${file}" | python3 -c '
import re, sys
section, keys = None, {}
for line in sys.stdin.read().splitlines():
    if line.startswith("[") and line.endswith("]"):
        section = line[1:-1]
    elif "=" in line:
        name, value = line.split("=", 1)
        keys[(section, name)] = value
version = keys.get(("Meta", "MigrationVersion"), "0")
moved = version.isdigit() and int(version) >= 11
key = keys.get(("WebUI", "APIKey"), "") if moved else keys.get(("Preferences", "WebUI\\APIKey"), keys.get(("WebUI", "APIKey"), ""))
print(key if re.fullmatch(r"qbt_[A-Za-z0-9]{28}", key) else "")')" || return 1
    fi
    if [[ -n "${existing}" ]]; then
      put QBITTORRENT_API_KEY "${existing}"
      echo "adopted QBITTORRENT_API_KEY from ${file}"
    else
      put QBITTORRENT_API_KEY "$(gen qbt)"
      echo "generated QBITTORRENT_API_KEY"
    fi
  fi

  # Postgres takes its password once, at initdb; a new one would not open the
  # database the old one created.
  for pair in jellystat-db:JELLYSTAT_DB_PASSWORD dispatcharr/db:DISPATCHARR_DB_PASSWORD; do
    app="${pair%%:*}" key="${pair#*:}"
    [[ -z "${!key:-}" ]] || continue
    held="$(state '[ -n "$(ls -A "$1" 2>/dev/null)" ]' "${CONFIG_ROOT}/${app}")" || return 1
    if [[ "${held}" == yes ]]; then
      echo "${CONFIG_ROOT}/${app} holds a database, and ${key} is empty." >&2
      echo "Restore the old .env's value, or remove that directory to start the database afresh." >&2
      return 1
    fi
    put "${key}" "$(gen 32)"
    echo "generated ${key}"
  done
  # Homarr encrypts its integration secrets with this key; a new one would not
  # open the ones its database holds.
  if [[ -z "${HOMARR_SECRET_ENCRYPTION_KEY:-}" ]]; then
    held="$(state '[ -e "$1" ]' "${CONFIG_ROOT}/homarr/db/db.sqlite")" || return 1
    if [[ "${held}" == yes ]]; then
      echo "${CONFIG_ROOT}/homarr/db holds Homarr's database, and HOMARR_SECRET_ENCRYPTION_KEY is empty." >&2
      echo "Restore the old .env's value, or set a new one (openssl rand -hex 32) and run make dashboard," >&2
      echo "which writes every secret Homarr keeps again." >&2
      return 1
    fi
    put HOMARR_SECRET_ENCRYPTION_KEY "$(gen hex32)"
    echo "generated HOMARR_SECRET_ENCRYPTION_KEY"
  fi
  # qui encrypts what it stores with a key taken from this; a new one would
  # not open qBittorrent's API key in its database.
  if [[ -z "${QUI_SESSION_SECRET:-}" ]]; then
    held="$(state '[ -e "$1" ]' "${CONFIG_ROOT}/qui/qui.db")" || return 1
    if [[ "${held}" == yes ]]; then
      echo "${CONFIG_ROOT}/qui holds qui's database, and QUI_SESSION_SECRET is empty." >&2
      echo "Restore the old .env's value, or set a new one (openssl rand -hex 32) and give qui" >&2
      echo "qBittorrent's API key again, in Settings, Instances." >&2
      return 1
    fi
    put QUI_SESSION_SECRET "$(gen hex32)"
    echo "generated QUI_SESSION_SECRET"
  fi
  [[ -n "${JELLYSTAT_JWT_SECRET:-}" ]] || { put JELLYSTAT_JWT_SECRET "$(gen 48)"; echo "generated JELLYSTAT_JWT_SECRET"; }
  # Only the first password of qui's account: qui-account.sh leaves one that
  # exists alone.
  [[ -n "${QUI_PASSWORD:-}" ]] || { put QUI_PASSWORD "$(gen 24)"; echo "generated QUI_PASSWORD"; }
  # Seeded into Tdarr's configuration once; a later one is simply a new key.
  [[ -n "${TDARR_API_KEY:-}" ]] || { put TDARR_API_KEY "$(gen tdarr)"; echo "generated TDARR_API_KEY"; }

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
step_seed() {
  if [[ "${mode}" == reload ]]; then
    as_root ./scripts/seed.sh --check
  else
    as_root ./scripts/seed.sh
  fi
}
step_stack() {
  docker compose pull --quiet
  # The images made here over upstream's (images/): pulled from the estate's
  # registry where CI published them for exactly these files and this
  # .env's DOMAIN, else built here (tools/images.sh), and built here where
  # tools/ is not checked out; the pull above passes over them. Every time,
  # not once: a tag names the upstream release, not the icons it was built
  # with, and a pull or a build that nothing changed takes seconds.
  if [[ -x "${ROOT}/../tools/images.sh" ]]; then "${ROOT}/../tools/images.sh" "${ROOT}"; else docker compose build --quiet; fi
  # Homarr offers its onboarding to whoever claims it first on a database
  # without its account, so the account is made before Compose starts it
  # (homarr.sh).
  ./scripts/homarr.sh --bootstrap
  ./scripts/qui-account.sh
  # Compose counts a service whose profile is off as declared, not orphaned
  # (isOrphaned, pkg/compose/containers.go), so --remove-orphans leaves its
  # container running on the configuration it last had, and heal.sh would
  # bring a namespace member of it back. A service no stack file declares any
  # more is an orphan, which --remove-orphans removes and rm refuses by name.
  local enabled declared svc off=()
  enabled="$(docker compose config --services)" || return 1
  declared="$(docker compose --profile '*' config --services)" || return 1
  while IFS= read -r svc; do
    if grep -qxF "${svc}" <<<"${declared}" && ! grep -qxF "${svc}" <<<"${enabled}"; then off+=("${svc}"); fi
  done < <(docker ps -a --filter label=com.docker.compose.project=media \
             --format '{{.Label "com.docker.compose.service"}}' | sort -u)
  if (( ${#off[@]} )); then
    echo "Removing what COMPOSE_PROFILES no longer enables: ${off[*]}"
    docker compose rm -s -f "${off[@]}"
  fi
  # Compose recreates whatever a changed .env or stack file touched; the
  # namespace members follow gluetun through depends_on restart: true.
  # It cannot see daemon.json: a container live-restore kept running through
  # host-prep's restart of Docker keeps the DNS servers it started with, which
  # the firewall stops admitting once DNS_SERVERS changes.
  local since name started stale=() recreate=()
  since="$(stat -c %Y /etc/docker/daemon.json 2>/dev/null || echo 0)"
  while read -r name started; do
    if (( $(date -d "${started}" +%s) < since )); then stale+=("${name#/}"); fi
  done < <(docker ps -q --filter name=^media- | xargs -r docker inspect -f '{{.Name}} {{.State.StartedAt}}')
  if (( ${#stale[@]} )); then
    echo "Started before Docker's daemon.json last changed, so recreated: ${stale[*]}"
    recreate=(--force-recreate)
  fi
  # Nor can it see gluetun's key, a file gluetun reads as it starts, which
  # host-prep.sh rewrites only when .env's differs: a gluetun started before
  # the file's date holds the old key. Recreated alone, its members follow in
  # the up below, which finds the namespace they joined gone.
  started="$(docker inspect -f '{{.State.StartedAt}}' media-gluetun 2>/dev/null)"
  if (( ! ${#recreate[@]} )) && [[ -n "${started}" ]] &&
     (( $(date -d "${started}" +%s) < $(stat -c %Y /etc/selfhost-media/wireguard_private_key 2>/dev/null || echo 0) )); then
    echo "Started before its WireGuard key last changed, so recreated: media-gluetun"
    docker compose up -d --no-deps --force-recreate gluetun || return 1
  fi
  # qui reads its session secret from its file as it starts, the same way.
  started="$(docker inspect -f '{{.State.StartedAt}}' media-qui 2>/dev/null)"
  if (( ! ${#recreate[@]} )) && [[ -n "${started}" ]] &&
     (( $(date -d "${started}" +%s) < $(stat -c %Y /etc/selfhost-media/qui_session_secret 2>/dev/null || echo 0) )); then
    echo "Started before its session secret last changed, so recreated: media-qui"
    docker compose up -d --no-deps --force-recreate qui || return 1
  fi
  docker compose up -d --remove-orphans "${recreate[@]}" --wait --wait-timeout 600
}
step_seeding() { ./scripts/qbittorrent-seeding.sh; }
step_plugins() { as_root ./scripts/jellyfin-plugins.sh; }
step_sso() { as_root ./scripts/jellyfin-sso.sh; }
step_dashboard() { ./scripts/homarr.sh; }
step_transcode() { ./scripts/jellyfin-transcode.sh; }
step_schedule() { as_root ./scripts/schedule.sh; }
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
