#!/usr/bin/env bash
# Proves the running stack works and does not leak, from the VM itself.
#
# Each "must not reach" probe is paired with a "must reach" control run the
# same way: a probe container that could reach nothing at all would otherwise
# pass every negative test and prove nothing. A check that could not run says
# so and counts as a failure, never as a pass. One line is neither: with
# BACKUP_OFFBOX_REMOTE empty, a note says that every archive is on the
# Proxmox host's HDD, which is the owner's decision to make, not a fault.
#
# What it cannot see from here: that a LAN host other than the Pi is refused
# at the published ports. The VM is the destination, and its own connections
# never cross the forward chain. docs/04-security.md has that check, to run
# from a LAN client.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"
cd "${ROOT}" || exit 1

fail=0
pass() { printf 'OK    %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n' "$1"; fail=1; }
note() { printf 'note  %s\n' "$1"; }

PROBE=docker.io/library/alpine:3.24.4
# Cloudflare's trace echoes the caller's address as "ip=...". Reached by
# address, so no resolver is involved in the answer. Overridable only to test
# this script against a stand-in internet.
TRACE="${SMOKE_TRACE_URL:-https://1.1.1.1/cdn-cgi/trace}"
probe() { docker run --rm --network "$1" "${PROBE}" sh -c "$2" >/dev/null 2>&1; }
probe_out() { docker run --rm --network "$1" "${PROBE}" sh -c "$2" 2>/dev/null; }
# A probe that must fail prints its command's status from inside the container,
# so a container that never started (a missing network, say) is not read as a
# block.
no_egress() {
  local rc
  rc="$(docker run --rm --network "$1" "${PROBE}" sh -c "wget -q -T 8 -O /dev/null ${TRACE} >/dev/null 2>&1; echo \$?" 2>/dev/null | tail -n 1)"
  case "${rc}" in
    0) bad "$2" ;;
    [1-9]*) pass "$3" ;;
    *) bad "no probe ran on $1, so whether it has egress is unverified" ;;
  esac
}
trace_ip() { sed -n 's/^ip=//p'; }
# A connection from the VM itself: 0 when it opened, 124 when it timed out.
host_connect() { timeout 6 bash -c 'exec 3<>"/dev/tcp/$1/$2"' _ "$1" "$2" 2>/dev/null; echo $?; }

# --- containers -------------------------------------------------------------
mapfile -t services < <(docker compose config --services 2>/dev/null)
if (( ${#services[@]} == 0 )); then
  bad "docker compose config lists no services - the checks below did not run"
  exit 1
fi
for svc in "${services[@]}"; do
  [[ "${svc}" == "config-render" ]] && continue
  state="$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "media-${svc}" 2>/dev/null)"
  # Docker restarts a container that ran ten seconds or more at once
  # (restartmanager.go at docker-v29.8.1), so a crash loop that slow reads as
  # running, and mostly as healthy: Decluttarr waits thirty seconds before it
  # exits. RestartCount counts Docker's own restarts; any other start, by hand,
  # by Compose or at boot, sets it back to 0.
  read -r restarts started < <(docker inspect -f '{{.RestartCount}} {{.State.StartedAt}}' "media-${svc}" 2>/dev/null)
  if [[ "${state}" == running* ]] && (( ${restarts:-0} > 0 )) \
     && (( $(date +%s) - $(date -d "${started}" +%s) < 300 )); then
    bad "media-${svc} exited and was restarted within five minutes (restart count ${restarts}) - docker compose logs ${svc}"
    continue
  fi
  case "${state}" in
    "running healthy") pass "media-${svc} is running and healthy" ;;
    "running none") pass "media-${svc} is running (no healthcheck)" ;;
    "running starting") bad "media-${svc} is running but not yet healthy - run this again once it has settled" ;;
    "") bad "media-${svc} does not exist - docker compose up -d" ;;
    *) bad "media-${svc} is ${state}" ;;
  esac
done
if profile_on unpack || profile_on declutter || profile_on janitorr; then
  render_state="$(docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' media-config-render 2>/dev/null)"
  [[ "${render_state}" == "exited 0" ]] && pass "config-render completed" || bad "config-render is '${render_state:-absent}': docker compose logs config-render"
fi

# --- the namespace ------------------------------------------------------------
gluetun_pid="$(docker inspect -f '{{.State.Pid}}' media-gluetun 2>/dev/null)"
if [[ -n "${gluetun_pid}" && "${gluetun_pid}" != "0" ]]; then
  want="$(readlink "/proc/${gluetun_pid}/ns/net")"
  while IFS=$'\t' read -r name mode pid svc; do
    if [[ "${mode}" != container:* ]]; then
      [[ " ${MEDIA_TUNNELLED[*]} " == *" ${svc} "* ]] \
        && bad "${name} is not in gluetun's namespace, so what it fetches leaves outside the tunnel - its stack must give it network_mode: service:gluetun"
      continue
    fi
    [[ -n "${pid}" && "${pid}" != "0" ]] || continue
    [[ "$(readlink "/proc/${pid}/ns/net")" == "${want}" ]] \
      && pass "${name} shares gluetun's namespace" \
      || bad "${name} is in a stale namespace - scripts/heal.sh repairs it"
  done < <(docker ps -q --filter label=com.docker.compose.project=media |
           xargs -r docker inspect -f '{{.Name}}{{"\t"}}{{.HostConfig.NetworkMode}}{{"\t"}}{{.State.Pid}}{{"\t"}}{{index .Config.Labels "com.docker.compose.service"}}' |
           sed 's|^/||')

  for chain in INPUT OUTPUT FORWARD; do
    policy="$(docker exec media-gluetun iptables -S "${chain}" 2>/dev/null | head -n1)"
    [[ "${policy}" == "-P ${chain} DROP" ]] \
      && pass "gluetun's ${chain} policy is DROP - the first kill switch is armed" \
      || bad "gluetun's ${chain} policy is '${policy:-unreadable}', not DROP"
  done

  resolver="$(docker exec media-sonarr sh -c 'grep -m1 ^nameserver /etc/resolv.conf' 2>/dev/null)"
  [[ "${resolver}" == "nameserver 127.0.0.1" ]] \
    && pass "the namespace resolves through gluetun (127.0.0.1), inside the tunnel" \
    || bad "the namespace's resolver is '${resolver:-unreadable}', not gluetun's 127.0.0.1"
