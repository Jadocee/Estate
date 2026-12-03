# AGENTS.md

Briefing for any LLM or engineer picking this project up. Read this before
changing anything. It records not just what exists, but **why**, so that
decisions already argued through are not silently reverted by a later agent
optimising for a different objective.

---

## 1. The goal

A Raspberry Pi 4 acting as the single security boundary for a home network:
all ingress, all egress, DNS, identity, intrusion prevention and VPN. A
separate Proxmox host runs application workloads in VMs. The Pi routes to them
and authenticates on their behalf. A VLAN DMZ keeps its hosts away from the
LAN. Nothing is published to the internet but WireGuard: every service answers
the LAN and WireGuard peers only, under a private zone with no public records,
and a peer reaches it through Traefik alone, never anything at home directly.

The design objective is **default-deny at every layer**, with each exception
written down and justified. A change that widens exposure is acceptable. A
change that widens exposure *silently* is not.

### Definition of done

- [x] Traefik ingress with wildcard TLS via DNS-01
- [x] AdGuard + Unbound recursive DNS with split horizon
- [x] Authentik SSO with forward auth across hosts, and a second factor on
      every login
- [x] Authentik declared, not clicked: every route's provider, the
      administrators' group, the couple's group, Jellyfin's, Homarr's and the
      personal VM's five clients, Nametag's while its secret is set, and
      invitation-only sign-up
- [x] Nothing public but WireGuard: every router refuses the internet by
      itself, and the private zone publishes no records
- [x] CrowdSec IPS + AppSec, the hub's virtual patches with no CRS, as a ban
      source for callers outside the trusted ranges
- [x] WireGuard remote access to the routes through Traefik, AdGuard and the
      internet, and nothing at home directly. Administration from away only
      on an administrator's own peer, through `chain-admin`
- [x] Squid forward proxy
- [x] Podman's API socket never exposed directly
- [x] VLAN DMZ with enforced inter-segment policy
- [x] Media stack with commercial-VPN-only egress
- [x] The apps VM's browser utilities for the household, and the personal
      VM's apps for the couple alone, each VM a directory of its own in this
      one repository, whose ports, monitors, shared values and sign-ins
      `make validate` compares with this one's
- [x] Dozzle log aggregation, the media VM's through Dozzle's agent there
- [x] Uptime Kuma, declared rather than clicked: every route watched at its
      backend, the certificate, DNS, and every scheduled job by the success it
      reports
- [x] An admin dashboard at `admin.${DOMAIN}`: every admin tool's link and live
      status, Uptime Kuma's tally, a Security group summarising CrowdSec, an
      Updates group naming the pins with a release three days old and, with
      the Renovate VM set, Renovate's last run and open pull requests, every
      container's state, and the Pi's own figures, holding no credential
- [x] The router hardened and checked: nothing on the Pi can administer it or
      open a port through it, and `make smoke` proves it daily
- [x] Firewall bouncer on the host (nftables), enforcing Ip-scoped decisions in
      the kernel
- [x] Restore path, with an automated non-destructive drill on a weekly timer
- [x] Durable log archive with retention, and an optional off-box sink
- [x] Postgres, CrowdSec's and wg-easy's databases backed up consistently, and
      an optional encrypted off-box copy of the whole backup
- [x] A standby resolver, optional: a Pi Zero 2 W running
      `standby/` takes the one advertised DNS address,
      `${DNS_VIP}`, whenever this Pi's AdGuard, Unbound or clock fail. It is
      mirrored from here and verified, and it reports its own takeovers
      (docs/07-standby.md). Off while `DNS_VIP` and `STANDBY_LAN_IP` are empty

Remaining work is in §7. None of it is a hole in what is built. It is the
next layer. `PLAN.md` orders it, with the media VM's, into items an agent
can pick up. Where the two disagree, this file wins.

---

## 2. Architecture

```
Internet
   │  router forwards ONLY 51820/udp, WireGuard
   ▼
Raspberry Pi 4 ── eth0    192.168.0.2   LAN
                │          192.168.0.53  DNS_VIP, while keepalived holds it here
                ├─ eth0.20 10.20.0.1    DMZ (VLAN 20)
                └─ wg0     10.8.0.1     VPN
   │
   ├── nftables ─ table inet gateway    default-drop input and forward
   │            └ table crowdsec        firewall bouncer, hooked ahead of it
   ├── keepalived (host) ◄── VRRP, unicast ──► standby, Pi Zero 2 W, 192.168.0.3
   │                                           AdGuard + Unbound only, takes
   │                                           DNS_VIP when this Pi cannot hold it
   │
   ├── Traefik ──► local containers (gw_edge)
   │           ──► Proxmox VMs (file provider)
   │           ──► DMZ hosts (file provider)
   ├── AdGuard ──► Unbound (172.28.1.53) ──► root servers
   │         └── standby sync, every 15 min, HTTPS ──► the standby's AdGuard
   ├── Authentik (forward auth for Traefik)
   ├── CrowdSec (agent + LAPI + AppSec, LAPI also on 127.0.0.1:808)
   ├── Squid (egress proxy)
   ├── Dozzle (live logs, Traefik and Uptime ◄── dozzle-socket-proxy
   │   Kuma alone reach it, on gw_logs)            (no network, reads alone)
   │   └── gw_dozzle ──► its agents (7007) and remote hosts (2375) on the VMs
   ├── Vector (durable log archive, optional remote sink)
   ├── Uptime Kuma (declared monitors, alerts through ALERT_URL)
   ├── Homepage (admin dashboard, no credential) ◄── dashboard-socket-proxy
   │                                                  (no network, container
   │                                                  list and stats alone)
   ├── Cloudflare DDNS updater (optional, keeps WG_HOST's A record)
   ├── gateway-heartbeat.timer (host) ──► HEARTBEAT_URL, off-site, every 5 min
   ├── gateway-crowdsec-summary.timer (host) ──► gw_dashboard_security, which
   │                                             Homepage serves to itself, and
   │                                             the agent's own bans to ALERT_URL
   ├── gateway-crowdsec-hub.timer (host) ──► CrowdSec's hub items, Central API,
   │                                         console options and allowlist,
   │                                         each morning (crowdsec-setup.sh)
   ├── gateway-updates-summary.timer (host) ──► gw_dashboard_updates, likewise,
   │                                            from each checkout's check-tags,
   │                                            and the Renovate VM's status.sh
   │                                            over SSH, when it is set
   └── wg-easy (host netns)
```

| Network | Purpose | Internal |
|---|---|---|
| `gw_edge` | Traefik ↔ routed services | no |
| `gw_dns` | AdGuard ↔ Unbound (fixed at 172.28.1.53), and the standby sync's run container | no |
| `gw_identity` | Authentik ↔ Postgres | yes |
| `gw_socket` | Traefik/Vector ↔ socket proxy | yes |
| `gw_security` | Traefik ↔ CrowdSec LAPI + AppSec | no |
| `gw_ddns` | the DDNS updater alone, to public HTTPS and DNS and nothing else | no |
| `gw_logs` | Traefik and Uptime Kuma ↔ Dozzle, and nothing else | yes |
| `gw_dozzle` | Dozzle alone, to its agents and remote hosts on the VMs, on 7007 and 2375, and nothing else | no |

