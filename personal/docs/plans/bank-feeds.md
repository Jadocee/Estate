# Bank feeds: CommBank and ANZ into Actual

A plan, proposed and not built. Up's transactions already reach each
partner's budget through Up's own API, and 2Up's reach the joint budget
(docs/06-household.md, sections 11 and 12). What remains is CommBank and
ANZ, which offer a person no API. Actual stays the one ledger. Section 5
lists what the two of you decide before anything is built. Section 6 gives
the sources, read on 2026-10-26.

## 1. Where it starts from

- Each of you downloads statements from internet banking and imports them by
  hand, at least weekly: OFX or QFX where the bank offers it, whose IDs keep
  a later import from merging into an existing row (P5), and CSV otherwise,
  with **Merge** unticked for a false match (docs/06-household.md, section
  4).
- Actual's bank sync reaches no Australian bank. Its providers are
  GoCardless Bank Account Data (Europe, taking no new accounts), SimpleFIN
  Bridge (North America) and Pluggy.ai (Brazil). A third-party article from
  August 2026 adds Akahu (New Zealand) and Enable Banking (Europe). Actual's
  own network reaches no internet in any case (docs/03-services.md).
- The household job's feeds phase already imports each fed partner's Up
  transactions: settled ones alone, each by Up's own ID, never twice, with
  the splits stamped first. A feed for CommBank or ANZ would be a second
  source for that phase, held to the same.

## 2. What each bank offers

As found on 2026-10-26. Section 6 marks what was seen only in search
results.

| | CommBank | ANZ Internet Banking | ANZ Plus |
|---|---|---|---|
| An API for you | no | no | no |
| Open banking (the Consumer Data Right) | a data holder | a data holder | not confirmed |
| Files | NetBank in a browser, not the app: **Export** on the transaction list. CSV and QIF (for Quicken AUS 2004 and earlier) seen, but OFX not confirmed | **Download** on the account's **Transactions** tab, for the last two years, with a **Software package** list. CSV seen, the rest not confirmed | no transaction export found, only PDF statements |

Three facts shape every option:

- **No direct open-banking access for a person.** Under the Consumer Data
  Right a bank shares your data only with an accredited data recipient, a
  business, after you consent, and a person's consent lasts at most 12
  months before it is renewed. No route by which a consumer receives their
  own data directly was found.
- **Screen scraping is on its way out.** The government calls it
  fundamentally unsafe and has said it wants a formal ban. None was found
  legislated.
- **Your password stays yours.** CommBank asks customers never to give their
  NetBank password to third-party apps or services, and names open banking,
  bank feeds and CSV export as the safe alternatives. Its protection against
  unauthorised transactions assumes you gave your login details to no one,
  and its electronic banking terms brought in multi-factor authentication
  for NetBank in April 2025.

## 3. Options weighed

| | Option | Verdict |
|---|---|---|
| A | Actual's built-in bank sync | Left out: no provider serves an Australian bank, and Actual's network reaches no internet. |
| B | **Open banking through an accredited app with an API: PocketSmith** | **Optional (section 5, decision 1).** It takes CommBank, ANZ and other Australian banks through the Consumer Data Right, Basiq for feeds made before August 2026 and Mastercard after, and gives each user developer keys for tools just for them. About A$120 a year for its Foundation plan, inferred from a 2025 promotion and not confirmed, for each of you who keeps your own. The data passes through PocketSmith (in New Zealand) and its data recipient, and consent is renewed yearly. |
| C | Open-banking platforms directly: Basiq, Fiskil and the like | Left out. They serve accredited businesses and their representatives, and no production access for a person's own data was found. |
| D | A script driving NetBank or ANZ Internet Banking with your password | Rejected: against CommBank's guidance and the terms of its protection, defeated by multi-factor authentication, and the practice the government means to ban. |
| E | **Files, as now** | **Kept unless B is chosen**: OFX or QFX where offered, else QIF or CSV, weekly. |
| F | ANZ Plus's PDF statements, converted | Left out: an online converter receives the statement, and a local parser of one bank's layout breaks silently. Only if ANZ Plus offers nothing else and B is declined. |

## 4. The design proposed

**Files, for now.** The weekly habit stays, each bank's route written down:

- **CommBank:** NetBank in a browser, since the app exports nothing. Open
  the account's transactions, choose **Export** and the dates since your
  last import, then OFX if the list offers it, else QIF. CSV last, with the
  description mapped to **Payee**.