else
  bad "media-gluetun is not running - the namespace checks did not run"
fi

# --- the tunnel's key ---------------------------------------------------------
# Root's file, as host-prep.sh writes it, read by the gluetun running now, and
# in no container's environment, which inspect hands to whoever reads Docker,
# the gateway's Dozzle through the agent among them.
key_file=/etc/selfhost-media/wireguard_private_key
key_state="$(stat -c '%U %a' "${key_file}" 2>/dev/null)"
if [[ "${key_state}" != "root 600" ]]; then
  bad "gluetun's key in ${key_file} is not root's, 0600 (${key_state:-missing}): sudo make reload, whose host step writes it"
else
  # .env's key from the environment load_env exported, never an argument.
  # gluetun's image declares WIREGUARD_PRIVATE_KEY empty (its Dockerfile at
  # v3.41.3), so inspect always lists the name: a value is what travels.
  key_seen="$(docker ps -aq --filter label=com.docker.compose.project=media | xargs -r docker inspect |
    python3 -I -c '
import json, os, sys
key = os.environ.get("WIREGUARD_PRIVATE_KEY", "").strip()
print("same" if key and open(sys.argv[1]).read() == key + "\n" else "differ")
data = sys.stdin.read()
print(", ".join("%s as %s" % (c["Name"].lstrip("/"), name)
                for c in (json.loads(data) if data.strip() else [])
                for name, _, value in (pair.partition("=") for pair in c["Config"]["Env"] or [])
                if (name == "WIREGUARD_PRIVATE_KEY" and value.strip()) or (key and value.strip() == key)))
' "${key_file}")"
  key_started="$(docker inspect -f '{{.State.StartedAt}}' media-gluetun 2>/dev/null)"
  if [[ "$(head -n1 <<<"${key_seen}")" != same ]]; then
    bad "${key_file} is not .env's WIREGUARD_PRIVATE_KEY: sudo make reload writes it, and recreates gluetun on it"
  elif [[ -n "$(sed -n 2p <<<"${key_seen}")" ]]; then
    bad "the tunnel's key is in a container's environment, which inspect hands to whoever reads Docker: $(sed -n 2p <<<"${key_seen}")"
  elif [[ -n "${key_started}" ]] && (( $(date -d "${key_started}" +%s) < $(stat -c %Y "${key_file}") )); then
    bad "media-gluetun started before its key last changed, so it holds the old one: sudo make reload recreates it"
  else
    pass "gluetun reads .env's key from ${key_file}, root's and 0600, and no container's environment carries it"
  fi
fi

# --- egress, bridge by bridge -------------------------------------------------
direct_ip="$(probe_out media_direct "wget -q -T 10 -O - ${TRACE}" | trace_ip)"
tunnel_ip="$(docker exec media-sonarr curl -fsS -m 15 "${TRACE}" 2>/dev/null | trace_ip)"
if [[ -z "${direct_ip}" ]]; then
  bad "a probe on media_direct could not reach ${TRACE}, so every egress test below lacks its control"
else
  pass "media_direct reaches the internet (${direct_ip}) - the probes' control"
  if [[ -z "${tunnel_ip}" ]]; then
    bad "Sonarr cannot reach ${TRACE}: the tunnel is down or does not carry it - docker compose logs gluetun"
  elif [[ "${tunnel_ip}" == "${direct_ip}" ]]; then
    bad "Sonarr's egress address is the home address ${direct_ip}: the namespace is leaking"
  else
    pass "the namespace egresses as ${tunnel_ip}, not the home address"
  fi
  no_egress media_vpn "a container on media_vpn beside gluetun reached the internet: the second kill switch is off" \
    "media_vpn carries the tunnel and nothing else - the second kill switch holds"
  no_egress media_ingress "media_ingress reached the internet" "media_ingress has no egress"
  no_egress media_apps "media_apps reached the internet" "media_apps has no egress"
  no_egress media_db "media_db reached the internet" "media_db has no egress"
fi
if probe media_direct "nslookup one.one.one.one"; then
  pass "media_direct resolves through DNS_SERVERS"
  probe media_direct "nc -z -w 5 ${PI_LAN_IP} 80" \
    && bad "media_direct opened a connection to ${PI_LAN_IP}:80 - direct egress reaches the LAN" \
    || pass "media_direct cannot open connections into the LAN"
else
  bad "media_direct cannot resolve through ${DNS_SERVERS} - the LAN check has no control"
fi

# --- published ports, from inside -------------------------------------------------
# A container that opens a port published at VM_MEDIA_HOST is DNAT'd like the
# Pi's connection, and Docker accepts it from any bridge: table inet media
# drops it, or the container reaches the app round the gateway's forward
# authentication. Each port is first opened from the VM itself, which never
# crosses the forward chain, so one with nothing behind it is not counted as
# refused. Every network with a way off its bridge is probed, and docker0,
# where a plain docker run lands; an internal one has no route to the VM's
# address at all.
mapfile -t published < <(docker ps --filter label=com.docker.compose.project=media --format '{{.Ports}}' |
                         grep -oE "${VM_MEDIA_HOST//./\\.}:[0-9]+->" | sed -E 's/.*:([0-9]+)->$/\1/' | sort -un)
answering=()
for port in "${published[@]}"; do
  [[ "$(host_connect "${VM_MEDIA_HOST}" "${port}")" == 0 ]] && answering+=("${port}")