**The Pi is not the LAN's default gateway.** LAN clients route to the router.
The Pi masquerades only the DMZ, VPN peers and its own containers. It therefore
sees DMZ traffic, VPN traffic, and anything explicitly addressed to it: ingress
on 80/443, DNS on 53, Squid on 3128. Anything premised on the Pi observing
ordinary LAN egress (a transparent proxy, traffic shaping, per-client
accounting) does not work without making the Pi the router, which puts every
LAN↔WAN packet through one 1 GbE interface twice. The router's own required
configuration is in docs/05-router.md. Three of this design's properties depend
on settings that exist only there.

Four things live outside the containers because they cannot live inside them:
the nftables policy, the CrowdSec firewall bouncer, the scheduled jobs, such as
the log rotation that has to signal Traefik with `USR1` (which the socket proxy
refuses by design, `POST=0`), and keepalived, when failover is on. keepalived
has to add `${DNS_VIP}` to the host's own interface, and it has to keep
advertising while systemd stops and restarts the very containers it is judging.
Each is installed by a script in `scripts/`, never by hand.

**Each VM is a directory of its own.** The Proxmox host runs three that this Pi
fronts. The media VM, `${VM_MEDIA_HOST}`, runs media/. The apps VM,
`${VM_APPS_HOST}`, runs apps/, the household's browser utilities. The personal
VM, `${VM_PERSONAL_HOST}`, runs personal/, the couple's budget, investments,
subscriptions, bookmarks and contacts. Each has an install order, a validator,
backups and pins of its own, so this tree holds only what the Pi does for it:
one routes file under `config/templates/traefik/dynamic/` (`media.yaml.tmpl`,
`apps.yaml.tmpl`, `personal.yaml.tmpl`), its forward-auth providers and any
OpenID clients in `access.yaml`, its monitors, a dashboard tile under Servers
and another under Updates, and the firewall rules and refusals that name its
address. The two halves meet in names: the router, the monitor and the sibling's
service share one, the VM's address and `PI_LAN_IP`, `ADMIN_SUBNET` and
`DOMAIN` are spelled alike in both `.env` files, and its `COMPOSE_PROFILES`
comes back here as `MEDIA_PROFILES`, `APPS_PROFILES` or `PERSONAL_PROFILES`.
`make validate` compares each with its directory beside this one (invariant 16).
**The Proxmox host and each of its guests are optional**, the DMZ's two hosts
included: while an address is empty in `.env`, as `.env.example` ships it, this
tree leaves out every route, monitor, tile and firewall entry that names it, and
compares nothing with its directory, so the Pi can be installed first and each
guest added later by its address and `make reload` (docs/08-proxmox.md §13).
Each was a repository of its own until 2026-11-06 (the standby's from
2026-09-26, the media VM's from 2026-10-03, the personal and apps VMs' from
2026-10-09), when one repository was chosen for the estate (§5).

**DNS can have a standby.** It is optional, and off while `DNS_VIP` and
`STANDBY_LAN_IP` are empty: DHCP then advertises `${PI_LAN_IP}`, and nothing
covers DNS while this Pi's AdGuard is down. With it on, DHCP advertises one
resolver, `${DNS_VIP}`. keepalived holds it here while AdGuard, Unbound and the
clock pass their probes, and a Pi Zero 2 W at `${STANDBY_LAN_IP}` takes it when
they do not. The Zero runs a
directory of its own, `standby/`, checked out alone: the same AdGuard and Unbound
at the same pins, with lean blocklists of its own. This Pi pushes its
rewrites, rules and clients there every 15 minutes, over HTTPS, trusting a
certificate the Zero made for itself. The standby covers DNS and
ad-blocking only. Traefik, WireGuard, the DMZ, Authentik and Squid stop with
this Pi, and the static consumers (DMZ hosts, VPN peers and Squid) stay on
`${PI_LAN_IP}` by decision. docs/07-standby.md is the runbook for both
repositories.

---

## 3. Invariants: do not break these

1. **No container gets Podman's API socket directly**,
   `/run/podman/podman.sock`, which speaks Docker's API. Everything goes through
   `docker-socket-proxy` with `POST=0`, and its template refuses every container
   path but the list, `json` and `logs` (§5). If a new service needs to read the
   API, add it to `gw_socket`, give it a hosts line for the proxy and set
   `DOCKER_HOST`. The exceptions are two proxies of their own, each with no
   network, answering one reader over a Unix socket on a volume the two alone
   mount: the admin dashboard's, `dashboard-socket-proxy`, which serves Homepage
   the container list and one-shot stats and nothing else, and Dozzle's,
   `dozzle-socket-proxy`, which serves Dozzle the reads it makes and refuses
   every write (§5). `validate.sh` fails any other service that mounts the
   socket or a directory above it, or that takes a proxy's mounts, Homepage's or
   Dozzle's by `volumes_from`, which hands it the socket all the same, and any
   `volumes_from` on Homepage. It fails a proxy environment that turns on `POST`
   or any endpoint Traefik and Vector do not call. `make smoke` sends the proxy
   a `POST`, which must be refused.
2. **Every Traefik HTTP router has exactly one chain.** No HTTP router may be
   defined without a `middlewares:` entry, and that entry is one `chain-*` from
   the file provider. See §4 for which. A TCP router takes TCP middlewares,
   which no chain is, and invariant 3 covers it. `validate.sh` enforces this
   for both file-provider routers and the stacks' labels, read as Traefik reads
   them: labels from the stacks' merged model, every profile and any
   `compose.override.yaml` included, keys in any case, and the router Traefik
   makes for an enabled container that names none. Files from every `.yaml`,
   `.yml` and `.toml` under the dynamic directory, subdirectories too, a name
   defined twice failing because Traefik serves only the first.
3. **No router answers the internet.** The router forwards WireGuard alone,
   and every route must refuse the internet by itself as well: each router's
   middlewares, chains expanded, carry `lan-only`, `home-only` or
   `admin-only`, so a forward put back on the router by mistake publishes
   nothing. A TCP router carries
   an `ipAllowList` of `lan-only`'s or `admin-only`'s range, and there is no
   UDP router, which can carry no middleware at all. `gateway.nft` drops such
   callers before Traefik too. `chain-identity` stays confined to Authentik's
   own two routes, `authentik` and `authentik-outpost`, and
   `chain-identity-admin` to its admin interface's page, `authentik-admin`,
   router by router. `validate.sh` enforces all three. It also holds
   `lan-only`, `home-only` and `admin-only` to the ranges `.env` gives them,
   and the CrowdSec plugin's `clientTrustedIPs` to `lan-only`'s, since a range
   widened behind a name passes every check of names.
