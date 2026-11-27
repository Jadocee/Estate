#!/usr/bin/env bash
# Seeds what two applications need before their first start and cannot take
# from an environment variable:
#   qBittorrent. The WebUI account and API key from .env, the save path, the
#                 binding to gluetun's wg0, and the Pi as its trusted proxy
#   Jellyfin    - the Pi as a known proxy, so sessions show the real client
#
# A file that already exists belongs to its application and is left alone.
# qBittorrent's account and key are still compared with .env, because the
# consumers read them from there, and so is a static forwarded port, which
# reaches qBittorrent no other way. --converge rewrites just those keys, and
# only while the container is stopped, since qBittorrent rewrites its own file
# on exit.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

mode=seed
case "${1:-}" in
  --converge) mode=converge ;;
  --check) mode=check ;;
  '') ;;
  *) echo "usage: $0 [--check|--converge]" >&2; exit 2 ;;
esac

# Root even for --check: CONFIG_ROOT is 0750 and the files inside 0600, and a
# check that cannot open them would read them as absent.
require_root
load_env "${ROOT}/.env"

qbt_conf="${CONFIG_ROOT}/qbittorrent/qBittorrent/qBittorrent.conf"
jf_net="${CONFIG_ROOT}/jellyfin/network.xml"

if [[ "${mode}" == "converge" ]] &&
   [[ "$(pm inspect -f '{{.State.Running}}' media-qbittorrent 2>/dev/null)" == "true" ]]; then
  echo "media-qbittorrent is running, and rewrites its configuration on exit." >&2
  echo "Stop it first: sudo ../tools/stack.sh . down qbittorrent" >&2
  exit 1
fi

MODE="${mode}" QBT_CONF="${qbt_conf}" JF_NET="${jf_net}" \
PUID="${PUID}" PGID="${PGID}" QBT_USER_REFUSED="${QBT_USER_REFUSED}" python3 - <<'SEED'
import base64, hashlib, hmac, os, re, secrets, sys

mode = os.environ["MODE"]
qbt_conf = os.environ["QBT_CONF"]
jf_net = os.environ["JF_NET"]
uid, gid = int(os.environ["PUID"]), int(os.environ["PGID"])
user = os.environ["QBITTORRENT_USER"]
password = os.environ["QBITTORRENT_PASSWORD"]
api_key = os.environ["QBITTORRENT_API_KEY"]
pi = os.environ["PI_LAN_IP"]
port = os.environ.get("TORRENT_PORT") or "6881"

# The name goes into qBittorrent.conf unquoted, and Qt reads that as INI
# (qsettings.cpp, readIniLine, iniUnescapedStringList, stringToVariant): a
# semicolon starts a comment, a comma makes a list, which qBittorrent reads as
# no name and so opens no WebUI, and a leading @ marks a type. Qt's own save
# quotes a name with an equals sign and escapes a control character
# (iniEscapedString), after which --check finds the name differs every time.
# The pattern is QBT_USER_REFUSED in scripts/lib.sh, which validate.sh applies.
if re.search(os.environ["QBT_USER_REFUSED"], user):
    sys.exit("FAIL     qBittorrent.conf would not keep QBITTORRENT_USER as written: use no comma, semicolon, "
             "equals sign, quote, backslash or control character, no leading @, and no space at either end")

# qBittorrent 5.3.1, src/base/utils/password.cpp: PBKDF2-HMAC-SHA512, 100000
# iterations, a 16-byte salt and a 64-byte key, stored as base64(salt):base64(key).
ITERATIONS, KEY_LEN = 100000, 64

def pbkdf2(secret, salt):
    return hashlib.pbkdf2_hmac("sha512", secret.encode(), salt, ITERATIONS, KEY_LEN)

def hash_line():
    salt = secrets.token_bytes(16)
    return '"@ByteArray(%s:%s)"' % (base64.b64encode(salt).decode(),
                                    base64.b64encode(pbkdf2(password, salt)).decode())

def verifies(stored):
    m = re.fullmatch(r'"?@ByteArray\(([A-Za-z0-9+/=]+):([A-Za-z0-9+/=]+)\)"?', stored.strip())
    if not m:
        return False
    salt, key = base64.b64decode(m.group(1)), base64.b64decode(m.group(2))
    return hmac.compare_digest(pbkdf2(password, salt), key)

# Each file's directory is its application's, and so is anything planted in
# it. Nothing there is followed: a link in the directory's place or the
# file's fails, and one at the temporary name is removed, rather than take
# root's read, write or chown to wherever it leads on the host.
def refuse(path, exc):
    sys.exit(f"FAIL     {path} was left alone: {exc.strerror}, and root follows no link its application could put there")

def opendir(path):
    return os.open(os.path.dirname(path), os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)

def read(path):
    try:
        dfd = opendir(path)
        try:
            fd = os.open(os.path.basename(path), os.O_RDONLY | os.O_NOFOLLOW, dir_fd=dfd)
        finally:
            os.close(dfd)
    except FileNotFoundError:
        return None
    except OSError as exc:
        refuse(path, exc)
    with os.fdopen(fd) as fh:
        return fh.read()