done
if (( ${#answering[@]} == 0 )); then
  bad "no port published at ${VM_MEDIA_HOST} answered this VM, so whether a container reaches one is unverified"
else
  for entry in "${MEDIA_NETWORKS[@]}" "bridge||||docker0"; do
    IFS='|' read -r net _ _ internal _ <<<"${entry}"
    [[ "${internal}" == true ]] && continue
    # Every port at once, and a last line that says the probe ran.
    reached="$(probe_out "${net}" "for p in ${answering[*]}; do (nc -z -w 3 ${VM_MEDIA_HOST} \$p && echo \$p) & done; wait; echo ran")"
    if [[ "${reached}" != *ran ]]; then
      bad "no probe ran on ${net}, so whether a container there reaches a published port is unverified"
    elif [[ "${reached}" != ran ]]; then
      bad "a container on ${net} opened $(grep -v '^ran$' <<<"${reached}" | sort -n | paste -sd ' ' -) at ${VM_MEDIA_HOST}, reaching the app behind each round the gateway's forward authentication - the firewall's ct status dnat drop is not in force"
    else
      pass "a container on ${net} opens none of the ${#answering[@]} ports published at ${VM_MEDIA_HOST}"
    fi
  done
fi

# --- the control server and the service names ---------------------------------
if probe media_apps "wget -q -T 5 -O /dev/null http://sonarr:8989/ping"; then
  pass "media_apps reaches Sonarr in the namespace by name"
  probe media_apps "wget -q -T 5 -O /dev/null http://gluetun:8000/v1/version" \
    && bad "gluetun's control server answers on media_apps" \
    || pass "gluetun's control server is loopback only"
  if profile_on flaresolverr; then
    probe media_apps "nc -z -w 5 flaresolverr 8191" \
      && bad "FlareSolverr answers on media_apps - post-rules.txt does not refuse it, or gluetun did not apply the file" \
      || pass "FlareSolverr is loopback only"
  fi
  if profile_on iptv; then
    # Every server post-rules.txt refuses for it: each listens on every
    # interface of the namespace (docker/uwsgi.ini at Dispatcharr v0.33.0).
    for server in Postgres:5432 uWSGI:5656 Redis:6379 Daphne:8001; do
      probe media_apps "nc -z -w 5 dispatcharr ${server#*:}" \
        && bad "Dispatcharr's ${server%:*} answers on media_apps (${server#*:}) - post-rules.txt does not refuse it, or gluetun did not apply the file" \
        || pass "Dispatcharr's ${server%:*} is loopback only"
    done
  fi
else
  bad "media_apps cannot reach http://sonarr:8989 - the alias or the namespace is broken"
fi

# --- authentication -------------------------------------------------------------
# Each key reaches curl on stdin, as a header file (-H @-): an argument is in a
# /proc cmdline every local account can read, and curl leaves -H there
# (tool_getparam.c at curl-8_14_1 clears only ARG_CLEAR options).
check_arr() {
  local name="$1" port="$2" key="$3" version="$4"
  local url="http://${VM_MEDIA_HOST}:${port}/api/${version}/system/status"
  local anon keyed
  anon="$(curl -s -o /dev/null -w '%{http_code}' -m 10 "${url}")"
  keyed="$(curl -s -o /dev/null -w '%{http_code}' -m 10 -H @- "${url}" <<<"X-Api-Key: ${key}")"
  if [[ "${anon}" == "401" && "${keyed}" == "200" ]]; then
    pass "${name} refuses anonymous API calls and takes the key from .env"
  else
    bad "${name}: anonymous ${anon}, with the .env key ${keyed} (want 401 and 200)"
  fi
}
check_arr Sonarr 8989 "${SONARR_API_KEY}" v3
check_arr Radarr 7878 "${RADARR_API_KEY}" v3
check_arr Prowlarr 9696 "${PROWLARR_API_KEY}" v1
profile_on music && check_arr Lidarr 8686 "${LIDARR_API_KEY}" v1
profile_on books && check_arr Bookshelf 8787 "${BOOKSHELF_API_KEY}" v1

# Bazarr's API takes nothing but its key, yet Bazarr ships with no login, and
# with none it writes the key into the page it serves anyone; with Forms or
# Basic authentication, only into a signed-in session's (bazarr/app/ui.py at
# v1.6.2, catch_all). The key from .env is looked for as well as the name
# Bazarr gives it, in case either changes.
if profile_on subtitles; then
  bazarr_page="$(curl -s -m 10 -w '\n%{http_code}' "http://${VM_MEDIA_HOST}:6767/")"
  case "${bazarr_page##*$'\n'}" in
    401) pass "Bazarr asks for a login, and keeps its API key from anyone without one" ;;
    200)
      if [[ "${bazarr_page}" != *"window.Bazarr"* ]]; then
        bad "Bazarr's page at / is not one this check can read for its API key (no window.Bazarr)"
      elif [[ "${bazarr_page}" == *'"apiKey"'* || ( -n "${BAZARR_API_KEY:-}" && "${bazarr_page}" == *"${BAZARR_API_KEY}"* ) ]]; then
        bad "Bazarr has no login, so it hands its API key to anyone who opens it - in Settings, General, Security, set Authentication to Form"
      else
        pass "Bazarr asks for a login, and keeps its API key from anyone without one"
      fi ;;
    *) bad "Bazarr answered ${bazarr_page##*$'\n'} at / (want 200 or 401)" ;;
  esac
  # Its announcements come from GitHub, not jsDelivr (images/bazarr).
  bazarr_ann=/app/bazarr/bin/bazarr/app/announcements.py
  if ! docker exec media-bazarr test -s "${bazarr_ann}" 2>/dev/null; then
    bad "Bazarr has no ${bazarr_ann} to read: is it running?"
  elif docker exec media-bazarr grep -q 'cdn\.jsdelivr\.net' "${bazarr_ann}"; then
    bad "Bazarr asks jsDelivr for its announcements - it runs an image not built from images/bazarr: make build, then make up"
  else
    pass "Bazarr asks GitHub, not jsDelivr, for its announcements"
  fi
fi

# FlareSolverr's browser is Debian's, no older than the floor, and checks
# certificates (images/flaresolverr).
if profile_on flaresolverr; then
  chromium_floor="$(sed -n 's/^ARG CHROMIUM_FLOOR=//p' images/flaresolverr/Dockerfile)"
  chromium_have="$(docker exec media-flaresolverr dpkg-query -W -f='${Version}' chromium 2>/dev/null)"
  if [[ -z "${chromium_have}" ]]; then
    bad "FlareSolverr has no chromium package to read: is it running?"
  elif ! dpkg --compare-versions "${chromium_have}" ge "${chromium_floor}"; then
    bad "FlareSolverr runs Chromium ${chromium_have}, older than ${chromium_floor} - it runs an image not built from images/flaresolverr: make build, then make up"
  elif docker exec media-flaresolverr grep -qE 'ignore-(certificate|ssl)-errors' /app/utils.py; then
    bad "FlareSolverr's browser ignores certificate errors - it runs an image not built from images/flaresolverr: make build, then make up"
  else
    pass "FlareSolverr runs Chromium ${chromium_have}, no older than images/flaresolverr's floor, and its browser checks certificates"
  fi
fi

