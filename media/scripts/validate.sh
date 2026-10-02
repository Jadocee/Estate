#!/usr/bin/env bash
# Pre-flight checks. Run before every change, not just the first; setup.sh
# runs it before it touches the host.
#
# Every check here enforces something AGENTS.md records, and each one can
# fail: a check that could not run says so and never counts as a pass. Do not
# disable a check to make a change pass; change the check, and say why in
# AGENTS.md.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
fail=0

pass() { printf 'OK    %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n' "$1"; fail=1; }
note() { printf 'note  %s\n' "$1"; }

# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
[[ -f .env ]] || { bad ".env is missing - cp .env.example .env, then fill it in"; exit 1; }
load_env "${ROOT}/.env"
command -v python3 >/dev/null || { bad "python3 is required for the checks below"; exit 1; }

KNOWN_PROFILES="flaresolverr subtitles requests unpack declutter music books autobrr stats profilarr tdarr iptv janitorr ldap"

# --- .env as Compose and the scripts both read it -----------------------------
# Compose reads more than KEY=value, and load_env reads nothing else. A quoted
# value, whitespace around it or around '=', a ' #' comment, a carriage return
# or an 'export' is one value in every container and another, or none, in
# every script - the gateway's validate.sh makes the same check for the same
# reason. '$' is refused outright: Compose interpolates it and load_env does
# not.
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
        out.append("%s (line %d) %s: Compose reads it, the scripts skip the line" % (key, n, " and ".join(skipped)))
    elif value[:1] in ('"', "'"):
        out.append("%s (line %d) is quoted: Compose strips the quotes, the scripts keep them" % (key, n))
    elif value != value.strip():
        out.append("%s (line %d) has whitespace around its value: Compose trims it, the scripts keep it" % (key, n))
    elif " #" in value:
        out.append("%s (line %d) has ' #' in it: Compose reads the rest as a comment, the scripts as the value" % (key, n))
    elif "$" in value:
        out.append("%s (line %d) contains '$': Compose interpolates it, the scripts do not" % (key, n))
print("\n".join(out) if out else "CLEAN")
ENVPY
)"
if [[ "${envsyntax}" == CLEAN ]]; then
  pass ".env is plain KEY=value throughout, so Compose and the scripts read the same values"
else
  bad ".env has lines Compose and the scripts read differently - write each as KEY=value, unquoted:"
  printf '%s\n' "${envsyntax}" | sed 's/^/      /'
fi

# --- the values themselves ------------------------------------------------------
values="$(KNOWN_PROFILES="${KNOWN_PROFILES}" python3 - .env <<'VALUES'
import ipaddress, os, re, sys

env = {}
for raw in open(sys.argv[1]):
    m = re.match(r"([A-Za-z_][A-Za-z0-9_]*)=(.*)$", raw.rstrip("\n"))
    if m:
        env[m.group(1)] = m.group(2)
out = []
def fail(msg): out.append("FAIL " + msg)
def note(msg): out.append("NOTE " + msg)
def ok(msg): out.append("OK " + msg)

required = """TZ DOMAIN LAN_IF VM_MEDIA_HOST PI_LAN_IP ADMIN_SUBNET DNS_SERVERS
DATA_ROOT CONFIG_ROOT PUID PGID UMASK COMPOSE_FILE
VPN_SERVICE_PROVIDER WIREGUARD_PRIVATE_KEY WIREGUARD_ADDRESSES VPN_ENDPOINT_PORT
VPN_PORT_FORWARDING QBITTORRENT_USER QBITTORRENT_PASSWORD QBITTORRENT_API_KEY
SONARR_API_KEY RADARR_API_KEY PROWLARR_API_KEY LIDARR_API_KEY BOOKSHELF_API_KEY
JELLYSTAT_DB_PASSWORD JELLYSTAT_JWT_SECRET DISPATCHARR_DB_PASSWORD TDARR_API_KEY
DECLUTTARR_TEST_RUN JANITORR_DRY_RUN BACKUP_DEST BACKUP_KEEP""".split()
missing = [k for k in required if not env.get(k)]
if missing:
    fail("missing or empty in .env: " + ", ".join(missing) +
         (" - ./scripts/setup.sh --from env generates the secrets" if any(k.endswith(("_KEY", "PASSWORD", "SECRET")) for k in missing) else ""))

for k, v in env.items():
    if "example.com" in v or v == "from-your-vpn-provider":
        fail(f"{k} still holds the example's placeholder")

def ip(name):
    try:
        return ipaddress.ip_address(env.get(name, ""))
    except ValueError:
        fail(f"{name}={env.get(name, '')!r} is not an IPv4 address")
        return None

