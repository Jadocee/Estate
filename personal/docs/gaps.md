# 7. Known gaps

The gaps still open on the personal VM. Each keeps its number, so a
reference such as "section 7, item 17" reads here. A gap that closes is
removed, and its fix is described where it now lives. A new gap takes the
next number, 49.

### 3. No sign-in here has run through Authentik itself

A stand-in serving Authentik's paths over TLS under a test CA, its clients
bound to `personal` as the gateway's blueprint binds them, signed both
partners in to Actual, Ghostfolio, Wallos and linkding, each app making its
code exchange from its own fixed address, and refused an account outside
`personal`. The gateway's blueprint has since been applied to the pinned
Authentik from empty and as an upgrade. Its `Personal email` and
`Wallos household account` mappings ran for both partners and an account
outside `personal`, and its `openGym household` for a member and an account
outside it (the gateway's docs/records.md). Nametag's and openGym's sign-ins
have run against neither. Not run: a sign-in through Authentik itself into
any app here, with Traefik's forward authentication and wildcard certificate
in front. Every sign-in was driven over HTTP by a script, never clicked in a
browser.

### 5. The household job's image has not been built on the VM

Build containers here reach npm's registry only through the test
environment's proxy, so each build here used a copy of the Dockerfile
differing only in its `npm ci` line, which read an npm cache filled from the
lock, `--offline`, with no network (docs/records.md). On the VM the build's
steps leave through pasta as the account's own sockets, which table inet
personal's output chain holds to `DNS_SERVERS`, the Pi's 443 and the
internet, and then through Proxmox's grant of the internet. That path was
read from the template and walked by `validate.sh`, not run on a VM. `make
setup` on the VM is the proof (item 41).

### 6. Wallos's and openGym's nginx have not run with IPv6

The test kernels had no IPv6. Wallos's start script binds nginx to IPv4
itself when the kernel has none (`startup.sh`), and openGym's leaves its
nginx on IPv4 alone (`web/30-listen-on-ipv6.sh`), both of which ran here.
The VM's case with IPv6 on, Wallos's nginx on `[::]:80` for both families
and openGym's on `[::]:8080` beside its IPv4 listen, has not run here.

### 7. No calendar timer has fired at its time

A Debian 13 test host under systemd 257 as PID 1 ran the whole install,
`make smoke` included (item 41). The health timer fired there on its own,
five minutes after start, and a failed drill reached `alert.sh` through
`OnFailure=`, which alerted a stand-in for `ALERT_URL` with the unit and its
result (docs/records.md). No calendar timer was left to fire at its time.

### 8. `nftables.service` has not loaded the firewall at a boot

The whole install changed a Debian 13 test host itself: its account,
Podman's settings, the firewall (applied and kept) and the units (item 41).
`nftables.service` has not loaded the file at a boot. Proxmox's firewall is
item 12.

### 11. The copy off the VM has not run against B2

The push ran against an S3 gateway with versioning on, with rclone and age
as Debian 13 ships them (docs/records.md). Under a key holding the scope
docs/05-operations.md gives, the push and a night with nothing new passed,
the probe's delete was refused, the read-back passed and the copy decrypted
to its archive. A key that could delete failed the unit. B2's behaviour,
`--b2-hard-delete` among it, is the gateway's, ported and read here. AWS
itself was not reached.

### 12. Proxmox's firewall was walked, not loaded

`validate.sh` walks the file over 3,869 flows with the example values, and
`proxmox_firewall` prints byte for byte what the media VM's does, whose
output Proxmox's own compiler parsed and compiled (media/docs/records.md).
No Proxmox host was in reach.

### 28. The rebuild after a lost disk has not run end to end

docs/01-proxmox.md, section 4, orders steps that were each run on their own:
setup's steps one by one, a restore over a fresh tree and the push's fetch
and decryption. With `BACKUP_OFFBOX_REMOTE` set, root's rclone remote is
gone with the disk, and the steps there configure it again. The smoke test
fails the copy off the VM until the first push.

### 37. Why one run of the household harness was cancelled whole is not known

One run of six drained its event loop about a second into `before()`, inside
`startServer()`'s wait for `/health`, with a request that never settled. The
runs that followed, and some thousands of health requests made as that wait
makes them, never did it again. The harness now aborts each request of that
wait after ten seconds and removes its server whatever happens
(docs/decisions.md). A request deaf to its abort still cancels the suite,
the server removed. A shutdown that never settles leaves the test process
running on the API's own handles until it is killed, and the server is
removed after a minute.

### 38. Up's feed has not run against Up

Its stand-in serves what Up's published API and tim-smart's sync describe.
Round-ups are transactions of their own, named "Round Up", each a transfer
to the saver. Cashback sits inside the purchase it paid back, and a
payment's reference in its `message`. Where the app makes a token, under
Data sharing, is from search results. The first real month settles each,
with a week of dry runs beside the statements imported by hand
(docs/06-household.md, section 11, steps 4 and 5). Meanwhile the balance
check notes any account where the stand-in was wrong.

### 39. openGym has not run behind the gateway

Both images ran under `stacks/gym.yaml` itself: nginx-unprivileged and the
server as `PUID` on read-only roots, the server on an internal network with
no way out, a passkey made and signed in with in Chromium and a profile's
data carried across an upgrade (docs/records.md). Until 2026-12-04 it signed
in by passkey alone. Its sign-in through Authentik since was written from
its 1.4.6 code (`api/oidc`, `api/server.js`), and both `validate.sh`, this
one and the gateway's, compare its settings with the client, but it has not
run. `make smoke`'s checks of its passkeys ran against canned answers, and
those of its sign-in through Authentik have not run. Not run:

- a sign-in through Authentik, its code exchange from the server's fixed
  address on `personal_ingress`, and the refusal of an account outside
  `personal`
- an administrator's passkey ceremony behind the gateway, on `gym.${DOMAIN}`
  with Authentik in front, and `OPENGYM_ADMIN_UIDS` linking a profile made
  before the sign-in through Authentik
- `recover.js` inside the container
- the backup and restore of `CONFIG_ROOT/opengym`
- the two containers' memory

### 41. The stack has not run on the VM

On 2026-11-28 the whole install ran in a Debian 13 test host under systemd
257, rootless as on the VM, `setup.sh` step by step on the VM's addressing
with the Pi on its LAN (docs/records.md):

- every service then in the stack healthy on its unit in the account's
  session
- the namespace's table letting Ghostfolio's database answer
  `personal_folio` and refusing it every other network
- each published port the account's own relay
- a backup and its drill
- `make smoke`, 35 checks passing

Inbox Zero and Nametag, added since, ran in this container under Docker, not
on the account's units. Not run there:

- the household job's image built by the account, whose `npm ci` wants the
  internet
- the single sign-on and egress checks, which want the gateway and the
  internet
- each partner's first sign-in, which makes their accounts, and
  `personal-wealth.timer` moving each first Ghostfolio account to `CURRENCY`
  after it

`make setup` then `make smoke` on the VM is the proof.

### 42. 2Up has not run against Up

The joint feed reads 2Up with one partner's token and tells each partner's
contribution by the account it came from, as that 2Up transaction's
`transferAccount`. Up's published API marks 2Up `ownershipType` `JOINT` and
lists it for both customers. Whether it names the other partner's own
account there, read with one partner's token, is the stand-in's assumption
(`tools/household/test/setup.test.mjs`), not read from Up. Should Up leave
it out, that partner's contributions arrive uncategorised under Up's
description, the balance check still agreeing, and the fix is to tell them
by the `performingCustomer` Up names instead. The first real month settles
it (docs/06-household.md, section 12).

### 43. The job's own account is made in a database Actual has open

The identity step writes `account.sqlite` while Actual runs, as the stack's
account, through SQLite's own locking, and Actual reads sessions and access
from the database at every request (`validate-user.ts`, `user-service.ts`).
That ran here against actual-server, by the household tests and by
`household.sh identity` as root against a database the stack's account
owned. It has not run on the VM's own Podman, whose `make household` is the
proof.

### 44. Upstream has numbered no Inbox Zero image since 2.30.0

Its registry holds `latest` and a tag per commit after 2026-05-18, and
`latest` of 2026-12-01 carries 334 migrations to 2.30.0's 213. The estate
pins releases, so the pin stays at 2.30.0, and `make check-tags` calls it
current while nothing numbered is newer. A numbered release closes it: move
the Dockerfile's upstream stage and the stack's tag together, then `make
build`, whose checks and tests read the new release (docs/decisions.md).

### 45. Inbox Zero has not run against Google

Its image, its 213 migrations, the bridge with the real Upstash client and
the scheduled calls ran here against Valkey, Postgres and a stand-in for
Google's token endpoint and Pub/Sub, under a test CA, as did the relay's
signed assertion, pull, delivery and acknowledgement (docs/records.md). Not
run: a Google sign-in, the list of allowed addresses refusing another, a
mailbox's watch with Gmail, a real notification and a mail read by a model.
The first mailbox linked on the VM is the proof, and `make smoke` then fails
a lapsed watch or a relay whose pulls Google stops answering.

### 46. Inbox Zero writes its webhook's verification token to its log

The token rides in the webhook's URL, as Pub/Sub's push would send it, and
Inbox Zero logs that URL with each notification (`app/api/google/webhook`),
so the journal holds it. It lets its holder post a notification, which makes
Inbox Zero read the mailbox again and nothing more, on `personal_inbox`
alone, as the gateway refuses the path. The journal is root's and `adm`'s. A
token passed another way needs a change upstream.

### 48. Monica's export has not run against Monica

`scripts/people-export.sh` was written from Monica 4.1.2's own export of a
contact (`ContactsController::vCard`, `ExportVCard`), and `bash -n` and
`shellcheck` passed. Not run: the export of every contact on the VM, its
files' sizes against the 2 MB Nametag's import takes at once, and the import
itself. Monica's data stays in `CONFIG_ROOT` until it is removed by hand, so
an export that fails can run again with Monica back at the commit before its
retirement (docs/02-install.md, section 8). The count Nametag shows after
the import, against Monica's, is the proof.
