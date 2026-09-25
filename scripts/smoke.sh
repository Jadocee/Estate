#!/usr/bin/env bash
# Post-deployment smoke test. Run it on the Pi, after the stack is up.
#
# validate.sh proves the configuration is coherent. This proves the deployment
# is alive: that the containers stayed up rather than crash-looping, that DNS
# resolves and rewrites, that Traefik holds one wildcard rather than a
# certificate per hostname, that Squid denies private destinations, that the
# host bouncer is enforcing, that wg-easy's database still agrees with .env and
# its setup wizard is closed, and that the public record points where it should.
# AGENTS.md §7.9 records why this exists — every other check here is static.
#
# Read-only apart from one cached fetch through Squid, and safe to re-run.
#
# Every check must be able to fail. This repository has shipped three checks
# that could not: a `nft list set` naming a table that never existed, a
# certificate check blind to Compose labels, and — in the first version of this
# very file — `curl -w '%{http_code}' ... || echo 000`, which captures "000000"
# because curl writes its own "000" AND exits non-zero, leaving every
# `== "000"` branch unreachable and a dead Traefik reported as healthy. A check
# that cannot detect its own failure is worse than no check, because it is
# quoted as evidence. Anything that could not be run is counted and named at the
# end rather than passing quietly.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
fail=0
skipped=()
# Unattended, a check that could not run is a failure: scheduled on a host
# without dig or openssl, a lenient run would succeed forever while checking a
# fraction of what it claims. By hand, a skip is just a skip.
STRICT=0
[[ "${1:-}" == "--strict" ]] && STRICT=1

pass() { printf 'OK    %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n' "$1"; fail=1; }
note() { printf 'note  %s\n' "$1"; }
# A check that did not run is not a check that passed.
skip() {
  printf 'SKIP  %s\n' "$1"
  skipped+=("$1")
  [[ "${STRICT}" -eq 1 ]] && fail=1
  return 0
}

# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

need() { command -v "$1" >/dev/null 2>&1; }

# curl writes the status itself, including "000" on a failed transfer, so there
# must be no `|| echo` fallback here — that was the defect described above.
http() { curl -sS -o /dev/null -w '%{http_code}' --max-time "$1" "${@:2}" 2>/dev/null; }

need docker || { echo "docker is not installed — run this on the Pi, after 'make up'." >&2; exit 1; }

# ---------------------------------------------------------------------------
# The containers are up and stayed up. A crash loop presents as a running
# container to anything that only asks "is it there" — both bring-up failures
# this repository has found (Squid's /dev/stdout, Unbound's root-hints) look
# healthy between restarts. Squid now runs under Pebble, which restarts it
# inside a container Docker still reports as running, so a Squid failure never
# shows here at all; the :3128 check below is what catches it. Health status is read as well as RestartCount,
# because the count resets on every `docker compose up` and the restart backoff
# resets after ten minutes of uptime, so `make up && make smoke` is precisely
# the window in which a slow crash loop shows a low count.
# ---------------------------------------------------------------------------
names="$(docker compose ps -a --format '{{.Name}}' 2>/dev/null)"
if [[ -z "${names//[[:space:]]/}" ]]; then
  bad "the Compose project has no containers — start it with 'make up' first"
  echo; echo "Nothing else can be checked."; exit 1
fi

restarting=""; notrunning=""; unhealthy=""; total=0
while read -r name; do
  [[ -n "${name}" ]] || continue
  total=$((total + 1))
  state="$(docker inspect -f '{{.State.Status}}' "${name}" 2>/dev/null || echo unknown)"
  count="$(docker inspect -f '{{.RestartCount}}' "${name}" 2>/dev/null || echo 0)"
  health="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "${name}" 2>/dev/null)"
  case "${state}" in
    running)
      [[ "${count}" -gt 0 ]] && restarting+="${name}(${count}) "
      [[ "${health}" == "unhealthy" ]] && unhealthy+="${name} "
      ;;
    exited)
      rc="$(docker inspect -f '{{.State.ExitCode}}' "${name}" 2>/dev/null || echo 1)"
      # gw-config-render is the only one-shot: exiting 0 is its success.
      if [[ "${name}" == *config-render* && "${rc}" -eq 0 ]]; then :; else
        notrunning+="${name}(exited ${rc}) "
      fi
      ;;
    *) notrunning+="${name}(${state}) " ;;
  esac
