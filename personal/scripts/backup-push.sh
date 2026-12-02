#!/usr/bin/env bash
# Copies the newest backup off the VM, encrypted.
#
#   ./scripts/backup-push.sh            push the newest archive, once
#   ./scripts/backup-push.sh --force    push it again even if it already went
#
# Ported from gateway/scripts/backup-push.sh. It is its own script
# and its own systemd unit rather than a step at the end of backup.sh, for
# three reasons that all bite:
#
#   - A failed push inside backup.sh fails personal-backup.service, and
#     alert.sh would then report "personal-backup.service failed. Newest
#     backup: 0h old". A contradiction to untangle before acting. As separate
#     units the two failures say different things: the archive exists, the
#     copy off the VM did not happen.
#   - backup.sh's EXIT trap removes its staging directory. A push inside its
#     reach turns a network blip into a discarded backup.
#   - A push placed before the prune would skip it on failure, so a bad night
#     upstream would also stop the pruning, and fill the disk.
#
# It never retargets BACKUP_DEST at a mounted remote. Writing the backup
# straight to the network means a link that drops mid-run leaves no local copy
# at all, and the drill then has nothing to verify.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"

FORCE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,5p' "$0" | sed 's/^# \?//'; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
  shift
done
require_root

# With the remote unset, schedule.sh installs neither the unit nor its timer
# and removes both if they were there. Reaching this script with nothing
# configured is therefore a mistake, and it says so rather than exiting 0
# having copied nothing: an off-VM copy that silently does nothing cannot be
# told from one that works, right up until the day the disk dies.
if [[ -z "${BACKUP_OFFBOX_REMOTE:-}" ]]; then
  echo "BACKUP_OFFBOX_REMOTE is unset: there is nowhere to push to." >&2
  exit 1
fi

# An archive is the household's finances: the budgets, the portfolio, the
# address book, and .env inside it is encrypted, but the rest is not.
# Third-party storage is not a place this script will put that in the clear,
# so the recipient is required, as validate.sh requires it anyway.
if [[ -z "${BACKUP_AGE_RECIPIENT:-}" ]]; then
  echo "BACKUP_OFFBOX_REMOTE is set but BACKUP_AGE_RECIPIENT is not." >&2
  echo "An archive holds the budgets, the portfolio and the address book in the clear." >&2
  echo "Refusing to push it unencrypted. Set BACKUP_AGE_RECIPIENT." >&2
  exit 1
fi

for tool in rclone age; do
  command -v "${tool}" >/dev/null ||
    { echo "${tool} is not installed: apt install ${tool}" >&2; exit 1; }
done

# A named remote and a path, never a connection string.
# ':s3,...,secret_...=...:b' or 'b2,key=...:bucket' carries the credential in
# the value, and from there into rclone's argv for the length of the upload,
# where any local account reads it in /proc, into this unit's journal, and
# into the mark below. In root's rclone.conf it reaches none of them. The
# value is not repeated here for the same reason.
REMOTE_NAME="${BACKUP_OFFBOX_REMOTE%%:*}"
if [[ "${BACKUP_OFFBOX_REMOTE}" != *:* || -z "${REMOTE_NAME}" || "${REMOTE_NAME}" == *[,=]* ]]; then
  echo "BACKUP_OFFBOX_REMOTE must be a named rclone remote and a path, such as b2:house-backups/personal." >&2
  echo "An inline connection string or ',key=value' override puts the credential on rclone's" >&2
  echo "command line and in the journal. Configure the remote with: sudo rclone config" >&2
  exit 1
fi

DEST="${BACKUP_DEST}"
[[ -d "${DEST}" ]] || { echo "No backup directory at ${DEST}." >&2; exit 1; }

# One push at a time: two write the same staging file. So a staging file that
# exists while this holds the lock was left by a push killed outright. Its own
# lock beside the backup's, not that one: an upload bounded by a home
# connection must never make a backup or a drill wait.
LOCK_DIR=/run/selfhost-personal
install -d -m 0700 "${LOCK_DIR}"
exec 8>"${LOCK_DIR}/push.lock"
flock -n 8 || { echo "Another push is running. Try again once it has finished." >&2; exit 1; }
find "${DEST}" -mindepth 1 -maxdepth 1 -type f -name '.push-*.tar.gz.age' -delete

