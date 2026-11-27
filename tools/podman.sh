# shellcheck shell=bash
# Podman for every host's scripts, sourced by each directory's lib.sh after
# it sets these:
#   STACK_PROJECT   the Compose project's name, which names the target
#   STACK_ROOTLESS  1 where the stacks run under STACK_ACCOUNT, else 0
#   STACK_ACCOUNT   the service account a rootless host runs them as
#   STACK_ENV_DIR   where each service's environment file is kept
# and ROOT, the directory's own path. Sourced, never executed.

STACK_TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

stack_uid() {
  id -u "${STACK_ACCOUNT:?STACK_ACCOUNT names the rootless account}"
}

# podman as the host runs its stacks: as root, or as the service account in
# its own session, whoever calls it.
pm() {
  if [[ "${STACK_ROOTLESS:-0}" != 1 ]]; then
    podman "$@"
    return
  fi
  local uid
  uid="$(stack_uid)"
  if [[ "$(id -u)" == "${uid}" ]]; then
    podman "$@"
  else
    sudo -u "${STACK_ACCOUNT}" env HOME="$(getent passwd "${uid}" | cut -d: -f6)" \
      XDG_RUNTIME_DIR="/run/user/${uid}" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" podman "$@"
  fi
}

# systemctl for the stacks' units: the system's, or the account's manager.
pm_ctl() {
  if [[ "${STACK_ROOTLESS:-0}" != 1 ]]; then
    systemctl "$@"
    return
  fi
  local uid
  uid="$(stack_uid)"
  sudo -u "${STACK_ACCOUNT}" env XDG_RUNTIME_DIR="/run/user/${uid}" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" systemctl --user "$@"
}

# Where Quadlet reads the units: a directory of the project's own.
stack_unit_dir() {
  if [[ "${STACK_ROOTLESS:-0}" == 1 ]]; then
    printf '/etc/containers/systemd/users/%s\n' "$(stack_uid)"
  else
    printf '/etc/containers/systemd/%s\n' "${STACK_PROJECT:?}"
  fi
}

# The target's own unit: a plain systemd unit, which Quadlet does not read.
stack_target_dir() {
  if [[ "${STACK_ROOTLESS:-0}" == 1 ]]; then
    printf '%s/.config/systemd/user\n' "$(getent passwd "$(stack_uid)" | cut -d: -f6)"
  else
    printf '/etc/systemd/system\n'
  fi
}

# The units the stacks render to, from the .env beside them: into $1.
stack_render() {
  local out="$1"
  shift
  local args=(units "${ROOT}" "${out}" --env-dir "${STACK_ENV_DIR:?}")
  [[ "${STACK_ROOTLESS:-0}" == 1 ]] && args+=(--rootless)
  python3 "${STACK_TOOLS}/quadlet.py" "${args[@]}" "$@"
}