docker_range = ipaddress.ip_network("172.30.0.0/16")
vm, pi = ip("VM_MEDIA_HOST"), ip("PI_LAN_IP")
try:
    admin = ipaddress.ip_network(env.get("ADMIN_SUBNET", ""), strict=True)
except ValueError:
    admin = None
    fail(f"ADMIN_SUBNET={env.get('ADMIN_SUBNET', '')!r} is not a network with its host bits clear")
resolvers = []
for s in env.get("DNS_SERVERS", "").split(","):
    try:
        resolvers.append(ipaddress.ip_address(s.strip()))
    except ValueError:
        fail(f"DNS_SERVERS entry {s!r} is not an address")
if vm and pi and vm == pi:
    fail("VM_MEDIA_HOST and PI_LAN_IP are the same address")
for name, addr in (("VM_MEDIA_HOST", vm), ("PI_LAN_IP", pi), *(("DNS_SERVERS", r) for r in resolvers)):
    if addr and addr in docker_range:
        fail(f"{name} {addr} is inside 172.30.0.0/16, the stack's container networks")
    if addr and not addr.is_private:
        fail(f"{name} {addr} is not a private address")
# The gateway refuses the same overlap from its side: the Pi masquerades to
# PI_LAN_IP, and chain-admin must not admit the host it protects.
if admin and vm and vm in admin:
    fail(f"ADMIN_SUBNET {admin} contains VM_MEDIA_HOST - the gateway's validate.sh rejects that too")
if admin and admin.prefixlen < 24:
    fail(f"ADMIN_SUBNET {admin} is wider than a /24 - SSH would be open to most of the LAN")
if not re.fullmatch(r"[A-Za-z0-9_.-]{1,15}", env.get("LAN_IF", "")):
    fail(f"LAN_IF={env.get('LAN_IF', '')!r} is not an interface name")

for k in ("PUID", "PGID"):
    if not re.fullmatch(r"[1-9][0-9]{2,5}", env.get(k, "")):
        fail(f"{k} must be a numeric ID of 100 or more, not root's")
if env.get("UMASK") not in ("002", "022", "027", "007"):
    fail(f"UMASK={env.get('UMASK')!r} - use 002, so the stack's group can write what any member writes")
for k in ("DATA_ROOT", "CONFIG_ROOT", "BACKUP_DEST"):
    v = env.get(k, "")
    if v and (not v.startswith("/") or v.rstrip("/") in ("", "/srv", "/mnt", "/home", "/var")):
        fail(f"{k}={v!r} must be an absolute directory of its own")
if env.get("DATA_ROOT") and env.get("CONFIG_ROOT") and (
        env["CONFIG_ROOT"].startswith(env["DATA_ROOT"].rstrip("/") + "/") or
        env["DATA_ROOT"].startswith(env["CONFIG_ROOT"].rstrip("/") + "/")):
    fail("DATA_ROOT and CONFIG_ROOT are nested; the library would be inside the backup, or the reverse")
if not re.fullmatch(r"[1-9][0-9]*", env.get("BACKUP_KEEP", "")):
    fail("BACKUP_KEEP must be a positive number of archives")

# --- the VPN --------------------------------------------------------------------
provider = env.get("VPN_SERVICE_PROVIDER", "")
port = env.get("VPN_ENDPOINT_PORT", "")
if not re.fullmatch(r"[1-9][0-9]{0,4}", port) or int(port) > 65535:
    fail(f"VPN_ENDPOINT_PORT={port!r} is not a port")
elif port in ("53", "853"):
    fail(f"VPN_ENDPOINT_PORT {port} is a DNS port: the second kill switch would then let DNS off the VPN bridge")
wep = env.get("WIREGUARD_ENDPOINT_PORT", "")
if wep and wep != port:
    fail(f"WIREGUARD_ENDPOINT_PORT {wep} differs from VPN_ENDPOINT_PORT {port}: gluetun would dial one port and the firewall admit another")
if wep and provider in ("fastestvpn", "nordvpn", "protonvpn", "surfshark"):
    fail(f"gluetun v3.41 refuses WIREGUARD_ENDPOINT_PORT for {provider}; leave it empty")
if provider == "custom":
    for k in ("WIREGUARD_ENDPOINT_IP", "WIREGUARD_ENDPOINT_PORT", "WIREGUARD_PUBLIC_KEY"):
        if not env.get(k):
            fail(f"VPN_SERVICE_PROVIDER=custom needs {k}")
if env.get("VPN_PORT_FORWARDING") not in ("on", "off"):
    fail("VPN_PORT_FORWARDING must be on or off")
