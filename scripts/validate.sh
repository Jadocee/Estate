#!/usr/bin/env bash
# Pre-flight checks. Run before every change, not just the first.
#
# Everything here has either caught a real failure or enforces an invariant
# recorded in AGENTS.md. Do not disable a check to make a change pass; change
# the check, and say why in AGENTS.md.
#
# Docker is asked to read, with one exception: where the socket proxy's image
# is already pulled, one short container runs from it, with no network and
# --rm, to hash the template the image carries.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
fail=0

pass() { printf 'OK    %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n' "$1"; fail=1; }
note() { printf 'note  %s\n' "$1"; }

# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

# Without it every check below that reads YAML is a note, and the authentik
# and monitors steps fail at their first comparison.
if ! python3 -c 'import yaml' 2>/dev/null; then
  bad "PyYAML is missing: sudo apt install python3-yaml. The checks below that read YAML cannot run, and the authentik and monitors steps fail without it"
fi

# Every secret here is in .env. The env step makes it 600, but a restore
# decrypted with a redirect, or a copy, leaves it at the umask: readable by
# every local account, for the life of the install.
envmode="$(stat -L -c %a .env 2>/dev/null)"
if [[ -z "${envmode}" ]]; then
  bad "could not read the mode of .env"
elif (( 8#${envmode} & 8#077 )); then
  bad ".env is mode ${envmode}, so other local accounts can read every secret in it: chmod 600 .env"
else
  pass ".env is readable by its owner alone (mode ${envmode})"
fi

required=(
  TZ DOMAIN ACME_EMAIL CF_DNS_API_TOKEN
  LAN_IF LAN_SUBNET PI_LAN_IP ROUTER_IP WG_SUBNET DOCKER_SUBNET ADMIN_SUBNET
  DMZ_VLAN_ID DMZ_IF DMZ_SUBNET DMZ_PI_IP DMZ_WEB_HOST DMZ_API_HOST
  PROXMOX_HOST VM_APPS_HOST VM_MEDIA_HOST
  SQUID_CACHE_MB SQUID_MAX_OBJECT_MB
  WG_HOST WG_PORT WG_ADMIN_PASSWORD
  CROWDSEC_BOUNCER_KEY CROWDSEC_FIREWALL_BOUNCER_KEY
  LOG_RETENTION_DAYS
  AUTHENTIK_TAG AUTHENTIK_SECRET_KEY PG_PASS JELLYFIN_OIDC_CLIENT_SECRET
  AUTHENTIK_BOOTSTRAP_PASSWORD UPTIME_KUMA_PASSWORD
)

# Tested against the FILE, not the environment: an exported value would
# otherwise satisfy this check while .env - the thing Compose reads - lacks it.
for var in "${required[@]}"; do
  if ! grep -qE "^[[:space:]]*${var}=." .env; then
    bad "${var} is missing or empty in .env"
  fi
done

for var in DOMAIN ACME_EMAIL CF_DNS_API_TOKEN WG_HOST WG_ADMIN_PASSWORD \
           AUTHENTIK_SECRET_KEY PG_PASS CROWDSEC_BOUNCER_KEY CROWDSEC_FIREWALL_BOUNCER_KEY \
           JELLYFIN_OIDC_CLIENT_SECRET AUTHENTIK_BOOTSTRAP_PASSWORD UPTIME_KUMA_PASSWORD; do
  case "${!var:-}" in
    *example.com*|*generate-with*|*replace-with*|*cloudflare-scoped-token*)
      bad "${var} still holds a placeholder" ;;
  esac
done

# DOMAIN is the private zone: AdGuard answers every name in it, and publicly
# it holds no address records at all. The WireGuard endpoint is the one name
# the internet must find, so a WG_HOST inside DOMAIN would need the public
# record the private zone exists not to have.
wg_host="${WG_HOST:-}"; wg_host="${wg_host,,}"; zone="${DOMAIN:-}"; zone="${zone,,}"
if [[ -n "${wg_host}" && -n "${zone}" && ( "${wg_host}" == "${zone}" || "${wg_host}" == *".${zone}" ) ]]; then
  bad "WG_HOST ${WG_HOST} is inside DOMAIN, the private zone, which publishes no records — give it a name in the public zone"
fi

if [[ -n "${CROWDSEC_BOUNCER_KEY:-}" &&
      "${CROWDSEC_BOUNCER_KEY:-}" == "${CROWDSEC_FIREWALL_BOUNCER_KEY:-}" ]]; then
  bad "CROWDSEC_BOUNCER_KEY and CROWDSEC_FIREWALL_BOUNCER_KEY must differ — one key per bouncer"
fi

# wg-easy takes the password once, on its first start, and INIT bypasses the
# login form's own length rule - so a short one creates an account that can
# never log in. The form requires 12.
if [[ -n "${WG_ADMIN_PASSWORD:-}" && ${#WG_ADMIN_PASSWORD} -lt 12 ]]; then
  bad "WG_ADMIN_PASSWORD is ${#WG_ADMIN_PASSWORD} characters; wg-easy's login requires at least 12"
fi
# Compose interpolates '$' in .env (and reads '$$' as '$'); load_env, which
# feeds wg-easy-config.sh and the check above, does not. No spelling containing
# '$' gives wg-easy and the script the same password, and the account is seeded
# only once.
if [[ "${WG_ADMIN_PASSWORD:-}" == *'$'* ]]; then
  bad "WG_ADMIN_PASSWORD contains '\$': Compose interpolates it and load_env does not, so wg-easy and wg-easy-config.sh would get different passwords"
fi
# Jellyfin's client secret crosses three parsers - Compose into the worker, the
# blueprint into Authentik, and a form-encoded token request from the plugin -
# and must match selfhost-media's copy byte for byte, so it is kept to
# characters none of them treats specially.
jfsecret="${JELLYFIN_OIDC_CLIENT_SECRET:-}"
if [[ -n "${jfsecret}" && "${jfsecret}" != generate-with* && ! "${jfsecret}" =~ ^[A-Za-z0-9._~-]{32,}$ ]]; then
  bad "JELLYFIN_OIDC_CLIENT_SECRET must be at least 32 of A-Z a-z 0-9 . _ ~ - (openssl rand -hex 32)"
fi
# Read by Authentik on a database it has not set up, where empty would leave
# its initial-setup flow open to the first visitor; the admin account it makes
# is the one that administers everything else.
akpw="${AUTHENTIK_BOOTSTRAP_PASSWORD:-}"
if [[ -n "${akpw}" && ${#akpw} -lt 16 ]]; then
  bad "AUTHENTIK_BOOTSTRAP_PASSWORD is ${#akpw} characters; akadmin administers everything, so use at least 16"
fi
if [[ "${akpw}" == *'$'* ]]; then
  bad "AUTHENTIK_BOOTSTRAP_PASSWORD contains '\$': Compose interpolates it, so akadmin's password would not be this value"
fi
# Uptime Kuma's admin password also seeds every push token. Kuma refuses one
# it rates too weak, which takes two kinds of character. Compose never passes
# it on, but reads every line of .env and warns at each command about a '$' it
# cannot interpolate.
kumapw="${UPTIME_KUMA_PASSWORD:-}"
if [[ -n "${kumapw}" && ${#kumapw} -lt 16 ]]; then
  bad "UPTIME_KUMA_PASSWORD is ${#kumapw} characters; it seeds the push tokens too, so use at least 16"
fi
kinds=0
for class in '[a-z]' '[A-Z]' '[0-9]' '[^A-Za-z0-9]'; do
  [[ "${kumapw}" =~ ${class} ]] && kinds=$((kinds + 1))
done
if [[ -n "${kumapw}" && ${kinds} -lt 2 ]]; then
  bad "UPTIME_KUMA_PASSWORD uses one kind of character, which Uptime Kuma refuses as too weak"
fi
if [[ "${kumapw}" == *'$'* ]]; then
  bad "UPTIME_KUMA_PASSWORD contains '\$': Compose reads every line of .env and warns about it at every command"
fi
# Uptime Kuma watches an optional media service only while its profile is
# here. Absent, which is how an older .env reads, none of them is watched.
if ! grep -qE '^[[:space:]]*MEDIA_PROFILES=' .env; then
  note "MEDIA_PROFILES is not in .env, so Uptime Kuma watches no optional media service: copy selfhost-media's COMPOSE_PROFILES"
fi
# The same split for AdGuard: the standby sync receives these through Compose,
# while adguard-filters.sh, standby-sync.sh and smoke.sh read them literally.
# The sync tool exits 0 on a refused login, so the mismatch would be silent.
for var in ADGUARD_USER ADGUARD_PASSWORD STANDBY_ADGUARD_USER STANDBY_ADGUARD_PASSWORD; do
  if [[ "${!var:-}" == *'$'* ]]; then
    bad "${var} contains '\$': Compose interpolates it into the standby sync and load_env does not, so the sync and the scripts would log in with different values"
  fi
done
# Compose reads more than KEY=value, and load_env reads nothing else. A quoted
# value, whitespace around it or around '=', a ' #' comment after it, a
# carriage return or an 'export' in front is one value in every container and
# another, or none at all, in every script: the password wg-easy was seeded
# with and the one wg-easy-config.sh sends, a bouncer key the LAPI registered
# and the one the host bouncer presents. Each spelling was compared with
# Compose 5.1.1. '$' is checked above, for the variables where it bites.
if command -v python3 >/dev/null; then
  envsyntax="$(python3 - .env <<'ENVPY'
import re, sys
out = []
for n, raw in enumerate(open(sys.argv[1], newline=""), 1):
    line = raw.rstrip("\n")
    if line.endswith("\r"):
        out.append("line %d ends in a carriage return (CRLF): Compose drops it, the scripts keep it" % n)
        line = line[:-1]
    if re.match(r"\s*(#|$)", line):
        continue
    m = re.match(r"(\s*)(export\s+)?([A-Za-z_][A-Za-z0-9_]*)(\s*)=(.*)$", line)
    if not m:
        out.append("line %d is not KEY=value, so the scripts skip it" % n)
        continue
    lead, export, key, gap, value = m.groups()
    skipped = [why for wrong, why in ((lead, "is indented"), (export, "starts with 'export'"),
                                      (gap, "has a space before '='")) if wrong]
    if skipped:
        out.append("%s (line %d) %s: Compose reads it, the scripts skip the line"
                   % (key, n, " and ".join(skipped)))
    elif value[:1] in ('"', "'"):
        out.append("%s (line %d) is quoted: Compose strips the quotes, the scripts keep them" % (key, n))
    elif value != value.strip():
        out.append("%s (line %d) has whitespace around its value: Compose trims it, the scripts keep it" % (key, n))
    elif " #" in value:
        out.append("%s (line %d) has ' #' in it: Compose reads the rest as a comment, the scripts as the value" % (key, n))
print("\n".join(out) if out else "CLEAN")
ENVPY
)"
  if [[ "${envsyntax}" == CLEAN ]]; then
    pass ".env is plain KEY=value throughout, so Compose and the scripts read the same values"
  else
    bad ".env has lines Compose and the scripts read differently — write each as KEY=value, unquoted:"
    printf '%s\n' "${envsyntax}" | sed 's/^/      /'
  fi
else
  note "python3 absent — .env was not checked for lines Compose and the scripts read differently"
fi

if grep -qE '^[[:space:]]*WG_PASSWORD_HASH=' .env; then
  note "WG_PASSWORD_HASH is still in .env — wg-easy 15 does not read it; WG_ADMIN_PASSWORD replaces it"
fi

if [[ -n "${LOG_REMOTE_URL:-}" && -z "${LOG_REMOTE_TOKEN:-}" ]] ||
   [[ -z "${LOG_REMOTE_URL:-}" && -n "${LOG_REMOTE_TOKEN:-}" ]]; then
  bad "LOG_REMOTE_URL and LOG_REMOTE_TOKEN must be set together or not at all"
fi

# Failover is one feature with two addresses. Half of it renders no keepalived
# and no standby rules, while the other half tells the router, the sync and
# every check that there is a standby.
FAILOVER=0
if [[ -n "${DNS_VIP:-}" && -n "${STANDBY_LAN_IP:-}" ]]; then
  FAILOVER=1
elif [[ -n "${DNS_VIP:-}" || -n "${STANDBY_LAN_IP:-}" ]]; then
  bad "DNS_VIP and STANDBY_LAN_IP must be set together or not at all — failover needs both"
else
  note "failover is off (DNS_VIP and STANDBY_LAN_IP are empty): the router advertises PI_LAN_IP, and nothing takes DNS over while AdGuard is down"
fi

# Half a pair installs no sync timer, and the standby then serves whatever it
# was set up with while the operator believes it mirrors the Pi. The sync logs
# in to both AdGuards, so the standby's pair is useless without the Pi's.
if [[ -n "${STANDBY_ADGUARD_USER:-}" && -z "${STANDBY_ADGUARD_PASSWORD:-}" ]] ||
   [[ -z "${STANDBY_ADGUARD_USER:-}" && -n "${STANDBY_ADGUARD_PASSWORD:-}" ]]; then
  bad "STANDBY_ADGUARD_USER and STANDBY_ADGUARD_PASSWORD must be set together or not at all"
elif [[ -n "${STANDBY_ADGUARD_USER:-}" && -z "${STANDBY_LAN_IP:-}" ]]; then
  bad "STANDBY_ADGUARD_* is set but STANDBY_LAN_IP is empty — the sync has no standby to push to"
elif [[ -n "${STANDBY_ADGUARD_USER:-}" ]] &&
     [[ -z "${ADGUARD_USER:-}" || -z "${ADGUARD_PASSWORD:-}" ]]; then
  bad "STANDBY_ADGUARD_* is set but ADGUARD_USER/ADGUARD_PASSWORD are not — the sync reads"
  printf '      the Pi'"'"'s own AdGuard with them, so schedule.sh installs nothing\n'
fi
# The push is plain HTTP on the LAN, so the standby's password is on the wire
# every fifteen minutes. The Pi's own must never travel with it.
if [[ -n "${STANDBY_ADGUARD_PASSWORD:-}" &&
      "${STANDBY_ADGUARD_PASSWORD}" == "${ADGUARD_PASSWORD:-}" ]]; then
  bad "STANDBY_ADGUARD_PASSWORD equals ADGUARD_PASSWORD — the standby's password crosses the"
  printf '      LAN in cleartext on every sync, so reusing it hands out the Pi'"'"'s AdGuard too\n'
fi

# Compose reads COMPOSE_PROFILES from .env, and `up -d` would then start the
# standby sync as a long-running service outside its timer and its checks.
if grep -qE '^[[:space:]]*(export[[:space:]]+)?COMPOSE_PROFILES[[:space:]]*=' .env; then
  bad "COMPOSE_PROFILES is set in .env — 'make up' would start the standby sync, which runs"
  printf '      only from gateway-standby-sync.timer through scripts/standby-sync.sh\n'
fi

if [[ ! "${LOG_RETENTION_DAYS:-}" =~ ^[0-9]+$ ]]; then
  bad "LOG_RETENTION_DAYS must be a whole number of days"
fi

# Squid evicts an object it cannot fit, so a limit at or above the cache size
# means the largest downloads are fetched every time and never stored.
if [[ "${SQUID_CACHE_MB:-}" =~ ^[0-9]+$ && "${SQUID_MAX_OBJECT_MB:-}" =~ ^[0-9]+$ ]]; then
  if (( SQUID_MAX_OBJECT_MB * 4 > SQUID_CACHE_MB )); then
    bad "SQUID_MAX_OBJECT_MB (${SQUID_MAX_OBJECT_MB}) should be at most a quarter of SQUID_CACHE_MB (${SQUID_CACHE_MB})"
  fi
else
  bad "SQUID_CACHE_MB and SQUID_MAX_OBJECT_MB must be whole numbers of megabytes"
fi

# ---------------------------------------------------------------------------
# PI_LAN_IP and ROUTER_IP are what 12-lan.network is written from. A gateway
# outside the /24 is one the kernel will not route through: SSH from the LAN
# still answers, so the change looks fine, while the Pi has lost everything
# beyond the LAN and the next image pull fails on its first lookup of the
# registry. dmz-setup.sh refuses one too; this says so before anything runs.
#
# DNS_VIP and STANDBY_LAN_IP, when failover is configured. Both are layer-2
# neighbours of every client, so a collision with a host that already exists
# is an ARP fight, not an error, and the router's DHCP pool cannot be read from
# here - docs/05-router.md excludes them from it. What can be proved is proved:
# that they are real, distinct LAN addresses outside the ranges that carry
# trust of their own.
# ---------------------------------------------------------------------------
if ! addrs="$(LAN_SUBNET="${LAN_SUBNET:-}" DNS_VIP="${DNS_VIP:-}" STANDBY_LAN_IP="${STANDBY_LAN_IP:-}" \
               PI_LAN_IP="${PI_LAN_IP:-}" ROUTER_IP="${ROUTER_IP:-}" PROXMOX_HOST="${PROXMOX_HOST:-}" \
               VM_APPS_HOST="${VM_APPS_HOST:-}" VM_MEDIA_HOST="${VM_MEDIA_HOST:-}" \
               ADMIN_SUBNET="${ADMIN_SUBNET:-}" DMZ_SUBNET="${DMZ_SUBNET:-}" \
               python3 - <<'ADDRPY'
import ipaddress, os

env = os.environ
out = []

def network(name):
    try:
        return ipaddress.ip_network(env.get(name, ""), strict=False)
    except ValueError:
        return None

lan = network("LAN_SUBNET")
if lan is None:
    out.append("FAIL LAN_SUBNET %r is not a network" % env.get("LAN_SUBNET", ""))
elif lan.version != 4 or lan.prefixlen != 24:
    # 12-lan.network gives PI_LAN_IP a /24 and keepalived adds DNS_VIP as a /24.
    # Only inside the interface's own prefix is the VIP a secondary address,
    # which is what keeps it from becoming this Pi's source address.
    out.append("FAIL LAN_SUBNET is %s, not a /24 - 12-lan.network and keepalived.conf write /24 "
               "for PI_LAN_IP and DNS_VIP, and the VIP is a secondary only inside that prefix" % lan)
    lan = None

others = ("PI_LAN_IP", "ROUTER_IP", "PROXMOX_HOST", "VM_APPS_HOST", "VM_MEDIA_HOST")
admin, dmz = network("ADMIN_SUBNET"), network("DMZ_SUBNET")

def same(a, b):
    try:
        return ipaddress.ip_address(a) == ipaddress.ip_address(b)
    except ValueError:
        return a == b

for name in ("PI_LAN_IP", "ROUTER_IP"):
    raw = env.get(name, "")
    try:
        addr = ipaddress.ip_address(raw)
    except ValueError:
        out.append("FAIL %s %r is not an address" % (name, raw))
        continue
    if addr.version != 4:
        out.append("FAIL %s is %s - IPv6 is disabled end to end (AGENTS.md 7.2)" % (name, addr))
    elif lan is not None and (addr not in lan or addr in (lan.network_address, lan.broadcast_address)):
        out.append("FAIL %s %s is not a host on LAN_SUBNET %s - 12-lan.network gives this Pi "
                   "PI_LAN_IP/24 and routes through ROUTER_IP, so both must be on that /24" % (name, addr, lan))

if env.get("PI_LAN_IP") and same(env["PI_LAN_IP"], env.get("ROUTER_IP", "")):
    out.append("FAIL PI_LAN_IP and ROUTER_IP are the same address - the Pi would be its own gateway")

for name in ("DNS_VIP", "STANDBY_LAN_IP"):
    raw = env.get(name, "")
    if not raw:
        continue
    try:
        addr = ipaddress.ip_address(raw)
    except ValueError:
        out.append("FAIL %s %r is not an address" % (name, raw))
        continue
    if addr.version != 4:
        out.append("FAIL %s is %s - IPv6 is disabled end to end (AGENTS.md 7.2)" % (name, addr))
        continue
    if lan is not None:
        if addr not in lan:
            out.append("FAIL %s %s is outside LAN_SUBNET %s - clients must reach it on the link, "
                       "with no router in the path" % (name, addr, lan))
        elif addr in (lan.network_address, lan.broadcast_address):
            out.append("FAIL %s %s is the network or broadcast address of %s" % (name, addr, lan))
    for other in others:
        if env.get(other) and same(raw, env[other]):
            out.append("FAIL %s is the same address as %s (%s) - two hosts answering ARP for one "
                       "address is an outage, not an error" % (name, other, raw))
    if admin is not None and addr in admin:
        out.append("FAIL %s %s is inside ADMIN_SUBNET %s - membership of that range is the credential "
                   "chain-admin accepts, and neither node is an administrator" % (name, addr, admin))
    if dmz is not None and addr in dmz:
        out.append("FAIL %s %s is inside DMZ_SUBNET %s" % (name, addr, dmz))

if env.get("DNS_VIP") and same(env["DNS_VIP"], env.get("STANDBY_LAN_IP", "")):
    out.append("FAIL DNS_VIP and STANDBY_LAN_IP are the same address - the standby needs its own, "
               "or it can never hand the VIP back")

print("\n".join(out))
ADDRPY
  )"; then
  addrs="FAIL the LAN address check did not run to completion - unverified, not passed"
fi
if [[ -z "${addrs//[[:space:]]/}" && ${FAILOVER} -eq 1 ]]; then
  pass "PI_LAN_IP and ROUTER_IP are hosts on LAN_SUBNET; DNS_VIP and STANDBY_LAN_IP are distinct LAN addresses outside ADMIN_SUBNET and the DMZ"
elif [[ -z "${addrs//[[:space:]]/}" ]]; then
  pass "PI_LAN_IP and ROUTER_IP are hosts on LAN_SUBNET"
else
  while IFS= read -r line; do
    [[ -n "${line}" ]] && bad "${line#FAIL }"
  done <<<"${addrs}"
fi

# ip_nonlocal_bind is what lets AdGuard publish DNS_VIP while the standby holds
# it: Docker binds every published address, and a failed bind stops the whole
# container - PI_LAN_IP:53 with it. Only this host's kernel can answer that, so
# it is asked only on the gateway itself.
if [[ ${FAILOVER} -eq 0 ]]; then
  note "ip_nonlocal_bind not checked — with failover off AdGuard publishes PI_LAN_IP alone, which is always local"
elif [[ -n "${LAN_IF:-}" && -e "/sys/class/net/${LAN_IF}" ]] && command -v ip >/dev/null &&
   [[ -n "${PI_LAN_IP:-}" && -n "$(ip -4 -o addr show to "${PI_LAN_IP}" 2>/dev/null)" ]]; then
  nonlocal="$(cat /proc/sys/net/ipv4/ip_nonlocal_bind 2>/dev/null)"
  if [[ "${nonlocal}" == 1 ]]; then
    pass "net.ipv4.ip_nonlocal_bind is 1, so AdGuard can publish DNS_VIP while the standby holds it"
  elif [[ -n "$(ip -4 -o addr show to "${DNS_VIP:-}" 2>/dev/null)" ]]; then
    note "this Pi holds DNS_VIP now, but net.ipv4.ip_nonlocal_bind is ${nonlocal:-unreadable} —"
    printf '      AdGuard will fail to start while the standby holds it; run scripts/host-prep.sh\n'
  else
    bad "net.ipv4.ip_nonlocal_bind is ${nonlocal:-unreadable} and DNS_VIP is not on this host —"
    printf '      the next start of gw-adguardhome fails to bind it and takes %s:53 down too.\n' "${PI_LAN_IP}"
    printf '      Run scripts/host-prep.sh before make up\n'
  fi
else
  note "ip_nonlocal_bind not checked — this is not the gateway (${PI_LAN_IP:-PI_LAN_IP} is not on ${LAN_IF:-LAN_IF} here)"
fi

# Compose strips a trailing ' # comment' and surrounding quotes from an
# unquoted value; load_env deliberately does not, so that secrets survive
# intact. A value where the two would disagree is rejected rather than
# silently meaning different things to the validator and to the containers.
while IFS= read -r line; do
  [[ "${line}" =~ ^[[:space:]]*(#|$) ]] && continue
  [[ "${line}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || continue
  value="${line#*=}"
  case "${value}" in
    *' #'*)  bad "${line%%=*} contains ' #': Compose would truncate it there" ;;
    '"'*'"') bad "${line%%=*} is double-quoted: Compose strips the quotes, this repo does not" ;;
    "'"*"'") bad "${line%%=*} is single-quoted: Compose strips the quotes, this repo does not" ;;
  esac
done < .env

# Compose inherits the shell environment, and load_env exported values that
# Compose would otherwise read and unescape itself. Give it a clean one.
compose() { env -i PATH="${PATH}" HOME="${HOME}" docker compose "$@"; }

if compose config >/dev/null 2>&1; then
  pass "compose configuration parses"
else
  bad "compose configuration invalid:"
  compose config 2>&1 | sed 's/^/      /' | head -n 20
fi

# ---------------------------------------------------------------------------
# Rendering. Every template is rendered to a scratch directory with the real
# values, which catches a ${VAR} that render.sh does not know about, a variable
# missing from .env, and any template that stopped producing valid output.
# ---------------------------------------------------------------------------
RENDERED="$(mktemp -d)" || { echo "FAIL  cannot create a scratch directory" >&2; exit 1; }
[[ -d "${RENDERED}" ]] || { echo "FAIL  scratch directory missing" >&2; exit 1; }
trap 'rm -rf "${RENDERED}"' EXIT

if RENDER_SRC="${ROOT}/config/templates" RENDER_OUT="${RENDERED}" \
   RENDER_TREES="traefik squid vector crowdsec nftables network bouncer keepalived uptime-kuma" \
   sh "${ROOT}/scripts/render.sh" >/dev/null 2>"${RENDERED}/.err"; then
  pass "every template renders with no unsubstituted variables"
else
  bad "template rendering failed:"
  sed 's/^/      /' "${RENDERED}/.err"
fi

# Both failover templates open with `# requires: DNS_VIP STANDBY_LAN_IP`, so
# they render together or not at all. One rendered with failover off has lost
# that line and would load with its addresses blank.
failover_renders=""
for f in nftables/standby.nft keepalived/keepalived.conf; do
  if [[ ${FAILOVER} -eq 1 && ! -f "${RENDERED}/${f}" ]]; then
    bad "${f} did not render although failover is configured"
  elif [[ ${FAILOVER} -eq 0 && -f "${RENDERED}/${f}" ]]; then
    bad "${f} rendered although failover is off — its template has lost its '# requires:' line"
  else
    failover_renders+="${f} "
  fi
done
if [[ "${failover_renders}" == "nftables/standby.nft keepalived/keepalived.conf " ]]; then
  pass "the standby's firewall rules and keepalived.conf render $( ((FAILOVER)) && echo "with failover on" || echo "only when failover is on, so neither exists now")"
fi

# config-render passes an explicit subset of variables. Rendering the
# container-side trees with exactly that subset means a template that starts
# using a new variable fails here, rather than silently blanking it in
# production — an empty ipAllowList or ACL is not a visible failure.
if command -v python3 >/dev/null; then
  mapfile -t render_env < <(
    compose config --format json 2>/dev/null |
    python3 -c '
import json, sys
try:
    doc = json.load(sys.stdin)
except ValueError:
    sys.exit(0)
env = doc.get("services", {}).get("config-render", {}).get("environment", {}) or {}
for k, v in env.items():
    print("%s=%s" % (k, "" if v is None else v))
'
  )
  if [[ ${#render_env[@]} -eq 0 ]]; then
    bad "could not read config-render's environment from 'docker compose config' —"
    printf '      invariant 4 is unverified; do not treat this run as a pass\n'
  fi
  if [[ ${#render_env[@]} -gt 0 ]]; then
    # Exported in a subshell emptied of every other variable, not handed to
    # env(1): an argument list is readable in /proc by every local account, and
    # this one carries CROWDSEC_BOUNCER_KEY and LOG_REMOTE_TOKEN.
    if (
         render_env+=(RENDER_SRC="${ROOT}/config/templates" RENDER_OUT="${RENDERED}/scoped")
         render_sh="${ROOT}/scripts/render.sh"
         while IFS= read -r v; do
           [[ "${v}" == PATH ]] || unset "${v}" 2>/dev/null
         done < <(compgen -e)
         export "${render_env[@]}"
         exec sh "${render_sh}"
       ) >/dev/null 2>"${RENDERED}/.scoped-err"; then
      pass "config-render passes every variable its templates use"
    else
      bad "config-render is missing a variable used by a container-side template:"
      sed 's/^/      /' "${RENDERED}/.scoped-err"
    fi
  fi
else
  note "python3 absent — skipping the config-render variable coverage check"
fi

# CrowdSec's two loopback and whitelist facts (AGENTS.md §5). The host bouncer
# runs as root and enforces whatever answers at its api_url, so the LAPI must be
# published there, on loopback alone and below 1024, where no local account but
# root can take the port while CrowdSec is down. And the DMZ must stay bannable:
# neither the rendered whitelist nor the image's crowdsecurity/whitelists, which
# spares every RFC 1918 address, may cover DMZ_SUBNET.
if command -v python3 >/dev/null; then
  crowdsec_problems="$(
    compose config --format json 2>/dev/null |
    DMZ_SUBNET="${DMZ_SUBNET:-}" python3 -c '
import ipaddress, json, os, re, sys
rendered, tmpl = sys.argv[1], sys.argv[2]
try:
    svc = json.load(sys.stdin)["services"]["crowdsec"]
except (ValueError, KeyError):
    sys.exit(print("UNREADABLE"))
problems = []
m = re.search(r"^api_url: http://127\.0\.0\.1:(\d+)/$", open(tmpl).read(), re.M)
api_port = int(m.group(1)) if m else None
lapi = [p for p in svc.get("ports") or [] if str(p.get("target")) == "8080"]
loop = [p for p in lapi if p.get("host_ip") == "127.0.0.1"]
if api_port is None:
    problems.append("the bouncer template names no api_url on 127.0.0.1")
elif api_port >= 1024:
    problems.append("the bouncer looks for the LAPI on 127.0.0.1:%d, a port any local account may take while CrowdSec is down" % api_port)
if len(loop) != 1 or str(loop[0].get("published")) != str(api_port):
    problems.append("stacks/security.yaml publishes the LAPI on %s, not on 127.0.0.1:%s where the bouncer looks"
                    % (", ".join("%s:%s" % (p.get("host_ip") or "0.0.0.0", p.get("published")) for p in loop) or "no loopback port", api_port))
for p in lapi:
    if p.get("host_ip") != "127.0.0.1":
        problems.append("stacks/security.yaml publishes the LAPI on %s:%s - anyone who reaches it may add and delete decisions"
                        % (p.get("host_ip") or "every address", p.get("published")))
if "crowdsecurity/whitelists" not in ((svc.get("environment") or {}).get("DISABLE_PARSERS") or "").split():
    problems.append("crowdsec does not disable crowdsecurity/whitelists, which spares every RFC 1918 source, the DMZ included")
try:
    dmz = ipaddress.ip_network(os.environ["DMZ_SUBNET"], strict=False)
    text = open(os.path.join(rendered, "crowdsec", "whitelists.yaml")).read()
except (OSError, ValueError) as exc:
    problems.append("could not compare the CrowdSec whitelist with DMZ_SUBNET: %s" % exc)
else:
    for entry in re.findall(r"^\s*-\s*\"?([0-9a-fA-F.:/]+)\"?\s*$", text, re.M):
        try:
            if ipaddress.ip_network(entry, strict=False).overlaps(dmz):
                problems.append("the CrowdSec whitelist entry %s covers DMZ_SUBNET, so no DMZ host can be banned" % entry)
        except ValueError:
            problems.append("the CrowdSec whitelist entry %r is not an address range" % entry)
print("\n".join(problems) or "CLEAN")
' "${RENDERED}" "${ROOT}/config/templates/bouncer/firewall-bouncer.yaml.tmpl"
  )"
  case "${crowdsec_problems}" in
    CLEAN) pass "the LAPI is published on loopback alone, below 1024, where the bouncer looks, and the DMZ can earn a CrowdSec decision" ;;
    UNREADABLE|"") bad "could not read crowdsec from 'docker compose config' — the LAPI's port and the DMZ's CrowdSec standing are unverified" ;;
    *) while IFS= read -r line; do bad "${line}"; done <<<"${crowdsec_problems}" ;;
  esac
else
  note "python3 absent — skipping the LAPI port and CrowdSec whitelist checks"
fi

# Dozzle's setup wizard may write any setting not fixed by environment, without
# a login, for 15 minutes after every start - and /data is a tmpfs, so every
# start is a fresh install. Each of these four restates a default, which is
# exactly why one gets deleted in a tidy-up; the lock is the point.
if command -v python3 >/dev/null; then
  dozzle_unlocked="$(
    compose config --format json 2>/dev/null |
    python3 -c '
import json, sys
try:
    env = json.load(sys.stdin)["services"]["dozzle"].get("environment") or {}
except (ValueError, KeyError):
    print("UNREADABLE")
    sys.exit(0)
want = ("DOZZLE_AUTH_PROVIDER", "DOZZLE_ENABLE_ACTIONS", "DOZZLE_ENABLE_SHELL", "DOZZLE_AUTO_UPDATE")
print(" ".join(k for k in want if k not in env) or "CLEAN")
' 2>&1
  )"
  if [[ "${dozzle_unlocked}" == CLEAN ]]; then
    pass "Dozzle's setup wizard has every setting locked by environment"
  elif [[ "${dozzle_unlocked}" == UNREADABLE ]]; then
    bad "could not read the dozzle service from 'docker compose config' — its setup locks are unverified"
  elif [[ "${dozzle_unlocked}" =~ ^DOZZLE_[A-Z_]+( DOZZLE_[A-Z_]+)*$ ]]; then
    bad "Dozzle's setup wizard can write, unauthenticated, what these would lock: ${dozzle_unlocked}"
  else
    bad "the Dozzle setup-lock check itself failed:"
    printf '%s\n' "${dozzle_unlocked}" | sed 's/^/      /'
  fi
else
  note "python3 absent — Dozzle's setup locks were not checked"
fi

# CONTAINERS=1 on the socket proxy also serves archive, export and attach/ws:
# any file in any container, volumes included, and a stdin into one. The
# mounted template refuses every container path but the list, json, logs and
# stats, and is otherwise upstream's own, byte for byte, at the pinned tag. A
# bump copies haproxy.cfg from the new tag, puts the marked block back, and
# records both values here.
SOCKET_PROXY_TAG=v0.5.0
SOCKET_PROXY_TEMPLATE_SHA256=2de85de4cac6c8ae93de8be68d69b655533a77e1f5170b625e0eed4b126e8b4d
if command -v python3 >/dev/null; then
  compose config --format json >"${RENDERED}/socket-proxy.json" 2>/dev/null
  proxycheck="$(python3 - "${RENDERED}/socket-proxy.json" config/static/socket-proxy/haproxy.cfg.template \
                "${ROOT}" "${SOCKET_PROXY_TAG}" "${SOCKET_PROXY_TEMPLATE_SHA256}" 2>&1 <<'PROXYPY'
import hashlib, json, os, re, sys

compose, template, root, want_tag, want_sum = sys.argv[1:6]
try:
    svc = json.load(open(compose))["services"]["docker-socket-proxy"]
except (OSError, ValueError, KeyError):
    sys.exit(print("UNREADABLE"))
image = svc.get("image") or ""
print("image " + image)
problems = []
if image.rpartition(":")[2] != want_tag:
    problems.append("the stack pins %s, but the template was taken from %s: copy that tag's haproxy.cfg, "
                    "put the marked block back, and record the tag and its hash in validate.sh" % (image, want_tag))
target = "/usr/local/etc/haproxy/haproxy.cfg.template"
mounts = [v for v in svc.get("volumes") or [] if v.get("target") == target]
# Compose runs without PWD, so it resolves a symlinked checkout to its real
# path: compare where the two lead, not how they are spelt.
source = os.path.realpath(os.path.join(root, template))
if not mounts:
    problems.append("docker-socket-proxy does not mount %s at %s, so the image's own template runs and "
                    "CONTAINERS=1 serves every container's files" % (template, target))
elif os.path.realpath(mounts[0].get("source") or "") != source or not mounts[0].get("read_only"):
    problems.append("%s is mounted from %s (read-only: %s), not from this checkout's %s, read-only"
                    % (target, mounts[0].get("source"), bool(mounts[0].get("read_only")), template))
try:
    lines = open(template).read().splitlines(keepends=True)
except OSError as exc:
    sys.exit(print("\n".join(problems + ["cannot read %s: %s" % (template, exc)])))
begins = [i for i, l in enumerate(lines) if l.strip().startswith("# BEGIN selfhost-gateway")]
ends = [i for i, l in enumerate(lines) if l.strip() == "# END selfhost-gateway"]
if len(begins) != 1 or len(ends) != 1 or ends[0] < begins[0]:
    problems.append("%s must hold one '# BEGIN selfhost-gateway' ... '# END selfhost-gateway' block; "
                    "it holds %d BEGIN and %d END" % (template, len(begins), len(ends)))
else:
    b, e = begins[0], ends[0]
    got = hashlib.sha256("".join(lines[:b] + lines[e + 1:]).encode()).hexdigest()
    if got != want_sum:
        problems.append("outside its marked block %s is no longer upstream's %s haproxy.cfg (sha256 %s, want %s)"
                        % (template, want_tag, got, want_sum))
    allows = [i for i, l in enumerate(lines) if re.match(r"\s*http-request\s+allow\b", l)]
    if allows and allows[0] < b:
        problems.append("the marked block sits below an http-request allow, which HAProxy applies first")
    rules = [l for l in lines[b:e + 1] if re.match(r"\s*http-request\b", l)]
    rule = re.fullmatch(r"\s*http-request deny if \{ path,url_dec -m reg -i (\S+) \} "
                        r"!\{ path,url_dec -m reg -i (\S+) \}\s*", rules[0]) if len(rules) == 1 else None
    if not rule:
        problems.append("the marked block does not hold the single 'http-request deny if { ... } !{ ... }' "
                        "rule this check reads, so what it refuses is unverified")
    else:
        # HAProxy's -m reg searches unanchored, and -i ignores case.
        scope, keep = (re.compile(x, re.I) for x in rule.groups())
        cid = "0123456789ab" * 5 + "cdef"
        must_refuse = ["/containers/gw-wg-easy/archive", "/v1.47/containers/gw-wg-easy/archive",
                       "/containers/%s/export" % cid, "/containers/gw-wg-easy/changes",
                       "/containers/gw-wg-easy/top", "/containers/gw-wg-easy/attach/ws",
                       "/CONTAINERS/gw-wg-easy/ARCHIVE", "/containers/gw-wg-easy/json/../archive",
                       "/containers/gw-wg-easy/logs/x", "/containers/gw-wg-easy"]
        must_pass = ["/containers/json", "/v1.55/containers/json", "/containers/gw-traefik/json",
                     "/v1.54/containers/%s/json" % cid, "/containers/gw-traefik/logs",
                     "/v1.55/containers/gw-traefik/stats", "/_ping", "/version", "/v1.55/info",
                     "/events", "/networks"]
        refused = lambda p: bool(scope.search(p)) and not keep.search(p)
        let_through = [p for p in must_refuse if not refused(p)]
        broken = [p for p in must_pass if refused(p)]
        if let_through:
            problems.append("the marked rule lets through: %s" % " ".join(let_through))
        if broken:
            problems.append("the marked rule refuses what Traefik, Dozzle or Vector call: %s" % " ".join(broken))
print("\n".join(problems) if problems else "CLEAN")
PROXYPY
  )"
  proxy_image="$(sed -n 's/^image //p' <<<"${proxycheck}")"
  proxycheck="$(sed '/^image /d' <<<"${proxycheck}")"
  if [[ "${proxycheck}" == CLEAN ]]; then
    pass "the socket proxy runs upstream's ${SOCKET_PROXY_TAG} template with only the container list, json, logs and stats left under /containers"
  elif [[ "${proxycheck}" == UNREADABLE ]]; then
    bad "could not read docker-socket-proxy from 'docker compose config' — what CONTAINERS=1 serves is unverified"
  else
    bad "the socket proxy's template does not confine CONTAINERS=1, or the check itself failed:"
    printf '%s\n' "${proxycheck}" | sed 's/^/      /'
  fi
  # The recorded hash is only as good as the copy it was taken from; where the
  # image is at hand, ask it. Not pulled is said, not passed.
  if [[ -z "${proxy_image}" ]]; then
    :
  elif ! timeout 20 docker image inspect "${proxy_image}" </dev/null >/dev/null 2>&1; then
    note "the socket proxy's template was not compared with ${proxy_image} itself: not pulled here, or Docker is unreachable"
  elif image_sum="$(timeout 60 docker run --rm --pull never --network none --entrypoint sha256sum \
                      "${proxy_image}" /usr/local/etc/haproxy/haproxy.cfg.template </dev/null 2>/dev/null)" &&
       [[ "${image_sum%% *}" =~ ^[0-9a-f]{64}$ ]]; then
    if [[ "${image_sum%% *}" == "${SOCKET_PROXY_TEMPLATE_SHA256}" ]]; then
      pass "${proxy_image} carries the template the mounted copy was taken from"
    else
      bad "${proxy_image} carries a template with sha256 ${image_sum%% *}, not the ${SOCKET_PROXY_TEMPLATE_SHA256} recorded here:"
      printf '      the tag was re-published or the copy taken elsewhere; copy it from the image again\n'
    fi
  else
    note "could not read the template out of ${proxy_image}, so it was not compared with the mounted copy"
  fi
else
  note "python3 absent — what the socket proxy serves under /containers was not checked"
fi

# wg-easy 15 is configured once, from INIT_*, and several ways of getting that
# wrong fail silently or worse - each of these was observed against 15.4.0: an
# incomplete group 1 leaves the setup wizard open, and an anonymous request to
# it created the administrator; INIT_IPV4_CIDR without its IPv6 pair was
# ignored and 10.8.0.0/24 kept; PASSWORD_HASH stops the container at start;
# and the booleans count only as the exact string "true".
if command -v python3 >/dev/null; then
  wgeasy="$(
    compose config --format json 2>/dev/null |
    WG_SUBNET="${WG_SUBNET:-}" python3 -c '
import json, os, re, sys
try:
    svc = json.load(sys.stdin)["services"]["wg-easy"]
except (ValueError, KeyError):
    print("UNREADABLE")
    sys.exit(0)
env = svc.get("environment") or {}
problems = []
for key in ("PASSWORD", "PASSWORD_HASH"):
    if key in env:
        problems.append("%s is set - wg-easy 15 refuses to start with it" % key)
if env.get("DISABLE_IPV6") != "true":
    problems.append("DISABLE_IPV6 is not the string true - peers would get IPv6 and a v6 masquerade")
if env.get("INSECURE") == "true":
    problems.append("INSECURE is true - the session cookie on vpn.DOMAIN loses its Secure flag")
if env.get("INIT_ENABLED") != "true":
    problems.append("INIT_ENABLED is not the string true - the first start would open the setup wizard")
missing = [k for k in ("INIT_USERNAME", "INIT_PASSWORD", "INIT_HOST", "INIT_PORT") if not env.get(k)]
if missing:
    problems.append("%s empty - setup is never marked done and the wizard stays open" % ", ".join(missing))
if bool(env.get("INIT_IPV4_CIDR")) != bool(env.get("INIT_IPV6_CIDR")):
    problems.append("INIT_IPV4_CIDR and INIT_IPV6_CIDR must be set together, or neither is applied")
if env.get("INIT_IPV4_CIDR") and env.get("INIT_IPV4_CIDR") != os.environ["WG_SUBNET"]:
    problems.append("INIT_IPV4_CIDR is not WG_SUBNET - lan-only, CrowdSec and the firewall would not match the tunnel")
tag = (svc.get("image") or "").rpartition(":")[2]
if not re.fullmatch(r"\d+\.\d+\.\d+", tag):
    problems.append("image tag %r is not an exact x.y.z - the options here were verified against one release" % tag)
print("\n".join(problems) if problems else "CLEAN")
' 2>&1
  )"
  # CLEAN is printed only when the check ran to the end, so a crash in it - a
  # syntax error, a changed schema - reads as a failure, never as a pass.
  if [[ "${wgeasy}" == CLEAN ]]; then
    pass "wg-easy seeds a complete, IPv4-only configuration on its first start"
  elif [[ "${wgeasy}" == UNREADABLE ]]; then
    bad "could not read the wg-easy service from 'docker compose config' — its first-start settings are unverified"
  else
    bad "wg-easy's first start would go wrong, or the check itself failed:"
    printf '%s\n' "${wgeasy}" | sed 's/^/      /'
  fi
else
  note "python3 absent — wg-easy's first-start settings were not checked"
fi

# A port entry with no host address publishes on every address the Pi has, wg0
# and the DMZ's included, and Compose renders an empty `${DNS_VIP:-}:53:53/udp`
# exactly that way - so a missing value would widen DNS silently rather than
# fail. Unbound is AdGuard's upstream by address, the same address on both
# hosts, because AdGuard resolves an upstream NAME through its public bootstrap
# servers and never through Docker's DNS; keepalived probes it there too.
# AdGuard's work volume is mounted nocopy, or the 0700 it asks for is lost. And
# its setup wizard suggests the admin port Traefik routes to, since the wizard's
# own default, 80, leaves dns.DOMAIN answering 502 and the container unhealthy.
if command -v python3 >/dev/null; then
  compose config --format json >"${RENDERED}/.compose.json" 2>/dev/null
  dnsnet="$(python3 - "${RENDERED}/.compose.json" 2>&1 <<'DNSNETPY'
import ipaddress, json, os, re, sys

UNBOUND = "172.28.1.53"
try:
    services = json.load(open(sys.argv[1]))["services"]
    agh, unbound = services["adguardhome"], services["unbound"]
except (OSError, ValueError, KeyError):
    print("UNREADABLE")
    sys.exit(0)
problems = []
ports = agh.get("ports") or []
if not ports:
    problems.append("adguardhome publishes no ports at all")
for p in ports:
    if (p.get("host_ip") or "") in ("", "0.0.0.0", "::"):
        problems.append("adguardhome publishes %s/%s on every host address - each entry must name "
                        "PI_LAN_IP or DNS_VIP" % (p.get("published"), p.get("protocol")))
# With failover off the DNS_VIP entries fall back to PI_LAN_IP, and only
# Compose's merging of identical entries (compose-go v2.0.0 and later) stops
# Docker being asked to bind the same address twice.
seen = [(p.get("host_ip"), str(p.get("published")), p.get("protocol") or "tcp") for p in ports]
want = {(ip, "53", proto) for ip in {os.environ.get("PI_LAN_IP", ""), os.environ.get("DNS_VIP", "")} - {""}
        for proto in ("udp", "tcp")}
if len(seen) != len(set(seen)):
    problems.append("adguardhome publishes the same address twice: %s - this Compose does not merge "
                    "identical entries, so install a current docker-compose-plugin" % sorted(seen))
elif set(seen) != want:
    problems.append("adguardhome publishes %s, not port 53 over UDP and TCP on exactly %s"
                    % (sorted(seen), " and ".join(sorted({w[0] for w in want}))))
work = [v for v in agh.get("volumes") or [] if v.get("target") == "/opt/adguardhome/work"]
if not work or not (work[0].get("volume") or {}).get("nocopy"):
    problems.append("adguardhome mounts /opt/adguardhome/work without nocopy - on a fresh volume Docker "
                    "copies the image's 0755 directory over the 0700 host-prep.sh sets, and AdGuard warns "
                    "about it at every start")
web = str((agh.get("environment") or {}).get("ADGUARD_HOME_DEFAULT_WEB_PORT") or "")
routed = str((agh.get("labels") or {}).get("traefik.http.services.adguard.loadbalancer.server.port") or "")
if not web or web != routed:
    problems.append("adguardhome's setup wizard suggests admin port %s while Traefik routes to %s - "
                    "accepting the suggestion leaves dns.DOMAIN answering 502 and the container unhealthy"
                    % (web or "80 (ADGUARD_HOME_DEFAULT_WEB_PORT is unset)", routed or "no port"))
got = ((unbound.get("networks") or {}).get("dns") or {}).get("ipv4_address")
if got != UNBOUND:
    problems.append("unbound's address on gw_dns is %r, not %s - AdGuard's upstream (%s:53), the "
                    "standby's and keepalived's probe all name that address" % (got, UNBOUND, UNBOUND))
m = re.search(r'"gw_dns\|([^|]+)\|', open("scripts/host-prep.sh").read())
try:
    subnet = ipaddress.ip_network(m.group(1)) if m else None
except ValueError:
    subnet = None
if subnet is None:
    problems.append("could not read gw_dns's subnet from host-prep.sh's NETWORKS")
elif ipaddress.ip_address(UNBOUND) not in subnet:
    problems.append("%s is outside gw_dns (%s in host-prep.sh), so Docker cannot assign it" % (UNBOUND, subnet))
print("\n".join(problems) if problems else "CLEAN")
DNSNETPY
)"
  if [[ "${dnsnet}" == CLEAN ]]; then
    pass "AdGuard publishes 53 on PI_LAN_IP$( ((FAILOVER)) && printf ' and DNS_VIP') alone, its work volume keeps 0700, its wizard suggests the port Traefik routes to, and Unbound sits at 172.28.1.53 on gw_dns"
  elif [[ "${dnsnet}" == UNREADABLE ]]; then
    bad "could not read adguardhome and unbound from 'docker compose config' — their addresses are unverified"
  else
    bad "AdGuard's or Unbound's Compose settings are wrong, or the check failed:"
    printf '%s\n' "${dnsnet}" | sed 's/^/      /'
  fi
else
  note "python3 absent — AdGuard's published addresses and Unbound's address were not checked"
fi

# adguardhome-sync v0.9.3 exits 0 whatever happens and, at its defaults, never
# exits at all; its feature switches count only as the literal string, and any
# per-replica switch turns every feature back on for that replica, blocklists
# included. The profiled service is invisible to a plain `compose config`, so it
# is read with its profile. Each rule below is a way the sync goes wrong quietly.
if command -v python3 >/dev/null; then
  compose --profile standby-sync config --format json >"${RENDERED}/.compose-sync.json" 2>/dev/null
  syncsvc="$(python3 - "${RENDERED}/.compose-sync.json" 2>&1 <<'SYNCPY'
import json, re, sys

try:
    svc = json.load(open(sys.argv[1]))["services"]["adguardhome-sync"]
except (OSError, ValueError, KeyError):
    print("UNREADABLE")
    sys.exit(0)
env = svc.get("environment") or {}
problems = []

image = svc.get("image") or ""
if not re.fullmatch(r"ghcr\.io/bakito/adguardhome-sync:v\d+\.\d+\.\d+", image):
    problems.append("image %r is not ghcr.io/bakito/adguardhome-sync:vX.Y.Z - its behaviour was verified "
                    "against one release" % image)
if svc.get("profiles") != ["standby-sync"]:
    problems.append("profiles is %r, not ['standby-sync'] - make up would start it" % svc.get("profiles"))
if env.get("API_PORT") != "0":
    problems.append("API_PORT is %r, not \"0\" - the tool then serves on 8080 and never exits, so every "
                    "run hits the unit's timeout" % env.get("API_PORT"))
if "CRON" in env:
    problems.append("CRON is set - the tool would schedule itself instead of syncing once and exiting")
if env.get("RUN_ON_START") != "true":
    problems.append("RUN_ON_START is %r, not \"true\" - with API_PORT 0 and no CRON the run does nothing "
                    "and exits 0" % env.get("RUN_ON_START"))
if env.get("LOG_FORMAT") != "json":
    problems.append("LOG_FORMAT is %r, not json - standby-sync.sh judges the run from JSON log lines"
                    % env.get("LOG_FORMAT"))
switches = {
    "FEATURES_FILTERS_BLACKLIST": "the Pi's blocklists would be pushed to a 512 MB standby",
    "FEATURES_QUERY_LOG_CONFIG": "the standby owns its query log",
    "FEATURES_STATS_CONFIG": "the standby owns its statistics",
    "FEATURES_DHCP_SERVER_CONFIG": "neither AdGuard serves DHCP",
    "FEATURES_DHCP_STATIC_LEASES": "neither AdGuard serves DHCP",
    "FEATURES_TLS_CONFIG": "the Pi's TLS settings do not belong on the standby",
}
for key, why in switches.items():
    if env.get(key) != "false":
        problems.append("%s is %r, not \"false\" - %s" % (key, env.get(key), why))
for key in sorted(env):
    if re.match(r"REPLICA[0-9]*_FEATURES_", key) or "FEATURES_FILTERS_FEATURES_" in key:
        problems.append("%s is set - a per-replica switch turns every feature back on for that "
                        "replica, and the README's doubled names are never read" % key)
if "PRINT_CONFIG_ONLY" in env or str(env.get("LOG_LEVEL", "")).lower() == "debug":
    problems.append("PRINT_CONFIG_ONLY or LOG_LEVEL=debug is set - both write the passwords to the journal")
if svc.get("depends_on"):
    problems.append("depends_on is set - compose run would start, and could recreate, gw-adguardhome")
if svc.get("ports"):
    problems.append("ports are published - the run needs none")
nets = sorted((svc.get("networks") or {}).keys())
if nets != ["dns"]:
    problems.append("networks are %s, not [dns] - gateway.nft lets only gw-dns reach the standby's "
                    "admin port" % nets)
print("\n".join(problems) if problems else "CLEAN")
SYNCPY
)"
  if [[ "${syncsvc}" == CLEAN ]]; then
    pass "the standby sync runs once, exits, and leaves blocklists, query log and stats to the standby"
  elif [[ "${syncsvc}" == UNREADABLE ]]; then
    bad "could not read the adguardhome-sync service from 'docker compose --profile standby-sync config' — its settings are unverified"
  else
    bad "the standby sync is misconfigured, or the check itself failed:"
    printf '%s\n' "${syncsvc}" | sed 's/^/      /'
  fi
else
  note "python3 absent — the standby sync's settings were not checked"
fi

# Traefik ignores a dynamic file it cannot parse and logs it once, so a YAML
# mistake reads as "the route disappeared" hours later.
if python3 -c 'import yaml' 2>/dev/null; then
  if find "${RENDERED}" -name '*.yaml' -not -path '*/scoped/*' -print0 |
     xargs -0 -r python3 -c '
import sys, yaml
bad = 0
for path in sys.argv[1:]:
    try:
        list(yaml.safe_load_all(open(path)))
    except yaml.YAMLError as exc:
        print("      %s: %s" % (path.rsplit("/", 2)[-1], str(exc).splitlines()[0]))
        bad = 1
sys.exit(bad)
'; then
    pass "every rendered YAML file parses"
  else
    bad "a rendered configuration file is not valid YAML"
  fi
else
  note "PyYAML absent — skipping the rendered YAML syntax check"
fi

# ForwardAuth overwrites only the dashed form of X-authentik-*; at Traefik's
# default a client's X_authentik_username reaches the backend beside it, and a
# WSGI, PHP or CGI backend reads both as the same variable. Removing the option
# "because it only silences a warning" reopens that, so every entry point must
# carry delete or reject. CLEAN only when the check ran to the end.
if python3 -c 'import yaml' 2>/dev/null; then
  aliasing="$(python3 - "${RENDERED}/traefik/traefik.yaml" 2>&1 <<'ALIASPY'
import sys, yaml
try:
    eps = (yaml.safe_load(open(sys.argv[1])) or {}).get("entryPoints") or {}
except (OSError, yaml.YAMLError) as exc:
    sys.exit(f"could not read the rendered traefik.yaml: {exc}")
if not eps:
    sys.exit("the rendered traefik.yaml declares no entry points")
open_eps = [name for name, ep in eps.items()
            if ((ep or {}).get("http") or {}).get("aliasHeadersStrategy") not in ("delete", "reject")]
print(" ".join(open_eps) if open_eps else "CLEAN")
ALIASPY
)"
  if [[ "${aliasing}" == CLEAN ]]; then
    pass "every Traefik entry point strips header names that alias X-authentik-*"
  elif [[ "${aliasing}" =~ ^[A-Za-z0-9_-]+( [A-Za-z0-9_-]+)*$ ]]; then
    bad "entry points forwarding aliased header names (aliasHeadersStrategy not delete or reject): ${aliasing}"
  else
    bad "the Traefik aliasHeadersStrategy check itself failed:"
    printf '%s\n' "${aliasing}" | sed 's/^/      /'
  fi
else
  note "PyYAML absent — Traefik's aliasHeadersStrategy was not checked"
fi

# What dmz-setup.sh loads: gateway.nft, then standby.nft into the chains it
# declares empty, when failover is configured. Checked as that one file.
NFT_LOADED="${RENDERED}/nftables/.loaded.nft"
if [[ -f "${RENDERED}/nftables/gateway.nft" ]]; then
  cat "${RENDERED}/nftables/gateway.nft" >"${NFT_LOADED}"
  if [[ -f "${RENDERED}/nftables/standby.nft" ]]; then
    cat "${RENDERED}/nftables/standby.nft" >>"${NFT_LOADED}"
  fi
fi

# `nft -c` opens a netlink socket, so it needs root even to parse. setup.sh
# runs this script as the checkout owner, so treating "could not check" as
# "invalid" failed the documented install on a permission error. Three
# outcomes, not two - and "not checked" must never masquerade as "checked".
if command -v nft >/dev/null; then
  nft_out=""
  if [[ $EUID -eq 0 ]]; then
    nft_out="$(nft -c -f "${NFT_LOADED}" 2>&1)"; nft_rc=$?
  elif sudo -n true 2>/dev/null; then
    nft_out="$(sudo -n nft -c -f "${NFT_LOADED}" 2>&1)"; nft_rc=$?
  else
    nft_rc=200
  fi
  case "${nft_rc}" in
    0)   pass "nftables ruleset parses" ;;
    200) note "nftables syntax NOT checked — nft -c needs root and passwordless sudo is unavailable; run 'sudo ./scripts/validate.sh' to include it" ;;
    *)   bad "nftables ruleset invalid:"; printf '%s\n' "${nft_out}" | sed 's/^/      /' ;;
  esac
else
  note "nft absent — skipping the firewall syntax check"
fi

# keepalived -t resolves the interface and runs the script-security checks, so
# its answer is about the machine it runs on: without this host's LAN_IF and the
# installed probe script it would fail for reasons that say nothing about the
# file. failover-setup.sh runs it again on the staged copy before installing.
# It never writes the handover file in test mode, so a handover in progress is
# safe from a `make up`. It runs in a PID namespace of its own for the reason
# failover-setup.sh gives: before 2.2.8 the test kills itself otherwise.
KA_CONF="${RENDERED}/keepalived/keepalived.conf"
if [[ ${FAILOVER} -eq 0 || ! -f "${KA_CONF}" ]]; then
  :  # nothing to test; the render check above has said which
elif ! command -v keepalived >/dev/null; then
  note "keepalived.conf NOT checked — keepalived is not installed here (make failover installs it)"
elif [[ ! -e "/sys/class/net/${LAN_IF}" || ! -f /etc/keepalived/dns-health.sh ]]; then
  note "keepalived.conf NOT checked — keepalived -t needs ${LAN_IF} and /etc/keepalived/dns-health.sh on this host"
else
  ka_out=""
  if [[ $EUID -eq 0 ]]; then
    ka_out="$(unshare --pid --fork keepalived --config-test -f "${KA_CONF}" 2>&1)"; ka_rc=$?
  elif sudo -n true 2>/dev/null; then
    ka_out="$(sudo -n unshare --pid --fork keepalived --config-test -f "${KA_CONF}" 2>&1)"; ka_rc=$?
  else
    ka_rc=200
  fi
  case "${ka_rc}" in
    0)   pass "keepalived accepts the rendered keepalived.conf, interface and script security included" ;;
    200) note "keepalived.conf NOT checked — its script-security test needs root and passwordless sudo is unavailable" ;;
    *)   bad "keepalived rejects the rendered keepalived.conf (exit ${ka_rc}):"
         printf '%s\n' "${ka_out}" | sed 's/^/      /' | head -n 20 ;;
  esac
