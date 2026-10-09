# The household ledger

Each partner keeps a budget of their own in Actual, private from the other,
and the two of you still need one answer to "who owes whom". The ledger gives
it inside each budget: an account that holds what the other owes, fed by
three rules from every shared purchase and every settlement, and a job that
copies each partner's shares into the other's account so that neither types
the other's purchases. The job is `tools/household`, run by
`scripts/household.sh`:

```bash
make household          # build the job, then give both budgets the model
make household-check    # report where either budget differs from it
make mirror             # copy each partner's shares across once, now
make mirror DRY_RUN=1   # say what that would change, change nothing
make settle             # who owes whom, from both budgets
```

With `HOUSEHOLD_MIRROR=true`, `personal-household.timer` runs the mirror
every 15 minutes and reports a failure to `ALERT_URL`.

## 1. The model

In each partner's budget, `make household` creates and then keeps:

- **An account `IOU <partner>`, on budget.** Its balance is what the partner
  owes you: positive, they owe you; negative, you owe them. The two accounts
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
into a transfer to itself; the `#theirs` test keeps S and G from both firing
on one purchase, which corrupts its lines.

**The mirror.** Rule S or G leaves, in your `IOU <partner>` account, the far
end of the split's transfer: a share. The job copies each share into the
partner's IOU account, negated, as a row of its own: dated the same, in their
`Shared` category of the same name, or any of that name if `Shared` has none,
with the merchant as payee and a note
"<you> paid: <merchant> - <your notes>". Actual lets two groups hold a
category of one name, so a `Groceries` of your own beside `Shared`'s does
not take the copies. Each copy's import ID is
`mirror:<your budget's sync ID>:<the share's ID>`, and the job writes, changes
and deletes only rows whose import ID starts with `mirror:`, in the IOU
account, dated on or after `HOUSEHOLD_SINCE`. A settlement is never copied:
each of you imports your own side of the bank transfer, and rule T moves both
IOU accounts. Nor is a copy, which is no transfer, so nothing is ever copied
back.

The job also gives the lines of each shared purchase's split an import ID,
`<the purchase's import ID>#1` and `#2`, or its own ID for a purchase typed
in rather than imported: Actual otherwise matches a later
import of the same amount into a split's line and the new transaction
vanishes (pitfall P5, section 7). That is the one thing it writes into the
budget the share came from.

## 2. A worked example

Alice is A and Bob is B, with `HOUSEHOLD_SPLIT=60`; Alice's settlement text is
`BOB SMITH` and Bob's `ALICE SMITH`, as each bank prints the other's name.
Amounts in Australian dollars.

| What happens | Alice's budget | Bob's budget | Alice's `IOU Bob` | Bob's `IOU Alice` |
|---|---|---|---|---|
| Alice's card pays Coles 150.00, categorised Groceries | rule S: Groceries 90.00, a transfer of 60.00 into `IOU Bob` | the mirror adds -60.00, Groceries | 60.00 | -60.00 |
| Bob pays Sushi Train 85.00, Dining out | the mirror adds -51.00, Dining out | rule S: Dining out 34.00, 51.00 into `IOU Alice` | 9.00 | -9.00 |
| Alice pays Bob's phone bill, 45.00, Utilities, notes "Bob's phone #theirs" | rule G: Utilities 0.00, 45.00 into `IOU Bob` | the mirror adds -45.00, Utilities | 54.00 | -54.00 |
| Bob transfers 54.00 to Alice | her bank's +54.00, "OSKO FROM BOB SMITH", becomes a transfer from `IOU Bob` (rule T) | his bank's -54.00, "TO ALICE SMITH", becomes a transfer to `IOU Alice` (rule T) | 0.00 | 0.00 |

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
actual-server 26.9.0, gave these balances, these lines and these totals, and
`tools/household/test` runs the same purchases and a settlement at every
upgrade.

## 3. Setting it up

Before this, the stack runs and Actual has its owner: the first account to
sign in (docs/02-install.md).

1. **Authentik, on the gateway.** Invite each partner with the gateway's
   `make invite FOR=<name>`, as anyone else, which gives the account
   `jellyfin-users` alone, then add both to the group `personal` by hand, as
   docs/02-install.md, section 2, describes: an invitation never grants
   `personal`. Then make one for the job by hand: username `actual-bot`, in
   `personal`, with a password and the second factor every sign-in needs,
   enrolled in your own authenticator. It signs in once, below; its email
   does not matter.
2. **Actual, each partner.** Sign in at `https://budget.${DOMAIN}`; Actual
   makes your account at that first sign-in (`ACTUAL_USER_CREATION_MODE=login`
   in `stacks/budget.yaml`), an ordinary one unless you are its owner. Create
   your budget, and the accounts your money is in. The budget's name and the
   names of the accounts shared purchases are paid from go in `.env` below,
   exactly as Actual shows them.
