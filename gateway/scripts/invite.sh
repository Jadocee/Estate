#!/usr/bin/env bash
# One invitation to the household: a link that creates an Authentik account in
# jellyfin-users, works once, and expires.
#
#   make invite [FOR=name] [DAYS=7]
#   ./scripts/invite.sh [--for name] [--days 7]
#
# The name only labels the invitation in Authentik's list, under Directory,
# Invitations, which is also where one is revoked. The person chooses their
# own username. Whoever finishes joining with the link first gets the
# account, so send it privately. It opens from the LAN or over WireGuard only,
# like every name in DOMAIN: someone away from home needs a WireGuard peer
# before they can use it.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
require_root
load_env "${ROOT}/.env"

usage() { sed -n '2,/^[^#]/p' "$0" | sed '$d' | sed 's/^# \?//'; }

label=household
days=7
while [[ $# -gt 0 ]]; do
  case "$1" in
    --for) label="${2:?--for needs a name}"; shift ;;
    --days) days="${2:?--days needs a number}"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done
# Authentik keeps the label as a slug.
if [[ ! "${label}" =~ ^[A-Za-z0-9_-]{1,40}$ ]]; then
  echo "--for takes up to 40 letters, digits, '-' or '_'" >&2
  exit 1
fi
# No leading zero: bash reads 010 as octal, and the Python below as ten.
if [[ ! "${days}" =~ ^[1-9][0-9]?$ ]] || (( days < 1 || days > 30 )); then
  echo "--days takes a whole number from 1 to 30" >&2
  exit 1
fi

INVITE_PY="$(cat <<'PY'
import os
from datetime import timedelta
from django.utils.timezone import now
from authentik.core.models import User
from authentik.flows.models import Flow
from authentik.stages.invitation.models import Invitation

flow = Flow.objects.filter(slug="household-enrollment").first()
creator = (User.objects.filter(username="akadmin", is_active=True).first()
           or User.objects.filter(is_active=True, groups__is_superuser=True).order_by("pk").first())
if not flow:
    print("INVITE=noflow")
elif not creator:
    print("INVITE=nocreator")
else:
    stamp = now()
    invitation = Invitation.objects.create(
        name="%s-%s" % (os.environ["INVITE_LABEL"].lower(), stamp.strftime("%Y%m%d-%H%M%S")),
        flow=flow, single_use=True, fixed_data={}, created_by=creator,
        expires=stamp + timedelta(days=int(os.environ["INVITE_DAYS"])))
    print("INVITE=%s|%s|%s" % (invitation.invite_uuid, invitation.name,
                               invitation.expires.astimezone().strftime("%Y-%m-%d %H:%M %Z")))
PY
)"

# Bounded as authentik-blueprints.sh bounds its reads, and for the same
# reasons: a database that accepts and never answers holds ak shell for ever,
# and timeout puts the command where a read from the terminal stops it.
result="$( ( timeout -k 10 200 podman exec -e INVITE_LABEL="${label}" -e INVITE_DAYS="${days}" \
               gw-authentik-worker timeout -k 5 180 ak shell -c "${INVITE_PY}" </dev/null 2>/dev/null |
             sed -n 's/^INVITE=//p' | tail -n1 ) 2>/dev/null )"
case "${result}" in
  "")
    echo "Could not reach Authentik: gw-authentik-worker is down, or ak shell failed." >&2
    exit 1 ;;
  noflow)
    echo "Authentik has no household-enrollment flow yet. ./scripts/authentik-blueprints.sh applies it." >&2
    exit 1 ;;
  nocreator)
    echo "Authentik has no active administrator to create the invitation as." >&2
    exit 1 ;;
esac

# Forward auth admits anyone who can sign in wherever a route's application
# is bound to no group, which is what chain-authenticated and chain-household
# mean. Read from the blueprints, so a route added there is named here too.
open_routes="$(./scripts/authentik-blueprints.sh --expected 2>/dev/null | python3 -c '
import json, sys
fa = json.load(sys.stdin)["forward_auth"]
print(" ".join(sorted(p["external_host"].replace("https://", "") for p in fa.values() if not p["bindings"])))
' 2>/dev/null)"

IFS='|' read -r token name expires <<<"${result}"
# The providers sources.yaml applies with this .env, whose buttons the link's
# page shows beside a username and password.
providers=()
[[ -n "${APPLE_SERVICES_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_KEY_ID:-}" &&
   -n "${APPLE_PRIVATE_KEY:-}" ]] && providers+=(Apple)
[[ -n "${GOOGLE_CLIENT_ID:-}" && -n "${GOOGLE_CLIENT_SECRET:-}" ]] && providers+=(Google)
cat <<DONE
Invitation ${name}, for one use, until ${expires}:

  https://auth.${DOMAIN}/if/flow/household-enrollment/?itoken=${token}

The account it makes enrols a passkey or an authenticator app before its first
sign-in, and joins jellyfin-users, which Jellyfin and Homarr admit. So does
every route whose application is bound to no group: ${open_routes:-each route on chain-authenticated or chain-household (make validate lists the routers)}.
It is never in personal, which the couple's apps admit alone: that is given by
hand in Authentik, under Directory, Groups, personal.
DONE
if [[ ${#providers[@]} -eq 2 ]]; then
  offered="Apple and Google" pick=either any="Apple or Google"
elif [[ ${#providers[@]} -eq 1 ]]; then
  offered="${providers[0]}" pick=it any="${providers[0]}"
fi
if [[ ${#providers[@]} -gt 0 ]]; then
  printf '\nThe page also offers Sign in with %s, so the person may join with %s in place of a password and sign in with it from then on. The invitation still decides: no %s account admits anyone without one.\n' \
    "${offered}" "${pick}" "${any}" | fmt -w 80
fi
