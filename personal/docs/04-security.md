# Security

## What the gateway assumes, and where it is enforced

The gateway authenticates on the VM's behalf: `chain-personal` admits every
LAN device and WireGuard peer, and passes a request on only with an Authentik
session, second factor and all, for an account in the group `personal`. That
means something only if the VM cannot be reached around it, and the
gateway's own docs/03-security.md makes it the first condition: a VM must
not be directly reachable, or "the authentication is decorative". The Pi
cannot enforce that: LAN traffic to the VM never crosses it. This
repository does.

| Layer | Stops | Proven by |
|---|---|---|
| Proxmox's firewall around the VM, from `make proxmox-firewall` (docs/01-proxmox.md, section 6) | root on the VM, which can rewrite every layer below: anything sent into the LAN but `DNS_SERVERS`' 53 and the Pi's 443 and 3128, anything over IPv6, broadcast or multicast, a packet sent as another address or MAC, and every LAN host but the Pi, and `ADMIN_SUBNET`'s SSH and ping, reaching the VM at all | `validate.sh` walks the file over some 3,900 flows, at every published port, every port a rule names and every address one names, IPv6 included. Smoke test: the Pi's 80, which it answers every LAN host, does not answer the VM while its 443 does, no IPv6 neighbour answers, and `VM_PERSONAL_HOST` is no DHCP lease |
| Ports bind to `VM_PERSONAL_HOST`, in short syntax | publishing on an address the firewall does not guard. A port the gateway's parity cannot read | `validate.sh` fails any other binding or form, and a port published twice |
| Input chain: the published ports from `@pi` only, where the account's relay listens | every LAN host but the Pi, at every published port, a port added later included | `validate.sh` walks both tables, the VM's and the namespace's: the Pi's accept (`@pi` being `PI_LAN_IP` alone) and nothing else from the LAN. Under Docker, in the stand-in house, the Pi opened all five ports and a television and an admin machine none (AGENTS.md section 8). The check below tests it too, from a LAN client |
| Forward chain: nothing forwarded at all | a LAN host routing to container addresses, which are the account's namespace's alone | `validate.sh` walks it. Under Docker the chain's drop of `LAN_IF` held it, whose counter took every other LAN host's attempt in the stand-in house |
| Input chain: policy drop, and SSH on `LAN_IF` from `@ssh_from` alone | every LAN host but the Pi and `ADMIN_SUBNET` reaching what listens on the VM itself, SSH among it | `validate.sh` reads the input chain: policy drop, nothing accepted but replies, loopback, the listed ICMP, DHCP's answer, that SSH rule and the Pi's to the published ports, `@ssh_from` within the Pi and `ADMIN_SUBNET`, no jump, and no chain on a hook the walk does not model. So does the check below, and Proxmox's firewall holds it as well |
| A published port is no way between containers | a container on the VM opening a port at `VM_PERSONAL_HOST`, round the gateway's forward authentication, which pasta answers inside the namespace with its own copy of that address, where nothing listens, and which the VM's output chain refuses the account besides | Smoke test: a probe on each network opens none of the published ports at the VM's own address. Under Docker the forward chain's drop of every other DNAT'd connection held it, which in the stand-in house, inserted by hand, closed every probe that had opened one (AGENTS.md section 8) |
| Forward auth bound to `personal`, on the gateway | every LAN device, WireGuard peer and household account that is not one of the couple | the gateway's `validate.sh` (its invariant 14), with this directory beside it |
| Each app's own sign-in, pinned in its stack file | a way round Authentik in the app itself: a password, a token, a sign-up, a header | `validate.sh` holds every pinned setting (`PINS`) and refuses `LD_SUPERUSER_*`. The smoke test reads each app, below |
| Actual knows OpenID alone | a password bootstrap by whoever reaches a server that started without Authentik. A password beside OpenID | smoke test: `/account/needs-bootstrap` reports OpenID alone and multi-user, and the account database's `auth` table holds `openid` and nothing else |
| Ghostfolio: OpenID, token sign-in hidden and refused at the gateway, sign-up closed | an account made without Authentik once both partners have theirs | smoke test: `/api/v1/info` grants `enableAuthOidc`, and neither `enableAuthToken` nor `createUserAccount` |
| Wallos: one account, no password, no account made at sign-in | a posted password, an account for anyone Authentik admits, the shared account linked to an address nobody vouched for, and Disable Login | `validate.sh` pins each setting. Smoke test: the sign-in page has no password field and links Authentik, and a stranger is asked to sign in, not let in. The shared account was run against a stand-in identity provider (AGENTS.md section 8) |
| linkding: no account with a usable password. No header sign-in | the hidden form's posted password, round Authentik. A username header anything on the Pi could send | smoke test: counts the accounts with a usable password, as uWSGI's account, and fails any. `validate.sh` holds `LD_ENABLE_AUTH_PROXY` off |
| Monica: links from `APP_URL`, sign-up closed after the first account, PHP hardened, no code in the uploads | a password-reset link written to another host (CVE-2026-26747), a second registration, PHP's environment from a query string (CVE-2024-52301) and an upload run as PHP | `validate.sh` pins `APP_FORCE_URL`, `APP_DEBUG` and the rest, as well as the two read-only mounts. Smoke test: with `Host: smoke.invalid` every link still names `https://people.${DOMAIN}`, and `/register` answers 403 |
| openGym: passkeys bound to `gym.${DOMAIN}`, no password, no guest mode, nobody made admin by being first, sign-up closed once both profiles exist, the AI Coach off | a profile made by whoever reaches the route after the two of you, a password beside the passkeys, workouts held in one browser, out of the backup, an admin who sees both profiles' workouts by having registered first, and workouts sent to a model's provider | `validate.sh` pins `RP_ID`, `ORIGIN`, `ALLOW_GUEST` and `COACH_DISABLED`, and fails `FIRST_USER_ADMIN` and `PASSWORD_LOGIN`. Smoke test: `/api/config` says a profile needs an invite code and there is no guest mode |
| Nametag: OpenID alone (no password sign-in, sign-up or reset) for an address Authentik vouches for. The scheduled calls run by their secret alone | an account made round Authentik, by a password or by an address nobody vouched for. Reminders sent, or the trash emptied, by whoever calls the cron routes | `validate.sh` pins each setting (`PINS`) and holds Nametag to `personal_ingress` and `personal_circle`, its database to the second alone. Smoke test: `/api/auth/providers` offers `oidc` alone, a password sign-up answers 403 and a scheduled call without the secret 401. The gateway refuses `/api/cron/`, `/api/dev/`, the native apps' sign-in and the password routes with a 418, which its own smoke test probes |
| openGym's server on `personal_gym` alone, publishing nothing | anything but its web container reaching it, or choosing the address its throttle and activity log read. Both profiles' workouts and body weight leaving the VM | `validate.sh` holds the server to `personal_gym` and no port, and nginx to `personal_ingress` and `personal_gym`. The firewall drops all `personal_gym` sends out. Smoke test, a probe on `personal_gym` reaching nothing |
| `personal_direct`: internet only | a compromised Wallos, linkding or Ghostfolio reaching the router, the NAS, Proxmox or the Pi | `validate.sh` reads that what it sends out of `LAN_IF` ends in a drop of every private address, with nothing accepted ahead of it but DNS to `DNS_SERVERS`, the internet and the Authentik clients' 443. Smoke test: a dynamic address reaches the internet and `DNS_SERVERS`, and not the Pi's 443, 3128 or 80 |
| Up's feed in two containers, by what each holds | Up's fetch, which reaches the internet, reaching Actual or holding its token. The household job, which holds it, holding an Up token | `validate.sh`: up-fetch is the job's image (never pulled), on `personal_direct` alone and mounting `household/feeds` alone. It is given no `HOUSEHOLD_TOKEN`, Actual URL or budget password. The job is given no Up token, and both run on read-only roots. Each made to fail on purpose (AGENTS.md section 8) |
| `personal_ingress` and the internal networks: no way out | egress from what needs none | `validate.sh` reads an unconditional drop of what each sends out of `LAN_IF`, with nothing ahead of it but the fixed addresses' exceptions. Smoke test, one probe per network: no internet, no DNS, no Pi |
| The account's own sockets, which a container run by hand as the account and a step of the household job's build leave through pasta: `DNS_SERVERS`, the Pi's 443 and the internet | a container run by hand, or a step of the household job's build, reaching the router, the NAS or Proxmox | `validate.sh`'s walk of the output chain, by the account's UID. Root's Podman runs nothing here, and the forward chain gives its `podman0` no way out. Under Docker, `docker0` was held to `DNS_SERVERS` and the internet, run with it simulated in scratch namespaces (AGENTS.md section 8) |
| The Pi's 443, from the five Authentik clients' fixed addresses alone | any other container reaching Traefik. The exception drifting to a container Podman addressed, or outliving the service it was for | `validate.sh` ties each fixed address to the firewall both ways, reading the rules as nft lists them, and the exception to exactly the Authentik clients. Smoke test: each client fetches its own discovery document from inside, Actual's address reaches no internet, and a dynamic address is refused the Pi's 443 |
| Monica's and Nametag's mail, from their three fixed addresses: public 465 and 587, and DNS | the mail exception widening to the web, or to home, or to every container on `personal_ingress` | `validate.sh` refuses another port, in `.env` or in the firewall's exception, or a mail server written as a private address, and fails any accept towards the LAN from a network but `personal_direct` that names no fixed source. Smoke test: from inside both, a name resolves, the trace host and the Pi's 443 do not open, and with `smtp` the mail server does |
| Inter-container traffic dropped on `personal_direct` and `personal_ingress`, inside the account's namespace | a neighbour reaching Wallos's php-fpm on 9000, or any other app's port, across the bridge, which Podman has no option against | `validate.sh` ties the `icc` column to the namespace template's drops both ways. Smoke test: a probe on each opens none of its neighbours' ports, each of which answers the account's namespace itself |
| Databases and cache on internal networks, publishing nothing. Valkey's password | another app, or the LAN, reaching a database | `validate.sh` refuses a database or cache on a network that is not internal, or publishing. Smoke test: each answers its own network alone, and Valkey answers `PING` with `NOAUTH` |
| Undeclared bridges dropped | a container on a network nobody declared | `validate.sh` compares the stacks, `PERSONAL_NETWORKS` and the template. It reads both drops too, each naming exactly `LAN_IF` and the five bridges, with nothing ahead that would hand an undeclared bridge the LAN. Smoke test probes every declared network |
| `cap_drop: ALL`, `no-new-privileges`, an account per service, read-only roots | privilege gained after start, raw sockets on a shared bridge and a container writing as another's account | `validate.sh` holds `cap_add` to Wallos's six and linkding's five, `user:` to each service's account and every mount to its tree. Read in each running container's `/proc` (AGENTS.md section 8) |
| Each published port the account's relay alone, and every container's resolvers `DNS_SERVERS`, with no network a name service | another listener taking a port the Pi is admitted to. A container resolving through a resolver of Podman's, past the firewall | `host-prep.sh` writes the account's Podman settings whole, and makes every network with no name service. Smoke test: every published port is held by the account's relay, and a dynamic address on `personal_ingress` resolves nothing |
| Monica's mail on 465 with `ssl` | the mail account's password, and the mail, sent in clear where a server's STARTTLS offer is missing or stripped, as 587 allows | `.env.example` ships it, and `validate.sh` notes 587. On 587 a stand-in server offering no STARTTLS received the password in clear (AGENTS.md section 7, item 10) |
| Firewall compared live and at boot, not by file alone | a rule deleted from the running table reading as correct. A next boot that loads no table, or whose stop flushes the whole ruleset. A file that loads a table beside this one, or flushes or deletes netavark's | `firewall.sh --check` and the smoke test. `validate.sh` reads the file's statements, and lists the tables nft makes of it |
| Firewall values checked where they are applied | a second Pi, a wide admin range or a Pi or resolver at an unspecified, loopback, link-local or reserved address or inside the containers' range. `make firewall`, which skips `validate.sh`, would carry it into the ruleset | `firewall.sh` and `proxmox-firewall.sh` refuse them before they render (`firewall_values` in `scripts/lib.sh`) |
| `.env` and the archives encrypted, the copy off the VM by a key that cannot delete | the sign-in secrets and the finances in the clear on the disk or a provider's. Root on a compromised VM deleting the copies | `validate.sh` requires `BACKUP_AGE_RECIPIENT` and checks its checksum. `backup.sh` fails a night it could not encrypt `.env`, writing the archive with the variable names alone. `backup-push.sh` fails a key that deletes its probe |
| `.env` readable by its owner alone, mode 600 | every local account reading every secret in it, once a restore decrypted with a redirect, or a copy, has left it at the umask | `validate.sh` fails any other mode. The env step, which `make reload` runs before it, sets 600 again |