fi

# ---------------------------------------------------------------------------
# Published container ports are DNAT'd before the routing decision, so they are
# filtered in `forward`. Granting them in `input` instead reads as correct and
# enforces nothing - which is exactly how the DMZ lost its DNS and Traefik
# access while appearing to have it. Assert the grants are where they work.
# ---------------------------------------------------------------------------
if [[ -f "${RENDERED}/nftables/gateway.nft" ]]; then
  fwd="$(sed -n '/chain forward/,/^  }/p' "${RENDERED}/nftables/gateway.nft")"
  dmz_fwd=0
  grep -q 'daddr @docker_nets udp dport 53 accept' <<<"${fwd}" || dmz_fwd=1
  grep -q 'daddr @docker_nets tcp dport { 80, 443 } accept' <<<"${fwd}" || dmz_fwd=1
  if [[ ${dmz_fwd} -eq 0 ]]; then
    pass "the DMZ's container services are granted in the forward chain"
  else
    bad "the DMZ's DNS/Traefik grants are missing from the forward chain — published"
    printf '      ports never reach input, so granting them there enforces nothing\n'
  fi

  # Order is the whole of these rules. Below `ct state established` the
  # standby's adverts ride this Pi's own outbound ones back in and skip the
  # source and TTL tests; above their accept, a VRRP drop takes them all and
  # both nodes claim DNS_VIP. Below the wg0 and bridge accepts, VPN peers and
  # the gw-* containers - all masqueraded to PI_LAN_IP, so indistinguishable
  # from the Pi to the standby - reach its SSH (at DNS_VIP too, while it holds
  # that) and admin API, and forwarded VRRP; and the standby reaches wg-easy
  # through Traefik. The standby's rules live in chains of their own, so each
  # jump is read as its target's rules in its place, and the jumps are checked
  # with failover off too: a misplaced one would pass until the day it is on.
  if ! order="$(STANDBY_LAN_IP="${STANDBY_LAN_IP:-}" DNS_VIP="${DNS_VIP:-}" FAILOVER="${FAILOVER}" \
                ROUTER_IP="${ROUTER_IP}" python3 - "${NFT_LOADED}" <<'ORDERPY'