3. **The job's session.** In a private browser window, sign in at
   `https://budget.${DOMAIN}` as `actual-bot`, through Authentik, and close the
   window once Actual shows its budget list. Its session never expires
   (`ACTUAL_TOKEN_EXPIRATION=never`). On the VM, from the repository, print
   its token:

   ```bash
   sudo python3 - "$(sed -n 's/^CONFIG_ROOT=//p' .env)" <<'PY'
   import sqlite3, sys
   db = sqlite3.connect(f"file:{sys.argv[1]}/actual/server-files/account.sqlite?mode=ro", uri=True)
   for (token,) in db.execute("SELECT s.token FROM sessions s JOIN users u"
                              " ON u.id = s.user_id WHERE u.user_name = 'actual-bot'"):
       print(token)
   PY
   ```

   and put it in `.env` as `HOUSEHOLD_TOKEN`. In a stand-in house, with
   `actual-bot` signed in through a stand-in for Authentik, it printed the
   token the browser held (AGENTS.md section 8). Each sign-in makes a
   session of its own, and any of them works. It must be `actual-bot`'s, an
   ordinary user's: the owner's, an administrator's, would let the job open
   every budget on the server, and `make smoke` fails it. To take the job's
   access away, disable `actual-bot` in Actual's **User Directory**:
   Actual deletes a disabled user's sessions (`account-db` in 26.9.0, read,
   not run). Disabling it in Authentik alone does not, as Actual checks a
   token against its own sessions only; that is also why the job reaches
   Actual straight over `personal_apps`, with neither Traefik nor Authentik
   in the way.
4. **Access to both budgets.** Each partner opens their budget, chooses
   **User Access Management** from the menu at the top right, and adds
   `actual-bot`. The job then reads and writes both; it has no other access.
5. **`.env`.** A and B are only names for the two sides: A is whoever
   `HOUSEHOLD_SPLIT` measures.

| Variable | Example | What it is |
|---|---|---|
| `HOUSEHOLD_TOKEN` | the token from step 3 | the job's session |
| `HOUSEHOLD_SPLIT` | `60` | A's whole percentage of a shared purchase, 1 to 99 |
| `HOUSEHOLD_A_NAME` | `Alice` | A's name in notes, and in B's account `IOU Alice` |
| `HOUSEHOLD_A_BUDGET` | `Alice personal` | A's budget, by name: found by name at every run, as its sync ID changes when its owner encrypts it or resets its sync |
| `HOUSEHOLD_A_ACCOUNTS` | `Everyday,Credit card` | A's real accounts that shared purchases are paid from, comma-separated |
| `HOUSEHOLD_A_SETTLE_MATCH` | `BOB SMITH` | text in A's bank's description of a transfer to or from B, in any case: B's name as A's bank prints it, or an agreed reference such as `IOU SETTLE` |
| `HOUSEHOLD_B_...` | | the same four for B |
| `HOUSEHOLD_SINCE` | `2026-10-01` | the day the mirror starts: nothing dated earlier is copied, changed or deleted |
| `HOUSEHOLD_MIRROR` | `true` | installs `personal-household.timer` |

6. **The model.** `make household` builds the job's image from
   `tools/household` and gives both budgets the IOU account, the `Shared`
   group and the three rules; run it again whenever you change one of the
   values above or the categories list. `make household-check` says whether
   both budgets still hold the model, and changes nothing; with
   `HOUSEHOLD_MIRROR=true`, `make smoke` runs it daily and fails on what it
   reports. A rule the job made and someone changed is put back, keeping its
   ID, as long as it is still recognisably S, G or T. A rule that makes whole
   transactions transfers with `IOU <partner>` and is not T as the model has
   it - T with a condition deleted, its stage moved or an action added - is
   named by its ID instead: beside a T, as a note, and with none, as a
   failure, the job making no second T beside it, since the two would both
   take every settlement. Delete it in Actual if it was T, then
   `make household`.
7. **The cut-over.** Set `HOUSEHOLD_SINCE` to the day you start. The check
   adds both IOU accounts whole, so anything already in them must agree
   between the two: accounts `make household` made start at 0. Then
   `make mirror DRY_RUN=1`, `make mirror` and `make settle`.
8. **The timer.** `HOUSEHOLD_MIRROR=true`, then `make reload`, whose
   `schedule` step installs `personal-household.timer`; `false` and
   `make reload` remove it, and `make mirror` still runs the job by hand.

The job keeps its copy of each budget in `CONFIG_ROOT/household/budgets`, so
a run downloads only what changed; backups leave it out, and deleting it
costs one full download. `CONFIG_ROOT/household/household.lock` keeps two
runs from working at once: a second waits up to five minutes for the first,
and a lock its holder stopped refreshing two minutes ago, a run killed
outright, is taken over.

