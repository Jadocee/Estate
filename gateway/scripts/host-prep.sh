#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

# name | subnet | internal | bridge interface name
#
# The bridge name is pinned rather than left to Docker, which would generate
# `br-<12 hex of the network id>` - a name that changes whenever the network is
# recreated. gateway.nft accepts container traffic by interface NAME, so the
# name has to be a declared fact in two places that validate.sh can compare,
# not a value derived at runtime. Keep them under 15 characters: that is
# IFNAMSIZ-1, and the kernel refuses anything longer.
NETWORKS=(
  "gw_edge|172.28.0.0/24|false|gw-edge"
  "gw_dns|172.28.1.0/24|false|gw-dns"
  "gw_identity|172.28.2.0/24|true|gw-identity"
  "gw_socket|172.28.3.0/24|true|gw-socket"
  "gw_security|172.28.4.0/24|false|gw-security"
  "gw_ddns|172.28.5.0/24|false|gw-ddns"
  "gw_logs|172.28.6.0/24|true|gw-logs"
  "gw_dozzle|172.28.7.0/24|false|gw-dozzle"
)

VOLUMES=(
  gw_traefik_conf
  gw_traefik_acme
  gw_traefik_logs
  gw_traefik_plugins
  gw_crowdsec_config
  gw_crowdsec_data
  gw_squid_conf
  gw_squid_cache
  gw_adguard_work
  gw_adguard_conf
  gw_authentik_db
  gw_authentik_media
  gw_authentik_templates
  gw_wg_easy
  gw_vector_conf
  gw_vector_data
  gw_logs_archive
  gw_uptime_kuma
  gw_dashboard_socket
  gw_dashboard_security
  gw_dashboard_updates
  gw_dozzle_socket
)

# Restarting Docker takes the whole gateway down, so it happens only when the
# configuration actually changes. This script is meant to be safe to re-run,
# including while the gateway is serving traffic. It comes before anything else
# here touches Docker, so that a refusal below leaves the host as it found it.
#
# Containers get resolvers of their own. Left to inherit this host's, Docker's
# embedded DNS asks AdGuard and then the standby, four seconds each, while
# every container also inherits 'timeout:1 attempts:1' from the file below and
# gives up after one. On a fresh install AdGuard serves nothing until its wizard
# is done and the standby may not exist yet, so every container lookup failed,
# and CrowdSec's first start with it. No container needs the *.DOMAIN rewrite,
# and Squid pins AdGuard itself. timeout:5 outlasts Docker's four seconds per
# upstream, so a silent first resolver still fails over to the second.
#
# dockerd sets iptables' FORWARD policy to DROP when it turns forwarding on
# itself, as on a fresh install, where it starts before the sysctl below
# exists. That DROP takes what gateway.nft's forward chain accepts and no rule
# of Docker's does: the DMZ's traffic to the internet, and the LAN's to the DMZ.
# ip-forward-no-drop stops it, and dmz-setup.sh sets back one already set once
# the ruleset it loads is kept. The key came with dockerd 28.0, and an older
# one refuses to start on a key it does not know, so it is not given it.
#
# Only these seven keys are this gateway's. They are merged into whatever the file
# already holds, never written over it: a data-root moved to an SSD, or any
# other key of the operator's, used to vanish at the next reload, and Docker
# came back on an empty /var/lib/docker with every network and volume missing.
mkdir -p /etc/docker
command -v python3 >/dev/null || { echo "python3 is required to merge /etc/docker/daemon.json" >&2; exit 1; }
candidate="$(mktemp)"
trap 'rm -f "${candidate}"' EXIT
dockerd_args="$(systemctl show -p ExecStart --value docker.service 2>/dev/null || true)"
dockerd_version="$(dockerd --version 2>/dev/null || true)"
report="$(DOCKERD_ARGS="${dockerd_args}" DOCKERD_VERSION="${dockerd_version}" \
          python3 - /etc/docker/daemon.json "${candidate}" <<'DAEMON'
import json, os, re, sys