done <<<"${names}"

if [[ -n "${notrunning}" ]]; then
  bad "containers not running: ${notrunning}"
elif [[ -n "${unhealthy}" ]]; then
  bad "containers running but unhealthy: ${unhealthy}"
elif [[ -n "${restarting}" ]]; then
  bad "containers have restarted, which reads as running: ${restarting}"
  printf '      a crash loop is the failure this catches — check their logs\n'
else
  pass "${total} containers up, none restarted, none unhealthy"
fi

# ---------------------------------------------------------------------------
# DNS end to end. Resolving proves AdGuard answered; the rewrite proves the
# wizard step nothing here renders was actually done. Six rows of
# docs/02-networking.md's coverage matrix depend on that rewrite, and without it
# a fresh install resolves every internal name publicly and looks healthy.
# ---------------------------------------------------------------------------
if need dig; then
  if [[ -n "$(dig +short +time=3 +tries=1 example.com "@${PI_LAN_IP}" 2>/dev/null)" ]]; then
    pass "AdGuard answers on ${PI_LAN_IP}:53, and Unbound resolved behind it"
  else
    bad "no answer from ${PI_LAN_IP}:53 — AdGuard is down, or Unbound is not resolving for it"
  fi

  rewrite="$(dig +short +time=3 +tries=1 "media.${DOMAIN}" "@${PI_LAN_IP}" 2>/dev/null | head -n1)"
  if [[ "${rewrite}" == "${PI_LAN_IP}" ]]; then
    pass "split horizon: *.${DOMAIN} resolves to ${PI_LAN_IP}"
  elif [[ -z "${rewrite}" ]]; then
    bad "media.${DOMAIN} does not resolve — the *.${DOMAIN} rewrite is missing from AdGuard"
  else
    bad "media.${DOMAIN} resolves to ${rewrite}, not ${PI_LAN_IP} — internal names are going"
    printf '      out to the public record; add the rewrite in AdGuard (docs/01-install.md)\n'
  fi
else
  skip "DNS checks — dig is not installed (apt install dnsutils)"
fi

# ---------------------------------------------------------------------------
# Traefik is serving, and holds one wildcard rather than a certificate per
# hostname. The second is the confirmation AGENTS.md §7.6(c) asks for and that
# only first issuance can give.
# ---------------------------------------------------------------------------
if need curl; then
  code="$(http 8 -k --resolve "traefik.${DOMAIN}:443:${PI_LAN_IP}" "https://traefik.${DOMAIN}/")"
  if [[ "${code}" == "000" ]]; then
    bad "nothing answered on ${PI_LAN_IP}:443 — Traefik is not serving HTTPS"
  else
    pass "Traefik answers on 443 (traefik.${DOMAIN} -> ${code})"

    # -k above only proves something is listening. This proves what it served,
    # and matches it against the domain: "not the Traefik default" is too weak,
    # because anything terminating TLS in the path would satisfy it.
    if ! need openssl; then
      skip "served-certificate check — openssl is not installed"
    else
      served="$(echo | openssl s_client -connect "${PI_LAN_IP}:443" \
                  -servername "traefik.${DOMAIN}" 2>/dev/null |
                openssl x509 -noout -subject -ext subjectAltName 2>/dev/null)"
      if [[ -z "${served}" ]]; then
        bad "could not read the certificate served on ${PI_LAN_IP}:443"
      elif [[ "${served}" == *"TRAEFIK DEFAULT CERT"* ]]; then
        bad "Traefik is serving its self-signed default certificate, not the wildcard —"
        printf '      ACME has not issued; check the Cloudflare token and the traefik log\n'
      elif [[ "${served}" == *"*.${DOMAIN}"* || "${served}" == *"traefik.${DOMAIN}"* ]]; then
        pass "the certificate served on 443 covers ${DOMAIN}"
      else
        bad "the certificate served on 443 does not name ${DOMAIN} — something else is"
        printf '      terminating TLS in front of Traefik:\n'
        printf '%s\n' "${served}" | sed 's/^/        /'
      fi
    fi
  fi
