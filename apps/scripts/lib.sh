# shellcheck shell=bash
# Shared helpers for the host-side scripts. Sourced, never executed.

# .env is a Compose env file, not a shell script. Sourcing it would execute
# anything it contains and expand a doubled '$$' into a process ID, so every
# script parses it literally through here. selfhost-media's scripts/lib.sh
# carries the same function; the gateway's lacks the test for '=', so it
# still exports a bare NAME line as NAME=NAME.
load_env() {
  local file="${1:?load_env needs a path}" line key value
  [[ -f "${file}" ]] || { echo "Missing ${file} - copy .env.example" >&2; exit 1; }
  while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ "${line}" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "${line}" == *=* ]] || continue
    key="${line%%=*}"
    value="${line#*=}"
    [[ "${key}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    export "${key}=${value}"
  done < "${file}"
}

# Every substitution goes through scripts/render.sh, so firewall.sh and
# validate.sh cannot drift apart on what a variable means.
render_trees() {
  local root="${1:?}" out="${2:?}"
  shift 2
  RENDER_SRC="${root}/config/templates" RENDER_OUT="${out}" RENDER_TREES="$*" \
    sh "${root}/scripts/render.sh"
}

# Every declared network below lies inside this range, and nothing on the LAN
# may: the Pi or a resolver at an address in here could be one this host
# routes to a bridge rather than to the LAN. One place, so firewall_values
# and validate.sh cannot disagree on it. Docker's default pools skip a /16
# that overlaps a network that exists, so an ad hoc network made once these
# exist does not land here.
# shellcheck disable=SC2034  # read by validate.sh
APPS_CONTAINER_RANGE=172.27.0.0/16

# The values render.sh writes into table inet apps as they stand, and nft -c
# takes a range or a second address where one belongs: another host admitted
# to every published port and to SSH, or a LAN host the containers may query
# on 53. Their rules live here alone, so validate.sh, which fails each line
# printed, and firewall.sh and proxmox-firewall.sh, which refuse to render
# while there is one, cannot drift apart. Reads the environment load_env
# exported; prints nothing when all four hold. selfhost-media's has a fifth,
# the VPN's endpoint port, which nothing here has.
firewall_values() {
  APPS_CONTAINER_RANGE="${APPS_CONTAINER_RANGE}" python3 - <<'FWPY'
import ipaddress, os, re
env, out = os.environ, []
docker_range = ipaddress.ip_network(env["APPS_CONTAINER_RANGE"])
def address(name, value, shown):
    try:
        a = ipaddress.IPv4Address(value)
    except ValueError:
        out.append(f"{shown} is not an IPv4 address")
        return
    if a in docker_range:
        out.append(f"{name} {a} is inside {docker_range}, the stack's container networks")
    if not a.is_private:
        out.append(f"{name} {a} is not a private address")
    elif a.is_unspecified or a.is_loopback or a.is_link_local or a.is_reserved:
        out.append(f"{name} {a} is not a LAN host's address: it is unspecified, loopback, link-local or reserved")
if not re.fullmatch(r"[A-Za-z0-9_.-]{1,15}", env.get("LAN_IF", "")):
    out.append(f"LAN_IF={env.get('LAN_IF', '')!r} is not an interface name")
address("PI_LAN_IP", env.get("PI_LAN_IP", ""), f"PI_LAN_IP={env.get('PI_LAN_IP', '')!r}")
for s in env.get("DNS_SERVERS", "").split(","):
    address("DNS_SERVERS", s.strip(), f"DNS_SERVERS entry {s!r}")
try:
    admin = ipaddress.IPv4Network(env.get("ADMIN_SUBNET", ""), strict=True)
    if admin.prefixlen < 24:
        out.append(f"ADMIN_SUBNET {admin} is wider than a /24 - SSH would be open to most of the LAN")
except ValueError:
    out.append(f"ADMIN_SUBNET={env.get('ADMIN_SUBNET', '')!r} is not an IPv4 network with its host bits clear")
print("\n".join(out))
FWPY
}

# The firewall Proxmox keeps around this VM, /etc/pve/firewall/<vmid>.fw on
# the host (docs/01-proxmox.md, section 6). The host enforces it at the VM's
# network device, where nothing the VM runs, root included, can rewrite it.
# The LAN this VM may open is the resolvers' 53 and the Pi's 443 and 3128,
# and the internet is the public IPv4 space, listed: Proxmox skips a rule it
# cannot parse, which then takes reach away and never grants it. An option it
# cannot parse falls back to its default, and policy_out's is ACCEPT, so the
# rules end in a drop each way as well as both policies saying so. IPv6 has
# no accept at all. The grants are selfhost-media's, so the gateway's view of
# a VM is the same for every one: nothing here signs in to Authentik, but the
# Pi's 443 is the control smoke.sh opens beside its canary on the Pi's 80,
# and 3128 is the Squid the host fetches its packages through. Reads the
# environment load_env exported, once firewall_values passed; prints the
# reason and fails on a value it cannot use.
proxmox_firewall() {
  python3 - <<'PVEFW'
import ipaddress, os, sys
env = os.environ
try:
    vm = ipaddress.IPv4Address(env.get("VM_APPS_HOST", ""))
    pi = ipaddress.IPv4Address(env.get("PI_LAN_IP", ""))
    admin = ipaddress.IPv4Network(env.get("ADMIN_SUBNET", ""), strict=True)
    resolvers = [ipaddress.IPv4Address(s.strip()) for s in env.get("DNS_SERVERS", "").split(",") if s.strip()]
except ValueError as e:
    sys.exit(f"cannot render Proxmox's firewall for this VM: {e}")
if not resolvers:
    sys.exit("cannot render Proxmox's firewall for this VM: DNS_SERVERS is empty")
reserved = [ipaddress.ip_network(n) for n in ("0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8",
            "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16", "224.0.0.0/4", "240.0.0.0/4")]
public = [ipaddress.ip_network("0.0.0.0/0")]
for r in reserved:
    public = [p for n in public
              for p in (n.address_exclude(r) if r.subnet_of(n) else () if n.subnet_of(r) else (n,))]
public = sorted(ipaddress.collapse_addresses(public))
dns = ",".join(map(str, resolvers))
lines = ["[OPTIONS]", "enable: 1", "dhcp: 0", "ipfilter: 1", "macfilter: 1", "ndp: 0", "radv: 0",
         "policy_in: DROP", "policy_out: DROP", "log_level_in: nolog", "log_level_out: info",
         "", "[IPSET ipfilter-net0]", str(vm),
         "", "[RULES]",
         f"IN ACCEPT -source {pi} # the Pi: Traefik, Uptime Kuma and SSH",
         f"IN ACCEPT -source {admin} -p tcp -dport 22 # SSH from the admin range",
         f"IN ACCEPT -source {admin} -p icmp # ping from the admin range",
         f"OUT ACCEPT -dest {dns} -p udp -dport 53 # DNS",
         f"OUT ACCEPT -dest {dns} -p tcp -dport 53 # DNS",
         f"OUT ACCEPT -dest {pi} -p tcp -dport 443 # Traefik, the control beside smoke.sh's canary on 80",
         f"OUT ACCEPT -dest {pi} -p tcp -dport 3128 # Squid, which refuses every destination at home"]
chunks = [public[i:i + 10] for i in range(0, len(public), 10)]
for n, chunk in enumerate(chunks, 1):
    lines.append(f"OUT ACCEPT -dest {','.join(map(str, chunk))} # the internet, {n} of {len(chunks)}")
lines += ["IN DROP # everything else, whatever policy_in says",
          "OUT DROP -log info # everything else, whatever policy_out says"]
print("\n".join(lines))
PVEFW
}

require_root() {
  [[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
}

# One backup, drill or restore at a time, and what a run killed outright left
# in BACKUP_DEST removed once the lock is held. Each makes its working files
# there, a backup its .staging-* and apps-*.tar.gz.partial and a drill or a
# restore its .unpack-*, and removes them in an EXIT trap, which a run ended
# by SIGKILL or a power cut never reaches. The lock is held while any process
# that inherited it runs, a tar outliving its killed script included, so a
# file found while holding it is no live run's. Under /run, at 0700, where
# only root can make anything: an account that could open the file could
# hold the lock. Waits up to $1 minutes for the run that holds it; 0 refuses
# at once.
backup_lock() {
  local minutes="$1" dir=/run/selfhost-apps f why
  local -a left
  install -d -m 0700 "${dir}" 2>/dev/null ||
    { echo "Cannot create ${dir} for the lock a backup, a drill and a restore share; nothing was written." >&2; exit 1; }
  exec 8>"${dir}/backup.lock"
  if ! flock -n 8; then
    (( minutes > 0 )) ||
      { echo "A backup, a drill or another restore holds ${dir}/backup.lock; try again once it has finished." >&2; exit 1; }
    echo "A backup, a drill or a restore holds ${dir}/backup.lock; waiting up to ${minutes} minutes for it to finish."
    flock -w $(( minutes * 60 )) 8 ||
      { echo "${dir}/backup.lock is still held after ${minutes} minutes; nothing was written." >&2; exit 1; }
  fi
  [[ -d "${BACKUP_DEST}" ]] || return 0
  mapfile -d '' -t left < <(find "${BACKUP_DEST}" -mindepth 1 -maxdepth 1 \
    \( -name '.staging-*' -o -name 'apps-*.tar.gz.partial' -o -name '.unpack-*' \) -printf '%f\0')
  for f in "${left[@]}"; do
    why="left by a run killed outright"
    [[ ! -L "${BACKUP_DEST}/${f}" ]] || why="a link, removed as one: no run makes a link there"
    rm -rf -- "${BACKUP_DEST:?}/${f}"
    echo "swept ${f}, ${why}"
  done
}

# The declared networks: name | subnet | dynamic range | internal | bridge |
# icc.
#
# The bridge name is pinned because the firewall accepts and drops container
# traffic by interface name, and Docker's generated br-<hash> changes whenever
# a network is recreated. The dynamic range leaves the bottom of each subnet
# for fixed addresses, as selfhost-media's does; nothing here fixes one today,
# since nothing here signs in to Authentik, but an exception the firewall
# keyed on one could never fall to a container Docker addressed itself.
# Names stay under 15 characters, the kernel's limit.
#
# icc false: no container may reach another on the same network. Nothing in
# this stack talks to anything but the Pi, the internet or nothing, so a
# compromised SearXNG has no business with changedetection.io's port, nor
# BentoPDF with PrivateBin's. host-prep.sh creates such a network with
# com.docker.network.bridge.enable_icc=false, and the firewall template drops
# what enters and leaves the same bridge as well, so each is enforced twice.
# validate.sh compares this list with the stacks and with the firewall
# template.
# shellcheck disable=SC2034  # read by every script that sources this file
APPS_NETWORKS=(
  "apps_direct|172.27.1.0/24|172.27.1.128/25|false|apps-direct|false"
  "apps_ingress|172.27.2.0/24|172.27.2.128/25|false|apps-ingress|false"
)

# Every Compose profile a service carries. validate.sh refuses any other name
# in COMPOSE_PROFILES, where a typo starts nothing and says nothing, and holds
# the invariants to the model with all of these on.
# shellcheck disable=SC2034  # read by validate.sh
KNOWN_PROFILES="paste convert watch"

# The trees every container expects to find. A bind-mount source that does not
# exist is created by Docker as root, which the containers then cannot write.
# SearXNG and the three static tools keep nothing, so they have none.
apps_dirs() {
  local app
  for app in privatebin convertx changedetection; do
    printf '%s\n' "${CONFIG_ROOT}/${app}"
  done
}

# Whether a Compose profile is in COMPOSE_PROFILES, as Compose would read it.
# validate.sh allows the variable to be absent, which means none.
profile_on() {
  local profiles="${COMPOSE_PROFILES:-}"
  [[ ",${profiles// /}," == *",${1:?},"* ]]
}

# --- backups ----------------------------------------------------------------
# A finished archive: apps-<date>-<time>.tar.gz, named by backup.sh only once
# it is whole. backup.sh's prune, restore.sh, backup-push.sh and alert.sh all
# find the newest by this name, so a file of the operator's beside them -
# the gateway's backups once took a stray 2099-notes as the newest - is never
# one. A find -name pattern, or a glob.
# shellcheck disable=SC2034  # read by backup.sh, restore.sh, backup-push.sh and alert.sh
APPS_ARCHIVE='apps-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9].tar.gz'

# The SQLite databases an archive must hold while the profile that runs
# their app is on: profile | path under CONFIG_ROOT. backup.sh finds every
# database by its header and snapshots it; this list is what makes one it did
# not find a failure, not a quiet archive without it. With every optional
# profile off, an archive holds no database at all, and is still whole.
# PrivateBin and changedetection.io keep plain files, which tar archives.
# shellcheck disable=SC2034  # read by backup.sh and restore.sh
APPS_DATABASES=(
  "convert|convertx/mydb.sqlite"
)

# restore.sh writes this before it moves CONFIG_ROOT aside, and removes it
# once the tree it unpacked is whole. While it exists, backup.sh refuses: a
# half-restored tree archived as the newest would be what the drill passes
# and the off-box copy keeps.
# shellcheck disable=SC2034  # read by backup.sh and restore.sh
APPS_RESTORE_MARKER=/var/lib/selfhost-apps/restore-unfinished
