# Receipts on the phone: scanning, spending, splits and owings

A plan, proposed on 2026-10-24 and not built. It adds receipt capture to the
household ledger (docs/06-household.md) without a second ledger beside it:
a receipt photographed at the till becomes the category, the share and the
line items of the purchase your bank statement brings, in the budget of the
partner who paid. Section 10 lists what the two of you decide before any of
it is built. Section 11 gives the sources, read on 2026-10-24.

## 1. What it gives you

- **At the till, in under half a minute.** Open the Receipts page on your
  phone, installed to the home screen, photograph the receipt, check the
  merchant, date and total it read, and say whose it is: yours, shared,
  theirs, or a mix. Nothing else to type.
- **The budget follows by itself.** When your next statement import brings
  the purchase, it is categorised as you said. Shared purchases are split by
  `HOUSEHOLD_SPLIT` as rule S would split them, `#theirs` ones go wholly to
  `IOU <partner>`, and the mirror copies the share to your partner as it does
  today. A cash purchase, which no statement brings, is entered from the
  receipt.
- **Mixed baskets.** Tick the items that are shared or theirs. The purchase
  is split by line, each part in its own category, and only those parts reach
  the IOU account.
- **Receipts kept.** Each is linked from its transaction's notes (Actual makes
  a link in notes clickable since 26.1.0), searchable by merchant, date,
  amount and item, and backed up with everything else. It is seen by no one
  but you, or by both of you when the purchase was shared.
- **Nothing leaves the house.** Reading the receipt happens on your phone or
  on this VM. No receipt, and no line of one, goes to a cloud service.

## 2. Where it starts from

The ledger already answers who owes whom (docs/06-household.md):

- Each of you imports your own statements at least weekly.
- A purchase in a `Shared` category is split by rule S, or by the job's next
  run when it was categorised after its import (P16).
- `#theirs` sends a whole purchase to the IOU account (rule G).
- The mirror copies each share into the other budget.
- Settlements move both IOU accounts (rule T).

What it cannot do today:

1. **Remember what was bought.** The statement carries a merchant and an
   amount. The receipt, with its items, GST and card, is thrown away, or
   photographed into a camera roll that nothing reads.
2. **Categorise at the moment of purchase.** Categories are given at the
   import, days later, from memory, or by Actual's merchant learning, which
   then splits personal purchases at a shared merchant too (P11).
3. **Split a mixed basket.** A purchase is wholly shared, wholly theirs or
   wholly yours: the job splits only whole purchases, and a split edited by
   hand is easy to break (P3, P4).
4. **Record cash.** No statement brings a cash purchase.
5. **Track what anyone else owes.** The IOU accounts are the couple's alone.

## 3. What it must do

| # | Requirement | Measure of done |
|---|---|---|
| R1 | Capture a receipt on either phone, at home or over WireGuard | photographed, read and confirmed in under 30 seconds on a mid-range phone |
| R2 | Read merchant, date, total, GST, card and items | most supermarket and fuel receipts need no correction. Every field can be corrected before it is saved |
| R3 | Put the purchase in the payer's budget, never the partner's | the purchase the statement brings is categorised, tagged or split within one run of the job after its import |
| R4 | Never enter a purchase twice | a card purchase is matched to the imported one, never created beside it. A cash one is created once, whatever is imported later |
| R5 | Split shared and theirs, whole or by line | the IOU balances follow rule S's and G's arithmetic, and `make settle` agrees in both budgets |
| R6 | Keep the receipt | linked from the transaction, searchable, in every backup, restored by the drill |
| R7 | Keep it private | each receipt visible to its owner alone, and to both only when its purchase was shared. No third party reads any |
| R8 | Work at a till with no signal | a receipt captured offline is kept on the phone and sent when the page next reaches the VM |

## 4. What it must not break

These rules come from the estate's own documents, and each one shapes the
design:

- **Forward auth bound to `personal`, then the app's own sign-in, and never
  header authentication** (AGENTS.md section 5). Every request reaches the
  VM from the Pi, so a header naming the user is anyone's to send. The
  Receipts page therefore signs each of you in through an OpenID client of
  its own in Authentik, as Actual, Ghostfolio, Wallos and linkding do.
- **Phone apps that call an API cannot pass forward auth** (the gateway's
  docs/decisions.md). This is why Paperless-ngx's and Immich's phone apps
  were left out. Authentik's outpost does accept Basic authentication with
  an app password, but it removes the `Authorization` header once it has
  checked it, so the app behind could know the caller only by trusting a
  header or by holding a second credential on the phone. The rules exclude
  both (section 11, Authentik). Capture is therefore a web page in the
  phone's browser, which carries both sign-ins as cookies like any page. It
  is not a native app, nor a Shortcut with a token.
- **This VM's size.** Two cores and 3 GiB, with the balloon's floor at 2 GiB
  and about 1 GiB in use idle (docs/01-proxmox.md). Reading a receipt must
  fit in a few hundred MiB for a few seconds. A vision language model does
  not fit: even a 2B one wants an estimated 3 to 4 GB, and minutes per
  receipt on two cores (section 11, models). It stays out unless section
  6.3's opt-in is taken.
- **One writer to the budgets.** The household job is the only code that
  writes into both budgets. It writes under its lock, through the awaited
  batch the interface uses (P4), and stamps every line it makes (P5).
  Receipts reach Actual through that job and no other path.
- **Egress by network.** A container on `personal_apps` reaches nothing, and
  the internet is `personal_direct`'s alone, by fixed address. Reading
  receipts needs no internet, so nothing here gains any.
- **Budgets private from each other.** Only `actual-bot` reads both
  (docs/06-household.md, section 3, Privacy). A receipt is no wider.

## 5. Options weighed

Each option was read from its own repository and documentation, at the
release named. Section 11 has the sources.

| | Option | Verdict |
|---|---|---|
| A | **Receipt Wrangler** v7.2.0 (2026-10-16), with Tesseract or EasyOCR and a local model through Ollama | Left out. It keeps its own ledger of shares and owed amounts, beside the job's, and pushes nothing to Actual. Its image is about 2.1 GB, runs as root, and bundles nginx, PyTorch and Chromium, with Redis and a database beside it. Its OpenID support landed on 2026-10-12, and its own notes say it is untested against a real identity provider. Its phone app cannot pass forward auth. Essentially one maintainer. |
| B | Receipt Wrangler as capture alone, bridged into the job | Kept as the fallback if a ready-made capture and review page matters more than one ledger: everything A costs, plus a bridge to keep in step with its API, and its shares ignored or mapped to splits. |
| C | **A small intake of our own**: a capture page, a light reading fallback on the VM, and the household job applying each receipt | **Proposed.** Nothing leaves the house, and the job stays the only writer, splitting by the ledger's own rules. Every container can be non-root, with a read-only root, no capability and no egress. Its costs are building the parser and the review page, and keeping them. |
| D | Reading on the phone: (i) in the capture page itself. (Ii) an iOS Shortcut or Android's HTTP Shortcuts posting text or a photo | **(i) proposed, with C.** It spares the VM and fits forward auth plus the page's own sign-in. (ii) left out: it needs a credential on the phone, or trust in a header (section 4). |
| E | **Paperless-ngx** 3.3.4 with paperless-gpt v0.31.0 and a local vision model | Left out. It has the most moving parts (Paperless, Redis, a database, paperless-gpt, a model server and a bridge into Actual), too many for 3 GiB with a model. Paperless was already weighed and left out (AGENTS.md section 5). Its own AI does not fill amounts, GST or an ABN. No published test on thermal receipts. |
| F | iPhone alone: Shortcuts reading the receipt, and the Actuali app writing the transaction | Left out. A third-party client writes straight into the budget, breaking the one-writer rule, with no Android and no kept receipts. |
| G | A split-expense app: Spliit 1.30.0, SplitPro v2.1.6, Cospend | Left out, as docs/06-household.md, section 10, already found: each is a second answer to who owes whom. Spliit's scanning needs an OpenAI-compatible model and S3 storage, and Spliit has no user accounts. SplitPro has no scanning, and Cospend needs Nextcloud. |

