# AGENTS.md

Briefing for any LLM or engineer picking this project up. Read it before
changing anything. It records what exists and **why**, so that a decision
already argued through is not quietly reverted by a later change optimising
for something else. It follows the conventions of the media VM's
AGENTS.md, on whose stack this one is modelled, and of the gateway's,
which both serve.

---

## 1. The goal

The personal stack for one Proxmox VM on the LAN, behind the Raspberry Pi
that runs gateway/. The Pi terminates TLS, authenticates and routes.
This VM runs the couple's own apps: Actual Budget, Ghostfolio with its
Postgres and Valkey, Wallos, linkding, Monica with its MariaDB under a
profile, and the household ledger's job, which keeps the two partners'
private budgets agreeing on who owes whom.

The gateway's design assumes two things about the VM that only the VM can
enforce: that it answers the Pi and nothing else, and that what runs on it,
a container the stack's account starts by hand included, reaches nothing at
home but the resolvers and, from the addresses it fixes, Authentik. Both are
enforced here: by table inet personal on the VM and table inet
personal_netns inside the network namespace of the account the stack runs
as, whose models `validate.sh` walks before they are loaded (section 3,
invariant 16), and by Proxmox's firewall around it. Everything here is the
household's finances and their history, so a third concern runs through what
follows: each app's own way round Authentik is shut, and the data leaves the
VM only encrypted.

### Definition of done

- [x] Actual, Ghostfolio with its Postgres and Valkey, Wallos and linkding.
      Monica, its scheduler and its MariaDB behind the `people` profile.
      openGym, its web container and its server, behind the `gym` profile.
      Inbox Zero, its Postgres and Valkey, the bridge to its Valkey and the
      relay of Gmail's notifications, behind the `inbox` profile, an install
      of its own that `make inbox` turns on and off, its image built here. Every image pinned, every container with `no-new-privileges` and
      `cap_drop: ALL`, and none but Wallos and linkding adding a capability
- [x] Published ports admitted from the Pi only, in the VM's input chain,
      where the account's relay listens
- [x] Declared networks with pinned bridge names, undeclared bridges dropped,
      and inter-container traffic off on the two outward networks, by the
      namespace's table
- [x] Egress per network: the internet on `personal_direct`, nothing
      elsewhere, each exception keyed to a fixed address that `validate.sh`
      ties to the stack and the firewall both ways
- [x] Every route behind forward auth bound to the group `personal`.
      Actual, Ghostfolio, Wallos and linkding signing in through the
      gateway's OpenID clients, Monica by its own password and second
      factor. Each app's way round Authentik shut and checked daily. Run
      against stand-ins for Authentik, not Authentik itself (section 7)
- [x] One Wallos account for the couple, by a claim the gateway gives both
      partners alike, run end to end against a stand-in identity provider
      (section 8)
- [x] The household ledger: its model converged on both budgets, the mirror,
      the zero-sum check and who owes whom, run against actual-server 26.9.0 <!-- not a pin -->
      and again at 26.10.0, 26.11.0 and 26.12.0 (section 8). The job's own
      account, the budgets it makes and hands over, and 2Up's joint
      budget, run against actual-server 26.12.0, not on the VM (section 7,
      items 42, 43)
- [x] Each mirror run first splits, as rule S or G would, every shared
      purchase categorised or tagged `#theirs` after its import, which
      Actual's rules never see. Tested against actual-server 26.9.0, the <!-- not a pin -->
      gap reproduced before the fix, and the gap's standing check holding
      at 26.10.0, 26.11.0 and 26.12.0 (section 8)
- [x] Secrets generated once and never replaced over a database bound to
      them
- [x] Nightly consistent backup, SQLite, Postgres and MariaDB each through
      its own engine, every owner recorded. A weekly drill that loads every
      dump. A restore that puts every owner back as it was
- [x] `.env` in every archive only encrypted, to a recipient `validate.sh`
      requires. An off-VM copy encrypted whole, by a key the push proves
      cannot delete, run against rclone's local backend, not a provider
      (section 7)
- [x] Proxmox's firewall around the VM, printed from `.env` and walked by
      `validate.sh`. Not run on a Proxmox host (section 7)
