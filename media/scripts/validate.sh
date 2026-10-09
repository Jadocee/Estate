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
fw_values="$(firewall_values)" ||
  fw_values="firewall_values in scripts/lib.sh did not run - LAN_IF, PI_LAN_IP, ADMIN_SUBNET, DNS_SERVERS and VPN_ENDPOINT_PORT were NOT checked"
values="$(FIREWALL_VALUES="${fw_values}" KNOWN_PROFILES="${KNOWN_PROFILES}" QBT_USER_REFUSED="${QBT_USER_REFUSED}" \
          python3 - .env <<'VALUES'
import ipaddress, os, re, sys

env = {}
for raw in open(sys.argv[1]):
    m = re.match(r"([A-Za-z_][A-Za-z0-9_]*)=(.*)$", raw.rstrip("\n"))
    if m:
        env[m.group(1)] = m.group(2)
# The five values the firewall is rendered from are judged by lib.sh's
# firewall_values, which firewall.sh runs too; below they are only related to
# the rest.
out = ["FAIL " + line for line in os.environ["FIREWALL_VALUES"].splitlines()]
def fail(msg): out.append("FAIL " + msg)
def note(msg): out.append("NOTE " + msg)
def ok(msg): out.append("OK " + msg)

required = """TZ DOMAIN LAN_IF VM_MEDIA_HOST PI_LAN_IP ADMIN_SUBNET DNS_SERVERS
DATA_ROOT CONFIG_ROOT PUID PGID UMASK COMPOSE_FILE
VPN_SERVICE_PROVIDER WIREGUARD_PRIVATE_KEY WIREGUARD_ADDRESSES VPN_ENDPOINT_PORT
VPN_PORT_FORWARDING QBITTORRENT_USER QBITTORRENT_PASSWORD QBITTORRENT_API_KEY
SONARR_API_KEY RADARR_API_KEY PROWLARR_API_KEY LIDARR_API_KEY BOOKSHELF_API_KEY
JELLYSTAT_DB_PASSWORD JELLYSTAT_JWT_SECRET DISPATCHARR_DB_PASSWORD TDARR_API_KEY
HOMARR_SECRET_ENCRYPTION_KEY DECLUTTARR_TEST_RUN JANITORR_DRY_RUN BACKUP_DEST BACKUP_KEEP""".split()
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

def parsed(make, value):
    try:
        return make(value)
    except ValueError:
        return None

docker_range = ipaddress.ip_network("172.30.0.0/16")
vm = ip("VM_MEDIA_HOST")
pi = parsed(ipaddress.IPv4Address, env.get("PI_LAN_IP", ""))
admin = parsed(lambda v: ipaddress.IPv4Network(v, strict=True), env.get("ADMIN_SUBNET", ""))
resolvers = [r for r in (parsed(ipaddress.IPv4Address, s.strip()) for s in env.get("DNS_SERVERS", "").split(",")) if r]
if vm and pi and vm == pi:
    fail("VM_MEDIA_HOST and PI_LAN_IP are the same address")
if vm and vm in docker_range:
    fail(f"VM_MEDIA_HOST {vm} is inside 172.30.0.0/16, the stack's container networks")
if vm and not vm.is_private:
    fail(f"VM_MEDIA_HOST {vm} is not a private address")
elif vm and (vm.is_unspecified or vm.is_loopback or vm.is_link_local or vm.is_reserved):
    fail(f"VM_MEDIA_HOST {vm} is not a LAN host's address: it is unspecified, loopback, link-local or reserved")
# The gateway refuses the same overlap from its side: the Pi masquerades to
# PI_LAN_IP, and chain-admin must not admit the host it protects.
if admin and vm and vm in admin:
    fail(f"ADMIN_SUBNET {admin} contains VM_MEDIA_HOST - the gateway's validate.sh rejects that too")

for k in ("PUID", "PGID"):
    if not re.fullmatch(r"[1-9][0-9]{2,5}", env.get(k, "")):
        fail(f"{k} must be a numeric ID of 100 or more, not root's")
if env.get("UMASK") not in ("002", "022", "027", "007"):
    fail(f"UMASK={env.get('UMASK')!r} - use 002, so the stack's group can write what any member writes")
for k in ("DATA_ROOT", "CONFIG_ROOT", "BACKUP_DEST"):
    v = env.get(k, "")
    if v and (not v.startswith("/") or v.rstrip("/") in ("", "/srv", "/mnt", "/home", "/var")):
        fail(f"{k}={v!r} must be an absolute directory of its own")
def within(path, root):
    path, root = os.path.normpath(path), os.path.normpath(root)
    return path == root or path.startswith(root + "/")
data, config, dest = (env.get(k, "") for k in ("DATA_ROOT", "CONFIG_ROOT", "BACKUP_DEST"))
if data and config and (within(config, data) or within(data, config)):
    fail("DATA_ROOT and CONFIG_ROOT are one tree or nested; the library would be inside the backup, or the reverse")
if dest and config and within(dest, config):
    fail(f"BACKUP_DEST={dest!r} is inside CONFIG_ROOT, which backup.sh archives whole - each archive would hold every earlier one")
if dest and data and within(dest, data):
    fail(f"BACKUP_DEST={dest!r} is inside DATA_ROOT, which every *arr mounts whole - each would read every app's keys")
# backup.sh's prune, the drill's choice and the sweep of a killed run's files
# each list it with find, which does not follow a link it starts from.
if dest and os.path.islink(dest.rstrip("/")):
    fail(f"BACKUP_DEST={dest!r} is a link: the prune, the drill and the sweep would find nothing in it - "
         "name the directory it points to")
if not re.fullmatch(r"[1-9][0-9]*", env.get("BACKUP_KEEP", "")):
    fail("BACKUP_KEEP must be a positive number of archives")

# --- the VPN --------------------------------------------------------------------
# gluetun v3.41.3 lowercases the name before it reads it (settings/provider.go).
provider = env.get("VPN_SERVICE_PROVIDER", "").lower()
port = env.get("VPN_ENDPOINT_PORT", "")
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
    fail("QBITTORRENT_API_KEY must be qbt_ and 28 letters or digits - qBittorrent 5.2.4 refuses any other shape")