qbt="http://${VM_MEDIA_HOST}:8080/api/v2/app/preferences"
qbt_anon="$(curl -s -o /dev/null -w '%{http_code}' -m 10 "${qbt}")"
qbt_prefs="$(curl -fsS -m 10 -H @- "${qbt}" <<<"Authorization: Bearer ${QBITTORRENT_API_KEY}" 2>/dev/null)"
if [[ "${qbt_anon}" == "403" && -n "${qbt_prefs}" ]]; then
  pass "qBittorrent refuses anonymous API calls and takes the key from .env"
  iface="$(printf '%s' "${qbt_prefs}" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("current_network_interface",""))')"
  [[ "${iface}" == "wg0" ]] \
    && pass "qBittorrent is bound to wg0" \
    || bad "qBittorrent is bound to '${iface}', not wg0 - scripts/seed.sh seeds it"
  # The refusal above is seen from media-vpn's gateway, where Docker
  # masquerades the VM's own connections (iptabler/network.go at
  # docker-v29.8.1, MASQ LOCAL HOST), an address neither of qBittorrent's
  # bypasses names. What they let in is the namespace's loopback, or the Pi.
  bypass="$(printf '%s' "${qbt_prefs}" | python3 -c 'import json,sys; p=json.load(sys.stdin); print(" ".join(k for k in ("bypass_local_auth", "bypass_auth_subnet_whitelist_enabled") if p.get(k) is not False))' 2>/dev/null || echo "unreadable preferences")"
  [[ -z "${bypass}" ]] \
    && pass "qBittorrent asks every address to log in, localhost and the LAN included" \
    || bad "qBittorrent lets some addresses in without a login (${bypass}) - stop it and run sudo ./scripts/seed.sh --converge"
  if seeding_out="$("${ROOT}/scripts/qbittorrent-seeding.sh" --check 2>&1)"; then
    while IFS= read -r line; do pass "${line#OK    }"; done < <(grep '^OK' <<<"${seeding_out}")
    printf '%s\n' "${seeding_out}" | grep '^note' | sed 's/^/      /'
  else
    bad "qBittorrent's seeding fails its check:"
    printf '%s\n' "${seeding_out}" | sed 's/^/      /'
  fi
else
  bad "qBittorrent: anonymous ${qbt_anon}, and the .env API key was $([[ -n "${qbt_prefs}" ]] || echo "not ")accepted"
fi

if profile_on tdarr; then
  tdarr_url="http://${VM_MEDIA_HOST}:8265/api/v2/cruddb"
  tdarr_body='{"data":{"collection":"NodeJSONDB","mode":"getAll"}}'
  tdarr_anon="$(curl -s -o /dev/null -w '%{http_code}' -m 10 -H 'Content-Type: application/json' -d "${tdarr_body}" "${tdarr_url}")"
  tdarr_keyed="$(curl -s -o /dev/null -w '%{http_code}' -m 10 -H 'Content-Type: application/json' -H @- -d "${tdarr_body}" \
                   "${tdarr_url}" <<<"x-api-key: ${TDARR_API_KEY}")"
  if [[ "${tdarr_anon}" == "401" && "${tdarr_keyed}" == "200" ]]; then
    pass "Tdarr refuses anonymous API calls and takes the key from .env"
  else
    bad "Tdarr: anonymous ${tdarr_anon}, with the .env key ${tdarr_keyed} (want 401 and 200)"
  fi
  # Monaco, the editor its plugin and flow pages open, comes from Tdarr
  # itself, not jsDelivr (images/tdarr): its page asks for /monaco/vs, whose
  # loader answers as JavaScript, as the gateway's nosniff requires.
  tdarr_ui="http://${VM_MEDIA_HOST}:8265"
  tdarr_js="$(curl -s -m 10 "${tdarr_ui}/" | grep -oE 'static/js/main\.[0-9a-f]+\.js' | head -1)"
  tdarr_loader="$(curl -s -o /dev/null -w '%{http_code} %{content_type}' -m 10 "${tdarr_ui}/monaco/vs/loader.js")"
  if [[ -z "${tdarr_js}" ]]; then
    bad "Tdarr's page at / names no static/js/main script for this check to read"
  elif curl -s -m 30 "${tdarr_ui}/${tdarr_js}" | grep -q 'cdn\.jsdelivr\.net'; then
    bad "Tdarr's page asks jsDelivr for Monaco - it runs an image not built from images/tdarr: make build, then make up"
  elif [[ "${tdarr_loader}" != "200 "*javascript* ]]; then
    bad "Tdarr answers Monaco's loader with ${tdarr_loader:-nothing}, not 200 and JavaScript"
  else
    pass "Tdarr serves Monaco itself, and its page names no jsDelivr"
  fi
fi

# qui's setup page makes its one account for whoever opens it first
# (internal/api/handlers/auth.go at v1.37.0); qui-account.sh makes it first.
if profile_on qui; then
  qui_setup="$(curl -s -m 10 "http://${VM_MEDIA_HOST}:7476/api/auth/check-setup")" || qui_setup=""
  case "${qui_setup}" in
    *'"setupRequired":false'*) pass "qui has its account, so its setup page makes no other" ;;
    *'"setupRequired":true'*) bad "qui serves its setup page, which makes the account for whoever opens it first: ./scripts/qui-account.sh makes QUI_USER's" ;;
    *) bad "qui did not answer /api/auth/check-setup at ${VM_MEDIA_HOST}:7476: ${qui_setup:-no answer}" ;;
  esac
  # Its session secret: root's file, its group's to read, as host-prep.sh
  # writes it from .env, read by the qui running now, and in no container's
  # environment, which inspect hands to whoever reads Docker.
  qui_file=/etc/selfhost-media/qui_session_secret
  qui_state="$(stat -c '%U %g %a' "${qui_file}" 2>/dev/null)"
  if [[ "${qui_state}" != "root ${PGID} 440" ]]; then
    bad "qui's session secret in ${qui_file} is not root's, group ${PGID}, 0440 (${qui_state:-missing}): sudo make reload, whose host step writes it"
  else
    # .env's secret from the environment load_env exported, never an argument.
    qui_seen="$(docker ps -aq --filter label=com.docker.compose.project=media | xargs -r docker inspect |
      python3 -I -c '
