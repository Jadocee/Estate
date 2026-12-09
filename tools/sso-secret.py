"""Each OpenID client's secret, derived from its VM's seed, so the gateway and
the VM compute the same value and only the seed is ever copied by hand.

  sso-secret.py gateway ENV    make PERSONAL_SSO_SEED and MEDIA_SSO_SEED where
                               ENV holds none, then fill every empty
                               <APP>_OIDC_CLIENT_SECRET from its VM's seed
  sso-secret.py vm ENV VM      fill every empty <APP>_SSO_CLIENT_SECRET of VM,
                               personal or media, from ENV's SSO_SEED, and exit
                               3, writing nothing, while SSO_SEED is empty and
                               such a secret is too

A secret already set is kept: one from before the seeds was copied by hand and
still matches its VM's copy. No value reaches an argument or the output, which
names each key it wrote, one per line. Standard library only.
"""
import hashlib
import hmac
import os
import re
import secrets
import sys

CLIENTS = {
    "media": ("jellyfin", "homarr", "qui", "aurral"),
    "personal": ("actual", "ghostfolio", "wallos", "linkding", "nametag", "opengym"),
}
LABEL = b"estate-sso-v1/"
KEY = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)=(.*)$")


def derive(seed, client):
    return hmac.new(seed.encode(), LABEL + client.encode(), hashlib.sha256).hexdigest()


def unset(value):
    return not value or value.startswith("generate-with")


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


def gateway(env):
    changes = []
    for vm, clients in CLIENTS.items():
        seed_key = vm.upper() + "_SSO_SEED"
        seed = env.get(seed_key, "")
        if unset(seed):
            seed = secrets.token_hex(32)
            changes.append((seed_key, seed))
        for client in clients:
            key = client.upper() + "_OIDC_CLIENT_SECRET"
            if unset(env.get(key, "")):
                changes.append((key, derive(seed, client)))
    return changes


def vm(env, name):
    seed = env.get("SSO_SEED", "")
    empty = [client for client in CLIENTS[name] if unset(env.get(client.upper() + "_SSO_CLIENT_SECRET", ""))]
    if empty and unset(seed):
        sys.exit(3)
    return [(client.upper() + "_SSO_CLIENT_SECRET", derive(seed, client)) for client in empty]


def main(argv):
    if len(argv) == 2 and argv[0] == "gateway":
        mode, path, name = "gateway", argv[1], None
    elif len(argv) == 3 and argv[0] == "vm" and argv[2] in CLIENTS:
        mode, path, name = "vm", argv[1], argv[2]
    else:
        sys.exit("usage: sso-secret.py gateway ENV | sso-secret.py vm ENV {%s}" % ",".join(CLIENTS))
    try:
        text, env = load(path)
    except OSError as err:
        sys.exit("cannot read %s: %s" % (path, err.strerror))
    changes = gateway(env) if mode == "gateway" else vm(env, name)
    if changes:
        save(path, text, changes)
    for key, _ in changes:
        print(key)


if __name__ == "__main__":
    main(sys.argv[1:])
