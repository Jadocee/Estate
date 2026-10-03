#!/usr/bin/env bash
# Seeds what two applications need before their first start and cannot take
# from an environment variable:
#   qBittorrent - the WebUI account and API key from .env, the save path, the
#                 binding to gluetun's wg0, and the Pi as its trusted proxy
#   Jellyfin    - the Pi as a known proxy, so sessions show the real client
#
# A file that already exists belongs to its application and is left alone.
# qBittorrent's account and key are still compared with .env, because the
# consumers read them from there; --converge rewrites just those keys, and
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
   [[ "$(docker inspect -f '{{.State.Running}}' media-qbittorrent 2>/dev/null)" == "true" ]]; then
  echo "media-qbittorrent is running, and rewrites its configuration on exit." >&2
  echo "Stop it first: docker compose stop qbittorrent" >&2
  exit 1
fi

MODE="${mode}" QBT_CONF="${qbt_conf}" JF_NET="${jf_net}" \
PUID="${PUID}" PGID="${PGID}" python3 - <<'SEED'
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

# qBittorrent 5.2.3, src/base/utils/password.cpp: PBKDF2-HMAC-SHA512, 100000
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

def write(path, text, mode_bits):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".seeding"
    with open(tmp, "w") as fh:
        fh.write(text)
    os.chmod(tmp, mode_bits)
    os.chown(tmp, uid, gid)
    os.replace(tmp, path)
    for d in (os.path.dirname(path),):
        os.chown(d, uid, gid)

problems = []

# ---------------------------------------------------------------- qBittorrent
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

[Preferences]
Connection\\UPnP=false
WebUI\\Address=*
WebUI\\ServerDomains=*
WebUI\\Username={user}
WebUI\\Password_PBKDF2={{hash}}
WebUI\\APIKey={api_key}
WebUI\\LocalHostAuth=true
WebUI\\AuthSubnetWhitelistEnabled=false
WebUI\\CSRFProtection=true
WebUI\\ClickjackingProtection=true
WebUI\\ReverseProxySupportEnabled=true
WebUI\\TrustedReverseProxiesList={pi}
"""

if not os.path.exists(qbt_conf):
    if mode == "check":
        problems.append(f"{qbt_conf} does not exist yet; setup.sh seeds it before the first start")
    else:
        write(qbt_conf, SEEDED_QBT.replace("{hash}", hash_line()), 0o600)
        print(f"seeded   {qbt_conf}")
else:
    with open(qbt_conf) as fh:
        lines = fh.read().splitlines()
    section, found = None, {}
    for i, line in enumerate(lines):
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1]
        elif section == "Preferences" and "=" in line:
            k, v = line.split("=", 1)
            found[k] = (i, v)
    want = {
        "WebUI\\Username": lambda v: v == user,
        "WebUI\\Password_PBKDF2": verifies,
        "WebUI\\APIKey": lambda v: v == api_key,
        "WebUI\\LocalHostAuth": lambda v: v == "true",
        "WebUI\\AuthSubnetWhitelistEnabled": lambda v: v == "false",
    }
    wrong = [k for k, ok in want.items() if k not in found or not ok(found[k][1])]
    if wrong and mode != "converge":
        problems.append("qBittorrent's " + ", ".join(k.split("\\")[1] for k in wrong) +
                        " differ from .env - stop it and run 'sudo ./scripts/seed.sh --converge'")
    elif wrong:
        fresh = {
            "WebUI\\Username": user,
            "WebUI\\Password_PBKDF2": hash_line(),
            "WebUI\\APIKey": api_key,
            "WebUI\\LocalHostAuth": "true",
            "WebUI\\AuthSubnetWhitelistEnabled": "false",
        }
        missing = []
        for k in wrong:
            if k in found:
                lines[found[k][0]] = f"{k}={fresh[k]}"
            else:
                missing.append(f"{k}={fresh[k]}")
        if missing:
            try:
                at = lines.index("[Preferences]") + 1
            except ValueError:
                lines += ["", "[Preferences]"]
                at = len(lines)
            lines[at:at] = missing
        write(qbt_conf, "\n".join(lines) + "\n", 0o600)
        print("converged qBittorrent: " + ", ".join(k.split("\\")[1] for k in wrong))
    else:
        print("ok       qBittorrent's account and API key match .env")

# ------------------------------------------------------------------- Jellyfin
SEEDED_NET = f"""<?xml version="1.0" encoding="utf-8"?>
<NetworkConfiguration xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
  <KnownProxies>
    <string>{pi}</string>
  </KnownProxies>
</NetworkConfiguration>
"""

if not os.path.exists(jf_net):
    if mode == "check":
        problems.append(f"{jf_net} does not exist yet; setup.sh seeds it before the first start")
    else:
        write(jf_net, SEEDED_NET, 0o640)
        print(f"seeded   {jf_net}")
else:
    with open(jf_net) as fh:
        if f"<string>{pi}</string>" not in fh.read():
            print(f"note     Jellyfin's known proxies do not list {pi}: Dashboard -> Networking")

for p in problems:
    print("FAIL     " + p, file=sys.stderr)
sys.exit(1 if problems else 0)
SEED
