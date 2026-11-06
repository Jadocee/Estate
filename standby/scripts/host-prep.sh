#!/usr/bin/env bash
# Prepares the Pi Zero 2 W to run the standby resolver: Docker's configuration
# and firewall backend, the kernel settings the floating address depends on,
# the memory controller compose.yaml's limits need, radios off, a resolver and
# clock that never depend on the gateway, and the network and volumes
# compose.yaml expects to find.
#
# Safe to re-run, including while the standby holds DNS_VIP: Docker restarts
# only when its configuration changes. The boot-partition edits take effect at
# the next boot, and this says so when it makes one.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

for var in STANDBY_LAN_IP LAN_IF; do
  [[ -n "${!var:-}" ]] || { echo "${var} is unset in .env." >&2; exit 1; }
done

reboot_needed=()

# --- Docker, and where it came from ------------------------------------------
# Only from a package archive, never get.docker.com: that is a remote script run
# as root, installing whatever is newest rather than something anyone chose.
if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
  cat >&2 <<'DOCKER'
Docker Engine and the Compose plugin are not both installed.

Install them from Docker's Debian repository - 64-bit Raspberry Pi OS uses the
Debian arm64 packages - and re-run this script:

  sudo install -m 0755 -d /etc/apt/keyrings
  sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
  sudo chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=arm64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "${VERSION_CODENAME}") stable" |
    sudo tee /etc/apt/sources.list.d/docker.list
  sudo apt-get update
  sudo apt-get install docker-ce docker-ce-cli containerd.io docker-compose-plugin
  sudo usermod -aG docker "${USER}"     # then log out and in again

Debian's own docker.io and docker-compose packages are acceptable too. Never
pipe get.docker.com into a shell here.
DOCKER
  exit 1
fi

dockerd_path="$(command -v dockerd 2>/dev/null || true)"
engine_pkg=""
if [[ -n "${dockerd_path}" ]]; then
  engine_pkg="$(dpkg-query -S "${dockerd_path}" 2>/dev/null ||
                dpkg-query -S "$(readlink -f "${dockerd_path}")" 2>/dev/null || true)"
  engine_pkg="${engine_pkg%%:*}"
fi
if [[ -z "${engine_pkg}" ]]; then
  echo "dockerd (${dockerd_path:-not on PATH}) belongs to no installed package: a static" >&2
  echo "binary, a snap or a hand install. Remove it and install from Docker's Debian" >&2
  echo "repository or Debian's archive; re-run this script for the steps." >&2
  exit 1
fi
# The archive that supplied the installed version, from apt's own records.
engine_ver="$(dpkg-query -W -f='${Version}' "${engine_pkg}" 2>/dev/null || true)"
engine_src="$(apt-cache policy "${engine_pkg}" 2>/dev/null |
  awk '/^ \*\*\* /{mine=1; next} mine && /^ +[0-9]+ /{print $2; next} mine{exit}' |
  grep -v '^/var/lib/dpkg/status$' | head -n 1 || true)"
case "${engine_pkg}|${engine_src}" in
  docker-ce\|https://download.docker.com/linux/debian*)
    echo "Docker Engine: ${engine_pkg} ${engine_ver}, from Docker's Debian repository." ;;
  docker.io\|*debian.org*|docker.io\|*raspberrypi.com*)
    echo "Docker Engine: ${engine_pkg} ${engine_ver}, from ${engine_src}." ;;
  docker-ce\||docker.io\|)
    echo "WARNING: ${engine_pkg} ${engine_ver} is installed, but no configured apt source" >&2
    echo "         offers it, so it will never be updated. Restore the repository." >&2 ;;
  *)
    echo "Docker Engine is ${engine_pkg} ${engine_ver} from '${engine_src:-unknown}', which is" >&2
    echo "neither Docker's Debian repository nor Debian's archive. Docker's raspbian" >&2
    echo "repository is 32-bit, and Docker 29 stopped publishing to it." >&2
    exit 1 ;;
esac
echo "Compose: $(docker compose version --short 2>/dev/null || docker compose version)"