- **ANZ Internet Banking:** the account's **Transactions** tab,
  **Download**, the period since your last import, and from the **Software
  package** list OFX or QIF if offered, else CSV.
- **ANZ Plus:** no transaction export was found, so open banking or typing
  is all there is (decision 2).

Record here, at the first export from each bank, which formats its list
offers, and correct section 2.

**Open banking, if decision 1 says so.** A second source for the fetch: each
partner's PocketSmith developer key in `.env`, PocketSmith's transactions
for the mapped CommBank and ANZ accounts, and the feeds phase importing them
with `imported_id` `ps:<id>` and a cut-over date of their own. PocketSmith's
categories are ignored, as Up's are. Before building it, confirm in
PocketSmith's API reference that a transaction's ID survives its refreshes,
and how a pending transaction is marked, since only settled ones may be
imported (P3). The proof is a month in which every transaction arrives once
and each account's balance equals the bank's statement.

PocketSmith and its data recipient would then hold your CommBank and ANZ
transactions. Consent is withdrawn in each bank's open-banking settings, and
the key revoked in PocketSmith.

## 5. Decisions for the two of you

1. **CommBank and ANZ:** files as now (proposed until you say otherwise), or
   PocketSmith's open-banking feeds at about A$120 a year each, with your
   transactions held by PocketSmith and its data recipient.
2. **ANZ Plus:** if either of you banks there, use PocketSmith or a
   different ANZ account, or type its transactions in.

## 6. Sources

Read on 2026-10-26. Actual's, CommBank's and ANZ's own sites could not be
reached from where this was written, so their facts come from search
results, marked so.

- **Actual**
  - - Its bank-sync providers:
    https://actualbudget.org/docs/advanced/bank-sync/ (search results only).
    Akahu and Enable Banking:
    https://www.ssdnodes.com/learn/self-hosted-budgeting-apps (search
    results only)
- **Open banking**
  - - The Consumer Data Right's state:
    https://www.claytonutz.com/insights/2025/march/data-portability-revival-of-australias-consumer-data-right
    and
    https://www.pinsentmasons.com/out-law/analysis/australia-plans-reset-consumer-data-right-regime
    (search results)
  - - Consent durations:
    https://www.mallesons.com/au/en/insights/latest-thinking/breaking-down-the-barriers-operational-enhancements-set-to-better-facilitate-participation-in-the-cdr
    and
    https://www.imb.com.au/faq/how-long-does-my-open-banking-consent-remain-active
    (search results)
  - - Screen scraping:
    https://www.openbankingexpo.com/news/australian-government-announces-cdr-reset/
    (search results)
  - - Basiq and Fiskil:
    https://www.fiskil.com/grow/banking-api/open-banking-au (search results)
- **PocketSmith**
  - - Its open-banking feeds and their data recipients:
    https://learn.pocketsmith.com/feeds/6a6X8SseDD2c7GGGo7tPnc/consumer-data-right-cdr-in-australia/8qfYZj5ZR4DiA9sXNsGekr
    (search results)
  - - Developer keys:
    https://learn.pocketsmith.com/article/1538-pocketsmith-api-developer-keys
    and https://developers.pocketsmith.com/docs (search results)
  - - Prices: https://pricingsaas.com/companies/pocketsmith and
    https://www.ozbargain.com.au/node/935434 (search results, the Australian
    figure is inferred)
- **CommBank**
  - - Never share your NetBank password, and the safe alternatives:
    https://www.commbank.com.au/guidance/consumer-finance/risks-of-sharing-your-password-with-a-third-party-app-or-service-201807.html
    (search results)
  - - Unauthorised transactions:
    https://commbank.com.au/unauthorised-transactions.html (search results)
  - - Multi-factor authentication for NetBank from April 2025:
    https://commbank.com.au/personal/netbank/terms-and-conditions.html
    (search results, from an unofficial copy of the terms)
  - - NetBank's export, with QIF for Quicken AUS:
    https://help.reckon.com/article/yw70sgo96e-kba-5545-how-to-export-transactions-from-your-bank-account
    (search results)
- **ANZ**
  - - Internet Banking's download, for the last two years:
    https://www.anz.com.au/support/statements/ (search results)
  - - ANZ Plus with no transaction export, in third-party guides:
    https://subtracker.com.au/blog/download-bank-statement and
    https://invoicedataextraction.com/blog/anz-bank-statement-to-excel
    (search results)