if env.get("AUTOBRR_API_KEY") and not re.fullmatch(r"[0-9a-f]{32}", env["AUTOBRR_API_KEY"]):
    fail("AUTOBRR_API_KEY is not 32 lowercase hex characters, the form autobrr makes its keys in (Settings, API keys)")
if env.get("BAZARR_API_KEY") and not re.fullmatch(r"[0-9a-f]{32}", env["BAZARR_API_KEY"]):
    fail("BAZARR_API_KEY is not 32 lowercase hex characters, the form Bazarr makes its key in (Settings, General, Security)")
if env.get("HOMARR_SECRET_ENCRYPTION_KEY") and not re.fullmatch(r"[0-9a-f]{64}", env["HOMARR_SECRET_ENCRYPTION_KEY"]):
    fail("HOMARR_SECRET_ENCRYPTION_KEY is not 64 lowercase hex characters, the form setup.sh generates;"
         " Homarr refuses a key that is not 64 hex characters")
if env.get("HOMARR_API_KEY") and not re.fullmatch(r"[0-9a-f]{8}\.[0-9a-f]{48}", env["HOMARR_API_KEY"]):
    fail("HOMARR_API_KEY is not 8 and 48 hex characters joined by a dot, the form Homarr makes its keys in:"
         " empty it, and make dashboard makes a new one")
# These travel inside double-quoted YAML and TOML strings in the rendered
# configurations, where a quote or a backslash would end or escape them.
for k in ("QBITTORRENT_PASSWORD", "QBITTORRENT_USER", "JANITORR_JELLYFIN_PASSWORD", "JANITORR_JELLYFIN_USER"):
    if env.get(k) and re.search(r'["\\\s]', env[k]):
        fail(f"{k} contains a quote, a backslash or whitespace, which the rendered configurations cannot carry")
if re.search(os.environ["QBT_USER_REFUSED"], env.get("QBITTORRENT_USER", "")):
    fail("QBITTORRENT_USER is a name qBittorrent.conf would not keep as written, which the seed step refuses: use no comma, "
         "semicolon, equals sign, quote, backslash or control character, no leading @, and no space at either end")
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
    elif p == "ldap":
        fail("COMPOSE_PROFILES names 'ldap', and the LDAP outpost is gone: Jellyfin signs in through single sign-on, devices by Quick Connect")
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
if env.get("AUTHENTIK_LDAP_TOKEN"):
    note("AUTHENTIK_LDAP_TOKEN is set, and nothing reads it: delete it, and the LDAP outpost in Authentik (docs/05-operations.md)")

# --- single sign-on -----------------------------------------------------------------
# The secret is the switch: the client ID is fixed by the gateway's blueprint
# and ships filled in, while the secret exists only once the gateway made it.
sso = bool(env.get("JELLYFIN_SSO_CLIENT_SECRET"))
if sso and not env.get("JELLYFIN_SSO_CLIENT_ID"):
    fail("JELLYFIN_SSO_CLIENT_SECRET is set without JELLYFIN_SSO_CLIENT_ID, which is 'jellyfin' unless the gateway's access.yaml says otherwise")
elif sso and not env.get("JELLYFIN_API_KEY"):
    fail("single sign-on needs JELLYFIN_API_KEY: jellyfin-sso.sh configures the plugin through Jellyfin's API")
for k in ("JELLYFIN_SSO_CLIENT_ID", "JELLYFIN_SSO_CLIENT_SECRET", "HOMARR_SSO_CLIENT_ID", "HOMARR_SSO_CLIENT_SECRET"):
    if env.get(k) and re.search(r'["\\\s]', env[k]):
        fail(f"{k} contains a quote, a backslash or whitespace, which no Authentik client credential has")
for k in ("JELLYFIN_SSO_USER_GROUP", "JELLYFIN_SSO_ADMIN_GROUP") if sso else ():
    if not re.fullmatch(r"[A-Za-z0-9._-]+", env.get(k, "")):
        fail(f"{k} must be an Authentik group name of letters, digits, '.', '_' or '-'")
if sso and env.get("JELLYFIN_SSO_USER_GROUP") == env.get("JELLYFIN_SSO_ADMIN_GROUP"):
    fail("JELLYFIN_SSO_USER_GROUP and JELLYFIN_SSO_ADMIN_GROUP are one group, which makes every household member an administrator")
# Homarr's client exists only once the gateway has made it, so it is required
# while the profile is on, as Janitorr's tokens are.
if "homarr" in profiles:
    lacking = [k for k in ("HOMARR_SSO_CLIENT_ID", "HOMARR_SSO_CLIENT_SECRET") if not env.get(k)]
    if lacking:
        fail("the homarr profile needs " + ", ".join(lacking) + " - the client the gateway's access.yaml declares,"
             " whose secret is its HOMARR_OIDC_CLIENT_SECRET")
    if not env.get("HOMARR_API_KEY"):
        note("HOMARR_API_KEY is empty: make dashboard makes it, before Homarr first serves anyone")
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
# Both trees are parsed: the one with every profile on holds every '#% if',
# and only the one with this .env holds the '#% else' its profiles choose.
# Decluttarr parses them with PyYAML, and Janitorr with SnakeYAML, PyYAML's
# port to Java, which Spring sets to refuse a key given twice. PyYAML keeps
# the last, so the loader below refuses it too; yq, where PyYAML is
# missing, does not.
if python3 -I -c 'import yaml' 2>/dev/null; then
  yaml_with=pyyaml
elif command -v yq >/dev/null; then
  yaml_with=yq
  note "PyYAML is not installed here - yq parsed the rendered decluttarr and janitorr configurations, and did NOT look for a key given twice, which Janitorr refuses: sudo apt install python3-yaml"
else
  yaml_with=none
  note "neither PyYAML nor yq is installed here - the rendered decluttarr and janitorr configurations were NOT parsed as YAML: sudo apt install python3-yaml"
fi
for tree in real all; do
  label="with this .env"
  [[ "${tree}" == all ]] && label="with every profile on"
  for f in "${work}/${tree}"/decluttarr/config.yaml "${work}/${tree}"/janitorr/application.yml; do
    [[ -f "${f}" ]] || continue
    name="${f#"${work}/${tree}"/}"
    case "${yaml_with}" in
      pyyaml)
        yaml_out="$(python3 -I - "${f}" "${name}" 2>&1 <<'YAML'