# A backup still running (a late night, a slow dump) would leave tonight's
# archive to tomorrow's push, so this waits for the backup lock to be free,
# up to an hour, and lets go of it at once: it holds no lock a backup or a
# drill could wait on while it uploads.
exec 9>"${LOCK_DIR}/backup.lock"
if ! flock -s -n 9; then
  echo "A backup, a drill or a restore holds ${LOCK_DIR}/backup.lock. Waiting up to 60 minutes for it to finish."
  flock -s -w 3600 9 ||
    echo "It is still held after 60 minutes. Pushing the newest archive finished before it."
fi
exec 9>&-

# backup.sh names each archive by its stamp. The newest stamp is the newest.
ARCHIVE="$(find "${DEST}" -mindepth 1 -maxdepth 1 -type f -name 'personal-*.tar.gz' -printf '%f\n' | sort | tail -n1)"
[[ -n "${ARCHIVE}" ]] || { echo "No backup found under ${DEST} to push." >&2; exit 1; }
MARKER="${DEST}/${ARCHIVE}.pushed"

# A typo in the remote's name otherwise only shows up as a transfer failure
# several minutes in. Captured, not piped into grep -q: under pipefail grep
# exits at the first match, rclone takes SIGPIPE, and the pipeline reports
# failure, so a remote that DOES exist would read as missing.
remotes="$(rclone listremotes)"
if ! grep -qx -- "${REMOTE_NAME}:" <<<"${remotes}"; then
  echo "rclone has no remote named '${REMOTE_NAME}'." >&2
  echo "Configure it as the same user this runs as: sudo rclone config" >&2
  echo "Known remotes: ${remotes//$'\n'/ }" >&2
  exit 1
fi

# Asked of the remote, not assumed: a probe is written beside the archives and
# this credential tries to delete it for good. --b2-hard-delete, because B2's
# default is to hide, which any key that can write may do and which keeps the
# version. Whether the key can destroy one is the question. The probe must
# still be listed afterwards.
#
# A new name every run. rclone's hard delete removes the newest version alone
# (backend/b2/b2.go, Remove and deleteByID), and an upload to a name already
# there adds a version beside the old ones. Under one fixed name, the probe a
# scoped key could not delete on its first night stood in for every probe
# after it: a key that could delete removed its own write, the older version
# became current, and the check passed for good (the gateway observed it
# against a versioned B2 stand-in). Each run therefore leaves one probe of a
# few bytes, which the bucket's lifecycle rules can expire.
#
# What it asks: on B2, b2_delete_file_version, which needs deleteFiles. On S3,
# a DeleteObject with no version id (backend/s3/s3.go, Remove). B2's
# writeBuckets, which could set a lifecycle rule that deletes on the key's
# behalf, and S3's DeleteObjectVersion are not exercised. docs/05-operations.md
# names each, and the message below claims no more than the probe.
#
# Every S3 write here passes S3_WRITE. --s3-no-check-bucket: without it rclone
# 1.60.1 asks S3 to create the bucket before its first write to one it has not
# yet seen (backend/s3/s3.go, makeBucket), a key scoped as
# docs/05-operations.md says is refused, and the push stops there (observed by
# the gateway against a MinIO stand-in). --s3-acl bucket-owner-full-control:
# rclone 1.60.1 sends every upload with a canned ACL, private when none is set
# (backend/s3/s3.go, NewFs). A bucket with ACLs disabled, AWS's default for a
# new one, refuses any ACL but this one, and where ACLs are on the key may set
# this one alone (docs/05-operations.md). Without it every upload was refused
# (this push against a SeaweedFS stand-in). A B2 remote ignores both, as an S3
# one ignores --b2-hard-delete.
S3_WRITE=(--s3-no-check-bucket --s3-acl bucket-owner-full-control)
probe_delete() {
  local probe probe_rc=0 probe_left
  probe="${BACKUP_OFFBOX_REMOTE%/}/.personal-delete-probe-$(date -u +%Y%m%dT%H%M%S%N)"
  if ! date -Is | rclone rcat "${probe}" "${S3_WRITE[@]}" --contimeout 60s --timeout 5m; then
    echo "Could not write ${probe}, so whether this credential can delete is unknown." >&2
    return 1
  fi
  rclone deletefile --b2-hard-delete "${probe}" --contimeout 60s --timeout 5m >/dev/null 2>&1 || true
  # rclone lists a missing object as a missing directory: exit 3, or nothing.
  probe_left="$(rclone lsf "${probe}" --contimeout 60s --timeout 5m 2>/dev/null)" || probe_rc=$?
  if [[ ${probe_rc} -eq 0 && -n "${probe_left}" ]]; then
    echo "This credential could not delete the probe it wrote."
  elif [[ ${probe_rc} -eq 0 || ${probe_rc} -eq 3 ]]; then
    echo "This credential deleted the probe it had just written, so root on a compromised VM" >&2
    echo "could delete every off-VM copy the same way. Give rclone a key that can write and" >&2
    echo "list but not delete (docs/05-operations.md, Backups)." >&2
    return 1
  else
    echo "Could not tell whether the probe survived its deletion (rclone exit ${probe_rc})." >&2
    return 1
  fi
}