4. **`config/templates/` is rendered. `config/static/` is not.** `render.sh`
   holds the single list of substitutable variables, and every consumer (the
   `config-render` container, `dmz-setup.sh`, `bouncer-setup.sh`,
   `failover-setup.sh`, `host-prep.sh` for the CrowdSec whitelist, `setup.sh`'s
   firewall step, `uptime-kuma.sh`, `lan-inventory.sh`, `validate.sh`) goes
   through it. It derives two values itself, never set in `.env`: `VM_HOSTS`
   and `VM_CLIENT_IPS`, from the VMs whose addresses are set. A template part
   that exists only with a variable sits in a block (§6, optional features). The standby repository carries a copy of `render.sh` whose
   `VARS` and `is_secret` are its own, and `validate.sh` fails if anything else
   in it differs. Adding a `${VAR}` to a template requires adding it to `VARS`
   in `render.sh` *and* to the `config-render` environment if a container-side
   tree uses it. An unset variable fails the render rather than substituting
   empty. `validate.sh` proves both. Do not disable either check.
5. **Networks and volumes are external**, created by `host-prep.sh`. Never make
   them the stacks' own: `include:` merges unpredictably and shared state would
   then be owned by whichever stack started first. Each network also pins its
   bridge interface name, because `gateway.nft` accepts container traffic by
   interface name and Podman's own `podman<n>` follows the order the networks
   are made in. Each is made with no name service, so a neighbour is found by a
   hosts line at its fixed address (docs/02-networking.md). A service with no
   `networks:` key breaks this: the stacks give it the project's default
   network, which is a bridge that `host-prep.sh` never made and the bridge
   check cannot see. Every service declares its networks, or `network_mode`.
   `validate.sh` reads the stacks' merged model, every profile on, and fails a
   network or volume that is not external or that `host-prep.sh` does not
   create, that default network included.
6. **A published port keeps its client's address.** On the Pi, the Zero and
   the media VM netavark translates each in nftables and conmon only holds it
   open, relaying nothing, so `ipAllowList` and CrowdSec attribution here see
   the client, and each `smoke.sh` fails a relay where none should be. On the
   apps and personal VMs the account's relay takes the connection, so their
   host tables admit `${PI_LAN_IP}` ahead of it. A relay in front of the Pi's
   ports would silently break both (docs/podman.md).
7. **`.env` is never committed, and never archived in plaintext.** It holds the
   Cloudflare token, Postgres password and Authentik secret key. `backup.sh`
   encrypts it to `BACKUP_AGE_RECIPIENT` or records only the variable names and
   says so loudly. A backup directory is a weaker place to keep secrets than
   the gateway itself. It is mode 600 from its first byte: the env step
   creates it so, the preflight narrows one restored or copied in wider, and
   `make validate` fails it.
8. **wg-easy runs `network_mode: host`.** Bridge mode masquerades peer traffic,
   so peers lose their `10.8.0.x` identity and are denied by `lan-only`.
9. **Never `nft flush ruleset` to reload gateway policy.** The firewall bouncer
   owns a separate `crowdsec` table holding every active ban, and netavark owns
   `inet netavark`, with every published port in it. `gateway.nft` replaces only
   its own two tables, and so do `dmz-setup.sh`'s revert, which snapshots and
   restores those two alone, and `nftables.service`'s stop, through the drop-in
   `dmz-setup.sh` installs. `validate.sh` is a tripwire for this repository's
   own files, not a parser. It fails `flush` and `ruleset` as words apart by
   nothing but whitespace, quotes, backslashes, and a brace expansion's commas
   and braces, wherever a script's code holds them, a message included, with or
   without nft beside them. It reads each script under `scripts/` but itself,
   each `*.sh` under `config/` and the Makefile with comments, quotes, escapes
   and continuations taken away, but for a quote inside a quoted string, which
   is kept, as `python3 -c '...'` and `sh -c "..."` hold the words quoted apart.
   A newline counts as whitespace in quotes, a heredoc body, an array's list and
   a subshell, but not where it ends a command in the script's own code. A `#`
   starts a comment there where it begins a line or follows an unescaped blank
   or one of `;&|()<>` other than the `)` closing a `$(` or `$((`, outside
   quotes, `${...}` and a test's pattern. `$(...)`, `$((...))` and `((...))` end
   at the `)` that balances them. A heredoc body, to the first line that is its
   delimiter with quotes and backslashes removed, is read whole but for its
   quotes, comments included, since nft, Python or another shell may read it.
   The word after a `[[ ]]` test's `=`, `==`, `!=` or `=~` is a pattern, and is
   not read unless it holds a `$(`. It fails the same words in an nftables file
   under `config/` outside comments and quoted strings, and any line in the
   drop-in but comments, `[Service]` and its two `ExecStop=`. A command built at
   run time, from a variable, printf or a `$'...'` escape, and one spelt to
   mislead the reader are left to review: among them a `case` pattern's `)`
   inside `$(...)`, a `#` straight after the `)` of a process substitution or an
   array's list, backticks, `<<` in a subscript or `$[...]`, a heredoc line
   continued onto its delimiter or a delimiter holding an escaped quote, and a
   comment between the words inside a heredoc or a quoted string, such as one in
   a Python list split over lines.
10. **One CrowdSec key per bouncer.** The Traefik plugin and the host bouncer
    have separate keys, so either can be revoked without disarming the other.
