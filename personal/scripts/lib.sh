# shellcheck shell=bash
# Shared helpers for the host-side scripts. Sourced, never executed.

# .env is a Compose env file, not a shell script. Sourcing it would execute
# anything it contains and expand a doubled '$$' into a process ID, so every
# script parses it literally through here: no quotes stripped, no '$'
# expanded, the value everything after the first '='. A line that is not
# KEY=value is skipped, which validate.sh fails. The gateway's scripts/lib.sh
# carries the same function without the test for '=', so it still exports a
# bare NAME line as NAME=NAME.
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
# validate.sh cannot drift apart on what a variable means. Renders the named
# trees of config/templates into OUT; exits non-zero when a template does not
# render, render.sh having said which and why.
#   render_trees ROOT OUT TREE...
render_trees() {
  local root="${1:?}" out="${2:?}"
  shift 2
  RENDER_SRC="${root}/config/templates" RENDER_OUT="${out}" RENDER_TREES="$*" \
    sh "${root}/scripts/render.sh"
}

# The address space of the stack's own networks, every PERSONAL_NETWORKS
# subnet inside it. One VM's kernel holds it, so it may repeat another VM's;
# 172.29.0.0/16 keeps it apart from selfhost-media's 172.30.0.0/16 all the
# same, so that an address read in a log or a rule says which VM it is. No LAN
# address may fall inside it: Docker would route that address to a bridge
# rather than to the LAN.
# shellcheck disable=SC2034  # read by validate.sh
PERSONAL_RANGE=172.29.0.0/16

# The values render.sh writes into table inet personal as they stand, and nft
# -c takes a range or a second address where one belongs: another host
# admitted to every published port and to SSH, another resolver every
# container may reach. Their rules live here alone, so validate.sh, which
# fails each line printed, and firewall.sh and proxmox-firewall.sh, which
# refuse to render while there is one, cannot drift apart. Reads the
# environment load_env exported; prints one reason per line, and nothing when
# all four hold.
firewall_values() {
  PERSONAL_RANGE="${PERSONAL_RANGE}" python3 - <<'FWPY'
import ipaddress, os, re
env, out = os.environ, []
docker_range = ipaddress.ip_network(env["PERSONAL_RANGE"])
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
# no accept at all. Reads the environment load_env exported, once
# firewall_values passed; prints the file on stdout, or the reason on stderr
# and fails on a value it cannot use.
proxmox_firewall() {
  python3 - <<'PVEFW'
import ipaddress, os, sys
env = os.environ
try:
    vm = ipaddress.IPv4Address(env.get("VM_PERSONAL_HOST", ""))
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
         f"OUT ACCEPT -dest {pi} -p tcp -dport 443 # Authentik through Traefik",
         f"OUT ACCEPT -dest {pi} -p tcp -dport 3128 # Squid, which refuses every destination at home"]
chunks = [public[i:i + 10] for i in range(0, len(public), 10)]
for n, chunk in enumerate(chunks, 1):
    lines.append(f"OUT ACCEPT -dest {','.join(map(str, chunk))} # the internet, {n} of {len(chunks)}")
lines += ["IN DROP # everything else, whatever policy_in says",
          "OUT DROP -log info # everything else, whatever policy_out says"]
print("\n".join(lines))
PVEFW
}

