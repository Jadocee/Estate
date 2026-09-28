#!/usr/bin/env bash
# Jellyfin's sign-in through the Authentik on the Pi, by the SSO plugin:
#   the plugin     - the release pinned below, refused unless its SHA-256 matches
#   the provider   - Authentik's OpenID provider, and the groups that may sign in
#   the button     - "Sign in with Authentik" on Jellyfin's login page
#   Quick Connect  - how a television or phone app signs in: it shows a code,
#                    approved from a browser session Authentik opened
#
#   sudo ./scripts/jellyfin-sso.sh           install and converge
#   sudo ./scripts/jellyfin-sso.sh --check   report drift, change nothing
#
# With JELLYFIN_SSO_CLIENT_ID and JELLYFIN_SSO_CLIENT_SECRET empty it does
# nothing and says so: Jellyfin keeps its own logins.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

mode=converge
case "${1:-}" in
  --check) mode=check ;;
  '') ;;
  *) echo "usage: $0 [--check]" >&2; exit 2 ;;
esac

# Root even for --check: the plugin lives under CONFIG_ROOT, which is 0750.
require_root
load_env "${ROOT}/.env"

# The pin. A new release is a decision: read its changelog, then move the
# version and the hash together. check-tags.sh reports when one exists.
SSO_VERSION=4.0.0.4
SSO_SHA256=c09f16ba31059a434ddd7f811e4f9608d4b4c4514cc80a5bf1ca33bee61e1107
SSO_GUID=505ce9d1-d916-42fa-86ca-673ef241d7df
SSO_URL="https://github.com/9p4/jellyfin-plugin-sso/releases/download/v${SSO_VERSION}/sso-authentication_${SSO_VERSION}.zip"

if [[ -z "${JELLYFIN_SSO_CLIENT_ID:-}${JELLYFIN_SSO_CLIENT_SECRET:-}" ]]; then
  echo "skip  Jellyfin single sign-on is not configured (JELLYFIN_SSO_CLIENT_ID is empty): Jellyfin keeps its own logins"
  exit 0
fi
for var in JELLYFIN_SSO_CLIENT_ID JELLYFIN_SSO_CLIENT_SECRET JELLYFIN_API_KEY \
           JELLYFIN_SSO_USER_GROUP JELLYFIN_SSO_ADMIN_GROUP; do
  [[ -n "${!var:-}" ]] || { echo "${var} is empty; single sign-on needs it (docs/02-install.md)" >&2; exit 1; }
done

plugins="${CONFIG_ROOT}/jellyfin/data/plugins"
dir="${plugins}/SSO Authentication_${SSO_VERSION}"
endpoint="https://auth.${DOMAIN}/application/o/jellyfin/"
fail=0

if [[ "$(docker inspect -f '{{.State.Running}}' media-jellyfin 2>/dev/null)" != true ]]; then
  echo "FAIL  media-jellyfin is not running: docker compose up -d jellyfin" >&2
  exit 1
fi

wait_healthy() {
  local _
  for _ in $(seq 1 60); do
    [[ "$(docker inspect -f '{{.State.Health.Status}}' media-jellyfin 2>/dev/null)" == healthy ]] && return 0
    sleep 5
  done
  echo "FAIL  media-jellyfin did not come back healthy within five minutes: docker compose logs jellyfin" >&2
  return 1
}

# --- the plugin files -----------------------------------------------------------
if [[ -f "${dir}/SSO-Auth.dll" ]]; then
  echo "OK    the SSO plugin ${SSO_VERSION} is installed"
elif [[ "${mode}" == check ]]; then
  echo "FAIL  the SSO plugin ${SSO_VERSION} is not installed: sudo ./scripts/jellyfin-sso.sh"
  fail=1
else
  tmp="$(mktemp -d)"
  trap 'rm -rf "${tmp}"' EXIT
  curl -fsSL --max-time 120 -o "${tmp}/sso.zip" "${SSO_URL}"
  if ! printf '%s  %s\n' "${SSO_SHA256}" "${tmp}/sso.zip" | sha256sum -c --status; then
    echo "FAIL  the SSO plugin download does not match the pinned SHA-256; nothing was installed" >&2
    exit 1
  fi
  python3 - "${tmp}/sso.zip" "${tmp}/plugin" <<'PY'
