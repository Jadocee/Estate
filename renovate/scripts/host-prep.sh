#!/usr/bin/env bash
# Prepares the VM for Renovate: Docker's daemon settings and the estate's
# operating-system baseline. Safe to re-run; it changes only what differs,
# and restarts Docker only when daemon.json does. The apps VM's, less what
# this VM has none of: an account for containers, data trees, declared
# networks and the bridge filtering they need.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

for tool in docker nft python3; do
  command -v "${tool}" >/dev/null || { echo "${tool} is missing (docs/02-install.md, section 1)." >&2; exit 1; }
done
if ! command -v qemu-ga >/dev/null && ! systemctl is-active --quiet qemu-guest-agent 2>/dev/null; then
  echo "note: qemu-guest-agent is not installed. Proxmox then cannot shut the VM"
  echo "      down cleanly or show its address: apt install qemu-guest-agent, and"
  echo "      enable the agent in the VM's options."
fi

# --- the Docker daemon ------------------------------------------------------
# The apps VM's five keys, and a sixth: bip holds Docker's default bridge,
# where Renovate runs, to RENOVATE_BRIDGE_RANGE, the range lib.sh keeps the
# Pi and the resolvers out of, rather than to whatever range Docker would
# pick on a network that already uses that one. Renovate resolves through
# DNS_SERVERS, the only LAN addresses the firewall lets docker0 reach.
# Every other key in daemon.json is the owner's and is kept as it is; a file
# that does not read as one JSON object is refused rather than replaced.
mkdir -p /etc/docker
candidate="$(mktemp)"
merged="$(DNS_SERVERS="${DNS_SERVERS}" RENOVATE_BRIDGE_RANGE="${RENOVATE_BRIDGE_RANGE}" \
  python3 -I - /etc/docker/daemon.json "${candidate}" <<'DAEMON'
import ipaddress, json, os, sys
bridge = ipaddress.ip_network(os.environ["RENOVATE_BRIDGE_RANGE"])
ours = {
    "userland-proxy": False,
    "live-restore": True,
    "dns": [s.strip() for s in os.environ["DNS_SERVERS"].split(",") if s.strip()],
    "log-driver": "json-file",
    "log-opts": {"max-size": "10m", "max-file": "3"},
    "bip": "%s/%d" % (next(bridge.hosts()), bridge.prefixlen),
}
def once(pairs):
    keys = [k for k, _ in pairs]
    twice = sorted({k for k in keys if keys.count(k) > 1})
    if twice:
        raise ValueError("it names " + ", ".join(twice) + " twice")
    return dict(pairs)
try:
    with open(sys.argv[1], encoding="utf-8-sig") as fh:
        text = fh.read()
    have = json.loads(text, object_pairs_hook=once) if text.strip() else {}
    if not isinstance(have, dict):
        raise ValueError("it is not a JSON object")
except FileNotFoundError:
    have = {}
except (OSError, ValueError) as e:
    print(f"{sys.argv[1]} cannot be read as Docker's settings ({e}), so the keys", file=sys.stderr)
    print("in it that are not this script's cannot be kept. Correct it, or move it aside", file=sys.stderr)
    print("if nothing in it is wanted, then run this again.", file=sys.stderr)
    sys.exit(1)
config = {**have, **ours}
with open(sys.argv[2], "w") as fh:
    json.dump(config, fh, indent=2)
    fh.write("\n")
same = json.dumps(config, sort_keys=True) == json.dumps(have, sort_keys=True)
print(("same" if same else "changed") + "|" + ", ".join(k for k in have if k not in ours))
DAEMON
)" || { rm -f "${candidate}"; exit 1; }
kept="${merged#*|}"
if [[ "${merged%%|*}" == same ]]; then
  echo "Docker daemon configuration already correct - not restarting."
else
  install -m 0644 "${candidate}" /etc/docker/daemon.json
  [[ -z "${kept}" ]] || echo "Kept the owner's keys in /etc/docker/daemon.json: ${kept}."
  echo "Docker daemon configuration updated; restarting docker."
  systemctl restart docker
fi
rm -f "${candidate}"

# --- the gateway's view ------------------------------------------------------
# The gateway's dashboard reads this VM's state over SSH as renovate-status,
# whose one authorized key is the Pi's, GATEWAY_STATUS_KEY, written with
# restrict and as the key's command, scripts/status.sh: no terminal, no
# forwarding, no agent, and whatever the Pi asks for, that script runs,
# reading systemd and the proposals it keeps, no secret. The firewall
# admits SSH from the Pi and the admin range alone already. A password of
# '*' matches none, and, unlike a locked one, refuses no key whether or not
# sshd uses PAM. Without the key the account keeps none, and nothing logs in
# as it.
status_home=/var/lib/renovate-status
if ! getent passwd renovate-status >/dev/null; then
  useradd --system --user-group --home-dir "${status_home}" --no-create-home --shell /bin/sh renovate-status
fi
usermod -p '*' renovate-status
install -d -m 0755 -o root -g root "${status_home}" "${status_home}/.ssh"
if [[ -n "${GATEWAY_STATUS_KEY:-}" ]]; then
  printf 'restrict,command="%s" %s\n' "${ROOT}/scripts/status.sh" "${GATEWAY_STATUS_KEY}" |
    install -T -m 0644 -o root -g root /dev/stdin "${status_home}/.ssh/authorized_keys"
  echo "renovate-status takes the gateway's key, for scripts/status.sh alone."
else
  rm -f "${status_home}/.ssh/authorized_keys"
  echo "renovate-status holds no key: GATEWAY_STATUS_KEY is empty, so the gateway's dashboard reads nothing here."
fi

# --- the operating system ----------------------------------------------------
# Security updates applied unattended, sudo-rs as sudo, and SSH by key alone
# once an account that can sudo holds one: the estate's
# tools/host-baseline.sh, which every host runs. A checkout without tools/
# beside this directory says so.
baseline="$(cd "${ROOT}/.." && pwd)/tools/host-baseline.sh"
if [[ -x "${baseline}" ]]; then
  "${baseline}" "${ROOT}"
else
  echo "note: tools/ is not checked out beside this directory, so the host's baseline is not"
  echo "      applied: git -C ${ROOT}/.. sparse-checkout add tools, then this step again."
fi
