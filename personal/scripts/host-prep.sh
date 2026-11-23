#!/usr/bin/env bash
# Prepares the VM for the stack: the account, the directory trees, Docker's
# daemon settings and the declared networks. Safe to re-run; it changes only
# what differs, and restarts Docker only when daemon.json does.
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
# accepts the ID and warns about it. Nobody logs in as it, and the operator
# needs no membership of its group: nothing here is edited by hand, and what
# the containers keep is read through them or the backup.
sys_group=(); (( PGID < 1000 )) && sys_group=(--system)
sys_user=(); (( PUID < 1000 )) && sys_user=(--system)
if ! getent group "${PGID}" >/dev/null; then
  groupadd "${sys_group[@]}" --gid "${PGID}" personal
  echo "Created group personal (${PGID})."
fi
if ! getent passwd "${PUID}" >/dev/null; then
  useradd "${sys_user[@]}" --uid "${PUID}" --gid "${PGID}" --no-create-home \
    --home-dir /nonexistent --shell /usr/sbin/nologin personal
  echo "Created service account personal (${PUID}) - no login, no home."
fi
account="$(getent passwd "${PUID}" | cut -d: -f1)"
group="$(getent group "${PGID}" | cut -d: -f1)"

# --- the trees --------------------------------------------------------------
# Each tree a container mounts, made before Compose would make it as root, and
# given the owner its container writes as (scripts/lib.sh): PUID:PGID for
# every one that runs as the stack's account or renumbers its own to it, and
# the image's own account for linkding and Monica, which can do neither.
# Re-run, this puts each one's owner and mode back.
#
# Below CONFIG_ROOT the walk is by file descriptor and never through a link.
# Monica, as 33, owns its storage and can replace monica/app there with a
# link: a chown by path would follow it, and hand 33 whatever directory it
# names. CONFIG_ROOT itself is no container's, so it is made by path, which
# may run through a link of the operator's.
install -d -o "${PUID}" -g "${PGID}" -m 0750 "${CONFIG_ROOT}"
owned=()
while IFS= read -r dir; do
  owned+=("${dir#"${CONFIG_ROOT}"/}|${PUID}:${PGID}")
done < <(personal_dirs)
owned+=("${PERSONAL_IMAGE_OWNED[@]}")
python3 - "${CONFIG_ROOT}" "${owned[@]}" <<'TREES'
import os, sys
root, rows = sys.argv[1], sys.argv[2:]
top = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
for row in rows:
    rel, _, owner = row.partition("|")
    uid, gid = (int(n) for n in owner.split(":"))
    fd, here = os.dup(top), root
    for name in rel.split("/"):
        here += "/" + name
        made = False
        try:
            os.mkdir(name, 0o750, dir_fd=fd)
            made = True
        except FileExistsError:
            pass
        try:
            below = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
        except OSError:
            sys.exit(f"{here} is a link or a file, not a directory, and only a container writes there.\n"
                     "Nothing was changed through it. See what replaced it, then run this again.")
        os.close(fd)
        fd = below
        # A parent this run made gets the owner of what it holds; one that
        # was there keeps its own, which its own row sets.
        if made:
            os.fchown(fd, uid, gid)
            os.fchmod(fd, 0o750)
    os.fchown(fd, uid, gid)
    os.fchmod(fd, 0o750)
    os.close(fd)
TREES

# Neither VM disk has a second: BACKUP_DEST on CONFIG_ROOT's filesystem is the
# design, and the copy off the VM is what survives the disk. backup.sh makes
# BACKUP_DEST at its first run; until then, the nearest directory that exists
# is the filesystem it will land on.
backup_on="${BACKUP_DEST}"
until [[ -d "${backup_on}" ]]; do backup_on="$(dirname "${backup_on}")"; done
if [[ "$(stat -c %d "${backup_on}")" == "$(stat -c %d "${CONFIG_ROOT}")" && -z "${BACKUP_OFFBOX_REMOTE:-}" ]]; then
  echo "note: BACKUP_DEST shares CONFIG_ROOT's disk, and BACKUP_OFFBOX_REMOTE is empty:"
  echo "      one disk failure takes the budgets and every archive of them (docs/05-operations.md, Backups)."
fi
echo "Trees ready under ${CONFIG_ROOT}, owned by ${account}:${group}, linkding's and Monica's by www-data (33)."