path, out = sys.argv[1], sys.argv[2]
owned = {
    "userland-proxy": False,
    "live-restore": True,
    "dns": ["1.1.1.1", "9.9.9.9"],
    "dns-opts": ["edns0", "timeout:5", "attempts:2"],
    "log-driver": "json-file",
    "log-opts": {"max-size": "10m", "max-file": "3"},
}
# moby v28.0.0 daemon/config/config_linux.go:47; absent at v27.5.1.
version = re.search(r"version (\d+)\.(\d+)", os.environ.get("DOCKERD_VERSION", ""))
if version and (int(version.group(1)), int(version.group(2))) >= (28, 0):
    owned["ip-forward-no-drop"] = True
try:
    text = open(path).read()
except FileNotFoundError:
    text = ""
try:
    have = json.loads(text) if text.strip() else {}
except ValueError as exc:
    sys.exit("%s is not valid JSON (%s), and dockerd would refuse it as well. "
             "Correct it, then run this again." % (path, exc))
if not isinstance(have, dict):
    sys.exit("%s does not hold a JSON object; correct it, then run this again." % path)

# Every other key is the operator's and is kept, unless it undoes something
# this gateway is built on. Those are refused, each with the decision it
# contradicts, whether or not this gateway's own keys need changing.
#
# dockerd sets a boolean flag from a key at the top level or one level inside
# any object but these, through fmt.Sprint and pflag's Set, which reads whatever
# Go's strconv.ParseBool does not take as true, null included, as false. A
# top-level true still wins: the merge fills only what the file left false
# (moby docker-v29.8.1 daemon/config/config.go:86-96, 504, 583-592, 622-633;
# pflag v1.0.10 bool.go:20-24).
flat = {"cluster-store-opts", "default-network-opts", "log-opts", "runtimes",
        "default-ulimits", "features", "builder", "nri-opts", "extension-config"}

def settings(key):
    found = [({key: have[key]}, have[key])] if key in have else []
    found += [({k: {key: v[key]}}, v[key]) for k, v in sorted(have.items())
              if isinstance(v, dict) and k not in flat and key in v]
    return [(json.dumps(where)[1:-1], value) for where, value in found]

def go_true(v):
    if isinstance(v, bool):
        return v
    if isinstance(v, (int, float)):
        return v == 1
    return v in ("1", "t", "T", "true", "TRUE", "True")

refused = []
if have.get("iptables") is not True:
    refused += ['%s - Docker would write no DNAT and no masquerade, so no published port '
                'answers and no container reaches out (AGENTS.md invariant 11)' % where
                for where, value in settings("iptables") if not go_true(value)]
refused += ['%s - Docker\'s default bridge gets IPv6, past a firewall and a bouncer with '
            'IPv4 rules alone (AGENTS.md §7.2)' % where
            for where, value in settings("ipv6") if go_true(value)]
if have.get("firewall-backend") not in (None, "", "iptables"):
    refused.append('"firewall-backend": %s - Docker\'s rules would leave the iptables-nft '
                   'tables gateway.nft and the firewall step were run beside (AGENTS.md §5)'
                   % json.dumps(have["firewall-backend"]))
nopts = have.get("default-network-opts")
for driver, opts in sorted(nopts.items()) if isinstance(nopts, dict) else []:
    if isinstance(opts, dict) and go_true(opts.get("com.docker.network.enable_ipv6")):
        refused.append('"default-network-opts" - every %s network created without --ipv6 '
                       'gets IPv6, past a firewall and a bouncer with IPv4 rules alone '
                       '(AGENTS.md §7.2)' % driver)
if refused:
    sys.exit("%s holds settings this gateway is not built for; nothing was changed:\n  %s\n"
             "Remove them, then restart Docker, which may already be running with them:\n"
             "  sudo systemctl restart docker\n"
             "and run this again." % (path, "\n  ".join(refused)))

# With ip6tables off dockerd runs no ip6tables at all, so its build is checked
# below only while this leaves it on (daemon/libnetwork/controller_linux.go:44-53,
# drivers/bridge/bridge_linux.go:198; observed). It is read as iptables is above,
# and where its settings disagree Go's map order picks one (config.go:622-633),
# so it is off only when every one says so.
ip6 = settings("ip6tables")
print("off" if have.get("ip6tables") is not True and ip6
      and not any(go_true(v) for _, v in ip6) else "on")

def same(a, b):
    return json.dumps(a, sort_keys=True) == json.dumps(b, sort_keys=True)

changes = [k for k, v in owned.items() if k not in have or not same(have[k], v)]
if not changes:
    sys.exit(0)

