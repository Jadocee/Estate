#!/usr/bin/env bash
# Jellyfin's sign-in through the Authentik on the Pi, by the SSO plugin:
#   the plugin     - the release pinned below, refused unless its SHA-256 matches,
#                    and held to its assemblies' pin once installed
#   the provider   - Authentik's OpenID provider, the plugin's only one, and the
#                    groups that may sign in
#   the accounts   - every one named sso- is the plugin's, none linked to
#                    Authentik takes an empty password, and none is local but
#                    the administrator and Janitorr's
#   the button     - "Sign in with Authentik" on Jellyfin's login page
#   Quick Connect  - how a television or phone app signs in: it shows a code,
#                    approved from a browser session Authentik opened
#
#   sudo ./scripts/jellyfin-sso.sh           install and converge
#   sudo ./scripts/jellyfin-sso.sh --check   report drift, change nothing
#
# With JELLYFIN_SSO_CLIENT_SECRET empty it does nothing and says so: Jellyfin
# keeps its own logins.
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
# version and both hashes together: the archive's, and its assemblies' as
# plugin_assemblies in scripts/lib.sh takes it, which a converge prints when
# it differs. check-tags.sh reports when one exists.
SSO_VERSION=4.0.0.4
SSO_SHA256=c09f16ba31059a434ddd7f811e4f9608d4b4c4514cc80a5bf1ca33bee61e1107
SSO_ASSEMBLIES=9fc787ccb40db27faf91b6f3cf299b66f20ff24108b3f719bb6e08f7e853da86
SSO_GUID=505ce9d1-d916-42fa-86ca-673ef241d7df
# The name the plugin gives as the authentication provider of an account it
# makes (SSOController.cs, CreateCanonicalLinkAndUserIfNotExist). Jellyfin has
# no provider by that name, so it refuses every password for such an account.
SSO_PROVIDER=Jellyfin.Plugin.SSO_Auth.Api.SSOController
# Jellyfin's own, which reads and sets the stored password.
JELLYFIN_PROVIDER=Jellyfin.Server.Implementations.Users.DefaultAuthenticationProvider
SSO_URL="https://github.com/9p4/jellyfin-plugin-sso/releases/download/v${SSO_VERSION}/sso-authentication_${SSO_VERSION}.zip"

if [[ -z "${JELLYFIN_SSO_CLIENT_SECRET:-}" ]]; then
  echo "skip  Jellyfin single sign-on is not configured (JELLYFIN_SSO_CLIENT_SECRET is empty): Jellyfin keeps its own logins"
  exit 0
fi
for var in JELLYFIN_SSO_CLIENT_ID JELLYFIN_SSO_CLIENT_SECRET JELLYFIN_API_KEY \
           JELLYFIN_SSO_USER_GROUP JELLYFIN_SSO_ADMIN_GROUP; do
  [[ -n "${!var:-}" ]] || { echo "${var} is empty; single sign-on needs it (docs/02-install.md)" >&2; exit 1; }
done
# Bash reads a variable's value as an expression in arithmetic, a command
# substituted in a subscript included, and a leading 0 as octal.
SSO_WAIT="${SSO_WAIT:-900}"
if [[ ! "${SSO_WAIT}" =~ ^(0|[1-9][0-9]{0,8})$ ]]; then
  echo "SSO_WAIT must be a whole number of seconds" >&2
  exit 2
fi

plugins="${CONFIG_ROOT}/jellyfin/data/plugins"
endpoint="https://auth.${DOMAIN}/application/o/jellyfin/"
fail=0

if [[ "$(docker inspect -f '{{.State.Running}}' media-jellyfin 2>/dev/null)" != true ]]; then
  echo "FAIL  media-jellyfin is not running: docker compose up -d jellyfin" >&2
  exit 1
fi

# --- the plugin files -----------------------------------------------------------
installed=0
jellyfin_plugin "${mode}" "${plugins}" "SSO Authentication" "${SSO_VERSION}" "${SSO_SHA256}" \
  "${SSO_URL}" SSO-Auth.dll "${SSO_ASSEMBLIES}" || installed=$?
case "${installed}" in
  0) ;;
  10)
    echo "      restarting Jellyfin to load it"
    docker restart media-jellyfin >/dev/null
    jellyfin_wait_healthy ;;
  *)
    [[ "${mode}" == check ]] || exit 1
    fail=1 ;;
esac