if env.get("VPN_PORT_FORWARDING") == "on" and env.get("FIREWALL_VPN_INPUT_PORTS"):
    fail("VPN_PORT_FORWARDING=on and FIREWALL_VPN_INPUT_PORTS are two answers to one question; choose one")
if env.get("FIREWALL_VPN_INPUT_PORTS") and env.get("TORRENT_PORT") != env.get("FIREWALL_VPN_INPUT_PORTS"):
    fail("a static forwarded port must also be qBittorrent's: set TORRENT_PORT to FIREWALL_VPN_INPUT_PORTS")
for s in filter(None, (x.strip() for x in env.get("FIREWALL_OUTBOUND_SUBNETS", "").split(","))):
    try:
        net = ipaddress.ip_network(s, strict=True)
    except ValueError:
        fail(f"FIREWALL_OUTBOUND_SUBNETS entry {s!r} is not a network")
        continue
    if net.prefixlen != 32:
        fail(f"FIREWALL_OUTBOUND_SUBNETS entry {s} is not a /32 - a download client gets one host, never a range")
    if pi and pi in net or any(r in net for r in resolvers):
        fail(f"FIREWALL_OUTBOUND_SUBNETS entry {s} is a resolver - the namespace would have a DNS path outside the tunnel")

# --- secrets --------------------------------------------------------------------
for k in ("SONARR_API_KEY", "RADARR_API_KEY", "PROWLARR_API_KEY", "LIDARR_API_KEY", "BOOKSHELF_API_KEY"):
    if env.get(k) and not re.fullmatch(r"[0-9a-f]{32}", env[k]):
        fail(f"{k} is not 32 lowercase hex characters, the form the *arrs generate")
keys = [env.get(k) for k in ("SONARR_API_KEY", "RADARR_API_KEY", "PROWLARR_API_KEY", "LIDARR_API_KEY", "BOOKSHELF_API_KEY") if env.get(k)]
if len(keys) != len(set(keys)):
    fail("two *arr API keys are the same; each app must be revocable on its own")
if env.get("TDARR_API_KEY") and not re.fullmatch(r"tapi_[0-9a-f]{32}", env["TDARR_API_KEY"]):
    fail("TDARR_API_KEY must be tapi_ and 32 hex characters, the form setup.sh generates")
if env.get("QBITTORRENT_API_KEY") and not re.fullmatch(r"qbt_[A-Za-z0-9]{28}", env["QBITTORRENT_API_KEY"]):
    fail("QBITTORRENT_API_KEY must be qbt_ and 28 letters or digits - qBittorrent 5.2.3 refuses any other shape")
# These travel inside double-quoted YAML and TOML strings in the rendered
# configurations, where a quote or a backslash would end or escape them.
for k in ("QBITTORRENT_PASSWORD", "QBITTORRENT_USER", "JANITORR_JELLYFIN_PASSWORD", "JANITORR_JELLYFIN_USER"):
    if env.get(k) and re.search(r'["\\\s]', env[k]):
        fail(f"{k} contains a quote, a backslash or whitespace, which the rendered configurations cannot carry")
for k in ("QBITTORRENT_PASSWORD", "JELLYSTAT_DB_PASSWORD", "DISPATCHARR_DB_PASSWORD"):
    if env.get(k) and len(env[k]) < 16:
        fail(f"{k} is shorter than 16 characters")
if env.get("JELLYSTAT_JWT_SECRET") and len(env["JELLYSTAT_JWT_SECRET"]) < 32:
    fail("JELLYSTAT_JWT_SECRET is shorter than 32 characters")
if env.get("JELLYFIN_INTRO_SKIPPER", "true") not in ("true", "false"):
    fail("JELLYFIN_INTRO_SKIPPER must be true or false")
seed_ratio = env.get("QBITTORRENT_SEED_RATIO", "0")
if seed_ratio and not re.fullmatch(r"[0-9]+(\.[0-9]+)?", seed_ratio):
    fail("QBITTORRENT_SEED_RATIO must be a share ratio such as 0 or 1.5, or empty for no limit")
elif not seed_ratio:
    note("QBITTORRENT_SEED_RATIO is empty: qBittorrent seeds every torrent without limit")
for k in ("DECLUTTARR_TEST_RUN", "JANITORR_DRY_RUN"):
    if env.get(k) not in ("true", "false"):
        fail(f"{k} must be true or false")