**Privacy.** The job downloads both budgets whole, so it can read all of
both; so can Actual's owner, an administrator, who can open every budget on
the server (`ACTUAL_USER_CREATION_MODE=login` makes everyone else an
ordinary user). End-to-end encryption would keep a budget from both, but the
job then needs its password in `.env`
(`HOUSEHOLD_A_E2E_PASSWORD`, `HOUSEHOLD_B_E2E_PASSWORD`), which on this VM is
most of what the encryption protects against; the default is no encryption
on the two budgets, with the disk and the encrypted backups doing that work.
Turning encryption on changes the budget's sync ID: the job finds it by name
and moves its copies' import IDs over at the next run, tested.

## 4. Habits

- **Put shared purchases in a `Shared` category.** Actual's own payee rules
  then repeat it for a merchant once three of its last five purchases are
  in that category, but see P11.
- **Tag a purchase wholly the other's `#theirs`**, in lower case: their
  present, their bill. The whole amount goes to the IOU account and the
  category stays on a 0.00 line.
- **Never type the other's share yourself.** The mirror has copied it; typed
  as well, it counts twice, and the next run fails (section 8). The rows in
  your IOU account whose notes start "<partner> paid:" are the mirror's:
  change the purchase in the payer's budget, not the copy. A copy changed by
  hand is put back at the next run, and one deleted comes back. A copy whose
  category your budget lacks arrives uncategorised; the category you give it
  then stays.
- **Edit a split in Actual's interface**, never by script (P4). If you change
  a purchase's amount after the split appeared, fix both lines, with
  **Distribute**, or delete it and enter it again (P3).
- **Import OFX or QFX where the bank offers it** rather than CSV: each
  transaction carries the bank's own ID, which is what keeps a later import
  from merging into an existing line (P5).
- The mirror adds the merchants it copies to the other budget's payees.

## 5. Settling up

Settle any time, any amount, by bank transfer, with the name or reference
`HOUSEHOLD_<X>_SETTLE_MATCH` looks for. Each of you imports your own
statement, and rule T turns each side into a transfer with the IOU account,
so both move together with no copying. Until the second statement is
imported, the mirror notes the settlement as pending; a settlement one
budget holds and the other has not matched, at the opposite amount within a
week either side, for 14 days fails the run, and `make settle` names it.
The job reads settlements from the last 28 days, so the other side of one
it judges, which the other bank may date a week earlier, is always in view;
one still unmatched past 21 days is no longer named, and fails instead as
the difference between the two accounts (section 8).

Settled in cash, or by calling it even: enter it in both budgets as a
transfer between the IOU account and Cash, or any account, on the same day.
The two sides match as a bank transfer's would.

## 6. Seeing the balance

- The IOU account's balance in Actual's sidebar, in each budget.
- `make settle`, which reads both and says whether they agree.
- Actual's Net Worth report filtered to the IOU account for the balance over
  time (read in the 26.9.0 source, not clicked), or a custom report, type
  Net, split by category, for what the other paid for you by category.

## 7. Pitfalls

Found by running each against actual-server 26.9.0 and the API at the same
version, unless marked read.

