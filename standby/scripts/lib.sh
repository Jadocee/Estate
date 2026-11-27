# shellcheck shell=bash
# Shared helpers for the host-side scripts. Sourced, never executed.

# .env is a Compose env file, not a shell script. Sourcing it would execute
# anything it contains and would expand any doubled '$$' into a process ID, so
# every script parses it literally through here.
load_env() {
  local file="${1:?load_env needs a path}" line key value
  [[ -f "${file}" ]] || { echo "Missing ${file}: copy .env.example" >&2; exit 1; }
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

# The blueprints and the monitors are YAML, read by python3 through PyYAML,
# which Raspberry Pi OS does not install with python3. Asked first, so a step
# does not fail on it after minutes of waiting for what it would read.
require_pyyaml() {
  python3 -c 'import yaml' 2>/dev/null && return 0
  echo "PyYAML is missing, and ${1:?} reads YAML with it: sudo apt install python3-yaml" >&2
  return 1
}

require_root() {
  [[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
}

# The stacks run under root's Podman, each service a unit Quadlet makes from
# the one tools/quadlet.py renders, its environment kept apart
# (../tools/podman.sh). This file is the gateway's and the standby's alike,
# so the project is the one compose.yaml names.
# shellcheck disable=SC2034  # read by ../tools/podman.sh
STACK_PROJECT="$(sed -n 's/^name: *//p' "${ROOT}/compose.yaml" 2>/dev/null)" STACK_ROOTLESS=0
# shellcheck disable=SC2034  # read by ../tools/podman.sh
STACK_ENV_DIR="/etc/selfhost-${STACK_PROJECT:?compose.yaml names no project}/env"
# shellcheck source=../../tools/podman.sh
source "${ROOT}/../tools/podman.sh" 2>/dev/null || {
  echo "tools/ is not checked out beside this directory, and the stacks run through it:" >&2
  echo "  git -C ${ROOT}/.. sparse-checkout add tools" >&2
  exit 1
}

# Resolves a volume to its path on the host. Used by the log and restore
# tooling, which has to work on files the containers are not running for.
volume_path() {
  pm volume inspect --format '{{ .Mountpoint }}' "${1:?}"
}