# --- what Jellyfin has made of it ------------------------------------------------
# The plugin's Add replaces a provider's whole configuration, CanonicalLinks
# included - the map from each Authentik account to its Jellyfin user - so a
# rewrite carries the links it read, or every user would sign in as a stranger.
api_out="$(API="http://${VM_MEDIA_HOST}:8096" KEY="${JELLYFIN_API_KEY}" MODE="${mode}" \
  GUID="${SSO_GUID}" VERSION="${SSO_VERSION}" PROVIDER="${SSO_PROVIDER}" JELLYFIN="${JELLYFIN_PROVIDER}" ENDPOINT="${endpoint}" \
  CLIENT_ID="${JELLYFIN_SSO_CLIENT_ID}" CLIENT_SECRET="${JELLYFIN_SSO_CLIENT_SECRET}" \
  USERS="${JELLYFIN_SSO_USER_GROUP}" ADMINS="${JELLYFIN_SSO_ADMIN_GROUP}" JANITORR="${JANITORR_JELLYFIN_USER:-}" \
  START="https://media.${DOMAIN}/sso/OID/start/authentik" \
  python3 - <<'PY'
import json, os, re, secrets, sys, time, urllib.error, urllib.request

env = os.environ
check = env["MODE"] == "check"
failed = False
said = False

