# Installing

## Before you start

These are yours to decide or supply. Nothing here chooses them for you. The
rest of `.env` has working defaults, or is generated.

| Decide or supply | Why | Where it goes |
|---|---|---|
| The VM's address, `192.168.0.23` in the examples, outside the router's DHCP pool and reserved there to the VM's MAC | the gateway forwards to it. Proxmox's firewall passes no DHCP, so the address is set in the VM itself, and `make smoke` fails a lease | `VM_PERSONAL_HOST`, here and in the gateway's `.env`. The router (the gateway's docs/05-router.md, section 1). The VM's `/etc/network/interfaces` (docs/01-proxmox.md, section 1) |
| The gateway's four client secrets | each app that signs in through Authentik refuses to start without its own. A running gateway does not generate them | its `.env`, then `<APP>_SSO_CLIENT_SECRET` here (section 2) |
| Whether Monica runs | it is on as shipped, unmaintained, and its PHP 8.2 loses security support on 2026-12-31 (README.md, What runs) | `COMPOSE_PROFILES`, and the gateway's `PERSONAL_PROFILES` |
| Whether openGym runs, and a device for each of you that keeps passkeys | it is on as shipped. Each profile signs in with its own passkey, and sign-up stays open until both profiles exist | `COMPOSE_PROFILES` and the gateway's `PERSONAL_PROFILES`, then `OPENGYM_INVITE_ONLY` (section 4, step 7) |
| Whether to move the pins `make check-tags` reports as behind | a pin moved before any data exists costs nothing. Actual's moves later only in lockstep with the household job | the stack files (section 3) |
| Each partner's everyday Authentik account, invited with the gateway's `make invite`, with an e-mail address, added to `personal` by hand and marked `email_verified: true` | an invitation never grants `personal`, Wallos and linkding find an account by its verified address, and an administrator's `gateway-admins` account stays out | the gateway's Authentik (section 2) |
| Who owns Actual, and who administers Ghostfolio | the first account to sign in to each owns it. Actual's owner can open every budget on the server, so a third account may own it instead | the order of first sign-ins (section 4, steps 1 and 2, docs/06-household.md, section 3, Privacy) |
| Whose address the shared Wallos account is registered with | Wallos links the household's account to the partner whose verified address matches it | Wallos's first visit (section 4, step 3) |
| A mail provider for Monica: its submission server, a user, an app password, and a From address it lets you send as, or none yet | reminders and invitations. With `log` they go to the log | `MONICA_MAIL_*` (section 4, step 6) |
| Which of you is A, and each of your names | `HOUSEHOLD_SPLIT` is A's share. The names go into notes and into `IOU <name>` | `HOUSEHOLD_A_NAME`, `HOUSEHOLD_B_NAME` (docs/06-household.md, section 3) |
| A's percentage of every shared purchase | rule S and the job split every shared purchase by it | `HOUSEHOLD_SPLIT` |
| The `Shared` categories, agreed between you | a purchase in one is shared, and a share finds its category in the other budget by name. The shipped list is a proposal | `config/static/household/categories.txt`, before `make household` |
| Each budget's name, and the accounts each of you pays shared purchases from, never a joint account | the job finds each budget by name, and splits only what is paid from a listed account | `HOUSEHOLD_<X>_BUDGET`, `HOUSEHOLD_<X>_ACCOUNTS` (docs/06-household.md, section 4) |
| One settlement reference you both type on every transfer between you, such as `IOU SETTLE` | rule T knows a settlement by it. Each bank prints names its own way | both `HOUSEHOLD_<X>_SETTLE_MATCH` |
| The day the ledger starts | its first run splits every whole purchase from that day on that is in a `Shared` category or tagged `#theirs`. Nothing earlier is touched | `HOUSEHOLD_SINCE` |
| An age key pair made on your own machine, its private half kept there and in your password manager | required: `.env` goes into every archive encrypted to it, and the copy off the VM whole | `BACKUP_AGE_RECIPIENT` (docs/01-proxmox.md, section 3) |
| An rclone remote whose key can write and list but not delete, or the decision to keep every archive on the VM's one disk | the copy off the VM is the only one that outlives the disk. `make validate` notes while there is none | `BACKUP_OFFBOX_REMOTE`, named in root's `rclone.conf` (docs/01-proxmox.md, section 3) |
| An ntfy topic both of you subscribe to | a failed backup, push, drill, smoke test or mirror is reported there. With one subscriber, only they hear that the ledger stopped | `ALERT_URL` |

