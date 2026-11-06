# AGENTS.md

Briefing for any LLM or engineer picking this project up. Read it before
changing anything. It records what exists and **why**, so that a decision
already argued through is not quietly reverted by a later change optimising
for something else. It follows the conventions of selfhost-media's
AGENTS.md, on whose stack this one is modelled, and of selfhost-gateway's,
which both serve.

---

## 1. The goal

The personal stack for one Proxmox VM on the LAN, behind the Raspberry Pi
that runs selfhost-gateway. The Pi terminates TLS, authenticates and routes;
this VM runs the couple's own apps: Actual Budget, Ghostfolio with its
Postgres and Valkey, Wallos, linkding, Monica with its MariaDB under a
profile, and the household ledger's job, which keeps the two partners'
private budgets agreeing on who owes whom.

The gateway's design assumes two things about the VM that only the VM can
enforce: that it answers the Pi and nothing else, and that what runs on it,
a container started by hand on Docker's default bridge included, reaches
nothing at home but the resolvers and, from the addresses it fixes,
Authentik. Both are enforced here, each twice: by table inet personal on the
VM, whose shape `validate.sh` holds before it is loaded (section 3,
invariant 16), and by Proxmox's firewall around it. Everything here is the
household's finances and their history, so a third concern runs through what
follows: each app's own way round Authentik is shut, and the data leaves the
VM only encrypted.

### Definition of done

- [x] Actual, Ghostfolio with its Postgres and Valkey, Wallos and linkding;
      Monica, its scheduler and its MariaDB behind the `people` profile;
      openGym, its web container and its server, behind the `gym` profile;
      every image pinned, every container with `no-new-privileges` and
      `cap_drop: ALL`, and none but Wallos and linkding adding a capability
- [x] Published ports admitted from the Pi only, filtered in `forward`
- [x] Declared networks with pinned bridge names; undeclared bridges
      dropped; inter-container traffic off on the two outward networks, by
      Docker's option and by the firewall
- [x] Egress per network: the internet on `personal_direct`, nothing
      elsewhere, each exception keyed to a fixed address that `validate.sh`
      ties to the stack and the firewall both ways
- [x] Every route behind forward auth bound to the group `personal`;
      Actual, Ghostfolio, Wallos and linkding signing in through the
      gateway's OpenID clients, Monica by its own password and second
      factor; each app's way round Authentik shut and checked daily. Run
      against stand-ins for Authentik, not Authentik itself (section 7)
- [x] One Wallos account for the couple, by a claim the gateway gives both
      partners alike, run end to end against a stand-in identity provider
      (section 8)
- [x] The household ledger: its model converged on both budgets, the mirror,
      the zero-sum check and who owes whom, run against actual-server 26.9.0
      and again at 26.10.0 and 26.11.0 (section 8); the bot's own sign-in run
      against a stand-in for Authentik, not Authentik itself (section 7)
- [x] Each mirror run first splits, as rule S or G would, every shared
      purchase categorised or tagged `#theirs` after its import, which
      Actual's rules never see; tested against actual-server 26.9.0, the
      gap reproduced before the fix, and the gap's standing check holding
      at 26.10.0 and 26.11.0 (section 8)
- [x] Secrets generated once and never replaced over a database bound to
      them
- [x] Nightly consistent backup, SQLite, Postgres and MariaDB each through
      its own engine, every owner recorded; a weekly drill that loads every
      dump; a restore that puts every owner back as it was
- [x] `.env` in every archive only encrypted, to a recipient `validate.sh`
      requires; an off-VM copy encrypted whole, by a key the push proves
      cannot delete, run against rclone's local backend, not a provider
      (section 7)
- [x] Proxmox's firewall around the VM, printed from `.env` and walked by
      `validate.sh`; not run on a Proxmox host (section 7)
- [x] `validate.sh` and `smoke.sh`, each check seen to fail but the smoke
      branches section 7, item 31, lists (section 8)
- [x] No container reaches a published port at `VM_PERSONAL_HOST`: the
      forward chain drops every DNAT'd connection but the Pi's, which
      `firewall.sh` and `validate.sh` require and `smoke.sh` probes; run in
      stand-ins, not on the VM (section 7, item 1)
- [x] Installed and run whole in a stand-in house, as `personal` itself:
      every egress class, the LAN's way in, each sign-in, the ledger, a
      backup, the drill and a restore (section 8); not on a VM, and with no
      systemd, Proxmox or Authentik (section 7)
- [x] `docker0` held to `personal_direct`'s rule, the resolvers and the
      internet; `daemon.json` merged, never replaced; Monica's mail on 465
      by default (section 5)
- [x] Up's feed: each fed partner's settled Up transactions fetched by
      `up-fetch` on `personal_direct`, which holds no way into Actual, and
      imported by the job, which holds no Up token (invariant 18); run end to
      end against a stand-in for Up's API and actual-server 26.10.0 and
      26.11.0, from source and through the image (section 8); not against Up
      itself (section 7, item 38)

---

## 2. Architecture

```
Pi (PI_LAN_IP) ──► VM_PERSONAL_HOST:<port> ──► table inet personal, forward
                                                 │ DNAT'd from @pi: accept
                                                 │ anything else from LAN_IF: drop
                                                 │ any other DNAT'd, a container's: drop
                 ┌───────────────────────────────┴──────────────────────────┐
                 ▼                                                          ▼
 personal_direct, icc off                               personal_ingress, icc off
 linkding 172.29.1.11  wallos 172.29.1.12               actual 172.29.2.10
 ghostfolio 172.29.1.13  up-fetch, run only             monica 172.29.2.14
                                                        monica-scheduler 172.29.2.15
                 │                                      opengym
                 │                                                          │
                 ▼ the internet; DNS_SERVERS;                               ▼ .10: the Pi's 443
   .11 to .13: the Pi's 443, for Authentik            .14, .15: public tcp 465 and 587,
   (no other address at home)                         and DNS_SERVERS; ✗ nothing else

 personal_folio (internal): ghostfolio, ghostfolio-db, ghostfolio-cache.
 personal_people (internal): monica, monica-scheduler, monica-db.
 personal_apps (internal): actual, and the household job while it runs.
 personal_gym (internal): opengym, opengym-api.
 docker0, Docker's default bridge: an ad hoc docker run, and the household
   job's build; DNS_SERVERS and the internet, as personal_direct, and no
   other address at home.
```

| Network | Bridge | Subnet, dynamic range | Internal | ICC | Egress the firewall allows |
|---|---|---|---|---|---|
| `personal_direct` | `pers-direct` | 172.29.1.0/24, .128/25 | no | off | the internet, up-fetch's Up API among it, from a dynamic address while it runs; DNS to `DNS_SERVERS`; the Pi's 443 from linkding's, Wallos's and Ghostfolio's fixed addresses alone; no other address at home |
| `personal_ingress` | `pers-ingress` | 172.29.2.0/24, .128/25 | no | off | none, but the Pi's 443 from Actual's fixed address, and public tcp 465 and 587 and DNS to `DNS_SERVERS` from Monica's two: it exists so a container can publish a port, openGym's nginx's among them |
| `personal_apps` | `pers-apps` | 172.29.3.0/24, .128/25 | yes | on | none: Actual and the household job |
| `personal_folio` | `pers-folio` | 172.29.4.0/24, .128/25 | yes | on | none: Ghostfolio, its Postgres and its Valkey |
| `personal_people` | `pers-people` | 172.29.5.0/24, .128/25 | yes | on | none: Monica, its scheduler and its MariaDB |
| `personal_gym` | `pers-gym` | 172.29.6.0/24, .128/25 | yes | on | none: openGym's nginx and its server |

The six rows are `PERSONAL_NETWORKS` in `scripts/lib.sh`, the fixed
addresses `PERSONAL_FIXED` there, and the ports each app publishes on
`VM_PERSONAL_HOST`, host to container, are Actual's 5006:5006, Ghostfolio's
3333:3333, Wallos's 8282:80, linkding's 9090:9090, Monica's 8181:80 and
openGym's 8383:8080.

---

## 3. Invariants - do not break these

1. **Every published port binds to `VM_PERSONAL_HOST`, written
   `${VM_PERSONAL_HOST:?...}:HOST:CONTAINER`**, and only the forward chain
   decides who reaches it. `validate.sh` fails a port on any other address,
   in any other form - which the gateway's parity cannot read - or published
   twice, and a `VM_PERSONAL_HOST` that is not a private LAN host's address
   or that sits inside `ADMIN_SUBNET` or `PERSONAL_RANGE`.
2. **A published port is filtered in `forward`, never in `input`.** Docker
   DNATs it before routing, so it never reaches `input`: a rule there reads
   as protection and enforces nothing. This is the gateway's invariant 11,
   and selfhost-media's 2. After the Pi's accept and the LAN's drop, the
   chain drops every other DNAT'd connection, unconditionally and before
   anything else accepts: a container that opens a port at the VM's own
   address is DNAT'd and forwarded from its bridge like the Pi's, and
   Docker accepts it from any bridge, round the gateway's forward
   authentication. `firewall.sh` refuses to keep a ruleset without that
   drop below the Pi's accept, and `validate.sh` fails it missing,
   narrowed, ahead of the Pi's accept, or behind any accept but one of
   replies alone (`ct state established,related`) and the `LAN_IF` rules:
   an accept of `ct state new` admits as much as one with no match.
3. **Networks are external, declared once** in `PERSONAL_NETWORKS` in
   `scripts/lib.sh`, with the bridge names the firewall template names.
   Every service declares its networks; Compose's project default network
   is an undeclared bridge, and is dropped. `validate.sh` compares the list
   with the stacks, the template and the networks Docker holds, and
   `host-prep.sh` recreates one that differs while nothing is attached.
4. **Inter-container traffic is off on `personal_direct` and
   `personal_ingress`, twice**: `host-prep.sh` makes both with
   `com.docker.network.bridge.enable_icc=false`, and table inet personal
   drops each bridge's traffic to itself. `validate.sh` ties the `icc`
   column to the template's drops both ways and to Docker's networks, and
   requires the option in `host-prep.sh`; `smoke.sh` probes every
   neighbour's port, Wallos's unpublished 9000 included, from a dynamic
   address.
5. **Every exception in the firewall is keyed to a fixed address**, below
   its network's dynamic range, set by the service's `ipv4_address`,
   declared in `PERSONAL_FIXED` and written literally in the template.
   `validate.sh` ties the three together both ways, reading the template as
   nft lists it, holds the exception to the Pi's 443 to the four apps
   that sign in through Authentik, and fails any accept towards the LAN,
   from a network other than `personal_direct`, that names no fixed source
   address; `smoke.sh` proves each from inside the container that holds it.
6. **`userland-proxy: false` and `dns: DNS_SERVERS` in `daemon.json`**,
   merged into it by `host-prep.sh`, which sets its own five keys whole,
   keeps every other key the owner set and refuses a file it cannot read
   (section 5). With the userland proxy, a connection arrives
   from the bridge's address instead of the Pi's, and the one accept in the
   forward chain stops matching. With no `dns` there, Docker's resolver asks
   the host's servers from the host's own namespace and table inet
   personal never sees a lookup, so every network could resolve. `smoke.sh`
   fails a running `docker-proxy`, and a dynamic address on
   `personal_ingress` that resolves.
7. **Each app's sign-in is pinned in its stack file**, never left to its UI
   or its defaults. `validate.sh` holds every pinned setting to its value
   (`PINS` in its invariants) and refuses `LD_SUPERUSER_*`; `smoke.sh` reads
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
   them; `backup.sh` fails a server that is not running while it has no
   profile or its profile is on.
9. **Every tree under `CONFIG_ROOT` has a declared owner**: `PUID:PGID` for
   `personal_dirs`, the image's own account for `PERSONAL_IMAGE_OWNED`
   (33:33 for linkding and Monica). Every bind mount under `CONFIG_ROOT` is
   one of them, written by a container that runs as its owner, and a
   restore puts each file's owner back as recorded, never with
   `chown -R`. `validate.sh` holds each service's `user:` to `RUNS_AS` and
   each mount to its tree; the drill fails an archive whose `OWNERS` does
   not match its snapshots.
10. **Actual's server, `@actual-app/api` and the household job's image move
    together**: the `actual-server` pin, `package.json`, `package-lock.json`
    and the `personal-household:<version>` tag are one version.
    `validate.sh` and `check-tags.sh` both fail them apart.
11. **`jobs` is run-only.** Its two services, the household job and Up's
    fetch, are never started by `up`: never in `COMPOSE_PROFILES`,
    `restart: "no"`, no ports; the job on internal networks alone, the
    fetch on `personal_direct` alone (invariant 18). `validate.sh` checks
    all four.
12. **`.env` is never committed, never archived in plaintext**, and holds
    plain `KEY=value` lines only; `load_env` parses it literally, never by
    sourcing it. Every archive carries it encrypted to
    `BACKUP_AGE_RECIPIENT`, which `validate.sh` requires; `backup.sh` fails
    a night it could not encrypt it, after writing the archive with the
    variable names alone.
13. **Never `nft flush ruleset`.** Docker's rules are in tables of their own.
    `firewall.sh` replaces table inet personal and nothing else, and
    restores only that table on revert; its drop-in stops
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
    byte as selfhost-media's for the same values. `validate.sh` walks it,
    at the ports the stacks publish and every port a rule names as well as a
    fixed set, from and to every address a rule names, at its edges and in
    its own family, IPv6 included, as well as a fixed few, a second time
    with both policies read as ACCEPT, and holds its internet to the
    complement of table inet personal's private set; `smoke.sh` fails while
    the host does not enforce it.
16. **table inet personal keeps its shape, which `validate.sh` reads** from
    the rendered template as nft lists it in a scratch namespace, where it
    is the only table the file makes (invariant 13). The input chain drops
    by policy and accepts nothing but replies, loopback, the listed ICMP,
    DHCP's answer and SSH on `LAN_IF` from `@ssh_from`, which holds the Pi
    and `ADMIN_SUBNET` alone; no chain jumps, and there is no
    third. The forward chain accepts the Pi's DNAT'd connections, `@pi`
    being `PI_LAN_IP` alone, and then drops everything else from `LAN_IF`,
    with no accept ahead of that drop that could take a LAN packet. What
    each declared bridge and `docker0` sends out of `LAN_IF` ends in a
    drop, of every private address from `personal_direct` and `docker0` and
    of everything from the rest, with nothing accepted ahead of it but DNS
    to `@resolvers`, which is `DNS_SERVERS`, a public address, from the rest
    on tcp 465 and 587 alone, and the Pi's 443, never from `docker0`; no
    verdict map, which it does not read, decides anywhere; a named set of
    interfaces, protocols, ports or states is read as able to hold anything,
    so it narrows no accept and stands for none of these drops; invariant 5
    holds each exception's source, which the shape leaves open.
    Both undeclared-bridge drops name exactly `LAN_IF` and the five
    bridges. `firewall.sh --check` compares the loaded table with whatever
    the template says and `smoke.sh` cannot see the LAN's side from the VM,
    so without this an edit that let the LAN or SSH in would pass every
    check here and meet Proxmox's firewall alone (section 7, item 32).