**Actual itself** has no receipt, attachment or OCR feature, built or in
progress, at 26.10.0. Requests for one have been folded into its feature
vote since 2023, most recently on 2026-07-27. Its API, though, already
creates split lines, notes and `#tags`. A community tool, receipt2actual,
pairs receipt files with transactions by path in the notes, with no
reading.

## 6. The design proposed

### 6.1 Shape

```
Phone browser (the Receipts page, installed to the home screen)
  │  photograph, crop, read in the page (OCR on the phone), review, confirm
  │  HTTPS to receipts.${DOMAIN}: Traefik on the Pi, chain-personal,
  │  forward auth bound to personal, then the page's own OpenID sign-in
  ▼
VM_PERSONAL_HOST:<port> ──► receipts (web), personal_ingress, no Actual token
                              │ writes the photo and the confirmed receipt
                              ▼
                    CONFIG_ROOT/receipts/<partner>/...   (an intent per receipt)
                              ▲ reads intents, writes results and choices
                              │
personal-household.timer ──► the household job (one-shot, personal_apps)
                              │ matches each intent to the imported purchase,
                              │ categorises, tags or splits it, notes the link,
                              ▼ then mirrors as today
                            Actual (both budgets, through actual-bot)
```

The work is split into two pieces, by what each holds:

- **The Receipts page** faces the network, so it holds no Actual token at
  all.
  - It signs you in, stores the photo and what you confirmed, and shows your
    receipts and their state.
  - To offer your categories and accounts, it reads a small file of choices
    per partner, which the job writes on each run.
  - It knows which of you is signed in from its own OpenID sign-in: the
    Authentik username is matched against two new settings,
    `HOUSEHOLD_A_USERNAME` and `HOUSEHOLD_B_USERNAME`, never against a
    header.
  - It sits on `personal_ingress` at a fixed address, as Actual does. Its
    one way out is the Pi's 443, for that sign-in. It shares
    `CONFIG_ROOT/receipts` with the job and nothing else.
- **The household job** already holds `actual-bot`'s token, runs every 15
  minutes with no port open, and owns the ledger's rules and pitfalls. It
  gains a receipts phase before the mirror: it reads the pending receipts,
  applies each one to the payer's budget, and writes back what it did.

A card receipt confirmed at the till is applied at the job's first run after
the statement that brings the purchase is imported. A cash receipt is
applied at the job's next run. A delay of up to 15 minutes costs nothing,
since the statement itself arrives days later.

### 6.2 Capture on the phone

- **An installable web page.** It installs to the home screen, opens the
  rear camera through the browser's own file input
  (`<input type="file" accept="image/*" capture="environment">`, in Safari
  and Chrome on phones alike), and keeps unsent receipts in the browser's
  storage until the page next reaches the VM (R8).
  - iOS may clear a home-screen app's storage and cookies after seven days
    without use. A receipt is therefore removed from the phone once it is
    sent, and a sign-in may be asked for again after a week away.
- **Crop and straighten on the phone,** then reduce the photo to what
  reading and keeping need: greyscale, about 1,600 pixels on the long side,
  EXIF removed, the location above all. A receipt then weighs some 100 to
  200 KB.
- **Sign-in:** the gateway's forward auth, then the page's own OpenID client.
  A home-screen app on iOS keeps its cookies apart from Safari's, so it signs
  in once on its own.

### 6.3 Reading the receipt

