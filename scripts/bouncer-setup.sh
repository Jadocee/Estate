#!/usr/bin/env bash
# Installs the CrowdSec firewall bouncer on the Pi itself, and makes sure the
# LAPI holds both bouncer keys in .env, Traefik's as well as its own.
#
# The Traefik plugin only sees HTTP. Everything else the gateway offers — DNS,
# WireGuard, SSH, Squid — is untouched by a decision until the ruleset enforces
# it, which a container cannot do on the host's behalf. This closes that gap.
#
# Idempotent: safe to re-run after changing a key or upgrading the package.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

BOUNCER_CONF=/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml
SERVICE=crowdsec-firewall-bouncer
PACKAGE=crowdsec-firewall-bouncer-nftables

[[ -n "${CROWDSEC_FIREWALL_BOUNCER_KEY:-}" ]] ||
  { echo "CROWDSEC_FIREWALL_BOUNCER_KEY is unset in .env." >&2; exit 1; }

command -v nft >/dev/null ||
  { echo "Install nftables first: apt install nftables" >&2; exit 1; }
command -v ss >/dev/null ||
  { echo "Install iproute2 first: without ss nothing can say who holds the LAPI's port." >&2; exit 1; }

# The bouncer merges ${BOUNCER_CONF}.local over the file this script writes
# (cfg.MergedConfig at v0.0.36), so a key left there by a hand install, or by
# upstream's documented override, silently replaces the rendered one - api_url
# included, which would undo the privileged port (AGENTS.md §5). Refused before
# anything is registered, installed or restarted, since the package's postinst
# starts the bouncer too (debian/*.postinst at v0.0.36).
if [[ -e "${BOUNCER_CONF}.local" ]]; then
  echo "${BOUNCER_CONF}.local exists, and crowdsec-firewall-bouncer merges it over the file this" >&2
  echo "script writes. Move it aside, or fold what it sets into config/templates/bouncer/." >&2
  exit 1
fi

# The bouncer's own api_url, so this script and the bouncer cannot disagree on
# where the LAPI is; validate.sh compares it with what stacks/security.yaml
# publishes.
LAPI="$(sed -n 's|^api_url: http://\(127\.0\.0\.1:[0-9]\{1,5\}\)/$|\1|p' \
          "${ROOT}/config/templates/bouncer/firewall-bouncer.yaml.tmpl")"
[[ -n "${LAPI}" ]] ||
  { echo "config/templates/bouncer/firewall-bouncer.yaml.tmpl names no api_url on 127.0.0.1." >&2; exit 1; }
LAPI_PORT="${LAPI##*:}"

# The bouncer runs as root, speaks plain HTTP, sends its key on every pull and
# enforces whatever decisions come back; nothing authenticates the server. So
# whoever holds this port while gw-crowdsec does not - at boot, during a
# recreate or a restore - is the LAPI to it. Below ip_unprivileged_port_start
# only root can take it (AGENTS.md §5).
unpriv="$(cat /proc/sys/net/ipv4/ip_unprivileged_port_start 2>/dev/null || true)"
if [[ ! "${unpriv}" =~ ^[0-9]+$ ]] || (( unpriv <= LAPI_PORT )); then
  cat >&2 <<ERR
net.ipv4.ip_unprivileged_port_start is ${unpriv:-unreadable}, so any local account may bind
${LAPI} whenever gw-crowdsec is not holding it, and answer this bouncer, which
runs as root, as the LAPI. Put it back to the kernel's default and remove
whatever lowered it:

  grep -rs ip_unprivileged_port_start /etc/sysctl.conf /etc/sysctl.d /usr/lib/sysctl.d
  sudo sysctl -w net.ipv4.ip_unprivileged_port_start=1024
ERR
  exit 1
fi

