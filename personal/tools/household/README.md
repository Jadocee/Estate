# household

The household ledger's job: it converges both partners' Actual budgets on the
shared model, mirrors each partner's shares into the other's IOU account, and
says who owes whom. docs/06-household.md is the whole of it for the people
who use it; this file is for changing it.

On the VM it runs only through `scripts/household.sh`, as the Compose service
`household` in `stacks/budget.yaml`, image `personal-household:<version>`,
built from this directory.

```
Dockerfile          node:22.23.3-alpine, npm ci from the lock file, src/
package.json        @actual-app/api, pinned to the server's exact version
package-lock.json   every package beneath it, pinned
src/main.js         the command line: converge [--check], mirror [--dry-run], balance
src/config.js       the HOUSEHOLD_* values, every one checked before anything connects
src/actual.js       the connection, budgets opened by name, the awaited batch write
src/model.js        rules S, G and T, how they are recognised, how drift is put in words
src/converge.js     converge and its --check
src/ledger.js       an IOU account's shares and settlements, the mirror's reconcile, the zero-sum check
src/mirror.js       one mirror run, both ways
src/balance.js      who owes whom
src/lock.js         one run at a time
src/log.js          the only output: never an amount or a payee, but balance's answer
test/               the harness below
```

## Tests

The harness starts a throwaway `actual-server` at the version
`package.json` pins (`docker.io/actualbudget/actual-server:<version>`),
signs in by password, makes two budgets through the API and runs the job's
command line against them, step by step: converge (creating, idempotent,
`--check` naming drift, a stray split rule, a settlement rule changed past
recognising), the rules on import, the mirror (dry run, adding, a rerun, a
category name in two groups, an edit, a deletion, copies changed by hand,
drift it did not make, settlements pending, stale and dated apart by the two
banks, the cut-over date, an encrypted budget's new sync ID) and the balance,
with the lock tested in-process. It needs Node 22 and Docker, and removes its
container when done:

```bash
cd tools/household && npm ci && npm test
```

`HOUSEHOLD_TEST_IMAGE=personal-household:<version> npm test` runs each step
in the built image instead, read-only, with every capability dropped, as
Compose runs it. `HOUSEHOLD_TEST_SERVER_IMAGE` overrides the server's image,
and `HOUSEHOLD_TEST_PREFIX` the test container's name.
