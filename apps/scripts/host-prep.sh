#!/usr/bin/env bash
# Prepares the VM for the stack: the account, the directory trees, bridge
# filtering, Docker's daemon settings and the declared networks. Safe to
# re-run; it changes only what differs, and restarts Docker only when
# daemon.json does.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

for tool in docker nft python3 modprobe sysctl; do
  command -v "${tool}" >/dev/null || { echo "${tool} is missing (docs/02-install.md, section 1)." >&2; exit 1; }
done
if ! command -v qemu-ga >/dev/null && ! systemctl is-active --quiet qemu-guest-agent 2>/dev/null; then
  echo "note: qemu-guest-agent is not installed. Proxmox then cannot shut the VM"
  echo "      down cleanly or show its address: apt install qemu-guest-agent, and"
  echo "      enable the agent in the VM's options."
fi

# BentoPDF's, IT-Tools' and PrivateBin's nginx listen on [::]:8080 as well as
# 0.0.0.0, and nginx stops at start when it cannot open one of its listens.
# Their switches for dropping that line rewrite files a read-only root
# refuses (stacks/tools.yaml), so the kernel keeps IPv6 and Proxmox's
# firewall is what refuses it in and out (docs/01-proxmox.md).
if [[ ! -d /proc/sys/net/ipv6 ]]; then
  echo "This kernel has no IPv6 (ipv6.disable=1 on its command line, or built without it)." >&2
  echo "BentoPDF, IT-Tools and PrivateBin listen on [::]:8080 too, and stop at start without it." >&2
  echo "Remove ipv6.disable=1 from GRUB_CMDLINE_LINUX in /etc/default/grub, run update-grub and" >&2
  echo "reboot (docs/01-proxmox.md). Proxmox's firewall for this VM accepts no IPv6 either way." >&2
  exit 1
fi

# --- the account ------------------------------------------------------------
# --system only inside the system range, where it is meant; above it useradd
# accepts the ID and warns about it.
sys_group=(); (( PGID < 1000 )) && sys_group=(--system)
sys_user=(); (( PUID < 1000 )) && sys_user=(--system)
if ! getent group "${PGID}" >/dev/null; then
  groupadd "${sys_group[@]}" --gid "${PGID}" apps
  echo "Created group apps (${PGID})."
fi
if ! getent passwd "${PUID}" >/dev/null; then
  useradd "${sys_user[@]}" --uid "${PUID}" --gid "${PGID}" --no-create-home \
    --home-dir /nonexistent --shell /usr/sbin/nologin apps
  echo "Created service account apps (${PUID}) - no login, no home."
fi
account="$(getent passwd "${PUID}" | cut -d: -f1)"
group="$(getent group "${PGID}" | cut -d: -f1)"
if [[ -n "${SUDO_USER:-}" ]] && ! id -nG "${SUDO_USER}" | tr ' ' '\n' | grep -qx "${group}"; then
  echo "note: ${SUDO_USER} is not in ${group}, so reading the apps' state needs sudo."
  echo "      usermod -aG ${group} ${SUDO_USER} gives it group read, from its next login."
fi

# --- the trees --------------------------------------------------------------
# Every container with state runs as PUID:PGID (stacks/extras.yaml), so one
# owner fits every tree, and restore.sh gives them all back to it. SearXNG and
# the static tools have none: their writable places are tmpfs, and SearXNG's
# one file is mounted read-only from config/static. selfhost-media walks its
# data tree by descriptor because many containers mount it whole; here each
# container mounts its own tree and none mounts CONFIG_ROOT, so nothing that
# runs as PUID can put a link where these paths lead.
install -d -o "${PUID}" -g "${PGID}" -m 0750 "${CONFIG_ROOT}"
while IFS= read -r dir; do
  install -d -o "${PUID}" -g "${PGID}" -m 0750 "${dir}"
done < <(apps_dirs)
# backup.sh or restore.sh makes BACKUP_DEST at its first run; until then,
# the nearest directory that exists is the filesystem it will land on. One
# disk is this VM's design (docs/01-proxmox.md, section 4): the archives undo
# a mistake made in an app, and only the off-box copy outlives the disk.
backup_on="${BACKUP_DEST}"
until [[ -d "${backup_on}" ]]; do backup_on="$(dirname "${backup_on}")"; done
if [[ "$(stat -c %d "${backup_on}")" == "$(stat -c %d "${CONFIG_ROOT}")" ]] &&
   [[ -z "${BACKUP_OFFBOX_REMOTE:-}" || -z "${BACKUP_AGE_RECIPIENT:-}" ]]; then
  echo "note: BACKUP_DEST shares CONFIG_ROOT's filesystem, and no off-box copy is set up"
  echo "      (BACKUP_OFFBOX_REMOTE and BACKUP_AGE_RECIPIENT), so one disk failure takes"
  echo "      both (docs/01-proxmox.md, section 4)."
fi
echo "Trees ready under ${CONFIG_ROOT}, owned by ${account}:${group}."

