# Services

## Every service

| Service | Container | Port | Egress | Runs as | Keeps, under CONFIG_ROOT |
|---|---|---|---|---|---|
| Actual Budget | `personal-actual` | 5006 | Authentik on the Pi's 443, from `172.29.2.10`, and nothing else | `PUID:PGID` | `actual/` |
| Ghostfolio | `personal-ghostfolio` | 3333 | internet only, and Authentik on the Pi's 443 from `172.29.1.13` | `PUID:PGID` | none |
| Ghostfolio's Postgres | `personal-ghostfolio-db` | none | none, `personal_folio` only | `PUID:PGID` | `ghostfolio-db/` |
| Ghostfolio's Valkey | `personal-ghostfolio-cache` | none | none, `personal_folio` only | `PUID:PGID` | nothing: it keeps no file |
| Wallos | `personal-wallos` | 8282, its nginx's 80 | internet only, and Authentik on the Pi's 443 from `172.29.1.12` | root at start. PHP as `PUID:PGID` | `wallos/db/`, `wallos/logos/` |
| linkding | `personal-linkding` | 9090 | internet only, and Authentik on the Pi's 443 from `172.29.1.11` | root at start. Its servers as 33 | `linkding/` |
| Monica | `personal-monica` | 8181, its Apache's 80 | its mail alone, from `172.29.2.14`: 465 and 587 on the internet, and DNS | 33:33 | `monica/` |
| Monica's scheduler | `personal-monica-scheduler` | none | its mail alone, from `172.29.2.15`, as Monica's | 33:33 | `monica/`, shared with Monica |
| Monica's MariaDB | `personal-monica-db` | none | none, `personal_people` only | `PUID:PGID` | `monica-db/` |
| openGym | `personal-opengym` | 8383, its nginx's 8080 | none: `personal_ingress`, and its server on `personal_gym` | `PUID:PGID` | nothing: it keeps no file |
| openGym's server | `personal-opengym-api` | none | none, `personal_gym` only | `PUID:PGID` | `opengym/` |
| Inbox Zero | `personal-inbox-zero` | 8484, its server's 3000 | internet only: Gmail's API, Google's sign-in and the model's provider. Its database and the bridge on `personal_inbox` | `PUID:PGID` | nothing: its database holds it all |
| Inbox Zero's Postgres | `personal-inbox-zero-db` | none | none, `personal_inbox` only | `PUID:PGID` | `inbox-zero-db/` |
| Inbox Zero's Valkey | `personal-inbox-zero-cache` | none | none, `personal_inbox` only | `PUID:PGID` | nothing: it keeps no file |
| Inbox Zero's bridge to its Valkey | `personal-inbox-zero-kv` | none | none, `personal_inbox` only | `PUID:PGID` | nothing |
| Inbox Zero's relay | `personal-inbox-zero-relay` | none | internet only: Google's token endpoint and Pub/Sub. Inbox Zero on `personal_inbox` | `PUID:PGID` | nothing |
| Nametag | `personal-nametag` | 8585, its server's 3000 | its mail and Authentik alone, from `172.29.2.16`: 465 and 587 on the internet, DNS, and the Pi's 443. Its Postgres on `personal_circle` | `PUID:PGID` | `nametag/photos/` |
| Nametag's Postgres | `personal-nametag-db` | none | none, `personal_circle` only | `PUID:PGID` | `nametag-db/` |
| The household job | `personal-household-run-<id>`, while it runs | none | none: Actual alone, on `personal_apps` | `PUID:PGID` | `household/` |
| Up's fetch | `personal-up-fetch-run-<id>`, while it runs | none | internet only: `api.up.com.au` | `PUID:PGID` | `household/feeds/` |

Every port is published on `VM_PERSONAL_HOST`, which the firewall opens to
the Pi alone. Wallos's and Monica's servers listen on 80 inside their
containers, published as 8282 and 8181. "Internet only" means
`personal_direct`: anything public, DNS to `DNS_SERVERS`, the Pi's 443 from
the three fixed addresses, and no other address at home. "None" means
`personal_ingress`, where nothing leaves but from the fixed addresses named,
or an internal network, from which nothing leaves at all. `PUID:PGID` is the
stack's account, `personal`, 2000:2000 by default. 33 is the images'
www-data. AGENTS.md section 5 says why each runs as it does. No service here
leaves as the account's own sockets outside the declared networks: those
carry a container run by hand, for troubleshooting, and the household job's
build, through pasta, and the VM's output chain holds them to `DNS_SERVERS`
on 53, the Pi's 443 and the internet, and nothing else at home.

