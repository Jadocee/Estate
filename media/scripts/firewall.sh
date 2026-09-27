#!/usr/bin/env bash
# Renders the VM firewall (table inet media) from .env, checks it, applies it,
# and puts the previous table back unless 'keep' is typed from a session that
# still works. Any failure or signal before then also puts it back.
#
#   --check   render and check only; exit 0 when it matches what is loaded
#
# Only table inet media is ever touched. Docker's own tables sit beside it and
# are never flushed, snapshotted or restored from here: a restore of the whole
# ruleset would bring back Docker's rules as they were before the containers
# it has since started.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

mode=apply
[[ "${1:-}" == "--check" ]] && mode=check

require_root
load_env "${ROOT}/.env"
command -v nft >/dev/null || { echo "Install nftables: apt install nftables" >&2; exit 1; }

work="$(mktemp -d)"
cleanup() { rm -rf "${work}"; }
trap cleanup EXIT

render_trees "${ROOT}" "${work}" nftables >/dev/null
candidate="${work}/nftables/media.nft"
nft -c -f "${candidate}"

loaded="$(nft list table inet media 2>/dev/null || true)"

# What is loaded is compared with what .env renders by loading the candidate
# into a scratch network namespace and listing both the same way, without
# counters. Comparing files alone reported a table with a rule deleted from it
# as correct, and a re-run then left it that way.
live_state="$(nft -s list table inet media 2>/dev/null || true)"
want_state="$(unshare --net sh -c "nft -f '${candidate}' && nft -s list table inet media")"
in_force=false
[[ -n "${live_state}" && "${live_state}" == "${want_state}" ]] && in_force=true

if ${in_force} && cmp -s "${candidate}" /etc/nftables.conf; then
  echo "table inet media is loaded as .env renders it, and /etc/nftables.conf matches - nothing to do."
  exit 0
fi
if [[ "${mode}" == "check" ]]; then
  if [[ -z "${loaded}" ]]; then
    echo "table inet media is not loaded."
  elif ! ${in_force}; then
    echo "The loaded table inet media differs from what .env renders:"
    diff -U1 <(printf '%s\n' "${live_state}") <(printf '%s\n' "${want_state}") | sed -n '3,80p' | sed 's/^/  /' || true
  else
    echo "/etc/nftables.conf differs from what .env renders, so the next boot would load something else:"
    diff -U1 /etc/nftables.conf "${candidate}" 2>&1 | sed -n '1,80p' | sed 's/^/  /' || true
  fi
  exit 1
fi

prior="${work}/prior.nft"
{
  echo "table inet media"
  echo "delete table inet media"
  [[ -n "${loaded}" ]] && printf '%s\n' "${loaded}"
} > "${prior}"

revert() {
  trap '' INT TERM HUP PIPE
  set +e
  nft -f "${prior}"
  echo "Reverted to the previous table inet media." >&2
}

trap 'revert; cleanup; exit 1' ERR INT TERM HUP

nft -f "${candidate}"
# Captured, not piped: grep -q stops reading at its first match, nft takes
# SIGPIPE, and under pipefail a ruleset that is right would read as wrong.
forward="$(nft list chain inet media forward)"
grep -q 'ct status dnat ip saddr @pi accept' <<<"${forward}" || {
  echo "The applied ruleset lacks the Pi's accept - refusing to keep it." >&2
  false
}

echo "Applied. From ANOTHER session, confirm the Pi still reaches the stack and"
echo "that you can still log in over SSH, for example:"
echo "  curl -sI https://media.${DOMAIN}   (from a LAN client, through the Pi)"
echo "  ssh <you>@${VM_MEDIA_HOST}         (from the admin range or the Pi)"
answer=""
read -r -t 120 -p "Type 'keep' within 120s to persist: " answer || true
if [[ "${answer}" != "keep" ]]; then
  revert
  exit 1
fi
trap - ERR INT TERM HUP

if [[ -f /etc/nftables.conf ]] && ! grep -q '^table inet media$' /etc/nftables.conf; then
  cp -p /etc/nftables.conf /etc/nftables.conf.pre-media
  echo "Kept the previous /etc/nftables.conf as /etc/nftables.conf.pre-media."
fi
install -m 0644 "${candidate}" /etc/nftables.conf

# Debian's unit stops with `nft flush ruleset`, which would also empty
# Docker's tables and cut every container off until Docker restarted - on
# nothing more than `systemctl restart nftables`. Stopping it removes this
# table and only this table.
install -d /etc/systemd/system/nftables.service.d
cat >/etc/systemd/system/nftables.service.d/media.conf <<'UNIT'
[Service]
ExecStop=
ExecStop=-/usr/sbin/nft delete table inet media
UNIT
systemctl daemon-reload
systemctl enable nftables >/dev/null 2>&1
echo "Persisted to /etc/nftables.conf; nftables.service loads it at boot."
