#!/usr/bin/env bash
# Rejoins gluetun's namespace members to the namespace gluetun actually has.
#
# A member joins gluetun's network namespace once, when it starts. When Docker
# restarts gluetun - a crash, the restart policy, a daemon restart - gluetun
# gets a fresh namespace and every member is left in the old one, with no
# interfaces at all. That fails closed, which is right, and stays broken until
# someone notices, which is not. Compose recreates members only when Compose
# itself recreates gluetun (depends_on: restart: true).
#
# Run every two minutes by media-heal.timer. It compares each member's
# namespace with gluetun's by inode, and recreates only the ones that differ;
# an orphan among them fails the run by name, after the rest have rejoined.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
cd "${ROOT}"

gluetun_id="$(docker inspect -f '{{.Id}}' media-gluetun 2>/dev/null || true)"
gluetun_pid="$(docker inspect -f '{{if .State.Running}}{{.State.Pid}}{{end}}' media-gluetun 2>/dev/null || true)"
if [[ -z "${gluetun_pid}" || "${gluetun_pid}" == "0" ]]; then
  echo "media-gluetun is not running; its members have no network, as intended."
  exit 0
fi
want="$(readlink "/proc/${gluetun_pid}/ns/net")"

stale=()
orphans=()
enabled=""
declared=""
while IFS=$'\t' read -r name mode running pid service; do
  [[ "${mode}" == container:* ]] || continue
  if [[ "${running}" == "true" ]]; then
    have="$(readlink "/proc/${pid}/ns/net" 2>/dev/null || true)"
    [[ "${have}" == "${want}" ]] && continue
    # An orphan, whose service no stack file declares any more, and which
    # make down, make restore and a plain up leave running: named to Compose,
    # it would make Compose refuse the whole recreate, every member with it.
    [[ -n "${declared}" ]] || declared="$(docker compose --profile '*' config --services)"
    if ! grep -qxF "${service}" <<< "${declared}"; then
      echo "${name}: not in gluetun's current namespace, and no stack file declares its service, ${service}"
      orphans+=("${name}")
      continue
    fi
    echo "${name}: not in gluetun's current namespace"
  elif [[ "${mode#container:}" == "${gluetun_id}" ]]; then
    # Stopped, but still pointed at the gluetun that is running: its restart
    # policy or its operator will bring it back into the right namespace.
    continue
  else
    # Stopped, and pointed at a gluetun that is gone, so only a recreate
    # starts it again - unless COMPOSE_PROFILES leaves it out, which keeps it
    # down, and naming it to Compose below would turn its profile back on.
    [[ -n "${enabled}" ]] || enabled="$(docker compose config --services)"
    grep -qxF "${service}" <<< "${enabled}" || continue
    echo "${name}: stopped, and joined to a gluetun that is gone"
  fi
  stale+=("${service}")
done < <(docker ps -aq --filter label=com.docker.compose.project=media |
         xargs -r docker inspect -f '{{.Name}}{{"\t"}}{{.HostConfig.NetworkMode}}{{"\t"}}{{.State.Running}}{{"\t"}}{{.State.Pid}}{{"\t"}}{{index .Config.Labels "com.docker.compose.service"}}' |
         sed 's|^/||')

if (( ${#stale[@]} > 0 )); then
  echo "Recreating: ${stale[*]}"
  docker compose up -d --no-deps --force-recreate "${stale[@]}"
fi
if (( ${#orphans[@]} > 0 )); then
  echo "Left with no network, as Compose has no service to recreate them from: ${orphans[*]} - docker rm -f ${orphans[*]}" >&2
  exit 1
fi