## Reaching one service from another

No app reaches another app: each reaches its own database or cache by name
on an internal network of its own, and Authentik through the Pi.

| From | To | Address |
|---|---|---|
| Ghostfolio | its Postgres | `ghostfolio-db:5432`, in `DATABASE_URL`, with `GHOSTFOLIO_DB_PASSWORD` |
| Ghostfolio | its Valkey | `ghostfolio-cache:6379`, with `GHOSTFOLIO_REDIS_PASSWORD` |
| Monica, its scheduler | MariaDB | `monica-db:3306`, with `MONICA_DB_PASSWORD` |
| openGym | its server | `http://opengym-api:3000`, everything under `/api/`, on `personal_gym` |
| Inbox Zero | its Postgres | `inbox-zero-db:5432`, in `DATABASE_URL`, with `INBOX_ZERO_DB_PASSWORD` |
| Inbox Zero | its bridge, then Valkey | `http://inbox-zero-kv:8079` with `INBOX_ZERO_KV_TOKEN`, which asks `inbox-zero-cache:6379` with `INBOX_ZERO_CACHE_PASSWORD` |
| Inbox Zero | itself, for the work it queues | `http://127.0.0.1:3000`, with `INBOX_ZERO_INTERNAL_API_KEY` |
| Inbox Zero's relay | Google | `https://oauth2.googleapis.com/token`, with an assertion its key signs, then `https://pubsub.googleapis.com/v1/<subscription>:pull` and `:acknowledge` |
| Inbox Zero's relay | Inbox Zero | `http://inbox-zero:3000/api/google/webhook?token=<INBOX_ZERO_PUBSUB_TOKEN>`, and the scheduled routes with `INBOX_ZERO_CRON_SECRET` |
| Nametag | its Postgres | `nametag-db:5432`, in `DATABASE_URL`, with `NAMETAG_DB_PASSWORD` |
| Nametag | itself, for its two daily calls | `http://127.0.0.1:3000/api/cron/send-reminders` and `/purge-deleted`, with `NAMETAG_CRON_SECRET`, asked inside its container by `personal-circle.timer` |
| The household job | Actual | `http://actual:5006`, with `HOUSEHOLD_TOKEN`: neither Traefik nor Authentik is in the way |
| Up's fetch | Up's API | `https://api.up.com.au/api/v1`, with each fed partner's `HOUSEHOLD_<X>_UP_TOKEN`, found through `DNS_SERVERS` |
| Actual | Authentik, for sign-in | `https://auth.${DOMAIN}/application/o/actual/.well-known/openid-configuration`, through the Pi |
| Ghostfolio | Authentik, for sign-in | `https://auth.${DOMAIN}/application/o/token/` and `/userinfo/`. Its issuer is `https://auth.${DOMAIN}/application/o/ghostfolio/` |
| Wallos | Authentik, for sign-in | `/application/o/token/` and `/userinfo/`. Signing out, `/application/o/wallos/end-session/` |
| linkding | Authentik, for sign-in | `/application/o/token/` and `/userinfo/`, and its keys at `/application/o/linkding/jwks/` |
| Monica, its scheduler | their mail server | `MONICA_MAIL_HOST` on `MONICA_MAIL_PORT`, found through `DNS_SERVERS` |
| Nametag | Authentik, for sign-in | `https://auth.${DOMAIN}/application/o/nametag/.well-known/openid-configuration`, through the Pi, then `/application/o/token/` and `/userinfo/` |
| Nametag | its mail server | `NAMETAG_MAIL_HOST` on `NAMETAG_MAIL_PORT`, found through `DNS_SERVERS` |

Each of the five that sign in through Authentik has `auth.${DOMAIN}` pinned
to `PI_LAN_IP` by `extra_hosts`, so its server-side requests go to the Pi
whatever answers DNS, and reach it only from the fixed address the firewall's
exception names. The browser is sent to `/application/o/authorize/`. Only the
code exchange, the user's details and the keys are asked for from the server.

