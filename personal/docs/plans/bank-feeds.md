# Bank feeds: Up, CommBank and ANZ into Actual

A plan, proposed on 2026-10-26. It brings each partner's bank transactions
into their own budget in Actual (docs/06-household.md) with as little
downloading as each bank allows: Up through its own API, CommBank and ANZ
through open banking if you choose to pay for it, and otherwise by file, as now.
Actual stays the one ledger. Firefly III was weighed on 2026-10-10 and left out
(AGENTS.md section 5), and on 2026-10-26 you asked for the service already
running. Section 10 lists what the two of you decide before anything is built.
Section 11 gives the sources, read on 2026-10-26.

**Built on 2026-10-27: the Up feed, phases 0 and 1**, with decisions 1 to 3 as
proposed and the open ones left to `.env`. docs/06-household.md, section 11,
is how it works now. Section 12 below says where the build departs from this
plan, and why. CommBank and ANZ stay on files.

## 1. What it gives you

- **Up arrives by itself.** Each settled Up transaction reaches your budget at
  the job's next run, within 15 minutes, with no download and no import window.
  Your rules categorise it as they do any import, rule S shares a `Shared`
  purchase, and the mirror copies the share across, as today.
- **Settlements recognised.** A transfer to your partner from Up carries your
  agreed reference, such as `IOU SETTLE`, in its message, and the feed puts the
  message where rule T looks (section 6.3).
- **Never twice, never altered.** Each Up transaction keeps Up's own ID, so a
  second run adds nothing. Nothing is imported until it settles, so no amount
  changes after a split could exist (P3).
- **CommBank and ANZ, your choice.** A daily feed through an accredited
  open-banking app with an API, at a yearly fee and with that app holding the
  data, or files, as now, on the weekly habit (section 5, options E and H).
- **Analysis in Actual.** Its reports, spending by category over time, cash
  flow, net worth and custom reports filtered by account, payee, category or
  tag, answer "where did it go" once the transactions are in. Up's own
  categories can come along as tags, for analysis that leaves your budget
  categories alone.
- **Nothing new faces the network.** No port is published and no webhook route
  opened, and no bank password is stored anywhere.

## 2. Where it starts from

- Each of you downloads statements from internet banking and imports them by
  hand, at least weekly: OFX or QFX where the bank offers it, whose IDs keep a
  later import from merging into an existing row (P5), and CSV otherwise, with
  **Merge** unticked for a false match (docs/06-household.md, section 4).
- Actual's bank sync reaches no Australian bank. Its providers are GoCardless
  Bank Account Data (Europe, taking no new accounts), SimpleFIN Bridge (North
  America) and Pluggy.ai (Brazil). A third-party article from August 2026 adds
  Akahu (New Zealand) and Enable Banking (Europe). Actual's own network reaches
  no internet in any case (docs/03-services.md).
- The household job (`tools/household`) runs every 15 minutes on
  `personal_apps`, which reaches nothing, signs in as `actual-bot` with a
  session token, and is the only code that writes into both budgets. Its
  `@actual-app/api` moves in lockstep with the server, now 26.11.0
  (docs/06-household.md, section 9).

## 3. What each bank offers

As found on 2026-10-26. Section 11 marks what was seen only in search results.

| | Up | CommBank | ANZ Internet Banking | ANZ Plus |
|---|---|---|---|---|
| An API for you | **yes**: a personal access token made in the Up app under Data sharing, for personal use only. Up calls the API beta | no | no | no |
| Open banking (the Consumer Data Right) | a data holder | a data holder | a data holder | not confirmed |
| Files | not needed | NetBank in a browser, not the app: **Export** on the transaction list. CSV and QIF (for Quicken AUS 2004 and earlier) seen, but OFX not confirmed | **Download** on the account's **Transactions** tab, for the last two years, with a **Software package** list. CSV seen, the rest not confirmed | no transaction export found, only PDF statements |

Three facts shape every option:

- **No direct open-banking access for a person.** Under the Consumer Data Right
  a bank shares your data only with an accredited data recipient, a business,
  after you consent, and a person's consent lasts at most 12 months before it is
  renewed. No route by which a consumer receives their own data directly was
  found.
- **Screen scraping is on its way out.** The government calls it fundamentally
  unsafe and has said it wants a formal ban. None was found legislated.