# dockerd refuses to start when a setting is both a flag and a key in the file,
# so a restart into that would take Docker down. Refused before anything moves.
argv = re.search(r"argv\[\]=([^;]*)", os.environ.get("DOCKERD_ARGS", ""))
flags = {re.sub(r"=.*", "", a)[2:] for a in (argv.group(1).split() if argv else [])
         if a.startswith("--")}
clash = sorted(flags & {"userland-proxy", "live-restore", "dns", "dns-opt",
                        "log-driver", "log-opt", "ip-forward-no-drop"})
if clash:
    sys.exit("docker.service passes --%s to dockerd, and this gateway sets the same in %s; "
             "dockerd would refuse to start with both. Remove the flag from the unit's "
             "drop-in, then run this again." % (", --".join(clash), path))

merged = dict(have)
merged.update(owned)
with open(out, "w") as f:
    json.dump(merged, f, indent=2)
    f.write("\n")
for k in changes:
    print("  %s: %s -> %s" % (k, json.dumps(have[k]) if k in have else "unset", json.dumps(owned[k])))
DAEMON
)"
{ read -r ip6tables; changed="$(cat)"; } <<<"${report}"
if [[ ! -s "${candidate}" ]]; then
  echo "Docker daemon configuration already correct — not restarting."
else
  echo "Docker daemon configuration: setting this gateway's keys, keeping every other key;"
  printf '%s\n' "${changed}"
  echo "restarting docker."
  install -m 0644 "${candidate}" /etc/docker/daemon.json
  systemctl restart docker
  # live-restore keeps containers running across the restart, with the settings
  # they were created with - resolvers included.
  if [[ -n "$(docker ps -aq --filter name=^gw- 2>/dev/null)" ]]; then
    echo "Existing gw-* containers keep their old settings until recreated:"
    echo "  docker compose up -d --force-recreate"
  fi
fi
rm -f "${candidate}"

# gateway.nft, the firewall step's revert and nftables.service's stop were
# written and run beside Docker's iptables backend through iptables-nft: its
# DNAT and FORWARD rules in its own ip and ip6 tables, behind this host's
# forward chain at filter - 10. The nftables backend moves Docker's rules into
# tables none of that was run beside, and iptables-legacy takes them out of
# nftables altogether, so either is refused rather than left to surprise the
# firewall step. The standby's host-prep.sh asserts the same for IPv4; ip6tables
# is checked too, while daemon.json leaves it on.
#
# An engine that reports no backend is taken as iptables only before 28.2. The
# nftables backend came in 28.2, behind dockerd's DOCKER_FIREWALL_BACKEND, and
# every engine since reports it when asked at API 1.49 or later (moby v28.2.0
# libnetwork/firewall_linux.go:19-21, controller_linux.go:19-21; nothing calls
# nftables.Enable in v28.1.1).
docker info >/dev/null 2>&1 ||
  { echo "The Docker daemon is not answering: systemctl status docker" >&2; exit 1; }
backend="$(docker info --format '{{.FirewallBackend.Driver}}' 2>/dev/null)" || backend=""
engine="$(docker version --format '{{.Server.Version}}' 2>/dev/null)" || engine=""
IFS=. read -r major minor _ <<<"${engine}"
if [[ "${backend}" == iptables ]]; then
  echo "Docker's firewall backend: iptables."
elif [[ -z "${backend}" && "${major}" =~ ^[0-9]+$ && "${minor}" =~ ^[0-9]+$ ]] &&
     (( major < 28 || (major == 28 && minor < 2) )); then
  echo "note: Docker ${engine} does not report its firewall backend; it predates 28.2,"
  echo "      the first with the nftables backend, so iptables is the only one it has."
elif [[ -z "${backend}" ]]; then
  echo "Docker ${engine:-of unknown version} did not report its firewall backend, so it cannot be" >&2
  echo "shown to be iptables. docker info --format '{{.FirewallBackend.Driver}}' says why." >&2
  exit 1
else
  echo "Docker's firewall backend is '${backend}', not the iptables backend gateway.nft" >&2
  echo "and the firewall step were run beside (AGENTS.md §5)." >&2
  if [[ "${backend}" == nftables* ]]; then
    echo "Remove --firewall-backend, or Docker 28's DOCKER_FIREWALL_BACKEND, from" >&2
    echo "docker.service's drop-in." >&2
  fi
  if [[ "${backend}" == *+firewalld ]]; then
    echo "Stop firewalld:" >&2
    echo "  sudo systemctl disable --now firewalld" >&2
  fi
  echo "Restart Docker, then run this again:" >&2
  echo "  sudo systemctl daemon-reload && sudo systemctl restart docker" >&2
  exit 1