# Restarting Docker takes the standby's DNS down, so it happens only when the
# configuration actually changes. These four keys are this script's, at the
# gateway's values, each set whole: log-opts belongs to the log driver, and an
# option of another driver's would stop Docker starting. Every other key in
# daemon.json is the owner's - a data-root on a USB disk, say - and is kept as
# it is: writing the file whole would drop it, and Docker would restart on an
# empty /var/lib/docker. A file that does not read as one JSON object, or
# names a key twice, is refused rather than replaced: what it holds would be
# lost.
mkdir -p /etc/docker
candidate="$(mktemp)"
merged="$(python3 -I - /etc/docker/daemon.json "${candidate}" <<'DAEMON'
import json, sys
ours = {
    "userland-proxy": False,
    "live-restore": True,
    "log-driver": "json-file",
    "log-opts": {"max-size": "10m", "max-file": "3"},
}
# Written back, a key given twice keeps one of its two values, and which one
# Docker read is not for this script to guess.
def once(pairs):
    keys = [k for k, _ in pairs]
    twice = sorted({k for k in keys if keys.count(k) > 1})
    if twice:
        raise ValueError("it names " + ", ".join(twice) + " twice")
    return dict(pairs)
try:
    # Docker decodes the file by its byte order mark, if it has one, as UTF-8
    # or as UTF-16 either way round (moby docker-v29.8.1 daemon/config/
    # config.go:528-553); a mark it reads is no reason to refuse the file.
    # Without one, the file is UTF-8. It is written back as UTF-8.
    with open(sys.argv[1], "rb") as fh:
        raw = fh.read()
    text = raw.decode("utf-16" if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8-sig")
    have = json.loads(text, object_pairs_hook=once) if text.strip() else {}
    if not isinstance(have, dict):
        raise ValueError("it is not a JSON object")
except FileNotFoundError:
    have = {}
except (OSError, ValueError) as e:
    print(f"{sys.argv[1]} cannot be read as Docker's settings ({e}), so the keys in it", file=sys.stderr)
    print("that are not this script's cannot be kept. Nothing was changed. Correct it, or move", file=sys.stderr)
    print("it aside if nothing in it is wanted, then run this again.", file=sys.stderr)
    sys.exit(1)
config = {**have, **ours}
with open(sys.argv[2], "w") as fh:
    json.dump(config, fh, indent=2)
    fh.write("\n")
# Compared as JSON, where false and 0 differ, and not as text: a file that
# says the same in another layout is left alone, and Docker not restarted.
same = json.dumps(config, sort_keys=True) == json.dumps(have, sort_keys=True)
print(("same" if same else "changed") + "|" + ", ".join(k for k in have if k not in ours))
DAEMON
)" || { rm -f "${candidate}"; exit 1; }
kept="${merged#*|}"
if [[ "${merged%%|*}" == same ]]; then
  echo "Docker daemon configuration already correct — not restarting."
else
  install -m 0644 "${candidate}" /etc/docker/daemon.json
  [[ -z "${kept}" ]] || echo "Kept the owner's keys in /etc/docker/daemon.json: ${kept}."
  echo "Docker daemon configuration updated; restarting docker."
  systemctl restart docker
fi
rm -f "${candidate}"

# standby.nft was written against Docker's iptables backend running through
# iptables-nft: Docker's DNAT and FORWARD rules in its own ip tables, and this
# host's forward chain at filter - 10, ahead of them, in `inet standby`. The
# nftables backend (experimental at 29) or iptables-legacy changes where
# Docker's rules live and what the forward chain sees, so either is refused
# rather than left to surprise the firewall step.
docker info >/dev/null 2>&1 ||
  { echo "The Docker daemon is not answering: systemctl status docker" >&2; exit 1; }
backend="$(docker info --format '{{.FirewallBackend.Driver}}' 2>/dev/null)" || backend=""
if [[ -z "${backend}" || "${backend}" == "<no value>" ]]; then
  echo "note: this Docker does not report its firewall backend; it predates the nftables"
  echo "      backend, so iptables is the only one it has."
elif [[ "${backend}" != iptables ]]; then
  echo "Docker's firewall backend is '${backend}', not iptables. standby.nft assumes" >&2
  echo "iptables; remove any firewall-backend setting and any firewalld, then re-run." >&2
  exit 1
else
  echo "Docker's firewall backend: iptables."