- [x] `validate.sh` and `smoke.sh`, each check seen to fail but the smoke
      branches section 7, item 31, lists (section 8)
- [x] No container reaches a published port at `VM_PERSONAL_HOST`: asked for
      there, it meets the namespace's own copy of that address, where nothing
      listens, which `smoke.sh` probes
- [ ] Installed and run whole under Podman in a stand-in house, as
      `personal` itself. Under Docker it was: every egress class, the LAN's
      way in, each sign-in, the ledger, a backup, the drill and a restore
      (section 8). Not on a VM, and with no systemd, Proxmox or Authentik
      (section 7)
- [x] What the account starts outside the declared networks held to the
      resolvers, the Pi's 443 and the internet, by its UID. Monica's mail on
      465 by default (section 5)
- [x] Up's feed: each fed partner's settled Up transactions fetched by
      `up-fetch` on `personal_direct`, which holds no way into Actual, and
      imported by the job, which holds no Up token (invariant 18). Run end to
      end against a stand-in for Up's API and
      actual-server 26.10.0 to <!-- not a pin --> 26.12.0, from source and
      through the image (section 8), and not against Up itself (section 7,
      item 38)

---

## 2. Architecture

```
Pi (PI_LAN_IP) ──► VM_PERSONAL_HOST:<port> ──► table inet personal, input
                                                 │ from @pi to a published port: accept
                                                 │ anything else from LAN_IF: drop
                                                 ▼ the account's relay, into its namespace,
                                                   where table inet personal_netns decides
                 ┌───────────────────────────────┴──────────────────────────┐
                 ▼                                                          ▼
 personal_direct, icc off                               personal_ingress, icc off
 linkding 172.29.1.11  wallos 172.29.1.12               actual 172.29.2.10
 ghostfolio 172.29.1.13  up-fetch, run only             monica 172.29.2.14
                                                        monica-scheduler 172.29.2.15
                 │                                      nametag 172.29.2.16
                 │                                      opengym
                 │                                                          │
                 ▼ the internet, DNS_SERVERS,                               ▼ .10, .16: the Pi's 443
   .11 to .13: the Pi's 443, for Authentik            .14 to .16: public tcp 465 and 587,
   (no other address at home)                         and DNS_SERVERS, ✗ nothing else

 personal_folio (internal): ghostfolio, ghostfolio-db, ghostfolio-cache.
 personal_people (internal): monica, monica-scheduler, monica-db.
 personal_apps (internal): actual, and the household job while it runs.
 personal_gym (internal): opengym, opengym-api.
 personal_inbox (internal): inbox-zero, inbox-zero-db, inbox-zero-cache,
   inbox-zero-kv, inbox-zero-relay. inbox-zero and its relay are on
   personal_direct too, from dynamic addresses: Gmail, Google's sign-in,
   the model and Pub/Sub, pulled.
 personal_circle (internal): nametag, and nametag-db at 172.29.8.10.
 the account's own sockets: an ad hoc podman run, and the household job's
   build, through pasta, held by table inet personal's output chain to
   DNS_SERVERS, the Pi's 443 and the internet, and no other address at home.
```

| Network | Bridge | Subnet, dynamic range | Internal | ICC | Egress the firewall allows |
|---|---|---|---|---|---|
| `personal_direct` | `pers-direct` | 172.29.1.0/24, .128/25 | no | off | the internet, up-fetch's Up API among it, from a dynamic address while it runs, and DNS to `DNS_SERVERS`. The Pi's 443 from linkding's, Wallos's and Ghostfolio's fixed addresses alone, and no other address at home |
| `personal_ingress` | `pers-ingress` | 172.29.2.0/24, .128/25 | no | off | none, but the Pi's 443 from Actual's and Nametag's fixed addresses, and public tcp 465 and 587 and DNS to `DNS_SERVERS` from Monica's two and Nametag's: it exists so a container can publish a port, openGym's nginx's among them |
| `personal_apps` | `pers-apps` | 172.29.3.0/24, .128/25 | yes | on | none: Actual and the household job |
| `personal_folio` | `pers-folio` | 172.29.4.0/24, .128/25 | yes | on | none: Ghostfolio, its Postgres and its Valkey |
| `personal_people` | `pers-people` | 172.29.5.0/24, .128/25 | yes | on | none: Monica, its scheduler and its MariaDB |
| `personal_gym` | `pers-gym` | 172.29.6.0/24, .128/25 | yes | on | none: openGym's nginx and its server |
| `personal_inbox` | `pers-inbox` | 172.29.7.0/24, .128/25 | yes | on | none: Inbox Zero, its Postgres, its Valkey, the bridge and the relay |
| `personal_circle` | `pers-circle` | 172.29.8.0/24, .128/25 | yes | on | none: Nametag and its Postgres |