# --- profiles -------------------------------------------------------------------
known = set(os.environ["KNOWN_PROFILES"].split())
profiles = [p.strip() for p in env.get("COMPOSE_PROFILES", "").split(",") if p.strip()]
for p in profiles:
    if p == "invites":
        fail("COMPOSE_PROFILES names 'invites', and Wizarr is gone: the gateway's make invite makes the link now")
    elif p not in known:
        fail(f"COMPOSE_PROFILES names {p!r}, which no service carries - a typo starts nothing and says nothing")
if "janitorr" in profiles:
    need = ["JELLYFIN_API_KEY", "JANITORR_JELLYFIN_USER", "JANITORR_JELLYFIN_PASSWORD"]
    need += ["SEERR_API_KEY"] if "requests" in profiles else []
    need += ["JELLYSTAT_API_KEY"] if "stats" in profiles else []
    lacking = [k for k in need if not env.get(k)]
    if lacking:
        fail("the janitorr profile needs " + ", ".join(lacking) + " - each is created in its app after a first start")
    if env.get("JANITORR_DRY_RUN") == "false":
        note("Janitorr is live: it deletes media on the schedule in config/templates/janitorr")
if "ldap" in profiles and not env.get("AUTHENTIK_LDAP_TOKEN"):
    fail("the ldap profile needs AUTHENTIK_LDAP_TOKEN, from the LDAP outpost in Authentik on the Pi")

# --- single sign-on -----------------------------------------------------------------
# The secret is the switch: the client ID is fixed by the gateway's blueprint
# and ships filled in, while the secret exists only once the gateway made it.
sso = bool(env.get("JELLYFIN_SSO_CLIENT_SECRET"))
if sso and not env.get("JELLYFIN_SSO_CLIENT_ID"):
    fail("JELLYFIN_SSO_CLIENT_SECRET is set without JELLYFIN_SSO_CLIENT_ID, which is 'jellyfin' unless the gateway's access.yaml says otherwise")
elif sso and not env.get("JELLYFIN_API_KEY"):
    fail("single sign-on needs JELLYFIN_API_KEY: jellyfin-sso.sh configures the plugin through Jellyfin's API")
for k in ("JELLYFIN_SSO_CLIENT_ID", "JELLYFIN_SSO_CLIENT_SECRET"):
    if env.get(k) and re.search(r'["\\\s]', env[k]):
        fail(f"{k} contains a quote, a backslash or whitespace, which no Authentik client credential has")
for k in ("JELLYFIN_SSO_USER_GROUP", "JELLYFIN_SSO_ADMIN_GROUP") if sso else ():
    if not re.fullmatch(r"[A-Za-z0-9._-]+", env.get(k, "")):
        fail(f"{k} must be an Authentik group name of letters, digits, '.', '_' or '-'")
if sso and env.get("JELLYFIN_SSO_USER_GROUP") == env.get("JELLYFIN_SSO_ADMIN_GROUP"):
    fail("JELLYFIN_SSO_USER_GROUP and JELLYFIN_SSO_ADMIN_GROUP are one group, which makes every household member an administrator")
if "declutter" in profiles and env.get("DECLUTTARR_TEST_RUN") == "true":
    note("Decluttarr runs in test mode: it logs what it would remove and removes nothing")

files = env.get("COMPOSE_FILE", "").split(":")
if not files or files[0] != "compose.yaml":
    fail("COMPOSE_FILE must start with compose.yaml")
for f in files:
    if f and not os.path.isfile(f):
        fail(f"COMPOSE_FILE names {f}, which does not exist")
if "compose.gpu-intel.yaml" in files and "compose.gpu-nvidia.yaml" in files:
    fail("COMPOSE_FILE names both GPU files; a VM passes one kind through")

# --- transcoding on an NVIDIA card ------------------------------------------------
# jellyfin-transcode.sh proves each name on the card before Jellyfin is told of
# it; these are the names it knows. A 10-bit or range-extension name widens a
# codec Jellyfin already decodes there, and H.264 is what it always encodes.
if "compose.gpu-nvidia.yaml" in files:
    names = {"JELLYFIN_HW_DECODE": ("h264", "hevc", "hevc-10bit", "hevc-rext", "hevc-rext-12bit", "mpeg2video",
                                    "mpeg4", "vc1", "vp8", "vp9", "vp9-10bit", "av1"),
             "JELLYFIN_HW_ENCODE": ("h264", "hevc", "av1")}
    lists = {}
    for k, allowed in names.items():
        if k not in env:
            fail(f"{k} is missing, and compose.gpu-nvidia.yaml needs it: .env.example has a GTX 1070 Ti's list")
            continue
        lists[k] = [c for c in env[k].split(",") if c]
        for c in lists[k]:
            if c not in allowed:
                fail(f"{k} names {c!r}; the names are " + " ".join(allowed))
    dec = lists.get("JELLYFIN_HW_DECODE", [])
    if "JELLYFIN_HW_ENCODE" in lists and "h264" not in lists["JELLYFIN_HW_ENCODE"]:
        fail("JELLYFIN_HW_ENCODE must name h264: once Jellyfin encodes on the card, H.264 is what it always encodes")
    for wide, base in (("hevc-10bit", "hevc"), ("hevc-rext", "hevc"), ("hevc-rext-12bit", "hevc"), ("vp9-10bit", "vp9")):
        if wide in dec and base not in dec:
            fail(f"JELLYFIN_HW_DECODE names {wide} without {base}, the codec it widens")

