#!/usr/bin/env bash
# Post-deployment smoke test. Run it on the Pi, after the stack is up.
#
# validate.sh proves the configuration is coherent. This proves the deployment
# is alive: that the containers stayed up rather than crash-looping, that DNS
# resolves and filters, that Traefik holds one wildcard rather than a
# certificate per hostname, that the chains admit and refuse what they should,
# and that the host bouncer is enforcing. AGENTS.md §7.9 records why this
# exists — every other check in the repository is static.
#
# Read-only and safe to re-run. Every check is written to distinguish working
# from broken: this repository has twice shipped a check that could not fail
# (a `nft list set` naming a table that never existed, and a certificate check
# blind to Compose labels), so a check here that cannot detect its own failure
# is a defect, not a formality.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
fail=0

pass() { printf 'OK    %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n' "$1"; fail=1; }
note() { printf 'note  %s\n' "$1"; }

# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

need() { command -v "$1" >/dev/null 2>&1; }

if ! need docker; then
  echo "docker is not installed — run this on the Pi, after 'make up'." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# The containers are up, and stayed up. A crash loop presents as a running
# container to anything that only asks "is it there" — both bring-up failures
# this repository has found (Squid's /dev/stdout, Unbound's root-hints) look
# healthy to `docker compose ps` for the moment between restarts, so the
# restart COUNT is the thing that distinguishes them.
# ---------------------------------------------------------------------------
if ! docker compose ps --format '{{.Name}}' >/dev/null 2>&1; then
  bad "the Compose project is not running — start it with 'make up' first"
  exit 1
fi

restarting=""
notrunning=""
while read -r name; do
  [[ -n "${name}" ]] || continue
  state="$(docker inspect -f '{{.State.Status}}' "${name}" 2>/dev/null || echo unknown)"
  count="$(docker inspect -f '{{.RestartCount}}' "${name}" 2>/dev/null || echo 0)"
  case "${state}" in
    running) [[ "${count}" -gt 3 ]] && restarting+="${name}(${count} restarts) " ;;
    exited)
      # config-render is a one-shot: exiting 0 is success, not a failure.
      rc="$(docker inspect -f '{{.State.ExitCode}}' "${name}" 2>/dev/null || echo 1)"
      [[ "${rc}" -eq 0 ]] || notrunning+="${name}(exit ${rc}) "
      ;;
    *) notrunning+="${name}(${state}) " ;;
  esac
done < <(docker compose ps -a --format '{{.Name}}' 2>/dev/null)

if [[ -n "${notrunning}" ]]; then
  bad "containers not healthy: ${notrunning}"
elif [[ -n "${restarting}" ]]; then
  bad "containers are restarting, which reads as running: ${restarting}"
  printf '      check their logs — a crash loop is the failure mode this catches\n'
else
  pass "every container is up, and none is restarting"
fi

# ---------------------------------------------------------------------------
# DNS end to end. Resolving proves AdGuard answered; the split-horizon rewrite
# proves the wizard step nothing in this repository renders was actually done.
# Six rows of docs/02-networking.md's coverage matrix depend on that rewrite,
# and without it a fresh install resolves every internal name publicly and
# looks entirely healthy.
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
    bad "media.${DOMAIN} does not resolve — the *.${DOMAIN} DNS rewrite is missing from AdGuard"
  else
    bad "media.${DOMAIN} resolves to ${rewrite}, not ${PI_LAN_IP} — internal names are"
    printf '      going out to the public record; add the rewrite in AdGuard (docs/01-install.md)\n'
  fi
else
  note "dig absent — DNS checks NOT run (apt install dnsutils)"
fi

# ---------------------------------------------------------------------------
# One wildcard, not a certificate per hostname. This is the confirmation
# AGENTS.md §7.6(c) asks for and that only a running deployment can give.
# ---------------------------------------------------------------------------
acme="$(docker compose exec -T traefik cat /var/lib/traefik/acme.json 2>/dev/null)"
if [[ -z "${acme}" ]] || [[ "${acme}" == "null" ]]; then
  note "acme.json is empty — no certificate has been issued yet"
