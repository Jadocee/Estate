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
  WG_HOST WG_PORT WG_PASSWORD_HASH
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

for var in DOMAIN ACME_EMAIL CF_DNS_API_TOKEN WG_HOST WG_PASSWORD_HASH \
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

# Compose reads '$$' as an escaped '$'. A raw bcrypt hash is interpolated away
# and wg-easy then rejects every login with no useful message.
if [[ "${WG_PASSWORD_HASH:-}" == *'$'* && "${WG_PASSWORD_HASH}" != *'$$'* ]]; then
  bad "WG_PASSWORD_HASH needs every '\$' doubled to '\$\$'"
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
# chain-admin is narrower than chain-internal, and must stay that way. Every
# consumer device on the LAN is trusted by position in five other places; the
# administrative surfaces do not have to accept it. The vacuity test is the
# point of the check - an admin-only range covering ${LAN_SUBNET} passes a
# name-only check while enforcing nothing.
# ---------------------------------------------------------------------------
if python3 -c 'import yaml' 2>/dev/null; then
  if ! chains="$(LAN_SUBNET="${LAN_SUBNET}" python3 - "${RENDERED}/traefik/dynamic/middlewares.yaml" <<'CHAINPY'
import ipaddress, os, sys, yaml

mw = ((yaml.safe_load(open(sys.argv[1])) or {}).get("http") or {}).get("middlewares") or {}
out = []

def chain(name):
    return [str(m).split("@")[0] for m in ((mw.get(name) or {}).get("chain") or {}).get("middlewares", [])]

ranges = ((mw.get("admin-only") or {}).get("ipAllowList") or {}).get("sourceRange") or []
if not ranges:
    out.append("FAIL admin-only is not defined, or declares no sourceRange")

admin, internal = chain("chain-admin"), chain("chain-internal")
if not admin or not internal:
    out.append("FAIL chain-admin or chain-internal is missing - the check is broken, not the configuration")
if "admin-only" not in admin:
    out.append("FAIL chain-admin does not use admin-only")
if "lan-only" in admin:
    out.append("FAIL chain-admin still carries lan-only, so it is no narrower than chain-internal")
if "lan-only" not in internal:
    out.append("FAIL chain-internal no longer uses lan-only - the recovery tools need the whole LAN")
if "admin-only" in internal:
    out.append("FAIL chain-internal uses admin-only, which locks the LAN out of the recovery tools")

lan = ipaddress.ip_network(os.environ["LAN_SUBNET"])
nets = []
for r in ranges:
    try:
        nets.append(ipaddress.ip_network(r))
    except ValueError as exc:
        out.append("FAIL admin-only range %r is not a valid network: %s" % (r, exc))

# Exact coverage, not a per-range test: two halves of the LAN cover it while
# neither is a supernet of it, and a per-range check would pass. CIDR networks
# are either disjoint or nested, so subtracting each one is exact.
def uncovered(target, ranges):
    remaining = [target]
    for net in ranges:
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

if nets and not uncovered(lan, nets):
    out.append("FAIL admin-only covers the whole of %s, so chain-admin enforces nothing beyond chain-internal" % lan)
elif nets and not any(n.version == lan.version and n.subnet_of(lan) for n in nets):
    out.append("NOTE no admin-only range is inside %s - chain-admin is reachable over WireGuard only" % lan)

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

# Traefik's file provider also loads .yml and .toml. Every check above globs
# *.yaml only, so anything else in that directory would be served without ever
# being examined. Assert the assumption rather than relying on it.
other="$(find "${RENDERED}/traefik/dynamic" -maxdepth 1 -type f ! -name '*.yaml' 2>/dev/null || true)"
if [[ -n "${other}" ]]; then
  bad "the dynamic directory holds files these checks do not read (.yml/.toml are loaded by Traefik too):"
  printf '%s\n' "${other}" | sed 's/^/      /'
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
# scripts/setup.sh is the install order. A script that is not part of it, and
# not deliberately outside it, is a step someone will forget to run.
# ---------------------------------------------------------------------------
# Deliberately not setup steps: sourced libraries, things other scripts call,
# work the schedule timers run, and operator tools.
outside=(lib.sh render.sh setup.sh backup.sh restore.sh cache-report.sh check-tags.sh)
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
