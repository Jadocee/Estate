#!/usr/bin/env bash
# The operating system under each host's stack: security updates applied
# unattended, sudo-rs as sudo, and SSH by key alone
# (docs/architecture-review.md, F2). The containers are pinned and read
# release by release. This is what is under them, which until 2026-11-06 was
# patched when someone remembered.
#
#   tools/host-baseline.sh <dir>            apply; each host-prep.sh runs it
#   tools/host-baseline.sh <dir> --check    report; each smoke.sh reads it
#
# Applied:
#   - unattended-upgrades, installed if it is not, with Debian's own origins:
#     the security suite and the stable release's point updates. On Raspberry
#     Pi OS, the Raspberry Pi archive as well, which alone carries the Pi's
#     kernel and firmware. Docker's packages are in none of them: an upgrade
#     of the engine restarts every container, so it waits for a person.
#   - a reboot, when an upgrade asks for one, at HOST_REBOOT_TIME in <dir>/.env
#     (HH:MM, local time); empty, the host waits for a person, and --check
#     says so, and fails once a week has passed. A .env with no such line at
#     all, as one made before the key existed, takes .env.example's value.
#   - the keys ADMIN_SSH_KEYS in <dir>/.env gives, public keys as a .pub file
#     holds each, several separated by '|', added to the authorized_keys of
#     the account that runs setup through sudo, if missing; none is removed.
#   - sudo-rs as sudo, with the original kept beside it and no longer setuid
#     (tools/sudo-rs.sh, 2026-11-23). It is switched only once sudo-rs reads
#     the host's policy cleanly and lets every account that can sudo do so.
#     Until then the original stays, the step goes on, and --check fails.
#   - /etc/ssh/sshd_config.d/00-selfhost.conf: no passwords, no keyboard-
#     interactive logins and no root. Written only while an account that can
#     sudo holds a key in its authorized_keys, so it never locks its own
#     operator out; until one does, it says so and --check fails.
#
# --check also names the system, Debian 13 (trixie) on every host, and prints
# OK, FAIL and note lines, as the smoke tests do.
set -uo pipefail

dir="$(cd "${1:?usage: tools/host-baseline.sh <dir> [--check]}" && pwd)"
mode="${2:-apply}"
[[ "${mode}" == apply || "${mode}" == --check ]] ||
  { echo "usage: tools/host-baseline.sh <dir> [--check]" >&2; exit 2; }
[[ $EUID -eq 0 ]] || { echo "Run as root: sshd -T and apt need it." >&2; exit 1; }

# The value .env gives a key, the last line's, as each host's load_env reads it.
env_value() { sed -n "s/^$1=//p" "${dir}/.env" 2>/dev/null | tail -n1; }
reboot_at="$(env_value HOST_REBOOT_TIME)"
# A .env made before the key existed has no line for it, and takes the
# example's choice; a line left empty is a choice too, and keeps it.
reboot_from=.env
if ! grep -q '^HOST_REBOOT_TIME=' "${dir}/.env" 2>/dev/null; then
  reboot_at="$(sed -n 's/^HOST_REBOOT_TIME=//p' "${dir}/.env.example" 2>/dev/null | tail -n1)"
  reboot_from=.env.example