17. **The household job changes no transaction but its own, and writes them
    only through the awaited `transactions-batch-update`.** Beside the
    model `make household` converges - the IOU account, the `Shared` group
    and rules S, G and T - it adds, changes and deletes, in an IOU account,
    only rows whose import ID starts `mirror:`, dated on or after
    `HOUSEHOLD_SINCE`. In the budget a share comes from, it writes only the
    import IDs of a shared purchase's split lines, and the split rule S or
    G would have made of a whole purchase they never saw: on an account
    `HOUSEHOLD_<X>_ACCOUNTS` lists, dated on or after `HOUSEHOLD_SINCE`, in
    a `Shared` category without `#theirs` or tagged `#theirs`; never a
    split, a split's line, a transfer, a starting balance, a zero amount,
    or a row in the IOU account. Never the API's
    `updateTransaction` on a split (actualbudget/actual#9104). Up's feed
    imports into the accounts `HOUSEHOLD_<X>_UP_ACCOUNTS` maps, through
    Actual's own import, which gives a row typed by hand, or a transfer's
    far side, the matching transaction's ID, and stamps those accounts'
    split lines (invariant 18). The harness in `tools/household/test` holds
    each against actual-server 26.11.0, the rows it must leave alone among
    them (section 5).
18. **Up's feed is split by what each half holds, and `validate.sh` holds
    the split.** `up-fetch` is the household job's own image, never
    pulled, with `node /app/src/up-fetch.js` as its entrypoint, on
    `personal_direct` alone, mounting `CONFIG_ROOT/household/feeds` at
    `/feeds` and nothing else, on a read-only root, and given no
    `HOUSEHOLD_TOKEN`, `ACTUAL_SERVER_URL` or budget password; the job,
    also read-only, is given no Up token. An `up-fetch` that reached Actual
    or held its token would put both budgets one hop from the internet; a
    job holding an Up token would put that token one hop from Actual's
    compromise. The feed imports settled transactions alone, never one
    whose Up ID the account already holds, deleted or not, and stamps every
    split line in a fed account that an import could merge into, first;
    `tools/household/test/up.test.mjs` holds each.

---

## 4. Relationship to the gateway

This repository was made for this VM on 2026-10-09, on selfhost-media's
model, at the same time as selfhost-apps and the gateway's side of both. The
gateway points here, as it does to selfhost-media and selfhost-apps, and
compares what it must agree with from its own `validate.sh` when this
checkout sits beside it (`PERSONAL_REPO`, default `../selfhost-personal`;
its invariant 16).

The contract, all of it:

- `VM_PERSONAL_HOST`, `PI_LAN_IP`, `ADMIN_SUBNET` and `DOMAIN` mean the same
  thing in both `.env` files, and the gateway's `PERSONAL_PROFILES` is this
  `.env`'s `COMPOSE_PROFILES`, so its Uptime Kuma waits for Monica while
  `people` is off, and for openGym while `gym` is. The router reserves `VM_PERSONAL_HOST`, 192.168.0.23 in
  the examples, outside its DHCP pool (the gateway's docs/05-router.md).
- Each port the gateway routes to - 5006, 3333, 8282, 9090, 8181 and 8383 -
  is published here on `VM_PERSONAL_HOST`, in short syntax. Its
  `personal.yaml.tmpl` has one router per Compose service here, named for
  it: `actual` at `budget.${DOMAIN}`, `ghostfolio` at `wealth.${DOMAIN}`,
  `wallos` at `subs.${DOMAIN}`, `linkding` at `links.${DOMAIN}`, `monica` at
  `people.${DOMAIN}` and `opengym` at `gym.${DOMAIN}`. Each router's health
  check, and its Uptime Kuma monitor keyed by the same name, asks the path
  the service's healthcheck here asks, read from
  `http://127.0.0.1:<container port><path>`: `/health`, `/api/v1/health`,
  `/health.php`, `/health`, `/login` and `/api/health`.
- Every route is on `chain-personal`, chain-household's composition
  (security-headers, lan-only, compress, authentik), and every application
  on it admits the group `personal` alone. Membership is given by hand in
  Authentik, never by an invitation, whose group is `jellyfin-users`;
  `personal` has no parent and no child; administrators are not in it unless
  added like a partner. The gateway's `validate.sh` holds all of that (its
  invariant 14). A partner who administers the gateway is added by an
  everyday account, their `gateway-admins` account staying out
  (docs/02-install.md, section 2), which nothing checks.
- Four OpenID clients are the gateway's: its `access.yaml` declares
  `actual`, `ghostfolio`, `wallos` and `linkding`, each confidential,
  `authorization_code` alone, one strict redirect URI on its route -
  `/openid/callback`, `/api/auth/oidc/callback`, `/index.php` and
  `/oidc/callback/` - the self-signed signing key, and bound to `personal`
  alone. `<APP>_SSO_CLIENT_ID` here is fixed to the client's ID, and
  `<APP>_SSO_CLIENT_SECRET` here is its `<APP>_OIDC_CLIENT_SECRET`. The
  gateway's setup generates the four only when it first makes its `.env`;
  on a gateway already running they are added there by hand, each the
  output of its own `openssl rand -hex 32` (its PLAN.md, section 0, step
  12), and its `make reload` gives each to its client. Each issuer is
  `https://auth.${DOMAIN}/application/o/<client ID>/`, trailing slash
  included. Their scopes are upstream's `openid` and `profile`, the
  gateway's `Personal email`, whose `email_verified` is the account's own
  attribute of that name, set by an administrator, and for Wallos alone
  `wallos`, whose `wallos_account` is `household` for every member of
  `personal`. The gateway's `validate.sh` compares the IDs, the secrets, the
  slugs, the issuers and each app's own address with this repository's
  stacks and `.env`, the redirect URI where an app's settings name it,
  Wallos's, and the scopes where they name them, Ghostfolio's, Wallos's and
  linkding's; Actual's, built in as `openid email profile`, are not read.
- Authentik is at `https://auth.${DOMAIN}`, on `chain-identity`, which
  admits `VM_PERSONAL_HOST` as a LAN address: the four clients' code
  exchanges arrive from there, each from its container's fixed address. The
  gateway requires a second factor on every Authentik login; this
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
  blanks both in its off-box copy of the access log; its local log and that
  log's archive keep them (section 7). From 5.8.4, Wallos's sign-out sends
  the ID token to Authentik's end-session endpoint as `id_token_hint`, which
  that copy blanks too from 2026-10-22 (section 7, item 15).

---

## 5. Decisions already made - do not silently revert

| Decision | Rationale | What a naive change would break |
|---|---|---|
| A **VM**, not an LXC container or the Proxmox host | The VM's kernel owns its nftables table and its Docker daemon, so neither can touch the hypervisor or another guest, and "an ordinary LAN host that answers the Pi" is literally true | Docker in an LXC shares the host's kernel and nftables; on the host itself, a firewall mistake reaches every guest |
| **A VM and a repository of its own**, not a profile of selfhost-media or selfhost-apps | The couple's finances are a trust domain of their own: their own firewall table, their own group at the gateway, their own backups with a required recipient and their own off-VM copy. On the media VM they would share a kernel and a Docker daemon with every \*arr and download client; on the apps VM, with tools the whole household reaches. Decided on 2026-10-09 | A compromise of the most exposed app on a shared VM is root next to the budgets; one backup policy for both would either encrypt the media VM's or leave the finances' optional |
| **Proxmox's firewall around the VM**, printed by `make proxmox-firewall` and written to `/etc/pve/firewall/<vmid>.fw` by hand: in, the Pi and `ADMIN_SUBNET`'s SSH and ping; out, `DNS_SERVERS`' 53, the Pi's 443 and 3128, and the public IPv4 internet as listed ranges; no IPv6, no DHCP, and no address or MAC but the VM's own; both policies drop, and each way ends in a drop of its own | selfhost-media's decision of 2026-10-06, kept whole: `proxmox_firewall` in `scripts/lib.sh` prints byte for byte what media's prints for the same values (section 8). Root on the VM can rewrite table inet personal and Docker's rules; Proxmox enforces this one at the VM's network device, out of its reach, so a compromised Wallos or linkding that escapes its container lands with about a DMZ host's reach. pve-firewall 6.0.6 skips a rule it cannot parse and reads an unparsable `policy_out` as ACCEPT (media's AGENTS.md section 5), so the internet is listed and each way ends in a drop. Nothing here writes it to the host: a VM that could write the host's configuration could unwrite it | A drop of the private ranges ahead of an accept-all hands the LAN back the moment Proxmox skips the drop; `policy_out: ACCEPT` passes IPv6 link-local to every device in the house; DHCP on lets a root VM starve the router's pool; a value typed on the host rather than printed from `.env` drifts unseen |
| The VM's network device carries **VLAN Tag 1** | On the gateway's VLAN-aware `vmbr0` a device with no tag is a trunk for VLANs 2-4094 as well, and Proxmox's firewall checks a tagged frame's source MAC alone: root on the VM could open a sub-interface on the DMZ's VLAN. selfhost-media's AGENTS.md section 5 has the derivation, and the gateway's docs/08-proxmox.md, section 5, requires the tag of every non-DMZ guest | Clearing the tag hands a compromised VM the DMZ's VLAN past both Proxmox's firewall and the Pi; the host's `bridge -c vlan show` is the only check (docs/01-proxmox.md, section 6) |
| **3 GiB, ballooning down to 2 GiB**, sized for the host as it is: a desktop with a Ryzen 5 2600 and 16 GB of memory, holding every guest and Proxmox itself (2026-10-11) | The owner named the host on 2026-10-11. Asked of it before then, the three LAN VMs alone wanted 14 GiB and Proxmox about 2 GiB more, with the DMZ's VMs still to come: more than 16 GB holds. The media VM's 6 GiB cannot shrink once started, since its passed-through card pins it, so the VMs that can give memory back do: this one measured 0.9 to 1.1 GiB idle with its nine containers (section 8), 3 GiB leaves the household job, the backup and the databases' page cache their room, and the 2 GiB floor keeps them clear of the balloon. The gateway's docs/08-proxmox.md, section 10, has the whole budget; 32 GB in the host, the cheapest change in it, gives this VM its 4 GiB back | A fixed 4 GiB beside a pinned media VM leaves the host short as soon as the DMZ's VMs run, and Proxmox then starts no further guest; a floor below 2 GiB lets the balloon squeeze the databases into swap at the moment the host is busiest |
| Published ports admitted by **`ct status dnat` from `@pi`**, not by a port list, **and every other DNAT'd connection dropped** after the LAN's | Every published port is covered, a port added later included; there is nothing to keep in step. A container that opens a port at `VM_PERSONAL_HOST` is DNAT'd too, and forwarded from its own bridge to the app's, where Docker accepts it from any bridge: measured on Docker 29.8.2, probes on `personal_direct` opened Actual's and Monica's ports and probes on `personal_ingress` the other three, round the gateway's forward authentication. So once the Pi's connections are accepted and the rest of the LAN's dropped, `ct status dnat counter drop` takes what is left, `docker0`'s included, ahead of its accepts. The VM's own connections and the healthchecks never cross the forward chain, and the household job reaches Actual by name on `personal_apps`, so nothing here needs a published port from inside. `firewall.sh` refuses to keep a ruleset without either line, the drop below the Pi's accept, unconditional, at the start of its own and with nothing but its counter before the drop; `validate.sh` fails the drop missing, narrowed, by an interface or by `ct state`, ahead of the Pi's accept, where it would take the Pi's connections too, or behind any accept but one of replies alone and the LAN's. Run in stand-ins: every container probe closed, the Pi still opening all five ports, and with the template rendered, Monica's namespace opened Ghostfolio's port without the drop and not with it; in the stand-in house, where the first build's table let each outward network open the other's ports, the same rule inserted by hand closed all of them, its counter at 40 packets, while the Pi still opened all five and Actual still reached Authentik (section 8). Decided on 2026-10-09 | A port list drifts, and the drift is a port open to the LAN; without the drop, a compromised container reaches every other app without Authentik |
| **Six networks, three egress classes** | Each container gets the least that works. Ghostfolio, Wallos and linkding fetch from the internet - quotes and exchange rates, rates, logos and its newest release's number, each bookmark's page - so they sit on `personal_direct`. Actual, Monica and openGym's nginx need nothing from it but sign-in and mail, or nothing at all, so they sit on `personal_ingress`, which exists so a container can publish a port and reaches nothing. The databases, the cache, the household job and openGym's server sit on internal networks, one per app, so no app reaches another's data | One network gives every container the egress of the most demanding one, and every database every app |
| **Inter-container traffic off on `personal_direct` and `personal_ingress`, twice**: Docker's `enable_icc=false`, and the firewall's drop of each bridge's traffic to itself | Nothing on the two outward networks needs its neighbour: each talks to the Pi, the internet or its own internal network. Wallos's php-fpm listens on 9000 on every interface inside its container, and FastCGI there runs whatever it is sent; with ICC on, a compromised linkding or Ghostfolio is one hop from it. Docker's option fixes ICC when the network is made and never after, so a network recreated by hand without it would quietly lose the rule: the firewall's drop holds it regardless. Tested: with the option, a neighbour's 9000 and app ports were unreachable while each app reached its own backend by name; with the option off and the drop deleted, a probe on `personal_direct` opened every neighbour's port, Wallos's 9000 among them (section 8). The internal networks keep ICC on: each joins an app to its own database, or Actual to the job | ICC on, or the drop gone, puts php-fpm in reach of every app beside it; the drop on an internal network cuts an app off from its own database |
| **`docker0` held to `personal_direct`'s rule**: DNS to `DNS_SERVERS` and the public internet, never a private address, ahead of its accepts | Docker's default bridge carries what is not the stack's: an ad hoc `docker run`, for troubleshooting, and the household job's build, whose `npm ci` fetches the lock file's packages from npm's registry, `better-sqlite3`'s prebuilt binary inside its own since 26.10.0, where 26.9.0's came from GitHub's release downloads. Both want the resolvers and the internet, nothing at home. The table accepted `docker0` whole, so it was the one way out of the VM that only Proxmox's firewall held: in the stand-in house, with the table loaded, an ad hoc `docker run` opened the television's 8080 and the Pi's 80 and 3128, where a probe on `personal_direct` opened none, contrary to section 1. Now `iifname docker0 oifname LAN_IF` accepts DNS to `@resolvers` and drops `@private`, as `personal_direct`'s rules do, with no exception to the Pi's 443, since nothing there signs in; its DNAT'd connections were already the published-port drop's. `validate.sh` holds it to that (section 3, invariant 16). In scratch namespaces with the rendered table, a container on a stand-in `docker0` then opened the internet and the Pi's 53 alone, as one on `pers-direct` did, where before it opened the Pi's 80, 443 and 3128 and a television's 8080 (section 8); not run on the VM, nor the household build through it (section 7, item 5). Decided on 2026-10-09 | Accepting `docker0` whole again hands a container started by hand every host in the house, Proxmox's firewall the one thing in its way; dropping it whole breaks `make household`'s build and every troubleshooting container |
| Fixed addresses **outside each network's dynamic range**, each exception keyed to one | The firewall's address-keyed exceptions - Actual's `172.29.2.10`, linkding's, Wallos's and Ghostfolio's `172.29.1.11` to `.13`, each to the Pi's 443, and Monica's `172.29.2.14` and the scheduler's `.15` to SMTP submission and DNS - must not fall to another container. `--ip-range` keeps Docker's own assignments in the upper half. `validate.sh` ties each fixed address to the template, as a whole address, and each address in `172.29.0.0/16` that nft lists in the loaded rules, as an address, a prefix or a range, to a service that fixes it; the exception to the Pi's 443 must name every Authentik client's address and no other; and an accept towards the LAN from any network but `personal_direct`, or from no named one, must name its source, since an exception with none is every container's there - Monica's mail, unkeyed, would let all of `personal_ingress` send to any public address on 465 and 587, and nothing in `smoke.sh` could see it with mail logged and no server to answer | A fixed address inside the range can be handed to the first container that starts; an exception left behind by a service that is gone passes to the next one fixed at its address; a source key dropped in an edit hands the exception to the whole network |
| **Monica's two addresses may ask `DNS_SERVERS`**, and `daemon.json` names them | The design of 2026-10-09 gave Monica SMTP alone. With `dns` set in `daemon.json`, Docker's embedded resolver forwards a container's lookups from inside its own network namespace, so they cross the forward chain from the container's address; without it, from the host's, where the chain never sees them. Measured with nft counters on Docker 29.8.2 and read in moby docker-v29.0.0 (`resolver.go`, `resolvconf.go`, `container_operations.go`). So Monica's mail could not find its server without the exception, and every other dynamic address on `personal_ingress` still resolves nothing, which `smoke.sh` checks | Dropping the exception breaks every mail Monica sends by name; dropping `dns` from `daemon.json` lets every container resolve from the host's namespace, past the firewall |
| **`daemon.json` merged, never replaced**: `host-prep.sh` sets its five keys, `userland-proxy`, `live-restore`, `dns`, `log-driver` and `log-opts`, keeps every other, and refuses a file it cannot read | The five are this stack's (section 3, invariant 6); every other key is the owner's, a registry mirror under Docker Hub's pull limit say, as the stand-in house's host itself carried beside them. Written whole, as `host-prep.sh` first did, the file lost such a key at every run. Each of the five is set whole: `log-opts` belongs to its driver, and another driver's option would stop Docker starting. A file that is not one JSON object, does not parse or names a key twice is refused, exit 1, nothing changed, since what it holds would otherwise be lost unseen; an empty or missing one counts as `{}`. A byte order mark, UTF-8 or UTF-16 either way round, is read as Docker reads it, the file written back as UTF-8. The comparison is of JSON, not bytes, so the same settings in another layout restart nothing. It names the keys it kept when it writes, as selfhost-apps' `host-prep.sh` does. Run on eight files in a scratch `/etc/docker`, with `systemctl` stubbed, and its reading on fourteen beside `dockerd --validate` (section 8); never against a running daemon. Decided on 2026-10-09 | Writing the file whole drops a registry mirror, and the next pull meets Docker Hub's limit; replacing a file it cannot parse loses the owner's settings unseen; merging `log-opts` key by key keeps another driver's option and Docker does not start |
| **`172.29.0.0/16`, and bridges named `pers-`** | One VM's kernel holds the range, so it may repeat another VM's; kept apart from selfhost-media's `172.30.0.0/16` so that an address in a log or a rule says which VM it is. A LAN address inside it would be routed to a bridge, so `firewall_values` and `validate.sh` refuse one. Bridge names are pinned because the firewall matches by interface name, and the kernel's limit is 15 characters: `personal-ingress` would be 16 | A Docker-generated `br-<hash>` changes whenever a network is recreated, and the firewall drops it as undeclared |
| **Forward auth bound to `personal` in front of every app, and the app's own sign-in behind it; never header authentication** | Every request reaches the VM from `PI_LAN_IP`: Traefik's, every WireGuard peer's and every container's on the Pi. A header naming the user is therefore anyone's to send, so linkding's `LD_ENABLE_AUTH_PROXY` and Actual's `header` method stay off, and `validate.sh` holds them so. Forward auth stays in front because what each app leaves open to a first visitor is then reached only through it - Actual's password bootstrap when its first start could not reach Authentik, Ghostfolio's anonymous sign-up and token sign-in, Wallos's first registration, Monica's first account. Behind it, Actual, Ghostfolio, Wallos and linkding sign in through their own OpenID clients, so each partner is a person of their own in the app, and Monica, which has no OpenID in 4.x, by its own password and second factor. The binding to `personal`, given by hand, is the gateway's (its AGENTS.md section 5), so an invitation's account reaches none of it. Decided on 2026-10-09 | Dropping forward auth opens each first-visitor hole to every LAN device; header authentication makes anything on the Pi any user; binding to `jellyfin-users` hands the finances to every invitee |
| **Actual knows OpenID alone from its first start**: `ACTUAL_LOGIN_METHOD=openid`, `ACTUAL_ALLOWED_LOGIN_METHODS=openid`, `ACTUAL_OPENID_ENFORCE=true`, `ACTUAL_USER_CREATION_MODE=login`, `ACTUAL_TOKEN_EXPIRATION=never`, `ACTUAL_TRUSTED_PROXIES` the Pi | With these present at its first start, actual-server bootstraps OpenID and no password exists. When discovery fails at that start, it serves anyway with `/account/bootstrap` open, and whoever posts a password first becomes its administrator; that password then signs in whatever the allowed methods say, since the login method falls back to the one in its database, and its sessions outlive a later switch to OpenID (run against 26.9.0 while this was designed; the bootstrap and the open first start again against 26.10.0, with the stack's own settings, on 2026-10-10). So `smoke.sh` fails `needs-bootstrap` unless it reports OpenID alone, and fails any row in the account database's `auth` table but `openid`, read through the server's own library as its own account. The first account to sign in owns the server; with `login`, everyone else Authentik admits is made an ordinary user at their first sign-in, the binding to `personal` being the gate. A session never expires, which the household job's token needs; that is the default, written down. `X-Forwarded-For` is believed from the Pi alone, narrower than the RFC 1918 default. The URL its healthcheck asks is written into it rather than left in the image's `health-check.js`, so the gateway's parity can read the path | A password method left allowed, or a first start without Authentik, hands the server to whoever comes first; `manual` creation makes the owner pre-create the partner and the bot by exact username; an expiry kills the household job's session on its schedule |
| **Starting Actual afresh removes `.migrate` with `account.sqlite`**, both under `CONFIG_ROOT/actual`, and `smoke.sh` names a database with no tables (2026-10-16) | actual-server records the migrations it has applied in `/data/.migrate`, and only those migrations make `account.sqlite`'s tables; at start it opens the file whatever it holds. With the database removed alone, as docs/02-install.md, section 4, gave the remedy until 2026-10-16, 26.10.0 ran no migration, made an empty file, and answered `/account/needs-bootstrap` and every sign-in with 500 while `/health` said UP; `smoke.sh` failed it as an answer that is not the bootstrap state and a database it could not read, naming neither the cause nor the remedy. With both removed it bootstrapped OpenID as a first start does (section 8). No budget exists at that point; with budgets, the step exports them first | The database removed alone leaves Actual healthy to its healthcheck and unusable to everyone, with no sign-in and no bootstrap |
| **Actual's OpenID client secret through the environment**, not 26.10.0's `ACTUAL_OPENID_CLIENT_SECRET_FILE` | 26.10.0 reads the secret, trimmed, from the file that variable names, ahead of `ACTUAL_OPENID_CLIENT_SECRET` (`load-config` at 26.10.0; 26.9.0 ignored it and left the secret empty, run on 2026-10-09). A file would keep the secret out of `docker inspect` and the process's environment, but only root and the container's own account can read either, and both can read the secret already: `.env` holds it on the VM, and Actual writes it in plain text into the `auth` row of `account.sqlite` at every start that reaches Authentik (`bootstrapOpenId` in `account-db` at 26.10.0), in `CONFIG_ROOT/actual`, which its own account owns. It would add a mount, an owner and a mode to get right and a restore to carry, as the one secret of the stack not passed by the environment, and keep it from no one. Decided on 2026-10-10 | Moved to a file, the secret is still in `.env` and `account.sqlite`; a file the container's account cannot read stops Actual at its start, and one kept in the repository puts a secret where section 6 forbids one |
| **Ghostfolio signs in through Authentik, its token sign-in hidden, and its sign-up switched off by hand** | `ENABLE_FEATURE_AUTH_OIDC` with all three endpoints given, so nothing is discovered: from the issuer alone every release asks for discovery at start and stops when the Pi does not answer (`auth.module` at 3.91.0). 3.75.0 stopped doubling the issuer's trailing slash in that request, which 3.73.0 did, and added only a check of the answer's status, so the endpoints stay: run at 3.82.0 on 2026-10-10, at 3.86.0 on 2026-10-17 and at 3.90.0 on 2026-10-22, the issuer alone asked the right URL while the Pi answered and, with it silent, restarted the server three or four times in 45 s, where the endpoints given came up healthy (section 8). `OIDC_ISSUER` is still set, slash and all, since passport-openidconnect 0.1.2, still 3.91.0's, refuses an ID token whose `iss` differs (`lib/strategy.js`). `OIDC_SCOPE` is `openid` alone: accounts are keyed on `sub`, never matched by e-mail. `ENABLE_FEATURE_AUTH_TOKEN=false` only hides the security-token sign-in: `POST /api/v1/auth/anonymous` still takes a token (read at 3.72.0, its controller unchanged at 3.91.0; run at 3.82.0 and 3.86.0 on 2026-10-17, at 3.90.0 on 2026-10-22 and at 3.91.0 on 2026-10-23), and accounts made by OpenID hold none unless one is made in their settings. The first account becomes `ADMIN`, and sign-up stays open until an administrator switches User Signup off, which also stops new OpenID accounts, so it is switched off once both partners have signed in, and `smoke.sh` fails it open (docs/02-install.md). Statistics and subscriptions stay off: on, they poll third parties and put the hosted service's paywall in front | Turning sign-up back on lets anyone past forward auth make an account without Authentik; generating a security token makes a credential that never meets Authentik |
| **Ghostfolio 3.98.0, under `init`, with a minute to stop** | Moved from 3.73.0 on 2026-10-10 to 3.82.0, the notes of 3.74.0 to 3.82.0 read (3.80.0 and 3.80.1 were tagged with no image, their notes under 3.80.2), on 2026-10-17 to 3.86.0, the notes of 3.83.0 to 3.86.0 read (3.84.0 and 3.84.1 have images, their notes under 3.84.2), on 2026-10-22 to 3.90.0, the notes of 3.87.0 to 3.90.0 read, on 2026-10-23 to 3.91.0, its notes read, and on 2026-10-27 to 3.93.0, the newest release, the notes of 3.92.0 and 3.93.0 read; each time the two tags' source diffed. What matters here: 3.75.0's discovery fix (the row above); 3.79.0 stops on `SIGINT` and `SIGTERM` itself, letting open requests and the queue's running jobs finish, and exits explicitly as PID 1 (`main.ts`, the same there at 3.93.0), and upstream's own Compose file, which keeps `init: true`, adds `stop_grace_period: 1m`, which its notes ask of every install. Both are taken: tini still reaps what the entrypoint's `npx` leaves and passes the signal on, and a minute replaces Docker's ten seconds, which would end a long job in SIGKILL. Five Prisma migrations: two change `MarketData`'s indexes alone (3.80.2 and 3.82.0); 3.84.0's adds an enum and a nullable `Analytics.lastRequestClient`, the client of each user's last request, which only the subscription's request accounting writes, so it stays empty here; 3.87.0's replaces `AccountBalance`'s unique key on `accountId` and `date` with one on `accountId`, `userId` and `date`, which no row that kept the first can break, and by which the balance service now writes; and 3.88.0's adds the scope `account:update` to every access of type `MCP` that may create activities, of which there are none here. Prisma 7.10.0 throughout. No variable became required or changed: the configuration, the auth module, controller and OpenID strategy, the health and info routes, the Dockerfile and the entrypoint are the same at 3.86.0 as at 3.82.0, and at 3.90.0 but for the paths they import from, Redis's cache module having moved whole to `services/`, and 3.88.0's `REDIS_TLS`, false by default and left unset, under which the connection is 3.86.0's (`redis.helper.ts`); and at 3.91.0 the same again, the health and info routes' files having moved whole under `endpoints/`; and at 3.93.0 the same once more, the auth module, controller and OpenID strategy having moved under `endpoints/auth/`, their imports and the WebAuthn routes' return types alone changed, and the subscription module under `services/`. 3.91.0 adds no migration; its asset endpoint refuses an anonymous request, 401, its dividends import checks the caller's permission, and its lock's audit fix moves or adds sixteen packages it runs with, body-parser 2.3.0, qs 6.16.1 and proxy-addr 2.0.8 among them. 3.92.0 and 3.93.0 add none either: 3.92.0 keeps internal error messages out of `POST /api/v1/import`'s answers, and 3.93.0 mends a race in creating an account balance; the rest is the interface, the admin pages and *Ghostfolio AI*'s import, which is refused here (below). 3.89.0 keeps the data-gathering jobs it completes for a 12-hour cooldown after an activity is made, in Valkey, which here holds them in memory alone. 3.80.2 adds `ENABLE_FEATURE_SECURITY_HEADERS`, experimental and off by default, left off: the gateway's chain sets the headers, and its policy blocked a status check until 3.81.0. 3.79.0's `/api/v1/health/liveness` answers without the database; the healthcheck stays on `/api/v1/health`, 200 only while the database and the cache answer. 3.82.0 lets an account without a security token delete itself within 14 days of its creation only with subscriptions on, which stay off. From 3.84.0, *Ghostfolio AI* reads a CSV, PDF or image file into activities through OpenRouter, under a permission only a Premium subscription with experimental features holds: with subscriptions off it is refused, 403, and nothing is sent. 3.84.0's limits on the MCP server apply under subscriptions alone, and MCP is off by default (`ENABLE_FEATURE_MCP`), which `wealth.yaml` now writes down and `validate.sh` holds, since upstream's configuration means to turn it on once it leaves experimental (`configuration.service.ts` at 3.98.0): on, `/mcp` takes an access a member grants, of type `MCP`, as a bearer key to that member's portfolio for as long as the access stands (`mcp-authorization.middleware.ts`), and from 3.88.0 a key that may create activities may also set an account's cash balance. Upstream's Compose still pairs it with Postgres 15 and Redis; this stack's Postgres 18.6 and Valkey 9.1.3 ran with it. The image runs as `node` with the same entrypoint, Node 22.23.4 since 3.90.0 and curl 7.88.1 on Debian 12. Run: 3.73.0's database, with two OpenID accounts in it, migrated by 3.82.0, which kept both, their sessions and their roles; 3.82.0's, with two OpenID accounts, an anonymous one, an account and a tag, migrated by 3.86.0, which kept the same; 3.86.0's, the same with an account holding two balances, migrated by 3.90.0, which kept them all and wrote a balance by the new key; 3.90.0's, the same, run by 3.91.0, which had no migration to apply and kept them all, sessions included; 3.91.0's, with an anonymous account, run by 3.93.0 beside Valkey 9.1.3, which had none either, kept the account and its session and stopped with exit 0; 3.93.0's, the same, run by 3.94.0, which had none either and kept them; with `init`, 3.86.0 and 3.90.0 stopped in 1.9 s and 3.91.0 in 2.0 s, exit 0, and without it 3.86.0 and 3.90.0 in 2.0 s and 1.8 s, as 3.82.0 did, where 3.73.0 was killed by the signal (section 8). Decided on 2026-10-10; the pin moved on 2026-10-17, 2026-10-22, 2026-10-23, 2026-10-27, 2026-10-30 and 2026-11-03. 3.94.0, of 2026-10-28, replaced 3.93.0 on 2026-10-30, its changelog and its 19 commits read: no migration, and `main.ts`, the auth module, the configuration, `schema.prisma`, the Dockerfile and the entrypoint unchanged. It restricts the AI service's health check to administrators, stops a member granting a private access to themselves, and deprecates `api/v1/access`, `api/v1/account` and `api/v1/account-balance` for their plural forms, which nothing here calls. 3.97.0, of 2026-11-02, replaced 3.94.0 on 2026-11-03, the changelogs of 3.95.0 to 3.97.0 and their 40 commits read. One migration, 3.95.0's, empties an activity's currency where it is its asset profile's, the activity then taking the profile's. `schema.prisma`, the configuration, the OpenID strategy, the health routes, the Dockerfile and the entrypoint are unchanged; the auth module and its other strategies change in an import path alone, and `main.ts` in that and two guards, its stop handling 3.94.0's. envalid, which reads the environment at start (`configuration.service.ts`), moves to 9.0.0 and accepted the stack's. 3.95.0 and 3.96.0 deprecate `api/v1/symbol`, `api/v1/admin/user` and `api/v1/user/:id` for their plural forms, unused here as well. The image is Node 22.23.4 and curl 7.88.1 on Debian 12 still. Run: 3.94.0's database, with an anonymous account and an activity in AUD, migrated by 3.97.0, which kept the account, its session and the activity's value, emptied its currency, and answered `/api/v1/info` with OpenID on and the token sign-in hidden, as `smoke.sh` reads them; 3.94.0 again read the activity so emptied (section 8). 3.98.0, of 2026-11-04, replaced 3.97.0 on 2026-11-06, its changelog and 11 commits read: wording, the mobile header and dialogs, type safety in four services, and a new security token now removing every passkey device of the account, which matters only for the token sign-in this stack hides; no migration, and the schema, the configuration service, the auth module and the image's Dockerfile and entrypoint are 3.97.0's. Its index digest when chosen was `sha256:899698d95d07c9665c082e5db4e54d8f81c0686ed2ffa9c24d8021e9b5b7c646`. Run: 3.97.0's database with an anonymous account and an account in AUD, read by 3.98.0 on 3.97.0's session and by token, and by 3.97.0 again (section 8). | Dropping `stop_grace_period` cuts a running job at ten seconds; a pin moved back meets a database Prisma migrated forward, and the archive from before the move is the way back (docs/05-operations.md), though 3.82.0 did start over 3.86.0's, 3.86.0 over 3.90.0's, writing balances by the key 3.90.0 replaced, 3.90.0 over 3.91.0's, 3.91.0 over 3.93.0's, 3.93.0 over 3.94.0's, and 3.94.0 over 3.97.0's (section 8) |
| **One Wallos account for the couple, by a constant claim**: `OIDC_USER_IDENTIFIER=wallos_account`, `OIDC_SCOPES=openid email profile wallos`, `OIDC_AUTO_CREATE_USER=false`, `OIDC_REQUIRE_EMAIL_VERIFIED=true`, `OIDC_DISABLE_PASSWORD_LOGIN=true`, `SSRF_ALLOWLIST=auth.${DOMAIN}`, at 5.8.2 or later | The couple keep one list of subscriptions. Wallos 5.8.2 finds an account by the claim `OIDC_USER_IDENTIFIER` names, and failing that links the first sign-in to the account whose e-mail matches, only when `email_verified` is true (`includes/oidc/handle_oidc_callback.php`); the gateway's `wallos` scope gives every member of `personal` the same `wallos_account: household`. So the first partner whose verified address matches the account registered at first run links the claim to it, and both partners then land in it. Run end to end against a stand-in identity provider: the second partner, with another `sub` and address and the same claim, signed in to account 1; a missing claim was refused; another claim with an unknown address got `oidc_user_not_found` and no account; a posted password was refused (section 8). 5.8.2 is the first release that refuses a posted password on the server (GHSA-vhv8-cw23-59xm), where 5.8.1 hid the form. The endpoints are explicit, so Wallos does not fetch discovery at every load of its sign-in page, and its guard against server-side requests to private addresses lets `auth.${DOMAIN}`, which is the Pi, alone through. The admin page's Disable Login signs everyone in as account 1, so `smoke.sh` fails it on. Decided on 2026-10-09; the design's fallback, an account each, was not needed. Moved to 5.8.3 on 2026-10-10, whose one change names the service worker's cache after the release, served by a new `service-worker.php`, `service-worker.js` left as a stub that loads it: the two images' web roots differ in those files, `all.js`, the version and a test alone, and `login.php`, `startup.sh` and `includes/oidc` are 5.8.2's byte for byte, and its Alpine packages bring OpenSSL 3.5.9, libpng 1.6.59, pcre2 10.49 and nghttp2 1.70. Run against the stand-in: 5.8.2's account, its claim linked, took the second partner under 5.8.3, and a posted password was still refused (section 8). Moved to 5.10.1 on 2026-10-22, the newest release, the notes of 5.8.4 to 5.10.1 read and the two tags' source diffed, 36 commits: `login.php`, `startup.sh`, the OpenID callback and settings, the guard against server-side requests, `health.php` and nginx's, php-fpm's and cron's configuration are 5.8.3's byte for byte. 5.8.4, whose notes name a translation alone, also writes the callback's spent state to the session before the token exchange, so a callback sent twice is refused rather than redeemed twice (#1239), and hands Authentik the ID token at sign-out, `id_token_hint` with `client_id` (#891), in the end-session URL, which the gateway's off-box redaction blanks from 2026-10-22 (section 7, item 15). Authentik 2026.8.5, the gateway's pin, as 2026.8.4 before it, its OAuth2 provider unchanged between them, checks such a hint's signature, audience and issuer, not its expiry, and follows `post_logout_redirect_uri` only for a provider that lists one, which the gateway's Wallos provider does not, so sign-out ends where 5.8.3's did (`end_session.py`, read, not run). 5.9.0's two migrations add `subscription_payers` and `subscription_categories`, a subscription's several payers and categories, each filled from the one it had, which stays. 5.10.1 rebuilds on PHP 8.3.36 for CVE-2026-109618 and -109619, a corruption of the engine's state on bailout. Run against the stand-in: 5.8.3's account, its claim linked and two subscriptions saved through its own form's endpoint, took both partners under 5.10.1, its two migrations filled both tables from those subscriptions, a posted password was still refused, and sign-out ended the session and sent the stand-in the ID token, with the partner's name, address and groups in it (section 8). Moved to 5.10.2 on 2026-10-23, the newest release, its notes read and the two tags' source diffed, 4 commits: `startup.sh` alone changes, and before nginx starts it rewrites the two listen lines, `[::]:80` for both families, to IPv4 alone when the kernel has no IPv6 (`/proc/net/if_inet6` missing), so Wallos no longer serves nothing on such a kernel and `setup.sh` no longer refuses one (section 7, item 6); with IPv6 present, the VM's case, it changes nothing. Its image moves to Alpine 3.24.3, nginx 1.30.6, brotli 1.2.1 and musl 1.2.6-r3 on the same PHP 8.3.36, the rest of what the stack relies on identical by checksum. Run against the stand-in on a kernel without IPv6 and without the test-only nginx files: 5.10.1's account, its claim linked and two subscriptions saved, took both partners under 5.10.2 with no migration to run, the rewrite made at every start, a posted password was still refused, and sign-out still sent the ID token (section 8). Moved to 5.10.4 on 2026-11-03, the newest release, the notes of 5.10.3 and 5.10.4 read and the two tags' source diffed, 5 commits: `login.php`, `startup.sh`, the OpenID callback and settings, the guard against server-side requests, `health.php` and nginx's, php-fpm's and cron's configuration are 5.10.2's byte for byte, and the image differs in its web root's 17 changed files and curl 8.23.0 alone, on the same PHP 8.3.36 and Alpine 3.24.3. 5.10.3 escapes what a push service answers before the notification job prints it, which reached the admin's page as HTML (#1295). 5.10.4 escapes every stored name the subscriptions list, its headings and filter menus and the statistics page print, decoding once and escaping once (`includes/html_text.php`), and the chart legend writes its labels as text. Run on 5.10.2's database with a name stored as raw HTML, as a payload past the form would be: in Chromium, 5.10.2's subscriptions page ran it twice and 5.10.4's not at all, showing it as text; a posted password was still refused, and the remembered session held across the move and back (section 8) | Auto-creation gives anyone Authentik admits an account of their own; `email_verified` off links the shared account to an address no one vouched for; 5.8.1 or older takes a posted password; keying on `sub` splits the couple into two accounts |
| **Wallos 5.10.4, rebuilt here without jsDelivr**: `personal-wallos:5.10.4`, from `tools/wallos` over `docker.io/bellamy/wallos:5.10.4`, its logo search asking GitHub | The logo search fetches the indexes of selfh.st's icons and of dashboard-icons from jsDelivr, gives each result's picture as a jsDelivr address for the searching browser to show, and fetches the one chosen from there (`endpoints/logos/icon_search.php` at 5.10.4); nothing else of Wallos names jsDelivr. The image is upstream's with both collections asked of GitHub's raw host, each from its main branch, the same files jsDelivr serves from it; it fetches nothing to build. Run on 2026-11-03: the search's own code found results in both collections, every picture on GitHub, and the first answered as a PNG (section 8) | Pulling upstream's image again sends both the server and the couple's browsers to jsDelivr at each search. `validate.sh` holds the tag to the Dockerfile's, `pull_policy` to never, the context to `tools/wallos` and the Dockerfile to no `ADD` |
| **No linkding account has a usable password**: no superuser from `.env`, `LD_DISABLE_LOGIN_FORM=True`, `LD_ENABLE_AUTH_PROXY=False` | `LD_DISABLE_LOGIN_FORM` only hides the form (`bookmarks/views/auth.py` at 1.47.0): a direct `POST /login/` with a self-chosen CSRF cookie signed a password superuser in (run against 1.47.0's image while this was designed). Accounts linkding makes through OpenID have unusable passwords, so the control is that no account has one: `validate.sh` refuses `LD_SUPERUSER_NAME` and `LD_SUPERUSER_PASSWORD`, and `smoke.sh` counts accounts with a usable password, as uWSGI's own account, and fails any. linkding finds an existing account by e-mail address alone, which no setting changes, so the binding to `personal` is what keeps out a household account that typed a partner's address | A superuser from `.env`, or one made with `createsuperuser`, signs in by a posted form round Authentik and its second factor |
| **Monica 4.1.2, unmaintained, with an exit plan** | The couple asked for a relationships app: birthdays and reminders, gifts, debts, "stay in touch", one account two people share. Monica 4.1.2 does all of it, and its couple model was run: an invitation joins the second partner to the first's account (run with MariaDB 12.3.2 while this was designed). It is also abandoned: 4.x's last commit is 2024-05-04; the 5.0 rewrite never left beta, and its beta lets a social login create users with sign-up off; on 2026-08-05 its maintainers announced a rebuild from scratch, due before the end of 2026, refusing changes meanwhile; awesome-selfhosted delisted it on 2026-08-30. It runs Laravel 9.52.16, out of security support, and PHP 8.2, out of it on 2026-12-31. Taken because it sits behind forward auth bound to the couple, under the `people` profile, with its known holes closed here: `APP_FORCE_URL=true` for CVE-2026-26747's poisoned reset links, `register_argc_argv = Off` for CVE-2024-52301, no PHP and no `.htaccess` under its uploads, `CHECK_VERSION=false` for its daily ping of the instance's contact count, and sign-up closed after the first account. The exit: its data leaves as vCard and as an SQL export of the account, and Bonds and Meerkat CRM each import from a Monica instance's API; re-evaluate when the rebuild ships, and no later than PHP 8.2's end. `.env.example` ships `people`, so it runs unless the owner takes it out: whether it stays is the owner's decision, which README.md and docs/02-install.md put to them. `check-tags.sh` holds it at 4: Hub's `5.0-apache` is the abandoned beta. Decided on 2026-10-09 | Moving to `5.0` installs the beta with the sign-up bypass; `APP_FORCE_URL` off lets a request's Host write the reset link; dropping `zz-hardening.ini` reopens CVE-2024-52301, the image loading no php.ini of its own |
| **openGym 1.4.4** (`gym`), the couple's workout and body-weight tracker, at `gym.${DOMAIN}`, as its two images, pinned by tag; their index digests when chosen were `sha256:7508ecca4ae16a917e6e58e3fd40961fbdf7d5fbfc54b7e6f434f741ddf41402` for `opengym-api` and `sha256:33575782762f6cc9181f5e33616d55bf718bcd56338b714f22cb5d01e1adc278` for `opengym-web`, GHCR's. nginx publishes 8383 from `personal_ingress` and passes `/api/` to its server on `personal_gym`; the server publishes nothing, keeps every profile as JSON files in `CONFIG_ROOT/opengym`, and is on `personal_gym` alone, so it reaches nothing outside the VM (the owner's decision, 2026-10-30) | Asked for by the owner on 2026-10-27, its newest release then. Passkeys need the server and the app on one origin, which the web container's nginx makes (`web/nginx.conf.template` at 1.4.4). The server needs nothing outside but Web Push, which would carry the rest timer's end and the workout-day reminder to each browser's push service, encrypted to that browser, through an agent whose lookup refuses any private address (`guardedLookup` in `api/server.js`). The owner chose to keep the workouts off the internet instead: each push fails where it is made and is logged, and only a 404, 410 or 403 from a push service drops the subscription, so none is dropped. The Hevy import and the update check run in the browser (`frontend/src/lib/import-hevy.js`, the web image's Content-Security-Policy). Each file is written to a temporary name, flushed and renamed (`api/durable.js`), so the backup's tar reads it whole. Both run as `PUID:PGID` on read-only roots: the server's image is root's only so the Coach's jobs can drop to an account of their own (`api/coach/adapters/spawn.js`), and nginx-unprivileged writes only `/tmp` and the configuration its entrypoint renders into `conf.d`, each a tmpfs. 1.4.4, of 2026-11-03, replaced 1.4.3 on 2026-11-06, its changelog and source read at both tags. Most of it is the app: modules that switch parts of it off, an Integrations page, watch apps. On the server, webhooks are off unless `INTEGRATIONS` names them, which nothing here does (`api/integrations/index.js`); a watch relay pairs a watch through the server by a code (`api/watch-relay.js`, its redeem and mailbox routes exempt from the origin check), which the gateway's forward auth keeps from every client without an Authentik session, so it cannot work here and opens nothing; push subscriptions are capped and checked, and the nudge no longer stalls on a large saved state. The web image's policy now allows one frame source, `https://www.youtube-nocookie.com`, for an exercise's video after a tap, and both images check their health every 30 seconds, as this stack's file already did. `COACH_DISABLED`, `INVITE_ONLY`, `FIRST_USER_ADMIN`, `PASSWORD_LOGIN` and `TRUST_PROXY` are read as at 1.4.3, and `spawn.js` is the same. Run on 2026-11-06, 1.4.3 then 1.4.4 over its data (section 8) | On `personal_direct`, the reminders and the rest timer's alert would arrive, and a taken-over server could send both profiles' workouts anywhere public; beside another app, or publishing its port, it answers more than its nginx, which overwrites the address its throttle and activity log read |
| **openGym's sign-up is closed once both profiles exist**: `INVITE_ONLY` from `OPENGYM_INVITE_ONLY`, shipped 0 and set to 1 by hand, `make smoke` failing while it is 0; `FIRST_USER_ADMIN` never set, and `ADMIN_UIDS` from `OPENGYM_ADMIN_UIDS`, empty by default | openGym has no OpenID sign-in, and with `INVITE_ONLY` on even the first profile needs an invite code, which only an admin makes (`api/server.js`, `POST /api/register/*`), so it cannot ship on. While it is off, whoever reaches the route may make a profile: behind forward auth bound to `personal`, that is the two of you and anything on the Pi. With `FIRST_USER_ADMIN` off, the first profile is no admin, so a profile made by anyone else sees only itself; an admin sees every profile's workouts, makes invite codes and disables accounts, so the couple name one only when they need it (docs/05-operations.md) | Shipping it on deadlocks the first profile; `FIRST_USER_ADMIN` hands the other partner's workouts to whoever registered first; leaving sign-up open lets a profile be made by anything that reaches the route |
| **openGym signs in by passkey alone**, bound to `gym.${DOMAIN}` (`RP_ID` and `ORIGIN`); no password (`PASSWORD_LOGIN` never set), no guest mode (`ALLOW_GUEST=0`), and the AI Coach off for good (`COACH_DISABLED=1`) | A passkey is bound to its relying party's name and made only over HTTPS, which the gateway's route gives. A password would add a second way in, its throttle counting every client as the Pi. A guest's workouts stay in one browser, out of the backup's reach. The Coach would send workouts to a model's provider, and the switch outranks the admin dashboard's (`api/coach/config.js`). `validate.sh` pins each and fails the other two | A wrong `RP_ID` or `ORIGIN` fails every passkey ceremony; any of the others reopens what it closes |
| **Monica runs as its image's www-data, 33:33**, read-only, and its scheduler is `php artisan schedule:work` | Its entrypoint chowns `storage` to www-data under `set -e`, which fails as any other account, so `PUID` cannot be used; as 33 it needs no capability, and Apache binds 80 because Docker opens every port to an unprivileged process in a container. Read-only with four tmpfs mounts, and `CONFIG_ROOT/monica/app/public` bound read-only where the image's `storage:link` symlink would point. Upstream's `cron.sh` runs busybox crond, which as 33 cannot set its groups and never runs a job, so no reminder would go (observed: Monica's `crons` table stayed empty). The scheduler skips the entrypoint, so it starts only once the web container is healthy, and its healthcheck reads that the hourly `send:reminders` ran within 65 minutes | Giving Monica `PUID` stops it at its first start; crond as 33 sends no reminder and reports nothing |
| **Monica's mail on 465 with `ssl` by default**, `.env.example` shipping both, and 587 noted by `validate.sh` | Monica 4.1.2's mailer, Laravel 9.52's over Symfony Mailer 6.4.7, encrypts by the port whatever `MONICA_MAIL_ENCRYPTION` says: on 465, TLS from the first byte, the server's certificate verified (`verify_peer` at its default, true); on 587, STARTTLS only where the server offers it, and AUTH after it either way, with no setting to require it (`EsmtpTransport`, read in the image). In the stand-in house, a server offering AUTH and no STARTTLS on 587 received the mail account's user name and password, and the mail, in clear, so whoever can strip STARTTLS on the path holds the household's sending account. 587 stays allowed for a provider with no 465. The mailer itself still ships `log` (docs/02-install.md, section 4, step 6). In the image, the transport Monica builds is implicit TLS for 465 with `ssl` or `tls` and not for 587 with either (section 8); 465 against a real server was not run (section 7, item 10). Decided on 2026-10-09 | Shipping 587 first sends the mail account's password in clear wherever STARTTLS is missing or stripped, and with it the household's address to send as |
| **The household ledger: two private budgets, an IOU account in each, three rules and a mirror**, over one pooled budget, the same budgets without code, Spliit beside Actual, SplitPro, or Actual feeding IHateMoney | Each partner keeps their spending private and their budget their own, and neither types the other's purchases: rule S splits a purchase in a `Shared` category by `HOUSEHOLD_SPLIT`, its far leg a transfer into `IOU <partner>`, rule G sends a `#theirs` purchase whole, rule T turns a bank transfer between the partners into a settlement, and the job copies each partner's shares into the other's IOU account, negated, then checks the two accounts sum to zero. A pooled budget gives up the privacy; no code means typing every share twice; Spliit and SplitPro mean entering each shared purchase a second time in another app, and SplitPro's bank import is Plaid, which has no Australian bank; IHateMoney is in maintenance mode, behind a shared password. No existing project mirrors Actual to Actual (GitHub searched on 2026-10-09). docs/06-household.md, section 10, keeps the table so the owner can choose differently, and each alternative can replace the mirror later without losing anything. Decided on 2026-10-09 | A pooled budget shows each partner the other's personal spending; dropping the mirror without a habit to replace it leaves each IOU account one-sided |
| **The mirror's own guards**: it writes only rows whose import ID starts `mirror:`, in the IOU account, on or after `HOUSEHOLD_SINCE`, through the awaited `transactions-batch-update`, and elsewhere only split lines' import IDs and the splits the next row describes (section 3, invariant 17); copies are found again by the share's leg ID alone, and filed in the receiving budget's `Shared` category of the share's category name before any other of that name; a settlement one side holds and the other has not matched is pending for 14 days, matched at the opposite amount within 7, judged until 21 days old and read from 28 days back; rule T also tests the account; converge recognises its rules by what they do, and names a rule that makes whole transactions transfers with the IOU account without being T as the model has it, making no second T beside it | The batch the UI uses is awaited, where the API's `updateTransaction` on a split's lines loses the transfer (actualbudget/actual#9104), and it runs no rules on a copy and never merges one into a hand-typed row, as `importTransactions` would. Encrypting a budget or resetting its sync changes its sync ID, which would otherwise duplicate every copy: run, a re-key reported 0 added and every copy changed. Actual keeps a category's name unique only within its group (26.9.0 and 26.10.0, run), and a share comes from the payer's `Shared` group, so its copy belongs in the receiver's. The design asked for a strict zero; each partner imports their own statement at their own pace, so a strict check would fail every fifteen minutes between the two imports, and any difference no settlement explains still fails at once. The two banks may date one transfer up to a week apart, so settlements are read a week further back than any is judged: read from the first day judged alone, a transfer dated two days apart lost its older side first and failed as unmatched with both accounts at 0. One never matched and older than 21 days is left to the balances, where it still fails as a difference. T's account test keeps a row in the IOU account from becoming a transfer to itself. Actual's rules carry no name, so S, G and T are known by their conditions and actions, and converge refuses to create S or G beside another rule that splits into a transfer (docs/06-household.md, pitfall P1). A T changed past recognising, a condition deleted or its stage moved, is not taken for T, since a household's own second settlement rule looks the same and would be rewritten; it is named instead, as a note beside T and as a failure with none, where a T made beside it would leave the changed one, its text condition gone perhaps, making every transaction on those accounts a settlement. Ten mutations of these guards each made the harness fail, and the three cases added after review each failed on the code before them (section 8) | Writing through `updateTransaction` corrupts splits; keying copies by sync ID duplicates every one at the next encryption; a flat map of names files a copy in whichever group sorts last; a strict zero alerts between every two imports; a read window no wider than the judged one fails a settlement the two banks dated apart; matching rules by ID loses them at the next restore of either budget; a second T beside a changed one hides it |
| **Each mirror run first splits, as rule S or G would, the shared purchases the rules never saw**, before it reads the shares | Actual runs rules only on a transaction being created or imported, at 26.9.0 and 26.10.0 alike: the web interface's `TransactionsTable` `onSave` asks for `rules-run` for a row with a temporary ID alone, the phone's `TransactionEdit` the same, and the engine's `batchUpdateTransactions` runs none (read in both; 26.10.0's faster batch, actualbudget/actual#8944, reads the accounts only when an edit sets one, and runs no rule either). An Australian bank's OFX or CSV arrives uncategorised, so a purchase categorised or tagged `#theirs` afterwards stayed whole: no share, no copy, and the zero-sum check still agreed. The harness reproduced it against 26.9.0 before the fix: purchases categorised afterwards through the batch and through `updateTransaction`, and one tagged afterwards, stayed whole and uncopied, while the mirror copied their twins categorised at import and printed that the accounts agree. So `split.js` splits every whole purchase on `HOUSEHOLD_<X>_ACCOUNTS`, dated on or after `HOUSEHOLD_SINCE`, whose category is in `Shared` and whose notes lack `#theirs` (S), or whose notes carry the tag `#theirs`, matched as rule G's `hasTags` matches it, in any case (G); never a split, a split's line, a transfer, a starting balance, a zero amount, or a row in the IOU account, which `config.js` refuses in the list and the code filters again. Line 1 is `Math.round(amount * share / 100)`, or 0 for `#theirs`, in the purchase's category; line 2 the rest, with the IOU account's transfer payee and the note `<partner>'s share`, the sort orders 0 and -1 a rule's split carries; each line has the import ID `<the purchase's import ID or ID>#1` or `#2` from the start (actualbudget/actual#4805). The purchase keeps its payee, as one split in the interface does, where a rule's split at import blanks it. It writes through the awaited `transactions-batch-update`, so Actual makes the transfer's other end; `--dry-run` writes nothing, counts the splits, and adds their shares to the copies and the agreement check; a run logs counts alone. `mirror` therefore needs `HOUSEHOLD_SPLIT` and `HOUSEHOLD_<X>_ACCOUNTS` as well (`NEEDS` in `config.js`), and fails naming a listed account or a `Shared` group it cannot find. Tested: the job's splits equal their twins' rule splits line for line, rounding included, and their copies land in both budgets; the rows it must leave alone stayed as they were, and a rerun changed nothing (section 8). Decided on 2026-10-10 | Reverted, nothing categorised or tagged after its import is shared, which with Australian statements is most of it, and nothing alerts: the two IOU accounts still agree over the missing shares |
| **`actual-bot` leaves `personal`, and is deactivated in Authentik, once its token is read** | The job needs one session in Actual, made by one sign-in through Authentik, and nothing else of the gateway's. In `personal` the bot would get the couple's Wallos account, through the `wallos_account` claim every member gets, a linkding account of its own at a sign-in, and forward authentication into Ghostfolio and Monica: an account no person uses, whose password and second factor are one more way into all of it. Its token keeps working: Actual's `validateSession` checks a token against its own `sessions` joined to `users.enabled` alone (`account-db` at 26.9.0, read, not run against Authentik), and the job reaches Actual over `personal_apps`, past neither Traefik nor Authentik. It is activated and added again only to make a new token, then taken out again. The job's access is taken away in Actual, by disabling the bot under User Directory, which deletes its sessions (read). docs/06-household.md, section 3, is the only place that describes it. Decided on 2026-10-10 | Left in `personal`, the bot's sign-in reaches the couple's Wallos account and linkding, and passes forward auth to Ghostfolio and Monica |
| **Up's feed: settled transactions alone, each once, in two containers by what each holds**, built on 2026-10-27 from docs/plans/bank-feeds.md with its decisions 1 to 3 as proposed: the day paid in `TZ` as the date, Up's categories as tags (`HOUSEHOLD_UP_TAGS`), choosing none of the household's | Up's personal access token gives each partner their own transactions with no download, which no other Australian bank offers a household. The fetch needs the internet and the Up tokens, the job Actual and its token, and neither needs the other's, so each runs with half: `up-fetch` on `personal_direct`, the job on `personal_apps`, meeting in files the job reads as strictly as `up-fetch` reads Up (invariant 18). Actual's import keeps a matched row's amount and date (`reconcileTransactions` at 26.10.0), so a hold would keep its first amount after settling at another, and a shared purchase's lines would no longer add up (P3): settled transactions alone. Meeting a row already there, it fills in what the row lacks, and a split purchase always lacks a category, as Actual's views show none on a split's parent: in the stand-in run every split purchase was written again at every run, so a row whose Up ID the account holds, deleted or not, is never imported again, read with `splits: 'all'`, as ActualQL's default leaves a split's parent out. Each side of a transfer between fed accounts carries the other's transfer payee, so the first makes the second and Actual's import matches it; split lines are stamped before each import (P5). A fetch that fails fails the run, and the import and the mirror go on with what earlier fetches brought; Up out of reach is a note for two hours. Up calls the API beta: every field the feed uses is checked against the published API, a change failing the run by the field's path. Mapped to budget categories, Up's would choose `Shared` ones too, and with them the splits (section 8) | Importing held transactions leaves a hold's amount after it settles and breaks a shared purchase's split; `up-fetch` given Actual's token, network or the budgets' directory puts both budgets one hop from the internet; re-importing what is there rewrites every split purchase every 15 minutes and refills what the household emptied; dropping the stamps lets a new purchase vanish into a split's line |
| The household job **runs with `--no-deps`, as `PUID`, on `personal_apps` alone, once Actual is healthy** | Without `--no-deps`, Compose starts Actual for a run, or recreates it whenever `.env` changed since the last `make up`: a timer would then restart the budget server every fifteen minutes. `household.sh` checks instead that `personal-actual` is running and healthy, reading its state before its health, since a stopped container keeps the last health it had, and fails naming the state. A session token is checked against Actual's own database alone, so the job needs neither Traefik nor Authentik, nor any way out of the VM | A run that starts or recreates Actual takes the budgets down under whoever is using them |
| **No end-to-end encryption on the two budgets by default** | The job downloads both budgets whole to copy shares between them, so with encryption on it needs each budget's password in `.env`, on this VM, which is most of what the encryption protects against here. Actual's owner, an administrator, can open every budget on the server either way. The disk, the encrypted archives and the binding to `personal` do that work instead; `HOUSEHOLD_A_E2E_PASSWORD` and `HOUSEHOLD_B_E2E_PASSWORD` are there for an owner who accepts the trade (docs/06-household.md, section 3). Turning encryption on was run: the job found the budget by name and moved its copies over | Encryption with the passwords in `.env` adds a key to steal beside the data it opens, and without them the mirror stops |
| **The household job's API is the server's exact version**: `@actual-app/api` pinned in `package.json` and `package-lock.json`, the image tagged `personal-household:<server version>`, built here from Node 26 on Alpine | The API runs Actual's budget engine itself, and one release apart it can refuse the server's migrations or its sync messages. The lock file pins every package beneath it with its integrity hash, and `npm ci` installs exactly that; a package beneath the API moves only within the range the package above it declares, as `npm update` moves it, and only once the harness passes (uuid 14.0.2 to 14.0.3 on 2026-10-22, its published code the same, section 8). `better-sqlite3` 13, beneath the API since 26.10.0, carries its prebuilt binary for musl in its own package, built against Node-API 10, so the image carries no compiler; `tools/household/.npmrc` runs no package's install script, since npm would otherwise run node-gyp over its `binding.gyp`, which needs a Python the image lacks: the first build at 26.10.0 failed so on Node 22, and an `npm ci` without it failed the same way on Node 24 on 2026-10-22 and on Node 26 on 2026-10-30. Node is held at 26 in `check-tags.sh`, an LTS line from 2026-10-28: the API and `better-sqlite3` ask for 22 or later, and the job is built and tested on 26, which it moved to from 24.22.2 on 2026-10-30, as it had from 22.23.3 to 24 on 2026-10-22, the harness passing from source and through the image each time (section 8); an odd line never is one. Moved from 26.9.0 to 26.10.0 on 2026-10-10, the only release between them, whose notes name no breaking change: it adds a migration to each budget's own database (`messages_pending`), defers sync messages for a table or column it does not know where 26.9.0 failed the sync, speeds the batch the job writes through and the rules on import, lets split formulas read the parent's fields, and reads `ACTUAL_OPENID_CLIENT_SECRET_FILE` (above); its web interface also fetches a news feed from raw.githubusercontent.com every six hours, from each browser and not the server, beside the newest-release check it already made of api.github.com, each a browser's setting (docs/03-services.md; read in the web bundle, not run). The server's accounts, sessions, OpenID and sync endpoints are 26.9.0's line for line, but for that variable (the images' bundles diffed). Run: the harness, 33 of 33 from source and through the image; the stack's own settings, healthy; 26.9.0's data upgraded in place, its sessions, sign-ins and the bot's access to a budget intact (section 8). Moved from 26.10.0 to 26.11.0 on 2026-11-03, the only release between them, its 131 release notes and the server's and the API's source read: no migration, the server's or a budget's. The API's `shutdown` now signs out a session it signed in itself by password, and leaves a token it was given alone, so the job's outlives each run; the interface's own sign-out now ends its session on the server, so `actual-bot`'s window is closed, never signed out of (docs/06-household.md, section 3). `/account/logout` is new, a password change needs the current password, the request log keeps a request's method and path alone, and OpenID's errors no longer log their detail. The import keeps its week either side and its match by import ID, now prefers a candidate no earlier import holds and, on a bank-synced account, leaves a matched split's lines alone; a partial update through the API keeps a category's name and a split line's category and amount. The lock moved `@actual-app/core` and `@actual-app/crdt` with the API, which pins both, and es-toolkit from 1.52.0 to 1.53.1 inside core's new `^1.52.0`, as `npm update` moves it. Run: the harness, 52 of 52 from source and through the image; 26.10.0's data under 26.11.0 and back, its sessions, sign-ins and the bot's access to a budget intact (section 8). `setup.sh`'s stack step builds the image every run, since the tag names the server, not the job's code: a cached build that nothing changed takes seconds | A server pin moved alone leaves the job one release apart; an image built only when missing runs code older than the checkout; without `.npmrc` the build fails on the VM; a pin moved back meets the job's copies of the budgets migrated by the newer release, which the older API refuses until they are removed (docs/06-household.md, section 9) |
| **The household harness bounds each request of its server's start, and removes the server whatever became of `before()`, the API or the run** (2026-10-16, the signals 2026-10-17): each request aborted after ten seconds by an ordinary timer, the server's name kept before it is waited for, `api.shutdown()` given a minute, `stopServers()` in `after()`, and on SIGINT or SIGTERM a handler, set before `before()` and kept until it is done, that removes the server and the work directory and then ends the process by that signal, and errors writing to stdout and stderr ignored | One run of six in the verification of 2026-10-16 was cancelled whole, node:test reporting that the event loop had drained with `before()` pending, and its server was left running: `after()` knew a server only once `startServer()` returned, and a shutdown that never settled would have kept it from stopping one at all. `AbortSignal.timeout()` would not have helped: its timer does not hold the loop open. What never settled was not found (section 7, item 37); with a request made never to settle, the suite was cancelled and its server left before the change, and passed after it (section 8). Ctrl-C then left the server running, as did SIGTERM: node --test handles both and its test files neither, so the file's process ended where it stood, `after()` never run. The handler must be in place before `before()`, which node:test starts while the file is still loading, or a signal during its first `docker` commands meets Node's own handler and ends the process; it must stay until it is done, not be `once`, because node --test answers the signal by sending the file SIGTERM; and node --test exits at once, so the file's next report to it fails on a closed pipe and, unheeded, ends the process before the handler runs. Each was run and left the server, and with all three nothing was left (section 8). Under Node 24.22.1, whose test runner reports in its spec format by default and no longer returns a promise from `test()`, which the harness never used, SIGINT after six and twenty tests and SIGTERM after twelve each left nothing on 2026-10-22 (section 8) | `server?.stop()` after an unbounded `api.shutdown()` again, and a run that hangs or drains leaves its server running; `AbortSignal.timeout()` in the timer's place lets the loop drain under the wait; the signal handler moved below `before()` or without the stream handlers, and Ctrl-C leaves the server running now and then; made `once`, and a SIGTERM to the run, as `timeout` or `kill` sends, leaves it, since node --test's own SIGTERM follows after the handler is gone |
| **Each service's account, declared**: Actual, Ghostfolio, its Postgres, its Valkey, Monica's MariaDB, the household job and openGym's two containers as `PUID:PGID`, with no capability and a read-only root; Wallos as root at start, renumbering www-data to `PUID:PGID`, with six capabilities; linkding as root at start, its servers as 33, with five; Monica and its scheduler as 33:33 from the start | The design asked that every image that allows it run as the stack's account, and the rest be named. Actual's image never switches account and writes only `/data`; Ghostfolio's runs as `node` and writes only `/tmp`; Postgres and MariaDB take `user:`, with their socket directories on tmpfs. Wallos's `startup.sh` must run as root: it renumbers www-data to `PUID` and `PGID`, chowns the web root and starts nginx, php-fpm and cron, so its files are `PUID`'s; CHOWN, DAC_OVERRIDE, FOWNER, KILL, SETGID and SETUID are what that leaves it needing (`startup.sh` at 5.8.2, the same at 5.10.2 but for its move of nginx to IPv4 on a kernel without IPv6, run with these six). linkding's bootstrap chowns its data to www-data at every start and reads no `PUID` (`bootstrap.sh` at 1.47.0), so its tree is 33's, with CHOWN, DAC_OVERRIDE, KILL, SETGID and SETUID. Monica's row above says why 33. Observed in each running container's `/proc`: 2000 with no effective capability for the first five, 33 with none for Monica, Wallos's nginx master root and its php-fpm workers 2000, linkding's supervisord root and uWSGI and its worker 33 (section 8). `validate.sh` holds each `user:` and `cap_add` to these tables | A `PUID` given to Monica or linkding locks the container out of its own state; another capability is reach a compromised container has past itself |
| **A restore puts every file's owner and mode back as recorded**, never `chown -R` | Three accounts write `CONFIG_ROOT`: `PUID`, and 33 for linkding and Monica. A blanket chown to `PUID`, as selfhost-media's restore does, locks both out of their own state. `config.tar` is made and unpacked with numeric owners, and `OWNERS` records each SQLite snapshot's owner and mode, which the restore places by descriptor, never through a link, and refusing anything already there. Tested: owners and modes of all 33 entries identical to the tree before the backup (section 8). `host-prep.sh` then puts each declared tree's top back | Monica cannot write its storage, and linkding's uWSGI cannot read its database, after any restore |
| **Backups on the VM's own disk, an age recipient required, and the copy off the VM the owner's to switch on** | The VM has no second disk. Archives in `BACKUP_DEST`, beside `CONFIG_ROOT`, undo a mistake made in an app and give the drill something to prove; they die with that disk, which the copy off the VM survives. Each archive holds the household's finances, and `.env` holds the single sign-on secrets and the keys that open Monica's and Ghostfolio's data, so `BACKUP_AGE_RECIPIENT` is required: `validate.sh` fails it empty or with a bad checksum, and `backup.sh` fails a night it cannot encrypt `.env` - no recipient, no `age`, or a recipient `age` refuses - after writing the archive with the variable names alone. `BACKUP_OFFBOX_REMOTE` empty is the owner's decision, not a default: `validate.sh` notes it on every run, `host-prep.sh` notes that the archives share `CONFIG_ROOT`'s disk, and `smoke.sh` notes it daily without failing. Proxmox's own backups are left out: the only storage that could hold them, `local`, is on the SSD they would protect (docs/01-proxmox.md, section 3). Decided on 2026-10-09 | An optional recipient leaves the finances and the sign-in secrets in the clear in every archive; a silent empty remote reads as a backup policy that survives the disk |
| **The copy off the VM is a unit of its own, encrypted whole, sent with `copyto` by a key the push proves cannot delete**, ported from the gateway's `backup-push.sh` | Its own unit, `personal-backup-push.service`, timed after the backup (the timers' row below), so a failed upload never reads as a failed backup, never runs inside `backup.sh`'s cleanup and never stops the prune. The archive is encrypted whole to `BACKUP_AGE_RECIPIENT`, whose private half is not on the VM, so a compromised VM cannot read back what it sent. `copyto`, never `sync`, so the push deletes nothing; and since root on a compromised VM reads the same `rclone.conf`, every run writes a probe of a new name beside the archives and tries to delete it for good, failing the unit if it can. A named remote only: an inline connection string carries the key into rclone's command line and the journal, and `validate.sh` and the push refuse one. It waits up to an hour for a running backup, holding the backup's lock only to see it free. The `.pushed` mark beside each archive says what went where, and the backup's prune removes it with its archive (section 8) | A push inside `backup.sh` turns a network blip into a discarded backup; `sync` lets a wrong VM erase the copies; a key that can delete leaves them to whoever takes root here |
| **MariaDB's dump is read inside its container, its password from `MYSQL_PWD`; the drill loads it into a throwaway server of the stack's pin** | `mariadb-dump --single-transaction --routines --events --triggers` reads every table as InnoDB had them at its start and locks nothing against Monica. The password comes from the container's own environment into `MYSQL_PWD`, never onto a command line any local account can read; MariaDB 12.3.2's and 12.3.3's `mariadb` and `mariadb-dump` both honour it. A dump cut short at a statement's end loads cleanly, so its last line, `-- Dump completed`, is required. SQL is read to its end only by a server, so the drill loads each dump into one made for the purpose - no network, read-only, as 999, every capability dropped - and fails a table the dump makes that did not come back, or one it fills that came back empty. A dump keeps the mode its writer's umask gave it, root's alone from a `sudo make backup` under 027 or 077, so the drill makes it readable first, inside its scratch directory, which is root's alone: run with MariaDB 12.3.2, a dump at 0640 failed as not loading before, and one at 0640 or 0600 loaded after (section 8). The drill takes the Postgres and MariaDB images from the stacks' `image:` lines and fails unless each is pinned exactly once, so the drill cannot fall apart from the stack | A dump with `-p` on its command line shows the password in the host's process list; a drill pinned apart from the stack fails every week from the day the stack moves a major |
| **MariaDB 12.3.3**, the newest of the long-term line | Moved from 12.3.2 on 2026-10-10. 12.3.3, released on 2026-08-24, fixes seven CVEs, the worst scored 9.9, and among its other fixes `mariadb-dump` quoting identifiers it had not always quoted (MDEV-40311), which is the dump the backup takes; nothing it changes in defaults, options or packaging reaches this stack, its Galera, SST and RPM items included. The image's entrypoint and `healthcheck.sh` are 12.3.2's but for the version string. The entrypoint upgrades the system tables only when the major or minor changes (`_check_if_upgrade_is_needed`), so a patch within 12.3 starts on the tables as they are: run, 12.3.2's tree started under 12.3.3 saying no upgrade was required, its rows intact. The drill's throwaway server is this pin, read from the stack (`pinned` in `restore.sh`), so it moved with it, and loaded a dump 12.3.3 wrote (section 8). Decided on 2026-10-10 | Left at 12.3.2, the 9.9 stays open; a drill image written into `restore.sh` by hand would fall behind the stack |
| **An unfinished restore is recorded, and the backup refuses while it stands** | Ported from the gateway. A restore that fails after moving `CONFIG_ROOT` aside leaves half a restore in its place, and the next night's archive of it would become the newest and, night by night, prune the good ones. `restore.sh` writes `/var/lib/selfhost-personal/restore-unfinished` just before the move and removes it once the stack is back; a second attempt keeps the first's line, whose tree holds the stack as it was before either. It also refuses at once, changing nothing, while a one-off run of the household job holds a mount of the tree, and stops `personal-household.timer` for the length of the restore, keyed on its being enabled so a retry starts it again. Every way out before the tree is moved - that refusal, a `docker compose down` that failed, a container still running after it - and the restore's end start the timer again, since the tree it reads is then whole; only half a restore leaves it stopped. A container still running also says that the rest of the stack was stopped, and that `make up` starts it | Without the marker, a failed restore becomes the newest archive and pushes the good ones out; without the timer stopped, the mirror writes a budget the moment Actual returns, before the restore has finished |
| **MariaDB's root password is generated**, `MONICA_DB_ROOT_PASSWORD`, read only at the database's first start, with root bound to `localhost` | `MARIADB_RANDOM_ROOT_PASSWORD` prints `GENERATED ROOT PASSWORD: ...` to the container's log, where anything that reads `docker logs` finds it (observed). Generated once by `setup.sh` and never over a database that exists; Monica never signs in as root | A random root password in the log is one more secret in a weaker place than `.env` |
| **Secrets generated once, never over a database bound to them**: `setup.sh`'s `env` step | `GHOSTFOLIO_DB_PASSWORD` and `GHOSTFOLIO_ACCESS_TOKEN_SALT` are bound to `CONFIG_ROOT/ghostfolio-db`, and `MONICA_APP_KEY`, `MONICA_DB_PASSWORD` and `MONICA_DB_ROOT_PASSWORD` to `CONFIG_ROOT/monica-db`: each database took the value when it was made, or encrypted second factors with it, and a new one would not open it. The step asks as root whether each directory holds anything, and refuses to generate a bound secret over one that does, naming where the old value is: every archive's `env.age`. Ghostfolio's database password is hex, as it sits unescaped in `DATABASE_URL`. Monica's are required even with `people` off, as Compose reads every stack file | Generating over a database leaves it unopenable, and Monica's second factors unreadable |
| **Valkey's password through the environment**, not its command line | Given as `--requirepass` on the command Compose writes, it sat in the container's PID 1's command line, tini's, which any account on the host reads in its process list, and Valkey hides only its own arguments once it starts (observed). A shell given the value in its environment passes it to `valkey-server`. `REDISCLI_AUTH` lets the healthcheck authenticate with nothing on its command line either. No persistence: it holds nothing that outlives a restart | Putting the password back in `command:` publishes it to every local account |
| **Valkey at 9.1.3, the newest release, and an alias counted only once its line has one** | On 2026-10-10 `check-tags.sh` reported Valkey newer in another tag shape, `9.2-alpine3.24`. That tag, `9.2-alpine` and `9.2.0-rc1-alpine` are one image, digest for digest, and 9.2 had no release: upstream's tags hold 9.2.0-rc1 alone, of 2026-09-16, upgrade urgency low, and Docker Hub's `alpine` is 9.1.2-alpine. So nothing moved and nothing is held: `check-tags.sh` now counts a tag with fewer leading parts than the pin only once its line holds a release that long and no pre-release, and reports Valkey current; 9.2.0 will be reported when it ships. The same rule passes over Monica's `5.0-apache`, which is `5.0.0-beta.5-apache` by digest, so Monica reads current too, its hold at 4 standing for the first release in 5. Read for that day: 9.2.0-rc1's notes change nothing `--requirepass`, `--save ''` and `--appendonly no` mean; the one change of behaviour they list, active expiry now counting as a change to the dataset, matters only to save points, and there are none. Ghostfolio 3.82.0 ran healthy against 9.2.0-rc1 with the stack's flags, `save` empty, `appendonly no`, `/data` empty and a PING without the password answered `-NOAUTH`; its `valkey-cli` warns on stderr when `REDISCLI_AUTH` is set, which the healthcheck's `grep` does not read (section 8). Decided on 2026-10-10. Moved on 2026-10-27 from 9.1.2 to 9.1.3, of 2026-10-26, upgrade urgency SECURITY, its notes read: GHSA-f4q9-j22m-xqq9, a heap overflow in building cluster mode's Pub/Sub messages, by which a client holding the password might run code with an oversized message; this Valkey runs standalone, behind its password, on Ghostfolio's internal network alone. Beside it, fixes to streams, hashes, sorted sets, modules, `RESTORE`, ACL files and replication, none to anything `--requirepass`, `--save ''` and `--appendonly no` mean, and one for an event loop that spun on a virtual machine whose clocksource is not the TSC (#4707). The image keeps its entrypoint, tini and command; Ghostfolio 3.93.0, and 3.91.0 again, ran with it, and it refused a wrong password (section 8) | Pinning the alias puts a release candidate under a tag that moves; a hold at 9.1 in `HELD` would hide 9.2.0 when it ships |
| **The household mirror's alerts wait for a second failure**, then remind hourly | It runs every fifteen minutes, and one failure is most often Actual being recreated under it by `make update`. `alert.sh` holds the first failure of `personal-household.service`, reports the second in a row and then at most one reminder an hour; a success clears the count through the unit's `ExecStartPost=`. Every other unit runs daily or weekly and reports every failure | Every-failure alerts send nearly a hundred a day while the two IOU accounts disagree |
| **Timers away from the other VMs'**: backup at 02:00, the copy off the VM at 03:50, the drill on Sundays at 04:10, smoke at 05:00, each with up to twenty minutes' random delay | The VMs share the Proxmox host's SSD and the house's uplink. selfhost-apps' backup runs at about 02:40 and selfhost-media's at about 03:15, each with its own twenty minutes' delay, so this one, starting by 02:20, is clear of both; at 02:30 it overlapped the apps' window. The push, at 03:50 to 04:10, starts once selfhost-apps' own push, 03:30 to 03:50, which shares the uplink, and selfhost-media's backup, 03:15 to 03:35, which reads the same disk, have each started; at 03:30 it started with the first and inside the second's window. It waits for this VM's backup if that is still running, and takes the newest archive finished, so its place in the night is for the neighbours, not a guard. Moved on 2026-10-09 | Two nightly backups at once read the same disk twice over; two pushes at once share one uplink |
| **`check-tags.sh` holds within a release line**: Postgres at 18, MariaDB at 12.3, Node at 26, Monica at 4 | A hold keeps a pin within its line rather than at its tag, so a Postgres 18.x patch is still reported, where selfhost-media's hold masked it. Postgres's major is a `pg_upgrade` once there is data; MariaDB 12.3 is the long-term line and 13 a rolling one; the household job is built and tested on Node 26, an LTS line from 2026-10-28 (nodejs/Release's schedule), where it moved from 24 on 2026-10-30 and from 22 to 24 on 2026-10-22, each move a build and a run of the harness; Monica's 5.0 is the abandoned beta. The household lockstep is checked there as well | Holding whole images hides security patches within the line; no hold on Monica offers the abandoned beta as an update |
| **`check-tags.sh --json --min-age DAYS`, for the gateway's dashboard** | The admin dashboard on the Pi shows which pins have an update at least three days old: a timer there runs each repository's own `check-tags.sh`, from a checkout beside the gateway's, as `check-tags.sh --json --min-age 3`, and merges the results. `--min-age` counts a newer release only once it was published that many days before: Docker Hub's `tag_last_pushed` for the tag, else its `last_updated`, both in the listing already read; on GHCR the OCI annotation `org.opencontainers.image.created` on the index or its linux/amd64 manifest, else that image config's `created`. The newer releases are dated newest first, ten at most, and the first old enough is the update; a pin whose newer releases are all younger is reported as waiting, with the newest and its age, not behind, and one whose candidate has no date as unverified, so an undated release never shows as an update. `--json` prints one document and nothing else on stdout: `repo`, `checked`, `min_age_days`, and an entry per line of the report, in its order, with `name`, `ref`, `pin`, `status` (`update`, `waiting`, `current`, `held` or `unverified`), `candidate`, `published`, `major` and `note`; the household lockstep is an entry of its own, `current` or `unverified`, and the job's own image, built here, takes its status. It exits 0 whatever it found, and non-zero only for a usage error, 2, or a crash. A hold still reports a newer release inside its line as `update` or `waiting`; a `held` entry names the newest release beyond the line in its note, not as a candidate. With neither option the report and its exit status are what they were, byte for byte, and `--min-age 0` prints the same (section 8). Decided on 2026-10-23 | A release published an hour ago shown as one to take; a second document or a line of text on stdout breaks the Pi's merge; a non-zero exit for a pin behind reads there as the check failing |
| **Monica's health path is `/login`**, and Wallos's `/health.php` | Monica has no health endpoint, and its `/` redirects to registration at `APP_URL` until its first account exists; the gateway ran Traefik v3.7.14 with a health check that followed such a redirect, and it took the server out of its route, which would leave the couple no way to make that account. `/login` is a plain form before and after. `/health.php` is Wallos's own image's healthcheck. The container port is written in each healthcheck URL, 80 for both, so the gateway's parity reads the path | `/` as Monica's health path makes its first account unreachable through the gateway |
| **Mealie, Vaultwarden, Paperless-ngx, Radicale, Spliit, Immich, a notes app, Grocy, Homebox and Firefly III considered and left out** | Vaultwarden: every Bitwarden client, extension and app calls its API directly and cannot pass forward auth, so it would need a route without Authentik and its own login facing every LAN device, the most exposed app on the VM; somewhere of its own if wanted. Paperless-ngx: Redis, Postgres and OCR at some 0.6 to 1 GB of memory on a 3 GiB VM, and its mobile apps refused by forward auth. Mealie: its audience is the household, not the couple, so it belongs behind `chain-household`, and at v3.28.0 its seeded administrator keeps a password sign-in that `ALLOW_PASSWORD_LOGIN=false` does not close. Radicale: DAV clients cannot pass forward auth, so it needs a route without Authentik, and it has no OpenID; Monica already serves its contacts over CardDAV and CalDAV, behind forward auth (section 7). Spliit: no accounts at all, so forward auth would be its only gate, and every shared purchase entered twice, beside Actual; it remains the ledger's alternative for a partner who will not use Actual (docs/06-household.md, section 10). Considered on 2026-10-09, each at its release of that day. The rest were weighed on 2026-10-10, the brief being read as the couple's finances and relationships first, against that and the VM's 4 GiB of the day, 3 GiB since 2026-10-11, from their documentation, not run. Immich: its documented minimum is 6 GB of memory and two cores, 8 GB and four recommended, for its server, its machine learning and its Postgres with vector search; a photo library wants the HDD this VM has none of (docs/01-proxmox.md, section 2); and its phone app, which does the uploading, is an API client forward auth refuses (section 7, item 16). Memos, Joplin and Trilium: no notes app was asked for, Monica keeps the couple's journal and notes on each person, and Joplin's and Trilium's desktop and phone apps sync to their servers through APIs forward auth refuses; Memos, used in a browser, would fit behind it if one is wanted. Grocy and Homebox: their audience is the household's pantry and belongings, so, as Mealie, behind `chain-household` on selfhost-apps if anywhere. Firefly III: a second ledger beside Actual, every transaction entered in both, and it signs in by its own password or by a `REMOTE_USER` header it takes on trust, which this stack never accepts (the forward-auth row above) | Adding one without its own route decision either breaks its clients behind forward auth or opens a login page to the whole LAN |
| **`validate.sh` pins each app's sign-in settings, capabilities and accounts in tables of its own**: `PINS`, `CAP_ADD` and `RUNS_AS` in its invariants, with one profile per service at most, repository mounts read-only, nothing mounted from outside `CONFIG_ROOT` and the repository, and no named volume | Each row above that fixes a setting is a check, not a comment: a stack file changed without it fails. The gateway's monitor for a service waits for one profile; a named volume is never backed up; a repository file mounted writable is code root runs. A deliberate change to a pinned setting changes `validate.sh` in the same commit, and its row here | A setting relaxed in a stack file passes unnoticed until the app is reached round Authentik |

---

## 6. Conventions

- **Comments** convey intent; no narration of what a line obviously does.
- **Australian English** in prose, and selfhost-media's typography: no em
  dash and no section sign; a spaced hyphen, and "section N" spelled out.
  Docs refer to docs as plain paths, `docs/01-proxmox.md, section 6`.
- **Pins** are exact releases; `make check-tags` reports drift, including
  across tag shapes, and the household lockstep. Holds live in `HELD` in
  `check-tags.sh`, within a release line, beside the pin and in section 5.
  `validate.sh` refuses a tag that names less than a whole release, three
  version parts or Postgres's two, an image without `docker.io/` or
  `ghcr.io/`, and a household job built `FROM` anything less.
- **Option names** are verified against the pinned release's source, not
  memory. Each row above names the file or the run it came from.
- **Secrets** come from `.env` only, never a stack file or template.
- **Optional services** are Compose profiles, never commented out, each
  service under one at most; a job that only ever runs is a profile in
  `RUN_ONLY_PROFILES`.
- **Every address, network and database is declared once**, in
  `scripts/lib.sh`, and the stacks, the firewall template, `backup.sh`,
  `restore.sh`, `host-prep.sh`, `validate.sh` and `smoke.sh` read it there.
- **A setting `validate.sh` pins** - `PINS`, `CAP_ADD`, `RUNS_AS` - changes
  there in the same commit as the stack file, with its reason in section 5.
- **Scripts**: `setup.sh` is the install order and the only place it exists;
  a script is a step, a unit `schedule.sh` installs or a make target, which
  `validate.sh` checks of every one but `lib.sh` and `render.sh`.

### Workflow for any change

```bash
make validate     # the gate
make up
make smoke
```

A change to a published port, a health path, a sign-in setting or a shared
value: run the gateway's `make validate` with this checkout beside it as
well. A change under `tools/household`, or a move of Actual's pin:
`cd tools/household && npm ci && npm test` (docs/06-household.md,
section 9).

---

## 7. Known gaps

1. ~~**A container can open a published port at `VM_PERSONAL_HOST`.** Docker
   DNATs a connection from any bridge to the VM's own address and forwards
   it to the app's bridge, and accepts it there; the forward chain accepts
   the Pi's DNAT'd connections from `LAN_IF` and drops the rest of the LAN,
   but says nothing of a DNAT'd connection from a bridge. Measured on Docker
   29.8.2: probes on `personal_direct` opened Actual's and Monica's ports,
   and probes on `personal_ingress` Ghostfolio's, Wallos's and linkding's,
   each reaching its app without the gateway's forward authentication.
   `smoke.sh` fails it, so `make smoke` fails on the VM until the forward
   chain drops a DNAT'd connection that is not the Pi's, after its two
   `LAN_IF` rules (`ct status dnat counter drop`). That rule was run in the
   stand-in: every probe closed, and the Pi still reached all five ports;
   it is not yet in the template.~~ **Closed** - the template's forward
   chain drops every DNAT'd connection left after the Pi's accept and the
   LAN's drop, ahead of `docker0`'s accepts, `firewall.sh` refuses to keep
   a ruleset without that drop below the Pi's accept, unconditional at the
   start of its line, and `validate.sh` fails it missing, narrowed to an
   interface or a connection state, ahead of the Pi's accept, or behind any
   accept but one of replies alone and the `LAN_IF` rules (section 5). Run
   with the rendered template in network namespaces standing in for the LAN
   and the containers, Docker's DNAT of Ghostfolio's port written by hand:
   the Pi opened it, and a LAN stranger, Monica's address and linkding's did
   not; without the drop, Monica's did. `firewall.sh` itself, in a scratch
   namespace, passed the template through its keep-check and refused the
   drop removed or narrowed (section 8). In the stand-in house, on the first
   build, probes on `personal_direct` opened Actual's and Monica's ports and
   probes on `personal_ingress` the other three, and `smoke.sh` failed both;
   the same rule inserted by hand after the LAN's drop closed all five from
   both networks, its counter at 40 packets, while the Pi still opened all
   five, Actual's discovery still answered from its fixed address and
   `personal_direct` still reached the internet (section 8). The template's
   own copy of the drop was not loaded there, and not run on the VM.
   selfhost-media's template has had the same drop since 2026-10-10.
2. ~~**The first `make setup` ends in a failing smoke test.** The smoke step
   fails until the first-run items of docs/02-install.md, section 4, are
   done - Wallos's and Monica's first accounts, Ghostfolio's sign-up
   closed - and until a backup exists, which no step makes: `setup.sh` has
   no backup step, and the first nightly run is at 02:30. `sudo make backup`
   then `sudo make smoke`.~~ **Closed** - `setup.sh` has a `backup` step
   between `schedule` and `smoke`, which `make reload` skips, so the first
   `make setup` takes an archive itself and its smoke test fails only the
   first-run items, Proxmox's block until docs/01-proxmox.md, section 6,
   is done, and with `BACKUP_OFFBOX_REMOTE` set the copy off the VM until
   the first push, which the step does not make. `--list`, and dry runs of
   the whole order, `--from stack`, `--reload` and `--only backup`, showed
   it so; the step was not run through `setup.sh` against a stack.
3. **Nothing here was run against Authentik itself.** In the stand-in house
   (section 8), a stand-in serving Authentik's paths over TLS under a test
   CA, its clients bound to `personal` as the gateway's blueprint binds
   them, signed both partners in to Actual, Ghostfolio, Wallos and linkding,
   each app making its code exchange from its own fixed address, and
   refused an account outside `personal`. Wallos's guard against
   server-side requests let `auth.${DOMAIN}`, a private address, through,
   which had been read in `ssrf_helper.php` alone. Not run: Authentik
   2026.8.3 itself; Traefik with the gateway's forward authentication and
   wildcard certificate, the stand-in for it routing each name with no
   chain, so only the client's binding refused the stranger; and the
   gateway's blueprint applied to a live Authentik (the gateway's AGENTS.md
   section 7, item 35). Every sign-in was driven over HTTP by a script,
   never clicked in a browser.
4. ~~**The household job's own sign-in was not run.** The harness signed in by
   password and used that session's token, the code path the job takes; the
   bot's sign-in through Authentik, its token read from `account.sqlite` for
   an OpenID account, and its access granted through User Access Management
   were not.~~ **Closed** but for Authentik itself - in the stand-in house,
   `actual-bot` signed in through the stand-in for Authentik and was made an
   ordinary user; the token query in docs/06-household.md, section 3,
   printed the token its browser held; each partner granted it access by
   the request User Access Management sends, `POST /admin/access`, after
   which it listed both budgets, and one partner was refused granting it
   the other's (section 8). Against Authentik it is item 3's. The menus that
   doc names in Actual's interface were read in the 26.9.0 and 26.10.0 web
   bundles, not clicked. That doc now has the bot removed from `personal`
   and deactivated in Authentik once its token is read (section 5); that
   the token then keeps working was read in `account-db` at 26.9.0 and
   26.10.0, not run against Authentik.
5. **The household job's own Dockerfile was not built here.** Build
   containers reach npm's registry only through the test environment's
   proxy, and reached no GitHub, where `better-sqlite3` 12 fetched its
   prebuilt binary at 26.9.0; 13, at 26.10.0, carries it in the package npm
   fetches. A copy differing only by a proxy CA and proxy arguments was
   built and run at each. On 2026-10-22, on Node 24.22.1 and 22.23.4, and on
   2026-10-30, on 24.22.2 and 26.13.0, a copy differing only in its `npm ci`
   line, which read the lock's packages from an npm cache filled from the
   lock on the host, `--offline`, was built with no network at all (section
   8). In the stand-in house the `stack` step stopped at the build, `npm ci`
   reaching no registry, and the job ran on an image whose `src/`,
   `package.json` and `package-lock.json` were the repository's. On the VM
   the build leaves through `docker0`, which table inet personal holds to
   `DNS_SERVERS` and the internet (section 5), and through Proxmox's grant
   of the internet; reasoned from the template, moby's source and `docker0`
   simulated in scratch namespaces, not run on a VM.
6. **The test kernel had no IPv6.** Up to 5.10.1 Wallos's nginx bound
   `[::]:80` alone, so on a kernel booted with `ipv6.disable=1` Wallos ran,
   served nothing and read unhealthy, `setup.sh`'s preflight refused such a
   kernel, as it refused the stand-in house's, and every run of Wallos here
   used a test-only nginx.conf listening on IPv4. From 5.10.2 its start
   script makes that change itself when the kernel has no IPv6
   (`startup.sh` at 5.10.2), run here without the test-only files on
   2026-10-23 (section 8), and the preflight no longer asks for IPv6.
   nginx on `[::]:80` for both families, the VM's case with IPv6 on, has
   not been run here.
7. **No systemd, `ip` or `ping` in the test environment.** The timers never
   fired; the units were checked with `systemd-analyze verify`, and
   `alert.sh` ran with `systemctl` and `journalctl` answering nothing.
   `smoke.sh`'s fixed-address, IPv6, timer and household checks ran against
   stubs, and its `firewall.sh --check` and `pgrep` for their failures
   alone, until the stand-in house, where its fixed-address and IPv6 checks
   ran against the stack itself. That house had no systemd either:
   `schedule.sh` wrote its units into a copy of `/etc/systemd/system` and
   stopped at `systemctl enable --now`, and a stub answered nftables'
   `enable` and `is-enabled` and Docker's restart, which is why `smoke.sh`'s
   `firewall.sh --check` line passed there and its timer and household
   lines failed; no `OnFailure=` or `alert.sh` ran. What review added or
   changed in `smoke.sh` - an unfinished restore, the household model, a
   backend that publishes a port - came after the stand-in house, and ran
   as its code cut from the file, against stubs, not in a run of
   `smoke.sh`.
8. **The host was changed only in copies, but for the stand-in house.**
   `host-prep.sh`'s write of `daemon.json` and Docker's restart went to a
   private copy of `/etc` in every run, its merge into an existing file
   (section 5) included, and the real daemon was never restarted by it. In
   the stand-in house, `firewall.sh` wrote the host's own
   `/etc/nftables.conf`, its `.pre-personal` copy and the drop-in, all put
   back afterwards, and Docker ran on `host-prep.sh`'s `daemon.json` with a
   registry mirror added, installed and restarted by hand; elsewhere
   `firewall.sh` wrote a private copy of `/etc`. `nftables.service` never
   loaded the file at a boot. Proxmox's firewall was absent from the
   stand-in house, and emulated in the smoke harness by one drop.
9. ~~**The firewall's LAN side was loaded, not exercised.** The forward
   chain's `LAN_IF` rules, the Pi's accept and the LAN's drop, and the
   undeclared-bridge drops were parsed by nft and loaded in a scratch
   namespace; the harnesses loaded the template scoped to their own bridges
   so as not to touch other stacks on the shared host.~~ **Closed** but for
   the undeclared-bridge drops - in the stand-in house, with the first
   build's table loaded, the Pi opened all five published ports and a
   television and an admin machine opened none, the LAN's drop counting 50
   packets; the Pi's 9000 and 5432 timed out, and its 22 was refused,
   accepted by the input chain with no SSH server there, as the admin
   machine's was and the television's was dropped (section 8). Nothing
   there sent through an undeclared bridge, whose drops counted none; they
   are held to their shape by `validate.sh` (section 3, invariant 16). The
   check from a LAN client in docs/04-security.md is the proof on the VM.
10. **Monica's mail on 587 is encrypted only where the server offers
    STARTTLS.** Laravel 9.52's mailer, over Symfony Mailer 6.4.7, encrypts
    by the port whatever `MONICA_MAIL_ENCRYPTION` says: TLS from the first
    byte on 465, the certificate verified; on 587, STARTTLS when it is
    offered, and AUTH after it either way, with no setting to require it
    (`MailManager::createSmtpTransport`, `EsmtpTransport`). In the stand-in
    house, Monica's two addresses resolved the server's name and opened 587
    and 465 through their exception, and a server there offering no
    STARTTLS on 587 received an invitation and a password reset with the
    mail account's password, all in clear. So `.env.example` ships 465 with
    `ssl`, and `make validate` notes 587 (section 5); an owner who sets 587
    takes that risk. Not run: STARTTLS on 587 against a server that offers
    it, and 465 against any server; in the image, the transport Monica
    builds is implicit TLS for 465 and not for 587 (section 8). No real
    mail server was reached.
11. **The copy off the VM ran against rclone's local backend.** The delete
    probe was proven with wrappers that could and could not delete; B2's
    and S3's behaviour, `--b2-hard-delete` and `--s3-no-check-bucket`
    among it, is the gateway's, ported and read here.
12. **Proxmox's firewall was walked, not loaded.** `validate.sh` walks the
    file over 3,869 flows with the example values, and `proxmox_firewall`
    prints byte for byte what selfhost-media's does, whose output
    pve-firewall 6.0.6 parsed and compiled (its AGENTS.md section 8). No
    Proxmox host was in reach.
13. ~~**`validate.sh` ran as root alone.** Its `nft -c` through an
    unprivileged user namespace or `sudo -n`, as the operator on the VM runs
    it, is selfhost-media's code, not run here.~~ **Closed** - in the
    stand-in house it ran as the operator, its `nft -c` as that account,
    exit 0, and against Docker's live `personal_*` networks; after the live
    run the tree's ran as `nobody`, both of its nft steps through an
    unprivileged user namespace, exit 0 (section 8). Without `nft`, it notes
    that the firewall was not read as nft reads it, and then neither ties
    the exception to the Pi's 443 to its clients, nor checks each exception
    for a source address, the forward chain for its drop of a container's
    DNAT'd connection, nor the firewall's shape, though it still reads the
    file's statements (section 3, invariant 13); `firewall.sh` still refuses
    to keep a ruleset without that drop.
14. **Some checks read other files' text.** `validate.sh` greps
    `host-prep.sh` for `com.docker.network.bridge.enable_icc=false`, reads
    `EXCLUDES=(...)` in `backup.sh` as one line, reads
    `package-lock.json`'s structure, and reads the stack files' `image:`
    lines with `restore.sh`'s own pattern, so a line Compose takes and the
    drill would miss, quoted say, fails; `firewall.sh` finds the Pi's accept
    and the drop of a container's DNAT'd connection in nft's listing by
    their text. A reformatting breaks them, each failing loudly rather than
    passing.
15. **Session and ID tokens in URLs stay in the gateway's local access
    log.** Actual's sign-in ends at `/openid-cb?token=<session token>`, and
    with `ACTUAL_TOKEN_EXPIRATION=never` that token never expires;
    Ghostfolio's at `/<language>/auth/<token>`, valid 180 days. The
    gateway's Vector blanks both in its off-box copy; its local log and that
    log's archive keep them (the gateway's AGENTS.md section 7, item 34). An
    expiry on Actual's sessions would end the household job's as well. From
    5.8.4, Wallos's sign-out hands Authentik the partner's ID token, which
    carries their name, address and groups (Authentik puts the scopes'
    claims in it unless told not to, `include_claims_in_id_token` at
    2026.8.5), as `id_token_hint` in the end-session URL. It signs no one in
    to Wallos. The off-box copy did not blank it at first: the gateway's
    pattern (`config/templates/vector/remote.yaml.tmpl`) took parameter
    names that end in `token`, and this one ends in `hint` (read, and the
    pattern run over such a line, on 2026-10-22). The gateway's change of
    the same day blanks any name holding `token` (its AGENTS.md section 5,
    the row on Vector), so the off-box copy no longer carries it; the local
    log and its archive keep it, as they keep the others.
16. **Forward auth refuses every client that is not a browser.** linkding's
    browser extension and phone apps, Monica's CardDAV, CalDAV and API,
    Wallos's iCal feed, Actual's desktop app and Ghostfolio's API all meet
    Authentik's sign-in page, and no carve-out is made (the gateway's
    AGENTS.md section 7, item 32). The household job is not one of them: it
    reaches Actual over `personal_apps`.
17. **A forward-auth session lapses after about an hour**, and Actual or
    Ghostfolio left open across it stops syncing until the page is
    reloaded (the gateway's AGENTS.md section 7, item 33).
18. **Monica carries published, unpatched holes.** Stored injection in
    several fields (CVE-2024-54951, -54994, -54996, -54998 and -54999)
    stays open, for the couple alone to reach behind forward auth. Its
    invitation links never expire, whatever the mail says: the key alone
    opens the form until it is used (section 8). Its weekly gravatar lookups
    are dropped by the firewall, which upstream's code tolerates (read, not
    run).
19. **Ghostfolio's token sign-in still answers.**
    `ENABLE_FEATURE_AUTH_TOKEN` hides it, and `POST /api/v1/auth/anonymous`
    takes a security token from any account that has one (read at 3.72.0,
    unchanged at 3.94.0 but for its file's place, and run at 3.82.0 and
    3.86.0 on 2026-10-17, at 3.90.0 on 2026-10-22, at 3.91.0 on 2026-10-23,
    at 3.93.0 on 2026-10-27 and at 3.94.0 on 2026-10-30, section 8).
    Accounts made through Authentik have none until one is made in their
    settings, which docs/02-install.md says never to do; nothing checks that
    none was.
20. **The household job and Actual's owner can read both budgets.** The job
    downloads both whole, and Actual's administrator can open every budget
    on the server; end-to-end encryption would need its passwords in `.env`
    (section 5).
21. **The mirror's open ends.** Payees it makes in the partner's budget for
    copied merchants are never removed. Its grace and match periods, 14 and
    7 days, are constants in `mirror.js`; the zero-sum check counts the IOU
    accounts' history from before `HOUSEHOLD_SINCE`, which must therefore
    agree at the cut-over; `config/static/household/categories.txt` is a
    proposal; and a run that waits five minutes for the lock and gives up,
    exit 75, counts as a failure to its timer, as does `smoke.sh`'s model
    check, as unverified, when the same wait runs out. A purchase the job
    splits keeps its payee, where a rule's split at import blanks it
    (cosmetic). `#theirs` added to a purchase already split by the ratio
    leaves it at the ratio until its lines are edited (docs/06-household.md,
    section 4), run against 26.9.0. **Run Rules** in the register's
    selection menu, which docs/06-household.md offers as the manual way to
    split at once, was read in the 26.9.0 and 26.10.0 web bundles
    (`run-rules`), not clicked.
22. **Some ledger cases were read, not run**: a split with a third line
    added by hand, two IOU legs in one purchase, an IOU account closed or
    taken off budget, and two budgets of one name. A two-line split made by
    hand, one line into the IOU account, is now run: saved through the
    batch the interface saves a split with, not clicked, a 70/30 split was
    copied as a rule's is, with its first non-transfer line's category,
    stamped, and never split again (section 8).
23. **MariaDB's upgrade of its system tables was not run.**
    `MARIADB_AUTO_UPGRADE` upgrades them at the first start of a newer major
    or minor, from a server started without grants (read in its entrypoint).
    A patch is not one: 12.3.2's tree started under 12.3.3 on its tables as
    they were, the entrypoint saying no upgrade was required (section 8).
24. **A lost `MONICA_DB_ROOT_PASSWORD` is not scripted.** `setup.sh`
    refuses to generate one over the database; a new value set by hand
    starts the stack, and root keeps the old one until reset by hand
    (docs/05-operations.md).
25. **A restore onto a host whose `PUID` differs keeps the recorded
    owners.** It says so, and does not renumber them.
26. **Actual's budget snapshots can be archived torn.** Actual rewrites a
    `file-*.blob` in place when a budget is made, reset or uploaded whole,
    never as it syncs; one rewritten while tar reads it is torn in that
    night's archive, and whole in the next.
27. ~~**The remedy for an Actual that did not bootstrap was not run.**
    docs/02-install.md, section 4, removes its account database for a fresh
    first start, which was run; the removal itself, and the export and
    import of budgets made meanwhile, were not.~~ **Closed** but for the
    export and import of budgets made meanwhile - run on 2026-10-16, the
    removal as the step gave it, `.migrate` kept, left Actual answering 500
    to every account request; the step now removes `.migrate` as well, and
    Actual then bootstrapped OpenID as a first start does (section 5). Run
    against 26.10.0's own code on 2026-10-16, and on 2026-10-17 through its
    image, started by Compose from the stack's own service (section 8).
28. **The rebuild after a lost disk was not run end to end.**
    docs/01-proxmox.md, section 4, orders steps that were each run on their
    own: setup's steps one by one, a restore over a fresh tree, the push's
    fetch and decryption. With `BACKUP_OFFBOX_REMOTE` set, root's rclone
    remote is gone with the disk, and the steps there configure it again;
    the smoke test fails the copy off the VM until the first push.
29. **Administrators outside `personal` are refused the couple's apps by
    design**, and the gateway's Homepage tile for Actual links to a route
    that refuses them; its status dot still works.
30. **Five pins were behind on the day they were set.** `make check-tags` on
    2026-10-09 reported actual-server 26.10.0 (with the lockstep), Wallos
    5.8.3, Ghostfolio 3.81.0, MariaDB 12.3.3 and Valkey 9.2 in another tag
    shape. None was moved that day: each is the owner's to read and decide.
    actual-server moved to 26.10.0, with the lockstep, on 2026-10-10, and
    Ghostfolio to 3.82.0, Wallos to 5.8.3 and MariaDB to 12.3.3 the same
    day; Valkey's 9.2 was a release candidate's alias, which `check-tags.sh`
    no longer counts (section 5). ~~Whether this VM's timers clash with
    selfhost-apps' on the same disk was not checked either.~~ **Closed** -
    they did: the backup's window, 02:30 to 02:50, overlapped
    selfhost-apps', 02:40 to 03:00. It now starts at 02:00, by 02:20
    (section 5).
31. **Some of `smoke.sh`'s failures were read, not driven.** Its nine runs
    planted most faults (section 8), but none of these: Wallos's sign-in
    page without its link to Authentik; Ghostfolio's `enableAuthOidc`
    missing or `enableAuthToken` present, where only `createUserAccount`
    was planted; `VM_PERSONAL_HOST:9000` answering; an engine
    `PERSONAL_DATABASES` names that smoke does not know; linkding's accounts
    unreadable, and Monica's `/login` or `/register` answering something
    unexpected. A database or cache publishing a port was driven only as
    the backend loop cut from the file, against stubs, after review. Each
    reads as able to fail; none has been seen to.
32. ~~**`validate.sh` read the firewall's exceptions, not its shape.** It
    printed `invariants hold: networks, firewall, ...` while reading only
    the drops and accepts keyed to fixed addresses. On a scratch copy in the
    live run, each of these alone left it at no failure: the LAN's drop
    removed; the Pi's accept removed, or widened to any LAN source; each
    egress drop, `personal_direct`'s, `personal_ingress`'s and the internal
    networks', removed; an undeclared-bridge drop removed; SSH accepted
    from the whole LAN; `tcp dport 8080 accept`, or a bare accept, in the
    input chain. The stand-in house's own `iifname "eth0" accept` validated
    clean as well. `smoke.sh` catches the egress drops at run time alone and
    says it cannot see the LAN's side, and `firewall.sh --check` compares
    with whatever the template says, so the LAN's drop and SSH's limit were
    Proxmox's alone.~~ **Closed** - `validate.sh` holds the firewall's
    shape (section 3, invariant 16). 28 crafted templates, each a fresh copy
    with one change, each failed it with its own line; on the tree before,
    21 of the 24 that apply there had passed (section 8).
33. ~~**A container on `docker0` reached every host at home.** table inet
    personal accepted Docker's default bridge whole. In the stand-in house,
    with the table loaded, an ad hoc `docker run` opened the television's
    8080 and the Pi's 80 and 3128, where a probe on `personal_direct` opened
    none; Proxmox's firewall alone stood in its way, where section 1 holds
    every limit twice.~~ **Closed** - `docker0` is held to `personal_direct`'s
    rule, DNS to `DNS_SERVERS` and the internet, never a private address,
    and `validate.sh` holds it there (section 5). Run with `docker0`
    simulated in scratch namespaces (section 8); not on the VM, nor the
    household build through it (item 5). selfhost-media's template has
    held `docker0` to DNS and the internet, never home, since 2026-10-10.
34. ~~**The firewall checks shared blind spots selfhost-apps' review found
    in its own.** That review walked its firewall and found a named set of
    interfaces or protocols read as one name, a container at a fixed address
    walked from another address, IPv6 below 2^32 walked as IPv4, and a
    second table and anything but TCP and UDP not walked at all. Here the
    shape check, which walks no flow, already failed every one of them but
    the second table wherever it let something past a drop or into the VM,
    as it fails `@ssh_from` widened beside a Pi merged with `ADMIN_SUBNET`
    and an exception widened to any port. But a second table in the rendered
    file, a `flush ruleset`, which Debian's own `nftables.conf` opens with,
    and a delete of another table each passed, nft listing table inet
    personal alone and no trace of the last two; and the walk of Proxmox's
    firewall met an IN accept keyed on one host at home, or on a destination
    but the VM's own address, and any rule keyed on an IPv6 address, at no
    flow, each passing.~~ **Closed** - `validate.sh` reads the rendered
    file's statements and fails any but table inet personal replaced, and
    any table nft makes of it beside this one (section 3, invariant 13); the
    walk takes every address a rule names, at its edges and in its own
    family, as a sender and as where it sends (invariant 15). Run on scratch
    copies; not on the VM (section 8). Two parts stay open. An exception of
    the three shapes, DNS, the Pi's 443 or Monica's mail, keyed on a fixed
    address, passes from an internal network as from any other; Docker's
    internal flag, which `host-prep.sh` sets and `validate.sh` compares with
    Docker's networks, is what leaves it no way out. And `make firewall`
    loads the file without `validate.sh`, so a template edited to flush the
    ruleset is refused only where `validate.sh` runs: `make validate`,
    `setup`, `reload`, `up`, `restart` and `update`.
35. ~~**A purchase categorised after its import was never shared.** Actual
    26.9.0 runs rules only on a transaction being created or imported, never
    on a saved edit, and an Australian bank's OFX or CSV arrives
    uncategorised: a purchase given a `Shared` category or `#theirs`
    afterwards stayed whole, so it reached neither IOU account and the
    zero-sum check still agreed. The harness had imported every purchase
    with its category already set, so the path the couple would take was
    never run.~~ **Closed** - every mirror run first splits such a purchase
    as S or G would (section 5). The harness reproduced the gap against
    26.9.0 before the fix, and after it the job's splits equal the rules'
    line for line (section 8). On the VM, statements from a real bank were
    not imported.
36. **A newer client's sync messages pass the job by unannounced.** From
    26.10.0 the budget engine defers a synced message for a table or column
    it does not know, as one from a newer Actual would carry, where 26.9.0
    failed the sync. The job then mirrors and checks what it knows, and the
    API's warning goes to the console the job silences (`src/log.js`). The
    web interface comes from the server, at its version, so only Actual's
    desktop app, newer than the server, could send one. Read in
    `@actual-app/core` at 26.10.0 (`sync/index.ts`, `apply`), not run.
37. **Why one run of the household harness was cancelled whole was not
    found.** In the verification of 2026-10-16, one run of six drained its
    event loop about a second into `before()`, inside `startServer()`'s wait
    for `/health`, with a request that never settled; the fourteen runs
    that followed, its sceptics' among them, and some thousands of health
    requests made as that wait makes them never did it again. The
    harness now aborts each request of that wait after ten seconds, and
    removes its server whatever `before()` or the API's shutdown did
    (section 5). A request deaf to its abort still cancels the suite, the
    server removed; and a shutdown that never settles leaves the test
    process running on the API's own handles until it is killed, the server
    removed after a minute (section 8). Eleven whole runs against the
    server's image on 2026-10-17 did not do it again either.
38. **Up's feed was not run against Up.** Its stand-in serves what Up's
    published API and tim-smart's sync describe: round-ups as transactions
    of their own, "Round Up", a transfer to the saver; cashback inside the
    purchase it paid back; a payment's reference in its `message`. Where
    the app makes a token, under Data sharing, is from search results. The
    first real month, and a week of dry runs beside the statements imported
    by hand (docs/plans/bank-feeds.md, section 12), settle each; meanwhile
    the balance check notes any account where the stand-in was wrong.

39. ~~**openGym was read, not run.**~~ **Mostly closed on 2026-11-06.**
    Until then neither image could be pulled here, GHCR's blobs coming from
    a host this test host's proxy refused. On 2026-11-06 GHCR served both,
    and 1.4.3 then 1.4.4 ran under `stacks/gym.yaml` itself (section 8):
    nginx-unprivileged and the server as `PUID` on read-only roots, the
    server on an internal network with no way out, a passkey made and
    signed in with in Chromium, and a profile's data carried across the
    upgrade. Still not run: the passkey ceremony behind the gateway, on
    `gym.${DOMAIN}` with Authentik in front, `recover.js` through
    `docker exec`, the backup and restore of `CONFIG_ROOT/opengym`, and the
    two containers' memory. `make smoke`'s checks of openGym ran against
    canned answers (section 8).
40. **The architecture review's findings are open** (selfhost-gateway's
    docs/11-architecture-review.md, 2026-11-06). Those that reach this VM:
    its operating system is outside the repository, with no unattended
    security updates and no SSH policy but the firewall's (F2); nothing
    runs `validate.sh` or `smoke.sh` on a pull request (F3); images are
    pinned by tag, not digest, and Wallos and the household job are built
    here at deploy (F4); no whole-VM backup (F5); this file mixes current
    state with its history (F7); Wallos's patch is re-read by hand at each
    release (F8); and the bank feeds' tokens, like every secret here, reach
    their containers through the environment (F11). Its section 5 is the
    path; each closes as its remedy lands.

---

## 8. What was run, and what it showed

A stand-in for the house was built around the test host playing the VM, on
2026-10-09. `lan0`, a veth to a switch in its own network namespace,
carried `VM_PERSONAL_HOST`, 192.168.0.23. On the switch were the Pi at
192.168.0.2, answering DNS, serving Authentik's paths at
`auth.standin.test` from a stand-in over TLS under a test CA, routing
`budget`, `wealth`, `subs`, `links` and `people` to the published ports
from a stand-in for Traefik, answering every host on 80, and answering 403
on 3128 in Squid's place; a television at .50; an admin machine at
.225, inside `ADMIN_SUBNET`; and a router at .1. Beyond the router was a
stand-in internet: resolvers at 1.1.1.1, 8.8.8.8 and 8.8.4.4, an address
echo at 1.1.1.4 and a mail server at 1.1.1.5. Only the containers'
`172.29.0.0/16` was routed into it; the host's own traffic kept its uplink.
The stack ran as `personal` itself, from a copy of the first build, before
review's changes (section 7, item 1), installed by `setup.sh` step by step
as an operator account in the `docker` group with `sudo`, its `.env` naming
the stand-in's values, Monica's mail on the stand-in server's 587 with
`tls`, and `BACKUP_OFFBOX_REMOTE` empty. Three things were changed for the
test alone: a Compose override had Actual, Ghostfolio, linkding and Wallos
trust the stand-in's CA; Wallos's nginx listened on IPv4, the host's kernel
having no IPv6 (section 7, item 6); and the input chain gained, as its
first rule, `iifname "eth0" accept`, which kept the host's own uplink while
the table was loaded. The host was Ubuntu 24.04 with Docker 29.8.2 and
Compose 5.6.0, not Debian 13, and had no systemd: `host-prep.sh` wrote
`daemon.json` into a scratch `/etc/docker`, and `schedule.sh` its units
into a copy of `/etc/systemd/system`, a stub answering `systemctl`
(section 7, items 7 and 8). Afterwards the host's routes, rules, nft
tables, `daemon.json` and `/etc/nftables.conf` were as they had been
before.

- Installing, step by step:
  - `validate.sh` passed as the operator in 2.2 s, its `nft -c` as that
    account, noting `BACKUP_OFFBOX_REMOTE` empty and `shellcheck` missing.
    With the override in `COMPOSE_FILE` it passed once the override's files
    were inside the repository, and with them outside failed each mount as
    outside `CONFIG_ROOT` and the repository.
  - `preflight` refused the kernel for want of IPv6 alone, having no check
    of the distribution; before `lan0` existed, it refused because
    `LAN_IF` did not hold the VM's address.
  - `env` generated the eight secrets in their shapes; run again, it said
    every secret was already set.
  - `host` made the account `personal`, 2000:2000, the trees, www-data's
    for linkding and Monica, and the five networks with their bridges,
    ranges, `internal` and ICC off; its `daemon.json` went to the scratch
    copy, and its restart to the stub. Run again, it said Docker's
    configuration was already correct and changed nothing.
  - `firewall`, answered `no`, reverted and left no table; answered `keep`,
    it kept the table, saved `.pre-personal`, wrote the drop-in, and
    `firewall.sh --check` found nothing to do.
  - `stack` pulled the eight images and stopped at the household job's
    build, `npm ci` reaching no registry (section 7, item 5); the step's
    remaining `docker compose up -d --remove-orphans --wait` brought all
    nine services to healthy in 75 s.
  - Actual bootstrapped OpenID at its first start, through the Pi's 443
    under the test CA: `/account/needs-bootstrap` read bootstrapped, OpenID
    alone and multi-user.
- The LAN's way in, through the first build's table:
  - The Pi opened every published port: 5006 with 200, 3333 with 301, and
    8282, 9090 and 8181 with 302. The television and the admin machine
    timed out on all five, and the counter on `nothing else from the LAN
    reaches a container` went from 0 to 50.
  - The Pi's 9000 and 5432 timed out, and its 22 was refused, accepted by
    the input chain with no SSH server there to answer. In the stand-in's
    own proof, with the same table, the admin machine's 22 was refused the
    same way and the television's dropped.
- Egress, from throwaway probes on each network's dynamic addresses:
  - `personal_direct` reached the echo's 80 and 8080 and resolved
    `example.org` through the Pi. It reached none of the Pi's 443, 80 and
    3128, the television's 8080, which was listening, and its neighbours'
    9000, 80, 9090 and 3333.
  - `personal_ingress` reached nothing: no internet, no DNS, no Pi, no LAN
    and no neighbour. `personal_apps`, `personal_folio` and
    `personal_people` reached nothing, the VM's own ports included.
  - Counters moved: `personal_direct`'s egress drop from 0 to 20,
    `personal_ingress`'s from 0 to 43, and the two bridges' drops of
    themselves from 0 to 35 and from 0 to 20.
  - The controls: the host reached each of those neighbours' ports; the
    internal networks kept ICC, `personal_apps` reaching Actual,
    `personal_folio` Ghostfolio's Postgres and its Valkey, which answered
    `-NOAUTH`, and `personal_people` Monica's MariaDB; across networks,
    each attempt failed.
- A container at a published port, the hole section 7, item 1, records: a
  probe on `personal_direct` opened Actual's 5006 and Monica's 8181 at the
  VM's own address, one on `personal_ingress` Ghostfolio's 3333, Wallos's
  8282 and linkding's 9090, and `smoke.sh` failed both. `ct status dnat
  counter drop`, inserted by hand after the LAN's drop, closed all five from
  both networks, its counter at 40 packets, while the Pi still opened all
  five, Actual still fetched its discovery from 172.29.2.10 and
  `personal_direct` still reached the internet; removed again,
  `firewall.sh --check` was clean. It is the rule the template now has.
- An ad hoc `docker run` on `docker0`, with the table loaded, opened the
  television's 8080 and the Pi's 80 and 3128, and not the admin machine's
  22; from `personal_direct` the same three were dropped (section 7,
  item 33).
- The fixed addresses' exceptions:
  - Actual's 172.29.2.10 fetched its discovery on the Pi's 443, and was
    refused the echo's 80, the Pi's 80 and the mail server's 587; a dynamic
    address on `personal_ingress` was refused the Pi's 443.
  - Wallos's, linkding's and Ghostfolio's fixed addresses each reached
    their client's discovery on the Pi's 443 and the echo, and timed out on
    the Pi's 80 and the television's 8080.
  - Monica's and its scheduler's resolved `smtp.standin.example` to
    1.1.1.5 and opened its 587 and 465, and timed out on its 25 and 80, the
    echo's 80 and 443, and the Pi's 443 and 80.
- Sign-in, from a script acting as a browser on the television, through the
  Pi's stand-in for Traefik, the code exchanges each from its app's fixed
  address:
  - Actual: alice signed in, with PKCE, and was made its administrator, the
    owner; bob was made an ordinary user; eve, outside `personal`, was
    refused by the stand-in. A posted password, or a header, was refused,
    every login being OpenID's, and `/account/bootstrap` answered
    `already-bootstrapped`.
  - Ghostfolio: alice signed in and was made `ADMIN`, keyed on `sub`, with
    no security token; bob was made a user; eve was refused. Sign-up,
    switched off as alice, left `enableAuthOidc` alone among its
    permissions, and an anonymous `POST /api/v1/user` got 403.
  - Wallos: the first visit was sent to register, and the household
    account was registered with alice's address; alice, then bob, signed in
    through the stand-in and landed in it, the database holding one user,
    `household`, keyed on the claim `household`, with two sign-in tokens. A
    posted password was refused, and eve. Its guard against server-side
    requests let the code exchange to `auth.standin.test`, a private
    address, through.
  - linkding: alice and bob each got an account of their own at their
    first sign-in, with no usable password; a bookmark posted through the
    Pi with an `https` origin passed its CSRF check; eve was refused.
  - Monica: the first account registered through the Pi, and `/register`
    then answered 403. An invitation to bob and a password reset were each
    delivered to the stand-in's mail server from 192.168.0.23 on 587, which
    offered no STARTTLS: the mail account's password and both mails went in
    clear (section 7, item 10). The reset, asked for with
    `Host: evil.example` straight at 192.168.0.23:8181, still mailed a link
    to `https://people.standin.test`, and the mailed invitation's link
    answered 200.
- The household ledger, against the stack's own actual-server 26.9.0:
  - alice and bob each made a budget through `@actual-app/api` with their
    own session. `actual-bot` signed in through the stand-in and was an
    ordinary user, and docs/06-household.md, section 3's query printed the
    token its browser held. bob was refused granting access to alice's
    budget, `file-denied`; each partner granted `actual-bot` access by
    `POST /admin/access`, as User Access Management does, and the bot then
    listed both.
  - `make household-check` failed first, naming the missing IOU accounts
    and `Shared` groups. Converge, run as `./scripts/household.sh converge`
    since `make household` stopped at its build, made the IOU accounts, the
    `Shared` groups with their nine categories and rules S, G and T in both
    budgets; the check then passed, and a second converge changed nothing.
  - Imported: Coles 150.00 in Groceries, split 90.00 and 60.00; Telstra
    45.00 tagged `#theirs`, 0.00 and 45.00; Sushi Train 85.00 in Dining
    out, 34.00 and 51.00. `make mirror DRY_RUN=1` changed nothing;
    `make mirror` added two copies one way and one the other and stamped the
    split lines; `make settle` said `Bob owes Alice 54.00` from both
    budgets, and that the two IOU accounts agree; a rerun found nothing to
    copy.
  - A split edited to 75.00 and 75.00: one copy changed, 69.00 on both
    sides. Sushi Train deleted: one copy deleted, 120.00 on both. A
    settlement imported on one side: a pending note and exit 0; on both,
    neither owed the other.
  - -5.00 typed by hand into `IOU Alice`: `make mirror` failed, saying the
    two IOU accounts disagree, and `make settle` that they differ by 5.00,
    the row left as it was; removed, the mirror passed. No line of the
    mirror's or the check's carried an amount or a payee.
- `schedule.sh`, with `HOUSEHOLD_MIRROR=true` and `ALERT_URL` set, wrote
  `personal-alert@.service` and the backup, drill, smoke and household
  units into its copy, retired the push's, and stopped at
  `systemctl enable --now`. `systemd-analyze verify` passed the nine units,
  and failed a control broken on purpose.
- Backups, the drill and a restore:
  - `sudo make backup` took 1.2 s: six SQLite snapshots, `pg_dump` and
    `mariadb-dump`, `MANIFEST`, and `OWNERS` with 33:33 for linkding's and
    2000 for the rest; `env.age` decrypted with the test key to `.env` byte
    for byte.
  - `sudo make drill` passed in 9.3 s: six databases, the Postgres dump
    read, and `monica.sql` loading 95 tables and 920 rows. Four damaged
    copies were each refused: bytes flipped, at gzip's `invalid compressed
    data`; `wallos.db` changed under a stale `MANIFEST`, at its checksums;
    the same with `MANIFEST` recomputed, as a malformed database; and
    `monica.sql` truncated, as stopping short of its end.
  - Markers were made in Actual, a transaction, in Monica, a contact, and
    in Ghostfolio, an account; a backup was taken, and the markers deleted,
    each then counting 0. `make restore`, answered `restore`, took 55 s,
    all nine containers healthy within about 30 s of starting, and each
    marker counted 1 again. The owners of all 200 archived entries matched
    the tree before; four of Monica's modes had gained group write from its
    own entrypoint, which the archive held as they were. Each process ran
    as before: 2000 with no capability for Actual, Ghostfolio, Postgres,
    Valkey and MariaDB, 33 for Monica and its scheduler, root with their
    listed capabilities for Wallos and linkding. The unfinished-restore
    marker was gone, and the next backup, `make settle` and `make mirror`
    worked.
- `smoke.sh`, given the stand-in's trace in `SMOKE_TRACE_URL`, ran in 53 s:
  47 OK lines and 8 FAIL. Two were item 1's hole, from each outward
  network. Six were the stand-in's: the Pi's 80 answering, with no Proxmox
  firewall; `traefik.`, `dns.` and `vpn.` answering 404, not the gateway's
  418, the stand-in Pi having no `recovery-refused`; the timers not
  enabled, and the household service never run, with no systemd. With its
  default trace, which the stand-in does not serve, it failed its egress
  control once and passed over the egress probes, the rest alike. So with
  the stack installed as `personal`, `smoke.sh` ran whole and failed the
  published-port hole since closed and what the house lacked - Proxmox, the
  gateway's 418 and systemd - and nothing else, as docs/04-security.md said
  until this record took it over.
- Not run there: Authentik itself, and the gateway's Traefik with its
  forward authentication and certificate (section 7, item 3); the household
  job's build (item 5); systemd, so no timer, `OnFailure=` or load of the
  firewall at boot (item 7); Proxmox's firewall, IPv6 and Debian 13;
  `host-prep.sh` against the host's own `/etc/docker`; STARTTLS on 587
  against a server that offers it, and 465 end to end (item 10);
  `backup-push.sh` and rclone, `make reload`, `check-tags.sh`, and a
  restore onto a fresh tree or after a `PUID` change; every app's own
  interface, each flow being HTTP or the API; and Monica's partner
  registering through the invitation, and its second factors.

The rest of this section ran on 2026-10-09 on that shared test host,
without the stand-in house: Docker 29.8.2 with Compose 5.6.0, on a Linux
6.18 kernel without IPv6, with no systemd, no iproute2 and no Proxmox, and
with other agents' stacks running beside it. GHCR's blob host was out of
reach, and Docker Hub's images came through `mirror.gcr.io` under Docker
Hub's digests. So that nothing here touched
another stack, each harness ran a renamed copy of the repository - its
project, its networks on `10.23x.0.0/16` and its ports on a loopback address
of its own - except where `personal` is named. Each removed its containers,
networks and test trees when done; the host's ten Docker volumes predate
every run.

- The stack, as Compose resolves it, with a filled test `.env`:
  - `docker compose config -q` passed for `COMPOSE_PROFILES` empty,
    `people`, `jobs` and `people,jobs`, resolving 6, 9, 7 and 10 services;
    with every profile on, each network was external with a `personal_*`
    name, each service had `no-new-privileges` and `cap_drop: ALL`, and
    each port's host address was `VM_PERSONAL_HOST`. With
    `MONICA_DB_ROOT_PASSWORD` emptied it failed on the `:?` message with
    `people` off as well.
  - Every long-running image ran under Compose, renamed, and all nine
    services reached healthy under `up --wait`, again after
    `--force-recreate`, and after the scheduler and the database were
    restarted. Read from each container's `/proc`: Actual, Ghostfolio, its
    Postgres and Valkey and Monica's MariaDB ran as 2000 with no effective
    capability; Monica and its scheduler as 33 with none; Wallos's nginx
    master as root with its six, its php-fpm workers as 2000; linkding's
    supervisord as root with its five, uWSGI and the task worker as 33.
    Every read-only root took. The image digests matched the research's
    pins.
  - Three healthchecks were made to fail: Actual's against a closed port
    and an answer without `UP`; Valkey's ping without a password and with a
    wrong one, `NOAUTH` and `WRONGPASS`; the scheduler's with
    `send:reminders` two hours stale, with its row deleted, and killed by
    its timeout with the database paused, recovering a minute after. The
    other six - Ghostfolio's, Postgres's, Wallos's, linkding's, Monica's
    and MariaDB's - were seen passing alone.
  - Measured, idle with no data, two to four minutes after all nine were
    healthy: 0.9 to 1.1 GiB together, each under 0.5% of a core. Ghostfolio
    took 400 to 436 MiB, Actual 48 to 240 MiB, linkding 151 to 178 MiB,
    MariaDB 137 MiB, Monica 47 to 56 MiB, its scheduler 37 MiB, Postgres 39 to
    45 MiB, Wallos 15 MiB and Valkey 4 MiB. The nine images, the household
    job's included, take 5.3 GB; `CONFIG_ROOT` after a first start, 222 MB, of
    which MariaDB 172 MB and Postgres 49 MB.
- The firewall:
  - The template rendered with the example values, `firewall_values`
    printed nothing, `nft -c` passed, and the file loaded twice in a scratch
    namespace, the second load proving the replace-own-table preamble.
  - Its forward chain, renamed to scratch bridges with the input chain and
    the `LAN_IF` lines removed, decided nine cases as designed, a counter
    naming the rule behind each drop: a neighbour on the internal network
    reached; a neighbour on `personal_direct` dropped by the bridge's own
    rule; a fixed address there opening the Pi's 443 and a dynamic one
    dropped; a dynamic one reaching the internet's 443; Actual's address
    opening the Pi's 443 and a dynamic one on `personal_ingress` dropped;
    Monica's and Actual's addresses refused the internet's 443.
  - Where Docker's resolver sends a container's lookups, measured with nft
    counters: with the host's own servers, from the host's namespace, a
    forward drop changing nothing; with `--dns`, as `daemon.json` sets it,
    from the container's address through the forward chain. The same was
    read in moby docker-v29.0.0 (section 5).
  - `firewall_values` named each bad value: a bad `LAN_IF`, a Pi inside
    `172.29.0.0/16`, a public Pi, a loopback resolver, a resolver that is no
    address, an `ADMIN_SUBNET` of /16 and one with host bits set.
    `proxmox_firewall` printed byte for byte what selfhost-media's does for
    the same values, 31 lines with two resolvers, and refused a VM address
    that was none.
  - `firewall.sh`, in a private network and mount namespace with a copy of
    `/etc` and a stand-in Docker table: `--check` with nothing loaded failed;
    `keep` loaded the table, kept the old `/etc/nftables.conf` as
    `.pre-personal` and wrote the drop-in; a rule deleted from the live table
    failed `--check` with a diff naming it; `no` restored the previous
    table; a removed drop-in failed `--check`, and a plain run then wrote it
    without asking; an edited `/etc/nftables.conf` failed with a diff; a bad
    `LAN_IF` was refused with nothing changed; the stand-in Docker table
    survived throughout.
  - `render.sh` failed an empty `DNS_SERVERS`, a variable missing from
    `VARS` and an unset `RENDER_SRC`, removed an output with no template,
    and rendered nothing with no tree named.
- Sign-in, without Authentik (section 7, item 3):
  - Actual's configuration resolved to `trustedProxies` the Pi, login
    method and allowed methods `openid`, token expiry `never` and user
    creation `login`. With no identity provider, `needs-bootstrap` read
    `bootstrapped: false`, the hazard `smoke.sh` fails.
  - Ghostfolio started with no identity provider, its endpoints being
    given; `/api/auth/oidc` answered 302 to `/application/o/authorize/` on
    `auth.<domain>`, and its global permissions were `enableAuthOidc` and
    `createUserAccount`.
  - linkding's `/oidc/authenticate/` answered 302 with PKCE and the
    redirect `https://links.<domain>/oidc/callback/`.
  - Wallos, against a stand-in token and user-info server: the sign-in page
    offered Authentik alone, with the scope `openid email profile wallos`
    and the redirect `.../index.php`; a local registration with the first
    partner's address made account 1; that partner, `email_verified` and
    `wallos_account: household`, linked the claim to account 1; the second,
    another `sub` and address and the same claim, signed in to account 1,
    two login tokens on it; a missing claim was refused; another claim with
    an unknown address got `oidc_user_not_found` and made no account; a
    posted password was refused.
  - Monica: with `Host: evil.example`, every link was still
    `https://people.<domain>`; `/register` served the first account's form;
    MariaDB's log held no root password. Under Apache, `.php`, `.PHP7` and
    `.phtml` in the uploads answered 403, and a `.txt` and a file with no
    extension were served as text. A throwaway Apache with
    `zz-hardening.ini` reported `register_argc_argv`, `expose_php` and
    `display_errors` off and sent no `X-Powered-By`; without it, all three
    on and `X-Powered-By: PHP/8.2.34`.
  - Monica's key: inside `monica:4.1.2-apache`, Laravel's encrypter took 32
    raw bytes and the base64 of 32, and refused 31 bytes and the base64 of
    16, which `validate.sh` holds `MONICA_APP_KEY` to.
- The household ledger (`tools/household`, against
  `docker.io/actualbudget/actual-server:26.9.0` run hardened, two budgets
  made through `@actual-app/api` 26.9.0):
  - The harness passed 25 of 25 from source in 45.5 s, and 25 of 25 with
    each step run in the built image, read-only with every capability
    dropped, in 64 s. It covers refused configuration and tokens; converge
    creating, idempotent, `--check` naming drift and putting it back by the
    rule's own ID, a stray split rule reported and left; the rules on
    import; the mirror's dry run, adds, rerun, an edit, a deletion, copies
    changed by hand, drift it did not make, settlements pending and stale,
    old and recent cut-overs, and an encrypted budget's new sync ID; and the
    lock. No line of the mirror's output carried an amount or a payee.
  - Ten mutations, each on a scratch copy, each made the harness fail:
    no stamping of split lines (#4805); a check that always agrees; a
    mirror touching any row; no pending allowance; an amount in the output;
    `HOUSEHOLD_SINCE` ignored, which first passed because every cut-over
    tested was older than the settlement window, until a recent one was
    added; no drift reported; no stray detection; rules recreated rather
    than corrected; the lock opened without `O_EXCL`.
  - After review, three cases were added: one settlement's two sides dated
    20 and 22 days ago; T with its text condition deleted, and then a copy
    of T moved to another stage beside it; and a category of a `Shared`
    name added in a group after `Shared`. The harness passed 28 of 28 from
    source, and each new case, run alone against the code before it,
    failed: the settlement as not matched in 14 days with both accounts
    agreeing, T as lacking with the changed rule unnamed, and the copy
    moved to the other group.
  - Through Compose and `scripts/household.sh`, renamed, as 2000 with a
    read-only root on an internal network alone: each command with
    `HOUSEHOLD_*` empty exited 2 naming exactly what it needs; `check`
    failed, converge created, `check` passed; the worked example of
    docs/06-household.md, section 2, imported and mirrored, gave "Bob owes
    Alice 54.00" from both budgets, "IOU Bob and IOU Alice agree", and the
    category totals that section states. Two runs at once: the second
    waited for the lock, both exited 0, no lock was left. With Actual
    stopped, starting and removed, the script said `exited`, `starting` and
    `not there`, each exit 1; the first version said `unhealthy` for a
    stopped container, Docker keeping its last health, and was fixed.
  - The image, built from the repository's Dockerfile with a proxy CA added
    (section 7, item 5): `better-sqlite3`'s musl binary installed with no
    compiler, loading SQLite 3.53.2, on Node v22.23.3, the base
    `node:22.23.3-alpine` at the digest Docker Hub lists. The lock file
    holds 69 packages, each from registry.npmjs.org with a sha512
    integrity.
- Backups, the drill and a restore, on the real stack under project
  `personal`, from a test copy, its ports on a loopback address, with data
  seeded in each app:
  - `backup.sh` took 1.3 s: five SQLite databases, linkding's in WAL mode
    among them, `pg_dump` and `mariadb-dump`, a `MANIFEST` over ten files,
    `OWNERS` recording 33:33 for linkding's and 2000:2000 for the rest;
    `config.tar` with numeric owners and none of `ghostfolio-db`,
    `monica-db`, `monica/framework`, a live database or its `-wal` or
    `-shm`; `env.age` decrypting with the test key.
  - It failed, as designed: Ghostfolio's Postgres stopped; Monica's MariaDB
    stopped with `people` on (with it off, a note and an archive);
    `BACKUP_KEEP=0`, writing nothing; the restore marker present; the
    recipient empty, writing the archive with `env.names` and then failing.
    With `BACKUP_KEEP=3` the prune kept the three newest and removed a
    pruned archive's `.pushed` mark and an orphan mark.
  - The drill passed in 15.7 s: five databases and their owners, the
    Postgres dump parsing, the MariaDB dump loading into the throwaway
    server, 95 tables and 741 rows. Each of twelve tamperings failed it: a
    `MANIFEST` mismatch, a corrupted page, an `OWNERS` line missing, extra
    or garbled, a truncated Postgres dump, a truncated MariaDB dump, a bad
    statement, an appended `DELETE`, a `DROP` with foreign keys off, every
    `INSERT` removed, an archive with no database, and the stacks pinning
    MariaDB twice; an image that could not be pulled left the dump
    unchecked, and failed.
  - A restore, after data had changed in all four apps, finished in 88 s
    with all nine services healthy: linkding back to three bookmarks, Wallos
    to two subscriptions, Monica's migrations to 276, Ghostfolio's tags to
    three; the owners and modes of all 33 archived entries identical to the
    tree before the backup; the household timer stopped and started again,
    the marker written and removed. With a one-off job running, the first
    version stopped the stack before refusing, and a retry after a failed
    restore did not restart the timer; both were fixed, and run again.
  - `backup-push.sh` with rclone 1.71.1 against a local remote: an unset
    remote, an inline connection string, an unknown remote and a missing
    recipient were refused; a key that could delete pushed, wrote the mark
    and then failed on the probe; one that could not passed; `--force`
    pushed again; the remote object, decrypted, was the archive byte for
    byte; a remote reporting the wrong size failed with no mark left; with
    the backup's lock held, it waited and went on.
- The host scripts, in a private mount namespace with a copy of `/etc`:
  - `setup.sh` as a non-root operator generated the eight secrets in their
    shapes, then said every secret was set; refused, generating nothing,
    while `monica-db` held a file and `MONICA_APP_KEY` was empty, and while
    `sudo` failed; and its preflight refused this kernel for want of IPv6.
    Its stack step built the job's image from a stand-in Dockerfile
    (section 7, item 5), removed Monica's three containers
    with `people` off while a one-off run went on, and after `daemon.json`
    was touched recreated the six running containers it had started before.
  - `host-prep.sh` against the real daemon made the account `personal`
    (2000), the trees with their owners - 33:33 for linkding's and
    Monica's - and the five networks with their bridges, ranges, `internal`
    and `enable_icc=false`; a rerun changed nothing; a network made without
    its range and `--internal` was recreated, its drift named; one made
    without `enable_icc=false` with a stopped container attached was
    refused, naming the container; `monica/app` replaced by a link to a
    root-owned directory was refused, and the directory left as it was.
  - `schedule.sh` installed and removed the push, household and alert units
    with their settings, and `systemd-analyze verify` passed the set but for
    scripts not yet written in that copy. `alert.sh`, against a local
    capture server: one post for a backup's failure with its unit and the
    archive's age; the household's first failure held, the second sent, the
    third suppressed within the hour; a 500 and a 302 each failed.
  - `check-tags.sh` against the registries: Postgres 18.6 and linkding
    1.47.0 current, Node 22 and Monica 4 held, five pins behind (section 7,
    item 30), the job's image passed over as built here, the lockstep at
    26.9.0; on a scratch copy, a `FROM` with no registry, the API at 26.10.0
    and a missing lock file each failed.
- `validate.sh`:
  - On a filled copy it exited 0 in about 5.5 s, with three notes: Monica's
    mail logged, `BACKUP_OFFBOX_REMOTE` empty, and no `personal_*` networks
    in Docker yet. Its walk of Proxmox's firewall covered 2,081 flows.
  - 210 crafted breakages, each a fresh copy with one change, each produced
    its failure or note and none on a note line where a failure belonged:
    `.env` syntax (9), the firewall values (3), the values check (over 60,
    from placeholders to household shapes, mail, the age recipient's
    checksum and the remote's form), crashes of each Python block (7),
    rendering and nft (5), the Proxmox walk (9), Compose (3), the
    invariants (over 90: ICC both ways, fixed addresses, the Pi's 443 given
    to a prefix, to Monica or unkeyed, every database row, `EXCLUDES`, the
    lockstep, the job's build, every pin, Monica's mounts and settings,
    long-syntax ports), Docker's live networks (7, on scratch networks) and
    the scripts (7).
  - With `.env.example` copied as `.env` it failed on the eight generated
    secrets, the four sign-in secrets, the recipient and Compose's `:?`; in
    the repository with no `.env` it failed at once, writing nothing.
- `smoke.sh`, in a renamed copy of the full stack beside stand-ins: a
  network namespace for the Pi serving Authentik's discovery over TLS, DNS,
  80 and 3128, an internet trace and a mail server, Proxmox emulated by one
  drop, and the firewall loaded for the copy's bridges alone:
  - Before writing it: a container on one bridge opened another bridge's
    port published on the host's address, Docker's DNAT and its accept for
    that port each counting one packet (section 7, item 1).
  - Nine runs drove each check's pass and most of its failures, all but
    those section 7, item 31, lists. The first, as found
    after install, failed exactly the first-run items, the published-port
    gap, `docker-proxy` (on in the test daemon), the firewall's persisted
    state, the missing archive and the timers; the last passed every line
    but the note on `BACKUP_OFFBOX_REMOTE`, in 58 s. Planted faults each
    failed their line: the firewall widened four ways; Ghostfolio's
    database on `personal_direct`; Valkey without its password; a client's
    discovery slug removed; a password row in Actual's `auth` table and an
    administrator's `HOUSEHOLD_TOKEN`; Ghostfolio's sign-up reopened;
    Wallos's Disable Login on, and its password sign-in back; a linkding
    account with a usable password; `APP_FORCE_URL=false`; a DHCP lease, an
    IPv6 neighbour, the Pi's 80 answering, the recovery tools answering 200;
    an archive 30 hours old and no `.pushed` mark; ICC on with the drop
    removed, every neighbour's port opened; an undeclared network; Monica's
    mail on a closed port; a missing or stray timer; a household run failed,
    stale or never run; an Actual started while discovery answered 404,
    `bootstrapped: false`, which smoke failed three ways.
- The gateway, as it concerns this repository: its `validate.sh` with this
  checkout beside it exited 0 with 89 OK lines, failover off and on,
  matching all five ports, five monitors and their health paths, five
  services' own addresses and the four clients' IDs, from `.env.example`;
  on copies with a filled `.env` here, the clients' secrets and the shared
  values as well. Among its 62 crafted failures, those of this VM's side
  were each caught: a personal application unbound, bound to
  `jellyfin-users` or to `gateway-admins`; a route to this VM on
  `chain-household` or `chain-internal`; a client unbound, with
  `refresh_token`, a regular-expression redirect or a redirect to no route;
  enrolment into `personal`, and `personal` under `gateway-admins`;
  Wallos's health path, Monica's profile and linkding's service renamed;
  Actual's discovery slug, Ghostfolio's issuer without its slash, Wallos's
  redirect and an extra scope; a secret or a client ID apart; and this
  VM's address, `DOMAIN` or profiles differing. Traefik v3.7.14 took a
  server out of its route when its health check followed an absolute
  redirect, which is why Monica's health path is `/login` (section 5).
- Three commands docs/02-install.md and docs/05-operations.md give, on
  throwaway containers of the pinned images: linkding's promotion of an
  account through Django's shell, as 33, left it a superuser with no usable
  password and its files 33's; its clearing of every account's password took
  two accounts with one each to none; Monica's invitation, made through its
  own form after a first registration, stored a 100-character key, and
  `/invitations/accept/<key>` answered 200 without the signature and expiry
  the mailed link carries, and 404 for a wrong key.
- These docs: every mermaid block parsed with mermaid 11.4.1's own parser;
  every file was searched for em dashes, section signs and US spellings,
  and every variable, make target, script, path and section a doc names
  was checked against the tree.
- After review, the changes it asked for, on scratch copies of the
  repository and stand-ins, none on the VM:
  - The firewall: the template rendered and passed `nft -c`; loaded in a
    scratch namespace, nft listed the drop of a DNAT'd connection right
    after the `LAN_IF` drop and before `docker0`'s accepts. Network
    namespaces then stood in for the LAN, the Pi at 192.168.0.2 and a
    stranger at .5, and for Monica, linkding and Ghostfolio at their fixed
    addresses on `pers-ingress` and `pers-direct`, with Docker's DNAT of
    `192.168.0.23:3333` written by hand: with the rendered table loaded,
    the Pi opened it and the stranger, Monica and linkding did not, the
    drop counting six packets; with the template less the drop, Monica
    opened it. `firewall.sh` in a scratch namespace, answered `no`, applied
    the template and passed its keep-check, then reverted; with the drop
    removed, or narrowed to one interface, it refused to keep the ruleset
    and reverted.
  - `validate.sh` on the tree with a filled `.env` exited 0 with 14 OK
    lines. Eleven copies, each with one change, each failed with its own
    line: the drop removed, narrowed to `pers-ingress`, or moved after
    `docker0`'s accepts; the source key taken from Monica's mail exception;
    an accept to `LAN_IF` on port 25 naming no interface in; a
    `categories.txt` of comments alone, one naming a category twice, and
    none; a second MariaDB tag in an `x-` block; Postgres's `image:` line
    quoted, which Compose takes and `restore.sh`'s pattern misses; and
    Monica's database bound below `CONFIG_ROOT/monica-db`.
  - A second review found four changes the two firewall checks or the pin
    check let through, each run on a copy: the drop narrowed by
    `ct state established`, and the drop moved ahead of the Pi's accept,
    both passed by `validate.sh`; that move, and an interface match written
    after the drop's counter, both kept by `firewall.sh`; and Postgres's
    `image:` with its value on the next line, which Compose takes and
    `restore.sh`'s pattern finds nowhere, passed by `validate.sh`. Fixed,
    `validate.sh` failed each of them, the Pi's accept removed, and the
    eleven copies above, and passed the tree; `firewall.sh` in a scratch
    namespace refused the drop removed, narrowed to an interface before or
    after its counter, narrowed to established connections, or ahead of
    the Pi's accept, and kept the tree's.
  - The drill, with a real `mariadb:12.3.2` throwaway, on archives shaped
    as `backup.sh` writes them with the dump at 0640, 0600 and 0644: before
    the change, 0640 failed as not loading, on `Permission denied`; after
    it, 0640 and 0600 loaded, and a dump with a syntax error still failed.
  - `restore.sh`'s restore, with `docker` and `systemctl` stubbed so that
    no Compose call reached a project: a job run in progress, `down`
    failing, a container still running, success, the timer disabled, and
    `host-prep.sh` failing after the move. Before the change, a failed
    `down` and a container still running left the timer stopped; after it,
    the timer started once on every way out before the move and on
    success, never while disabled, and stayed stopped, saying so, after
    half a restore.
  - `backup.sh`, with `docker` stubbed: a recipient one character off, and
    the private key's line in its place, each wrote the archive with
    `env.names`, failed and exited 1, where before each wrote no archive; a
    valid recipient wrote `env.age` and exited 0.
  - `smoke.sh`'s new code, cut from the file and run against stubs: a
    backend publishing 5432 failed, and its later pass no longer said it
    published nothing; the unfinished-restore marker failed, quoting its
    line, and its absence passed; the household model check passed on exit
    0 and failed on 1, 2 and 75, the last as unverified.
  - `setup.sh --list`, and dry runs of the whole order, `--from stack`,
    `--reload` and `--only backup`, put `backup` between `schedule` and
    `smoke` and left it out of `--reload`; `systemd-analyze calendar`
    parsed `*-*-* 02:00`. `bash -n` passed every script, and shellcheck
    0.11.0 found nothing at any level that the tree before the change did
    not.
  - The gateway's `validate.sh`, on scratch copies of the gateway and its
    three siblings, this tree among them: exit 0, the personal sign-in
    parity passing. With `Personal email` taken from the gateway's linkding
    client, it failed on linkding's `OIDC_RP_SCOPES`; with the tree before
    the change, which left linkding's scopes to its default, it passed.
  - docs/01-proxmox.md, section 4's listing of the newest archive off the
    VM, with rclone 1.71.1 over an alias of a local directory holding two
    archives and two delete probes, printed the newer archive and no probe.
    That an English locale's `sort` puts the probes after the archives was
    the review's finding, run there with `en_AU.UTF-8`.
- After the stand-in house, the changes it asked for, on scratch copies of
  the repository, none in the stand-in house and none on the VM:
  - The published-port drop needed no change: review had put it in the
    template, and the stand-in house's trial of the same rule, above, is
    its proof at run time.
  - `validate.sh`'s check of the firewall's shape (section 3, invariant
    16), on the tree with a filled `.env`: exit 0 as root, and as `nobody`
    on a readable copy, its nft steps through an unprivileged user
    namespace as the operator's are, each printing that the firewall holds
    its shape. 28 crafted templates, each a fresh copy with one change, each
    failed it with its own line: the LAN's drop removed; the Pi's accept
    removed, or widened to any LAN source; `@pi` widened; the drop of
    `personal_direct`'s, `personal_ingress`'s or the internal networks'
    egress removed, or the internal one narrowed to two of them; either
    undeclared-bridge drop removed, or the first sparing an `eth1`; SSH
    from the whole LAN; `@ssh_from` widened; `tcp dport 8080 accept`, a bare
    accept, the policy `accept`, and the stand-in house's
    `iifname "eth0" accept` in the input chain, and a jump to a third
    chain; `@resolvers` widened; `docker0`'s drop removed, its rules as
    they were before, its DNS to any host, and an exception to the Pi's
    443 from it; `personal_direct` accepted to a LAN host; an accept of
    `LAN_IF` ahead of the LAN's drop; a bare accept, `ct state new accept`
    and a `return` from `pers-ingress` in the forward chain. On the tree
    before, 21 of the 24 that apply there passed with no failure, all but a
    bare forward accept and the Pi's accept removed or widened; the four
    `docker0` cases do not apply there, and its `docker0`, open, passed.
    The five firewall cases of the review above - the published-port drop
    missing, narrowed and late, Monica's mail unkeyed, and an accept from
    any bridge unkeyed - each still failed. A second review then found
    two ways past it, each passing with no failure until corrected: a
    verdict map, as `iifname vmap { LAN_IF : accept }` ahead of the LAN's
    drop, the same for `docker0` ahead of its drop, and
    `tcp dport vmap { 8080 : accept }` in the input chain; and Monica's mail
    exception widened to every port, or to port 25 as well. It also found
    the check failing a sound `.env`: a Pi beside `ADMIN_SUBNET`, at .240 or
    .223 with .224/28, or an `ADMIN_SUBNET` of the one address beside the
    Pi, which nft's auto-merge lists as one range. Since, each of the five
    widenings fails with its own line, those three `.env`s pass, `@ssh_from`
    widened by one address beside such a Pi still fails, and the 28 cases
    and the review's five above still fail.
  - `docker0`: the rendered template passed `nft -c`. In a scratch network
    and mount namespace holding a stand-in `docker0` and `pers-direct`,
    each with a container, a LAN with the Pi on 53, 80, 443 and 3128 and a
    television on 8080, an internet host on 80, Docker's masquerade and
    the rendered table: with the template before, `docker0`'s container
    opened the Pi's 80, 443 and 3128 and the television's 8080; with the
    new one it opened the internet host and the Pi's 53 alone, as
    `pers-direct`'s did, the new drop counting 8 packets. No table was
    left in the host's namespace.
  - `host-prep.sh`'s merge of `daemon.json`, its block cut from the file and
    run in a private mount namespace with `/etc/docker` a scratch directory
    and `systemctl` and `docker` stubbed, over eight files: none wrote the
    five keys and restarted Docker; the same settings in another layout
    were already correct, with no restart; `registry-mirrors` beside a
    syslog driver and other resolvers kept the mirror, named it, and
    replaced `dns` and `log-opts` whole, and a rerun was already correct; a
    blank file was taken as `{}`; `userland-proxy` written `0` was rewritten
    `false`; a trailing comma, a JSON list and `dns` given twice were each
    refused, exit 1, the file byte for byte as it was. The host's own
    `daemon.json` was not touched.
  - Monica's mail: `validate.sh` noted `smtp` on 587 with `tls`, passed 465
    with `ssl`, failed 25, and with `log` on 465 noted only the logged
    mail. Inside `monica:4.1.2-apache`, with no network, Monica's own mail
    manager built implicit TLS for 465 with `ssl` and with `tls`, and not
    for 587 with either, `verify_peer` at its default, true, in all four.
    With `.env.example` copied as `.env`, `validate.sh` printed the same
    failures and notes as with the one before.
  - `schedule.sh`, in a private mount namespace with a scratch
    `/etc/systemd/system`, a `systemctl` stub and `BACKUP_OFFBOX_REMOTE` and
    `ALERT_URL` set: exit 0, the push's timer at `*-*-* 03:50`;
    `systemd-analyze verify` passed the push's and the backup's units, and
    `systemd-analyze calendar` the time.
  - `bash -n` passed every script; shellcheck 0.11.0 found nothing at
    warning level, and at every level nothing but `validate.sh`'s
    deliberate SC2016, which the tree before has too.
  - The household job, `tools/household`, was not changed, and its harness
    not run again.
  - Against the blind spots selfhost-apps' review found in its own firewall
    walk (section 7, item 34), on scratch copies of the tree with a filled
    `.env`, each a fresh copy with one change. 54 templates against table inet
    personal's checks, 40 of them new, each fails now with its own line. 45 of
    them failed before as well, on the shape check: a verdict map named, or
    jumping to a third chain, and a jump and a goto to one; a named set of
    interfaces in the input chain, ahead of the LAN's drop or `docker0`'s, and
    as the output interface ahead of `personal_ingress`'s drop, a set of
    protocols from `personal_direct` and into the input chain, of ports taking
    Monica's mail to 25 as well, and of connection states holding `new` ahead
    of the LAN's drop; an accept keyed on linkding's fixed address to home, on
    Actual's from the LAN, on linkding's into the input chain, and on an
    address newly fixed for Ghostfolio's database, its stack and
    `PERSONAL_FIXED` to match; SSH from `ip6 saddr ::1`, `::192.168.0.2`
    accepted from the LAN, and IPv6 from `personal_direct` ahead of its drop;
    Actual's and `personal_direct`'s exceptions to the Pi's 443, Monica's DNS
    and an internal network's DNS each widened to any port or to more ports;
    ICMP to home from `personal_direct`, to the resolvers, from Monica's
    addresses and from `docker0`, ESP from the LAN, GRE and SCTP into the
    input chain, and `redirect` and `nd-redirect` among the input chain's
    ICMP; and fourteen of round 2's, of verdict maps, interface sets, widened
    exceptions, all of ICMP and `@ssh_from` widened, beside a merged Pi among
    them.
  - Eight passed with no failure until this change: a second table, with a
    prerouting chain giving a LAN host the Pi's address or a forward chain of
    its own accepting `pers-direct`; `flush ruleset` at the top, and again
    split by a backslash; Docker's `ip filter` made and deleted;
    `destroy table ip nat`; an `include` beside the table; and
    `delete table inet personal` at the end, which left nft nothing to list. A
    `flush ruleset` after the first statement failed `nft -c` before, and
    fails this check as well now.
  - Eleven Proxmox files, `proxmox_firewall` given one more rule: an IN accept
    from one LAN host on 22 or on anything, from a /27 on 8006, to the
    broadcast address on 137 and to linkding's address routed through the VM,
    and an accept of `fe80::5` or of `::c0a8:32`, 192.168.0.50 as an integer,
    in or out. Those nine passed and fail now, the low address walked as IPv6;
    a GRE accept and an OUT accept to a LAN host failed before and after. The
    walk covers 3,869 flows, where it covered 2,081.
  - Controls: the tree, the Pi at .240, .223 and .230 beside or inside
    .224/28, and an `ADMIN_SUBNET` of the one address beside the Pi each exit
    0, as does linkding's address named by a counter alone, and a DNS
    exception keyed on a fixed address from `personal_apps` still passes
    (section 7, item 34); the undeclared-bridge drops written `!= @declared`
    fail, as before, the check reading the set as able to hold anything. Each
    new block, made to crash, fails. The 53 of round 2's cases its log
    records, rerun, each gave the same exit.
  - `validate.sh` on the tree exits 0 as root, and as `nobody` with both nft
    steps through an unprivileged user namespace, each printing that the file
    replaces table inet personal and touches no other table. `bash -n` passed
    every script; shellcheck 0.11.0 found nothing at warning level, and at
    every level the same as the tree before.
  - `host-prep.sh`'s reading of `daemon.json`, its block cut from the file,
    over fourteen files beside `dockerd --validate` of Docker 29.8.2: UTF-16
    with a byte order mark, either way round, which Docker reads, was refused
    and is merged now, written back as UTF-8 that Docker reads, and the same
    settings in UTF-16 are already correct; a UTF-8 mark is read as before;
    UTF-16 without a mark, a mark before broken JSON, a trailing comma and a
    list are refused, as Docker refuses them, and a key given twice, in UTF-16
    too, by design.
- On 2026-10-10, the household job's split of what the rules missed
  (section 5), with the harness in `tools/household/test` against
  `docker.io/actualbudget/actual-server:26.9.0` in a throwaway container:
  - The gap first, on the code before the fix: new steps imported purchases
    uncategorised and gave them a category afterwards, one through the
    awaited batch (Groceries) and one through `api.updateTransaction`
    (Dining out, polled until it landed), and added `#theirs` afterwards to
    a third through the batch, each beside a twin given the same category
    or notes at import. The suite passed 30 of 30 asserting the gap: no
    rule ran on any edit, and after `mirror` the three were still whole,
    with no copy in the other budget, while the mirror copied the twins,
    "1 added" one way and "2 added" the other, and printed that `IOU Bob`
    and `IOU Alice` agree.
  - A probe dumped every field of a rule's split made at import, to match
    the job's to it: the purchase's payee blanked, the lines' sort orders 0
    and -1, the transfer line's note `<partner>'s share`, not cleared. A
    `Shared` purchase tagged `#theirs` after its import kept S's split.
  - After the fix: the edit still runs no rule, kept as a standing check;
    the dry run counts the splits and writes nothing; the run splits; a
    rerun prints no change. The job's splits equal their twins' rule splits
    line for line, rounding included: -33.33 at 60% gives -20.00 and
    -13.33, at 40% -13.33 and -20.00, and `#theirs` 0.00 and -12.34. The
    lines are stamped, the IOU leg exists, and the copies land in both
    budgets with their categories and notes. Left alone: a row dated before
    `HOUSEHOLD_SINCE`, a row on an unlisted account, an uncategorised row,
    a settlement transfer tagged `#theirs`, and every copy in the IOU
    accounts though they sit in `Shared` categories; every existing split
    kept its line IDs and amounts.
  - A 70/30 split made by hand, a line into `IOU Bob`, saved through the
    batch the interface uses, not clicked, was copied as a rule's is, -30.00
    with its first non-transfer line's category, stamped, and never split
    again (section 7, item 22).
  - The first run after the fix failed three steps with HTTP 429:
    actual-server's own limiter allows 500 requests a minute from one
    address, and its log showed about 500 in a minute. The harness now reads
    `RateLimit-Remaining` and `RateLimit-Reset` from `/health` and waits
    out the minute when few are left.
  - The suite passed 33 of 33 from source in 75 s, and 33 of 33 in 64 s
    through `personal-household:26.9.0` rebuilt from a copy of the
    Dockerfile differing only by a proxy CA and proxy arguments (section 7,
    item 5), the image's `/app/src` identical to the tree's. `node --check`
    passed every file in `src/`.
- On 2026-10-10, Actual from 26.9.0 to 26.10.0, the API and the job's image
  with it (section 5):
  - Read: the release notes of 26.10.0, the only release between the two,
    and actualbudget/actual's tracker, searched that day, holding no issue
    filed against it. The two images' server bundles, diffed with their
    chunk names aside: accounts, sessions, OpenID, the sync endpoints and
    the rate limits unchanged; `load-config` reading the two `_FILE`
    variables; the server's own migrations the same, `.migrate` naming them
    as before. `@actual-app/core`'s source and the API's bundle at both
    versions, for what the job uses: `batchUpdateTransactions` reads the
    accounts only when an edit sets one (#8944), and runs no rule; the rules
    on import run each rule's conditions and actions as before, fetching the
    running balance only for a rule that reads it (#8946), with the parent's
    notes, payee and account on each split line for formulas (#8898), and
    fixed-percent still rounded by `Math.round`; `importTransactions` and its
    matching unchanged; `init` with a session token unchanged; sync now
    deferring a message for a table or column it does not know (#8519,
    section 7, item 36), with a migration adding `messages_pending` to each
    budget's database; and `init` now proving its data directory writable.
    The web bundle's `onSave`, the phone's `TransactionEdit`, **Run Rules**,
    the menus docs/06-household.md names and the Net Worth report's filter
    as at 26.9.0. New in that bundle (#8802): `fetchNewsFeed`, from the
    browser, of `news.json` on raw.githubusercontent.com every six hours,
    on unless `showNewsFeed` is unticked in Settings, as
    `notifyWhenUpdateIsAvailable` gates the release check; the server's
    `connect-src` allows any https origin.
  - Moving the API: `npm install` moved `@actual-app/api`,
    `@actual-app/core`, `@actual-app/crdt` and `better-sqlite3`, which the
    API pins; dropped 36 packages, `prebuild-install` and `bindings` and
    what they pulled in, for `node-addon-api`; and lifted `uuid` from 14.0.2
    to 14.0.3, which nothing asked for, and which was put back. npm then
    left the lock as it was, 34 packages, each from registry.npmjs.org with
    a sha512 integrity.
  - The first build of the image failed: npm ran node-gyp over
    `better-sqlite3` 13's `binding.gyp`, which wants a Python that
    `node:22.23.3-alpine` lacks, though the package carries its musl binary
    and loads it first; on the host, with a compiler, it had built a binary
    nothing loads. With `ignore-scripts` in `tools/household/.npmrc`, the
    image built with neither, loading `prebuilds/linuxmusl-x64.node`, SQLite
    3.53.4, on Node v22.23.3, and `npm ci` on the host built nothing.
  - The harness passed 33 of 33 from source in 75 s, and 33 of 33 in 69 s
    through `personal-household:26.10.0`, built from a copy of the
    Dockerfile differing only by a proxy CA and proxy arguments, its
    `/app/src`, lock file and `.npmrc` identical to the tree's. Its standing
    checks held: no rule runs on a saved edit, an unstamped split line still
    swallows a later import of its amount (#4805), and a category's name
    repeats across groups.
  - A probe ran `model.js`'s two findings again: a 50% rule and a
    `#split70` rule on one -100.00 purchase left 0.00 and -30.00, both into
    the IOU account; a split rule with no account test split a row in the
    IOU account into a transfer to itself, -25.00 and -25.00.
  - actual-server 26.10.0 as the stack runs it, from `docker compose config`
    with the test `.env`: as 2000:2000, read-only, every capability dropped,
    `no-new-privileges`, `ACTUAL_HOSTNAME=0.0.0.0` with the rest of its
    environment, and its own healthcheck, healthy at its first check,
    `/info` naming 26.10.0. With no Authentik it logged
    `configuration-error` and served with `/account/bootstrap` open, and a
    posted password made an administrator, as at 26.9.0 (section 5);
    `smoke.sh`'s reading of `account.sqlite`, through the image's own
    `better-sqlite3` 13, then said `methods:password`.
  - An upgrade in place, against a stand-in OpenID provider, the discovery
    URL alone pointed at it: 26.9.0 bootstrapped OpenID; alice signed in as
    owner and administrator, bob and `actual-bot` as ordinary users; alice
    made a budget through the 26.9.0 API and granted the bot access, and the
    bot wrote to it. The same `/data` under 26.10.0: healthy, `.migrate`
    unchanged, OpenID alone in `needs-bootstrap` and in `auth`, the three
    sessions valid with their roles, a password sign-in and
    `/account/bootstrap` refused, an anonymous session check 401, a new
    sign-in an ordinary user; the bot, through the 26.10.0 API, read the
    budget and wrote to it, and alice's 26.10.0 API read that.
  - Back to 26.9.0 on that `/data`: healthy, OpenID configured; the 26.9.0
    API refused the bot's copy 26.10.0 had migrated,
    `out-of-sync-migrations`, and read the budget from a fresh directory
    (docs/06-household.md, section 9).
  - `validate.sh` on a filled copy exited 0 with its three notes, and failed
    a copy with the job's tag, and one with the lock file, left at 26.9.0;
    `check-tags.sh` reported actual-server 26.10.0 current and the lockstep
    at 26.10.0, and the lockstep apart on the first of those copies.
- On 2026-10-10, Ghostfolio, Wallos and MariaDB moved, and Valkey stayed
  (section 5):
  - Read: Ghostfolio's changelog from 3.74.0 to 3.82.0, and the two tags'
    source diffed: of sign-in, the discovery URL's helper and a status check
    alone, passport-openidconnect still 0.1.2 and the auth controller,
    strategy and service unchanged; `main.ts`'s shutdown hooks and its
    security headers behind the new flag; the one new variable; the liveness
    route; deletion of one's own account under subscriptions alone; two
    migrations; `npm ci` in the Dockerfile and `stop_grace_period` in
    upstream's Compose file. GitHub's issues opened since 2026-10-04, read
    that day, held no report against 3.79.0 to 3.82.0. Wallos's two commits
    from 5.8.2 to 5.8.3, and the two images' web roots, nginx, PHP and cron
    configuration and Alpine packages diffed; no issue against 5.8.3. MariaDB
    12.3.3's release notes, and the two images' scripts and configuration
    diffed. Valkey's tags upstream and on Docker Hub, their digests, and
    9.2.0-rc1's release notes.
  - Ghostfolio, on throwaway networks with the stack's own settings, from
    `docker compose config` with the test `.env`: 2000:2000, read-only,
    every capability dropped, `no-new-privileges`, `init`, the issuer and
    the three endpoints, beside Postgres 18.6 and Valkey 9.1.2 as the stack
    runs them, with Authentik's stand-in from the stand-in house serving on
    the network's gateway address, which `extra_hosts` named, and its CA
    trusted for the test alone. 3.73.0 first: healthy; alice signed in
    through the stand-in and was made `ADMIN`, bob an ordinary user, and
    alice made an account and a tag; stopped in 0.4 s, exit 143, the signal
    killing it. 3.82.0 on that database: Prisma applied the two new
    migrations, 128 in all, and `MarketData` held the new unique key and
    none of the three dropped indexes; healthy within 20 s;
    `/api/v1/health` and `/api/v1/health/liveness` answered 200. The 3.73.0
    session tokens still worked; alice and bob signed in again as the same
    accounts, roles kept, the account and tag there. Global permissions were
    `enableAuthOidc` and `createUserAccount`; with User Signup switched off,
    `enableAuthOidc` alone, which `smoke.sh`'s reading of them passed, an
    anonymous sign-up was refused 403, and a member's first sign-in made no
    account and returned without a token, while bob still signed in. It ran
    as 2000 with no effective capability under tini, and stopped in 1.9 s,
    exit 0; without `init`, Node as PID 1, in 1.8 s, exit 0.
  - Discovery at 3.82.0, the three endpoints blanked: with the stand-in
    answering, Ghostfolio asked
    `/application/o/ghostfolio/.well-known/openid-configuration`, one slash,
    and sent a sign-in to the authorize endpoint; with `extra_hosts` naming
    an address nothing answers, it failed discovery at every start and was
    restarted four times in 45 s. With the stack's endpoints and that same
    address, healthy at once, never restarted.
  - Valkey 9.2.0-rc1-alpine in 9.1.2's place, the stack's flags: healthy,
    Ghostfolio 3.82.0 healthy against it with `/api/v1/health` at 200,
    `save` empty, `appendonly no`, `/data` empty, and a PING without the
    password answered `-NOAUTH`. Its `valkey-cli` printed a warning on stderr
    for `REDISCLI_AUTH`, which 9.1.2's does not. Not adopted (section 5).
  - Wallos, the stack's settings, as root renumbering www-data to 2000 with
    its six capabilities, nginx on IPv4 by a test-only configuration
    (section 7, item 6) and the stand-in's CA in its bundle. 5.8.2 first:
    the first visit was sent to register, the household account was
    registered with alice's address, and alice's sign-in through the
    stand-in linked the claim to account 1. The same tree under 5.8.3:
    healthy within 9 s; the sign-in page with no password field and
    a link to Authentik; bob signed in to account 1, its second login
    token; a posted password returned the sign-in page, made no token, and
    left the next request unsigned in; `service-worker.php` served as
    JavaScript, not cached, its cache `static-cache-v5.8.3`, and
    `service-worker.js` the stub that loads it. nginx's and php-fpm's
    masters, crond and the start script ran as root with the six
    capabilities, php-fpm's workers as 2000 and nginx's as its own account,
    with none.
  - MariaDB, Monica's database's settings: 12.3.2 made a fresh tree as
    2000, and Monica's account made three tables, one named `select`, one
    with a foreign key, and rows with a quote and an umlaut. The same tree
    under 12.3.3: healthy within 9 s, 2000 with no effective capability, its
    entrypoint saying no upgrade was required, `mariadb_upgrade_info` still
    12.3.2, the rows intact. `mariadb-dump`, as `backup.sh` runs it with
    `MYSQL_PWD` from the container's environment, wrote a dump ending
    `-- Dump completed`. An archive shaped as `backup.sh` writes one, the
    dump at 0640, passed `restore.sh --drill` from a copy of the tree, its
    throwaway server read from the stack's pin, 12.3.3: 3 tables, 7 rows,
    in 3.3 s; the same archive with one broken statement failed it, the
    dump not loading.
  - `validate.sh` on a filled copy exited 0 with no failure and its three
    notes; `check-tags.sh` on the repository exited 0, every pin current or
    held, Valkey and Monica current; on a copy with Ghostfolio at 3.73.0
    and Valkey at 9.1.1-alpine it reported both behind, 3.82.0 and
    9.1.2-alpine, exit 1. shellcheck 0.11.0 found in `check-tags.sh` what it
    found before. The images the stacks no longer pin were removed.
- On 2026-10-16, the verification's fixes (section 5's rows for starting
  Actual afresh and for the household harness; section 7, items 27 and
  37), each defect shown on a copy of the tree before the change, then gone
  after it. dockerd was not running on the test host that day and was not
  started, so actual-server ran as `@actual-app/sync-server` 26.10.0 from
  npm, installed with no install script, under Node 22.22.0 on loopback:
  the build the image carries, its chunks' names, hashed from their
  content, those the verification read in the image.
  - Starting Actual afresh, with a scratch `CONFIG_ROOT/actual` as its
    `/data`, the stack's `ACTUAL_*` settings and a stand-in for Authentik's
    discovery document over HTTP, `smoke.sh`'s Actual block cut from each
    tree and run against it, `docker exec` standing in as node in the
    server's own package. A first start with the stand-in down: not
    bootstrapped, which both trees failed twice, as before. `account.sqlite`
    removed alone, the stand-in up: "Migrations: DONE", then "no such
    table: users"; `/health` UP, `/account/needs-bootstrap` 500 for "no such
    table: auth", `account.sqlite` 0 bytes. Before, smoke said "an answer
    that is not the bootstrap state" and "could not be read"; now one line,
    a database with no tables, `.migrate` kept, and the step to run. The
    step's own block, taken from docs/02-install.md and run from a directory
    whose `.env` names `CONFIG_ROOT`, Compose's two commands standing in as
    the server stopped and started: `account.sqlite` 69,632 bytes again,
    "OpenID configured!", bootstrapped with OpenID alone and multi-user, and
    both of smoke's checks passed in both trees.
  - `smoke.sh`'s discovery loop, cut from each tree, against a TLS stand-in
    for Authentik whose certificate is not trusted, linkding's, Wallos's and
    Ghostfolio's `sh -c` run here with curl 8.5.0: before, 18 lines, 15 of
    them untagged, curl's advice after each FAIL; now three FAIL lines, each
    naming the certificate problem. With the certificate trusted, three OK
    lines, as before.
  - `smoke.sh`'s IPv6 check, cut from each tree, with `LAN_IF` ens18, which
    this host lacks: before, "ens18 has no IPv6 address, so this VM sends
    nothing over IPv6", a pass; now a failure naming the missing interface.
    eth0 and lo passed as before, with no IPv6 address on a kernel booted
    without it; the `ff02::1` branch was not run.
  - The household harness, with a stand-in for the three docker commands
    `server.mjs` makes, running that server package in the container's
    place, and faults put into the test process by `--import`. The first
    `/health` request never settling but for an abort: before, "Promise
    resolution is still pending but the event loop has already resolved", 3
    passed, 30 cancelled and the server left running, as in the
    verification's run; now aborted after ten seconds, 33 of 33, nothing
    left. The same request deaf to its abort: before, the same; now the
    same cancellation, and `after()` removed the server. `api.shutdown()`
    never settling: before, the 30 passed, then the run waited until it was
    killed at 300 s, the server left running; now the server was removed a
    minute after the last test, and the run still waited until killed
    (section 7, item 37). Five runs as they stand: 33 of 33 each, in 77 or
    78 s, nothing left.
  - Not run that day, for want of dockerd, and run on 2026-10-17 (below):
    the household suite against the server's image in Docker, and through
    the job's image (`HOUSEHOLD_TEST_IMAGE`); and actual-server's image and
    its Compose service. `smoke.sh` whole against a running stack was not
    run on either day; its Actual block was, against the image.
  - `.env.example`'s line on WireGuard peers and the row on apps left out,
    now weighed against 3 GiB: read, not run.
  - `validate.sh` with the contract's `personal.env`: 16 OK, no FAIL and
    its three notes, the same as before the change, one of them that
    dockerd was not reachable. ShellCheck 0.11.0 found nothing at warning
    level in `smoke.sh`, and at every level the same 7 notes as before;
    `bash -n` passed.
- On 2026-10-17, the fixes of 2026-10-16 run live, with dockerd 29.8.2 and
  Compose 5.6.0 on the same host, and a defect they left in the household
  harness found and fixed (section 5).
  - Starting Actual afresh, through `actualbudget/actual-server:26.10.0`
    started by Compose from a copy of the tree with the contract's
    `personal.env`, `CONFIG_ROOT` a scratch tree, and `stacks/budget.yaml`'s
    service as written but for a test-only override: the container renamed,
    published on loopback, the two external networks replaced by bridges
    made with `host-prep.sh`'s options under other names, and
    `auth.<DOMAIN>` pinned to the proof bridge's gateway, where a stand-in
    for Authentik's discovery document answered over TLS, its certificate
    trusted through `NODE_EXTRA_CA_CERTS`, or nothing did. `smoke.sh`'s
    Actual block, cut from HEAD and from the tree, ran against the
    container, its `docker exec` included. A first start with discovery
    refused: `/account/needs-bootstrap` 200, not bootstrapped, no sign-in
    method, which both trees failed twice. The step's own block from
    docs/02-install.md, section 4, step 1, run from the copy, its four
    commands as written and the Actual block in place of `sudo make smoke`,
    discovery still refused: up again in 3 s, `/account/needs-bootstrap`
    200 with `bootstrapped` false and `account.sqlite` 69,632 bytes, a
    first start's state. The step as HEAD gave it, `account.sqlite` alone,
    the stand-in answering: "OpenID configuration found", then "no such
    table: users"; `/health` UP, `/account/needs-bootstrap` and an OpenID
    sign-in 500, `account.sqlite` 0 bytes, `.migrate` kept. HEAD's smoke
    said "an answer that is not the bootstrap state" and "could not be
    read"; the tree's, one line naming the empty database, `.migrate` and
    the step. The step as it now is, from there, the stand-in answering:
    "OpenID configured!", bootstrapped with OpenID alone and multi-user, an
    OpenID sign-in answered with the stand-in's `authorize/` endpoint, and
    both of smoke's checks passed in both trees. Run twice from a fresh
    tree, the same both times.
  - The household suite, `npm test` in a copy of the tree, its server
    `actual-server:26.10.0` in Docker as the harness starts it, a shim
    labelling each container: five runs, 33 of 33 each, in 77 to 92 s, each
    run's server seen while it ran and none left after it by `docker ps -a`
    on the harness's prefix. Ctrl-C mid-suite, SIGINT to the run's process
    group after six tests: npm exited 130, and the server and the work
    directory were left, twice. Three changes were needed, each run before
    the next. A `once` handler at the foot of the file: SIGINT after six
    tests left nothing, but SIGTERM after twelve left both, the second
    SIGTERM, from node --test, ending the process halfway through. The
    handler kept: a signal at a random point inside `before()` left the
    server in 3 of 25 runs, and in 15 of 15 under strace, the process ended
    by Node's own handler during `docker run` or `docker port`, which
    node:test made before the file had loaded as far as the handler, its
    listeners then 0. The handler above `before()`: 4 of 45 runs under
    strace left it, the process ending with code 7 after its `test:enqueue`
    report to node --test, gone, failed with `EPIPE`. With the stream
    handlers as well, nothing was left in 30 such runs under strace and 25
    without, nor by SIGINT after six and twenty tests or SIGTERM after
    twelve.
  - The suite as it now stands: five runs, 33 of 33 each, in 76 to 94 s,
    nothing left; SIGINT after six tests, npm exiting 130 and nothing left
    within 2 s. Once through the job's own image
    (`HOUSEHOLD_TEST_IMAGE=personal-household:26.10.0`, its `src` and lock
    file identical to the tree's): 33 of 33 in 89 s, its 52 job containers
    each removed by `--rm`, nothing left.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck 0.11.0 on the path and dockerd reachable:
    exit 0, 16 OK, no FAIL and three notes, its lines those of 2026-10-16
    but one: where dockerd was not reachable, the note now says Docker
    holds no `personal_*` network yet.
- On 2026-10-17, Ghostfolio moved from 3.82.0 to 3.86.0 (section 5), with
  dockerd 29.8.2 and Compose 5.6.0 on the same host.
  - Read: Ghostfolio's changelog at 3.86.0 from 3.83.0 to 3.86.0, and its
    releases on GitHub, where 3.86.0 is the latest; its tags upstream and
    on Docker Hub, none newer, and 3.86.0's image, for linux/amd64, arm64
    and arm/v7. The two tags' source diffed, 52 commits: the
    configuration, the auth module, controller, OpenID strategy and
    discovery helper, the health and info routes, the Dockerfile, the
    entrypoint and upstream's Compose file unchanged; `main.ts` changed
    only in what it hands the MCP middleware, behind `ENABLE_FEATURE_MCP`;
    the JWT and API-key strategies now keep the client of each request,
    under subscriptions alone; one migration; *Ghostfolio AI*'s file
    import and the permission it needs; the MCP server's new checks;
    Prisma 7.10.0 and passport-openidconnect 0.1.2, its `lib/strategy.js`
    identical in both images; in the lock, `ai` and its three `@ai-sdk`
    packages alone.
  - Run on throwaway networks made with `host-prep.sh`'s options under
    other names, from `docker compose config` of the tree with the
    contract's `personal.env`, `CONFIG_ROOT` a scratch tree, and
    `stacks/wealth.yaml` as written but for a test-only override: the
    containers renamed, the port not published, and the stand-in house's
    Authentik serving on the direct bridge's gateway, 172.29.1.128, the
    first address of the dynamic range, where Docker 29.8.2 put it, which
    `PI_LAN_IP` and so `extra_hosts` named, its CA trusted through
    `NODE_EXTRA_CA_CERTS`. Postgres 18.6 and Valkey 9.1.2 ran as the stack
    runs them. 3.82.0 on a fresh tree first: 128 migrations applied, the
    seed run, healthy within a minute; alice signed in through the
    stand-in and was made `ADMIN`, bob an ordinary user, each keyed on
    `sub`; an anonymous sign-up made a third account, with a security
    token; alice made an account and a tag. `POST /api/v1/auth/anonymous`
    took that token with `ENABLE_FEATURE_AUTH_TOKEN=false`, and refused a
    wrong one, 403 (section 7, item 19). Stopped in 2.0 s, exit 0.
  - 3.86.0 from the tree as changed, its configuration rendered the same
    but for the image: Prisma found 129 migrations, applied
    `20261011000000_added_last_request_client_to_analytics` and ran the
    seed; healthy within 12 s; `/api/v1/health` and
    `/api/v1/health/liveness` answered 200. `Analytics` held the new
    column and enum, and no request wrote a row to it. The 3.82.0
    sessions still worked; alice and bob signed in again as the same
    accounts, roles kept, the account and the tag there; the token sign-in
    still took the anonymous account's token. Each token exchange came
    from 172.29.1.13 with `client_secret_post`, scope `openid` twice, no
    PKCE and no nonce, as at 3.82.0. Global permissions were
    `enableAuthOidc` and `createUserAccount`; with User Signup switched
    off, `enableAuthOidc` alone, which `smoke.sh`'s reading of them passed,
    an anonymous sign-up was refused 403, and a member's first sign-in
    made no account, logged "Sign up forbidden" and returned without a
    token, while bob still signed in. `POST /api/v1/ai/activities` as the
    administrator: 403. tini and node ran as 2000 with no capability in
    any set and `NoNewPrivs`; `docker diff` showed Docker's own mounts
    alone, and `/tmp` held Node's compile cache, 2.6 MB. Stopped in 1.9 s,
    exit 0; without `init`, Node as PID 1, in 2.0 s, exit 0; started again,
    no pending migration. Idle with that data, sampled for two minutes:
    431 MiB, where 3.82.0 held 452 MiB sampled the same way, both near the
    400 to 436 MiB measured on the first build (above).
  - Discovery at 3.86.0, the three endpoints blanked: with the stand-in
    answering, Ghostfolio asked
    `/application/o/ghostfolio/.well-known/openid-configuration`, one
    slash, and alice signed in; with `extra_hosts` naming an address
    nothing answers, "Failed to fetch OIDC configuration from issuer" at
    every start, and three restarts in 45 s. With the stack's endpoints and
    that address, healthy, never restarted, and `/api/auth/oidc` still
    sent a sign-in to the authorize endpoint.
  - `smoke.sh`'s discovery loop, for Ghostfolio, and its Ghostfolio block,
    cut from the tree and run against 3.86.0: the health and sign-in
    checks passed; the discovery check failed on the stand-in's
    certificate, which the image's curl does not trust, and passed with
    `CURL_CA_BUNDLE` naming the stand-in's CA, for the test alone.
  - 3.82.0 again over 3.86.0's database: no pending migration, its Prisma
    passing over the newer one; healthy, and a 3.86.0 session read alice's
    accounts. Not a way back the docs offer: the archive is
    (docs/05-operations.md).
  - A dump of 3.86.0's database, made as `backup.sh` makes it, parsed as
    `restore.sh --drill` parses one, and loaded into a fresh Postgres 18.6
    as a restore loads it: 3 users, 4 accounts, the tag, 129 migrations and
    the new enum.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck 0.11.0 on the path: exit 0, 16 OK, no FAIL
    and its three notes, line for line as before the change;
    `check-tags.sh` on the repository exited 0, Ghostfolio 3.86.0 current
    and every other pin current or held.
  - Not run: Authentik itself, the firewall and Proxmox's around the VM,
    a real portfolio's data, and the gathering of prices, which had no
    internet in the test.
- On 2026-10-22, Ghostfolio moved from 3.86.0 to 3.90.0 (section 5), with
  dockerd 29.8.2 and Compose 5.6.0 on the same host.
  - Read: Ghostfolio's changelog at 3.90.0 from 3.87.0 to 3.90.0; its tags
    upstream and on Docker Hub, none newer, and 3.90.0's image, for
    linux/amd64, arm64 and arm/v7; the two issues opened upstream since
    2026-10-14, neither a report against them. The two tags' source
    diffed, 72 commits: the configuration, `main.ts`, the auth controller,
    OpenID strategy and discovery helper, the health and info routes, the
    Dockerfile, the entrypoint and upstream's Compose file unchanged but
    for the paths modules are imported from, Redis's cache module having
    moved whole; `REDIS_TLS` added, false by default, the connection built
    as at 3.86.0 while it is; two migrations, and the balance service
    writing by the new key; Prisma 7.10.0 and passport-openidconnect 0.1.2,
    its `lib/strategy.js` identical in both images; `package.json`'s engine
    raised to Node 22.23.4, which the image carries.
  - Run as on 2026-10-17, on throwaway networks made with `host-prep.sh`'s
    options under other names, from `docker compose config` of each tree
    with the contract's `personal.env`, `CONFIG_ROOT` a scratch tree, the
    stand-in house's Authentik on the direct bridge's gateway,
    172.29.1.128, and `stacks/wealth.yaml` as written but for a test-only
    override: the containers renamed, the port not published, the
    stand-in's CA trusted. The two renderings differed in the image alone.
    3.86.0 on a fresh tree first: 129 migrations, healthy within 43 s;
    alice signed in through the stand-in and was made `ADMIN`, bob an
    ordinary user; an anonymous sign-up made a third account, with a
    security token; alice made an account with balances on two days, one
    day's posted twice and kept once, and a tag. Stopped in 1.9 s, exit 0.
  - 3.90.0 from the tree as changed: Prisma applied
    `20261014000000_added_user_id_to_unique_constraint_of_account_balance`
    and `20261017000000_added_account_update_scope_to_mcp_access`, 131 in
    all; healthy within 11 s. `AccountBalance` held the new unique key and
    not the old, every row kept; there was no access of type `MCP` for the
    second to widen. The 3.86.0 sessions still worked; alice and bob signed
    in again as the same accounts, roles kept, the account, its balances
    and the tag there; a balance posted again for a day that had one
    changed it rather than adding a second. The token sign-in still took
    the anonymous account's token, and refused a wrong one, 403.
    `POST /api/v1/ai/activities` as the administrator: 403. With User
    Signup switched off, `enableAuthOidc` alone, which `smoke.sh`'s reading
    passed; an anonymous sign-up was refused 403, and a member's first
    sign-in made no account, logged "Sign up forbidden" and returned
    without a token, while bob still signed in. tini and node ran as 2000
    with no capability in any set, `NoNewPrivs` and seccomp; `docker diff`
    showed Docker's own mounts alone, and `/tmp` Node's compile cache,
    2.6 MB. Stopped in 1.9 s, exit 0; without `init`, in 1.8 s, exit 0;
    started again, no pending migration, healthy in 11 s. Idle for two
    minutes on that data: 386 to 387 MiB, where 3.86.0, sampled the same
    way on the same data, held 386 to 389 MiB and once 440 MiB.
  - Discovery at 3.90.0, the three endpoints blanked: with the stand-in
    answering, Ghostfolio asked
    `/application/o/ghostfolio/.well-known/openid-configuration`, one
    slash, and alice signed in; with `extra_hosts` naming an address
    nothing answers, "Failed to fetch OIDC configuration from issuer" at
    every start, and four restarts in 45 s. With the stack's endpoints and
    that address, healthy, never restarted, and `/api/auth/oidc` still sent
    a sign-in to the authorize endpoint.
  - `smoke.sh`'s discovery loop, for Ghostfolio, and its Ghostfolio block,
    cut from the tree and run against 3.90.0: the health and sign-in checks
    passed; the discovery check failed on the stand-in's certificate, which
    the image's curl does not trust, and passed with `CURL_CA_BUNDLE`
    naming the stand-in's CA, for the test alone.
  - 3.86.0 again over 3.90.0's database: no pending migration, healthy, a
    3.90.0 session read alice's accounts, and two balances posted by the
    key 3.90.0 replaced, one changing a day's and one adding a day, went
    through, no day holding two. Not a way back the docs offer: the
    archive is (docs/05-operations.md). Both releases, once an account in
    AUD existed, logged that Yahoo's quotes could not be fetched: the test
    had no internet.
  - A dump of 3.90.0's database, made as `backup.sh` makes it, parsed as
    `restore.sh --drill` parses one, and loaded into a fresh Postgres 18.6
    as a restore loads it: 3 users, 4 accounts, 4 balances, 131 migrations
    and the new key.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck 0.11.0 on the path: exit 0, 16 OK, no FAIL
    and its three notes, line for line as before the change;
    `check-tags.sh` on the repository exited 0, Ghostfolio 3.90.0 current
    and every other pin current or held.
  - Not run: Authentik itself, the firewall and Proxmox's around the VM,
    a real portfolio's data, and the gathering of prices.
- On 2026-10-22, Wallos moved from 5.8.3 to 5.10.1 (section 5), on the
  same host.
  - Read: Wallos's changelog at 5.10.1 from 5.8.4 to 5.10.1; its tags
    upstream and on Docker Hub, none newer, and 5.10.1's image, for
    linux/amd64, arm64 and arm/v7; the two issues opened upstream since
    2026-10-16, on the PHP that 5.10.1's rebuild replaced and on a month's
    total for a subscription billed every two days, neither touching
    sign-in; and Authentik 2026.8.4's `end_session.py` and `models.py`. The
    two tags' source diffed, 36 commits, 5.8.4's one squashed pull request
    (#1267) its notes do not describe: `login.php`, `registration.php`,
    `startup.sh`, the OpenID callback and settings, the guard against
    server-side requests and `health.php` unchanged; `checksession.php`
    writing the spent state to the session before the token exchange;
    `logout.php` sending `id_token_hint`, `client_id` and
    `post_logout_redirect_uri`; the endpoints' refusals answering 405, 403
    and 401 where they answered 200; two migrations; the service worker's
    cache named after its newest script or stylesheet as well. The two
    images: PHP 8.3.35 and 8.3.36, c-ares, ca-certificates, tzdata and zlib
    newer, Alpine 3.24.2 in both; the start script, nginx's and php-fpm's
    configuration, root's crontab, `health.php`, `login.php`, the callback
    and the guard identical by checksum.
  - Run on the throwaway direct network, from `docker compose config` of
    each tree with the contract's `personal.env` and `CONFIG_ROOT` a
    scratch tree, `stacks/subscriptions.yaml` as written but for a
    test-only override: the container renamed, the port not published,
    nginx on IPv4 by its two files with that one line changed (section 7,
    item 6), and the stand-in's CA added to the image's bundle. The two
    renderings differed in the image alone. 5.8.3 first: `login.php` sent
    a stranger to register, the household account was registered with
    alice's address, alice's sign-in through the stand-in linked the claim
    to account 1, and two subscriptions were saved through the endpoint
    its form posts to, with the page's CSRF token. Its sign-out sent
    `post_logout_redirect_uri` alone. Stopped in 0.2 s, exit 131, by its
    start script's own trap, as 5.10.1 was.
  - 5.10.1 from the tree as changed: healthy within 6 s; migrations
    000060 and 000061 ran, 60 in all, and `subscription_payers` and
    `subscription_categories` held each subscription's payer and category;
    `integrity_check` ok, and no broken foreign key. alice's sign-in from
    5.8.3 still held; bob signed in to account 1, its second login token,
    still the one user; eve, outside `personal`, was refused by the
    stand-in. A posted password returned the sign-in page, made no token,
    and left the next request unsigned in. After a sign-in through the
    stand-in, sign-out ended the session and sent the stand-in's
    end-session endpoint `id_token_hint`, the ID token, signed RS256 and
    carrying the claims of every scope the client asks, the partner's
    name, address and groups among them, with `client_id=wallos` and the
    return address, which the stand-in took; a session restored from
    5.8.3's sign-in cookie, not made by OpenID, was ended in Wallos alone.
    `service-worker.php` served as JavaScript, not cached, its cache
    `static-cache-v5.10.1-<time>`. dumb-init, the start script, crond and
    nginx's and php-fpm's masters ran as root with the six capabilities,
    php-fpm's workers as 2000 and nginx's as its own account, with none.
    `smoke.sh`'s discovery loop, for Wallos, and its Wallos block, cut from
    the tree: all three lines passed.
  - 5.8.3 again over 5.10.1's database: "No migrations to run", healthy;
    alice signed in and saved a third subscription, which got no row in the
    two new tables. Back on 5.10.1, with no migration left to run, it was
    listed, its category shown from the column, and missed by the filters
    by category and by payer, which read the new tables alone
    (docs/05-operations.md).
  - `validate.sh` as in the Ghostfolio record above, the same run;
    `check-tags.sh` on the repository exited 0, Wallos 5.10.1 current.
  - Not run: Authentik itself, its end-session endpoint given an ID token,
    and Wallos's notifications, push and own backup, which 5.8.4 changed.
- On 2026-10-22, the household job moved from Node 22.23.3 to 24.22.1, and
  one package beneath the API within its range (section 5), on the same
  host.
  - Read: nodejs/Release's schedule, by which 24 is an LTS line, in
    maintenance from 2026-10-20, 26 one only from 2026-10-28, and an odd
    line never one; nodejs.org's index and the notes of 22.23.4 and
    24.22.1, the security releases of 2026-10-21, OpenSSL 3.5.9 in both;
    the semver-major changes of 23.0.0 and 24.0.0, and the test runner's
    across 23.x and 24.x. Of what the job, the harness and the API use: the
    spec reporter now the default; `test()` returning no promise, which
    nothing awaited; and none of the APIs removed or deprecated
    (`url.parse`, `fs.F_OK` and the rest, `dirent.path`, `SlowBuffer` but in
    the API's browser bundle, which Node never loads). npm 11's breaking
    changes, of which `--ignore-scripts` now covering `prepare` as well
    touches `.npmrc`, and widens it. `better-sqlite3` 13.0.3 is built
    against Node-API 10, which 24.22.1 offers. uuid 14.0.3 changes no
    source from 14.0.2: its two published packages differ in
    `package.json` alone.
  - `npm outdated` in a scratch copy: nothing for `@actual-app/api`, at
    26.10.0 as the server is; with `--all`, uuid 14.0.2, wanted at 14.0.3
    by the API, `@actual-app/core` and `@actual-app/crdt`, each asking
    `^14.0.2`, and six others whose newer releases lie outside the ranges
    asking for them, crdt's own 3.1.4 among them, which the API pins at
    3.1.3. `npm update`, under npm 10.9.4 and 11.19.1 alike, moved uuid
    alone, three lines of the lock, and `npm ci` then left the lock as it
    was: 34 packages, none compiled.
  - The harness, 33 tests, `HOUSEHOLD_TEST_PREFIX` naming its server and a
    shim naming its job containers: the tree before, from source on Node
    22.22.0, 33 of 33 in 73 s; the lock as changed, from source on 22.22.0
    and on 24.22.1, 33 of 33 in 74 s each; through the image built on
    24.22.1, the harness run as 2000 with Docker's group, so that its 52
    job containers each ran as 2000:2000, read-only, with every capability
    dropped, `no-new-privileges` and `--init`, 33 of 33 in 57 s; through
    the image built on 22.23.4 the same way, 33 of 33 in 68 s. Nothing was
    left after any run. Under 24.22.1, SIGINT to the run's process group
    after six and after twenty tests, npm exiting 130, and SIGTERM after
    twelve, 143, each left neither server nor work directory.
  - The images, built from copies of the Dockerfile differing only in
    their `npm ci` line, which read an npm cache filled from the lock on
    the host, `--offline`, with no network at all (section 7, item 5): 34
    packages each, `better-sqlite3` loading `prebuilds/linuxmusl-x64.node`,
    SQLite 3.53.4, no `build/` and no compiler in the image, on Node
    v24.22.1 with npm 11.19.1 and on v22.23.4 with npm 10.9.9, Alpine
    3.24.3; `/app`'s `src`, `package.json`, lock and `.npmrc` identical to
    the tree's. Without `.npmrc`, `npm ci` on node:24.22.1-alpine ran
    node-gyp over `better-sqlite3` and failed for want of Python. Built the
    same way from the tree as changed, its comments included, the image's
    `/app` was the tree's file for file, and the harness through it, as
    2000, passed 33 of 33 in 56 s.
  - Through Compose, from the changed tree's own `stacks/budget.yaml` with
    the contract's `personal.env`, the `HOUSEHOLD_*` values filled, and a
    test-only override naming the image built on 24.22.1 and a throwaway
    internal network on which a hardened actual-server 26.10.0 answered as
    `actual`, run as `household.sh` runs it, `run --rm --no-deps -T`:
    `check` failed naming the missing model; converge made it; `check`
    passed; with a shared purchase imported through the API, the mirror's
    dry run and its run copied the share, and `balance` said "Bob owes
    Alice 60.00" from both budgets. While a run went, docker-init and node
    ran as 2000 with no capability, `NoNewPrivs` and seccomp, the root and
    `/config` read-only and `/tmp` writable, on that network alone.
  - `validate.sh` as in the Ghostfolio record above, the same run;
    `check-tags.sh` on the repository exited 0, Node current in 24.x and
    held there, 26.12.1 shown beyond the line and not counted, and the
    lockstep at 26.10.0.
  - Not run: the build through `docker0` and npm's registry on the VM
    (section 7, item 5), and the job against the stack's own Actual
    behind its OpenID settings.
- On 2026-10-23, Ghostfolio moved from 3.90.0 to 3.91.0 (section 5), with
  dockerd 29.8.2 and Compose 5.6.0 on the same host.
  - Read: Ghostfolio's changelog at 3.91.0; its tags upstream and on Docker
    Hub, none newer, and 3.91.0's image, for linux/amd64, arm64 and arm/v7,
    pushed on 2026-10-23. The two tags' source diffed, 16 commits: no
    migration; `main.ts`, the auth module, controller and OpenID strategy,
    the configuration, the middlewares, the Dockerfile and the entrypoint
    unchanged; the health, info, export, import, logo and cache controllers
    moved whole under `endpoints/`, their routes the same; the asset
    endpoint refusing an anonymous request, and the dividends import
    checking the caller's permission; a helper for the MCP server's limits,
    which stays off; and the lock's audit fix, moving or adding sixteen
    packages the server runs with, body-parser 2.3.0, qs 6.16.1 and
    proxy-addr 2.0.8 among them. The two images: the same user, entrypoint
    and command, Node 22.23.4, curl 7.88.1 on Debian 12.15, Prisma 7.10.0
    with 131 migrations, ioredis 5.10.1 and bull 4.16.5; the entrypoint,
    `schema.prisma` and passport-openidconnect 0.1.2's `lib/strategy.js`
    identical by checksum.
  - Run as on 2026-10-22, on throwaway networks made with `host-prep.sh`'s
    options under other names, from `docker compose config` of each tree
    with the contract's `personal.env`, `CONFIG_ROOT` a scratch tree, the
    stand-in house's Authentik on the direct bridge's gateway,
    172.29.1.128, and `stacks/wealth.yaml` as written but for the same
    test-only override. The two renderings differed in the image alone.
    3.90.0 on a fresh tree first: 131 migrations, healthy within 53 s;
    alice signed in through the stand-in and was made `ADMIN`, bob an
    ordinary user; an anonymous sign-up made a third account, with a
    security token; alice made an account with a day's balance posted
    twice and kept once, and a tag. Stopped in 1.8 s, exit 0.
  - 3.91.0 from the tree as changed: "No pending migrations to apply",
    healthy within 11 s; `/api/v1/health` and `/api/v1/health/liveness`
    answered 200. The 3.90.0 sessions still read the same accounts; alice
    and bob signed in again as the same accounts; a balance posted again
    for a day that had one changed it, and one for a new day was added.
    The token sign-in took the anonymous account's token and refused a
    wrong one, 403, and that account's 3.90.0 session still worked. The
    asset endpoint refused an anonymous request, 401, and answered alice.
    With User Signup switched off, `enableAuthOidc` alone; an anonymous
    sign-up was refused 403, and a new member's first sign-in made no
    account and returned without a token, while bob still signed in. tini
    and node ran as 2000 with no capability in any set, `NoNewPrivs` and
    seccomp; the root was read-only, `docker diff` showed Docker's own
    mounts alone, and `/tmp` Node's compile cache, 2.6 MB. 469 MiB just
    after its start, 415 MiB a minute later. Stopped in 2.0 s, exit 0;
    started again, no pending migration, healthy within 13 s.
  - `smoke.sh`'s discovery loop, for Ghostfolio, and its Ghostfolio block,
    cut from the tree and run against 3.91.0: the health and sign-in checks
    passed; the discovery check failed on the stand-in's certificate, and
    passed with `CURL_CA_BUNDLE` naming the stand-in's CA, for the test
    alone.
  - 3.90.0 again over 3.91.0's database: no pending migration, healthy
    within 12 s; a 3.91.0 session read alice's accounts, and a balance
    posted for a day that had one changed it. Both releases logged that
    Yahoo's quotes could not be fetched: the test had no internet.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck 0.11.0 on the path: exit 0, 16 OK, no FAIL
    and its three notes, line for line as before the change;
    `check-tags.sh` on the repository exited 0, Ghostfolio 3.91.0 current
    and every other pin current or held.
  - Not run: discovery with the endpoints blanked, its module unchanged; a
    dump and restore, the schema unchanged; Authentik itself, the firewall
    and Proxmox's around the VM, a real portfolio's data, and the gathering
    of prices.
- On 2026-10-23, Wallos moved from 5.10.1 to 5.10.2 (section 5), on the
  same host.
  - Read: Wallos's changelog at 5.10.2; its tags upstream and on Docker
    Hub, none newer, and 5.10.2's image, for linux/amd64, arm64 and arm/v7,
    pushed on 2026-10-23 (Hub's `main`, pushed after it, is a build of the
    branch, not a release). The two tags' source diffed, 4 commits (#1287
    and its release): `startup.sh` alone, beside the version and the
    changelog. Before nginx starts it now rewrites
    `listen [::]:80 ipv6only=off;` to `listen 80;` in `nginx.conf` and
    `http.d/default.conf` when `/proc/net/if_inet6` is missing, and with
    it present changes nothing. `login.php`, `logout.php`, the OpenID
    callback and settings, the guard against server-side requests,
    `health.php` and the migrations unchanged. The two images: PHP 8.3.36
    in both, rebuilt; Alpine 3.24.3, nginx 1.30.6, brotli 1.2.1 and musl
    1.2.6-r3 newer; the same healthcheck, entrypoint and command; nginx's
    and php-fpm's configuration, root's crontab, `health.php`,
    `login.php`, the callback, the guard and the CA bundle identical by
    checksum.
  - Run on the throwaway direct network as on 2026-10-22, from
    `docker compose config` of each tree with the contract's
    `personal.env`, `stacks/subscriptions.yaml` as written but for a
    test-only override: the container renamed, the port not published, and
    the stand-in's CA added to the image's bundle. The two renderings
    differed in the image alone. 5.10.1 first, without the test-only nginx
    files of section 7, item 6: nginx stopped at
    `socket() [::]:80 failed (97: Address family not supported by
    protocol)`, and nothing listened on 80 while php-fpm listened on 9000.
    With them: the household account registered with alice's address,
    alice's sign-in through the stand-in linked the claim to account 1, and
    two subscriptions were saved through the endpoint its form posts to,
    each given its payer's and category's rows. Stopped in 0.2 s, exit 131,
    by its start script's own trap, as 5.10.2 was.
  - 5.10.2 from the tree as changed, without the test-only nginx files:
    "IPv6 not available, configuring nginx to listen on IPv4 only", the two
    files rewritten byte for byte to what the test-only ones hold, nginx on
    0.0.0.0:80; healthy within 6 s, "No migrations to run", 60 in all.
    alice's sign-in from 5.10.1 still held; bob signed in to account 1, its
    second login token, still the one user; eve, outside `personal`, was
    refused by the stand-in. A posted password returned the sign-in page
    with no password field, made no token, and left the next request
    unsigned in. Both subscriptions were listed, their rows in the two
    tables kept, `integrity_check` ok. After a sign-in through the
    stand-in, sign-out ended the session and sent the stand-in's
    end-session endpoint `id_token_hint`, signed RS256 with the same
    claims, `client_id=wallos` and the return address. `service-worker.php`
    served as JavaScript, not cached, its cache
    `static-cache-v5.10.2-<time>`. dumb-init, the start script, crond and
    nginx's and php-fpm's masters ran as root with the six capabilities,
    php-fpm's workers as 2000 and nginx's as its own account, with none.
    Restarted, it made the same rewrite, which found nothing left to
    change, and was healthy within 6 s. `smoke.sh`'s discovery loop, for
    Wallos, and its Wallos block, cut from the tree: all three lines
    passed.
  - 5.10.1 again over 5.10.2's database, with the test-only nginx files:
    "No migrations to run", healthy within 6 s, alice's session held.
  - `validate.sh` as in the Ghostfolio record above, the same run;
    `check-tags.sh` on the repository exited 0, Wallos 5.10.2 current.
  - Not run: nginx on `[::]:80` for both families, the VM's case with IPv6
    on (section 7, item 6); Authentik itself; Wallos's notifications.
- On 2026-10-23, `check-tags.sh` gained `--json` and `--min-age` (section
  5), on the same host.
  - Run against the registries with no option, `--min-age 0`, `--min-age 3`
    and `--min-age 100000`, each with and without `--json`, on three trees:
    the repository as changed, every pin current; HEAD's, Wallos 5.10.1 and
    Ghostfolio 3.90.0 behind; and a scratch tree adding an older Ghostfolio,
    Postgres and Node in their held lines, Valkey a major behind, a missing
    tag, a digest, an unresolved variable, a GHCR pin, a `FROM` naming no
    registry and the lockstep apart. With no option, each tree's report and
    exit status were the unchanged script's byte for byte, and the report
    of `--min-age 0` the same. With 3, Wallos 5.10.2 and Ghostfolio 3.91.0,
    out for hours, were waiting and not counted, exit 0 on HEAD's tree;
    Ghostfolio 3.86.0 was behind on 3.89.0, the newest release at least
    three days old, with 3.91.0 named as waiting; Node 24.22.0 was waiting
    on 24.22.1 inside its held line; Valkey 8.1.1 was behind on 9.1.2,
    `major`. With 100000, every update was waiting. Every `--json` run
    printed one document, which `python3 -m json.tool` read, and exited 0,
    with the registries unreachable as well, every image then unverified; a
    usage error exited 2 with nothing on stdout.
  - GHCR's dating: the annotation read from the index of two images that
    carry it, ghcr.io/astral-sh/uv and ghcr.io/immich-app/immich-server;
    the annotation on the linux/amd64 entry or manifest, the config's
    `created` and an unreadable date against stubbed answers. The config
    blob itself is refused here, as is every GHCR candidate's date in the
    report, which says so and counts the pin unverified, as before.
  - ShellCheck 0.11.0: the one note it gave before, SC2016 on the
    program's opening quote, and nothing else.
- On 2026-10-24, docs/01-proxmox.md and docs/02-install.md, section 1, were
  read against their sources, not run: no Proxmox host or Debian 13 VM was
  used. Proxmox VE 9.2 is the newest stable release (pve-manager 9.2.0 of
  2026-05-20; master at 9.2.24, no 9.3), and Debian 13.7, of 2026-09-12,
  trixie's newest point release (its `InRelease`).
  - Read: the Create VM wizard in pve-manager 299fddc2, its tabs, labels and
    defaults as section 1 gives them; the VLAN tag's bridge commands
    (pve-common 0b3129a, `Network.pm` L275-298); the VM firewall's defaults
    and `pve-firewall compile` (pve-firewall 9480dd1); Docker's Debian page
    in its docs repository; and trixie's archive lists as copied on
    2026-10-23, every package section 1 installs among them.
  - Changed in docs/01-proxmox.md: the wizard's EFI Storage, which it
    leaves empty and requires once BIOS is OVMF (`HDEfi.js` L61,
    `SystemEdit.js` L135, `DiskStorageSelector.js` L17-19); and Debian 13
    as what the scripts are written for, no longer tested against, since
    this section records no run on it: the stand-in's host was Ubuntu
    24.04, and Debian 13 is among what was not run there.
  - `validate.sh` with the contract's `personal.env`, before and after: 16
    OK and no FAIL, its output the same.
- On 2026-10-24, the README's diagram and overview and section 2 were read
  against the stacks, the firewall template, `scripts/lib.sh` and
  `.env.example`, and against the gateway's view of this VM, not run.
  - Held as the code has them: the five networks with their bridges, ICC
    and members; the six fixed addresses and the exception each keys; the
    five published ports; and each route's host, chain and port, each
    monitor's path and profile and the Actual Budget tile, as the gateway's
    `personal.yaml.tmpl`, `monitors.yaml.tmpl`, `services.yaml.tmpl` and
    docs/04-services.md have them. Nothing was changed.
  - `validate.sh` with the contract's `personal.env`, before and after: 16
    OK and no FAIL, its output the same.
- On 2026-10-27, Up's feed was built from docs/plans/bank-feeds.md, its
  phases 0 and 1 (section 5): `up-fetch`, the job's `feeds` phase and
  command, `make feeds`, and their checks in `validate.sh` and `smoke.sh`.
  - `tools/household/test/up.test.mjs`, against a stand-in for Up's API on
    a loopback port and actual-server 26.10.0: 19 of 19, and the whole
    suite 52 of 52, from source and again with each step in the built
    image, read-only with every capability dropped, `up-fetch` on the
    host's network. The image was built as on 2026-10-22, `npm ci` reading
    an npm cache filled from the lock on the host, `--offline` (section 7,
    item 5).
  - What the first runs found, each fixed and then held by a step: Actual's
    import counts a split's lines among the rows it adds; re-importing a
    row already there wrote a split purchase's category again at every
    run, as Actual's views show none on a split's parent (`CASE WHEN
    _.isParent = 1 THEN NULL` in `v_transactions_internal`), and counted it
    matched; and ActualQL's default `inline` splits leave a split's parent
    out, so the first query for the Up IDs already held missed every split
    purchase. The feed now skips every row whose Up ID the account holds,
    read with `splits: 'all'` and the deleted rows, and counts Up's rows.
  - P5's hazard shown on this version: with a split's lines unstamped, a
    dry run counted a new purchase of a line's amount as a match; stamped
    first, the run added it.
  - `validate.sh` with the contract's `personal.env`: 16 OK, no FAIL, its
    three notes. 23 changes made to fail on purpose, each failing for its
    own reason alone: `HOUSEHOLD_UP` true with no partner fed, and
    `HOUSEHOLD_UP` or `HOUSEHOLD_UP_TAGS` neither true nor false; a token
    alone, a token with a space; accounts malformed, an Up name twice, two
    into one, one into the IOU account; a cut-over of 2026-02-30, and one
    written 1/10/2026; `HOUSEHOLD_TOKEN` and a budget password given to
    up-fetch, an Up token to the job; up-fetch on `personal_apps`, and on
    both networks; `pull_policy` gone; a second mount, and the whole
    `household` mounted; another image; another entrypoint; a writable
    root; up-fetch removed. `HOUSEHOLD_UP` true with the mirror off is a
    note. ShellCheck finds nothing at warning level, and the gateway's
    sibling checks, with this checkout beside it, pass as before.
  - Not run: Up itself (section 7, item 38); `household.sh`'s fetch and
    `smoke.sh`'s Up block against a running stack; the build on the VM.
- On 2026-10-27, Ghostfolio moved from 3.91.0 to 3.93.0 and Valkey from
  9.1.2 to 9.1.3 (section 5), with dockerd 29.8.2 and Compose 5.6.0 on the
  same host.
  - Read: Ghostfolio's changelog for 3.92.0 and 3.93.0; its tags upstream
    and on Docker Hub, none newer, and 3.93.0's image, for linux/amd64,
    arm64 and arm/v7, built on 2026-10-25. The two tags' source diffed, 20
    commits: no migration; `main.ts`, the configuration, the middlewares,
    `redis.helper.ts`, the Dockerfile, the entrypoint and `schema.prisma`
    unchanged; the auth module, controller and OpenID strategy moved under
    `endpoints/auth/`, the strategy and the service whole, the controller
    and the module changing only their imports and the WebAuthn routes'
    return types; the subscription module moved under `services/`. Valkey's
    notes for 9.1.3, of 2026-10-26, upgrade urgency SECURITY (section 5).
    The two images of each: the same user, entrypoint and command,
    Ghostfolio's on Node 22.23.4 and Valkey's under tini.
  - Run with `stacks/wealth.yaml` as written but for a test-only override,
    `b7p-` names and no published port, from a copy of the tree with the
    contract's `personal.env`, `CONFIG_ROOT` a scratch tree, on throwaway
    networks made with `host-prep.sh`'s subnets, ranges and bridge options
    under other names; no stand-in Authentik this time. 3.91.0 with Valkey
    9.1.2 on a fresh tree first: 131 migrations, healthy within 10 s, the
    liveness route 200; an anonymous sign-up made an account, 201, with its
    default cash account. Stopped, exit 0.
  - 3.93.0 with Valkey 9.1.3 over it: 131 migrations found and none applied,
    healthy within 7 s, the liveness route 200; 3.91.0's session still read
    the account; the token sign-in took that account's token, 201, and
    refused a wrong one, 403; an anonymous request for accounts was refused,
    401; the OpenID start answered 302 from the endpoints given, nothing
    discovered; node ran as 2000 with no effective capability and
    `NoNewPrivs`. Valkey reported 9.1.3, answered `PONG` with
    `REDISCLI_AUTH` and refused a wrong password, `WRONGPASS`; Ghostfolio
    stopped with exit 0.
  - 3.91.0 again, with Valkey 9.1.3, over 3.93.0's database: healthy within
    7 s, its session reading the account.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck 0.11.0 on the path: exit 0, 16 OK, no FAIL
    and its three notes, line for line as before the moves.
  - Not run: sign-in through Authentik, and discovery with the endpoints
    blanked, its module's logic unchanged; a dump and restore, the schema
    unchanged; Valkey in cluster mode, where the advisory lies; and the
    gathering of prices.
- Read, not run: Actual's interface menus named in docs/06-household.md, and
  its category learning, pitfall P11 there, whose threshold is from the
  26.9.0 and 26.10.0 sources; MariaDB's automatic upgrade of its system
  tables; Monica's tolerance of dropped gravatar lookups; Monica's mail
  over TLS against a server, on either port, read in Symfony Mailer 6.4.7
  and seen only as the transport it builds; the B2 and S3 behaviour of the
  push; `HOUSEHOLD_TOKEN`'s UUID shape, from `account-db` at 26.9.0 and
  26.10.0; and how BuildKit's `RUN` steps reach the network, from moby
  docker-v29.0.0, with one test build printing its address. Read on
  2026-10-10: where Actual 26.9.0 runs rules, the web
  interface's `TransactionsTable` `onSave` for a row with a temporary ID
  alone, the phone's `TransactionEdit` the same, and the server's
  `batchUpdateTransactions` never; **Run Rules** in the register's selection
  menu, `run-rules` in the web bundle; and `validateSession` in `account-db`,
  which checks a token against Actual's own sessions and `users.enabled`
  alone, so `actual-bot` deactivated in Authentik keeps its token
  (section 5); each the same at 26.10.0, read the same day.
- **openGym 1.4.3 added, on 2026-10-27** (section 7, item 39), read at its
  tag, not run:
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, `gym` in `COMPOSE_PROFILES` and `OPENGYM_INVITE_ONLY=1`:
    exit 0, 16 OK and its three notes, as before. With
    `OPENGYM_INVITE_ONLY=0` it noted sign-up open, and with an account ID in
    `OPENGYM_ADMIN_UIDS` the admin. Each failed alone:
    `OPENGYM_INVITE_ONLY=yes`; `OPENGYM_ADMIN_UIDS=abc, def`; `RP_ID`
    another name; `ALLOW_GUEST` or `COACH_DISABLED` removed;
    `FIRST_USER_ADMIN` or `PASSWORD_LOGIN` set; the server publishing 3000;
    the server on `personal_ingress` as well, or nginx on `personal_direct`;
    `BACKEND` another name; `pers-gym` out of the template's drop of what
    the internal networks send out; nginx as 101:101; its healthcheck on
    another port;
  - `smoke.sh`'s openGym block, run on its own with `curl` answering as the
    server would, `/api/health` and `/api/config` as `api/server.js` writes
    them: it passed a closed sign-up, and failed sign-up open, guest mode
    on, a 503's `{"ok":false,"writable":false}` and an answer that is not
    JSON, each naming its cause;
  - the gateway's `make validate` against this tree: its 6 personal routes
    and monitors, openGym's among them, ask what each service's healthcheck
    asks, and it failed openGym's application unbound from `personal`,
    Traefik's check on `/`, and a published port moved to 8384;
  - not run: either image, so nothing of openGym itself (section 7, item
    39).
- **openGym off the internet, on 2026-10-30**, as the owner asked: its
  server is on `personal_gym` alone, so the pushes it would send fail where
  they are made, each logged, and no subscription is dropped for it
  (`api/server.js`, `sendPush`, read, not run). `validate.sh` with the
  contract's `personal.env`: exit 0, 16 OK and its three notes; the server
  put back on `personal_direct` failed alone.
- On 2026-10-30, Ghostfolio moved from 3.93.0 to 3.94.0 and the household
  job's Node from 24.22.1 to 24.22.2, inside its held line (section 5), as
  the owner asked for every service at its newest release; dockerd 29.8.2
  and Compose 5.6.0 on the same host.
  - Read: Ghostfolio's changelog for 3.94.0 and the two tags' source, 19
    commits: no migration; `main.ts`, the auth module, the configuration,
    `schema.prisma`, the Dockerfile and the entrypoint unchanged. Node
    24.22.2's notes, of 2026-10-28: five V8 backports and a stream fix, no
    security release. Node 26 became an LTS line with 26.13.0 that same day;
    `check-tags.sh` still holds the job at 24, as section 5 decided, and a
    move to 26 waits for the owner. Every other pin was current or held.
  - Ghostfolio, with `stacks/wealth.yaml` as written but for the test-only
    override of 2026-10-27's run (`b10p-` names this time), from a copy of
    the tree with the contract's `personal.env` and a scratch `CONFIG_ROOT`:
    3.93.0 with Valkey 9.1.3 on a fresh tree, 131 migrations, healthy within
    12 s; an anonymous sign-up made an account, 201, with its default cash
    account. 3.94.0 over it: 131 migrations found and none applied, healthy
    within 9 s; 3.93.0's session read the account; the token sign-in took
    its token, 201, and refused a wrong one, 403; an anonymous request for
    accounts was refused, 401; the OpenID start answered 302; the AI
    service's health check refused an anonymous request, 401, and answered
    the account's session, its first and so an administrator, 503, no
    provider being set; node ran as 2000 with no effective capability and
    `NoNewPrivs`; Valkey answered `PONG` with its password and refused a
    wrong one. 3.93.0 again over 3.94.0's database: healthy, the account
    read.
  - The household image, built from `tools/household` as the Dockerfile says
    but for its `npm ci` line, which read an npm cache the host filled from
    the lock, `--offline`, with no network: Node v24.22.2 with npm 11.19.1
    on Alpine 3.24.3, 31 entries in `node_modules`, `better-sqlite3` loading
    its prebuilt binary with no `build/`, SQLite 3.53.4, no compiler, and
    `/app` the tree's file for file. As 2000, read-only, with no capability,
    it answered with its usage. The harness through it, the job's containers
    read-only, with every capability dropped, `no-new-privileges` and
    `--init`: 52 of 52 in 120 s, nothing left behind. It ran as root, the
    scratch copy's parent admitting root alone, so its job containers ran as
    0:0, not as 2000 as on 2026-10-22.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck on the path: exit 0, 16 OK, no FAIL and its
    three notes, as before the moves.
  - Not run: sign-in through Authentik; the job through Compose against a
    running stack; and Node 26.
- On 2026-10-30, as the owner asked, the household job moved from Node
  24.22.2 to 26.13.0, Node 26's first release as an LTS line, of 2026-10-28
  (section 5), on the same host.
  - Read: nodejs/Release's schedule, by which 26 is an LTS line from
    2026-10-28, in maintenance from 2027-10-20 and supported until
    2029-04-30, and 24 in maintenance since 2026-10-20; 26.13.0's notes; the
    semver-major changes of 25.0.0 and 26.0.0, and the test runner's across
    25.x and 26.x. Of what the job, the harness and the API use, nothing is
    removed: not `fs.F_OK` and the rest, nor `SlowBuffer` but in the API's
    browser bundle, nor the `_stream_*` modules but in sql.js's debug
    builds, neither of which Node loads, nor `http`'s `writeHeader`. The
    API's AES-GCM, for an encrypted budget, takes Buffer keys from
    `pbkdf2Sync` and makes 16-byte tags, so neither the end of short tags
    without `authTagLength` (DEP0182) nor the runtime deprecation of
    `CryptoKey` keys (DEP0203) reaches it; `localStorage`, undefined in 26
    without a file, is read only in the browser bundle; `Temporal`, on by
    default, is named only in comments; `fetch` is Undici 8's, which
    `up-fetch` asks with redirects refused. The module ABI moved to 147, and
    `better-sqlite3` 13.0.3 carries one Node-API binary per platform, so
    nothing is rebuilt. npm 11.20.0 comes with it, against 11.19.1.
  - The harness from source on Node 26.13.0, its release tarball checked
    against `SHASUMS256.txt`, from the lock installed by its own npm, the
    lock unchanged: 52 of 52 in 126 s, with no warning, and `better-sqlite3`
    loading SQLite 3.53.4 on the host. SIGINT to the run's process group
    after six and after twenty tests, npm exiting 130, and SIGTERM after
    twelve, 143, each left neither server nor work directory.
  - The image, from a copy of the Dockerfile differing only in its `npm ci`
    line, which read that run's npm cache, `--offline`, with no network:
    Node v26.13.0 with npm 11.20.0 on Alpine 3.24.3, 31 entries in
    `node_modules`, `better-sqlite3` loading its prebuilt binary with no
    `build/`, SQLite 3.53.4, no compiler, `node` still uid 1000, and `/app`
    the tree's file for file. As 2000, read-only, with no capability, the
    job answered with its usage and `up-fetch` refused for want of tokens.
    The harness through it, the job's containers read-only, with every
    capability dropped, `no-new-privileges` and `--init`: 52 of 52 in 133 s,
    nothing left behind; run as root, as with 24.22.2 (above), so its job
    containers ran as 0:0. Without `.npmrc`, `npm ci` on
    `node:26.13.0-alpine` ran node-gyp over `better-sqlite3` and failed for
    want of Python.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`: exit 0, 16 OK, no FAIL and its three notes;
    `check-tags.sh` reports `node:26.13.0-alpine` current in its held line.
  - Not run: the job through Compose against a running stack, and the image
    built on the VM from npm's registry, as `make household` builds it.
- On 2026-11-03, as the owner asked for every service at its newest
  release, Actual moved from 26.10.0 to 26.11.0, with the API, the lock and
  the job's image, Ghostfolio from 3.94.0 to 3.97.0 and Wallos from 5.10.2
  to 5.10.4 (section 5); every other pin was current or held, Node 26.13.0
  among them. The architecture was checked as well. Docker 29.8.2 on the
  same host.
  - Read: Actual's 131 release notes and its server's, `@actual-app/core`'s
    and the API's source at both tags: no migration, the server's or a
    budget's; `account-db`, the rate limit and the import's week either
    side unchanged; the API's `shutdown` signing out only a session it made
    by password; the interface's sign-out posting its token to the new
    `/account/logout`. Ghostfolio's changelog from 3.95.0 and its 40
    commits; Wallos's notes of 5.10.3 and 5.10.4 and their 5 commits.
  - The lock, moved as docs/06-household.md, section 9, says, on Node
    26.13.0: `@actual-app/api` and `@actual-app/core` to 26.11.0 and
    `@actual-app/crdt` to 3.1.4, which the API pins, and es-toolkit from
    1.52.0 to 1.53.1, inside core's new `^1.52.0`, as `npm update` moved
    it; 34 packages, each from registry.npmjs.org with a sha512 integrity.
  - The harness from source on Node 26.13.0 against actual-server 26.11.0:
    52 of 52 in 114 s, with no warning, `npm ci` leaving the lock as it
    was. Its standing checks held: no rule runs on a saved edit, and
    stamped split lines stop a later import merging into them (#4805).
  - The image, from a copy of the Dockerfile differing only in its `npm ci`
    line, which read that run's npm cache, `--offline`, with no network:
    Node v26.13.0 with npm 11.20.0 on Alpine 3.24.3, 31 entries in
    `node_modules`, `better-sqlite3` loading its prebuilt binary, SQLite
    3.53.4, no compiler, and `/app` the tree's file for file. As 2000,
    read-only, with no capability, the job answered with its usage and
    `up-fetch` refused for want of tokens. The harness through it: 52 of
    52 in 142 s, nothing left behind; run as root, as on 2026-10-30, so its
    job containers ran as 0:0. Without `.npmrc`, `npm ci` failed in
    node-gyp, as before. The harness's signal handling, unchanged, was not
    run again.
  - The upgrade in place, as on 2026-10-10, from `docker compose config` of
    a copy of the tree with the contract's `personal.env`: actual-server as
    2000:2000, read-only, with every capability dropped, against a
    stand-in OpenID provider, the discovery URL alone pointed at it. Under
    26.10.0 alice signed in as owner and administrator, bob and
    `actual-bot` as ordinary users; alice made a budget through the 26.10.0
    API, the bot could not see it until she granted it access, then wrote
    to it. The same `/data` under 26.11.0: healthy, `.migrate` unchanged,
    OpenID alone in `needs-bootstrap`; the three sessions valid with their
    roles; an anonymous check 401; a password sign-in and
    `/account/bootstrap` refused; a new sign-in an ordinary user. The bot,
    through the 26.11.0 API, wrote to the budget, and its token was still
    valid after that API's `shutdown` and worked again; alice's 26.11.0 API
    read the bot's rows, and bob, not granted, saw no budget.
    `/account/logout` ended bob's session, which answered `unauthorized`
    after, and refused a call without a token. No session's token was in
    either server's log. Back to 26.10.0 on that `/data`: healthy, every
    session valid, and the 26.10.0 API read the bot's copy, there being no
    migration for it to refuse.
  - Ghostfolio, with `stacks/wealth.yaml` as changed but for the test-only
    override of 2026-10-27's run (`b12p-` names this time), from a copy of
    the tree with the contract's `personal.env` and a scratch `CONFIG_ROOT`:
    3.94.0 with Valkey 9.1.3 on a fresh tree, 131 migrations; an anonymous
    sign-up made an account, 201, and a manual activity in AUD, 201, its
    currency and its asset profile's both AUD in the database. 3.97.0 over
    it: healthy within 11 s, 132 migrations, envalid 9.0.0 accepting the
    stack's environment; 3.94.0's session read the account; the token
    sign-in took its token, 201, and refused a wrong one, 403; an anonymous
    request for accounts was refused, 401; the OpenID start answered 302;
    the activity's currency was empty in the database, its profile's AUD,
    and its value 125, as before; node ran as 2000 with no effective
    capability and `NoNewPrivs`, and stopped with exit 0. 3.94.0 again over
    that database: healthy, the account and the activity read, its currency
    still empty. 3.97.0 once more over it: `/api/v1/info` gave
    `enableAuthOidc` and `createUserAccount` and not `enableAuthToken`,
    which `smoke.sh` reads as OpenID on, the token sign-in hidden and
    sign-up open until switched off. Both images: Node v22.23.4 and curl
    7.88.1 on Debian 12.15.
  - Wallos, from `docker run` with the stack's capabilities, environment and
    volumes, on a kernel without IPv6: 5.10.2 from empty, with password
    sign-in allowed for that start alone, there being no Authentik to sign
    in through; the household account registered, signed in and saved two
    subscriptions through the form's endpoint, and one name was then set in
    the database to `<img src=x onerror=alert(1)>`, as a payload stored past
    the form would be. 5.10.4 over it, password sign-in off: healthy within
    3 s, "No migrations to run"; the sign-in page with no password field and
    Authentik's button; a posted password refused; the remembered session
    valid; the list endpoint giving the planted name as plain text, and
    refusing an anonymous request, 401; dumb-init, the start script, crond
    and the two masters as root with the six capabilities, php-fpm's pool
    as 2000 and nginx's worker as 100 with none; the database's integrity
    ok. 5.10.2 again over it: no migration, the session valid. Then each in
    Chromium, with the same capabilities but no OpenID settings, signed in
    by the remembered session's cookie: 5.10.2's subscriptions page ran the
    planted name twice, two `img` elements made of it; 5.10.4's ran it
    nowhere and showed it as text; neither's statistics or home page ran
    it. The images differ in curl 8.23.0 and the web root's 17 changed files
    alone, on PHP 8.3.36, nginx 1.30.6 and Alpine 3.24.3. The release check
    at start asked api.github.com, which the test's network refused;
    docs/03-services.md now names it.
  - The architecture, read as on 2026-10-24: the README's diagram and
    overview and section 2 against the stacks, the firewall template,
    `scripts/lib.sh` and `.env.example`, and the gateway's view of this
    VM. All held as the code has them, the six networks with their members,
    the fixed addresses, the six published ports, and each route's host,
    chain and port, but one line of section 2's drawing: `opengym-api`
    still stood on `personal_direct`, where 2026-10-30 had moved it to
    `personal_gym` alone, as the README's diagram and the table below it
    say. It now stands there only.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck on the path: exit 0, 16 OK, no FAIL and its
    three notes, as before the moves.
  - Not run: sign-in through Authentik; the job through Compose against a
    running stack; the image built on the VM from npm's registry, as `make
    household` builds it.
- **jsDelivr off Wallos, on 2026-11-03**, as the owner asked that nothing
  use it (section 5):
  - read: every image of this stack, file by file, for jsDelivr's name.
    Actual's, Ghostfolio's and linkding's are in code their pages do not
    run: Django's map widgets, a flag Ghostfolio hides, packages' own
    files. openGym's web build and its server hold none, nor does Monica's
    own code, whose two are Stripe's payment page, which no request reaches
    without Stripe's keys, and a script for the command line. Live:
    Wallos's logo search, server and browser both;
  - `tools/wallos` built through `stacks/subscriptions.yaml` from a copy of
    the tree with the contract's `personal.env`: 17 seconds, again in 1;
    upstream's 295 MB and a layer of a few kilobytes; every directory
    written kept upstream's owner and mode;
  - the search's own code, run by PHP's command line in the image through
    this host's proxy: for jellyfin, one result from selfh.st's icons, two
    from dashboard-icons and three from both, every picture on
    `raw.githubusercontent.com`, the first answering 200 as a PNG. Wallos
    started as the stack starts it sent `/` to its sign-in, and with no
    route out answered the search with no results; its nginx sets no
    policy that would refuse the pictures;
  - `validate.sh` on six broken copies, each failing as meant: the tag
    apart from the Dockerfile, pullable, built from the household's
    directory, an `ADD`, upstream's image again, and another service built
    here. Then on a fresh copy of the tree: exit 0, 16 OK, no FAIL and its
    three notes.
  - Not run: a search from a browser behind the gateway, signed in.
- On 2026-11-06, as the owner asked for every service at its newest
  release, with the architecture reviewed (section 7, item 40), Ghostfolio
  moved from 3.97.0 to 3.98.0 and openGym from 1.4.3 to 1.4.4, both images
  (section 5), and the probe image to Alpine 3.24.4; every other pin was
  current or held. Docker 29.8.2 on the same host, removed afterwards.
  - Read: Ghostfolio's changelog and its 11 commits at both tags; openGym's
    changelog and its server, web template and Dockerfiles at both tags;
    Alpine's announcement and the two images' packages, apk-tools 3.0.8 to
    3.0.9 their one difference.
  - Ghostfolio 3.97.0 from empty, with the stack's definition, Postgres and
    Valkey: an anonymous account made, and an account in AUD with a
    balance; 3.98.0 over that database ran no migration, read both
    accounts on 3.97.0's session, signed in by token and refused a wrong
    one, 403; answered anonymous reads 401 and the OpenID start 302; ran as
    2000 with no capability and `NoNewPrivs`; and Valkey refused a client
    without its password. 3.97.0 again read both accounts.
  - openGym 1.4.3, then 1.4.4, both containers under `stacks/gym.yaml`
    itself, on throwaway networks, the server's internal, with `RP_ID` and
    `ORIGIN` set to the test browser's `http://localhost:18383`. Pulled from
    GHCR, which served their blobs to this host now (section 7, item 39).
    In Chromium with a virtual passkey: on 1.4.3 a profile made with the
    passkey, a workout and a weigh-in saved, revision 1; Compose recreated
    both on 1.4.4, healthy within 23 seconds; on the same session the
    profile and both records read back; signed out, `/api/me` 401; signed
    in with the passkey again, the data read. No host but the page's own
    was asked. Each ran as 2000, the server found no name to resolve, a
    fetch to the internet failing `EAI_AGAIN`, and its data files were
    0600 but the audit log and state file's 0644 in a 0750 directory.
    1.4.4's policy carried `frame-src https://www.youtube-nocookie.com`,
    1.4.3's none; a made-up watch code answered 400, `pair-invalid`; and
    with `OPENGYM_INVITE_ONLY=1` a profile with no code answered 403,
    `invite`.
  - The probe's commands on Alpine 3.24.4, as selfhost-media's section 8
    records for the same day, answered as on 3.24.3.
  - `validate.sh` on a fresh copy of the tree: exit 0, 16 OK, no FAIL and
    its three notes.
  - Not run: openGym behind the gateway, on `gym.${DOMAIN}` with Authentik
    in front; its `recover.js`, backup and restore; Ghostfolio's sign-in
    through Authentik.
