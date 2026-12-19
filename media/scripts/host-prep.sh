#!/usr/bin/env bash
# Prepares the VM for the stack: the account, the directory trees, Podman's
# settings and API socket, the declared networks, and the secrets containers
# read as root's files: the Dozzle agent's pair, gluetun's key and its server
# list's folder. Safe to re-run. It changes only what differs, and restarts
# no container.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

for tool in podman nft python3; do
  command -v "${tool}" >/dev/null || { echo "${tool} is missing (docs/02-install.md, section 1)." >&2; exit 1; }
done
if ! command -v qemu-ga >/dev/null && ! systemctl is-active --quiet qemu-guest-agent 2>/dev/null; then
  echo "note: qemu-guest-agent is not installed. Proxmox then cannot shut the VM"
  echo "      down cleanly or show its address: apt install qemu-guest-agent, and"
  echo "      enable the agent in the VM's options."
fi

# --- the account ------------------------------------------------------------
# --system only inside the system range, where it is meant. Above it useradd
# accepts the ID and warns about it.
sys_group=(); (( PGID < 1000 )) && sys_group=(--system)
sys_user=(); (( PUID < 1000 )) && sys_user=(--system)
if ! getent group "${PGID}" >/dev/null; then
  groupadd "${sys_group[@]}" --gid "${PGID}" media
  echo "Created group media (${PGID})."
fi
if ! getent passwd "${PUID}" >/dev/null; then
  useradd "${sys_user[@]}" --uid "${PUID}" --gid "${PGID}" --no-create-home \
    --home-dir /nonexistent --shell /usr/sbin/nologin media
  echo "Created service account media (${PUID}): no login, no home."
fi
account="$(getent passwd "${PUID}" | cut -d: -f1)"
group="$(getent group "${PGID}" | cut -d: -f1)"
if [[ -n "${SUDO_USER:-}" ]] && ! grep -qx "${group}" < <(id -nG "${SUDO_USER}" | tr ' ' '\n'); then
  echo "note: ${SUDO_USER} is not in ${group}, so editing the library needs sudo."
  echo "      usermod -aG ${group} ${SUDO_USER} gives it group write, from its next login."
fi

# --- the trees --------------------------------------------------------------
# setgid on the data tree so everything created under it keeps the stack's
# group, whichever account creates it. With UMASK=002 that keeps it writable.
# In the config tree each folder a container mounts is that account's, and
# CONFIG_ROOT and each folder above one root's, group PGID, 0750, so neither
# a container nor that account can put a link where one is bound. That
# account can replace anything inside DATA_ROOT, and held CONFIG_ROOT on a
# host installed before, so both trees are walked by file descriptor and
# never through a link: a chown by path would follow one, and hand that
# account whatever directory it names.

# Gives a tree's root, each directory named below it and each between them
# their owners, groups and modes, making what is missing. $1 is the root, $2
# the uid:gid:mode of the root and of each directory between it and one
# named, then each argument a directory relative to the root and its own, as
# rel=uid:gid:mode. Each is opened beneath the one before with O_NOFOLLOW. A
# link or a file in a directory's place is passed by, and the rest is still
# given its owner, so one planted link leaves no other folder the account's.
own_tree() {
  python3 -I - "$@" <<'TREE'
import os, sys

def spec(text):
    uid, gid, mode = text.split(":")
    return int(uid), int(gid), int(mode, 8)

def own(fd, how):
    os.fchown(fd, how[0], how[1])
    os.fchmod(fd, how[2])

root, above = sys.argv[1], spec(sys.argv[2])
top = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
own(top, above)
refused = []
for arg in sys.argv[3:]:
    rel, _, how = arg.rpartition("=")
    names = rel.split("/")
    fd, here = os.dup(top), root
    for depth, name in enumerate(names, 1):
        here += "/" + name
        try:
            os.mkdir(name, 0o700, dir_fd=fd)
        except FileExistsError:
            pass
        try:
            below = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
        except OSError:
            if here not in refused:
                refused.append(here)
            break
        os.close(fd)
        fd = below
        own(fd, spec(how) if depth == len(names) else above)
    os.close(fd)
if refused:
    for here in refused:
        print(f"{here} is a link or a file, not a directory. Nothing was changed through it.", file=sys.stderr)
    sys.exit("See what replaced each, then run this again.")
TREE
}

