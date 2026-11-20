#!/usr/bin/env bash
# Pre-flight checks. Run before every change, not just the first; setup.sh
# runs it before it touches the host, and make up, restart and update before
# they start anything.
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

# A check written in Python prints 'OK ', 'FAIL ' and 'NOTE ' lines, which
# this hands to pass, bad and note. Any other line is a failure, and so is no
# line at all: a check that died before it printed has checked nothing, and
# must not read as one that found nothing wrong.
#   report NAME OUTPUT
report() {
  local name="$1" out="$2" line
  [[ -n "${out}" ]] || { bad "${name} printed nothing, so it was NOT checked"; return; }
  while IFS= read -r line; do
    case "${line}" in
      "OK "*) pass "${line#OK }" ;;
      "FAIL "*) bad "${line#FAIL }" ;;
      "NOTE "*) note "${line#NOTE }" ;;
      "") ;;
      *) bad "${name}: ${line}" ;;
    esac
  done <<<"${out}"
}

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
# not. A key given twice is one value to whichever reader takes the last, and
# setup.sh writes a generated secret over the first.
envsyntax="$(python3 - .env <<'ENVPY'
import re, sys
out, seen = [], {}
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
    if key in seen:
        out.append("%s is set on line %d and again on line %d: one of them is ignored, and setup.sh writes"
                   " a generated secret over the first" % (key, seen[key], n))
    seen.setdefault(key, n)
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
)" || envsyntax="${envsyntax:-the check stopped on the error above, so nothing in it was checked}"
if [[ "${envsyntax}" == CLEAN ]]; then
  pass ".env is plain KEY=value throughout, so Compose and the scripts read the same values"
else
  bad ".env has lines Compose and the scripts read differently - write each as KEY=value, unquoted:"
  printf '%s\n' "${envsyntax}" | sed 's/^/      /'
fi

# --- the values themselves ------------------------------------------------------
fw_values="$(firewall_values)" ||
  fw_values="firewall_values in scripts/lib.sh did not run - LAN_IF, PI_LAN_IP, ADMIN_SUBNET and DNS_SERVERS were NOT checked"
values="$(FIREWALL_VALUES="${fw_values}" KNOWN_PROFILES="${KNOWN_PROFILES}" RUN_ONLY_PROFILES="${RUN_ONLY_PROFILES}" \
          PERSONAL_RANGE="${PERSONAL_RANGE}" REPO="${ROOT}" python3 - .env <<'VALUES'
import datetime, ipaddress, os, re, sys

env = {}
for raw in open(sys.argv[1]):
    m = re.match(r"([A-Za-z_][A-Za-z0-9_]*)=(.*)$", raw.rstrip("\n"))
    if m:
        env[m.group(1)] = m.group(2)
# The four values the firewall is rendered from are judged by lib.sh's
# firewall_values, which firewall.sh runs too; below they are only related to
# the rest.
out = ["FAIL " + line for line in os.environ["FIREWALL_VALUES"].splitlines()]
def fail(msg): out.append("FAIL " + msg)
def note(msg): out.append("NOTE " + msg)

required = """TZ DOMAIN LAN_IF VM_PERSONAL_HOST PI_LAN_IP ADMIN_SUBNET DNS_SERVERS
CONFIG_ROOT PUID PGID UMASK COMPOSE_FILE MONICA_MAIL_MAILER MONICA_MAIL_FROM_ADDRESS
OPENGYM_INVITE_ONLY BACKUP_DEST BACKUP_KEEP""".split()
# setup.sh generates each of these once, and never one a database already
# holds. Compose reads every stack file whatever the profiles, so Monica's are
# needed while Monica is off as well.
generated = """GHOSTFOLIO_DB_PASSWORD GHOSTFOLIO_REDIS_PASSWORD GHOSTFOLIO_ACCESS_TOKEN_SALT
GHOSTFOLIO_JWT_SECRET MONICA_APP_KEY MONICA_HASH_SALT MONICA_DB_PASSWORD MONICA_DB_ROOT_PASSWORD""".split()
missing = [k for k in required if not env.get(k)]
if missing:
    fail("missing or empty in .env: " + ", ".join(missing))
missing = [k for k in generated if not env.get(k)]
if missing:
    fail("missing or empty in .env: " + ", ".join(missing) + " - ./scripts/setup.sh --from env generates them")

for k, v in env.items():
    if "example.com" in v:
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

docker_range = ipaddress.ip_network(os.environ["PERSONAL_RANGE"])
vm = ip("VM_PERSONAL_HOST")
pi = parsed(ipaddress.IPv4Address, env.get("PI_LAN_IP", ""))
admin = parsed(lambda v: ipaddress.IPv4Network(v, strict=True), env.get("ADMIN_SUBNET", ""))
if vm and vm.version != 4:
    fail(f"VM_PERSONAL_HOST {vm} is not an IPv4 address")
    vm = None
if vm and pi and vm == pi:
    fail("VM_PERSONAL_HOST and PI_LAN_IP are the same address")
if vm and vm in docker_range:
    fail(f"VM_PERSONAL_HOST {vm} is inside {docker_range}, the stack's container networks")
if vm and not vm.is_private:
    fail(f"VM_PERSONAL_HOST {vm} is not a private address")
elif vm and (vm.is_unspecified or vm.is_loopback or vm.is_link_local or vm.is_reserved):
    fail(f"VM_PERSONAL_HOST {vm} is not a LAN host's address: it is unspecified, loopback, link-local or reserved")
# The gateway refuses the same overlap from its side: the Pi masquerades to
# PI_LAN_IP, and chain-admin must not admit the host it protects.
if admin and vm and vm in admin:
    fail(f"ADMIN_SUBNET {admin} contains VM_PERSONAL_HOST - the gateway's validate.sh rejects that too")
# Every address the stack is reached at and signs in through is built from
# it, and Ghostfolio holds Authentik's issuer to it byte for byte.
domain = env.get("DOMAIN", "")
if domain and not re.fullmatch(r"(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]", domain):
    fail(f"DOMAIN={domain!r} is not a lower-case domain name such as home.example.net: each app's address,"
         " and Authentik's, is built from it")

for k in ("PUID", "PGID"):
    if not re.fullmatch(r"[1-9][0-9]{2,5}", env.get(k, "")):
        fail(f"{k} must be a numeric ID of 100 or more, not root's")
if env.get("UMASK") not in ("002", "022", "027", "007"):
    fail(f"UMASK={env.get('UMASK')!r} must be 002, 022, 027 or 007 - kept, as on the media VM, for the first image that reads it")
for k in ("CONFIG_ROOT", "BACKUP_DEST"):
    v = env.get(k, "")
    if v and (not v.startswith("/") or v.rstrip("/") in ("", "/srv", "/mnt", "/home", "/var")):
        fail(f"{k}={v!r} must be an absolute directory of its own")
def within(path, root):
    path, root = os.path.normpath(path), os.path.normpath(root)
    return path == root or path.startswith(root + "/")
config, dest, repo = env.get("CONFIG_ROOT", ""), env.get("BACKUP_DEST", ""), os.environ["REPO"]
if dest and config and within(dest, config):
    fail(f"BACKUP_DEST={dest!r} is inside CONFIG_ROOT, which backup.sh archives whole - each archive would hold every earlier one")
elif dest and config and within(config, dest):
    fail(f"CONFIG_ROOT={config!r} is inside BACKUP_DEST, which backup.sh keeps root's alone and prunes, drills and sweeps"
         " - the stack's state would sit among its archives")
for k, v in (("CONFIG_ROOT", config), ("BACKUP_DEST", dest)):
    if v.startswith("/") and (within(v, repo) or within(repo, v)):
        fail(f"{k}={v!r} and the repository are one tree or nested - what the containers and backup.sh write"
             " would mix with the operator's checkout")
# backup.sh's prune, the drill's choice and the sweep of a killed run's files
# each list it with find, which does not follow a link it starts from.
if dest and os.path.islink(dest.rstrip("/")):
    fail(f"BACKUP_DEST={dest!r} is a link: the prune, the drill and the sweep would find nothing in it - "
         "name the directory it points to")
if not re.fullmatch(r"[1-9][0-9]*", env.get("BACKUP_KEEP", "")):
    fail("BACKUP_KEEP must be a positive number of archives")

# --- secrets --------------------------------------------------------------------
# setup.sh makes both of these 32 hex characters: the database's sits inside
# Ghostfolio's DATABASE_URL, where anything else would need escaping.
for k, why in (("GHOSTFOLIO_DB_PASSWORD", " - DATABASE_URL carries it unescaped"), ("GHOSTFOLIO_REDIS_PASSWORD", "")):
    if env.get(k) and not re.fullmatch(r"[0-9a-f]{32,}", env[k]):
        fail(f"{k} is not 32 or more lowercase hex characters, the form setup.sh generates{why}")
for k, least in (("GHOSTFOLIO_ACCESS_TOKEN_SALT", 32), ("GHOSTFOLIO_JWT_SECRET", 32), ("MONICA_HASH_SALT", 16),
                 ("MONICA_DB_PASSWORD", 16), ("MONICA_DB_ROOT_PASSWORD", 16)):
    if env.get(k) and len(env[k]) < least:
        fail(f"{k} is shorter than {least} characters")
# Monica's cipher is AES-256-CBC, whose key Laravel takes as exactly 32 bytes,
# as it stands or as base64: and their encoding; any other length, and its
# encrypter, which every request's cookies pass through, will not start
# (Encrypter::supported in monica:4.1.2-apache). Its own placeholder is 32
# characters, and the entrypoint takes it as unset.
key = env.get("MONICA_APP_KEY", "")
if key == "ChangeMeBy32KeyLengthOrGenerated":
    fail("MONICA_APP_KEY still holds Monica's placeholder: empty it, and setup.sh --from env generates one")
elif key.startswith("base64:"):
    import base64, binascii
    try:
        raw = base64.b64decode(key[7:], validate=True)
    except (binascii.Error, ValueError):
        raw = b""
    if len(raw) != 32:
        fail("MONICA_APP_KEY is base64: and something other than the base64 of 32 bytes, which Laravel's AES-256-CBC refuses")
elif key and len(key.encode()) != 32:
    fail(f"MONICA_APP_KEY is {len(key.encode())} bytes; Laravel's AES-256-CBC takes 32, as setup.sh generates,"
         " or base64: and the base64 of 32")

# --- single sign-on -------------------------------------------------------------
# Every client is the gateway's: its access.yaml fixes each ID, and its
# setup.sh makes each secret, which is copied here. Each app refuses to start
# without its own, so all four are required, and the gateway is installed
# first.
clients = {"ACTUAL": "actual", "GHOSTFOLIO": "ghostfolio", "WALLOS": "wallos", "LINKDING": "linkding"}
for app, cid in clients.items():
    if env.get(f"{app}_SSO_CLIENT_ID") != cid:
        fail(f"{app}_SSO_CLIENT_ID is {env.get(app + '_SSO_CLIENT_ID', '')!r}, not {cid!r}, the client the gateway's access.yaml declares")
    secret = env.get(f"{app}_SSO_CLIENT_SECRET", "")
    if not secret:
        fail(f"{app}_SSO_CLIENT_SECRET is empty: copy the gateway's {app}_OIDC_CLIENT_SECRET, from its .env, here")
    elif not re.fullmatch(r"[A-Za-z0-9._~-]{32,}", secret):
        fail(f"{app}_SSO_CLIENT_SECRET is not 32 or more of A-Z a-z 0-9 . _ ~ -, which the gateway's validate.sh"
             f" holds its {app}_OIDC_CLIENT_SECRET to")
# One value in two places is one secret: revoking either revokes both.
secrets = [k for k in generated + [f"{a}_SSO_CLIENT_SECRET" for a in clients] if env.get(k)]
for i, a in enumerate(secrets):
    for b in secrets[i + 1:]:
        if env[a] == env[b]:
            fail(f"{a} and {b} are the same value; each must be replaceable on its own")

# --- Monica's mail --------------------------------------------------------------
profiles = [p.strip() for p in env.get("COMPOSE_PROFILES", "").split(",") if p.strip()]
mailer = env.get("MONICA_MAIL_MAILER", "")
if mailer and mailer not in ("log", "smtp"):
    fail(f"MONICA_MAIL_MAILER={mailer!r} must be log or smtp")
if mailer == "smtp":
    host, port, enc = (env.get("MONICA_MAIL_" + k, "") for k in ("HOST", "PORT", "ENCRYPTION"))
    lacking = [f"MONICA_MAIL_{k}" for k, v in (("HOST", host), ("PORT", port), ("ENCRYPTION", enc)) if not v]
    if lacking:
        fail("MONICA_MAIL_MAILER=smtp needs " + ", ".join(lacking))
    # The firewall lets Monica's two addresses reach the internet on these
    # two ports and nowhere else, so any other would time out every mail.
    if port and port not in ("465", "587"):
        fail(f"MONICA_MAIL_PORT={port!r}: the firewall lets Monica send on 465 and 587 alone - 465 with ssl, or 587 with tls")
    # Monica 4.1.2's mailer encrypts by the port, whatever this says: TLS
    # from the start on 465, the server's certificate checked; on 587,
    # STARTTLS only where the server offers it (MailManager::
    # createSmtpTransport, Symfony Mailer 6.4.7's EsmtpTransport, which has
    # no way to require it), and AUTH after it either way. A server that
    # offered none received the password in clear, so 587 is noted. The
    # encryption is held to the two names .env.example gives it all the same,
    # for the release that reads it.
    if port == "587":
        note("MONICA_MAIL_PORT=587: Monica uses STARTTLS there only when the server offers it, and cannot insist,"
             " so where the offer is missing or stripped on the way its password and every mail go in clear -"
             " 465 with ssl is TLS from the first byte (.env.example)")
    if enc and enc not in ("tls", "ssl"):
        fail(f"MONICA_MAIL_ENCRYPTION={enc!r} must be ssl, with 465, or tls, with 587")
    if parsed(ipaddress.ip_address, host) and not ipaddress.ip_address(host).is_global:
        fail(f"MONICA_MAIL_HOST={host} is not on the internet, where the firewall lets Monica's mail go, and nowhere else")