- **On the phone first.** Text recognition runs in the page itself, in
  WebAssembly, on the phone's processor, which outruns this VM's two cores.
  - The candidates are Tesseract.js 7.0.0, Tesseract's own model at about
    15 MB with its English data, and PaddleOCR.js 0.4.2, which runs
    PP-OCRv6 tiny or small at about 6 to 30 MB. PaddleOCR.js is still 0.x.
  - **Both fetch their code and models from public servers by default:**
    Tesseract.js from jsDelivr, PaddleOCR.js from Baidu's storage. The page
    serves every one of those files itself, from npm's packages checked
    against a hash as the apps VM builds BentoPDF's (apps/,
    images/bentopdf), and its content security policy names no other host:
    nothing in the household's stacks uses jsDelivr.
  - PaddleOCR.js's threaded WebAssembly needs the page served with
    cross-origin isolation headers.
  - The photo still goes to the VM, to be kept, but reading it costs the VM
    nothing.
- **On the VM as a fallback,** for a phone too old or a receipt read badly.
  A recognition container on `personal_apps`, with no egress and its models
  built into the image, runs Tesseract 5.5.3 or PP-OCRv6 tiny or small on
  ONNX Runtime. It sits behind a profile, and phase 2 measures its memory
  and time against the 2 GiB floor. Published CPU timings are 0.2 to 0.8
  seconds per image on a large server, so expect several times that on two
  cores.
- **Parsing is deterministic and Australian.** None of the tools reviewed
  reads an Australian receipt as such. Their prompts ask for ISO dates.
  - The total: the amount beside `TOTAL`, `AMOUNT DUE`, `EFTPOS` or
    `BALANCE`, checked against the items' sum, and against the GST line,
    which is about one eleventh of a GST-inclusive total.
  - The date and time, day before month.
  - The ABN: eleven digits that carry their own check sum.
  - The card's last four digits, which name the account it was paid from.
  - The merchant, from the first lines and from the merchants you have
    confirmed before.
  - The items, as text and amount.
  Every field is shown for you to confirm, and the page learns from what you
  correct, for that merchant alone.
- **A vision language model, only if you opt in.** Such a model reads
  receipts better, items above all, but needs memory and compute this VM
  does not have: an estimated 4 to 6 GB and one to two minutes per receipt,
  on eight cores, for a 4B model.
  - It would run on another machine of yours, on the LAN with no internet,
    as llama.cpp's server with output held to a JSON schema.
  - The candidates today are Qwen3.5 4B, Qwen3-VL 4B and MiniCPM-V 4.6.
  - It is a later choice (section 10).

### 6.4 From receipt to budget

The statement stays the source of each card purchase's amount and date. A
receipt never creates a card purchase.

- **Card purchases, matched after import.** At each run the job looks in the
  payer's accounts for an imported purchase with exactly the receipt's
  total, dated from the day before the receipt to five days after it, and
  not already split or linked.
  - **One candidate:** it applies the receipt.
  - **Several:** the nearest date and the closest payee win, but only when
    clearly ahead. Otherwise the page asks which.
  - **None after 14 days:** the page shows the receipt as unmatched. Either
    the import has not happened, or the amounts differ (a tip, cash out).
- **Applying a receipt** works as the job already does for a purchase
  categorised after its import, using the receipt's choices:
  - the category, `#theirs`, or a split.
  - a note with the receipt's link, `https://receipts.${DOMAIN}/r/<id>`.
  - the import IDs P5 needs.
  The mirror then copies the share as now, and its note carries the link.
- **Cash.** Each budget that wants one gets a `Cash` account, listed in
  `HOUSEHOLD_<X>_ACCOUNTS`.
  - There the receipt creates the purchase, with the import ID
    `receipt:<id>`, and nothing else writes in that account.
  - Actual skips its fuzzy matching of an import only when both rows carry
    an import ID. A statement row without one could still merge into the
    cash entry if it landed in the same account, on the same amount, within
    a week. No statement is ever imported into `Cash`, and phase 0 proves
    that the entry stays alone.
