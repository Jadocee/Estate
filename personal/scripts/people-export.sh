#!/usr/bin/env bash
# Monica's contacts, once, as vCard files for Nametag to import. Monica held
# the couple's contacts until 2026-12-04, and Nametag holds them from then
# (docs/decisions.md, "Nametag replaces Monica"). This asks the running
# Monica for every contact of each of its accounts, through the export its
# own download uses, and writes them as .vcf files, vCard 4.0 with each
# photo inside, each file under the 2 MB Nametag's import takes at once.
#
#   sudo ./scripts/people-export.sh [DIR]
#
# DIR defaults to monica-export in the home of the operator who ran sudo,
# made at 0700 and theirs, with each file 0600, since every file names the
# people the couple knows. Run it while Monica still runs, before people
# leaves COMPOSE_PROFILES: the make reload after that removes its
# containers. Its data stays in CONFIG_ROOT until it is removed by hand
# (docs/02-install.md, section 8).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"

owner="${SUDO_USER:-root}"
home="$(getent passwd "${owner}" | cut -d: -f6)"
dest="${1:-${home:?}/monica-export}"
[[ "$(pm container inspect -f '{{.State.Running}}' personal-monica 2>/dev/null)" == true ]] || {
  echo "Monica is not running, so there is nothing to ask: its container personal-monica is not up." >&2
  echo "Put people back in COMPOSE_PROFILES at the commit before its retirement and make up, or restore" >&2
  echo "the archive that holds it, then run this again." >&2
  exit 1
}
[[ ! -e "${dest}" || -d "${dest}" ]] || { echo "${dest} exists and is not a directory." >&2; exit 1; }
install -d -m 0700 -o "${owner}" -g "$(id -g "${owner}")" "${dest}"

# Laravel's own bootstrap, then every contact of each account through
# ExportVCard, the service Monica's download of one contact calls
# (ContactsController::vCard at 4.1.2). Partial contacts, the relatives a
# relationship named without a record of their own, are people too. One
# JSON document on stdout, each card a string, kept in a file only root reads.
json="$(mktemp)"
trap 'rm -f -- "${json}"' EXIT
pm exec -i personal-monica php >"${json}" <<'PHP' ||
<?php
require '/var/www/html/vendor/autoload.php';
$app = require '/var/www/html/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
$out = ['accounts' => [], 'errors' => []];
foreach (App\Models\Account\Account::orderBy('id')->get() as $account) {
    $cards = [];
    $contacts = App\Models\Contact\Contact::where('account_id', $account->id)->orderBy('id')->get();
    foreach ($contacts as $contact) {
        try {
            $cards[] = app(App\Services\VCard\ExportVCard::class)->execute([
                'account_id' => $account->id,
                'contact_id' => $contact->id,
            ])->serialize();
        } catch (Throwable $e) {
            $out['errors'][] = sprintf('account %d, contact %d: %s', $account->id, $contact->id, $e->getMessage());
        }
    }
    $out['accounts'][] = ['id' => $account->id, 'cards' => $cards];
}
echo json_encode($out, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE);
PHP
  { echo "Monica's export failed: its own message is above. Nothing was written." >&2; exit 1; }

OWNER="${owner}" DEST="${dest}" python3 -I - "${json}" <<'SPLIT'
import json, os, pwd, sys

LIMIT = 1_900_000
data = json.load(open(sys.argv[1], encoding="utf-8"))
user = pwd.getpwnam(os.environ["OWNER"])
dest = os.environ["DEST"]
written, people, oversize = [], 0, []

def write(name, text):
    path = os.path.join(dest, name)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    os.chown(path, user.pw_uid, user.pw_gid)
    os.chmod(path, 0o600)
    written.append(name)

for account in data["accounts"]:
    parts, part = [], ""
    for card in account["cards"]:
        card = card if card.endswith("\r\n") else card + "\r\n"
        size = len(card.encode("utf-8"))
        if size > LIMIT:
            oversize.append("account %d: a card of %d bytes, in a file of its own" % (account["id"], size))
        if part and len((part + card).encode("utf-8")) > LIMIT:
            parts.append(part)
            part = ""
        part += card
        people += 1
    if part:
        parts.append(part)
    for n, text in enumerate(parts, 1):
        write("monica-account%d-part%d.vcf" % (account["id"], n), text)

print("Wrote %d people from %d accounts into %s:" % (people, len(data["accounts"]), dest))
for name in written:
    print("  " + name)
for line in oversize:
    print("note: " + line + ", over the 2 MB Nametag takes at once: shrink its photo in Monica first")
for line in data["errors"]:
    print("FAILED " + line)
sys.exit(1 if data["errors"] else 0)
SPLIT

cat <<NEXT

Next, copy the files to a computer with a browser. Monica's account was the
couple's, and each Nametag account is one partner's own, so whichever of you
is to keep those people signs in to Nametag at https://circle.${DOMAIN} and
imports each file under Settings, Account, Import Data. Then take people out
of COMPOSE_PROFILES here and out of the gateway's PERSONAL_PROFILES, and make
reload on both, which removes Monica's containers and its route. Its data
stays in ${CONFIG_ROOT}/monica and ${CONFIG_ROOT}/monica-db until removed by
hand, once Nametag holds everyone (docs/02-install.md, section 8). Delete
${dest} once the import is done.
NEXT