elif mailer == "log" and "people" in profiles:
    note("Monica's mail is logged, not sent: an invitation's key is read from the database (docs/02-install.md,"
         " section 4, step 5), and reminders appear on its dashboard alone")
sender = env.get("MONICA_MAIL_FROM_ADDRESS", "")
if sender and not re.fullmatch(r"[^@\s]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+", sender):
    fail(f"MONICA_MAIL_FROM_ADDRESS={sender!r} is not a mail address; Monica fails every mail without one")

# --- the household ledger -------------------------------------------------------
# Empty is allowed while the mirror is off; a value that is set is checked as
# the job checks it (tools/household/src/config.js), so a mistake is named
# here rather than by the first run of the timer.
def h(k): return env.get("HOUSEHOLD_" + k, "")
mirror = h("MIRROR") or "false"
if mirror not in ("true", "false"):
    fail("HOUSEHOLD_MIRROR must be true or false")
if mirror == "true":
    lacking = ["HOUSEHOLD_" + k for k in ("TOKEN", "SINCE", "SPLIT", "A_NAME", "A_BUDGET", "A_ACCOUNTS", "A_SETTLE_MATCH",
                                         "B_NAME", "B_BUDGET", "B_ACCOUNTS", "B_SETTLE_MATCH") if not h(k)]
    if lacking:
        fail("HOUSEHOLD_MIRROR is true, and the mirror needs " + ", ".join(lacking) + " (docs/06-household.md, section 3)")
    if not env.get("ALERT_URL"):
        note("HOUSEHOLD_MIRROR is true and ALERT_URL is empty: a mirror that fails, or IOU accounts that disagree, tell no one")
# Actual makes every session token a UUID (account-db at 26.11.0, as 26.9.0).
if h("TOKEN") and not re.fullmatch(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", h("TOKEN")):
    fail("HOUSEHOLD_TOKEN is not a session token, which Actual makes a UUID: copy the token alone (docs/06-household.md, section 3)")
if h("SINCE"):
    try:
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", h("SINCE")):
            raise ValueError
        datetime.date.fromisoformat(h("SINCE"))
    except ValueError:
        fail(f"HOUSEHOLD_SINCE={h('SINCE')!r} is not a day as YYYY-MM-DD")
if h("SPLIT") and not (re.fullmatch(r"[0-9]{1,2}", h("SPLIT")) and 1 <= int(h("SPLIT")) <= 99):
    fail(f"HOUSEHOLD_SPLIT={h('SPLIT')!r} is not A's whole percentage, from 1 to 99")
for p, o in (("A", "B"), ("B", "A")):
    if len(h(p + "_NAME")) > 40:
        fail(f"HOUSEHOLD_{p}_NAME is longer than 40 characters")
    names = h(p + "_ACCOUNTS")
    accounts = [a.strip() for a in names.split(",")] if names else []
    if any(not a for a in accounts):
        fail(f"HOUSEHOLD_{p}_ACCOUNTS has an empty name between commas - the names are comma-separated, so an account"
             " whose name holds a comma cannot be listed: rename it in Actual")
    if len(set(accounts)) != len(accounts):
        fail(f"HOUSEHOLD_{p}_ACCOUNTS names an account twice")
    if h(o + "_NAME") and f"IOU {h(o + '_NAME')}" in accounts:
        fail(f"HOUSEHOLD_{p}_ACCOUNTS lists IOU {h(o + '_NAME')}, the IOU account itself: shares would be split into it again")
    # Matched anywhere in a bank's description, in any case.
    if h(p + "_SETTLE_MATCH") and len(h(p + "_SETTLE_MATCH")) < 4:
        fail(f"HOUSEHOLD_{p}_SETTLE_MATCH is shorter than 4 characters, which would match ordinary purchases")
if h("A_NAME") and h("A_NAME").lower() == h("B_NAME").lower():
    fail("HOUSEHOLD_A_NAME and HOUSEHOLD_B_NAME are the same name")
if h("A_BUDGET") and h("A_BUDGET") == h("B_BUDGET"):
    fail("HOUSEHOLD_A_BUDGET and HOUSEHOLD_B_BUDGET name the same budget")

# Up's feed (docs/06-household.md, section 11), checked as up-fetch and the
# job check it (tools/household/src/config.js): a partner is fed with a token,
# accounts and a cut-over date together, or with none of them.
up = h("UP") or "false"
if up not in ("true", "false"):
    fail("HOUSEHOLD_UP must be true or false")
if (h("UP_TAGS") or "true") not in ("true", "false"):
    fail("HOUSEHOLD_UP_TAGS must be true or false")
fed = []
for p, o in (("A", "B"), ("B", "A")):
    token, raw, since = h(p + "_UP_TOKEN"), h(p + "_UP_ACCOUNTS"), h(p + "_UP_SINCE")
    if not (token or raw or since):
        continue
    lacking = [f"HOUSEHOLD_{p}_UP_{k}" for k, v in (("TOKEN", token), ("ACCOUNTS", raw), ("SINCE", since)) if not v]
    if lacking:
        fail(f"HOUSEHOLD_{p}'s Up feed lacks " + ", ".join(lacking) + ": a partner is fed with all three, or none")
    else:
        fed.append(p)
    if re.search(r"\s", token):
        fail(f"HOUSEHOLD_{p}_UP_TOKEN holds a space: copy the token alone")
    pairs = [x.split("=") for x in raw.split(",")] if raw else []
    if any(len(x) != 2 or not x[0].strip() or not x[1].strip() for x in pairs):
        fail(f"HOUSEHOLD_{p}_UP_ACCOUNTS is not Up name=Actual name, comma-separated")
    else:
        ups, actuals = [x[0].strip() for x in pairs], [x[1].strip() for x in pairs]
        if len(set(ups)) != len(ups):
            fail(f"HOUSEHOLD_{p}_UP_ACCOUNTS names an Up account twice")
        if len(set(actuals)) != len(actuals):
            fail(f"HOUSEHOLD_{p}_UP_ACCOUNTS feeds two Up accounts into one Actual account")
        if h(o + "_NAME") and f"IOU {h(o + '_NAME')}" in actuals:
            fail(f"HOUSEHOLD_{p}_UP_ACCOUNTS feeds into IOU {h(o + '_NAME')}, the IOU account itself")
    if since:
        try:
            if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", since):
                raise ValueError
            datetime.date.fromisoformat(since)
        except ValueError:
            fail(f"HOUSEHOLD_{p}_UP_SINCE={since!r} is not a day as YYYY-MM-DD")
if up == "true":
    if not fed:
        fail("HOUSEHOLD_UP is true, and no partner has an Up token, accounts and a cut-over date (docs/06-household.md, section 11)")
    if mirror != "true":
        note("HOUSEHOLD_UP is true and HOUSEHOLD_MIRROR is false: the feed runs only by hand, make feeds")

# --- backups --------------------------------------------------------------------
# An age recipient is bech32: a mistyped character fails its checksum, which
# age would otherwise refuse only at night, failing that night's backup.
def bech32_hrp(s):
    charset = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"
    hrp, _, data = s.rpartition("1")
    if not hrp or len(data) < 6 or any(c not in charset for c in data):
        return None
    chk = 1
    for v in [ord(c) >> 5 for c in hrp] + [0] + [ord(c) & 31 for c in hrp] + [charset.index(c) for c in data]:
        top, chk = chk >> 25, (chk & 0x1ffffff) << 5 ^ v
        for i, g in enumerate((0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3)):
            chk ^= g if (top >> i) & 1 else 0
    return hrp if chk == 1 else None
recipient = env.get("BACKUP_AGE_RECIPIENT", "")
if not recipient:
    fail("BACKUP_AGE_RECIPIENT is empty, and it is required: each archive holds the household's finances and .env,"
         " sign-in secrets and all - age-keygen -o ~/.age/personal.key, keep the key off this VM, and put its public half here")
else:
    hrp = bech32_hrp(recipient)
    if not (hrp == "age" and len(recipient) == 62 or hrp and hrp.startswith("age1")):
        fail("BACKUP_AGE_RECIPIENT is not an age recipient (age1 and 58 more, as age-keygen prints it):"
             " a character is wrong, or it is the private key's line")
remote = env.get("BACKUP_OFFBOX_REMOTE", "")
if remote:
    # Not echoed: an inline connection string is the credential itself.
    name = remote.split(":", 1)[0]
    if ":" not in remote or not name or re.search(r"[,=]", name):
        fail("BACKUP_OFFBOX_REMOTE must be a named rclone remote and a path, such as b2:house-backups/personal -"
             " an inline connection string or a ',key=value' override puts the credential on rclone's command line,"
             " and backup-push.sh refuses it")
else:
    note("BACKUP_OFFBOX_REMOTE is empty, so no archive leaves this VM: one failed disk loses the budgets and every"
         " backup of them. That is the owner's decision to make (docs/05-operations.md, Backups), not a default to forget")
alert = env.get("ALERT_URL", "")
if alert and not re.fullmatch(r"https?://[^\s\"\\]+", alert):
    fail("ALERT_URL must be an http(s) URL, such as https://ntfy.sh/<topic>")

# --- openGym ------------------------------------------------------------------
# openGym reads 1, true, yes or on as on and anything else as off
# (api/server.js at 1.4.5); 0 and 1 alone here, so the file says which.
if env.get("OPENGYM_INVITE_ONLY") and env["OPENGYM_INVITE_ONLY"] not in ("0", "1"):
    fail(f"OPENGYM_INVITE_ONLY is {env['OPENGYM_INVITE_ONLY']!r}, not 0 or 1")
elif env.get("OPENGYM_INVITE_ONLY") == "0" and "gym" in profiles:
    note("openGym takes a profile from whoever reaches it while OPENGYM_INVITE_ONLY is 0: set it to 1 once both"
         " of you have one (docs/02-install.md)")
# Its account IDs are 12 random bytes in base64url (api/server.js).
admins = [a for a in env.get("OPENGYM_ADMIN_UIDS", "").split(",") if a]
bad_ids = [a for a in admins if not re.fullmatch(r"[A-Za-z0-9_-]{16}", a)]
if bad_ids:
    fail("OPENGYM_ADMIN_UIDS holds " + ", ".join(repr(a) for a in bad_ids) + ", not openGym account IDs: 16 letters,"
         " digits, - or _, from Settings, Account, comma-separated with no space")
elif admins:
    note(f"openGym's admin dashboard admits {len(admins)} account(s): it shows every profile's workouts")

# --- profiles -------------------------------------------------------------------
known = set(os.environ["KNOWN_PROFILES"].split())
run_only = set(os.environ["RUN_ONLY_PROFILES"].split())
for p in profiles:
    if p in run_only:
        fail(f"COMPOSE_PROFILES names {p!r}, whose services are run, never started: up would start the household job"
             " with no command and up --wait fail as it exits - make household, make mirror and its timer run it")
    elif p not in known:
        fail(f"COMPOSE_PROFILES names {p!r}, which no service carries - a typo starts nothing and says nothing")

files = env.get("COMPOSE_FILE", "").split(":")
if not files or files[0] != "compose.yaml":
    fail("COMPOSE_FILE must start with compose.yaml")
for f in files:
    if f and not os.path.isfile(f):
        fail(f"COMPOSE_FILE names {f}, which does not exist")

if not any(line.startswith("FAIL ") for line in out):
    out.insert(0, "OK addresses, secrets, sign-in, mail, the household ledger, backups and profiles are consistent")
print("\n".join(out))
VALUES
)" || values="FAIL the values check stopped on the error above, so nothing in it was checked"
report "the values check" "${values}"

# --- rendering --------------------------------------------------------------
# Every tree renders with the real values, and once more with every profile on,
# so a template error on a path that is off today cannot wait until the day it
# is switched on. Nothing here renders inside a container, so the firewall's
# is the one tree.
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
if render_out="$(render_trees "${ROOT}" "${work}/real" nftables 2>&1)"; then
  pass "every template renders with this .env"
else
  bad "a template does not render with this .env:"
  printf '%s\n' "${render_out}" | grep ERROR | sed 's/^/      /'
fi
all_profiles="$(tr ' ' ',' <<<"${KNOWN_PROFILES}")"
if render_all="$(COMPOSE_PROFILES="${all_profiles}" render_trees "${ROOT}" "${work}/all" nftables 2>&1)"; then
  pass "every template renders with every profile on"
else
  bad "a template fails with every profile on:"
  printf '%s\n' "${render_all}" | grep ERROR | sed 's/^/      /'
fi