print("\n".join(out) if out else "CLEAN")
VALUES
)"
if [[ "${values}" == CLEAN ]]; then
  pass "addresses, VPN settings, secrets and profiles are consistent"
else
  while IFS= read -r line; do
    case "${line}" in
      "FAIL "*) bad "${line#FAIL }" ;;
      "NOTE "*) note "${line#NOTE }" ;;
      *) note "${line}" ;;
    esac
  done <<<"${values}"
fi

# --- rendering --------------------------------------------------------------
# Every tree renders with the real values, and once more with every profile on
# and stand-in tokens, so a template error on a path that is off today cannot
# wait until the day it is switched on.
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
if render_out="$(render_trees "${ROOT}" "${work}/real" nftables decluttarr unpackerr janitorr 2>&1)"; then
  pass "every template renders with this .env"
else
  bad "a template does not render with this .env:"
  printf '%s\n' "${render_out}" | grep ERROR | sed 's/^/      /'
fi
all_profiles="$(tr ' ' ',' <<<"${KNOWN_PROFILES}")"
if render_all="$(COMPOSE_PROFILES="${all_profiles}" JELLYFIN_API_KEY=stand-in SEERR_API_KEY=stand-in \
      JELLYSTAT_API_KEY=stand-in JANITORR_JELLYFIN_USER=stand-in JANITORR_JELLYFIN_PASSWORD=stand-in \
      render_trees "${ROOT}" "${work}/all" decluttarr unpackerr janitorr 2>&1)"; then
  pass "every template renders with every profile on"
else
  bad "a template fails with every profile on:"
  printf '%s\n' "${render_all}" | grep ERROR | sed 's/^/      /'
fi
if command -v yq >/dev/null; then
  for f in "${work}"/all/decluttarr/config.yaml "${work}"/all/janitorr/application.yml; do
    [[ -f "${f}" ]] && ! yq '.' "${f}" >/dev/null 2>&1 && bad "${f#"${work}"/all/} is not valid YAML once rendered"
  done
fi
python3 - "${work}/all/unpackerr/unpackerr.conf" <<'TOML' || bad "unpackerr.conf is not valid TOML once rendered"
import sys
try:
    import tomllib
except ImportError:
    sys.exit(0)
tomllib.load(open(sys.argv[1], "rb"))
TOML

# A template may only use what render.sh substitutes, and a container-side
# template only what config-render is given.
drift="$(python3 - <<'DRIFT'
import re, glob
vars_ = set(re.search(r"VARS='([^']*)'", open("scripts/render.sh").read()).group(1).split())
stack = open("stacks/automation.yaml").read()
block = stack[stack.index("config-render:"):stack.index("unpackerr:")]
given = set(re.findall(r"^\s{6}([A-Z_]+):", block, re.M))
out = []
for tmpl in sorted(glob.glob("config/templates/**/*.tmpl", recursive=True)):
    used = set(re.findall(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}", open(tmpl).read()))
    for v in sorted(used - vars_):
        out.append(f"{tmpl} uses ${{{v}}}, which is not in VARS in scripts/render.sh")
    if "/nftables/" not in tmpl:
        for v in sorted(used - given):
            out.append(f"{tmpl} uses ${{{v}}}, which config-render's environment does not pass")
print("\n".join(out))
DRIFT
)"
[[ -z "${drift}" ]] && pass "every template variable is in render.sh's VARS and config-render's environment" \
  || { bad "template variables have drifted:"; printf '%s\n' "${drift}" | sed 's/^/      /'; }

# --- the firewall -----------------------------------------------------------
# nft -c needs a netlink socket even to parse. An unprivileged user namespace
# is enough on Debian 13; otherwise root, or passwordless sudo.
nft_file="${work}/real/nftables/media.nft"
if [[ ! -f "${nft_file}" ]]; then
  bad "the firewall did not render - its syntax was NOT checked"
elif ! command -v nft >/dev/null; then
  note "nft is not installed here - the firewall's syntax was NOT checked"