import sys
from collections.abc import Hashable
import yaml

class UniqueKeys(yaml.SafeLoader):
    def construct_mapping(self, node, deep=False):
        if isinstance(node, yaml.MappingNode):
            seen = set()
            for key_node, _ in node.value:
                if key_node.tag == "tag:yaml.org,2002:merge":
                    continue
                key = self.construct_object(key_node, deep=deep)
                if not isinstance(key, Hashable):
                    continue
                if key in seen:
                    raise yaml.constructor.ConstructorError("while constructing a mapping", node.start_mark,
                                                            f"found duplicate key {key}", key_node.start_mark)
                seen.add(key)
        return super().construct_mapping(node, deep=deep)

# Read as a stream, PyYAML quotes no line of the render, which holds the keys.
try:
    with open(sys.argv[1], encoding="utf-8") as stream:
        yaml.load(stream, Loader=UniqueKeys)
except (UnicodeDecodeError, yaml.YAMLError) as e:
    sys.exit(str(e).replace(sys.argv[1], sys.argv[2]))
YAML
)" || { bad "${name} is not valid YAML once rendered ${label}:"; printf '%s\n' "${yaml_out}" | sed 's/^/      /'; } ;;
      yq) yq '.' "${f}" >/dev/null 2>&1 || bad "${name} is not valid YAML once rendered ${label}" ;;
    esac
  done
  [[ "${tree}" == real && ! -f "${work}/real/unpackerr/unpackerr.conf" ]] && continue
  python3 - "${work}/${tree}/unpackerr/unpackerr.conf" <<'TOML' || bad "unpackerr.conf is not valid TOML once rendered ${label}"
import sys
try:
    import tomllib
except ImportError:
    sys.exit(0)
tomllib.load(open(sys.argv[1], "rb"))
TOML
done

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
)" || drift="${drift:-the check stopped on the error above, so nothing in it was checked}"
[[ -z "${drift}" ]] && pass "every template variable is in render.sh's VARS and config-render's environment" \
  || { bad "template variables have drifted:"; printf '%s\n' "${drift}" | sed 's/^/      /'; }

# --- the firewall -----------------------------------------------------------
# nft -c needs a netlink socket even to parse. An unprivileged user namespace
# is enough on Debian 13; otherwise root, or passwordless sudo.
nft_file="${work}/real/nftables/media.nft"
: > "${work}/nft.json"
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
  # The addresses it names, as nft reads them, for the invariants below:
  # 172.30.1.53/32, 2887647541 and 0xac1e0135 are each 172.30.1.53 to it.
  # Loaded in a scratch namespace, as firewall.sh --check does.
  if [[ "${nft_rc}" -eq 0 ]]; then
    if [[ $EUID -eq 0 ]]; then
      scratch=(unshare --net)
    elif unshare -rn true 2>/dev/null; then
      scratch=(unshare -rn)
    else
      scratch=(sudo -n unshare --net)
    fi
    "${scratch[@]}" sh -c 'nft -f "$1" && nft -j list table inet media' sh "${nft_file}" \
      > "${work}/nft.json" 2>/dev/null || : > "${work}/nft.json"
  fi
fi

# --- Proxmox's firewall around the VM ---------------------------------------
# What make proxmox-firewall prints, walked as Proxmox evaluates it: past the
# source filter, each rule of the direction in order, the first match
# deciding, else the policy; a rule's addresses decide the family it exists
# in. It holds the file to what docs/01-proxmox.md section 6 promises, and
# smoke.sh proves the host enforces it; AGENTS.md section 8 records the file
# read by Proxmox's own compiler and simulator. The internet the file lists
# is held to the complement of the set table inet media calls private, so
# the two firewalls agree on what is home.
if ! pvefw="$(proxmox_firewall 2>&1)"; then
  bad "Proxmox's firewall for this VM did not render: ${pvefw}"
else
  pvewalk="$(PVEFW="${pvefw}" python3 - config/templates/nftables/media.nft.tmpl <<'PVEWALK'
import ipaddress, os, re, sys
env, out = os.environ, []
def fail(msg): out.append("FAIL " + msg)
ip, net = ipaddress.ip_address, ipaddress.ip_network
vm, pi = ip(env["VM_MEDIA_HOST"]), ip(env["PI_LAN_IP"])
admin = net(env["ADMIN_SUBNET"])
resolvers = [ip(s.strip()) for s in env["DNS_SERVERS"].split(",") if s.strip()]
block = re.search(r"set private \{.*?elements = \{([^}]*)\}", open(sys.argv[1]).read(), re.S)
private = [net(e.strip()) for e in block.group(1).split(",")] if block else []
if not private:
    fail("the walk found no private set in table inet media, so what the Proxmox file calls the internet was NOT checked")

sections, current = {}, None
for raw in env["PVEFW"].splitlines():
    line = raw.strip()
    head = re.fullmatch(r"\[(OPTIONS|RULES|IPSET ([A-Za-z0-9_-]+))\]", line)
    if head:
        current = head.group(1)
        sections[current] = []
    elif line:
        sections.setdefault(current, []).append(line)
extra = set(sections) - {"OPTIONS", "IPSET ipfilter-net0", "RULES"}
if extra:
    fail(f"the Proxmox file has sections the walk does not model: {sorted(map(str, extra))}")

options = dict(l.split(": ", 1) for l in sections.get("OPTIONS", []) if ": " in l)
want = {"enable": ("1", "the firewall is off"), "dhcp": ("0", "DHCP passes, for an address that is fixed"),
        "ipfilter": ("1", "the VM may send as any address"), "macfilter": ("1", "the VM may send as any MAC"),
        "ndp": ("0", "IPv6 neighbour discovery passes"), "radv": ("0", "the VM may advertise itself as an IPv6 router"),
        "policy_in": ("DROP", "what no rule admits reaches the VM"),
        "policy_out": ("DROP", "what no rule admits leaves the VM")}
for key, (value, why) in want.items():
    if options.get(key) != value:
        fail(f"the Proxmox file sets {key}: {options.get(key)} rather than {value} - {why}")
if sections.get("IPSET ipfilter-net0") != [str(vm)]:
    fail(f"ipfilter-net0 is {sections.get('IPSET ipfilter-net0')}, not VM_MEDIA_HOST alone - the VM may send as another address")