fi
legacy=()
for cmd in iptables ip6tables; do
  if [[ "${cmd}" == ip6tables && "${ip6tables}" == off ]]; then
    echo "note: daemon.json turns ip6tables off, so Docker never runs it and its build is not checked."
    continue
  fi
  version="$("${cmd}" -V 2>/dev/null)" || version=""
  if [[ "${version}" == *"(nf_tables)"* ]]; then
    echo "${cmd}: ${version}."
  else
    echo "${cmd} is '${version:-not installed}', not the nf_tables variant." >&2
    legacy+=("${cmd}")
  fi
done
if (( ${#legacy[@]} )); then
  echo "Docker's rules would sit outside nftables, invisible to 'nft list ruleset'. Switch:" >&2
  for cmd in "${legacy[@]}"; do
    echo "  sudo update-alternatives --set ${cmd} /usr/sbin/${cmd}-nft" >&2
  done
  echo "  sudo systemctl restart docker" >&2
  exit 1
fi

for entry in "${NETWORKS[@]}"; do
  IFS='|' read -r name subnet internal bridge <<<"$entry"
  if docker network inspect "$name" >/dev/null 2>&1; then
    # A bridge name is fixed at creation and Docker cannot rename one. A network
    # made before this option was set carries a br-<hash> name that gateway.nft
    # no longer matches, and its containers would lose every forwarded packet -
    # so this refuses rather than leaving a ruleset that looks applied.
    have="$(docker network inspect -f '{{index .Options "com.docker.network.bridge.name"}}' "$name" 2>/dev/null)"
    if [[ "$have" != "$bridge" ]]; then
      echo "Network ${name} is on bridge '${have:-<Docker-generated>}', not '${bridge}'." >&2
      echo "gateway.nft accepts container traffic by interface name, so every" >&2
      echo "container on it would be cut off. Recreate the network:" >&2
      echo "  docker compose down && docker network rm ${name} && sudo ./scripts/host-prep.sh" >&2
      exit 1
    fi
    # IPv6 is as fixed, and a network made under a default-network-opts that
    # enabled it, before --ipv6=false below, has addresses nothing here filters.
    if [[ "$(docker network inspect -f '{{.EnableIPv6}}' "$name" 2>/dev/null)" == true ]]; then
      echo "Network ${name} has IPv6, past a firewall and a bouncer with IPv4 rules" >&2
      echo "alone (AGENTS.md §7.2). Recreate the network:" >&2
      echo "  docker compose down && docker network rm ${name} && sudo ./scripts/host-prep.sh" >&2
      exit 1
    fi
    # So is internal: gw_identity, gw_socket and gw_logs keep their members off
    # any way out, and a gw_dozzle made internal could dial no agent.
    if [[ "$(docker network inspect -f '{{.Internal}}' "$name" 2>/dev/null)" != "$internal" ]]; then
      echo "Network ${name} has internal $(docker network inspect -f '{{.Internal}}' "$name" 2>/dev/null), not ${internal}." >&2
      echo "Recreate the network:" >&2
      echo "  docker compose down && docker network rm ${name} && sudo ./scripts/host-prep.sh" >&2
      exit 1
    fi
  else
    # An explicit --ipv6=false discards a default-network-opts enabling IPv6,
    # whether in daemon.json or in a daemon not restarted since it was removed
    # (moby docker-v29.8.1 daemon/network.go:343-347).
    args=(network create --driver bridge --subnet "$subnet" --ipv6=false
          -o "com.docker.network.bridge.name=${bridge}")
    [[ "$internal" == "true" ]] && args+=(--internal)
    docker "${args[@]}" "$name" >/dev/null
    echo "Created network ${name} on ${bridge}$([[ "$internal" == "true" ]] && echo ", internal")."
  fi
done

for vol in "${VOLUMES[@]}"; do
  if ! docker volume inspect "$vol" >/dev/null 2>&1; then
    docker volume create "$vol" >/dev/null
    echo "Created volume ${vol}."
  fi
done

# AdGuard checks its work directory at every start and warns unless it is 0700
# (v0.107.80 internal/permcheck), but never tightens it on a fresh install.
# stacks/dns.yaml mounts the volume with nocopy so that this survives the
# first start; on a volume made before that, this is the repair.
chmod 0700 "$(volume_path gw_adguard_work)"

# Authentik keeps uploads below /data/media, and its image links that to /media
# (2026.8.5's Dockerfile), outside the volume. stacks/identity.yaml mounts
# gw_authentik_media nocopy so the link is never copied in, which also leaves
# the volume's root to root: it is given to the image's user, 1000, which
# creates /data/media itself. A link an earlier copy left is removed, or
# uploads would still land in the container's own layer.
authentik_media="$(volume_path gw_authentik_media)"
[[ -L "${authentik_media}/media" ]] && rm -f "${authentik_media}/media"
chown 1000:1000 "${authentik_media}"

# The admin dashboard's Security group reads a summary of CrowdSec that
# Homepage serves itself from gw_dashboard_security. Homepage serves only the
# files that directory held when it started, and answers 404 for one written
# later, so a placeholder is there before the stack step starts it, until
# gateway-crowdsec-summary.timer writes the first real summary.
"${ROOT}/scripts/crowdsec-summary.sh" --seed
# The same for the Updates group's summary of the pins, in
# gw_dashboard_updates, until gateway-updates-summary.timer writes it.
"${ROOT}/scripts/updates-summary.sh" --seed

# The pair Dozzle and its agents authenticate each other with
# (scripts/dozzle-pair.sh), from .env's DOZZLE_AGENT_CERT and DOZZLE_AGENT_KEY,
# each the base64 of its DER, written out as PEM where stacks/observability.yaml
# binds it: root's, the key 0600 in a directory 0700, never Dozzle's
# environment, which Traefik and Vector read through container inspect. Each
# file is replaced by a rename, and only when it differs; with no pair in .env
# both go, and Dozzle presents its image's own pair, which no agent accepts.
# The directory is made either way: Dozzle binds it with create_host_path off.
pair_dir=/etc/selfhost-gateway/dozzle-pair
install -d -o root -g root -m 0755 "$(dirname "${pair_dir}")"
install -d -o root -g root -m 0700 "${pair_dir}"
# From the environment load_env exported, which only root can read in /proc,
# never an argument, which every local user can.
python3 -I - "${pair_dir}" <<'PAIR'
import base64, os, sys
folder = sys.argv[1]
cert, key = os.environ.get("DOZZLE_AGENT_CERT", ""), os.environ.get("DOZZLE_AGENT_KEY", "")
modes = {"cert.pem": 0o644, "key.pem": 0o600}
if not (cert and key):
    for name in modes:
        path = os.path.join(folder, name)
        if os.path.lexists(path):
            os.unlink(path)
            print("Removed %s: .env holds no pair." % path)
    sys.exit(0)
def pem(value, kind):
    body = base64.b64encode(base64.b64decode(value, validate=True)).decode()
    lines = "\n".join(body[i:i + 64] for i in range(0, len(body), 64))
    return ("-----BEGIN %s-----\n%s\n-----END %s-----\n" % (kind, lines, kind)).encode()
want = {"cert.pem": pem(cert, "CERTIFICATE"), "key.pem": pem(key, "PRIVATE KEY")}
for name, mode in modes.items():
    path = os.path.join(folder, name)
    try:
        with open(path, "rb") as fh:
            if fh.read() == want[name] and os.lstat(path).st_mode & 0o7777 == mode:
                continue
    except OSError:
        pass
    staged = path + ".writing"
    if os.path.lexists(staged):
        os.unlink(staged)
    with os.fdopen(os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL, mode), "wb") as fh:
        fh.write(want[name])
    os.chmod(staged, mode)
    os.replace(staged, path)
    print("Wrote %s." % path)
PAIR

# The secrets Authentik, its Postgres and Traefik read from files rather than
# from their environment, which container inspect hands to whatever reads the
# Docker socket through a proxy: Traefik's provider, Vector and Dozzle, and so
# Traefik, which faces the internet (docs/architecture-review.md, F11). From
# .env, which stays their source: a directory per consumer, owned by root and
# readable by that container's own group alone, bound whole at /run/secrets,
# since a file bind would pin the inode a rename replaces. Each file is
# rewritten by a rename, and only when it differs. Authentik's image runs as
# 1000, which on Raspberry Pi OS is also the first login account's group, the
# account that holds .env. Rotating one is docs/secrets.md.
secret_root=/etc/selfhost-gateway/secrets
install -d -o root -g root -m 0755 "${secret_root}"
# From the environment load_env exported, which only root can read in /proc,
# never an argument, which every local user can.
python3 -I - "${secret_root}" <<'SECRETS'
import os, sys
root = sys.argv[1]
# directory, its group, and each file in it with the .env key it holds.
layout = [("authentik", 1000, [("secret_key", "AUTHENTIK_SECRET_KEY"), ("pg_pass", "PG_PASS")]),
          ("postgres", 70, [("pg_pass", "PG_PASS")]),
          ("traefik", 0, [("cf_dns_api_token", "CF_DNS_API_TOKEN")])]
for folder, gid, files in layout:
    path = os.path.join(root, folder)
    os.makedirs(path, exist_ok=True)
    os.chown(path, 0, gid)
    os.chmod(path, 0o750 if gid else 0o700)
    for name, key in files:
        value = os.environ.get(key, "")
        if not value:
            sys.exit("%s is empty in .env, so %s/%s cannot be written" % (key, path, name))
        want, target, mode = value.encode(), os.path.join(path, name), 0o440 if gid else 0o400
        try:
            st = os.lstat(target)
            with open(target, "rb") as fh:
                if fh.read() == want and st.st_mode & 0o7777 == mode and (st.st_uid, st.st_gid) == (0, gid):
                    continue
        except OSError:
            pass
        staged = target + ".writing"
        if os.path.lexists(staged):
            os.unlink(staged)
        with os.fdopen(os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o400), "wb") as fh:
            fh.write(want)
        os.chown(staged, 0, gid)
        os.chmod(staged, mode)
        os.replace(staged, target)
        print("Wrote %s." % target)
SECRETS

# CrowdSec bind-mounts its rendered whitelist as a single file, so the file has
# to exist before anything creates that container — 'docker compose create'
# would otherwise have Docker invent a directory in its place, and config-render
# only runs at start. It is re-rendered on every 'up' regardless.
#
# Rendered aside and installed only where it differs. The stack step takes a
# reader started after its files were last written to have read them, so an
# identical file rewritten here, on every reload, had it recreate CrowdSec at
# the first reload after each reboot or restart, for nothing.
mkdir -p "${ROOT}/config/rendered/crowdsec"
whitelist="$(mktemp -d "${ROOT}/config/rendered/.crowdsec.XXXXXX")"
trap 'rm -rf "${whitelist}"' EXIT
# Explicit, not left to set -e: the prune below would take the live whitelist
# with it if a failed render ever carried on.
render_trees "${ROOT}" "${whitelist}" crowdsec >/dev/null || exit 1
# What render.sh would have pruned first: a file with no template behind it.
for existing in "${ROOT}/config/rendered/crowdsec"/*; do
  if [[ -f "${existing}" && "${existing}" != *.rendering && ! -e "${whitelist}/crowdsec/${existing##*/}" ]]; then
    rm -f "${existing}"
  fi
