#!/usr/bin/env bash
# Loads GEO_ALLOW's countries into geo_allow, the set geo.nft's rule admits a
# new WireGuard handshake from (docs/03-security.md, "Geoblocking WireGuard").
#
#   sudo ./scripts/geo-allow.sh            load this month's list, fetched once it is published
#   sudo ./scripts/geo-allow.sh --cached   load the last list built, rebuilt from the kept
#                                          download if GEO_ALLOW has changed since
#   sudo ./scripts/geo-allow.sh --file F   build from a DB-IP country CSV, .csv or .csv.gz,
#                                          fetched elsewhere, and keep it as the download
#   add --force to load a list under half the size of the last one
#
# With GEO_ALLOW empty it admits every country, until make dmz removes geo.nft.
#
# gateway-geo.timer runs it weekly. gateway-geo-restore.service runs --cached
# each time nftables.service loads or reloads the ruleset, which declares the
# set as every address. scripts/schedule.sh installs both while GEO_ALLOW is
# set and runs the first once. dmz-setup.sh runs --cached after `keep`.
#
# The list is DB-IP's IP to Country Lite, published monthly under CC BY 4.0:
# IP geolocation by DB-IP, https://db-ip.com. It places addresses where they
# are used, not where they were registered.
#
# A list that cannot be fetched, or that fails the checks below, never empties
# the set: the last good one stays loaded, and before any has been, geo.nft's
# 0.0.0.0/0 admits every country. It exits non-zero, which OnFailure= reports,
# when there is nothing to fall back on, or only a list whose month began more
# than 45 days ago.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

MODE=fetch
FILE=""
FORCE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --cached) MODE=cached ;;
    --file) MODE=from-file; FILE="${2:?--file needs a path}"; shift ;;
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
  shift
done

require_root
load_env "${ROOT}/.env"

STATE_DIR=/var/lib/gateway-geo
LIST="${STATE_DIR}/geo_allow.nft"
STATE="${STATE_DIR}/state"
KEPT="${STATE_DIR}/dbip-country-lite.csv.gz"
MAX_AGE_DAYS=45

read -ra codes <<<"$(tr ',' ' ' <<<"${GEO_ALLOW:-}" | tr '[:lower:]' '[:upper:]')"
countries="$(printf '%s\n' "${codes[@]}" | sed '/^$/d' | sort -u | paste -sd' ' -)"
for c in ${countries}; do
  [[ "${c}" =~ ^[A-Z]{2}$ ]] ||
    { echo "GEO_ALLOW holds '${c}', not a two-letter ISO 3166 country code such as AU." >&2; exit 1; }
done
if ! nft -t list set inet gateway geo_allow >/dev/null 2>&1; then
  if [[ -z "${countries}" ]]; then
    echo "GEO_ALLOW is empty and no geoblock is loaded: WireGuard's port takes a handshake from any country."
    exit 0
  fi
  echo "geo_allow is not loaded: the ruleset predates GEO_ALLOW. Run make dmz, which loads geo.nft and then this." >&2
  exit 1
fi

# The boot's restore and a weekly fetch can meet. Each finishes what it read.
install -d -m 0755 "${STATE_DIR}"
exec 9>"${STATE_DIR}/lock"
flock -w 300 9 || { echo "Another geo-allow.sh has held ${STATE_DIR}/lock for five minutes." >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

state() { sed -n "s/^$1=//p" "${STATE}" 2>/dev/null || true; }
load() { nft -c -f "$1" && nft -f "$1"; }
# The kept list, for these countries, as it was written: a file cut short at a
# line's end still loads, and would refuse every address it lost.
current() {
  [[ -f "${LIST}" && "$(state countries)" == "${countries}" &&
     "$(sha256sum <"${LIST}" | cut -d' ' -f1)" == "$(state sha256)" ]]
}
restore() {
  load "${LIST}" || return 1
  echo "geo_allow: restored $(state prefixes) prefixes for $(state countries), DB-IP's for $(state month)."
}
# Measured from the start of the month the list describes, not from when it
# was built, so a month DB-IP has not published is counted from the 1st.
stale() {
  local month age
  month="$(state month)"
  if [[ "${month}" =~ ^[0-9]{4}-[0-9]{2}$ ]]; then
    age=$(( ($(date -u +%s) - $(date -u -d "${month}-01" +%s)) / 86400 ))
  else
    age=9999
  fi
  (( age > MAX_AGE_DAYS )) || return 1
  echo "That list is DB-IP's for ${month:-an unrecorded month}, ${age} days old: addresses ${countries} has gained since are refused." >&2
}

if [[ -z "${countries}" ]]; then
  printf 'flush set inet gateway geo_allow\nadd element inet gateway geo_allow { 0.0.0.0/0 }\n' >"${WORK}/open.nft"
  load "${WORK}/open.nft"
  echo "GEO_ALLOW is empty: geo_allow admits every country again, until make dmz removes geo.nft."
  exit 0
fi

source_name=""
month=""
case "${MODE}" in
  cached)
    if current; then
      restore
      exit 0
    fi
    if [[ ! -f "${KEPT}" ]]; then
      echo "No list for ${countries} is kept: every country reaches WireGuard's port until sudo ./scripts/geo-allow.sh runs."
      exit 0
    fi
    FILE="${KEPT}"
    source_name="$(state source)"
    month="$(state month)"
    ;;
  fetch)
    this="$(date -u +%Y-%m)"
    last="$(date -u -d "${this}-01 -1 month" +%Y-%m)"
    for m in "${this}" "${last}"; do
      if [[ "$(state month)" == "${m}" ]] && current; then
        restore
        if stale; then exit 1; fi
        exit 0
      fi
      if curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 30 --max-time 300 \
           -o "${WORK}/list.csv.gz" "https://download.db-ip.com/free/dbip-country-lite-${m}.csv.gz" \
           2>"${WORK}/curl.err"; then
        FILE="${WORK}/list.csv.gz"
        source_name="dbip-country-lite-${m}.csv.gz"
        month="${m}"
        break
      fi
    done
    if [[ -z "${FILE}" ]]; then
      echo "Could not fetch DB-IP's list for ${this} or ${last}: $(tail -n1 "${WORK}/curl.err")" >&2
      if current; then
        restore
        if stale; then exit 1; fi
        exit 0
      fi
      echo "No list for ${countries} has been built, so every country still reaches WireGuard's port." >&2
      exit 1
    fi
    ;;
  from-file)
    [[ -f "${FILE}" ]] || { echo "There is no file ${FILE}." >&2; exit 1; }
    source_name="$(basename "${FILE}")"
    month="$(grep -oE '[0-9]{4}-[0-9]{2}' <<<"${source_name}" | tail -n1 || true)"
    if [[ -z "${month}" ]]; then
      month="$(date -u +%Y-%m)"
      echo "${source_name} names no month, as DB-IP's own files do, so it counts as this month's."
    fi
    ;;
