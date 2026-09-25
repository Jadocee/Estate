#!/usr/bin/env bash
# Pre-flight checks. Run before every change, not just the first.
#
# Everything here has either caught a real failure or enforces an invariant
# recorded in AGENTS.md. Do not disable a check to make a change pass; change
# the check, and say why in AGENTS.md.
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

required=(
  TZ DOMAIN ACME_EMAIL CF_DNS_API_TOKEN
  LAN_IF LAN_SUBNET PI_LAN_IP ROUTER_IP WG_SUBNET DOCKER_SUBNET ADMIN_SUBNET
  DMZ_VLAN_ID DMZ_IF DMZ_SUBNET DMZ_PI_IP DMZ_WEB_HOST DMZ_API_HOST
  PROXMOX_HOST VM_APPS_HOST VM_MEDIA_HOST
  SQUID_CACHE_MB SQUID_MAX_OBJECT_MB
  WG_HOST WG_PORT WG_ADMIN_PASSWORD
  CROWDSEC_BOUNCER_KEY CROWDSEC_FIREWALL_BOUNCER_KEY
  LOG_RETENTION_DAYS
  AUTHENTIK_TAG AUTHENTIK_SECRET_KEY PG_PASS
)

# Tested against the FILE, not the environment: an exported value would
# otherwise satisfy this check while .env - the thing Compose reads - lacks it.
for var in "${required[@]}"; do
  if ! grep -qE "^[[:space:]]*${var}=." .env; then
    bad "${var} is missing or empty in .env"
  fi
done

for var in DOMAIN ACME_EMAIL CF_DNS_API_TOKEN WG_HOST WG_ADMIN_PASSWORD \
           AUTHENTIK_SECRET_KEY PG_PASS CROWDSEC_BOUNCER_KEY CROWDSEC_FIREWALL_BOUNCER_KEY; do
  case "${!var:-}" in
    *example.com*|*generate-with*|*replace-with*|*cloudflare-scoped-token*)
      bad "${var} still holds a placeholder" ;;
  esac
done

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
if grep -qE '^[[:space:]]*WG_PASSWORD_HASH=' .env; then
  note "WG_PASSWORD_HASH is still in .env — wg-easy 15 does not read it; WG_ADMIN_PASSWORD replaces it"
fi

if [[ -n "${LOG_REMOTE_URL:-}" && -z "${LOG_REMOTE_TOKEN:-}" ]] ||
   [[ -z "${LOG_REMOTE_URL:-}" && -n "${LOG_REMOTE_TOKEN:-}" ]]; then
  bad "LOG_REMOTE_URL and LOG_REMOTE_TOKEN must be set together or not at all"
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
   RENDER_TREES="traefik squid vector crowdsec nftables network bouncer" \
   sh "${ROOT}/scripts/render.sh" >/dev/null 2>"${RENDERED}/.err"; then
  pass "every template renders with no unsubstituted variables"
else
  bad "template rendering failed:"
  sed 's/^/      /' "${RENDERED}/.err"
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
    if env -i PATH="${PATH}" "${render_env[@]}" \
         RENDER_SRC="${ROOT}/config/templates" RENDER_OUT="${RENDERED}/scoped" \
         sh "${ROOT}/scripts/render.sh" >/dev/null 2>"${RENDERED}/.scoped-err"; then
      pass "config-render passes every variable its templates use"
    else
      bad "config-render is missing a variable used by a container-side template:"
      sed 's/^/      /' "${RENDERED}/.scoped-err"
    fi
  fi
else
  note "python3 absent — skipping the config-render variable coverage check"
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

