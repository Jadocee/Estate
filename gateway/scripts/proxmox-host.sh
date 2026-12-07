#!/usr/bin/env bash
# The Proxmox host's own setup (docs/08-proxmox.md §6). No checkout runs on
# the host, so the script travels over SSH from the admin machine's, as root,
# the host's one account:
#
#   ssh root@<host> bash -s < gateway/scripts/proxmox-host.sh
#   ssh root@<host> bash -s -- --check < gateway/scripts/proxmox-host.sh
#
# Each run changes only what differs from this, and --check compares alone:
# - Proxmox's enterprise repositories off, as they refuse a host without a
#   subscription, and its no-subscription repository on.
# - Debian's trixie-backports as a source, pinned at 990 to OpenSSH alone, as
#   ../../tools/host-packages.sh pins it on every other host, and OpenSSH from
#   there, 10.6 or later, for its post-quantum host key.
# - unattended-upgrades for Debian's security suite, its point releases and
#   the backports' OpenSSH. Proxmox's own packages stay an upgrade by hand, as
#   one stops the guests.
# - The estate's SSH policy, with root's logins by key alone, written only
#   while root's authorized_keys holds a key it takes, and taken back if
#   sshd -t refuses it.
set -euo pipefail

mode=apply
case "${1:-}" in
  "") ;;
  --check) mode=check ;;
  *) echo "usage: proxmox-host.sh [--check]" >&2; exit 2 ;;
esac
[[ $EUID -eq 0 ]] || { echo "Run as root, as ssh root@ does." >&2; exit 1; }
command -v pveversion >/dev/null || { echo "This is no Proxmox host: pveversion is missing." >&2; exit 1; }
# shellcheck source=/dev/null
. /etc/os-release
codename="${VERSION_CODENAME:-}"
[[ "${codename}" == trixie ]] ||
  { echo "Proxmox here runs on Debian ${codename:-unknown}, and this script knows trixie, Proxmox VE 9's, alone." >&2; exit 1; }

SOURCES=/etc/apt/sources.list.d
NOSUB="${SOURCES}/proxmox.sources"
BP_SOURCE="${SOURCES}/debian-backports.sources"
BP_PIN=/etc/apt/preferences.d/selfhost-backports
UUCONF=/etc/apt/apt.conf.d/52selfhost-unattended-upgrades
DROPIN=/etc/ssh/sshd_config.d/00-selfhost.conf
AUTH_KEYS=/root/.ssh/authorized_keys
# tools/host-packages.txt's floor for OpenSSH, which tests/proxmox-host.sh
# holds this to.
SSH_FLOOR="1:10.6p2-1~bpo13+1"
SSH_PACKAGES=(openssh-server openssh-client openssh-sftp-server)
PQ_ALG=ssh-mldsa44-ed25519
PQ_KEY=/etc/ssh/ssh_host_mldsa44_ed25519_key
ED_KEY=/etc/ssh/ssh_host_ed25519_key
RSA_KEY=/etc/ssh/ssh_host_rsa_key
RSA_MIN=3072
KEX=mlkem768x25519-sha256,sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com
export DEBIAN_FRONTEND=noninteractive

