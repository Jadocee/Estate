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
# namespace with gluetun's by inode, and recreates only the ones that differ.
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
while IFS=$'\t' read -r name mode running pid service; do
  [[ "${mode}" == container:* ]] || continue
  if [[ "${running}" == "true" ]]; then
    have="$(readlink "/proc/${pid}/ns/net" 2>/dev/null || true)"
    [[ "${have}" == "${want}" ]] && continue
  elif [[ "${mode#container:}" == "${gluetun_id}" ]]; then
    # Stopped, but still pointed at the gluetun that is running: its restart
    # policy or its operator will bring it back into the right namespace.
    continue
  fi
  stale+=("${service}")
  echo "${name}: not in gluetun's current namespace"
done < <(docker ps -aq --filter label=com.docker.compose.project=media |
         xargs -r docker inspect -f '{{.Name}}{{"\t"}}{{.HostConfig.NetworkMode}}{{"\t"}}{{.State.Running}}{{"\t"}}{{.State.Pid}}{{"\t"}}{{index .Config.Labels "com.docker.compose.service"}}' |
         sed 's|^/||')

if (( ${#stale[@]} == 0 )); then
  exit 0
fi
echo "Recreating: ${stale[*]}"
docker compose up -d --no-deps --force-recreate "${stale[@]}"