import os, re, sys

text = open(sys.argv[1]).read()
standby, vip = os.environ["STANDBY_LAN_IP"], os.environ["DNS_VIP"]
router = os.environ["ROUTER_IP"]
failover = os.environ["FAILOVER"] == "1"
out = []

def body(name):
    # Every block of that name, in file order: standby.nft appends to the
    # chains gateway.nft declares empty.
    blocks = re.findall(r"^[ \t]*chain %s \{\n(.*?)^[ \t]*\}" % name, text, re.M | re.S)
    if not blocks:
        out.append("FAIL chain %s not found in the rendered ruleset" % name)
    rules = [line.split(' comment "')[0].strip() for b in blocks for line in b.splitlines()]
    return [r for r in rules if r and not r.startswith("#")]

def chain(name):
    # A standby chain holds only accepts and drops, both final for the chain
    # that jumped, so reading its rules in place of the jump is exact.
    rules = []
    for r in body(name):
        m = re.fullmatch(r"jump (standby_\w+)", r)
        rules.extend(body(m.group(1)) if m else [r])
    return rules

def first(rules, pred):
    return next((i for i, r in enumerate(rules) if pred(r)), None)

def vrrp(r):
    return re.search(r"\b(ip protocol|meta l4proto) (112|vrrp)\b", r) is not None