else
  skip "HTTPS checks — curl is not installed"
fi

if docker compose ps --format '{{.Name}}' 2>/dev/null | grep -q traefik; then
  acme="$(docker compose exec -T traefik cat /var/lib/traefik/acme.json 2>/dev/null)"
  if [[ -z "${acme}" ]]; then
    bad "could not read acme.json from the traefik container — the volume is missing,"
    printf '      or Traefik is not running well enough to exec into\n'
  elif ! need python3; then
    skip "acme.json contents — python3 is not installed"
  else
    certs="$(printf '%s' "${acme}" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin) or {}
except Exception:
    raise SystemExit
for body in d.values():
    for c in (body or {}).get("Certificates") or []:
        dom = c.get("domain") or {}
        print("%s|%s" % (dom.get("main", "?"), ",".join(dom.get("sans") or [])))
' 2>/dev/null)"
    count="$(printf '%s' "${certs}" | grep -c . || true)"
    if [[ "${count}" -eq 0 ]]; then
      note "acme.json holds no certificate yet — ACME has not completed a first issuance"
    elif ! printf '%s' "${certs}" | grep -q "\*\.${DOMAIN}"; then
      bad "no wildcard in acme.json — every router ordered its own hostname:"
      printf '%s\n' "${certs}" | sed 's/^/        /'
    elif [[ "${count}" -eq 1 ]]; then
      pass "acme.json holds exactly one certificate, and it is the wildcard"
    else
      bad "acme.json holds ${count} certificates — a router is asking for its own"
      printf '      hostname, publishing the internal service map to Certificate Transparency:\n'
      printf '%s\n' "${certs}" | sed 's/^/        /'
    fi
  fi
fi

# The chain split is deliberately NOT tested from here. Docker source-NATs a
# locally-originated connection to the bridge address before it reaches
# Traefik, so a probe from the Pi does not arrive as ${PI_LAN_IP} and neither
# lan-only nor admin-only is exercised as intended — a 403 would be reported
# whether admin-only were narrow or reverted to the whole LAN. It has to be run
# from a real LAN client; docs/02-networking.md carries it.

# ---------------------------------------------------------------------------
# Squid. A startup failure shows here as nothing on :3128 - Pebble restarts it
# out of Docker's sight. What this adds beyond that is
# that the internal_dst deny actually denies — the control standing between any
# LAN client and an unauthenticated admin UI.
# ---------------------------------------------------------------------------
if need curl; then
  ext="$(http 10 -x "http://${PI_LAN_IP}:3128" http://deb.debian.org/)"
  if [[ "${ext}" == "000" ]]; then
    bad "Squid is not listening on ${PI_LAN_IP}:3128"
    printf '      its own FATAL line: docker exec gw-squid pebble logs squid\n'
  elif [[ "${ext}" == "403" ]]; then
    bad "Squid refused an external request (403) — this host is not in its allow list"
  elif [[ "${ext}" =~ ^[23] ]]; then
    int="$(http 8 -x "http://${PI_LAN_IP}:3128" "http://${PROXMOX_HOST}:8006/")"
    if [[ "${int}" == "403" ]]; then
      pass "Squid proxies outward and denies private destinations"
    else
      bad "Squid returned ${int} for an internal destination, not 403 — the internal_dst"
      printf '      deny is gone, and any LAN client can reach admin UIs behind the chains\n'
    fi
  else
    bad "Squid returned ${ext} for an external request — the proxy is not working"
  fi
fi

# ---------------------------------------------------------------------------
# CrowdSec, and the host bouncer that enforces its decisions in the kernel.
# The bouncer's table is `ip crowdsec`, not `inet`, and with set-only false it
# holds one set per decision origin — the detail that made this repository's
# own procedure return "No such file or directory" against a working bouncer.
# ---------------------------------------------------------------------------
if docker compose exec -T crowdsec cscli lapi status >/dev/null 2>&1; then
  pass "CrowdSec LAPI is answering"