- **Your password stays yours.** CommBank asks customers never to give their
  NetBank password to third-party apps or services, and names open banking, bank
  feeds and CSV export as the safe alternatives. Its protection against
  unauthorised transactions assumes you gave your login details to no one, and
  its electronic banking terms brought in multi-factor authentication for
  NetBank in April 2025.

## 4. What it must do

| # | Requirement | Measure of done |
|---|---|---|
| R1 | Bring each partner's Up transactions into that partner's budget | a settled transaction is in its mapped account at the first job run after the fetch sees it |
| R2 | Never import twice, and respect a deletion | a second run adds nothing, and a transaction you delete in Actual stays deleted |
| R3 | Never change an imported amount | only settled transactions are imported, so no amount is edited after a split could exist (P3) |
| R4 | Keep the ledger's rules working | rule S or G splits on import, rule T finds a settlement by its reference, the mirror copies the shares, and `make settle` agrees in both budgets |
| R5 | Keep transfers transfers | money between your own Up accounts is a transfer in Actual, not spending or income, and each account's balance equals Up's |
| R6 | Keep it private and contained | each token reaches its owner's budget alone. Nothing that reaches the internet can reach Actual. A token is revocable in the Up app |
| R7 | Leave CommBank and ANZ on a path that keeps R2 to R4 | a feed with stable IDs and settled transactions only, or files as now |
| R8 | Fail loudly | a failed fetch or import fails the job's run and alerts, as the mirror does, and a revoked token says so by name |

## 5. Options weighed

| | Option | Verdict |
|---|---|---|
| A | Actual's built-in bank sync | Left out: no provider serves an Australian bank, and Actual's network reaches no internet. |
| B | **Up's API, fetched by a small container on `personal_direct` and imported by the household job** | **Proposed.** Free, within Up's personal-use terms, with stable IDs and settled transactions only. |
| C | tim-smart/actualbudget-sync, the Up and Akahu tool on Actual's community page | Left out as a dependency, kept as a reference. It signs in with `ACTUAL_PASSWORD`, which this OpenID-only server refuses. One process would hold the Up token and the budget, and need the internet beside Actual. And it imports pending transactions and updates them when they clear, which a shared purchase's split cannot take (P3). |
| D | Up's webhooks | Left out. They need an HTTPS route Up's servers can reach, and the estate publishes nothing to the internet but WireGuard. Polling every 15 minutes is as quick as the job that imports. |
| E | **Open banking through an accredited app with an API: PocketSmith** | **Optional (section 10, decision 5).** It takes CommBank, ANZ and other Australian banks through the Consumer Data Right, Basiq for feeds made before August 2026 and Mastercard after, and gives each user developer keys for tools just for them. About A$120 a year for its Foundation plan, inferred from a 2025 promotion and not confirmed, for each of you who keeps your own. The data passes through PocketSmith, in New Zealand, and its data recipient, and consent is renewed yearly. |
| F | Open-banking platforms directly: Basiq, Fiskil and the like | Left out. They serve accredited businesses and their representatives, and no production access for a person's own data was found. |
| G | A script driving NetBank or ANZ Internet Banking with your password | Rejected: against CommBank's guidance and the terms of its protection, defeated by multi-factor authentication, and the practice the government means to ban. |
| H | **Files, as now** | **Kept for CommBank and ANZ unless E is chosen**: OFX or QFX where offered, else QIF or CSV, weekly. |
| I | ANZ Plus's PDF statements, converted | Left out: an online converter receives the statement, and a local parser of one bank's layout breaks silently. Only if ANZ Plus offers nothing else and E is declined. |

## 6. The design proposed

### 6.1 Shape

```
api.up.com.au, 443
  ▲  a token per partner, from .env, GET requests only
  │
up-fetch (one-shot, personal_direct, no Actual token, no port)
  │  writes the settled transactions of the last 30 days
  ▼
CONFIG_ROOT/household/feeds/<partner>/up-<run>.json   (0600, deleted once imported)
  ▲  reads
  │
personal-household.timer ──► the household job (one-shot, personal_apps)
                              │ feeds phase: importTransactions, imported_id up:<id>
                              │ then the mirror, as today
                              ▼
                            Actual (both budgets, through actual-bot)
```

The work is split by what each piece holds, as the receipts plan splits it
(docs/plans/receipts-ocr.md, section 6.1):

