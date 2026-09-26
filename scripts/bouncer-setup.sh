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

[[ -n "${CROWDSEC_FIREWALL_BOUNCER_KEY:-}" ]] ||
  { echo "CROWDSEC_FIREWALL_BOUNCER_KEY is unset in .env." >&2; exit 1; }

command -v nft >/dev/null ||
  { echo "Install nftables first: apt install nftables" >&2; exit 1; }

# The bouncer talks to the LAPI published on loopback by stacks/security.yaml.
# Without that binding it starts, fails to authenticate and enforces nothing.
if ! timeout 3 bash -c 'exec 3<>/dev/tcp/127.0.0.1/8080' 2>/dev/null; then
  # A container that exists but does not listen needs a different answer from
  # one that was never started: its first start installs the hub collections
  # and registers with the online API, so it restarts until containers can
  # reach the internet, and "bring the stack up" sends the operator in a circle.
  state="$(docker inspect -f '{{.State.Status}} {{.RestartCount}}' gw-crowdsec 2>/dev/null || true)"
  if [[ -n "${state}" ]]; then
    cat >&2 <<ERR
Nothing is listening on 127.0.0.1:8080, and gw-crowdsec is ${state% *} after ${state#* } restarts.

Its first start installs the hub collections and registers with the online API,
which needs DNS and HTTPS from inside containers and can take a minute. The log
says which it is:

  docker logs --tail 20 gw-crowdsec
ERR
  else
    cat >&2 <<'ERR'
Nothing is listening on 127.0.0.1:8080.

The CrowdSec LAPI must be published on loopback before the host bouncer can
register. Bring the stack up first:

  docker compose up -d crowdsec
ERR
  fi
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
    http://127.0.0.1:8080/v1/decisions/stream 2>/dev/null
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
  # cscli takes a key only as an argument, as CrowdSec's own entrypoint passes
  # it; it reaches the container through docker exec's environment, so it stays
  # off the host's command line.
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

if ! dpkg -s crowdsec-firewall-bouncer-nftables >/dev/null 2>&1; then
  if ! apt-cache show crowdsec-firewall-bouncer-nftables >/dev/null 2>&1; then
    # Upstream's documented method is to pipe a script from the network into a
    # root shell. That is a real supply-chain step, so it is never taken
    # silently: confirm it, or add the repository yourself and re-run.
    cat <<'ASK'

The CrowdSec package repository is not configured on this host.

Adding it upstream's way runs a remote script as root:

    curl -fsSL https://install.crowdsec.net | bash

If you would rather not, add the repository by hand and re-run this script.
On Debian 13 use the distribution-neutral line; packagecloud's trixie index
is empty and its InRelease returns 404 (checked 2026-09-25):

    deb [signed-by=/etc/apt/keyrings/crowdsec_crowdsec-archive-keyring.gpg] https://packagecloud.io/crowdsec/crowdsec/any/ any main
ASK
    if [[ "${BOUNCER_ASSUME_YES:-}" != "1" ]]; then
      read -r -p "Run it now? [y/N] " reply
      [[ "${reply}" == "y" || "${reply}" == "Y" ]] || { echo "Aborted."; exit 1; }
    fi
    curl -fsSL https://install.crowdsec.net | bash
  fi
  # The package name is the one part of this deployment not pinned by the
  # repository; it differs between distributions and occasionally releases.
  DEBIAN_FRONTEND=noninteractive apt-get install -y crowdsec-firewall-bouncer-nftables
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
if [[ ${CHANGED} -eq 1 || ${REREGISTERED} -eq 1 ]] || ! systemctl is-active --quiet "${SERVICE}"; then
  systemctl restart "${SERVICE}"
  sleep 3
else
  echo "Bouncer configuration unchanged and the bouncer running; not restarting it."
fi

if ! systemctl is-active --quiet "${SERVICE}"; then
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

Verify enforcement end to end with a decision against a harmless address:

  docker compose exec crowdsec cscli decisions add --ip 203.0.113.10 --duration 2m
  sudo nft list table ip crowdsec | head -40
  docker compose exec crowdsec cscli decisions delete --ip 203.0.113.10

Never flush the whole ruleset to reload the gateway policy — dmz-setup.sh
replaces only the gateway tables, which leaves active bans in place.
NOTE