- **Mixed baskets.** The job writes the purchase as a split of its own:
  - one line per category you gave the items.
  - for the shared and theirs lines, one transfer line into
    `IOU <partner>` per `Shared` category, each your partner's share of that
    category as rule S would compute it, rounded as rule S rounds, or the
    whole for theirs.
  Today the mirror gives a share the category of its purchase's first kept
  line (`readIou` in `tools/household/src/ledger.js`). That is right while a
  purchase has only one. With several, each transfer line's note names its
  category ("<partner>'s share: Groceries"), and the mirror reads it from
  there. This is the one change to the ledger's logic, and phase 3 proves it
  first.
- **Other routes, weighed in phase 0.** Instead of waiting for the
  statement, the job could create a card purchase at once, from the
  receipt, with no import ID, so that the import later merges into it.
  Actual 26.10.0's `mergeTransactions` could also merge the two afterwards,
  keeping the imported one. Either would show the spending sooner, at the
  cost of the duplicate risk R4 exists to rule out. Neither is chosen
  unless phase 0 shows it safe.

### 6.5 Splits and owings

- **Between the two of you,** the ledger stays the one answer. The receipt
  only tells it, earlier and line by line, what it already does by category.
  `make settle` and the zero-sum check cover receipts with no change.
- **With anyone else,** such as friends on a trip or family, a first step
  needs no new code. Each person gets an off-budget account, `IOU <name>`,
  in your own budget, and a receipt's line marked for that person becomes a
  transfer into it. Nothing mirrors it, since the other person has no budget
  here. For a group that shares many costs, a split-expense app beside
  Actual remains the option docs/06-household.md, section 10, weighs.

### 6.6 Storage, privacy and backups

- **Where.** Each receipt is stored as
  `CONFIG_ROOT/receipts/<partner>/<year>/<month>/<id>.webp`, with `<id>.json`
  beside it: what was read, what you confirmed, and what the job did. A
  SQLite index serves the search. The page's user owns the files, and the job
  reads and writes the JSON alone.
- **Who sees what.**
  - A receipt is its owner's.
  - Once its purchase is shared, the mirror's copy in the partner's budget
    links to it, and the page shows it to the partner too, read-only.
  - `actual-bot`'s view is as wide as it is today.
- **Backups.**
  - Photos never change once taken, so they need not ride in all fourteen
    nightly archives. Some 2,000 receipts a year at 150 KB comes to 300 MB a
    year, which fourteen archives would multiply on the VM's own disk
    (docs/01-proxmox.md, section 2).
  - The nightly archive keeps the index and the JSON.
  - The photos go into a monthly archive of their own, encrypted to the
    same recipient and pushed off the VM as the rest. The drill restores and
    counts it.
- **How long.** Kept until you delete them, by default. A retention in years
  is one setting (section 10).

### 6.7 The gateway's part

- A route, `receipts.${DOMAIN}`, on `chain-personal`, in
  `config/templates/traefik/dynamic/personal.yaml.tmpl`.
- In `config/static/authentik/blueprints/access.yaml`, its application,
  bound to `personal`, beside an OpenID provider of its own, as Wallos's
  is.
- An Uptime Kuma monitor of its health.
- The gateway's `make validate`, comparing its port and client with this
  repository's as it does for every personal app.

## 7. Phases, each with its proof

| Phase | Builds | Proven by |
|---|---|---|
| 0 | Nothing yet: section 10's decisions, and the ledger's risky steps run in `tools/household/test` against actual-server 26.10.0 | an imported purchase categorised, tagged and noted through the batch and split by the next run (the P16 path, with a receipt), a `Cash` entry stamped `receipt:<id>` left alone by later imports with and without IDs, a split with per-category transfer lines that the mirror copies (`#theirs` on a line included), each step run twice with the second changing nothing, and the two routes of section 6.4 that would show spending sooner |
| 1 | The Receipts page without reading: capture, storage, the review form typed by hand, sign-in and the route. The job's receipts phase for whole receipts and cash | each requirement but R2, on both phones, over WireGuard. `make smoke` and `make validate` covering the page. A backup and a drill restoring receipts |
| 2 | Reading: in the page with every file served by the page, the Australian parser, the card's digits naming the account, merchant memory. The VM's fallback behind a profile | 20 to 50 real receipts, crumpled ones among them, photographed once and read before and after each change: the fields right without correction counted for Tesseract.js and PaddleOCR.js on both phones. The fallback's memory and seconds measured on the VM |
| 3 | Mixed baskets: items, a category per line, the split with per-category transfers | the arithmetic of section 6.4 against `make settle` in both budgets, a mixed receipt changed and applied again, and the mirror's copies |
| 4 | Optional: friends' IOU accounts, search and export (warranties, tax), a vision model on another machine | each as its own proposal, after phase 3 |