import sys, zipfile
archive = zipfile.ZipFile(sys.argv[1])
for name in archive.namelist():
    if name.startswith("/") or ".." in name.split("/"):
        sys.exit("refusing to extract %s" % name)
archive.extractall(sys.argv[2])
PY
  install -d -o "${PUID}" -g "${PGID}" -m 0750 "${plugins}"
  find "${plugins}" -mindepth 1 -maxdepth 1 -type d -name 'SSO Authentication_*' -exec rm -rf {} +
  mv "${tmp}/plugin" "${dir}"
  chown -R "${PUID}:${PGID}" "${dir}"
  chmod -R u=rwX,g=rX,o= "${dir}"
  echo "SET   the SSO plugin ${SSO_VERSION}, checked against its pinned SHA-256; restarting Jellyfin to load it"
  docker restart media-jellyfin >/dev/null
  wait_healthy
fi

# --- what Jellyfin has made of it ------------------------------------------------
# The plugin's Add replaces a provider's whole configuration, CanonicalLinks
# included - the map from each Authentik account to its Jellyfin user - so a
# rewrite carries the links it read, or every user would sign in as a stranger.
api_out="$(API="http://${VM_MEDIA_HOST}:8096" KEY="${JELLYFIN_API_KEY}" MODE="${mode}" \
  GUID="${SSO_GUID}" VERSION="${SSO_VERSION}" ENDPOINT="${endpoint}" \
  CLIENT_ID="${JELLYFIN_SSO_CLIENT_ID}" CLIENT_SECRET="${JELLYFIN_SSO_CLIENT_SECRET}" \
  USERS="${JELLYFIN_SSO_USER_GROUP}" ADMINS="${JELLYFIN_SSO_ADMIN_GROUP}" \
  START="https://media.${DOMAIN}/sso/OID/start/authentik" \
  python3 - <<'PY'
import json, os, urllib.error, urllib.request

env = os.environ
check = env["MODE"] == "check"
failed = False

