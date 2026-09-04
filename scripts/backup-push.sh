#!/usr/bin/env bash
# Copies the newest backup off the Pi, encrypted.
#
#   ./scripts/backup-push.sh            push the newest backup, once
#   ./scripts/backup-push.sh --force    push it again even if it already went
#
# This is deliberately its own script and its own systemd unit rather than a
# step at the end of backup.sh, for three reasons that all bite:
#
#   - A failed push inside backup.sh fails gateway-backup.service, and alert.sh
#     would then report "gateway-backup.service failed / newest backup: 0h old"
#     — a contradiction the operator has to untangle before they can act. As
#     separate units the two failures say different things: the backup exists,
#     the copy off the device did not happen.
#   - backup.sh's ERR trap deletes the staging directory. A push inside that
#     trap's reach turns a network blip into a discarded backup.
#   - A push placed after the mv would run before the retention prune, or skip
#     it entirely on failure, so a bad night would also stop the pruning.
#
# It never retargets BACKUP_DEST at a mounted remote. Writing the backup
# straight to the network means a link that drops mid-run leaves no local copy
# at all, and the drill then has nothing to verify.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

DEST="${BACKUP_DEST:-/srv/backup/gateway}"
FORCE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,6p' "$0" | sed 's/^# \?//'; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
  shift
done

# Guarded like ALERT_URL (AGENTS.md §6): with the remote unset, schedule.sh
# installs neither the unit nor its timer and removes both if they were there.
# Reaching this script with nothing configured is therefore a mistake, and it
# says so rather than exiting 0 having copied nothing — an off-box backup that
# silently does nothing is indistinguishable from one that works right up until
# the day the SD card dies.
if [[ -z "${BACKUP_OFFBOX_REMOTE:-}" ]]; then
  echo "BACKUP_OFFBOX_REMOTE is unset — there is nowhere to push to." >&2
  exit 1
fi

# Everything in a backup is a credential: acme.json holds the wildcard's private
# key, gw_wg_easy holds every WireGuard peer key, gw_crowdsec_config holds the
# LAPI credentials and gw_adguard_conf holds the admin password hash. Invariant
# 7 refuses to write .env into the backup directory in plaintext for a weaker
# reason than this. Pushing that to third-party storage unencrypted is not a
# thing this script will do, so the recipient is required rather than optional.
if [[ -z "${BACKUP_AGE_RECIPIENT:-}" ]]; then
  echo "BACKUP_OFFBOX_REMOTE is set but BACKUP_AGE_RECIPIENT is not." >&2
  echo "A backup is entirely credentials — the wildcard private key, the" >&2
  echo "WireGuard peer keys, the LAPI credentials and AdGuard's admin hash." >&2
  echo "Refusing to push it in the clear. Set BACKUP_AGE_RECIPIENT." >&2
  exit 1
fi

for tool in rclone age; do
  command -v "${tool}" >/dev/null ||
    { echo "${tool} is not installed — apt install ${tool}" >&2; exit 1; }
done

[[ -d "${DEST}" ]] || { echo "No backup directory at ${DEST}." >&2; exit 1; }
NEWEST="$(find "${DEST}" -maxdepth 1 -type d -name '20*' | sort -r | head -n1)"
[[ -n "${NEWEST}" ]] || { echo "No backup found under ${DEST} to push." >&2; exit 1; }
STAMP="$(basename "${NEWEST}")"
MARKER="${NEWEST}/.pushed-offbox"

# The marker lives inside the backup it describes, not in a state file beside
# the tree: the retention prune removes it with its own generation, so there is
# nothing to go stale, and `ls -a` over the tree shows which generations made it
# off the device.
if [[ -f "${MARKER}" && ${FORCE} -eq 0 ]]; then
  echo "${STAMP} has already been pushed:"
  sed 's/^/    /' "${MARKER}"
  echo "Re-send it with --force."
  exit 0
fi