done
for staged in "${whitelist}"/crowdsec/*; do
  [[ -f "${staged}" ]] || continue
  dest="${ROOT}/config/rendered/crowdsec/${staged##*/}"
  if ! cmp -s "${staged}" "${dest}" || [[ "$(stat -c %a "${staged}")" != "$(stat -c %a "${dest}")" ]]; then
    mv -f "${staged}" "${dest}"
  fi
done
rm -rf "${whitelist}"

# ip_nonlocal_bind is load-bearing with failover on: AdGuard publishes on
# DNS_VIP, which the standby holds whenever this Pi is not MASTER, and Docker
# binds every published address. Without it that bind fails and the container -
# PI_LAN_IP:53 included - does not start. Set with failover off too, so turning
# it on is not a trap. The cost is that a mistyped address in a publish no
# longer fails loudly; make smoke checks PI_LAN_IP is really on LAN_IF for that.
#
# IPv6 is off end to end (AGENTS.md §5), and gateway.nft's rules were written
# for IPv4 though its table sees both, so the Pi routes none. Nothing here
# needs it: wg-easy runs with DISABLE_IPV6, and Docker turns it on only for a
# network with IPv6 (bridge_linux.go, moby docker-v29.8.1). Setting all sets
# default too (addrconf_fixup_forwarding, Linux 6.12).
cat >/etc/sysctl.d/99-gateway.conf <<'SYSCTL'
net.ipv4.ip_forward=1
net.ipv6.conf.all.forwarding=0
net.ipv4.conf.all.src_valid_mark=1
net.ipv4.ip_nonlocal_bind=1
net.core.rmem_max=2500000
net.core.wmem_max=4194304
SYSCTL
sysctl --system >/dev/null

