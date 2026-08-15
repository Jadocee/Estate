#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"
fail=0

[[ -f .env ]] || { echo "FAIL  .env missing — copy .env.example"; exit 1; }

required=(
  TZ DOMAIN ACME_EMAIL CF_DNS_API_TOKEN
  LAN_IF LAN_SUBNET PI_LAN_IP ROUTER_IP WG_SUBNET
  DMZ_VLAN_ID DMZ_IF DMZ_SUBNET DMZ_PI_IP
  PROXMOX_HOST WG_HOST WG_PORT WG_PASSWORD_HASH
  CROWDSEC_BOUNCER_KEY AUTHENTIK_TAG AUTHENTIK_SECRET_KEY PG_PASS
)

set -a
# shellcheck source=/dev/null
source .env
set +a

for var in "${required[@]}"; do
  if [[ -z "${!var:-}" ]]; then
    echo "FAIL  ${var} is unset"
    fail=1
  fi
done

for var in DOMAIN ACME_EMAIL CF_DNS_API_TOKEN AUTHENTIK_SECRET_KEY PG_PASS CROWDSEC_BOUNCER_KEY; do
  case "${!var:-}" in
    *example.com*|*generate-with*|*replace-with*|*cloudflare-scoped-token*)
      echo "FAIL  ${var} still holds a placeholder"
      fail=1
      ;;
  esac
done

if [[ "${WG_PASSWORD_HASH:-}" == *'$'* && "${WG_PASSWORD_HASH}" != *'$$'* ]]; then
  echo "FAIL  WG_PASSWORD_HASH needs every '\$' doubled to '\$\$'"
  fail=1
fi

if docker compose config >/dev/null 2>&1; then
  echo "OK    compose configuration parses"
else
  echo "FAIL  compose configuration invalid:"
  docker compose config 2>&1 | sed 's/^/      /' | head -n 20
  fail=1
fi

if command -v nft >/dev/null; then
  tmp="$(mktemp)"
  sed -e "s|\${LAN_IF}|${LAN_IF}|g" -e "s|\${LAN_SUBNET}|${LAN_SUBNET}|g" \
      -e "s|\${ROUTER_IP}|${ROUTER_IP}|g" -e "s|\${WG_SUBNET}|${WG_SUBNET}|g" \
      -e "s|\${WG_PORT}|${WG_PORT}|g" -e "s|\${DMZ_IF}|${DMZ_IF}|g" \
      -e "s|\${DMZ_SUBNET}|${DMZ_SUBNET}|g" -e "s|\${DMZ_PI_IP}|${DMZ_PI_IP}|g" \
      config/templates/nftables/gateway.nft.tmpl > "${tmp}"
  if nft -c -f "${tmp}" 2>/dev/null; then
    echo "OK    nftables ruleset parses"
  else
    echo "FAIL  nftables ruleset invalid:"
    nft -c -f "${tmp}" 2>&1 | sed 's/^/      /'
    fail=1
  fi
  rm -f "${tmp}"
fi

for tmpl in config/templates/traefik/*.tmpl config/templates/traefik/dynamic/*.tmpl; do
  while read -r var; do
    grep -q -- "\${var}" scripts/render.sh || {
      echo "FAIL  ${var} used in $(basename "${tmpl}") but absent from render.sh"
      fail=1
    }
  done < <(grep -o '\${[A-Z_]*}' "${tmpl}" | sort -u | tr -d '${}')
done

[[ ${fail} -eq 0 ]] && echo "All checks passed." || echo "Validation failed."
exit "${fail}"
