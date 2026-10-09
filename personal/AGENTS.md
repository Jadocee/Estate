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
enforce: that it answers the Pi and nothing else, and that what runs on it
reaches nothing at home but the resolvers and, from the addresses it fixes,
Authentik. Both are enforced here, each twice: by table inet personal on the
VM and by Proxmox's firewall around it. Everything here is the household's
finances and their history, so a third concern runs through what follows:
each app's own way round Authentik is shut, and the data leaves the VM only
encrypted.

### Definition of done

- [x] Actual, Ghostfolio with its Postgres and Valkey, Wallos and linkding;
      Monica, its scheduler and its MariaDB behind the `people` profile;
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
      (section 8); the bot's own sign-in through Authentik not run
      (section 7)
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
 ghostfolio 172.29.1.13                                 monica 172.29.2.14
                 │                                      monica-scheduler 172.29.2.15
                 │                                                          │
                 ▼ the internet; DNS_SERVERS;                               ▼ .10: the Pi's 443
   .11 to .13: the Pi's 443, for Authentik            .14, .15: public tcp 465 and 587,
   (no other address at home)                         and DNS_SERVERS; ✗ nothing else

 personal_folio (internal): ghostfolio, ghostfolio-db, ghostfolio-cache.
 personal_people (internal): monica, monica-scheduler, monica-db.
 personal_apps (internal): actual, and the household job while it runs.
```

| Network | Bridge | Subnet, dynamic range | Internal | ICC | Egress the firewall allows |
|---|---|---|---|---|---|
| `personal_direct` | `pers-direct` | 172.29.1.0/24, .128/25 | no | off | the internet; DNS to `DNS_SERVERS`; the Pi's 443 from linkding's, Wallos's and Ghostfolio's fixed addresses alone; no other address at home |
| `personal_ingress` | `pers-ingress` | 172.29.2.0/24, .128/25 | no | off | none, but the Pi's 443 from Actual's fixed address, and public tcp 465 and 587 and DNS to `DNS_SERVERS` from Monica's two: it exists so a container can publish a port |
| `personal_apps` | `pers-apps` | 172.29.3.0/24, .128/25 | yes | on | none: Actual and the household job |
| `personal_folio` | `pers-folio` | 172.29.4.0/24, .128/25 | yes | on | none: Ghostfolio, its Postgres and its Valkey |
| `personal_people` | `pers-people` | 172.29.5.0/24, .128/25 | yes | on | none: Monica, its scheduler and its MariaDB |

The five rows are `PERSONAL_NETWORKS` in `scripts/lib.sh`, the fixed
addresses `PERSONAL_FIXED` there, and the ports each app publishes on
`VM_PERSONAL_HOST`, host to container, are Actual's 5006:5006, Ghostfolio's
3333:3333, Wallos's 8282:80, linkding's 9090:9090 and Monica's 8181:80.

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
   narrowed, ahead of the Pi's accept, or behind any accept but conntrack's
   and the `LAN_IF` rules.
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
   written by `host-prep.sh`. With the userland proxy, a connection arrives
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
11. **`jobs` is run-only.** Its service is never started by `up`: never in
    `COMPOSE_PROFILES`, `restart: "no"`, no ports, internal networks alone.
    `validate.sh` checks all four.
12. **`.env` is never committed, never archived in plaintext**, and holds
    plain `KEY=value` lines only; `load_env` parses it literally, never by
    sourcing it. Every archive carries it encrypted to
    `BACKUP_AGE_RECIPIENT`, which `validate.sh` requires; `backup.sh` fails
    a night it could not encrypt it, after writing the archive with the
    variable names alone.
13. **Never `nft flush ruleset`.** Docker's rules are in tables of their own.
    `firewall.sh` replaces table inet personal and nothing else, and
    restores only that table on revert; its drop-in stops
    `nftables.service` with a delete of this table alone.
14. **A check must be able to fail.** Every check in `validate.sh` and
    `smoke.sh` was made to fail on purpose (section 8), but the smoke
    branches section 7, item 31, lists, which were read and not driven. A
    check that cannot run says so and does not count as a pass.
15. **Proxmox's firewall around the VM drops by default both ways, ends each
    way in a drop of its own, and lists the internet it grants**, rendered
    from `.env` by `proxmox_firewall` in `scripts/lib.sh` alone, byte for
    byte as selfhost-media's for the same values. `validate.sh` walks it,
    at the ports the stacks publish and every port a rule names as well as a
    fixed set, a second time with both policies read as ACCEPT, and holds
    its internet to the complement of table inet personal's private set;
    `smoke.sh` fails while the host does not enforce it.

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
  `people` is off. The router reserves `VM_PERSONAL_HOST`, 192.168.0.23 in
  the examples, outside its DHCP pool (the gateway's docs/05-router.md).
- Each port the gateway routes to - 5006, 3333, 8282, 9090 and 8181 - is
  published here on `VM_PERSONAL_HOST`, in short syntax. Its
  `personal.yaml.tmpl` has one router per Compose service here, named for
  it: `actual` at `budget.${DOMAIN}`, `ghostfolio` at `wealth.${DOMAIN}`,
  `wallos` at `subs.${DOMAIN}`, `linkding` at `links.${DOMAIN}` and `monica`
  at `people.${DOMAIN}`. Each router's health check, and its Uptime Kuma
  monitor keyed by the same name, asks the path the service's healthcheck
  here asks, read from `http://127.0.0.1:<container port><path>`:
  `/health`, `/api/v1/health`, `/health.php`, `/health` and `/login`.
- Every route is on `chain-personal`, chain-household's composition
  (security-headers, lan-only, compress, authentik), and every application
  on it admits the group `personal` alone. Membership is given by hand in
  Authentik, never by an invitation, whose group is `jellyfin-users`;
  `personal` has no parent and no child; administrators are not in it unless
  added like a partner. The gateway's `validate.sh` holds all of that (its
  invariant 14).
- Four OpenID clients are the gateway's: its `access.yaml` declares
  `actual`, `ghostfolio`, `wallos` and `linkding`, each confidential,
  `authorization_code` alone, one strict redirect URI on its route -
  `/openid/callback`, `/api/auth/oidc/callback`, `/index.php` and
  `/oidc/callback/` - the self-signed signing key, and bound to `personal`
  alone. `<APP>_SSO_CLIENT_ID` here is fixed to the client's ID, and
  `<APP>_SSO_CLIENT_SECRET` here is its `<APP>_OIDC_CLIENT_SECRET`, which
  its setup generates. Each issuer is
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
  log's archive keep them (section 7).