# The bouncer talks to the LAPI published on loopback by stacks/security.yaml.
# Without that binding it starts, fails to authenticate and enforces nothing.
if ! timeout 3 bash -c 'exec 3<>"/dev/tcp/127.0.0.1/$1"' sh "${LAPI_PORT}" 2>/dev/null; then
  # A container that exists but does not listen needs a different answer from
  # one that was never started: its first start installs the hub collections
  # and registers with the online API, so it restarts until containers can
  # reach the internet, and "bring the stack up" sends the operator in a circle.
  state="$(docker inspect -f '{{.State.Status}} {{.RestartCount}}' gw-crowdsec 2>/dev/null || true)"
  if [[ -n "${state}" ]]; then
    cat >&2 <<ERR
Nothing is listening on ${LAPI}, and gw-crowdsec is ${state% *} after ${state#* } restarts.

Its first start installs the hub collections and registers with the online API,
which needs DNS and HTTPS from inside containers and can take a minute. The log
says which it is:

  docker logs --tail 20 gw-crowdsec
ERR
  else
    cat >&2 <<ERR
Nothing is listening on ${LAPI}.

The CrowdSec LAPI must be published on loopback before the host bouncer can
register. Bring the stack up first:

  docker compose up -d crowdsec
ERR
  fi
  exit 1
fi

# While the container runs Docker holds a published port itself: dockerd keeps
# a listening socket on it behind a filter that drops every connection, so the
# DNAT rule takes them to the container (listenTCP in osallocator_linux.go and
# mapPorts in port_mapping_linux.go at docker-v29.8.1), and docker-proxy holds
# it instead when the userland proxy is on. Anything else there is not the LAPI,
# and is sent no key.
owners="$(ss -Hltnp "sport = :${LAPI_PORT}" | grep -oE '\("[^"]+",pid=' | cut -d'"' -f2 | sort -u || true)"
if [[ -z "${owners}" ]] || grep -qvxE 'dockerd|docker-proxy' <<<"${owners}"; then
  owners="${owners//$'\n'/, }"
  cat >&2 <<ERR
${LAPI} is held by ${owners:-a process ss cannot name}, not by Docker, so it is not the LAPI,
and no key has been sent to it. See what it is:

  sudo ss -ltnp 'sport = :${LAPI_PORT}'
ERR
  exit 1
fi

# CrowdSec registers BOUNCER_KEY_traefik and BOUNCER_KEY_firewall when it
# starts, but only under a name it does not already hold (register_bouncer in
# its docker_start.sh at v1.8.1). A database kept from an earlier install, or a
# key changed in .env since, leaves the old key registered and the one in .env
# refused. This bouncer then exits on 403, and AppSec answers Traefik's plugin
# 401, which the plugin turns into a 403 for every public request from outside
# the trusted ranges. So each key is tried, and a refused one is registered
# again. HEAD keeps the try harmless: the LAPI checks the key and returns before
# it records an address, a pull or a stream cursor (api_key.go at v1.8.1).
lapi_status() {
  local key="${1//\\/\\\\}"
  key="${key//\"/\\\"}"
  curl -sS -o /dev/null -w '%{http_code}' -I --max-time 5 \
    --config <(printf 'header = "X-Api-Key: %s"\n' "${key}") \
    "http://${LAPI}/v1/decisions/stream" 2>/dev/null
}

converge_key() {  # converge_key NAME VARIABLE
  local name="$1" var="$2" key="${!2:-}" code out
  [[ -n "${key}" ]] || { echo "${var} is unset in .env." >&2; return 1; }
  code="$(lapi_status "${key}")" || true
  case "${code}" in
    200) echo "The LAPI accepts ${var} (bouncer '${name}')."; return 0 ;;
    403) ;;
    *) echo "The LAPI answered ${code} for ${var}: neither accepted nor refused." >&2; return 1 ;;
  esac
  echo "The LAPI refuses ${var}: bouncer '${name}' is missing or holds an older key. Registering it with the one in .env."
  # Deleting the name also deletes the name@address copies the LAPI made when
  # the old key arrived from another address, which would keep it working.
  out="$(docker exec gw-crowdsec cscli bouncers delete --ignore-missing "${name}" 2>&1)" ||
    { echo "${out}" >&2; return 1; }
  # The key reaches the container through docker exec's environment, which
  # keeps it out of docker's argv. cscli takes it only as --key (clibouncer/
  # add.go at v1.8.1), as CrowdSec's own entrypoint passes it, so for the
  # moment cscli runs it is in an argv that every local account can read in
  # the host's /proc. That happens only when a key is registered again, and
  # the key reads decisions; it cannot change them (AGENTS.md §5).
  CS_BOUNCER_KEY="${key}" docker exec -e CS_BOUNCER_KEY gw-crowdsec \
    sh -c 'cscli bouncers add "$1" -k "${CS_BOUNCER_KEY}" >/dev/null' sh "${name}"
  code="$(lapi_status "${key}")" || true
  [[ "${code}" == 200 ]] ||
    { echo "The LAPI still answers ${code} for ${var} after registering it again." >&2; return 1; }
  echo "Bouncer '${name}' now holds the key in .env."
  [[ "${name}" == firewall ]] && REREGISTERED=1
  return 0
}