import json, os, sys
secret = os.environ.get("QUI_SESSION_SECRET", "").strip()
print("same" if secret and open(sys.argv[1]).read() == secret + "\n" else "differ")
data = sys.stdin.read()
print(", ".join("%s as %s" % (c["Name"].lstrip("/"), name)
                for c in (json.loads(data) if data.strip() else [])
                for name, _, value in (pair.partition("=") for pair in c["Config"]["Env"] or [])
                if secret and value.strip() == secret))
' "${qui_file}")"
    qui_started="$(docker inspect -f '{{.State.StartedAt}}' media-qui 2>/dev/null)"
    if [[ "$(head -n1 <<<"${qui_seen}")" != same ]]; then
      bad "${qui_file} is not .env's QUI_SESSION_SECRET: sudo make reload writes it, and recreates qui on it"
    elif [[ -n "$(sed -n 2p <<<"${qui_seen}")" ]]; then
      bad "qui's session secret is in a container's environment, which inspect hands to whoever reads Docker: $(sed -n 2p <<<"${qui_seen}")"
    elif [[ -n "${qui_started}" ]] && (( $(date -d "${qui_started}" +%s) < $(stat -c %Y "${qui_file}") )); then
      bad "media-qui started before its session secret last changed, so it holds the old one: sudo make reload recreates it"
    else
      pass "qui reads .env's session secret from ${qui_file}, root's and its group's to read, and no container's environment carries it"
    fi
  fi
fi

jf="$(curl -s -o /dev/null -w '%{http_code}' -m 10 "http://${VM_MEDIA_HOST}:8096/health")"
[[ "${jf}" == "200" ]] && pass "Jellyfin answers /health" || bad "Jellyfin /health answered ${jf}"

if plugins_out="$("${ROOT}/scripts/jellyfin-plugins.sh" --check 2>&1)"; then
  pass "Jellyfin's pinned plugins match .env, and no other is in its plugins directory: Intro Skipper $([[ "${JELLYFIN_INTRO_SKIPPER:-true}" == true ]] && echo installed || echo absent)"
  printf '%s\n' "${plugins_out}" | grep '^skip' | sed 's/^/      /'
else
  bad "Jellyfin's pinned plugins fail their check:"
  printf '%s\n' "${plugins_out}" | sed 's/^/      /'
fi

if [[ -n "${JELLYFIN_SSO_CLIENT_SECRET:-}" ]]; then
  if sso_out="$("${ROOT}/scripts/jellyfin-sso.sh" --check 2>&1)"; then
    pass "Jellyfin signs in through Authentik: the pinned plugin, the provider, its accounts, the button, Quick Connect and discovery"
  else
    bad "Jellyfin's single sign-on fails its check:"
    printf '%s\n' "${sso_out}" | grep -v '^OK' | sed 's/^/      /'
  fi
fi

