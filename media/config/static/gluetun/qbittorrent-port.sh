#!/bin/sh
# gluetun runs this with the port the provider has just forwarded
# (VPN_PORT_FORWARDING_UP_COMMAND), and tells qBittorrent to listen on it.
#
# gluetun waits for the command before it starts keeping the forward alive,
# so this must return at once: a ProtonVPN mapping lapses within a minute
# without its keep-alive. The retries run detached, logging to gluetun's own
# stdout, because gluetun also waits for every holder of the pipes it gave
# the command to close them.
set -eu

port="${1:-}"
case "${port}" in
  '' | *[!0-9]*) echo "qbittorrent-port: '${port}' is not a port" >&2; exit 1 ;;
esac

(
  exec >/proc/1/fd/1 2>&1
  # The key reaches wget in a wgetrc of its own, not as --header: an argument
  # is in a /proc cmdline every account on the VM can read. wget takes
  # --config only from a regular file (utils.c, file_exists_p), not stdin.
  conf="$(mktemp)"
  trap 'rm -f "${conf}"' EXIT
  printf 'header = Authorization: Bearer %s\n' "${QBITTORRENT_API_KEY}" >"${conf}"
  tries=0
  until wget -q -O /dev/null -T 10 --config="${conf}" \
      --post-data "json={\"listen_port\":${port},\"random_port\":false,\"upnp\":false}" \
      http://127.0.0.1:8080/api/v2/app/setPreferences; do
    tries=$((tries + 1))
    if [ "${tries}" -ge 30 ]; then
      echo "qbittorrent-port: qBittorrent did not take port ${port} after ${tries} attempts"
      exit 1
    fi
    sleep 10
  done
  echo "qbittorrent-port: qBittorrent now listens on ${port}"
) &