# `nft -c` opens a netlink socket, so it needs root even to parse. setup.sh
# runs this script as the checkout owner, so treating "could not check" as
# "invalid" failed the documented install on a permission error. Three
# outcomes, not two - and "not checked" must never masquerade as "checked".
if command -v nft >/dev/null; then
  nft_out=""
  if [[ $EUID -eq 0 ]]; then
    nft_out="$(nft -c -f "${RENDERED}/nftables/gateway.nft" 2>&1)"; nft_rc=$?
  elif sudo -n true 2>/dev/null; then
    nft_out="$(sudo -n nft -c -f "${RENDERED}/nftables/gateway.nft" 2>&1)"; nft_rc=$?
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
# Invariant 3: an internet-facing chain must have its backend in the DMZ.
#
# This used to be a filename check - "chain-public appears only in dmz.yaml" -
# which a router pointing at a LAN host passed simply by being declared in the
# right file. It now resolves each public router to its service, and each
# service to the addresses it actually proxies to, and requires those to be
# inside ${DMZ_SUBNET}. chain-identity is the recorded exception and is
# confined to Authentik's own routes.
# ---------------------------------------------------------------------------
if python3 -c 'import yaml' 2>/dev/null; then
  inv3="$(DMZ_SUBNET="${DMZ_SUBNET}" python3 - "${RENDERED}/traefik/dynamic" <<'PY'
import glob, ipaddress, os, sys, yaml
from urllib.parse import urlparse

PUBLIC = {"chain-public", "chain-authenticated"}
dmz = ipaddress.ip_network(os.environ["DMZ_SUBNET"])
routers, services, problems = {}, {}, []

for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.yaml"))):
    doc = yaml.safe_load(open(path)) or {}
    http = doc.get("http") or {}
    for name, r in (http.get("routers") or {}).items():
        routers[name] = (os.path.basename(path), r)
    services.update(http.get("services") or {})

for name, (fname, r) in sorted(routers.items()):
    chains = {str(m).split("@")[0] for m in (r.get("middlewares") or [])}
    if not (chains & PUBLIC):
        continue
    svc = r.get("service")
    definition = services.get(svc)
    if definition is None:
        problems.append("%s: on a public chain but service %r is not defined anywhere" % (name, svc))
        continue
    servers = ((definition.get("loadBalancer") or {}).get("servers") or [])
    if not servers:
        problems.append("%s: service %r declares no servers" % (name, svc))
    for entry in servers:
        host = urlparse(entry.get("url", "")).hostname
        try:
            addr = ipaddress.ip_address(host)
        except (ValueError, TypeError):
            problems.append("%s: backend %r is not a literal address, so it cannot be proved to be in the DMZ" % (name, host))
            continue
        if addr not in dmz:
            problems.append("%s: on a public chain but its backend %s is outside the DMZ (%s)" % (name, addr, dmz))

if not routers:
    problems.append("no routers were parsed at all - the check is broken, not the configuration")
print("\n".join(problems))
PY
)"
  if [[ -z "${inv3//[[:space:]]/}" ]]; then
    pass "every public-chain router resolves to a DMZ backend"
  else
    bad "a public chain has a backend outside the DMZ (AGENTS.md invariant 3):"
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
    bad "BACKUP_OFFBOX_REMOTE is '${BACKUP_OFFBOX_REMOTE}', which has no remote name."
    printf '      rclone wants remote:path — a bare path is a directory on this Pi,\n'
    printf '      which is the one place an off-box copy must not be.\n'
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

problems = []
if not declared:
    problems.append("no bridge names found in host-prep.sh's NETWORKS array")
if not accepted:
    problems.append("no interface-name set found in gateway.nft.tmpl")
for name in sorted(declared - accepted):
    problems.append("%s is created by host-prep.sh but never accepted in gateway.nft" % name)
for name in sorted(accepted - declared):
    problems.append("%s is accepted in gateway.nft but no network creates it" % name)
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
# scripts/setup.sh is the install order. A script that is not part of it, and
# not deliberately outside it, is a step someone will forget to run.
# ---------------------------------------------------------------------------
# Deliberately not setup steps: sourced libraries, things other scripts call,
# work the schedule timers run, and operator tools.
outside=(lib.sh render.sh setup.sh backup.sh backup-push.sh restore.sh cache-report.sh check-tags.sh alert.sh client-check.sh lan-inventory.sh)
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