## 8. Operations

- **`make validate`:**
  - the page's image is pinned and runs as an unprivileged user on a
    read-only root, with no capability.
  - its network is `personal_ingress` for the route, with nothing to the
    internet.
  - its OpenID settings are present, and no header authentication is on.
  - its port and client match the gateway's.
- **`make smoke`:** the page answers through the Pi, refuses a request
  without forward auth, and the job's last receipts phase finished.
- **`make check-tags`:** covers the new images, which the gateway's Updates
  group then shows once three days old, like every other pin.
- **Alerts:** a receipts phase that fails fails the job's run, which already
  alerts both your phones (docs/06-household.md, section 8).

## 9. Risks

| Risk | How it is met |
|---|---|
| A receipt applied to the wrong purchase | exact amount and a narrow date window, ambiguity asked about, never guessed. The link in the notes shows which receipt did what, and removing the link undoes it |
| Actual's API changing under the job | the job's lockstep with actual-server (docs/06-household.md, section 9), and its test harness growing receipt cases |
| A split corrupted (P3, P4, P5) | splits written only by the job, through the awaited batch, with every line stamped. The page never edits a transaction |
| Receipts read badly | every field confirmed before saving. What the phone reads is a suggestion, never an entry |
| The page compromised | it holds no Actual token, only receipts. It sits behind forward auth and its own sign-in, on no network with internet access |
| Storage outgrowing the disk | photos reduced on the phone, archived monthly rather than nightly, and counted by `make smoke` against a threshold |
| The phone losing a queued receipt | the page says how many wait to be sent, and sends them whenever it opens |
| A reading library reaching outside | every WebAssembly and model file served by the page itself, and a content security policy that names no other host |

## 10. Decisions for the two of you

1. **Phones:** iPhone, Android, or one of each? The page works on both, but
   iOS's home-screen apps keep their own sign-in and may lose stored data
   after a week unused.
2. **Shared receipts:** should a shared purchase's receipt be visible to
   both of you, as proposed, or each receipt to its owner alone?
3. **Mixed baskets:** how often is a basket mixed? Whole-receipt choices
   (phases 1 and 2) cover most purchases. Line items (phase 3) are the
   larger piece of work.
4. **Cash:** is cash used often enough to want a `Cash` account in each
   budget?
5. **Retention:** how long should receipts be kept: until deleted, or a set
   number of years (warranties, tax records)?
6. **Other people:** does anyone beyond the two of you owe you, or do you
   owe them: friends, family, trips?
7. **A vision model:** if the phone's reading proves too weak, do you want
   one later, on another machine of yours with no internet?

## 11. Sources

Read on 2026-10-24, from each project's repository where its documentation
site could not be reached. A fact seen only in search results is marked so.

- **Receipt Wrangler**
  - v7.2.0:
    https://github.com/Receipt-Wrangler/receipt-wrangler/releases/tag/v7.2.0
  - Image and size: https://hub.docker.com/r/noah231515/receipt-wrangler/tags
  - The Dockerfile, with no `USER` line:
    https://github.com/Receipt-Wrangler/receipt-wrangler/blob/main/docker/Dockerfile
  - OpenID and its testing, in the project's notes:
    https://github.com/Receipt-Wrangler/receipt-wrangler/blob/main/CLAUDE.md
  - Shares and owed amounts:
    https://github.com/Receipt-Wrangler/receipt-wrangler-doc/blob/main/docs/concepts/receipts/02-managing-receipts.md