else
  if [[ $EUID -eq 0 ]]; then
    nft_out="$(nft -c -f "${nft_file}" 2>&1)"; nft_rc=$?
  elif unshare -rn true 2>/dev/null; then
    nft_out="$(unshare -rn nft -c -f "${nft_file}" 2>&1)"; nft_rc=$?
  elif sudo -n true 2>/dev/null; then
    nft_out="$(sudo -n nft -c -f "${nft_file}" 2>&1)"; nft_rc=$?
  else
    nft_rc=200
  fi
  case "${nft_rc}" in
    0) pass "the firewall parses (nft -c)" ;;
    200) note "the firewall's syntax was NOT checked - nft -c needs root, a user namespace or sudo" ;;
    *) bad "the firewall does not parse:"; printf '%s\n' "${nft_out}" | sed 's/^/      /' ;;
  esac
fi

# --- Compose ----------------------------------------------------------------
if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
  bad "docker compose is not available - the stack was NOT checked"
else
  if cfg_out="$(docker compose config -q 2>&1)"; then
    pass "docker compose config accepts the stack with this .env"
  else
    bad "docker compose config rejects the stack:"; printf '%s\n' "${cfg_out}" | sed 's/^/      /'
  fi
  if COMPOSE_PROFILES="${all_profiles}" AUTHENTIK_LDAP_TOKEN=stand-in \
       docker compose -f compose.yaml -f compose.gpu-intel.yaml config --format json > "${work}/all.json" 2>"${work}/all.err" &&
     COMPOSE_PROFILES="${all_profiles}" AUTHENTIK_LDAP_TOKEN=stand-in \
       docker compose -f compose.yaml -f compose.gpu-nvidia.yaml config --format json > "${work}/nvidia.json" 2>>"${work}/all.err"; then
    pass "the stack resolves with every profile and either GPU file"
  else
    bad "the stack does not resolve with every profile on:"; sed 's/^/      /' "${work}/all.err"
  fi
fi

# --- invariants, on the fully resolved model --------------------------------
if [[ -s "${work}/all.json" ]]; then
  invariants="$(NETWORKS="$(printf '%s\n' "${MEDIA_NETWORKS[@]}")" VM_MEDIA_HOST="${VM_MEDIA_HOST:-}" \
      DATA_ROOT="${DATA_ROOT:-}" python3 - "${work}/all.json" config/templates/nftables/media.nft.tmpl <<'INVARIANTS'
import ipaddress, json, os, re, sys

model = json.load(open(sys.argv[1]))
nft = open(sys.argv[2]).read()
services = model["services"]
data_root = os.environ["DATA_ROOT"].rstrip("/")
vm = os.environ["VM_MEDIA_HOST"]
out = []
def fail(msg): out.append(msg)

declared = {}
for line in os.environ["NETWORKS"].splitlines():
    name, subnet, rng, internal, bridge = line.split("|")
    declared[name] = (ipaddress.ip_network(subnet), ipaddress.ip_network(rng), internal == "true", bridge)

# Networks: all external, all declared, and the firewall names every bridge.
for key, net in model.get("networks", {}).items():
    if not net.get("external"):
        fail(f"network {key} is not external - host-prep.sh creates every network, with its bridge name pinned")
    elif net.get("name") not in declared:
        fail(f"network {net.get('name')} is not in MEDIA_NETWORKS in scripts/lib.sh")
for name, (_, _, _, bridge) in declared.items():
    if f'"{bridge}"' not in nft:
        fail(f"the firewall template never names bridge {bridge} ({name}), so it would drop that network's traffic as undeclared")
named = set(re.findall(r'"(media-[a-z]+)"', nft))
extra = named - {b for *_, b in declared.values()}
if extra:
    fail("the firewall names bridges no network uses: " + ", ".join(sorted(extra)))

namespace = {n for n, s in services.items() if s.get("network_mode") == "service:gluetun"}
gluetun = services.get("gluetun", {})
aliases = set((gluetun.get("networks", {}).get("apps") or {}).get("aliases") or [])