# A template may only use what render.sh substitutes.
drift="$(python3 - <<'DRIFT'
import re, glob
vars_ = set(re.search(r"VARS='([^']*)'", open("scripts/render.sh").read()).group(1).split())
out = []
for tmpl in sorted(glob.glob("config/templates/**/*.tmpl", recursive=True)):
    used = set(re.findall(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}", open(tmpl).read()))
    for v in sorted(used - vars_):
        out.append(f"{tmpl} uses ${{{v}}}, which is not in VARS in scripts/render.sh")
print("\n".join(out))
DRIFT
)" || drift="${drift:-the check stopped on the error above, so nothing in it was checked}"
if [[ -z "${drift}" ]]; then
  pass "every template variable is in render.sh's VARS"
else
  bad "template variables have drifted:"; printf '%s\n' "${drift}" | sed 's/^/      /'
fi

# --- the firewall -----------------------------------------------------------
# nft -c needs a netlink socket even to parse. An unprivileged user namespace
# is enough on Debian 13; otherwise root, or passwordless sudo.
nft_file="${work}/real/nftables/personal.nft"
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
  # The rules as nft reads them, for the invariants below: 172.29.1.11/32,
  # 2887581963 and 0xac1d010b are each 172.29.1.11 to it. Loaded in a scratch
  # namespace, as firewall.sh --check does, and listed twice: as JSON to be
  # read, and as nft prints each rule, by its handle, to name one in a failure.
  # The namespace's tables are listed too, which are all the file made there.
  if [[ "${nft_rc}" -eq 0 ]]; then
    if [[ $EUID -eq 0 ]]; then
      scratch=(unshare --net)
    elif unshare -rn true 2>/dev/null; then
      scratch=(unshare -rn)
    else
      scratch=(sudo -n unshare --net)
    fi
    "${scratch[@]}" sh -c 'nft -f "$1" && nft -s -a list table inet personal && echo "@@JSON@@" && nft -j list table inet personal && echo "@@TABLES@@" && nft -j list tables' \
      sh "${nft_file}" > "${work}/nft.both" 2>/dev/null || : > "${work}/nft.both"
    awk '/^@@JSON@@$/ { exit } { print }' "${work}/nft.both" > "${work}/nft.txt"
    awk '/^@@TABLES@@$/ { exit } json { print } /^@@JSON@@$/ { json = 1 }' "${work}/nft.both" > "${work}/nft.json"
    awk 'tables { print } /^@@TABLES@@$/ { tables = 1 }' "${work}/nft.both" > "${work}/nft.tables"
  fi
fi

# --- the firewall's one table -----------------------------------------------
# firewall.sh loads the rendered file whole, and nftables.service loads it at
# every boot, so it must replace table inet personal and do nothing else
# (AGENTS.md section 3, invariant 13). A second table acts where nothing here
# reads it: a prerouting chain in one could give a LAN host the Pi's address
# before this table sees it. A flush ruleset, which Debian's own
# nftables.conf opens with, or a delete of another table empties Docker's,
# and its isolation of one network from another with them. nft lists no
# trace of a flush or a delete, so the file's statements are read here as
# nft's scanner reads them: one ends at a newline or ';' outside braces, '#'
# opens a comment outside a double-quoted string, and a backslash before a
# newline joins two lines. The shape check below holds what nft made of the
# file to table inet personal too.
if [[ -f "${nft_file}" ]]; then
  onetable="$(python3 - "${nft_file}" <<'ONETABLE'
import sys
text = open(sys.argv[1]).read()
said, now, depth, i = [], [], 0, 0
while i < len(text):
    c = text[i]
    if c == '"':
        j = text.find('"', i + 1)
        j = len(text) if j < 0 else j
        if not depth:
            now.append(text[i:j + 1])
        i = j + 1
        continue
    if c == "#":
        j = text.find("\n", i)
        i = len(text) if j < 0 else j
        continue
    if c == "\\" and text[i + 1:i + 2] == "\n":
        now.append(" ")
        i += 2
        continue
    if c == "{":
        now.append(" { ... } " if not depth else "")
        depth += 1
    elif c == "}":
        depth -= 1
    elif not depth and c in "\n;":
        said.append(" ".join("".join(now).split()))
        now = []
    elif not depth:
        now.append(c)
    i += 1
said = [s for s in said + [" ".join("".join(now).split())] if s]
head, block = ["table inet personal", "delete table inet personal"], "table inet personal { ... }"
if said[:2] != head or len(said) < 3 or set(said[2:]) != {block}:
    print("FAIL the rendered firewall must replace table inet personal and do nothing else - table inet personal,"
          " delete table inet personal, then the table - and it reads: " + "; ".join(said))
else:
    print("OK the firewall's file replaces table inet personal and touches no other table")
ONETABLE
)" || onetable="FAIL the check stopped on the error above, so what the firewall's file does beyond table inet personal was NOT checked"
  report "the firewall's file" "${onetable}"
fi

# --- the firewall's shape ---------------------------------------------------
# That it parses says nothing of what it lets through, and the invariants
# below read only the exceptions keyed to fixed addresses. Read as nft lists
# it, each part the house relies on is held to its shape here, so a rule
# deleted, widened, or added ahead of the drop it would defeat fails before
# the VM, where Proxmox's firewall would be the one thing left in its way:
#   input       policy drop, and nothing accepted but replies, loopback,
#               the listed ICMP, DHCP's answer, and SSH on LAN_IF from
#               @ssh_from, which holds the Pi and ADMIN_SUBNET alone
#   the LAN     the Pi's DNAT'd connections accepted, then all else from
#               LAN_IF dropped, and nothing else that takes a LAN packet
#               accepted ahead of that drop
#   way out     what each declared bridge sends out of LAN_IF ends in a
#               drop: of every private address from personal_direct and
#               docker0, of everything from the rest. Nothing is accepted
#               ahead of it but DNS to DNS_SERVERS, Authentik on the Pi's
#               443 (never from docker0) and the internet, from the rest on
#               Monica's 465 and 587 alone; the sources each exception is
#               keyed to are held to the fixed addresses below
#   undeclared  what any other bridge sends, or is sent, dropped, and
#               nothing that hands one the LAN accepted ahead of the drop
#   tables      no table made by the file but this one
# docker0 is Docker's default bridge, which an ad hoc docker run and the
# household job's build use, and is held to personal_direct's rule.
if [[ -s "${work}/nft.json" ]]; then
  shape="$(NETWORKS="$(printf '%s\n' "${PERSONAL_NETWORKS[@]}")" \
           python3 - "${work}/nft.json" "${work}/nft.txt" "${work}/nft.tables" <<'SHAPE'
import ipaddress, json, os, re, sys

E, out = os.environ, []
def fail(msg): out.append("FAIL " + msg)
lan, pi = E["LAN_IF"], ipaddress.ip_address(E["PI_LAN_IP"])
admin = ipaddress.ip_network(E["ADMIN_SUBNET"], strict=False)
resolvers = {ipaddress.ip_address(s.strip()) for s in E["DNS_SERVERS"].split(",") if s.strip()}
declared, internet = [], {"docker0"}
for line in E["NETWORKS"].splitlines():
    name, _, _, _, bridge, _ = line.split("|")
    declared.append(bridge)
    # The one network whose class is the internet (smoke.sh's INTERNET).
    if name == "personal_direct":
        internet.add(bridge)
named = set(declared) | {lan}

listing = json.load(open(sys.argv[1]))["nftables"]
shown = {}
for line in open(sys.argv[2]):
    m = re.fullmatch(r"\s*(.*?)\s*# handle (\d+)\s*", line)
    if m and not m.group(1).endswith("{"):
        shown[int(m.group(2))] = m.group(1)
def show(rule):
    return shown.get(rule.get("handle")) or f"the rule at handle {rule.get('handle')}"
# What the file made in a namespace that held nothing before it: a table
# beside this one is loaded with it and read by nothing here.
made = [f"table {t.get('family')} {t.get('name')}" for t in (i.get("table") for i in json.load(open(sys.argv[3]))["nftables"]) if t]
if made != ["table inet personal"]:
    fail(f"the rendered firewall makes {', '.join(made) or 'no table'}, not table inet personal alone - firewall.sh, and"
         " every boot, would load the rest, which nothing here reads")
chains = {c["name"]: c for c in (i.get("chain") for i in listing) if c}
sets = {s["name"]: s for s in (i.get("set") for i in listing) if s}
rules = {}
for item in listing:
    if item.get("rule"):
        rules.setdefault(item["rule"].get("chain"), []).append(item["rule"])

# A rule as its verdict, each thing it matches as (op, values), and whatever
# else it does but count and log - a limit, a mangle - which narrows or
# changes it in a way this does not read, so it never passes for a shape.
# A verdict map chooses its verdict packet by packet, so it is one too, and
# one this does not read.
VERDICTS = ("accept", "drop", "reject", "return", "jump", "goto", "queue", "continue", "vmap")
def parse(rule):
    verdict, matches, extra = None, {}, []
    for e in rule.get("expr") or []:
        kind = next(iter(e), None) if isinstance(e, dict) else None
        if kind in VERDICTS:
            verdict = kind
        elif kind == "match":
            left, right = e["match"].get("left") or {}, e["match"].get("right")
            if isinstance(left.get("meta"), dict):
                key = f"meta {left['meta'].get('key')}"
            elif isinstance(left.get("payload"), dict):
                key = f"{left['payload'].get('protocol')} {left['payload'].get('field')}"
            elif isinstance(left.get("ct"), dict):
                key = f"ct {left['ct'].get('key')}"
            else:
                key = json.dumps(left, sort_keys=True)
            items = right["set"] if isinstance(right, dict) and "set" in right else right if isinstance(right, list) else [right]
            values = frozenset(v if isinstance(v, str) else json.dumps(v, sort_keys=True) for v in items)
            # ct state in { established, related } is one of them, as == is.
            op = "==" if e["match"].get("op") == "in" else e["match"].get("op")
            if key in matches:
                extra.append(key)
            matches[key] = (op, values)
        elif kind not in ("counter", "log"):
            extra.append(str(kind))
    return verdict, matches, extra
def among(m, key, allowed):
    op, values = m.get(key, ("", frozenset()))
    return op == "==" and bool(values) and values <= allowed
def can(m, key, name):
    """Whether an iifname or oifname match can take NAME: absent, it takes every interface."""
    for k in (f"meta {key}", f"meta {key[:3]}"):
        if k in m:
            op, names = m[k]
            hit = any(n == name or (n.endswith("*") and name.startswith(n[:-1])) for n in names)
            # A named set of interfaces is not read here, so it may hold NAME.
            if hit != (op == "==") and not any(n.startswith("@") for n in names):
                return False
    return True
def only(m, key, name):
    """Whether NAME is one of the interfaces the rule names, by name and by == alone."""
    op, names = m.get(f"meta {key}", ("", frozenset()))
    return op == "==" and name in names and f"meta {key[:3]}" not in m
def foreign(m):
    """Whether an iifname match can take a bridge neither declared nor docker0."""
    for k in ("meta iifname", "meta iif"):
        if k in m and m[k][0] == "==" and m[k][1] <= named | {"docker0"}:
            return False
    return True
def replies(m):
    return among(m, "ct state", {"established", "related"})
def admits(verdict):
    # A return from a base chain is its policy, which is accept in forward.
    return verdict in ("accept", "return")
def spans(name):
    s = sets.get(name)
    if s is None:
        return None
    got = []
    for v in s.get("elem") or []:
        if isinstance(v, dict) and isinstance(v.get("elem"), dict):
            v = v["elem"].get("val")
        if isinstance(v, dict) and isinstance(v.get("prefix"), dict):
            n = ipaddress.ip_network(f"{v['prefix']['addr']}/{v['prefix']['len']}", strict=False)
            got.append((n[0], n[-1]))
        elif isinstance(v, dict) and isinstance(v.get("range"), list):
            got.append(tuple(map(ipaddress.ip_address, v["range"])))
        else:
            got.append((ipaddress.ip_address(v), ipaddress.ip_address(v)))
    return got
def listed(got):
    return ", ".join(str(lo) if lo == hi else ", ".join(map(str, ipaddress.summarize_address_range(lo, hi)))
                     for lo, hi in got) or "nothing"

for name in sorted(set(chains) - {"input", "forward"}):
    fail(f"table inet personal has a chain {name}, which nothing here reads, so what it lets through is unchecked")
for chain in ("input", "forward"):
    for r in rules.get(chain, []):
        verdict = parse(r)[0]
        if verdict in ("jump", "goto", "queue", "vmap"):
            how = "a verdict map" if verdict == "vmap" else verdict
            fail(f"the firewall's {chain} chain hands packets on with {how}, which this does not follow: {show(r)}")

# The sets the exceptions name, as .env renders them.
got = spans("pi")
if got != [(pi, pi)]:
    fail(f"the firewall's set pi holds {listed(got or [])}, not PI_LAN_IP alone - every address in it reaches the apps"
         " as Traefik does, round the gateway's forward authentication")
got = spans("ssh_from")
# auto-merge joins the Pi to ADMIN_SUBNET where the two touch, a Pi at .240
# beside .224/28 listing as one range, so a range is held to them address
# by address, not by its two ends: what is left of it once both are taken
# out must be nothing.
alone = ipaddress.ip_network(f"{pi}/32")
def beyond(lo, hi):
    rest = list(ipaddress.summarize_address_range(lo, hi))
    for keep in (alone, admin):
        rest = [p for n in rest for p in (n.address_exclude(keep) if keep.subnet_of(n) else () if n.subnet_of(keep) else (n,))]
    return rest
if not got or any(beyond(lo, hi) for lo, hi in got):
    fail(f"the firewall's set ssh_from holds {listed(got or [])}: SSH is for the Pi and ADMIN_SUBNET alone")