# Jellyfin answers 503 for a while after it starts, even once /health passes,
# and this runs straight after restarting it to load the plugin.
def call(method, path, body=None):
    global said
    deadline = time.monotonic() + 120
    while True:
        request = urllib.request.Request(
            env["API"] + path, method=method,
            data=None if body is None else json.dumps(body).encode(),
            headers={"Authorization": 'MediaBrowser Token="%s"' % env["KEY"],
                     "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=20) as response:
                raw = response.read()
            return json.loads(raw) if raw.strip() else None
        except urllib.error.HTTPError as exc:
            if exc.code != 503 or time.monotonic() > deadline:
                raise
        except (urllib.error.URLError, ConnectionError):
            if time.monotonic() > deadline:
                raise
        if not said:
            print("      Jellyfin is not answering yet; waiting up to two minutes for its API", file=sys.stderr)
            said = True
        time.sleep(5)

def say(tag, text):
    print("%-5s %s" % (tag, text))

def drift(text):
    global failed
    if check:
        failed = True
        say("FAIL", "%s - make sso" % text)
        return False
    return True

def lower(d):
    return {str(k).lower(): v for k, v in (d or {}).items()}

def seal(user, policy):
    # Called while the account names Jellyfin's own provider: through the
    # plugin's, Jellyfin reports a password and sets none. A password nobody
    # knows outlasts a later save on the user page; setting it signs out the
    # account's devices, any an empty password let in among them.
    try:
        if not (call("GET", "/Users/%s" % user["Id"]) or {}).get("HasPassword"):
            call("POST", "/Users/Password?userId=%s" % user["Id"], {"NewPw": secrets.token_urlsafe(48)})
            say("SET", "a random password for %s, which signs out its devices" % user.get("Name"))
    finally:
        policy["AuthenticationProviderId"] = env["PROVIDER"]
        call("POST", "/Users/%s/Policy" % user["Id"], policy)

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
        # On Jellyfin 10.11.11 the plugin's own mark is lost as it makes an
        # account, which is then left with no password at all (AGENTS.md
        # section 5). defaultProvider is saved at every sign-in, so naming the
        # plugin there marks the account before its first sign-in returns.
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
            "defaultProvider": env["PROVIDER"],
            # The plugin page's "(Insecure)" switches, each a check of the
            # discovery document left undone (SSOController.cs, Policy.Discovery).
            "disableHttps": False, "doNotValidateEndpoints": False, "doNotValidateIssuerName": False,
        }
        configs = call("GET", "/sso/OID/Get") or {}
        have = lower(configs.get("authentik"))
        wrong = sorted(k for k, v in want.items() if have.get(k.lower()) != v)
        if not wrong:
            say("OK", "the authentik provider points at %s for %s" % (env["ENDPOINT"], ", ".join(want["roles"])))
        elif drift("the authentik provider differs from .env in: %s" % ", ".join(wrong)):
            body = dict(want, newPath=have.get("newpath", True), canonicalLinks=have.get("canonicallinks") or {})
            call("POST", "/sso/OID/Add/authentik", body)
            links = len(body["canonicalLinks"])
            say("SET", "the authentik provider (%s), keeping %d linked account%s"
                % (", ".join(wrong), links, "" if links == 1 else "s"))

        # The plugin signs in through any provider enabled on its page, by its
        # name, and one without roles admits everyone its identity provider
        # does (SSOController.cs, OidPost and SamlPost). Only Authentik asks
        # for the second factor.
        others = ["OpenID " + k for k, c in configs.items() if k != "authentik" and lower(c).get("enabled")]
        others += ["SAML " + k for k, c in (call("GET", "/sso/SAML/Get") or {}).items() if lower(c).get("enabled")]
        if others:
            failed = True
            say("FAIL", "the SSO plugin also signs in through %s, around Authentik: delete %s on the plugin's page"
                % (", ".join(sorted(others)), "it" if len(others) == 1 else "them"))
        else:
            say("OK", "the SSO plugin signs in through Authentik and no other provider")

        # The Authentik user bob signs in as sso-bob, and the plugin takes any
        # Jellyfin account of that name, ignoring case. An unmarked one it has
        # not linked is a local account it would hand over. A linked one lacks
        # the mark if made or taken over before it, and loses it when saved on
        # the dashboard's user page, which writes Jellyfin's default provider
        # back; renamed there, it keeps its link. Without a password of its own
        # it then takes an empty one, and the plugin makes each without one.
        # A converge therefore gives Jellyfin's provider back to every linked,
        # marked account for a moment, to set one where it is missing. A
        # linked account with a password and another name may be the
        # administrator, linked on the plugin's page.
        linked = {str(v).replace("-", "").lower() for v in (have.get("canonicallinks") or {}).values()}
        strays = False
        local = []
        for user in call("GET", "/Users") or []:
            name, policy = user.get("Name") or "", user.get("Policy") or {}
            uid = str(user.get("Id", "")).replace("-", "").lower()
            if policy.get("AuthenticationProviderId") == env["PROVIDER"]:
                if uid in linked and not check:
                    policy["AuthenticationProviderId"] = env["JELLYFIN"]
                    call("POST", "/Users/%s/Policy" % user["Id"], policy)
                    seal(user, policy)
                continue
            if not (name.upper().startswith("SSO-") or (uid in linked and not user.get("HasPassword"))):
                if uid not in linked and not policy.get("IsDisabled"):
                    local.append(user)
                continue
            strays = True
            if uid not in linked:
                failed = True
                say("FAIL", "the local Jellyfin account %s would let Authentik's %s sign in as it: "
                    "no local account may be named sso-, so rename or delete it" % (name, name[4:].lower()))
            elif drift("%s, linked to Authentik, also signs in with %s" % (
                    name, "a password" if user.get("HasPassword") else "an empty password")):
                seal(user, policy)
                say("SET", "%s signs in through Authentik only" % name)
        if not strays:
            say("OK", "every account named sso- is the plugin's, and none linked to Authentik takes an empty password")

        # A local account signs in with a password, around Authentik's second
        # factor. One administrator stays, for the day Authentik is down, and
        # Janitorr's account is a program's (AGENTS.md section 5).
        janitorr = env["JANITORR"].lower()
        people = [u for u in local if not janitorr or u["Name"].lower() != janitorr]
        bare = [u["Name"] for u in local if not u.get("HasPassword")]
        if len(people) > 1:
            failed = True
            say("FAIL", "%s are local accounts, which sign in around Authentik: keep one administrator, delete the "
                "rest, and invite each person through the gateway's make invite" % ", ".join(u["Name"] for u in people))
        elif people and not (people[0].get("Policy") or {}).get("IsAdministrator"):
            failed = True
            say("FAIL", "%s is a local account, which signs in around Authentik, and not an administrator: delete it, "
                "and invite its person through the gateway's make invite" % people[0]["Name"])
        if bare:
            failed = True
            say("FAIL", "the local account%s %s take%s an empty password: set one, or delete %s"
                % ("s" if len(bare) > 1 else "", ", ".join(bare), "" if len(bare) > 1 else "s",
                   "them" if len(bare) > 1 else "it"))
        if len(people) <= 1 and all((u.get("Policy") or {}).get("IsAdministrator") for u in people) and not bare:
            held = (["the administrator " + u["Name"] for u in people] +
                    ["Janitorr's " + u["Name"] for u in local if u not in people])
            say("OK", "no account is local but %s, with a password" % " and ".join(held) if held
                else "no account is local: each signs in through Authentik")

        brand = call("GET", "/System/Configuration/branding") or {}
        button = ('<form action="%s"><button class="raised block emby-button button-submit">'
                  'Sign in with Authentik</button></form>' % env["START"])
        css = "a.raised.emby-button { padding: 0.9em 1em; color: inherit !important; }\n.disclaimerContainer { display: block; }"
        # Every button written here, whatever DOMAIN it was written for: a
        # changed DOMAIN replaces the button rather than adding one.
        pre, post = button.split(env["START"])
        ours = re.compile(re.escape(pre) + r'[^"]*/sso/OID/start/authentik' + re.escape(post) + r"\n?")
        disclaimer = brand.get("LoginDisclaimer") or ""
        found = [m.strip() for m in ours.findall(disclaimer)]
        shown = found == [button]
        styled = ".disclaimerContainer { display: block; }" in (brand.get("CustomCss") or "")
        if shown and styled:
            say("OK", "the login page offers Sign in with Authentik")
        elif drift("the login page offers Sign in with Authentik more than once" if button in found and not shown
                   else "the login page does not offer Sign in with Authentik"):
            if not shown:
                brand["LoginDisclaimer"] = "\n".join(x for x in (button, ours.sub("", disclaimer)) if x)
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
    hint = {401: " - JELLYFIN_API_KEY is refused: Dashboard -> API Keys",
            503: " - Jellyfin is still starting: run this again once docker compose ps shows it healthy"}
    say("FAIL", "Jellyfin answered HTTP %d to %s%s" % (exc.code, exc.url.replace(env["API"], ""), hint.get(exc.code, "")))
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
#
# On an install the gateway may still be coming up, or Authentik still running
# its first migrations, so a converge waits up to SSO_WAIT seconds for what
# can clear by itself, and says what stands in the way meanwhile. What cannot
# clear by itself ends the wait at once. A check asks once.

# One attempt, as "ok", "wait <cause>" or "stop <cause>".
discovery() {
  local out rc=0 code body issuer
  out="$(timeout -k 10 30 docker exec media-jellyfin curl -sS -m 10 -w '\n%{http_code}' \
         "${endpoint}.well-known/openid-configuration" 2>&1)" || rc=$?
  code="${out##*$'\n'}"
  body="${out%$'\n'*}"
  case "${rc}" in
    0) ;;
    6)  echo "wait auth.${DOMAIN} does not resolve from Jellyfin: DNS_SERVERS, or AdGuard's *.${DOMAIN} rewrite on the Pi"; return ;;
    7)  echo "wait nothing accepts a connection at auth.${DOMAIN}:443: the gateway is down"; return ;;
    # This VM's forward chain drops, never rejects, so a stale exception for
    # Jellyfin shows as a timeout.
    28) echo "wait auth.${DOMAIN} did not answer within 10 seconds: this VM's firewall drops Jellyfin's request unless its exception for Jellyfin is loaded as .env renders it (make firewall-check), or the gateway is not answering"; return ;;
    35|60) echo "wait Jellyfin does not trust the certificate auth.${DOMAIN} presents: the gateway's wildcard may still be being issued"; return ;;
    124|137) echo "wait Jellyfin's request was still open after 30 seconds"; return ;;
    *)  echo "wait Jellyfin could not ask: $(grep -m1 -E '^(curl: |Error)' <<<"${out}" || echo "exit ${rc}")"; return ;;
  esac
  case "${code}" in
    200) ;;
    404)
      if [[ "${body}" == "404 page not found"* ]]; then
        echo "wait the gateway has no route for auth.${DOMAIN} yet: Traefik adds it once authentik-server runs"
      else
        echo "wait Authentik answers, and has no application jellyfin yet: the gateway's authentik step declares it, on install and on make reload"
      fi
      return ;;
    403) echo "stop the gateway refused Jellyfin's address with 403: this VM must be inside the gateway's LAN_SUBNET, and not banned by its CrowdSec"; return ;;
    502|503|504) echo "wait the gateway answers ${code}: Authentik is starting, or down"; return ;;
    *)   echo "wait Authentik answered HTTP ${code}"; return ;;
  esac
  issuer="$(python3 -c 'import json, sys; print(json.load(sys.stdin).get("issuer", ""))' <<<"${body}" 2>/dev/null || true)"
  if [[ "${issuer}" == "${endpoint}" ]]; then
    echo ok
  else
    echo "stop the discovery document names the issuer ${issuer:-nothing}, not ${endpoint}: DOMAIN differs between this .env and the gateway's"
  fi
}

began=${SECONDS}
said=$(( SECONDS - 60 ))
last=""
result="$(discovery)"
if [[ "${mode}" != check ]]; then
  while [[ "${result}" == wait* ]] && (( SECONDS - began < SSO_WAIT )); do
    if [[ "${result}" != "${last}" ]] || (( SECONDS - said >= 60 )); then
      echo "      waiting for Authentik ($(( (SECONDS - began) / 60 ))m of $(( (SSO_WAIT + 59) / 60 ))): ${result#wait }"
      last="${result}"
      said=${SECONDS}
    fi
    sleep 10
    result="$(discovery)"
  done
fi
if [[ "${result}" == ok ]]; then
  echo "OK    Jellyfin reaches Authentik's discovery document at ${endpoint}"
else
  echo "FAIL  Jellyfin cannot read ${endpoint}.well-known/openid-configuration: ${result#* }"
  if [[ "${result}" == wait* && "${mode}" != check ]]; then
    echo "      still so after $(( (SSO_WAIT + 59) / 60 ))m; make sso tries again"
  fi
  fail=1
fi

exit "${fail}"