Every check `validate.sh` and `smoke.sh` make in this table was made to fail
on purpose (AGENTS.md section 3, invariant 14). docs/records.md records what
was run, against what, and what it showed.

## Why the apps keep their own sign-ins

From the VM, the Pi is one address, and it stands for more than Traefik.
wg-easy masquerades every WireGuard peer to `PI_LAN_IP` before it reaches the
LAN, and Podman masquerades the Pi's containers. A request that reached
`http://192.168.0.23:5006` directly from either would arrive from the same
source as one Traefik forwarded after Authentik approved it.

So forward authentication is not the only lock, and each app keeps a sign-in
of its own behind it: Actual, Ghostfolio, Wallos, linkding and Nametag
through Authentik again, by their own OpenID clients, Monica by its own
password and second factor, openGym by each partner's passkey, and Inbox
Zero by Google, for the addresses `INBOX_ZERO_ALLOWED_EMAILS` lists. None
trusts a header naming the user, which anything on the Pi could send:
linkding's header sign-in and Actual's are off, and `validate.sh` holds them
off. And the gateway closes the gap from its side as well, by dropping
WireGuard peers to every address at home, `VM_PERSONAL_HOST` and its SSH
included, so peers reach the stack through Traefik and nothing else.

## Sign-in through Authentik