# --- the Docker daemon ------------------------------------------------------
# userland-proxy false keeps the Pi's address as the source of every inbound
# connection, which the firewall's one accept depends on. dns is DNS_SERVERS,
# the only LAN addresses the firewall lets a container reach on 53, and named
# here it does more than set them: Docker's embedded resolver then asks them
# from inside each container's own namespace, so a lookup crosses the forward
# chain from the container's address. Monica's mail on pers-ingress depends on
# that, its two fixed addresses being the only ones there admitted to them.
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
  if [[ -n "$(docker ps -aq --filter label=com.docker.compose.project=personal 2>/dev/null)" ]]; then
    echo "Running personal-* containers keep their old DNS servers until recreated,"
    echo "which the stack step of make reload or make setup does."
  fi
fi
rm -f "${candidate}"

# --- the networks -----------------------------------------------------------
# Every option a network is made with is fixed at creation; Docker changes
# none of them afterwards. A network whose options differ from the declared
# ones is recreated while no container is attached to it, stopped ones
# included, which would otherwise start on a network that no longer exists.
# With one attached it is left alone and this fails, naming them.
#
#   bridge    the firewall matches traffic by interface name, and drops any
#             bridge it does not name: a network made without it carries
#             br-<hash>, and every container on it loses its traffic
#   subnet, dynamic range
#             the fixed addresses lie below the range, so no container Docker
#             addresses itself can inherit one, and its exception with it
#   internal  a network made without it reaches the internet
#   icc       off, a container cannot reach its neighbours on the bridge;
#             the firewall drops that traffic as well, for a network
#             recreated by hand without the option
for entry in "${PERSONAL_NETWORKS[@]}"; do
  IFS='|' read -r name subnet range internal bridge icc <<<"${entry}"
  if docker network inspect "${name}" >/dev/null 2>&1; then
    have="$(docker network inspect -f '{{.Driver}}|{{index .Options "com.docker.network.bridge.name"}}|{{range .IPAM.Config}}{{.Subnet}} {{.IPRange}}{{end}}|{{.Internal}}|{{index .Options "com.docker.network.bridge.enable_icc"}}' "${name}")"
    IFS='|' read -r h_driver h_bridge h_ipam h_internal h_icc <<<"${have}"
    # A network made without --ip-range reads as "invalid Prefix" there.
    h_ipam="${h_ipam/invalid Prefix/no range}"
    # Docker records the option only when it was given; absent, icc is on.
    drift=()
    [[ "${h_driver}" == bridge ]] || drift+=("driver ${h_driver}, not bridge")
    [[ "${h_bridge}" == "${bridge}" ]] || drift+=("bridge '${h_bridge:-<Docker-generated>}', not '${bridge}'")
    [[ "${h_ipam}" == "${subnet} ${range}" ]] || drift+=("subnet and range '${h_ipam}', not '${subnet} ${range}'")
    [[ "${h_internal}" == "${internal}" ]] || drift+=("internal ${h_internal}, not ${internal}")
    [[ "${h_icc:-true}" == "${icc}" ]] || drift+=("icc ${h_icc:-true}, not ${icc}")
    (( ${#drift[@]} )) || continue
    attached="$(docker ps -a --filter "network=${name}" --format '{{.Names}}' | sort | paste -sd ' ' -)"
    if [[ -n "${attached}" ]]; then
      echo "Network ${name} differs from scripts/lib.sh:" >&2
      printf '  %s\n' "${drift[@]}" >&2
      echo "It is recreated only with no container attached, and these are: ${attached}" >&2
      echo "Remove them first, then run this again:" >&2
      echo "  docker compose down && sudo ./scripts/host-prep.sh" >&2
      exit 1
    fi
    docker network rm "${name}" >/dev/null
    printf -v made '%s; ' "${drift[@]}"
    echo "Removed network ${name}, made with ${made%; }, to make it again."
  fi
  args=(network create --driver bridge --subnet "${subnet}" --ip-range "${range}"
        -o "com.docker.network.bridge.name=${bridge}")
  [[ "${internal}" == "true" ]] && args+=(--internal)
  [[ "${icc}" == "false" ]] && args+=(-o "com.docker.network.bridge.enable_icc=false")
  docker "${args[@]}" "${name}" >/dev/null
  echo "Created network ${name} on ${bridge}."
done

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