elif need python3; then
  certs="$(printf '%s' "${acme}" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception as exc:
    print("UNREADABLE %s" % exc); raise SystemExit
for resolver, body in (d or {}).items():
    for c in (body or {}).get("Certificates") or []:
        dom = c.get("domain") or {}
        print("%s|%s" % (dom.get("main", "?"), ",".join(dom.get("sans") or [])))
' 2>/dev/null)"
  count="$(printf '%s' "${certs}" | grep -c . || true)"
  if printf '%s' "${certs}" | grep -q "\*\.${DOMAIN}"; then
    if [[ "${count}" -eq 1 ]]; then
      pass "acme.json holds exactly one certificate, and it is the wildcard"
    else
      bad "acme.json holds ${count} certificates — a router is asking for its own hostname,"
      printf '      which publishes the internal service map to Certificate Transparency:\n'
      printf '%s\n' "${certs}" | sed 's/^/        /'
    fi
  else
    bad "no wildcard in acme.json — every router ordered its own hostname:"
    printf '%s\n' "${certs}" | sed 's/^/        /'
  fi
fi

# ---------------------------------------------------------------------------
# The chain split, proved from the Pi itself. The Pi's own address is inside
# ${LAN_SUBNET} and outside ${ADMIN_SUBNET}, which makes it exactly the vantage
# point that tells the two chains apart: chain-internal must admit it and
# chain-admin must refuse it. If ${ADMIN_SUBNET} contains ${PI_LAN_IP} the
# distinction collapses and the check says so rather than passing.
# ---------------------------------------------------------------------------
if need curl && need python3; then
  inadmin="$(python3 -c '
import ipaddress, sys
try:
    print("yes" if ipaddress.ip_address(sys.argv[1]) in ipaddress.ip_network(sys.argv[2]) else "no")
except Exception:
    print("error")
' "${PI_LAN_IP}" "${ADMIN_SUBNET}" 2>/dev/null)"

  probe() { curl -sS -o /dev/null -w '%{http_code}' --max-time 8 -k \
              --resolve "$1:443:${PI_LAN_IP}" "https://$1/" 2>/dev/null || echo 000; }

  internal="$(probe "traefik.${DOMAIN}")"
  admin="$(probe "pve.${DOMAIN}")"

  if [[ "${internal}" == "000" ]]; then
    bad "traefik.${DOMAIN} did not answer at all — Traefik is not serving on 443"
  elif [[ "${internal}" == "403" ]]; then
    bad "traefik.${DOMAIN} returns 403 from the Pi — lan-only does not include ${PI_LAN_IP};"
    printf '      the recovery tools are unreachable from the gateway itself\n'
  else
    pass "chain-internal admits the Pi (traefik.${DOMAIN} -> ${internal})"
  fi

  if [[ "${inadmin}" == "yes" ]]; then
    note "ADMIN_SUBNET contains ${PI_LAN_IP}, so the chain-admin refusal cannot be tested here"
  elif [[ "${admin}" == "403" ]]; then
    pass "chain-admin refuses an address outside ADMIN_SUBNET (pve.${DOMAIN} -> 403)"
  elif [[ "${admin}" == "000" ]]; then
    note "pve.${DOMAIN} did not answer — Proxmox may be down; the chain was not exercised"
  else
    bad "pve.${DOMAIN} returned ${admin} from ${PI_LAN_IP}, which is outside ADMIN_SUBNET —"
    printf '      chain-admin is not narrowing anything\n'
  fi
fi

