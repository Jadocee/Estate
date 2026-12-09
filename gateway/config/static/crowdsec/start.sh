#!/bin/bash
# CrowdSec's entrypoint on the gateway, run ahead of the image's own
# (/docker_start.sh at v1.8.2), so that a start without the internet still
# brings up the LAPI, AppSec and the bans CrowdSec holds (docs/03-security.md,
# CrowdSec). Two things at a start need the internet otherwise:
#
#   - each cscli install the entrypoint runs asks version.crowdsec.net which
#     hub branch to use, unless cscli.hub_branch names one, and fails without
#     an answer, which ends the entrypoint under its set -e
#     (cmd/crowdsec-cli/core/require/branch.go at v1.8.2)
#   - the LAPI logs in to the Central API unless the token it saved is still
#     valid, and does not start when that login fails (NewAPIC,
#     pkg/apiserver/apic.go at v1.8.2)
#
# When either fails, this writes config.yaml.local, which cscli and CrowdSec
# read over config.yaml: the hub branch the version host last named, and the
# Central API's credentials read from /dev/null, which CrowdSec takes for an
# engine never registered, starting without the Central API. Every five
# minutes after, it tries each again, takes out each part that now succeeds,
# and reloads CrowdSec once the Central API's login does. config.yaml.local is
# this script's while its first line is MARK, and left alone otherwise.
set -u
umask 077

CONFIG=/etc/crowdsec/config.yaml
LOCAL=/etc/crowdsec/config.yaml.local
BRANCH=/etc/crowdsec/hub-branch
MARK="# start.sh: written at a start that CrowdSec's hosts failed, and taken out part by part as they serve again."

say() { printf 'start.sh: %s\n' "$*"; }

ours() { [[ -f "${LOCAL}" && "$(head -n 1 "${LOCAL}" 2>/dev/null)" == "${MARK}" ]]; }

# fresh NOTE ARGS...: cscli ARGS on a copy of config.yaml with no
# config.yaml.local beside it, so the answer is the hosts' and not this
# script's own. When cscli fails, its last line of error goes to NOTE, where
# NOTE is not empty. This shell stops cscli after 30 seconds: BusyBox's
# timeout would leave its timer to PID 1, and CrowdSec, as PID 1, never
# collects a process that ends there.
fresh() {
  local note="$1" dir pid rc i timed=0
  shift
  dir="$(mktemp -d)" || return 1
  if ! cp "${CONFIG}" "${dir}/config.yaml"; then
    rm -rf "${dir:?}"
    return 1
  fi
  cscli -c "${dir}/config.yaml" "$@" </dev/null 2>"${dir}/err" &
  pid=$!
  for (( i = 0; i < 30; i++ )); do
    kill -0 "${pid}" 2>/dev/null || break
    sleep 1
  done
  if (( i == 30 )) && kill "${pid}" 2>/dev/null; then timed=1; fi
  wait "${pid}"
  rc=$?
  if (( rc != 0 )) && [[ -n "${note}" ]]; then
    if (( timed )); then echo "no answer within 30 seconds"; else tail -n 1 "${dir}/err"; fi > "${note}"
  fi
  rm -rf "${dir:?}"
  return "${rc}"
}

# hub_answers NOTE: the branch cscli chooses, kept for a start the version
# host does not answer.
hub_answers() {
  local branch
  branch="$(fresh "$1" hub branch)" || return 1
  [[ "${branch}" =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  printf '%s\n' "${branch}" > "${BRANCH}"
}

# capi_answers NOTE: a login, whose token cscli saves where the LAPI looks for
# one.
capi_answers() { fresh "$1" capi status >/dev/null; }

registered() {
  local creds
  creds="$(yq e '.api.server.online_client.credentials_path // ""' "${CONFIG}" 2>/dev/null)"
  [[ -n "${creds}" && "${creds}" != /dev/null ]] && grep -qE '^login: *[^[:space:]]' "${creds}" 2>/dev/null
}

# write_local HUB CAPI: each 1 where it failed.
write_local() {
  local branch
  if (( ! $1 && ! $2 )); then
    rm -f "${LOCAL}"
    return 0
  fi
  branch="$(cat "${BRANCH}" 2>/dev/null)"
  [[ "${branch}" =~ ^[A-Za-z0-9._-]+$ ]] || branch=master
  {
    printf '%s\n' "${MARK}"
    if (( $1 )); then printf 'cscli:\n  hub_branch: %s\n' "${branch}"; fi
    if (( $2 )); then printf 'api:\n  server:\n    online_client:\n      credentials_path: /dev/null\n'; fi
  } > "${LOCAL}.new" && mv -f "${LOCAL}.new" "${LOCAL}"
}

recheck() {
  local had_hub had_capi hub capi
  while sleep 300; do
    ours || continue
    had_hub=0 had_capi=0
    grep -q '^cscli:' "${LOCAL}" && had_hub=1
    grep -q '^api:' "${LOCAL}" && had_capi=1
    hub="${had_hub}" capi="${had_capi}"
    if (( had_hub )) && hub_answers ""; then hub=0; fi
    if (( had_capi )) && capi_answers ""; then capi=0; fi
    (( hub == had_hub && capi == had_capi )) && continue
    write_local "${hub}" "${capi}"
    if (( had_hub && ! hub )); then say "the hub's version host answers again, so cscli chooses its hub branch itself."; fi
    if (( had_capi && ! capi )) && [[ "$(cat /proc/1/comm 2>/dev/null)" == crowdsec ]]; then
      say "a login to the Central API succeeded, so CrowdSec reloads to return to it."
      kill -HUP 1
    fi
  done
}

if [[ ! -f "${CONFIG}" ]]; then
  :
elif [[ -e "${LOCAL}" ]] && ! ours; then
  say "${LOCAL} is not this script's, so it is left as it is and CrowdSec starts as its image would."
else
  rm -f "${LOCAL}"
  notes="$(mktemp -d)" || notes=""
  hub=0 capi=0 capi_job=""
  hub_answers "${notes:+${notes}/hub}" &
  hub_job=$!
  if registered; then
    capi_answers "${notes:+${notes}/capi}" &
    capi_job=$!
  fi
  wait "${hub_job}" || hub=1
  if [[ -n "${capi_job}" ]]; then wait "${capi_job}" || capi=1; fi
  if (( hub || capi )); then
    write_local "${hub}" "${capi}"
    if (( hub )); then
      say "the hub's version host did not answer, so cscli uses hub branch $(sed -n 's/^  hub_branch: //p' "${LOCAL}") until it does."
      if [[ -n "${notes}" && -s "${notes}/hub" ]]; then say "cscli hub branch said: $(<"${notes}/hub")"; fi
    fi
    if (( capi )); then
      say "a login to the Central API failed, so CrowdSec starts without it, from the bans it holds, and returns to it once one succeeds."
      if [[ -n "${notes}" && -s "${notes}/capi" ]]; then say "cscli capi status said: $(<"${notes}/capi")"; fi
    fi
    recheck &
  fi
  if [[ -n "${notes}" ]]; then rm -rf "${notes:?}"; fi
fi

exec /bin/bash /docker_start.sh "$@"