def addresses(value):
    nets = [net(a) for a in value.split(",")]
    if len({n.version for n in nets}) != 1:
        raise ValueError("mixes IPv4 and IPv6")
    return nets
def ports(value):
    spans = [p.split(":") for p in value.split(",")]
    return [(int(s[0]), int(s[-1])) for s in spans]
rules = []
for line in sections.get("RULES", []):
    words = line.split(" #", 1)[0].split()
    try:
        if len(words) < 2 or words[0] not in ("IN", "OUT") or words[1] not in ("ACCEPT", "DROP", "REJECT"):
            raise ValueError("is not DIRECTION ACTION")
        rule = {"dir": words[0], "action": words[1]}
        flags = words[2:]
        if len(flags) % 2:
            raise ValueError("has a flag without a value")
        for flag, value in zip(flags[::2], flags[1::2]):
            if flag in ("-source", "-dest"):
                rule[flag] = addresses(value)
            elif flag == "-p":
                rule[flag] = value
            elif flag == "-dport" and rule.get("-p") in ("tcp", "udp"):
                rule[flag] = ports(value)
            elif flag == "-log" and value in ("emerg", "alert", "crit", "err", "warning", "notice", "info", "debug", "nolog"):
                rule[flag] = value
            else:
                raise ValueError(f"uses {flag}, which the walk does not model")
        rules.append(rule)
    except ValueError as e:
        fail(f"the walk cannot read the Proxmox rule {line!r}: it {e}")

def verdict(direction, src, dst, proto, dport=None, policies=None):
    if direction == "OUT" and src.version == 4 and src != vm:
        return "DROP"
    for r in rules:
        family = {n.version for key in ("-source", "-dest") for n in r.get(key, [])}
        if r["dir"] != direction or (family and src.version not in family):
            continue
        if any(not any(a in n for n in r[key]) for key, a in (("-source", src), ("-dest", dst)) if key in r):
            continue
        if "-p" in r and r["-p"] != proto:
            continue
        if "-dport" in r and not any(lo <= (dport or -1) <= hi for lo, hi in r["-dport"]):
            continue
        return r["action"]
    return (policies or options).get("policy_in" if direction == "IN" else "policy_out", "ACCEPT")

def allowed(dst, proto, port):
    return (dst in resolvers and port == 53 and proto in ("tcp", "udp")) or \
           (dst == pi and proto == "tcp" and port in (443, 3128))
# Each block's first, middle and last address and its two neighbours: where
# the file's internet and the complement of the private set differ at all,
# one of them changes at a boundary, so an address either side is walked.
def edges(n):
    lo, hi = int(n.network_address), int(n.broadcast_address)
    return {ipaddress.IPv4Address(p) for p in (lo - 1, lo, (lo + hi) // 2, hi, hi + 1) if 0 <= p < 2 ** 32}
probes = [("tcp", p) for p in (22, 53, 80, 443, 445, 3128, 8006, 8096)] + \
         [("udp", p) for p in (53, 67, 68, 123, 137, 1900, 5353)] + [("icmp", None)]
# And every port span a rule names, at both ends and either side of them, over
# TCP and UDP, and every protocol a rule names: a grant on a port or protocol
# of its own is walked where it begins and ends, not only where one is feared.
edge_ports = {p for r in rules for lo, hi in r.get("-dport", []) for p in (lo - 1, lo, hi, hi + 1) if 1 <= p <= 65535}
probes += [(proto, p) for p in sorted(edge_ports) for proto in ("tcp", "udp")]
probes = list(dict.fromkeys(probes + [(r["-p"], None) for r in rules if "-p" in r]))
# Proxmox reads an option it cannot parse as its default, and policy_out's is
# ACCEPT, so every flow is walked a second time with both policies read so.
groups = {"must": [], "wrong": []}
lost = {"policy_in": "ACCEPT", "policy_out": "ACCEPT"}
def expect(want_accept, direction, src, dst, proto, port, label):
    shown = f"{direction} {src} -> {dst} {proto}{'/' + str(port) if port else ''}"
    got = verdict(direction, src, dst, proto, port)
    if (got == "ACCEPT") != want_accept:
        groups["wrong"].append(f"{label}: {shown} is {got}")
    elif verdict(direction, src, dst, proto, port, lost) != got:
        groups["wrong"].append(f"{label}: {shown} is {got} only by the policy, which an unreadable option line would make ACCEPT")
    groups["must"].append(label)

for r in resolvers:
    for proto in ("udp", "tcp"):
        expect(True, "OUT", vm, r, proto, 53, "DNS to DNS_SERVERS")
expect(True, "OUT", vm, pi, "tcp", 443, "Authentik through the Pi's 443")
expect(True, "OUT", vm, pi, "tcp", 3128, "Squid on the Pi")
internet = [net("0.0.0.0/0")]
for r in private:
    internet = [p for n in internet
                for p in (n.address_exclude(r) if r.subnet_of(n) else () if n.subnet_of(r) else (n,))]
named = [n for r in rules if r["dir"] == "OUT" for n in r.get("-dest", []) if n.version == 4]
for a in sorted(set().union(*(edges(n) for n in (*internet, *private, *named)))):
    if any(a in n for n in private):
        for proto, port in probes:
            if not allowed(a, proto, port):
                expect(False, "OUT", vm, a, proto, port, "home, broadcast and multicast")
    else:
        expect(True, "OUT", vm, a, "tcp", 443, "the internet")
        expect(True, "OUT", vm, a, "udp", 51820, "the internet")
for a in (pi, *resolvers):
    for proto, port in probes:
        if not allowed(a, proto, port):
            expect(False, "OUT", vm, a, proto, port, "the Pi and the resolvers, past their grants")
for a in (ip("fe80::1"), ip("ff02::1"), ip("fd00::1"), ip("2606:4700:4700::1111")):
    for proto, port in (("tcp", 443), ("udp", 53), ("icmpv6", None)):
        expect(False, "OUT", ip("fe80::2"), a, proto, port, "IPv6")
for src in (pi, vm + 1, ip("172.30.1.96")):
    expect(False, "OUT", src, ip("1.1.1.1"), "tcp", 443, "a source other than VM_MEDIA_HOST")
for proto, port in (("tcp", 22), ("tcp", 443), ("tcp", 8096), ("tcp", 7575), ("icmp", None)):
    expect(True, "IN", pi, vm, proto, port, "the Pi, to anything")
for a in (admin.network_address, admin.broadcast_address):
    expect(True, "IN", a, vm, "tcp", 22, "SSH from ADMIN_SUBNET")
    expect(True, "IN", a, vm, "icmp", None, "ping from ADMIN_SUBNET")
    for proto, port in probes if a != pi else ():
        if (proto, port) not in (("tcp", 22), ("icmp", None)):
            expect(False, "IN", a, vm, proto, port, "ADMIN_SUBNET, past SSH and ping")
lan = net(f"{vm}/24", strict=False)
strangers = {lan.network_address + 1, lan.broadcast_address - 1, vm - 1, admin.network_address - 1,
             *resolvers, ip("8.8.8.8")} - {pi, vm, *admin}
for a in strangers:
    for proto, port in probes:
        expect(False, "IN", a, vm, proto, port, "any other host")
for proto, port in (("tcp", 22), ("udp", 53), ("icmpv6", None)):
    expect(False, "IN", ip("fe80::1"), ip("fe80::2"), proto, port, "IPv6 in")

if groups["wrong"]:
    fail(f"the Proxmox file decides {len(groups['wrong'])} of {len(groups['must'])} walked flows wrongly:")
    out.extend("FAIL   " + w for w in groups["wrong"][:12])
elif not out:
    out.append(f"OK Proxmox's firewall for this VM, walked over {len(groups['must'])} flows: in, the Pi and "
               f"ADMIN_SUBNET's SSH and ping; out, DNS_SERVERS, the Pi's 443 and 3128, and the public IPv4 "
               f"internet; nothing over IPv6, nothing sent as another address, and so whatever the policies read")
print("\n".join(out))
PVEWALK
)"
  if [[ -z "${pvewalk}" ]]; then
    bad "the walk of Proxmox's firewall for this VM printed nothing, so the file was NOT checked"
  fi
  while IFS= read -r line; do
    case "${line}" in
      "OK "*) pass "${line#OK }" ;;
      "FAIL "*) bad "${line#FAIL }" ;;
      ?*) bad "the walk of Proxmox's firewall: ${line}" ;;
    esac
  done <<<"${pvewalk}"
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
  if COMPOSE_PROFILES="${all_profiles}" \
       docker compose -f compose.yaml -f compose.gpu-intel.yaml config --format json > "${work}/all.json" 2>"${work}/all.err" &&
     COMPOSE_PROFILES="${all_profiles}" \
       docker compose -f compose.yaml -f compose.gpu-nvidia.yaml config --format json > "${work}/nvidia.json" 2>>"${work}/all.err"; then
    pass "the stack resolves with every profile and either GPU file"
  else
    bad "the stack does not resolve with every profile on:"; sed 's/^/      /' "${work}/all.err"
  fi
  if COMPOSE_PROFILES="${all_profiles}" \
       docker compose config --format json > "${work}/real.json" 2>"${work}/real.err"; then
    pass "the stack resolves with every profile from COMPOSE_FILE"
  else
    bad "the stack does not resolve with every profile from COMPOSE_FILE:"; sed 's/^/      /' "${work}/real.err"
  fi