11. **A published container port is filtered in `forward`, never in `input`.**
    netavark DNATs it in prerouting, before the routing decision, so the packet
    is forwarded to the container and never terminates on the host. Only
    host-namespace services (wg-easy's UI, sshd) reach `input`. An access rule
    for a containerised service written in `input` reads as correct and enforces
    absolutely nothing. `validate.sh` asserts the DMZ's grants are in `forward`
    for exactly this reason. The same trap applies on every VM this gateway
    proxies to.
12. **Every forward-auth route has its own provider, and every `chain-admin`
    application admits `gateway-admins` alone.** Authentik lets an
    application with no binding admit anyone who can sign in, and every
    invited household member can. `access.yaml` holds both halves, and
    `validate.sh` fails a router without its provider, a provider without its
    router, and a `chain-admin` application bound to anything else. It also
    fails a route on a looser chain that shares a host with a `chain-admin`
    one, since both share that host's provider and bindings
    (`authentik-outpost`'s prefix, on `chain-identity` with no forward auth,
    aside), and a household
    group placed under `gateway-admins`, whose members every group binding on
    `gateway-admins` admits. `chain-personal`'s half of the same rule is
    invariant 14.
13. **Every Traefik router has an Uptime Kuma monitor, or a reason not to.**
    A monitor lives in `config/templates/uptime-kuma` and asks the address its
    router forwards to. A router with none is listed under `unmonitored` with
    why. `validate.sh` fails a router in neither, and a monitor asking anything
    but its router's backend.
14. **Every `chain-personal` application admits `personal` alone, and nothing
    else reaches the personal VM.** `chain-personal` is `chain-household`'s
    composition, middleware for middleware, so the bindings are all that keep
    the household out of the couple's finances (§4). `validate.sh` fails
    `chain-personal` composed otherwise or missing, and a `chain-personal` route
    whose application admits anything but the group `personal` alone, an unbound
    one included. It fails any router that forwards to `${VM_PERSONAL_HOST}` on
    a chain other than `chain-personal` or `chain-admin`, which invariant 12
    already holds to `gateway-admins`. For every OpenID client that returns to a
    `chain-personal` route or to the personal VM, or admits `personal` at all,
    it also fails an application bound to anything but `personal` alone, a grant
    other than `authorization_code`, a redirect URI matched by anything but
    `strict`, or one that no `chain-personal` router takes. `personal` itself is
    declared in `access.yaml`, is never the invitation's group, sits under no
    group, and no group sits under it: a binding admits the members of the bound
    group's descendants too, so either way round some group would pass the
    other's bindings. A parent can be set in the UI, so `make smoke` names a
    parent `personal` has there and `personal` among the ancestors of
    `gateway-admins` or of any group a household binding or the invitation
    names.
15. **Every VM is in every list of VMs.** `validate.sh`'s `vms` array
    (`VM_MEDIA_HOST`, `VM_APPS_HOST`, `VM_PERSONAL_HOST`) feeds every check
    that judges a VM (the address checks, the firewall walks, the recovery
    refusal, the CGNAT and `admin-only` checks), so a VM missing from it is
    one whose drops and refusals nothing proves while every check passes.
    `validate.sh` fails unless that array is exactly the `VM_*_HOST`
    variables `.env.example` defines and the VMs `dmz-setup.sh` insists are
    dotted quads before it loads the drops that name them, and the VMs
    `render.sh` derives `VM_HOSTS` and `VM_CLIENT_IPS` from. The other places
    a VM is named are proved by the checks that read them: `render.sh`'s
    `VARS` and `config-render`'s environment by the render, which fails a
    template variable missing from either (invariant 4), and, from the array,
    `gateway.nft`'s drop of `vm_hosts` from sshd and wg-easy's API by the walk
    of `input`, its accept of Dozzle's bridge to their 7007 and 2375 by the
    walk of `forward`, and `recovery-refused`'s `ClientIP` list by the access
    check's probe. A VM's address may be empty, and is then in none of them
    (docs/08-proxmox.md §13). Each VM whose address is set
    must also be a host on `LAN_SUBNET` at an address of its own, since
    `gateway.nft`, `recovery-refused` and `lan-only` meet it there alone, and
    the parity below finds a VM's monitors by its address.
16. **Each VM's routes, monitors, shared values and sign-ins agree with its own
    directory.** The sibling's side of the contract: every port it publishes is
    a short-syntax list item, `${VM_X_HOST}` or `${VM_X_HOST:?msg}` then
    `:HOST:CONTAINER`, and the set of host ports is exactly the set this tree
    routes, a Dozzle agent's apart. That one is named in `DOZZLE_REMOTE_AGENTS`
    exactly while its profile runs, with a port monitor that waits for the same
    profile, on Dozzle's release here and holding this `.env`'s pair. Each
    monitor's key is a service there, which runs under at most one
    profile, the monitor's. The monitor asks a port that service publishes, or
    the one whose network it shares, and the path its healthcheck asks on the
    container port that host port maps to, and so does Traefik's health check of
    the route, where it has one. Every `https://<label>.${DOMAIN}` in a routed
    service's environment, Authentik's apart, is a host its router serves.
    `DOMAIN`, `PI_LAN_IP`, the VM's address and `ADMIN_SUBNET` hold the same
    values in both `.env` files, and its `COMPOSE_PROFILES` equals the copy
    here. For the apps and personal VMs, each OpenID client that returns to one
    of its routes is the one the service there names by `<APP>_SSO_CLIENT_ID`
    and `_SECRET`, with the client's ID and this `.env`'s secret, endpoints and
    issuer under the client's own application, and a return address and scopes
    the client allows. `validate.sh` compares all of it against `../media`,
    `../apps` and `../personal`, or `MEDIA_REPO`, `APPS_REPO` and
    `PERSONAL_REPO`. A checkout that is absent, or has no `.env`, is a note
    saying what was not compared, never a pass.

---

## 4. Middleware chains

| Chain | Composition | Use for |
|---|---|---|
| `chain-internal` | headers, `lan-only`, compress | the LAN and VPN |
| `chain-recovery` | headers, `home-only`, compress | **the LAN alone**, the VMs refused: the recovery tools, which ask for no second factor (see below) |
| `chain-authenticated` | CrowdSec, headers, `lan-only`, rate limit, compress, Authentik forward auth | the LAN and VPN, **and** a session |
| `chain-identity` | CrowdSec, headers, `authentik-csp`, `lan-only`, compress | **Authentik only**: see below |
| `chain-identity-admin` | `chain-identity`'s, with `authentik-csp-admin` for `authentik-csp` | **Authentik's admin interface's page only**: `chain-identity`'s callers, with a policy that lets its help panels build their script from their text (see below) |
| `chain-admin` | headers, `admin-only`, compress, Authentik forward auth | the admin range or `WG_ADMIN_SUBNET`'s peers, **and** a session |
| `chain-status` | `chain-admin`'s, and `fonts-self` | **Uptime Kuma only**: `chain-admin`'s callers, with a policy that takes fonts from Kuma alone, its flags among them (see below) |
| `chain-household` | headers, `lan-only`, compress, Authentik forward auth | the LAN and VPN, **and** a session, for the household's browser apps, each application unbound: Homarr, and the apps VM's utilities |
| `chain-household-sameorigin` | `chain-household`'s, with `security-headers-sameorigin` for the headers | **IT-Tools only**: `chain-household`'s callers, with a page of its own allowed to frame it (see below) |
| `chain-personal` | headers, `lan-only`, compress, Authentik forward auth | the LAN and VPN, **and** a session **in the group `personal`**: the personal VM's apps, the couple's alone (see below) |

Every chain carries an `ipAllowList`, so no router answers the internet
whatever the router forwards (invariant 3). `chain-public`, the one chain
without one, went with the decision to publish nothing (§5).

```mermaid
flowchart LR
  REQ(["a request from the LAN<br/>or a WireGuard peer"]) --> R{"which router?"}

  R -->|"dmz-api"| CAUTH
  R -->|"authentik,<br/>authentik-outpost"| CIDT
  R -->|"authentik-admin"| CIDA
  R -->|"dmz-web, jellyfin, seerr,<br/>homarr-refused, ghostfolio-refused,<br/>security-txt"| CINT
  R -->|"dashboard, adguard, wireguard,<br/>recovery-refused"| CREC
  R -->|"pve, dozzle, homepage, qbittorrent-refused,<br/>dispatcharr-refused,<br/>every other media route"| CADM
  R -->|"status"| CSTAT
  R -->|"homarr, searxng, bentopdf,<br/>cyberchef, privatebin,<br/>convertx, changedetection"| CHH
  R -->|"it-tools"| CHHS
  R -->|"actual, ghostfolio, wallos,<br/>linkding, monica"| CPER

  subgraph TRIP["crowdsec first, as a tripwire for a caller from outside"]
    direction TB
    CAUTH["chain-authenticated<br/>crowdsec, security-headers, lan-only,<br/>rate-limit, compress, authentik"]
    CIDT["chain-identity<br/>the same, without rate-limit or authentik,<br/>with authentik-csp"]
    CIDA["chain-identity-admin<br/>chain-identity's, with authentik-csp-admin"]
  end

  subgraph POS["position is the credential: no crowdsec, deliberately"]
    direction TB
    CINT["chain-internal<br/>security-headers, lan-only, compress"]
    CREC["chain-recovery<br/>security-headers, home-only, compress"]
    CADM["chain-admin<br/>security-headers, admin-only, compress, authentik"]
    CSTAT["chain-status<br/>chain-admin's, and fonts-self"]
    CHH["chain-household<br/>security-headers, lan-only, compress, authentik"]
    CHHS["chain-household-sameorigin<br/>the same, its frames SAMEORIGIN"]
    CPER["chain-personal<br/>security-headers, lan-only, compress, authentik.<br/>Each application admits personal alone"]
  end

  CAUTH --> LAN(["lan-only = ${LAN_SUBNET} + ${WG_SUBNET}"])
  CIDT --> LAN
  CIDA --> LAN
  CINT --> LAN
  CHH --> LAN
  CHHS --> LAN
  CPER --> LAN
  CREC --> HOME(["home-only = ${LAN_SUBNET}"])
  CADM --> ADM(["admin-only = ${ADMIN_SUBNET} + WG_ADMIN_SUBNET,<br/>or ${ADMIN_SUBNET} alone while that is empty"])
  CSTAT --> ADM
```

The order inside each chain is not presentation. `crowdsec` is the **first**
middleware on the three chains that carry it, so a source that already has a
decision is refused before the rate limiter, the header middleware and the
compressor have done any work on its behalf. With nothing published it inspects
only a caller from outside the trusted ranges: its `clientTrustedIPs` are
`lan-only`'s. Such a caller is a DMZ host, which `gateway.nft` lets reach
Traefik's 80 and 443, or the Pi's own: Uptime Kuma's certificate monitor reaches
`auth.${DOMAIN}` every minute from a `${DOCKER_SUBNET}` bridge address. One from
the internet through a forward put back on the router gets no further than
`gateway.nft`, which drops it before Traefik (invariant 3). The DMZ is not
whitelisted (§5), so CrowdSec can ban a DMZ host. The bridge addresses are, so
the Pi's own requests earn no decision, and `lan-only` refuses all of them
anyway. AppSec therefore stands in front of no backend here: what it yields is
alerts and bans. First is not free for a caller with no decision, though: the
plugin reads its body, up to `crowdsecAppsecBodyLimit` and twice over, and asks
AppSec before `lan-only` refuses it. That is the price of the tripwire, and the
body limit is what bounds it (§5). `chain-internal`, `chain-recovery` and
`chain-admin` put the `ipAllowList` second, immediately after the headers, for
the same reason. This table listed CrowdSec last for two chains until the
diagram was drawn against `middlewares.yaml.tmpl` and disagreed with it.

`chain-internal` and `chain-recovery` deliberately omit CrowdSec: internal
ranges are whitelisted anyway, and banning yourself out of the recovery tools
is a bad failure mode.

**Recovery tools are on `chain-recovery`, not `chain-admin`.** Traefik's
dashboard, AdGuard and wg-easy must remain reachable when Authentik is down:
otherwise a DNS or identity outage prevents you logging in to fix the DNS or
identity outage. Everything else administrative uses `chain-admin`. With no
Authentik in front, network position is all they ask for, so `home-only`
admits the LAN and no WireGuard peer: Traefik's dashboard has no login of its
own and maps every route, and wg-easy's login is root on this Pi (§5). They
were on `chain-internal`, whose `lan-only` lists `${WG_SUBNET}`, until the
peer policy was narrowed (§5). The VMs are on the LAN too, and are refused:
`recovery-refused` answers every request any of the three sends to the tools'
three hosts with Traefik's own 418, ahead of the tools' routers (§5).

**`chain-admin` uses `admin-only`, not `lan-only`.** The two chains shared one
`ipAllowList` until the segmentation questions in docs/06-segments.md made the
consequence explicit: every consumer appliance on the LAN (a television, a
robot vacuum, a guest's phone, everything behind a bridged access point) was
inside the source range for Proxmox, Dozzle and the \*arr UIs, needing only an
Authentik session to go further. `admin-only` is `${ADMIN_SUBNET}` plus
`ADMIN_PEERS`, which is `WG_ADMIN_SUBNET`, the administrators' own peers, or
`${ADMIN_SUBNET}` again while that is empty, so no peer is admitted (§5).
`chain-internal` deliberately keeps `lan-only`, because Jellyfin is on that
chain for the television, and `chain-recovery` `home-only`, because §4's
recovery property requires the whole LAN, the VMs aside, to reach the recovery tools. Seerr joins it for the
same household, signing people in through Jellyfin, and keeps its own login.
`validate.sh` asserts
both halves and rejects an `admin-only` range that covers `${LAN_SUBNET}`,
which would pass a name-only check while enforcing nothing, or reaches into
`${WG_SUBNET}` outside `WG_ADMIN_SUBNET`.

`chain-household` exists for Homarr, the household's dashboard. It is
`chain-admin`'s composition with `chain-internal`'s range: every LAN device
and WireGuard peer reaches it, and only after forward auth, so no board
answers anyone Authentik has not signed in, whatever Homarr's own settings
say. It is not `chain-authenticated`, whose rate limit is the DMZ API's:
measured behind Traefik v3.7.13 over HTTP/2, with a rebuild of Homarr <!-- not a pin -->
v2.1.2's application (its image does not pull here), a signed-in browser with
a cold cache sent 64 to 65 requests within a second for a board of 19 items,
and that limit answered 4 to 8 of them 429, script chunks among them, in each
of three runs, so the board's own fetches never ran. Without it, 85 requests,
none refused. Like `chain-admin` and `chain-internal` it carries no CrowdSec:
`lan-only` refuses every caller it would judge. `validate.sh` fails it without
`authentik`, without `lan-only`'s range alone, or with `rate-limit`.

Since 2026-10-09 it also carries the apps VM's seven utilities (SearXNG,
BentoPDF, IT-Tools, CyberChef, PrivateBin, ConvertX and changedetection.io),
whose applications are unbound, as Homarr's forward-auth application is: they
are the whole household's, so anyone who can sign in passes. Most have no
sign-in of their own (ConvertX's local account and changedetection.io's
optional password aside), so forward auth is the only thing between them and
every appliance on the LAN, and `chain-internal`, which has none, would hand
a television a search engine and a PDF toolkit. Several are single-page apps,
and a single-page app's first load is the burst `chain-authenticated`'s rate
limit answered 429 for Homarr. These were not measured, so that is the reason
by kind, not by run. So "household apps" on this chain no longer means
"apps that sign in through Authentik themselves": it means the household's
browser apps, unbound. A route here whose application gains a binding is
narrower than the chain says, and one that should be the couple's alone does
not belong here at all (below).

`chain-household-sameorigin` is IT-Tools' alone, from 2026-11-30:
`chain-household`'s middlewares, in order, with `security-headers-sameorigin`
in place of `security-headers`. The two differ in one header. IT-Tools'
visual subnet calculator loads a page of its own in a frame, with no
`frame-ancestors` to override `X-Frame-Options`, and `DENY` left it blank, so
the variant sends `SAMEORIGIN`: `tools.${DOMAIN}` may frame itself, and
nothing else may frame it. Where a page names `chain-household`'s callers or
range, this chain's are the same. `validate.sh` fails the variant unless it
is `security-headers` but for that header, the chain unless it is
`chain-household`'s with the variant in its place, and any router on it but
`it-tools` (§5, the row on IT-Tools' frames).

`chain-personal` is the couple's: the personal VM's Actual Budget,
Ghostfolio, Wallos, linkding and Monica. Its composition is
`chain-household`'s, for the same reasons (the couple use them from their
own devices and peers, in a browser, through forward auth, with no rate limit),
and what narrows it is not here but in `access.yaml`, where every
application on it is bound to the group `personal` alone. It is a chain of
its own nonetheless, because the binding is the only thing that tells the
couple's apps from the household's, and a name is what lets `validate.sh`
hold each route to that binding (invariant 14): on `chain-household`, a
personal app whose binding was lost would look exactly like Homarr's, unbound
by design, and every invited household member would reach the budget.
`validate.sh` fails `chain-personal` unless its middlewares are
`chain-household`'s, in order, since a chain that differed would answer the
couple from a range, or under a limit, their apps were never judged under.
`personal` is given by hand, never by invitation, and holds no administrator
unless one is added by hand like the other partner (§5).

`chain-status` is Uptime Kuma's: `chain-admin`'s middlewares, in order, and
`fonts-self`, a `Content-Security-Policy` of `font-src 'self' data:`. Kuma's
page adds a font of country flags wherever the system draws none, Windows
above all, from `cdn.jsdelivr.net` (country-flag-emoji-polyfill 0.1.10's
default address, called with none in `dist/assets/index-BaiO5Z1x.js` at
2.5.13), and no browser here reaches jsDelivr. So Kuma is built here
(`images/uptime-kuma`, §5) with that address made its own
`/assets/TwemojiCountryFlags.woff2`, the copy upstream's image carries in
`node_modules`, and the policy stays as the guard: a font from anywhere
else is refused before it is asked for. Verified on 2026-11-03 in Chromium
with Windows's emoji drawing simulated, through Traefik v3.7.17: upstream's <!-- not a pin -->
image had its font refused, with nothing sent, and asked jsDelivr on Kuma's
own port. The image built here drew its flags from Kuma, no other host
asked and nothing refused. `validate.sh` fails the `status` router on any
other chain, and `chain-status` unless it is `chain-admin`'s composition and
that policy.

`chain-identity` exists because Authentik serves the login page every
protected route redirects to, so it cannot sit behind its own forward auth.
Every household device signs in there (Jellyfin's and Homarr's single sign-on
included), so it admits `lan-only`, not `admin-only`, and the server-side
code exchanges arrive from the VMs, inside `${LAN_SUBNET}`: Jellyfin's and
Homarr's from `${VM_MEDIA_HOST}`, and Actual's, Ghostfolio's, Wallos's and
linkding's from `${VM_PERSONAL_HOST}`. It applies to exactly two routes
(`auth.${DOMAIN}` and the `/outpost.goauthentik.io/` prefix on every name one
label below `${DOMAIN}`), and validation fails it on any other router, and
the outpost's router on a rule that may answer a path outside that prefix.
Before this existed, those two routers had no chain at all, which is how an
invariant is broken quietly.
It carries no rate limit, for the reason `chain-household` carries none:
behind Traefik v3.7.13 over HTTP/2, Authentik 2026.8.3's sign-in page on a <!-- not a pin -->
cold cache sent 89 requests within 0.4 s, and `rate-limit` answered 30 or 31
of them 429, script chunks among them, in each of three runs, so the form
never drew and no one could sign in until a reload found the rest cached.
Without it, 94 requests, none refused, and the form drew each time.
`validate.sh` fails it with `rate-limit`.

`chain-identity-admin` is the admin interface's page's alone, from
2026-12-03: `chain-identity`'s middlewares, in order, with
`authentik-csp-admin` in place of `authentik-csp`. The two policies differ
in script alone: the admin one lets a page build script from a string, and
names no script of Apple's, which only the sign-in loads. The interface's
help panels need the first. Each compiles its text, Markdown and MDX, to a
function in the page (`web/src/elements/ak-mdx/ak-mdx.tsx` at 2026.8.7): the
Applications page's guide, a user's or a group's notes, a blueprint's
description and a provider's instructions. Under `authentik-csp` each stayed
blank and the page reported the refusal. Its one router, `authentik-admin`,
takes `/if/admin/` on `auth.${DOMAIN}`, the page alone. A browser holds a
page to the policy that came with it, whatever the page fetches after, so the
API and the static files stay on Authentik's own router under
`authentik-csp`, with the sign-in, every other flow and the user interface.
`validate.sh` fails the policy unless it is `authentik-csp`'s with
`script-src 'self' 'unsafe-inline' 'unsafe-eval'` alone, the chain unless it
is `chain-identity`'s with that policy in its place and any router on it but
`authentik-admin`. Its route walk sends `/if/admin/`, `/if/user/` and a
flow's address to the router each must reach (§5, the row on Authentik's
policy).