fi
if [[ -n "${reboot_at}" && ! "${reboot_at}" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; then
  echo "HOST_REBOOT_TIME, from ${reboot_from}, is '${reboot_at}', not a time of day as HH:MM." >&2
  exit 1
fi

TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DROPIN=/etc/ssh/sshd_config.d/00-selfhost.conf
UUCONF=/etc/apt/apt.conf.d/52selfhost-unattended-upgrades
STAMP=/var/lib/apt/periodic/upgrade-stamp
SSHD=/usr/sbin/sshd

# A source line, one-line or deb822, that is not commented out.
raspberry_pi_os() {
  grep -rqsE '^[^#]*archive\.raspberrypi\.com' /etc/apt/sources.list /etc/apt/sources.list.d/
}

# Owned by the account or root, and writable by neither group nor others:
# sshd's StrictModes refuses a key whose file, .ssh or home others can write,
# and a key it refuses is no key at all. Debian's sshd also takes a file the
# owner's private group can write; this does not, and errs to leaving
# passwords on.
private_to() {
  local u="$1" path owner
  for path in "${@:2}"; do
    owner="$(stat -c %U "${path}" 2>/dev/null)" || return 1
    [[ "${owner}" == "${u}" || "${owner}" == root ]] || return 1
    [[ -z "$(find "${path}" -maxdepth 0 -perm /022)" ]] || return 1
  done
}

# An account that can sudo, with a key sshd would take: the one that ran this
# under sudo first, then the members of sudo. Options before a key are allowed.
keyed_account() {
  local u home f
  for u in ${SUDO_USER:-} $(getent group sudo | cut -d: -f4 | tr ',' ' '); do
    [[ -n "${u}" && "${u}" != root ]] || continue
    home="$(getent passwd "${u}" | cut -d: -f6)"
    [[ -n "${home}" ]] || continue
    for f in "${home}/.ssh/authorized_keys" "${home}/.ssh/authorized_keys2"; do
      private_to "${u}" "${f}" "${home}/.ssh" "${home}" || continue
      if grep -qsE '(^|[[:space:]])(ssh-(ed25519|rsa)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com)[[:space:]]+AAAA' "${f}"; then
        echo "${u}"
        return 0
      fi
    done
  done
  return 1
}

if [[ "${mode}" == --check ]]; then
  ok()   { printf 'OK    %s\n' "$1"; }
  bad()  { printf 'FAIL  %s\n' "$1"; }
  note() { printf 'note  %s\n' "$1"; }

  # Debian 13 on every host: Debian itself on the VMs, and Raspberry Pi OS,
  # which is Debian 13 with the Pi's own archive beside it, on the Pis (the
  # estate's AGENTS.md, section 6). The floors, the baseline and Docker's
  # packages are all trixie's.
  os="$(. /etc/os-release 2>/dev/null && printf '%s|%s|%s' "${ID:-}" "${VERSION_CODENAME:-}" "${PRETTY_NAME:-}")"
  IFS='|' read -r os_id os_codename os_name <<<"${os}"
  if [[ "${os_id}" == debian && "${os_codename}" == trixie ]]; then
    if raspberry_pi_os; then
      ok "Raspberry Pi OS on Debian 13 (trixie), as the estate's Pis run"
    else
      ok "Debian 13 (trixie), as the estate's VMs run"
    fi
  else
    bad "this host runs ${os_name:-a system /etc/os-release does not name}, where every host in the estate runs Debian 13 (trixie), whose packages, floors and Docker repository the scripts hold it to"
  fi

  if [[ ! -x "${SSHD}" ]]; then
    note "no SSH server here, so there are no SSH logins to hold to a key"
  elif ! effective="$("${SSHD}" -T 2>/dev/null)"; then
    bad "sshd -T could not read the SSH server's configuration, so how it lets anyone in is unknown - sshd -t says why"
  else
    wrong=()
    for want in "passwordauthentication no" "kbdinteractiveauthentication no" "permitrootlogin no"; do
      grep -qx "${want}" <<<"${effective}" || wrong+=("$(grep -m1 "^${want% *} " <<<"${effective}")")
    done
    taken="$(printf '%s, ' "${wrong[@]}")"
    taken="${taken%, }"
    if (( ${#wrong[@]} == 0 )); then
      ok "SSH takes keys alone: no passwords, no keyboard-interactive logins and no root (sshd -T)"
    elif [[ ! -e "${DROPIN}" ]] && ! keyed_account >/dev/null; then
      bad "SSH still takes ${taken}: no account that can sudo has a key in authorized_keys, so the baseline left it - put yours in ADMIN_SSH_KEYS in .env, then setup's host step again"
    else
      bad "SSH still takes ${taken} - an earlier file in /etc/ssh/sshd_config.d or a Match block decides it; sshd -T shows which"
    fi
  fi

  if ! dpkg-query -W -f '${Status}' unattended-upgrades 2>/dev/null | grep -q 'ok installed'; then
    bad "unattended-upgrades is not installed: security updates wait for a person - make setup's host step installs it"
  else
    eval "$(apt-config shell lists APT::Periodic::Update-Package-Lists runs APT::Periodic::Unattended-Upgrade)"
    if [[ "${lists:-0}" == 0 || "${runs:-0}" == 0 ]]; then
      bad "unattended-upgrades is installed and switched off (APT::Periodic::Unattended-Upgrade '${runs:-0}') - make setup's host step switches it on"
    elif [[ "$(systemctl is-enabled apt-daily-upgrade.timer 2>/dev/null)" != enabled ]]; then
      bad "apt-daily-upgrade.timer, which runs unattended-upgrades, is not enabled - systemctl enable --now apt-daily.timer apt-daily-upgrade.timer"
    elif [[ ! -e "${STAMP}" ]]; then
      if [[ -e "${UUCONF}" && $(( $(date +%s) - $(stat -c %Y "${UUCONF}") )) -lt 172800 ]]; then
        note "unattended-upgrades has not finished a run yet, and was set up less than two days ago"
      else
        bad "unattended-upgrades has never finished a run - journalctl -u apt-daily-upgrade.service says why"
      fi
    else
      hours=$(( ($(date +%s) - $(stat -c %Y "${STAMP}")) / 3600 ))
      # Daily at 06:00, up to an hour late (apt-daily-upgrade.timer), so two
      # days and two hours is a run missed twice.
      if (( hours < 50 )); then
        ok "unattended-upgrades last finished a run ${hours}h ago"
      else
        bad "unattended-upgrades last finished a run ${hours}h ago: security updates have stopped - journalctl -u apt-daily-upgrade.service says why"
      fi
    fi
  fi

  if [[ -e /run/reboot-required ]]; then
    days=$(( ($(date +%s) - $(stat -c %Y /run/reboot-required)) / 86400 ))
    pkgs="$(sort -u /run/reboot-required.pkgs 2>/dev/null | paste -sd ' ')"
    what="a reboot has been needed for ${days} day(s), for ${pkgs:-an upgrade}"
    if [[ -n "${reboot_at}" ]] && (( days >= 2 )); then
      bad "${what}, and HOST_REBOOT_TIME (${reboot_at}) has passed without one - journalctl -u unattended-upgrades says why"
    elif [[ -z "${reboot_at}" ]] && (( days >= 7 )); then
      bad "${what}: what it fixed is not running until the host restarts - reboot it, or set HOST_REBOOT_TIME"
    else
      note "${what}${reboot_at:+; due at ${reboot_at}}"
    fi
  fi

  "${TOOLS}/sudo-rs.sh" --check
  exit 0
fi

# --- apply ---------------------------------------------------------------------
if ! dpkg-query -W -f '${Status}' unattended-upgrades 2>/dev/null | grep -q 'ok installed'; then
  echo "Installing unattended-upgrades"
  export DEBIAN_FRONTEND=noninteractive
  apt-get install -y -q --no-install-recommends unattended-upgrades >/dev/null 2>&1 ||
    { apt-get update -q >/dev/null && apt-get install -y -q --no-install-recommends unattended-upgrades >/dev/null; } ||
    { echo "Could not install unattended-upgrades: apt-get install unattended-upgrades says why." >&2; exit 1; }
fi

# After the package's 50unattended-upgrades and the 20auto-upgrades its
# configuration writes, so what is set here holds; an origin listed here is
# added to the package's, which apt.conf(5) keeps when a scope is reopened.
reboot=false
[[ -n "${reboot_at}" ]] && reboot=true
tmp="$(mktemp "${UUCONF}.XXXXXX")"
{
  echo "// Written by tools/host-baseline.sh from ${dir}/.env, and again at each"
  echo "// run of setup's host step: set HOST_REBOOT_TIME there, not here."
  echo 'APT::Periodic::Update-Package-Lists "1";'
  echo 'APT::Periodic::Unattended-Upgrade "1";'
  echo "Unattended-Upgrade::Automatic-Reboot \"${reboot}\";"
  [[ -z "${reboot_at}" ]] || echo "Unattended-Upgrade::Automatic-Reboot-Time \"${reboot_at}\";"
  if raspberry_pi_os; then
    echo '// The Raspberry Pi archive alone carries the kernel and the firmware.'
    # shellcheck disable=SC2016  # expanded by unattended-upgrades, not here
    echo 'Unattended-Upgrade::Origins-Pattern { "origin=Raspberry Pi Foundation,codename=${distro_codename},label=Raspberry Pi Foundation"; };'
  fi
} >"${tmp}"
chmod 0644 "${tmp}"
mv -f "${tmp}" "${UUCONF}"
systemctl enable --now apt-daily.timer apt-daily-upgrade.timer >/dev/null 2>&1 ||
  echo "note: could not enable apt-daily-upgrade.timer, which runs unattended-upgrades" >&2
if [[ -n "${reboot_at}" ]]; then
  echo "Security updates: daily and unattended; a reboot they need at ${reboot_at} (HOST_REBOOT_TIME, from ${reboot_from})."
else
  echo "Security updates: daily and unattended; a reboot they need waits for a person (HOST_REBOOT_TIME)."
fi

# sudo-rs in sudo's place, before SSH, whose part can end the script early.
# A policy sudo-rs cannot read cleanly leaves sudo as it is, and the step goes
# on, as SSH waits below for a key. Only a switch that could not put the
# original back stops it.
"${TOOLS}/sudo-rs.sh"
case $? in
  0) ;;
  1) echo "WARNING: make smoke fails until sudo is sudo-rs and reads the policy cleanly." >&2 ;;
  *) exit 1 ;;
esac

if [[ ! -x "${SSHD}" ]]; then
  echo "No SSH server here: nothing to hold to a key."
  exit 0
fi
# ADMIN_SSH_KEYS, for the account that ran this through sudo: each key
# checked as ssh-keygen reads a .pub file, then added to that account's
# authorized_keys if it is not there, owner and modes as sshd's StrictModes
# asks, removing nothing. Neither file may be a link, which root here would
# write through.
admin_keys="$(env_value ADMIN_SSH_KEYS)"
if [[ -n "${admin_keys}" ]]; then
  owner="${SUDO_USER:-}"
  if [[ -z "${owner}" || "${owner}" == root ]]; then
    echo "ADMIN_SSH_KEYS is set, but this was not run through sudo from your own account, so there is" >&2
    echo "no account to give the keys to: run setup, or sudo ./scripts/host-prep.sh, as yourself." >&2
    exit 1
  fi
  home="$(getent passwd "${owner}" | cut -d: -f6)"
  group="$(id -gn "${owner}")"
  ssh_dir="${home}/.ssh"
  ak="${ssh_dir}/authorized_keys"
  if [[ -z "${home}" || ! -d "${home}" || -L "${ssh_dir}" || -L "${ak}" ]]; then
    echo "${owner}'s home is missing, or ${ssh_dir} or ${ak} is a link: no key was added." >&2
    exit 1
  fi
  IFS='|' read -r -a wanted <<<"${admin_keys}"
  checked=()
  for key in "${wanted[@]}"; do
    key="$(sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' <<<"${key}")"
    [[ -n "${key}" ]] || continue
    if [[ ! "${key}" =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)\ AAAA[0-9A-Za-z+/]+=*(\ [^|]*)?$ ]] ||
       ! ssh-keygen -l -f /dev/stdin <<<"${key}" >/dev/null 2>&1; then
      echo "ADMIN_SSH_KEYS holds '${key:0:32}...', which is not a public key as a .pub file holds one:" >&2
      echo "no key was added." >&2
      exit 1
    fi
    checked+=("${key}")
  done
  install -d -m 0700 -o "${owner}" -g "${group}" "${ssh_dir}"
  chown "${owner}:${group}" "${ssh_dir}"
  chmod 0700 "${ssh_dir}"
  [[ -e "${ak}" ]] || install -m 0600 -o "${owner}" -g "${group}" /dev/null "${ak}"
  # A last line with no newline would run into the first key added.
  [[ -s "${ak}" && -n "$(tail -c1 "${ak}")" ]] && printf '\n' >>"${ak}"
  added=0
  for key in "${checked[@]}"; do
    blob="$(cut -d' ' -f2 <<<"${key}")"
    grep -qE "(^|[[:space:]])${blob//+/\\+}([[:space:]]|$)" "${ak}" && continue
    printf '%s\n' "${key}" >>"${ak}"
    added=$((added + 1))
  done
  chown "${owner}:${group}" "${ak}"
  chmod 0600 "${ak}"
  echo "ADMIN_SSH_KEYS: ${added} of ${#checked[@]} key(s) added to ${owner}'s authorized_keys, the rest already there."
fi

if ! account="$(keyed_account)"; then
  echo "WARNING: no account that can sudo has an SSH key sshd would take, in a" >&2
  echo "         ~/.ssh/authorized_keys that only it can write, so password logins stay on" >&2
  echo "         rather than lock you out. Put your public key in ADMIN_SSH_KEYS in .env, or" >&2
  echo "         ssh-copy-id it, then run setup's host step again; make smoke fails until then." >&2
  exit 0
fi
tmp="$(mktemp "${DROPIN}.XXXXXX")"
cat >"${tmp}" <<'SSHD'
# Written by tools/host-baseline.sh at each run of setup's host step. First in
# sshd_config.d, which sshd_config includes before its own lines, because
# sshd takes the first value it reads for each (sshd_config(5)).
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
SSHD
chmod 0644 "${tmp}"
if cmp -s "${tmp}" "${DROPIN}"; then
  rm -f "${tmp}"
  echo "SSH: keys alone, as before (${account} holds one)."
  exit 0
fi
old="$(mktemp)"
err="$(mktemp)"
had=0
[[ -e "${DROPIN}" ]] && { cp -p "${DROPIN}" "${old}"; had=1; }
mv -f "${tmp}" "${DROPIN}"
if ! "${SSHD}" -t 2>"${err}"; then
  echo "sshd -t refused the configuration with ${DROPIN}, so it is put back as it was:" >&2
  sed 's/^/  /' "${err}" >&2
  if (( had )); then mv -f "${old}" "${DROPIN}"; else rm -f "${DROPIN}"; fi
  rm -f "${err}" "${old}"
  exit 1
fi
rm -f "${err}" "${old}"
# A reload keeps every session open, this one included.
systemctl try-reload-or-restart ssh.service >/dev/null 2>&1 ||
  echo "note: ssh.service did not reload; the new policy holds from its next start" >&2
echo "SSH: keys alone now - no passwords, no keyboard-interactive logins, no root (${account} holds a key)."
