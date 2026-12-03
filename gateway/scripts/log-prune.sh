#!/usr/bin/env bash
# Prunes the log archive. Vector names each day directory by the day its lines
# were stamped, in TZ's zone, so a day goes once its name is more than DAYS days
# old, whatever its mtime: a line filed late under a day already pruned, as
# each old line Squid's entrypoint repeated until 2026-12-02 was, recreates
# that day, and by its mtime it would stay DAYS more (AGENTS.md §7.27).
# Anything else in the archive goes by its mtime, as everything did before.
# gateway-log-prune.service runs it daily with TZ set.
#
#   log-prune.sh ARCHIVE DAYS
set -euo pipefail

archive="${1:?usage: log-prune.sh ARCHIVE DAYS}"
days="${2:?usage: log-prune.sh ARCHIVE DAYS}"
if [[ ! "${days}" =~ ^[0-9]+$ ]]; then
  echo "log-prune: DAYS must be a whole number of days, not ${days}" >&2
  exit 2
fi
if [[ ! -d "${archive}" ]]; then
  echo "log-prune: ${archive} is not a directory" >&2
  exit 1
fi

cutoff="$(date -d "${days} days ago" +%F)"
shopt -s nullglob
for dir in "${archive}"/*/; do
  dir="${dir%/}"
  name="${dir##*/}"
  if [[ "${name}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ && "${name}" < "${cutoff}" ]]; then
    rm -rf -- "${dir:?}"
  fi
done
find "${archive}" -mindepth 1 -maxdepth 1 -type d \
  ! -regex '.*/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' -mtime "+${days}" -exec rm -rf {} +
