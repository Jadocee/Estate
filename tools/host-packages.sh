#!/usr/bin/env bash
# The packages each host runs outside its containers, at the versions
# tools/host-packages.txt gives them: Docker's engine and plugins, and the
# gateway's CrowdSec firewall bouncer, each at an exact version from its
# vendor's repository and held there. Debian's own at or above a floor, which
# unattended-upgrades keeps them above (tools/host-baseline.sh).
#
#   tools/host-packages.sh <dir>                  apply. Each setup.sh's packages step
#   tools/host-packages.sh <dir> --check          report. Each smoke.sh reads it
#   tools/host-packages.sh <dir> --pin <package>  print the version it is pinned at
#
# <dir> is a host's directory: its name, gateway, standby, media, apps or
# personal, chooses its lines, and its .env decides those with when=.
#
# Applied:
#   - each vendor's apt source, in deb822 under the name its own instructions
#     give the file, signed by the key committed in tools/apt-keys/, so that
#     nothing fetched decides what is trusted. Any other source for the same
#     repository, as an install by hand left, is moved to
#     /var/backups/selfhost-apt: apt refuses one repository under two keys.
#   - Debian's packages: each one missing installed, each under its floor
#     upgraded, without the packages they only recommend.
#   - the vendors' packages at their pins, in one transaction, then held.
#     Every host-prep.sh sets live-restore, which keeps the containers running
#     while the engine moves within a minor release. Docker does not support
#     it across one, so for such a move the running containers are stopped
#     first, and started again after it.
#   apt-get update runs only when a source changed or a version wanted is not
#   in the lists apt already holds, so a run with nothing to move stays off
#   the network.
#
# Refused: Debian's own Docker, docker.io and the packages beside it, which
# Docker's replace, unless confirmed at a terminal, which then removes them
# first, and a pinned package that is newer than its pin, which wants the pin
# moved, not a downgrade nobody chose.
#
# --check prints OK, FAIL and note lines, as the smoke tests do, and needs no
# root.
set -uo pipefail

TOOLS="$(cd "$(dirname "$0")" && pwd)"
LIST="${TOOLS}/host-packages.txt"
KEYS="${TOOLS}/apt-keys"
BACKUPS=/var/backups/selfhost-apt

usage() {
  echo "usage: tools/host-packages.sh <dir> [--check | --pin <package>]" >&2
  exit 2
}
[[ $# -ge 1 ]] || usage
dir="$(cd "$1" 2>/dev/null && pwd)" || { echo "No such directory: $1" >&2; exit 2; }
mode="${2:-apply}"
case "${mode}" in
  apply | --check) [[ $# -le 2 ]] || usage ;;
  --pin) [[ $# -eq 3 ]] || usage ;;
  *) usage ;;
esac
host="${dir##*/}"
case "${host}" in
  gateway | standby | media | apps | personal | renovate) ;;
  *) echo "${dir} is not a host's directory: gateway, standby, media, apps, personal or renovate." >&2; exit 2 ;;
esac

# The value .env gives a key, the last line's, as each host's load_env reads it.
env_value() { sed -n "s/^$1=//p" "${dir}/.env" 2>/dev/null | tail -n1; }

list_error() {
  echo "tools/host-packages.txt, line $1: $2." >&2
  exit 2
}

# This host's lines, as source|package|relation|version|step, in order.
entries=()
n=0
while read -r src pkg ver hosts extra; do
  n=$((n + 1))
  [[ -z "${src}" || "${src}" == \#* ]] && continue
  [[ -n "${hosts}" ]] || list_error "${n}" "it names no hosts"
  IFS=, read -ra named <<<"${hosts}"
  for h in "${named[@]}"; do
    case "${h}" in
      all | gateway | standby | media | apps | personal | renovate) ;;
      *) list_error "${n}" "no host is called '${h}'" ;;
    esac
  done
  case "${src}" in docker | crowdsec | debian) ;; *) list_error "${n}" "no source is called '${src}'" ;; esac
  case "${ver}" in
    '>='?*) rel=ge; ver="${ver#>=}" ;;
    '='?*) rel=eq; ver="${ver#=}" ;;
    *) list_error "${n}" "'${ver}' is neither =<version> nor >=<version>" ;;
  esac
  [[ "${src}" == debian && "${rel}" == ge || "${src}" != debian && "${rel}" == eq ]] ||
    list_error "${n}" "${src}'s packages take $([[ "${src}" == debian ]] && echo 'a floor, >=' || echo 'an exact version, =')"
  [[ "${hosts}" == all || ",${hosts}," == *",${host},"* ]] || continue
  when="" by=""
  read -ra kvs <<<"${extra}"
  for kv in "${kvs[@]}"; do
    case "${kv}" in
      when=?*) when="${kv#when=}" ;;
      by=?*) by="${kv#by=}" ;;
      *) list_error "${n}" "'${kv}' is neither when=<VAR> nor by=<step>" ;;
    esac
  done
  if [[ "${mode}" == --pin ]]; then
    [[ "${pkg}" == "$3" ]] || continue
    [[ "${rel}" == eq ]] || { echo "$3 has a floor on ${host}, not a pin: ${ver}" >&2; exit 1; }
    echo "${ver}"
    exit 0
  fi
  [[ -z "${when}" || -n "$(env_value "${when}")" ]] || continue
  entries+=("${src}|${pkg}|${rel}|${ver}|${by}")
