#!/usr/bin/env bash
# Nametag, the personal VM's people app under its profile circle, on this
# side: its OpenID client, which access.yaml applies only while .env holds
# NAMETAG_OIDC_CLIENT_SECRET, and its monitor, which Uptime Kuma keeps only
# while PERSONAL_PROFILES names circle (personal/docs/02-install.md,
# section 8).
#
#   nametag.sh        add circle to PERSONAL_PROFILES, then make reload,
#                     whose sso step derives the secret from
#                     PERSONAL_SSO_SEED where .env holds none, and which puts
#                     the client into Authentik and the monitor into Uptime
#                     Kuma
#   nametag.sh --off  take circle out of PERSONAL_PROFILES, then make reload.
#                     The secret and the client stay, so the VM's Nametag
#                     signs in as before when it is turned on again
#
# No secret passes through here: the reload's sso step writes it
# (../tools/sso-secret.py). Run as the user who owns the checkout, as
# setup.sh is.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

OFF=0
case "${1:-}" in
  "") ;;
  --off) OFF=1 ;;
  *) echo "Usage: $0 [--off]" >&2; exit 1 ;;
esac

[[ -f .env ]] || { echo "No .env here: ./scripts/setup.sh --only env makes it, with the secret." >&2; exit 1; }

# Read without load_env, so nothing else in .env reaches the tools below.
current() { sed -n "s/^$1=//p" .env | tail -n 1; }
# PERSONAL_PROFILES with circle added (+) or taken out (-), in its order.
profiles() {
  python3 -I - "$1" "$(current PERSONAL_PROFILES)" <<'PROFILES'
import sys
have = [p.strip() for p in sys.argv[2].split(",") if p.strip() and p.strip() != "circle"]
print(",".join(have + (["circle"] if sys.argv[1] == "+" else [])))
PROFILES
}

changed=0
if [[ ${OFF} -eq 1 ]]; then
  if [[ ",$(current PERSONAL_PROFILES)," == *,circle,* ]]; then
    env_put .env PERSONAL_PROFILES "$(profiles -)"
    echo "Took circle out of PERSONAL_PROFILES. NAMETAG_OIDC_CLIENT_SECRET and the client stay."
    changed=1
  else
    echo "PERSONAL_PROFILES does not name circle already."
  fi
else
  if [[ "$(current NAMETAG_OIDC_CLIENT_SECRET)" =~ ^(generate-with.*)?$ ]]; then
    echo "NAMETAG_OIDC_CLIENT_SECRET is empty, so the reload's sso step derives it from PERSONAL_SSO_SEED."
    changed=1
  else
    echo ".env already holds NAMETAG_OIDC_CLIENT_SECRET."
  fi
  if [[ ",$(current PERSONAL_PROFILES)," != *,circle,* ]]; then
    env_put .env PERSONAL_PROFILES "$(profiles +)"
    echo "Added circle to PERSONAL_PROFILES."
    changed=1
  fi
fi

if [[ ${changed} -eq 1 ]]; then
  echo "Applying it: make reload."
  ./scripts/setup.sh --reload
fi
if [[ ${OFF} -eq 0 ]]; then
  cat <<'NEXT'

On the personal VM, make circle turns Nametag on there. Its .env derives
NAMETAG_SSO_CLIENT_SECRET from its SSO_SEED, the same value as this .env's
PERSONAL_SSO_SEED, so nothing is copied unless that seed is not there yet.

Each partner's first sign-in needs email_verified: true on their account in
Authentik, under Directory, Users (personal/docs/02-install.md, section 8).
NEXT
fi
