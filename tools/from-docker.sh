#!/usr/bin/env bash
# Moves one host from Docker's engine to Podman, once, before its first setup
# under Podman. In order, each step skipped where it is done already, so a run
# cut short is run again:
#
#   1. the stacks' containers stopped and removed, each volume's data moved
#      out of Docker's tree, which purging Debian's docker.io deletes
#   2. Docker's engine, its repository, its key and its holds removed
#   3. the rules it left in nftables removed, where they are its alone
#   4. Podman installed (host-packages.sh), then the host step (host-prep.sh)
#   5. each volume the stacks use moved into Podman's storage, root's or the
#      service account's, and on a rootless host every file below a tree the
#      stacks mount given the owner its container sees there
#
# Docker's own data, /var/lib/docker and /var/lib/containerd, is left for the
# operator to remove once the stacks run on Podman (docs/podman.md).
#
#   sudo tools/from-docker.sh <dir>          the move, once confirmed
#   sudo tools/from-docker.sh <dir> --yes    the same, unasked
#   sudo tools/from-docker.sh <dir> --check  what it would move, changing nothing
set -euo pipefail

TOOLS="$(cd "$(dirname "$0")" && pwd)"
usage() { sed -n '2,20p' "${TOOLS}/from-docker.sh" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[[ $# -ge 1 && $# -le 2 ]] || usage
ROOT="$(cd "$1" 2>/dev/null && pwd)" || { echo "No such directory: $1" >&2; exit 2; }
mode="${2:-ask}"
case "${mode}" in ask|--yes|--check) ;; *) usage ;; esac
[[ $EUID -eq 0 ]] || { echo "Run as root: Docker's data and Podman's storage are root's." >&2; exit 1; }
[[ -f "${ROOT}/scripts/lib.sh" && -f "${ROOT}/compose.yaml" ]] ||
  { echo "${ROOT} is no host directory: it has no scripts/lib.sh and compose.yaml." >&2; exit 2; }
# shellcheck source=/dev/null
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"
cd "${ROOT}"

STATE="/var/lib/selfhost-from-docker/${STACK_PROJECT:?}"
DOCKER_PACKAGES=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
                 docker-ce-rootless-extras docker.io docker-cli docker-compose containerd)

installed() {
  local pkg st
  for pkg in "${DOCKER_PACKAGES[@]}"; do
    st="$(dpkg-query -W -f='${db:Status-Abbrev}' "${pkg}" 2>/dev/null)" || continue
    [[ "${st:1:1}" != [nc] ]] && echo "${pkg}"
  done
  return 0
}

# Every volume the stacks name, every profile on: its name, then the services
# that mount it and the user each runs as, a numeric one rendered keep-id on a
# rootless host (tools/quadlet.py). Then, on a rootless host, each tree the
# stacks bind from CONFIG_ROOT, likewise. One line each, tab-separated: kind,
# name or path, then service=user pairs.
mounts() {
  python3 -I "${STACK_TOOLS}/quadlet.py" config "${ROOT}" --profile '*' --format json |
    CONFIG_ROOT="${CONFIG_ROOT:-}" ROOTLESS="${STACK_ROOTLESS:-0}" python3 -I -c '
import json, os, sys
model = json.load(sys.stdin)
names = {k: v.get("name") or k for k, v in (model.get("volumes") or {}).items()}
seen = {}
root = os.path.realpath(os.environ["CONFIG_ROOT"]) + "/" if os.environ["CONFIG_ROOT"] else None
for svc, spec in sorted(model["services"].items()):
    user = str(spec.get("user") or "")
    for v in spec.get("volumes") or []:
        if v.get("type") == "volume" and v.get("source") in names:
            seen.setdefault(("volume", names[v["source"]]), []).append("%s=%s" % (svc, user))
        elif v.get("type") == "bind" and root and os.environ["ROOTLESS"] == "1" and \
                (os.path.realpath(v["source"]) + "/").startswith(root):
            seen.setdefault(("tree", os.path.realpath(v["source"])), []).append("%s=%s" % (svc, user))
# A tree inside another is walked with the tree around it.
for (kind, what), users in sorted(seen.items()):
    outer = next((w for k, w in seen if k == "tree" and kind == "tree" and w != what
                  and what.startswith(w + "/")), None)
    if outer:
        seen[("tree", outer)] += users
for (kind, what), users in sorted(seen.items()):
    if kind == "tree" and any(k == "tree" and w != what and what.startswith(w + "/") for k, w in seen):
        continue
    print("\t".join([kind, what] + sorted(set(users))))'
}

