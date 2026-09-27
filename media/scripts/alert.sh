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

curl -fsS -m 20 \
  -H "Title: media VM: ${unit} failed" \
  -H "Tags: warning" \
  -d "$(hostname): ${unit} ended with result '${result}'. Newest backup: ${age}." \
  "${ALERT_URL}" >/dev/null