- **up-fetch** holds the Up tokens and reaches the internet, and nothing at
  home: `personal_direct` lets it out and keeps it from every address at home.
  It has no Actual token. Taken over, it could read your Up transactions, which
  it reads anyway, and write files that the job checks before it trusts them. It
  shares `CONFIG_ROOT/household/feeds` with the job and nothing else.
- **The household job** holds `actual-bot`'s token and reaches nothing but
  Actual. It gains a feeds phase, before the mirror.

`scripts/household.sh` runs `up-fetch` and then the job, under the job's lock,
every 15 minutes while `HOUSEHOLD_MIRROR=true`. A fetch that fails stops the run
before the import. A file that was imported is deleted. One imported twice by
accident adds nothing, because its IDs are already there.

### 6.2 The fetch

- **Tokens.** Each of you makes a personal access token in the Up app, under
  Data sharing, and whoever keeps the server puts it in `.env` as
  `HOUSEHOLD_A_UP_TOKEN` or `HOUSEHOLD_B_UP_TOKEN`. A token reads your accounts
  and transactions, and can change a transaction's category or tags and your
  webhooks. It moves no money. Revoking it in the app ends the feed.
- **Accounts.** `HOUSEHOLD_A_UP_ACCOUNTS` maps each Up account to an Actual
  account by name, such as `Spending=Up Spending,Bills=Up Bills`. An account
  left out is never fetched.
- **What it asks.** For each mapped account, `GET /accounts/{id}/transactions`
  with `filter[status]=SETTLED` and `filter[since]` 30 days back, following each
  page's `next` link. Thirty days covers a hold that settles late, and the IDs
  make reading the same days again free. Once a week it reads 90 days.
- **What it keeps.** Per transaction: `id`, `createdAt`, `settledAt`, the
  amount's `valueInBaseUnits`, `description`, `rawText`, `message`,
  `foreignAmount`, `roundUp`, the category's ID, the tags, and the
  `transferAccount`'s ID. Nothing else is written.
- **What it checks.** Every field it uses has the type Up's published API gives
  it, or the run fails naming the field. A `401` fails the run as "the Up token
  for <partner> is revoked or wrong".
- **How it runs.** Non-root, on a read-only root with no capability, on
  `personal_direct` alone. Its image is built here and pinned, as the job's is.

### 6.3 The import

A feeds phase in the job, before the mirror. For each partner, file by file,
oldest first:

| Actual field | From Up | Why |
|---|---|---|
| `imported_id` | `up:<id>` | Up's ID, prefixed so it can never meet a statement's or the mirror's `mirror:` |
| `date` | `createdAt`, as a date in `TZ` | the day you paid, as the Up app shows it, not the day it settled |
| `amount` | `valueInBaseUnits` | cents, as Actual counts them |
| `payee_name` | `description` | Up's cleaned name for the merchant or person, which Actual's payees then learn |
| `imported_payee` | `rawText`, or `description` where it is empty, then `message` | rule T matches the agreed reference here, and Up keeps a transfer's reference in `message` |
| `notes` | `foreignAmount` if any, such as `USD 12.34`, and, if decision 3 says so, Up's category as a tag such as `#up-groceries` | analysis that leaves your categories alone |
| `cleared` | true | it has settled |
| `category` | not set | your rules and you categorise it, as any import (decision 3) |

It calls `importTransactions` with `reimportDeleted: false`, so a transaction
you delete stays deleted, and `defaultCleared: true`. As read in
`@actual-app/api` 26.10.0, an import runs your rules first, matches by
`imported_id` within the account, and otherwise matches a row of the same amount
a week either side that has no import ID. A matched row keeps its amount, date,
payee, category and notes, and takes the import's `imported_id`,
`imported_payee` and cleared state. That is why only settled transactions come
in: a hold imported at one amount would keep it when it settled at another.

**Transfers between your own Up accounts.** Up gives each side a
`transferAccount`. Where both accounts are mapped into the same budget, the
phase imports the outgoing side with the receiving account's transfer payee, so
that Actual creates the incoming side, and then stamps that side with the
incoming transaction's ID, so that neither can later be matched by amount (P5).
It skips the incoming transaction itself. Where the other account is not mapped,
such as 2Up in a budget that leaves it out, the transaction comes in as an
ordinary one, for you to categorise (decision 4).