done <"${LIST}"
if [[ "${mode}" == --pin ]]; then
  echo "tools/host-packages.txt pins no $3 for ${host}." >&2
  exit 1
fi

codename="$(. /etc/os-release 2>/dev/null && echo "${VERSION_CODENAME:-}")"
arch="$(dpkg --print-architecture 2>/dev/null)"

# A package's installed version, in have, empty unless it is installed and
# configured, and held is 1 while dpkg holds it.
pkg_state() {
  local st
  st="$(dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null)"
  have="" held=0
  [[ "${st:1:2}" == "i " ]] && have="$(dpkg-query -W -f='${Version}' "$1" 2>/dev/null)"
  [[ "${st:0:1}" == h ]] && held=1
  return 0
}

# A vendor's repository, by the names its own instructions give its files.
source_def() {
  case "$1" in
    docker)
      LABEL="Docker's repository"
      KEYRING=/etc/apt/keyrings/docker.asc
      SRCFILE=/etc/apt/sources.list.d/docker.sources
      URI=https://download.docker.com/linux/debian
      SUITE="${codename}" COMPONENT=stable
      HOSTRE='download\.docker\.com/linux/debian'
      ;;
    crowdsec)
      LABEL="CrowdSec's repository"
      KEYRING=/etc/apt/keyrings/crowdsec_crowdsec-archive-keyring.asc
      SRCFILE=/etc/apt/sources.list.d/crowdsec_crowdsec.sources
      URI=https://packagecloud.io/crowdsec/crowdsec/any/
      SUITE=any COMPONENT=main
      HOSTRE='packagecloud\.io/crowdsec/crowdsec'
      ;;
  esac
}
source_text() {
  printf '%s\n' \
    "# Written by tools/host-packages.sh at each run of setup's packages step: what" \
    "# is installed from here, and at what version, is tools/host-packages.txt's." \
    "Types: deb" "URIs: ${URI}" "Suites: ${SUITE}" "Components: ${COMPONENT}" \
    "Architectures: ${arch}" "Signed-By: ${KEYRING}"
}
# Every other file that names the repository on a line not commented out.
other_sources() {
  local f
  for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
    [[ -f "${f}" && "${f}" != "${SRCFILE}" ]] || continue
    grep -qsE "^[^#]*${HOSTRE}" "${f}" && echo "${f}"
  done
  return 0
}

vendors=()
for e in "${entries[@]}"; do
  src="${e%%|*}"
  [[ "${src}" == debian || " ${vendors[*]} " == *" ${src} "* ]] || vendors+=("${src}")
done