## Notes, service by service

**Actual Budget.** The budgets, in `CONFIG_ROOT/actual`: `server-files/` holds
`account.sqlite`, its accounts, sessions and who may open which budget, and
`user-files/` each budget's database and its snapshots. Sign-in is OpenID
alone, from its first start (AGENTS.md section 5): the first account to sign
in owns the server and can open every budget on it. Anyone else Authentik
admits is made an ordinary user at their first sign-in, and sees the budgets
shared with them. Sessions never expire, which the household job's token
relies on. Signing out of the interface ends that one session on the server,
as `/account/logout` ends any whose token it is given, and disabling a user
in Actual's **User Directory** ends all of theirs. Nothing else short of
deleting the user or switching the login method does (read in `account-db`,
`app-account` and `services/user-service.ts` at 26.12.0, and the upgrades'
runs in AGENTS.md section 8). Each user can also make an API key under
**Security** in the settings, for budgets they can open: a script holding
it lists, downloads and syncs those budgets alone, and reaches a bank only
through a connection set up for them, which no budget here has. Actual
keeps only its SHA-256, drops it once its user can open none of them or the
login method is switched, and refuses it while its user is disabled. A key
is made only from a session, and every request from off this VM still
crosses the Pi's forward auth, so it is no way round Authentik
(`app-api-keys.ts`, `services/user-service.ts` and
`validate-budget-session.ts` at 26.12.0, read and run). It listens on
`ACTUAL_HOSTNAME`, `0.0.0.0`: before 26.12.0 its default, `::`, made it log
that it listened and exit on a kernel without IPv6. Its healthcheck asks
`/health` for `UP`. Actual offers bank sync through providers
on the internet, which its network does not reach, and none serves an
Australian bank: statements are imported as files, OFX or QFX where the bank
offers them (docs/06-household.md, section 4). Its interface asks GitHub, from
each browser rather than the server, for the newest release and, from 26.10.0,
for a news feed every six hours. Unticking *Display a notification when
updates are available* and *Show in-app notifications* under Settings, in each
browser, stops both (read in the 26.10.0 web bundle, not run).

**Ghostfolio.** The portfolio, its prices fetched from Yahoo Finance and
CoinGecko on `personal_direct`. ASX holdings are Yahoo's, with the `.AX`
suffix. Everything it keeps is in its Postgres. It signs in through
Authentik with all three endpoints given, so it discovers nothing and starts
whether or not the Pi answers. Its issuer carries the trailing slash
Authentik's ID tokens carry, which it compares exactly. Accounts are keyed
on Authentik's `sub`. The security-token sign-in is hidden, not removed, and
from 2026-11-30 the gateway refuses its route, so through the Pi a token
signs nobody in. Still, no account should have one (docs/02-install.md,
section 4), and sign-up is switched off by hand once both partners have
signed in. Its sessions last 180 days. Prisma migrates its database at every
start, without asking Prisma's update server (`CHECKPOINT_DISABLE`). It runs
with an init process, as upstream's own Compose file runs it, and has a
minute to stop, as upstream asks: from 3.79.0 it lets open requests and
running jobs finish on the stop signal. Statistics and subscriptions are
off: on, they poll third parties and put the hosted service's paywall in
front.

**Ghostfolio's Postgres and Valkey.** Postgres 18 keeps its data under a
versioned directory below `CONFIG_ROOT/ghostfolio-db`, so a later major can
sit beside it. The backup dumps it with `pg_dump`, and never copies those
files. It is held at 18 (docs/05-operations.md, Updating). Valkey holds
Ghostfolio's cache and job queues and writes no file, so a restart starts it
empty. It asks every client for its password, which reaches it through its
environment rather than a command line any local account could read.

