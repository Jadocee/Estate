# shellcheck shell=bash
# Shared helpers for the host-side scripts. Sourced, never executed. The
# apps VM's, less what this VM has none of: an account for containers, data
# trees, declared networks and backups.

# .env is a Compose env file, not a shell script. Sourcing it would execute
# anything it contains and expand a doubled '$$' into a process ID, so every
# script parses it literally through here, as each VM's lib.sh does.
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
    STACK_UID="${STACK_UID}" sh "${root}/scripts/render.sh"
}

# The stack runs rootless, as the account renovate in its own session, its
# units where Quadlet reads them and its environment kept apart
# (../tools/podman.sh). Its UID and GID are fixed, 2000 as the apps and
# personal VMs' accounts are by default, because the firewall polices the
# account's sockets by UID: nft refuses a name it cannot resolve, so a
# table that named it would not load before the account existed, nor parse
# anywhere else.
# shellcheck disable=SC2034  # read by ../tools/podman.sh
STACK_PROJECT=renovate STACK_ROOTLESS=1 STACK_ACCOUNT=renovate STACK_ENV_DIR=/etc/selfhost-renovate/env
STACK_UID=2000
# shellcheck source=../../tools/podman.sh
source "${ROOT}/../tools/podman.sh" 2>/dev/null || {
  echo "tools/ is not checked out beside this directory, and the stacks run through it:" >&2
  echo "  git -C ${ROOT}/.. sparse-checkout add tools" >&2
  exit 1
}

# The values render.sh writes into table inet renovate as they stand, and nft
# -c takes a range or a second address where one belongs. Their rules live
# here alone, so validate.sh, which fails each line printed, and firewall.sh
# and proxmox-firewall.sh, which refuse to render while there is one, cannot
# drift apart. Reads the environment load_env exported. Prints nothing when
# all hold. The apps VM's, less its networks.
firewall_values() {
  python3 - <<'FWPY'
import ipaddress, os, re
env, out = os.environ, []
def address(name, value, shown):
    try:
        a = ipaddress.IPv4Address(value)
    except ValueError:
        out.append(f"{shown} is not an IPv4 address")
        return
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
# the host (docs/01-proxmox.md, section 5), enforced at the VM's network
# device, where nothing the VM runs, root included, can rewrite it. The other
# VMs' file, with this VM's values: the Pi's SSH and the admin range's SSH
# and ping in. DNS to the resolvers, the Pi's 443 and its Squid, and the
# public IPv4 space, listed, out. Nothing here answers the Pi's Traefik or
# its Uptime Kuma, so the Pi is let in for SSH alone. Proxmox skips a rule it
# cannot parse, which then takes reach away and never grants it, and an
# option it cannot parse falls back to its default, policy_out's ACCEPT, so
# the rules end in a drop each way as well. IPv6 has no accept at all. Reads
# the environment load_env exported, once firewall_values passed. Prints the
# reason and fails on a value it cannot use.
proxmox_firewall() {
  python3 - <<'PVEFW'
import ipaddress, os, sys
env = os.environ
try:
    vm = ipaddress.IPv4Address(env.get("VM_RENOVATE_HOST", ""))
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
         f"IN ACCEPT -source {pi} -p tcp -dport 22 # SSH from the Pi",
         f"IN ACCEPT -source {admin} -p tcp -dport 22 # SSH from the admin range",
         f"IN ACCEPT -source {admin} -p icmp # ping from the admin range",
         f"OUT ACCEPT -dest {dns} -p udp -dport 53 # DNS",
         f"OUT ACCEPT -dest {dns} -p tcp -dport 53 # DNS",
         f"OUT ACCEPT -dest {pi} -p tcp -dport 443 # the Pi's Traefik, the control beside smoke.sh's canary on 80",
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

# The one schedule this VM keeps, in the zone renovate.json5 reads its own
# schedule in: Monday 04:47 in Sydney, in either season, inside the first six
# hours of Monday that renovate.json5 gives the week's digest refresh, so
# that each week's run proposes it. schedule.sh installs it. validate.sh
# holds it to renovate.json5's timezone and digest schedule.
# shellcheck disable=SC2034  # read by schedule.sh and validate.sh
RENOVATE_RUN_AT="Mon *-*-* 04:47:00 Australia/Sydney"

# Renovate's GitHub token as GitHub writes one: a fine-grained token, the
# kind renovate.yml's comment and docs/02-install.md ask for, or a classic
# one, which reaches every repository its account can. The letters after the
# prefix are not checked here. smoke.sh asks GitHub whether it is accepted.
# shellcheck disable=SC2034  # read by validate.sh and smoke.sh
RENOVATE_TOKEN_FORM='^(github_pat_|ghp_)[A-Za-z0-9_-]{8,}$'
