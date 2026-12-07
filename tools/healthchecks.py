"""A host's heartbeat check, made on healthchecks.io through its API from
HEALTHCHECKS_API_KEY while HEARTBEAT_URL is empty. The check's ping URL is
stored as HEARTBEAT_URL, and the key is emptied beside it, in one write.

  healthchecks.py ENV NAME    NAME is gateway or standby, whose check is
                              "NAME heartbeat" in the key's project

A check of that name already in the project is the one taken, so a host
rebuilt without its .env finds its old check again. Either way the check is
given the schedule heartbeat.sh needs, a period of five minutes and a grace of
ten, with any HTTP method and no filters, and every integration in the
project (gateway/docs/decisions.md, The heartbeat's check is made from a key
used once).

Exits 0 when it stored the URL, or did nothing because HEARTBEAT_URL is set or
the key is empty. Exits 1 when the key or the reply will not do, and 2 when
healthchecks.io could not be reached or could not answer, leaving .env as it
was in both. The key travels in a header alone, never in an argument or the
output. Standard library only.
"""
import http.client
import json
import os
import re
import sys
import textwrap
import urllib.error
import urllib.parse
import urllib.request

NAMES = {"gateway": "gateway-heartbeat.timer", "standby": "standby-heartbeat.timer"}
PERIOD, GRACE = 300, 600
KEY = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)=(.*)$")
API_KEY = re.compile(r"[A-Za-z0-9_-]{32}")
PING = re.compile(r'https://[^/?#@\s"\\]+(/[^/?#\s"\\]+)+/?')
ENDPOINT = re.compile(r"/(fail|start|log|[0-9]+)$")
LOOPBACK = ("127.0.0.1", "localhost", "::1")