**Wallos.** The subscriptions, one account the two of you share: the
gateway's client gives both partners the same `wallos_account` claim, and
Wallos keys its account on that claim rather than on either person
(AGENTS.md section 5, docs/02-install.md, section 4, makes it). Its
database is `CONFIG_ROOT/wallos/db/wallos.db`, its uploaded logos
`wallos/logos`. Its start must run as root: it renumbers www-data to
`PUID:PGID`, chowns its web root and starts nginx, php-fpm and cron. Every
sign-in setting is in `stacks/subscriptions.yaml`, which its admin page then
shows as managed and cannot change. A posted password is refused, from
5.8.2. Its guard against server-side requests to private addresses lets
`auth.${DOMAIN}`, the Pi, alone through. Its logo search asks GitHub for
selfh.st's icons and dashboard-icons, and each picture comes from there,
not from jsDelivr: the VM builds its image (tools/wallos) with that one
file changed, and `make smoke` checks it. php-fpm listens on 9000 inside the
container and is never published. Nothing beside Wallos on `personal_direct`
can reach it. Its nginx listens on `[::]:80` for both families, or, from
5.10.2, on IPv4 alone when the VM's kernel has no IPv6. Exchange rates and
logo searches come from the internet, as does, at each start and every six
hours, its check for a newer release at api.github.com, which its admin and
about pages show (`checkforupdates.php` at 5.13.0). Its iCal feed and its
API, which take a key in the URL, are refused by forward auth.
Never switch on **Disable Login** in its admin page: it signs every visitor
in as the shared account.

**linkding.** The bookmarks: `CONFIG_ROOT/linkding` holds its SQLite
databases, in WAL mode, its favicons, previews and secret key. Its bootstrap
runs as root, migrates, and hands the tree to www-data (33), as which uWSGI
and its task worker run. It reads no `PUID`, so the tree is 33's. It fetches
each bookmark's page for its title, description, preview and icon, which is
why it is on `personal_direct`. Sign-in is Authentik's: accounts are made at
a first sign-in with no password, named after the Authentik username, and
found again by e-mail address. It asks for `openid email profile`, its own
default, written in its stack file so the gateway's `make validate` holds
the client to it. Its hidden form still takes a password, so no
account may have one, and none is made from `.env`. A superuser, if wanted,
is promoted through Django's shell (docs/02-install.md, section 4). Its
browser extension, its phone apps and its feeds send an API token, which
forward auth refuses.

**Monica.** The people the two of you keep in touch with: contacts,
birthdays and reminders, gifts, debts, notes and the journal, one account
both partners share, each with a sign-in of their own. With the `people`
profile. `CONFIG_ROOT/monica` is its `storage`: the uploads, under
`app/public`, which Apache serves read-only and never runs as PHP, and
`oauth-private.key` and `oauth-public.key`, without which every API token
stops working. Laravel's compiled views and caches under `framework/` are
made again and left out of the backup. The cache and the sessions are in the
database, and mail is sent within the request. It runs as 33, read-only, its
PHP settings from `config/static/monica/zz-hardening.ini`, since the image
loads no php.ini of its own. `APP_KEY`, `MONICA_APP_KEY`, encrypts each
person's second factor in the database: lose it, and nobody's second factor
opens. Every link it writes names `https://people.${DOMAIN}`, whatever Host
a request carried. With `MONICA_MAIL_MAILER=log`, mail goes to its log and
reminders to its dashboard. With `smtp`, out through the firewall's
exception. Monica 4.1.2 encrypts by the port, whatever
`MONICA_MAIL_ENCRYPTION` says: on 465, TLS from the first byte, the server's
certificate checked. On 587, STARTTLS only where the server offers it, and
its password after that either way, so a server that offers none, or a path
that strips the offer, gets the password and the mail in clear. Hence 465
with `ssl`, which `.env.example` ships, and 587 only for a provider without
it (AGENTS.md section 5). Its CardDAV, CalDAV and API are on, and
refused by forward auth to every client but a browser. Its version check,
which posts the instance's count of contacts, geolocation and weather are
off. AGENTS.md section 5 records why Monica, unmaintained as it is, and how
to leave it.

**Monica's scheduler.** The same image and settings as Monica, running
`php artisan schedule:work` in the foreground, as 33: the hourly reminders
and stay-in-touch mails, its weekly gravatar refresh, whose lookups the
firewall drops, and its clean-ups. It skips the image's entrypoint, so it
starts only once Monica is healthy and has migrated the database. Its
healthcheck, `config/static/monica/scheduler-health.php`, reads from the
database that the hourly `send:reminders` ran within the last 65 minutes,
so it fails when the loop, the database or Monica's own code stops.

