#!/usr/bin/env bash
# shellcheck disable=SC2016  # expanded in the container's shells, not here
# gateway/scripts/proxmox-host.sh run in a Debian 13 container dressed as a
# fresh Proxmox VE 9 host: its enterprise repositories on, trixie's OpenSSH
# running, root's authorized_keys a link into /etc/pve and pveversion
# answering. The run takes the script as the host would over SSH, without a
# key and then with one, reads back what it wrote, logs in against the
# policy, plants the faults --check must name and one sshd -t refuses. Each
# case states what it expects, and the run exits 1 if any does not hold. Run
# it when the script changes or OpenSSH's floor moves (the estate's
# AGENTS.md, section 6).
#
#   tests/proxmox-host.sh    needs Podman, or Docker, Debian's archive and
#                            Proxmox's no-subscription repository over HTTP,
#                            and Proxmox's archive key over HTTPS
#
# The key is fetched here and checked against the checksum Proxmox's
# Package_Repositories page gives, then handed to the container read only.
# The container runs on the host's network so that a proxy the caller's
# environment names is reachable, and its sshd listens on 127.0.0.1:22423.
set -uo pipefail

IMAGE="docker.io/library/debian:trixie@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2"
KEY_URL="https://enterprise.proxmox.com/debian/proxmox-archive-keyring-trixie.gpg"
KEY_SHA256="136673be77aba35dcce385b28737689ad64fd785a797e57897589aed08db6e45"

if [[ "${1:-}" != --inside ]]; then
  ROOT="$(cd "$(dirname "$0")/.." && pwd)"
  engine="$(command -v podman || command -v docker)" ||
    { echo "Neither Podman nor Docker is installed here." >&2; exit 2; }
  keydir="$(mktemp -d)"
  trap 'rm -rf "${keydir:?}"' EXIT
  curl -fsS -o "${keydir}/proxmox-archive-keyring.gpg" "${KEY_URL}" ||
    { echo "Proxmox's archive key could not be fetched from ${KEY_URL}." >&2; exit 2; }
  [[ "$(sha256sum "${keydir}/proxmox-archive-keyring.gpg" | cut -d' ' -f1)" == "${KEY_SHA256}" ]] ||
    { echo "Proxmox's archive key is not the one its page names (sha256 ${KEY_SHA256})." >&2; exit 2; }
  "${engine}" run --rm --network host -e HTTP_PROXY -e HTTPS_PROXY -e NO_PROXY \
    -e http_proxy -e https_proxy -e no_proxy -v "${ROOT}:/tree:ro" -v "${keydir}:/pvekey:ro" "${IMAGE}" \
    bash /tree/tests/proxmox-host.sh --inside
  exit $?
fi