fi

# --- invariants, on the fully resolved model --------------------------------
# On the model COMPOSE_FILE starts, override files and all, and on
# compose.yaml with the Intel file, which is held to them before COMPOSE_FILE
# names it; each with every profile on.
invariants() {
  NETWORKS="$(printf '%s\n' "${MEDIA_NETWORKS[@]}")" VM_MEDIA_HOST="${VM_MEDIA_HOST:-}" \
    PI_LAN_IP="${PI_LAN_IP:-}" DNS_SERVERS="${DNS_SERVERS:-}" \
    DATA_ROOT="${DATA_ROOT:-}" TUNNELLED="${MEDIA_TUNNELLED[*]}" \
    python3 - "$1" config/templates/nftables/media.nft.tmpl \
    "${work}/nft.json" <<'INVARIANTS'
import ipaddress, json, os, re, sys

model = json.load(open(sys.argv[1]))
nft = open(sys.argv[2]).read()
listed = json.load(open(sys.argv[3]))["nftables"] if os.path.getsize(sys.argv[3]) else []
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
# Whole addresses: 172.30.1.9 is not named by 172.30.1.96.
addrs = set(re.findall(r"(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?![\d.])", nft))
extra = named - {b for *_, b in declared.values()}
if extra:
    fail("the firewall names bridges no network uses: " + ", ".join(sorted(extra)))

namespace = {n for n, s in services.items() if s.get("network_mode") == "service:gluetun"}
# Each *arr, by the prefix it reads its settings under: Bookshelf is Readarr's.
arrs = {"sonarr": "SONARR", "radarr": "RADARR", "lidarr": "LIDARR", "prowlarr": "PROWLARR", "bookshelf": "READARR"}
tunnelled = set(os.environ["TUNNELLED"].split())
for name in sorted(tunnelled - namespace):
    fail(f"service {name} talks to indexers, trackers or providers and is not in gluetun's namespace"
         " - it would reach them outside the tunnel" if name in services
         else f"MEDIA_TUNNELLED in scripts/lib.sh names {name}, which no stack declares")
for name in sorted(namespace - tunnelled):
    fail(f"service {name} is in gluetun's namespace but not in MEDIA_TUNNELLED in scripts/lib.sh")
gluetun = services.get("gluetun", {})
aliases = set((gluetun.get("networks", {}).get("apps") or {}).get("aliases") or [])
for alias in sorted(aliases - namespace):
    fail(f"gluetun's apps network has an alias for {alias}, which is not in its namespace")
# The second kill switch filters media-vpn alone, so another network that is
# not internal would give the namespace a way out it does not cover.
for net in gluetun.get("networks") or {}:
    gname = model["networks"][net].get("name")
    if gname != "media_vpn" and gname in declared and not declared[gname][2]:
        fail(f"gluetun joins {gname}; only media_vpn and internal networks may carry its namespace, as the VM firewall's second kill switch filters media-vpn alone")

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
    # Docker's defaults include NET_RAW, which crafts packets on any network a
    # container shares, gluetun's namespace among them. Docker reads a name in
    # any case, with or without CAP_.
    caps = {key: {c.upper().removeprefix("CAP_") for c in s.get(key) or []} for key in ("cap_drop", "cap_add")}
    if name != "gluetun" and not caps["cap_drop"] & {"ALL", "NET_RAW"}:
        fail(f"{where} keeps NET_RAW, one of Docker's default capabilities - it could craft packets on every network"
             " it shares; drop ALL, or NET_RAW")
    for c in sorted(caps["cap_add"] & {"NET_RAW", "NET_ADMIN", "SYS_ADMIN", "SYS_MODULE", "SYS_PTRACE", "SYS_RAWIO", "ALL"}):
        if (name, c) != ("gluetun", "NET_ADMIN"):
            fail(f"{where} adds {c} - a compromised container could reach past itself, into the network or the host;"
                 " gluetun's NET_ADMIN, for its firewall, is the one such grant")
    for v in s.get("volumes") or []:
        if "docker.sock" in (v.get("source") or ""):
            fail(f"{where} mounts the Docker socket")
    # An exact release names its version whole: major.minor.patch, or
    # major.minor for Postgres, and for Jellyfin from 12, whose releases have
    # two parts. A shorter tag (alpine:3.24, gluetun:v3) is an alias that moves
    # with each release. linuxserver's version- tag names one release and
    # follows only its rebuilds, as its plain release tags do.
    image = s.get("image", "")
    repo, _, tag = image.rpartition(":")
    twelve = repo == "ghcr.io/linuxserver/jellyfin" and re.match(r"(?:version-)?(\d+)\.\d+(?![\d.])", tag)
    parts = 2 if repo == "docker.io/library/postgres" or (twelve and int(twelve.group(1)) >= 12) else 3
    if not re.match(r"^(ghcr\.io|docker\.io)/[^:@]+:[^:@]+$", image) or not re.search(r"(?<![\d.])\d+(\.\d+){%d,}(?![\d.])" % (parts - 1), tag):
        fail(f"{where} image {image!r} is not an exact tag on an explicit registry")
    for p in s.get("ports") or []:
        if p.get("host_ip") != vm:
            fail(f"{where} publishes {p.get('published')} on {p.get('host_ip') or 'every address'}, not VM_MEDIA_HOST")
    env = s.get("environment") or {}
    for key, value in env.items():
        if key.endswith("__AUTH__REQUIRED") and value != "Enabled":
            fail(f"{where} sets {key}={value} - every request here comes from PI_LAN_IP, which is a local address to it")
        if key.endswith("__AUTH__METHOD") and value != "Forms":
            fail(f"{where} sets {key}={value}; External would trust the proxy's address, which every container on the Pi also appears as")
    arr = [k for k in env if k.endswith("__AUTH__APIKEY")]
    if name in arrs:
        lacking = [k for k in (f"{arrs[name]}__AUTH__{v}" for v in ("APIKEY", "METHOD", "REQUIRED")) if k not in env]
        if lacking:
            fail(f"{where} lacks " + ", ".join(lacking) + " - its authentication would be whatever its UI last saved")
    elif arr and not ({k.replace("APIKEY", "METHOD") for k in arr} <= set(env) and {k.replace("APIKEY", "REQUIRED") for k in arr} <= set(env)):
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
        # An undeclared network has failed above, and has no range to hold it to.
        if addr and model["networks"][net].get("name") in declared:
            subnet, rng, _, _ = declared[model["networks"][net]["name"]]
            a = ipaddress.ip_address(addr)
            if a not in subnet or a in rng:
                fail(f"{where} fixes {addr}, which is outside {subnet} or inside its dynamic range {rng}")
            if addr not in addrs:
                fail(f"{where} has the fixed address {addr}, which the firewall never mentions")

# And the other way: an address the firewall keys an exception on, left behind
# by a service that is gone, would pass to the next service fixed at it. Taken
# from nft's own listing, where a prefix or a range is every address it holds;
# one that holds all of 172.30.0.0/16, as the private set's 172.16.0.0/12
# does, singles out no container. A raw payload match (@nh,96,32) lists as a
# bare integer and is not read.
def spans(node):
    if isinstance(node, list):
        for v in node:
            yield from spans(v)
    elif isinstance(node, dict) and isinstance(node.get("prefix"), dict):
        n = ipaddress.ip_network(f"{node['prefix']['addr']}/{node['prefix']['len']}", strict=False)
        yield str(n), n[0], n[-1]
    elif isinstance(node, dict) and isinstance(node.get("range"), list):
        lo, hi = map(ipaddress.ip_address, node["range"])
        yield f"{lo}-{hi}", lo, hi
    elif isinstance(node, dict):
        for k, v in node.items():
            if k not in ("comment", "log"):
                yield from spans(v)
    elif isinstance(node, str):
        try:
            a = ipaddress.ip_address(node)
        except ValueError:
            return
        yield node, a, a

containers = ipaddress.ip_network("172.30.0.0/16")
fixed = {ipaddress.ip_address(cfg["ipv4_address"]) for s in services.values()
         for cfg in (s.get("networks") or {}).values() if (cfg or {}).get("ipv4_address")}
stray = set()
for shown, lo, hi in spans(listed):
    if lo.version != 4:
        continue
    single = lo == hi
    lo, hi = max(lo, containers[0]), min(hi, containers[-1])
    if lo <= hi and (lo, hi) != (containers[0], containers[-1]):
        held = int(hi) - int(lo) + 1
        unfixed = held - sum(lo <= a <= hi for a in fixed)
        if unfixed:
            stray.add((shown, single, unfixed, held))
for shown, single, unfixed, held in sorted(stray):
    if single:
        fail(f"the firewall names {shown}, which no service fixes - a service later given that address would inherit its exception")
    else:
        fail(f"the firewall names {shown}, and no service fixes {unfixed} of the {held} addresses it holds - a service later given one would inherit its exception")

# gluetun: the tunnel's own guarantees.
genv = gluetun.get("environment") or {}
want = {"DNS_SERVER": "on", "DNS_UPSTREAM_RESOLVER_TYPE": "dot", "VPN_TYPE": "wireguard",
        "HTTP_CONTROL_SERVER_ADDRESS": "127.0.0.1:8000",
        "HTTP_CONTROL_SERVER_AUTH_CONFIG_FILEPATH": "/gluetun-auth/config.toml"}
for k, v in want.items():
    if genv.get(k) != v:
        fail(f"gluetun's {k} is {genv.get(k)!r}, not {v!r}")
if "DOT" in genv:
    fail("gluetun sets DOT, a retro alias for DNS_SERVER at v3.41 - use DNS_SERVER")
mounts = {v.get("target") for v in gluetun.get("volumes") or []}
for target in ("/gluetun-auth/config.toml", "/iptables/post-rules.txt"):
    if target not in mounts:
        fail(f"gluetun does not mount {target}")
# With no role in its file, or no file, gluetun v3.41.3 gives its controls,
# PUT /v1/vpn/status among them, to anyone; a default role takes every route
# the file leaves out (middlewares/auth/settings.go, SetDefaults and
# SetDefaultRole; server.go, setupAuthMiddleware).
role_file = "config/static/gluetun/auth.toml"
if genv.get("HTTP_CONTROL_SERVER_AUTH_DEFAULT_ROLE", "{}") != "{}":
    fail(f"gluetun's HTTP_CONTROL_SERVER_AUTH_DEFAULT_ROLE is {genv['HTTP_CONTROL_SERVER_AUTH_DEFAULT_ROLE']!r}, not '{{}}'"
         " - that role would take every route the role file leaves out, stopping the tunnel among them")
for v in gluetun.get("volumes") or []:
    if v.get("target") != "/gluetun-auth/config.toml":
        continue
    source = v.get("source") or ""
    if os.path.realpath(source) != os.path.realpath(role_file):
        shown = source if os.path.relpath(source).startswith("..") else os.path.relpath(source)
        fail(f"gluetun's /gluetun-auth/config.toml is {shown}, not {role_file} - its roles decide who may stop the tunnel")
    elif not v.get("read_only"):
        fail(f"gluetun mounts {role_file} writable - it could rewrite the repository's roles for its control server")
try:
    import tomllib
    with open(role_file, "rb") as fh:
        roles = tomllib.load(fh).get("roles")
    if not (isinstance(roles, list) and len(roles) == 1 and isinstance(roles[0], dict)
            and roles[0].get("auth") == "none" and roles[0].get("routes") == ["GET /v1/version"]):
        shown = "no role" if roles is None else json.dumps(roles, default=str)[:200]
        fail(f"{role_file} must define one role, with auth \"none\" and the routes [\"GET /v1/version\"] alone, not {shown}"
             " - any other route it names is open to every member of the namespace, and with no role gluetun opens its"
             " controls, stopping the tunnel among them, to anyone")
except ImportError:
    fail(f"{role_file} was NOT read - it needs Python 3.11's tomllib")
except (OSError, ValueError) as e:
    fail(f"{role_file} could not be read as TOML ({e}), so the control server's roles were NOT checked")
# Invariant 4 on the model as well as .env: an override file can set these.
resolvers = set()
for s in [os.environ["PI_LAN_IP"], *os.environ["DNS_SERVERS"].split(",")]:
    try:
        resolvers.add(ipaddress.ip_address(s.strip()))
    except ValueError:
        pass
for s in filter(None, genv.get("FIREWALL_OUTBOUND_SUBNETS", "").split(",")):
    if not s.endswith("/32"):
        fail(f"gluetun's outbound subnet {s} is not a /32")
    try:
        net = ipaddress.ip_network(s.strip(), strict=False)
    except ValueError:
        fail(f"gluetun's outbound subnet {s!r} is not a network")
        continue
    if any(r in net for r in resolvers):
        fail(f"gluetun's outbound subnet {s} is a resolver - the namespace would have a DNS path outside the tunnel")

# The one-filesystem layout: the *arrs see the whole tree at /data, the
# download side sees only torrents, and Jellyfin reads the library only.
def binds(name):
    return {(v.get("source", "").rstrip("/"), v.get("target"), v.get("read_only", False))
            for v in services.get(name, {}).get("volumes") or [] if v.get("type") == "bind"}
def within(path, root):
    path, root = os.path.normpath(path), os.path.normpath(root)
    return path == root or path.startswith(root + "/")
def named(path):
    if not within(path, data_root):
        return os.path.normpath(path)
    return "DATA_ROOT" + os.path.normpath(path)[len(os.path.normpath(data_root)):]
for arr in ("sonarr", "radarr", "lidarr", "bookshelf"):
    if arr in services and (data_root, "/data", False) not in binds(arr):
        fail(f"{arr} does not mount DATA_ROOT at /data - imports would copy, or not find the download")
for dl in ("qbittorrent", "unpackerr"):
    if dl in services and (data_root + "/torrents", "/data/torrents", False) not in binds(dl):
        fail(f"{dl} does not mount DATA_ROOT/torrents at /data/torrents")
    for source, target, _ in sorted(binds(dl)):
        if (within(source, data_root) or within(data_root, source)) and \
                (source, target) != (data_root + "/torrents", "/data/torrents"):
            fail(f"{dl} mounts {named(source)} at {target} - the download side mounts nothing of DATA_ROOT but"
                 " torrents/ at /data/torrents, so that it can neither read nor damage the library")
if "jellyfin" in services and (data_root + "/media", "/data/media", True) not in binds("jellyfin"):
    fail("jellyfin does not mount DATA_ROOT/media read-only at /data/media")
for source, target, ro in sorted(binds("jellyfin")):
    if not (within(source, data_root) or within(data_root, source)) or \
            (source, target) == (data_root + "/media", "/data/media"):
        continue
    if not ro:
        fail(f"jellyfin mounts {named(source)} at {target} writable - the most exposed service could delete or rewrite what is there")
    if not within(source, data_root + "/media"):
        fail(f"jellyfin mounts {named(source)} at {target} - beyond DATA_ROOT/media, the most exposed service would read more than the library it serves")

# Homarr signs in through Authentik alone, and reaches out for nothing itself.
henv = services.get("homarr", {}).get("environment") or {}
for k, want, why in (("AUTH_PROVIDERS", "oidc", "anything else gives Homarr a password sign-in that never meets"
                                             " Authentik"),
                     ("ENABLE_DOCKER", "false", "with no host given, Homarr reads /var/run/docker.sock"),
                     ("NO_EXTERNAL_CONNECTION", "true", "Homarr would send analytics and ask GitHub, jsDelivr and a"
                                                        " weather service on its own")):
    if "homarr" in services and henv.get(k) != want:
        fail(f"homarr's {k} is {repr(henv[k]) if k in henv else 'unset'}, not {want!r} - {why}")
# Its entrypoint replaces each X with the file X_FILE names (entrypoint.sh at
# v2.3.0), around the three values above.
for k in ("AUTH_PROVIDERS_FILE", "ENABLE_DOCKER_FILE", "NO_EXTERNAL_CONNECTION_FILE"):
    if k in henv:
        fail(f"homarr sets {k}, whose file would replace {k[:-5]} as Homarr starts")

print("\n".join(out))
INVARIANTS
}
if [[ -s "${work}/real.json" || -s "${work}/all.json" ]]; then
  [[ -s "${work}/nft.json" ]] ||
    note "the addresses the firewall names were NOT compared with the fixed ones - nft could not load it in a scratch namespace"
  real="it did not resolve, so nothing in it was checked"
  intel="${real}"
  if [[ -s "${work}/real.json" ]]; then
    real="$(invariants "${work}/real.json")" || real="${real:-the check stopped on the error above, so nothing in it was checked}"
  fi
  if [[ -s "${work}/all.json" ]]; then
    intel="$(invariants "${work}/all.json")" || intel="${intel:-the check stopped on the error above, so nothing in it was checked}"
  fi
  if [[ -z "${real}${intel}" ]]; then
    pass "invariants hold: networks, namespace, publishing, images, authentication, tunnel, layout"
  elif [[ "${real}" == "${intel}" ]]; then
    bad "invariants broken:"
    printf '%s\n' "${real}" | sed 's/^/      /'
  else
    [[ -z "${real}" ]] || { bad "invariants broken with COMPOSE_FILE:"; printf '%s\n' "${real}" | sed 's/^/      /'; }
    [[ -z "${intel}" ]] || { bad "invariants broken with compose.gpu-intel.yaml:"; printf '%s\n' "${intel}" | sed 's/^/      /'; }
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
)" || nvidia="${nvidia:-the check stopped on the error above, so nothing in it was checked}"
  if [[ -z "${nvidia}" ]]; then
    pass "compose.gpu-nvidia.yaml gives Jellyfin the card, with the video, compute and utility capabilities"
  else
    bad "compose.gpu-nvidia.yaml, for jellyfin: ${nvidia}"
  fi