if [[ "${mode}" == --check ]]; then
  ok()  { printf 'OK    %s\n' "$1"; }
  bad() { printf 'FAIL  %s\n' "$1"; }

  for src in "${vendors[@]}"; do
    source_def "${src}"
    if [[ ! -e "${KEYRING}" ]]; then
      bad "${KEYRING}, ${LABEL}'s key, is missing: make packages installs it from tools/apt-keys/${src}.asc"
    elif ! cmp -s "${KEYS}/${src}.asc" "${KEYRING}"; then
      bad "${KEYRING} is not the key tools/apt-keys/${src}.asc holds, so apt checks ${LABEL} against another: make packages installs it"
    elif ! cmp -s <(source_text) "${SRCFILE}"; then
      bad "${SRCFILE} is not the source tools/host-packages.sh writes for ${LABEL} - make packages writes it"
    fi
    while IFS= read -r f; do
      bad "${f} names ${LABEL} as well as ${SRCFILE}: apt fails on one repository under two keys, and warns of one listed twice. Make packages moves it aside"
    done < <(other_sources)
  done

  floors=0
  for e in "${entries[@]}"; do
    IFS='|' read -r src pkg rel ver by <<<"${e}"
    pkg_state "${pkg}"
    if [[ "${rel}" == ge ]]; then
      if [[ -z "${have}" ]]; then
        bad "${pkg} is not installed, and tools/host-packages.txt asks for ${ver} or later: make packages installs it"
      elif ! dpkg --compare-versions "${have}" ge "${ver}"; then
        bad "${pkg} is ${have}, under its floor in tools/host-packages.txt, ${ver} - make packages upgrades it"
      else
        floors=$((floors + 1))
      fi
      continue
    fi
    how="make packages"
    [[ -z "${by}" ]] || how="setup's ${by} step"
    if [[ -z "${have}" ]]; then
      bad "${pkg} is not installed, and tools/host-packages.txt pins it at ${ver} - ${how} installs it"
    elif [[ "${have}" != "${ver}" ]]; then
      bad "${pkg} is ${have}, and tools/host-packages.txt pins it at ${ver} - ${how} moves it there"
    elif (( ! held )); then
      bad "${pkg} is at its pin, ${ver}, but not held there, so an upgrade by hand would move it - ${how} holds it"
    else
      ok "${pkg} at its pin, ${ver}, and held"
    fi
  done
  (( floors )) && ok "${floors} of Debian's packages at or above their floors in tools/host-packages.txt"
  exit 0
fi