# --- inside the container, as root -------------------------------------------
S=/tree/gateway/scripts/proxmox-host.sh
D=/etc/apt/sources.list.d
DROPIN=/etc/ssh/sshd_config.d/00-selfhost.conf
passed=0
failed=0
section() { printf '\n== %s\n' "$1"; }
expect() {
  local what="$1"
  shift
  if "$@"; then
    passed=$((passed + 1)); printf 'PASS  %s\n' "${what}"
  else
    failed=$((failed + 1)); printf 'FAIL  %s\n' "${what}"
    [[ -z "${out:-}" ]] || tail -n 15 <<<"${out}" | sed 's/^/      | /'
  fi
}
has() { grep -qF -- "$2" <<<"$1"; }
lacks() { ! grep -qF -- "$2" <<<"$1"; }
# The script as the admin machine sends it: bash -s, the script on stdin.
apply() { bash -s "$@" <"${S}" 2>&1; }
up() { local p; p="$(cat /run/sshd.pid 2>/dev/null)"; [[ -n "${p}" ]] && kill -0 "${p}" 2>/dev/null; }
login() {
  timeout 60 ssh -p 22423 -i /keys/admin -o IdentitiesOnly=yes -o BatchMode=yes -o UserKnownHostsFile=/tmp/known_hosts \
    -o StrictHostKeyChecking=yes "$@" root@127.0.0.1 true 2>&1
}
sums() { sha256sum "${D}"/* /etc/apt/preferences.d/selfhost-backports /etc/apt/apt.conf.d/52selfhost-unattended-upgrades "${DROPIN}" 2>/dev/null; }

export DEBIAN_FRONTEND=noninteractive
printf '#!/bin/sh\nexit 101\n' >/usr/sbin/policy-rc.d
chmod 0755 /usr/sbin/policy-rc.d
apt-get update -qq >/dev/null 2>&1 || { echo "apt-get update failed: is Debian's archive reachable?"; exit 2; }
apt-get install -y -qq --no-install-recommends openssh-server openssh-client >/dev/null 2>&1 ||
  { echo "apt-get could not install trixie's OpenSSH"; exit 2; }
# ssh.service as systemd would run it, for the script's reload.
cat >/usr/local/sbin/systemctl <<'STUB'
#!/bin/bash
p="$(cat /run/sshd.pid 2>/dev/null)"
case "$1" in
  reload) [[ -n "${p}" ]] && kill -HUP "${p}" && sleep 2 ;;
  *) echo "systemctl $*: not in this test" >&2; exit 1 ;;
esac
STUB
chmod 0755 /usr/local/sbin/systemctl
printf 'Port 22423\nListenAddress 127.0.0.1\nPidFile /run/sshd.pid\n' >/etc/ssh/sshd_config.d/zz-test.conf
mkdir -p /run/sshd && /usr/sbin/sshd

section "1. refused where Proxmox is not"
out="$(apply)"; rc=$?
expect "exit 1" test "${rc}" -eq 1
expect "... saying why" has "${out}" "This is no Proxmox host"

# A fresh Proxmox VE 9 host, as far as the script can tell.
printf '#!/bin/sh\necho "pve-manager/9.1.2/0000000000000000 (running kernel: 6.17.2-1-pve)"\n' >/usr/local/bin/pveversion
chmod 0755 /usr/local/bin/pveversion
install -m 0644 /pvekey/proxmox-archive-keyring.gpg /usr/share/keyrings/proxmox-archive-keyring.gpg
cat >"${D}/pve-enterprise.sources" <<'EOF'
Types: deb
URIs: https://enterprise.proxmox.com/debian/pve
Suites: trixie
Components: pve-enterprise
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
EOF
cat >"${D}/ceph.sources" <<'EOF'
Types: deb
URIs: https://enterprise.proxmox.com/debian/ceph-squid
Suites: trixie
Components: enterprise
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
EOF
printf 'deb https://enterprise.proxmox.com/debian/pve trixie pve-enterprise\n' >"${D}/pve-old.list"
mkdir -p /etc/pve/priv /root/.ssh /keys
: >/etc/pve/priv/authorized_keys
ln -sf /etc/pve/priv/authorized_keys /root/.ssh/authorized_keys
ssh-keygen -q -t ed25519 -N '' -C admin@test -f /keys/admin

section "2. no key for root yet"
expect "trixie's OpenSSH 10.0 running before" test "$(dpkg-query -W -f='${Version}' openssh-server)" = "1:10.0p1-7+deb13u4"
out="$(apply)"; rc=$?
expect "exit 1" test "${rc}" -eq 1
expect "... saying why, and what to run" has "${out}" "ssh-copy-id root@<host>"
expect "... no policy written" test ! -e "${DROPIN}"
expect "the enterprise repository off" grep -qx 'Enabled: no' "${D}/pve-enterprise.sources"
expect "... and Ceph's" grep -qx 'Enabled: no' "${D}/ceph.sources"
expect "... and a .list's line commented out" grep -qx '# deb https://enterprise.proxmox.com/debian/pve trixie pve-enterprise' "${D}/pve-old.list"
expect "the no-subscription repository on" grep -qx 'Components: pve-no-subscription' "${D}/proxmox.sources"
expect "the backports and their pin" grep -qx 'Package: src:openssh' /etc/apt/preferences.d/selfhost-backports
have="$(dpkg-query -W -f='${Version}' openssh-server)"
echo "openssh-server ${have}"
expect "OpenSSH from the backports, 10.6 or later" dpkg --compare-versions "${have}" ge "1:10.6p2-1~bpo13+1"
expect "... and the client and sftp server with it" test "$(dpkg-query -W -f='${Version}\n' openssh-client openssh-sftp-server | sort -u | wc -l)" -eq 1
out="$(apt list --installed 2>/dev/null | grep 'trixie-backports')"
expect "nothing else from the backports" test -z "$(grep -v '^openssh-' <<<"${out}")"
expect "unattended-upgrades installed" dpkg-query -W unattended-upgrades
out="$(unattended-upgrade --dry-run --debug 2>&1 | grep 'Allowed origins')"
expect "... allowing the backports' OpenSSH" has "${out}" "origin=Debian Backports,codename=trixie-backports,label=Debian Backports"
expect "... and Debian's security suite" has "${out}" "label=Debian-Security"
expect "the post-quantum host key made" ssh-keygen -l -f /etc/ssh/ssh_host_mldsa44_ed25519_key.pub

section "3. with root's key"
cat /keys/admin.pub >>/etc/pve/priv/authorized_keys
out="$(apply)"; rc=$?
expect "exit 0" test "${rc}" -eq 0
expect "... the policy written" has "${out}" "SSH holds the estate's policy"
expect "... the post-quantum host key first" grep -qx 'HostKeyAlgorithms ssh-mldsa44-ed25519,ssh-ed25519,rsa-sha2-512,rsa-sha2-256' "${DROPIN}"
expect "... no compression" grep -qx 'Compression no' "${DROPIN}"
expect "... root by key alone" grep -qx 'PermitRootLogin prohibit-password' "${DROPIN}"
expect "sshd -t takes it" sshd -t
expect "sshd still up" up
awk '/known_hosts file takes them/{p=1; next} p && /^  ssh-/{print "[127.0.0.1]:22423", $1, $2}' <<<"${out}" >/tmp/known_hosts
expect "the host keys printed, post-quantum and Ed25519" test "$(wc -l </tmp/known_hosts)" -eq 2
out="$(login -o HostKeyAlgorithms=ssh-mldsa44-ed25519 -v)"
expect "root logs in, the host signing with ML-DSA-44 and Ed25519" has "${out}" "Server host key: ssh-mldsa44-ed25519"
expect "... over ML-KEM with X25519" has "${out}" "kex: algorithm: mlkem768x25519-sha256"
out="$(login -o HostKeyAlgorithms=ssh-ed25519 -o Compression=yes -v)"
expect "a client that asks for compression gets none" has "${out}" "compression: none"
out="$(login -o HostKeyAlgorithms=ecdsa-sha2-nistp256 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)"
expect "an ECDSA host key not offered" has "${out}" "no matching host key type found"
out="$(timeout 30 ssh -p 22423 -o BatchMode=yes -o PreferredAuthentications=password -o StrictHostKeyChecking=no \
       -o UserKnownHostsFile=/dev/null root@127.0.0.1 true 2>&1)"
expect "a password not offered" has "${out}" "Permission denied (publickey)"

section "4. again, and --check"
before="$(sums)"
out="$(apply)"; rc=$?
expect "exit 0" test "${rc}" -eq 0
expect "... nothing to change" has "${out}" "Nothing to change"
expect "... every file as it was" test "${before}" = "$(sums)"
out="$(apply -- --check)"; rc=$?
expect "--check: exit 0" test "${rc}" -eq 0
expect "... no FAIL" lacks "${out}" "FAIL"
expect "... OpenSSH at its floor" has "${out}" "at or above 1:10.6p2-1~bpo13+1"
floor="$(awk '$1 == "backports" && $2 == "openssh-server" {sub(/^>=/, "", $3); print $3}' /tree/tools/host-packages.txt)"
expect "the script's floor is tools/host-packages.txt's" grep -qxF "SSH_FLOOR=\"${floor}\"" "${S}"

section "5. what --check names"
sed -i 's/^Enabled: no$/Enabled: yes/' "${D}/pve-enterprise.sources"
out="$(apply -- --check)"; rc=$?
expect "the enterprise repository back on: exit 1" test "${rc}" -eq 1
expect "... naming its file" has "${out}" "on in ${D}/pve-enterprise.sources"
out="$(apply)"
expect "... and the script turns it off again" grep -qx 'Enabled: no' "${D}/pve-enterprise.sources"
printf 'PasswordAuthentication yes\n' >/etc/ssh/sshd_config.d/0-early.conf
out="$(apply -- --check)"; rc=$?
expect "a file read first allowing passwords: exit 1" test "${rc}" -eq 1
expect "... naming the setting" has "${out}" "sshd -T does not say passwordauthentication no"
rm -f /etc/ssh/sshd_config.d/0-early.conf
: >/etc/pve/priv/authorized_keys
out="$(apply -- --check)"; rc=$?
expect "root's key gone: exit 1" test "${rc}" -eq 1
expect "... saying nobody can log in" has "${out}" "nobody can log in over SSH"
cat /keys/admin.pub >/etc/pve/priv/authorized_keys

section "6. a policy sshd -t refuses"
cp -p "${DROPIN}" /tmp/policy.before
printf 'MaxAuthTries 6\n' >>"${DROPIN}"
printf 'NoSuchOption yes\n' >/etc/ssh/sshd_config.d/zz-bad.conf
out="$(apply)"; rc=$?
expect "exit 1" test "${rc}" -eq 1
expect "... saying sshd -t refused it" has "${out}" "sshd -t refused the policy"
expect "... and the earlier policy back" grep -qx 'MaxAuthTries 6' "${DROPIN}"
rm -f /etc/ssh/sshd_config.d/zz-bad.conf
out="$(apply)"; rc=$?
expect "with the bad file gone: exit 0" test "${rc}" -eq 0
expect "... the policy as before the fault" cmp -s "${DROPIN}" /tmp/policy.before
out="$(login -o HostKeyAlgorithms=ssh-mldsa44-ed25519)"
expect "... and root logs in" test -z "${out}"

section "7. update notices and ALERT_URL"
# What the earlier runs left: the notice on, and no target to ALERT_URL.
expect "the daily update job's notice on" grep -qx 'notify: package-updates=always' /etc/pve/datacenter.cfg
out="$(apply -- --check)"
expect "--check notes the missing target" has "${out}" "NOTE  no target sends Proxmox's notifications to ALERT_URL"
printf 'keyboard: en-us\nnotify: package-updates=never,fencing=always\n' >/etc/pve/datacenter.cfg
out="$(apply -- --check)"; rc=$?
expect "the notice off again: exit 1" test "${rc}" -eq 1
expect "... naming the line" has "${out}" "does not say package-updates=always"
# The operator's own target and matcher, which the script must keep.
cat >/etc/pve/notifications.cfg <<'EOF'
gotify: phone
	server https://gotify.example

matcher: default-matcher
	comment Route all notifications to mail-to-root
	mode all
	target mail-to-root
EOF
printf 'gotify: phone\n\ttoken dG9rZW4=\n' >/etc/pve/priv/notifications.cfg
url='https://ntfy.example/topic-'"$(head -c 12 /dev/urandom | base64 | tr -d '/+=')"'?auth=x'
# As the admin machine sends it: the URL ahead of the script, on stdin.
with_url() { { printf 'ALERT_URL=%q\n' "$1"; cat "${S}"; } | bash -s "${@:2}" 2>&1; }
out="$(with_url 'http://ntfy.example/topic')"; rc=$?
expect "an ALERT_URL over http: exit 1" test "${rc}" -eq 1
expect "... saying why" has "${out}" "the form Proxmox's webhook takes"
expect "... nothing changed" grep -qx 'notify: package-updates=never,fencing=always' /etc/pve/datacenter.cfg
out="$(with_url "${url}")"; rc=$?
expect "with ALERT_URL: exit 0" test "${rc}" -eq 0
expect "... the notice on, the line's other key kept" grep -qx 'notify: fencing=always,package-updates=always' /etc/pve/datacenter.cfg
expect "... and the file's other lines" grep -qx 'keyboard: en-us' /etc/pve/datacenter.cfg
expect "... the webhook to the URL's host, the path a secret" grep -qxF $'\turl https://ntfy.example/{{ secrets.path }}' /etc/pve/notifications.cfg
expect "... the URL's path nowhere in the public file" lacks "$(cat /etc/pve/notifications.cfg)" "topic-"
secret="$(awk '/^webhook: selfhost-alert$/{p=1; next} p && /secret name=path,value=/{sub(/.*value=/, ""); print; exit}' /etc/pve/priv/notifications.cfg)"
expect "... the secret the path and query, in base64" test "$(base64 -d <<<"${secret}")" = "${url#https://ntfy.example/}"
expect "... the title and message as the body and header" test "$(grep -c 'e3sgbWVzc2FnZSB9fQ==\|name=Title,value=e3sgdGl0bGUgfX0=' /etc/pve/notifications.cfg)" -eq 2
expect "... a matcher with no rules, to the target" test "$(awk '/^matcher: selfhost-alert-every$/{p=1; next} /^$/{p=0} p' /etc/pve/notifications.cfg | tr -d '\t' | paste -sd '|')" = "comment Written by gateway/scripts/proxmox-host.sh: every notification to ALERT_URL|mode all|target selfhost-alert"
expect "... the operator's target and matcher kept" test "$(grep -c $'^gotify: phone$\\|^matcher: default-matcher$\\|^\ttarget mail-to-root$' /etc/pve/notifications.cfg)" -eq 3
expect "... and the operator's secret" grep -qxF $'\ttoken dG9rZW4=' /etc/pve/priv/notifications.cfg
before="$(sha256sum /etc/pve/datacenter.cfg /etc/pve/notifications.cfg /etc/pve/priv/notifications.cfg)"
out="$(with_url "${url}")"; rc=$?
expect "again: nothing to change" has "${out}" "Nothing to change"
expect "... each file as it was" test "${before}" = "$(sha256sum /etc/pve/datacenter.cfg /etc/pve/notifications.cfg /etc/pve/priv/notifications.cfg)"
out="$(apply)"; rc=$?
expect "without ALERT_URL: exit 0" test "${rc}" -eq 0
expect "... the target kept" grep -qx 'webhook: selfhost-alert' /etc/pve/notifications.cfg
out="$(apply -- --check)"; rc=$?
expect "--check: exit 0" test "${rc}" -eq 0
expect "... the target found" has "${out}" "OK    every notification goes to the webhook target selfhost-alert"
out="$(with_url "${url}" -- --check)"; rc=$?
expect "--check with the URL: exit 0, compared to it" has "${out}" "OK    every notification goes to ALERT_URL"
out="$(with_url 'https://ntfy.example/another' -- --check)"; rc=$?
expect "--check with another URL: exit 1" test "${rc}" -eq 1
out="$(with_url 'https://ntfy.example/another')"
expect "a new URL replaces the secret" test "$(base64 -d <<<"$(sed -n 's/.*secret name=path,value=//p' /etc/pve/priv/notifications.cfg)")" = another
expect "... one target and one matcher still" test "$(grep -c '^webhook: selfhost-alert$\|^matcher: selfhost-alert-every$' /etc/pve/notifications.cfg)" -eq 2

printf '\n%d passed, %d failed\n' "${passed}" "${failed}"
(( failed == 0 ))
