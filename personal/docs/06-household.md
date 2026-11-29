# The household ledger

Each partner keeps a budget of their own in Actual, private from the other,
and the two of you still need one answer to "who owes whom". The ledger gives
it inside each budget: an account that holds what the other owes, fed from
every shared purchase and every settlement, and a job that copies each
partner's shares into the other's account so that neither types the other's
purchases.

## For the two of you

- **Import every account's statement into your own budget at least once a
  week.** Choose OFX or QFX in your bank's download options where it offers
  them. With a CSV file, match the bank's description column to **Payee** in
  Actual's import window.
- **Put shared spending in a category under `Shared`**: groceries, rent,
  bills. Do it at the import or days later. Within 15 minutes your share
  stays in that category and the rest moves to `IOU <partner>`.
- **Something wholly the other's**, their present or their bill: write
  `#theirs` in its notes.
- **Never type the other's share.** The rows in your IOU account whose notes
  start "<partner> paid:" are made for you from what they categorised.
- **Settle up by bank transfer**, with the reference you agreed, such as
  `IOU SETTLE`, in its description. Each of you imports your own statement,
  and both IOU accounts move.
- **`IOU <partner>`'s balance**: positive, they owe you. Negative, you owe
  them.
- **Banking with Up?** Its feed can bring your transactions in for you
  (section 11): then import no statement for the accounts it feeds, and
  type the settlement reference in an Up payment's message.
- If the ledger stops, an alert reaches both your phones, and whoever looks
  after the server looks into it (section 8).

The rest of this document is the detail behind those habits, for whoever
looks after the server.

## The job

It is `tools/household`, run by `scripts/household.sh`:

```bash
make household          # build the job, then give both budgets the model
make household-check    # report where either budget differs from it
make mirror             # split what the rules missed, copy each partner's shares across, once, now
make mirror DRY_RUN=1   # say what that would change, change nothing
make feeds              # fetch Up's feed and import it, once, now (section 11)
make feeds DRY_RUN=1    # fetch it, and say what the import would add
make settle             # who owes whom, from both budgets
```

With `HOUSEHOLD_MIRROR=true`, `personal-household.timer` runs the mirror
every 15 minutes, with Up's feed first while `HOUSEHOLD_UP=true`, and
reports a failure to `ALERT_URL`.

## 1. The model

In each partner's budget, `make household` creates and then keeps:

- **An account `IOU <partner>`, on budget.** Its balance is what the partner
  owes you: positive, they owe you. Negative, you owe them. The two accounts
  are the same debt seen from each side, so Alice's `IOU Bob` and Bob's
  `IOU Alice` always sum to zero, and the job checks that they do. On budget,
  because a transfer between two on-budget accounts needs no category and
  moves no money out of the budget: only your share of a purchase reaches its
  category, and what the partner owes you still counts as yours until it is
  paid. An off-budget account would need a category on every transfer to it,
  and could not carry one on a share the partner paid.
- **A category group `Shared`**, with the categories
  `config/static/household/categories.txt` lists. A purchase in any of them,
  from one of your real accounts, is a shared one.
- **Three rules**, which the job recognises by what they do, since Actual's
  rules carry no name:

| Rule | Stage | Fires on | Does |
|---|---|---|---|
| S | post | a category in `Shared`, on one of your accounts in `HOUSEHOLD_<X>_ACCOUNTS`, with no `#theirs` in the notes | splits it: your percentage stays in its category, the rest becomes a transfer into `IOU <partner>` with the note "<partner>'s share" |
| G | post | `#theirs` in the notes, on one of those accounts, in any category | splits it: 0% stays, with the category kept on that line, and the whole amount becomes a transfer into `IOU <partner>` |
| T | default | `HOUSEHOLD_<X>_SETTLE_MATCH` in the bank's description, on one of those accounts | makes the whole transaction a transfer with `IOU <partner>`: a settlement |

`HOUSEHOLD_SPLIT` is A's percentage of every shared purchase, and B bears the
rest: with 60, rule S keeps 60% in A's budget and 40% in B's. Each condition
is there for a reason found in testing (section 7): the account test keeps
the IOU account out, where a share entered there would otherwise be split
into a transfer to itself. The `#theirs` test keeps S and G from both firing
on one purchase, which corrupts its lines.