The household job's own Authentik account is made when the ledger is set
up, and docs/06-household.md, section 3, describes it.

## 1. The VM

A Debian 13 VM built as docs/01-proxmox.md describes, holding
`VM_PERSONAL_HOST` on `LAN_IF`.

Nothing more is installed by hand. `setup.sh`'s first step, `packages`,
installs every package the VM runs outside its containers at the version
`../tools/host-packages.txt` gives it, each listed in the estate's
[docs/facts.md](../../docs/facts.md): Docker Engine, containerd and the
Compose and Buildx plugins from Docker's own Debian repository, signed by
the key in `../tools/apt-keys/`, each at an exact version and held there,
and Debian's own, nftables, Python, curl, sudo, the guest agent, age, rclone
and the rest, each at least the release the list names, newer as
unattended-upgrades brings it. `make reload` runs it again, so a pin moved
in the repository reaches the VM at its next reload, and `make smoke` fails
a package that is not at its version. Debian's `docker.io` is replaced, and
its containerd with it, only when you say so at the step's prompt.

`age` is required: every archive carries `.env` encrypted with it, and
`setup.sh`'s preflight stops without it. `shellcheck`, where installed, is
run by `make validate`, which otherwise notes that the scripts were only
parsed.

The operator, the account that runs `setup.sh` and owns `.env`, needs the
Docker socket. Membership of the `docker` group is root-equivalent, so nothing
here grants it for you:

```bash
usermod -aG docker <you>          # then log out and in again
```

## 2. The gateway side

Install the gateway's side first. This stack cannot start without it: each
of the four apps that sign in through Authentik refuses to start without its
client's secret, which the gateway's `.env` holds, and `make validate` fails
until all four are in `.env` here. On the Pi, as the gateway's PLAN.md,
section 0, step 12, gives in full:

- **Its `.env`** holds `VM_PERSONAL_HOST=192.168.0.23`, the same value as
  here, which the gateway ships empty. While it is, the gateway routes nothing
  here and watches none of it, so set it, then `make reload` there (the
  gateway's docs/08-proxmox.md, section 13). It also holds
  `PERSONAL_PROFILES`, a copy of `COMPOSE_PROFILES` here (`people,gym` as both
  ship), and the four clients' secrets, `ACTUAL_OIDC_CLIENT_SECRET`,
  `GHOSTFOLIO_OIDC_CLIENT_SECRET`, `WALLOS_OIDC_CLIENT_SECRET` and
  `LINKDING_OIDC_CLIENT_SECRET`. A fresh gateway's setup generates the four
  when it first makes its `.env`, and never after. On a gateway already
  running, add the four lines yourself, each the output of its own
  `openssl rand -hex 32`, then `make reload` there, which gives each to its
  client. The router reserves `VM_PERSONAL_HOST` outside its DHCP pool (the
  gateway's docs/05-router.md, section 1).
- **Its routes** to this VM are in
  `config/templates/traefik/dynamic/personal.yaml.tmpl`, each on
  `chain-personal`: `budget`, `wealth`, `subs`, `links`, `people` and `gym`
  under `${DOMAIN}`. AdGuard's `*.${DOMAIN}` rewrite already sends every name to
  the Pi. A route whose service is not running answers 502. `DOMAIN` is the
  gateway's private zone: none of these names resolve off the LAN or the
  tunnel, and none is published. From outside the house, connect WireGuard
  first.
- **Its blueprints** declare everything Authentik needs: the group
  `personal`, a forward-auth application per route bound to it alone, and
  the four OpenID clients, `actual`, `ghostfolio`, `wallos` and `linkding`,
  each bound to it alone, with the scope mappings `Personal email` and
  `Wallos household account`. Nothing is created in Authentik by hand but
  who is in the group.
- **The couple are added to `personal` by hand.** Invite each partner with
  the gateway's `make invite FOR=<name>`, as anyone else: the link makes an
  Authentik account with a password and a second factor, in
  `jellyfin-users` alone, which reaches none of this. A partner who
  administers the gateway invites themselves the same way, an everyday
  account for these apps, and their account in `gateway-admins` stays out
  of `personal`: the account that opens the finances every day then cannot
  administer the house, and the one that can is never signed in to them.
  Then, in Authentik, **Directory > Groups > personal > Add existing user**,
  and add both everyday accounts. An invitation never grants `personal`, so
  a leaked link opens none of the finances.
- **Each partner's address is vouched for.** Enrolment asks for an e-mail
  address but does not require one: each partner fills theirs in there, or
  you add it to their account under **Directory > Users**. Once each address
  is known to be theirs, set `email_verified: true` in that account's
  attributes, there too. The clients' `Personal email`
  scope passes that attribute on, where Authentik's own sends `false` for
  everyone. Wallos links its account by a verified address alone, and
  linkding finds an account by address, so each partner needs one.
- **The household job's account**, `actual-bot`, is made when the ledger is
  set up, after the couple's budgets. docs/06-household.md, section 3,
  describes it.

Check that the shared values agree: `VM_PERSONAL_HOST`, `PI_LAN_IP`,
`ADMIN_SUBNET` and `DOMAIN` are spelled the same, and must hold the same
values, in both directories' `.env`. With this directory beside
the gateway's, the gateway's `make validate` also compares the ports, the
health paths, the clients and the profiles.

## 3. Configure and install

```bash
sudo mkdir -p /opt/selfhost && sudo chown "$USER": /opt/selfhost
git clone --filter=blob:none --sparse https://github.com/Jadocee/selfhost-gateway.git /opt/selfhost
git -C /opt/selfhost sparse-checkout set personal tools   # this VM's directory, and the scripts hosts share
cd /opt/selfhost/personal
cp .env.example .env && chmod 600 .env
make check-tags
```

`make check-tags` needs no `.env`, and reports each pin that has moved
upstream since it was set. Five had on the day they were (AGENTS.md
section 7, item 30). Decide on each now, while no app holds data: read its
release notes and move its tag in the stack file, or leave it on purpose.
Actual's pin moves only together with the household job's API and image
tag, as docs/06-household.md, section 9, gives, now or later.
`./scripts/check-tags.sh --min-age 3` counts only releases at least three
days old, as the gateway's dashboard does (docs/05-operations.md).

```bash
$EDITOR .env
```

Fill in the addresses, `DOMAIN`, the paths, `COMPOSE_PROFILES`,
`MONICA_MAIL_FROM_ADDRESS`, `BACKUP_AGE_RECIPIENT` (docs/01-proxmox.md,
section 3) and `ADMIN_SSH_KEYS`, your public key as your `.pub` file holds
it, which the `host` step adds to your `authorized_keys` before it turns
password logins off, and copy the gateway's four secrets: its
`ACTUAL_OIDC_CLIENT_SECRET` into `ACTUAL_SSO_CLIENT_SECRET`, and so on for
`GHOSTFOLIO_`, `WALLOS_` and `LINKDING_`. The four `<APP>_SSO_CLIENT_ID`
values ship filled and must stay as they are. Leave the other secrets empty:
the `env` step generates each one. Leave the `HOUSEHOLD_*` values empty for
now (section 5). Monica's mail can stay `log` until you have a server for it
(step 6 below).

```bash
make setup
```

| Step | Runs as | What it does |
|---|---|---|
| `packages` | root | Docker Engine, containerd and the Compose and Buildx plugins at their pins in `../tools/host-packages.txt`, from Docker's repository under the key in `../tools/apt-keys/`, and held there. Debian's packages the VM needs at or above their floors. It refuses one past its pin, and Debian's `docker.io` unless you confirm its replacement. Again at each `make reload` |
| `preflight` | you | the tools, `age` among them and `rclone` with `BACKUP_OFFBOX_REMOTE` set, Compose 2.20+, the socket, and that `LAN_IF` really holds `VM_PERSONAL_HOST` |
| `env` | you | generates every empty secret. Never one bound to a database that already holds data, which it asks root to look for |
| `validate` | you | `scripts/validate.sh`, the same gate as `make validate` |
| `host` | root | the account `personal`, the trees with their owners, its five keys merged into `daemon.json`, the five networks, then the OS baseline, `../tools/host-baseline.sh`: unattended-upgrades for Debian's security suite and point updates, a reboot they need at `HOST_REBOOT_TIME`, sudo-rs as sudo once it reads the policy cleanly (`../tools/sudo-rs.sh`), and SSH by key alone once an account that can sudo holds a key, refused until one does |
| `firewall` | root | applies `table inet personal`, then waits for you to type `keep` |
| `stack` | you | pulls the pinned images, builds the household job's, removes the containers of a profile switched off, and starts everything `COMPOSE_PROFILES` enables, waiting for every container to be healthy |
| `household` | you | with `HOUSEHOLD_MIRROR=true`, checks that both budgets hold the ledger's model (docs/06-household.md). Otherwise says there is nothing to prepare |
| `schedule` | root | the backup, drill and smoke timers. The copy off the VM's with `BACKUP_OFFBOX_REMOTE` set, and the household mirror's with `HOUSEHOLD_MIRROR=true` |
| `backup` | root | takes an archive now, which the smoke test requires and the first drill reads, rather than leaving the first to the night |
| `smoke` | root | proves the result |

At the `firewall` step, open a second SSH session before typing `keep`: if the
new session cannot connect, let the 120 seconds run out and the previous table
comes back. A step that fails names the command that resumes from it.

The `stack` step starts Actual, which asks Authentik for its discovery
document at its first start: the gateway must be up and `auth.${DOMAIN}` must
answer by then, or Actual starts without a sign-in method (step 1 below).

The first `make setup` ends with the smoke test failing what only the first
run, below, can fix: Wallos's and Monica's first accounts, and Ghostfolio's
sign-up. Its Proxmox block fails too until Proxmox's firewall around the VM
is written (docs/01-proxmox.md, section 6), which `make proxmox-firewall`
can print from now on. With `BACKUP_OFFBOX_REMOTE` set, it fails until an
archive has gone off the VM, as the first night's push or
`make backup-push` sends one (docs/05-operations.md, Backups). Work through
section 4, then `sudo make smoke`.

## 4. First run, app by app

The order below avoids doing anything twice. Every URL is the gateway's
route, from any LAN device or WireGuard peer. Each asks first for an
Authentik session, which admits the group `personal` alone, then for the
app's own sign-in. Each partner signs in through Authentik as themselves.

1. **Actual** at `https://budget.${DOMAIN}`. The first account to sign in
   owns the server, its administrator, so the partner meant to own it signs in
   first, at once, through Authentik, the only sign-in Actual offers. Actual
   makes the account at that sign-in. The other partner then signs in the same
   way and is made an ordinary user, as is anyone else Authentik admits
   (`ACTUAL_USER_CREATION_MODE=login`). Each makes their own budget. To share
   a budget, its owner opens it and adds the other under **User Access
   Management**. The household ledger keeps two private budgets and shares
   neither (step 8). The owner can open every budget on the server, the
   other partner's included. For privacy between the two of you, neither
   need own it: an Authentik account made for the purpose, in `personal`,
   signs in first, in a private window, before either partner. Then it is
   removed from `personal` and deactivated, and both of you are ordinary
   users (docs/06-household.md, section 3, Privacy).

   If Actual started while Authentik did not answer it (the gateway still
   coming up, a name that did not resolve), it has no sign-in method, and
   whoever reaches it first could set a password and own it. `make smoke`
   fails that: "Actual is not bootstrapped", or "holds no sign-in method".
   Before anyone has made a budget, start it afresh once Authentik answers,
   from the repository, removing its account database and `.migrate`, its
   record of the migrations that made that database's tables, both under
   `CONFIG_ROOT/actual`:

   ```bash
   docker compose stop actual
   root="$(sed -n 's/^CONFIG_ROOT=//p' .env)"
   sudo rm "${root}/actual/server-files/account.sqlite" "${root}/actual/.migrate"
   docker compose up -d actual
   sudo make smoke
   ```

   It then bootstraps OpenID as a first start does, and no password exists.
   With `.migrate` kept, Actual makes an empty account database, runs no
   migration on it, and answers every sign-in with an error while its health
   check passes. `make smoke` says its account database has no tables.
   If budgets were made meanwhile, or `make smoke` finds a `password` row,
   export each budget from Actual's **Settings** first, start afresh as
   above, and import them as their owners. That export and import was not
   run here (AGENTS.md section 7).
2. **Ghostfolio** at `https://wealth.${DOMAIN}`, signing in through
   Authentik, its only sign-in offered. The first account is Ghostfolio's
   administrator: the partner meant to be signs in first. To count in
   Australian dollars, the administrator adds the currency under **Admin
   Control > Market Data**, `+`, **Add Currency**, `AUD`, and each partner
   sets **My Ghostfolio > Settings > Base Currency** to AUD. Each new account
   starts with one account of its own in US dollars, to rename and move to
   AUD. Once both partners have signed in, the administrator switches **User
   Signup** off under **Admin Control > Settings**: until then anyone who
   passes forward auth can make an account without Authentik, and `make smoke`
   fails it open. That switch also stops new accounts through Authentik. Make
   no security token in an account's settings: the token sign-in is hidden,
   not removed, and takes one.
3. **Wallos** at `https://subs.${DOMAIN}`. One account serves the two of you.
   Before it exists, Wallos sends its first visitor to register it: register
   with the e-mail address of the partner whose Authentik account has
   `email_verified: true`, any username and a long password, which is never
   used again, since Wallos refuses a posted password from then on. Then that
   partner signs in with Authentik: Wallos finds no account by the
   household's claim, links the claim to the account whose verified address
   matches, and signs them in. The other partner signs in with Authentik
   next and lands in the same account by the same claim. Wallos makes no
   account at a sign-in (`OIDC_AUTO_CREATE_USER=false`), so anyone else
   Authentik admitted would be refused. Never switch on **Disable Login** in
   its admin page: it signs every visitor in as that account, and
   `make smoke` fails it.
4. **linkding** at `https://links.${DOMAIN}`, signing in through Authentik,
   the form being hidden. Each partner's account is made at their first
   sign-in, named after their Authentik username, with no password. linkding
   then finds it by e-mail address. No account here may have a password: the
   hidden form still takes one, round Authentik, and `make smoke` fails any
   account that has one. linkding needs no administrator. If you want its
   admin pages, make one of the accounts a superuser through Django's shell,
   as uWSGI's own account so that nothing it writes is root's, and never with
   `createsuperuser`, which sets a password. Run on 1.47.0's image, this left
   the account a superuser with still no usable password:

   ```bash
   docker exec -u 33:33 personal-linkding python3 manage.py shell -c \
     "from django.contrib.auth import get_user_model; u = get_user_model().objects.get(username='<you>'); u.is_staff = u.is_superuser = True; u.save()"
   ```

   linkding's browser extension and phone apps send an API token, which
   forward auth refuses. The bookmarklet, a page of its own, works
   (AGENTS.md section 7).
5. **Monica** (`people`) at `https://people.${DOMAIN}`. Register at once: the
   first account can always register, whatever `APP_DISABLE_SIGNUP` says, and
   after it `/register` answers 403, which `make smoke` checks. Then
   **Settings > Security**: turn on two-factor authentication, and add a
   security key if you have one. Monica's own sign-in comes after Authentik's,
   and its second factor is its own. To bring the other partner into the same
   account, invite them by email from **Settings > Users**. Their link goes by
   mail. With `MONICA_MAIL_MAILER=log` the mail is in
   `docker compose logs monica` instead, wrapped quoted-printable, so read the
   key from the database:

   ```bash
   docker exec personal-monica-db sh -c \
     'MYSQL_PWD="$MARIADB_PASSWORD" mariadb -N -u monica monica -e "SELECT email, invitation_key FROM invitations"'
   ```

   The link is `https://people.${DOMAIN}/invitations/accept/<key>`. The
   mailed one adds an expiry and a signature, which Monica 4.1.2 never
   checks (`routes/web.php`, `InvitationController::show`): the key alone
   opens it until it is used, run so here. The partner opens it, fills in
   their own name, address and password, and the inviter's address as the
   check Monica asks for. They are then a second user of the same account,
   and each turns on their own second factor.
6. **Monica's mail.** With `log`, reminders and invitations go to the log
   and the dashboard alone. To send them, in `.env`:
   `MONICA_MAIL_MAILER=smtp`, `MONICA_MAIL_HOST` your provider's submission
   server by name, `MONICA_MAIL_PORT=465` with `MONICA_MAIL_ENCRYPTION=ssl`,
   as `.env.example` ships them, `MONICA_MAIL_USERNAME`,
   `MONICA_MAIL_PASSWORD`, and a `MONICA_MAIL_FROM_ADDRESS` the server will
   send as. Then `make reload`. On 465 Monica speaks TLS from the first byte
   and checks the server's certificate before it sends its password. Use
   587 with `tls` only for a provider that has no 465: there Monica's
   mailer uses STARTTLS when the server offers it and cannot insist on it,
   so where the offer is missing, or stripped by anyone on the way, the
   password and every mail go in clear. A test server that offered none
   received both (AGENTS.md section 7, item 10), and `make validate` notes
   587 on every run.
   The firewall lets Monica's two containers reach 465 and 587 on the
   internet and nowhere else, so `make validate` refuses another port, or a
   private address written as the host. It does not resolve a name, since
   the VM's resolver may answer otherwise than the containers'.
   `make smoke` then opens the server from both, and fails one the
   firewall drops, a name that resolves to an address at home among them.
7. **openGym** (`gym`) at `https://gym.${DOMAIN}`, each of you on your own
   phone or computer. Make your profile, and its passkey when asked: the
   passkey is bound to `gym.${DOMAIN}`, works there alone, and stays with
   the device, or with the password manager that syncs it. Once both
   profiles exist, set `OPENGYM_INVITE_ONLY=1` in `.env` and `make reload`:
   a new profile then needs an invite code, which only an admin makes, and
   nobody is one unless `OPENGYM_ADMIN_UIDS` names them. `make smoke` fails
   until it is on. Leave its notifications off: its server reaches nothing
   outside the VM, so neither the rest timer's alert nor the workout-day
   reminder can arrive. A device that loses its passkey is given a recovery
   code on the VM (docs/05-operations.md).
8. **The household ledger**, once both partners have their budgets in
   Actual: docs/06-household.md, section 3, makes the job's account and its
   session, takes the account out of `personal` again, fills the
   `HOUSEHOLD_*` values and converges both budgets (section 5 below).

Then `sudo make smoke`, and from a LAN machine that is not the Pi, the one
check the VM cannot make of itself (docs/04-security.md):

```bash
nc -vz -w3 192.168.0.23 5006     # must time out: only the Pi reaches the stack
```

## 5. The household ledger

The ledger needs both partners' budgets in Actual, and is set up after
them: docs/06-household.md, section 3, gives each step. In short, the job
gets an Authentik account, `actual-bot`, which signs in to Actual once, and
its session goes into `.env` as `HOUSEHOLD_TOKEN`. The account is then
removed from `personal` and deactivated, and the session keeps working. Each
partner gives it access to their budget. The `HOUSEHOLD_*` values name the
two budgets, their accounts, the split, the settlement reference and the
first day. `make household` gives both budgets the model, and
`HOUSEHOLD_MIRROR=true` with `make reload` installs the timer that, every
fifteen minutes, splits what was categorised after its import and mirrors
the shares. `make validate` checks each value's shape once it is set, and
all of them once the mirror is on.

## 6. Changing things later

Edit `.env`, then `make reload`: it re-runs the install order without
preflight, the backup and the smoke test, applies the firewall only when
what it would load differs from what is loaded or from what the next boot
would load, builds the household job's image, and lets Compose recreate
whatever the change touched. A change to Docker's `daemon.json`, which a new
`DNS_SERVERS` makes, recreates every container: one that kept running
through Docker's restart keeps the DNS servers it started with.
After a `git pull` that moves a pin in `../tools/host-packages.txt`,
`make reload` moves the package with it in its first step. Docker's engine
moving within a minor release leaves the containers running, through the
`live-restore` `host-prep.sh` sets. Across one, which Docker does not
support it through, the step stops them first and starts them again after.
`host-prep.sh` owns five keys of `/etc/docker/daemon.json`,
`userland-proxy`, `live-restore`, `dns`, `log-driver` and `log-opts`, and
sets each whole. It merges them into what is there, keeping every other key,
a registry mirror say, and names the keys it kept when it writes. The same
settings in another layout are left alone and Docker is not restarted. A
file it cannot read as one JSON object, or one naming a key twice, it
refuses, changing nothing: correct it, or move it aside if nothing in it is
wanted, and run the step again. A profile
switched off has its containers removed by the stack step of `make reload`
or `make setup`: Compose itself leaves them running, `make up` included.
The `schedule` step installs or removes the copy off the VM's timer and the
household mirror's as their settings say.

A change to `COMPOSE_PROFILES` belongs in the gateway's `PERSONAL_PROFILES`
too, followed by `make reload` there, so its Uptime Kuma watches what runs
here and nothing else.
