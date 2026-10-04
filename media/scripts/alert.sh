#!/usr/bin/env bash
# Reports a failed unit to ALERT_URL. Called by media-alert@.service, which is
# every scheduled unit's OnFailure= handler - a notifier that ran inside the
# stack would be down in exactly the failures worth hearing about.
#
# The message names the unit, its result and the age of the newest backup,
# and never carries log output: the logs hold API keys and addresses, and a
# notification service is a weaker place to keep them than this VM.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

unit="${1:?usage: alert.sh UNIT}"
[[ -n "${ALERT_URL:-}" ]] || exit 0

result="$(systemctl show -p Result --value "${unit}" 2>/dev/null || echo unknown)"
newest="$(find "${BACKUP_DEST}" -maxdepth 1 -name 'media-*.tar.gz' -printf '%T@\n' 2>/dev/null | sort -n | tail -n1)"
if [[ -n "${newest}" ]]; then
  age="$(( ($(date +%s) - ${newest%.*}) / 3600 ))h old"
else
  age="none found"
fi

# The URL goes in on stdin, not argv: an ntfy topic is the credential, and an
# argument is readable from /proc/<pid>/cmdline by every local account while
# curl runs. The gateway's alert.sh does the same.
code="$(printf 'url = "%s"\n' "${ALERT_URL}" |
  curl -K - -fsS -m 20 -o /dev/null -w '%{http_code}' \
    -H "Title: media VM: ${unit} failed" \
    -H "Tags: warning" \
    -d "$(hostname): ${unit} ended with result '${result}'. Newest backup: ${age}.")" || exit
# -f fails only 400 and above; a redirect, which curl does not follow here,
# delivered nothing.
[[ "${code}" == 2?? ]] || { echo "ALERT_URL answered ${code}: the alert was not delivered." >&2; exit 1; }
