#!/usr/bin/env bash
# Monica's contacts, once, as vCard files for Nametag to import. Monica held
# the couple's contacts until 2026-12-04, and Nametag holds them from then
# (docs/decisions.md, "Nametag replaces Monica"). This asks the running
# Monica for every contact of each of its accounts, through the export its
# own download uses, and writes them as .vcf files, vCard 4.0, each file
# under the 2 MB Nametag's import takes at once. Each card carries its
# contact's photo, taken from the file Monica stored, turned upright and at
# most 1024 pixels on its longer side, and a UID no other card shares.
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
# ExportVCard::export, which Monica's download of one contact reaches by
# execute() (ContactsController::vCard at 4.1.2). execute() is passed by:
# it writes each card back into Monica's contacts, and its photo step fails
# the whole contact when the file is gone, its catch missing Flysystem's
# own error. Partial contacts, the relatives a relationship named without a
# record of their own, are people too. A card imported into Monica keeps
# its version and UID, which two contacts may share and Nametag's import
# reads as one person. Monica's photo is the file decoded and encoded again
# whole, without the EXIF orientation a phone writes, and otherwise a link
# to Monica or Gravatar. So each contact's avatar is set aside in memory,
# and each card is made 4.0, takes its contact's own UUID where its UID is
# missing or taken, loses what links to Monica, and is given its photo from
# the stored file, turned as Intervention's orientate() would turn it with
# PHP's exif, which Monica's image lacks. What no card carries is counted
# for the summary. One JSON document on stdout, each card a string, kept in
# a file only root reads.
json="$(mktemp)"
trap 'rm -f -- "${json}"' EXIT
pm exec -i personal-monica php >"${json}" <<'PHP' ||
<?php
use App\Helpers\StorageHelper;
use App\Models\Account\Account;
use App\Models\Contact\Contact;
use App\Services\VCard\ExportVCard;
use Illuminate\Support\Facades\DB;
use Intervention\Image\Facades\Image;
use Ramsey\Uuid\Uuid;
use Sabre\VObject\Document;

require '/var/www/html/vendor/autoload.php';
$app = require '/var/www/html/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();

function orientation(string $jpeg): int
{
    $read = function (string $format, int $at, int $size) use ($jpeg): int {
        if ($at < 0 || $at + $size > strlen($jpeg)) {
            throw new RangeException('short');
        }
        return unpack($format, $jpeg, $at)[1];
    };
    try {
        for ($at = 2; $read('n', 0, 2) === 0xFFD8 && $read('C', $at, 1) === 0xFF; $at += 2 + $read('n', $at + 2, 2)) {
            $marker = $read('C', $at + 1, 1);
            if ($marker === 0xDA) {
                break;
            }
            if ($marker === 0xE1 && substr($jpeg, $at + 4, 6) === "Exif\0\0") {
                $tiff = $at + 10;
                [$short, $long] = substr($jpeg, $tiff, 2) === 'II' ? ['v', 'V'] : ['n', 'N'];
                $ifd = $tiff + $read($long, $tiff + 4, 4);
                for ($n = $read($short, $ifd, 2), $entry = $ifd + 2; $n > 0; $n--, $entry += 12) {
                    if ($read($short, $entry, 2) === 0x0112) {
                        $value = $read($short, $entry + 8, 2);
                        return $value >= 1 && $value <= 8 ? $value : 1;
                    }
                }
                break;
            }
        }
    } catch (Throwable $e) {
    }
    return 1;
}

$turns = [2 => [0, true], 3 => [180, false], 4 => [180, true], 5 => [270, true], 6 => [270, false], 7 => [90, true], 8 => [90, false]];
$service = app(ExportVCard::class);
$export = new ReflectionMethod(ExportVCard::class, 'export');
$out = ['accounts' => [], 'errors' => [], 'notes' => []];
foreach (Account::orderBy('id')->get() as $account) {
    $cards = [];
    $uids = [];
    $tally = ['photos' => 0, 'shrunk' => 0, 'turned' => 0, 'uids' => 0, 'gravatars' => 0];
    $contacts = Contact::where('account_id', $account->id)->orderBy('id')->get();
    foreach ($contacts as $contact) {
        $who = sprintf('account %d, contact %d (%s)', $account->id, $contact->id, trim($contact->first_name.' '.$contact->last_name));
        $source = $contact->avatar_source;
        $contact->avatar_source = 'default';
        $contact->syncOriginalAttribute('avatar_source');
        try {
            $card = $export->invoke($service, $contact);
            $card->remove('PHOTO');
            $card->remove('SOURCE');
            if ($card->getDocumentType() === Document::UNKNOWN) {
                $card->VERSION = '3.0';
            }
            if ($card->getDocumentType() !== Document::VCARD40) {
                $card = $card->convert(Document::VCARD40);
            }
            $uid = (string) $card->UID;
            if ($uid === '' || isset($uids[$uid])) {
                $own = $contact->uuid ?? Contact::whereKey($contact->id)->value('uuid');
                $uid = isset($uids[$own]) ? Uuid::uuid5(Uuid::NAMESPACE_URL, 'monica:'.$own)->toString() : $own;
                $tally['uids']++;
            }
            $card->UID = $uid;
            $uids[$uid] = true;
            if ($source === 'gravatar') {
                $tally['gravatars']++;
            }
            if ($source === 'photo') {
                try {
                    $photo = $contact->avatarPhoto ?? throw new RuntimeException('Monica holds no record of it');
                    $bytes = StorageHelper::disk(config('filesystems.default'))->get($photo->new_filename);
                    $image = Image::make($bytes);
                    if (max($image->width(), $image->height()) > 1024) {
                        $image->resize(1024, 1024, function ($constraint) {
                            $constraint->aspectRatio();
                        });
                        $tally['shrunk']++;
                    }
                    [$angle, $flip] = $turns[orientation($bytes)] ?? [0, false];
                    if ($angle || $flip) {
                        $angle && $image->rotate($angle);
                        $flip && $image->flip();
                        $tally['turned']++;
                    }
                    $jpeg = (string) Image::canvas($image->width(), $image->height(), '#ffffff')->insert($image)->encode('jpg', 85);
                    $card->add('PHOTO', 'data:image/jpeg;base64,'.base64_encode($jpeg));
                    $tally['photos']++;
                } catch (Throwable $e) {
                    $out['notes'][] = sprintf('%s: its photo was not read (%s), so its card has none', $who, rtrim($e->getMessage(), '.'));
                }
            }
            $cards[] = $card->serialize();
        } catch (Throwable $e) {
            $out['errors'][] = sprintf('%s: %s', $who, $e->getMessage());
        }
    }
    $rows = fn (string $table) => DB::table($table)->where('account_id', $account->id)->count();
    $left = [
        'relationships' => (int) DB::table('relationships')->where('account_id', $account->id)
            ->selectRaw('COUNT(DISTINCT LEAST(contact_is, of_contact), GREATEST(contact_is, of_contact)) AS n')->value('n'),
        'tags' => DB::table('contact_tag')->where('account_id', $account->id)->distinct()->count('tag_id'),
        'notes' => $rows('notes'),
        'reminders' => $rows('reminders'),
        'activities' => $rows('activities'),
        'tasks' => $rows('tasks'),
        'gifts' => $rows('gifts'),
        'debts' => $rows('debts'),
        'calls' => $rows('calls'),
        'conversations' => $rows('conversations'),
        'life events' => $rows('life_events'),
        'pets' => $rows('pets'),
        'documents' => $rows('documents'),
        'dates other than birthdays' => DB::table('special_dates')->where('account_id', $account->id)
            ->whereNotIn('id', $contacts->pluck('birthday_special_date_id')->filter()->values())->count(),
    ];
    $out['accounts'][] = ['id' => $account->id, 'cards' => $cards, 'tally' => $tally, 'left' => $left];
}
echo json_encode($out, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE);
PHP
  { echo "Monica's export failed: its own message is above. Nothing was written." >&2; exit 1; }