**Round-ups.** Up records each round-up in the purchase's `roundUp`. Whether it
also appears as a transaction of its own, in Spending, in the saver, or both, is
for phase 0 to establish, from one real month read in the fetch's dry mode and
never committed. The synthetic month then models what it shows. Either way the
phase imports a round-up once, as a transfer to the saver, and each account's
balance agreeing with Up's is the proof (R5).

**The cut-over.** `HOUSEHOLD_A_UP_SINCE` is the first day the feed imports, the
day after your last Up statement import. Nothing before it is imported, so the
feed and the files never overlap. Without it, a row from a statement file,
carrying the file's ID or none, would meet an Up row that either comes in beside
it or is merged into it by amount alone.

### 6.4 CommBank and ANZ

**Files, proposed for now.** The weekly habit stays, each bank's route written
down:

- **CommBank:** NetBank in a browser, since the app exports nothing. The
  account's transactions, **Export**, the dates since your last import, and OFX
  if the list offers it, else QIF. CSV last, with the description mapped to
  **Payee**.
- **ANZ Internet Banking:** the account's **Transactions** tab, **Download**,
  the period since your last import, and from the **Software package** list OFX
  or QIF if offered, else CSV.
- **ANZ Plus:** no transaction export was found, so open banking or typing is
  all there is (decision 6).

Record here, at the first export from each bank, which formats its list offers,
and correct section 3.

**Open banking, if decision 5 says so.** A second source for the fetch, which
becomes `feeds-fetch`: each partner's PocketSmith developer key in `.env`,
PocketSmith's transactions for the mapped CommBank and ANZ accounts, and the
same phase importing them with `imported_id` `ps:<id>` and a cut-over date of
their own. PocketSmith's categories are ignored, as Up's are. Before building
it, confirm in PocketSmith's API reference that a transaction's ID survives its
refreshes, and how a pending transaction is marked, since only settled ones may
be imported (R3).

### 6.5 Analysis

Actual's reports need nothing new: spending by category over time, cash flow,
net worth, and custom reports filtered by account, payee, category or tag. With
Up's categories as tags (decision 3), a report filtered by
`#up-restaurants-and-cafes` shows what Up would call eating out, beside your own
categories. Save the reports you use in each budget.

### 6.6 Storage, privacy and backups

- The tokens live in `.env`, mode 0600, with the job's other secrets.
  `make validate` checks each is present while the feed is on, and the fetch
  never logs one.
- A feed file holds at most 90 days of one partner's transactions, which that
  budget already holds. It is mode 0600 in the job's directory, deleted once
  imported, and left out of the backups, which hold the budget itself.
- Each partner's file is imported into that partner's budget alone. `actual-bot`
  already reads both (docs/06-household.md, section 3).
- Up limits its API to personal use, and this is that.

## 7. Phases, each with its proof

| Phase | Builds | Proven by |
|---|---|---|
| 0 | Nothing yet: section 10's decisions, and a synthetic month of Up data modelled on a real one: purchases, a hold that settled for another amount, round-ups, transfers between Up accounts, a 2Up transfer, a foreign purchase and a settlement with its reference in `message` | in `tools/household/test`, against actual-server 26.10.0: the month imported twice with the second run adding nothing, a deleted row staying deleted, a `Shared` purchase split on import and untouched by later runs (P3), the settlement found by rule T, each transfer once with both sides stamped, and each account's balance equal to Up's |
| 1 | `up-fetch`, the feeds phase, the cut-over dates, and `make feeds DRY_RUN=1` | a week of dry runs beside the manual imports, each dry run's list matching what the files brought. Then the switch, after which no Up file is imported |
| 2 | Optional: PocketSmith for CommBank and ANZ (decision 5) | a month in which every transaction arrives once and each account's balance equals the bank's statement |
| 3 | Optional: Up's categories as tags, and the reports you want | your own reports, in each budget |

## 8. Operations

- **`make validate`:** `up-fetch`'s image is pinned and runs non-root on a
  read-only root with no capability, on `personal_direct` alone. With the feed
  on, each partner has a token, an account map and a cut-over date.
- **`make household-check`:** names an Up account the map cannot place, an
  Actual account it cannot find, and an account whose balance differs from Up's.
- **`make smoke`:** the last feeds phase finished within the hour, and no feed
  file is older than a day.
- **`make check-tags`:** covers `up-fetch`'s base image, which the gateway's
  Updates group then shows once three days old.