# The mark lives beside the archive it describes, and backup.sh's prune
# removes it with that archive, so there is nothing to go stale, and `ls` over
# BACKUP_DEST shows which archives made it off the VM. An archive already
# pushed is probed again all the same: a re-run after a failed probe, or a
# night with no new backup, otherwise succeeded without asking.
if [[ -f "${MARKER}" && ${FORCE} -eq 0 ]]; then
  echo "${ARCHIVE} has already been pushed:"
  sed 's/^/    /' "${MARKER}"
  echo "Re-send it with --force."
  probe_delete
  exit 0
fi

TARGET="${BACKUP_OFFBOX_REMOTE%/}/${ARCHIVE}.age"
# Staged with a leading dot so no archive pattern can mistake a half-written
# encryption for a backup.
STAGE="${DEST}/.push-${ARCHIVE}.age"
trap 'rm -f "${STAGE}"' EXIT

# Cleared before the attempt, not after it. --force exists for "I do not trust
# what is up there", so a forced push that then fails must not leave a mark
# behind claiming the archive is safely off the VM.
rm -f "${MARKER}"

echo "Encrypting ${ARCHIVE} to ${BACKUP_AGE_RECIPIENT}"
# age is public-key: the private half is not on the VM, so a compromise of
# this host cannot read back what it pushed. The archive is compressed
# already, so this only wraps it.
age -r "${BACKUP_AGE_RECIPIENT}" -o "${STAGE}" "${DEST}/${ARCHIVE}"
chmod 600 "${STAGE}"
bytes="$(stat -c %s "${STAGE}")"
sha="$(sha256sum "${STAGE}" | cut -d' ' -f1)"

echo "Uploading ${bytes} bytes to ${TARGET}"
# copyto, never sync. sync makes the remote mirror this host, which means a
# wrong VM deletes every off-VM copy: the one thing an off-VM copy exists to
# survive. That stops this script deleting anything, and nothing more: root on
# a compromised VM reads the same rclone.conf. What keeps the copies is a
# credential that cannot delete, with retention set on the far side by another
# one. The probe after the upload asks the remote whether that is so.
rclone copyto "${STAGE}" "${TARGET}" "${S3_WRITE[@]}" \
  --retries 3 --low-level-retries 10 --contimeout 60s --timeout 10m \
  --stats-one-line --stats 5m

# rclone verifies the transfer hash on backends that expose one, but not on all
# of them, so the object is looked at again afterwards. A push that reports
# success and left nothing there is the failure this whole script exists to
# prevent, and it must be able to fail. The || is not decoration: rclone exits
# 3 on a missing object, which under set -e would abort here with rclone's
# message and never reach the comparison below.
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

echo "Pushed ${ARCHIVE} (${bytes} bytes, sha256 ${sha:0:16}...)"

probe_delete
echo "Fetch it back with: rclone copyto ${TARGET} ./${ARCHIVE}.age"
echo "Then:               age -d -i <private-key> -o ${ARCHIVE} ${ARCHIVE}.age"
