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
# /etc/hosts as the installer writes it, the node's name its address alone.
printf '127.0.0.1 localhost.localdomain localhost\n192.168.0.10 pve.home.arpa %s\n' "$(hostname)" >/etc/hosts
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
expect "... the kernel left to the machine, as this is a container" has "${out}" "NOTE  this host is a container, whose kernel is its machine's"
expect "... and no kernel settings written" test ! -e /etc/sysctl.d/60-selfhost-hardening.conf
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

section "8. over SSH, as the guide sends it"
remote() {
  timeout 120 ssh -p 22423 -i /keys/admin -o IdentitiesOnly=yes -o BatchMode=yes -o UserKnownHostsFile=/tmp/known_hosts \
    -o StrictHostKeyChecking=yes root@127.0.0.1 bash -s "$@" 2>&1
}
out="$(remote -- --check <"${S}")"; rc=$?
expect "ssh root@ bash -s -- --check: exit 0" test "${rc}" -eq 0
expect "... every check run" has "${out}" "OK    SSH holds the estate's policy (sshd -T)"
expect "... the node's address read" has "${out}" "is 192.168.0.10, the address Proxmox serves on"
out="$({ printf 'ALERT_URL=%q\n' 'https://ntfy.example/another'; cat "${S}"; } | remote -- --check)"; rc=$?
expect "ALERT_URL ahead of the script on the same stdin: exit 0" test "${rc}" -eq 0
expect "... compared to it" has "${out}" "OK    every notification goes to ALERT_URL"

section "9. the firewall"
FW=/etc/pve/firewall/cluster.fw
printf '#!/bin/sh\necho "Status: ${FW_STATUS:-enabled/running}"\n' >/usr/local/sbin/pve-firewall
chmod 0755 /usr/local/sbin/pve-firewall
from_admin() { SSH_CONNECTION='192.168.0.230 50022 192.168.0.10 22' bash -s "$@" <"${S}" 2>&1; }
body() { awk -v h="$1" 'index($0, "[") == 1 {p = (index($0, h) == 1); next} p && NF' "${FW}" | paste -sd'|'; }
out="$(apply -- --check)"; rc=$?
expect "--check, the firewall off: exit 0" test "${rc}" -eq 0
expect "... noting it" has "${out}" "NOTE  the firewall is off, so the web UI and SSH answer the whole LAN"
out="$(from_admin -- --firewall 192.168.0.0/24)"; rc=$?
expect "the whole LAN as the set: exit 1" test "${rc}" -eq 1
expect "... saying it is the LAN" has "${out}" "192.168.0.0/24 holds the host's own address, 192.168.0.10"
out="$(from_admin -- --firewall 192.168.0.224/28,192.168.0.256)"; rc=$?
expect "an entry no IPv4 address is: exit 1" has "${out}" "'192.168.0.256' is no IPv4 address or CIDR"
out="$(remote -- --firewall 192.168.0.224/28,192.168.0.2 <"${S}")"; rc=$?
expect "over SSH from 127.0.0.1, which the set does not hold: exit 1" test "${rc}" -eq 1
expect "... saying the next login would be refused" has "${out}" "This session comes from 127.0.0.1"
expect "... and nothing written" test ! -e "${FW}"
mkdir -p /etc/pve/firewall
# The operator's own options, alias, rule and group, which the script keeps.
cat >"${FW}" <<'EOF'
[OPTIONS]

policy_in: DROP
enable: 0

[ALIASES]

nas 192.168.0.30 # the NAS
local_network 192.168.0.0/24

[IPSET management]

192.168.0.0/24

[RULES]

IN ACCEPT -source nas -p tcp -dport 22 # the NAS backs up over SSH

[group web]

