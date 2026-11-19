#!/usr/bin/env bash
# One run of Renovate against the repository, from compose.yaml's image. It
# is what renovate-run.service runs, which renovate-run.timer starts weekly
# and `make run` starts by hand, and what the GitHub workflow runs when it is
# started by hand, so every run is the same run.
#
# On this VM the token and the repository come from .env; in the workflow,
# where there is no .env, from the environment the workflow gives it. The
# token reaches Docker in the environment and never as an argument, which
# every local account could read from /proc while the run lasted.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

if [[ -f .env ]]; then
  load_env .env
elif [[ "${GITHUB_ACTIONS:-}" != true ]]; then
  echo "Missing ${ROOT}/.env - copy .env.example, then fill it in (docs/02-install.md)." >&2
  exit 1
fi
if [[ -z "${RENOVATE_TOKEN:-}" ]]; then
  echo "RENOVATE_TOKEN is empty: Renovate cannot run. docs/02-install.md, section 2, says which token it needs." >&2
  exit 1
fi
if [[ ! "${RENOVATE_TOKEN}" =~ ${RENOVATE_TOKEN_FORM} ]]; then
  echo "RENOVATE_TOKEN is not a GitHub token as GitHub writes one (github_pat_... or ghp_...)." >&2
  exit 1
fi
if [[ -z "${RENOVATE_REPOSITORY:-}" ]]; then
  echo "RENOVATE_REPOSITORY is empty: name the repository as owner/name." >&2
  exit 1
fi
export RENOVATE_TOKEN RENOVATE_REPOSITORY
docker compose version >/dev/null 2>&1 ||
  { echo "docker compose is missing: setup's packages step installs it." >&2; exit 1; }

# -T: no terminal, so the journal receives the log as Renovate writes it.
# --rm: the container goes with the run, and its environment, token
# included, with it; the cache volume stays.
exec docker compose --profile job run --rm -T --quiet-pull renovate