# --- bridge filtering -------------------------------------------------------
# The firewall drops traffic between two containers on one bridge
# (config/templates/nftables/apps.nft.tmpl). Such a packet is switched by the
# bridge, never routed, and reaches the forward hook only through
# br_netfilter, while net.bridge.bridge-nf-call-iptables is 1. At 0 the
# packet never reaches that drop, nor Docker's own for a network made with
# inter-container communication off, which is a forward rule too. Docker
# normally loads the module and sets this itself; the table does not rely on
# that. Persisted so a boot has it before Docker starts: systemd-sysctl runs
# after systemd-modules-load, so the module is there when the setting is
# applied.
put_file() {
  local path="$1" text="$2"
  if [[ "$(cat "${path}" 2>/dev/null)" != "${text}" ]]; then
    printf '%s\n' "${text}" | install -D -T -m 0644 /dev/stdin "${path}"
    echo "Wrote ${path}."
  fi
}
put_file /etc/modules-load.d/apps.conf "# selfhost-apps: the firewall's same-bridge drops need it (scripts/host-prep.sh)
br_netfilter"
put_file /etc/sysctl.d/90-apps.conf "# selfhost-apps: the firewall's same-bridge drops need it (scripts/host-prep.sh)
net.bridge.bridge-nf-call-iptables = 1"
modprobe br_netfilter
sysctl -q -w net.bridge.bridge-nf-call-iptables=1
if [[ "$(cat /proc/sys/net/bridge/bridge-nf-call-iptables 2>/dev/null)" != 1 ]]; then
  echo "net.bridge.bridge-nf-call-iptables is not 1 after setting it, so the firewall's" >&2
  echo "drops between containers on one bridge would see nothing." >&2
  exit 1
fi

# --- the Docker daemon ------------------------------------------------------
# userland-proxy false keeps the Pi's address as the source of every inbound
# connection, which the firewall's one accept depends on. The containers that
# egress directly resolve through DNS_SERVERS, the only LAN addresses the
# firewall lets them reach on 53.
mkdir -p /etc/docker
candidate="$(mktemp)"
DNS_SERVERS="${DNS_SERVERS}" python3 - "${candidate}" <<'DAEMON'
import json, os, sys
config = {
    "userland-proxy": False,
    "live-restore": True,
    "dns": [s.strip() for s in os.environ["DNS_SERVERS"].split(",") if s.strip()],
    "log-driver": "json-file",
    "log-opts": {"max-size": "10m", "max-file": "3"},
}
with open(sys.argv[1], "w") as fh:
    json.dump(config, fh, indent=2)
    fh.write("\n")
DAEMON
if cmp -s "${candidate}" /etc/docker/daemon.json; then
  echo "Docker daemon configuration already correct - not restarting."
else
  install -m 0644 "${candidate}" /etc/docker/daemon.json
  echo "Docker daemon configuration updated; restarting docker."
  systemctl restart docker
  if [[ -n "$(docker ps -aq --filter name=^apps- 2>/dev/null)" ]]; then
    echo "Running apps-* containers keep their old DNS servers until recreated,"
    echo "which the stack step of make reload or make setup does."
  fi
fi
rm -f "${candidate}"

# --- the networks -----------------------------------------------------------
# Each is made as APPS_NETWORKS says, and one that exists is held to it: none
# of these is a setting Docker can change on a network that has been made.
for entry in "${APPS_NETWORKS[@]}"; do
  IFS='|' read -r name subnet range internal bridge icc <<<"${entry}"
  if docker network inspect "${name}" >/dev/null 2>&1; then
    have="$(docker network inspect -f '{{index .Options "com.docker.network.bridge.name"}}|{{index .Options "com.docker.network.bridge.enable_icc"}}|{{range .IPAM.Config}}{{.Subnet}}|{{.IPRange}}{{end}}|{{.Internal}}' "${name}")"
    IFS='|' read -r have_bridge have_icc have_subnet have_range have_internal <<<"${have}"
    # Docker 29 prints a network made without --ip-range as having this one.
    [[ "${have_range}" != "invalid Prefix" ]] || have_range=""
    wrong=()
    # A network made without the name carries br-<hash>, which the firewall
    # drops as undeclared, so every container on it would lose its traffic.
    [[ "${have_bridge}" == "${bridge}" ]] ||
      wrong+=("it is on bridge '${have_bridge:-<Docker-generated>}', not '${bridge}': the firewall drops traffic on any bridge it does not name")
    # Docker leaves the option out when inter-container communication is on,
    # its default.
    [[ "${have_icc:-true}" == "${icc}" ]] ||
      wrong+=("inter-container communication is ${have_icc:-true}, not ${icc}: the firewall's same-bridge drop would be the only lock left")
    [[ "${have_subnet}|${have_range}" == "${subnet}|${range}" ]] ||
      wrong+=("its addresses are ${have_subnet:-none} handed out from ${have_range:-all of it}, not ${subnet} from ${range}: lib.sh keeps the LAN out of APPS_CONTAINER_RANGE, and the bottom of each subnet for fixed addresses")
    [[ "${have_internal}" == "${internal}" ]] ||
      wrong+=("internal is ${have_internal}, not ${internal}")
    if (( ${#wrong[@]} )); then
      echo "Network ${name} is not the one scripts/lib.sh declares:" >&2
      printf '  %s\n' "${wrong[@]}" >&2
      echo "Docker cannot change these on a network that exists. Recreate it:" >&2
      echo "  docker compose down && docker network rm ${name} && sudo ./scripts/host-prep.sh" >&2
      exit 1
    fi
  else
    args=(network create --driver bridge --subnet "${subnet}" --ip-range "${range}"
          -o "com.docker.network.bridge.name=${bridge}")
    [[ "${icc}" == "false" ]] && args+=(-o "com.docker.network.bridge.enable_icc=false")
    [[ "${internal}" == "true" ]] && args+=(--internal)
    docker "${args[@]}" "${name}" >/dev/null
    echo "Created network ${name} on ${bridge}."
  fi
done
