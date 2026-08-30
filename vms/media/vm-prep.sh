#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run as root." >&2
  exit 1
fi

ROOT="$(cd "$(dirname "$0")" && pwd)"

# .env is a Compose env file, not a shell script. Sourcing it would execute
# whatever it contains and mangle any value with a '$' or a space. This mirrors
# load_env() in the gateway's scripts/lib.sh, which this tree cannot source
# because it is deployed to the VM on its own.
[[ -f "${ROOT}/.env" ]] || { echo "Missing ${ROOT}/.env — copy .env.example" >&2; exit 1; }
while IFS= read -r line || [[ -n "${line}" ]]; do
  [[ "${line}" =~ ^[[:space:]]*(#|$) ]] && continue
  key="${line%%=*}"
  value="${line#*=}"
  [[ "${key}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
  export "${key}=${value}"
done < "${ROOT}/.env"

command -v nft >/dev/null || { echo "Install nftables: apt install nftables" >&2; exit 1; }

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

sed \
  -e "s|\${PI_LAN_IP}|${PI_LAN_IP}|g" \
  -e "s|\${WG_SUBNET}|${WG_SUBNET}|g" \
  "${ROOT}/nftables-vm.nft.tmpl" > /run/vmguard.nft

nft -c -f /run/vmguard.nft
nft list ruleset > /run/vm-rollback.rules
nft -f /run/vmguard.nft

echo "Ruleset applied. Confirm connectivity from another session."
if read -r -t 120 -p "Type 'keep' within 120s to persist: " answer && [[ "${answer}" == "keep" ]]; then
  install -m 0644 /run/vmguard.nft /etc/nftables.conf
  systemctl enable nftables
  rm -f /run/vmguard.nft /run/vm-rollback.rules
  echo "Persisted."
else
  nft flush ruleset
  nft -f /run/vm-rollback.rules
  rm -f /run/vmguard.nft /run/vm-rollback.rules
  echo "Reverted."
  exit 1
fi