def call(method, path, body=None):
    request = urllib.request.Request(
        env["API"] + path, method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={"Authorization": 'MediaBrowser Token="%s"' % env["KEY"],
                 "Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=20) as response:
        raw = response.read()
    return json.loads(raw) if raw.strip() else None

def say(tag, text):
    print("%-5s %s" % (tag, text))

def drift(text):
    global failed
    if check:
        failed = True
        say("FAIL", text)
        return False
    return True

def lower(d):
    return {str(k).lower(): v for k, v in (d or {}).items()}

def converge():
    global failed
    plugins = call("GET", "/Plugins") or []

    guid = env["GUID"].replace("-", "").lower()
    mine = [p for p in plugins if str(p.get("Id", "")).replace("-", "").lower() == guid]
    if not mine:
        failed = True
        say("FAIL", "Jellyfin has not loaded the SSO plugin: docker compose logs jellyfin")
    elif mine[0].get("Version") != env["VERSION"] or mine[0].get("Status") != "Active":
        failed = True
        say("FAIL", "Jellyfin reports the SSO plugin as %s %s, not %s Active"
            % (mine[0].get("Version"), mine[0].get("Status"), env["VERSION"]))
    else:
        say("OK", "Jellyfin runs the SSO plugin %s" % env["VERSION"])

    if mine and not failed:
        want = {
            "oidEndpoint": env["ENDPOINT"], "oidClientId": env["CLIENT_ID"], "oidSecret": env["CLIENT_SECRET"],
            "enabled": True, "enableAuthorization": True,
            "enableAllFolders": True, "enabledFolders": [],
            "roles": sorted({env["USERS"], env["ADMINS"]}), "adminRoles": [env["ADMINS"]],
            "enableFolderRoles": False, "folderRoleMapping": [],
            "enableLiveTvRoles": False, "liveTvRoles": [], "liveTvManagementRoles": [],
            "enableLiveTv": True, "enableLiveTvManagement": False,
            "roleClaim": "groups", "oidScopes": [],
            "defaultUsernameClaim": "preferred_username", "schemeOverride": "https",
        }
        have = lower((lower(call("GET", "/sso/OID/Get")) or {}).get("authentik"))
        wrong = sorted(k for k, v in want.items() if have.get(k.lower()) != v)
        if not wrong:
            say("OK", "the authentik provider points at %s for %s" % (env["ENDPOINT"], ", ".join(want["roles"])))
        elif drift("the authentik provider differs from .env in: %s" % ", ".join(wrong)):
            body = dict(want, newPath=have.get("newpath", True), canonicalLinks=have.get("canonicallinks") or {})
            call("POST", "/sso/OID/Add/authentik", body)
            links = len(body["canonicalLinks"])
            say("SET", "the authentik provider (%s), keeping %d linked account%s"
                % (", ".join(wrong), links, "" if links == 1 else "s"))

        brand = call("GET", "/System/Configuration/branding") or {}
        button = ('<form action="%s"><button class="raised block emby-button button-submit">'
                  'Sign in with Authentik</button></form>' % env["START"])
        css = "a.raised.emby-button { padding: 0.9em 1em; color: inherit !important; }\n.disclaimerContainer { display: block; }"
        shown = env["START"] in (brand.get("LoginDisclaimer") or "")
        styled = ".disclaimerContainer { display: block; }" in (brand.get("CustomCss") or "")
        if shown and styled:
            say("OK", "the login page offers Sign in with Authentik")
        elif drift("the login page does not offer Sign in with Authentik"):
            if not shown:
                brand["LoginDisclaimer"] = "\n".join(x for x in (button, brand.get("LoginDisclaimer") or "") if x)
            if not styled:
                brand["CustomCss"] = "\n".join(x for x in (brand.get("CustomCss") or "", css) if x)
            call("POST", "/System/Configuration/branding", brand)
            say("SET", "the Sign in with Authentik button on the login page")

        conf = call("GET", "/System/Configuration") or {}
        if conf.get("QuickConnectAvailable") is True:
            say("OK", "Quick Connect is on, so television and phone apps can sign in")
        elif drift("Quick Connect is off, and television and phone apps cannot sign in through Authentik"):
            conf["QuickConnectAvailable"] = True
            call("POST", "/System/Configuration", conf)
            say("SET", "Quick Connect on")


try:
    converge()
except urllib.error.HTTPError as exc:
    failed = True
    say("FAIL", "Jellyfin answered HTTP %d to %s%s" % (exc.code, exc.url.replace(env["API"], ""),
        " - JELLYFIN_API_KEY is refused: Dashboard -> API Keys" if exc.code == 401 else ""))
except (urllib.error.URLError, OSError, ValueError) as exc:
    failed = True
    say("FAIL", "Jellyfin's API could not be used: %s" % exc)

print("RESULT=%s" % ("fail" if failed else "ok"))
PY
)" || { printf '%s\n' "${api_out}"; exit 1; }
printf '%s\n' "${api_out}" | grep -v '^RESULT=' || true
[[ "${api_out}" == *RESULT=ok* ]] || fail=1

# --- Authentik, from where Jellyfin sits --------------------------------------------
# The browser only carries the redirect; the code is exchanged server to server,
# so Jellyfin itself must reach Authentik through the Pi - the firewall's
# exception for its fixed address. Discovery is what it asks first.
issuer="$(docker exec media-jellyfin curl -fsS -m 10 "${endpoint}.well-known/openid-configuration" 2>/dev/null |
          python3 -c 'import json, sys; print(json.load(sys.stdin).get("issuer", ""))' 2>/dev/null || true)"
if [[ "${issuer}" == "${endpoint}" ]]; then
  echo "OK    Jellyfin reaches Authentik's discovery document at ${endpoint}"
else
  echo "FAIL  Jellyfin cannot read ${endpoint}.well-known/openid-configuration${issuer:+ (issuer ${issuer})}:"
  echo "      the provider's slug is not jellyfin, or the firewall, the gateway or DNS stands between them"
  fail=1
fi

exit "${fail}"