# Where systemd-resolved runs, its stub is switched off so that this host
# resolves through the file below and nothing else. Debian has shipped it as a
# package of its own since bookworm and Raspberry Pi OS does not install it, so
# there it is skipped, and a drop-in left by an earlier run is removed rather
# than kept as configuration for a service that does not exist.
RESOLVED_DROPIN=/etc/systemd/resolved.conf.d/99-gateway.conf
if [[ "$(systemctl show -p LoadState --value systemd-resolved.service 2>/dev/null)" == loaded ]]; then
  mkdir -p "$(dirname "${RESOLVED_DROPIN}")"
  printf '[Resolve]\nDNSStubListener=no\n' >"${RESOLVED_DROPIN}"
  systemctl try-restart systemd-resolved ||
    echo "WARNING: systemd-resolved did not restart; /etc/resolv.conf is written below regardless" >&2
else
  rm -f "${RESOLVED_DROPIN}"
fi

# NetworkManager, Raspberry Pi OS's default, rewrites /etc/resolv.conf on every
# lease or link event unless told the file is not its own.
if [[ -d /etc/NetworkManager ]]; then
  mkdir -p /etc/NetworkManager/conf.d
  printf '[main]\ndns=none\n' >/etc/NetworkManager/conf.d/90-gateway-dns.conf
  systemctl reload NetworkManager 2>/dev/null || true