**Monica's MariaDB.** As the stack's account, read-only, with no capability.
Its root password, `MONICA_DB_ROOT_PASSWORD`, is read only when the data
directory is first made, and good only from inside the container. Monica
never uses it. A newer pin upgrades its system tables at its first start
(`MARIADB_AUTO_UPGRADE`), after backing them up into its data directory, run
from 12.2.2 to 12.3.4. It is held at 12.3, the long-term line. The
backup dumps it in one transaction, and the weekly drill loads that dump into
a throwaway server (docs/05-operations.md, Backups).

**openGym.** The workouts and body weight of each of you, one profile each,
with the `gym` profile: routines, logged sets, cardio, progress, and photos
or short videos of exercises you add. Two containers: nginx, serving the app
and passing `/api/` to its server, which keeps everything as JSON files in
`CONFIG_ROOT/opengym`, each written to a temporary name, flushed and
renamed, so the backup's tar never reads one half-written. `secret` there
signs every session: lose it, and everyone signs in again. Each profile
signs in with a passkey, bound to `gym.${DOMAIN}`, so made and used there
alone, over the gateway's HTTPS. There is no password, no guest mode and no
sign-in through Authentik beyond the gateway's. Sign-up stays open while
`OPENGYM_INVITE_ONLY` is 0, which it must be for the first profile, since
with it on even that one needs an invite code and only an admin makes one.
Nobody is an admin unless `OPENGYM_ADMIN_UIDS` names them, and an admin sees
every profile's workouts. The AI Coach, which would send workouts to a
model's provider, is off for good (`COACH_DISABLED`). The server reaches
nothing outside the VM, so its pushes, the rest timer's end and the
workout-day reminder, cannot be delivered: leave notifications off in
openGym's Settings, since each one it tries fails and is logged. The app in
your browser also asks GitHub for openGym's releases, and Hevy's API when
you import from it. Those leave from your device, not the VM.