else
  bad "compose.gpu-nvidia.yaml did not resolve - Jellyfin's access to the card was NOT checked"
fi

# --- Jellyfin's plugins ---------------------------------------------------------
# Each Intro Skipper build targets one Jellyfin release line. Jellyfin refuses
# a build for a newer release, and one for an older line may load and then
# fail, so moving the Jellyfin tag alone would leave the plugin unloaded.
# Jellyfin compares the target with its own version in all four components,
# 12.2.0.0 for the 12.2 image (PluginManager.cs L755 at v12.2). A line is
# major.minor for 10.x and the major alone from 12, whose builds target x.0.
abi="$(python3 - <<'ABI'
import re
script = open("scripts/jellyfin-plugins.sh").read()
pin = re.search(r"(?m)^INTRO_SKIPPER_ABI=(\d+)\.(\d+)\.(\d+)\.(\d+)$", script)
tag = re.search(r"linuxserver/jellyfin:(?:version-)?(\d+)\.(\d+)(?:\.(\d+))?(?![\d.])", open("stacks/library.yaml").read())
if not pin or not tag:
    print("INTRO_SKIPPER_ABI in scripts/jellyfin-plugins.sh, or Jellyfin's tag in stacks/library.yaml, could not be read")
else:
    line = lambda v: v[:1] if v[0] >= 12 else v[:2]
    want = tuple(map(int, pin.groups()))
    have = (tuple(int(x or 0) for x in tag.groups()) + (0,))[:4]
    if line(want) != line(have) or want > have:
        print("Intro Skipper's pinned build targets Jellyfin %s, and the image is %s - move INTRO_SKIPPER_VERSION,"
              " INTRO_SKIPPER_SHA256, INTRO_SKIPPER_ASSEMBLIES and INTRO_SKIPPER_ABI with the Jellyfin pin"
              % (".".join(map(str, want)), ".".join(x for x in tag.groups() if x)))