for name, s in sorted(services.items()):
    where = f"service {name}"
    mode = s.get("network_mode")
    if not mode and (not s.get("networks") or "default" in s.get("networks", {})):
        fail(f"{where} declares no networks, so Compose puts it on the project default - an undeclared bridge the firewall drops")
    if mode and mode not in ("service:gluetun", "none"):
        fail(f"{where} uses network_mode {mode}")
    if "no-new-privileges:true" not in (s.get("security_opt") or []):
        fail(f"{where} lacks no-new-privileges")
    if s.get("privileged"):
        fail(f"{where} is privileged")
    for v in s.get("volumes") or []:
        if "docker.sock" in (v.get("source") or ""):
            fail(f"{where} mounts the Docker socket")
    image = s.get("image", "")
    if not re.match(r"^(ghcr\.io|docker\.io)/[^:@]+:[^:@]+$", image) or image.endswith((":latest", ":stable", ":develop")):
        fail(f"{where} image {image!r} is not an exact tag on an explicit registry")
    for p in s.get("ports") or []:
        if p.get("host_ip") != vm:
            fail(f"{where} publishes {p.get('published')} on {p.get('host_ip') or 'every address'}, not VM_MEDIA_HOST")
    env = s.get("environment") or {}
    for key, value in env.items():
        if key.endswith("__AUTH__REQUIRED") and value != "Enabled":
            fail(f"{where} sets {key}={value} - every request here comes from PI_LAN_IP, which is a local address to it")
        if key.endswith("__AUTH__METHOD") and value != "Forms":
            fail(f"{where} sets {key}={value}; External would trust the proxy that WireGuard peers also appear as")
    arr = [k for k in env if k.endswith("__AUTH__APIKEY")]
    if arr and not ({k.replace("APIKEY", "METHOD") for k in arr} <= set(env) and {k.replace("APIKEY", "REQUIRED") for k in arr} <= set(env)):
        fail(f"{where} pins its API key but not its authentication method and requirement")
    if name in namespace:
        dep = (s.get("depends_on") or {}).get("gluetun") or {}
        if dep.get("condition") != "service_healthy" or not dep.get("restart"):
            fail(f"{where} shares gluetun's namespace without depends_on gluetun service_healthy, restart: true")
        if name not in aliases:
            fail(f"{where} is in the namespace but gluetun's apps network has no alias for it")
        if s.get("ports"):
            fail(f"{where} publishes ports itself; in the namespace they belong to gluetun")
    for net, cfg in (s.get("networks") or {}).items():
        addr = (cfg or {}).get("ipv4_address")
        if addr:
            subnet, rng, _, _ = declared[model["networks"][net]["name"]]
            a = ipaddress.ip_address(addr)
            if a not in subnet or a in rng:
                fail(f"{where} fixes {addr}, which is outside {subnet} or inside its dynamic range {rng}")
            if addr not in nft:
                fail(f"{where} has the fixed address {addr}, which the firewall never mentions")

# gluetun: the tunnel's own guarantees.
genv = gluetun.get("environment") or {}
want = {"DNS_SERVER": "on", "DNS_UPSTREAM_RESOLVER_TYPE": "dot", "VPN_TYPE": "wireguard",
        "HTTP_CONTROL_SERVER_ADDRESS": "127.0.0.1:8000"}
for k, v in want.items():
    if genv.get(k) != v:
        fail(f"gluetun's {k} is {genv.get(k)!r}, not {v!r}")
if "DOT" in genv:
    fail("gluetun sets DOT, a retro alias for DNS_SERVER at v3.41 - use DNS_SERVER")
mounts = {v.get("target") for v in gluetun.get("volumes") or []}
for target in ("/gluetun-auth/config.toml", "/iptables/post-rules.txt"):
    if target not in mounts:
        fail(f"gluetun does not mount {target}")
for s in filter(None, genv.get("FIREWALL_OUTBOUND_SUBNETS", "").split(",")):
    if not s.endswith("/32"):
        fail(f"gluetun's outbound subnet {s} is not a /32")

# The one-filesystem layout: the *arrs see the whole tree at /data, the
# download side sees only torrents, and Jellyfin reads the library only.
def binds(name):
    return {(v.get("source", "").rstrip("/"), v.get("target"), v.get("read_only", False))
            for v in services.get(name, {}).get("volumes") or [] if v.get("type") == "bind"}
for arr in ("sonarr", "radarr", "lidarr", "bookshelf"):
    if arr in services and (data_root, "/data", False) not in binds(arr):
        fail(f"{arr} does not mount DATA_ROOT at /data - imports would copy, or not find the download")
for dl in ("qbittorrent", "unpackerr"):
    if dl in services and (data_root + "/torrents", "/data/torrents", False) not in binds(dl):
        fail(f"{dl} does not mount DATA_ROOT/torrents at /data/torrents")
if "jellyfin" in services and (data_root + "/media", "/data/media", True) not in binds("jellyfin"):
    fail("jellyfin does not mount DATA_ROOT/media read-only at /data/media")

print("\n".join(out))
INVARIANTS
)"
  if [[ -z "${invariants}" ]]; then
    pass "invariants hold: networks, namespace, publishing, images, authentication, tunnel, layout"
  else
    bad "invariants broken:"
    printf '%s\n' "${invariants}" | sed 's/^/      /'
  fi