| | Pitfall | What happens | What to do |
|---|---|---|---|
| P1 | Two split rules match one purchase | its lines come out wrong: with a 50/50 rule and a `#split70` rule both matching -100.00, the lines were 0.00 and -30.00, both into the IOU account, and no longer added up to the purchase | keep rules S and G the only split rules. `make household` fails on any other rule that splits into a transfer, and creates neither S nor G beside one |
| P2 | `transfer is false` as a condition | never matches a new or imported transaction, whose transfer is unset until it is saved, so the rule never fires | rule S tests the account instead |
| P3 | A split re-applied, or the amount changed after the split appeared | in the interface, the lines go wrong: -100.00 corrected to -120.00 left -10.00 and -60.00. *Apply actions* on a split transaction adds a 0.00 line and a 0.00 transfer | fix the lines with **Distribute**, or delete and re-enter; leave split transactions out of *Apply actions* |
| P4 | A split's lines edited through the API's `updateTransaction` or `deleteTransaction` | the transfer to the IOU account is lost and the wrong line edited: they do not wait for their own work (actualbudget/actual#9104, open) | edit in the interface. The job writes only through the awaited batch the interface uses |
| P5 | A later import of the same amount as a split's line | merged into that line and gone: Actual matches an import to a row of the same account and amount, a week either side, with no import ID, which a split's lines never have (actualbudget/actual#4805, open) | the mirror stamps the lines of every shared purchase. Import OFX or QFX, and for CSV, untick **Merge** in the import preview for a matched row that is not the same transaction |
| P11 | Category learning | once three of a merchant's last five purchases are in one category, Actual makes a rule that puts every purchase there in that category, the personal ones too, and they are then split (read in the 26.9.0 source, not run) | disable learning for a merchant you shop at both ways (**Payees**, the merchant, *Disable learning*), and fix a wrong split's lines |
| P12 | Tags in another case | rules match tags in any case, Actual's Tags page lists them apart | write `#theirs` in lower case |
| P14 | Actual's owner sees every budget | an administrator can open any budget on the server (read in the 26.9.0 source) | section 3, Privacy |

## 8. When the mirror alerts

`personal-alert@.service` reports that `personal-household.service` failed,
never why (scripts/alert.sh). It holds a first failure, which is most often
Actual being recreated under the job by `make update`, reports the second in
a row, and then reminds hourly until a run succeeds. The reason is in the
journal, and in what the job prints when run by hand:

```bash
journalctl -u personal-household -n 30 --no-pager
make mirror DRY_RUN=1
make settle
```

| The job says | Meaning | What to do |
|---|---|---|
| `IOU Bob and IOU Alice disagree by more than any pending settlement explains` | a row in one IOU account the other lacks: a share typed by hand, a row dated before `HOUSEHOLD_SINCE`, an account's starting balance, a transfer to the IOU account that was not a split or a settlement, or a settlement the other side never matched, now more than 21 days old | `make settle` gives the difference. Find a row of that amount in either IOU account that is not a copy (no "<partner> paid:" note) and not a transfer from a split or a settlement, and delete or match it |
| `... holds a settlement from <date> that ... has not matched in 14 days` | one of you has not imported the statement with the other side of a transfer, or the two amounts differ, by a fee say | import it; or correct one side's amount |
| `... holds a settlement ... has not imported yet` (note) | the same, inside the 14 days | nothing yet |
| `Actual refused HOUSEHOLD_TOKEN` | the bot's session is gone: `actual-bot` was disabled or deleted in Actual, or `account.sqlite` came back from an older backup | section 3, step 3 |
| `no budget named "..." is open to the bot` | the budget was renamed, or its owner took the bot's access away | correct `HOUSEHOLD_<X>_BUDGET`, or grant access again (section 3, step 4) |
| `cannot open the budget "...": ... encrypted` | its owner turned on end-to-end encryption | set `HOUSEHOLD_<X>_E2E_PASSWORD`, or turn it off (section 3, Privacy) |
| `... has no on-budget account IOU ...` | the account was renamed, closed or deleted | `make household`, which reports what is in its way |
| `another run has held ... household.lock` | a run by hand outlasted the five-minute wait, or one is stuck | `docker ps` for a `personal-household-run-*` container |
| `personal-actual is exited` (or `starting`, `unhealthy`) | Actual is down; the job never starts it | `make up` |
| `... shares changed during this run` (note) | someone edited the payer's budget mid-run | nothing: the next run copies it |

## 9. Upgrading in lockstep

The job runs Actual's own budget engine through `@actual-app/api`, which must
be the server's exact version: one release apart, it can refuse the server's
migrations. Three pins therefore move together: the server's image in
`stacks/budget.yaml`, the API in `tools/household/package.json` with its
`package-lock.json`, and the job's tag, `personal-household:<version>`, in
`stacks/budget.yaml`. `make check-tags` fails when they differ. To move them:

1. Read Actual's release notes for the new version.
2. In `tools/household`, `npm install --save-exact @actual-app/api@<version>`,
   which rewrites both files; on a machine without Node 22, run it in
   `node:22.23.3-alpine` with the directory mounted.
3. Set both tags in `stacks/budget.yaml`.
4. `cd tools/household && npm ci && npm test`, which starts a throwaway
   server at the new version and runs every step of this document against
   it (`tools/household/README.md`).
5. On the VM: `make update`, `make household`, `make household-check`,
   `make mirror DRY_RUN=1`, then `make mirror`.

The base image, `node:22.23.3-alpine`, is held at Node 22 in
`scripts/check-tags.sh`: 26.10.0 needs 22 or later, and the job is tested on
22.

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

- **No code.** `HOUSEHOLD_MIRROR=false` and `make reload` stop the timer; the
  model stays, and each of you enters your share of the other's purchases in
  your IOU account by hand, with its category. `make settle` still says
  whether the two agree.
- **Spliit** (`ghcr.io/spliit-app/spliit`), a split-expense page with no
  accounts, which must sit behind the gateway's forward authentication: for a
  partner who will not use Actual. Rule S keeps your own budget right; the
  two "owed" numbers are then reconciled by hand.
- **SplitPro** signs in through Authentik and sends push notifications, but
  needs its own Postgres with pg_cron, and its bank import cannot reach an
  Australian bank.
- **IHateMoney** has the one documented API of the three, so a job could
  feed it from Actual, at the cost of a shared-password page.