REREGISTERED=0

converge_key firewall CROWDSEC_FIREWALL_BOUNCER_KEY
converge_key traefik CROWDSEC_BOUNCER_KEY

# dpkg -s also answers for a package removed but not purged, whose unit
# survives as a conffile under /etc/systemd/system while its binary does not.
if ! dpkg-query -W -f='${Status}' "${PACKAGE}" 2>/dev/null | grep -q 'install ok installed' ||
   [[ ! -x /usr/bin/crowdsec-firewall-bouncer ]]; then
  # A source added by hand, or by an earlier run, means nothing to apt-cache
  # until its index has been fetched.
  if ! apt-cache show "${PACKAGE}" >/dev/null 2>&1 &&
     grep -rqsF packagecloud.io/crowdsec/crowdsec /etc/apt/sources.list /etc/apt/sources.list.d; then
    apt-get update || echo "WARNING: apt-get update reported errors; looking for ${PACKAGE} anyway." >&2
  fi
  if ! apt-cache show "${PACKAGE}" >/dev/null 2>&1; then
    # The key stays armoured: apt reads a .asc keyring itself, through sqv or
    # gpgv (methods/sqv.cc and apt-pkg/contrib/gpgv.cc at apt 3.0.3), so the
    # steps need no gpg, which trixie's apt only suggests. The key is read as
    # _apt (sources.list(5)), so its mode cannot be left to root's umask.
    cat <<HAND

apt finds no ${PACKAGE}: the CrowdSec package repository is not
configured on this host, or its index for this release is empty. To add it by
hand, with the distribution-neutral source, and then re-run this script:

  sudo install -d -m 0755 /etc/apt/keyrings
  curl -fsSL https://packagecloud.io/crowdsec/crowdsec/gpgkey |
    sudo tee /etc/apt/keyrings/crowdsec_crowdsec-archive-keyring.asc >/dev/null
  sudo chmod 0644 /etc/apt/keyrings/crowdsec_crowdsec-archive-keyring.asc
  echo 'deb [signed-by=/etc/apt/keyrings/crowdsec_crowdsec-archive-keyring.asc] https://packagecloud.io/crowdsec/crowdsec/any/ any main' |
    sudo tee /etc/apt/sources.list.d/crowdsec_crowdsec.list
HAND
    # Upstream's installer writes a source naming this host's release. For
    # trixie packagecloud's index is empty and its InRelease answers 404
    # (observed 2026-10-02), so that source installs nothing and fails every
    # apt-get update after it, host-prep.sh's included.
    if [[ "$(. /etc/os-release 2>/dev/null && echo "${VERSION_CODENAME:-}")" == trixie ]]; then
      cat <<'TRIXIE'

Upstream's installer is not offered on Debian 13: the source it writes names
trixie, whose index is empty. The last command above replaces that source if
an earlier run of the installer left one.
TRIXIE
      exit 1
    fi
    # Upstream's documented method is to pipe a script from the network into a
    # root shell. That is a real supply-chain step, so it is never taken
    # silently: confirm it, or add the repository as above.
    cat <<'ASK'

Or add it upstream's way, which runs a remote script as root:

    curl -fsSL https://install.crowdsec.net | bash