- **Alerts:** a failed fetch or import fails the job's run, which alerts both
  your phones (docs/06-household.md, section 8).
- **Tokens:** revoke and remake one in the Up app whenever a phone or the server
  is in doubt. The next run then fails by name until `.env` holds the new one.

## 9. Risks

| Risk | How it is met |
|---|---|
| Up changes its API, which it calls beta | every field checked before use, the run failing by name before anything is imported |
| A token leaks | it moves no money, can be revoked in the app, is never logged, and lives in a 0600 file |
| The feed and earlier statement imports overlap | a cut-over date per partner, and the dry run's list read before the switch |
| A hold settles for another amount | only settled transactions are imported, so a hold never reaches Actual |
| A transaction settles more than 30 days after it was made | the weekly 90-day read, and `make household-check`'s balance comparison |
| Up deletes a held transaction and creates a new one when it settles, which its documentation says happens rarely | the held one was never imported. The new settled one is imported once |
| A transfer counted as spending | both sides stamped, and each account's balance compared with Up's |
| PocketSmith, if chosen | PocketSmith and its data recipient hold your CommBank and ANZ transactions. Consent is withdrawn in each bank's open-banking settings, and the key revoked in PocketSmith |

## 10. Decisions for the two of you

1. **The Up feed:** go ahead, as proposed? Each of you makes your own token.
2. **The date:** the day you paid, as proposed, or the day it settled.
3. **Up's categories:** as tags for analysis (proposed), mapped to your budget
   categories, or left out. Mapped, they would choose `Shared` categories too,
   and with them the splits. As tags, they choose nothing.
4. **2Up and savers:** which accounts each of you maps, and whether 2Up, a joint
   account, stays out as docs/06-household.md, section 4, advises for a joint
   account. **Decided on 2026-12-01, as the owner asked:** 2Up is fed once,
   into a joint budget of its own, and the money each of you moves into it
   is spending in your own budget (docs/06-household.md, section 12,
   docs/decisions.md).
5. **CommBank and ANZ:** files as now (proposed until you say otherwise), or
   PocketSmith's open-banking feeds at about A$120 a year each, with your
   transactions held by PocketSmith and its data recipient.
6. **ANZ Plus:** if either of you banks there, PocketSmith, a different ANZ
   account, or typing its transactions in.
7. **The cut-over dates:** the day after each partner's last Up statement
   import.

## 11. Sources

Read on 2026-10-26. Up's, Actual's, CommBank's and ANZ's own sites could not be
reached from where this was written, so their facts come from their GitHub
repositories where one exists, or from search results, marked so.

- **Up**
  - The API and its OpenAPI document: transactions, statuses, filters, the
    webhooks and their signature, and held transactions deleted and re-created
    on settling: https://github.com/up-banking/api and
    https://raw.githubusercontent.com/up-banking/api/master/v1/openapi.json
  - Tokens made in the app under Data sharing, and the API for personal use
    only: https://developer.up.com.au/ (search results) and
    https://github.com/up-banking/api
  - The acceptable-use policy: https://up.com.au/api-acceptable-use-policy/
    (search results only)
- **Actual**
  - Its bank-sync providers: https://actualbudget.org/docs/advanced/bank-sync/
    (search results only). Akahu and Enable Banking:
    https://www.ssdnodes.com/learn/self-hosted-budgeting-apps (search results
    only)
  - Import matching, and what a matched row keeps: read in `@actual-app/api`
    26.10.0's types and bundle, in `tools/household/node_modules`
  - Community tools: https://actualbudget.org/docs/community-repos/ (search
    results) and https://github.com/tim-smart/actualbudget-sync
- **Open banking**
  - The Consumer Data Right's state:
    https://www.claytonutz.com/insights/2025/march/data-portability-revival-of-australias-consumer-data-right
    and
    https://www.pinsentmasons.com/out-law/analysis/australia-plans-reset-consumer-data-right-regime
    (search results)
  - Consent durations:
    https://www.mallesons.com/au/en/insights/latest-thinking/breaking-down-the-barriers-operational-enhancements-set-to-better-facilitate-participation-in-the-cdr
    and
    https://www.imb.com.au/faq/how-long-does-my-open-banking-consent-remain-active
    (search results)
  - Screen scraping:
    https://www.openbankingexpo.com/news/australian-government-announces-cdr-reset/
    (search results)
  - Basiq and Fiskil: https://www.fiskil.com/grow/banking-api/open-banking-au
    (search results)
