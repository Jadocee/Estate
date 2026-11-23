#!/usr/bin/env bash
# Prepares the VM for the stack: the account, the directory trees, Docker's
# daemon settings, the declared networks, and the secrets containers read as
# root's files: the Dozzle agent's pair and gluetun's key. Safe to re-run; it
# changes only what differs, and restarts Docker only when daemon.json does.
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

# --- the account ------------------------------------------------------------
# --system only inside the system range, where it is meant; above it useradd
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
  echo "Created service account media (${PUID}) - no login, no home."
fi
account="$(getent passwd "${PUID}" | cut -d: -f1)"
group="$(getent group "${PGID}" | cut -d: -f1)"
if [[ -n "${SUDO_USER:-}" ]] && ! id -nG "${SUDO_USER}" | tr ' ' '\n' | grep -qx "${group}"; then
  echo "note: ${SUDO_USER} is not in ${group}, so editing the library needs sudo."
  echo "      usermod -aG ${group} ${SUDO_USER} gives it group write, from its next login."
fi

# --- the trees --------------------------------------------------------------
# setgid on the data tree so everything created under it keeps the stack's
# group, whichever account creates it; with UMASK=002 that keeps it writable.
# That account can replace anything inside DATA_ROOT, so below it the tree is
# walked by file descriptor and never through a link: a chown by path would
# follow one, and hand that account whatever directory it names.
data_dirs=()
while IFS= read -r dir; do
  if [[ "${dir}" == "${DATA_ROOT}"/* ]]; then
    data_dirs+=("${dir#"${DATA_ROOT}"/}")
  else
    install -d -o "${PUID}" -g "${PGID}" -m 0750 "${dir}"
  fi
done < <(media_dirs)
install -d -o "${PUID}" -g "${PGID}" -m 2775 "${DATA_ROOT}"
PUID="${PUID}" PGID="${PGID}" python3 - "${DATA_ROOT}" "${data_dirs[@]}" <<'TREES'
import os, sys
root, uid, gid = sys.argv[1], int(os.environ["PUID"]), int(os.environ["PGID"])
top = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
for rel in sys.argv[2:]:
    fd, here = os.dup(top), root
    for name in rel.split("/"):
        here += "/" + name
        try:
            os.mkdir(name, 0o2775, dir_fd=fd)
        except FileExistsError:
            pass
        try:
            below = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
        except OSError:
            sys.exit(f"{here} is a link or a file, not a directory, and only the containers write there.\n"
                     "Nothing was changed through it. See what replaced it, then run this again.")
        os.close(fd)
        fd = below
        os.fchown(fd, uid, gid)
        os.fchmod(fd, 0o2775)
    os.close(fd)
TREES
chown "${PUID}:${PGID}" "${CONFIG_ROOT}" "${CONFIG_ROOT}/decluttarr" "${CONFIG_ROOT}/janitorr" "${CONFIG_ROOT}/tdarr"
chmod 0750 "${CONFIG_ROOT}" "${CONFIG_ROOT}/decluttarr" "${CONFIG_ROOT}/janitorr" "${CONFIG_ROOT}/tdarr"
chmod 0700 "${CONFIG_ROOT}/rendered"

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
# backup.sh makes BACKUP_DEST at its first run; until then, the nearest
# directory that exists is the filesystem it will land on.
backup_on="${BACKUP_DEST}"
until [[ -d "${backup_on}" ]]; do backup_on="$(dirname "${backup_on}")"; done
if [[ "$(stat -c %d "${backup_on}")" == "$(stat -c %d "${CONFIG_ROOT}")" ]]; then
  echo "note: BACKUP_DEST shares CONFIG_ROOT's filesystem, so one disk failure takes"
  echo "      both, and this host keeps no other copy (docs/01-proxmox.md, section 4)."
fi
echo "Trees ready under ${DATA_ROOT} and ${CONFIG_ROOT}, owned by ${account}:${group}."

# --- the Docker daemon ------------------------------------------------------
# userland-proxy false keeps the Pi's address as the source of every inbound
# connection, which the firewall's one accept depends on. The containers that
# egress directly resolve through DNS_SERVERS, the only LAN addresses the
# firewall lets them reach on 53.
#
# These five keys are this script's, each set whole: log-opts belongs to the
# log driver, and an option of another driver's would stop Docker starting.
# Every other key in daemon.json is the owner's - a registry mirror, say, to
# stay under Docker Hub's pull limit - and is kept as it is, where writing
# the file whole would drop it. A file that does not read as one JSON object,
# or names a key twice, is refused rather than replaced: what it holds would
# be lost.
mkdir -p /etc/docker
candidate="$(mktemp)"
merged="$(DNS_SERVERS="${DNS_SERVERS}" python3 -I - /etc/docker/daemon.json "${candidate}" <<'DAEMON'
import json, os, sys
ours = {
    "userland-proxy": False,
    "live-restore": True,
    "dns": [s.strip() for s in os.environ["DNS_SERVERS"].split(",") if s.strip()],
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
    # or as UTF-16 either way round, which Windows' Notepad and PowerShell
    # write; a mark it reads is no reason to refuse the file. Without one, the
    # file is UTF-8, as Docker reads it. It is written back as UTF-8.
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
  echo "Docker daemon configuration already correct - not restarting."
else
  install -m 0644 "${candidate}" /etc/docker/daemon.json
  [[ -z "${kept}" ]] || echo "Kept the owner's keys in /etc/docker/daemon.json: ${kept}."
  echo "Docker daemon configuration updated; restarting docker."
  systemctl restart docker
  if [[ -n "$(docker ps -aq --filter name=^media- 2>/dev/null)" ]]; then
    echo "Running media-* containers keep their old DNS servers until recreated,"
    echo "which the stack step of make reload or make setup does."
  fi
fi
rm -f "${candidate}"

# --- the networks -----------------------------------------------------------
for entry in "${MEDIA_NETWORKS[@]}"; do
  IFS='|' read -r name subnet range internal bridge <<<"${entry}"
  if docker network inspect "${name}" >/dev/null 2>&1; then
    # A bridge name is fixed at creation and Docker cannot rename one. A
    # network made without it carries br-<hash>, which the firewall drops as
    # undeclared, so every container on it would lose its traffic.
    have="$(docker network inspect -f '{{index .Options "com.docker.network.bridge.name"}}' "${name}")"
    if [[ "${have}" != "${bridge}" ]]; then
      echo "Network ${name} is on bridge '${have:-<Docker-generated>}', not '${bridge}'." >&2
      echo "The firewall drops traffic on any bridge it does not name. Recreate it:" >&2
      echo "  docker compose down && docker network rm ${name} && sudo ./scripts/host-prep.sh" >&2
      exit 1
    fi
  else
    args=(network create --driver bridge --subnet "${subnet}" --ip-range "${range}"
          -o "com.docker.network.bridge.name=${bridge}")
    [[ "${internal}" == "true" ]] && args+=(--internal)
    docker "${args[@]}" "${name}" >/dev/null
    echo "Created network ${name} on ${bridge}."
  fi
done

# --- the Dozzle agent's pair --------------------------------------------------
# The gateway's DOZZLE_AGENT_CERT and DOZZLE_AGENT_KEY, copied into .env, each
# the base64 of its DER, written out as PEM where stacks/logs.yaml binds them:
# root's, the key 0600 in a directory 0700, under /etc rather than CONFIG_ROOT,
# which the stack's account owns and the backup carries in plaintext. Each
# file is replaced by a rename, and only when it differs. Without the logs
# profile, or without a pair, both files go, and Compose then refuses to
# create the agent rather than let it present the pair built into its image.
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
# .env's WIREGUARD_PRIVATE_KEY, written out where stacks/vpn.yaml binds it, for
# gluetun to read from /run/secrets before its environment: root's, 0600, never
# gluetun's environment, which container inspect hands to whoever reads Docker,
# the gateway's Dozzle through the agent among them. Replaced by a rename, and
# only when it differs, so its date tells setup.sh's stack step when gluetun
# has to be recreated to read it; without a key it goes, and Compose refuses to
# create gluetun rather than start a tunnel with none.
key_file=/etc/selfhost-media/wireguard_private_key
install -d -o root -g root -m 0755 "$(dirname "${key_file}")"
# From the environment load_env exported, never an argument.
python3 -I - "${key_file}" <<'WGKEY'
import os, sys
path = sys.argv[1]
key = os.environ.get("WIREGUARD_PRIVATE_KEY", "").strip()
if not key:
    if os.path.lexists(path):
        os.unlink(path)
        print(f"Removed {path}: .env holds no WIREGUARD_PRIVATE_KEY.")
    sys.exit(0)
want = (key + "\n").encode()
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

# --- qui's session secret ---------------------------------------------------------
# .env's QUI_SESSION_SECRET, written out where stacks/automation.yaml binds it,
# for qui to read through QUI__SESSION_SECRET_FILE: root's, 0440, its group
# PGID, which qui runs as, and never qui's environment, which inspect hands to
# whoever reads Docker. Replaced by a rename, and only when it differs, so its
# date tells setup.sh's stack step when qui has to be recreated to read it.
# Without the qui profile, or without a secret, it goes, and Compose refuses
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