ABI
)" || abi="${abi:-the Intro Skipper check stopped on the error above, so its pin was NOT compared with the Jellyfin image}"
if [[ -z "${abi}" ]]; then
  pass "Intro Skipper's pinned build is one the pinned Jellyfin loads"
else
  bad "${abi}"
fi

# --- Homarr's declaration ---------------------------------------------------
# Read whatever the profiles, so a broken declaration is found before the
# profile that converges it is switched on.
homarr_rc=0
"${ROOT}/scripts/homarr.sh" --expected > "${work}/homarr.json" 2>&1 || homarr_rc=$?
case "${homarr_rc}" in
  0) pass "config/static/homarr/dashboard.yaml declares Homarr's groups, apps, integrations and boards, none public and nothing for everyone"
     python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); print("\n".join((d.get("notes") or []) + (d.get("waiting") or [])))' \
       "${work}/homarr.json" 2>/dev/null |
       while IFS= read -r line; do
         [[ -z "${line}" ]] || note "${line}"
       done ;;
  2) if profile_on homarr; then
       bad "config/static/homarr/dashboard.yaml was NOT read: $(head -n1 "${work}/homarr.json")"
     else
       note "config/static/homarr/dashboard.yaml was NOT checked: $(head -n1 "${work}/homarr.json")"
     fi ;;
  *) bad "config/static/homarr/dashboard.yaml does not declare a Homarr that homarr.sh can converge:"
     sed -e '/^$/d' -e 's/^FAIL  //' -e 's/^/      /' "${work}/homarr.json" ;;
esac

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
outside=(lib.sh render.sh validate.sh check-tags.sh restore.sh proxmox-firewall.sh)
for f in scripts/*.sh; do
  base="$(basename "${f}")"
  printf '%s\n' "${outside[@]}" | grep -qx "${base}" && continue
  grep -q "${base}" scripts/setup.sh scripts/schedule.sh || bad "${base} is neither a setup.sh step, a scheduled unit nor listed as run by hand"
done

exit "${fail}"
