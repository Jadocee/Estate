#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

NETWORKS=(
  "gw_edge|172.28.0.0/24|false"
  "gw_dns|172.28.1.0/24|false"
  "gw_identity|172.28.2.0/24|true"
  "gw_socket|172.28.3.0/24|true"
  "gw_security|172.28.4.0/24|false"
)

VOLUMES=(
  gw_traefik_conf
  gw_traefik_acme
  gw_traefik_logs
  gw_traefik_plugins
  gw_crowdsec_config
  gw_crowdsec_data
  gw_squid_conf
  gw_squid_cache
  gw_adguard_work
  gw_adguard_conf
  gw_authentik_db
  gw_authentik_redis
  gw_authentik_media
  gw_authentik_templates
  gw_wg_easy
  gw_vector_conf
  gw_vector_data
  gw_logs_archive
)

for entry in "${NETWORKS[@]}"; do
  IFS='|' read -r name subnet internal <<<"$entry"
  if ! docker network inspect "$name" >/dev/null 2>&1; then
    args=(network create --driver bridge --subnet "$subnet")
    [[ "$internal" == "true" ]] && args+=(--internal)
    docker "${args[@]}" "$name"
  fi
done

for vol in "${VOLUMES[@]}"; do
  docker volume inspect "$vol" >/dev/null 2>&1 || docker volume create "$vol"
done

# CrowdSec bind-mounts its rendered whitelist as a single file, so the file has
# to exist before anything creates that container — 'docker compose create'
# would otherwise have Docker invent a directory in its place, and config-render
# only runs at start. It is re-rendered on every 'up' regardless.
mkdir -p "${ROOT}/config/rendered/crowdsec"
render_trees "${ROOT}" "${ROOT}/config/rendered" crowdsec >/dev/null

# Restarting Docker takes the whole gateway down, so it happens only when the
# configuration actually changes. This script is meant to be safe to re-run,
# including while the gateway is serving traffic.
mkdir -p /etc/docker
candidate="$(mktemp)"
cat >"${candidate}" <<'DAEMON'
{
  "userland-proxy": false,
  "live-restore": true,
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
DAEMON
if cmp -s "${candidate}" /etc/docker/daemon.json; then
  echo "Docker daemon configuration already correct — not restarting."
else
  install -m 0644 "${candidate}" /etc/docker/daemon.json
  echo "Docker daemon configuration updated; restarting docker."
  systemctl restart docker
fi
rm -f "${candidate}"

cat >/etc/sysctl.d/99-gateway.conf <<'SYSCTL'
net.ipv4.ip_forward=1
net.ipv6.conf.all.forwarding=1
net.ipv4.conf.all.src_valid_mark=1
net.core.rmem_max=2500000
SYSCTL
sysctl --system >/dev/null

mkdir -p /etc/systemd/resolved.conf.d
cat >/etc/systemd/resolved.conf.d/99-gateway.conf <<'RESOLVED'
[Resolve]
DNSStubListener=no
RESOLVED
systemctl restart systemd-resolved || true

# The Pi resolves through AdGuard like everything else. The public fallback is
# deliberate and is the one place this deployment accepts a second resolver:
# before the stack exists the Pi cannot pull the images that would answer it,
# and a gateway that cannot resolve anything cannot be repaired remotely.
# 'timeout:1' keeps the fallback from being reached in normal operation, where
# it would resolve internal names to public addresses. Drop the second line
# once the stack is running if you would rather fail closed.
rm -f /etc/resolv.conf
cat >/etc/resolv.conf <<RESOLV
nameserver ${PI_LAN_IP}
nameserver 1.1.1.1
options edns0 trust-ad timeout:1 attempts:1
RESOLV

modprobe wireguard || true
echo wireguard >/etc/modules-load.d/wireguard.conf

# CrowdSec parses /var/log/auth.log for SSH brute force. A journald-only host
# has nothing there to parse, and the firewall bouncer then has no host-side
# decisions to enforce.
if [[ ! -f /var/log/auth.log ]]; then
  if command -v apt-get >/dev/null; then
    echo "No /var/log/auth.log — installing rsyslog so CrowdSec can see SSH activity."
    apt-get update -qq && apt-get install -y -qq rsyslog
    systemctl enable --now rsyslog
  else
    echo "WARNING: no /var/log/auth.log and no apt-get. CrowdSec will not see SSH" >&2
    echo "         activity, so the firewall bouncer has no host-side decisions." >&2
  fi
fi

echo "Host preparation complete."
