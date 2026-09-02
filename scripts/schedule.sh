#!/usr/bin/env bash
# Installs the gateway's scheduled host maintenance: log rotation, archive
# pruning, the nightly backup and the weekly restore drill.
#
# All of it runs outside Docker because it has to. Rotating Traefik's access log
# needs a USR1 signal to the container, which the socket proxy refuses by design
# (POST=0); pruning the archive needs the volume's real path; and a backup that
# depends on the stack being healthy is no use when it is not.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

: "${LOG_RETENTION_DAYS:=14}"
: "${BACKUP_DEST:=/srv/backup/gateway}"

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
    missingok
    notifempty
    compress
    delaycompress
    create 0644 root root
    sharedscripts
    postrotate
        # Traefik reopens its access log on USR1. If the signal fails while the
        # container IS running, Traefik keeps writing to the rotated inode and
        # every HTTP detection stops - so that case is logged rather than
        # discarded. A container that is simply absent is not an error.
        if /usr/bin/docker inspect -f '{{.State.Running}}' gw-traefik 2>/dev/null | grep -q true; then
            /usr/bin/docker kill --signal=USR1 gw-traefik >/dev/null 2>&1 ||
                logger -t gateway-logrotate -p daemon.err \
                    "USR1 to gw-traefik failed; Traefik is still writing to the rotated file"
        fi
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

# Nothing scheduled a backup, so the drill below had nothing to verify and
# exited "No backup found" every Sunday. Nightly, an hour before the drill.
cat >/etc/systemd/system/gateway-backup.service <<BACKUP
[Unit]
Description=Snapshot gateway volumes and the Authentik database
Requires=docker.service
After=docker.service

[Service]
Type=oneshot
WorkingDirectory=${ROOT}
ExecStart=${ROOT}/scripts/backup.sh
BACKUP

cat >/etc/systemd/system/gateway-backup.timer <<'BACKUPTIMER'
[Unit]
Description=Nightly gateway backup

[Timer]
OnCalendar=*-*-* 03:00:00
Persistent=true
RandomizedDelaySec=15m

[Install]
WantedBy=timers.target
BACKUPTIMER

systemctl daemon-reload
systemctl enable --now gateway-backup.timer

# The drill is only worth having if it runs unattended. Weekly is enough to
# catch a dump that stopped replaying without waiting for a real outage.
cat >/etc/systemd/system/gateway-restore-drill.service <<DRILL
[Unit]
Description=Verify the newest gateway backup can be restored
Requires=docker.service
After=docker.service gateway-backup.service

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

if logrotate -d /etc/logrotate.d/gateway-traefik >/dev/null 2>&1; then
  echo "logrotate configuration parses."
else
  echo "WARNING: logrotate rejected the generated configuration." >&2
fi

cat <<SUMMARY

Installed:
  /etc/logrotate.d/gateway-traefik      daily, 7 generations
  gateway-log-prune.timer               archive kept ${LOG_RETENTION_DAYS} days
  gateway-backup.timer                  nightly at 03:00
  gateway-restore-drill.timer           weekly, Sundays at 04:00

Archive:  ${ARCHIVE}
Backups:  ${BACKUP_DEST}
Schedules:  systemctl list-timers 'gateway-*'
Failures:   systemctl list-units --failed 'gateway-*'
SUMMARY