# --- apply ---------------------------------------------------------------------
[[ $EUID -eq 0 ]] || { echo "Run as root: apt and dpkg need it." >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive
[[ -n "${codename}" && -n "${arch}" ]] ||
  { echo "Neither /etc/os-release nor dpkg says which release and architecture this is." >&2; exit 1; }
APT=(apt-get -y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# Docker builds each version for one release, and names it, ~debian.13~trixie.
for e in "${entries[@]}"; do
  IFS='|' read -r src pkg rel ver by <<<"${e}"
  if [[ "${src}" == docker && "${ver}" != *"~${codename}" ]]; then
    echo "tools/host-packages.txt pins ${pkg} at ${ver}, a build for another release than this host's, ${codename}." >&2
    exit 1
  fi
done

need_update=0
for src in "${vendors[@]}"; do
  source_def "${src}"
  while IFS= read -r f; do
    if [[ "${f}" == /etc/apt/sources.list ]]; then
      echo "/etc/apt/sources.list names ${LABEL}, which ${SRCFILE} now holds under its own key," >&2
      echo "and apt refuses the two together: remove that line, then run this again." >&2
      exit 1
    fi
    if sed 's/#.*//' "${f}" | grep -oE 'https?://[^][:space:]]+' | grep -qvE "${HOSTRE}"; then
      echo "${f} names ${LABEL} and other repositories, and apt refuses ${LABEL} there beside" >&2
      echo "${SRCFILE} under another key: take its lines out of ${f}, then run this again." >&2
      exit 1
    fi
    install -d -m 0755 "${BACKUPS}"
    mv -f "${f}" "${BACKUPS}/${f##*/}.$(date +%Y%m%d%H%M%S)"
    echo "Moved ${f}, an earlier source for ${LABEL}, to ${BACKUPS}."
    need_update=1
  done < <(other_sources)
  if ! cmp -s "${KEYS}/${src}.asc" "${KEYRING}"; then
    install -d -m 0755 "${KEYRING%/*}"
    install -m 0644 -o root -g root "${KEYS}/${src}.asc" "${KEYRING}"
    echo "Installed ${KEYRING}, ${LABEL}'s key, from tools/apt-keys/${src}.asc."
    need_update=1
  fi
  if ! cmp -s <(source_text) "${SRCFILE}"; then
    tmp="$(mktemp /etc/apt/.selfhost-source.XXXXXX)"
    source_text >"${tmp}"
    chmod 0644 "${tmp}"
    mv -f "${tmp}" "${SRCFILE}"
    echo "Wrote ${SRCFILE}."
    need_update=1
  fi
done

updated=0
update_lists() {
  (( updated )) && return 0
  updated=1
  local log
  log="$(mktemp)"
  echo "Fetching apt's package lists"
  if ! apt-get update -q >"${log}" 2>&1 || grep -qE '^(E|W):' "${log}"; then
    echo "apt-get update reported problems. Going on with what it could fetch:" >&2
    grep -E '^(E|W):' "${log}" | sed 's/^/  /' >&2
  fi
  rm -f "${log}"
}
(( need_update )) && update_lists

# Each Debian package missing or under its floor, and each vendor package not
# at its pin. A pin a package has moved past is refused before anything runs.
declare -A floor=()
debian_want=() vendor_want=() moves=() newer=() hold=()
for e in "${entries[@]}"; do
  IFS='|' read -r src pkg rel ver by <<<"${e}"
  pkg_state "${pkg}"
  if [[ "${rel}" == ge ]]; then
    [[ -n "${have}" ]] && dpkg --compare-versions "${have}" ge "${ver}" && continue
    floor["${pkg}"]="${ver}"
    debian_want+=("${pkg}")
    moves+=("${pkg} ${have:-(not installed)} -> ${ver} or later")
    continue
  fi
  [[ -z "${by}" ]] || continue
  hold+=("${pkg}")
  [[ "${have}" == "${ver}" ]] && continue
  if [[ -n "${have}" ]] && dpkg --compare-versions "${have}" gt "${ver}"; then
    newer+=("${pkg}=${ver}")
    echo "${pkg} is ${have}, newer than its pin in tools/host-packages.txt, ${ver}." >&2
    continue
  fi
  vendor_want+=("${pkg}=${ver}")
  moves+=("${pkg} ${have:-(not installed)} -> ${ver}")
done
if (( ${#newer[@]} )); then
  cat >&2 <<NEWER
Nothing was installed. Move the pin, as Renovate proposes once the release is
in the repository, or take the host back to it:

  sudo apt-get install --allow-downgrades --allow-change-held-packages ${newer[*]}
NEWER
  exit 1
fi

# Debian's own builds of Docker, which Docker's packages replace and, for
# docker-buildx and docker-compose, overwrite file for file without declaring
# it, so dpkg refuses them mid-way: Docker's instructions remove them first.
present() {
  local st
  st="$(dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null)"
  [[ -n "${st}" && "${st:1:1}" != [nc] ]]
}
debian_docker=()
if [[ " ${vendor_want[*]}" == *" docker-ce="* ]]; then
  for pkg in docker.io docker-cli docker-buildx docker-compose docker-doc podman-docker containerd runc; do
    present "${pkg}" && debian_docker+=("${pkg}")
  done
fi
if (( ${#debian_docker[@]} )); then
  echo "Debian's own Docker packages are installed: ${debian_docker[*]}. Docker's replace them,"
  echo "keeping /var/lib/docker and its volumes. Every container restarts on the new engine."
  reply=n
  [[ -t 0 ]] && read -r -p "Remove Debian's and install Docker's at their pins? [y/N] " reply
  [[ "${reply}" == [yY] ]] || { echo "Nothing was installed." >&2; exit 1; }
fi

# Lists that hold every version wanted, fetched again at most once.
missing_versions() {
  local pkg cand
  for pkg in "${debian_want[@]}"; do
    cand="$(apt-cache policy "${pkg}" 2>/dev/null | sed -n 's/^[[:space:]]*Candidate:[[:space:]]*//p')"
    if [[ -z "${cand}" || "${cand}" == "(none)" ]] || ! dpkg --compare-versions "${cand}" ge "${floor[${pkg}]}"; then
      echo "${pkg}, at ${floor[${pkg}]} or later (apt offers ${cand:-nothing})"
    fi
  done
  for pkg in "${vendor_want[@]}"; do
    apt-cache show "${pkg}" >/dev/null 2>&1 || echo "${pkg%%=*} ${pkg#*=}"
  done
}
if (( ${#debian_want[@]} + ${#vendor_want[@]} )); then
  gone="$(missing_versions)"
  if [[ -n "${gone}" ]] && (( ! updated )); then
    update_lists
    gone="$(missing_versions)"
  fi
  if [[ -n "${gone}" ]]; then
    echo "apt's sources offer none of these, so nothing was installed:" >&2
    sed 's/^/  /' <<<"${gone}" >&2
    echo "A pin Docker or CrowdSec has not published, or a source that did not update, says why." >&2
    exit 1
  fi
fi

if (( ${#debian_want[@]} )); then
  echo "From the Debian archive: ${debian_want[*]}"
  "${APT[@]}" install --no-install-recommends "${debian_want[@]}" ||
    { echo "apt-get could not install ${debian_want[*]}; its output above says why." >&2; exit 1; }
fi

# The engine's minor release, 29.9 of 5:29.9.3-1~debian.13~trixie, and
# containerd's: live-restore holds the containers only within one.
minor_of() { local v="${1#*:}"; v="${v%%-*}"; echo "${v%.*}"; }
stopped=()
for want in "${vendor_want[@]}"; do
  pkg="${want%%=*}"
  [[ "${pkg}" == docker-ce || "${pkg}" == containerd.io ]] || continue
  pkg_state "${pkg}"
  [[ -n "${have}" && "$(minor_of "${have}")" != "$(minor_of "${want#*=}")" ]] || continue
  if (( ! ${#stopped[@]} )) && systemctl is-active --quiet docker 2>/dev/null; then
    mapfile -t stopped < <(docker ps -q 2>/dev/null)
    if (( ${#stopped[@]} )); then
      echo "${pkg} moves from ${have} to ${want#*=}, across a minor release, which live-restore does not"
      echo "hold containers through: stopping the ${#stopped[@]} running, to start them again after it."
      docker stop "${stopped[@]}" >/dev/null ||
        echo "WARNING: docker stop did not stop them all. Going on with the upgrade." >&2
    fi
  fi
done

if (( ${#vendor_want[@]} )); then
  if (( ${#debian_docker[@]} )); then
    echo "Removing Debian's: ${debian_docker[*]}"
    "${APT[@]}" remove "${debian_docker[@]}" ||
      { echo "apt-get could not remove ${debian_docker[*]}; its output above says why." >&2; exit 1; }
  fi
  echo "From the vendors' repositories: ${vendor_want[*]}"
  rc=0
  "${APT[@]}" install --allow-change-held-packages "${vendor_want[@]}" || rc=$?
  # The packages' scripts restart the engine, and a start refused is not an
  # install failed: apt carries on. Restarts close together, this move's and a
  # host step's, can pass docker.service's StartLimitBurst, which only
  # reset-failed clears.
  if [[ " ${vendor_want[*]}" == *" docker-ce="* || " ${vendor_want[*]}" == *" containerd.io="* ]] &&
     [[ -d /run/systemd/system ]] && ! systemctl is-active --quiet docker; then
    systemctl reset-failed docker.service docker.socket >/dev/null 2>&1
    if ! systemctl start docker; then
      echo "docker.service did not start on the new engine: journalctl -u docker says why." >&2
      exit 1
    fi
  fi
  if (( ${#stopped[@]} )); then
    # A container in another's network namespace starts only after it, so a
    # second pass starts what the first could not.
    for _ in 1 2; do
      left=()
      for id in "${stopped[@]}"; do
        [[ "$(docker inspect -f '{{.State.Running}}' "${id}" 2>/dev/null)" == true ]] ||
          docker start "${id}" >/dev/null 2>&1 || left+=("${id}")
      done
      (( ${#left[@]} )) || break
    done
    if (( ${#left[@]} )); then
      echo "WARNING: these did not start again: ${left[*]}; make reload brings the stack back." >&2
    else
      echo "Started the ${#stopped[@]} containers again."
    fi
  fi
  (( rc == 0 )) || { echo "apt-get could not install ${vendor_want[*]}; its output above says why." >&2; exit 1; }
fi
(( ${#hold[@]} )) && apt-mark hold "${hold[@]}" >/dev/null

# What the list asks of this host, read back from dpkg.
short=()
for e in "${entries[@]}"; do
  IFS='|' read -r src pkg rel ver by <<<"${e}"
  [[ -z "${by}" ]] || continue
  pkg_state "${pkg}"
  if [[ "${rel}" == ge ]]; then
    [[ -n "${have}" ]] && dpkg --compare-versions "${have}" ge "${ver}" && continue
  else
    [[ "${have}" == "${ver}" ]] && (( held )) && continue
  fi
  if [[ "${rel}" == ge ]]; then wanted=">=${ver}"; else wanted="=${ver}, held"; fi
  short+=("${pkg} ${have:-not installed}, wanted ${wanted}")
done
if (( ${#short[@]} )); then
  echo "Still not as tools/host-packages.txt asks:" >&2
  printf '  %s\n' "${short[@]}" >&2
  exit 1
fi
if (( ${#moves[@]} )); then
  echo "Moved:"
  printf '  %s\n' "${moves[@]}"
fi
pins=0 floors=0
for e in "${entries[@]}"; do
  IFS='|' read -r src pkg rel ver by <<<"${e}"
  [[ -n "${by}" ]] && continue
  if [[ "${rel}" == eq ]]; then pins=$((pins + 1)); else floors=$((floors + 1)); fi
done
echo "Packages: ${pins} at their pins and held, ${floors} at or above their floors (tools/host-packages.txt)."