IN HTTPS(ACCEPT)
EOF
out="$(from_admin -- --firewall 192.168.0.224/28,192.168.0.2)"; rc=$?
expect "from ADMIN_SUBNET: exit 0" test "${rc}" -eq 0
expect "... saying so" has "${out}" "The firewall is on"
expect "... on, the other option kept" test "$(body '[OPTIONS]')" = "enable: 1|policy_in: DROP"
expect "... local_network the host alone, the other alias kept" test "$(body '[ALIASES]' | sed 's/ #[^|]*//g')" = "nas 192.168.0.30|local_network 192.168.0.10/32"
expect "... the management set the two entries" test "$(body '[IPSET management]')" = "192.168.0.224/28|192.168.0.2"
expect "... the rule and the group kept" test "$(body '[RULES]')|$(body '[group web]')" = "IN ACCEPT -source nas -p tcp -dport 22 # the NAS backs up over SSH|IN HTTPS(ACCEPT)"
before="$(sha256sum "${FW}")"
out="$(from_admin -- --firewall 192.168.0.224/28,192.168.0.2)"
expect "again: nothing to change" has "${out}" "Nothing to change"
expect "... the file as it was" test "${before}" = "$(sha256sum "${FW}")"
out="$(apply -- --firewall 192.168.0.224/28,192.168.0.2)"; rc=$?
expect "at the console, with no SSH session: exit 0, nothing to change" has "${out}" "Nothing to change"
out="$(apply -- --check --firewall 192.168.0.224/28,192.168.0.2)"; rc=$?
expect "--check --firewall: exit 0" test "${rc}" -eq 0
expect "... compared to the entries" has "${out}" "OK    the firewall is on, the web UI and SSH answering 192.168.0.224/28,192.168.0.2 alone"
out="$(apply -- --check)"; rc=$?
expect "--check alone: exit 0" has "${out}" "OK    the firewall is on, local_network this host alone and the management set 192.168.0.2,192.168.0.224/28"
# The same, as Proxmox writes it back after an edit in the web UI: sorted.
cat >"${FW}" <<'EOF'
[OPTIONS]

enable: 1
policy_in: DROP

[ALIASES]

local_network 192.168.0.10/32 # the host alone, not the LAN (gateway/docs/08-proxmox.md)
nas 192.168.0.30 # the NAS

[IPSET management] # written by gateway/scripts/proxmox-host.sh --firewall

192.168.0.2
192.168.0.224/28

[RULES]

IN ACCEPT -source nas -p tcp -dport 22 # the NAS backs up over SSH

[group web]

IN HTTPS(ACCEPT)

EOF
before="$(sha256sum "${FW}")"
out="$(from_admin -- --firewall 192.168.0.224/28,192.168.0.2)"
expect "Proxmox's own order: nothing to change" test "${before}" = "$(sha256sum "${FW}")"
sed -i '/^local_network /d' "${FW}"
out="$(apply -- --check)"; rc=$?
expect "local_network gone: exit 1" test "${rc}" -eq 1
expect "... saying the whole LAN is let in" has "${out}" "without the local_network alias, so Proxmox makes the whole LAN a management network"
printf '[ALIASES]\nlocal_network 192.168.0.0/24\n' >>"${FW}"
out="$(apply -- --check)"; rc=$?
expect "local_network the LAN: exit 1" has "${out}" "local_network is 192.168.0.0/24, not this host alone"
out="$(from_admin -- --firewall 192.168.0.224/28,192.168.0.2)"; rc=$?
expect "the script puts it back" test "$(body '[ALIASES]' | sed 's/ #[^|]*//g')" = "nas 192.168.0.30|local_network 192.168.0.10/32"
out="$(FW_STATUS=disabled/running bash -s -- --check <"${S}" 2>&1)"; rc=$?
expect "pve-firewall not enforcing it: exit 1" has "${out}" "pve-firewall status does not say enabled/running"