else
  bad "cscli lapi status failed — the Traefik plugin and the host bouncer depend on it"
fi

if ! need systemctl; then
  skip "host bouncer — systemctl is not available"
elif ! systemctl is-active --quiet crowdsec-firewall-bouncer 2>/dev/null; then
  bad "crowdsec-firewall-bouncer is not active — bans apply to HTTP but not DNS, SSH or Squid"
elif ! need nft; then
  skip "the bouncer's nftables table — nft is not installed"
else
  # nft needs root to read. Both documented invocations run unprivileged, so
  # try sudo -n and report NOT CHECKED rather than letting it pass by default.
  if [[ "${EUID}" -eq 0 ]]; then nftq=(nft); else nftq=(sudo -n nft); fi
  if "${nftq[@]}" list table ip crowdsec >/dev/null 2>&1; then
    pass "the host bouncer is running and owns table ip crowdsec"
  elif [[ "${EUID}" -ne 0 ]] && ! sudo -n true 2>/dev/null; then
    skip "the bouncer's table — nft needs root; re-run with sudo to check it"
  else
    bad "the bouncer is active but table ip crowdsec does not exist — it registered"
    printf '      and is enforcing nothing, which is indistinguishable from working\n'
  fi
fi

# ---------------------------------------------------------------------------
# wg-easy. From 15 it is configured once, from INIT_* on its first start, and
# .env stops being authoritative for it at that moment: edit WG_HOST, WG_PORT,
# WG_SUBNET or PI_LAN_IP later and wg-easy carries on with the old values while
# everything else follows .env. The database is the truth, so it is read and compared. Two
# of these are worse than drift: setup_step other than 0 means the wizard that
# creates the administrator for any anonymous caller is open, and eth0 as the
# device on a Pi whose LAN is not eth0 means peers reach nothing.
# ---------------------------------------------------------------------------
if ! need python3; then
  skip "wg-easy's database — python3 is not installed"