fi

# The Pi resolves through its own AdGuard, then, when failover is configured,
# the standby's, which holds the same rewrite, so an AdGuard restart here costs
# one second rather than every internal name. The public line is the last
# resort and it is load-bearing, not optional: before the stack exists the Pi
# cannot pull the images that would answer it, and after a long power cut a
# stale clock fails DNSSEC on every resolver here, so only this line lets
# anything resolve until NTP (by address, below) catches up. 'timeout:1' keeps
# it out of normal operation, where it would resolve internal names to public
# addresses. It is this host's list only: containers never see it or its
# options, since daemon.json above gives them their own.
rm -f /etc/resolv.conf
{
  echo "nameserver ${PI_LAN_IP}"
  if [[ -n "${STANDBY_LAN_IP:-}" ]]; then
    echo "nameserver ${STANDBY_LAN_IP}"
  fi
  echo "nameserver 1.1.1.1"
  echo "options edns0 trust-ad timeout:1 attempts:1"
} >/etc/resolv.conf

# NTP by address, so the clock recovers without DNS: Unbound validates DNSSEC,
# and after a long power-off its signatures fail against the stale clock until
# NTP has run. time.cloudflare.com and time.google.com, resolved 2026-09-26.
mkdir -p /etc/systemd/timesyncd.conf.d
cat >/etc/systemd/timesyncd.conf.d/60-gateway.conf <<'NTP'
[Time]
FallbackNTP=162.159.200.1 162.159.200.123 216.239.35.0 216.239.35.4
NTP
systemctl restart systemd-timesyncd 2>/dev/null || true

modprobe wireguard || true
echo wireguard >/etc/modules-load.d/wireguard.conf

# --- the operating system ----------------------------------------------------
# Security updates applied unattended, and SSH by key alone once an account
# that can sudo holds one: the estate's tools/host-baseline.sh, which every
# host runs. A checkout without tools/ beside this directory says so.
baseline="$(cd "${ROOT}/.." && pwd)/tools/host-baseline.sh"
if [[ -x "${baseline}" ]]; then
  "${baseline}" "${ROOT}"
else
  echo "note: tools/ is not checked out beside this directory, so the host's baseline is not"
  echo "      applied: git -C ${ROOT}/.. sparse-checkout add tools, then this step again."
fi

echo "Host preparation complete."