---

## 5. Decisions already made: do not silently revert

Each decision, why it stands and what a naive change would break is now
[docs/decisions.md](docs/decisions.md), one row each, under this number, so a
reference to §5 reads there. Before changing a component, search that page for
its name and read every row that names it: a change to behaviour a row describes
updates that row in the same commit.

---

## 6. Conventions

- **Stacks**: one file per concern in `stacks/`, merged by `include:` in
  `compose.yaml`. Relative paths inside them resolve from `stacks/`, hence
  `../config/...`.
- **Naming**: containers `gw-*`, networks and volumes `gw_*`.
- **A check must be able to fail.** Before adding one, state what would make it
  report a failure and confirm that situation is reachable. Three have shipped
  here that could not. One was `nft list set inet crowdsec …`, naming a table
  family that never existed. One was a certificate check that globbed only the
  rendered directory and was blind to the stacks' labels. The third was
  `curl -w '%{http_code}' … || echo 000`, which captures `000000`, because curl
  writes its own `000` *and* exits non-zero, leaving every `== "000"` branch
  unreachable and a dead Traefik reported as healthy. A check quoted as evidence
  that cannot detect its own failure is worse than no check. A check that could
  not run must say so and must not count as a pass.
- **A diagram is an artefact, held to the same standard as a check.** The
  documentation's mermaid blocks are drawn from the configuration, not from
  memory: every node and edge label names something that exists in this tree
  (a container, network, chain, middleware, router, nftables table, systemd unit
  or `.env` variable) spelled the way the file spells it. A diagram that shows
  a plausible-but-absent name is the same defect as a check that cannot fail,
  and worse, because a picture is believed faster than prose. Three rules
  follow. Draw the *mechanism*, never a markdown table that already says it
  better. Never blur ENFORCED into ADVERTISED: the deployment's most-corrected
  misreadings (WireGuard as household-wide, AdGuard as enforced on the LAN) are
  exactly the shapes a box-and-arrow drawing flattens into. And use no hardcoded
  colours: GitHub renders in both themes, and a `fill:#fff` is chosen while
  looking at one of them. `make validate` checks the diagram type, the variable
  names and the colours. It cannot check that a diagram parses or is legible, so
  render one before shipping it: several of these were redrawn only after a
  render showed edges that read as a chain, or labels overlapping each other.
