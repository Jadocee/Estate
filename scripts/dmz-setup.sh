#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

command -v nft >/dev/null || { echo "Install nftables: apt install nftables" >&2; exit 1; }

echo "Current addressing on ${LAN_IF}:"
ip -4 addr show "${LAN_IF}" | sed 's/^/  /'
cat <<WARN

This will switch ${LAN_IF} to static ${PI_LAN_IP}/24 via ${ROUTER_IP},
create VLAN ${DMZ_VLAN_ID} as ${DMZ_IF} (${DMZ_PI_IP}/24), and load a
default-drop input and forward policy.

The ruleset auto-reverts after 120 seconds unless confirmed, so a mistake
locks you out only temporarily.
WARN
read -r -p "Proceed? [y/N] " reply
[[ "${reply}" == "y" || "${reply}" == "Y" ]] || { echo "Aborted."; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
render_trees "${ROOT}" "${STAGE}" nftables network >/dev/null

for unit in "${STAGE}"/network/*; do
  install -m 0644 "${unit}" "/etc/systemd/network/$(basename "${unit}")"
done
systemctl enable --now systemd-networkd

ROLLBACK=/run/nft-rollback.rules
nft list ruleset > "${ROLLBACK}"

CANDIDATE=/run/gateway.nft
install -m 0600 "${STAGE}/nftables/gateway.nft" "${CANDIDATE}"
nft -c -f "${CANDIDATE}"
nft -f "${CANDIDATE}"

echo
echo "Ruleset applied. Verify connectivity from another terminal NOW."
if read -r -t 120 -p "Type 'keep' within 120s to make it permanent: " answer && [[ "${answer}" == "keep" ]]; then
  install -m 0644 "${CANDIDATE}" /etc/nftables.conf
  systemctl enable nftables
  rm -f "${CANDIDATE}" "${ROLLBACK}"
  echo "Ruleset persisted to /etc/nftables.conf."
else
  echo
  echo "Not confirmed — reverting."
  # The snapshot is restored wholesale, which includes the firewall bouncer's
  # own 'crowdsec' table, so active bans survive the revert.
  nft flush ruleset
  nft -f "${ROLLBACK}"
  rm -f "${CANDIDATE}" "${ROLLBACK}"
  echo "Previous ruleset restored. Network units remain installed; review .env and retry."
  exit 1
fi

echo
nft list table inet gateway | head -n 15