else
  wgdb="$(volume_path gw_wg_easy 2>/dev/null)/wg-easy.db"
  if [[ "${EUID}" -eq 0 ]]; then wgpy=(python3)
  elif sudo -n true 2>/dev/null; then wgpy=(sudo -n python3)
  else wgpy=()
  fi
  if [[ ${#wgpy[@]} -eq 0 ]]; then
    skip "wg-easy's database — reading the volume needs root; re-run with sudo to check it"
  else
    wgcheck="$("${wgpy[@]}" - "${wgdb}" "${LAN_IF}" "${WG_SUBNET}" "${WG_PORT}" "${WG_HOST}" "${PI_LAN_IP}" 2>&1 <<'WGPY'
import json, sqlite3, sys
db, lan_if, subnet, port, host, dns = sys.argv[1:7]
try:
    con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    step = con.execute("select setup_step from general_table").fetchone()[0]
    users = con.execute("select count(*) from users_table").fetchone()[0]
    dev, cidr, iport = con.execute("select device, ipv4_cidr, port from interfaces_table where name = 'wg0'").fetchone()
    uhost, uport, udns, ka = con.execute(
        "select host, port, default_dns, default_persistent_keepalive from user_configs_table where id = 'wg0'").fetchone()
    post_up = con.execute("select post_up from hooks_table where id = 'wg0'").fetchone()[0]
except (sqlite3.Error, TypeError) as exc:
    sys.exit(f"could not read {db}: {exc}")
out = []
if step != 0 or users == 0:
    out.append(f"setup is not finished (setup_step {step}, {users} users): the wizard is open, and an anonymous request to it creates the administrator")
if dev != lan_if:
    out.append(f"the masquerade device is {dev}, not {lan_if} - run scripts/wg-easy-config.sh")
if cidr != subnet:
    out.append(f"the tunnel is {cidr}, but WG_SUBNET is {subnet} - lan-only, CrowdSec and the firewall follow .env")
if str(iport) != port or str(uport) != port:
    out.append(f"wg-easy listens on {iport} and hands peers {uport}, but WG_PORT is {port}")
if uhost != host:
    out.append(f"peers are told to dial {uhost}, but WG_HOST is {host}")
if json.loads(udns or "[]") != [dns]:
    out.append(f"peers resolve through {udns}, not [{dns}] - the split-horizon rewrite goes with it")
if ka != 25:
    out.append(f"new peers get keepalive {ka}, not 25 - run scripts/wg-easy-config.sh")
if "ip6tables" in (post_up or ""):
    out.append("PostUp still carries an ip6tables masquerade - DISABLE_IPV6 was unset at some start")
print("\n".join(out) if out else "CLEAN")
WGPY
)"
    if [[ "${wgcheck}" == CLEAN ]]; then
      pass "wg-easy's database agrees with .env, and its setup is closed"
    else
      bad "wg-easy's database disagrees with .env, or could not be read:"
      printf '%s\n' "${wgcheck}" | sed 's/^/      /'
    fi
  fi
fi

# ---------------------------------------------------------------------------
# The public record. Nothing here creates it, every other check passes without
# it, and only someone away from the house can see it fail — which is exactly
# why it belongs in a check that runs at home. Comparing against the WAN
# address as seen from outside is what catches the stale record; comparing
# against Cloudflare's ranges is what catches the proxied one.
# ---------------------------------------------------------------------------
if ! need dig || ! need curl; then
  skip "public DNS record — dig and curl are both needed"
else
  wan=""
  for svc in https://api.ipify.org https://ifconfig.me/ip https://icanhazip.com; do
    wan="$(curl -sS --max-time 8 "${svc}" 2>/dev/null | tr -d '[:space:]')"
    [[ "${wan}" =~ ^[0-9.]+$ ]] && break || wan=""
  done
  public="$(dig +short +time=3 +tries=1 "${WG_HOST}" @1.1.1.1 2>/dev/null | tail -n1)"

  if [[ -z "${public}" ]]; then
    bad "${WG_HOST} does not resolve publicly — WireGuard works at home and nowhere else"
    printf '      (AdGuard rewrites it locally, so this is invisible from the LAN)\n'
  elif [[ -z "${wan}" ]]; then
    skip "public record comparison — could not determine this connection's WAN address"
  elif [[ "${public}" == "${wan}" ]]; then
    pass "${WG_HOST} resolves to ${public}, which is this connection's WAN address"
  else
    bad "${WG_HOST} resolves to ${public}, but this connection's WAN address is ${wan}."
    if need python3; then
      cf="$(curl -sS --max-time 10 https://www.cloudflare.com/ips-v4 2>/dev/null)"
      if [[ -n "${cf}" ]] && printf '%s' "${cf}" | python3 -c '
import ipaddress, sys
a = ipaddress.ip_address(sys.argv[1])
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    try:
        if a in ipaddress.ip_network(line):
            raise SystemExit(0)
    except ValueError:
        continue
raise SystemExit(1)
' "${public}" 2>/dev/null; then
        printf '      That is a Cloudflare address: the record is proxied. WireGuard cannot\n'
        printf '      work through it, CrowdSec will ban the edge, and HTTP/3 is inert.\n'
        printf '      Set the record to DNS-only (grey cloud).\n'
      else
        printf '      The record is stale — it points at a WAN address you no longer have.\n'
      fi
    fi
  fi
fi

echo
if [[ "${#skipped[@]}" -gt 0 ]]; then
  printf '%s check(s) did not run%s:\n' "${#skipped[@]}" \
    "$( ((STRICT)) && printf ' (--strict: counted as failures)')"
  printf '  - %s\n' "${skipped[@]}"
  echo
fi
if [[ "${fail}" -ne 0 ]]; then
  echo "Smoke test FAILED. Work top down — a crash-looping container invalidates"
  echo "everything below it."
elif [[ "${#skipped[@]}" -gt 0 ]]; then
  echo "No failures, but the run was incomplete — see the skipped checks above."
else
  echo "Smoke test passed."
fi
echo
echo "What it cannot see: whether any device honours the advertised resolver,"
echo "anything resolving over DoH, and the chain split (test that from a LAN"
echo "client, not from here — docs/02-networking.md explains why)."
exit "${fail}"
