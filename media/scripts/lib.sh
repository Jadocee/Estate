# shellcheck shell=bash
# Shared helpers for the host-side scripts. Sourced, never executed.

# .env is a Compose env file, not a shell script. Sourcing it would execute
# anything it contains and expand a doubled '$$' into a process ID, so every
# script parses it literally through here - the same function the gateway's
# scripts/lib.sh carries.
load_env() {
  local file="${1:?load_env needs a path}" line key value
  [[ -f "${file}" ]] || { echo "Missing ${file} — copy .env.example" >&2; exit 1; }
  while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ "${line}" =~ ^[[:space:]]*(#|$) ]] && continue
    key="${line%%=*}"
    value="${line#*=}"
    [[ "${key}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    export "${key}=${value}"
  done < "${file}"
}

# Every substitution goes through scripts/render.sh, so the host-side scripts
# and the config-render container cannot drift apart on what a variable means.
render_trees() {
  local root="${1:?}" out="${2:?}"
  shift 2
  RENDER_SRC="${root}/config/templates" RENDER_OUT="${out}" RENDER_TREES="$*" \
    sh "${root}/scripts/render.sh"
}

require_root() {
  [[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
}

# The declared networks: name | subnet | dynamic range | internal | bridge.
#
# The bridge name is pinned because the firewall accepts and drops container
# traffic by interface name, and Docker's generated br-<hash> changes whenever
# a network is recreated. The dynamic range leaves the bottom of each subnet
# for fixed addresses, so no container Docker addresses itself can inherit
# one - the firewall's Authentik exception is keyed on the LDAP outpost's
# 172.30.1.53 and Jellyfin's 172.30.1.96. Names
# stay under 15 characters, the kernel's limit. validate.sh compares this list
# with the stacks and with the firewall template.
# shellcheck disable=SC2034  # read by every script that sources this file
MEDIA_NETWORKS=(
  "media_vpn|172.30.0.0/24|172.30.0.128/25|false|media-vpn"
  "media_direct|172.30.1.0/24|172.30.1.128/25|false|media-direct"
  "media_ingress|172.30.2.0/24|172.30.2.128/25|false|media-ingress"
  "media_apps|172.30.3.0/24|172.30.3.128/25|true|media-apps"
  "media_db|172.30.4.0/24|172.30.4.128/25|true|media-db"
)

# The trees every container expects to find. A bind-mount source that does not
# exist is created by Docker as root, which the containers then cannot write.
media_dirs() {
  printf '%s\n' \
    "${DATA_ROOT}/torrents/tv" "${DATA_ROOT}/torrents/movies" \
    "${DATA_ROOT}/torrents/music" "${DATA_ROOT}/torrents/books" \
    "${DATA_ROOT}/media/tv" "${DATA_ROOT}/media/movies" \
    "${DATA_ROOT}/media/music" "${DATA_ROOT}/media/books" \
    "${DATA_ROOT}/transcode"
  local app
  for app in gluetun qbittorrent prowlarr sonarr radarr lidarr bookshelf bazarr \
             autobrr dispatcharr jellyfin seerr profilarr janitorr/logs \
             tdarr/server tdarr/configs tdarr/logs jellystat-db rendered; do
    printf '%s\n' "${CONFIG_ROOT}/${app}"
  done
}

# Whether a Compose profile is in COMPOSE_PROFILES, as Compose would read it.
profile_on() {
  [[ ",${COMPOSE_PROFILES// /}," == *",${1:?},"* ]]
}

# Jellyfin back from a restart: its healthcheck passing, within five minutes.
jellyfin_wait_healthy() {
  local _
  for _ in $(seq 1 60); do
    [[ "$(docker inspect -f '{{.State.Health.Status}}' media-jellyfin 2>/dev/null)" == healthy ]] && return 0
    sleep 5
  done
  echo "FAIL  media-jellyfin did not come back healthy within five minutes: docker compose logs jellyfin" >&2
  return 1
}

# A Jellyfin plugin from its release archive at the pinned version, refused
# unless the archive matches the pinned SHA-256: a plugin runs inside Jellyfin
# with all of its access, and a catalogue checks only an MD5 from a manifest
# its own publisher writes. Every other version of the plugin is removed.
# Returns 0 when the pinned version is in place, 10 when it was installed now
# and Jellyfin must restart to load it, and 1 when it is missing (check) or
# could not be installed.
#   jellyfin_plugin <check|converge> <plugins dir> <name> <version> <sha256> <url> <dll>
jellyfin_plugin() {
  local mode="$1" plugins="$2" name="$3" version="$4" sha256="$5" url="$6" dll="$7"
  local dir="${plugins}/${name}_${version}" tmp
  if [[ -f "${dir}/${dll}" ]]; then
    echo "OK    the ${name} plugin ${version} is installed"
    return 0
  fi
  if [[ "${mode}" == check ]]; then
    echo "FAIL  the ${name} plugin ${version} is not installed"
    return 1
  fi
  tmp="$(mktemp -d)"
  if ! curl -fsSL --max-time 120 -o "${tmp}/plugin.zip" "${url}"; then
    echo "FAIL  the ${name} plugin ${version} could not be downloaded from ${url}" >&2
  elif ! printf '%s  %s\n' "${sha256}" "${tmp}/plugin.zip" | sha256sum -c --status; then
    echo "FAIL  the ${name} plugin download does not match the pinned SHA-256; nothing was installed" >&2
  elif python3 - "${tmp}/plugin.zip" "${tmp}/plugin" "${dll}" <<'PY'
import sys, zipfile
archive = zipfile.ZipFile(sys.argv[1])
for name in archive.namelist():
    if name.startswith("/") or ".." in name.split("/"):
        sys.exit("FAIL  refusing to extract %s" % name)
if sys.argv[3] not in archive.namelist():
    sys.exit("FAIL  the archive holds no %s; nothing was installed" % sys.argv[3])
archive.extractall(sys.argv[2])
PY
  then
    install -d -o "${PUID}" -g "${PGID}" -m 0750 "${plugins}"
    find "${plugins}" -mindepth 1 -maxdepth 1 -type d -name "${name}_*" -exec rm -rf {} +
    mv "${tmp}/plugin" "${dir}"
    chown -R "${PUID}:${PGID}" "${dir}"
    chmod -R u=rwX,g=rX,o= "${dir}"
    rm -rf "${tmp}"
    echo "SET   the ${name} plugin ${version}, checked against its pinned SHA-256"
    return 10
  fi
  rm -rf "${tmp}"
  return 1
}