if profile_on homarr; then
  if dash_out="$("${ROOT}/scripts/homarr.sh" --check 2>&1)"; then
    pass "Homarr is as config/static/homarr/dashboard.yaml declares it, signs in through Authentik alone and reaches its discovery document"
    printf '%s\n' "${dash_out}" | grep '^skip' | sed 's/^/      /' || true
  else
    bad "Homarr fails its check:"
    printf '%s\n' "${dash_out}" | grep -v '^OK' | sed 's/^/      /'
  fi
  # The boards' icons come from Homarr itself, not jsDelivr (images/homarr):
  # its sign-in page names no jsDelivr, and every icon the declaration names
  # answers from its own origin.
  hm="http://${VM_MEDIA_HOST}:7575"
  mapfile -t icons < <(grep -oE '/icons/dashboard-icons/[a-z]+/[a-z0-9._-]+' config/static/homarr/dashboard.yaml | sort -u)
  unserved=()
  for icon in "${icons[@]}"; do
    [[ "$(curl -s -o /dev/null -w '%{http_code}' -m 10 "${hm}${icon}")" == 200 ]] || unserved+=("${icon}")
  done
  login="$(curl -s -m 20 "${hm}/auth/login")"
  if (( ${#icons[@]} == 0 || ${#unserved[@]} )); then
    bad "Homarr does not serve ${unserved[*]:-the icons config/static/homarr/dashboard.yaml names} - it runs an image not built from images/homarr: make build, then make up"
  elif [[ -z "${login}" ]] || grep -q 'cdn\.jsdelivr\.net' <<<"${login}"; then
    bad "Homarr's sign-in page ${login:+names jsDelivr}${login:-did not answer} - it runs an image not built from images/homarr: make build, then make up"
  else
    pass "Homarr serves the boards' ${#icons[@]} icons itself, and its sign-in page names no jsDelivr"
  fi
  # Each negative probe's control: the same probe reaches Homarr by name on
  # the same network.
  if probe media_ingress "wget -q -T 5 -O /dev/null http://homarr:7575/api/health/live"; then
    probe media_ingress "nc -z -w 5 ${PI_LAN_IP} 443" \
      && bad "a container on media_ingress opened ${PI_LAN_IP}:443: the exception for Homarr is wider than its address" \
      || pass "media_ingress reaches the Pi's 443 from Homarr's address alone"
  else
    bad "a probe on media_ingress cannot reach Homarr, so the Pi's 443 check has no control"
  fi
  if probe media_apps "wget -q -T 5 -O /dev/null http://homarr:7575/api/health/live"; then
    # Redis's protected mode answers DENIED, never PONG, off loopback.
    probe media_apps "printf 'PING\r\n' | nc -w 3 homarr 6379 | grep -q PONG" \
      && bad "Homarr's Redis answers on media_apps" \
      || pass "Homarr's Redis refuses media_apps"
  else
    bad "a probe on media_apps cannot reach Homarr, so the Redis check has no control"
  fi
fi

# The Dozzle agent.
# The agent does what any hub holding the pair asks, writes included, so what
# keeps it a reader is its socket proxy's policy: each read it makes answers,
# and every write and every other read is refused, asked here through the
# proxy's own socket. The proxy renders its policy into /tmp/haproxy.cfg at
# each start, so one changed since the last start passes every probe while it
# sits unread. Then the agent itself: it must serve this .env's pair and
# refuse a client that holds none, which Dozzle's image would otherwise
# accept with the pair built into every copy of it.
if profile_on logs; then
  agent_cfg="$(timeout 20 docker exec media-dozzle-socket-proxy cat /tmp/haproxy.cfg </dev/null 2>/dev/null)"
  if [[ -z "${agent_cfg}" ]]; then
    bad "whether the agent's socket proxy runs this checkout's policy is unverified - /tmp/haproxy.cfg could not be read in media-dozzle-socket-proxy"
  elif [[ "${agent_cfg}" != "$(cat config/static/socket-proxy/dozzle-agent.cfg)" ]]; then
    bad "media-dozzle-socket-proxy started from another policy than config/static/socket-proxy/dozzle-agent.cfg: docker compose up -d --force-recreate dozzle-socket-proxy"
  else
    pass "the agent's socket proxy runs config/static/socket-proxy/dozzle-agent.cfg as it stands"
  fi
  agent_sock="$(docker volume inspect -f '{{.Mountpoint}}' media_dozzle_socket 2>/dev/null)/docker.sock"
  some="$(docker ps -q --filter name=^media-dozzle-agent$ 2>/dev/null)"
  if [[ ! -S "${agent_sock}" || -z "${some}" ]]; then
    bad "the agent's socket proxy was not probed - no socket at ${agent_sock}, or no media-dozzle-agent to probe with"
  else
    # Each request through the socket, its status printed; 000 when none came.
    policy="$(python3 -I - "${agent_sock}" "${some}" <<'POLICY'
import http.client, socket, sys
path, cid = sys.argv[1:3]
class Unix(http.client.HTTPConnection):
    def __init__(self): super().__init__("docker", timeout=10)
    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX); self.sock.settimeout(10); self.sock.connect(path)
allowed = ["HEAD /_ping", "GET /v1.44/version", "GET /v1.44/info", "GET /v1.44/containers/json",
           "GET /v1.44/containers/%s/json" % cid, "GET /v1.44/containers/%s/logs?stdout=1&tail=1" % cid,
           "GET /v1.44/containers/%s/stats?stream=0" % cid, "GET /v1.44/events?since=0&until=1"]
refused = ["POST /v1.44/containers/%s/stop" % cid, "POST /v1.44/containers/%s/exec" % cid,
           "POST /v1.44/containers/%s/attach" % cid, "DELETE /v1.44/containers/%s" % cid,
           "GET /v1.44/containers/%s/archive?path=/etc/hostname" % cid, "GET /v1.44/containers/%s/export" % cid,
           "POST /v1.44/images/create?fromImage=alpine", "POST /v1.44/images/prune", "GET /v1.44/images/json",
           "GET /v1.44/system/df", "GET /v1.44/networks", "GET /v1.44/volumes",
           "GET /v1.44/containers/%s%%2fjson" % cid]
for want, lines in (("allowed", allowed), ("refused", refused)):
    for line in lines:
        method, target = line.split(" ", 1)
        c = Unix()
        try:
            c.putrequest(method, target, skip_host=True, skip_accept_encoding=True)
            c.putheader("Host", "docker")
            c.endheaders()
            status = c.getresponse().status
        except OSError:
            status = 0
        finally:
            c.close()
        print(want, status, line.replace(cid, "{agent}"))
POLICY
)"
    wrong="$(awk '($1 == "allowed" && $2 != 200) || ($1 == "refused" && $2 != 403)' <<<"${policy}")"
    if [[ -z "${policy}" ]]; then
      bad "the agent's socket proxy was not probed - python3 printed nothing"
    elif [[ -n "${wrong}" ]]; then
      bad "the agent's socket proxy answers otherwise than its policy:"
      printf '%s\n' "${wrong}" | sed 's/^/      /'
    else
      pass "the agent's socket proxy serves the list, a container's json, logs and stats, events, ping, version and info, and refuses stop, exec, attach, delete, archive, export, pull, prune, images, disk usage, networks and volumes"
    fi
  fi
  # The pair as host-prep.sh wrote it, then as the agent serves it.
  pair_dir=/etc/selfhost-media/dozzle-pair
  pair_state="$(stat -c '%U %a' "${pair_dir}" "${pair_dir}/cert.pem" "${pair_dir}/key.pem" 2>/dev/null | tr '\n' ' ')"
  if [[ "${pair_state}" != "root 700 root 644 root 600 " ]]; then
    bad "the agent's pair in ${pair_dir} is not root's, 0700 with the key 0600 (${pair_state:-missing}): sudo make reload, whose host step writes it"
  fi
  # The pair from the environment load_env exported, never an argument, which
  # every local account can read in /proc.
  tls="$(python3 -I - "${VM_MEDIA_HOST}" "${pair_dir}" <<'TLS'
import base64, os, socket, ssl, sys, tempfile
host, folder = sys.argv[1:3]
cert, key = os.environ.get("DOZZLE_AGENT_CERT", ""), os.environ.get("DOZZLE_AGENT_KEY", "")
def pem(value, kind):
    body = base64.b64encode(base64.b64decode(value)).decode()
    return "-----BEGIN %s-----\n%s\n-----END %s-----\n" % (kind, "\n".join(body[i:i + 64] for i in range(0, len(body), 64)), kind)
try:
    files = [open(os.path.join(folder, n)).read() for n in ("cert.pem", "key.pem")]
except OSError:
    files = None
print("files", "same" if files == [pem(cert, "CERTIFICATE"), pem(key, "PRIVATE KEY")] else "differ")
with tempfile.TemporaryDirectory() as tmp:
    cpath, kpath = os.path.join(tmp, "c.pem"), os.path.join(tmp, "k.pem")
    open(cpath, "w").write(pem(cert, "CERTIFICATE"))
    with os.fdopen(os.open(kpath, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
        f.write(pem(key, "PRIVATE KEY"))
    for who in ("bare", "paired"):
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        ctx.check_hostname = False
        ctx.load_verify_locations(cpath)
        ctx.set_alpn_protocols(["h2"])
        if who == "paired":
            ctx.load_cert_chain(cpath, kpath)
        try:
            with socket.create_connection((host, 7007), timeout=10) as raw, ctx.wrap_socket(raw) as s:
                s.sendall(b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n")
                s.settimeout(5)
                print(who, "answered" if s.recv(9) else "closed")
        except ssl.SSLCertVerificationError as e:
            print(who, "foreign", e.verify_message)
        except ssl.SSLError as e:
            print(who, "refused", e.reason)
        except OSError as e:
            print(who, "unreachable", e)
TLS
)"
  if [[ "${tls}" != *"files same"* ]]; then
    bad "the agent's pair in ${pair_dir} is not .env's DOZZLE_AGENT_CERT and DOZZLE_AGENT_KEY: sudo make reload"
  fi
  case "${tls}" in
    *"bare refused"*"paired answered"*) pass "the Dozzle agent on ${VM_MEDIA_HOST}:7007 serves .env's pair, answers a client holding it, and refuses one holding none" ;;
    *"bare answered"*) bad "the Dozzle agent on ${VM_MEDIA_HOST}:7007 answered a client holding no certificate" ;;
    *foreign*) bad "the Dozzle agent on ${VM_MEDIA_HOST}:7007 serves another pair than .env's - it started before the pair changed, or without its files: sudo make reload" ;;
    *) bad "the Dozzle agent on ${VM_MEDIA_HOST}:7007 did not answer as it should: $(tr '\n' ';' <<<"${tls}")" ;;
  esac