- **Actual**
  - The API reference, for splits, notes, `importTransactions` and
    `mergeTransactions`:
    https://github.com/actualbudget/actual/blob/master/packages/docs/docs/api/reference.md
  - Import matching, including the strict import-ID check:
    https://github.com/actualbudget/actual/blob/master/packages/loot-core/src/server/accounts/sync.ts
  - Clickable notes, 26.1.0:
    https://github.com/actualbudget/actual/blob/master/packages/docs/blog/2026-01-04-release-26-1-0.md
  - Attachments in the feature vote: https://github.com/actualbudget/actual/issues/530
    and https://github.com/actualbudget/actual/issues/8575
  - Community tools, receipt2actual among them:
    https://github.com/actualbudget/actual/blob/master/packages/docs/docs/community-repos.md
- **Paperless-ngx** and **paperless-gpt**
  - https://github.com/paperless-ngx/paperless-ngx/releases
  - https://github.com/paperless-ngx/paperless-ngx/blob/main/docs/usage.md
  - https://github.com/icereed/paperless-gpt/blob/main/README.md
- **Split-expense apps**
  - Spliit: https://github.com/spliit-app/spliit/blob/main/README.md
  - SplitPro: https://github.com/oss-apps/split-pro/blob/main/README.md
  - Cospend: https://github.com/julien-nc/cospend-nc/blob/main/README.md
- **Reading engines**
  - Tesseract 5.5.3:
    https://github.com/tesseract-ocr/tesseract/releases/tag/5.5.3
  - PP-OCRv6 and its CPU timings:
    https://github.com/PaddlePaddle/PaddleOCR/blob/main/docs/version3.x/algorithm/PP-OCRv6/PP-OCRv6.en.md
  - docTR on CORD:
    https://github.com/mindee/doctr/blob/main/docs/source/using_doctr/using_models.rst
  - OnnxTR timings: https://github.com/felixdittrich92/OnnxTR/blob/main/README.md
  - RapidOCR: https://github.com/RapidAI/RapidOCR
- **Reading in the page**
  - Tesseract.js: https://github.com/naptha/tesseract.js/blob/master/README.md
  - Serving its own files:
    https://github.com/naptha/tesseract.js/blob/master/docs/local-installation.md
  - PaddleOCR.js: https://www.npmjs.com/package/@paddleocr/paddleocr-js
  - Its default model host:
    https://github.com/PaddlePaddle/PaddleOCR/blob/main/paddleocr-js/packages/core/src/resources/model-asset.ts
  - The camera input:
    https://github.com/mdn/content/blob/main/files/en-us/web/html/reference/attributes/capture/index.md
  - Home-screen storage cleared after seven days, in WebKit's tracker:
    https://bugs.webkit.org/show_bug.cgi?id=237350 (seen in search results)
- **Models**
  - Qwen3.5: https://github.com/QwenLM/Qwen3.5/blob/main/README.md
  - Qwen3-VL: https://github.com/QwenLM/Qwen3-VL/blob/main/README.md
  - MiniCPM-V 4.6:
    https://github.com/OpenBMB/MiniCPM-V/blob/main/docs/minicpm_v4dot6_en.md
  - llama.cpp's server, with JSON-schema output:
    https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md
  - Quantised sizes:
    https://github.com/ggml-org/llama.cpp/blob/master/tools/quantize/README.md
  - The memory and minutes per receipt in section 6.3 are estimates from
    these sizes, not measurements: no CPU timing of receipt extraction by a
    2B to 9B model was found.
- **Authentik**
  - Basic authentication at the outpost, and the header it removes:
    https://github.com/goauthentik/authentik/blob/version-2026.8/website/docs/add-secure-apps/providers/proxy/header_authentication.mdx
  - Machine-to-machine tokens:
    https://github.com/goauthentik/authentik/blob/version-2026.8/website/docs/add-secure-apps/providers/oauth2/machine_to_machine.mdx