# A connection string (':s3,provider=…:bucket') configures its remote inline and
# has no entry to look up. A named remote does, and a typo in it otherwise only
# shows up as a transfer failure several minutes in.
if [[ "${BACKUP_OFFBOX_REMOTE}" != :* ]]; then
  # Captured, not piped into grep -q: under pipefail grep exits at the first
  # match, rclone takes SIGPIPE, and the pipeline reports failure — so a remote
  # that DOES exist would read as missing.
  remotes="$(rclone listremotes)"
  if ! grep -qx -- "${BACKUP_OFFBOX_REMOTE%%:*}:" <<<"${remotes}"; then
    echo "rclone has no remote named '${BACKUP_OFFBOX_REMOTE%%:*}'." >&2
    echo "Configure it as the same user this runs as: sudo rclone config" >&2
    echo "Known remotes: ${remotes//$'\n'/ }" >&2
    exit 1
  fi
fi

TARGET="${BACKUP_OFFBOX_REMOTE%/}/${STAMP}.tar.age"
# Staged with a leading dot so the drill's and this script's own '20*' globs
# cannot mistake a half-written encryption for a backup.
STAGE="${DEST}/.push-${STAMP}.tar.age"
trap 'rm -f "${STAGE}"' EXIT

# Cleared before the attempt, not after it. --force exists for "I do not trust
# what is up there", so a forced push that then fails must not leave a marker
# behind claiming the generation is safely off the device.
rm -f "${MARKER}"

echo "Encrypting ${STAMP} to ${BACKUP_AGE_RECIPIENT}"
# The archives inside are already compressed, so this only wraps them. age is
# public-key: the private half is not on the Pi, so a compromise of this host
# cannot read back what it pushed.
tar cf - -C "${DEST}" "${STAMP}" | age -r "${BACKUP_AGE_RECIPIENT}" -o "${STAGE}"
chmod 600 "${STAGE}"
bytes="$(stat -c %s "${STAGE}")"
sha="$(sha256sum "${STAGE}" | cut -d' ' -f1)"

echo "Uploading ${bytes} bytes to ${TARGET}"
# copyto, never sync. sync makes the remote mirror this host, which means a
# compromised or simply wrong Pi can delete every off-box copy — the one thing
# an off-box copy exists to survive. Nothing here ever deletes remotely;
# retention on the far side belongs to the provider's own lifecycle rules or
# object versioning, where this host's credential cannot reach it.
rclone copyto "${STAGE}" "${TARGET}" \
  --retries 3 --low-level-retries 10 --contimeout 60s --timeout 10m \
  --stats-one-line --stats 5m

# rclone verifies the transfer hash on backends that expose one, but not on all
# of them, so the object is looked at again afterwards. A push that reports
# success and left nothing there is the failure this whole script exists to
# prevent, and it must be able to fail.
# The || is not decoration: rclone exits 3 on a missing object, which under
# set -e would abort here with rclone's message and never reach the comparison
# below. Its stderr still shows; the check gets to state the actual problem.
remote_bytes="$(rclone lsf --format s "${TARGET}" | tr -d '[:space:]')" || remote_bytes=""
if [[ "${remote_bytes}" != "${bytes}" ]]; then
  echo "Uploaded ${bytes} bytes but the remote reports '${remote_bytes:-nothing}'." >&2
  exit 1
fi

cat > "${MARKER}" <<MARKER
remote=${TARGET}
pushed=$(date -Is)
bytes=${bytes}
sha256=${sha}
recipient=${BACKUP_AGE_RECIPIENT}
MARKER
chmod 600 "${MARKER}"

echo "Pushed ${STAMP} (${bytes} bytes, sha256 ${sha:0:16}…)"
echo "Fetch it back with: rclone copyto ${TARGET} ./${STAMP}.tar.age"
echo "Then:               age -d -i <private-key> ${STAMP}.tar.age | tar xf -"