fi

# Daily, because a kernel or driver update can take the card from under
# Jellyfin, and it would then fail every transcode it was told to give it.
if [[ "${COMPOSE_FILE:-}" == *compose.gpu-nvidia.yaml* ]]; then
  if gpu_out="$("${ROOT}/scripts/jellyfin-transcode.sh" --check 2>&1)"; then
    pass "Jellyfin's card, $(sed -n 's/^OK    the card is //p' <<<"${gpu_out}"), does every codec .env gives it that could be tried on it"
    printf '%s\n' "${gpu_out}" | grep -E '^(skip|note)' | sed 's/^/      /'
  else
    bad "Jellyfin's transcoding on the NVIDIA card fails its check:"
    printf '%s\n' "${gpu_out}" | grep -Ev '^(OK|note)' | sed 's/^/      /'
  fi
fi

# --- Proxmox's firewall around the VM -------------------------------------------
# Nothing on this VM filters what the host itself sends, and the Pi answers
# every LAN host on 80, so the Pi's 80 is refused this VM by Proxmox alone:
# it must time out, while the Pi's 443, which the same file grants, answers.
# The file also passes no IPv6 and no DHCP (docs/01-proxmox.md, section 6).
held="$(ip -4 -o addr show dev "${LAN_IF}" 2>/dev/null | grep -F " ${VM_MEDIA_HOST}/")"
if [[ -z "${held}" ]]; then
  bad "${LAN_IF} does not hold ${VM_MEDIA_HOST}, the address Proxmox's firewall lets this VM send from"
elif grep -qw dynamic <<<"${held}"; then
  bad "${VM_MEDIA_HOST} is a DHCP lease on ${LAN_IF}: Proxmox's firewall for this VM passes no DHCP, so it will not renew - fix the address (docs/01-proxmox.md, section 1)"
else
  pass "${VM_MEDIA_HOST} is fixed on ${LAN_IF}, as Proxmox's firewall for this VM requires"
fi
control="$(host_connect "${PI_LAN_IP}" 443)"
canary="$(host_connect "${PI_LAN_IP}" 80)"
if [[ "${control}" != 0 ]]; then
  bad "this VM could not open ${PI_LAN_IP}:443, so whether Proxmox confines it is unverified"
elif [[ "${canary}" == 124 ]]; then
  pass "Proxmox confines this VM: ${PI_LAN_IP}:443 answers it, and ${PI_LAN_IP}:80, which the Pi answers every LAN host, does not"
else
  bad "${PI_LAN_IP}:80 answered this VM, and only Proxmox refuses it that: Proxmox's firewall for this VM is not in force (docs/01-proxmox.md, section 6)"
fi
own6="$(ip -6 -o addr show dev "${LAN_IF}" 2>/dev/null | awk '{print $4}' | cut -d/ -f1)"
# An interface that is not there has no address either, and proves nothing.
if ! ip link show dev "${LAN_IF}" >/dev/null 2>&1; then
  bad "this VM has no interface ${LAN_IF}, LAN_IF in .env, so whether IPv6 reaches the LAN from it is unverified"
elif [[ -z "${own6}" ]]; then
  pass "${LAN_IF} has no IPv6 address, so this VM sends nothing over IPv6"
elif ! command -v ping >/dev/null; then
  bad "ping is not installed, so whether IPv6 reaches the LAN from this VM is unverified - apt install iputils-ping"
else
  heard="$(ping -6 -n -c 3 -i 0.5 -w 4 -I "${LAN_IF}" ff02::1 2>/dev/null \
    | sed -E -n 's/^[0-9]+ bytes from ([^ %]+)(%[^:]*)?: .*/\1/p' | sort -u | grep -vxF "${own6}")"
  if [[ -n "${heard}" ]]; then
    bad "IPv6 reaches the LAN from this VM - $(paste -sd ' ' <<<"${heard}") answered ff02::1: Proxmox's firewall for this VM is not in force"
  else
    pass "no LAN host answers this VM over IPv6"
  fi
fi

# --- the gateway's recovery tools -----------------------------------------------
# Traefik's dashboard, AdGuard and wg-easy ask for no second factor, and this VM
# is on the LAN their chain admits, so the gateway refuses it them by its
# address, answering 418 itself (gateway/AGENTS.md section 5).
refused=()
for tool in traefik dns vpn; do
  code="$(curl -k -s -o /dev/null -w '%{http_code}' -m 10 --resolve "${tool}.${DOMAIN}:443:${PI_LAN_IP}" \
    "https://${tool}.${DOMAIN}/")"
  case "${code}" in
    418) refused+=("${tool}.${DOMAIN}") ;;
    000) bad "${tool}.${DOMAIN} did not answer this VM on ${PI_LAN_IP}:443, so whether the gateway refuses it the recovery tools is unverified" ;;
    *)   bad "${tool}.${DOMAIN} answered this VM ${code}, not the gateway's 418: its recovery-refused does not name ${VM_MEDIA_HOST}, or the Pi has not run make reload since it was pulled (gateway/AGENTS.md section 8)" ;;
  esac