**Categorised after the import.** Actual runs rules on a transaction only as
it is created or imported. Its interface, on the web and the phone, runs
them for a row not yet saved (read in the 26.9.0 and 26.10.0 sources), and
the batch it saves an edit through runs none (tested on both). An Australian
bank's OFX or CSV arrives uncategorised, so most shared purchases are
categorised, or tagged `#theirs`, after their import, where S and G never
see them. Every mirror run therefore first splits them itself, exactly as S
or G would have: your percentage, rounded as Actual rounds it, or 0% for
`#theirs`, stays in the category, and the rest becomes a transfer into
`IOU <partner>` with the same note. It touches only a whole purchase (not
one already split, a split's line, or a transfer) on an account
`HOUSEHOLD_<X>_ACCOUNTS` lists, dated on or after `HOUSEHOLD_SINCE`, and
writes through the batch Actual's interface saves a split with, so the
transfer has its other end. A purchase already split is left alone, so a
second run splits nothing. The test harness gives one purchase its category
at import and its twin the same category after, and the two splits come out
the same, in both budgets. **Run Rules** on selected transactions (the
selection menu in Actual's register, read in the 26.10.0 interface, not
clicked) does the same at once, but never select a purchase already split: a
split rule run again over one corrupts its lines (P3).

**The mirror.** Rule S or G, or the job in their place, leaves in your
`IOU <partner>` account the far end of the split's transfer: a share. The job
copies each share into the partner's IOU account, negated, as a row of its
own: dated the same, in their `Shared` category of the same name, or any of
that name if `Shared` has none, with the merchant as payee and a note
`<you> paid: <merchant> - <your notes>`. Actual lets two groups hold a
category of one name, so a `Groceries` of your own beside `Shared`'s does not
take the copies. Each copy's import ID is `mirror:<your budget's sync ID>:<the
share's ID>`. In the IOU account, the job writes, changes and deletes only
rows whose import ID starts with `mirror:`, dated on or after
`HOUSEHOLD_SINCE`, besides the far end Actual gives the transfer of each split
it makes. A settlement is never copied: each of you imports your own side of
the bank transfer, and rule T moves both IOU accounts. Nor is a copy, which is
no transfer, so nothing is ever copied back.

The job also gives the lines of each shared purchase's split an import ID,
`<the purchase's import ID>#1` and `#2`, or its own ID for a purchase typed
in rather than imported: Actual otherwise matches a later import of the same
amount into a split's line and the new transaction vanishes (pitfall P5,
section 7). The splits it makes carry them from the start. Those import IDs
and its own splits are all it writes into the budget a share came from.

## 2. A worked example

Alice is A and Bob is B, with `HOUSEHOLD_SPLIT=60`. Both settlement texts are
`IOU SETTLE`, the reference they type on every transfer between them.
Amounts in Australian dollars.

| What happens | Alice's budget | Bob's budget | Alice's `IOU Bob` | Bob's `IOU Alice` |
|---|---|---|---|---|
| Alice's card pays Coles 150.00, categorised Groceries | rule S: Groceries 90.00, a transfer of 60.00 into `IOU Bob` | the mirror adds -60.00, Groceries | 60.00 | -60.00 |
| Bob pays Sushi Train 85.00, Dining out | the mirror adds -51.00, Dining out | rule S: Dining out 34.00, 51.00 into `IOU Alice` | 9.00 | -9.00 |
| Alice pays Bob's phone bill, 45.00, Utilities, notes "Bob's phone #theirs" | rule G: Utilities 0.00, 45.00 into `IOU Bob` | the mirror adds -45.00, Utilities | 54.00 | -54.00 |
| Bob transfers 54.00 to Alice, reference `IOU SETTLE` | her bank's +54.00 becomes a transfer from `IOU Bob` (rule T) | his bank's -54.00 becomes a transfer to `IOU Alice` (rule T) | 0.00 | 0.00 |

Had Alice imported the Coles purchase uncategorised and given it Groceries
on the Sunday, the job would have made the same split at its next run.
After the third row, `make settle` says:

```
Alice's budget: Bob owes Alice 54.00
Bob's budget: Bob owes Alice 54.00
OK    IOU Bob and IOU Alice agree
```

and Alice's budget shows Groceries 90.00 and Dining out 51.00 spent, Bob's
Groceries 60.00, Dining out 34.00 and Utilities 45.00: each pays for their
share in their own categories, whoever's card was used. Measured: the first
three rows, imported and run through `scripts/household.sh` against
actual-server 26.9.0, gave these balances, these lines and these totals, and <!-- not a pin -->
`tools/household/test` runs the same purchases and a settlement at every
upgrade, last against 26.11.0.

## 3. Setting it up

Before this, the stack runs and Actual has its owner: the first account to
sign in (docs/02-install.md).

1. **Authentik, on the gateway.** Invite each partner with the gateway's
   `make invite FOR=<name>`, as anyone else, which gives the account
   `jellyfin-users` alone, then add both to the group `personal` by hand, as
   docs/02-install.md, section 2, describes: an invitation never grants
   `personal`. Then make one for the job by hand: username `actual-bot`, in
   `personal`, with a password and the second factor every sign-in needs,
   enrolled in your own authenticator. It signs in once, below, and stays in
   `personal` only until then. Its email does not matter.
2. **Actual, each partner.** Sign in at `https://budget.${DOMAIN}`. Actual
   makes your account at that first sign-in (`ACTUAL_USER_CREATION_MODE=login`
   in `stacks/budget.yaml`), an ordinary one unless you are its owner. Create
   your budget, and the accounts your money is in. The budget's name and the
   names of the accounts shared purchases are paid from go in `.env` below,
   exactly as Actual shows them.