ASK
    if [[ "${BOUNCER_ASSUME_YES:-}" != "1" ]]; then
      read -r -p "Run it now? [y/N] " reply
      [[ "${reply}" == "y" || "${reply}" == "Y" ]] || { echo "Aborted."; exit 1; }
    fi
    curl -fsSL https://install.crowdsec.net | bash
  fi
  # The name is fixed above; the version is whatever the CrowdSec source serves,
  # with no apt pin, and AGENTS.md §5 read the bouncer's behaviour at 0.0.36.
  # --reinstall also puts back a binary deleted from an installed package.
  # A package removed but not purged keeps this script's configuration; when
  # the new version ships a changed default, dpkg asks which to keep and,
  # without a terminal, fails ("end of file on stdin at conffile prompt", dpkg
  # 1.22.22). Ours is kept, and is installed again below in any case.
  DEBIAN_FRONTEND=noninteractive apt-get install -y --reinstall \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "${PACKAGE}"
  [[ -x /usr/bin/crowdsec-firewall-bouncer ]] ||
    { echo "${PACKAGE} is installed, but /usr/bin/crowdsec-firewall-bouncer is not." >&2; exit 1; }
fi

# The package's own registration attempt looks for a local cscli and fails,
# because CrowdSec runs in a container. The key comes from .env instead, the one
# converge_key has just made sure the LAPI holds.
STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
render_trees "${ROOT}" "${STAGE}" bouncer >/dev/null

mkdir -p "$(dirname "${BOUNCER_CONF}")" /var/log/crowdsec
CHANGED=1
cmp -s "${STAGE}/bouncer/firewall-bouncer.yaml" "${BOUNCER_CONF}" 2>/dev/null && CHANGED=0
install -m 0600 -o root -g root "${STAGE}/bouncer/firewall-bouncer.yaml" "${BOUNCER_CONF}"

# A restart empties the bouncer's table and fills it again from the LAPI, so
# for that moment no ban is enforced in the kernel. It is paid for a changed
# configuration, a key registered again, or a bouncer that is not running, and
# not for a re-run that changes nothing.
systemctl enable "${SERVICE}"
# The unit is Type=notify and tests its configuration in ExecStartPre, so a
# bad configuration or a refused first pull fails the restart itself; under
# errexit that would end the script before the bouncer's own log is shown.
restart_rc=0
if [[ ${CHANGED} -eq 1 || ${REREGISTERED} -eq 1 ]] || ! systemctl is-active --quiet "${SERVICE}"; then
  systemctl restart "${SERVICE}" || restart_rc=$?
  sleep 3
else
  echo "Bouncer configuration unchanged and the bouncer running; not restarting it."
fi

if [[ ${restart_rc} -ne 0 ]] || ! systemctl is-active --quiet "${SERVICE}"; then
  echo "The bouncer did not start. Recent log:" >&2
  journalctl -u "${SERVICE}" -n 30 --no-pager >&2
  # With log_mode file only fatal lines reach the journal; the rest, the
  # reason it gave up included, is in its own file.
  if [[ -f /var/log/crowdsec/crowdsec-firewall-bouncer.log ]]; then
    echo "Its own log:" >&2
    tail -n 20 /var/log/crowdsec/crowdsec-firewall-bouncer.log >&2
  fi
  exit 1
fi

echo "Bouncer running. Registered bouncers according to the LAPI:"
docker exec gw-crowdsec cscli bouncers list 2>/dev/null || {
  echo "  (could not reach the container; check 'docker compose ps crowdsec')"
}

echo
echo "Its table is separate from the gateway's and hooks ahead of it:"
nft list tables | sed 's/^/  /'
cat <<'NOTE'

sudo ./scripts/smoke.sh verifies enforcement end to end, as the daily
gateway-smoke.timer run does: it adds a two-minute decision for a documentation
address, finds it in the bouncer's set and that set's drop rules, and forges a
datagram from it that must be dropped (docs/03-security.md).

Never flush the whole ruleset to reload the gateway policy — dmz-setup.sh
replaces only the gateway tables, which leaves active bans in place.
NOTE