fi
iptables_version="$(iptables -V 2>/dev/null)" || iptables_version=""
if [[ "${iptables_version}" != *"(nf_tables)"* ]]; then
  echo "iptables is '${iptables_version:-not installed}', not the nf_tables variant. Docker's" >&2
  echo "rules would sit outside nftables, invisible to 'nft list ruleset'. Switch:" >&2
  echo "  sudo update-alternatives --set iptables /usr/sbin/iptables-nft" >&2
  echo "  sudo systemctl restart docker" >&2
  exit 1
fi
echo "iptables: ${iptables_version}."

# ip_forward is set here rather than left to Docker, which sets its FORWARD
# policy to DROP only when it is the one to turn forwarding on; the outcome
# should not depend on which ran first after a boot.
#
# ip_nonlocal_bind is load-bearing: AdGuard publishes on DNS_VIP, which the
# gateway holds whenever this host is not MASTER, and Docker binds every
# published address. Without it that bind fails and the container - and
# STANDBY_LAN_IP:53 with it - does not start. The cost is that a mistyped
# address in a publish no longer fails loudly; make smoke checks that
# STANDBY_LAN_IP is really on LAN_IF.
#
# The socket-buffer ceilings are the gateway's, so the same Unbound is granted
# the same buffers on both hosts. IPv6 is off: nothing here is offered on it,
# and an address nobody wrote a rule for is one more way in.
cat >/etc/sysctl.d/99-standby.conf <<'SYSCTL'
net.ipv4.ip_forward=1
net.ipv4.ip_nonlocal_bind=1
net.core.rmem_max=2500000
net.core.wmem_max=4194304
net.ipv6.conf.all.disable_ipv6=1
net.ipv6.conf.default.disable_ipv6=1
SYSCTL
sysctl --system >/dev/null

# --- boot partition: memory controller, radios --------------------------------
# Raspberry Pi OS boots with the memory cgroup controller disabled, and without
# it Docker silently ignores mem_limit: AdGuard's filter rebuild would then be
# bounded by nothing but the kernel's choice of what to kill.
CMDLINE=/boot/firmware/cmdline.txt
if [[ -f "${CMDLINE}" && "$(grep -c . "${CMDLINE}")" -gt 1 ]]; then
  echo "WARNING: ${CMDLINE} has more than one line, which the firmware does not read;" >&2
  echo "         not editing it. Join it into one line and re-run." >&2
elif [[ -f "${CMDLINE}" ]]; then
  read -r -a words <"${CMDLINE}" || true
  kept=()
  for w in "${words[@]}"; do
    [[ "${w}" == cgroup_disable=memory ]] || kept+=("${w}")
  done
  for opt in cgroup_enable=memory cgroup_memory=1; do
    [[ " ${kept[*]} " == *" ${opt} "* ]] || kept+=("${opt}")
  done
  if [[ "${kept[*]}" != "${words[*]}" ]]; then
    # One line, as the firmware requires; the original stays beside it.
    cp "${CMDLINE}" "${CMDLINE}.$(date +%Y%m%d%H%M%S).bak"
    printf '%s\n' "${kept[*]}" >"${CMDLINE}.new"
    mv -f "${CMDLINE}.new" "${CMDLINE}"
    reboot_needed+=("the memory cgroup controller (${CMDLINE})")
  fi
  if grep -qw memory /sys/fs/cgroup/cgroup.controllers 2>/dev/null; then
    echo "Memory cgroup controller: active."
  elif ! grep -qw cgroup_enable=memory /proc/cmdline; then
    echo "Memory cgroup controller: off until the next boot, and mem_limit with it."
  else
    echo "WARNING: the kernel booted with cgroup_enable=memory, yet the memory controller" >&2
    echo "         is off, so compose.yaml's memory limits do nothing. Check /proc/cmdline." >&2
  fi
else
  echo "WARNING: no ${CMDLINE}. Add 'cgroup_enable=memory cgroup_memory=1' to the kernel" >&2
  echo "         command line by hand, or compose.yaml's memory limits do nothing." >&2
fi