def forward_limit(rules):
    at = [i for i in (first(rules, lambda r: r == 'iifname "wg0" accept'),
                      first(rules, lambda r: re.match(r"iifname \{[^}]*\} accept$", r) is not None))
          if i is not None]
    return min(at) if len(at) == 2 else None

for name in ("standby_vrrp", "standby_input", "standby_forward"):
    for r in body(name):
        if not r.endswith(("accept", "drop", "reject")):
            out.append("FAIL %s holds '%s' - a standby chain holds only accepts and drops, which is "
                       "what lets a jump to it be read as its rules in place" % (name, r))

raw_in, raw_fwd = body("input"), body("forward")
for target, rules, before, what in (
        ("standby_vrrp", raw_in,
         lambda r: r.startswith("ct state established") or (vrrp(r) and r.endswith(("drop", "reject"))),
         "'ct state established' or a VRRP drop"),
        ("standby_input", raw_in,
         lambda r: r.startswith("ip saddr @trusted_admin") and r.endswith("accept"),
         "the trusted_admin accepts"),
        ("standby_forward", raw_fwd,
         lambda r: r == 'iifname "wg0" accept' or re.match(r"iifname \{[^}]*\} accept$", r) is not None,
         "the wg0 and bridge accepts")):
    base = "input" if rules is raw_in else "forward"
    jumps = [i for i, r in enumerate(rules) if r == "jump " + target]
    guard = first(rules, before)
    if len(jumps) != 1:
        out.append("FAIL %s jumps to %s %d times, not once" % (base, target, len(jumps)))
    elif guard is not None and guard < jumps[0]:
        out.append("FAIL %s jumps to %s after %s, which decide first" % (base, target, what))

inp = chain("input")
accept = first(inp, lambda r: vrrp(r) and "ip saddr %s " % standby in r + " "
               and "ip ttl 255" in r and r.endswith("accept"))
established = first(inp, lambda r: r.startswith("ct state established"))
if failover:
    if accept is None:
        out.append("FAIL input has no VRRP accept for ip saddr %s with ip ttl 255" % standby)
    elif established is None or accept > established:
        out.append("FAIL the VRRP accept comes after 'ct state established' in input, where the "
                   "standby's adverts are admitted as replies before the source and TTL are tested")
for r in inp:
    if not (vrrp(r) and r.endswith("accept")):
        continue
    if not failover:
        out.append("FAIL input accepts VRRP although failover is off: %s" % r)
    elif "ip saddr %s " % standby not in r + " " or "ip ttl 255" not in r:
        out.append("FAIL input accepts VRRP without both the standby's source and TTL 255: %s" % r)
drop_vrrp = first(inp, lambda r: vrrp(r) and (r.endswith("drop") or r.endswith("reject")))
if accept is not None and drop_vrrp is not None and drop_vrrp < accept:
    out.append("FAIL '%s' comes before the standby's VRRP accept in input, so every advert from %s "
               "is dropped and both nodes claim DNS_VIP" % (inp[drop_vrrp], standby))
# The catch-all is what keeps every later accept - established, lo, wg0 - from
# admitting protocol 112 from anyone else.
catchall = first(inp, lambda r: re.fullmatch(r"(ip protocol|meta l4proto) (112|vrrp) (drop|reject)", r))
admits = first(inp, lambda r: r.endswith("accept") and not vrrp(r))
if catchall is None:
    out.append("FAIL input has no 'ip protocol 112 drop', so the accepts below it admit VRRP from anywhere")
elif admits is not None and catchall > admits:
    out.append("FAIL the catch-all VRRP drop comes after '%s' in input, which admits VRRP first"
               % inp[admits])
if failover:
    no_admin = first(inp, lambda r: "ip saddr %s " % standby in r and re.search(r"tcp dport .*\b22\b", r)
                     and r.endswith("drop"))
    trusted = first(inp, lambda r: r.startswith("ip saddr @trusted_admin") and r.endswith("accept"))
    if no_admin is None:
        out.append("FAIL input has no drop of SSH from the standby (ip saddr %s tcp dport 22)" % standby)
    elif trusted is not None and no_admin > trusted:
        out.append("FAIL the standby's SSH drop comes after the trusted_admin accepts in input, which "
                   "admit it first")

fwd = chain("forward")
limit = forward_limit(fwd)
if limit is None:
    out.append("FAIL could not find both 'iifname \"wg0\" accept' and the bridge accept in forward")
drops = {"meta l4proto 112 drop": lambda r: vrrp(r) and r.endswith("drop") and "daddr" not in r,
         # Every container reaches the router as PI_LAN_IP, which the router
         # cannot tell from the host; none has business with the router itself.
         "iifname { <the gw-* bridges> } ip daddr %s drop" % router:
             lambda r: r.startswith("iifname {") and "ip daddr %s " % router in r + " " and r.endswith("drop")}
if failover:
    drops.update({
        "ip daddr %s tcp dport 22 drop" % standby:
            lambda r: "ip daddr %s " % standby in r and "tcp dport 22 " in r and r.endswith("drop"),
        "ip daddr %s tcp dport 22 drop" % vip:
            lambda r: "ip daddr %s " % vip in r and "tcp dport 22 " in r and r.endswith("drop"),
        'ip daddr %s tcp dport 3000 iifname != "gw-dns" drop' % standby:
            lambda r: "ip daddr %s " % standby in r and "tcp dport 3000 " in r
                      and 'iifname != "gw-dns"' in r and r.endswith("drop"),
        "ip saddr %s ip daddr @docker_nets tcp dport { 80, 443 } drop" % standby:
            lambda r: "ip saddr %s " % standby in r and "ip daddr @docker_nets " in r
                      and "tcp dport { 80, 443 } " in r and r.endswith("drop"),
        "ip saddr %s ip daddr @docker_nets udp dport 443 drop" % standby:
            lambda r: "ip saddr %s " % standby in r and "ip daddr @docker_nets " in r
                      and "udp dport 443 " in r and r.endswith("drop"),
    })
for want, pred in drops.items():
    at = first(fwd, pred)
    if at is None:
        out.append("FAIL forward has no '%s'" % want)
    elif limit is not None and at > limit:
        out.append("FAIL '%s' comes after the wg0 or bridge accept in forward, so it never matches "
                   "what it exists to stop" % want)
print("\n".join(dict.fromkeys(out)))
ORDERPY
  )"; then
    order="FAIL the VRRP rule-order check did not run to completion - unverified, not passed"
  fi
  if [[ -z "${order//[[:space:]]/}" && ${FAILOVER} -eq 1 ]]; then
    pass "VRRP is judged before conntrack and admitted from the standby alone, every standby drop precedes the accept it guards, and no container reaches the router"
  elif [[ -z "${order//[[:space:]]/}" ]]; then
    pass "VRRP is dropped outright, the empty standby chains are jumped to where failover will need them, and no container reaches the router"
  else
    while IFS= read -r line; do
      [[ -n "${line}" ]] && bad "${line#FAIL }"
    done <<<"${order}"
  fi

  # Peers leave wg0 masqueraded to PI_LAN_IP, the address the media VM admits
  # for Traefik, so only this Pi can tell a peer from a route. Below the wg0
  # accept the drop never matches, and every peer reaches the apps unguarded.
  media_drop="$(grep -nE "^[[:space:]]*iifname \"wg0\" ip daddr ${VM_MEDIA_HOST//./\\.} .* drop( |$)" <<<"${fwd}" | head -n1 | cut -d: -f1)"
  wg_accept="$(grep -nE '^[[:space:]]*iifname "wg0" accept' <<<"${fwd}" | head -n1 | cut -d: -f1)"
  if [[ -z "${media_drop}" ]]; then
    bad "forward drops nothing from wg0 to VM_MEDIA_HOST, so WireGuard peers reach the media apps around Traefik and chain-admin"
  elif [[ -z "${wg_accept}" || ${media_drop} -gt ${wg_accept} ]]; then
    bad "the wg0 drop to VM_MEDIA_HOST is not above 'iifname \"wg0\" accept', which admits the peers first"
  else
    pass "WireGuard peers reach the media VM through Traefik only, SSH aside"
  fi

  # Nothing is published, so a caller from outside the LAN on LAN_IF can only
  # have come through a forward put back on the router. Below the bridge
  # accept, which admits every published port, the drop never matches.
  public_drop="$(grep -nE "^[[:space:]]*iifname \"${LAN_IF//./\\.}\" ip saddr != @lan_nets ip daddr @docker_nets .*th dport \{ 80, 443 \} drop( |$)" <<<"${fwd}" | head -n1 | cut -d: -f1)"
  bridge_accept="$(grep -nE '^[[:space:]]*oifname \{[^}]*\} accept' <<<"${fwd}" | head -n1 | cut -d: -f1)"
  if [[ -z "${public_drop}" ]]; then
    bad "forward does not drop callers from outside the LAN to Traefik on LAN_IF, so a forward put back on the router publishes every route"
  elif [[ -z "${bridge_accept}" || ${public_drop} -gt ${bridge_accept} ]]; then
    bad "the drop of outside callers to Traefik is not above the bridge accept, which admits them first"
  else
    pass "callers from outside the LAN stop in forward before Traefik, whatever the router forwards"
  fi

  # Sources the Pi can vouch for. Nothing checks a source on its way in, so a
  # DMZ host can wear a LAN address unless the first rule of each chain refuses
  # it; the router can bring the internet to the DMZ unless the LAN's accept
  # names the LAN; and a container on any bridge reached wg-easy's API while
  # the accept named @docker_nets. Containers and the DMZ stay off the router's
  # WAN side under CGNAT too, as far as an address can say (AGENTS.md §5).
  if ! sources="$(DMZ_IF="${DMZ_IF}" DMZ_SUBNET="${DMZ_SUBNET}" LAN_IF="${LAN_IF}" PI_LAN_IP="${PI_LAN_IP}" \
                  python3 - "${NFT_LOADED}" <<'SOURCEPY'
import os, re, sys

text = open(sys.argv[1]).read()
dmz, dmz_net = os.environ["DMZ_IF"], os.environ["DMZ_SUBNET"]
lan, pi = os.environ["LAN_IF"], os.environ["PI_LAN_IP"]
out = []

def chain(name):
    blocks = re.findall(r"^[ \t]*chain %s \{\n(.*?)^[ \t]*\}" % name, text, re.M | re.S)
    rules = [l.split(' comment "')[0].strip() for b in blocks for l in b.splitlines()]
    return [r for r in rules if r and not r.startswith("#") and not r.startswith("type ")]

spoof = 'iifname "%s" ip saddr != %s drop' % (dmz, dmz_net)
for name in ("input", "forward"):
    rules = chain(name)
    grant = next((i for i, r in enumerate(rules) if r.endswith("accept") or r.startswith("jump ")), None)
    if spoof not in rules:
        out.append("FAIL %s has no '%s', so a DMZ host can wear a LAN address" % (name, spoof))
    elif grant is not None and rules.index(spoof) > grant:
        out.append("FAIL '%s' comes after '%s' in %s, which judges a forged source first"
                   % (spoof, rules[grant], name))

fwd = chain("forward")
to_dmz = [r for r in fwd if r.startswith('iifname "%s" oifname "%s"' % (lan, dmz)) and r.endswith("accept")]
if not to_dmz:
    out.append("FAIL forward has no accept from %s to %s, so the LAN cannot administer the DMZ" % (lan, dmz))
for r in to_dmz:
    if "ip saddr @lan_nets" not in r:
        out.append("FAIL '%s' admits any source, so a router port forward publishes the DMZ" % r)

bridges = next((i for i, r in enumerate(fwd) if re.match(r"(iif|oif)name \{[^}]*\} accept$", r)), None)
cgnat = next((i for i, r in enumerate(fwd) if r.startswith("iifname {")
              and re.search(r"ip daddr (\{[^}]*\b)?100\.64\.0\.0/10\b", r) and r.endswith("drop")), None)
if cgnat is None:
    out.append("FAIL forward drops nothing from the container bridges to 100.64.0.0/10, the router's WAN side under CGNAT")
elif bridges is not None and cgnat > bridges:
    out.append("FAIL the containers' drop to 100.64.0.0/10 comes after the bridge accept, which admits them first")
if not any(r.startswith('iifname "%s" ip daddr {' % dmz) and "100.64.0.0/10" in r and r.endswith("drop") for r in fwd):
    out.append("FAIL the DMZ's private-range drop leaves out 100.64.0.0/10")