esac

# The CSV is start,end,country per range, IPv4 and IPv6 alike. Every named
# country must hold an address: one that holds none is a code no country has,
# or a file that is not this list.
python3 - "${FILE}" "${countries}" "${WORK}/geo_allow.nft" "${WORK}/summary" <<'BUILDPY'
import csv, gzip, ipaddress, sys

src, wanted, out_nft, out_summary = sys.argv[1], set(sys.argv[2].split()), sys.argv[3], sys.argv[4]
with open(src, "rb") as f:
    zipped = f.read(2) == b"\x1f\x8b"
nets = {c: [] for c in wanted}
rows = 0
try:
    with (gzip.open if zipped else open)(src, "rt", encoding="utf-8", newline="") as f:
        for row in csv.reader(f):
            rows += 1
            if len(row) < 3:
                sys.exit("row %d has %d fields, not start,end,country: the list's format has changed" % (rows, len(row)))
            start, end, cc = row[0].strip(), row[1].strip(), row[2].strip().upper()
            if cc in wanted and ":" not in start:
                nets[cc].extend(ipaddress.summarize_address_range(ipaddress.IPv4Address(start),
                                                                  ipaddress.IPv4Address(end)))
except (OSError, EOFError, ValueError, TypeError, UnicodeDecodeError, csv.Error) as e:
    sys.exit("the list could not be read at row %d: %s" % (rows, e))
missing = sorted(c for c in wanted if not nets[c])
if missing:
    sys.exit("the list holds no IPv4 address for %s: a code no country has, or a file that is not "
             "DB-IP's country list" % ", ".join(missing))
merged = list(ipaddress.collapse_addresses(n for c in sorted(nets) for n in nets[c]))
if any(n.prefixlen == 0 for n in merged):
    sys.exit("the list places every address in %s, which would admit the whole internet" % " ".join(sorted(wanted)))
with open(out_nft, "w") as f:
    f.write("flush set inet gateway geo_allow\n")
    for i in range(0, len(merged), 512):
        f.write("add element inet gateway geo_allow { %s }\n" % ", ".join(map(str, merged[i:i + 512])))
with open(out_summary, "w") as f:
    f.write("prefixes=%d\naddresses=%d\n" % (len(merged), sum(n.num_addresses for n in merged)))
    for c in sorted(wanted):
        f.write("country %s=%d\n" % (c, sum(n.num_addresses for n in ipaddress.collapse_addresses(nets[c]))))
BUILDPY

prefixes="$(sed -n 's/^prefixes=//p' "${WORK}/summary")"
addresses="$(sed -n 's/^addresses=//p' "${WORK}/summary")"
before="$(state addresses)"
if [[ ${FORCE} -eq 0 && "$(state countries)" == "${countries}" && "${before}" =~ ^[0-9]+$ ]] &&
   (( addresses * 2 < before )); then
  echo "The new list holds ${addresses} addresses for ${countries}, under half the ${before} of the last," >&2
  echo "so the last is kept. A list that shrank that far is more likely broken than true: --force loads it." >&2
  if current; then restore >/dev/null; fi
  exit 1
fi

# Written beside, then renamed over, so a power cut leaves the old file or the
# new one. A state that names another checksum leaves neither loaded.
load "${WORK}/geo_allow.nft"
install -m 0644 "${WORK}/geo_allow.nft" "${LIST}.new"
mv -f "${LIST}.new" "${LIST}"
if [[ "${FILE}" != "${KEPT}" ]]; then
  if [[ "$(head -c2 "${FILE}" | od -An -tx1 | tr -d ' \n')" == 1f8b ]]; then
    install -m 0644 "${FILE}" "${KEPT}.new"
  else
    gzip -c "${FILE}" >"${KEPT}.new"
  fi
  mv -f "${KEPT}.new" "${KEPT}"
fi
{
  echo "countries=${countries}"
  echo "source=${source_name}"
  echo "month=${month}"
  echo "built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "prefixes=${prefixes}"
  echo "addresses=${addresses}"
  echo "sha256=$(sha256sum <"${LIST}" | cut -d' ' -f1)"
} >"${STATE}.new"
mv -f "${STATE}.new" "${STATE}"

echo "geo_allow: ${prefixes} prefixes, ${addresses} addresses, DB-IP's for ${month} (${source_name}):"
sed -n 's/^country /  /p' "${WORK}/summary"
echo "WireGuard's port now answers a new handshake from these and the private ranges alone."
# The boot's restore loads what it has. How old that is, the fetch reports.
if [[ "${MODE}" != cached ]] && stale; then exit 1; fi