- **PocketSmith**
  - Its open-banking feeds and their data recipients:
    https://learn.pocketsmith.com/feeds/6a6X8SseDD2c7GGGo7tPnc/consumer-data-right-cdr-in-australia/8qfYZj5ZR4DiA9sXNsGekr
    (search results)
  - Developer keys:
    https://learn.pocketsmith.com/article/1538-pocketsmith-api-developer-keys
    and https://developers.pocketsmith.com/docs (search results)
  - Prices: https://pricingsaas.com/companies/pocketsmith and
    https://www.ozbargain.com.au/node/935434 (search results, the Australian
    figure is inferred)
- **CommBank**
  - Never share your NetBank password, and the safe alternatives:
    https://www.commbank.com.au/guidance/consumer-finance/risks-of-sharing-your-password-with-a-third-party-app-or-service-201807.html
    (search results)
  - Unauthorised transactions:
    https://commbank.com.au/unauthorised-transactions.html (search results)
  - Multi-factor authentication for NetBank from April 2025:
    https://commbank.com.au/personal/netbank/terms-and-conditions.html (search
    results, from an unofficial copy of the terms)
  - NetBank's export, with QIF for Quicken AUS:
    https://help.reckon.com/article/yw70sgo96e-kba-5545-how-to-export-transactions-from-your-bank-account
    (search results)
- **ANZ**
  - Internet Banking's download, for the last two years:
    https://www.anz.com.au/support/statements/ (search results)
  - ANZ Plus with no transaction export, in third-party guides:
    https://subtracker.com.au/blog/download-bank-statement and
    https://invoicedataextraction.com/blog/anz-bank-statement-to-excel (search
    results)

## 12. What the build changed

Built on 2026-10-27 and run end to end against a stand-in for Up's API and
actual-server 26.10.0 and 26.11.0 (`tools/household/test/up.test.mjs`, from
source and through the image). Where it departs from sections 6 to 8:

- **A failed fetch no longer stops the run.** The import and the mirror go on
  with what earlier fetches brought, and the run still fails, and alerts: one
  partner's revoked token holds neither the other's feed nor the mirror. Up out
  of reach (no answer, 429 or a 5xx) is a note for two hours after the last
  good fetch, and a failure after.
- **The 90-day read is daily**, not weekly: a transaction settling more than 30
  days after it was made is in Actual by the next day.
- **Transfers between fed accounts** are imported from both sides, each with the
  other account's transfer payee: the first side makes the second, and Actual's
  own import matches the second side to it, which gives it Up's ID. No stamping
  pass is needed.
- **Round-ups** are their own transactions, "Round Up", a transfer from Spending
  to the saver, as tim-smart's sync reads them, so they come in as any
  transfer. The purchase's `roundUp` is not read. The synthetic month models
  that. Phase 1's dry runs against a real month confirm it.
- **Cashback** is a row of its own, `up:<id>:cashback`, paid in beside the
  purchase, as tim-smart's sync makes it.
- **Notes** carry your Up note and a payment's message too, before the foreign
  amount and the tag. Payees keep Up's spelling, where Actual's import would
  title-case them.
- **A row whose Up ID the account holds is never imported again**, deleted or
  not. Actual's import, meeting one, fills in what the row lacks, and a split
  purchase always lacks a category, which Actual shows on its lines alone: the
  stand-in run showed every split purchase written again at every run.
- **Split lines are stamped by the feed too.** Every unstamped line in a fed
  account that an import could match is given its import ID first, so a
  purchase made by hand, or split with the mirror off, cannot swallow a new one
  (P5).
- **The balance check is a note after each import**, naming the account, not a
  part of `make household-check`.
- **`make smoke`** fails a partner's last good fetch older than six hours, not
  one, since up-fetch itself fails after two, and a file waiting a day. With
  the mirror off, the feed runs by hand and smoke only notes it.
- **up-fetch is the job's own image with a second entrypoint**, never pulled,
  so `make check-tags` already covers its base, and `make validate` holds the
  two apart: up-fetch on `personal_direct` alone, mounting the feeds and
  nothing else, given no Actual token, URL or password. The job given no Up
  token.

Not yet done: phase 0's real month, which needs a partner's token, and phase
1's week of dry runs beside the manual imports, which is yours: section 11 of
docs/06-household.md, steps 4 and 5.
