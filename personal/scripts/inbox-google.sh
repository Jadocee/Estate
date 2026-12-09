#!/usr/bin/env bash
# The Pub/Sub half of Inbox Zero's Google project (docs/02-install.md,
# section 7), made with gcloud where you are signed in as the project's
# owner: your own computer or Cloud Shell, not the VM, which has no gcloud.
# Run it again at will: what exists is kept, and a key is made only while
# the relay's account holds none.
#
# Gmail publishes each mailbox's changes to the topic as its own account,
# gmail-api-push@system.gserviceaccount.com, which alone may publish there.
# The relay pulls them from the subscription as a service account that may
# do that and nothing else in the project. Unread notifications wait seven
# days. The three lines .env needs go to OUT_FILE, readable by you alone.
#
#   scripts/inbox-google.sh PROJECT_ID [OUT_FILE]
set -euo pipefail

usage="usage: scripts/inbox-google.sh PROJECT_ID [OUT_FILE]"
project="${1:?${usage}}"
out="${2:-inbox-zero-pubsub.env}"
topic=inbox-zero-gmail
sub=inbox-zero-relay
account=inbox-zero-relay
email="${account}@${project}.iam.gserviceaccount.com"

command -v gcloud >/dev/null ||
  { echo "gcloud is not installed here. Run this where it is, or in Cloud Shell (shell.cloud.google.com)." >&2; exit 1; }
[[ "${project}" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] ||
  { echo "'${project}' is not a project ID: the console's project picker shows it, lower case with hyphens." >&2; exit 1; }
[[ ! -e "${out}" ]] ||
  { echo "${out} exists already. Copy its lines into .env and remove it, or name another file." >&2; exit 1; }

g() { gcloud --project "${project}" --quiet "$@"; }

echo "Enabling the Gmail and Pub/Sub APIs in ${project}."
g services enable gmail.googleapis.com pubsub.googleapis.com

if g pubsub topics describe "${topic}" >/dev/null 2>&1; then
  echo "The topic ${topic} exists."
else
  g pubsub topics create "${topic}"
fi
g pubsub topics add-iam-policy-binding "${topic}" \
  --member=serviceAccount:gmail-api-push@system.gserviceaccount.com --role=roles/pubsub.publisher >/dev/null
echo "Gmail may publish to ${topic}."

if g pubsub subscriptions describe "${sub}" >/dev/null 2>&1; then
  echo "The subscription ${sub} exists."
else
  g pubsub subscriptions create "${sub}" --topic="${topic}" \
    --ack-deadline=60 --message-retention-duration=7d --expiration-period=never
fi

if g iam service-accounts describe "${email}" >/dev/null 2>&1; then
  echo "The service account ${email} exists."
else
  g iam service-accounts create "${account}" --display-name="Inbox Zero relay"
fi
g pubsub subscriptions add-iam-policy-binding "${sub}" \
  --member="serviceAccount:${email}" --role=roles/pubsub.subscriber >/dev/null
echo "${email} may pull from ${sub}, and nothing else."

umask 077
{
  echo "INBOX_ZERO_PUBSUB_TOPIC=projects/${project}/topics/${topic}"
  echo "INBOX_ZERO_PUBSUB_SUBSCRIPTION=projects/${project}/subscriptions/${sub}"
} > "${out}"

held="$(g iam service-accounts keys list --iam-account="${email}" --managed-by=user --format='value(name)')"
if [[ -n "${held}" ]]; then
  echo "${email} holds a key already, which the VM's .env should carry as INBOX_ZERO_PUBSUB_KEY."
  echo "To replace it, delete it in the console (IAM, Service accounts, ${account}, Keys), then run this again."
  echo "Wrote ${out}, without a key: copy its two lines into the VM's .env, then remove it."
  exit 0
fi

key="$(mktemp)"
trap 'rm -f "${key}"' EXIT
if ! g iam service-accounts keys create "${key}" --iam-account="${email}" >/dev/null; then
  echo "Google refused a key. An organisation's policy (iam.disableServiceAccountKeyCreation) may forbid them" >&2
  echo "in this project: a project outside any organisation, as a personal Google account's are, allows them." >&2
  rm -f "${out}"
  exit 1
fi
printf 'INBOX_ZERO_PUBSUB_KEY=%s\n' "$(base64 < "${key}" | tr -d '\n')" >> "${out}"
echo "Wrote ${out}: copy its three lines into the VM's .env, then remove it. The key in it pulls Gmail's"
echo "notifications for every mailbox in Inbox Zero: keep it nowhere else."