failed=0
ok() { printf 'OK    %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*"; failed=1; }

debian_keyring() {
  local k=/usr/share/keyrings/debian-archive-keyring
  if [[ -e "${k}.pgp" || ! -e "${k}.gpg" ]]; then echo "${k}.pgp"; else echo "${k}.gpg"; fi
}

nosub_text() {
  cat <<EOF
# Written by gateway/scripts/proxmox-host.sh: Proxmox's repository for hosts
# without a subscription (docs/08-proxmox.md §6).
Types: deb
URIs: http://download.proxmox.com/debian/pve
Suites: ${codename}
Components: pve-no-subscription
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
EOF
}

backports_text() {
  cat <<EOF
# Written by gateway/scripts/proxmox-host.sh: Debian's backports, from which
# the pin beside it in preferences.d takes OpenSSH alone.
Types: deb
URIs: http://deb.debian.org/debian/
Suites: ${codename}-backports
Components: main
Signed-By: $(debian_keyring)
EOF
}

pin_text() {
  cat <<EOF
# Written by gateway/scripts/proxmox-host.sh: OpenSSH from ${codename}-backports
# at 990, which every build of theirs newer than the release's wins. The
# suite's NotAutomatic keeps the rest of it out of apt's reach.
Package: src:openssh
Pin: release n=${codename}-backports
Pin-Priority: 990
EOF
}

uu_text() {
  cat <<'EOF'
// Written by gateway/scripts/proxmox-host.sh: Debian's own origins, which
// 50unattended-upgrades names, and the backports' OpenSSH. Proxmox's
// packages are upgraded by hand, as an upgrade stops the guests.
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Origins-Pattern {
        "origin=Debian Backports,codename=${distro_codename}-backports,label=Debian Backports";
};
EOF
}

pq_host_key() { ssh -Q HostKeyAlgorithms 2>/dev/null | grep -qx "${PQ_ALG}"; }

# The host's RSA key's bits, or 0 without one.
rsa_bits() {
  local l
  l="$(ssh-keygen -l -f "${RSA_KEY}.pub" 2>/dev/null)" || { echo 0; return; }
  echo "${l%% *}"
}

policy_text() {
  local algs="ssh-ed25519" keys=("${ED_KEY}")
  if pq_host_key; then algs="${PQ_ALG},${algs}"; keys=("${PQ_KEY}" "${keys[@]}"); fi
  if (( $(rsa_bits) >= RSA_MIN )); then algs="${algs},rsa-sha2-512,rsa-sha2-256"; keys+=("${RSA_KEY}"); fi
  cat <<EOF
# Written by gateway/scripts/proxmox-host.sh. First in sshd_config.d, which
# sshd_config includes before its own lines, as sshd takes the first value
# it reads for each. The estate's policy (docs/03-security.md, SSH on every
# host), with root's logins by key, as root is this host's one account.
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
AuthenticationMethods publickey
AuthorizedKeysFile .ssh/authorized_keys
KexAlgorithms ${KEX}
Ciphers aes256-gcm@openssh.com,aes128-gcm@openssh.com
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com
Compression no
HostKeyAlgorithms ${algs}
EOF
  printf 'HostKey %s\n' "${keys[@]}"
  cat <<EOF
RequiredRSASize ${RSA_MIN}
X11Forwarding no
MaxAuthTries 3
LoginGraceTime 30
LogLevel VERBOSE
EOF
}

# The keys in root's authorized_keys that the policy takes.
root_keys() {
  local bits rest kind n=0
  [[ -s "${AUTH_KEYS}" ]] || { echo 0; return; }
  while read -r bits _ rest; do
    kind="${rest##*(}"; kind="${kind%)}"
    case "${kind}" in
      MLDSA44-ED25519 | ED25519 | ED25519-SK | ECDSA | ECDSA-SK) n=$((n + 1)) ;;
      RSA) (( bits >= RSA_MIN )) && n=$((n + 1)) ;;
    esac
  done < <(ssh-keygen -l -f "${AUTH_KEYS}" 2>/dev/null)
  echo "${n}"
}