for r in chain("input"):
    if not re.search(r"dport (\{[^}]*\b51821\b[^}]*\}|51821)\b", r) or not r.endswith("accept"):
        continue
    if "@docker_nets" in r or not (r.startswith("ip saddr @trusted_admin ")
                                   or r.startswith('iifname "gw-edge" ip daddr %s ' % pi)):
        out.append("FAIL '%s' admits wg-easy's API beyond trusted_admin and gw_edge's route to %s" % (r, pi))
print("\n".join(dict.fromkeys(out)))
SOURCEPY
  )"; then
    sources="FAIL the source-address check did not run to completion - unverified, not passed"
  fi
  if [[ -z "${sources//[[:space:]]/}" ]]; then
    pass "the DMZ speaks only from DMZ_SUBNET, the LAN's DMZ accept names the LAN, wg-easy's API admits gw_edge alone, and nothing reaches 100.64.0.0/10"
  else
    while IFS= read -r line; do
      [[ -n "${line}" ]] && bad "${line#FAIL }"
    done <<<"${sources}"
  fi
fi

# nftables.service stops, and so is try-restarted by every nftables upgrade,
# with Debian's `flush ruleset` unless dmz-setup.sh's drop-in replaces it. The
# stop must remove exactly the tables gateway.nft owns, and no script may flush
# the whole ruleset: Docker's tables and the bouncer's bans are not ours.
if ! nftstop="$(python3 - <<'STOPPY'
import pathlib, re
out = []
tmpl = pathlib.Path("config/templates/nftables/gateway.nft.tmpl").read_text()
stop = pathlib.Path("config/static/nftables/gateway-stop.nft").read_text()
dropin = pathlib.Path("config/static/nftables/nftables.service.d/gateway.conf").read_text()
setup = pathlib.Path("scripts/dmz-setup.sh").read_text()
code = lambda t: [l.split("#")[0].strip() for l in t.splitlines() if l.split("#")[0].strip()]
owned = set(re.findall(r"^table (\w+ \w+) \{", tmpl, re.M))
deleted = set(re.findall(r"^delete table (\w+ \w+)$", "\n".join(code(stop)), re.M))
if not owned or owned != deleted:
    out.append("FAIL gateway-stop.nft deletes %s, but gateway.nft owns %s"
               % (sorted(deleted) or "nothing", sorted(owned)))
if [l for l in code(stop) if not re.fullmatch(r"(delete )?table \w+ \w+", l)]:
    out.append("FAIL gateway-stop.nft does more than create and delete the gateway's tables")
stops = [l for l in code(dropin) if l.startswith("ExecStop=")]
if stops != ["ExecStop=", "ExecStop=-/usr/sbin/nft -f /etc/nftables-gateway-stop.nft"]:
    out.append("FAIL the nftables.service drop-in does not clear Debian's ExecStop and run "
               "/etc/nftables-gateway-stop.nft in its place: %s" % stops)
for src, dst in (("gateway-stop.nft", "/etc/nftables-gateway-stop.nft"),
                 ("nftables.service.d/gateway.conf", "/etc/systemd/system/nftables.service.d/gateway.conf")):
    if not re.search(r"install [^\n]*config/static/nftables/%s\"[ \\\n]*%s\b" % (re.escape(src), re.escape(dst)), setup):
        out.append("FAIL dmz-setup.sh does not install config/static/nftables/%s as %s" % (src, dst))
for f in sorted(pathlib.Path("scripts").glob("*.sh")):
    if f.name == "validate.sh":
        continue
    for n, l in enumerate(f.read_text().splitlines(), 1):
        if re.search(r"\bnft\b[^#\n]*\bflush ruleset\b", l.split("#")[0]):
            out.append("FAIL %s:%d flushes the whole ruleset, which takes Docker's tables and every ban" % (f, n))
print("\n".join(out))
STOPPY
)"; then
  nftstop="FAIL the nftables.service stop check did not run to completion - unverified, not passed"
fi
if [[ -z "${nftstop//[[:space:]]/}" ]]; then
  pass "nftables.service stops on the gateway's own tables, and no script flushes the whole ruleset"
else
  while IFS= read -r line; do
    [[ -n "${line}" ]] && bad "${line#FAIL }"
  done <<<"${nftstop}"
fi

# ---------------------------------------------------------------------------
# Invariant 2: every router carries exactly one chain. A router with no
# middlewares is an unprotected route, whatever it points at.
# ---------------------------------------------------------------------------
: > "${RENDERED}/.routers"
for f in "${RENDERED}"/traefik/dynamic/*.yaml; do
  [[ -f "${f}" ]] || continue
  grep -q '^  routers:' "${f}" || continue
  awk -v file="$(basename "${f}")" '
    function flush() {
      if (cur != "" && !mw) { printf "      %s: router %s has no middlewares\n", file, cur }
      cur=""; mw=0
    }
    /^[^ ]/              { flush(); inr=0; next }
    /^  routers:[ \t]*$/ { flush(); inr=1; next }
    /^  [^ ]/            { flush(); inr=0; next }
    !inr                 { next }
    /^    [A-Za-z0-9_.-]+:[ \t]*$/ {
      flush(); cur=$0; sub(/^ +/, "", cur); sub(/:.*/, "", cur); next
    }
    /^      middlewares:/ { mw=1 }
    END { flush() }
  ' "${f}" >> "${RENDERED}/.routers"
done

