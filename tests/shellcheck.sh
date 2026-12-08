#!/usr/bin/env bash
# ShellCheck over every script the estate keeps, at warning level, each from
# its own directory so that its source= lines resolve as the script reads
# them. CI runs it (.github/workflows/ci.yml) with ShellCheck at the pin its
# workflow installs, and tests/sandbox.sh check runs it in a box built with
# the same pin, so a script passes here as it will there. A script not yet
# tracked by git is checked too, which CI, on a clean checkout, never meets.
#
#   tests/shellcheck.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
command -v shellcheck >/dev/null || { echo "shellcheck is not installed." >&2; exit 1; }
echo "ShellCheck $(shellcheck --version | sed -n 's/^version: //p')"

scripts() { git ls-files -z --cached --others --exclude-standard -- "$@"; }

status=0
for d in gateway standby media apps personal renovate; do
  echo "== ${d}"
  (cd "${d}" && scripts '*.sh' | xargs -0 -r -P "$(nproc)" -n 1 shellcheck -x -S warning) || status=1
done
echo "== tests and tools"
scripts 'tests/*.sh' 'tools/*.sh' | xargs -0 -r -P "$(nproc)" -n 1 shellcheck -x -S warning || status=1
exit "${status}"