3. **The job's session.** In a private browser window, sign in at
   `https://budget.${DOMAIN}` as `actual-bot`, through Authentik, and close the
   window once Actual shows its budget list. Close it, and do not sign out:
   from 26.11.0 signing out ends the session on the server, and the token
   with it. The session never expires (`ACTUAL_TOKEN_EXPIRATION=never`). On
   the VM, from the repository, print its token:

   ```bash
   sudo python3 - "$(sed -n 's/^CONFIG_ROOT=//p' .env)" <<'PY'
   import sqlite3, sys
   db = sqlite3.connect(f"file:{sys.argv[1]}/actual/server-files/account.sqlite?mode=ro", uri=True)
   for (token,) in db.execute("SELECT s.token FROM sessions s JOIN users u"
                              " ON u.id = s.user_id WHERE u.user_name = 'actual-bot'"):
       print(token)
   PY
   ```

   and put it in `.env` as `HOUSEHOLD_TOKEN`. Each sign-in makes a session of
   its own, and any of them works. It must be `actual-bot`'s, an ordinary
   user's: the owner's, an administrator's, would let the job open every
   budget on the server, and `make smoke` fails it.

   Then, in Authentik's **Directory > Users**, remove `actual-bot` from
   `personal` and **Deactivate** it. As a member of `personal` it would get
   the couple's Wallos account, a linkding account of its own at a sign-in,
   and forward authentication into Ghostfolio and Monica, none of which the
   job needs. Its token keeps working: Actual checks a token against its own
   sessions and users alone (`account-db` in 26.11.0, read, not run against
   Authentik), and the job reaches Actual straight over `personal_apps`, with
   neither Traefik nor Authentik in the way. Activate it and add it to
   `personal` again only to make a new token, then undo both.

   To take the job's access away, disable `actual-bot` in Actual's **User
   Directory**: Actual deletes a disabled user's sessions (`account-db` in
   26.11.0, read, not run). Deactivating it in Authentik does not, which is
   why it can stay deactivated.
4. **Access to both budgets.** Each partner opens their budget, chooses
   **User Access Management** from the menu at the top right, and adds
   `actual-bot`. The job then reads and writes both. It has no other access.
5. **`.env`.** A and B are only names for the two sides: A is whoever
   `HOUSEHOLD_SPLIT` measures.

| Variable | Example | What it is |
|---|---|---|
| `HOUSEHOLD_TOKEN` | the token from step 3 | the job's session |
| `HOUSEHOLD_SPLIT` | `60` | A's whole percentage of a shared purchase, 1 to 99, for rule S and the job's own splits alike |
| `HOUSEHOLD_A_NAME` | `Alice` | A's name in notes, and in B's account `IOU Alice` |
| `HOUSEHOLD_A_BUDGET` | `Alice personal` | A's budget, by name: found by name at every run, as its sync ID changes when its owner encrypts it or resets its sync |
| `HOUSEHOLD_A_ACCOUNTS` | `Everyday,Credit card` | A's own accounts that shared purchases are paid from, comma-separated. Never a joint account (section 4) |
| `HOUSEHOLD_A_SETTLE_MATCH` | `IOU SETTLE` | text in A's bank's description of a transfer to or from B, in any case: the reference you agree to type on every settlement, the same in both, rather than a name each bank prints its own way (section 4) |
| `HOUSEHOLD_B_...` | | the same four for B |
| `HOUSEHOLD_SINCE` | `2026-10-01` | the day the ledger starts: nothing dated earlier is split, copied, changed or deleted |
| `HOUSEHOLD_MIRROR` | `true` | installs `personal-household.timer` |

6. **The model.** `make household` builds the job's image from
   `tools/household` and gives both budgets the IOU account, the `Shared`
   group and the three rules. Run it again whenever you change one of the
   values above or the categories list. `make household-check` says whether
   both budgets still hold the model, and changes nothing. With
   `HOUSEHOLD_MIRROR=true`, `make smoke` runs it daily and fails on what it
   reports. A rule the job made and someone changed is put back, keeping its
   ID, as long as it is still recognisably S, G or T. A rule that makes whole
   transactions transfers with `IOU <partner>` and is not T as the model has
   it (T with a condition deleted, its stage moved or an action added) is
   named by its ID instead: beside a T, as a note, and with none, as a
   failure, the job making no second T beside it, since the two would both
   take every settlement. Delete it in Actual if it was T, then
   `make household`.
7. **The cut-over.** Set `HOUSEHOLD_SINCE` to the day you start. The check
   adds both IOU accounts whole, so anything already in them must agree
   between the two: accounts `make household` made start at 0. The first run
   splits every whole purchase from that day on that is in a `Shared`
   category or carries `#theirs`, so `make mirror DRY_RUN=1` first, which
   counts them, then `make mirror` and `make settle`.
8. **The timer.** `HOUSEHOLD_MIRROR=true`, then `make reload`, whose
   `schedule` step installs `personal-household.timer`. `false` and
   `make reload` remove it, and `make mirror` still runs the job by hand.