got = spans("resolvers")
if got is None or any(lo != hi for lo, hi in got) or {lo for lo, _ in got} != resolvers:
    fail(f"the firewall's set resolvers holds {listed(got or [])}, not DNS_SERVERS - every address in it is reached"
         " on 53 by personal_direct and docker0")

# The input chain: what reaches the VM itself.
ICMP = {"echo-request", "destination-unreachable", "time-exceeded"}
ICMPV6 = {"destination-unreachable", "packet-too-big", "time-exceeded", "parameter-problem", "echo-request",
          "nd-router-advert", "nd-neighbor-solicit", "nd-neighbor-advert"}
def host_service(m):
    keys = set(m)
    if keys == {"ct state"}:
        return replies(m)
    if keys in ({"meta iif"}, {"meta iifname"}):
        return among(m, keys.pop(), {"lo"})
    for kind, types, protos in (("icmp", ICMP, {"icmp", "ipv4"}), ("icmpv6", ICMPV6, {"icmpv6", "ipv6-icmp", "ipv6"})):
        deps = keys - {f"{kind} type"}
        if f"{kind} type" in keys and among(m, f"{kind} type", types) and \
                deps <= {"ip protocol", "ip6 nexthdr", "meta l4proto", "meta nfproto"} and all(among(m, k, protos) for k in deps):
            return True
    if keys == {"udp sport", "udp dport"}:
        return among(m, "udp sport", {"67"}) and among(m, "udp dport", {"68"})
    if keys == {"meta iifname", "ip saddr", "tcp dport"}:
        return among(m, "meta iifname", {lan}) and among(m, "ip saddr", {"@ssh_from"}) and among(m, "tcp dport", {"22"})
    return False
head = chains.get("input") or {}
if head.get("hook") != "input" or head.get("policy") != "drop":
    fail("the firewall's input chain is not hooked to input with policy drop: whatever listens on the VM itself"
         " would answer every device at home")
more = [show(r) for r in rules.get("input", []) for verdict, m, extra in [parse(r)]
        if verdict == "accept" and (extra or not host_service(m))]
if more:
    fail(f"the firewall's input chain accepts more than replies, loopback, the listed ICMP, DHCP's answer and SSH on {lan}"
         " from @ssh_from: " + "; ".join(more))

# The forward chain, in order: each drop the house relies on, and every
# accept ahead of it that could take what it drops.
head = chains.get("forward") or {}
if head.get("hook") != "forward":
    fail("table inet personal has no forward chain hooked to forward, so nothing it says about the stack's traffic applies")
order = [(r, *parse(r)) for r in rules.get("forward", [])]
def first(test):
    return next((i for i, (_, v, m, x) in enumerate(order) if v in ("drop", "reject") and not x and test(m)), None)
defeats = {}
def ahead(stop, test, what):
    # Without the drop there is nothing to be ahead of; its absence has failed.
    if stop is None:
        return
    for i, (r, v, m, x) in enumerate(order[:stop]):
        if admits(v) and not replies(m) and test(i, m, x):
            defeats.setdefault(i, (r, []))[1].append(what)

pi_at = next((i for i, (_, v, m, x) in enumerate(order) if v == "accept" and not x
              and set(m) == {"meta iifname", "ct status", "ip saddr"} and among(m, "meta iifname", {lan})
              and among(m, "ct status", {"dnat"}) and among(m, "ip saddr", {"@pi"})), None)
lan_at = first(lambda m: set(m) == {"meta iifname"} and only(m, "iifname", lan))
if lan_at is None:
    fail(f"the firewall's forward chain has no unconditional drop of what comes in on {lan}: every device at home"
         " reaches every app's published port, round the gateway's forward authentication")
if pi_at is None or lan_at is not None and pi_at > lan_at:
    fail(f"the firewall's forward chain has no accept of the Pi's DNAT'd connections ahead of the LAN's drop, as"
         f" iifname {lan} ct status dnat ip saddr @pi accept and nothing more: Traefik on the Pi would reach none"
         " of the apps")
ahead(lan_at, lambda i, m, x: i != pi_at and can(m, "iifname", lan), f"what comes in on {lan} from all but the Pi")

for bridge in declared + ["docker0"]:
    wide = bridge in internet
    def egress(m, bridge=bridge, wide=wide):
        if not only(m, "iifname", bridge) or "meta oif" in m or "meta oifname" in m and not only(m, "oifname", lan):
            return False
        rest = set(m) - {"meta iifname", "meta oifname"}
        return not rest or wide and rest == {"ip daddr"} and among(m, "ip daddr", {"@private"})
    stop = first(egress)
    if stop is None:
        fail(f"the firewall's forward chain has no drop of what {bridge} sends out of {lan}"
             + (" to a private address: a container there reaches every host at home" if wide else
                ": a container there reaches the internet and every host at home"))
    def exception(i, m, x, bridge=bridge, wide=wide):
        if not can(m, "iifname", bridge) or not can(m, "oifname", lan):
            return False
        if x:
            return True
        keys = set(m) - {"meta iifname", "meta oifname", "ip saddr", "meta l4proto"}
        # The internet is personal_direct's and docker0's. From any other
        # bridge it is Monica's SMTP submission, 465 and 587, and no more.
        internet_only = m.get("ip daddr") == ("!=", frozenset({"@private"})) and \
            (wide or keys == {"ip daddr", "tcp dport"} and among(m, "tcp dport", {"465", "587"}))
        dns = among(m, "ip daddr", {"@resolvers"}) and keys <= {"ip daddr", "th dport", "udp dport", "tcp dport"} \
            and len(keys) > 1 and all(among(m, k, {"53"}) for k in keys - {"ip daddr"})
        auth = bridge != "docker0" and keys == {"ip daddr", "tcp dport"} and among(m, "ip daddr", {"@pi"}) \
            and among(m, "tcp dport", {"443"})
        return not (internet_only or dns or auth)
    ahead(stop, exception, f"what {bridge} sends out of {lan}"
          + (", where only DNS_SERVERS' 53 and the internet are accepted" if bridge == "docker0" else ""))

for key, way in (("iifname", "sends"), ("oifname", "is sent")):
    drops = [i for i, (_, v, m, x) in enumerate(order) if v in ("drop", "reject") and not x
             and set(m) == {f"meta {key}"} and m[f"meta {key}"][0] == "!="]
    covering = [i for i in drops if order[i][2][f"meta {key}"][1] <= named]
    if not drops:
        fail(f"the firewall's forward chain has no drop of what an undeclared bridge {way} - a Compose default network,"
             " or one made by hand, would carry traffic none of these rules has seen")
        continue
    if not covering:
        spared = order[drops[0]][2][f"meta {key}"][1] - named
        fail(f"the firewall's drop of what an undeclared bridge {way} spares {', '.join(sorted(spared))}, which"
             " PERSONAL_NETWORKS does not declare and is not LAN_IF")
        continue
    lost = named - order[covering[0]][2][f"meta {key}"][1]
    if lost:
        fail(f"the firewall's drop of what an undeclared bridge {way} takes {', '.join(sorted(lost))} too, whose"
             " traffic would then go nowhere")
    if key == "iifname":
        ahead(covering[0], lambda i, m, x: foreign(m) and can(m, "oifname", lan), f"what an undeclared bridge sends to {lan}")

for i in sorted(defeats):
    r, what = defeats[i]
    fail(f"the firewall's forward chain accepts, ahead of the drop of {'; of '.join(what)}: {show(r)}")
if not out:
    out.append(f"OK the firewall holds its shape: the VM answers SSH from the Pi and ADMIN_SUBNET alone; {lan} reaches"
               f" a container from the Pi alone; {' and '.join(sorted(internet - {'docker0'}) + ['docker0'])} reach"
               " DNS_SERVERS and the internet and no other host at home, the other bridges their exceptions alone;"
               " an undeclared bridge, nothing; and the file makes no other table")
print("\n".join(out))
SHAPE
)" || shape="FAIL the check stopped on the error above, so the firewall's shape was NOT checked"
  report "the firewall's shape" "${shape}"
else
  note "the firewall's shape was NOT checked - nft did not list it from a scratch namespace: its input chain, the LAN's way in, each bridge's way out and the drop of undeclared bridges"
fi

# --- Proxmox's firewall around the VM ---------------------------------------
# What make proxmox-firewall prints, walked as Proxmox evaluates it: past the
# source filter, each rule of the direction in order, the first match
# deciding, else the policy; a rule's addresses decide the family it exists
# in. It holds the file to what docs/01-proxmox.md section 6 promises, and
# smoke.sh proves the host enforces it. The internet the file lists is held
# to the complement of the set table inet personal calls private, so the two
# firewalls agree on what is home. The ports the Pi is walked to are the ones
# the stacks publish, read as the gateway's validate.sh reads them, so a port
# published later is walked without this changing.
if ! pvefw="$(proxmox_firewall 2>&1)"; then
  bad "Proxmox's firewall for this VM did not render: ${pvefw}"
else
  pvewalk="$(PVEFW="${pvefw}" FIXED="$(printf '%s\n' "${PERSONAL_FIXED[@]}")" \
             python3 - config/templates/nftables/personal.nft.tmpl <<'PVEWALK'
import glob, ipaddress, os, re, sys
env, out = os.environ, []
def fail(msg): out.append("FAIL " + msg)
ip, net = ipaddress.ip_address, ipaddress.ip_network
vm, pi = ip(env["VM_PERSONAL_HOST"]), ip(env["PI_LAN_IP"])
admin = net(env["ADMIN_SUBNET"])
resolvers = [ip(s.strip()) for s in env["DNS_SERVERS"].split(",") if s.strip()]
block = re.search(r"set private \{.*?elements = \{([^}]*)\}", open(sys.argv[1]).read(), re.S)
private = [net(e.strip()) for e in block.group(1).split(",")] if block else []
if not private:
    fail("the walk found no private set in table inet personal, so what the Proxmox file calls the internet was NOT checked")
published = sorted({int(p) for f in glob.glob("stacks/*.yaml") for p in
                    re.findall(r"(?m)^\s*-\s*[\"']?\$\{VM_PERSONAL_HOST(?::\?[^}]*)?\}:(\d+):\d+", open(f).read())})
if not published:
    fail("the walk found no port the stacks publish on VM_PERSONAL_HOST, so the Pi's reach to them was NOT checked")