# Lidarr's /config/plugins (stacks/vpn.yaml), empty and read-only even to its
# owner, and each renderer's output its readers' alone.
data_dirs=()
config_dirs=(".empty=${PUID}:${PGID}:0555")
while IFS= read -r dir; do
  case "${dir}" in
    "${DATA_ROOT}"/*) data_dirs+=("${dir#"${DATA_ROOT}"/}=${PUID}:${PGID}:2775") ;;
    "${CONFIG_ROOT}"/rendered/*) config_dirs+=("${dir#"${CONFIG_ROOT}"/}=${PUID}:${PGID}:0700") ;;
    "${CONFIG_ROOT}"/*) config_dirs+=("${dir#"${CONFIG_ROOT}"/}=${PUID}:${PGID}:0750") ;;
    *) echo "media_dirs named ${dir}, in neither DATA_ROOT nor CONFIG_ROOT." >&2; exit 1 ;;
  esac
done < <(media_dirs)
mkdir -p -- "${DATA_ROOT}" "${CONFIG_ROOT}"
own_tree "${DATA_ROOT}" "${PUID}:${PGID}:2775" "${data_dirs[@]}"
own_tree "${CONFIG_ROOT}" "0:${PGID}:0750" "${config_dirs[@]}"

# One filesystem, or every import is a copy: link() refuses to cross devices,
# and the *arrs then fall back to copying without saying why.
dev_torrents="$(stat -c %d "${DATA_ROOT}/torrents")"
dev_media="$(stat -c %d "${DATA_ROOT}/media")"
if [[ "${dev_torrents}" != "${dev_media}" ]]; then
  echo "${DATA_ROOT}/torrents and ${DATA_ROOT}/media are on different filesystems." >&2
  echo "Hardlinks and atomic moves cannot cross them, so every import would be a" >&2
  echo "full copy. Put both on the one filesystem (docs/01-proxmox.md, storage)." >&2
  exit 1
fi
# A name of its own: every container that mounts the library can make a fixed
# one first, a file to refuse the link or a directory to take it in.
probe="$(mktemp -p "${DATA_ROOT}/torrents")"
probe_link="$(mktemp -u -p "${DATA_ROOT}/media" .hardlink-probe.XXXXXX)"
if ! ln -T "${probe}" "${probe_link}" 2>/dev/null; then
  rm -f "${probe}"
  echo "${DATA_ROOT} does not support hardlinks between torrents/ and media/." >&2
  exit 1
fi
rm -f "${probe}" "${probe_link}"
if [[ "$(stat -c %d "${DATA_ROOT}")" == "$(stat -c %d /)" ]]; then
  echo "note: DATA_ROOT is on the VM's root filesystem. A full library then fills"
  echo "      the disk the OS and the databases need."
fi
# backup.sh makes BACKUP_DEST at its first run. Until then, the nearest
# directory that exists is the filesystem it will land on.
backup_on="${BACKUP_DEST}"
until [[ -d "${backup_on}" ]]; do backup_on="$(dirname "${backup_on}")"; done
if [[ "$(stat -c %d "${backup_on}")" == "$(stat -c %d "${CONFIG_ROOT}")" ]]; then
  echo "note: BACKUP_DEST shares CONFIG_ROOT's filesystem, so one disk failure takes"
  echo "      both, leaving the host's weekly dump at best (docs/01-proxmox.md, section 4)."
fi
# Lidarr's /config/plugins, refused with anything in it, which Lidarr would
# load.
if [[ -n "$(find "${CONFIG_ROOT}/.empty" -mindepth 1 -print -quit)" ]]; then
  echo "${CONFIG_ROOT}/.empty holds files, which Lidarr would load as plugins. Empty it, then run this again." >&2
  exit 1
fi
echo "Trees ready: ${DATA_ROOT} and each app's folder in ${CONFIG_ROOT} are ${account}:${group}, and ${CONFIG_ROOT} above them root's."

# --- Podman -------------------------------------------------------------------
# Root's settings, where every podman it runs reads them: the containers
# resolve through DNS_SERVERS, the only LAN addresses the firewall lets them
# reach on 53, netavark writes its rules as nftables, beside table inet media,
# and the containers log to the journal (../tools/podman.sh). Running
# containers keep the servers they started with until restarted, which the
# stack step of make reload or make setup does. Its API socket, which speaks
# Docker's API, is what the Dozzle agent's socket proxy reads.
stack_host_prepare
systemctl enable --now --quiet podman.socket

# NVIDIA's card reaches a container through the Container Device Interface,
# from the spec the toolkit's nvidia-cdi-refresh writes at each boot and driver
# upgrade, which compose.gpu-nvidia.yaml's device request names
# (nvidia.com/gpu=all). The gpu step installs and starts it.
if [[ "${COMPOSE_FILE:-}" == *gpu-nvidia* ]] && ! grep -qx 'nvidia.com/gpu=all' < <(nvidia-ctk cdi list 2>/dev/null); then
  echo "COMPOSE_FILE names compose.gpu-nvidia.yaml, and no CDI spec gives Podman nvidia.com/gpu=all: make gpu writes it." >&2
  exit 1
fi

# --- the networks -----------------------------------------------------------
# Each as MEDIA_NETWORKS says, and one that exists held to it: Podman changes
# none of these on a network that has been made (../tools/podman.sh). None
# has a name service, for the reason scripts/lib.sh gives.
# Each network's default route ranked by name, so a container on two that
# are not internal leaves by the first, as it did under Docker
# (../tools/podman.sh, stack_route_metric).
names=()
for entry in "${MEDIA_NETWORKS[@]}"; do names+=("${entry%%|*}"); done
for entry in "${MEDIA_NETWORKS[@]}"; do
  IFS='|' read -r name subnet range internal bridge <<<"${entry}"
  stack_network "${name}" "${subnet}" "${range}" "${internal}" "${bridge}" false \
    "$(stack_route_metric "${name}" "${names[@]}")"
done

# --- the Dozzle agent's pair --------------------------------------------------
# The gateway's DOZZLE_AGENT_CERT and DOZZLE_AGENT_KEY, copied into .env, each
# the base64 of its DER, written out as PEM where stacks/logs.yaml binds them:
# root's, the key 0600 in a directory 0700, under /etc rather than CONFIG_ROOT,
# whose folders the stack's account owns and which the backup carries in
# plaintext. Each file is replaced by a rename, and only when it differs.
# Without the logs profile, or without a pair, both files go, and Podman then
# refuses to create the agent rather than let it present the pair built into
# its image.
pair_dir=/etc/selfhost-media/dozzle-pair
install -d -o root -g root -m 0755 "$(dirname "${pair_dir}")"
install -d -o root -g root -m 0700 "${pair_dir}"
pair_on=0
profile_on logs && pair_on=1
# From the environment load_env exported, which only root can read in /proc,
# never an argument, which every local account can.
PAIR_ON="${pair_on}" python3 -I - "${pair_dir}" <<'PAIR'
import base64, os, sys
folder = sys.argv[1]
on = os.environ.get("PAIR_ON") == "1"
cert = os.environ.get("DOZZLE_AGENT_CERT", "") if on else ""
key = os.environ.get("DOZZLE_AGENT_KEY", "") if on else ""
modes = {"cert.pem": 0o644, "key.pem": 0o600}
if not (cert and key):
    for name in modes:
        path = os.path.join(folder, name)
        if os.path.lexists(path):
            os.unlink(path)
            print(f"Removed {path}: the logs profile is off, or .env holds no pair.")
    sys.exit(0)
def pem(value, kind):
    body = base64.b64encode(base64.b64decode(value, validate=True)).decode()
    lines = "\n".join(body[i:i + 64] for i in range(0, len(body), 64))
    return f"-----BEGIN {kind}-----\n{lines}\n-----END {kind}-----\n".encode()
want = {"cert.pem": pem(cert, "CERTIFICATE"), "key.pem": pem(key, "PRIVATE KEY")}
for name, mode in modes.items():
    path = os.path.join(folder, name)
    try:
        with open(path, "rb") as fh:
            if fh.read() == want[name] and os.lstat(path).st_mode & 0o7777 == mode:
                continue
    except OSError:
        pass
    staged = path + ".writing"
    if os.path.lexists(staged):
        os.unlink(staged)
    with os.fdopen(os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL, mode), "wb") as fh:
        fh.write(want[name])
    os.chmod(staged, mode)
    os.replace(staged, path)
    print(f"Wrote {path}.")
PAIR

# --- gluetun's WireGuard key --------------------------------------------------
# .env's WIREGUARD_PRIVATE_KEY, written out where stacks/vpn.yaml binds it,
# for gluetun to read from /run/secrets before its environment: root's, 0600,
# never gluetun's environment, which container inspect hands to whoever reads
# the API, the gateway's Dozzle through the agent among them. Replaced by a
# rename, and only when it differs, so its date tells setup.sh's stack step
# when gluetun has to be recreated to read it. Without a key it goes, and
# Podman refuses to create gluetun rather than start a tunnel with none.
# The provider's preshared key, WIREGUARD_PRESHARED_KEY, goes the same way to
# its own file, written empty while .env has none, which gluetun reads as no
# key: the bind needs the file either way.
key_file=/etc/selfhost-media/wireguard_private_key
install -d -o root -g root -m 0755 "$(dirname "${key_file}")"
for pair in "WIREGUARD_PRIVATE_KEY:${key_file}" "WIREGUARD_PRESHARED_KEY:/etc/selfhost-media/wireguard_preshared_key"; do
# From the environment load_env exported, never an argument.
python3 -I - "${pair%%:*}" "${pair#*:}" <<'WGKEY'
import os, sys
name, path = sys.argv[1:3]
key = os.environ.get(name, "").strip()
if not key and name == "WIREGUARD_PRIVATE_KEY":
    if os.path.lexists(path):
        os.unlink(path)
        print(f"Removed {path}: .env holds no WIREGUARD_PRIVATE_KEY.")
    sys.exit(0)
want = (key + "\n").encode() if key else b""
try:
    st = os.lstat(path)
    with open(path, "rb") as fh:
        same = not os.path.islink(path) and st.st_uid == 0 and fh.read() == want
except OSError:
    same = False
if same:
    # A mode put back is no new key, so the date stays.
    if st.st_mode & 0o7777 != 0o600:
        os.chmod(path, 0o600)
        print(f"Put {path} back to 0600.")
    sys.exit(0)
staged = path + ".writing"
if os.path.lexists(staged):
    os.unlink(staged)
with os.fdopen(os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
    fh.write(want)
os.chmod(staged, 0o600)
os.replace(staged, path)
print(f"Wrote {path}.")
WGKEY
done

# --- gluetun's server list ----------------------------------------------------
# Where gluetun keeps the provider's servers and their WireGuard keys, which
# choose where the tunnel goes: root's, 0700, outside CONFIG_ROOT, whose
# folders the stack's account owns and could swap a list into. gluetun holds
# no DAC capability, so a folder of anyone else's it could not read. Missing,
# Podman refuses to create gluetun, and make up names this step.
install -d -o root -g root -m 0700 /var/lib/selfhost-media/gluetun

# --- qui's session secret ---------------------------------------------------------
# .env's QUI_SESSION_SECRET, written out where stacks/automation.yaml binds it,
# for qui to read through QUI__SESSION_SECRET_FILE: root's, 0440, its group
# PGID, which qui runs as, and never qui's environment, which inspect hands to
# whoever reads the API. Replaced by a rename, and only when it differs, so its
# date tells setup.sh's stack step when qui has to be recreated to read it.
# Without the qui profile, or without a secret, it goes, and Podman refuses
# to create qui rather than let it make a secret of its own at every start.
qui_file=/etc/selfhost-media/qui_session_secret
qui_on=0
profile_on qui && qui_on=1
# From the environment load_env exported, never an argument.
QUI_ON="${qui_on}" python3 -I - "${qui_file}" "${PGID}" <<'QUISECRET'
import os, sys
path, gid = sys.argv[1], int(sys.argv[2])
secret = os.environ.get("QUI_SESSION_SECRET", "").strip() if os.environ.get("QUI_ON") == "1" else ""
if not secret:
    if os.path.lexists(path):
        os.unlink(path)
        print(f"Removed {path}: the qui profile is off, or .env holds no QUI_SESSION_SECRET.")
    sys.exit(0)
want = (secret + "\n").encode()
try:
    st = os.lstat(path)
    with open(path, "rb") as fh:
        same = not os.path.islink(path) and st.st_uid == 0 and fh.read() == want
except OSError:
    same = False
if same:
    # An owner or mode put back is no new secret, so the date stays.
    if st.st_gid != gid or st.st_mode & 0o7777 != 0o440:
        os.chown(path, 0, gid)
        os.chmod(path, 0o440)
        print(f"Put {path} back to root:{gid}, 0440.")
    sys.exit(0)
staged = path + ".writing"
if os.path.lexists(staged):
    os.unlink(staged)
with os.fdopen(os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o440), "wb") as fh:
    fh.write(want)
os.chown(staged, 0, gid)
os.chmod(staged, 0o440)
os.replace(staged, path)
print(f"Wrote {path}.")
QUISECRET

# --- the operating system ----------------------------------------------------
# Security updates applied unattended, sudo-rs as sudo, and SSH installed if
# it is not, hardened, and by key alone once an account that can sudo holds
# one: the estate's tools/host-baseline.sh, which every host runs. A checkout
# without tools/ beside this directory says so.
baseline="$(cd "${ROOT}/.." && pwd)/tools/host-baseline.sh"
if [[ -x "${baseline}" ]]; then
  "${baseline}" "${ROOT}"
else
  echo "note: tools/ is not checked out beside this directory, so the host's baseline is not"
  echo "      applied: git -C ${ROOT}/.. sparse-checkout add tools, then this step again."
fi
