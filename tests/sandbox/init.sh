#!/usr/bin/env bash
# PID 1 of a sandbox box (tests/sandbox.sh): systemd, once the box stands as
# a host's own root would.
#
# Podman gives a container a private root mount, where a host's systemd
# leaves it shared, which rootless Podman in the box relies on. The box
# shares it again.
#
# systemd 257 refuses cgroup v1, and a machine that still mounts v1 gives the
# box v1's hierarchies. There the box, privileged as it runs, mounts cgroup2
# in their place, moves itself into a cgroup named for it so that no two
# boxes share one, and starts systemd in a cgroup namespace rooted there. That
# hierarchy holds only the controllers v1 has not claimed, which boot.sh
# reports. A cgroup2 machine needs none of this.
set -u

mount --make-rshared /

if [[ "$(stat -fc %T /sys/fs/cgroup)" != cgroup2fs ]]; then
  umount -R /sys/fs/cgroup 2>/dev/null
  mount -t cgroup2 none /sys/fs/cgroup ||
    { echo "estate-sandbox: could not mount a cgroup2 hierarchy, which systemd 257 needs." >&2; exit 1; }
  own="/sys/fs/cgroup/estate-sandbox/$(hostname)"
  mkdir -p "${own}" && echo $$ > "${own}/cgroup.procs" ||
    { echo "estate-sandbox: could not move into ${own}." >&2; exit 1; }
  umount /sys/fs/cgroup
  exec unshare --cgroup /bin/sh -c 'mount -t cgroup2 none /sys/fs/cgroup && exec /lib/systemd/systemd "$@"' sh "$@"
fi
exec /lib/systemd/systemd "$@"