fixed = [ip(line.split("|")[2]) for line in env["FIXED"].splitlines() if line.strip()]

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
    fail(f"ipfilter-net0 is {sections.get('IPSET ipfilter-net0')}, not VM_PERSONAL_HOST alone - the VM may send as another address")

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
# Each is made in its block's own family: ::1 is an integer below 2**32, and
# taken as IPv4 it would walk 0.0.0.1, never the address the rule names.
def edges(n):
    lo, hi = int(n.network_address), int(n.broadcast_address)
    make = ipaddress.IPv4Address if n.version == 4 else ipaddress.IPv6Address
    return {make(p) for p in (lo - 1, lo, (lo + hi) // 2, hi, hi + 1) if 0 <= p < 2 ** n.max_prefixlen}
probes = [("tcp", p) for p in (22, 53, 80, 443, 445, 3128, 8006, *published)] + \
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
        expect(True, "OUT", vm, a, "tcp", 587, "the internet")
        expect(True, "OUT", vm, a, "udp", 51820, "the internet")
for a in (pi, *resolvers):
    for proto, port in probes:
        if not allowed(a, proto, port):
            expect(False, "OUT", vm, a, proto, port, "the Pi and the resolvers, past their grants")
# IPv6 at a few addresses of its own and at the edges of every IPv6 block a
# rule names, each to each and both ways, on every port probed: an accept
# keyed on one IPv6 host, link-local or otherwise, is met where it begins.
six = sorted({ip("fe80::1"), ip("fe80::2"), ip("ff02::1"), ip("fd00::1"), ip("2606:4700:4700::1111"),
              *(a for r in rules for key in ("-source", "-dest") for n in r.get(key, []) if n.version == 6
                for a in edges(n))})
for src in six:
    for a in six:
        for proto, port in [*probes, ("icmpv6", None)] if a != src else ():
            expect(False, "OUT", src, a, proto, port, "IPv6")
            expect(False, "IN", src, a, proto, port, "IPv6 in")
# A container's own address, which Docker masquerades to the VM's: one that
# left unmasqueraded would be another host on the LAN.
for src in (pi, vm + 1, *fixed):
    expect(False, "OUT", src, ip("1.1.1.1"), "tcp", 443, "a source other than VM_PERSONAL_HOST")
for proto, port in [("tcp", 22), ("tcp", 443), *(("tcp", p) for p in published), ("icmp", None)]:
    expect(True, "IN", pi, vm, proto, port, "the Pi, to anything")
# And every IPv4 address an IN rule names, at its edges, as a sender and as
# where it sends: an accept keyed on one host at home, or on an address but
# the VM's own - a broadcast, a container's routed through the VM - is
# otherwise never met, the senders and the VM's address being a fixed few.
named_in = {key: {a for r in rules if r["dir"] == "IN" for n in r.get(key, []) if n.version == 4 for a in edges(n)}
            for key in ("-source", "-dest")}
targets = sorted({vm, *named_in["-dest"]})
for a in sorted({admin.network_address, admin.broadcast_address, *(s for s in named_in["-source"] if s in admin)}):
    expect(True, "IN", a, vm, "tcp", 22, "SSH from ADMIN_SUBNET")
    expect(True, "IN", a, vm, "icmp", None, "ping from ADMIN_SUBNET")
    for dst in targets:
        for proto, port in probes if a != pi else ():
            if (proto, port) not in (("tcp", 22), ("icmp", None)):
                expect(False, "IN", a, dst, proto, port, "ADMIN_SUBNET, past SSH and ping")
lan = net(f"{vm}/24", strict=False)
strangers = {lan.network_address + 1, lan.broadcast_address - 1, vm - 1, admin.network_address - 1,
             *resolvers, ip("8.8.8.8"), *named_in["-source"]} - {pi, vm, *admin}
for a in sorted(strangers):
    for dst in targets:
        for proto, port in probes:
            expect(False, "IN", a, dst, proto, port, "any other host")

if groups["wrong"]:
    fail(f"the Proxmox file decides {len(groups['wrong'])} of {len(groups['must'])} walked flows wrongly:")
    out.extend("FAIL   " + w for w in groups["wrong"][:12])
elif not out:
    out.append(f"OK Proxmox's firewall for this VM, walked over {len(groups['must'])} flows: in, the Pi, to the"
               f" {len(published)} published ports among the rest, and ADMIN_SUBNET's SSH and ping; out, DNS_SERVERS,"
               f" the Pi's 443 and 3128, and the public IPv4 internet; nothing over IPv6, nothing sent as another"
               f" address, and so whatever the policies read")
print("\n".join(out))
PVEWALK
)" || pvewalk="FAIL the walk of Proxmox's firewall stopped on the error above, so the file was NOT checked"
  report "the walk of Proxmox's firewall for this VM" "${pvewalk}"
fi

# --- Compose ----------------------------------------------------------------
# Every profile is on in both models, the run-only jobs among them: a service
# that never starts with up is still held to everything below. compose.yaml
# alone is resolved as well as COMPOSE_FILE, which may add files of its own.
if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
  bad "docker compose is not available - the stack was NOT checked"
else
  if cfg_out="$(docker compose config -q 2>&1)"; then
    pass "docker compose config accepts the stack with this .env"
  else
    bad "docker compose config rejects the stack:"; printf '%s\n' "${cfg_out}" | sed 's/^/      /'
  fi
  if COMPOSE_PROFILES="${all_profiles}" \
       docker compose -f compose.yaml config --format json > "${work}/all.json" 2>"${work}/all.err"; then
    pass "the stack resolves with every profile on, ${all_profiles} included"
  else
    bad "the stack does not resolve with every profile on:"; sed 's/^/      /' "${work}/all.err"
    : > "${work}/all.json"
  fi
  if COMPOSE_PROFILES="${all_profiles}" \
       docker compose config --format json > "${work}/real.json" 2>"${work}/real.err"; then
    pass "the stack resolves with every profile from COMPOSE_FILE"
  else
    bad "the stack does not resolve with every profile from COMPOSE_FILE:"; sed 's/^/      /' "${work}/real.err"
    : > "${work}/real.json"
  fi
fi

# --- invariants, on the fully resolved model --------------------------------
# On the model COMPOSE_FILE starts, override files and all, and on
# compose.yaml alone; each with every profile on.
invariants() {
  NETWORKS="$(printf '%s\n' "${PERSONAL_NETWORKS[@]}")" FIXED="$(printf '%s\n' "${PERSONAL_FIXED[@]}")" \
    IMAGE_OWNED="$(printf '%s\n' "${PERSONAL_IMAGE_OWNED[@]}")" DATABASES="$(printf '%s\n' "${PERSONAL_DATABASES[@]}")" \
    DIRS="$(personal_dirs)" RUN_ONLY="${RUN_ONLY_PROFILES}" PERSONAL_RANGE="${PERSONAL_RANGE}" REPO="${ROOT}" \
    VM_PERSONAL_HOST="${VM_PERSONAL_HOST:-}" PI_LAN_IP="${PI_LAN_IP:-}" DOMAIN="${DOMAIN:-}" LAN_IF="${LAN_IF:-}" \
    CONFIG_ROOT="${CONFIG_ROOT:-}" PUID="${PUID:-}" PGID="${PGID:-}" COMPOSE_FILE="${COMPOSE_FILE:-compose.yaml}" \
    python3 - "$1" config/templates/nftables/personal.nft.tmpl "${work}/nft.json" <<'INVARIANTS'
import glob, ipaddress, json, os, re, sys

model = json.load(open(sys.argv[1]))
# The template as nft reads it: a rule in a comment is no rule.
nft = re.sub(r"#[^\n]*", "", open(sys.argv[2]).read())
listed = json.load(open(sys.argv[3]))["nftables"] if os.path.getsize(sys.argv[3]) else []
services = model.get("services") or {}
E = os.environ
vm, pi, domain, repo = E["VM_PERSONAL_HOST"], E["PI_LAN_IP"], E["DOMAIN"], E["REPO"]
config_root = os.path.normpath(E["CONFIG_ROOT"] or "/nonexistent")
puid = f"{E['PUID']}:{E['PGID']}"
run_only = set(E["RUN_ONLY"].split())
containers = ipaddress.ip_network(E["PERSONAL_RANGE"])
out = []
def fail(msg): out.append(msg)

if model.get("name") != "personal":
    fail(f"the project is named {model.get('name')!r}, not personal - every script finds its containers by that name")
if not services:
    fail("the model holds no services")

declared = {}
for line in E["NETWORKS"].splitlines():
    name, subnet, rng, internal, bridge, icc = line.split("|")
    declared[name] = (ipaddress.ip_network(subnet), ipaddress.ip_network(rng), internal == "true", bridge, icc == "true")
fixed_rows = {}
for line in E["FIXED"].splitlines():
    service, network, addr = line.split("|")
    fixed_rows[service] = (network, addr)
    if network not in declared:
        fail(f"PERSONAL_FIXED in scripts/lib.sh puts {service} on {network}, which PERSONAL_NETWORKS does not declare")
    elif ipaddress.ip_address(addr) not in declared[network][0] or ipaddress.ip_address(addr) in declared[network][1]:
        fail(f"PERSONAL_FIXED in scripts/lib.sh fixes {service} at {addr}, outside {declared[network][0]} or inside"
             f" its dynamic range {declared[network][1]}")

# Networks: all external, all declared, and the firewall names every bridge.
for key, net in (model.get("networks") or {}).items():
    if not net.get("external"):
        fail(f"network {key} is not external - host-prep.sh creates every network, with its bridge name pinned")
    elif net.get("name") not in declared:
        fail(f"network {net.get('name')} is not in PERSONAL_NETWORKS in scripts/lib.sh")
def netname(key):
    return ((model.get("networks") or {}).get(key) or {}).get("name")
for name, (_, _, _, bridge, _) in declared.items():
    if f'"{bridge}"' not in nft:
        fail(f"the firewall template never names bridge {bridge} ({name}), so it would drop that network's traffic as undeclared")
named = set(re.findall(r'"(pers-[a-z0-9-]+)"', nft))
# Whole addresses: 172.29.1.1 is not named by 172.29.1.11.
addrs = set(re.findall(r"(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?![\d.])", nft))
extra = named - {b for *_, b, _ in declared.values()}
if extra:
    fail("the firewall names bridges no network uses: " + ", ".join(sorted(extra)))
# icc off is a pair: the option host-prep.sh creates the network with, and the
# template's drop of the bridge's traffic to itself, which outlives a network
# recreated by hand without it. On a network with icc on, the same drop would
# cut an app off from its own database.
looped = set(re.findall(r'iifname\s+"(pers-[a-z0-9-]+)"\s+oifname\s+"\1"[^\n]*\bdrop\b', nft))
for name, (_, _, _, bridge, icc) in declared.items():
    if not icc and bridge not in looped:
        fail(f"PERSONAL_NETWORKS has icc off on {name}, and the firewall template does not drop {bridge}'s traffic"
             " to itself - recreated without the option, its containers would reach each other")
    if icc and bridge in looped:
        fail(f"the firewall template drops {bridge}'s traffic to itself, and PERSONAL_NETWORKS has icc on there -"
             " what shares it, an app and its database or Actual and the household job, could not talk")

# Each service's capabilities beyond none: the two images whose start, as
# root, hands their files to the account they then run as (stacks/*.yaml says
# why each one is needed). Nothing else adds any.
CAP_ADD = {"wallos": {"CHOWN", "DAC_OVERRIDE", "FOWNER", "KILL", "SETGID", "SETUID"},
           "linkding": {"CHOWN", "DAC_OVERRIDE", "KILL", "SETGID", "SETUID"}}
# Who each runs as: the stack's account wherever the image allows it; Monica
# as its image's www-data, which its entrypoint insists on; Wallos and
# linkding as root at first, changing account themselves (None: no user:).
RUNS_AS = {"monica": "33:33", "monica-scheduler": "33:33", "wallos": None, "linkding": None}
DATA = ("docker.io/library/postgres", "docker.io/library/mariadb", "docker.io/library/mysql",
        "docker.io/valkey/valkey", "docker.io/library/redis")
trees = {os.path.normpath(p): puid for p in E["DIRS"].splitlines() if p}
for line in E["IMAGE_OWNED"].splitlines():
    rel, owner = line.split("|")
    trees[os.path.normpath(os.path.join(config_root, rel))] = owner
def within(path, root):
    path, root = os.path.normpath(path), os.path.normpath(root)
    return path == root or path.startswith(root + "/")
def image_repo(image):
    image = image.partition("@")[0]
    return image.rpartition(":")[0] if ":" in image.rpartition("/")[2] else image
def oidc(s):
    return any(f"https://auth.{domain}/" in str(v) for v in (s.get("environment") or {}).values())

# The ports as the stack files write them, which is how the gateway's
# validate.sh reads them: ${VM_PERSONAL_HOST:?...}:HOST:CONTAINER, nothing else.
written = set()
for f in sorted(glob.glob("stacks/*.yaml")) + [f for f in E["COMPOSE_FILE"].split(":") if f and f != "compose.yaml"]:
    try:
        text = open(f).read()
    except OSError:
        continue
    written |= {(int(a), int(b)) for a, b in
                re.findall(r"(?m)^\s*-\s*[\"']?\$\{VM_PERSONAL_HOST(?::\?[^}]*)?\}:(\d+):(\d+)", text)}
bound = {}

for name, s in sorted(services.items()):
    where = f"service {name}"
    mode = s.get("network_mode")
    nets = s.get("networks") or {}
    profiles = s.get("profiles") or []
    if not mode and (not nets or "default" in nets):
        fail(f"{where} declares no networks, so Compose puts it on the project default - an undeclared bridge the firewall drops")
    if mode and mode != "none":
        fail(f"{where} uses network_mode {mode}")
    if s.get("container_name") != f"personal-{name}":
        fail(f"{where} is named {s.get('container_name')!r}, not personal-{name} - backup.sh, smoke.sh and household.sh"
             " find it by that name")
    if len(profiles) > 1:
        fail(f"{where} carries profiles {', '.join(profiles)}; the gateway's monitor for it waits for one")
    if "no-new-privileges:true" not in (s.get("security_opt") or []):
        fail(f"{where} lacks no-new-privileges")
    # A PID limit, at most 2048, so a fork bomb or a thread leak in one
    # service stops there rather than at the VM's own (docs/decisions.md).
    limit = s.get("pids_limit")
    if not isinstance(limit, int) or isinstance(limit, bool) or not 0 < limit <= 2048:
        fail(f"{where} has no pids_limit from 1 to 2048, so a fork bomb or a thread leak in it could take every"
             " process the VM can start")
    if s.get("privileged"):
        fail(f"{where} is privileged")
    # Docker's defaults include NET_RAW, which crafts packets on any network a
    # container shares. Docker reads a name in any case, with or without CAP_.
    caps = {key: {c.upper().removeprefix("CAP_") for c in s.get(key) or []} for key in ("cap_drop", "cap_add")}
    if not caps["cap_drop"] & {"ALL", "NET_RAW"}:
        fail(f"{where} keeps NET_RAW, one of Docker's default capabilities - it could craft packets on every network"
             " it shares; drop ALL, or NET_RAW")
    beyond = caps["cap_add"] - CAP_ADD.get(name, set())
    if beyond:
        fail(f"{where} adds {', '.join(sorted(beyond))} - only Wallos and linkding add capabilities, those their"
             " start as root needs; anything more is reach a compromised container has past itself")
    want = RUNS_AS.get(name, puid)
    if s.get("user") != want:
        fail(f"{where} runs as {s.get('user') or 'its image account'}, not {want or 'its image account, root at first'}"
             " - what it writes would not be what host-prep.sh and a restore give it")
    for v in s.get("volumes") or []:
        source = v.get("source") or ""
        if "docker.sock" in source:
            fail(f"{where} mounts the Docker socket")
        elif v.get("type") == "volume":
            fail(f"{where} keeps {v.get('target')} in a Docker volume, which backup.sh never reads - bind a tree under CONFIG_ROOT")
        elif v.get("type") != "bind":
            continue
        elif within(config_root, source):
            fail(f"{where} mounts {source}, which holds all of CONFIG_ROOT - every app's state")
        elif within(source, config_root):
            owner = trees.get(os.path.normpath(source))
            if owner is None:
                fail(f"{where} mounts {source}, which is not a tree host-prep.sh makes (personal_dirs or"
                     " PERSONAL_IMAGE_OWNED in scripts/lib.sh) - Docker would make it as root")
            elif re.fullmatch(r"\d+:\d+", s.get("user") or "") and owner != s["user"]:
                fail(f"{where} runs as {s['user']} and mounts {source}, which host-prep.sh and a restore give {owner}")
        elif within(source, repo):
            if not v.get("read_only"):
                fail(f"{where} mounts {os.path.relpath(source, repo)} from the repository writable - root runs what is there")
        else:
            fail(f"{where} mounts {source}, outside CONFIG_ROOT and the repository - nothing backs it up, and nothing made it")
    # An exact release names its version whole: major.minor.patch, or
    # major.minor for Postgres, whose releases have two parts. A shorter tag
    # (alpine:3.24, valkey:9) is an alias that moves with each release.
    # A pulled image is pinned by its tag and by the digest of the index that
    # tag named when it was chosen, name:tag@sha256:<64 hex>: the tag says
    # which release, the digest that every host runs the same bytes of it.
    image = s.get("image", "")
    ref, _, digest = image.partition("@")
    repo_, _, tag = ref.rpartition(":")
    if name == "wallos":
        # Built here over upstream's image, with its logo search asking GitHub
        # rather than jsDelivr: tagged personal-wallos:<the release its
        # Dockerfile's upstream stage builds from>, never pulled, since a
        # registry's image of that name is no one's here, and fetching
        # nothing.
        try:
            dockerfile = open(os.path.join(repo, "tools/wallos/Dockerfile"), encoding="utf-8").read()
        except OSError:
            dockerfile = ""
        up = re.search(r"(?m)^FROM\s+(\S+)\s+AS\s+upstream\s*$", dockerfile)
        base = up.group(1) if up else ""
        base_ref, _, base_digest = base.partition("@")
        if not re.match(r"^(ghcr\.io|docker\.io)/[^:@]+:[^:@]+$", base_ref) or \
                not re.search(r"(?<![\d.])\d+(\.\d+){2,}(?![\d.])", base_ref.rpartition(":")[2]) or \
                not re.fullmatch(r"sha256:[0-9a-f]{64}", base_digest):
            fail(f"tools/wallos/Dockerfile's upstream stage is {base or 'missing'}, not an exact tag on an explicit"
                 " registry pinned by its digest")
        elif image != f"personal-wallos:{base_ref.rpartition(':')[2]}":
            fail(f"{where} image {image!r} is not personal-wallos:{base_ref.rpartition(':')[2]}, the release"
                 " tools/wallos/Dockerfile builds from")
        if s.get("pull_policy") != "never":
            fail(f"{where} may be pulled - personal-wallos is built here, and a registry's image of that name is no one's here")
        if os.path.realpath(str((s.get("build") or {}).get("context") or "")) != os.path.realpath(os.path.join(repo, "tools/wallos")):
            fail(f"{where} is not built from tools/wallos")
        for line in re.findall(r"(?m)^ADD\b.*$", dockerfile):
            fail(f"tools/wallos/Dockerfile adds a file, though it is built from upstream's image alone: {line.strip()[:90]}")
    elif s.get("build"):
        if name != "household":
            fail(f"{where} is built here - the household job and Wallos are the two images made here")
    elif name == "up-fetch":
        # The job's own image with its second entrypoint, never pulled:
        # checked with the job below.
        pass
    else:
        parts = 2 if repo_ == "docker.io/library/postgres" else 3
        if not re.match(r"^(ghcr\.io|docker\.io)/[^:@]+:[^:@]+$", ref) or \
                not re.search(r"(?<![\d.])\d+(\.\d+){%d,}(?![\d.])" % (parts - 1), tag) or \
                not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
            fail(f"{where} image {image!r} is not an exact tag on an explicit registry, pinned by its digest")
    ports = s.get("ports") or []
    for p in ports:
        if p.get("host_ip") != vm:
            fail(f"{where} publishes {p.get('published')} on {p.get('host_ip') or 'every address'}, not VM_PERSONAL_HOST")
        try:
            pair = (int(p.get("published")), int(p.get("target")))
        except (TypeError, ValueError):
            pair = None
        if pair not in written:
            fail(f"{where} publishes {p.get('published')}:{p.get('target')} in a form the gateway's validate.sh does not read -"
                 " write it ${VM_PERSONAL_HOST:?VM_PERSONAL_HOST must be set in .env}:HOST:CONTAINER")
        if pair and pair[0] in bound:
            fail(f"{where} publishes {pair[0]}, which {bound[pair[0]]} publishes too")
        elif pair:
            bound[pair[0]] = name
    # Wallos's php-fpm answers FastCGI on 9000 to whoever reaches it, which is
    # code execution: nginx's 80 is all it ever publishes.
    if name == "wallos" and {p.get("target") for p in ports} - {80}:
        fail(f"{where} publishes {', '.join(str(p.get('target')) for p in ports if p.get('target') != 80)} - nginx's 80"
             " is all it may publish; php-fpm's 9000 runs whatever it is sent")
    # The gateway's monitor for a published service asks what its
    # healthcheck asks, read from http://127.0.0.1:<port>/<path> in the test.
    hc = s.get("healthcheck") or {}
    test = " ".join(str(t) for t in (hc.get("test") or []))
    if ports:
        health = re.search(r"http://(?:localhost|127\.0\.0\.1):(\d+)(/[^\s'\"|]*)", test)
        if not health or int(health.group(1)) not in {p.get("target") for p in ports}:
            fail(f"{where} publishes a port, and its healthcheck names no http://127.0.0.1:<that port>/<path> -"
                 " the gateway's monitor parity reads its path there")
    if set(profiles) & run_only:
        if s.get("restart") != "no":
            fail(f"{where} is a run-only job with restart {s.get('restart')!r}, not 'no' - Docker would start it again once it finished")
        if ports:
            fail(f"{where} is a run-only job and publishes ports")
        if name == "up-fetch":
            # Up's API is on the internet, and Actual must be out of reach.
            if sorted(netname(key) for key in nets) != ["personal_direct"]:
                fail(f"{where} is on {', '.join(sorted(str(netname(key)) for key in nets)) or 'no network'}, not personal_direct"
                     " alone - it reaches Up's API on the internet, and must not reach Actual")
        else:
            for key in nets:
                if netname(key) in declared and not declared[netname(key)][2]:
                    fail(f"{where} is a run-only job on {netname(key)}, which is not internal - the job needs Actual alone")
    else:
        if s.get("restart") not in ("unless-stopped", "always"):
            fail(f"{where} has restart {s.get('restart')!r} - it would stay down after a crash or a reboot")
        if not hc.get("test") or hc.get("disable") or hc.get("test") == ["NONE"]:
            fail(f"{where} has no healthcheck - depends_on, up --wait and smoke.sh would take it as ready whatever it is doing")
    for dep, cond in (s.get("depends_on") or {}).items():
        if (cond or {}).get("condition") != "service_healthy":
            fail(f"{where} depends on {dep} without condition service_healthy - it would start against one not yet ready")
    # A database or a cache answers its own app, on an internal network, alone.
    if image_repo(image) in DATA:
        for key in nets:
            if netname(key) in declared and not declared[netname(key)][2]:
                fail(f"{where} is a database or a cache, and joins {netname(key)}, which is not internal")
        if ports:
            fail(f"{where} is a database or a cache, and publishes a port")
    # Single sign-on: Authentik's name is pinned to the Pi, where the
    # firewall's exception for the client's fixed address leads.
    if oidc(s):
        hosts = s.get("extra_hosts") or []
        hosts = [f"{k}={v}" for k, v in hosts.items()] if isinstance(hosts, dict) else hosts
        if not any(re.fullmatch(rf"auth\.{re.escape(domain)}[=:]{re.escape(pi)}", str(e)) for e in hosts):
            fail(f"{where} signs in through Authentik without extra_hosts auth.DOMAIN:PI_LAN_IP - on ingress it has no"
                 " resolver, and elsewhere the name would follow DNS rather than the firewall's exception")
    for key, cfg in nets.items():
        addr = (cfg or {}).get("ipv4_address")
        if not addr:
            continue
        nname = netname(key)
        if (fixed_rows.get(name) or (None, None)) != (nname, addr):
            fail(f"{where} fixes {addr} on {nname}, which PERSONAL_FIXED in scripts/lib.sh does not say")
        # An undeclared network has failed above, and has no range to hold it to.
        if nname in declared:
            subnet, rng = declared[nname][:2]
            a = ipaddress.ip_address(addr)
            if a not in subnet or a in rng:
                fail(f"{where} fixes {addr}, which is outside {subnet} or inside its dynamic range {rng}")
            if addr not in addrs:
                fail(f"{where} has the fixed address {addr}, which the firewall never mentions")
for service, (network, addr) in sorted(fixed_rows.items()):
    have = {netname(k): (c or {}).get("ipv4_address") for k, c in ((services.get(service) or {}).get("networks") or {}).items()}
    if have.get(network) != addr:
        fail(f"PERSONAL_FIXED in scripts/lib.sh fixes {service} at {addr} on {network}, and the stack does not")

# And the other way: an address the firewall keys an exception on, left behind
# by a service that is gone, would pass to the next service fixed at it. Taken
# from nft's own listing, where a prefix or a range is every address it holds;
# one that holds all of the containers' range, as the private set's
# 172.16.0.0/12 does, singles out no container. A raw payload match
# (@nh,96,32) lists as a bare integer and is not read. Without the listing,
# the template's literal addresses stand in.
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

fixed = {ipaddress.ip_address(cfg["ipv4_address"]) for s in services.values()
         for cfg in (s.get("networks") or {}).values() if (cfg or {}).get("ipv4_address")}
stray = set()
for shown, lo, hi in (spans(listed) if listed else ((a, ipaddress.ip_address(a), ipaddress.ip_address(a)) for a in addrs)):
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

# The exception to the Pi's 443 belongs to the apps that sign in through
# Authentik, each by its fixed address, and to nothing else: read from the
# listing, every accept in forward to @pi on 443 and the sources it names.
def values(right):
    items = right.get("set") if isinstance(right, dict) and "set" in right else [right]
    shown = []
    for v in items:
        if isinstance(v, dict) and isinstance(v.get("prefix"), dict):
            shown.append(f"{v['prefix']['addr']}/{v['prefix']['len']}")
        elif isinstance(v, dict) and isinstance(v.get("range"), list):
            shown.append("-".join(map(str, v["range"])))
        else:
            shown.append(v)
    return shown

# The same walk holds the chain to two more rules. A connection to a port
# published at VM_PERSONAL_HOST is DNAT'd and forwarded wherever it starts, a
# container's included, and Docker accepts it from any bridge: once the Pi's
# is accepted and the rest of the LAN's dropped, what is left must be dropped
# before anything else accepts it, or a container reaches every app round the
# gateway's forward authentication. And every way out to the LAN from a
# network other than the internet one is an exception, which names the fixed
# addresses it is for: unkeyed, every container there inherits it.
# personal_direct reaches the internet and DNS_SERVERS by design, as smoke.sh
# has it; its exception to the Pi's 443 is keyed above.
INTERNET = "personal_direct"
lan_if = E["LAN_IF"]
bridges = {b for *_, b, _ in declared.values()}
keyed_from = bridges - {declared[INTERNET][3]} if INTERNET in declared else bridges
to_auth, unkeyed, dnat_drop, early, wide = set(), False, False, [], set()
pi_ahead = pi_first = False
for item in listed:
    rule = item.get("rule") if isinstance(item, dict) else None
    if not rule or rule.get("chain") != "forward":
        continue
    src, pi_dst, https, accept, drop = None, False, False, False, False
    inif = outif = None
    conntrack = replies = dnat = narrowed = False
    for e in rule.get("expr") or []:
        m = e.get("match") if isinstance(e, dict) else None
        if isinstance(e, dict) and "accept" in e:
            accept = True
        if isinstance(e, dict) and "drop" in e:
            drop = True
        if not m:
            continue
        ct = ((m.get("left") or {}).get("ct") or {}).get("key")
        if ct == "state":
            conntrack = True
            # An accept of replies alone admits nothing new; one of ct state
            # new, or != invalid, admits as much as no match at all.
            states = m.get("right")
            states = states.get("set") if isinstance(states, dict) else states
            states = set(states) if isinstance(states, list) else {states}
            replies = replies or (m.get("op") in ("in", "==") and states <= {"established", "related"})
        elif ct == "status" and m.get("right") == "dnat" and m.get("op") in ("in", "=="):
            dnat = True
        else:
            narrowed = True
        if m.get("op") != "==":
            continue
        meta = ((m.get("left") or {}).get("meta") or {}).get("key")
        if meta == "iifname":
            inif = values(m.get("right"))
        elif meta == "oifname":
            outif = values(m.get("right"))
        field = ((m.get("left") or {}).get("payload") or {})
        if field.get("protocol") == "ip" and field.get("field") == "saddr":
            src = values(m.get("right"))
        elif field.get("protocol") == "ip" and field.get("field") == "daddr" and m.get("right") == "@pi":
            pi_dst = True
        elif field.get("protocol") in ("tcp", "th") and field.get("field") == "dport":
            https = 443 in values(m.get("right"))
    if pi_dst and https and accept:
        if src is None:
            unkeyed = True
        else:
            to_auth |= {str(v) for v in src}
    # A ct state match narrows the drop as much as an interface does: what is
    # established was accepted at the top, so a drop of that alone drops
    # nothing. Ahead of the Pi's accept, the drop would take the Pi's too.
    if drop and dnat and not narrowed and not conntrack and not dnat_drop:
        dnat_drop, pi_first = True, pi_ahead
    elif accept and not dnat_drop and not replies and inif != [lan_if]:
        early.append(rule.get("comment") or f"handle {rule.get('handle')}")
    if accept and dnat and inif == [lan_if] and src == ["@pi"]:
        pi_ahead = True
    # No iifname is every bridge, and no oifname every way out.
    if accept and src is None and not replies and (outif is None or lan_if in outif):
        wide |= (set(inif) if inif is not None else bridges) & keyed_from
if listed:
    if not dnat_drop:
        fail("the firewall's forward chain has no unconditional drop of a DNAT'd connection after the Pi's accept -"
             " a container opening a port published at VM_PERSONAL_HOST reaches the app round the gateway's"
             " forward authentication")
    elif not pi_first:
        fail("the firewall's forward chain drops every DNAT'd connection with no accept of the Pi's ahead of it -"
             " Traefik on the Pi would reach none of the apps")
    elif early:
        fail("the firewall's forward chain accepts ahead of its drop of a container's DNAT'd connection, so a"
             " published port is open to whatever those admit: " + "; ".join(early))
    for bridge in sorted(wide):
        fail(f"the firewall's forward chain accepts from {bridge} to the LAN with no fixed source address -"
             " every container there inherits the exception")
    clients = {name: {(c or {}).get("ipv4_address") for c in (s.get("networks") or {}).values()} - {None}
               for name, s in services.items() if oidc(s)}
    if unkeyed:
        fail("the firewall lets any container reach the Pi's 443 - its exception for Authentik must name each client's fixed address")
    for name, own in sorted(clients.items()):
        if not own & to_auth:
            fail(f"service {name} signs in through Authentik, and the firewall lets no fixed address of its reach the"
                 " Pi's 443 - its code exchange would be dropped")
    for a in sorted(to_auth - set().union(*clients.values())):
        fail(f"the firewall lets {a} reach the Pi's 443, which is no Authentik client's fixed address")

# The databases backup.sh dumps and restore.sh loads, as PERSONAL_DATABASES
# names them, against the stack: each is a service with that engine, account,
# database and profile, and every database server is one of them - a server
# missing from the list is neither dumped nor, its data directory being left
# out of the tar, archived at all.
engines = {"postgres": ("docker.io/library/postgres", "POSTGRES_USER", "POSTGRES_DB"),
           "mariadb": ("docker.io/library/mariadb", "MARIADB_USER", "MARIADB_DATABASE")}
by_container = {s.get("container_name"): (n, s) for n, s in services.items()}
listed_dbs = set()
for line in E["DATABASES"].splitlines():
    container, engine, user, db, _, profile = line.split("|")
    listed_dbs.add(container)
    name, s = by_container.get(container, (None, None))
    if s is None:
        fail(f"PERSONAL_DATABASES in scripts/lib.sh names {container}, which no service is")
        continue
    repo_img, ukey, dkey = engines.get(engine, (None, None, None))
    envs = s.get("environment") or {}
    if image_repo(s.get("image", "")) != repo_img:
        fail(f"PERSONAL_DATABASES has {container} as {engine}, and it runs {s.get('image')}")
    elif (envs.get(ukey), envs.get(dkey)) != (user, db):
        fail(f"PERSONAL_DATABASES has {container}'s account and database as {user} and {db}, and the stack makes"
             f" {envs.get(ukey)} and {envs.get(dkey)} - backup.sh would dump nothing")
    if (s.get("profiles") or [""])[0] != profile:
        fail(f"PERSONAL_DATABASES has {container} under profile {profile or 'none'}, and it runs under"
             f" {(s.get('profiles') or ['none'])[0]} - backup.sh would fail, or pass, on the wrong one")
    # backup.sh looks for the data of a server that is not running at
    # CONFIG_ROOT/<service>, named from the container as restore.sh names the
    # service it starts, to say when a profile switched off leaves it out.
    data = os.path.join(config_root, name)
    if not any(v.get("type") == "bind" and os.path.normpath(v.get("source") or "") == data for v in s.get("volumes") or []):
        fail(f"PERSONAL_DATABASES has {container}, whose data backup.sh looks for in {data}, and the service keeps none there")
# restore.sh's drill reads each dump with the server the stack pins, taken
# from the stack files' image: lines, and refuses to check any while an
# engine is pinned at two tags, or none.
for engine, (repo_img, _, _) in sorted(engines.items()):
    tags = set()
    for f in glob.glob("stacks/*.yaml"):
        # [^\S\n] as grep's [[:space:]], within one line: \s would follow an
        # image: whose value YAML has on the next line, which grep never does.
        tags |= set(re.findall(rf"(?m)^[^\S\n]+image:[^\S\n]*{re.escape(repo_img)}:([^\s#]+)", open(f).read()))
    if len(tags) != 1:
        fail(f"the stack files pin {repo_img} at {', '.join(sorted(tags)) or 'no tag'}, not one: restore.sh's drill"
             f" takes the server that reads the {engine} dumps from that pin, and checks none without it")
for name, s in sorted(services.items()):
    if image_repo(s.get("image", "")) in (r for r, _, _ in engines.values()) and s.get("container_name") not in listed_dbs:
        fail(f"service {name} is a database server that PERSONAL_DATABASES in scripts/lib.sh does not name - backup.sh would never dump it")
# Dumped, so never tarred: a live database's files copied as they change are
# torn. A bare name in EXCLUDES leaves out a directory at any depth, one with
# a slash the path from CONFIG_ROOT.
try:
    excludes = re.search(r"(?m)^EXCLUDES=\(([^)]*)\)", open(os.path.join(repo, "scripts/backup.sh")).read()).group(1).split()
except (OSError, AttributeError):
    excludes = None
    fail("EXCLUDES in scripts/backup.sh could not be read, so whether it leaves each database's files out of the tar was NOT checked")
for name, s in sorted(services.items()) if excludes is not None else ():
    if image_repo(s.get("image", "")) not in (r for r, _, _ in engines.values()):
        continue
    for v in s.get("volumes") or []:
        source = os.path.normpath(v.get("source") or "")
        if v.get("type") != "bind" or not within(source, config_root) or source == config_root:
            continue
        rel = os.path.relpath(source, config_root)
        if not any(rel == e or rel.startswith(e + "/") if "/" in e else e in rel.split("/") for e in excludes):
            fail(f"service {name} keeps its database in {rel}, which EXCLUDES in scripts/backup.sh does not leave out of"
                 " the tar - each archive would hold its files torn as well as its dump")

# The household job: built here from tools/household, and run against the
# server it was built for. @actual-app/api runs the budget engine itself, and
# one release apart from the server it can refuse its migrations, so the
# server's pin, the API in the lock file npm ci installs, and the image tag
# that names the server are one version.
job = services.get("household")
actual = services.get("actual") or {}
if not job:
    fail("there is no household service - the ledger's job (docs/06-household.md)")
else:
    context = os.path.realpath(str((job.get("build") or {}).get("context") or ""))
    if context != os.path.realpath(os.path.join(repo, "tools/household")):
        fail(f"the household job is built from {context or 'nowhere'}, not tools/household")
    server = actual.get("image", "").partition("@")[0]
    found = {"the server's pin": server.rpartition(":")[2] if "actual-server:" in server else None}
    m = re.fullmatch(r"personal-household:([^:@/]+)", job.get("image", ""))
    found["the job's tag"] = m.group(1) if m else None
    try:
        with open(os.path.join(repo, "tools/household/package-lock.json")) as fh:
            found["@actual-app/api in package-lock.json"] = json.load(fh)["packages"]["node_modules/@actual-app/api"]["version"]
        with open(os.path.join(repo, "tools/household/package.json")) as fh:
            found["@actual-app/api in package.json"] = json.load(fh)["dependencies"]["@actual-app/api"]
    except (OSError, ValueError, KeyError, TypeError) as e:
        fail(f"tools/household's package.json or package-lock.json could not be read ({e}), so the job's API was NOT compared with the server")
    if not m:
        fail(f"the household job's image is {job.get('image')!r}, not personal-household:<the server's version>")
    if len(set(found.values())) != 1 or None in found.values():
        fail("the household job is not in lockstep with Actual: " + ", ".join(f"{k} {v}" for k, v in found.items()) +
             " - move them together (docs/06-household.md, section 9)")
    # What it is built from is pinned as exactly as any image in the stack.
    try:
        froms = re.findall(r"(?mi)^FROM\s+(?:--\S+\s+)*(\S+)", open(os.path.join(context, "Dockerfile")).read())
    except OSError:
        froms = []
        fail("the household job's Dockerfile could not be read, so the image it is built from was NOT checked")
    for base in froms:
        base_ref, _, base_digest = base.partition("@")
        if not re.match(r"^(ghcr\.io|docker\.io)/[^:@]+:[^:@]+$", base_ref) or \
                not re.search(r"(?<![\d.])\d+(\.\d+){2,}(?![\d.])", base_ref.rpartition(":")[2]) or \
                not re.fullmatch(r"sha256:[0-9a-f]{64}", base_digest):
            fail(f"the household job is built FROM {base}, which is not an exact tag on an explicit registry pinned"
                 " by its digest")
    # The Shared group's categories, read as the job reads them
    # (tools/household/src/config.js, readCategories): converge refuses to
    # run on a list that is empty or names one twice.
    listing = "config/static/household/categories.txt"
    try:
        with open(os.path.join(repo, listing), encoding="utf-8") as fh:
            names = [n for n in (line.strip() for line in fh.read().split("\n")) if n and not n.startswith("#")]
    except (OSError, ValueError) as e:
        names = None
        fail(f"{listing} could not be read ({e}): make household would refuse to converge")
    if names is not None and not names:
        fail(f"{listing} lists no category: make household would refuse to converge")
    for n in sorted({n for n in names or () if names.count(n) > 1}):
        fail(f"{listing} lists {n} twice: make household would refuse to converge")

# Up's feed, split by what each half holds (docs/06-household.md, section 11):
# up-fetch reaches the internet with the Up tokens, and must never hold
# Actual's token or the budgets; the job reaches Actual, and must never hold
# an Up token. Each is what the other's compromise would add to.
fetcher = services.get("up-fetch")
if not fetcher:
    fail("there is no up-fetch service - Up's feed (docs/06-household.md, section 11)")
elif job:
    if fetcher.get("image") != job.get("image"):
        fail(f"up-fetch runs {fetcher.get('image')!r}, not the household job's own {job.get('image')!r}")
    if fetcher.get("pull_policy") != "never":
        fail("up-fetch may be pulled - personal-household is built here, and a registry's image of that name is no one's here")
    if fetcher.get("entrypoint") != ["node", "/app/src/up-fetch.js"]:
        fail(f"up-fetch's entrypoint is {fetcher.get('entrypoint')!r}, not node /app/src/up-fetch.js")
    fenv, jenv = fetcher.get("environment") or {}, job.get("environment") or {}
    held = sorted(k for k in fenv if k in ("HOUSEHOLD_TOKEN", "ACTUAL_SERVER_URL") or "E2E" in k)
    if held:
        fail("up-fetch is given " + ", ".join(held) + " - it reaches the internet, and must hold nothing of Actual's")
    tokens = sorted(k for k in jenv if k.endswith("_UP_TOKEN"))
    if tokens:
        fail("the household job is given " + ", ".join(tokens) + " - it reaches Actual, and must hold no Up token")
    feeds = os.path.normpath(os.path.join(config_root, "household", "feeds"))
    mounts = [(os.path.normpath(v.get("source") or ""), v.get("target")) for v in fetcher.get("volumes") or []]
    if mounts != [(feeds, "/feeds")]:
        fail(f"up-fetch mounts {', '.join(f'{a}:{b}' for a, b in mounts) or 'nothing'}, not {feeds}:/feeds alone"
             " - the budgets' copies and the job's lock are not its to read")
    if not fetcher.get("read_only") or not job.get("read_only"):
        fail("up-fetch and the household job must both run on a read-only root")

# Each app's own sign-in, pinned here rather than left to its UI or its
# defaults, behind the gateway's forward authentication.
def env_of(name): return (services.get(name) or {}).get("environment") or {}
PINS = {
    "actual": {
        # OpenID alone from the first start: a password method ever allowed
        # signs in as the server's hidden admin, enforce or not.
        "ACTUAL_LOGIN_METHOD": ("openid", "a password sign-in would sit beside Authentik's"),
        "ACTUAL_ALLOWED_LOGIN_METHODS": ("openid", "a password left allowed signs in as the server's hidden admin"),
        "ACTUAL_OPENID_ENFORCE": ("true", "the server would offer a way round Authentik"),
        "ACTUAL_TRUSTED_PROXIES": (pi, "anything else on the VM could choose the address its failed sign-ins count against"),
    },
    "ghostfolio": {
        "ENABLE_FEATURE_AUTH_OIDC": ("true", "Ghostfolio would sign in by security token alone"),
        "ENABLE_FEATURE_AUTH_TOKEN": ("false", "the security-token sign-in would be offered beside Authentik's"),
        "ENABLE_FEATURE_MCP": ("false", "/mcp would take an access a member grants as a lasting key to the portfolio"),
        "ENABLE_FEATURE_MCP_OAUTH": ("false", "Ghostfolio would advertise an OAuth authorisation server of its own for /mcp"),
    },
    "wallos": {
        "OIDC_ENABLED": ("true", "Wallos would sign in by password"),
        "OIDC_DISABLE_PASSWORD_LOGIN": ("true", "a posted password would still sign in"),
        "OIDC_AUTO_CREATE_USER": ("false", "anyone Authentik admits would get an account of their own"),
        "OIDC_REQUIRE_EMAIL_VERIFIED": ("true", "the first sign-in would link the household account to an email no one vouched for"),
        "SSRF_ALLOWLIST": (f"auth.{domain}", "Wallos's server-side requests would reach more of the house than Authentik"),
    },
    "linkding": {
        "LD_ENABLE_OIDC": ("True", "linkding would sign in by password"),
        "LD_DISABLE_LOGIN_FORM": ("True", "the password form would be offered beside Authentik"),
        "LD_ENABLE_AUTH_PROXY": ("False", "linkding would trust a username header anything on the Pi could send"),
    },
}
# openGym signs in by passkey alone, bound to its route's name.
PINS["opengym-api"] = {
    "RP_ID": (f"gym.{domain}", "a passkey is bound to its relying party's name, and the browser refuses one the route does not serve"),
    "ORIGIN": (f"https://gym.{domain}", "every passkey ceremony at the route would fail its origin check"),
    "ALLOW_GUEST": ("0", "a guest's workouts would live in one browser, out of the backup's reach"),
    "COACH_DISABLED": ("1", "an admin could switch on the AI Coach, which sends workouts to a model's provider"),
    "TRUST_PROXY": ("1", "its sign-in throttle would count the web container rather than the address nginx passes"),
    "ADMIN_DATA_VIEW": ("0", "an admin would see every profile's workouts and body weight"),
    "API_TOKENS": ("0", "a member could make a bearer key to their workouts that outlives the session and the passkey"),
    "MCP": ("0", "openGym would serve OAuth sign-in for an AI assistant's connector"),
    "TRAINERS": ("0", "openGym would let trainer and gym accounts read and change what a member shares"),
}
for app in ("monica", "monica-scheduler"):
    PINS[app] = {
        "APP_ENV": ("production", "Laravel would run its development paths"),
        "APP_DEBUG": ("false", "an error page would show the environment, APP_KEY and the database password with it"),
        "APP_FORCE_URL": ("true", "a password reset's link would name whatever Host the request carried (CVE-2026-26747)"),
        "CHECK_VERSION": ("false", "Monica would post its ID and count of contacts to version.monicahq.com daily"),
        "APP_PASSWORD_RULES": ("mixedCase,letters,numbers,symbols",
                               "each password set would wait 10 seconds on api.pwnedpasswords.com, which the"
                               " firewall drops, then pass unchecked with an error logged"),
    }
for app, pins in PINS.items():
    if app not in services:
        fail(f"service {app} is gone, and its sign-in settings with it")
        continue
    have = env_of(app)
    for k, (want, why) in pins.items():
        if have.get(k) != want:
            fail(f"{app}'s {k} is {repr(have[k]) if k in have else 'unset'}, not {want!r} - {why}")
# openGym's first profile is made admin by nothing, nobody signs in by
# password, and its server answers its web container alone (api/server.js and
# web/nginx.conf.template at 1.4.5).
for k, why in (("FIRST_USER_ADMIN", "whoever made the first profile would be admin, seeing every profile's workouts"),
               ("PASSWORD_LOGIN", "a password would sign in beside the passkeys, throttled per address, and every"
                                  " address here is the Pi's")):
    if k in env_of("opengym-api"):
        fail(f"opengym-api sets {k} - {why}")
gym_nets = {name: sorted(netname(k) for k in (services.get(name) or {}).get("networks") or {})
            for name in ("opengym-api", "opengym")}
if gym_nets["opengym-api"] != ["personal_gym"]:
    fail(f"opengym-api is on {', '.join(map(str, gym_nets['opengym-api'])) or 'no network'}, not personal_gym alone"
         " - its web container reaches it there, and it holds both profiles' workouts, which nothing outside needs")
if gym_nets["opengym"] != ["personal_gym", "personal_ingress"]:
    fail(f"opengym is on {', '.join(map(str, gym_nets['opengym'])) or 'no network'}, not personal_ingress and"
         " personal_gym - it answers the Pi on the first and reaches its server on the second, and nothing else")
if (services.get("opengym-api") or {}).get("ports"):
    fail("opengym-api publishes a port - its server answers its web container alone, which overwrites the address"
         " its sign-in throttle and activity log read")
if (env_of("opengym").get("BACKEND"), env_of("opengym").get("PORT")) != ("opengym-api", env_of("opengym-api").get("PORT")):
    fail(f"opengym passes /api to {env_of('opengym').get('BACKEND')}:{env_of('opengym').get('PORT')}, not"
         f" opengym-api:{env_of('opengym-api').get('PORT')}")
for k in ("LD_SUPERUSER_NAME", "LD_SUPERUSER_PASSWORD"):
    if k in env_of("linkding"):
        fail(f"linkding sets {k}: a superuser with a password signs in by a posted form, round Authentik")
# Monica's two containers are one app: one key, one database, one mail.
if "monica" in services and "monica-scheduler" in services and env_of("monica") != env_of("monica-scheduler"):
    differ = sorted(k for k in set(env_of("monica")) | set(env_of("monica-scheduler"))
                    if env_of("monica").get(k) != env_of("monica-scheduler").get(k))
    fail("monica and monica-scheduler differ in " + ", ".join(differ) + " - the two would disagree on the key, the database or the mail")
for app in ("monica", "monica-scheduler"):
    if app in services and not env_of(app).get("MAIL_FROM_ADDRESS"):
        fail(f"{app} has no MAIL_FROM_ADDRESS, without which Monica fails every mail")
# Its PHP hardening, the image having no php.ini of its own, and its uploads
# never run as code.
ini = os.path.join(repo, "config/static/monica/zz-hardening.ini")
mounts = {"monica": [(ini, "/usr/local/etc/php/conf.d/zz-hardening.ini"),
                     (os.path.join(repo, "config/static/monica/zz-storage.conf"), "/etc/apache2/conf-enabled/zz-storage.conf")],
          "monica-scheduler": [(ini, "/usr/local/etc/php/conf.d/zz-hardening.ini")]}
for app, wanted in mounts.items():
    if app not in services:
        continue
    have = {(os.path.realpath(v.get("source") or ""), v.get("target")): v.get("read_only") for v in services[app].get("volumes") or []}
    for source, target in wanted:
        if (os.path.realpath(source), target) not in have:
            fail(f"{app} does not mount {os.path.relpath(source, repo)} at {target}")
        elif not have[(os.path.realpath(source), target)]:
            fail(f"{app} mounts {os.path.relpath(source, repo)} writable")
try:
    settings = {}
    for line in open(ini):
        m = re.match(r"\s*([A-Za-z0-9_.]+)\s*=\s*([^;\s]*)", line)
        if m:
            settings[m.group(1).lower()] = m.group(2).lower()
    for k in ("register_argc_argv", "expose_php", "display_errors"):
        if settings.get(k) not in ("off", "0", "false", "no"):
            fail(f"config/static/monica/zz-hardening.ini does not set {k} = Off")
except OSError as e:
    fail(f"config/static/monica/zz-hardening.ini could not be read ({e}), so Monica's PHP settings were NOT checked")

print("\n".join(out))
INVARIANTS
}
if [[ -s "${work}/real.json" || -s "${work}/all.json" ]]; then
  [[ -s "${work}/nft.json" ]] ||
    note "the firewall was NOT read as nft reads it - nft could not load it in a scratch namespace; its literal addresses stood in for its exceptions, which were not checked for a fixed address each (Authentik's for its clients'), nor its forward chain for the drop of a container's connection to a published port"
  real="it did not resolve, so nothing in it was checked"
  base="${real}"
  if [[ -s "${work}/real.json" ]]; then
    real="$(invariants "${work}/real.json")" || real="${real:-the check stopped on the error above, so nothing in it was checked}"
  fi
  if [[ -s "${work}/all.json" ]]; then
    base="$(invariants "${work}/all.json")" || base="${base:-the check stopped on the error above, so nothing in it was checked}"
  fi
  if [[ -z "${real}${base}" ]]; then
    pass "invariants hold: networks, firewall, publishing, images, accounts, mounts, sign-in, databases, the household job"
  elif [[ "${real}" == "${base}" ]]; then
    bad "invariants broken:"
    printf '%s\n' "${real}" | sed 's/^/      /'
  else
    [[ -z "${real}" ]] || { bad "invariants broken with COMPOSE_FILE:"; printf '%s\n' "${real}" | sed 's/^/      /'; }
    [[ -z "${base}" ]] || { bad "invariants broken with compose.yaml alone:"; printf '%s\n' "${base}" | sed 's/^/      /'; }
  fi
else
  bad "the resolved model is empty - the invariants were NOT checked"
fi

# --- Docker's networks ----------------------------------------------------------
# Every option a network is made with is fixed at its creation, so one made
# before PERSONAL_NETWORKS changed, or by hand, keeps what it was made with.
# Read as host-prep.sh reads them: icc left on where the list has it off
# leaves only the firewall between Wallos's php-fpm and its neighbours.
# host-prep.sh recreates a network that differs once nothing is attached to it.
grep -q 'com.docker.network.bridge.enable_icc=false' scripts/host-prep.sh ||
  bad "host-prep.sh no longer makes a network with com.docker.network.bridge.enable_icc=false, so PERSONAL_NETWORKS' icc column changes nothing Docker does"
if ! command -v docker >/dev/null || ! docker info >/dev/null 2>&1; then
  note "Docker's networks were NOT compared with PERSONAL_NETWORKS - its daemon is not reachable from here"
else
  absent=() matched=0
  for entry in "${PERSONAL_NETWORKS[@]}"; do
    IFS='|' read -r name subnet range internal bridge icc <<<"${entry}"
    if ! have="$(docker network inspect -f '{{.Driver}}|{{index .Options "com.docker.network.bridge.name"}}|{{range .IPAM.Config}}{{.Subnet}} {{.IPRange}}{{end}}|{{.Internal}}|{{index .Options "com.docker.network.bridge.enable_icc"}}' "${name}" 2>/dev/null)"; then
      absent+=("${name}")
      continue
    fi
    IFS='|' read -r h_driver h_bridge h_ipam h_internal h_icc <<<"${have}"
    h_ipam="${h_ipam/invalid Prefix/no range}"
    drift=()
    [[ "${h_driver}" == bridge ]] || drift+=("driver ${h_driver}, not bridge")
    [[ "${h_bridge}" == "${bridge}" ]] || drift+=("bridge '${h_bridge:-<Docker-generated>}', not '${bridge}'")
    [[ "${h_ipam}" == "${subnet} ${range}" ]] || drift+=("subnet and range '${h_ipam}', not '${subnet} ${range}'")
    [[ "${h_internal}" == "${internal}" ]] || drift+=("internal ${h_internal}, not ${internal}")
    [[ "${h_icc:-true}" == "${icc}" ]] || drift+=("icc ${h_icc:-true}, not ${icc}")
    if (( ${#drift[@]} )); then
      bad "Docker's network ${name} differs from PERSONAL_NETWORKS - docker compose down, then sudo ./scripts/host-prep.sh makes it again:"
      printf '%s\n' "${drift[@]}" | sed 's/^/      /'
    else
      matched=$((matched + 1))
    fi
  done
  (( matched == 0 )) || pass "the ${matched} networks Docker holds are made as PERSONAL_NETWORKS declares: bridge, subnet, range, internal and icc"
  (( ${#absent[@]} == 0 )) || note "Docker holds no ${absent[*]} yet - host-prep.sh, setup's host step, makes them"
fi

# --- scripts ----------------------------------------------------------------
parsed_all=1
for f in scripts/*.sh; do
  if [[ "$(head -n 1 "${f}")" == '#!/bin/sh' ]]; then
    sh -n "${f}" || { bad "${f} does not parse as POSIX sh"; parsed_all=0; }
  else
    bash -n "${f}" || { bad "${f} does not parse"; parsed_all=0; }
  fi
done
(( parsed_all )) && pass "every script parses, render.sh as POSIX sh"
if command -v shellcheck >/dev/null; then
  if sc="$(shellcheck -x -S warning scripts/*.sh 2>&1)"; then
    pass "shellcheck finds nothing at warning level"
  else
    bad "shellcheck:"; printf '%s\n' "${sc}" | sed 's/^/      /'
  fi
else
  note "shellcheck is not installed - the scripts were only parsed"
fi
# A script nobody runs is worse than none: each is a setup.sh step, a unit
# schedule.sh installs or a make target, each read from a line that runs
# rather than from a comment. lib.sh is sourced by every script, and render.sh
# run through it.
outside=(lib.sh render.sh)
orphans=0
for f in scripts/*.sh; do
  base="$(basename "${f}")"
  # Matched in the shell, not by printf into grep -q: under pipefail, grep
  # leaving at its first match can cost printf a SIGPIPE, and the
  # pipeline then reads as no match, failing a sound tree now and then.
  [[ " ${outside[*]} " == *" ${base} "* ]] && continue
  if ! grep -qE "^[[:space:]]*[^#[:space:]].*scripts/${base//./\\.}" scripts/setup.sh scripts/schedule.sh &&
     ! grep -qE $'^\t'".*scripts/${base//./\\.}" Makefile; then
    bad "${base} is neither a setup.sh step, a unit schedule.sh installs nor a make target"
    orphans=1
  fi
done
(( orphans )) || pass "every script is a setup.sh step, a scheduled unit or a make target"

exit "${fail}"