The job keeps its copy of each budget in `CONFIG_ROOT/household/budgets`, so
a run downloads only what changed. Backups leave it out, and deleting it
costs one full download. `CONFIG_ROOT/household/household.lock` keeps two
runs from working at once: a second waits up to five minutes for the first,
and a lock its holder stopped refreshing two minutes ago, a run killed
outright, is taken over.

**Privacy.** The job downloads both budgets whole, so it can read all of
both, so can Actual's owner, an administrator, who can open every budget on
the server (`ACTUAL_USER_CREATION_MODE=login` makes everyone else an
ordinary user). For privacy between the two of you, neither need be the
owner: before either partner signs in to Actual for the first time, a third
Authentik account made for it, in `personal`, signs in once in a private
window, which makes it the owner. Close the window, then remove it from
`personal` and deactivate it in Authentik, as for `actual-bot`, and both of
you are ordinary users. Activate it, and add it to `personal`, only for
administration, such as disabling a user. Whoever administers Authentik, or
has root on the VM, can still reach both budgets. This keeps them from
either partner's everyday account. End-to-end encryption would keep a
budget from all of these, but the job then needs its password in `.env`
(`HOUSEHOLD_A_E2E_PASSWORD`, `HOUSEHOLD_B_E2E_PASSWORD`), which on this VM
is most of what the encryption protects against. The default is no
encryption on the two budgets, with the disk and the encrypted backups doing
that work. Turning encryption on changes the budget's sync ID: the job finds
it by name and moves its copies' import IDs over at the next run, tested.

## 4. Habits

- **Put shared purchases in a `Shared` category**, at the import or any
  time after. The next run splits it. Actual's own payee rules then repeat
  the category for a merchant once three of its last five purchases are in
  it, but see P11. A purchase in a `Shared` category is always split: to
  keep one whole, give it a category outside `Shared`.
- **Tag a purchase wholly the other's `#theirs`**: their present, their
  bill. The whole amount goes to the IOU account and the category stays on a
  0.00 line. Tag it before you give it a `Shared` category, or give it
  none: one already split by the ratio stays so, until you set its first
  line to 0.00 and its transfer line to the whole amount.
- **Never type the other's share yourself.** The mirror has copied it. Typed
  as well, it counts twice, and the next run fails (section 8). The rows in
  your IOU account whose notes start "<partner> paid:" are the mirror's:
  change the purchase in the payer's budget, not the copy. A copy changed by
  hand is put back at the next run, and one deleted comes back. A copy whose
  category your budget lacks arrives uncategorised. The category you give it
  then stays.
- **Edit a split in Actual's interface**, never by script (P4). If you change
  a purchase's amount after the split appeared, fix both lines, with
  **Distribute**, or delete it and enter it again (P3). The mirror follows
  the edited lines, tested.
- The mirror adds the merchants it copies to the other budget's payees.

### Australian banks