- **Third-party option names** are verified against the pinned version's own
  documentation, not from memory. Every option in `crowdsec.yaml.tmpl` was
  checked against the plugin's v1.8.2 source, every Vector key against 0.61,
  every Dozzle key against v11.6.0's `internal/cli/args.go`, the CrowdSec agent's against
  v1.8.2, Authentik's forward-auth surface against 2026.8.7, every Unbound
  option against 1.26.2, where the image's own `unbound-checkconf` passes the file,
  every Squid directive against `cf.data.pre` at `SQUID_7_2`, every wg-easy
  key against 15.5.0's `config.ts` and `sqlite.ts`, every keepalived option in
  both directories' templates against keepalived 2.3.3's source and man page
  (Debian trixie ships 1:2.3.3-1, the package itself could not be read, so run
  `keepalived -v` on the target), with the gateway's template also run under
  2.2.7, bookworm's, built from its tag (§5), every adguardhome-sync variable
  against v0.10.2's source, its trust store against Go 1.27.4's `crypto/x509`,
  every AdGuard API call the scripts make against v1.0.1's handlers and
  `openapi.yaml`, every key of the host bouncer's template against
  crowdsec-firewall-bouncer v0.0.36 and go-cs-bouncer v0.0.21, which
  `make validate` now holds it to, while `make smoke` fails an installed
  release other than the one `../tools/host-packages.txt` pins, the logrotate
  stanza against
  logrotate 3.22.0, trixie's, every favonia/cloudflare-ddns setting against
  1.18.0's source and a Cloudflare API stand-in, and every Traefik static and
  dynamic option against v3.8.0, run as well as read. An option the software
  silently ignores is indistinguishable from one that works, which is how a
  Redis container ran here for a version of Authentik that had stopped using
  one.