# The same rule for routers declared as Compose labels.
for f in stacks/*.yaml; do
  while read -r name; do
    [[ -n "${name}" ]] || continue
    grep -q "traefik\.http\.routers\.${name}\.middlewares" "${f}" ||
      printf '      %s: router %s has no middlewares\n' "$(basename "${f}")" "${name}"
  done < <(grep -o 'traefik\.http\.routers\.[A-Za-z0-9_-]*\.rule' "${f}" | cut -d. -f4 | sort -u)
done >> "${RENDERED}/.routers"

router_count="$(grep -ohE '^    [A-Za-z0-9_.-]+:[[:space:]]*$' "${RENDERED}"/traefik/dynamic/*.yaml 2>/dev/null | wc -l)"
if [[ -s "${RENDERED}/.routers" ]]; then
  bad "a router is defined without a chain (AGENTS.md invariant 2):"
  cat "${RENDERED}/.routers"
elif [[ "${router_count}" -eq 0 ]]; then
  bad "invariant 2 matched no routers at all — the scan is broken, not the configuration"
else
  pass "every router carries a middleware chain"
fi

# ---------------------------------------------------------------------------
# Invariant 3: no router is reachable from the internet. The router forwards
# the WireGuard port alone, and every route must refuse the internet by itself
# as well: each router's middlewares, chains expanded, must carry lan-only or
# admin-only. A route without one would be public the day a forward came back.
# ---------------------------------------------------------------------------
if python3 -c 'import yaml' 2>/dev/null; then
  inv3="$(python3 - "${RENDERED}/traefik/dynamic" stacks/*.yaml <<'PY'
import glob, os, re, sys, yaml

GUARDS = {"lan-only", "admin-only"}
middlewares, routers, problems = {}, {}, []

for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.yaml"))):
    http = (yaml.safe_load(open(path)) or {}).get("http") or {}
    middlewares.update(http.get("middlewares") or {})
    for name, r in (http.get("routers") or {}).items():
        routers[name] = (os.path.basename(path), [str(m) for m in (r.get("middlewares") or [])])

for path in sys.argv[2:]:
    text = open(path).read()
    for name in sorted(set(re.findall(r"traefik\.http\.routers\.([A-Za-z0-9_-]+)\.rule", text))):
        m = re.search(r"traefik\.http\.routers\.%s\.middlewares:\s*(.+)" % re.escape(name), text)
        value = m.group(1).strip().strip("\"'") if m else ""
        routers[name] = (os.path.basename(path), [v.strip() for v in value.split(",") if v.strip()])

def leaves(name, seen=()):
    name = name.split("@")[0]
    chain = (middlewares.get(name) or {}).get("chain")
    if not chain or name in seen:
        return {name}
    out = set()
    for m in chain.get("middlewares") or []:
        out |= leaves(str(m), seen + (name,))
    return out

for name, (fname, mws) in sorted(routers.items()):
    held = set().union(*(leaves(m) for m in mws)) if mws else set()
    if not held & GUARDS:
        problems.append("%s: router %s would answer the internet - %s carries neither lan-only nor admin-only"
                        % (fname, name, ", ".join(mws) or "no middleware"))

if not routers:
    problems.append("no routers were parsed at all - the check is broken, not the configuration")
print("\n".join(problems))
print("COUNT=%d" % len(routers))
PY
)"
  inv3_count="${inv3##*COUNT=}"
  inv3="${inv3%COUNT=*}"
  if [[ -z "${inv3//[[:space:]]/}" ]]; then
    pass "all ${inv3_count} routers refuse the internet by themselves: each carries lan-only or admin-only"
  else
    bad "a router would answer the internet (AGENTS.md invariant 3):"
    printf '%s\n' "${inv3}" | sed '/^$/d;s/^/      /'
  fi
else
  note "PyYAML absent — invariant 3 NOT verified"
fi

strayid="$(grep -l 'chain-identity' "${RENDERED}"/traefik/dynamic/*.yaml stacks/*.yaml 2>/dev/null |
           grep -v -e 'middlewares\.yaml$' -e 'authentik\.yaml$' -e 'identity\.yaml$' || true)"
if [[ -n "${strayid}" ]]; then
  bad "chain-identity is reserved for Authentik's own routes:"
  printf '%s\n' "${strayid}" | sed 's/^/      /'
fi

# ---------------------------------------------------------------------------
# A second factor for every login. Authentik's default flow skips its MFA
# stage for anyone without a device, so the blueprint that changes that is the
# whole of the requirement: it must say so, and be mounted where the worker
# looks. A missing host directory would mount empty and enforce nothing.
# ---------------------------------------------------------------------------
if python3 -c 'import yaml' 2>/dev/null; then
  mfa="$(python3 - config/static/authentik/blueprints/require-mfa.yaml stacks/identity.yaml <<'MFAPY'
import sys, yaml

class Loader(yaml.SafeLoader):
    pass

def tagged(loader, suffix, node):
    if isinstance(node, yaml.SequenceNode):
        return (suffix, loader.construct_sequence(node, deep=True))
    return (suffix, loader.construct_scalar(node))

Loader.add_multi_constructor("!", tagged)
problems = []
try:
    doc = yaml.load(open(sys.argv[1]), Loader=Loader) or {}
except (OSError, yaml.YAMLError) as exc:
    sys.exit(print("FAIL the MFA blueprint cannot be read: %s" % exc))

stage = [e for e in doc.get("entries") or []
         if e.get("model") == "authentik_stages_authenticator_validate.authenticatorvalidatestage"
         and (e.get("identifiers") or {}).get("name") == "default-authentication-mfa-validation"]
if len(stage) != 1:
    problems.append("the blueprint does not set default-authentication-mfa-validation, the stage the default flow runs")
else:
    attrs = stage[0].get("attrs") or {}
    if attrs.get("not_configured_action") != "configure":
        problems.append("not_configured_action is %r, not 'configure': a login with no second factor still passes"
                        % attrs.get("not_configured_action"))
    found = [s for s in attrs.get("configuration_stages") or [] if isinstance(s, tuple) and s[0] == "Find"]
    if not found:
        problems.append("no configuration stage is named, and Authentik refuses 'configure' without one")
    if not {"webauthn", "totp"} & set(attrs.get("device_classes") or []):
        problems.append("device_classes admits neither webauthn nor totp")

worker = ((yaml.safe_load(open(sys.argv[2])) or {}).get("services") or {}).get("authentik-worker") or {}
mounts = [str(v) for v in worker.get("volumes") or []]
if not any(v.startswith("../config/static/authentik/blueprints:/blueprints/") for v in mounts):
    problems.append("authentik-worker does not mount config/static/authentik/blueprints under /blueprints")
print("\n".join("FAIL " + p for p in problems) or "OK")
MFAPY
)"
  if [[ "${mfa}" == OK ]]; then
    pass "Authentik's blueprint makes every login enrol and present a second factor, and the worker mounts it"
  else
    while IFS= read -r line; do
      [[ -n "${line}" ]] && bad "second factor: ${line#FAIL }"
    done <<<"${mfa}"
  fi
else
  note "PyYAML absent — the second-factor blueprint NOT verified"
fi

# ---------------------------------------------------------------------------
# Who reaches what. Forward auth lets a request through only when Authentik
# has a provider for its host, and then only for whom that provider's
# application is bound to: a route with no provider answers 404, and one whose
# application has no binding admits anyone who can sign in - the whole
# household, on routes chain-admin exists to keep from them. The routers live
# in Traefik's configuration and the providers in access.yaml, and nothing
# but this keeps the two in step.
# ---------------------------------------------------------------------------
if python3 -c 'import yaml' 2>/dev/null; then
  if ! scripts/authentik-blueprints.sh --expected > "${RENDERED}/.authentik.json" 2> "${RENDERED}/.authentik.err"; then
    bad "the Authentik blueprints could not be read:"
    sed 's/^/      /' "${RENDERED}/.authentik.err"
  else
    access="$(DOMAIN="${DOMAIN}" python3 - "${RENDERED}/.authentik.json" "${RENDERED}/traefik/dynamic" \
                config/static/authentik/blueprints scripts/authentik-blueprints.sh stacks/*.yaml 2>&1 <<'ACCESSPY'
import glob, json, os, re, sys, yaml

declared = json.load(open(sys.argv[1]))
domain = os.environ["DOMAIN"]
problems = []

middlewares, routers = {}, {}
for path in sorted(glob.glob(os.path.join(sys.argv[2], "*.yaml"))):
    http = (yaml.safe_load(open(path)) or {}).get("http") or {}
    middlewares.update(http.get("middlewares") or {})
    for name, r in (http.get("routers") or {}).items():
        routers[name] = (str(r.get("rule") or ""), [str(m) for m in (r.get("middlewares") or [])])
for path in sys.argv[5:]:
    text = open(path).read()
    for name in sorted(set(re.findall(r"traefik\.http\.routers\.([A-Za-z0-9_-]+)\.rule", text))):
        rule = re.search(r"traefik\.http\.routers\.%s\.rule:\s*(.+)" % re.escape(name), text).group(1)
        m = re.search(r"traefik\.http\.routers\.%s\.middlewares:\s*(.+)" % re.escape(name), text)
        value = m.group(1).strip().strip("\"'") if m else ""
        routers[name] = (rule.replace("${DOMAIN}", domain), [v.strip() for v in value.split(",") if v.strip()])


def leaves(name, seen=()):
    name = name.split("@")[0]
    chain = (middlewares.get(name) or {}).get("chain")
    if not chain or name in seen:
        return {name}
    out = set()
    for m in chain.get("middlewares") or []:
        out |= leaves(str(m), seen + (name,))
    return out


guarded = {}
for name, (rule, mws) in sorted(routers.items()):
    held = set().union(*(leaves(m) for m in mws)) if mws else set()
    if "authentik" not in held:
        continue
    hosts = re.findall(r"Host\(`([^`]+)`\)", rule)
    if len(hosts) != 1:
        problems.append("router %s carries forward auth and names %d hosts; access.yaml gives one host one provider"
                        % (name, len(hosts)))
        continue
    guarded[hosts[0]] = (name, "admin-only" in held)

providers = {}
for pname, p in declared["forward_auth"].items():
    providers[re.sub(r"^https://", "", p["external_host"] or "").rstrip("/")] = (pname, p)

admin_routes = 0
for host, (router, admin) in sorted(guarded.items()):
    if host not in providers:
        problems.append("router %s carries forward auth, and access.yaml has no provider for %s: it answers 404"
                        % (router, host))
        continue
    pname, p = providers[host]
    others = sorted(set(p["bindings"]) - {"group:gateway-admins"})
    if admin:
        admin_routes += 1
        if "group:gateway-admins" not in p["bindings"]:
            problems.append("router %s is on chain-admin, and %s's application is not bound to gateway-admins: "
                            "anyone who can sign in reaches it" % (router, pname))
        elif others:
            problems.append("router %s is on chain-admin, and %s's application also admits %s"
                            % (router, pname, ", ".join(others)))
    if p["mode"] != "forward_single":
        problems.append("%s is in mode %s: every provider here answers for its own host alone, so no session "
                        "cookie is shared with the other names in DOMAIN" % (pname, p["mode"]))
    if p["intercept_header_auth"]:
        problems.append("%s takes an Authorization header as credentials, which signs in without the second factor"
                        % pname)
    if (p.get("skip_path_regex") or "").strip() or (p.get("cookie_domain") or "").strip() or p.get("authentication_flow"):
        problems.append("%s sets skip_path_regex, cookie_domain or authentication_flow: a path through with no "
                        "session, a cookie shared across names, or a sign-in without the brand's second factor" % pname)
for host, (pname, p) in sorted(providers.items()):
    if host not in guarded:
        problems.append("access.yaml has a provider for %s (%s), and no router with forward auth answers for it"
                        % (host, pname))

outpost = declared["outpost"] or {}
unserved = sorted(set(declared["forward_auth"]) - set(outpost.get("providers") or []))
if unserved:
    problems.append("the embedded outpost does not list %s, so those routes answer 404" % ", ".join(unserved))
if outpost.get("authentik_host") != "https://auth.%s" % domain:
    problems.append("the embedded outpost signs browsers in at %r, not https://auth.%s"
                    % (outpost.get("authentik_host"), domain))

oidc, enrol = declared["oidc"] or {}, declared["enrollment"]
if oidc.get("redirect_uris") != ["strict https://media.%s/sso/OID/redirect/authentik" % domain]:
    problems.append("Jellyfin's redirect URI is %s, not the SSO plugin's strict https://media.%s/sso/OID/redirect/authentik"
                    % (oidc.get("redirect_uris"), domain))
if not any("Host(`media.%s`)" % domain in rule for rule, _ in routers.values()):
    problems.append("no router answers for media.%s, where Jellyfin's sign-in returns" % domain)
if "group:%s" % enrol["group"] not in oidc.get("bindings", []):
    problems.append("an invitation puts people in %s, which Jellyfin's application does not admit" % enrol["group"])

stages = [s.split(" ", 1)[1] for s in enrol["stages"]]
if enrol["without_invitation"] or not stages or stages[0] != enrol["invitation_stage"]:
    problems.append("the household-enrollment flow does not begin with an invitation it insists on: anyone who "
                    "reaches auth.%s could make an account" % domain)
mfa = declared["mfa"]["name"]
if mfa not in stages or enrol["login_stage"] not in stages or stages.index(mfa) > stages.index(enrol["login_stage"]):
    problems.append("the household-enrollment flow logs a new account in before %s makes it enrol a second factor" % mfa)

for name in declared["bootstrap"]["applied_by"]:
    problems.append("%s applies Authentik's bootstrap blueprint, which makes a deleted or renamed akadmin again"
                    % name)

files = sorted(os.path.basename(f) for f in glob.glob(os.path.join(sys.argv[3], "*.yaml")))
listed = re.search(r"^BLUEPRINTS=\(([^)]*)\)", open(sys.argv[4]).read(), re.M)
listed = sorted(listed.group(1).split()) if listed else []
if files != listed:
    problems.append("authentik-blueprints.sh applies %s, and the directory holds %s"
                    % (", ".join(listed) or "nothing", ", ".join(files)))

identity = next(p for p in sys.argv[5:] if p.endswith("identity.yaml"))
services = (yaml.safe_load(open(identity)) or {}).get("services") or {}
worker = services.get("authentik-worker", {}).get("environment") or {}
server = services.get("authentik-server", {}).get("environment") or {}
for key, source in (("GATEWAY_DOMAIN", "DOMAIN"), ("JELLYFIN_OIDC_CLIENT_SECRET", "JELLYFIN_OIDC_CLIENT_SECRET")):
    if not str(worker.get(key, "")).startswith("${%s" % source):
        problems.append("authentik-worker's %s is not ${%s}, which is what the blueprints are checked against here"
                        % (key, source))
for key in ("JELLYFIN_OIDC_CLIENT_SECRET", "AUTHENTIK_BOOTSTRAP_PASSWORD"):
    if key in server:
        problems.append("authentik-server is given %s, which only the worker reads" % key)

print("\n".join("FAIL " + p for p in problems) if problems else
      "OK %d routes carry forward auth, each with its own provider in the embedded outpost; the %d on chain-admin "
      "admit gateway-admins alone, and invitations lead to Jellyfin through a second factor"
      % (len(guarded), admin_routes))
ACCESSPY
)"
    case "${access}" in
      OK*) pass "${access#OK }" ;;
      *FAIL*)
        while IFS= read -r line; do
          [[ "${line}" == FAIL* ]] && bad "access: ${line#FAIL }"
        done <<<"${access}" ;;
      *) bad "the access check did not run to completion - unverified, not passed:"
         printf '%s\n' "${access}" | sed 's/^/      /' ;;
    esac
  fi
else
  note "PyYAML absent — forward auth's providers and bindings NOT verified"
fi

# ---------------------------------------------------------------------------
# What is watched. Uptime Kuma holds exactly the monitors under
# config/templates/uptime-kuma, and nothing but this ties them to the routes:
# a router added without its monitor fails where nobody hears it, and a
# monitor asking another address than the route forwards to watches the wrong
# thing while looking green. A job that alerts when it fails has to report when
# it succeeds too, or one that stops running is never missed.
# ---------------------------------------------------------------------------
if python3 -c 'import yaml' 2>/dev/null; then
  if ! scripts/uptime-kuma.sh --expected > "${RENDERED}/.kuma.json" 2> "${RENDERED}/.kuma.err"; then
    bad "the Uptime Kuma monitors could not be read:"
    sed 's/^/      /' "${RENDERED}/.kuma.err"
  else
    watched="$(DOMAIN="${DOMAIN}" PI_LAN_IP="${PI_LAN_IP}" python3 - "${RENDERED}/.kuma.json" "${RENDERED}/traefik/dynamic" \
                 scripts/schedule.sh config/templates/uptime-kuma stacks/*.yaml 2>&1 <<'KUMAPY'
import glob, json, os, re, sys, yaml
from urllib.parse import urlsplit

declared = json.load(open(sys.argv[1]))
schedule, templates, stacks = sys.argv[3], sys.argv[4], sys.argv[5:]
domain, pi = os.environ["DOMAIN"].lower(), os.environ["PI_LAN_IP"]
problems = []


def origin(url):
    u = urlsplit(url)
    return "%s://%s:%s" % (u.scheme, (u.hostname or "").lower(), u.port or {"http": 80, "https": 443}.get(u.scheme))


# Each router, and the servers behind the service it forwards to.
routers, services = {}, {}
for path in sorted(glob.glob(os.path.join(sys.argv[2], "*.yaml"))):
    http = (yaml.safe_load(open(path)) or {}).get("http") or {}
    for name, svc in (http.get("services") or {}).items():
        servers = ((svc or {}).get("loadBalancer") or {}).get("servers") or []
        services[name + "@file"] = [str(x.get("url")) for x in servers]
    for name, r in (http.get("routers") or {}).items():
        svc = str(r.get("service") or "")
        routers[name] = svc if "@" in svc else svc + "@file"
pinned = {}
for path in stacks:
    for cname, c in ((yaml.safe_load(open(path)) or {}).get("services") or {}).items():
        labels = c.get("labels") or {}
        if isinstance(labels, list):
            labels = dict(str(l).split("=", 1) for l in labels)
        own = {}
        for key, value in labels.items():
            m = re.match(r"traefik\.http\.services\.([A-Za-z0-9_-]+)\.loadbalancer\.server\.port$", key)
            if m:
                scheme = labels.get("traefik.http.services.%s.loadbalancer.server.scheme" % m.group(1), "http")
                own[m.group(1)] = "%s://%s:%s" % (scheme, cname, value)
        for key in labels:
            m = re.match(r"traefik\.http\.routers\.([A-Za-z0-9_-]+)\.rule$", key)
            if not m:
                continue
            svc = str(labels.get("traefik.http.routers.%s.service" % m.group(1), ""))
            if not svc and len(own) == 1:
                svc = next(iter(own))
            if "@" not in svc:
                services[svc + "@docker"] = [own[svc]] if svc in own else []
                svc += "@docker"
            routers[m.group(1)] = svc
        if cname == "uptime-kuma":
            for entry in c.get("extra_hosts") or []:
                host, _, address = str(entry).replace("${DOMAIN}", domain).replace("${PI_LAN_IP}", pi).partition(":")
                pinned[host.lower()] = address

watched = dict(declared["monitors"])
watched.update(declared["skipped"])
groups, unmonitored = declared["groups"], declared["unmonitored"]

covered = {}
for key, m in sorted(watched.items()):
    if m["group"] not in groups:
        problems.append("monitor %s is in group %s, which no file under config/templates/uptime-kuma declares"
                        % (key, m["group"]))
    for r in m["routers"]:
        if r not in routers:
            problems.append("monitor %s watches router %s, which no Traefik configuration defines" % (key, r))
            continue
        if r in covered:
            problems.append("router %s is watched by both %s and %s" % (r, covered[r], key))
        covered[r] = key
        if routers[r].endswith("@internal"):
            continue
        backends = services.get(routers[r]) or []
        if m["type"] != "http":
            problems.append("monitor %s watches router %s as a %s monitor; only an http one is compared with the route"
                            % (key, r, m["type"]))
        elif not backends:
            problems.append("router %s forwards to %s, whose servers this check cannot find" % (r, routers[r]))
        elif origin(m["url"]) not in {origin(b) for b in backends}:
            problems.append("monitor %s asks %s, and router %s forwards to %s: it watches something other than the route"
                            % (key, origin(m["url"]), r, ", ".join(backends)))
    if m["type"] == "http":
        host = (urlsplit(m["url"]).hostname or "").lower()
        if (host == domain or host.endswith("." + domain)) and pinned.get(host) != pi:
            problems.append("monitor %s asks %s, which the gateway's containers resolve publicly, where the private "
                            "zone has no records: pin it to ${PI_LAN_IP} in uptime-kuma's extra_hosts" % (key, host))
for r in sorted(unmonitored):
    if r not in routers:
        problems.append("unmonitored lists %s, which is not a router" % r)
    elif r in covered:
        problems.append("router %s is watched by %s and listed as unmonitored" % (r, covered[r]))
missing = sorted(set(routers) - set(covered) - set(unmonitored))
if missing:
    problems.append("no monitor watches %s, and unmonitored gives no reason: a route added without its monitor is "
                    "one nobody hears fail" % ", ".join(missing))

names = {}
for key, m in watched.items():
    names.setdefault(m["name"], []).append(key)
for key, name in groups.items():
    names.setdefault(name, []).append("group:" + key)
for name, keys in sorted(names.items()):
    if len(keys) > 1:
        problems.append("%s are all named %r in Uptime Kuma" % (", ".join(sorted(keys)), name))

# Every unit schedule.sh writes, and whether it alerts and reports.
units = {}
for m in re.finditer(r"cat >/etc/systemd/system/([\w@.-]+)\.service <<'?(\w+)'?\n(.*?)\n\2\n",
                     open(schedule).read(), re.S):
    units[m.group(1)] = ("${ONFAILURE}" in m.group(3), "${KUMAPUSH}" in m.group(3))
jobs = set()
for path in glob.glob(os.path.join(templates, "*.tmpl")):
    jobs.update(re.findall(r"(?m)^\s+job:\s*(\S+)\s*$", open(path).read()))
pushes = 0
for key, m in sorted(watched.items()):
    if m["type"] == "push":
        pushes += 1
        if not units.get(m["job"], (False, False))[1]:
            problems.append("push monitor %s waits for %s, and no unit schedule.sh writes by that name reports to "
                            "it with ${KUMAPUSH}: it would go down and stay down" % (key, m["job"]))
for unit, (alerts, reports) in sorted(units.items()):
    if alerts and not reports:
        problems.append("%s alerts when it fails and does not report to Uptime Kuma when it succeeds, so it is "
                        "never missed if it stops running" % unit)
    if reports and unit not in jobs:
        problems.append("%s reports to Uptime Kuma, and no push monitor under config/templates/uptime-kuma "
                        "waits for it" % unit)
if not units:
    problems.append("found no units in schedule.sh - the pattern this check reads has changed")

print("\n".join("FAIL " + p for p in problems) if problems else
      "OK %d routers are each watched at their own backend or listed as unmonitored with a reason, and every job "
      "that alerts on failure reports success to one of the %d push monitors (%d monitors, %d set aside for a media "
      "profile that is off)" % (len(routers), pushes, len(declared["monitors"]), len(declared["skipped"])))
KUMAPY
)"
    case "${watched}" in
      OK*) pass "${watched#OK }" ;;
      *FAIL*)
        while IFS= read -r line; do
          [[ "${line}" == FAIL* ]] && bad "monitors: ${line#FAIL }"
        done <<<"${watched}" ;;
      *) bad "the monitor check did not run to completion - unverified, not passed:"
         printf '%s\n' "${watched}" | sed 's/^/      /' ;;
    esac
  fi
else
  note "PyYAML absent — Uptime Kuma's monitors NOT compared with the routes"
fi

# ---------------------------------------------------------------------------
# OnFailure= belongs in [Unit]. Placed in [Service] systemd warns once and
# carries on — `systemd-analyze verify` prints "Unknown key name 'OnFailure' in
# section 'Service', ignoring." and still exits 0 — so a misplaced line looks
# installed and alerts about nothing. systemd will not catch this; this does.
# ---------------------------------------------------------------------------
onfail="$(python3 - scripts/schedule.sh <<'ONFAILPY'
import re, sys

text = open(sys.argv[1]).read()
problems = []
# Each unit is written by a heredoc; walk them and track the current section.
for body in re.findall(r"<<'?[A-Z]+'?\n(.*?)\n[A-Z]+\n", text, re.S):
    if "OnFailure" not in body and "${ONFAILURE}" not in body:
        continue
    section = None
    for line in body.splitlines():
        line = line.strip()
        if line.startswith("[") and line.endswith("]"):
            section = line
        elif (line.startswith("OnFailure=") or line == "${ONFAILURE}") and section != "[Unit]":
            problems.append("OnFailure appears in %s, where systemd ignores it" % (section or "no section"))
print("\n".join(problems))
ONFAILPY
)"
if [[ -z "${onfail//[[:space:]]/}" ]]; then
  pass "every OnFailure= schedule.sh writes is in [Unit]"
else
  bad "an OnFailure= would be silently ignored:"
  printf '%s\n' "${onfail}" | sed 's/^/      /'
fi

# ---------------------------------------------------------------------------
# adguardhome-sync exits 0 on every sync error, so standby-sync.sh judges the
# run from its log, and that judgement is all that stands between a failed sync
# and a unit reporting success. It is exercised here against canned logs, each
# bad one a copy of the good one with exactly one defect.
# ---------------------------------------------------------------------------
SYNCSH=scripts/standby-sync.sh
if [[ ! -f "${SYNCSH}" ]]; then
  note "standby-sync.sh's log verdict NOT checked — ${SYNCSH} does not exist"
elif [[ ! -x "${SYNCSH}" ]]; then
  bad "${SYNCSH} is not executable — gateway-standby-sync.service cannot run it"
else
  logs="${RENDERED}/synclogs"
  mkdir -p "${logs}"
  at='"ts":"2026-09-26T09:07:02.114+1000","logger":"sync"'
  pair='"from":"adguardhome:3000","to":"192.0.2.3:3000"'
  opening=(
    "{\"level\":\"INFO\",${at},\"caller\":\"sync/sync.go:36\",\"msg\":\"AdGuardHome sync\",\"version\":\"v0.9.3\"}"
    "{\"level\":\"INFO\",${at},\"caller\":\"sync/sync.go:187\",\"msg\":\"Connected to origin\",\"from\":\"adguardhome:3000\",\"version\":\"v0.107.79\"}"
    "{\"level\":\"INFO\",${at},\"caller\":\"sync/sync.go:298\",\"msg\":\"Start sync\",${pair}}"
    "{\"level\":\"INFO\",${at},\"caller\":\"sync/sync.go:320\",\"msg\":\"Connected to replica\",${pair},\"version\":\"v0.107.79\"}"
  )
  done_line="{\"level\":\"INFO\",${at},\"caller\":\"sync/sync.go:309\",\"msg\":\"Sync done\",${pair},\"duration\":\"0.79s\"}"
  printf '%s\n' "${opening[@]}" "${done_line}" >"${logs}/good.log"
  printf '%s\n' "${opening[@]}" \
    "{\"level\":\"ERROR\",${at},\"caller\":\"sync/sync.go:351\",\"msg\":\"Error syncing DNS rewrites\",${pair},\"error\":\"401 Unauthorized\"}" \
    "${done_line}" >"${logs}/error.log"
  printf '%s\n' "${opening[@]}" >"${logs}/nodone.log"
  printf '%s\n' "${opening[@]}" \
    "{\"level\":\"WARN\",${at},\"caller\":\"sync/sync.go:331\",\"msg\":\"Versions do not match\",${pair},\"originVersion\":\"v0.107.79\",\"replicaVersion\":\"v0.107.78\"}" \
    "${done_line}" >"${logs}/version.log"

  verdicts=""
  for want in error:1 nodone:1 version:1 good:0; do
    timeout 30 "./${SYNCSH}" --check-log "${logs}/${want%%:*}.log" </dev/null >/dev/null 2>&1
    got=$?
    [[ "${got}" == "${want##*:}" ]] || verdicts+="${want%%:*} log exited ${got}, expected ${want##*:}; "
  done
  if [[ -z "${verdicts}" ]]; then
    pass "standby-sync.sh fails an ERROR line, a missing 'Sync done' and a version mismatch, and passes a clean run"
  else
    bad "standby-sync.sh --check-log misjudges a sync log, so its unit cannot be trusted to fail:"
    printf '      %s\n' "${verdicts%; }"
  fi
fi

# ---------------------------------------------------------------------------
# ALERT_URL usually carries its own credential — an ntfy topic is the password,
# and a token in a query string is one too. Over http that is readable by
# anything on the path, and the alert exists precisely for moments when the
# network is not behaving.
# ---------------------------------------------------------------------------
if [[ -n "${ALERT_URL:-}" ]]; then
  case "${ALERT_URL}" in
    https://*) pass "ALERT_URL is https" ;;
    *) bad "ALERT_URL is not https — it usually carries a topic or token, which"
       printf '      would be sent in clear\n' ;;
  esac
else
  note "ALERT_URL unset — a failed backup, drill or smoke test tells nobody"
fi

# ---------------------------------------------------------------------------
# The off-box copy is guarded on two variables, and half-configured is the
# dangerous state: schedule.sh installs nothing, so the operator believes there
# is a copy off the device and there is not. §7.4 is only closed when both are
# set, so this check exists to say which half is missing.
# ---------------------------------------------------------------------------
if [[ -n "${BACKUP_OFFBOX_REMOTE:-}" ]]; then
  if [[ -z "${BACKUP_AGE_RECIPIENT:-}" ]]; then
    bad "BACKUP_OFFBOX_REMOTE is set but BACKUP_AGE_RECIPIENT is not — schedule.sh"
    printf '      installs no off-box timer, so nothing is being copied off the Pi.\n'
    printf '      A backup is entirely credentials and is never pushed in the clear.\n'
  elif [[ "${BACKUP_OFFBOX_REMOTE}" != *:* ]]; then
    # Not echoed either: 'b2,key=…' has no colon and is still the credential.
    bad "BACKUP_OFFBOX_REMOTE has no 'remote:' before its path."
    printf '      rclone wants remote:path — a bare path is a directory on this Pi,\n'
    printf '      which is the one place an off-box copy must not be.\n'
  elif [[ -z "${BACKUP_OFFBOX_REMOTE%%:*}" || "${BACKUP_OFFBOX_REMOTE%%:*}" == *[,=]* ]]; then
    # Not echoed: the value is the credential.
    bad "BACKUP_OFFBOX_REMOTE is an inline rclone connection string or carries ',key=value'"
    printf '      overrides, which put the credential in rclone'"'"'s argv, the journal and syslog.\n'
    printf '      Name a remote configured with sudo rclone config; backup-push.sh refuses this.\n'
  else
    pass "off-box backup configured: ${BACKUP_OFFBOX_REMOTE} (age-encrypted)"
  fi
else
  note "BACKUP_OFFBOX_REMOTE unset — backups survive a bad upgrade, not the SD card"
fi

# ---------------------------------------------------------------------------
# chain-admin is narrower than chain-internal, and must stay that way. Every
# consumer device on the LAN is trusted by position in five other places; the
# administrative surfaces do not have to accept it. The vacuity test is the
# point of the check - an admin-only range covering ${LAN_SUBNET} passes a
# name-only check while enforcing nothing - and the ranges are parsed the way
# Traefik parses them, not the way Python is willing to.
# ---------------------------------------------------------------------------
if python3 -c 'import yaml' 2>/dev/null; then
  if ! chains="$(LAN_SUBNET="${LAN_SUBNET}" PROXMOX_HOST="${PROXMOX_HOST}" \
                 VM_APPS_HOST="${VM_APPS_HOST}" VM_MEDIA_HOST="${VM_MEDIA_HOST}" \
                 python3 - "${RENDERED}/traefik/dynamic/middlewares.yaml" <<'CHAINPY'
import ipaddress, os, re, sys, yaml

mw = ((yaml.safe_load(open(sys.argv[1])) or {}).get("http") or {}).get("middlewares") or {}
out = []

def chain(name):
    return [str(m).split("@")[0] for m in ((mw.get(name) or {}).get("chain") or {}).get("middlewares", [])]

def ranges(name):
    return ((mw.get(name) or {}).get("ipAllowList") or {}).get("sourceRange") or []

# Traefik v3 parses each entry with net.ParseIP then net.ParseCIDR, so a
# decimal prefix length is the only accepted suffix and host bits are masked
# away rather than rejected. Python's ipaddress is happy with more than that,
# and every difference between the two is a rule that reads as one thing here
# and enforces another there - or fails to build the middleware at all, which
# takes every router carrying it out of service.
ACCEPTS = re.compile(r"^[0-9A-Fa-f:.]+(/[0-9]{1,3})?$")

def parse(where, raw):
    text = str(raw)
    if not ACCEPTS.match(text):
        out.append("FAIL %s range %r is a form Traefik cannot parse - a netmask or hostmask "
                   "suffix fails net.ParseCIDR, the middleware never builds, and every router "
                   "on it stops serving" % (where, text))
        return None
    try:
        net = ipaddress.ip_network(text, strict=False)
    except ValueError as exc:
        out.append("FAIL %s range %r is not a network: %s" % (where, text, exc))
        return None
    try:
        ipaddress.ip_network(text)
    except ValueError:
        out.append("FAIL %s range %r has host bits set - Traefik masks it to %s, which is wider "
                   "than it reads" % (where, text, net))
    if net.version == 6:
        mapped = net.network_address.ipv4_mapped
        if mapped is not None and net.prefixlen >= 96:
            # Go's net.IPNet.Contains normalises a v4-mapped prefix, so this
            # admits IPv4 clients however it is written.
            net = ipaddress.ip_network((mapped, net.prefixlen - 96), strict=False)
        else:
            out.append("FAIL %s range %r is IPv6, which is disabled end to end (AGENTS.md 7.2) "
                       "and is not evaluated by the checks below" % (where, text))
            return None
    return net

admin_ranges, internal_ranges = ranges("admin-only"), ranges("lan-only")
if not admin_ranges:
    out.append("FAIL admin-only is not defined, or declares no sourceRange")
if not internal_ranges:
    out.append("FAIL lan-only is not defined, or declares no sourceRange")

admin = [n for n in (parse("admin-only", r) for r in admin_ranges) if n is not None]
for r in internal_ranges:
    parse("lan-only", r)

chain_admin, chain_internal = chain("chain-admin"), chain("chain-internal")
if not chain_admin or not chain_internal:
    out.append("FAIL chain-admin or chain-internal is missing - the check is broken, not the configuration")
if "admin-only" not in chain_admin:
    out.append("FAIL chain-admin does not use admin-only")
if "lan-only" in chain_admin:
    out.append("FAIL chain-admin still carries lan-only, so it is no narrower than chain-internal")
if "lan-only" not in chain_internal:
    out.append("FAIL chain-internal no longer uses lan-only - the recovery tools need the whole LAN")
if "admin-only" in chain_internal:
    out.append("FAIL chain-internal uses admin-only, which locks the LAN out of the recovery tools")

lan = ipaddress.ip_network(os.environ["LAN_SUBNET"])

# Exact coverage, not a per-range test: two halves of the LAN cover it while
# neither is a supernet of it, and a per-range check would pass both.
def uncovered(target, nets):
    remaining = [target]
    for net in nets:
        keep = []
        for part in remaining:
            if net.version != part.version:
                keep.append(part)
            elif part.subnet_of(net):
                pass
            elif net.subnet_of(part):
                keep.extend(part.address_exclude(net))
            else:
                keep.append(part)
        remaining = keep
    return remaining

if admin and not uncovered(lan, admin):
    out.append("FAIL admin-only covers the whole of %s, so chain-admin enforces nothing beyond "
               "chain-internal" % lan)
elif admin and not any(n.version == lan.version and n.subnet_of(lan) for n in admin):
    out.append("NOTE no admin-only range is inside %s - no LAN address reaches chain-admin" % lan)

# A host chain-admin protects must not sit inside the range that reaches it.
# The media VM is the sharpest case: Docker there source-NATs the download
# containers to the VM's own address, and AGENTS.md calls those the containers
# most likely to be exploited.
for name in ("PROXMOX_HOST", "VM_APPS_HOST", "VM_MEDIA_HOST"):
    value = os.environ.get(name, "")
    if not value:
        continue
    try:
        addr = ipaddress.ip_address(value)
    except ValueError:
        continue
    if any(addr.version == n.version and addr in n for n in admin):
        out.append("FAIL admin-only contains %s (%s) - a host that chain-admin protects must not "
                   "be inside the range that reaches it" % (name, value))

print("\n".join(out))
CHAINPY
  )"; then
    chains="FAIL the chain-admin check did not run to completion - unverified, not passed"
  fi
  if [[ -z "${chains//[[:space:]]/}" ]]; then
    pass "chain-admin is narrower than chain-internal, and not vacuously so"
  else
    while IFS= read -r line; do
      [[ -n "${line}" ]] || continue
      case "${line}" in
        FAIL*) bad "${line#FAIL }" ;;
        NOTE*) note "${line#NOTE }" ;;
      esac
    done <<<"${chains}"
  fi
else
  note "PyYAML absent - the chain-admin narrowing was NOT verified"
fi

# ---------------------------------------------------------------------------
# A router that names a certResolver but no domains does not inherit the
# entrypoint's wildcard: applyModel copies entryPoints.<name>.http.tls onto a
# router only when the router has none at all, and ACME then derives the
# domains from the router's Host() rule. Every such router orders its own
# single-hostname certificate, and each one is published to Certificate
# Transparency, so the internal service map becomes publicly searchable. The
# blocks are kept and filled in rather than removed, because a router with no
# tls at all falls off the TLS mux and serves cleartext on :443 if the
# entrypoint model is ever renamed or misrendered.
# ---------------------------------------------------------------------------
if python3 -c 'import yaml' 2>/dev/null; then
  certs="$(python3 - "${RENDERED}/traefik/dynamic" stacks <<'CERTPY'
import glob, os, re, sys, yaml

out, seen = [], 0
for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.yaml"))):
    http = ((yaml.safe_load(open(path)) or {}).get("http") or {})
    for name, router in (http.get("routers") or {}).items():
        tls = router.get("tls")
        if not isinstance(tls, dict) or not tls.get("certResolver"):
            continue
        seen += 1
        domains = tls.get("domains") or []
        if not domains:
            out.append("%s: router %r names a certResolver but no domains, so ACME "
                       "orders a certificate for its own hostname" % (os.path.basename(path), name))
# Compose labels declare routers too, and the first version of this check read
# only the rendered directory - so it printed a pass while three label routers
# were ordering per-hostname certificates. A check that vouches for what it
# cannot see is worse than no check.
label_resolver = re.compile(r"traefik\.http\.routers\.([A-Za-z0-9_-]+)\.tls\.certresolver")
label_domain = re.compile(r"traefik\.http\.routers\.([A-Za-z0-9_-]+)\.tls\.domains\[0\]\.main")
for path in sorted(glob.glob(os.path.join(sys.argv[2], "*.yaml"))):
    text = open(path).read()
    resolvers = set(label_resolver.findall(text))
    domains = set(label_domain.findall(text))
    seen += len(resolvers)
    for name in sorted(resolvers - domains):
        out.append("%s: label router %r names a certResolver but no domains, so ACME "
                   "orders a certificate for its own hostname" % (os.path.basename(path), name))

if not seen:
    out.append("no router names a certResolver at all - the check is broken, not the configuration")
print("\n".join(out))
CERTPY
)"
  if [[ -z "${certs//[[:space:]]/}" ]]; then
    pass "every certResolver router asks for the wildcard, not its own hostname"
  else
    bad "a router would order a per-hostname certificate:"
    printf '%s\n' "${certs}" | sed '/^$/d;s/^/      /'
  fi
fi

# ---------------------------------------------------------------------------
# Invariant 5: networks and volumes are external, so host-prep.sh must create
# everything the stacks expect. A missing one fails at 'up', not here, unless
# this check exists.
# ---------------------------------------------------------------------------
missing=""
while read -r resource; do
  [[ -n "${resource}" ]] || continue
  grep -qE "(^|[^a-z_])${resource}([^a-z_]|$)" scripts/host-prep.sh || missing+="${resource} "
done < <(grep -h -A1 'external: true' stacks/*.yaml | grep -o 'gw_[a-z_]*' | sort -u)
if [[ -z "${missing}" ]]; then
  pass "host-prep.sh creates every external network and volume"
else
  bad "host-prep.sh does not create: ${missing}"
fi

# The Postgres image and its volume mount move together. From 18 the image
# keeps its cluster in /var/lib/postgresql/<major>/docker and refuses to start
# with anything mounted at .../data. Before 18 PGDATA is .../data itself, and a
# mount on the parent leaves it on an anonymous volume, where the image initdbs
# an empty cluster that Authentik then migrates and runs on. The first pairing
# fails loudly; the second is silent, which is why this exists. Both values are
# read the way restore.sh reads them, so a shape this cannot parse is one the
# drill cannot either.
pg_image="$(sed -n 's/^[[:space:]]*image:[[:space:]]*\(postgres:[^[:space:]]*\)$/\1/p' stacks/identity.yaml | head -n1)"
pg_major="$(sed -n 's/^postgres:\([0-9][0-9]*\).*/\1/p' <<<"${pg_image}")"
pg_mount="$(sed -n 's/^[[:space:]]*-[[:space:]]*authentik-db:\(\/[^[:space:]:]*\).*$/\1/p' stacks/identity.yaml | head -n1)"
if [[ -z "${pg_major}" || -z "${pg_mount}" ]]; then
  bad "could not read the Postgres major or the authentik-db mount from stacks/identity.yaml — restore.sh reads both the same way"
