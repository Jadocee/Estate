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
             autobrr dispatcharr jellyfin seerr wizarr profilarr janitorr/logs \
             tdarr/server tdarr/configs tdarr/logs jellystat-db rendered; do
    printf '%s\n' "${CONFIG_ROOT}/${app}"
  done
}

# Whether a Compose profile is in COMPOSE_PROFILES, as Compose would read it.
profile_on() {
  [[ ",${COMPOSE_PROFILES// /}," == *",${1:?},"* ]]
}