if [[ "${mode}" == --check ]]; then
  left="$(installed | paste -sd ' ')"
  echo "Docker's packages here: ${left:-none}."
  if command -v dockerd >/dev/null && docker info >/dev/null 2>&1; then
    echo "The stacks' containers under Docker: $(docker ps -aq --filter "label=com.docker.compose.project=${STACK_PROJECT}" | wc -l)."
  fi
  while IFS=$'\t' read -r kind what users; do
    shown=${users//$'\t'/, }
    if [[ "${kind}" == volume ]]; then
      where="$(docker volume inspect -f '{{.Mountpoint}}' "${what}" 2>/dev/null ||
               sed -n "s/^${what}\t//p" "${STATE}/volumes" 2>/dev/null || true)"
      [[ -n "${where}" ]] || where="no volume of Docker's"
      echo "volume ${what}: ${where} (${shown})"
    else
      echo "tree ${what}: its owners given as rootless Podman maps them (${shown})"
    fi
  done < <(mounts)
  exit 0
fi

if [[ -f "${STATE}/done" ]]; then
  echo "${STACK_PROJECT} was moved from Docker already, on $(date -r "${STATE}/done" '+%F %H:%M'): run make setup."
  exit 0
fi
left="$(installed | paste -sd ' ')"
if [[ -z "${left}" && ! -e "${STATE}/volumes" ]]; then
  echo "Docker's engine is not installed here, and no move was begun: run make setup." >&2
  exit 1
fi
if [[ "${mode}" == ask && -n "${left}" ]]; then
  echo "This stops ${STACK_PROJECT}'s containers under Docker, removes Docker's engine"
  echo "(${left}), installs Podman, and moves the stacks' volumes into its storage."
  echo "The stacks stay down until make setup starts them under Podman. Back up first:"
  echo "make backup, then make backup-push."
  read -r -p "Go on? [y/N] " answer
  [[ "${answer}" == [yY] ]] || { echo "Nothing was changed."; exit 1; }
fi
install -d -m 0700 "${STATE}"