---

## 5. Decisions already made - do not silently revert

| Decision | Rationale | What a naive change would break |
|---|---|---|
| A **VM**, not an LXC container or the Proxmox host | The VM's kernel owns its nftables table and its Docker daemon, so neither can touch the hypervisor or another guest, and "an ordinary LAN host that answers the Pi" is literally true | Docker in an LXC shares the host's kernel and nftables; on the host itself, a firewall mistake reaches every guest |
| **A VM and a repository of its own**, not a profile of selfhost-media or selfhost-apps | The couple's finances are a trust domain of their own: their own firewall table, their own group at the gateway, their own backups with a required recipient and their own off-VM copy. On the media VM they would share a kernel and a Docker daemon with every \*arr and download client; on the apps VM, with tools the whole household reaches. Decided on 2026-10-09 | A compromise of the most exposed app on a shared VM is root next to the budgets; one backup policy for both would either encrypt the media VM's or leave the finances' optional |
| **Proxmox's firewall around the VM**, printed by `make proxmox-firewall` and written to `/etc/pve/firewall/<vmid>.fw` by hand: in, the Pi and `ADMIN_SUBNET`'s SSH and ping; out, `DNS_SERVERS`' 53, the Pi's 443 and 3128, and the public IPv4 internet as listed ranges; no IPv6, no DHCP, and no address or MAC but the VM's own; both policies drop, and each way ends in a drop of its own | selfhost-media's decision of 2026-10-06, kept whole: `proxmox_firewall` in `scripts/lib.sh` prints byte for byte what media's prints for the same values (section 8). Root on the VM can rewrite table inet personal and Docker's rules; Proxmox enforces this one at the VM's network device, out of its reach, so a compromised Wallos or linkding that escapes its container lands with about a DMZ host's reach. pve-firewall 6.0.6 skips a rule it cannot parse and reads an unparsable `policy_out` as ACCEPT (media's AGENTS.md section 5), so the internet is listed and each way ends in a drop. Nothing here writes it to the host: a VM that could write the host's configuration could unwrite it | A drop of the private ranges ahead of an accept-all hands the LAN back the moment Proxmox skips the drop; `policy_out: ACCEPT` passes IPv6 link-local to every device in the house; DHCP on lets a root VM starve the router's pool; a value typed on the host rather than printed from `.env` drifts unseen |
| The VM's network device carries **VLAN Tag 1** | On the gateway's VLAN-aware `vmbr0` a device with no tag is a trunk for VLANs 2-4094 as well, and Proxmox's firewall checks a tagged frame's source MAC alone: root on the VM could open a sub-interface on the DMZ's VLAN. selfhost-media's AGENTS.md section 5 has the derivation, and the gateway's docs/08-proxmox.md, section 5, requires the tag of every non-DMZ guest | Clearing the tag hands a compromised VM the DMZ's VLAN past both Proxmox's firewall and the Pi; the host's `bridge -c vlan show` is the only check (docs/01-proxmox.md, section 6) |
| Published ports admitted by **`ct status dnat` from `@pi`**, not by a port list, **and every other DNAT'd connection dropped** after the LAN's | Every published port is covered, a port added later included; there is nothing to keep in step. A container that opens a port at `VM_PERSONAL_HOST` is DNAT'd too, and forwarded from its own bridge to the app's, where Docker accepts it from any bridge: measured on Docker 29.8.2, probes on `personal_direct` opened Actual's and Monica's ports and probes on `personal_ingress` the other three, round the gateway's forward authentication. So once the Pi's connections are accepted and the rest of the LAN's dropped, `ct status dnat counter drop` takes what is left, `docker0`'s included, ahead of its accepts. The VM's own connections and the healthchecks never cross the forward chain, and the household job reaches Actual by name on `personal_apps`, so nothing here needs a published port from inside. `firewall.sh` refuses to keep a ruleset without either line, the drop below the Pi's accept, unconditional, at the start of its own and with nothing but its counter before the drop; `validate.sh` fails the drop missing, narrowed, by an interface or by `ct state`, ahead of the Pi's accept, where it would take the Pi's connections too, or behind any accept but conntrack's and the LAN's. Run in stand-ins: every container probe closed, the Pi still opening all five ports, and with the template rendered, Monica's namespace opened Ghostfolio's port without the drop and not with it (section 8). Decided on 2026-10-09 | A port list drifts, and the drift is a port open to the LAN; without the drop, a compromised container reaches every other app without Authentik |
| **Five networks, three egress classes** | Each container gets the least that works. Ghostfolio, Wallos and linkding fetch from the internet - quotes and exchange rates, rates and logos, each bookmark's page - so they sit on `personal_direct`. Actual and Monica need nothing from it but sign-in and mail, so they sit on `personal_ingress`, which exists so a container can publish a port and reaches nothing. The databases, the cache and the household job sit on internal networks, one per app, so no app reaches another's database | One network gives every container the egress of the most demanding one, and every database every app |
| **Inter-container traffic off on `personal_direct` and `personal_ingress`, twice**: Docker's `enable_icc=false`, and the firewall's drop of each bridge's traffic to itself | Nothing on the two outward networks needs its neighbour: each talks to the Pi, the internet or its own internal network. Wallos's php-fpm listens on 9000 on every interface inside its container, and FastCGI there runs whatever it is sent; with ICC on, a compromised linkding or Ghostfolio is one hop from it. Docker's option fixes ICC when the network is made and never after, so a network recreated by hand without it would quietly lose the rule: the firewall's drop holds it regardless. Tested: with the option, a neighbour's 9000 and app ports were unreachable while each app reached its own backend by name; with the option off and the drop deleted, a probe on `personal_direct` opened every neighbour's port, Wallos's 9000 among them (section 8). The internal networks keep ICC on: each joins an app to its own database, or Actual to the job | ICC on, or the drop gone, puts php-fpm in reach of every app beside it; the drop on an internal network cuts an app off from its own database |
| Fixed addresses **outside each network's dynamic range**, each exception keyed to one | The firewall's address-keyed exceptions - Actual's `172.29.2.10`, linkding's, Wallos's and Ghostfolio's `172.29.1.11` to `.13`, each to the Pi's 443, and Monica's `172.29.2.14` and the scheduler's `.15` to SMTP submission and DNS - must not fall to another container. `--ip-range` keeps Docker's own assignments in the upper half. `validate.sh` ties each fixed address to the template, as a whole address, and each address in `172.29.0.0/16` that nft lists in the loaded rules, as an address, a prefix or a range, to a service that fixes it; the exception to the Pi's 443 must name every Authentik client's address and no other; and an accept towards the LAN from any network but `personal_direct`, or from no named one, must name its source, since an exception with none is every container's there - Monica's mail, unkeyed, would let all of `personal_ingress` send to any public address on 465 and 587, and nothing in `smoke.sh` could see it with mail logged and no server to answer | A fixed address inside the range can be handed to the first container that starts; an exception left behind by a service that is gone passes to the next one fixed at its address; a source key dropped in an edit hands the exception to the whole network |
| **Monica's two addresses may ask `DNS_SERVERS`**, and `daemon.json` names them | The design of 2026-10-09 gave Monica SMTP alone. With `dns` set in `daemon.json`, Docker's embedded resolver forwards a container's lookups from inside its own network namespace, so they cross the forward chain from the container's address; without it, from the host's, where the chain never sees them. Measured with nft counters on Docker 29.8.2 and read in moby docker-v29.0.0 (`resolver.go`, `resolvconf.go`, `container_operations.go`). So Monica's mail could not find its server without the exception, and every other dynamic address on `personal_ingress` still resolves nothing, which `smoke.sh` checks | Dropping the exception breaks every mail Monica sends by name; dropping `dns` from `daemon.json` lets every container resolve from the host's namespace, past the firewall |
| **`172.29.0.0/16`, and bridges named `pers-`** | One VM's kernel holds the range, so it may repeat another VM's; kept apart from selfhost-media's `172.30.0.0/16` so that an address in a log or a rule says which VM it is. A LAN address inside it would be routed to a bridge, so `firewall_values` and `validate.sh` refuse one. Bridge names are pinned because the firewall matches by interface name, and the kernel's limit is 15 characters: `personal-ingress` would be 16 | A Docker-generated `br-<hash>` changes whenever a network is recreated, and the firewall drops it as undeclared |
| **Forward auth bound to `personal` in front of every app, and the app's own sign-in behind it; never header authentication** | Every request reaches the VM from `PI_LAN_IP`: Traefik's, every WireGuard peer's and every container's on the Pi. A header naming the user is therefore anyone's to send, so linkding's `LD_ENABLE_AUTH_PROXY` and Actual's `header` method stay off, and `validate.sh` holds them so. Forward auth stays in front because what each app leaves open to a first visitor is then reached only through it - Actual's password bootstrap when its first start could not reach Authentik, Ghostfolio's anonymous sign-up and token sign-in, Wallos's first registration, Monica's first account. Behind it, Actual, Ghostfolio, Wallos and linkding sign in through their own OpenID clients, so each partner is a person of their own in the app, and Monica, which has no OpenID in 4.x, by its own password and second factor. The binding to `personal`, given by hand, is the gateway's (its AGENTS.md section 5), so an invitation's account reaches none of it. Decided on 2026-10-09 | Dropping forward auth opens each first-visitor hole to every LAN device; header authentication makes anything on the Pi any user; binding to `jellyfin-users` hands the finances to every invitee |
| **Actual knows OpenID alone from its first start**: `ACTUAL_LOGIN_METHOD=openid`, `ACTUAL_ALLOWED_LOGIN_METHODS=openid`, `ACTUAL_OPENID_ENFORCE=true`, `ACTUAL_USER_CREATION_MODE=login`, `ACTUAL_TOKEN_EXPIRATION=never`, `ACTUAL_TRUSTED_PROXIES` the Pi | With these present at its first start, actual-server 26.9.0 bootstraps OpenID and no password exists. When discovery fails at that start, it serves anyway with `/account/bootstrap` open, and whoever posts a password first becomes its administrator; that password then signs in whatever the allowed methods say, since the login method falls back to the one in its database, and its sessions outlive a later switch to OpenID (run against 26.9.0 while this was designed). So `smoke.sh` fails `needs-bootstrap` unless it reports OpenID alone, and fails any row in the account database's `auth` table but `openid`, read through the server's own library as its own account. The first account to sign in owns the server; with `login`, everyone else Authentik admits is made an ordinary user at their first sign-in, the binding to `personal` being the gate. A session never expires, which the household job's token needs; that is the default, written down. `X-Forwarded-For` is believed from the Pi alone, narrower than the RFC 1918 default. The URL its healthcheck asks is written into it rather than left in the image's `health-check.js`, so the gateway's parity can read the path | A password method left allowed, or a first start without Authentik, hands the server to whoever comes first; `manual` creation makes the owner pre-create the partner and the bot by exact username; an expiry kills the household job's session on its schedule |
| **Ghostfolio signs in through Authentik, its token sign-in hidden, and its sign-up switched off by hand** | `ENABLE_FEATURE_AUTH_OIDC` with all three endpoints given, so nothing is discovered: from the issuer alone 3.73.0 asks a doubled-slash discovery URL, and exits at start whenever the Pi does not answer. `OIDC_ISSUER` is still set, slash and all, since passport-openidconnect 0.1.2 refuses an ID token whose `iss` differs (`lib/strategy.js`). `OIDC_SCOPE` is `openid` alone: accounts are keyed on `sub`, never matched by e-mail. `ENABLE_FEATURE_AUTH_TOKEN=false` only hides the security-token sign-in: `POST /api/v1/auth/anonymous` still takes a token (read at 3.72.0), and accounts made by OpenID hold none unless one is made in their settings. The first account becomes `ADMIN`, and sign-up stays open until an administrator switches User Signup off, which also stops new OpenID accounts, so it is switched off once both partners have signed in, and `smoke.sh` fails it open (docs/02-install.md). Statistics and subscriptions stay off: on, they poll third parties and put the hosted service's paywall in front | Turning sign-up back on lets anyone past forward auth make an account without Authentik; generating a security token makes a credential that never meets Authentik |
| **One Wallos account for the couple, by a constant claim**: `OIDC_USER_IDENTIFIER=wallos_account`, `OIDC_SCOPES=openid email profile wallos`, `OIDC_AUTO_CREATE_USER=false`, `OIDC_REQUIRE_EMAIL_VERIFIED=true`, `OIDC_DISABLE_PASSWORD_LOGIN=true`, `SSRF_ALLOWLIST=auth.${DOMAIN}`, at 5.8.2 or later | The couple keep one list of subscriptions. Wallos 5.8.2 finds an account by the claim `OIDC_USER_IDENTIFIER` names, and failing that links the first sign-in to the account whose e-mail matches, only when `email_verified` is true (`includes/oidc/handle_oidc_callback.php`); the gateway's `wallos` scope gives every member of `personal` the same `wallos_account: household`. So the first partner whose verified address matches the account registered at first run links the claim to it, and both partners then land in it. Run end to end against a stand-in identity provider: the second partner, with another `sub` and address and the same claim, signed in to account 1; a missing claim was refused; another claim with an unknown address got `oidc_user_not_found` and no account; a posted password was refused (section 8). 5.8.2 is the first release that refuses a posted password on the server (GHSA-vhv8-cw23-59xm), where 5.8.1 hid the form. The endpoints are explicit, so Wallos does not fetch discovery at every load of its sign-in page, and its guard against server-side requests to private addresses lets `auth.${DOMAIN}`, which is the Pi, alone through. The admin page's Disable Login signs everyone in as account 1, so `smoke.sh` fails it on. Decided on 2026-10-09; the design's fallback, an account each, was not needed | Auto-creation gives anyone Authentik admits an account of their own; `email_verified` off links the shared account to an address no one vouched for; 5.8.1 or older takes a posted password; keying on `sub` splits the couple into two accounts |
| **No linkding account has a usable password**: no superuser from `.env`, `LD_DISABLE_LOGIN_FORM=True`, `LD_ENABLE_AUTH_PROXY=False` | `LD_DISABLE_LOGIN_FORM` only hides the form (`bookmarks/views/auth.py` at 1.47.0): a direct `POST /login/` with a self-chosen CSRF cookie signed a password superuser in (run against 1.47.0's image while this was designed). Accounts linkding makes through OpenID have unusable passwords, so the control is that no account has one: `validate.sh` refuses `LD_SUPERUSER_NAME` and `LD_SUPERUSER_PASSWORD`, and `smoke.sh` counts accounts with a usable password, as uWSGI's own account, and fails any. linkding finds an existing account by e-mail address alone, which no setting changes, so the binding to `personal` is what keeps out a household account that typed a partner's address | A superuser from `.env`, or one made with `createsuperuser`, signs in by a posted form round Authentik and its second factor |
| **Monica 4.1.2, unmaintained, with an exit plan** | The couple asked for a relationships app: birthdays and reminders, gifts, debts, "stay in touch", one account two people share. Monica 4.1.2 does all of it, and its couple model was run: an invitation joins the second partner to the first's account (run with MariaDB 12.3.2 while this was designed). It is also abandoned: 4.x's last commit is 2024-05-04; the 5.0 rewrite never left beta, and its beta lets a social login create users with sign-up off; on 2026-08-05 its maintainers announced a rebuild from scratch, due before the end of 2026, refusing changes meanwhile; awesome-selfhosted delisted it on 2026-08-30. It runs Laravel 9.52.16, out of security support, and PHP 8.2, out of it on 2026-12-31. Taken because it sits behind forward auth bound to the couple, under the `people` profile, with its known holes closed here: `APP_FORCE_URL=true` for CVE-2026-26747's poisoned reset links, `register_argc_argv = Off` for CVE-2024-52301, no PHP and no `.htaccess` under its uploads, `CHECK_VERSION=false` for its daily ping of the instance's contact count, and sign-up closed after the first account. The exit: its data leaves as vCard and as an SQL export of the account, and Bonds and Meerkat CRM each import from a Monica instance's API; re-evaluate when the rebuild ships, and no later than PHP 8.2's end. `check-tags.sh` holds it at 4: Hub's `5.0-apache` is the abandoned beta. Decided on 2026-10-09 | Moving to `5.0` installs the beta with the sign-up bypass; `APP_FORCE_URL` off lets a request's Host write the reset link; dropping `zz-hardening.ini` reopens CVE-2024-52301, the image loading no php.ini of its own |
| **Monica runs as its image's www-data, 33:33**, read-only, and its scheduler is `php artisan schedule:work` | Its entrypoint chowns `storage` to www-data under `set -e`, which fails as any other account, so `PUID` cannot be used; as 33 it needs no capability, and Apache binds 80 because Docker opens every port to an unprivileged process in a container. Read-only with four tmpfs mounts, and `CONFIG_ROOT/monica/app/public` bound read-only where the image's `storage:link` symlink would point. Upstream's `cron.sh` runs busybox crond, which as 33 cannot set its groups and never runs a job, so no reminder would go (observed: Monica's `crons` table stayed empty). The scheduler skips the entrypoint, so it starts only once the web container is healthy, and its healthcheck reads that the hourly `send:reminders` ran within 65 minutes | Giving Monica `PUID` stops it at its first start; crond as 33 sends no reminder and reports nothing |
| **The household ledger: two private budgets, an IOU account in each, three rules and a mirror**, over one pooled budget, the same budgets without code, Spliit beside Actual, SplitPro, or Actual feeding IHateMoney | Each partner keeps their spending private and their budget their own, and neither types the other's purchases: rule S splits a purchase in a `Shared` category by `HOUSEHOLD_SPLIT`, its far leg a transfer into `IOU <partner>`, rule G sends a `#theirs` purchase whole, rule T turns a bank transfer between the partners into a settlement, and the job copies each partner's shares into the other's IOU account, negated, then checks the two accounts sum to zero. A pooled budget gives up the privacy; no code means typing every share twice; Spliit and SplitPro mean entering each shared purchase a second time in another app, and SplitPro's bank import is Plaid, which has no Australian bank; IHateMoney is in maintenance mode, behind a shared password. No existing project mirrors Actual to Actual (GitHub searched on 2026-10-09). docs/06-household.md, section 10, keeps the table so the owner can choose differently, and each alternative can replace the mirror later without losing anything. Decided on 2026-10-09 | A pooled budget shows each partner the other's personal spending; dropping the mirror without a habit to replace it leaves each IOU account one-sided |
| **The mirror's own guards**: it writes only rows whose import ID starts `mirror:`, in the IOU account, on or after `HOUSEHOLD_SINCE`, through the awaited `transactions-batch-update`; copies are found again by the share's leg ID alone, and filed in the receiving budget's `Shared` category of the share's category name before any other of that name; a settlement one side holds and the other has not matched is pending for 14 days, matched at the opposite amount within 7, judged until 21 days old and read from 28 days back; rule T also tests the account; converge recognises its rules by what they do, and names a rule that makes whole transactions transfers with the IOU account without being T as the model has it, making no second T beside it | The batch the UI uses is awaited, where the API's `updateTransaction` on a split's lines loses the transfer (actualbudget/actual#9104), and it runs no rules on a copy and never merges one into a hand-typed row, as `importTransactions` would. Encrypting a budget or resetting its sync changes its sync ID, which would otherwise duplicate every copy: run, a re-key reported 0 added and every copy changed. Actual 26.9.0 keeps a category's name unique only within its group, and a share comes from the payer's `Shared` group, so its copy belongs in the receiver's. The design asked for a strict zero; each partner imports their own statement at their own pace, so a strict check would fail every fifteen minutes between the two imports, and any difference no settlement explains still fails at once. The two banks may date one transfer up to a week apart, so settlements are read a week further back than any is judged: read from the first day judged alone, a transfer dated two days apart lost its older side first and failed as unmatched with both accounts at 0. One never matched and older than 21 days is left to the balances, where it still fails as a difference. T's account test keeps a row in the IOU account from becoming a transfer to itself. Actual's rules carry no name, so S, G and T are known by their conditions and actions, and converge refuses to create S or G beside another rule that splits into a transfer (docs/06-household.md, pitfall P1). A T changed past recognising, a condition deleted or its stage moved, is not taken for T, since a household's own second settlement rule looks the same and would be rewritten; it is named instead, as a note beside T and as a failure with none, where a T made beside it would leave the changed one, its text condition gone perhaps, making every transaction on those accounts a settlement. Ten mutations of these guards each made the harness fail, and the three cases added after review each failed on the code before them (section 8) | Writing through `updateTransaction` corrupts splits; keying copies by sync ID duplicates every one at the next encryption; a flat map of names files a copy in whichever group sorts last; a strict zero alerts between every two imports; a read window no wider than the judged one fails a settlement the two banks dated apart; matching rules by ID loses them at the next restore of either budget; a second T beside a changed one hides it |
| The household job **runs with `--no-deps`, as `PUID`, on `personal_apps` alone, once Actual is healthy** | Without `--no-deps`, Compose starts Actual for a run, or recreates it whenever `.env` changed since the last `make up`: a timer would then restart the budget server every fifteen minutes. `household.sh` checks instead that `personal-actual` is running and healthy, reading its state before its health, since a stopped container keeps the last health it had, and fails naming the state. A session token is checked against Actual's own database alone, so the job needs neither Traefik nor Authentik, nor any way out of the VM | A run that starts or recreates Actual takes the budgets down under whoever is using them |
| **No end-to-end encryption on the two budgets by default** | The job downloads both budgets whole to copy shares between them, so with encryption on it needs each budget's password in `.env`, on this VM, which is most of what the encryption protects against here. Actual's owner, an administrator, can open every budget on the server either way. The disk, the encrypted archives and the binding to `personal` do that work instead; `HOUSEHOLD_A_E2E_PASSWORD` and `HOUSEHOLD_B_E2E_PASSWORD` are there for an owner who accepts the trade (docs/06-household.md, section 3). Turning encryption on was run: the job found the budget by name and moved its copies over | Encryption with the passwords in `.env` adds a key to steal beside the data it opens, and without them the mirror stops |
| **The household job's API is the server's exact version**: `@actual-app/api` pinned in `package.json` and `package-lock.json`, the image tagged `personal-household:<server version>`, built here from Node 22 on Alpine | The API runs Actual's budget engine itself, and one release apart it can refuse the server's migrations or its sync messages. The lock file pins every package beneath it with its integrity hash, and `npm ci` installs exactly that. `better-sqlite3` installs a prebuilt binary for musl, so the image carries no compiler. Node is held at 22 in `check-tags.sh`: the API's next release asks for 22, and the job is tested on it. `setup.sh`'s stack step builds the image every run, since the tag names the server, not the job's code: a cached build that nothing changed takes seconds | A server pin moved alone leaves the job one release apart; an image built only when missing runs code older than the checkout |
| **Each service's account, declared**: Actual, Ghostfolio, its Postgres, its Valkey, Monica's MariaDB and the household job as `PUID:PGID`, with no capability and a read-only root; Wallos as root at start, renumbering www-data to `PUID:PGID`, with six capabilities; linkding as root at start, its servers as 33, with five; Monica and its scheduler as 33:33 from the start | The design asked that every image that allows it run as the stack's account, and the rest be named. Actual's image never switches account and writes only `/data`; Ghostfolio's runs as `node` and writes only `/tmp`; Postgres and MariaDB take `user:`, with their socket directories on tmpfs. Wallos's `startup.sh` must run as root: it renumbers www-data to `PUID` and `PGID`, chowns the web root and starts nginx, php-fpm and cron, so its files are `PUID`'s; CHOWN, DAC_OVERRIDE, FOWNER, KILL, SETGID and SETUID are what that leaves it needing (`startup.sh` at 5.8.2). linkding's bootstrap chowns its data to www-data at every start and reads no `PUID` (`bootstrap.sh` at 1.47.0), so its tree is 33's, with CHOWN, DAC_OVERRIDE, KILL, SETGID and SETUID. Monica's row above says why 33. Observed in each running container's `/proc`: 2000 with no effective capability for the first five, 33 with none for Monica, Wallos's nginx master root and its php-fpm workers 2000, linkding's supervisord root and uWSGI and its worker 33 (section 8). `validate.sh` holds each `user:` and `cap_add` to these tables | A `PUID` given to Monica or linkding locks the container out of its own state; another capability is reach a compromised container has past itself |
| **A restore puts every file's owner and mode back as recorded**, never `chown -R` | Three accounts write `CONFIG_ROOT`: `PUID`, and 33 for linkding and Monica. A blanket chown to `PUID`, as selfhost-media's restore does, locks both out of their own state. `config.tar` is made and unpacked with numeric owners, and `OWNERS` records each SQLite snapshot's owner and mode, which the restore places by descriptor, never through a link, and refusing anything already there. Tested: owners and modes of all 33 entries identical to the tree before the backup (section 8). `host-prep.sh` then puts each declared tree's top back | Monica cannot write its storage, and linkding's uWSGI cannot read its database, after any restore |
| **Backups on the VM's own disk, an age recipient required, and the copy off the VM the owner's to switch on** | The VM has no second disk. Archives in `BACKUP_DEST`, beside `CONFIG_ROOT`, undo a mistake made in an app and give the drill something to prove; they die with that disk, which the copy off the VM survives. Each archive holds the household's finances, and `.env` holds the single sign-on secrets and the keys that open Monica's and Ghostfolio's data, so `BACKUP_AGE_RECIPIENT` is required: `validate.sh` fails it empty or with a bad checksum, and `backup.sh` fails a night it cannot encrypt `.env` - no recipient, no `age`, or a recipient `age` refuses - after writing the archive with the variable names alone. `BACKUP_OFFBOX_REMOTE` empty is the owner's decision, not a default: `validate.sh` notes it on every run, `host-prep.sh` notes that the archives share `CONFIG_ROOT`'s disk, and `smoke.sh` notes it daily without failing. Proxmox's own backups are left out: the only storage that could hold them, `local`, is on the SSD they would protect (docs/01-proxmox.md, section 3). Decided on 2026-10-09 | An optional recipient leaves the finances and the sign-in secrets in the clear in every archive; a silent empty remote reads as a backup policy that survives the disk |
| **The copy off the VM is a unit of its own, encrypted whole, sent with `copyto` by a key the push proves cannot delete**, ported from the gateway's `backup-push.sh` | Its own unit, `personal-backup-push.service` an hour and a half after the backup, so a failed upload never reads as a failed backup, never runs inside `backup.sh`'s cleanup and never stops the prune. The archive is encrypted whole to `BACKUP_AGE_RECIPIENT`, whose private half is not on the VM, so a compromised VM cannot read back what it sent. `copyto`, never `sync`, so the push deletes nothing; and since root on a compromised VM reads the same `rclone.conf`, every run writes a probe of a new name beside the archives and tries to delete it for good, failing the unit if it can. A named remote only: an inline connection string carries the key into rclone's command line and the journal, and `validate.sh` and the push refuse one. It waits up to an hour for a running backup, holding the backup's lock only to see it free. The `.pushed` mark beside each archive says what went where, and the backup's prune removes it with its archive (section 8) | A push inside `backup.sh` turns a network blip into a discarded backup; `sync` lets a wrong VM erase the copies; a key that can delete leaves them to whoever takes root here |
| **MariaDB's dump is read inside its container, its password from `MYSQL_PWD`; the drill loads it into a throwaway server of the stack's pin** | `mariadb-dump --single-transaction --routines --events --triggers` reads every table as InnoDB had them at its start and locks nothing against Monica. The password comes from the container's own environment into `MYSQL_PWD`, never onto a command line any local account can read; MariaDB 12.3.2's `mariadb` and `mariadb-dump` both honour it. A dump cut short at a statement's end loads cleanly, so its last line, `-- Dump completed`, is required. SQL is read to its end only by a server, so the drill loads each dump into one made for the purpose - no network, read-only, as 999, every capability dropped - and fails a table the dump makes that did not come back, or one it fills that came back empty. A dump keeps the mode its writer's umask gave it, root's alone from a `sudo make backup` under 027 or 077, so the drill makes it readable first, inside its scratch directory, which is root's alone: run with MariaDB 12.3.2, a dump at 0640 failed as not loading before, and one at 0640 or 0600 loaded after (section 8). The drill takes the Postgres and MariaDB images from the stacks' `image:` lines and fails unless each is pinned exactly once, so the drill cannot fall apart from the stack | A dump with `-p` on its command line shows the password in the host's process list; a drill pinned apart from the stack fails every week from the day the stack moves a major |
| **An unfinished restore is recorded, and the backup refuses while it stands** | Ported from the gateway. A restore that fails after moving `CONFIG_ROOT` aside leaves half a restore in its place, and the next night's archive of it would become the newest and, night by night, prune the good ones. `restore.sh` writes `/var/lib/selfhost-personal/restore-unfinished` just before the move and removes it once the stack is back; a second attempt keeps the first's line, whose tree holds the stack as it was before either. It also refuses at once, changing nothing, while a one-off run of the household job holds a mount of the tree, and stops `personal-household.timer` for the length of the restore, keyed on its being enabled so a retry starts it again. Every way out before the tree is moved - that refusal, a `docker compose down` that failed, a container still running after it - and the restore's end start the timer again, since the tree it reads is then whole; only half a restore leaves it stopped. A container still running also says that the rest of the stack was stopped, and that `make up` starts it | Without the marker, a failed restore becomes the newest archive and pushes the good ones out; without the timer stopped, the mirror writes a budget the moment Actual returns, before the restore has finished |
| **MariaDB's root password is generated**, `MONICA_DB_ROOT_PASSWORD`, read only at the database's first start, with root bound to `localhost` | `MARIADB_RANDOM_ROOT_PASSWORD` prints `GENERATED ROOT PASSWORD: ...` to the container's log, where anything that reads `docker logs` finds it (observed). Generated once by `setup.sh` and never over a database that exists; Monica never signs in as root | A random root password in the log is one more secret in a weaker place than `.env` |
| **Secrets generated once, never over a database bound to them**: `setup.sh`'s `env` step | `GHOSTFOLIO_DB_PASSWORD` and `GHOSTFOLIO_ACCESS_TOKEN_SALT` are bound to `CONFIG_ROOT/ghostfolio-db`, and `MONICA_APP_KEY`, `MONICA_DB_PASSWORD` and `MONICA_DB_ROOT_PASSWORD` to `CONFIG_ROOT/monica-db`: each database took the value when it was made, or encrypted second factors with it, and a new one would not open it. The step asks as root whether each directory holds anything, and refuses to generate a bound secret over one that does, naming where the old value is: every archive's `env.age`. Ghostfolio's database password is hex, as it sits unescaped in `DATABASE_URL`. Monica's are required even with `people` off, as Compose reads every stack file | Generating over a database leaves it unopenable, and Monica's second factors unreadable |
| **Valkey's password through the environment**, not its command line | Given as `--requirepass` on the command Compose writes, it sat in the container's PID 1's command line, tini's, which any account on the host reads in its process list, and Valkey hides only its own arguments once it starts (observed). A shell given the value in its environment passes it to `valkey-server`. `REDISCLI_AUTH` lets the healthcheck authenticate with nothing on its command line either. No persistence: it holds nothing that outlives a restart | Putting the password back in `command:` publishes it to every local account |
| **The household mirror's alerts wait for a second failure**, then remind hourly | It runs every fifteen minutes, and one failure is most often Actual being recreated under it by `make update`. `alert.sh` holds the first failure of `personal-household.service`, reports the second in a row and then at most one reminder an hour; a success clears the count through the unit's `ExecStartPost=`. Every other unit runs daily or weekly and reports every failure | Every-failure alerts send nearly a hundred a day while the two IOU accounts disagree |
| **Timers away from the other VMs'**: backup at 02:00, the copy off the VM at 03:30, the drill on Sundays at 04:10, smoke at 05:00, each with up to twenty minutes' random delay | The VMs share the Proxmox host's SSD. selfhost-apps' backup runs at about 02:40 and selfhost-media's at about 03:15, each with its own twenty minutes' delay, so this one, starting by 02:20, is clear of both; at 02:30 it overlapped the apps' window. The push waits for a running backup in any case, so its hour and a half is room, not a guard | Two nightly backups at once read the same disk twice over |
| **`check-tags.sh` holds within a release line**: Postgres at 18, MariaDB at 12.3, Node at 22, Monica at 4 | A hold keeps a pin within its line rather than at its tag, so a Postgres 18.x patch is still reported, where selfhost-media's hold masked it. Postgres's major is a `pg_upgrade` once there is data; MariaDB 12.3 is the long-term line and 13 a rolling one; the household job is tested on Node 22; Monica's 5.0 is the abandoned beta. The household lockstep is checked there as well | Holding whole images hides security patches within the line; no hold on Monica offers the abandoned beta as an update |
| **Monica's health path is `/login`**, and Wallos's `/health.php` | Monica has no health endpoint, and its `/` redirects to registration at `APP_URL` until its first account exists; the gateway ran Traefik v3.7.14 with a health check that followed such a redirect, and it took the server out of its route, which would leave the couple no way to make that account. `/login` is a plain form before and after. `/health.php` is Wallos's own image's healthcheck. The container port is written in each healthcheck URL, 80 for both, so the gateway's parity reads the path | `/` as Monica's health path makes its first account unreachable through the gateway |
| **Mealie, Vaultwarden, Paperless-ngx, Radicale and Spliit considered and left out** | Vaultwarden: every Bitwarden client, extension and app calls its API directly and cannot pass forward auth, so it would need a route without Authentik and its own login facing every LAN device, the most exposed app on the VM; somewhere of its own if wanted. Paperless-ngx: Redis, Postgres and OCR at some 0.6 to 1 GB of memory on a 4 GiB VM, and its mobile apps refused by forward auth. Mealie: its audience is the household, not the couple, so it belongs behind `chain-household`, and at v3.28.0 its seeded administrator keeps a password sign-in that `ALLOW_PASSWORD_LOGIN=false` does not close. Radicale: DAV clients cannot pass forward auth, so it needs a route without Authentik, and it has no OpenID; Monica already serves its contacts over CardDAV and CalDAV, behind forward auth (section 7). Spliit: no accounts at all, so forward auth would be its only gate, and every shared purchase entered twice, beside Actual; it remains the ledger's alternative for a partner who will not use Actual (docs/06-household.md, section 10). Considered on 2026-10-09, each at its release of that day | Adding one without its own route decision either breaks its clients behind forward auth or opens a login page to the whole LAN |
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
   accept but conntrack's and the `LAN_IF` rules (section 5). Run with the
   rendered template in network namespaces standing in for the LAN and the
   containers, Docker's DNAT of Ghostfolio's port written by hand: the Pi
   opened it, and a LAN stranger, Monica's address and linkding's did not;
   without the drop, Monica's did. `firewall.sh` itself, in a scratch
   namespace, passed the template through its keep-check and refused the
   drop removed or narrowed (section 8). Not run on the VM.
   selfhost-media's template still has the hole, and is not this
   repository's to change.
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
3. **Nothing here was run against Authentik itself.** Actual bootstrapped
   OpenID at its first start, and every client fetched its discovery
   document, against a stand-in serving Authentik's paths over TLS under a
   test CA; Wallos's whole sign-in ran against a stand-in token and user-info
   server over plain HTTP; Ghostfolio and linkding were run as far as their
   redirects to `/application/o/authorize/`. Not run: a code exchange with
   Authentik 2026.8.3 through Traefik under the gateway's wildcard
   certificate, Wallos's guard against server-side requests letting
   `auth.${DOMAIN}` through (read in `ssrf_helper.php`), and the gateway's
   blueprint applied to a live Authentik (the gateway's AGENTS.md section 7,
   item 35).
4. **The household job's own sign-in was not run.** The harness signed in by
   password and used that session's token, the code path the job takes; the
   bot's sign-in through Authentik, its token read from `account.sqlite` for
   an OpenID account, and its access granted through User Access Management
   were not. The token query in docs/06-household.md, section 3, was run
   against a real `account.sqlite` for the password account. The menus that
   doc names in Actual's interface were read in the 26.9.0 web bundle, not
   clicked.
5. **The household job's own Dockerfile was not built here.** Build
   containers had no route to GitHub, where `better-sqlite3`'s prebuilt
   binary is; a copy differing only by a proxy CA and proxy arguments was
   built and run. On the VM the build leaves through `docker0`, which table
   inet personal accepts, and through Proxmox's grant of the internet;
   reasoned from the template and moby's source, not run on a VM.
6. **The test kernel had no IPv6.** Wallos's nginx binds `[::]:80` alone,
   so every run of Wallos here used a test-only nginx.conf listening on
   IPv4. On a kernel booted with `ipv6.disable=1` Wallos runs, serves
   nothing and reads unhealthy; `setup.sh`'s preflight refuses such a
   kernel.
7. **No systemd, `ip` or `ping` in the test environment.** The timers never
   fired; the units were checked with `systemd-analyze verify`, and
   `alert.sh` ran with `systemctl` and `journalctl` answering nothing.
   `smoke.sh`'s fixed-address, IPv6, timer and household checks ran against
   stubs, and its `firewall.sh --check` and `pgrep` for their failures
   alone. The checks added after review - an unfinished restore, the
   household model, a backend that publishes a port - ran as their code cut
   from the file, against stubs, not in a run of `smoke.sh`.
8. **The host was changed only in copies.** `host-prep.sh`'s write of
   `daemon.json` and Docker's restart, and `firewall.sh`'s writes to
   `/etc`, went to a private copy of `/etc`; the real daemon was never
   restarted, and `nftables.service` never involved. Proxmox's firewall
   was emulated in the smoke harness by one drop.
9. **The firewall's LAN side was loaded, not exercised.** The forward
   chain's `LAN_IF` rules, the Pi's accept and the LAN's drop, and the
   undeclared-bridge drops were parsed by nft and loaded in a scratch
   namespace; the harnesses loaded the template scoped to their own bridges
   so as not to touch other stacks on the shared host. The check from a LAN
   client in docs/04-security.md is their proof on the VM. Since, the Pi's
   accept and the LAN's drop ran in item 1's namespaces, with the rendered
   template: the Pi opened a published port, and another LAN address did
   not. The undeclared-bridge drops are still loaded alone.
10. **Monica's mail ran against a stand-in.** Its two addresses resolved a
    name and opened port 587 on a stand-in server through their exception;
    no TLS handshake was made, and no real mail server reached, the test
    network refusing outbound 587. Laravel 9.52's mailer encrypts by the
    port whatever `MONICA_MAIL_ENCRYPTION` says (read in
    `MailManager::createSmtpTransport`).
11. **The copy off the VM ran against rclone's local backend.** The delete
    probe was proven with wrappers that could and could not delete; B2's
    and S3's behaviour, `--b2-hard-delete` and `--s3-no-check-bucket`
    among it, is the gateway's, ported and read here.
12. **Proxmox's firewall was walked, not loaded.** `validate.sh` walks the
    file over 2,081 flows with the example values, and `proxmox_firewall`
    prints byte for byte what selfhost-media's does, whose output
    pve-firewall 6.0.6 parsed and compiled (its AGENTS.md section 8). No
    Proxmox host was in reach.
13. **`validate.sh` ran as root alone.** Its `nft -c` through an
    unprivileged user namespace or `sudo -n`, as the operator on the VM runs
    it, is selfhost-media's code, not run here; its comparison with Docker's
    live networks was proven on scratch networks with renamed rows. Without
    `nft`, it notes that the firewall was not read as nft reads it, and
    then neither ties the exception to the Pi's 443 to its clients, nor
    checks each exception for a source address, nor the forward chain for
    its drop of a container's DNAT'd connection; `firewall.sh` still refuses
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
15. **Session tokens in URLs stay in the gateway's local access log.**
    Actual's sign-in ends at `/openid-cb?token=<session token>`, and with
    `ACTUAL_TOKEN_EXPIRATION=never` that token never expires; Ghostfolio's
    at `/<language>/auth/<token>`, valid 180 days. The gateway's Vector
    blanks both in its off-box copy; its local log and that log's archive
    keep them (the gateway's AGENTS.md section 7, item 34). An expiry on
    Actual's sessions would end the household job's as well.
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
19. **Ghostfolio's token sign-in still answers.** `ENABLE_FEATURE_AUTH_TOKEN`
    hides it, and `POST /api/v1/auth/anonymous` takes a security token from
    any account that has one (read at 3.72.0). Accounts made through
    Authentik have none until one is made in their settings, which
    docs/02-install.md says never to do; nothing checks that none was.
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
    check, as unverified, when the same wait runs out.
22. **Some ledger cases were read, not run**: a split with a third line
    added by hand, two IOU legs in one purchase, an IOU account closed or
    taken off budget, and two budgets of one name.
23. **MariaDB's upgrade across a pin was not run.** `MARIADB_AUTO_UPGRADE`
    upgrades the system tables at the first start of a newer image, from a
    server started without grants (read in its entrypoint).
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
27. **The remedy for an Actual that did not bootstrap was not run.**
    docs/02-install.md, section 4, removes its account database for a fresh
    first start, which was run; the removal itself, and the export and
    import of budgets made meanwhile, were not.
28. **The rebuild after a lost disk was not run end to end.**
    docs/01-proxmox.md, section 4, orders steps that were each run on their
    own: setup's steps one by one, a restore over a fresh tree, the push's
    fetch and decryption.
29. **Administrators outside `personal` are refused the couple's apps by
    design**, and the gateway's Homepage tile for Actual links to a route
    that refuses them; its status dot still works.
30. **Five pins were behind on the day they were set.** `make check-tags`
    on 2026-10-09 reported actual-server 26.10.0 (with the lockstep),
    Wallos 5.8.3, Ghostfolio 3.81.0, MariaDB 12.3.3 and Valkey 9.2 in
    another tag shape. None was moved that day: each is the owner's to read
    and decide. ~~Whether this VM's timers clash with selfhost-apps' on the
    same disk was not checked either.~~ **Closed** - they did: the backup's
    window, 02:30 to 02:50, overlapped selfhost-apps', 02:40 to 03:00. It
    now starts at 02:00, by 02:20 (section 5).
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

---

## 8. What was run, and what it showed

Everything below ran on 2026-10-09 on a shared test host: Docker 29.8.2
with Compose 5.6.0, on a Linux 6.18 kernel without IPv6, with no systemd,
no iproute2 and no Proxmox, and with other agents' stacks running beside
it. GHCR's blob host was out of reach, and Docker Hub's images came through
`mirror.gcr.io` under Docker Hub's digests. So that nothing here touched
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
- Read, not run: the bot's sign-in and access grants in Actual; Actual's
  interface menus named in docs/06-household.md, and its category learning,
  pitfall P11 there, whose threshold is from the 26.9.0 source; Wallos's
  SSRF allowlist; Ghostfolio's token endpoint ignoring its flag (at
  3.72.0); MariaDB's automatic upgrade; Monica's tolerance of dropped
  gravatar lookups; Laravel's mail encryption by port; the B2 and S3
  behaviour of the push; `HOUSEHOLD_TOKEN`'s UUID shape, from `account-db`
  at 26.9.0; and how BuildKit's `RUN` steps reach the network, from moby
  docker-v29.0.0, with one test build printing its address.