# The rendered units in place, those of services no longer enabled removed,
# the environment files the account's or root's alone, then a reload. Root.
stack_install() {
  local rendered units env_dir target owner
  rendered="$(mktemp -d)"
  stack_render "${rendered}" "$@" >/dev/null || { rm -rf "${rendered:?}"; return 1; }
  units="$(stack_unit_dir)"
  target="$(stack_target_dir)"
  env_dir="${STACK_ENV_DIR:?}"
  owner=root
  [[ "${STACK_ROOTLESS:-0}" == 1 ]] && owner="${STACK_ACCOUNT}"
  install -d -m 0755 "${units}" "${target}"
  install -d -m 0700 -o "${owner}" "${env_dir}"
  local f name
  for f in "${units}"/*.container; do
    [[ -e "${f}" ]] || continue
    name="$(basename "${f}")"
    [[ -e "${rendered}/${name}" ]] || rm -f -- "${f}" "${env_dir:?}/${name%.container}.env"
  done
  for f in "${rendered}"/*.container; do
    install -m 0644 "${f}" "${units}/$(basename "${f}")"
  done
  for f in "${rendered}"/env/*.env; do
    [[ -e "${f}" ]] || continue
    install -m 0600 -o "${owner}" "${f}" "${env_dir}/$(basename "${f}")"
  done
  install -m 0644 -o "${owner}" "${rendered}/${STACK_PROJECT}.target" "${target}/${STACK_PROJECT}.target"
  [[ "${owner}" != root ]] && chown -R "${owner}:" "$(dirname "$(dirname "${target}")")"
  rm -rf "${rendered:?}"
  if [[ "${STACK_ROOTLESS:-0}" == 1 ]]; then
    systemctl daemon-reload
  fi
  pm_ctl daemon-reload
  pm_ctl enable "${STACK_PROJECT}.target" >/dev/null 2>&1
}

# The services' unit names, from the rendered units in place.
stack_services() {
  local f
  for f in "$(stack_unit_dir)"/*.container; do
    [[ -e "${f}" ]] && basename "${f}" .container
  done
}

# Start the whole target, or the services named, each as its unit waits.
stack_up() {
  if (( $# )); then
    local units=()
    local s
    for s in "$@"; do units+=("${s}.service"); done
    pm_ctl start "${units[@]}"
  else
    pm_ctl start "${STACK_PROJECT}.target"
  fi
}

stack_down() {
  if (( $# )); then
    local units=()
    local s
    for s in "$@"; do units+=("${s}.service"); done
    pm_ctl stop "${units[@]}"
  else
    pm_ctl stop "${STACK_PROJECT}.target"
  fi
}

stack_restart() {
  local units=()
  local s
  for s in "$@"; do units+=("${s}.service"); done
  pm_ctl restart "${units[@]}"
}

# Each service's unit state and its container's, one line each.
stack_ps() {
  local s
  while IFS= read -r s; do
    printf '%-24s %-10s %s\n' "${s}" "$(pm_ctl is-active "${s}.service" 2>/dev/null)" \
      "$(pm ps -a --filter "label=PODMAN_SYSTEMD_UNIT=${s}.service" --format '{{.Names}} {{.Status}}' 2>/dev/null | head -1)"
  done < <(stack_services)
}

# A service's container name, as its unit gives it.
stack_container() {
  sed -n 's/^ContainerName=//p' "$(stack_unit_dir)/${1:?a service}.container"
}

stack_exec() {
  local svc="$1"
  shift
  pm exec "$(stack_container "${svc}")" "$@"
}

stack_logs() {
  local svc="$1"
  shift
  pm logs "$@" "$(stack_container "${svc}")"
}

# Every image the enabled services pull, at its pin.
stack_pull() {
  local image
  while IFS= read -r image; do
    pm pull -q "${image}" >/dev/null || { echo "could not pull ${image}" >&2; return 1; }
  done < <(python3 "${STACK_TOOLS}/quadlet.py" config "${ROOT}" --images --pulled)
}

# One service run once, as docker compose run --rm ran it: its settings,
# its environment from a file only the runner reads, and the command given.
stack_run() {
  local svc="${1:?a service}" envf rc args=()
  shift
  envf="$(mktemp)"
  python3 "${STACK_TOOLS}/quadlet.py" env "${ROOT}" "${svc}" > "${envf}" || { rm -f -- "${envf}"; return 1; }
  [[ "${STACK_ROOTLESS:-0}" == 1 && "$(id -u)" != "$(stack_uid)" ]] && chown "${STACK_ACCOUNT}" "${envf}"
  local rootless=()
  [[ "${STACK_ROOTLESS:-0}" == 1 ]] && rootless=(--rootless)
  mapfile -d '' -t args < <(python3 "${STACK_TOOLS}/quadlet.py" run-args "${ROOT}" "${svc}" --env-file "${envf}" "${rootless[@]}")
  if (( ${#args[@]} == 0 )); then
    rm -f -- "${envf}"
    return 1
  fi
  pm run --rm "${args[@]}" "$@"
  rc=$?
  rm -f -- "${envf}"
  return "${rc}"
}