# The stanzas of Proxmox's enterprise repositories left on, file by file.
enterprise_on() {
  local f
  for f in "${SOURCES}"/*.sources; do
    [[ -e "${f}" ]] || continue
    awk -v f="${f}" '
      function flush() { if (ent && !off) print f; ent = 0; off = 0 }
      /^[ \t]*$/ { flush(); next }
      /^URIs:.*enterprise\.proxmox\.com/ { ent = 1 }
      /^Enabled:[ \t]*(no|false)[ \t]*$/ { off = 1 }
      END { flush() }' "${f}"
  done
  for f in "${SOURCES}"/*.list /etc/apt/sources.list; do
    [[ -e "${f}" ]] || continue
    grep -qE '^[[:space:]]*deb[[:space:]].*enterprise\.proxmox\.com' "${f}" && echo "${f}"
  done
  return 0
}

nosub_on() {
  local f
  for f in "${SOURCES}"/*.sources; do
    [[ -e "${f}" ]] || continue
    awk '
      function flush() { if (ns && !off) found = 1; ns = 0; off = 0 }
      /^[ \t]*$/ { flush(); next }
      /^Components:.*pve-no-subscription/ { ns = 1 }
      /^Enabled:[ \t]*(no|false)[ \t]*$/ { off = 1 }
      END { flush(); exit !found }' "${f}" && return 0
  done
  grep -qsE '^[[:space:]]*deb[[:space:]].*pve-no-subscription' "${SOURCES}"/*.list /etc/apt/sources.list
}

same() { [[ -f "$1" ]] && cmp -s "$1" <(printf '%s\n' "$2"); }

put_file() {
  local path="$1" text="$2" tmp
  same "${path}" "${text}" && return 1
  tmp="$(mktemp "${path}.XXXXXX")"
  printf '%s\n' "${text}" >"${tmp}"
  chmod 0644 "${tmp}"
  mv -f "${tmp}" "${path}"
  echo "Wrote ${path}."
}

openssh_version() { dpkg-query -W -f='${Version}' openssh-server 2>/dev/null || true; }

effective() { sshd -T 2>/dev/null | sed 's/^[^ ]*/\L&/'; }

if [[ "${mode}" == check ]]; then
  left="$(enterprise_on | sort -u | tr '\n' ' ')"
  if [[ -n "${left}" ]]; then bad "Proxmox's enterprise repositories are on in ${left% }: without a subscription they refuse every update"
  else ok "Proxmox's enterprise repositories are off"; fi
  if nosub_on; then ok "Proxmox's no-subscription repository is on"
  else bad "Proxmox's no-subscription repository is not on, so Proxmox's packages get no updates"; fi
  if same "${BP_SOURCE}" "$(backports_text)" && same "${BP_PIN}" "$(pin_text)"; then
    ok "Debian's ${codename}-backports is a source, pinned to OpenSSH alone"
  else
    bad "${BP_SOURCE} or ${BP_PIN} is not as this script writes it"
  fi
  have="$(openssh_version)"
  if [[ -n "${have}" ]] && dpkg --compare-versions "${have}" ge "${SSH_FLOOR}"; then
    ok "openssh-server ${have}, at or above ${SSH_FLOOR}"
  else
    bad "openssh-server ${have:-is not installed}, below ${SSH_FLOOR}: this script without --check installs it from the backports"
  fi
  if dpkg-query -W -f='${Status}' unattended-upgrades 2>/dev/null | grep -q 'ok installed' && same "${UUCONF}" "$(uu_text)"; then
    ok "unattended-upgrades installed, with ${UUCONF}"
  else
    bad "unattended-upgrades is not installed, or ${UUCONF} is not as this script writes it"
  fi
  if same "${DROPIN}" "$(policy_text)"; then ok "${DROPIN} holds the estate's policy"
  else bad "${DROPIN} is not the estate's policy for this host's keys"; fi
  if pq_host_key && [[ ! -s "${PQ_KEY}" ]]; then bad "${PQ_KEY} is missing"; fi
  conf="$(effective)"
  for want in "passwordauthentication no" "kbdinteractiveauthentication no" "compression no" "kexalgorithms ${KEX}" \
              "hostkeyalgorithms $(policy_text | sed -n 's/^HostKeyAlgorithms //p')"; do
    grep -qxF -- "${want}" <<<"${conf}" || bad "sshd -T does not say ${want}: another file in /etc/ssh sets it first"
  done
  grep -qxE 'permitrootlogin (prohibit-password|without-password)' <<<"${conf}" ||
    bad "sshd -T does not say permitrootlogin prohibit-password"
  if (( $(root_keys) == 0 )); then bad "root's ${AUTH_KEYS} holds no key the policy takes, so nobody can log in over SSH"; fi
  (( failed == 0 )) && ok "SSH holds the estate's policy (sshd -T)"
  exit "${failed}"
fi

# --- apply -------------------------------------------------------------------
changed=0
for f in $(enterprise_on | sort -u); do
  if [[ "${f}" == *.sources ]]; then
    tmp="$(mktemp "${f}.XXXXXX")"
    awk '
      function flush(  i, l) {
        for (i = 1; i <= n; i++) {
          l = buf[i]
          if (ent && l ~ /^Enabled:/) { l = "Enabled: no"; seen = 1 }
          print l
        }
        if (n && ent && !seen) print "Enabled: no"
        n = 0; ent = 0; seen = 0
      }
      /^[ \t]*$/ { flush(); print; next }
      { buf[++n] = $0; if ($0 ~ /^URIs:.*enterprise\.proxmox\.com/) ent = 1 }
      END { flush() }' "${f}" >"${tmp}"
    chmod --reference="${f}" "${tmp}"
    mv -f "${tmp}" "${f}"
  else
    sed -i -E 's/^([[:space:]]*deb[[:space:]].*enterprise\.proxmox\.com)/# \1/' "${f}"
  fi
  echo "Turned Proxmox's enterprise repository off in ${f}."
  changed=1
done
if ! nosub_on; then put_file "${NOSUB}" "$(nosub_text)" && changed=1; fi
[[ -e "$(debian_keyring)" ]] || { echo "Debian's archive key, $(debian_keyring), is missing." >&2; exit 1; }
put_file "${BP_SOURCE}" "$(backports_text)" && changed=1
put_file "${BP_PIN}" "$(pin_text)" && changed=1
put_file "${UUCONF}" "$(uu_text)" && changed=1

apt-get update -qq || { echo "apt-get update failed: the sources above are as written, and nothing was installed." >&2; exit 1; }
have="$(openssh_version)"
if ! dpkg-query -W -f='${Status}' unattended-upgrades 2>/dev/null | grep -q 'ok installed' ||
   [[ -z "${have}" ]] || ! dpkg --compare-versions "${have}" ge "${SSH_FLOOR}"; then
  apt-get install -y -qq --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
    unattended-upgrades "${SSH_PACKAGES[@]}" >/dev/null
  have="$(openssh_version)"
  dpkg --compare-versions "${have}" ge "${SSH_FLOOR}" ||
    { echo "openssh-server is ${have} after the install, below ${SSH_FLOOR}: is ${codename}-backports reachable?" >&2; exit 1; }
  echo "OpenSSH ${have} and unattended-upgrades installed."
fi

if pq_host_key && ! ssh-keygen -l -f "${PQ_KEY}" 2>/dev/null | grep -q '(MLDSA44-ED25519)$'; then
  rm -f "${PQ_KEY:?}" "${PQ_KEY:?}.pub"
  ssh-keygen -q -t mldsa44-ed25519 -N '' -C "root@$(hostname)" -f "${PQ_KEY}"
  echo "Made the post-quantum host key, ${PQ_KEY}."
fi
[[ -s "${ED_KEY}" ]] || { ssh-keygen -q -t ed25519 -N '' -C "root@$(hostname)" -f "${ED_KEY}"; echo "Made ${ED_KEY}."; }

policy="$(policy_text)"
if ! same "${DROPIN}" "${policy}"; then
  if (( $(root_keys) == 0 )); then
    echo "Root's ${AUTH_KEYS} holds no key the policy takes (ML-DSA-44, Ed25519, ECDSA or RSA of ${RSA_MIN} bits or more)," >&2
    echo "so SSH stays as it is. From the admin machine: ssh-copy-id root@<host>, then run this again." >&2
    exit 1
  fi
  backup=""
  if [[ -e "${DROPIN}" ]]; then backup="$(mktemp /root/.00-selfhost.conf.XXXXXX)"; cp -p "${DROPIN}" "${backup}"; fi
  put_file "${DROPIN}" "${policy}" >/dev/null
  if ! out="$(sshd -t 2>&1)"; then
    if [[ -n "${backup}" ]]; then mv -f "${backup}" "${DROPIN}"; else rm -f "${DROPIN:?}"; fi
    echo "sshd -t refused the policy, so the earlier one is back:" >&2
    printf '%s\n' "${out}" | sed 's/^/  /' >&2
    exit 1
  fi
  [[ -z "${backup}" ]] || rm -f "${backup:?}"
  systemctl reload ssh.service
  echo "SSH holds the estate's policy. Log in afresh from another terminal before closing this one."
  changed=1
fi
(( changed )) || echo "Nothing to change: the host is as this script leaves it."

echo
echo "The host keys, as a known_hosts file takes them after the host's name:"
for k in "${PQ_KEY}" "${ED_KEY}"; do
  [[ -s "${k}.pub" ]] && printf '  %s\n' "$(cut -d' ' -f1,2 "${k}.pub")"
done
if pq_host_key; then
  echo "To hold this host to the post-quantum one, put under its Host in ~/.ssh/config:"
  echo "  HostKeyAlgorithms ^${PQ_ALG}"
fi