class Unfollowed(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


OPENER = urllib.request.build_opener(Unfollowed)


def say(text, out=sys.stdout):
    print(textwrap.fill(text, width=76, initial_indent="    ", subsequent_indent="    ",
                        break_long_words=False, break_on_hyphens=False), file=out)


def stop(code, text):
    say(text, sys.stderr)
    sys.exit(code)


def load(path):
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    env = {}
    for line in text.splitlines():
        match = KEY.match(line)
        if match:
            env[match.group(1)] = match.group(2)
    return text, env


def save(path, text, changes):
    for key, value in changes:
        line = key + "=" + value
        text, found = re.subn(r"(?m)^" + re.escape(key) + r"=.*$", lambda _: line, text)
        if not found:
            text = text.rstrip("\n") + "\n" + line + "\n"
    st = os.stat(path)
    part = "%s.%d.tmp" % (path, os.getpid())
    fd = os.open(part, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(text)
        if os.geteuid() == 0:
            os.chown(part, st.st_uid, st.st_gid)
        os.chmod(part, st.st_mode & 0o7777)
        os.replace(part, path)
    except BaseException:
        if os.path.exists(part):
            os.unlink(part)
        raise


def api_base():
    base = os.environ.get("HEALTHCHECKS_API", "https://healthchecks.io/api/v3").rstrip("/")
    parts = urllib.parse.urlsplit(base)
    if parts.scheme == "https" or (parts.scheme == "http" and parts.hostname in LOOPBACK):
        return base
    stop(1, "HEALTHCHECKS_API is %s, which is neither https nor this host, and the key would cross "
            "the network in clear. Nothing was sent." % base)


def said(raw):
    try:
        return str((json.loads(raw) or {}).get("error") or "").strip() or "no reason given"
    except (ValueError, AttributeError):
        return "no reason given"


def call(base, key, path, body=None):
    head = {"X-Api-Key": key, "Accept": "application/json"}
    data = None
    if body is not None:
        head["Content-Type"] = "application/json"
        data = json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, headers=head, method="GET" if data is None else "POST")
    try:
        with OPENER.open(req, timeout=20) as reply:
            return reply.status, reply.read()
    except urllib.error.HTTPError as err:
        try:
            return err.code, err.read()
        except (OSError, http.client.HTTPException):
            return err.code, b""
    except (OSError, ValueError, http.client.HTTPException) as err:
        stop(2, "healthchecks.io did not answer at %s: %s. .env is left as it was."
             % (base, getattr(err, "reason", None) or err))


def answered(code, raw, base, what):
    if code == 401:
        stop(1, "healthchecks.io refused HEALTHCHECKS_API_KEY (%s). Give a read-write key from the "
                "project's Settings, API Keys, not a read-only one. .env is left as it was." % said(raw))
    if code == 403 and what == "check":
        stop(1, "healthchecks.io refused a new check: the account has used every check its plan "
                "allows. Remove one, then run this step again. .env is left as it was.")
    if code == 429 or code >= 500:
        stop(2, "healthchecks.io answered %d at %s, so nothing was made. .env is left as it was."
             % (code, base))
    if code not in (200, 201):
        stop(1, "healthchecks.io refused the %s, %d: %s. .env is left as it was." % (what, code, said(raw)))
    try:
        reply = json.loads(raw)
    except ValueError:
        reply = None
    if not isinstance(reply, dict):
        stop(1, "healthchecks.io answered the %s with no JSON object, so nothing was stored." % what)
    return reply


def main(argv):
    if len(argv) != 2 or argv[1] not in NAMES:
        sys.exit("usage: healthchecks.py ENV {%s}" % ",".join(NAMES))
    path, name = argv
    try:
        text, env = load(path)
    except OSError as err:
        sys.exit("cannot read %s: %s" % (path, err.strerror))
    key = env.get("HEALTHCHECKS_API_KEY", "").strip()
    if env.get("HEARTBEAT_URL", "").strip():
        if key:
            say("HEARTBEAT_URL is set, so HEALTHCHECKS_API_KEY was not used. Empty the key and revoke it "
                "in the project's Settings, API Keys, or empty HEARTBEAT_URL to have this step find or "
                "make the check.")
        else:
            say("HEARTBEAT_URL is set.")
        return
    if not key:
        say("HEARTBEAT_URL and HEALTHCHECKS_API_KEY are both empty, so there is no heartbeat.")
        return
    if key.startswith("hcr_"):
        stop(1, "HEALTHCHECKS_API_KEY is a read-only key, which cannot make a check. Give a read-write "
                "key from the project's Settings, API Keys. .env is left as it was.")
    if not API_KEY.fullmatch(key):
        stop(1, "HEALTHCHECKS_API_KEY is not a healthchecks API key, which is 32 letters, digits, "
                "dashes and underscores. .env is left as it was.")

    base = api_base()
    code, raw = call(base, key, "/channels/")
    channels = answered(code, raw, base, "list of integrations").get("channels")
    if not isinstance(channels, list):
        stop(1, "healthchecks.io answered with no list of integrations, so nothing was made.")

    check = "%s heartbeat" % name
    spec = {
        "name": check,
        "tags": name,
        "desc": "Pinged every five minutes by %s while this host is healthy, and told why at /fail "
                "when it is not." % NAMES[name],
        "timeout": PERIOD,
        "grace": GRACE,
        "methods": "",
        "manual_resume": False,
        "filter_subject": False,
        "filter_body": False,
        "filter_http_body": False,
        "channels": "*",
        "unique": ["name"],
    }
    code, raw = call(base, key, "/checks/", spec)
    reply = answered(code, raw, base, "check")
    url = reply.get("ping_url")
    if not isinstance(url, str) or not PING.fullmatch(url) or ENDPOINT.search(url.rstrip("/")):
        stop(1, "healthchecks.io answered with a ping URL heartbeat.sh cannot use, so nothing was "
                "stored. Put the check's ping URL in HEARTBEAT_URL by hand.")
    if reply.get("timeout") != PERIOD or reply.get("grace") != GRACE:
        stop(1, "healthchecks.io did not keep the check's period and grace, so nothing was stored. Set "
                "a period of 5 minutes and a grace of 10 on the check, then put its ping URL in "
                "HEARTBEAT_URL by hand.")

    try:
        save(path, text, [("HEARTBEAT_URL", url), ("HEALTHCHECKS_API_KEY", "")])
    except OSError as err:
        stop(1, "The check \"%s\" exists, but %s could not be written: %s. Run this step again: it finds "
                "the check by its name." % (check, path, err.strerror))
    held = {0: "no integrations",
            1: "the project's one integration"}.get(len(channels), "the project's %d integrations" % len(channels))
    made, gave = ("Made", "with") if code == 201 else ("Found", "gave it")
    say("%s the check \"%s\" on healthchecks.io, %s a period of 5 minutes, a grace of 10 and %s, and "
        "stored its ping URL as HEARTBEAT_URL. HEALTHCHECKS_API_KEY is empty now. Revoke the key in the "
        "project's Settings, API Keys: nothing here uses it again." % (made, check, gave, held))
    if not channels:
        say("The project has no integrations, so the check tells nobody when this host goes quiet. An "
            "integration added to the project later covers every check in it, this one included.")


if __name__ == "__main__":
    main(sys.argv[1:])