elif (( pg_major >= 18 )) && [[ "${pg_mount}" != /var/lib/postgresql ]]; then
  bad "postgres:${pg_major} needs authentik-db on /var/lib/postgresql, not ${pg_mount}: the image refuses to start"
elif (( pg_major < 18 )) && [[ "${pg_mount}" != /var/lib/postgresql/data ]]; then
  bad "postgres:${pg_major} keeps PGDATA at /var/lib/postgresql/data; a mount on ${pg_mount} leaves the cluster on an anonymous volume"
else
  pass "the Postgres image (${pg_major}) and the authentik-db mount (${pg_mount}) agree"
fi

# backup.sh records the wg-easy tag and restore.sh refuses a database from a
# newer one, both reading the image line with this expression. A line it cannot
# parse - quoted, or with a trailing comment - records an empty tag, and the
# refusal would be skipped without a word.
wg_tag="$(sed -n 's/^[[:space:]]*image:[[:space:]]*ghcr\.io\/wg-easy\/wg-easy:\([^[:space:]]*\)$/\1/p' stacks/access.yaml | head -n1)"
if [[ -z "${wg_tag}" ]]; then
  bad "could not read the wg-easy tag from stacks/access.yaml the way backup.sh and restore.sh do — restore's downgrade refusal would be skipped"
else
  pass "the wg-easy tag (${wg_tag}) reads the same to validate, backup and restore"
fi

# ---------------------------------------------------------------------------
# gateway.nft accepts container traffic by interface NAME now, not by the
# `br-*` wildcard, so the five bridge names have to be identical in two files
# that nothing else connects. A name in one and not the other is not a syntax
# error and `nft -c` cannot see it: the ruleset loads, and the containers on
# the missing bridge lose every forwarded packet.
# ---------------------------------------------------------------------------
bridges="$(python3 - <<'BRIDGEPY'
import pathlib, re

prep = pathlib.Path("scripts/host-prep.sh").read_text()
block = re.search(r"^NETWORKS=\((.*?)^\)", prep, re.S | re.M)
declared = set()
if block:
    for line in block.group(1).splitlines():
        row = line.strip().strip('"')
        if row.count("|") == 3:
            declared.add(row.split("|")[3])

nft = pathlib.Path("config/templates/nftables/gateway.nft.tmpl").read_text()
accepted = set()
for kind in ("iifname", "oifname"):
    for m in re.finditer(kind + r'\s*\{([^}]*)\}', nft):
        accepted |= set(re.findall(r'"([^"]+)"', m.group(1)))
# Single-name matches on a gw-* bridge, `!=` included: after a rename, the
# standby's admin-port exception would name no interface, and the sync would be
# dropped with everything else.
named = set(re.findall(r'(?:iif|oif)name\s*(?:!=\s*)?"(gw-[^"]+)"', nft))

problems = []
if not declared:
    problems.append("no bridge names found in host-prep.sh's NETWORKS array")
if not accepted:
    problems.append("no interface-name set found in gateway.nft.tmpl")
for name in sorted(declared - accepted):
    problems.append("%s is created by host-prep.sh but never accepted in gateway.nft" % name)
for name in sorted(accepted - declared):
    problems.append("%s is accepted in gateway.nft but no network creates it" % name)
for name in sorted(named - declared):
    problems.append("%s is matched by name in gateway.nft but no network creates it" % name)
for name in sorted(declared):
    if len(name) > 15:
        problems.append("%s is %d characters; the kernel caps an interface name at 15" % (name, len(name)))
print("\n".join("      " + p for p in problems))
print("COUNT=%d" % len(declared))
BRIDGEPY
)"
bridge_count="${bridges##*COUNT=}"
bridge_problems="$(printf '%s' "${bridges%%COUNT=*}" | sed '/^[[:space:]]*$/d')"
if [[ -z "${bridge_problems}" ]]; then
  pass "${bridge_count} container bridges are named identically in host-prep.sh and gateway.nft"
else
  bad "the container bridge names have drifted between host-prep.sh and gateway.nft:"
  printf '%s\n' "${bridge_problems}"
fi

# A malformed line in the blocklist file drops that list silently - the applier
# skips it and AdGuard simply never blocks what it would have blocked.
FILTERS=config/static/adguard/filters.tsv
if [[ -f "${FILTERS}" ]]; then
  filter_problems="$(awk -F'\t' '
    /^[[:space:]]*(#|$)/ { next }
    NF != 2       { printf "      not exactly one tab: %s\n", substr($0, 1, 60); next }
    $2 !~ /^https:\/\// { printf "      not an https URL: %s\n", $1 }
    { if (seen[$2]++) printf "      duplicate URL: %s\n", $1 }
  ' "${FILTERS}")"
  if [[ -z "${filter_problems}" ]]; then
    pass "$(grep -cvE '^[[:space:]]*(#|$)' "${FILTERS}") AdGuard blocklists are well formed"
  else
    bad "config/static/adguard/filters.tsv has malformed entries:"
    printf '%s\n' "${filter_problems}"
  fi
fi

# ---------------------------------------------------------------------------
# The diagrams are documentation that can break silently. A mermaid block that
# does not parse renders as a red error box on GitHub, and a diagram naming a
# variable this deployment does not have is the same defect as a check that
# cannot fail: it looks like information. Full parsing needs the mermaid
# library, which has no business on a Pi; these are the failures that can be
# caught without it.
# ---------------------------------------------------------------------------
mermaid="$(python3 - README.md AGENTS.md docs/*.md <<'MERMAIDPY'
import pathlib, re, sys

# GitHub renders these. Anything else - a typo in the type, or a diagram kind
# from a newer mermaid than GitHub ships - shows an error box, not a diagram.
RENDERABLE = {
    "flowchart", "graph", "sequenceDiagram", "stateDiagram", "stateDiagram-v2",
    "classDiagram", "erDiagram", "journey", "gantt", "pie", "gitGraph",
    "mindmap", "timeline", "quadrantChart", "requirementDiagram", "C4Context",
    "sankey-beta", "block-beta", "xychart-beta",
}
known = set(re.findall(r"(?m)^([A-Za-z_][A-Za-z0-9_]*)=",
                       pathlib.Path(".env.example").read_text()))
problems, blocks = [], 0

for path in sys.argv[1:]:
    lines = pathlib.Path(path).read_text().splitlines()
    inside, start, buf = False, 0, []
    for n, line in enumerate(lines, 1):
        if not inside and re.match(r"^\s*```mermaid\s*$", line):
            inside, start, buf = True, n, []
            continue
        if inside and re.match(r"^\s*```\s*$", line):
            inside, blocks = False, blocks + 1
            body = [b for b in buf if b.strip() and not b.strip().startswith("%%")]
            where = "%s:%d" % (path, start)
            if not body:
                problems.append("%s: empty mermaid block" % where)
                continue
            kind = body[0].strip().split()[0].rstrip(";")
            if kind not in RENDERABLE:
                problems.append("%s: '%s' is not a diagram type GitHub renders" % (where, kind))
            for b in buf:
                # A hardcoded colour is chosen while looking at one GitHub theme
                # and is unreadable in the other, which nobody checks.
                if re.search(r"(?:fill|stroke|color)\s*:\s*#", b):
                    problems.append("%s: hardcoded colour, unreadable in one theme: %s"
                                    % (where, b.strip()[:52]))
                for var in re.findall(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}", b):
                    if var not in known:
                        problems.append("%s: ${%s} is not in .env.example" % (where, var))
            continue
        if inside:
            buf.append(line)
    if inside:
        problems.append("%s:%d: mermaid fence is never closed" % (path, start))

print("\n".join("      " + p for p in sorted(set(problems))))
print("COUNT=%d" % blocks)
MERMAIDPY
)"
mermaid_count="${mermaid##*COUNT=}"
mermaid_problems="$(printf '%s' "${mermaid%%COUNT=*}" | sed '/^[[:space:]]*$/d')"
if [[ -z "${mermaid_problems}" ]]; then
  pass "${mermaid_count} mermaid diagrams are well formed and name only real variables"
else
  bad "the documentation diagrams have problems:"
  printf '%s\n' "${mermaid_problems}"
fi

# ---------------------------------------------------------------------------
# The standby is a separate repository, and every way the two drift is silent
# until the day it takes over: a different AdGuard answers differently, a
# different Unbound validates differently, and a VRRP parameter that differs
# gives two MASTERs rather than an error. The standby cannot see this checkout,
# so the comparison lives here, against a sibling checkout of it.
# ---------------------------------------------------------------------------
STANDBY_REPO="${STANDBY_REPO:-${ROOT}/../selfhost-gateway-backup}"
if [[ ! -f "${STANDBY_REPO}/compose.yaml" ]]; then
  note "standby parity NOT checked — no selfhost-gateway-backup checkout at ${STANDBY_REPO} (set STANDBY_REPO)"
else
  parity="$(python3 - "${STANDBY_REPO}" 2>&1 <<'PARITYPY'
import pathlib, re, sys

gw, sb = pathlib.Path("."), pathlib.Path(sys.argv[1])

def read(path):
    try:
        return path.read_bytes()
    except OSError:
        return None

def same_bytes(ours, theirs, label, why):
    a, b = read(gw / ours), read(sb / theirs)
    if b is None:
        print("FAIL the standby has no %s" % theirs)
    elif a != b:
        print("FAIL the standby's %s differs from %s - %s" % (theirs, ours, why))
    else:
        print("OK   %s" % label)

def pins(path):
    found = {}
    text = (read(path) or b"").decode(errors="replace")
    for ref in re.findall(r"(?m)^\s*image:\s*[\"']?([^\s\"'#]+)", text):
        repo, _, tag = ref.rpartition(":")
        if repo in ("adguard/adguardhome", "klutchell/unbound"):
            found.setdefault(repo, set()).add(tag)
    return found