# Exits with a reason unless the script runs as root.
require_root() {
  [[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
}

# One backup, drill or restore at a time, and what a run killed outright left
# in BACKUP_DEST removed once the lock is held. Each makes its working files
# there, a backup its .staging-* and personal-*.tar.gz.partial and a drill or
# a restore its .unpack-*, and removes them in an EXIT trap, which a run ended
# by SIGKILL or a power cut never reaches. The lock is held while any process
# that inherited it runs, a tar outliving its killed script included, so a
# file found while holding it is no live run's. Under /run, at 0700, where
# only root can make anything: an account that could open the file could
# hold the lock. Waits up to $1 minutes for the run that holds it; 0 refuses
# at once. Holds the lock on file descriptor 8 until the caller exits.
#   backup_lock MINUTES
backup_lock() {
  local minutes="$1" dir=/run/selfhost-personal f why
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
    \( -name '.staging-*' -o -name 'personal-*.tar.gz.partial' -o -name '.unpack-*' \) -printf '%f\0')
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
# for fixed addresses, so no container Docker addresses itself can inherit
# one (PERSONAL_FIXED below). Names stay under 15 characters, the kernel's
# limit: personal-ingress would be 16, hence the pers- prefix.
#
# icc false is for the two networks that reach out of the VM, where nothing
# needs its neighbour: each container there talks to the Pi, the internet or
# its own backend network, never to the next app. Wallos serves php-fpm on
# 9000 to anything beside it, and a compromised linkding would otherwise be
# one hop from it. host-prep.sh creates such a network with
# com.docker.network.bridge.enable_icc=false, and table inet personal drops
# the bridge's traffic to itself as well, so the rule outlives a network
# recreated by hand without the option. The internal networks keep icc on:
# each joins an app to its own database or to the job that reads it.
#
# validate.sh compares this list with the stacks, with each network Docker
# holds and with the firewall template; smoke.sh probes each by its class.
# shellcheck disable=SC2034  # read by every script that sources this file
PERSONAL_NETWORKS=(
  "personal_direct|172.29.1.0/24|172.29.1.128/25|false|pers-direct|false"
  "personal_ingress|172.29.2.0/24|172.29.2.128/25|false|pers-ingress|false"
  "personal_apps|172.29.3.0/24|172.29.3.128/25|true|pers-apps|true"
  "personal_folio|172.29.4.0/24|172.29.4.128/25|true|pers-folio|true"
  "personal_people|172.29.5.0/24|172.29.5.128/25|true|pers-people|true"
  "personal_gym|172.29.6.0/24|172.29.6.128/25|true|pers-gym|true"
)

# The fixed addresses: service | network | address. Each is below its
# network's dynamic range, set by the service's ipv4_address, and named in
# config/templates/nftables/personal.nft.tmpl, where it keys an exception no
# other container may inherit:
#   actual, linkding, wallos, ghostfolio   their single sign-on, the code
#                                          exchange with Authentik on the
#                                          Pi's 443
#   monica, monica-scheduler               their mail, SMTP submission on
#                                          465 and 587 and the DNS to find
#                                          the server
# validate.sh ties this list to the stacks and to the template both ways; an
# address the template names that no service fixes is an exception waiting
# for whichever container gets it next.
# shellcheck disable=SC2034  # read by validate.sh and smoke.sh
PERSONAL_FIXED=(
  "actual|personal_ingress|172.29.2.10"
  "linkding|personal_direct|172.29.1.11"
  "wallos|personal_direct|172.29.1.12"
  "ghostfolio|personal_direct|172.29.1.13"
  "monica|personal_ingress|172.29.2.14"
  "monica-scheduler|personal_ingress|172.29.2.15"
)

# Every Compose profile a service carries. validate.sh refuses any other name
# in COMPOSE_PROFILES, where a typo starts nothing and says nothing, and holds
# the invariants to the model with all of these on.
# shellcheck disable=SC2034  # read by validate.sh
KNOWN_PROFILES="people gym jobs"

# The profiles whose services are never started by `up`: each is a one-shot
# that scripts/household.sh and its timer run with `docker compose --profile
# jobs run --rm`. validate.sh refuses one in COMPOSE_PROFILES, where `up`
# would start the job with no subcommand and `up --wait` would fail on it
# exiting.
# shellcheck disable=SC2034  # read by validate.sh
RUN_ONLY_PROFILES="jobs"

# The databases backup.sh dumps rather than tars, and restore.sh and its
# drill load: container | engine | user | database | dump name | profile.
# A database server whose profile is on, or that has none, and that is not
# running fails the backup: its data directory is excluded from the archive,
# so the archive would hold nothing of it. Postgres trusts its own socket;
# MariaDB's password is read inside its container, from the environment
# Compose gave it, so it never reaches a command line on the host.
# shellcheck disable=SC2034  # read by backup.sh and restore.sh
PERSONAL_DATABASES=(
  "personal-ghostfolio-db|postgres|ghostfolio|ghostfolio|ghostfolio|"
  "personal-monica-db|mariadb|monica|monica|monica|people"
)

# The trees every container expects to find, owned by PUID:PGID. A bind-mount
# source that does not exist is created by Docker as root, which the
# containers then cannot write. Each database's data directory is here too:
# it is dumped, never archived, so after a restore only host-prep.sh makes it
# again, and a database running as PUID cannot initialise one root owns.
# Prints one absolute path per line, a parent before what it holds.
personal_dirs() {
  local app
  for app in actual ghostfolio-db wallos wallos/db wallos/logos monica-db opengym household household/feeds; do
    printf '%s\n' "${CONFIG_ROOT}/${app}"
  done
}

# The trees an image's own account owns rather than PUID:PGID: dir under
# CONFIG_ROOT | uid:gid. Kept apart from personal_dirs, whose owner a restore
# and host-prep.sh impose, because handing these to PUID locks their
# container out of its own state until it next starts, or for good:
#   linkding   its bootstrap, run as root, chowns its data to www-data (33)
#              at every start, and uWSGI and the task worker then write as
#              33; the image reads no PUID (bootstrap.sh at 1.47.0)
#   monica     runs as 33 from the start: its entrypoint chowns storage to
#              www-data under set -e, which fails as any other account
#              (entrypoint.sh in monica:4.1.2-apache). app/public is bound
#              read-only over public/storage, where the image's storage:link
#              symlink would point, so it must exist before the first start
# host-prep.sh creates each at 0750 with this owner, a parent before what it
# holds. A restore puts every file back with the owner it was archived with
# (tar --same-owner, and OWNERS for the SQLite snapshots), never a chown to
# PUID, then runs host-prep.sh, which puts each of these tops back.
# shellcheck disable=SC2034  # read by host-prep.sh and validate.sh
PERSONAL_IMAGE_OWNED=(
  "linkding|33:33"
  "monica|33:33"
  "monica/app|33:33"
  "monica/app/public|33:33"
)

# Whether a Compose profile is in COMPOSE_PROFILES, as Compose would read it.
# validate.sh allows the variable to be absent, which means none.
#   profile_on NAME
profile_on() {
  local profiles="${COMPOSE_PROFILES:-}"
  [[ ",${profiles// /}," == *",${1:?},"* ]]
}
