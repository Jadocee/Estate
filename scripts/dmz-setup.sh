#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run as root." >&2
  exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
set -a
# shellcheck source=/dev/null
source "${ROOT}/.env"
set +a

command -v nft >/dev/null || { echo "Install nftables: apt install nftables" >&2; exit 1; }

substitute() {
  sed \
    -e "s|\${LAN_IF}|${LAN_IF}|g" \
    -e "s|\${LAN_SUBNET}|${LAN_SUBNET}|g" \
    -e "s|\${PI_LAN_IP}|${PI_LAN_IP}|g" \
    -e "s|\${ROUTER_IP}|${ROUTER_IP}|g" \
    -e "s|\${WG_SUBNET}|${WG_SUBNET}|g" \
    -e "s|\${WG_PORT}|${WG_PORT}|g" \
    -e "s|\${DMZ_IF}|${DMZ_IF}|g" \
    -e "s|\${DMZ_VLAN_ID}|${DMZ_VLAN_ID}|g" \
    -e "s|\${DMZ_SUBNET}|${DMZ_SUBNET}|g" \
    -e "s|\${DMZ_PI_IP}|${DMZ_PI_IP}|g" \
    "$1"
}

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

for tmpl in "${ROOT}"/config/templates/network/*.tmpl; do
  dest="/etc/systemd/network/$(basename "${tmpl}" .tmpl)"
  substitute "${tmpl}" > "${dest}"
  chmod 0644 "${dest}"
done
systemctl enable --now systemd-networkd

ROLLBACK=/run/nft-rollback.rules
nft list ruleset > "${ROLLBACK}"

CANDIDATE=/run/gateway.nft
substitute "${ROOT}/config/templates/nftables/gateway.nft.tmpl" > "${CANDIDATE}"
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
  nft flush ruleset
  nft -f "${ROLLBACK}"
  rm -f "${CANDIDATE}" "${ROLLBACK}"
  echo "Previous ruleset restored. Network units remain installed; review .env and retry."
  exit 1
fi

echo
nft list table inet gateway | head -n 15