None of Actual's bank-sync providers serves an Australian bank, so every
statement is a file each of you downloads from internet banking and imports
(**Import** in the account's register), but for Up, whose own API can feed
it instead (section 11). docs/plans/bank-feeds.md proposes CommBank and ANZ
through open banking. That is not built.

- **At least weekly**, every account in `HOUSEHOLD_<X>_ACCOUNTS`. A
  settlement one budget holds and the other has not matched for 14 days
  fails the run (section 5), and shares wait for the import that carries
  them.
- **OFX or QFX where the bank offers it**, rather than CSV: each transaction
  carries the bank's own ID, which keeps a later import from merging into an
  existing row (P5).
- **A CSV file**: map its description column to **Payee** in the import
  window, which Actual then remembers for the account. Rule T matches the
  bank's description as the import's payee (`imported_payee`), and the
  mirror names the merchant from it. Mapped to Notes, settlements stay
  ordinary transactions. A CSV carries no ID, so Actual matches each row to
  an existing one of the same amount within a week either side: for a
  CSV-only bank, untick **Merge** in the preview for a matched row that is
  not the same transaction (P5).
- **An agreed reference for settlements**, such as `IOU SETTLE`, typed in
  the description of every transfer between you, with both
  `HOUSEHOLD_A_SETTLE_MATCH` and `HOUSEHOLD_B_SETTLE_MATCH` set to it. How a
  name appears on an Osko or PayID transfer varies by bank, and a name also
  matches what is not a settlement, such as a deposit into a joint account
  in both your names. Check on the first settlement that both statements
  carry the reference.

### A joint account

Leave a joint account out of `HOUSEHOLD_<X>_ACCOUNTS`: what it pays for is
both of yours already, and listed, a purchase from it in a `Shared` category
would be split into one partner's IOU account as though that partner alone
had paid. Record each deposit you make into it as your own spending, in a
category of yours outside `Shared`, such as "Joint account": the money has
left your budget, and what each of you puts in is how you share what it
pays. Neither IOU account takes part. Keep the settlement reference off
those deposits.

### Another ratio for one purchase

`HOUSEHOLD_SPLIT` is the one ratio for every shared purchase. Rules S and G
and the job know no other. For one purchase at another ratio, split it by
hand in Actual's interface before giving it a category: your part on a line
in its category, a `Shared` one or not, the other's on a line whose payee is
`IOU <partner>`. The mirror copies that line as it copies a rule's, with the
category of the first line that is not the transfer, and gives the lines
import IDs. The job splits nothing already split. Tested with a 70/30 split
saved through the batch Actual's interface saves splits with, not clicked.
On a purchase the job or a rule has split already, change the two lines'
amounts instead.

## 5. Settling up

Settle any time, any amount, by bank transfer, with the reference
`HOUSEHOLD_<X>_SETTLE_MATCH` looks for. Each of you imports your own
statement, and rule T turns each side into a transfer with the IOU account,
so both move together with no copying. Until the second statement is
imported, the mirror notes the settlement as pending. A settlement one
budget holds and the other has not matched, at the opposite amount within a
week either side, for 14 days fails the run, and `make settle` names it.
The job reads settlements from the last 28 days, so the other side of one
it judges, which the other bank may date a week earlier, is always in view.
One still unmatched past 21 days is no longer named, and fails instead as
the difference between the two accounts (section 8).

Settled in cash, or by calling it even: enter it in both budgets as a
transfer between the IOU account and Cash, or any account, on the same day.
The two sides match as a bank transfer's would.

## 6. Seeing the balance

- The IOU account's balance in Actual's sidebar, in each budget.
- `make settle`, which reads both and says whether they agree.
- Actual's Net Worth report filtered to the IOU account for the balance over
  time (read in the 26.10.0 source, not clicked), or a custom report, type
  Net, split by category, for what the other paid for you by category.

## 7. Pitfalls

Found by running each against actual-server 26.9.0 and the API at the same <!-- not a pin -->
version, unless marked read. P1, P5 and P16 ran again against 26.10.0, and
P5 and P16 against 26.11.0. The numbers are IDs, kept from the research
behind the ledger so that a reference elsewhere stays right. The gaps are
deliberate.

| | Pitfall | What happens | What to do |
|---|---|---|---|
| P1 | Two split rules match one purchase | its lines come out wrong: with a 50/50 rule and a `#split70` rule both matching -100.00, the lines were 0.00 and -30.00, both into the IOU account, and no longer added up to the purchase | keep rules S and G the only split rules. `make household` fails on any other rule that splits into a transfer, and creates neither S nor G beside one |
| P2 | `transfer is false` as a condition | never matches a new or imported transaction, whose transfer is unset until it is saved, so the rule never fires | rule S tests the account instead |
| P3 | A split re-applied, or the amount changed after the split appeared | in the interface, the lines go wrong: -100.00 corrected to -120.00 left -10.00 and -60.00. *Apply actions* on a split transaction adds a 0.00 line and a 0.00 transfer | fix the lines with **Distribute**, or delete and re-enter. Leave split transactions out of *Apply actions* and **Run Rules**. The job never splits a split purchase again |
| P4 | A split's lines edited through the API's `updateTransaction` or `deleteTransaction` | the transfer to the IOU account is lost and the wrong line edited: they do not wait for their own work (actualbudget/actual#9104, open) | edit in the interface. The job writes only through the awaited batch the interface uses |
| P5 | A later import of the same amount as a split's line | merged into that line and gone: Actual matches an import to a row of the same account and amount, a week either side, with no import ID, which a split's lines never have (actualbudget/actual#4805, open) | the mirror stamps the lines of every shared purchase, and Up's feed every split line in a fed account before it imports. Import OFX or QFX, and for CSV, untick **Merge** in the import preview for a matched row that is not the same transaction |
| P11 | Category learning | once three of a merchant's last five purchases are in one category, Actual makes a rule that puts every purchase there in that category, the personal ones too, and they are then split (read in the 26.10.0 source, not run, from 26.11.0 it makes none where a rule naming the payee already sets that category) | disable learning for a merchant you shop at both ways (**Payees**, the merchant, *Disable learning*), and fix a wrong split's lines |
| P12 | Tags in another case | rules and the job match tags in any case, Actual's Tags page lists them apart | write `#theirs` in lower case |
| P14 | Actual's owner sees every budget | an administrator can open any budget on the server (read in the 26.11.0 source) | section 3, Privacy |
| P16 | A category or `#theirs` given after the import | no rule runs on a saved edit, so the purchase stays whole and is not shared | the job splits it at its next run, as S or G would. **Run Rules** on the selected purchase does it at once (P3) |

## 8. When the mirror alerts

`personal-alert@.service` reports that `personal-household.service` failed,
never why (scripts/alert.sh), to `ALERT_URL`. Both partners should subscribe
to its ntfy topic, or only the operator hears that the ledger stopped. It
holds a first failure, which is most often Actual being recreated under the
job by `make update`, reports the second in a row, and then reminds hourly
until a run succeeds. The reason is in the journal, and in what the job
prints when run by hand:

```bash
journalctl -u personal-household -n 30 --no-pager
make mirror DRY_RUN=1
make settle
```

| The job says | Meaning | What to do |
|---|---|---|
| `IOU Bob and IOU Alice disagree by more than any pending settlement explains` | a row in one IOU account the other lacks: a share typed by hand, a row dated before `HOUSEHOLD_SINCE`, an account's starting balance, a transfer to the IOU account that was not a split or a settlement, or a settlement the other side never matched, now more than 21 days old | `make settle` gives the difference. Find a row of that amount in either IOU account that is not a copy (no "<partner> paid:" note) and not a transfer from a split or a settlement, and delete or match it |
| `... holds a settlement from <date> that ... has not matched in 14 days` | one of you has not imported the statement with the other side of a transfer, or the two amounts differ, by a fee say | import it, or correct one side's amount |
| `... holds a settlement ... has not imported yet` (note) | the same, inside the 14 days | nothing yet |
| `... split 2 shared purchases the rules left whole` | purchases categorised or tagged after their import, split as S or G would have | nothing |
| `... has no account named ..., which HOUSEHOLD_<X>_ACCOUNTS lists` | an account was renamed or closed, so the job looked for missing splits on the others only | correct `HOUSEHOLD_<X>_ACCOUNTS`, then `make household` |
| `Actual refused HOUSEHOLD_TOKEN` | the bot's session is gone: `actual-bot` was disabled or deleted in Actual, or `account.sqlite` came back from an older backup | section 3, step 3 |
| `no budget named "..." is open to the bot` | the budget was renamed, or its owner took the bot's access away | correct `HOUSEHOLD_<X>_BUDGET`, or grant access again (section 3, step 4) |
| `cannot open the budget "...": ... encrypted` | its owner turned on end-to-end encryption | set `HOUSEHOLD_<X>_E2E_PASSWORD`, or turn it off (section 3, Privacy) |
| `... has no open, on-budget account IOU ...` or `... has no category group Shared` | the account or group was renamed, closed or deleted | `make household`, which reports what is in its way |
| `another run has held ... household.lock` | a run by hand outlasted the five-minute wait, or one is stuck | `../tools/stack.sh . podman ps` for a `personal-household-run-*` container |
| `personal-actual is exited` (or `starting`, `unhealthy`) | Actual is down. The job never starts it | `make up` |
| `... shares changed during this run` (note) | someone edited the payer's budget mid-run | nothing: the next run copies it |

What Up's feed says when it fails, and what to do, is in section 11.

## 9. Upgrading in lockstep

The job runs Actual's own budget engine through `@actual-app/api`, which must
be the server's exact version: one release apart, it can refuse the server's
migrations. Three pins therefore move together: the server's image in
`stacks/budget.yaml`, the API in `tools/household/package.json` with its
`package-lock.json`, and the job's tag, `personal-household:<version>`, in
`stacks/budget.yaml`. `make check-tags` fails when they differ. To move them:

1. Read Actual's release notes for the new version.
2. In `tools/household`, `npm install --save-exact @actual-app/api@<version>`,
   which rewrites both files. On a machine without Node 26, run it in
   `node:26.13.1-alpine` with the directory mounted. Then `npm update`,
   which moves each package beneath the API only as far as the range
   declared for it allows, and read `git diff package-lock.json`: nothing
   else should move. The lock is kept once step 4 passes.
3. Set both tags in `stacks/budget.yaml`.
4. `cd tools/household && npm ci && npm test`, which starts a throwaway
   server at the new version and runs every step of this document against
   it (`tools/household/README.md`). Should a release run rules on a saved
   edit, its step "the edit runs no rule" fails: the job's own splits are
   then redundant, and harmless, as it leaves a split purchase alone.
5. On the VM: `make update`, `make household`, `make household-check`,
   `make mirror DRY_RUN=1`, then `make mirror`.

Going back a release is the same steps with the older version, and one more.
Each release may add a migration to the budgets' own databases, and an older
API refuses a copy a newer one has migrated: after 26.10.0, the 26.9.0 API
failed with `out-of-sync-migrations` on the job's copy and opened the same
budget from a fresh directory (run on 2026-10-10). So
`sudo systemctl stop personal-household.timer`, remove
`CONFIG_ROOT/household/budgets`, which no backup holds, and start the timer
again: the next run downloads both budgets by name. A browser keeps a copy
of its own, which may need the same, closed and opened again from the server
(not run). The server's own data, `CONFIG_ROOT/actual`, went back to 26.9.0
as it was.

The base image, `node:26.13.1-alpine`, is held at Node 26 in
`scripts/check-tags.sh`: the job is built and tested on it, an LTS line from
2026-10-28, in maintenance from 2027-10-20 and supported until 2029-04-30,
and the API at 26.11.0, and better-sqlite3 13 beneath it, need 22 or later.
It moved there from Node 24 on 2026-10-30, as it had from 22 to 24 on
2026-10-22: each time the image was built on the new line and step 4's tests
run from source and through that image (`tools/household/README.md`) first
(AGENTS.md section 8). The next even line becomes an LTS line a year after
Node 26 did. An odd line never is one.

## 10. Other ways to do it

Decided on 2026-10-09. Each of these can replace the mirror later without
losing anything: the budgets stay the household's either way.

| | One pooled budget | Personal budgets, no code | **Personal budgets and the mirror** (this) | Spliit beside Actual | SplitPro | Actual feeding IHateMoney |
|---|---|---|---|---|---|---|
| Double entry | none | each types their share of the other's purchases | **none** | every shared purchase twice | twice | none |
| One "owed" number | not needed: the money is pooled | yes, in each budget | **yes, in both budgets, checked to agree** | yes, in Spliit | yes | yes, in IHateMoney |
| Privacy of personal spending | none | good, but for Actual's owner | good, but the job and Actual's owner read both | good | good | good |
| Moving parts | Actual | Actual | Actual and this job | two more containers | two more, one a special Postgres | one more, and a job |
| Upgrade risk | low | low | the API must track the server | low | its 1 to 2 move needed a migration | IHateMoney's API is stable |
| The partner uses | Actual | Actual | Actual | Spliit's page, no account | SplitPro, with single sign-on | IHateMoney's dated page |
| Fits Australian banks | yes | yes | yes | yes | its bank import is Plaid, which has no Australian banks | yes |

- **No code.** `HOUSEHOLD_MIRROR=false` and `make reload` stop the timer. The
  model stays, and each of you enters your share of the other's purchases in
  your IOU account by hand, with its category. Rules S and G then split only
  what is categorised at its import. **Run Rules** splits the rest.
  `make settle` still says whether the two agree.
- **Spliit** (`ghcr.io/spliit-app/spliit`), a split-expense page with no
  accounts, which must sit behind the gateway's forward authentication: for a
  partner who will not use Actual. Rule S keeps your own budget right. The
  two "owed" numbers are then reconciled by hand.
- **SplitPro** signs in through Authentik and sends push notifications, but
  needs its own Postgres with pg_cron, and its bank import cannot reach an
  Australian bank.
- **IHateMoney** has the one documented API of the three, so a job could
  feed it from Actual, at the cost of a shared-password page.

## 11. Up's feed

For a partner who banks with Up, the job can read their transactions from
Up's own API instead of a statement they download, and import them into
their own budget before every mirror run. CommBank and ANZ offer a household
no such API. docs/plans/bank-feeds.md weighs open banking for them.

**Two containers, by what each holds.** `up-fetch` runs on
`personal_direct`, which reaches the internet and nothing at home, Actual
included. It holds each fed partner's Up token and nothing of Actual's, and
asks `api.up.com.au`, with GET requests alone, for the accounts that partner
names: their settled transactions from the last 30 days, once a day the last
90, never before the partner's cut-over date, and every hold, for the
balance check below. It writes one file per partner to
`CONFIG_ROOT/household/feeds/<A|B>`, mode 0600, and mounts nothing else.
Then the job, on `personal_apps`, with Actual's token and no Up token,
imports what the files hold into each partner's budget and deletes them.
`scripts/household.sh` runs the two in that order, for `make feeds`, and for
every mirror run while `HOUSEHOLD_UP=true`: the mirror then splits and copies
what the feed brought, in the same run.

**What lands in your budget.** A row per settled Up transaction, imported as
a statement's would be, so your own rules and rules S, G and T run on it:

| Field | From Up |
|---|---|
| Date | the day it was paid, where you live (`TZ`), not the day it settled |
| Amount | in Australian dollars, as Up charged it |
| Payee | Up's name for the merchant or person, as Up writes it |
| Import payee, which rule T reads | the merchant's own text, or that name, then a payment's message, where a settlement's reference is |
| Notes | your note in Up, a payment's message, a foreign purchase's amount in its currency, and Up's category as a tag such as `#up-groceries` (`HOUSEHOLD_UP_TAGS`) |
| Category | none: yours, or your rules', as for a statement |
| Cleared | yes |

- **Settled alone.** A hold often settles at another amount, fuel, a hotel
  or a foreign purchase, and Actual keeps a row's first amount at a later
  import. Split by then, the lines would no longer add up (P3). A purchase
  appears once Up settles it, usually within a day or two.
- **Each once.** A row whose Up ID the account holds is never imported
  again, even deleted: delete one and it stays deleted. Edit an imported row
  freely. The feed never writes to it again.
- **Typed first.** A purchase you typed by hand before Up settled it, at the
  same amount within a week, is taken as Up's: it gains Up's ID and is
  cleared, keeps what you typed, and is not doubled.
- **Transfers between your fed accounts**, Round Ups included, are one
  transfer each in Actual, both sides carrying Up's IDs.
- **Cashback** is a row of its own, paid in beside the purchase.
- **Split lines** in a fed account are given an import ID before each
  import, as the mirror gives those of shares, so that no new purchase
  vanishes into one (P5).
- **Settling up from Up**: type the agreed reference in the payment's
  message. Up keeps it there, and rule T finds it.
- An account you do not list is never read.

**Setting it up**, for each partner fed:

1. In the Up app, under Data sharing, make a personal access token. It moves
   no money. Besides reading, it can change a transaction's category and tags
   in Up, and Up's webhooks, which the feed, sending GET requests alone, never
   asks.
2. `.env`. `make validate` checks each value, and a partner is fed with all
   three of theirs or none.

| Variable | Example | What it is |
|---|---|---|
| `HOUSEHOLD_UP` | `true` | fetch and import before every mirror run. `make feeds` runs it whatever this says |
| `HOUSEHOLD_UP_TAGS` | `true` | Up's category as a tag in the notes. It chooses no category of yours |
| `HOUSEHOLD_A_UP_TOKEN` | `up:yeah:...` | A's token, from step 1 |
| `HOUSEHOLD_A_UP_ACCOUNTS` | `Spending=Up Everyday,Bills=Up Bills` | `Up name=Actual name`, comma-separated: each Up account by its name in the app, and the account in A's budget it feeds. Never an IOU account |
| `HOUSEHOLD_A_UP_SINCE` | `2026-11-01` | the cut-over: the day after the last Up statement A imported by hand. Nothing dated earlier is read or imported |
| `HOUSEHOLD_B_UP_...` | | the same three for B |

3. `make household`, which builds the image `up-fetch` runs too.
4. `make feeds DRY_RUN=1`: it fetches, then says for each account how many
   transactions it would add and how many it would match to rows already
   there, imports nothing and leaves the files for the next run. A transfer
   between two fed accounts counts as two additions here. The run itself
   matches the second side. Then `make feeds`.
5. `HOUSEHOLD_UP=true`. The timer's next mirror run fetches first. No
   `make reload` is needed.

A purchase dated before the cut-over that settled after your last statement
was downloaded is in neither: type it by hand. The balance check finds it.

**The balance check.** After each import, the job compares every fed account's
balance in Actual with Up's, less what Up holds, and notes each account where
they differ, never by how much. A transaction is then missing, deleted or from
before the cut-over and never typed in. Otherwise it is doubled, typed by hand
and not matched, or it is in Actual and not in Up. `make feeds` shows it at
once.

**When it fails.** Each partner is fetched and imported apart: one failing
leaves the other's to finish, and the mirror runs all the same on what earlier
fetches brought. A failure fails the run, which alerts as in section 8. While
the timer runs the feed, `make smoke` fails when a partner's last fetch is
more than six hours old or a file has waited a day.

| The run says | Meaning | What to do |
|---|---|---|
| `Up refused HOUSEHOLD_<X>_UP_TOKEN` | the token was revoked, or mistyped | step 1 again, and the new token in `.env` |
| `Up did not answer for ...; the next run tries again` (note) | Up was out of reach for one run | nothing |
| `Up has not answered for ... since ...` | out of reach for two hours or more | Up's own status, and the VM's internet |
| `...'s Up has no account named ...: its accounts are ...` | an account renamed in the Up app | correct `HOUSEHOLD_<X>_UP_ACCOUNTS` |
| `...'s Up has two accounts named ...` | two Up accounts share a name | rename one in the app |
| `the budget "..." has no open account ... for Up's ...` | the Actual account was renamed or closed. The files wait | correct the account or `.env` |
| `Up's answer differs from its published API at ...` | Up changed a field the feed reads. Nothing was written | the job needs changing: tools/household/src/up.js |
| `... is not a feed this job reads, at ...` | a file in `CONFIG_ROOT/household/feeds` is not one `up-fetch` wrote | delete it. The next fetch reads those days again |
| `... the balance in Actual differs from Up's without its holds` (note) | the balance check, above | find the transaction |
| `... no longer in HOUSEHOLD_<X>_UP_ACCOUNTS: left out` (note) | an account taken out of `.env` while its files waited | nothing |

**Revoking and stopping.** Revoke a token in the Up app at any time. The
next run then fails, naming it. Empty a partner's three values to stop
feeding them. What was imported stays.

**What it trusts.** `up-fetch` can read the fed partners' Up transactions,
and reach the internet with them, but holds no way into Actual and mounts the
feeds folder alone. The job, which holds Actual's token, reaches no
internet. `make validate` holds the two apart: the images, networks, mounts
and which secrets each is given. The tokens live in `.env`, mode 0600, with
the job's own. Neither container prints one, nor any amount or payee. Up
calls its API beta, for personal use: `up-fetch` checks every field it reads
against the published API, and fails naming the field, never its value, if
one changes. Tested end to end against a stand-in for Up's API and
actual-server 26.10.0 and 26.11.0 (`tools/household/README.md`). <!-- not a pin -->