section "10. the card for the media VM"
# The host the media VM's docs are written for, as sysfs shows it: a GTX
# 1070 Ti and its HDMI audio behind a root port, in one IOMMU group, the
# card the firmware booted on, nouveau holding both.
F=/fake/sys P=/fake/proc
fake_dev() {
  local addr="$1" vendor="$2" device="$3" class="$4" group="$5" drv="$6" d
  d="${F}/bus/pci/devices/${addr}"
  mkdir -p "${d}" "${F}/kernel/iommu_groups/${group}/devices" "${F}/bus/pci/drivers/${drv}"
  printf '0x%s\n' "${vendor}" >"${d}/vendor"
  printf '0x%s\n' "${device}" >"${d}/device"
  printf '0x%s\n' "${class}" >"${d}/class"
  ln -sfn "${F}/kernel/iommu_groups/${group}" "${d}/iommu_group"
  ln -sfn "${d}" "${F}/kernel/iommu_groups/${group}/devices/${addr}"
  ln -sfn "${F}/bus/pci/drivers/${drv}" "${d}/driver"
}
bind_to() { local a; for a in 0000:01:00.0 0000:01:00.1; do ln -sfn "${F}/bus/pci/drivers/$1" "${F}/bus/pci/devices/${a}/driver"; done; }
fake_dev 0000:00:03.1 1022 1453 060400 14 pcieport
fake_dev 0000:01:00.0 10de 1b82 030000 14 nouveau
fake_dev 0000:01:00.1 10de 10f0 040300 14 snd_hda_intel
fake_dev 0000:02:00.0 1022 43b7 010601 15 ahci
echo 1 >"${F}/bus/pci/devices/0000:01:00.0/boot_vga"
mkdir -p "${P}" "${F}/bus/pci/drivers/vfio-pci"
echo 'BOOT_IMAGE=/boot/vmlinuz-6.17.2-1-pve root=/dev/mapper/pve-root ro quiet' >"${P}/cmdline"
printf 'cpu  1 2 3 4\nbtime %s\n' "$(( $(date +%s) - 3600 ))" >"${P}/stat"
for c in update-initramfs update-grub proxmox-boot-tool; do
  printf '#!/bin/sh\necho "%s $*" >>/tmp/boot-calls\n' "${c}" >"/usr/local/sbin/${c}"
  chmod 0755 "/usr/local/sbin/${c}"
done
gpu_apply() { sed -e "s#^SYS=/sys\$#SYS=${F}#" -e "s#^PROC=/proc\$#PROC=${P}#" "${S}" | bash -s -- "$@" 2>&1; }
VFIO=/etc/modprobe.d/selfhost-vfio.conf MODS=/etc/modules-load.d/selfhost-vfio.conf GRUBD=/etc/default/grub.d/selfhost-passthrough.cfg
calls() { cat /tmp/boot-calls 2>/dev/null; }
: >/tmp/boot-calls

out="$(gpu_apply --gpu 1:0)"; rc=$?
expect "an address lspci never prints: exit 1" test "${rc}" -eq 1
expect "... saying so" has "${out}" "'1:0' is no PCI address"
out="$(gpu_apply --gpu 02:00)"; rc=$?
expect "the SATA controller's address: refused" has "${out}" "0000:02:00.0 is no display controller"
mv "${F}/kernel/iommu_groups" "${F}/kernel/groups.off"
mkdir "${F}/kernel/iommu_groups"
out="$(gpu_apply --gpu 01:00)"; rc=$?
rmdir "${F}/kernel/iommu_groups"
mv "${F}/kernel/groups.off" "${F}/kernel/iommu_groups"
expect "the IOMMU off in the firmware: exit 1" test "${rc}" -eq 1
expect "... naming the firmware's settings" has "${out}" "turn on SVM and IOMMU (AMD)"
expect "... and nothing changed" bash -c '[[ ! -e "$1" && ! -e "$2" && ! -s /tmp/boot-calls ]]' _ "${VFIO}" "${GRUBD}"
fake_dev 0000:00:14.0 1022 149c 0c0330 14 xhci_hcd
out="$(gpu_apply --gpu 01:00)"; rc=$?
expect "a USB controller in the card's group: exit 1" test "${rc}" -eq 1
expect "... naming it and the way out" has "${out}" "0000:00:14.0 shares the IOMMU group of 0000:01:00.0"
expect "... and nothing changed" test ! -e "${VFIO}"
rm -f "${F}/kernel/iommu_groups/14/devices/0000:00:14.0"

out="$(gpu_apply --gpu 01:00.0)"; rc=$?
expect "the card at 01:00.0: exit 0" test "${rc}" -eq 0
expect "... both functions' IDs to vfio-pci, ahead of nouveau, nvidia and the sound driver" test "$(grep -v '^#' "${VFIO}" | paste -sd '|')" = \
  "options vfio-pci ids=10de:1b82,10de:10f0|softdep nouveau pre: vfio-pci|softdep nvidia pre: vfio-pci|softdep nvidiafb pre: vfio-pci|softdep snd_hda_intel pre: vfio-pci|blacklist nouveau"
