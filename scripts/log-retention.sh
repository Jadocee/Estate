#!/usr/bin/env bash
# Installs the host side of log retention.
#
# Two jobs, both of which have to run outside Docker. Rotating Traefik's access
# log needs a USR1 signal to the container, which the socket proxy refuses by
# design (POST=0); pruning the archive needs the volume's real path. Vector
# handles collection and shipping — see stacks/observability.yaml.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

: "${LOG_RETENTION_DAYS:=14}"

command -v logrotate >/dev/null ||
  { echo "Install logrotate first: apt install logrotate" >&2; exit 1; }

for vol in gw_traefik_logs gw_logs_archive; do
  docker volume inspect "${vol}" >/dev/null 2>&1 ||
    { echo "Volume ${vol} does not exist — run scripts/host-prep.sh first." >&2; exit 1; }
done

TRAEFIK_LOGS="$(volume_path gw_traefik_logs)"
ARCHIVE="$(volume_path gw_logs_archive)"

# Rotation, not truncation: copytruncate would leave Traefik writing at its old
# offset into a fresh file. Traefik reopens its access log on USR1, and both
# CrowdSec and Vector follow the new inode of their own accord.
cat >/etc/logrotate.d/gateway-traefik <<ROTATE
${TRAEFIK_LOGS}/access.log {
    daily
    rotate 7
    size 64M
    missingok
    notifempty
    compress
    delaycompress
    create 0644 root root
    sharedscripts
    postrotate
        /usr/bin/docker kill --signal=USR1 gw-traefik >/dev/null 2>&1 || true
    endscript
}
ROTATE
chmod 0644 /etc/logrotate.d/gateway-traefik

cat >/etc/systemd/system/gateway-log-prune.service <<PRUNE
[Unit]
Description=Prune the gateway log archive beyond ${LOG_RETENTION_DAYS} days

[Service]
Type=oneshot
ExecStart=/usr/bin/find ${ARCHIVE} -mindepth 1 -maxdepth 1 -type d -mtime +${LOG_RETENTION_DAYS} -exec rm -rf {} +
PRUNE

cat >/etc/systemd/system/gateway-log-prune.timer <<'TIMER'
[Unit]
Description=Daily prune of the gateway log archive

[Timer]
OnCalendar=daily
Persistent=true
RandomizedDelaySec=1h

[Install]
WantedBy=timers.target
TIMER

systemctl daemon-reload
systemctl enable --now gateway-log-prune.timer

# The drill is only worth having if it runs unattended. Weekly is enough to
# catch a dump that stopped replaying without waiting for a real outage.
cat >/etc/systemd/system/gateway-restore-drill.service <<DRILL
[Unit]
Description=Verify the newest gateway backup can be restored

[Service]
Type=oneshot
WorkingDirectory=${ROOT}
ExecStart=${ROOT}/scripts/restore.sh --drill
DRILL

cat >/etc/systemd/system/gateway-restore-drill.timer <<'DRILLTIMER'
[Unit]
Description=Weekly gateway restore drill

[Timer]
OnCalendar=Sun 04:00
Persistent=true
RandomizedDelaySec=30m

[Install]
WantedBy=timers.target
DRILLTIMER

systemctl daemon-reload
systemctl enable --now gateway-restore-drill.timer

logrotate -d /etc/logrotate.d/gateway-traefik >/dev/null && echo "logrotate configuration parses."

cat <<SUMMARY

Installed:
  /etc/logrotate.d/gateway-traefik      daily, 7 generations, 64M cap
  gateway-log-prune.timer               archive kept ${LOG_RETENTION_DAYS} days
  gateway-restore-drill.timer           weekly, Sundays

Archive:  ${ARCHIVE}
Failures surface with: systemctl list-timers 'gateway-*'
SUMMARY