- **Pinning**: every image has an explicit tag, which `make check-tags` fails
  without, and it reports drift against the registries, across tag shapes as
  well as within one, and with every `stacks/` image required to publish
  linux/arm64, because two pins read as current for a year while they were not:
  the socket proxy's `0.3`, whose upstream had moved to `v`-prefixed tags, and
  `mvance/unbound`, which had stopped publishing and had never published for the
  Pi. A tag that names only a line counts once that line has a release:
  personal/ found Valkey's `9.2-alpine` <!-- not a pin --> to be a release
  candidate. A registry that could not be asked is counted, not passed over. Pins
  held back on purpose are listed in the script with their reason, next to the
  pin in the stack file, and in §5, so the check reports "current or
  deliberately held" rather than a standing list of things to ignore. Pinning
  covers images and, in `../tools/host-packages.txt`, the packages under them:
  the host bouncer at an exact version, held, and Debian's, Podman's among them,
  at floors, which `../tools/estate.py floors --write` raises to the archive's
  newest builds and the dashboard's Host packages tile watches, installed by
  setup, the bouncer in its own step and the rest in the first, `packages`, and
  each again at the next `make reload` once its pin moves (docs/03-security.md).
  CrowdSec's hub content moves under a tag `make check-tags` reports as current
  (§5). `--min-age DAYS` counts a newer release only once its registry dates it
  that old, reporting a younger one as waiting (`~`) instead, and `--json`
  prints the same as one document. The admin dashboard's Updates group asks
  every directory's check for three days (§5). **A `stacks/dns.yaml` bump is
  incomplete without the standby's directory.** The AdGuard and Unbound tags
  live in `standby/`'s `compose.yaml` too, and move there first, then here, in
  the same sitting (docs/07-standby.md §9.4). Every sync in between fails on the
  version difference, and `make validate` compares the two pins whenever
  failover is on and the sibling checkout is present, and CI on every pull
  request into `main`. The same goes for anything else the parity check reads:
  `unbound.conf`, `dns-health.sh`, `lib.sh`, `render.sh`, keepalived's VRRP
  parameters, and the port the sync pushes to.
- **Comments**: configuration files carry only comments that convey operator
  intent. No narration of what a line obviously does.
- **Australian English** in all prose.
- **Secrets** come from `.env` only. Never inline a credential in a stack file
  or template.
- **Optional features** are guarded, not commented out. A template whose first
  line is `# requires: VAR` is rendered only when every named variable is set,
  and its output is deleted when they are cleared, so a disabled feature leaves
  no stale configuration behind. A part of a file that exists only with a
  variable, a guest's dashboard tile or monitors, sits between
  `# block requires: VAR…` (or `requires-any:`) and `# end block`, each mark
  alone on its line, and `render.sh` keeps it only while the variables are
  set. A block that nests, is left open or names nothing fails the render. An optional long-running service sits behind
  a Compose profile that `.env`'s `COMPOSE_PROFILES` names together with its
  variables, `validate.sh` refusing one without the other, and the stack step
  stops and removes its unit when the profile is cleared, which Compose did
  not.

### Workflow for any change

```bash
make validate          # variables, renders, stacks, YAML, nftables, invariants
make render            # re-render config after touching a template
make up
make logs
make drill             # prove the newest backup still restores
```

`make validate` is the gate, and `make up`, `render`, `restart`, `update` and
`schedule` each run it first. It renders every template with the real values,
parses the result, and enforces invariants 2, 3, 4, 5, 7, 9 and 11 to 15,
16 for each sibling directory it can see, and the socket proxy's half of 1,
mechanically. It is not a formality: the drift check it originally shipped
with was broken, so the suite had never passed and `make up` was unreachable.
Run it in a full clone, where every sibling directory is where it looks
(`MEDIA_REPO`, `APPS_REPO`, `PERSONAL_REPO` and `STANDBY_REPO` point it
elsewhere), for any change one of them reads:

```bash
./scripts/validate.sh
```

A route that carries forward auth is two edits: the router, and its provider,
application and binding in `config/static/authentik/blueprints/access.yaml`,
with the provider in the outpost's list there. `make validate` fails until
both exist, and `make reload` puts the second into Authentik. The binding
follows the chain: `gateway-admins` alone on `chain-admin`, `personal` alone
on `chain-personal`, none on `chain-authenticated` and `chain-household`.
Authentik's configuration is changed in those files, never in its UI, where
the next reload or smoke run reports it as drift.

A route to a VM is more than those two: the sibling must publish its port and
name its service as the router is named (invariant 16), the monitor and,
where the VM has none yet, the tile go in with it, each in a block on the
VM's address, and a new VM is a `VM_*_HOST` in `.env.example`, `render.sh`'s
`VARS` and its VM loop, `stacks/core.yaml` with `:-`, the `vms` array and
`dmz-setup.sh`'s loop all at once (invariant 15), its routes file opening with
`# requires:` on its address. `gateway.nft`'s `vm_hosts` and
`recovery-refused` then follow from `render.sh`.

Firewall changes go through `scripts/dmz-setup.sh`, which snapshots the
gateway's two tables and **auto-reverts after 120 seconds** unless confirmed.
Never apply nftables changes to this host by any other route. It is remote and
headless.

Installing, or resuming an install:

```bash
make setup                          # every step, in order
./scripts/setup.sh --list           # what they are
./scripts/setup.sh --from bouncer   # resume after fixing something
./scripts/setup.sh --dry-run        # print what would run
make reload                         # apply a changed .env to the running install
```