OWNER="${owner}" DEST="${dest}" python3 -I - "${json}" <<'SPLIT'
import json, os, pwd, re, sys

LIMIT = 1_900_000
ONE = {"relationships": "relationship", "tags": "tag", "notes": "note", "reminders": "reminder",
       "activities": "activity", "tasks": "task", "gifts": "gift", "debts": "debt", "calls": "call",
       "conversations": "conversation", "life events": "life event", "pets": "pet", "documents": "document",
       "dates other than birthdays": "date other than a birthday"}
data = json.load(open(sys.argv[1], encoding="utf-8"))
user = pwd.getpwnam(os.environ["OWNER"])
dest = os.environ["DEST"]
written, people, oversize, lines = [], 0, [], []
for name in os.listdir(dest):
    if re.fullmatch(r"monica-account\d+-part\d+\.vcf", name):
        os.remove(os.path.join(dest, name))


def write(name, text):
    path = os.path.join(dest, name)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    os.chown(path, user.pw_uid, user.pw_gid)
    os.chmod(path, 0o600)
    written.append(name)


def listed(items):
    return items[0] if len(items) == 1 else ", ".join(items[:-1]) + " and " + items[-1]


def count(n, one, many):
    return "%d %s" % (n, one if n == 1 else many)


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
    t, head = account["tally"], "account %d: " % account["id"]
    said = head + (count(t["photos"], "card carries", "cards carry") + " a photo" if t["photos"] else "no card carries a photo")
    if t["turned"] or t["shrunk"]:
        said += ", %d turned upright and %d made smaller" % (t["turned"], t["shrunk"])
    lines.append(said + ".")
    if t["uids"]:
        lines.append(head + "a UID missing or held by another card was replaced on %s by the contact's own." % count(t["uids"], "card", "cards"))
    if t["gravatars"]:
        lines.append(head + "no card carries a picture from Gravatar, which showed one for %s." % count(t["gravatars"], "contact", "contacts"))
    left = [(n, key) for key, n in account["left"].items() if n]
    if left:
        verb = "stays" if left == [(1, left[0][1])] else "stay"
        said = listed([count(n, ONE[key], key) for n, key in left])
        lines.append(head + "no card carries its %s, which %s in Monica's data." % (said, verb))

print("Wrote %d people from %d accounts into %s:" % (people, len(data["accounts"]), dest))
for name in written:
    print("  " + name)
for line in lines:
    print(line)
for line in oversize:
    print("note: " + line + ", over the 2 MB Nametag takes at once, so that person is added by hand")
for line in data["notes"]:
    print("note: " + line)
for line in data["errors"]:
    print("FAILED " + line)
sys.exit(1 if data["errors"] else 0)
SPLIT

cat <<NEXT

Next, copy the files to a computer with a browser. Monica's account was the
couple's, and each Nametag account is one partner's own, so whichever of you
is to keep those people signs in to Nametag at https://circle.${DOMAIN} and
imports each file under Settings, Account, Import Data. What the lines above
say no card carries is added in Nametag by hand where wanted: tags as groups,
chosen at the import or after it, and relationships on each person's page.
Then take people out of COMPOSE_PROFILES here and out of the gateway's
PERSONAL_PROFILES, and make reload on both, which removes Monica's containers
and its route. Its data stays in ${CONFIG_ROOT}/monica and
${CONFIG_ROOT}/monica-db until removed by hand, once Nametag holds everyone
(docs/02-install.md, section 8). Delete ${dest} once the import is done.
NEXT