else
  bad "the resolved model is empty - the invariants were NOT checked"
fi

# --- the NVIDIA file ------------------------------------------------------------
# jellyfin-transcode.sh proves the card through what this grants Jellyfin:
# video for NVDEC and NVENC, compute for the CUDA filters, utility for
# nvidia-smi, and a device request Docker serves through the toolkit.
if [[ -s "${work}/nvidia.json" ]]; then
  nvidia="$(python3 - "${work}/nvidia.json" <<'NVIDIA'
import json, sys
s = json.load(open(sys.argv[1]))["services"]["jellyfin"]
caps = set(((s.get("environment") or {}).get("NVIDIA_DRIVER_CAPABILITIES") or "").split(","))
lack = [] if "all" in caps else sorted({"compute", "video", "utility"} - caps)
devices = (((s.get("deploy") or {}).get("resources") or {}).get("reservations") or {}).get("devices") or []
out = ["NVIDIA_DRIVER_CAPABILITIES lacks " + ", ".join(lack)] if lack else []
if not any(d.get("driver") == "nvidia" and "gpu" in (d.get("capabilities") or []) for d in devices):
    out.append("no device request for an nvidia gpu")
print("; ".join(out))
NVIDIA
)"
  if [[ -z "${nvidia}" ]]; then
    pass "compose.gpu-nvidia.yaml gives Jellyfin the card, with the video, compute and utility capabilities"
  else
    bad "compose.gpu-nvidia.yaml, for jellyfin: ${nvidia}"
  fi
else
  bad "compose.gpu-nvidia.yaml did not resolve - Jellyfin's access to the card was NOT checked"
fi

# --- Jellyfin's plugins ---------------------------------------------------------
# Each Intro Skipper build targets one Jellyfin release. Jellyfin refuses a
# build for a newer release, and one for an older release line may load and
# then fail, so moving the Jellyfin tag alone would leave the plugin unloaded.
abi="$(python3 - <<'ABI'
import re
script = open("scripts/jellyfin-plugins.sh").read()
pin = re.search(r"(?m)^INTRO_SKIPPER_ABI=(\d+)\.(\d+)\.(\d+)\.\d+$", script)
tag = re.search(r"linuxserver/jellyfin:(\d+)\.(\d+)\.(\d+)", open("stacks/library.yaml").read())
if not pin or not tag:
    print("INTRO_SKIPPER_ABI in scripts/jellyfin-plugins.sh, or Jellyfin's tag in stacks/library.yaml, could not be read")
else:
    want, have = tuple(map(int, pin.groups())), tuple(map(int, tag.groups()))
    if want[:2] != have[:2] or want > have:
        print("Intro Skipper's pinned build targets Jellyfin %s, and the image is %s - move INTRO_SKIPPER_VERSION,"
              " its SHA-256 and INTRO_SKIPPER_ABI with the Jellyfin pin" % (".".join(map(str, want)), ".".join(map(str, have))))
ABI
)"
if [[ -z "${abi}" ]]; then
  pass "Intro Skipper's pinned build is one the pinned Jellyfin loads"
else
  bad "${abi}"
fi

# --- scripts ----------------------------------------------------------------
for f in scripts/*.sh config/static/gluetun/qbittorrent-port.sh; do
  if [[ "${f}" == */render.sh || "${f}" == */qbittorrent-port.sh ]]; then
    sh -n "${f}" || bad "${f} does not parse as POSIX sh"
  else
    bash -n "${f}" || bad "${f} does not parse"
  fi
done
if command -v shellcheck >/dev/null; then
  if sc="$(shellcheck -x -S warning scripts/*.sh config/static/gluetun/qbittorrent-port.sh 2>&1)"; then
    pass "shellcheck finds nothing at warning level"
  else
    bad "shellcheck:"; printf '%s\n' "${sc}" | sed 's/^/      /'
  fi
else
  note "shellcheck is not installed - the scripts were only parsed"
fi
# A script nobody runs is worse than none: each is a setup.sh step, a unit
# schedule.sh installs, or a tool listed here as run by hand.
outside=(lib.sh render.sh validate.sh check-tags.sh restore.sh)
for f in scripts/*.sh; do
  base="$(basename "${f}")"
  printf '%s\n' "${outside[@]}" | grep -qx "${base}" && continue
  grep -q "${base}" scripts/setup.sh scripts/schedule.sh || bad "${base} is neither a setup.sh step, a scheduled unit nor listed as run by hand"
done

exit "${fail}"