`scripts/setup.sh` is the install order, and the only place it exists. Steps
that need root escalate individually, through sudo, as each step's own script
asks.
Adding a script under `scripts/` without either wiring it into setup.sh or
listing it in validate.sh's `outside` array fails validation: a step nobody
runs is worse than no step.

---

## 7. Known gaps and the path to done

The known gaps, open and closed, are now [docs/gaps.md](docs/gaps.md), numbered
as they were, so a reference to an item of §7 reads there. Read the open ones
before changing what they name.

---

## 7a–7w. The records: what was run, found and decided

Each dated record that stood here, from §7a's audit findings to §7w's pin
moves of 2026-11-06, is now [docs/records.md](docs/records.md), under the
heading it had, so a reference to "§7w" reads there. New records go at its
end, each under the next letter. This file keeps what is true now.

---

## 8. Failure modes worth knowing

The failure modes, each a symptom and its likely cause, are now
[docs/failure-modes.md](docs/failure-modes.md), so a reference to §8 reads
there. Read it when something fails that this page does not explain.

---

## 9. Deployment targets

- **`/opt/selfhost/gateway`** on the Raspberry Pi, in a full clone of the one
  repository at `/opt/selfhost`, so that `make validate` reads every sibling.
- The Proxmox media VM runs media/, from a sparse clone of the repository at
  `/opt/selfhost` holding `media/` and `tools/`, the scripts the hosts share.
  This tree holds only its routes and the peer drop.
- The apps VM runs apps/ and the personal VM personal/, each from a sparse
  clone holding its directory and `tools/`, where its own docs put it.
  This tree holds only their routes, forward-auth providers, monitors and
  tiles, the personal VM's five OpenID clients and the group `personal`, and
  the drops and refusals that name their addresses. The client secrets live
  in both `.env` files, and are copied from here to there (§5).

The host units the scripts install reference the deployment root and the
volumes' mountpoints, under `/var/lib/containers/storage/volumes/`, by
absolute path:

- `gateway-backup.timer`, `gateway-log-prune.timer`,
  `gateway-restore-drill.timer`, `gateway-smoke.timer`,
  `gateway-crowdsec-summary.timer`, `gateway-crowdsec-hub.timer`,
  `gateway-updates-summary.timer` and `gateway-health.timer`.
- `gateway-backup-push.timer`, `gateway-offbox-verify.timer`,
  `gateway-standby-sync.timer` and `gateway-heartbeat.timer`, when
  configured.
- `gateway-alert@.service`, when `ALERT_URL` is set.
- `/etc/logrotate.d/gateway-traefik`.
- `crowdsec-firewall-bouncer`.
- `keepalived`, when failover is on, whose `/etc/keepalived/keepalived.conf`
  and `dns-health.sh` are copies rendered and installed from the root, with an
  `OOMScoreAdjust` drop-in. With failover off `failover-setup.sh` removes them.

Moving the deployment means re-running the installers, not editing the units.
The file `STANDBY_ADGUARD_CERT` names is outside the backup, which archives
`.env` alone, so a move or a restore onto a new card also means copying the
standby's `tls/adguard.crt` again (docs/07-standby.md §8 step 4).

- **The standby, a Pi Zero 2 W,** runs the separate repository
  `standby/`, checked out wherever the operator puts it (§5).
  Its scripts install, as root, and name that checkout by absolute path:
  - `standby-watch.timer`, `standby-smoke.timer`, `standby-health.timer`
    and `standby-alert@.service`, and `standby-heartbeat.timer` when its
    `HEARTBEAT_URL` is set.
  - keepalived, with `/etc/keepalived`.
  - an `/etc/nftables.conf` holding only `table inet standby`.
  - the networkd unit, and NetworkManager's unmanaged-devices and
    `dns=none` files.
  - `resolv.conf`, timesyncd and journald settings.
  - the boot-partition edits, which enable the memory controller and
    switch off the radios.

  Outside the repository are its router reservation and pool exclusions,
  its switch port's VLAN membership (docs/05-router.md). Podman comes from
  Debian's archive at the floors in `../tools/host-packages.txt`, installed by
  its own packages step. **Nothing on it
  is backed up**, and nothing needs to be. Rebuild it with its `setup.sh`,
  then run `make standby-sync` from here. The sync's `last.json` still
  describes the old standby, but a rebuilt one holds only `adguard-setup.sh`'s
  seeds, which the sync recognises as freshly built and pushes over. If it
  refuses anyway, as it does when the standby lost only part of its settings
  or its blocklists changed with the rebuild, the first push is
  `make standby-sync FORCE=1` (docs/07-standby.md §10). Its state is its
  lean lists, six hours of query log and a day of statistics, all
  disposable. Its `.env` holds only its own AdGuard account, ntfy topic and
  healthchecks ping URL. A rebuild generates a new AdGuard password and a new
  certificate, so `STANDBY_ADGUARD_PASSWORD` here, and the file
  `STANDBY_ADGUARD_CERT` names, must be updated with them before that first
  push.

- **The Proxmox host**, optional, and absent while `PROXMOX_HOST` and its
  guests' addresses are empty (docs/08-proxmox.md §13), holds configuration
  this repository cannot render or validate: its static address and default route, its resolvers, the
  VLAN-aware `vmbr0` that carries VLAN 20, its guests' VLAN tags, and its
  firewall's `management` set and `local_network` alias. docs/08-proxmox.md
  has each of them, and the checks that re-verify them after a reinstall or a
  major upgrade.
- **The edge router** holds configuration this repository cannot render or
  validate: the one WireGuard forward, the advertised resolver, VLAN 20's port
  membership and the static route to the DMZ. It is documented in
  docs/05-router.md and re-verified by hand, particularly after a firmware
  update or an Omada re-adoption, either of which can re-push defaults.
- **The Omada EAP723**, which takes over from the downstream access point, is
  the second such device: its SSIDs, their VLANs, SSID isolation and its
  management settings are all outside this repository, and none of them is
  backed up. docs/10-work-devices.md §5 holds the settings and §12 the
  re-checks. docs/06-segments.md §3 covers the downstream router until it
  retires.
- **The IoT access point**, the spare Wi-Fi router (the old TP-Link), and
  the Omada managed switch it hangs off, installed on 2026-11-23 with the
  work docks, the PCs, the TV and the consoles, are two more. They hold the
  access point's mode and radio settings, the switch's VLANs, and on the
  router the IoT network, its port membership and its three rules.
  docs/09-iot.md is the procedure, §10 the proof and §12 the re-checks.

Physical prerequisite: a **managed switch** carrying VLAN 20 tagged to the Pi
and the Proxmox host. Without it the DMZ is not a boundary, because any host
can assign itself a DMZ address, and there is no software substitute. Here
the ER7206 is that switch, in standalone mode. The Pi and the Proxmox host
hold two of its four LAN-capable ports, and the main Wi-Fi router and the
Omada managed switch's uplink hold the others, neither of them ever a member
of VLAN 20 (docs/05-router.md §4). A controller cannot hold VLAN 20 to two
ports, so adopting the router still waits for a managed switch beside it.
The Omada switch sits beyond the router and is not that switch.