The eight rows are `PERSONAL_NETWORKS` in `scripts/lib.sh`, the fixed
addresses `PERSONAL_FIXED` there, and the ports each app publishes on
`VM_PERSONAL_HOST`, host to container, are Actual's 5006:5006, Ghostfolio's
3333:3333, Wallos's 8282:80, linkding's 9090:9090, Monica's 8181:80,
openGym's 8383:8080, Inbox Zero's 8484:3000 and Nametag's 8585:3000.

---

## 3. Invariants: do not break these

1. **Every published port binds to `VM_PERSONAL_HOST`, written
   `${VM_PERSONAL_HOST:?...}:HOST:CONTAINER`**, and only the input chain
   decides who reaches it. `validate.sh` fails a port on any other address,
   in any other form (which the gateway's parity cannot read) or published
   twice, and a `VM_PERSONAL_HOST` that is not a private LAN host's address
   or that sits inside `ADMIN_SUBNET` or `PERSONAL_RANGE`.
2. **A published port is the account's relay, admitted in `input` from the
   Pi alone.** Each is the account's own listener on `VM_PERSONAL_HOST`,
   which relays it into its container inside the account's namespace, so
   the VM forwards nothing, and its forward chain drops everything. This is
   the rootless form of the gateway's invariant 11, and of the media VM's 2,
   where the port is DNAT'd and filtered in `forward`. A container that asks
   for a published port at the VM's own address meets the namespace's own
   copy of that address, which pasta gives it, where nothing listens, so it
   goes round no forward authentication. `validate.sh` walks both tables and
   fails any flow from `LAN_IF` that reaches a published port from any
   address but the Pi's, and any the VM would route.
3. **Networks are external, declared once** in `PERSONAL_NETWORKS` in
   `scripts/lib.sh`, with the bridge names the firewall template names.
   Every service declares its networks. The project's default network is an
   undeclared bridge, and is dropped. No network has a name service: each
   backend is found by a hosts line at its fixed address (invariant 6).
   `validate.sh` compares the list with the stacks, the templates and the
   networks the account's Podman holds, and `host-prep.sh` recreates one
   that differs while nothing is attached.
4. **Inter-container traffic is off on `personal_direct` and
   `personal_ingress`**: Podman has no option against it, so table inet
   personal_netns drops each bridge's traffic to itself, with `br_netfilter`
   loaded, which the namespace inherits. `validate.sh` ties the `icc` column
   to the namespace template's drops both ways. `smoke.sh` probes every
   neighbour's port, Wallos's unpublished 9000 included, from a dynamic
   address.
5. **Every exception in the firewall is keyed to a fixed address**, below
   its network's dynamic range, set by the service's `ipv4_address`,
   declared in `PERSONAL_FIXED` and written literally in the namespace's
   template.
   `validate.sh` ties the three together both ways, reading the template as
   nft lists it, holds the exception to the Pi's 443 to the five apps
   that sign in through Authentik, and fails any accept towards the LAN,
   from a network other than `personal_direct`, that names no fixed source
   address. `smoke.sh` proves each from inside the container that holds it.
6. **No network has a name service, and the Pi is admitted before the
   relay.** Each network is made with no name service, so each container
   asks `DNS_SERVERS` itself, from its own address, where the namespace's
   table judges it, and finds its backend by a hosts line at the backend's
   fixed address. Podman's aardvark-dns would answer NXDOMAIN for every
   outside name on an internal network, and resolve the rest from the
   host's own namespace, where no table sees who asked, so every network
   could resolve. The account's relay takes each connection to a published
   port, so its container sees the relay's address, and only the VM's input
   chain sees the Pi. `smoke.sh` fails a dynamic address on
   `personal_ingress` that resolves.
7. **Each app's sign-in is pinned in its stack file**, never left to its UI
   or its defaults. `validate.sh` holds every pinned setting to its value
   (`PINS` in its invariants) and refuses `LD_SUPERUSER_*`. `smoke.sh` reads
   what each app does with them, daily: Actual bootstrapped with OpenID
   alone and no password in its account database, Ghostfolio's sign-up and
   token sign-in off, Wallos with no password field, no linkding account
   with a usable password, Monica's sign-up closed and its links its own.
8. **Every database is dumped, never tarred.** `PERSONAL_DATABASES` in
   `scripts/lib.sh` names each server, and `EXCLUDES` in `scripts/backup.sh`
   leaves its data directory out of the archive. `validate.sh` ties the
   list to the stack both ways, to `EXCLUDES` and to each server's data
   directory at `CONFIG_ROOT/<service>`, and requires Postgres and MariaDB
   each pinned at one tag, read from the `image:` lines as the drill reads
   them. `backup.sh` fails a server that is not running while it has no
   profile or its profile is on.
9. **Every tree under `CONFIG_ROOT` has a declared owner**: `PUID:PGID` for
   `personal_dirs`, the image's own account for `PERSONAL_IMAGE_OWNED`
   (33:33 for linkding and Monica). Every bind mount under `CONFIG_ROOT` is
   one of them, written by a container that runs as its owner, and a
   restore puts each file's owner back as recorded, never with
   `chown -R`. `validate.sh` holds each service's `user:` to `RUNS_AS` and
   each mount to its tree. The drill fails an archive whose `OWNERS` does
   not match its snapshots.
10. **Actual's server, `@actual-app/api` and the household job's image move
    together**: the `actual-server` pin, `package.json`, `package-lock.json`
    and the `personal-household:<version>` tag are one version.
    `validate.sh` and `check-tags.sh` both fail them apart.
11. **`jobs` is run-only.** Its two services, the household job and Up's
    fetch, are never started by `up`: never in `COMPOSE_PROFILES`,
    `restart: "no"`, no ports. The job on internal networks alone, the
    fetch on `personal_direct` alone (invariant 18). `validate.sh` checks
    all four.
12. **`.env` is never committed, never archived in plaintext**, and holds
    plain `KEY=value` lines only. `load_env` parses it literally, never by
    sourcing it. Every archive carries it encrypted to
    `BACKUP_AGE_RECIPIENT`, which `validate.sh` requires. `backup.sh` fails
    a night it could not encrypt it, after writing the archive with the
    variable names alone.
13. **Never `nft flush ruleset`.** netavark's rules are in a table of its
    own, inside the account's namespace beside table inet personal_netns.
    `firewall.sh` replaces table inet personal and that one, and nothing
    else, and restores only the VM's on revert. Its drop-in stops
    `nftables.service` with a delete of this table alone. `validate.sh`
    reads the rendered file's statements as nft's scanner does and fails
    any but `table inet personal`, `delete table inet personal` and then the
    table, and fails any table nft makes of the file beside this one: a
    flush, or a delete of another table, leaves nothing nft lists.
14. **A check must be able to fail.** Every check in `validate.sh` and
    `smoke.sh` was made to fail on purpose (section 8), but the smoke
    branches section 7, item 31, lists, which were read and not driven. A
    check that cannot run says so and does not count as a pass.
15. **Proxmox's firewall around the VM drops by default both ways, ends each
    way in a drop of its own, and lists the internet it grants**, rendered
    from `.env` by `proxmox_firewall` in `scripts/lib.sh` alone, byte for
    byte as the media VM's for the same values. `validate.sh` walks it,
    at the ports the stacks publish and every port a rule names as well as a
    fixed set, from and to every address a rule names, at its edges and in
    its own family, IPv6 included, as well as a fixed few, a second time
    with both policies read as ACCEPT, and holds its internet to the
    complement of table inet personal's private set. `smoke.sh` fails while
    the host does not enforce it.
16. **Both tables keep their model, which `validate.sh` walks** from the
    rendered templates as nft lists them in a scratch namespace, where each
    is the only table its file makes (invariant 13), every chain on a hook
    seeing each new connection, as the kernel evaluates them. table inet
    personal: the input chain drops by policy and accepts nothing but
    replies, loopback, the listed ICMP, DHCP's answer, SSH on `LAN_IF` from
    `@ssh_from`, which holds the Pi and `ADMIN_SUBNET` alone, and the Pi to
    the published ports. Nothing is routed. The output chain holds the
    account's UID to DNS through `@resolvers`, which is `DNS_SERVERS`, the
    Pi's 443 and the internet, and nothing else at home. table inet
    personal_netns: `personal_direct` to `DNS_SERVERS` and the internet, and
    the Pi's 443 from the Authentik clients' addresses alone,
    `personal_ingress` to its three exceptions alone, the internal networks
    nothing out, no neighbour on an outward network, nothing across
    networks, and an undeclared bridge, Podman's `podman0` among them,
    nothing. Invariant 5 holds each exception's source. `firewall.sh
    --check` compares the loaded tables with whatever the templates say and
    `smoke.sh` cannot see the LAN's side from the VM, so without this an edit
    that let the LAN or SSH in would pass every check here and meet
    Proxmox's firewall alone (section 7, item 32).
17. **The household job changes no transaction but its own, and writes them
    only through the awaited `transactions-batch-update`.** Beside the model
    `make household` converges (the IOU account, the `Shared` group and
    rules S, G and T, the accounts `.env` names, made empty, the `Joint`
    category and the joint budget's `Contributions`, and a budget a partner
    lacks, made and handed to them), it adds, changes and deletes, in an IOU
    account, only rows whose import ID starts `mirror:`, dated on or after
    `HOUSEHOLD_SINCE`. In the budget a share comes from, it writes only the
    import IDs of a shared purchase's split lines, and the split rule S or G
    would have made of a whole purchase they never saw: on an account
    `HOUSEHOLD_<X>_ACCOUNTS` lists, dated on or after `HOUSEHOLD_SINCE`, in
    a `Shared` category without `#theirs` or tagged `#theirs`. Never a
    split, a split's line, a transfer, a starting balance, a zero amount, or
    a row in the IOU account. Never the API's `updateTransaction` on a
    split, which lost a line's transfer until 26.11.0
    (actualbudget/actual#9104). Up's feed imports into the accounts
    `HOUSEHOLD_<X>_UP_ACCOUNTS` maps, and the joint budget's, through
    Actual's own import, which gives a row typed by hand, or a transfer's
    far side, the matching transaction's ID, and stamps those accounts'
    split lines (invariant 18), with a starting balance only in an account
    that holds nothing yet. The harness in `tools/household/test` holds each
    against actual-server 26.12.0, the rows it must leave alone among them
    (section 5).
18. **Up's feed is split by what each half holds, and `validate.sh` holds
    the split.** `up-fetch` is the household job's own image, never
    pulled, with `node /app/src/up-fetch.js` as its entrypoint, on
    `personal_direct` alone, mounting `CONFIG_ROOT/household/feeds` at
    `/feeds` and nothing else, on a read-only root, and given no
    `HOUSEHOLD_TOKEN`, `ACTUAL_SERVER_URL` or budget password. The job,
    also read-only, is given no Up token. An `up-fetch` that reached Actual
    or held its token would put both budgets one hop from the internet. A
    job holding an Up token would put that token one hop from Actual's
    compromise. The feed imports settled transactions alone, never one
    whose Up ID the account already holds, deleted or not, and stamps every
    split line in a fed account that an import could merge into, first.
    `tools/household/test/up.test.mjs` holds each.

---

## 4. Relationship to the gateway

This directory began as a repository of its own for this VM on
2026-10-09, on the media VM's model, at the same time as apps/ and the
gateway's side of both, and joined the estate's one repository on
2026-11-06. The gateway points here, as it does to media/ and apps/, and
compares what it must agree with from its own `validate.sh` whenever this
directory sits beside it, as in a full clone (`PERSONAL_REPO`, default
`../personal`,
its invariant 16).

The contract, all of it:

- `VM_PERSONAL_HOST`, `PI_LAN_IP`, `ADMIN_SUBNET` and `DOMAIN` mean the same
  thing in both `.env` files, and the gateway's `PERSONAL_PROFILES` is this
  `.env`'s `COMPOSE_PROFILES`, so its Uptime Kuma waits for Monica while
  `people` is off, for openGym while `gym` is, and for Inbox Zero while
  `inbox` is. The router reserves `VM_PERSONAL_HOST`, 192.168.0.23 in
  the examples, outside its DHCP pool (the gateway's docs/05-router.md).
- Each port the gateway routes to (5006, 3333, 8282, 9090, 8181, 8383 and
  8484)
  is published here on `VM_PERSONAL_HOST`, in short syntax. Its
  `personal.yaml.tmpl` has one router per Compose service here, named for
  it: `actual` at `budget.${DOMAIN}`, `ghostfolio` at `wealth.${DOMAIN}`,
  `wallos` at `subs.${DOMAIN}`, `linkding` at `links.${DOMAIN}`, `monica` at
  `people.${DOMAIN}`, `opengym` at `gym.${DOMAIN}` and `inbox-zero` at
  `inbox.${DOMAIN}`. Each router's health check, and its Uptime Kuma
  monitor keyed by the same name, asks the path the service's healthcheck
  here asks, read from `http://127.0.0.1:<container port><path>`:
  `/health`, `/api/v1/health`, `/health.php`, `/health`, `/login`,
  `/api/health` and `/api/health`. Inbox Zero's webhooks and scheduled
  routes are refused there, 418, as only its relay here calls them.
- Every route is on `chain-personal`, chain-household's composition
  (security-headers, lan-only, compress, authentik), and every application
  on it admits the group `personal` alone. Membership is given by hand in
  Authentik, never by an invitation, which lands in `jellyfin-users` or
  another group marked for invitations, and refuses `personal`.
  `personal` has no parent and no child. Administrators are not in it unless
  added like a partner. The gateway's `validate.sh` holds all of that (its
  invariant 14). A partner who administers the gateway is added by an
  everyday account, their `gateway-admins` account staying out
  (docs/02-install.md, section 2), which nothing checks.
- Five OpenID clients are the gateway's: its `access.yaml` declares `actual`,
  `ghostfolio`, `wallos`, `linkding` and `nametag`, each confidential,
  `authorization_code` alone, one strict redirect URI on its route
  (`/openid/callback`, `/api/auth/oidc/callback`, `/index.php`,
  `/oidc/callback/` and `/api/auth/callback/oidc`), the self-signed signing
  key, and bound to `personal` alone. Nametag's three entries apply only while
  the gateway's `.env` holds `NAMETAG_OIDC_CLIENT_SECRET`, so a gateway
  without it declares the other four and fails nothing. `<APP>_SSO_CLIENT_ID`
  here is fixed to the client's ID, and `<APP>_SSO_CLIENT_SECRET` here is its
  `<APP>_OIDC_CLIENT_SECRET`. The gateway's setup generates the five only when
  it first makes its `.env`. On a gateway already running the first four are
  added there by hand, each the output of its own `openssl rand -hex 32` (its
  PLAN.md, section 0, step 12), `make nametag` there makes Nametag's, and its
  `make reload` gives each to its client. Each issuer is
  `https://auth.${DOMAIN}/application/o/<client ID>/`, trailing slash
  included. Their scopes are upstream's `openid` and `profile`, the gateway's
  `Personal email`, whose `email_verified` is the account's own attribute of
  that name, set by an administrator, and for Wallos alone `wallos`, whose
  `wallos_account` is `household` for every member of `personal`. The
  gateway's `validate.sh` compares the IDs, the secrets, the slugs, the
  issuers and each app's own address with this directory's stacks and `.env`,
  Nametag's while its client applies, the redirect URI where an app's settings
  name it, Wallos's, and the scopes where they name them, Ghostfolio's,
  Wallos's and linkding's. Actual's, built in as `openid email profile`, are
  not read.
- Authentik is at `https://auth.${DOMAIN}`, on `chain-identity`, which
  admits `VM_PERSONAL_HOST` as a LAN address: the five clients' code
  exchanges arrive from there, each from its container's fixed address. The
  gateway requires a second factor on every Authentik login. This
  repository relies on it and does not repeat it.
- The gateway drops WireGuard peers' traffic to `VM_PERSONAL_HOST` on every
  port, SSH included, as to every private address, because from here a peer
  is indistinguishable from Traefik. A peer reaches the stack through
  Traefik alone.
- `DOMAIN` is the gateway's private zone, published nowhere. The gateway
  publishes nothing to the internet but WireGuard, so every URL in these
  docs works on the LAN or through the tunnel only.
- The Pi answers every LAN host on 80, and its Squid refuses every
  destination at home. `smoke.sh` proves Proxmox's firewall around this VM
  by the first, the Pi's 80 timing out for this VM alone, and that firewall
  grants the VM 3128 on the strength of the second.
- The gateway's recovery tools, Traefik's dashboard, AdGuard and wg-easy,
  answer the LAN with no second factor, and refuse `VM_PERSONAL_HOST` by its
  address: its `recovery-refused` answers 418 at `traefik.`, `dns.` and
  `vpn.${DOMAIN}`, which `smoke.sh` checks from here, and its firewall drops
  the VM from the Pi's SSH and wg-easy's API.
- Actual's sign-in returns through `/openid-cb?token=<session token>` and
  Ghostfolio's through `/<language>/auth/<token>`. The gateway's Vector
  blanks both in its off-box copy of the access log. Its local log and that
  log's archive keep them (section 7). From 5.8.4, Wallos's sign-out sends
  the ID token to Authentik's end-session endpoint as `id_token_hint`, which
  that copy blanks too from 2026-10-22 (section 7, item 15).

---

## 5. Decisions already made: do not silently revert

Each decision, why it stands and what a naive change would break is now
[docs/decisions.md](docs/decisions.md), one row each, under this number, so
a reference to section 5 reads there. Before changing a component, search
that page for its name and read every row that names it: a change to
behaviour a row describes updates that row in the same commit.

---

## 6. Conventions

- **Comments** convey intent. No narration of what a line obviously does.
- **Australian English** in prose, and the estate's typography (the root
  AGENTS.md, section 5): no dash between clauses, a spaced hyphen
  included, no semicolon and no section sign, with "section N" spelled
  out.
  Docs refer to docs as plain paths, `docs/01-proxmox.md, section 6`.
- **Pins** are exact releases. `make check-tags` reports drift, including
  across tag shapes, and the household lockstep. Holds live in `HELD` in
  `check-tags.sh`, within a release line, beside the pin and in section 5.
  `validate.sh` refuses a tag that names less than a whole release, three
  version parts or Postgres's two, an image without `docker.io/` or
  `ghcr.io/`, and a household job built `FROM` anything less.
- **Option names** are verified against the pinned release's source, not
  memory. Each row above names the file or the run it came from.
- **Secrets** come from `.env` only, never a stack file or template.
- **Optional services** are Compose profiles, never commented out, each
  service under one at most. A job that only ever runs is a profile in
  `RUN_ONLY_PROFILES`.
- **Every address, network and database is declared once**, in
  `scripts/lib.sh`, and the stacks, the firewall template, `backup.sh`,
  `restore.sh`, `host-prep.sh`, `validate.sh` and `smoke.sh` read it there.
- **A setting `validate.sh` pins** (`PINS`, `CAP_ADD`, `RUNS_AS`) changes
  there in the same commit as the stack file, with its reason in section 5.
- **Scripts**: `setup.sh` is the install order and the only place it exists.
  A script is a step, a unit `schedule.sh` installs or a make target, which
  `validate.sh` checks of every one but `lib.sh` and `render.sh`.

### Workflow for any change

```bash
make validate     # the gate
make up
make smoke
```

A change to a published port, a health path, a sign-in setting or a shared
value: run the gateway's `make validate` with this directory beside it as
well. A change under `tools/household`, or a move of Actual's pin:
`cd tools/household && npm ci && npm test` (docs/06-household.md,
section 9).

---

## 7. Known gaps

The known gaps, open and closed, are now [docs/gaps.md](docs/gaps.md),
numbered as they were, so a reference to an item of section 7 reads there.
Read the open ones before changing what they name.

---

## 8. What was run, and what it showed

The records of what was run and what it showed, from the first stand-in of
the house to the pin moves of 2026-11-06, are now
[docs/records.md](docs/records.md), verbatim and in the order they were
written, so a reference to section 8 reads there. New records go at its end.
This file keeps what is true now.