# The Zero's Wi-Fi joins whatever network the imager configured, and a second
# address in LAN_SUBNET would answer ARP for DNS_VIP on the wrong interface,
# where standby.nft grants nothing. Bluetooth has no job here either.
CONFIG=/boot/firmware/config.txt
if [[ -f "${CONFIG}" ]]; then
  add=()
  for overlay in dtoverlay=disable-wifi dtoverlay=disable-bt; do
    grep -qx "${overlay}" "${CONFIG}" || add+=("${overlay}")
  done
  if [[ ${#add[@]} -gt 0 ]]; then
    cp "${CONFIG}" "${CONFIG}.$(date +%Y%m%d%H%M%S).bak"
    # Under an explicit [all]: appended after a model filter such as [cm5] the
    # overlays would apply to that model only.
    printf '\n[all]\n' >>"${CONFIG}"
    printf '%s\n' "${add[@]}" >>"${CONFIG}"
    reboot_needed+=("radios off (${CONFIG})")
  fi
else
  echo "WARNING: no ${CONFIG}. Disable Wi-Fi and Bluetooth by hand" >&2
  echo "         (dtoverlay=disable-wifi, dtoverlay=disable-bt)." >&2
fi

# rpi-swap's zram is what the rest of the host leans on while AdGuard, held to
# its limit, rebuilds; the memory budget assumed it.
if swapon --show=NAME --noheadings 2>/dev/null | grep -qx /dev/zram0; then
  echo "zram swap: /dev/zram0 active."
else
  echo "WARNING: /dev/zram0 is not an active swap device. Raspberry Pi OS trixie" >&2
  echo "         provides it through rpi-swap (/etc/rpi/swap.conf); without it a" >&2
  echo "         filter rebuild leaves the rest of the host less headroom." >&2
fi

# --- resolver and clock ------------------------------------------------------
# Raspberry Pi OS Lite does not ship systemd-resolved; if it is here, its stub
# listener would hold 127.0.0.53:53.
if [[ -n "$(systemctl list-unit-files --no-legend systemd-resolved.service 2>/dev/null)" ]]; then
  mkdir -p /etc/systemd/resolved.conf.d
  cat >/etc/systemd/resolved.conf.d/99-standby.conf <<'RESOLVED'
[Resolve]
DNSStubListener=no
RESOLVED
  systemctl restart systemd-resolved || true
fi

# NetworkManager, Raspberry Pi OS's default, rewrites /etc/resolv.conf on every
# lease or link event unless told the file is not its own.
if [[ -d /etc/NetworkManager ]]; then
  mkdir -p /etc/NetworkManager/conf.d
  printf '[main]\ndns=none\n' >/etc/NetworkManager/conf.d/90-standby-dns.conf
  systemctl reload NetworkManager 2>/dev/null || true
fi

# This host resolves through its own AdGuard, then a public resolver - never
# the gateway: the standby must not depend on the thing it stands in for. The
# public line is load-bearing, not optional: before the stack exists this host
# cannot pull the images that would answer it, and after a long power cut a
# stale clock fails DNSSEC in Unbound, so only this line lets anything resolve
# until NTP (by address, below) catches up. 'timeout:1' keeps it out of normal
# operation, where it would resolve internal names to public addresses.
rm -f /etc/resolv.conf
cat >/etc/resolv.conf <<RESOLV
nameserver ${STANDBY_LAN_IP}
nameserver 1.1.1.1
options edns0 trust-ad timeout:1 attempts:1
RESOLV

# NTP by address, so the clock recovers without DNS: Unbound validates DNSSEC,
# and after a long power-off its signatures fail against the stale clock until
# NTP has run - and the clock is one of keepalived's probes. The gateway's
# addresses: time.cloudflare.com and time.google.com, resolved 2026-09-26.
mkdir -p /etc/systemd/timesyncd.conf.d
cat >/etc/systemd/timesyncd.conf.d/60-standby.conf <<'NTP'
[Time]
FallbackNTP=162.159.200.1 162.159.200.123 216.239.35.0 216.239.35.4
NTP
systemctl restart systemd-timesyncd 2>/dev/null || true

# An SD card and 512 MB: the journal is capped so it never competes with
# AdGuard's work volume for the card, or grows without limit.
mkdir -p /etc/systemd/journald.conf.d
cat >/etc/systemd/journald.conf.d/60-standby.conf <<'JOURNAL'
[Journal]
SystemMaxUse=32M
JOURNAL
systemctl restart systemd-journald 2>/dev/null || true

# --- nothing else may hold :53 ------------------------------------------------
# dockerd binds the published addresses itself, so it is expected here. Anything
# else on port 53 - a resolver stub, dnsmasq, avahi - makes AdGuard's bind fail
# with EADDRINUSE, and the container with it.
others="$(ss -H -lnptu 'sport = :53' 2>/dev/null | grep -v '"dockerd"' || true)"
if [[ -n "${others}" ]]; then
  echo "Something other than Docker is listening on port 53:" >&2
  printf '%s\n' "${others}" | sed 's/^/  /' >&2
  names="$(grep -o 'users:(("[^"]*"' <<<"${others}" | sed 's/users:(("//; s/"$//' | sort -u | paste -sd, - || true)"
  echo "Stop and disable ${names:-it} (sudo systemctl disable --now <unit>), then re-run." >&2
  exit 1
fi
echo "Port 53: nothing but Docker listening."

# --- network and volumes ------------------------------------------------------
# name | subnet | bridge interface name
#
# The bridge name is pinned rather than left to Docker's br-<hash>, which changes
# whenever the network is recreated: standby.nft accepts container traffic by
# interface NAME. The subnet is the gateway's gw_dns subnet, because Unbound's
# fixed 172.28.1.53 is the upstream the gateway's sync mirrors here.
NETWORKS=(
  "sb_dns|172.28.1.0/24|sb-dns"
)

VOLUMES=(
  sb_adguard_work
  sb_adguard_conf
)

for entry in "${NETWORKS[@]}"; do
  IFS='|' read -r name subnet bridge <<<"$entry"
  if docker network inspect "$name" >/dev/null 2>&1; then
    # A bridge name and a subnet are fixed at creation, and Docker changes
    # neither. A network made otherwise would leave every container on it cut
    # off by standby.nft, or Unbound without its address - so this refuses
    # rather than leaving a stack that looks ready.
    have="$(docker network inspect -f '{{index .Options "com.docker.network.bridge.name"}}' "$name" 2>/dev/null)"
    have_subnet="$(docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' "$name" 2>/dev/null)"
    have_subnet="${have_subnet% }"
    if [[ "$have" != "$bridge" || "$have_subnet" != "$subnet" ]]; then
      echo "Network ${name} is on bridge '${have:-<Docker-generated>}' with subnet '${have_subnet}'," >&2
      echo "not '${bridge}' with '${subnet}'. Recreate it:" >&2
      echo "  docker compose down && docker network rm ${name} && sudo ./scripts/host-prep.sh" >&2
      exit 1
    fi
  else
    docker network create --driver bridge --subnet "$subnet" \
      -o "com.docker.network.bridge.name=${bridge}" "$name"
  fi
done

for vol in "${VOLUMES[@]}"; do
  docker volume inspect "$vol" >/dev/null 2>&1 || docker volume create "$vol"
done

# AdGuard checks its work directory at every start and warns unless it is 0700
# (v0.107.80 internal/permcheck), but never tightens it on a fresh install.
# compose.yaml mounts the volume with nocopy so that this survives the first
# start; on a volume made before that, this is the repair. The gateway's
# host-prep.sh does the same for gw_adguard_work.
chmod 0700 "$(volume_path sb_adguard_work)"

# --- the operating system ----------------------------------------------------
# Security updates applied unattended, and SSH by key alone once an account
# that can sudo holds one: the estate's tools/host-baseline.sh, which every
# host runs. A checkout without tools/ beside this directory says so.
baseline="$(cd "${ROOT}/.." && pwd)/tools/host-baseline.sh"
if [[ -x "${baseline}" ]]; then
  "${baseline}" "${ROOT}"
else
  echo "note: tools/ is not checked out beside this directory, so the host's baseline is not"
  echo "      applied: git -C ${ROOT}/.. sparse-checkout add tools, then this step again."
fi

echo "Host preparation complete."

# Exit 10 is setup.sh's 'stop here, the operator acts next'. Carrying on would
# start AdGuard with its memory limit unenforced and a Wi-Fi address that may
# still sit in LAN_SUBNET, and install keepalived on top of both.
if [[ ${#reboot_needed[@]} -gt 0 ]]; then
  echo
  echo "REBOOT REQUIRED for:"
  printf '  - %s\n' "${reboot_needed[@]}"
  echo "Reboot, then resume with: ./scripts/setup.sh --from firewall"
  exit 10
fi