expect "... vfio's modules at boot" test "$(grep -v '^#' "${MODS}" | paste -sd ' ')" = "vfio vfio_iommu_type1 vfio_pci"
expect "... the IOMMU in passthrough mode, and the framebuffer left alone" grep -qxF 'GRUB_CMDLINE_LINUX_DEFAULT="${GRUB_CMDLINE_LINUX_DEFAULT} iommu=pt initcall_blacklist=sysfb_init"' "${GRUBD}"
expect "... the initramfs and GRUB written again" test "$(calls | paste -sd '|')" = "update-initramfs -u -k all|update-grub "
expect "... saying to reboot" has "${out}" "goes to vfio-pci from the host's next boot: reboot the host"
expect "... and that the screen goes dark" has "${out}" "its screen goes dark as its kernel starts"
: >/tmp/boot-calls
out="$(gpu_apply --gpu 0000:01:00)"; rc=$?
expect "again: nothing to change" has "${out}" "Nothing to change"
expect "... nothing run again" test -z "$(calls)"

out="$(gpu_apply --check)"; rc=$?
expect "--check before the reboot: exit 1" test "${rc}" -eq 1
expect "... the functions not vfio-pci's yet, as the file is newer than the boot" has "${out}" "the card is not yet vfio-pci's (0000:01:00.0 on nouveau, 0000:01:00.1 on snd_hda_intel): reboot the host"
expect "... and the kernel without iommu=pt" has "${out}" "was not started with iommu=pt"
bind_to vfio-pci
echo 'BOOT_IMAGE=/boot/vmlinuz-6.17.2-1-pve root=/dev/mapper/pve-root ro quiet iommu=pt initcall_blacklist=sysfb_init' >"${P}/cmdline"
printf 'cpu  1 2 3 4\nbtime %s\n' "$(( $(date +%s) + 60 ))" >"${P}/stat"
out="$(gpu_apply --check)"; rc=$?
expect "--check after it: exit 0" test "${rc}" -eq 0
expect "... both functions vfio-pci's" has "${out}" "OK    the card's functions are vfio-pci's, for the media VM: 0000:01:00.0, 0000:01:00.1"
out="$(gpu_apply --check --gpu 01:00)"; rc=$?
expect "--check --gpu: the files as it writes them" test "${rc}" -eq 0
bind_to nouveau
out="$(gpu_apply --check)"; rc=$?
expect "nouveau first after a later boot: exit 1" has "${out}" "a host driver claimed the card before vfio-pci"
bind_to vfio-pci
echo 'BOOT_IMAGE=/boot/vmlinuz-6.17.2-1-pve root=/dev/mapper/pve-root ro quiet iommu=pt' >"${P}/cmdline"
out="$(gpu_apply --check)"; rc=$?
expect "the framebuffer's option lost: exit 1" has "${out}" "was not started with initcall_blacklist=sysfb_init"

rm -f "${GRUBD}"
echo 'root=ZFS=rpool/ROOT/pve-1 boot=zfs' >/etc/kernel/cmdline
echo 'ABCD-1234' >/etc/kernel/proxmox-boot-uuids
: >/tmp/boot-calls
out="$(gpu_apply --gpu 01:00)"; rc=$?
expect "a host booted by proxmox-boot-tool: exit 0" test "${rc}" -eq 0
expect "... the options added to /etc/kernel/cmdline" test "$(cat /etc/kernel/cmdline)" = "root=ZFS=rpool/ROOT/pve-1 boot=zfs iommu=pt initcall_blacklist=sysfb_init"
expect "... refreshed by proxmox-boot-tool, not update-grub" test "$(calls)" = "proxmox-boot-tool refresh"
expect "... and no GRUB file" test ! -e "${GRUBD}"
rm -f /etc/kernel/cmdline /etc/kernel/proxmox-boot-uuids

printf '\n%d passed, %d failed\n' "${passed}" "${failed}"
(( failed == 0 ))