ours, theirs = pins(gw / "stacks/dns.yaml"), pins(sb / "compose.yaml")
drift = []
for repo in ("adguard/adguardhome", "klutchell/unbound"):
    a, b = ours.get(repo, set()), theirs.get(repo, set())
    if len(a) != 1 or a != b:
        drift.append("%s: %s here, %s on the standby" % (repo, ",".join(sorted(a)) or "none",
                                                         ",".join(sorted(b)) or "none"))
if drift:
    print("FAIL image pins differ - bump the standby first, then the Pi: %s" % "; ".join(drift))
else:
    print("OK   AdGuard and Unbound pins are identical on both hosts")

same_bytes("config/static/unbound/unbound.conf", "config/static/unbound/gateway.conf",
           "the standby's Unbound includes this unbound.conf byte for byte",
           "copy it across unchanged; the standby's sizing belongs in its own unbound.conf")
same_bytes("config/static/keepalived/dns-health.sh", "config/static/keepalived/dns-health.sh",
           "dns-health.sh is byte-identical, so a given fault costs both nodes the same weight",
           "a probe that differs breaks the priority order the weights were chosen for")
same_bytes("scripts/lib.sh", "scripts/lib.sh", "scripts/lib.sh is byte-identical",
           "load_env must parse .env the same way on both hosts")

# render.sh may differ only in what it substitutes and what it treats as secret.
def render_core(path):
    text = (read(path) or b"").decode(errors="replace")
    text, v = re.subn(r"(?m)^VARS='[^']*'\n", "", text)
    text, s = re.subn(r"(?ms)^is_secret\(\) \{\n.*?^\}\n", "", text)
    return text if (v, s) == (1, 1) else None

a, b = render_core(gw / "scripts/render.sh"), render_core(sb / "scripts/render.sh")
if a is None or b is None:
    print("FAIL could not find exactly one VARS='...' block and one is_secret() in %s scripts/render.sh"
          % ("this repository's" if a is None else "the standby's"))
elif a != b:
    print("FAIL the standby's scripts/render.sh differs from this one outside VARS and is_secret()")
else:
    print("OK   scripts/render.sh matches apart from VARS and is_secret()")

# keepalived: the parameters both instances must agree on, and the scripts that
# must cost both nodes the same. ${VAR} is read as a token, so its braces do
# not end a block.
def keepalived(path):
    raw = read(path)
    if raw is None:
        return None
    lines = []
    for line in raw.decode(errors="replace").splitlines():
        line = re.split(r"[#!]", line, 1)[0].strip()
        if line:
            lines.append(re.sub(r"\s+", " ", re.sub(r"\$\{(\w+)\}", r"<\1>", line)))
    text = "\n".join(lines)
    conf = {}
    for key in ("vrrp_version", "virtual_router_id", "advert_int"):
        conf[key] = re.findall(r"(?m)^%s (\S+)$" % key, text)
    conf["virtual_ipaddress"] = re.findall(r"(?ms)^virtual_ipaddress \{\n(.*?)\n?\}", text)
    for name, body in re.findall(r"(?ms)^vrrp_script (\w+) \{\n(.*?)\n?\}", text):
        conf["script " + name] = body.splitlines()
    return conf

def adguard(body):
    target, rest = None, []
    for line in body or []:
        m = re.match(r'script "(\S+ adguard) (\S+) (.*)"$', line)
        if m:
            target = m.group(2)
            line = 'script "%s <TARGET> %s"' % (m.group(1), m.group(3))
        elif line.startswith("weight "):
            line = "weight <WEIGHT>"
        rest.append(line)
    return target, rest

tmpl = "config/templates/keepalived/keepalived.conf.tmpl"
ka_gw, ka_sb = keepalived(gw / tmpl), keepalived(sb / tmpl)
if ka_sb is None:
    print("FAIL the standby has no %s" % tmpl)
elif ka_gw is None:
    print("FAIL this repository has no %s" % tmpl)
else:
    diff = []
    for key in ("vrrp_version", "virtual_router_id", "advert_int", "virtual_ipaddress",
                "script unbound", "script clock"):
        if len(ka_gw.get(key) or []) == 0:
            diff.append("%s not found here" % key)
        elif ka_gw.get(key) != ka_sb.get(key):
            diff.append(key)
    t_gw, body_gw = adguard(ka_gw.get("script adguard"))
    t_sb, body_sb = adguard(ka_sb.get("script adguard"))
    if t_gw != "<PI_LAN_IP>" or t_sb != "<STANDBY_LAN_IP>":
        diff.append("the adguard probe must target each node's own address "
                    "(here %s, standby %s)" % (t_gw, t_sb))
    elif body_gw != body_sb:
        diff.append("script adguard beyond its target and weight")
    if diff:
        print("FAIL the keepalived templates disagree - differing VRRP parameters give two "
              "MASTERs, and differing scripts break the priority order: %s" % ", ".join(diff))
    else:
        print("OK   VRRP version, router id, advert interval, VIP and health scripts agree")
print("DONE")
PARITYPY
)"
  if [[ "${parity}" != *DONE ]]; then
    bad "the standby parity check did not run to completion - unverified, not passed:"
    printf '%s\n' "${parity}" | sed 's/^/      /'
  else
    while IFS= read -r line; do
      case "${line}" in
        OK*)   pass "standby: ${line#OK   }" ;;
        FAIL*) bad "standby: ${line#FAIL }" ;;
      esac
    done <<<"${parity}"
  fi
fi

# ---------------------------------------------------------------------------
# The media VM is selfhost-media, and a port that moves on one side only is a
# route that answers 502 or a published port nothing routes to. Compared here,
# against a sibling checkout, like the standby.
# ---------------------------------------------------------------------------
MEDIA_REPO="${MEDIA_REPO:-${ROOT}/../selfhost-media}"
if [[ ! -f "${MEDIA_REPO}/compose.yaml" || ! -d "${MEDIA_REPO}/stacks" ]]; then
  note "media parity NOT checked — no selfhost-media checkout at ${MEDIA_REPO} (set MEDIA_REPO)"
else
  media="$(PI_LAN_IP="${PI_LAN_IP}" VM_MEDIA_HOST="${VM_MEDIA_HOST}" ADMIN_SUBNET="${ADMIN_SUBNET}" \
           JELLYFIN_OIDC_CLIENT_SECRET="${JELLYFIN_OIDC_CLIENT_SECRET:-}" \
           MEDIA_PROFILES="${MEDIA_PROFILES:-}" \
           AUTHENTIK_DECLARED="${RENDERED}/.authentik.json" KUMA_DECLARED="${RENDERED}/.kuma.json" \
           python3 - "${MEDIA_REPO}" 2>&1 <<'MEDIAPY'
import json, os, pathlib, re, sys
from urllib.parse import urlsplit

repo = pathlib.Path(sys.argv[1])
routes = pathlib.Path("config/templates/traefik/dynamic/media.yaml.tmpl").read_text()
routed = {int(p) for p in re.findall(r"url:\s*'http://\$\{VM_MEDIA_HOST\}:(\d+)'", routes)}

published = {}
for stack in sorted(repo.glob("stacks/*.yaml")):
    text = stack.read_text()
    for port in re.findall(r"(?m)^\s*-\s*[\"']?\$\{VM_MEDIA_HOST(?::\?[^}]*)?\}:(\d+):\d+", text):
        published[int(port)] = stack.name

if not routed:
    print("FAIL media.yaml.tmpl routes no http://${VM_MEDIA_HOST}:<port> - the pattern this check reads has changed")
elif not published:
    print("FAIL %s/stacks publishes nothing on ${VM_MEDIA_HOST} - the pattern this check reads has changed" % repo)
else:
    unrouted = sorted(set(published) - routed)
    dangling = sorted(routed - set(published))
    if unrouted:
        print("FAIL selfhost-media publishes %s with no route here"
              % ", ".join("%d (%s)" % (p, published[p]) for p in unrouted))
    if dangling:
        print("FAIL media.yaml.tmpl routes %s, which selfhost-media does not publish"
              % ", ".join(map(str, dangling)))
    if not unrouted and not dangling:
        print("OK   the %d routed ports are the %d selfhost-media publishes" % (len(routed), len(published)))

# A media monitor is keyed by its service's name there. It has to wait for the
# profile that service runs under, and ask what the service's own healthcheck
# asks, or it reports an optional service down for good, or healthy on a path
# the service does not answer as health.
mine = {p.strip() for p in os.environ["MEDIA_PROFILES"].split(",") if p.strip()}
try:
    import yaml
    declared = json.loads(pathlib.Path(os.environ["KUMA_DECLARED"]).read_text())
except (ImportError, OSError, ValueError):
    declared = None
if not declared:
    print("NOTE the media monitors NOT compared with selfhost-media - PyYAML or the declared monitors are missing")
else:
    watched = dict(declared["monitors"])
    watched.update(declared["skipped"])
    theirs, used = {}, set()
    for stack in sorted(repo.glob("stacks/*.yaml")):
        for name, svc in ((yaml.safe_load(stack.read_text()) or {}).get("services") or {}).items():
            theirs[name] = svc or {}
            used.update((svc or {}).get("profiles") or [])
    wrong, count = [], 0
    for key, m in sorted(watched.items()):
        if m["type"] != "http" or urlsplit(m["url"]).hostname != os.environ["VM_MEDIA_HOST"]:
            continue
        count += 1
        svc = theirs.get(key)
        if svc is None:
            wrong.append("monitor %s asks the media VM, and selfhost-media has no service named %s" % (key, key))
            continue
        runs = svc.get("profiles") or []
        if len(runs) > 1:
            wrong.append("selfhost-media runs %s under %s, and a monitor waits for one profile" % (key, ", ".join(runs)))
        elif (runs[0] if runs else None) != m["profile"]:
            wrong.append("monitor %s waits for %s, and selfhost-media runs %s %s"
                         % (key, "profile " + m["profile"] if m["profile"] else "no profile", key,
                            "under profile " + runs[0] if runs else "whatever the profiles"))
        test = " ".join(str(t) for t in ((svc.get("healthcheck") or {}).get("test") or []))
        health = re.search(r"http://(?:localhost|127\.0\.0\.1):(\d+)(/[^\s'\"|]*)", test)
        url = urlsplit(m["url"])
        if health and (int(health.group(1)), health.group(2)) != (url.port, url.path or "/"):
            wrong.append("monitor %s asks :%s%s, and selfhost-media's healthcheck for %s asks :%s%s"
                         % (key, url.port, url.path or "/", key, health.group(1), health.group(2)))
    unknown = sorted(mine - used)
    if unknown:
        wrong.append("MEDIA_PROFILES names %s, which no selfhost-media service runs under" % ", ".join(unknown))
    for w in wrong:
        print("FAIL " + w)
    if not wrong:
        print("OK   the %d media monitors wait for the profiles their services run under, and ask what their "
              "healthchecks ask" % count)

env = repo / ".env"
if env.is_file():
    theirs = {}
    for line in env.read_text().splitlines():
        m = re.match(r"\s*(PI_LAN_IP|VM_MEDIA_HOST|ADMIN_SUBNET)=(.*)$", line)
        if m:
            theirs[m.group(1)] = re.sub(r"\s+", "", m.group(2).strip().strip("\"'"))
    differ = [k for k in ("PI_LAN_IP", "VM_MEDIA_HOST", "ADMIN_SUBNET")
              if theirs.get(k) != re.sub(r"\s+", "", os.environ[k])]
    if differ:
        print("FAIL %s %s between this .env and selfhost-media's"
              % (", ".join(differ), "differs" if len(differ) == 1 else "differ"))
    else:
        print("OK   PI_LAN_IP, VM_MEDIA_HOST and ADMIN_SUBNET agree with selfhost-media's .env")

    m = re.search(r"(?m)^\s*COMPOSE_PROFILES=(.*)$", env.read_text())
    running = {p.strip() for p in (m.group(1).strip().strip("\"'") if m else "").split(",") if p.strip()}
    if running != mine:
        print("FAIL MEDIA_PROFILES is not selfhost-media's COMPOSE_PROFILES (%s), so Uptime Kuma watches the wrong "
              "optional services" % "; ".join(part for part in (
                  "only here: " + ", ".join(sorted(mine - running)) if mine - running else "",
                  "only there: " + ", ".join(sorted(running - mine)) if running - mine else "") if part))
    else:
        print("OK   MEDIA_PROFILES is selfhost-media's COMPOSE_PROFILES")

    # Jellyfin's client is declared here and configured there, and a mismatch
    # shows only as a failed sign-in. The secret is compared, never printed.
    sso = {}
    for line in env.read_text().splitlines():
        m = re.match(r"\s*(JELLYFIN_SSO_[A-Z_]+)=(.*)$", line)
        if m:
            sso[m.group(1)] = m.group(2).strip()
    declared = pathlib.Path(os.environ.get("AUTHENTIK_DECLARED", ""))
    oidc = (json.loads(declared.read_text()).get("oidc") or {}) if declared.is_file() else {}
    if not oidc:
        print("NOTE selfhost-media's Jellyfin client NOT compared - access.yaml could not be read")
    elif not sso.get("JELLYFIN_SSO_CLIENT_ID") and not sso.get("JELLYFIN_SSO_CLIENT_SECRET"):
        print("NOTE selfhost-media's Jellyfin sign-in is not configured yet: its JELLYFIN_SSO_CLIENT_ID is %s,"
              " and its JELLYFIN_SSO_CLIENT_SECRET this .env's JELLYFIN_OIDC_CLIENT_SECRET" % oidc["client_id"])
    else:
        wrong = []
        if sso.get("JELLYFIN_SSO_CLIENT_ID") != oidc["client_id"]:
            wrong.append("JELLYFIN_SSO_CLIENT_ID is %r, not %r" % (sso.get("JELLYFIN_SSO_CLIENT_ID"), oidc["client_id"]))
        if sso.get("JELLYFIN_SSO_CLIENT_SECRET") != os.environ["JELLYFIN_OIDC_CLIENT_SECRET"]:
            wrong.append("JELLYFIN_SSO_CLIENT_SECRET is not this .env's JELLYFIN_OIDC_CLIENT_SECRET")
        admitted = {b.split(":", 1)[1] for b in oidc["bindings"]}
        for key in ("JELLYFIN_SSO_USER_GROUP", "JELLYFIN_SSO_ADMIN_GROUP"):
            if sso.get(key) and sso[key] not in admitted:
                wrong.append("%s is %s, a group Jellyfin's application does not admit" % (key, sso[key]))
        if wrong:
            print("FAIL selfhost-media's " + "; ".join(wrong))
        else:
            print("OK   selfhost-media's Jellyfin client ID, secret and groups are the ones access.yaml declares")
print("DONE")
MEDIAPY
)"
  if [[ "${media}" != *DONE ]]; then
    bad "the media parity check did not run to completion - unverified, not passed:"
    printf '%s\n' "${media}" | sed 's/^/      /'
  else
    while IFS= read -r line; do
      case "${line}" in
        OK*)   pass "media: ${line#OK   }" ;;
        FAIL*) bad "media: ${line#FAIL }" ;;
        NOTE*) note "media: ${line#NOTE }" ;;
      esac
    done <<<"${media}"
  fi
fi

# From this host, Traefik refuses a script's own connection whatever the
# credentials: with userland-proxy off it arrives from the bridge's address,
# which lan-only answers 403. A script that asks AdGuard's API by its public
# name therefore reports a correct password as a wrong one, as
# adguard-filters.sh and lan-inventory.sh did until they asked gw_dns.
viatraefik="$(grep -lE 'ADGUARD_URL:-https://|--resolve "?dns\.' scripts/*.sh 2>/dev/null |
              grep -vx scripts/validate.sh)"
if [[ -z "${viatraefik}" ]]; then
  pass "no script asks AdGuard's API through Traefik, which answers this host 403"
else
  bad "these scripts ask AdGuard's API through Traefik, which answers this host 403 whatever the password: ${viatraefik//$'\n'/ }"
fi

# timeout runs its command outside the terminal's foreground process group,
# and docker compose exec, docker compose run and docker exec -i read stdin.
# Run from a terminal, as setup.sh is, such a command is stopped by SIGTTIN
# the moment it reads, and lasts until timeout kills it: the authentik step's
# every probe did, taking its whole bound each time. Its stdin must be
# /dev/null or a pipe.
ttyread="$(python3 - scripts/*.sh <<'TTYPY'
import re, sys


def command_from(text, i):
    """From i to where the shell command ends, quotes and continuations followed."""
    quote, j = None, i
    while j < len(text):
        c = text[j]
        if quote:
            if c == quote:
                quote = None
            elif c == "\\" and quote == '"':
                j += 1
        elif c in "'\"":
            quote = c
        elif c == "\\":
            j += 1
        elif c in "\n;|)" or (c == "&" and text[j - 1] not in "<>"):
            return text[i:j]
        j += 1
    return text[i:]


found = []
for path in sys.argv[1:]:
    text = open(path).read()
    pattern = r"(\|[ \t]*)?\btimeout\b(?:[^;&\n]|\\\n)*?\bdocker\s+(?:compose\s+(?:exec|run)\b|exec\s+-[A-Za-z]*i)"
    for m in re.finditer(pattern, text):
        line = text[text.rfind("\n", 0, m.start()) + 1:m.start()]
        if line.lstrip().startswith("#") or m.group(1):
            continue
        if "</dev/null" not in command_from(text, m.start()):
            found.append("%s:%d" % (path, text.count("\n", 0, m.start()) + 1))
print(" ".join(found))
TTYPY
)"
if [[ -z "${ttyread}" ]]; then
  pass "no script runs a docker command that reads stdin under timeout with the terminal on stdin"
else
  bad "these run docker compose exec or run, or docker exec -i, under timeout with the terminal on stdin, which stops them until killed: ${ttyread} (give each </dev/null)"
fi

# ---------------------------------------------------------------------------
# scripts/setup.sh is the install order. A script that is not part of it, and
# not deliberately outside it, is a step someone will forget to run.
# ---------------------------------------------------------------------------
# Deliberately not setup steps: sourced libraries, things other scripts call,
# work the schedule timers run, and operator tools.
outside=(lib.sh render.sh setup.sh backup.sh backup-push.sh restore.sh cache-report.sh check-tags.sh alert.sh client-check.sh lan-inventory.sh failover-ctl.sh standby-sync.sh invite.sh)
uncovered=""
for script in scripts/*.sh; do
  base="$(basename "${script}")"
  [[ " ${outside[*]} " == *" ${base} "* ]] && continue
  grep -q "scripts/${base}" scripts/setup.sh || uncovered+="${base} "
done
if [[ -z "${uncovered}" ]]; then
  pass "setup.sh covers every installer script"
else
  bad "not referenced by setup.sh, and not listed as outside it: ${uncovered}"
fi

# And every script it does name has to exist and be runnable.
while read -r referenced; do
  [[ -n "${referenced}" ]] || continue
  if [[ ! -x "${referenced}" ]]; then
    bad "setup.sh runs ${referenced}, which is missing or not executable"
  fi
done < <(grep -o 'scripts/[A-Za-z0-9_.-]*\.sh' scripts/setup.sh | sort -u)

if [[ ${fail} -eq 0 ]]; then
  echo "All checks passed."
else
  echo "Validation failed."
fi
exit "${fail}"
