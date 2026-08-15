#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run as root." >&2
  exit 1
fi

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

mkdir -p /etc/docker
cat >/etc/docker/daemon.json <<'DAEMON'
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
systemctl restart docker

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

PI_LAN_IP="$(grep -E '^PI_LAN_IP=' "$(dirname "$0")/../.env" | cut -d= -f2)"
rm -f /etc/resolv.conf
cat >/etc/resolv.conf <<RESOLV
nameserver ${PI_LAN_IP}
nameserver 1.1.1.1
options edns0 trust-ad
RESOLV

modprobe wireguard || true
echo wireguard >/etc/modules-load.d/wireguard.conf

echo "Host preparation complete."
