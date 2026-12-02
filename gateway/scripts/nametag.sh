#!/usr/bin/env bash
# Nametag, the personal VM's people app under its profile circle, on this
# side: its OpenID client, which access.yaml applies only while .env holds
# NAMETAG_OIDC_CLIENT_SECRET, and its monitor, which Uptime Kuma keeps only
# while PERSONAL_PROFILES names circle (personal/docs/02-install.md,
# section 8).
#
#   nametag.sh        make the secret where .env holds none, add circle to
#                     PERSONAL_PROFILES, then make reload, which puts the
#                     client into Authentik and the monitor into Uptime Kuma
#   nametag.sh --off  take circle out of PERSONAL_PROFILES, then make reload.
#                     The secret and the client stay, so the VM's Nametag
#                     signs in as before when it is turned on again
#
# The secret is generated here and goes into .env through the environment,
# never an argument (lib.sh, env_put). Run as the user who owns the checkout,
# as setup.sh is.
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
command -v openssl >/dev/null || { echo "openssl is missing: sudo apt install openssl" >&2; exit 1; }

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
  secret="$(current NAMETAG_OIDC_CLIENT_SECRET)"
  if [[ -z "${secret}" || "${secret}" == generate-with* ]]; then
    secret="$(openssl rand -hex 32)"
    [[ ${#secret} -eq 64 ]] || { echo "openssl made no secret." >&2; exit 1; }
    env_put .env NAMETAG_OIDC_CLIENT_SECRET "${secret}"
    echo "Made NAMETAG_OIDC_CLIENT_SECRET in .env."
    changed=1
  else
    echo ".env already holds NAMETAG_OIDC_CLIENT_SECRET."
  fi
  unset secret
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

On the personal VM, make circle turns Nametag on there. It asks for this
.env's NAMETAG_OIDC_CLIENT_SECRET as its NAMETAG_SSO_CLIENT_SECRET, which
this prints:

  grep '^NAMETAG_OIDC_CLIENT_SECRET=' .env

Each partner's first sign-in needs email_verified: true on their account in
Authentik, under Directory, Users (personal/docs/02-install.md, section 8).
NEXT
fi