# --- 1. the containers --------------------------------------------------------
# Each of the project's containers, one-offs included, stopped and removed:
# their volumes then hold nothing in flight. Each volume's data is renamed
# into ${STATE} while Docker can still say where it is, where the two share a
# filesystem, and its place noted, so a run after the engine has gone knows
# it. One on another filesystem stays where it is, and is copied in step 5.
touch "${STATE}/volumes"
if command -v dockerd >/dev/null; then
  systemctl start docker.service >/dev/null 2>&1 || true
  if docker info >/dev/null 2>&1; then
    mapfile -t ids < <(docker ps -aq --filter "label=com.docker.compose.project=${STACK_PROJECT}")
    if (( ${#ids[@]} )); then
      echo "Stopping ${#ids[@]} of ${STACK_PROJECT}'s containers under Docker."
      docker stop -t 60 "${ids[@]}" >/dev/null
      docker rm -f "${ids[@]}" >/dev/null
    fi
    install -d -m 0700 "${STATE}/volumes.d"
    while IFS=$'\t' read -r kind what _; do
      [[ "${kind}" == volume ]] || continue
      grep -q "^${what}"$'\t' "${STATE}/volumes" && continue
      where="$(docker volume inspect -f '{{.Mountpoint}}' "${what}" 2>/dev/null)" || continue
      [[ -d "${where}" ]] || continue
      if [[ "$(stat -c %d "${where}")" == "$(stat -c %d "${STATE}/volumes.d")" ]]; then
        mv -T "${where}" "${STATE}/volumes.d/${what}"
        where="${STATE}/volumes.d/${what}"
      fi
      printf '%s\t%s\n' "${what}" "${where}" >> "${STATE}/volumes"
    done < <(mounts)
  elif [[ ! -s "${STATE}/volumes" ]]; then
    echo "Docker's engine is installed but does not answer, so where its volumes are is unknown." >&2
    echo "Start it (systemctl start docker), then run this again." >&2
    exit 1
  fi
fi

# --- 2. the engine --------------------------------------------------------------
# Its packages removed, which stops the engine, then the source and key the
# estate gave it. Removed, never purged: the purge of Debian's docker.io
# deletes /var/lib/docker, and what is left of Docker's own is for the
# operator to delete.
if [[ -n "${left}" ]]; then
  read -r -a pkgs <<<"${left}"
  echo "Removing Docker's engine: ${left}."
  apt-mark unhold "${pkgs[@]}" >/dev/null 2>&1 || true
  DEBIAN_FRONTEND=noninteractive apt-get -y -q remove "${pkgs[@]}" >/dev/null
fi
for f in /etc/apt/sources.list.d/docker.sources /etc/apt/sources.list.d/docker.list /etc/apt/keyrings/docker.asc; do
  [[ -e "${f}" ]] && { rm -f -- "${f}"; echo "Removed ${f}."; }
done

# --- 3. the rules it left -------------------------------------------------------
# dockerd's iptables-nft tables outlive it until a reboot, and their FORWARD
# policy, DROP, would take what Podman's networks forward. A table goes only
# where every rule in it is Docker's: a chain of its own, or a rule that
# names one, docker0 or a bridge of its. Any other is named, and left.
mapfile -t tables < <(nft -j list ruleset 2>/dev/null | python3 -I -c '
import json, re, sys
try:
    items = json.load(sys.stdin)["nftables"]
except (ValueError, KeyError):
    sys.exit(0)
own = re.compile(r"DOCKER|docker0|br-[0-9a-f]{12}")
tables, rules = {}, {}
for item in items:
    if "chain" in item:
        c = item["chain"]
        tables.setdefault((c["family"], c["table"]), set()).add(c["name"])
    elif "rule" in item:
        r = item["rule"]
        rules.setdefault((r["family"], r["table"]), []).append(r)
for (family, table), chains in sorted(tables.items()):
    if family not in ("ip", "ip6") or table not in ("filter", "nat", "raw", "mangle", "security"):
        continue
    theirs = [c for c in chains if not c.startswith("DOCKER") and c not in
              ("INPUT", "FORWARD", "OUTPUT", "PREROUTING", "POSTROUTING")]
    foreign = [r for r in rules.get((family, table), []) if not r["chain"].startswith("DOCKER")
               and not own.search(json.dumps(r["expr"]))]
    print("%s %s %s" % ("keep" if theirs or foreign else "drop", family, table))')
for t in "${tables[@]}"; do
  read -r verdict family table <<<"${t}"
  if [[ "${verdict}" == drop ]]; then
    nft delete table "${family}" "${table}" && echo "Removed Docker's table ${family} ${table}."
  else
    echo "note: table ${family} ${table} holds rules that are not Docker's, so it was left. A reboot clears Docker's."
  fi
done

# --- 4. Podman, and the host step -----------------------------------------------
# How a container's IDs land on the host. Rootful: as they are. Rootless, as
# the account's Podman maps them: a service with a numeric user:group runs
# keep-id, which gives the account's own IDs to that user and group and the
# account's subordinate ranges to the rest, and any other service runs with
# root as the account and every other ID in the subordinate ranges. Under
# Docker each was the host's own ID. So on a rootless host the owners Docker
# left are noted once, in ${STATE}, before anything changes them, and each
# is given its translation from that note, so a run cut short gives the same
# owners again rather than translating twice. The trees the stacks bind are
# noted here, ahead of the host step, which gives each top its owner.
note_owners() {
  python3 -I - "$1" "$2" <<'NOTE'
import os, sys
top, note = sys.argv[1:]
if os.path.exists(note):
    sys.exit(0)
rows = []
def add(path):
    st = os.lstat(path)
    rows.append(b"\0".join([os.fsencode(path), b"%d" % st.st_uid, b"%d" % st.st_gid,
                            b"%d" % (st.st_mode & 0o7777), b"1" if os.path.islink(path) else b"0"]))
add(top)
for here, dirs, files in os.walk(top, followlinks=False):
    for n in dirs + files:
        add(os.path.join(here, n))
with open(note + ".new", "wb") as fh:
    fh.write(b"\0\0".join(rows))
os.replace(note + ".new", note)
NOTE
}

give_owners() {
  python3 -I - "$1" "$2" "$3" "$(stack_uid)" "$(id -g "$(stack_account)")" <<'GIVE'
import os, sys
top, note, users, own_u, own_g = sys.argv[1:]
own_u, own_g = int(own_u), int(own_g)
name = next(l.split(":")[0] for l in open("/etc/passwd") if l.split(":")[2] == str(own_u))
def first(path):
    for line in open(path):
        f = line.strip().split(":")
        if f[0] in (name, str(own_u)):
            return int(f[1]), int(f[2])
    sys.exit("%s gives %s no subordinate IDs: the host step gives it them" % (path, name))
sub_u, size_u = first("/etc/subuid")
sub_g, size_g = first("/etc/subgid")
kinds = {u.split("=", 1)[1] for u in users.split("\t") if u}
keep = {k for k in kinds if ":" in k and all(p.isdigit() for p in k.split(":"))}
if len(kinds) > 1:
    sys.exit("%s is mounted by services that see its owners differently (%s): give them by hand"
             % (top, users.replace("\t", ", ")))
x = tuple(int(p) for p in next(iter(keep)).split(":")) if keep else None
def mapped(c, which):
    base, size, own = (sub_u, size_u, own_u) if which == 0 else (sub_g, size_g, own_g)
    if c >= size:
        sys.exit("%s: ID %d is past %s's subordinate range, so it cannot be translated" % (top, c, name))
    if x:
        k = x[which]
        return own if c == k else base + c if c < k else base + c - 1
    return own if c == 0 else base + c - 1
data = open(note, "rb").read()
n = 0
for row in data.split(b"\0\0") if data else []:
    path, uid, gid, mode, link = row.split(b"\0")
    if not os.path.lexists(path):
        continue
    os.chown(path, mapped(int(uid), 0), mapped(int(gid), 1), follow_symlinks=False)
    if link == b"0":
        os.chmod(path, int(mode))
    n += 1
print("%s: %d owners given as rootless Podman maps them" % (top, n))
GIVE
}

if [[ "${STACK_ROOTLESS:-0}" == 1 ]]; then
  while IFS=$'\t' read -r kind what _; do
    [[ "${kind}" == tree && -e "${what}" ]] || continue
    note_owners "${what}" "${STATE}/owners.tree.$(printf '%s' "${what}" | sha256sum | cut -c1-16)"
  done < <(mounts)
fi

"${TOOLS}/host-packages.sh" "${ROOT}"
"${ROOT}/scripts/host-prep.sh"

# --- 5. the data ------------------------------------------------------------------
# Each volume's entries renamed into Podman's, where both are on one
# filesystem, and copied with their owners, modes, ACLs and attributes where
# they are not. An entry in both stops the volume, untouched.
while IFS=$'\t' read -r kind what users; do
  [[ "${kind}" == volume ]] || continue
  from="$(sed -n "s/^${what}\t//p" "${STATE}/volumes")"
  [[ -n "${from}" && -d "${from}" ]] || { echo "${what}: Docker held no such volume, so Podman's starts empty."; continue; }
  stack_volume "${what}" >/dev/null
  to="$(pm volume inspect -f '{{.Mountpoint}}' "${what}")"
  python3 -I - "${from}" "${to}" "${what}" <<'MOVE'
import errno, os, shlex, shutil, subprocess, sys
src, dst, name = sys.argv[1:]
moved = 0
for entry in sorted(os.listdir(src)):
    a, b = os.path.join(src, entry), os.path.join(dst, entry)
    if os.path.lexists(b):
        sys.exit("%s: %s is in Docker's copy and Podman's both, so neither was touched" % (name, entry))
    try:
        os.rename(a, b)
    except OSError as e:
        if e.errno != errno.EXDEV:
            raise
        subprocess.run("tar -C %s -cf - ./%s | tar -C %s -xpf - --numeric-owner --xattrs --xattrs-include='*' --acls"
                       % (shlex.quote(src), shlex.quote(entry), shlex.quote(dst)), shell=True, check=True)
        shutil.rmtree(a) if os.path.isdir(a) and not os.path.islink(a) else os.unlink(a)
    moved += 1
st = os.lstat(src)
os.chown(dst, st.st_uid, st.st_gid)
os.chmod(dst, st.st_mode & 0o7777)
if os.path.basename(os.path.dirname(src)) == "volumes.d":
    os.rmdir(src)
print("%s: %d entries moved into Podman's volume" % (name, moved))
MOVE
  if [[ "${STACK_ROOTLESS:-0}" == 1 ]]; then
    note_owners "${to}" "${STATE}/owners.volume.${what}"
    give_owners "${to}" "${STATE}/owners.volume.${what}" "${users}"
  fi
done < <(mounts)

# The trees, from the owners noted ahead of the host step. setup's own host
# step gives each top its owner again.
if [[ "${STACK_ROOTLESS:-0}" == 1 ]]; then
  while IFS=$'\t' read -r kind what users; do
    note="${STATE}/owners.tree.$(printf '%s' "${what}" | sha256sum | cut -c1-16)"
    [[ "${kind}" == tree && -f "${note}" ]] || continue
    give_owners "${what}" "${note}" "${users}"
  done < <(mounts)
fi

touch "${STATE}/done"
echo
echo "Docker's engine is gone, and ${STACK_PROJECT}'s data is Podman's. Next: make setup,"
echo "which renders the units and starts the stacks. Once they run as they did, Docker's"
echo "own data can go: sudo rm -rf /var/lib/docker /var/lib/containerd (docs/podman.md)."