- **The couple alone.** Every route's forward-auth application, and each of
  the five OpenID clients, admits the gateway's group `personal` and no
  other. An account joins it by hand in Authentik, never through an
  invitation, whose accounts land in `jellyfin-users` or another group
  marked for invitations, and which refuses `personal` whatever its mark, so
  a household member, or whoever holds a leaked invitation, reaches none of
  this. The gateway's administrators are not in it unless they are one of
  the couple, and then by an everyday account, never their `gateway-admins`
  one (docs/02-install.md, section 2). The household job's `actual-bot` has
  no Authentik account to put in it: `make household` makes it in Actual
  alone, and the gateway keeps its name by an account no one can sign in as
  (docs/06-household.md, section 3).
- **A second factor at every sign-in**, which the gateway's Authentik
  requires of every login. This VM relies on it and does not repeat
  it, but for Monica, whose own second factor each partner turns on.
- **Each client is the gateway's.** Its blueprint declares the ID, the
  scopes and the one redirect URI each may return to, matched exactly. Its
  `.env` holds the secret, copied here (docs/02-install.md, section 2, says
  where it comes from). The gateway's `make validate` compares the IDs, the
  secrets, the issuers and each app's own address with this directory. It
  also compares the redirect URI where an app's settings name it (Wallos's)
  and the scopes where they name them (Ghostfolio's, Wallos's and
  linkding's). Actual's scopes (built in as `openid email profile`) and
  Nametag's (`openid profile email`) are not read. Nametag's client applies
  only while the gateway's `.env` holds its secret, and is compared only
  then. Each app exchanges one code per sign-in from its server, then keeps
  its own session.
- **Addresses are vouched for by hand.** The clients' e-mail scope sends
  `email_verified` as the account's own attribute of that name, which an
  administrator sets once the address is known to be the partner's.
  Authentik's own scope sends `false` for everyone. Wallos links its shared
  account only to a verified address, and Nametag makes or finds an account
  only for one. linkding finds an account by address alone, so a household
  account that typed a partner's address at enrolment is kept out by the
  binding to `personal`, and could not be vouched for anyway.
- **What each app leaves open is shut, or behind forward auth.** Actual
  bootstraps a password when its first start cannot reach Authentik: it is
  given OpenID alone, and `make smoke` fails one that is not so. Ghostfolio's
  first account is its administrator, and its sign-up is open until switched
  off: both partners sign in, then it is switched off, which `make smoke`
  checks. Wallos's first registration is its account, made at once by the
  owner. Monica's first registration is its account too, and `/register`
  then answers 403. Until each is done, forward auth keeps every other LAN
  device and household account from getting there first.
- **No access log for the budget or the portfolio.** Actual's sign-in
  returns through `/openid-cb?token=<session token>`, and its sessions never
  expire. Ghostfolio's returns through `/<language>/auth/<token>`, valid 180
  days. Neither router on the Pi writes an access log, so neither token
  reaches the gateway's log, its archive or the copy off the Pi (the
  gateway's docs/decisions.md).

## Checking it from the LAN

The VM cannot test its own forward chain: it is the destination, and its own
connections are never forwarded. From any LAN machine that is not the Pi:

```bash
nc -vz -w3 192.168.0.23 5006    # Actual: must time out
nc -vz -w3 192.168.0.23 3333    # Ghostfolio: must time out
nc -vz -w3 192.168.0.23 8282    # Wallos: must time out
nc -vz -w3 192.168.0.23 9090    # linkding: must time out
nc -vz -w3 192.168.0.23 8181    # Monica: must time out
nc -vz -w3 192.168.0.23 8383    # openGym: must time out
nc -vz -w3 192.168.0.23 8484    # Inbox Zero: must time out
nc -vz -w3 192.168.0.23 8585    # Nametag: must time out
nc -vz -w3 192.168.0.23 22      # SSH: times out unless this machine is in ADMIN_SUBNET
ping -c2 -W2 192.168.0.23       # times out unless this machine is in ADMIN_SUBNET: Proxmox's firewall
curl -sI https://budget.${DOMAIN} # through the Pi: 302, on the way to Authentik's sign-in
```

From a WireGuard peer all of them must time out, SSH and ping included.
`https://budget.${DOMAIN}` must ask for Authentik, then refuse an account
outside `personal`.

## What remains

- **Direct egress is anything public.** A compromised Wallos, linkding or
  Ghostfolio cannot reach the LAN, and can still reach the internet on any
  port. With root on the VM it would meet Proxmox's firewall, which holds it
  to the same. Narrowing `personal_direct` to 443 would break the sources
  each fetches from. A container run by hand as the account, or a step of
  the household job's build, has the same reach, and the Pi's 443 besides.
- **Monica's mail on 587 is as safe as the server's STARTTLS offer.** Set
  to 587, Monica sends its password in clear to a server that offers no
  STARTTLS, or whose offer is stripped on the way. 465, the default, is TLS
  from the first byte.
- **Through the Pi's 443, the five Authentik clients are LAN clients.**
  From their fixed addresses, Traefik admits them to every route a LAN
  device reaches, each behind Authentik or a sign-in of its own. The
  gateway's recovery tools are the exception: Traefik's dashboard, which has
  no login, and AdGuard and wg-easy, which ask for no second factor, refuse
  this VM by its address with a 418, which `make smoke` checks.
- **Monica is unmaintained.** Its stored-injection holes stay open to
  whoever can write a contact, which is the two of you. Laravel 9 and, from
  2027, PHP 8.2 are past their security support. AGENTS.md section 5 has the
  way out.
- **Nametag goes where a partner points it, as far as the firewall lets
  it.** A signed-in partner can give it any server, private addresses
  included, for CardDAV, a webhook, ntfy, a browser's push service or a
  photo's URL, and it asks that server from the VM. Upstream refuses private
  addresses only in its hosted service. Here the firewall is the limit: the
  Pi's 443, where every route but Authentik's asks for a session Nametag does
  not hold, and public 465 and 587. So none of those features works, and
  none reaches the LAN. Putting Nametag on `personal_direct` would make them
  work and give a taken-over server the internet.
- **openGym sends no notifications.** Its server reaches nothing outside the
  VM, so the rest timer's alerts and the workout-day reminders it would push
  to each browser's push service fail where they are made. Putting it on
  `personal_direct` would deliver them, encrypted to each browser, and give
  a taken-over server a way to send both profiles' workouts anywhere public.
- **Ghostfolio's token sign-in still takes a token, on the VM.** Hidden, not
  removed. The gateway refuses its route with a 418 ahead of Ghostfolio's,
  and nothing else reaches Ghostfolio's port. So through the Pi a token
  signs nobody in. A route made around the gateway would let an account
  given a security token in its settings sign in with it round Authentik.
  None is made by default. Make none: `make smoke` fails one.
- **Up's fetch reaches the internet with the Up tokens.** Taken over, it
  could send the fed partners' Up transactions anywhere, though never their
  budgets, which it cannot reach. A token moves no money, but besides reading
  it can change a transaction's category and tags in Up, and Up's webhooks.
  The fetch sends GET requests alone. Revoke one in the Up app
  (docs/06-household.md, section 11).
- **The household job and Actual's owner read both budgets.** The job
  downloads both whole to copy shares between them, and an administrator can
  open every budget on the server. End-to-end encryption would keep them
  out, at the price of its passwords in `.env` (docs/06-household.md,
  section 3).
- **Inbox Zero hands the mail it reads to the model's provider.** Every mail
  a rule or the assistant considers goes to the provider `.env` names, with
  what looks like a credential or a card number masked by default. A mail
  is also an instruction the model may follow: a sender can write one meant
  for the assistant. What it could do with that is what Inbox Zero does,
  labels, archives, drafts, and a reply or a forward where a rule says so,
  never post the mail to an address on the internet, which is off at build.
  Read each rule the assistant proposes before saving it.
- **Inbox Zero holds a grant to each mailbox.** Google's `gmail.modify`
  reads, labels, archives and sends, never deletes outright, and its refresh
  token is encrypted in the database with `INBOX_ZERO_EMAIL_ENCRYPT_SECRET`,
  which the backup's copy of `.env` carries too. Revoke it at
  myaccount.google.com, under third-party connections, and the mailbox is
  out of reach. The relay's key pulls notifications for every mailbox and
  holds no grant to any: a notification names a mailbox and a history
  number, never mail.
- **A non-browser client has no way in.** linkding's extension and apps,
  Monica's CardDAV and CalDAV, Wallos's iCal feed, Nametag's phone apps and
  every app's API from outside a browser meet Authentik's sign-in page, and
  the gateway refuses Nametag's native sign-in outright, whose tokens would
  outlive the session that made them. No carve-out is made.
- **Every archive is on one disk** until `BACKUP_OFFBOX_REMOTE` is set,
  which `make validate` and `make smoke` say on every run.
- **Proxmox's firewall is copied by hand.** Nothing on the VM may write to the
  host, so the host's file can lag `.env`. `make smoke` fails a lag that moves
  the Pi, the resolvers or the VM's address. A changed `ADMIN_SUBNET` shows as
  SSH refused.
- **Images come from their publishers.** Every tag is exact, and a pin is
  moved by a decision (`make check-tags` reports drift). A publisher that
  re-pushes a tag is trusted to have pushed what it says.