done
[[ ${#refused[@]} -eq 3 ]] && pass "the gateway refuses this VM its recovery tools: ${refused[*]} answer 418"

# --- the host -----------------------------------------------------------------
if pgrep -x docker-proxy >/dev/null; then
  bad "docker-proxy is running: userland-proxy is on, and inbound connections lose the Pi's address"
else
  pass "no docker-proxy - published ports keep the source address"
fi
if nft list table inet media >/dev/null 2>&1; then
  if fw_out="$("${ROOT}/scripts/firewall.sh" --check 2>&1)"; then
    pass "table inet media is loaded and matches .env, as does /etc/nftables.conf, which nftables.service loads at boot"
  else
    bad "the firewall, as loaded or as persisted, is not what .env renders - sudo ./scripts/firewall.sh:"
    printf '%s\n' "${fw_out}" | sed 's/^/      /'
  fi
else
  bad "table inet media is not loaded: every published port is open to the LAN"
fi
[[ "$(stat -c %d "${DATA_ROOT}/torrents")" == "$(stat -c %d "${DATA_ROOT}/media")" ]] \
  && pass "torrents/ and media/ share a filesystem - imports are hardlinks" \
  || bad "torrents/ and media/ are on different filesystems - every import is a copy"

# --- backups ------------------------------------------------------------------
# The newest of backup.sh's finished archives, by the name it gives one only
# once it is whole (MEDIA_ARCHIVE in lib.sh). Within 27 hours: the timer
# fires at 03:15, up to twenty minutes late, and a run may take two hours and
# a quarter, so one still running when this test starts, by 05:50, leaves
# the last archive up to 26 and a half hours old. A backup that fails alerts
# by itself; one that stopped running - a timer disabled, a unit removed -
# alerts nothing, and this is where it shows.
newest="$(find "${BACKUP_DEST}" -maxdepth 1 -type f -name "${MEDIA_ARCHIVE}" -printf '%T@ %f\n' 2>/dev/null | sort -n | tail -n 1)"
if [[ -z "${newest}" ]]; then
  bad "no backup in ${BACKUP_DEST}: sudo make backup makes one, and media-backup.timer one each night"
else
  read -r stamp archive <<<"${newest}"
  hours=$(( ($(date +%s) - ${stamp%.*}) / 3600 ))
  if (( $(date +%s) - ${stamp%.*} < 27 * 3600 )); then
    pass "the newest backup, ${archive}, is ${hours}h old"
  else
    bad "the newest backup, ${archive}, is ${hours}h old: none has been made since - systemctl status media-backup.timer media-backup.service"
  fi
fi
# Its copy off the VM, by the marker backup-push.sh writes beside each
# archive it sent, and that archive's age. The push starts at 04:15, up to
# twenty minutes late, and may take two hours and a quarter, so 28 hours, as
# the personal VM allows its own.
if [[ -z "${BACKUP_OFFBOX_REMOTE:-}" ]]; then
  note "BACKUP_OFFBOX_REMOTE is empty: every archive is on the Proxmox host's HDD, and goes with the host (docs/01-proxmox.md, section 4)"
elif [[ -z "${BACKUP_AGE_RECIPIENT:-}" ]]; then
  bad "BACKUP_OFFBOX_REMOTE is set and BACKUP_AGE_RECIPIENT is not, so no push is installed and nothing leaves the VM - set it, then make reload"
else
  marker="$(find "${BACKUP_DEST}" -maxdepth 1 -type f -name "${MEDIA_ARCHIVE}.pushed" -printf '%f\n' 2>/dev/null | sort | tail -n 1)"
  if [[ -z "${marker}" ]]; then
    bad "no archive has been copied off the VM - sudo make backup-push"
  else
    made="$(stat -c %Y "${BACKUP_DEST}/${marker%.pushed}" 2>/dev/null || stat -c %Y "${BACKUP_DEST}/${marker}")"
    hours=$(( ($(date +%s) - made) / 3600 ))
    if (( $(date +%s) - made < 28 * 3600 )); then
      pass "the newest archive copied off the VM, ${marker%.pushed}, is ${hours}h old"
    else
      bad "the newest archive copied off the VM, ${marker%.pushed}, is ${hours}h old: the last push did not run, or failed - systemctl status media-backup-push.timer media-backup-push.service"
    fi
  fi
fi

# --- the operating system -----------------------------------------------------
# The system, security updates, sudo and SSH's policy, as
# tools/host-baseline.sh holds every host to them: Debian 13, sshd -T, the
# upgrades' last run, a reboot left waiting, and sudo-rs as sudo.
baseline="$(cd "${ROOT}/.." && pwd)/tools/host-baseline.sh"
if [[ -x "${baseline}" ]]; then
  checked=0
  while IFS= read -r line; do
    checked=1
    case "${line}" in
      "OK    "*) pass "${line#OK    }" ;;
      "FAIL  "*) bad "${line#FAIL  }" ;;
      "note  "*) note "${line#note  }" ;;
      *) bad "tools/host-baseline.sh --check: ${line}" ;;
    esac
  done < <("${baseline}" "${ROOT}" --check 2>&1)
  (( checked )) || bad "tools/host-baseline.sh --check printed nothing, so the host's baseline is unchecked"
  # The resources the timer checks, and that the timer runs.
  if [[ -x "${baseline%/*}/host-health.sh" ]]; then
    checked=0
    while IFS= read -r line; do
      checked=1
      case "${line}" in
        "OK    "*) pass "${line#OK    }" ;;
        "FAIL  "*) bad "${line#FAIL  }" ;;
        "note  "*) note "${line#note  }" ;;
        *) bad "tools/host-health.sh --check: ${line}" ;;
      esac
    done < <("${baseline%/*}/host-health.sh" "${ROOT}" --check 2>&1)
    (( checked )) || bad "tools/host-health.sh --check printed nothing, so the host's resources are unchecked"
  fi
else
  bad "tools/ is not checked out beside this directory, so the host's baseline is unchecked - git -C ${ROOT}/.. sparse-checkout add tools"
fi

# The packages under the stack, at ../tools/host-packages.txt's versions:
# Docker's engine and plugins at their pins and held there, and
# Debian's at their floors, which unattended-upgrades keeps them above.
pkgcheck="$(cd "${ROOT}/.." && pwd)/tools/host-packages.sh"
if [[ -x "${pkgcheck}" ]]; then
  checked=0
  while IFS= read -r line; do
    checked=1
    case "${line}" in
      "OK    "*) pass "${line#OK    }" ;;
      "FAIL  "*) bad "${line#FAIL  }" ;;
      *) bad "tools/host-packages.sh --check: ${line}" ;;
    esac
  done < <("${pkgcheck}" "${ROOT}" --check 2>&1)
  (( checked )) || bad "tools/host-packages.sh --check printed nothing, so the host's packages are unchecked"
fi

exit "${fail}"