# ---------------------------------------------------------------------------
# Squid. Its startup failure mode is a crash loop, caught above; what this adds
# is that the internal_dst deny actually denies, which is the control standing
# between any LAN client and an unauthenticated admin UI.
# ---------------------------------------------------------------------------
if need curl; then
  ext="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 \
         -x "http://${PI_LAN_IP}:3128" http://deb.debian.org/ 2>/dev/null || echo 000)"
  int="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 8 \
         -x "http://${PI_LAN_IP}:3128" "http://${PROXMOX_HOST}:8006/" 2>/dev/null || echo 000)"
  if [[ "${ext}" == "000" ]]; then
    bad "Squid did not proxy an external request — it is not listening on ${PI_LAN_IP}:3128"
  elif [[ "${int}" == "403" ]]; then
    pass "Squid proxies outward and denies private destinations"
  else
    bad "Squid returned ${int} for an internal destination, not 403 — the internal_dst"
    printf '      deny is missing, and any LAN client can reach admin UIs behind the chains\n'
  fi
fi

# ---------------------------------------------------------------------------
# CrowdSec, and the host bouncer that enforces its decisions in the kernel.
# The bouncer's table is `ip crowdsec`, not `inet`, and with set-only false it
# holds one set per decision origin — a detail that made the procedure this
# repository shipped for two rounds return "No such file or directory" against
# a bouncer that was working.
# ---------------------------------------------------------------------------
if docker compose exec -T crowdsec cscli lapi status >/dev/null 2>&1; then
  pass "CrowdSec LAPI is answering"
else
  bad "cscli lapi status failed — the Traefik plugin and the host bouncer both depend on it"
fi

if need systemctl; then
  if systemctl is-active --quiet crowdsec-firewall-bouncer 2>/dev/null; then
    if need nft && nft list table ip crowdsec >/dev/null 2>&1; then
      pass "the host bouncer is running and owns table ip crowdsec"
    elif [[ "${EUID}" -ne 0 ]]; then
      note "nft needs root — re-run under sudo to confirm the bouncer's table exists"
    else
      bad "the bouncer is running but table ip crowdsec does not exist — it registered"
      printf '      and is enforcing nothing, which is indistinguishable from working\n'
    fi
  else
    bad "crowdsec-firewall-bouncer is not active — bans apply to HTTP but not to DNS, SSH or Squid"
  fi
fi

# ---------------------------------------------------------------------------
# The public record. Nothing in this repository creates it, every other check
# passes without it, and only someone away from the house can see it fail —
# which is exactly why it belongs in a check that runs at home.
# ---------------------------------------------------------------------------
if need dig; then
  public="$(dig +short +time=3 +tries=1 "${WG_HOST}" @1.1.1.1 2>/dev/null | tail -n1)"
  if [[ -z "${public}" ]]; then
    bad "${WG_HOST} does not resolve publicly — WireGuard works at home and nowhere else"
    printf '      (AdGuard rewrites it locally, so this is invisible from the LAN)\n'
  elif need curl && need python3; then
    cfranges="$(curl -sS --max-time 10 https://www.cloudflare.com/ips-v4 2>/dev/null)"
    if [[ -n "${cfranges}" ]]; then
      verdict="$(printf '%s' "${cfranges}" | python3 -c '
import ipaddress, sys
addr = ipaddress.ip_address(sys.argv[1])
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    try:
        if addr in ipaddress.ip_network(line):
            print("proxied"); raise SystemExit
    except ValueError:
        continue
print("direct")
' "${public}" 2>/dev/null)"
      if [[ "${verdict}" == "proxied" ]]; then
        bad "${WG_HOST} resolves to ${public}, a Cloudflare address — the record is proxied."
        printf '      WireGuard cannot work through it, CrowdSec will ban the edge, and HTTP/3\n'
        printf '      is inert. Set the record to DNS-only (grey cloud).\n'
      else
        pass "${WG_HOST} resolves to ${public}, which is not a Cloudflare proxy address"
      fi
    else
      note "could not fetch Cloudflare's ranges; ${WG_HOST} resolves to ${public} — confirm that is your WAN address"
    fi
  fi
fi

echo
if [[ "${fail}" -eq 0 ]]; then
  echo "Smoke test passed. Note what it cannot see: whether a device honours the"
  echo "advertised resolver, and anything resolving over DoH. See docs/02-networking.md."
else
  echo "Smoke test FAILED. Work top down — a crash-looping container invalidates"
  echo "everything below it."
fi
exit "${fail}"
