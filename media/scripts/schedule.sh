#!/usr/bin/env bash
# Installs the host timers. They run outside Docker on purpose: the namespace
# repair acts on containers, the backup must not depend on the stack it backs
# up, and an alert raised from inside the stack would be down in the failures
# worth hearing about.
#
#   media-heal.timer    every 2 minutes  scripts/heal.sh
#   media-backup.timer  nightly          scripts/backup.sh
#   media-drill.timer   weekly           scripts/restore.sh --drill
#   media-smoke.timer   daily            scripts/smoke.sh
#
# With ALERT_URL set, each service names media-alert@%n.service in OnFailure=;
# with it unset, the handler is removed and no unit refers to it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

# Each unit is installed 0644, as root runs what it names: written by a
# redirection, it would take the caller's umask, or keep an earlier file's mode.
units=/etc/systemd/system
on_failure=""
if [[ -n "${ALERT_URL:-}" ]]; then
  on_failure="OnFailure=media-alert@%n.service"
  install -T -m 0644 /dev/stdin "${units}/media-alert@.service" <<UNIT
[Unit]
Description=Report the failure of %i

[Service]
Type=oneshot
TimeoutStartSec=2min
ExecStart=${ROOT}/scripts/alert.sh %i
UNIT
else
  rm -f "${units}/media-alert@.service"
fi

# Type=oneshot has no start timeout by default, so a wedged docker or a hung
# dump would sit in 'activating' forever and never reach 'failed' - and so
# never alert. Each gets a bound.
#
# That bound starts with the unit, which never starts behind a Docker that
# never reports itself started, and docker-ce's unit gives dockerd no bound
# (TimeoutStartSec=0). The job's own bound runs from its queueing, through the
# wait and the run (systemd.unit(5)): the unit's, and fifteen minutes for
# Docker, which systemd adds up. A job that runs out ends 'timeout' and
# triggers OnFailure= (systemd 257, job.c).
service() {
  local name="$1" timeout="$2" exec="$3" description="$4" docker="${5:-Requires}"
  install -T -m 0644 /dev/stdin "${units}/${name}.service" <<UNIT
[Unit]
Description=${description}
After=docker.service
${docker}=docker.service
JobTimeoutSec=${timeout} 15min
${on_failure}

[Service]
Type=oneshot
TimeoutStartSec=${timeout}
WorkingDirectory=${ROOT}
ExecStart=${exec}
UNIT
}

timer() {
  local name="$1" description="$2"
  shift 2
  {
    printf '[Unit]\nDescription=%s\n\n[Timer]\n' "${description}"
    printf '%s\n' "$@"
    printf '\n[Install]\nWantedBy=timers.target\n'
  } | install -T -m 0644 /dev/stdin "${units}/${name}.timer"
}

service media-heal 5min "${ROOT}/scripts/heal.sh" "Rejoin gluetun's namespace members to its current namespace"
timer media-heal "Every two minutes, rejoin stale namespace members" \
  "OnBootSec=3min" "OnUnitActiveSec=2min" "AccuracySec=15s"

# Wants=, not Requires=: a required unit that fails to start cancels this one
# (systemd.unit(5)), and backup.sh needs Docker only for the Postgres dumps.
service media-backup 2h "${ROOT}/scripts/backup.sh" "Back up the media stack's configuration and databases" Wants
timer media-backup "Nightly media stack backup" \
  "OnCalendar=*-*-* 03:15" "RandomizedDelaySec=20min" "Persistent=true"

service media-drill 1h "${ROOT}/scripts/restore.sh --drill" "Prove the newest media backup restores"
timer media-drill "Weekly media restore drill" \
  "OnCalendar=Sun *-*-* 04:40" "RandomizedDelaySec=20min" "Persistent=true"

# Longer than the fifteen minutes jellyfin-transcode.sh gives the card's
# probe, which the smoke test reaches only after its own probes have waited
# out theirs: a card that hangs then fails by name, and the host checks after
# it still run.
service media-smoke 30min "${ROOT}/scripts/smoke.sh" "Prove the running media stack works and does not leak"
timer media-smoke "Daily media smoke test" \
  "OnCalendar=*-*-* 05:30" "RandomizedDelaySec=20min" "Persistent=true"

systemctl daemon-reload
for t in media-heal media-backup media-drill media-smoke; do
  systemctl enable --now "${t}.timer" >/dev/null
done
systemctl list-timers 'media-*' --no-pager