**Inbox Zero.** Each partner's Gmail, sorted by rules written in plain
words, labelled and archived, with replies drafted and questions about the
mail answered, by the model `.env` names. One account each, made at the
first Google sign-in, which only an address in `INBOX_ZERO_ALLOWED_EMAILS`
may make, and which also grants that mailbox. Built here over upstream's
2.30.0 with its pages' settings written in for `https://inbox.${DOMAIN}`
(`tools/inbox-zero`), and run as the stack's account on a read-only root,
with no capability, after every migration has applied. Every feature the
household uses is on without a subscription, as upstream means a self-hosted
one to be, and the rest are off, so none asks for an account, an app or a
service nobody made. Off in the image, where the build writes each of
upstream's eleven page settings into its pages and its server alike, so the
container's environment cannot turn one back on: the rule action that posts
mail to a webhook, digests, which only Resend sends, the connectors to
Notion and the like, meeting briefs, the bulk cleaner, and the model
settings, the model being `.env`'s for both of you. Off in the stack, which
Inbox Zero reads at run time: booking links, filing attachments to Drive,
follow-up reminders, contacts, the external API, the upgrade prompts, the
referral line in sent mail, single sign-on, the app-review demo and the
model on the command line. `make validate` fails a stack that sets one of
the eleven or leaves out one of the ten, and the build fails on a page
setting it does not decide, as a new release's would be. The gateway refuses
the routes of every feature that is off (gateway/docs/decisions.md). Its
health at `/api/health` asks its database when the request carries
`x-health-api-key`, and answers 200 regardless without it, which is what the
gateway's monitor asks. docs/02-install.md, section 7, sets it up, and `make
inbox OFF=1` turns it off.

**Inbox Zero's Postgres and Valkey.** As Ghostfolio's: Postgres 18 as the
stack's account, its data in `CONFIG_ROOT/inbox-zero-db`, dumped nightly
and never archived as files. Valkey holds caches, locks and counters, each
a copy of the database or gone within hours, so it keeps no file and every
client gives its password.

**Inbox Zero's bridge.** `tools/inbox-zero/kv.mjs` on Inbox Zero's own image:
Inbox Zero speaks to Redis only through Upstash's client, over HTTP, and the
bridge answers that protocol from Valkey, for `INBOX_ZERO_KV_TOKEN` alone.
It refuses the commands that would stall the one connection it holds to
Valkey, or reach Valkey's administration. Its health asks Valkey.

**Inbox Zero's relay.** `tools/inbox-zero/relay.mjs` on the same image: it
pulls Gmail's notifications from the household's Pub/Sub subscription, as
its service account, posts each to Inbox Zero's webhook with
`INBOX_ZERO_PUBSUB_TOKEN`, and acknowledges each Inbox Zero took. One it
refused comes back. It makes the scheduled calls with
`INBOX_ZERO_CRON_SECRET`: the scheduled actions every five minutes, each
mailbox's watch every six hours, which Gmail ends after seven days, and the
draft and reasoning clean-ups daily. Its state is `/tmp/relay.status` in its
container, and its health is that Google answered a pull within five
minutes.

**Nametag.** The people in each partner's life: who each is, how they know
one another, the groups they belong to, the dates worth remembering and a
reminder before each, by mail. Upstream's 0.69.0 image, run as the stack's
account on a read-only root with no capability, its entrypoint migrating the
database and seeding the relationship types at each start, after which its
health at `/api/health` answers 200 only while the database does. Sign-in is
Authentik's alone, by the client `nametag`: with password sign-in off no
password provider is registered, so a password posted to its sign-in is
refused, and its page hides its password form once its script has asked
which ways in are on. Its password sign-up, reset and verification refuse.
Each partner's first sign-in makes their account, keyed on their address,
and Nametag refuses one whose `email_verified` is not `true`, which the
gateway's client sends only for an address an administrator has vouched for
(AGENTS.md section 4). Each account keeps its own people: neither of you
sees the other's. Geocoding is off, so no address goes to OpenStreetMap,
whose server the firewall would drop. Its photos are in
`CONFIG_ROOT/nametag/photos`, the one state outside its database. Mail is
optional: while `NAMETAG_MAIL_HOST` is empty nothing is sent, and each
reminder waits, unsent and not lost. On 587 it insists on STARTTLS. Each
partner can also point it at a server of their own, for CardDAV, a webhook,
ntfy, a browser's push service or a photo by its URL, private addresses
included, as upstream means a self-hosted install to
(`lib/net/url-validation.ts` at 0.69.0). Here none of those works: the
firewall holds Nametag to the Pi's 443, where every route but Authentik's
asks for a session it does not hold, and to public 465 and 587, so set each
reminder to mail. `personal-circle.timer`, daily at 07:45 in `TZ`, makes its
two scheduled calls inside its container, the reminders, then the purge of
what has been in its trash for 30 days, so `NAMETAG_CRON_SECRET` reaches no
command line and the gateway refuses `/api/cron/` to everyone. The gateway
also refuses its billing, its native apps' sign-in and the password routes,
and keeps no access log of it (gateway/docs/decisions.md).
docs/02-install.md, section 8, sets it up, and `make circle OFF=1` turns it
off.

**Nametag's Postgres.** As Ghostfolio's: Postgres 18 as the stack's account,
at its fixed address on `personal_circle`, which reaches nothing, its data
in `CONFIG_ROOT/nametag-db`, dumped nightly and never archived as files.

**The household job.** Not a service that runs: `scripts/household.sh`, its
`make` targets and `personal-household.timer` run it once, a container of
the `jobs` profile's service removed when it ends (`stack_run`,
../tools/podman.sh), once Actual is healthy.
It reads and writes both partners' budgets, and the joint budget, with the
session of its own account in Actual, `actual-bot`, an ordinary user given
access to each, which `make household` makes (docs/06-household.md,
section 3). `CONFIG_ROOT/household` keeps its copy of each budget, which the
backup leaves out, and its lock. docs/06-household.md is the whole of it.

**Up's fetch.** The job's own image, run with its second entrypoint,
`up-fetch.js`, by `scripts/household.sh` before the job, for `make feeds` and
every mirror run while `HOUSEHOLD_UP=true`. On `personal_direct`, as the
stack's account, read-only, with no capability, it reads each fed partner's
settled Up transactions with their own token and writes them to
`CONFIG_ROOT/household/feeds`, its only mount, which the job imports and
empties and the backup leaves out. It holds nothing of Actual's, and the job
no Up token. docs/06-household.md, section 11, is the whole of it.
