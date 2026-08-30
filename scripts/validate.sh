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
  LAN_IF LAN_SUBNET PI_LAN_IP ROUTER_IP WG_SUBNET DOCKER_SUBNET
  DMZ_VLAN_ID DMZ_IF DMZ_SUBNET DMZ_PI_IP DMZ_WEB_HOST DMZ_API_HOST
  PROXMOX_HOST VM_APPS_HOST VM_MEDIA_HOST
  SQUID_CACHE_MB SQUID_MAX_OBJECT_MB
  WG_HOST WG_PORT WG_PASSWORD_HASH
  CROWDSEC_BOUNCER_KEY CROWDSEC_FIREWALL_BOUNCER_KEY
  LOG_RETENTION_DAYS
  AUTHENTIK_TAG AUTHENTIK_SECRET_KEY PG_PASS
)

for var in "${required[@]}"; do
  [[ -n "${!var:-}" ]] || bad "${var} is unset"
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
RENDERED="$(mktemp -d)"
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

if command -v nft >/dev/null; then
  if nft -c -f "${RENDERED}/nftables/gateway.nft" 2>/dev/null; then
    pass "nftables ruleset parses"
  else
    bad "nftables ruleset invalid:"
    nft -c -f "${RENDERED}/nftables/gateway.nft" 2>&1 | sed 's/^/      /'
  fi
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

if [[ -s "${RENDERED}/.routers" ]]; then
  bad "a router is defined without a chain (AGENTS.md invariant 2):"
  cat "${RENDERED}/.routers"
else
  pass "every router carries a middleware chain"
fi

# ---------------------------------------------------------------------------
# Invariant 3: an internet-facing chain must have its backend in the DMZ, so
# the public chains may appear only where the DMZ backends are declared.
# chain-identity is the recorded exception, and is confined to Authentik.
# ---------------------------------------------------------------------------
stray="$( { grep -l 'chain-public\|chain-authenticated' "${RENDERED}"/traefik/dynamic/*.yaml 2>/dev/null |
            grep -v -e 'dmz\.yaml$' -e 'middlewares\.yaml$'
           grep -l 'chain-public@file\|chain-authenticated@file' stacks/*.yaml 2>/dev/null; } || true)"
if [[ -z "${stray//[[:space:]]/}" ]]; then
  pass "public chains appear only where DMZ backends are declared"
else
  bad "a public chain is used outside dmz.yaml (AGENTS.md invariant 3):"
  printf '%s\n' "${stray}" | sed '/^$/d;s/^/      /'
fi

strayid="$(grep -l 'chain-identity' "${RENDERED}"/traefik/dynamic/*.yaml stacks/*.yaml 2>/dev/null |
           grep -v -e 'middlewares\.yaml$' -e 'authentik\.yaml$' -e 'identity\.yaml$' || true)"
if [[ -n "${strayid}" ]]; then
  bad "chain-identity is reserved for Authentik's own routes:"
  printf '%s\n' "${strayid}" | sed 's/^/      /'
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
done < <(grep -o 'scripts/[a-z-]*\.sh' scripts/setup.sh | sort -u)

if [[ ${fail} -eq 0 ]]; then
  echo "All checks passed."
else
  echo "Validation failed."
fi
exit "${fail}"