def write(path, text, mode_bits):
    name = os.path.basename(path)
    tmp = name + ".seeding"
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        dfd = opendir(path)
        try:
            try:
                os.unlink(tmp, dir_fd=dfd)
            except FileNotFoundError:
                pass
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode_bits, dir_fd=dfd)
            with os.fdopen(fd, "w") as fh:
                os.fchmod(fd, mode_bits)
                os.fchown(fd, uid, gid)
                fh.write(text)
            os.replace(tmp, name, src_dir_fd=dfd, dst_dir_fd=dfd)
            os.fchown(dfd, uid, gid)
        finally:
            os.close(dfd)
    except OSError as exc:
        refuse(path, exc)

problems = []

# ---------------------------------------------------------------- qBittorrent
# qBittorrent 5.3.0 keeps its WebUI settings in a [WebUI] section of their own.
# Up to 5.2.4 they were [Preferences]' WebUI\ keys, and 5.3.0 moves those into
# [WebUI] over what is there as it starts on a file whose Meta\MigrationVersion
# is below 11, then reads [WebUI] alone (src/app/upgrade.cpp,
# migrateWebUISettings). UPnP is [Network]'s PortForwardingEnabled.
SEEDED_QBT = f"""[BitTorrent]
Session\\DefaultSavePath=/data/torrents
Session\\TempPathEnabled=false
Session\\DisableAutoTMMByDefault=false
Session\\Port={port}
Session\\Interface=wg0
Session\\InterfaceName=wg0
Session\\LSDEnabled=false
Session\\QueueingSystemEnabled=true

[LegalNotice]
Accepted=true

[Network]
PortForwardingEnabled=false

[WebUI]
Address=*
ServerDomains=*
Username={user}
Password_PBKDF2={{hash}}
APIKey={api_key}
LocalHostAuth=true
AuthSubnetWhitelistEnabled=false
CSRFProtection=true
ClickjackingProtection=true
ReverseProxySupportEnabled=true
TrustedReverseProxiesList={pi}
"""

qbt_text = read(qbt_conf)
if qbt_text is None:
    if mode == "check":
        problems.append(f"{qbt_conf} does not exist yet. setup.sh seeds it before the first start")
    else:
        write(qbt_conf, SEEDED_QBT.replace("{hash}", hash_line()), 0o600)
        print(f"seeded   {qbt_conf}")
else:
    lines = qbt_text.splitlines()
    section, found = None, {}
    for i, line in enumerate(lines):
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1]
        elif "=" in line:
            k, v = line.split("=", 1)
            found[(section, k)] = (i, v)
    try:
        moved = int(found.get(("Meta", "MigrationVersion"), (0, "0"))[1]) >= 11
    except ValueError:
        moved = False
    # Each WebUI key where qBittorrent reads it at its next start: [WebUI] once
    # the file has moved. Until then, [Preferences]' where there is one, which
    # the move carries over [WebUI]'s.
    def webui(name):
        old = ("Preferences", "WebUI\\" + name)
        return old if not moved and old in found else ("WebUI", name)
    want = {
        webui("Username"): (lambda v: v == user, user),
        webui("Password_PBKDF2"): (verifies, None),
        webui("APIKey"): (lambda v: v == api_key, api_key),
        webui("LocalHostAuth"): (lambda v: v == "true", "true"),
        webui("AuthSubnetWhitelistEnabled"): (lambda v: v == "false", "false"),
    }
    # A dynamic port is gluetun's hook's to set, and TORRENT_PORT is then empty.
    static = bool(os.environ.get("TORRENT_PORT")) and os.environ.get("VPN_PORT_FORWARDING") != "on"
    if static:
        want[("BitTorrent", "Session\\Port")] = (lambda v: v == port, port)
    wrong = [k for k, (ok, _) in want.items() if k not in found or not ok(found[k][1])]
    label = lambda k: k[1].rpartition("\\")[2]
    if wrong and mode != "converge":
        problems.append("qBittorrent's " + ", ".join(map(label, wrong)) +
                        " differ from .env - stop it and run 'sudo ./scripts/seed.sh --converge'")
    elif wrong:
        missing = {}
        for k in wrong:
            entry = f"{k[1]}={want[k][1] or hash_line()}"
            if k in found:
                lines[found[k][0]] = entry
            else:
                missing.setdefault(k[0], []).append(entry)
        for name, entries in missing.items():
            try:
                at = lines.index(f"[{name}]") + 1
            except ValueError:
                lines += ["", f"[{name}]"]
                at = len(lines)
            lines[at:at] = entries
        write(qbt_conf, "\n".join(lines) + "\n", 0o600)
        print("converged qBittorrent: " + ", ".join(map(label, wrong)))
    else:
        print("ok       qBittorrent's " + ("account, API key and port" if static else "account and API key") + " match .env")

# ------------------------------------------------------------------- Jellyfin
SEEDED_NET = f"""<?xml version="1.0" encoding="utf-8"?>
<NetworkConfiguration xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
  <KnownProxies>
    <string>{pi}</string>
  </KnownProxies>
</NetworkConfiguration>
"""

jf_text = read(jf_net)
if jf_text is None:
    if mode == "check":
        problems.append(f"{jf_net} does not exist yet. setup.sh seeds it before the first start")
    else:
        write(jf_net, SEEDED_NET, 0o640)
        print(f"seeded   {jf_net}")
elif f"<string>{pi}</string>" not in jf_text:
    print(f"note     Jellyfin's known proxies do not list {pi}: Dashboard -> Networking")

for p in problems:
    print("FAIL     " + p, file=sys.stderr)
sys.exit(1 if problems else 0)
SEED
