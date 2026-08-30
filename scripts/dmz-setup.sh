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
BACKUP="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
render_trees "${ROOT}" "${STAGE}" nftables network >/dev/null

# Snapshot BEFORE touching anything. The auto-revert used to cover only the
# ruleset, but switching ${LAN_IF} from DHCP to static is the likelier way to
# lose the box, and enabling systemd-networkd can drop the link on its own.
ROLLBACK="${BACKUP}/nft-rollback.rules"
nft list ruleset > "${ROLLBACK}"
mkdir -p "${BACKUP}/network"
cp -a /etc/systemd/network/. "${BACKUP}/network/" 2>/dev/null || true
NETWORKD_WAS_ENABLED=0
systemctl is-enabled --quiet systemd-networkd 2>/dev/null && NETWORKD_WAS_ENABLED=1

revert() {
  trap - ERR INT TERM   # never let the revert re-enter itself
  echo
  echo "Reverting."
  # The ruleset is restored wholesale, which includes the firewall bouncer's
  # own 'crowdsec' table, so active bans survive the revert.
  nft flush ruleset
  nft -f "${ROLLBACK}"

  rm -f /etc/systemd/network/*.netdev /etc/systemd/network/*.network
  cp -a "${BACKUP}/network/." /etc/systemd/network/ 2>/dev/null || true
  if [[ "${NETWORKD_WAS_ENABLED}" -eq 1 ]]; then
    systemctl restart systemd-networkd || true
  else
    systemctl disable --now systemd-networkd || true
  fi

  rm -rf "${BACKUP}"
  echo "Ruleset, network units and systemd-networkd restored to their previous state."
  echo "Review .env — particularly LAN_IF, PI_LAN_IP and ROUTER_IP — and retry."
}

# From here on, ANY failure or interruption reverts. Previously revert() was
# reachable only if the operator declined at the prompt, so a failing nft load -
# or a Ctrl-C - left the addressing switched with no ruleset at all.
trap 'revert; exit 1' ERR INT TERM

for unit in "${STAGE}"/network/*; do
  install -m 0644 "${unit}" "/etc/systemd/network/$(basename "${unit}")"
done
systemctl enable --now systemd-networkd

CANDIDATE=/run/gateway.nft
install -m 0600 "${STAGE}/nftables/gateway.nft" "${CANDIDATE}"
nft -c -f "${CANDIDATE}"
nft -f "${CANDIDATE}"

echo
echo "Ruleset and addressing applied. Verify from another terminal NOW —"
echo "check both connectivity and that ${PI_LAN_IP} still answers."
if read -r -t 120 -p "Type 'keep' within 120s to make it permanent: " answer &&
   [[ "${answer}" == "keep" ]]; then
  trap - ERR INT TERM
  install -m 0644 "${CANDIDATE}" /etc/nftables.conf
  systemctl enable nftables
  rm -f "${CANDIDATE}"
  rm -rf "${BACKUP}"
  echo "Ruleset persisted to /etc/nftables.conf; network units kept."
else
  trap - ERR INT TERM
  revert
  rm -f "${CANDIDATE}"
  exit 1
fi

echo
nft list table inet gateway | head -n 15
