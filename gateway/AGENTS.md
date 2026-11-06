# AGENTS.md

Briefing for any LLM or engineer picking this project up. Read this before
changing anything. It records not just what exists, but **why**, so that
decisions already argued through are not silently reverted by a later agent
optimising for a different objective.

---

## 1. The goal

A Raspberry Pi 4 acting as the single security boundary for a home network:
all ingress, all egress, DNS, identity, intrusion prevention and VPN. A
separate Proxmox host runs application workloads in VMs; the Pi routes to them
and authenticates on their behalf. A VLAN DMZ keeps its hosts away from the
LAN. Nothing is published to the internet but WireGuard: every service answers
the LAN and WireGuard peers only, under a private zone with no public records,
and a peer reaches it through Traefik alone, never anything at home directly.

The design objective is **default-deny at every layer**, with each exception
written down and justified. A change that widens exposure is acceptable; a
change that widens exposure *silently* is not.

### Definition of done

- [x] Traefik ingress with wildcard TLS via DNS-01
- [x] AdGuard + Unbound recursive DNS with split horizon
- [x] Authentik SSO with forward auth across hosts, and a second factor on
      every login
- [x] Authentik declared, not clicked: every route's provider, the
      administrators' group, the couple's group, Jellyfin's, Homarr's and the
      personal VM's four clients, and invitation-only sign-up
- [x] Nothing public but WireGuard: every router refuses the internet by
      itself, and the private zone publishes no records
- [x] CrowdSec IPS + AppSec, the hub's virtual patches with no CRS, as a ban
      source for callers outside the trusted ranges
- [x] WireGuard remote access to the routes through Traefik, AdGuard and the
      internet, and nothing at home directly; administration from away only
      on an administrator's own peer, through `chain-admin`
- [x] Squid forward proxy
- [x] Docker socket never exposed directly
- [x] VLAN DMZ with enforced inter-segment policy
- [x] Media stack with commercial-VPN-only egress
- [x] The apps VM's browser utilities for the household, and the personal
      VM's apps for the couple alone, each VM a repository of its own whose
      ports, monitors, shared values and sign-ins `make validate` compares
      with this one's
- [x] Dozzle log aggregation, the media VM's through Dozzle's agent there
- [x] Uptime Kuma, declared rather than clicked: every route watched at its
      backend, the certificate, DNS, and every scheduled job by the success it
      reports
- [x] An admin dashboard at `admin.${DOMAIN}`: every admin tool's link and live
      status, Uptime Kuma's tally, a Security group summarising CrowdSec, an
      Updates group naming the pins with a release three days old, every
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
      `selfhost-gateway-failover` takes the one advertised DNS address,
      `${DNS_VIP}`, whenever this Pi's AdGuard, Unbound or clock fail. It is
      mirrored from here and verified, and it reports its own takeovers
      (docs/07-standby.md). Off while `DNS_VIP` and `STANDBY_LAN_IP` are empty

Remaining work is in §7. None of it is a hole in what is built; it is the
next layer. `PLAN.md` orders it, with selfhost-media's, into items an agent
can pick up; where the two disagree, this file wins.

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
   │                                           AdGuard + Unbound only; takes
   │                                           DNS_VIP when this Pi cannot hold it
   │
   ├── Traefik ──► local containers (gw_edge)
   │           ──► Proxmox VMs (file provider)
   │           ──► DMZ hosts (file provider)
   ├── AdGuard ──► Unbound (172.28.1.53) ──► root servers
   │         └── standby sync, every 15 min, HTTPS ──► the standby's AdGuard
   ├── Authentik (forward auth for Traefik)
   ├── CrowdSec (agent + LAPI + AppSec; LAPI also on 127.0.0.1:808)
   ├── Squid (egress proxy)
   ├── Dozzle (live logs; Traefik and Uptime ◄── dozzle-socket-proxy
   │   Kuma alone reach it, on gw_logs)            (no network; reads alone)
   │   └── gw_dozzle ──► its agents (7007) and remote hosts (2375) on the VMs
   ├── Vector (durable log archive, optional remote sink)
   ├── Uptime Kuma (declared monitors, alerts through ALERT_URL)
   ├── Homepage (admin dashboard; no credential) ◄── dashboard-socket-proxy
   │                                                  (no network; container
   │                                                  list and stats alone)
   ├── Cloudflare DDNS updater (optional; keeps WG_HOST's A record)
   ├── gateway-heartbeat.timer (host) ──► HEARTBEAT_URL, off-site, every 5 min
   ├── gateway-crowdsec-summary.timer (host) ──► gw_dashboard_security, which
   │                                             Homepage serves to itself
   ├── gateway-updates-summary.timer (host) ──► gw_dashboard_updates, likewise,
   │                                            from each checkout's check-tags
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

**The Pi is not the LAN's default gateway.** LAN clients route to the router;
the Pi masquerades only the DMZ, VPN peers and its own containers. It therefore
sees DMZ traffic, VPN traffic, and anything explicitly addressed to it — ingress
on 80/443, DNS on 53, Squid on 3128. Anything premised on the Pi observing
ordinary LAN egress — a transparent proxy, traffic shaping, per-client
accounting — does not work without making the Pi the router, which puts every
LAN↔WAN packet through one 1 GbE interface twice. The router's own required
configuration is in docs/05-router.md; three of this design's properties depend
on settings that exist only there.

Four things live outside Docker because they cannot live inside it: the nftables
policy, the CrowdSec firewall bouncer, the scheduled jobs, such as the log
rotation that has to signal Traefik with `USR1` — which the socket proxy refuses
by design (`POST=0`) — and keepalived, when failover is on. keepalived has to
add `${DNS_VIP}` to the host's own interface, and it has to keep advertising
while Docker stops and restarts the very containers it is judging. Each is
installed by a script in `scripts/`, never by hand.

**Each VM is a repository of its own.** The Proxmox host runs three that this
Pi fronts: the media VM, `${VM_MEDIA_HOST}`, runs selfhost-media; the apps VM,
`${VM_APPS_HOST}`, runs selfhost-apps, the household's browser utilities; and
the personal VM, `${VM_PERSONAL_HOST}`, runs selfhost-personal, the couple's
budget, investments, subscriptions, bookmarks and contacts. Each has an
install order, a validator, backups and pins of its own, so this tree holds
only what the Pi does for it: one routes file under
`config/templates/traefik/dynamic/` (`media.yaml.tmpl`, `apps.yaml.tmpl`,
`personal.yaml.tmpl`), its forward-auth providers and any OpenID clients in
`access.yaml`, its monitors, a dashboard tile under Servers and another under
Updates, and the firewall rules and refusals that name its address. The two
halves meet in names: the router, the monitor and the sibling's Compose service
share one, the VM's address and `PI_LAN_IP`, `ADMIN_SUBNET` and `DOMAIN` are
spelled alike in both `.env` files, and its `COMPOSE_PROFILES` comes back here
as `MEDIA_PROFILES`, `APPS_PROFILES` or `PERSONAL_PROFILES`. `make validate`
compares each with a sibling checkout (invariant 16).

**DNS can have a standby.** It is optional, and off while `DNS_VIP` and
`STANDBY_LAN_IP` are empty: DHCP then advertises `${PI_LAN_IP}`, and nothing
covers DNS while this Pi's AdGuard is down. With it on, DHCP advertises one
resolver, `${DNS_VIP}`. keepalived holds it here while AdGuard, Unbound and the
clock pass their probes, and a Pi Zero 2 W at `${STANDBY_LAN_IP}` takes it when
they do not. The Zero runs a
separate repository, `selfhost-gateway-failover`: the same AdGuard and Unbound
at the same pins, with lean blocklists of its own. This Pi pushes its
rewrites, rules and clients there every 15 minutes, over HTTPS, trusting a
certificate the Zero made for itself. The standby covers DNS and
ad-blocking only. Traefik, WireGuard, the DMZ, Authentik and Squid stop with
this Pi, and the static consumers — DMZ hosts, VPN peers and Squid — stay on
`${PI_LAN_IP}` by decision. docs/07-standby.md is the runbook for both
repositories.

---

## 3. Invariants — do not break these

1. **No container gets `/var/run/docker.sock` directly.** Everything goes
   through `docker-socket-proxy` with `POST=0`, and its template refuses every
   container path but the list, `json` and `logs` (§5). If a new service needs
   Docker access, add it to `gw_socket` and set `DOCKER_HOST`. The exceptions
   are two proxies of their own, each with no network, answering one reader
   over a Unix socket on a volume the two alone mount: the admin dashboard's,
   `dashboard-socket-proxy`, which serves Homepage the container list and
   one-shot stats and nothing else, and Dozzle's, `dozzle-socket-proxy`,
   which serves Dozzle the reads it makes and refuses every write (§5).
   `validate.sh` fails any other service that mounts the socket or a
   directory above it, or that takes a proxy's mounts, Homepage's or Dozzle's
   by `volumes_from`, which hands it the socket all the same, and any
   `volumes_from` on Homepage. It fails a proxy environment that turns on
   `POST` or any endpoint Traefik and Vector do not call; `make smoke` sends
   the proxy a `POST`, which must be refused.
2. **Every Traefik HTTP router has exactly one chain.** No HTTP router may be
   defined without a `middlewares:` entry, and that entry is one `chain-*` from
   the file provider. See §4 for which. A TCP router takes TCP middlewares,
   which no chain is, and invariant 3 covers it. `validate.sh` enforces this
   for both file-provider routers and Compose labels, read as Traefik reads
   them: labels from Compose's merged model, every profile and any
   `compose.override.yaml` included, keys in any case, and the router Traefik
   makes for an enabled container that names none; files from every `.yaml`,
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
   own two routes, `authentik` and `authentik-outpost`, router by router.
   `validate.sh` enforces all three. It also holds `lan-only`, `home-only` and
   `admin-only` to the ranges `.env` gives them, and the CrowdSec plugin's
   `clientTrustedIPs` to `lan-only`'s, since a range widened behind a name
   passes every check of names.
4. **`config/templates/` is rendered; `config/static/` is not.** `render.sh`
   holds the single list of substitutable variables, and every consumer — the
   `config-render` container, `dmz-setup.sh`, `bouncer-setup.sh`,
   `failover-setup.sh`, `host-prep.sh` for the CrowdSec whitelist, `setup.sh`'s
   firewall step, `uptime-kuma.sh`, `lan-inventory.sh`, `validate.sh` — goes
   through it. The standby repository carries a copy of `render.sh` whose
   `VARS` and `is_secret` are its own, and `validate.sh` fails if anything else
   in it differs. Adding a `${VAR}` to a template requires adding it to `VARS`
   in `render.sh` *and* to the `config-render` environment if a container-side
   tree uses it. An unset variable fails the render rather than substituting
   empty; `validate.sh` proves both. Do not disable either check.
5. **Networks and volumes are external**, created by `host-prep.sh`. Never
   convert them to Compose-managed: `include:` merges unpredictably and shared
   state would then be owned by whichever stack started first. Each network
   also pins its bridge interface name, because `gateway.nft` accepts container
   traffic by interface name and Docker's generated `br-<hash>` changes every
   time a network is recreated. A service with no `networks:` key breaks this:
   Compose gives it the project default network, which is a bridge that
   `host-prep.sh` never made and the bridge check cannot see. Every service
   declares its networks, or `network_mode`. `validate.sh` reads Compose's
   merged model, every profile on, and fails a network or volume that is not
   external or that `host-prep.sh` does not create, that default network
   included.
6. **`userland-proxy: false`** in `/etc/docker/daemon.json` on the Pi and on
   every VM, whose own `host-prep.sh` sets it. Without it Docker may rewrite
   source addresses on published ports, which silently breaks `ipAllowList`
   and CrowdSec attribution here, and on a VM the firewall that admits its
   published ports from `${PI_LAN_IP}` alone.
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
   owns a separate `crowdsec` table holding every active ban, and Docker owns
   its iptables-nft tables. `gateway.nft` replaces only its own two tables, and
   so do `dmz-setup.sh`'s revert, which snapshots and restores those two alone,
   and `nftables.service`'s stop, through the drop-in `dmz-setup.sh` installs.
   `validate.sh` is a tripwire for this repository's own files, not a parser.
   It fails `flush` and `ruleset` as words apart by nothing but whitespace,
   quotes, backslashes, and a brace expansion's commas and braces, wherever a
   script's code holds them, a message included, with or without nft beside
   them. It reads each script under `scripts/` but itself, each `*.sh` under
   `config/` and the Makefile with comments, quotes, escapes and continuations
   taken away, but for a quote inside a quoted string, which is kept, as
   `python3 -c '...'` and `sh -c "..."` hold the words quoted apart. A newline
   counts as whitespace in quotes, a heredoc body, an array's list and a
   subshell, but not where it ends a command in the script's own code. A `#`
   starts a comment there where it begins a line or follows an unescaped blank
   or one of `;&|()<>` other than the `)` closing a `$(` or `$((`, outside
   quotes, `${...}` and a test's pattern; `$(...)`, `$((...))` and `((...))`
   end at the `)` that balances them; a heredoc body, to the first line that is
   its delimiter with quotes and backslashes removed, is read whole but for its
   quotes, comments included, since nft, Python or another shell may read it;
   and the word after a `[[ ]]` test's `=`, `==`, `!=` or `=~` is a pattern,
   and is not read unless it holds a `$(`. It fails the same words in an
   nftables file under `config/` outside comments and quoted strings, and any
   line in the drop-in but comments, `[Service]` and its two `ExecStop=`. A
   command built at run time, from a variable, printf or a `$'...'` escape, and
   one spelt to mislead the reader are left to review: among them a `case`
   pattern's `)` inside `$(...)`, a `#` straight after the `)` of a process
   substitution or an array's list, backticks, `<<` in a subscript or `$[...]`,
   a heredoc line continued onto its delimiter or a delimiter holding an
   escaped quote, and a comment between the words inside a heredoc or a quoted
   string, such as one in a Python list split over lines.
10. **One CrowdSec key per bouncer.** The Traefik plugin and the host bouncer
    have separate keys, so either can be revoked without disarming the other.
11. **A published container port is filtered in `forward`, never in `input`.**
    Docker DNATs it in prerouting, before the routing decision, so the packet is
    forwarded to the container and never terminates on the host. Only
    host-namespace services — wg-easy's UI, sshd — reach `input`. An access rule
    for a containerised service written in `input` reads as correct and enforces
    absolutely nothing; `validate.sh` asserts the DMZ's grants are in `forward`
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
    router forwards to; a router with none is listed under `unmonitored` with
    why. `validate.sh` fails a router in neither, and a monitor asking anything
    but its router's backend.
14. **Every `chain-personal` application admits `personal` alone, and nothing
    else reaches the personal VM.** `chain-personal` is `chain-household`'s
    composition, middleware for middleware, so the bindings are all that
    keep the household out of the couple's finances (§4). `validate.sh` fails
    `chain-personal` composed otherwise or missing; a `chain-personal` route
    whose application admits anything but the group `personal` alone, an
    unbound one included; any router that forwards to
    `${VM_PERSONAL_HOST}` on a chain other than `chain-personal` or
    `chain-admin`, which invariant 12 already holds to `gateway-admins`; and,
    for every OpenID client that returns to a `chain-personal` route or to the
    personal VM, or admits `personal` at all, an application bound to
    anything but `personal` alone, a grant other than `authorization_code`, a
    redirect URI matched by anything but `strict`, or one that no
    `chain-personal` router takes. `personal` itself is declared in
    `access.yaml`, is never the invitation's group, sits under no group, and
    no group sits under it: a binding admits the members of the bound group's
    descendants too, so either way round some group would pass the other's
    bindings. A parent can be set in the UI, so `make smoke` names a parent
    `personal` has there and `personal` among the ancestors of
    `gateway-admins` or of any group a household binding or the invitation
    names.
15. **Every VM is in every list of VMs.** `validate.sh`'s `vms` array
    (`VM_MEDIA_HOST`, `VM_APPS_HOST`, `VM_PERSONAL_HOST`) feeds every check
    that judges a VM — the address checks, the firewall walks, the recovery
    refusal, the CGNAT and `admin-only` checks — so a VM missing from it is
    one whose drops and refusals nothing proves while every check passes.
    `validate.sh` fails unless that array is exactly the `VM_*_HOST`
    variables `.env.example` defines and the VMs `dmz-setup.sh` insists are
    dotted quads before it loads the drops that name them. The other places a
    VM is named are proved by the checks that read them: `render.sh`'s `VARS`
    and `config-render`'s environment by the render, which fails a template
    variable missing from either (invariant 4); and, from the array,
    `gateway.nft`'s drop from sshd and wg-easy's API by the walk of `input`,
    its accept of Dozzle's bridge to their 7007 and 2375 by the walk of
    `forward`, and `recovery-refused`'s `ClientIP` list by the access check's
    probe. Each VM
    must also be a host on `LAN_SUBNET` at an address of its own, since
    `gateway.nft`, `recovery-refused` and `lan-only` meet it there alone, and
    the parity below finds a VM's monitors by its address.
16. **Each VM's routes, monitors, shared values and sign-ins agree with its own
    repository.** The sibling's side of the contract: every port it publishes is
    a short-syntax list item, `${VM_X_HOST}` or `${VM_X_HOST:?msg}` then
    `:HOST:CONTAINER`, and the set of host ports is exactly the set this tree
    routes, a Dozzle agent's apart: that one is named in `DOZZLE_REMOTE_AGENTS`
    exactly while its profile runs, with a port monitor that waits for the same
    profile, on Dozzle's release here and holding this `.env`'s pair; each
    monitor's key is a Compose service there, which runs under at most one
    profile, the monitor's; the monitor asks a port that service publishes, or
    the one whose network it shares, and the path its healthcheck asks on the
    container port that host port maps to, and so does Traefik's health check of
    the route, where it has one; every `https://<label>.${DOMAIN}` in a routed
    service's environment, Authentik's apart, is a host its router serves;
    `DOMAIN`, `PI_LAN_IP`, the VM's address and `ADMIN_SUBNET` hold the same
    values in both `.env` files, and its `COMPOSE_PROFILES` equals the copy
    here; and for the apps and personal VMs, each OpenID client that returns to
    one of its routes is the one the service there names by
    `<APP>_SSO_CLIENT_ID` and `_SECRET`, with the client's ID and this `.env`'s
    secret, endpoints and issuer under the client's own application, a return
    address and scopes the client allows. `validate.sh` compares all of it
    against `../selfhost-media`, `../selfhost-apps` and `../selfhost-personal`,
    or `MEDIA_REPO`, `APPS_REPO` and `PERSONAL_REPO`; a checkout that is absent,
    or has no `.env`, is a note saying what was not compared, never a pass.

---

## 4. Middleware chains

| Chain | Composition | Use for |
|---|---|---|
| `chain-internal` | headers, `lan-only`, compress | the LAN and VPN |
| `chain-recovery` | headers, `home-only`, compress | **the LAN alone**, the VMs refused: the recovery tools, which ask for no second factor — see below |
| `chain-authenticated` | CrowdSec, headers, `lan-only`, rate limit, compress, Authentik forward auth | the LAN and VPN, **and** a session |
| `chain-identity` | CrowdSec, headers, `lan-only`, compress | **Authentik only** — see below |
| `chain-admin` | headers, `admin-only`, compress, Authentik forward auth | the admin range or `WG_ADMIN_SUBNET`'s peers, **and** a session |
| `chain-status` | `chain-admin`'s, and `fonts-self` | **Uptime Kuma only**: `chain-admin`'s callers, with a policy that takes fonts from Kuma alone, its flags among them — see below |
| `chain-household` | headers, `lan-only`, compress, Authentik forward auth | the LAN and VPN, **and** a session, for the household's browser apps, each application unbound: Homarr, and the apps VM's utilities |
| `chain-personal` | headers, `lan-only`, compress, Authentik forward auth | the LAN and VPN, **and** a session **in the group `personal`**: the personal VM's apps, the couple's alone — see below |

Every chain carries an `ipAllowList`, so no router answers the internet
whatever the router forwards (invariant 3). `chain-public`, the one chain
without one, went with the decision to publish nothing (§5).

```mermaid
flowchart LR
  REQ(["a request from the LAN<br/>or a WireGuard peer"]) --> R{"which router?"}

  R -->|"dmz-api"| CAUTH
  R -->|"authentik,<br/>authentik-outpost"| CIDT
  R -->|"dmz-web, jellyfin, seerr,<br/>homarr-refused, security-txt"| CINT
  R -->|"dashboard, adguard, wireguard,<br/>recovery-refused"| CREC
  R -->|"pve, dozzle, homepage, qui-refused,<br/>dispatcharr-refused,<br/>every other media route"| CADM
  R -->|"status"| CSTAT
  R -->|"homarr, searxng, bentopdf,<br/>it-tools, cyberchef, privatebin,<br/>convertx, changedetection"| CHH
  R -->|"actual, ghostfolio, wallos,<br/>linkding, monica"| CPER

  subgraph TRIP["crowdsec first, as a tripwire for a caller from outside"]
    direction TB
    CAUTH["chain-authenticated<br/>crowdsec, security-headers, lan-only,<br/>rate-limit, compress, authentik"]
    CIDT["chain-identity<br/>the same, without rate-limit or authentik"]
  end

  subgraph POS["position is the credential — no crowdsec, deliberately"]
    direction TB
    CINT["chain-internal<br/>security-headers, lan-only, compress"]
    CREC["chain-recovery<br/>security-headers, home-only, compress"]
    CADM["chain-admin<br/>security-headers, admin-only, compress, authentik"]
    CSTAT["chain-status<br/>chain-admin's, and fonts-self"]
    CHH["chain-household<br/>security-headers, lan-only, compress, authentik"]
    CPER["chain-personal<br/>security-headers, lan-only, compress, authentik;<br/>each application admits personal alone"]
  end

  CAUTH --> LAN(["lan-only = ${LAN_SUBNET} + ${WG_SUBNET}"])
  CIDT --> LAN
  CINT --> LAN
  CHH --> LAN
  CPER --> LAN
  CREC --> HOME(["home-only = ${LAN_SUBNET}"])
  CADM --> ADM(["admin-only = ${ADMIN_SUBNET} + WG_ADMIN_SUBNET,<br/>or ${ADMIN_SUBNET} alone while that is empty"])
  CSTAT --> ADM
```

The order inside each chain is not presentation. `crowdsec` is the **first**
middleware on the two chains that carry it, so a source that already has a
decision is refused before the rate limiter, the header middleware and the
compressor have done any work on its behalf. With nothing published it inspects
only a caller from outside the trusted ranges — its `clientTrustedIPs` are
`lan-only`'s. Such a caller is a DMZ host, which `gateway.nft` lets reach
Traefik's 80 and 443, or the Pi's own: Uptime Kuma's certificate monitor
reaches `auth.${DOMAIN}` every minute from a `${DOCKER_SUBNET}` bridge address.
One from the internet through a forward put back on the router gets no further
than `gateway.nft`, which drops it before Traefik (invariant 3). The DMZ is not
whitelisted (§5), so CrowdSec can ban a DMZ host; the bridge addresses are, so
the Pi's own requests earn no decision; and `lan-only` refuses all of them
anyway. AppSec therefore stands in front of no backend here: what it yields is
alerts and bans. First is not free for a caller with no decision, though: the
plugin reads its body, up to `crowdsecAppsecBodyLimit` and twice over, and asks
AppSec before `lan-only` refuses it. That is the price of the tripwire, and the
body limit is what bounds it (§5). `chain-internal`, `chain-recovery` and
`chain-admin` put the `ipAllowList` second, immediately after the headers, for
the same reason. This
table listed CrowdSec last for two chains until the diagram was drawn against
`middlewares.yaml.tmpl` and disagreed with it.

`chain-internal` and `chain-recovery` deliberately omit CrowdSec: internal
ranges are whitelisted anyway, and banning yourself out of the recovery tools
is a bad failure mode.

**Recovery tools are on `chain-recovery`, not `chain-admin`.** Traefik's
dashboard, AdGuard and wg-easy must remain reachable when Authentik is down —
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
consequence explicit: every consumer appliance on the LAN — a television, a
robot vacuum, a guest's phone, everything behind a bridged access point — was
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
measured behind Traefik v3.7.13 over HTTP/2, with a rebuild of Homarr
v2.1.2's application (its image does not pull here), a signed-in browser with
a cold cache sent 64 to 65 requests within a second for a board of 19 items,
and that limit answered 4 to 8 of them 429, script chunks among them, in each
of three runs, so the board's own fetches never ran; without it, 85 requests,
none refused. Like `chain-admin` and `chain-internal` it carries no CrowdSec:
`lan-only` refuses every caller it would judge. `validate.sh` fails it without
`authentik`, without `lan-only`'s range alone, or with `rate-limit`.

Since 2026-10-09 it also carries the apps VM's seven utilities — SearXNG,
BentoPDF, IT-Tools, CyberChef, PrivateBin, ConvertX and changedetection.io —
whose applications are unbound, as Homarr's forward-auth application is: they
are the whole household's, so anyone who can sign in passes. Most have no
sign-in of their own (ConvertX's local account and changedetection.io's
optional password aside), so forward auth is the only thing between them and
every appliance on the LAN, and `chain-internal`, which has none, would hand
a television a search engine and a PDF toolkit. Several are single-page apps,
and a single-page app's first load is the burst `chain-authenticated`'s rate
limit answered 429 for Homarr; these were not measured, so that is the reason
by kind, not by run. So "household apps" on this chain no longer means
"apps that sign in through Authentik themselves": it means the household's
browser apps, unbound. A route here whose application gains a binding is
narrower than the chain says, and one that should be the couple's alone does
not belong here at all (below).

`chain-personal` is the couple's: the personal VM's Actual Budget,
Ghostfolio, Wallos, linkding and Monica. Its composition is
`chain-household`'s, for the same reasons — the couple use them from their
own devices and peers, in a browser, through forward auth, with no rate limit
— and what narrows it is not here but in `access.yaml`, where every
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
default address, called with none in `dist/assets/index-KKUg83qb.js` at
2.5.9), and no browser here reaches jsDelivr. So Kuma is built here
(`images/uptime-kuma`, §5) with that address made its own
`/assets/TwemojiCountryFlags.woff2`, the copy upstream's image carries in
`node_modules`, and the policy stays as the guard: a font from anywhere
else is refused before it is asked for. Verified on 2026-11-03 in Chromium
with Windows's emoji drawing simulated, through Traefik v3.7.17: upstream's
image had its font refused, with nothing sent, and asked jsDelivr on Kuma's
own port; the image built here drew its flags from Kuma, no other host
asked and nothing refused. `validate.sh` fails the `status` router on any
other chain, and `chain-status` unless it is `chain-admin`'s composition and
that policy.

`chain-identity` exists because Authentik serves the login page every
protected route redirects to, so it cannot sit behind its own forward auth.
Every household device signs in there — Jellyfin's and Homarr's single sign-on
included — so it admits `lan-only`, not `admin-only`, and the server-side
code exchanges arrive from the VMs, inside `${LAN_SUBNET}`: Jellyfin's and
Homarr's from `${VM_MEDIA_HOST}`, and Actual's, Ghostfolio's, Wallos's and
linkding's from `${VM_PERSONAL_HOST}`. It applies to exactly two routes —
`auth.${DOMAIN}` and the `/outpost.goauthentik.io/` prefix on every name one
label below `${DOMAIN}` — and validation fails it on any other router, and
the outpost's router on a rule that may answer a path outside that prefix.
Before this existed, those two routers had no chain at all, which is how an
invariant is broken quietly.
It carries no rate limit, for the reason `chain-household` carries none:
behind Traefik v3.7.13 over HTTP/2, Authentik 2026.8.3's sign-in page on a
cold cache sent 89 requests within 0.4 s, and `rate-limit` answered 30 or 31
of them 429, script chunks among them, in each of three runs, so the form
never drew and no one could sign in until a reload found the rest cached;
without it, 94 requests, none refused, and the form drew each time.
`validate.sh` fails it with `rate-limit`.

---

## 5. Decisions already made — do not silently revert

| Decision | Rationale | What a naive change would break |
|---|---|---|
| **Nothing is public but WireGuard.** The router forwards `${WG_PORT}/udp` alone; the DMZ's hosts, Authentik and every other route answer the LAN and WireGuard peers only, a peer through Traefik alone | Every service here has a household audience that WireGuard already reaches, with a key held on the device; a public route adds an attack surface and a login page to the internet for no one who could not use the tunnel. WireGuard answers nothing to a packet it cannot authenticate, so the internet sees no service at all | Forwarding 80/443 again publishes nothing by itself — invariant 3 and `gateway.nft`'s drop stop it — but a route put on a chain without an allowlist would then be live: publishing anything is a reversal of this row, not an edit |
| **A new WireGuard handshake comes from `GEO_ALLOW`'s countries alone** (`AU` by default), the private ranges, and never over IPv6; **fails open** to every country until a list loads | Asked for by the owner on 2026-10-07, Australia only. WireGuard is silent to anything it cannot authenticate, so the geoblock hides nothing a scanner could see; it narrows where a stolen peer key, or a flaw in the handshake, can be used from, and an Australian VPS still passes (docs/03-security.md). `geo.nft`, rendered only with `GEO_ALLOW` set, declares `geo_allow` as `0.0.0.0/0` and one chain, `geo_input`, which `input` jumps to below `ct state established` and above WireGuard's accept, so a list that changes cuts no tunnel. `geo-allow.sh` fills the set from DB-IP's IP to Country Lite (monthly, CC BY 4.0, attribution in docs/03-security.md) in one `nft -f` transaction, kept under `/var/lib/gateway-geo` with its checksum, the download beside it. Every ruleset load resets the set, so `gateway-geo-restore.service` (`WantedBy=` and `PartOf=nftables.service`, `ReloadPropagatedFrom=`, `RemainAfterExit=`) and `dmz-setup.sh` after `keep` put it back. Fail-open is chosen: a DB-IP outage or a broken file costs the geoblock, never the household's tunnel. A list naming no address for a country, a changed format, a `/0`, or one under half the last for the same countries is refused and the last kept (`make geo FORCE=1` overrides the last). `gateway-geo.timer` runs weekly, downloading only for a month not yet loaded, reports to a push monitor, and fails, alerting, with nothing to fall back on or a list whose month began more than 45 days ago. The private ranges are the LAN's own handshakes through NAT loopback. IPv6 is dropped there because the list places none and §5's IPv6 row keeps it off; `validate.sh` reads that rule as written, since its walks are IPv4's. Run, not read, in network namespaces against lists written in DB-IP's form: datagrams to `${WG_PORT}` passed from every source before a list loaded, and after it from the listed countries, the private ranges and the LAN alone, while a flow up before the load kept passing; a ruleset reload admitted every country until `--cached` put the list back; `dmz-setup.sh`'s rollback snapshot of a loaded set loaded again and restored it exactly. The restore unit, as `schedule.sh` writes it, ran under a systemd 255 user manager beside a stand-in `nftables.service`: start, restart, reload, try-restart and stop-then-start each left the list loaded, and the same unit without `WantedBy=`'s link, `PartOf=`, `ReloadPropagatedFrom=` or `RemainAfterExit=` left every country admitted after a start, a restart, a reload and a reload respectively. Without `RemainAfterExit=` a restart still restores it, the start half pulling it in again; it is the reload that passes an inactive unit by | Moving the jump above `ct state established` cuts every tunnel when the list changes; moving it below WireGuard's accept makes it decide nothing, which `make validate` fails. Declaring the set empty, or failing closed, turns a DB-IP outage, a format change or a first boot into a household with no VPN, and only the LAN could fix it. Dropping the private exemption refuses the LAN's own handshakes through `WG_HOST`. A traveller whose country is not listed is refused by design: adding it is `make geo` before leaving, never from abroad |
| **security.txt (RFC 9116) at `/.well-known/security.txt` on `${DOMAIN}` and `www.${DOMAIN}` alone**, rendered from `SECURITY_CONTACT` and `SECURITY_EXPIRES` and served by **busybox `httpd` 1.38.0**, as nobody, read-only, from the rendered **directory** | Asked for by the owner on 2026-10-07. The contact stays in `.env`, never in the repository. Traefik serves no file of its own, so a container must: busybox's `httpd`, 0.9 MB, with nothing to execute, maps `.txt` to `text/plain; charset=utf-8` from the one file it writes to its tmpfs at start, which RFC 9116 requires, and answers 404 for every other path and 400 for a traversal (run). The directory is mounted, not the file, because `render.sh` replaces a file by renaming it: run against the real Compose file, each render was served at once, with nothing restarted. The apex and `www` are where a reader asks, and a path on every host would answer on the admin routes' hosts from a looser chain, which the access check refuses; on `chain-internal`, as `www` is, it reaches the LAN and the peers like every route here, so nobody outside. On 2026-10-16 the docs stopped promising the apex: nothing gives `${DOMAIN}` itself an address, since AdGuard's `*.<domain>` rewrite does not match it and the public zone has none, so `www` is where it answers. A rewrite of the apex was weighed and left: the standby seeds the wildcard alone (its `adguard-setup.sh`), and `standby-sync.sh`'s guard checks the wildcard alone. Routed through `traefik:v3.7.13` reading the container's own labels: the file on both names, as `text/plain;charset=utf-8` over HTTP/2, `www`'s other paths still the site's, and 403 outside `lan-only`. No `Canonical`, since a reader distrusts a copy fetched from anywhere one does not name, and the copy published where the domain is public is the one that matters; no signature without a key. `make validate` fails an expiry passed and notes one within 30 days or beyond a year; `make smoke` fails one within 14 | Mounting the file instead of its directory keeps serving the render before the last until a restart. Widening the router to every host fails `make validate`. A placeholder contact fails it too, and an `Expires` left to lapse makes the file stale for every reader, which is why `make smoke` fails two weeks ahead |
| **Two zones.** `${DOMAIN}` is private: AdGuard answers every name in it and publicly it holds no address records. `${WG_HOST}` sits in a public zone of its own and is the only public record | A public wildcard pointed the internet at a gateway that now serves it nothing; the only thing it still did was confirm each name existed. The wildcard certificate needs the zone on Cloudflare for DNS-01, never an address record | A `${WG_HOST}` inside `${DOMAIN}` needs the public record the zone exists not to have; `validate.sh` refuses it and `make smoke` fails a private zone that resolves publicly |
| **`${WG_HOST}`'s A record is kept by favonia/cloudflare-ddns 1.18.0**, optional, with **a token of its own** on `${WG_HOST}`'s zone, `PROXIED "false"`, IPv4 alone, unprivileged on a read-only root, from **a bridge of its own that reaches public HTTPS and DNS alone** | **Decided by the owner on 2026-10-03 (D2): the WAN address is dynamic**, so the record goes stale at the next lease while every check at home passes (§7.17). **Choice.** Two updaters were read at the tag each would be pinned at. timothymiller/cloudflare-ddns 2.2.0 lists the record on every cycle and resets its proxy status, and its TTL unless that is automatic (`src/cloudflare.rs` L303, L413-L417), but its Docker tag is not a pin: `image.yml` L48 re-pushes the `Cargo.toml` version from every push to master, and the image under `timothyjmiller/cloudflare-ddns:2.2.0` carries revision `7c6d5b4`, master on 2026-09-12, 21 commits past the `v2.2.0` tag (`6cb1e0c`), observed. It also runs as root by default and checks nothing in the trace it reads but the address. favonia's semver tags are built on a release alone (`.github/workflows/build.yaml` L8, L92), the image's revision label is the `v1.18.0` commit (`b475e7a`), it publishes linux/arm64 among eight platforms, and runs as 1000:1000 from scratch, writing nothing. 1.18.0 (2026-10-23) is a security release, built with Go 1.27.3, which rejects the compromised eMudhra keys; what this stack runs, its detection, record handling and settings, is 1.17.1's line for line, and its one change in behaviour, exit status 1 for failed `@once` work and a failed `DELETE_ON_STOP` cleanup, is for settings not made here (run against both, §7l). **Detection.** `cloudflare.trace` asks `/cdn-cgi/trace` at api.cloudflare.com, www.cloudflare.com and connectivity.cloudflareclient.com over IPv4 alone (`internal/provider/protocol/split_dialer.go` L29) and takes the first answer that passes: its `h` must be the host asked, `warp` not `on`, and the address outside Cloudflare's ranges (`cloudflare_trace.go` L165, L184, L217). The party trusted with the address is the one that holds the record; no third-party echo service. It does accept a private or CGNAT address as global (`internal/ipnet/ipnet.go` L107-L130); under CGNAT no inbound WireGuard works anyway. **Scope.** It lists and writes `A` records named exactly `IP4_DOMAINS` and nothing else (`internal/api/cloudflare_records.go` L259), so `${WG_HOST}`'s record and its duplicates are all it touches. It reads that name as UTS #46 maps it, case folded, a full-width letter or dot made ASCII, a final dot or an empty final `xn--` label dropped without a word, and leading or further final dots with a notice (`internal/domain/domain.go`, observed), so `validate.sh` holds `WG_HOST` to labels of ASCII letters, digits and inner hyphens with a final dot at most, which the mapping changes only in case, and reads it folded when it refuses one inside `${DOMAIN}`. A Cloudflare token cannot be narrower than a zone, so the token is `Zone:DNS:Edit` and `Zone:Zone:Read` on `${WG_HOST}`'s zone: the zone lookup is `GET /zones?name=` (`listZoneMeta`, L114, observed), which Cloudflare's schema grants to `Zone Zone Read` alone (cloudflare/api-schemas `openapi.json`, not checked against Cloudflare itself). Never `CF_DNS_API_TOKEN`: one token would give each container the other's zone, and revoking it would stop both. **Proxy status and TTL are fallbacks at this tag, not rules**: a record it creates is DNS-only at automatic TTL, while one that exists keeps its own (`internal/setter/setter.go` L130-L143), and a difference is only logged (`cloudflare_records.go` L59). Observed against a stand-in API: a proxied record moved to a new address was written back with `"proxied":true`. So no candidate both forces DNS-only and can be pinned; this one never makes a record proxied, `validate.sh` refuses any `PROXIED` but `"false"`, and `make smoke` fails a proxied `${WG_HOST}`. **Guard.** Profile `ddns`, named by `COMPOSE_PROFILES` in `.env` together with `CF_DDNS_API_TOKEN`, both or neither, and nothing but `ddns` there. Compose leaves a container running when its profile is switched off, through `up -d` and `down` alike (Compose v5.3.1, observed), so the stack step removes it. **Egress.** `gw_ddns`, with no other member. Docker's embedded DNS forwards from the container's own namespace (moby docker-v29.8.1 `daemon/libnetwork/resolver.go` L483-L499), so its lookups cross the bridge too; `gateway.nft` drops every private destination from it, accepts 443 and 53 out of `${LAN_IF}`, and drops the rest, above the VPN and bridge accepts, and `validate.sh` walks all three, for every protocol number and every interface out. Into it, as into every bridge, `forward` admits from outside the bridges only what Docker DNAT'd, and the updater publishes nothing (the row on what `forward` admits into the container bridges, below). The walk reads what the updater must reach as connections it addressed itself, never DNAT'd, and what it must not reach as either, since a connection to a port published on the host's address is DNAT'd onto another bridge. Its first cycle runs as the stack step starts it, and the next five minutes later. The rules and `gw_ddns` do not depend on the token, so the first reload after they arrive loads them whether or not it turns the updater on; when it does turn it on, that first cycle ran before them and reached nothing, so the firewall step restarts the updater whenever it loads a ruleset (`setup.sh` `step_firewall`). On a later reload that turns it on, the rules are loaded already and its first cycle succeeds. **Watch.** Nothing on `gw_ddns` reaches Uptime Kuma, and a push token is derived from the password, which Compose cannot compute, so the updater does not push. Kuma asks `1.1.1.1` for `${WG_HOST}` instead, and `validate.sh` requires that monitor while the updater runs; `make smoke` reads the updater's log for the address it last set and whether its newest cycle finished. **Hardening.** User `65534:65534` exactly, not the image's 1000:1000, which on Raspberry Pi OS is the first login account; `validate.sh` compares the whole string, since a uid read as text passes `00` or `0000`, which Docker runs as root (observed); no capability; `DELETE_ON_STOP "false"`. The token is in its environment, readable through container inspect, the class `CF_DNS_API_TOKEN` in Traefik's is in already: Compose refuses an environment-sourced secret in a read-only service ("`file` is the sole supported option", observed) | Reusing `CF_DNS_API_TOKEN` hands the updater the private zone's `_acme-challenge` and Traefik the public zone. A proxied `PROXIED` makes a new record proxied, which WireGuard cannot cross, and nothing then puts it back. Moving to timothymiller "to force DNS-only" trades it for a tag that moves under the pin. On `gw_edge` it would reach wg-easy's login and every routed service. `DELETE_ON_STOP` on deletes `${WG_HOST}` at every `make down`; `QUIET` on blinds `make smoke`. Without the stack step's removal, a cleared token leaves the updater running with it. Without the firewall step's restart, a reload that turns it on and loads its rules in the same run fails its own `make smoke` on the updater's first cycle |
| **Every Authentik login presents a second factor**, by the blueprint in `config/static/authentik/blueprints/` | Authentik's default flow skips its MFA stage for anyone without a device, which made the second factor optional per account. The blueprint sets that stage to force enrolment of a passkey or TOTP; mounted, it is versioned rather than clicked. Verified on 2026.8.3: a first login is made to enrol before it completes. The stage's settings are only half of it, so the comparison also reads what decides whether it runs: the brand that answers for `auth.${DOMAIN}` must sign people in through `default-authentication-flow`, which `require-mfa.yaml` now states because upstream's brand blueprint sets it once; that flow must run the stage before any login stage; and every policy on the flow or its stages must be the one upstream's own blueprint in the image binds there, compared by name and the hash of its code. Before, a deleted binding, a policy edited to `return False` or a brand pointed at another flow each left every login without a second factor while `--check` passed. Each was made on 2026.8.3 and named; the apply restored the brand, the binding and the code, and named for removal by hand a deny policy bound to the stage. The stage's `last_auth_threshold` is stated as `seconds=0` and judged as well as compared, as `not_configured_action` is: above zero, a browser that presented a factor within it skips the stage on a cookie (`stages/authenticator_validate/stage.py:368-414` at 2026.8.5), and nothing read it while `make smoke` reported a second factor for every login. Not applied to Authentik here: the comparison was driven with live states built from the declaration, and the entry validates against 2026.8.3's `blueprints/schema.json` | An edit in the UI stands until the file changes, because Authentik re-applies a blueprint only on a new hash; `make smoke` reads the live stage with the rest of what the blueprints declare, and `make reload` applies them again. An extra policy binding is never removed by an apply, so `make smoke` names it until someone does |
| **Authentik is declared in blueprints**, `access.yaml`, `enrollment.yaml` and `require-mfa.yaml`, and converged by `scripts/authentik-blueprints.sh` on every install and reload | Clicked together, the providers, bindings and outpost were state no file recorded, lost on a rebuild and unreviewable. The worker applies a blueprint only on its first sight of the file and after the file changes, so what the files read from the worker's environment - `DOMAIN` in every host, the OpenID clients' secrets - reached nothing on a change, and an edit in the UI stood. The script reads Authentik back, compares it with the files as they resolve against `.env`, and applies only the ones that differ; `make smoke` runs the comparison daily. The worker's file watcher is not relied on: at 2026.8.3 neither a changed nor a new file under `/blueprints` was acted on within minutes, from the host or inside the container | Editing in the UI instead lasts until the next reload. Applying on every reload instead costs minutes each time (below) |
| `authentik-blueprints.sh` holds **every OpenID client by its provider's name**, and names a live OpenID provider no blueprint declares | It held one: the last `oauth2provider` it read in `access.yaml` was the client, and it read back only the provider named `Jellyfin`, so a second client would have had Jellyfin's comparison, `validate.sh`'s Jellyfin checks and the media parity check read its redirect URI and bindings. Now the declared and the live state each map a provider's name to its client, every client is compared on the same keys, its secret by hash and named by the `.env` variable its `!Env` reads, and the profile-scope rules (`profile_drift()`) and `validate.sh`'s Jellyfin checks read Jellyfin's by name. Every live OAuth2 provider but the forward-auth ones is read, so one made in the UI is named until it is deleted there or declared: an apply never deletes one. A proxy provider is an OAuth2 provider in Authentik's models (`providers/proxy/models.py`), so the read leaves out every one the forward-auth comparison reads. Proved without Authentik, on a live state built from the declaration: nothing differed, and a missing Jellyfin provider, a changed secret, a removed binding and another redirect URI were each named in the words the single-client comparison used; an undeclared provider was named. Then against Authentik 2026.8.3 with the blueprints applied: reading every OAuth2 provider named all eighteen forward-auth providers as undeclared OpenID clients, so the converge never finished clean; with them left out it did, `--check` passed, and an OpenID provider made in the shell, Homarr's `gateway-admins` binding removed and its secret changed were each named, the last two put back by a converge | Reading one provider by name again leaves every other client unchecked, and a second `oauth2provider` in `access.yaml` would replace Jellyfin's in every check |
| A blueprint's **`!KeyOf` names only an entry above it**, and `--expected`, so `make validate` and the `authentik` step, refuses one that does not | Authentik resolves `!KeyOf` only to an entry it has already applied in that run, walking the file in order, and otherwise refuses the whole file (`KeyOf.resolve` in `blueprints/v1/common.py`, `_apply_models` in `blueprints/v1/importer.py` at 2026.8.5; read, not run here). Nothing here read the order, so Homarr's forward-auth provider, first placed in a section below the outpost that lists it, would have passed every check and been refused by the Pi's next apply. Shown failing: the `dmz` section moved below `outpost` | A forward reference passes `make validate` and fails the `authentik` step on the Pi, with every change in the file held back |
| **The `authentik` step waits on progress, not a clock** | A first start runs some 780 migrations: measured on an x86 test host, the table went from 0 to 777 between 30 s and 126 s, the server turned healthy at 133 s and the worker at 167 s. On a Pi 4 it had 341 applied at three minutes and all 777 by eleven. A fixed timeout is too short there and far too long for a crash. The step reads the migration count and Authentik's own state every ten seconds, reports each minute, and stops, with the log lines that say why, at the first sign it will not arrive: a container gone or stopped, two restarts, or ten minutes without a change (`STALL_TIMEOUT`). A command that is not one, and a worker given the wrong database password, both restart in a loop and were caught within a minute. Every probe is bounded and time is wall-clock, because `ak shell` against a database that accepts and never answers waits for ever, which a paused Postgres reproduced | A fixed fifteen minutes can fail a slow first start, and lets a crash loop cost a quarter of an hour. An unbounded probe hangs the install, and every `make smoke` after it |
| **A docker command under `timeout` gets its stdin from `/dev/null` or a pipe**, never the terminal | `timeout` runs its command outside the terminal's foreground process group, and `docker compose exec`, `docker compose run` and `docker exec -i` read stdin. From a terminal, which is how `setup.sh` runs, such a command is stopped by SIGTTIN when it reads, and lasts until `timeout` kills it: on a Pi every Authentik probe took its whole 190 s, printed bash's `Killed` report, and read as a database that was not answering. Kuma's readiness probe could never pass. The same calls from systemd, which has no terminal, and from a test harness without one, were instant, which is how it shipped. Reproduced under `script`: 20 s and exit 137 against 0 s with `</dev/null`. `validate.sh` fails any such call left reading the terminal | Dropping the redirect passes every test run without a terminal, and hangs every install that has one |
| **`gateway-admins` gates every `chain-admin` application**, and `akadmin` joins it once, when the blueprint creates the group | An application with no binding admits every authenticated user (`empty_result = True` in the policy engine), and once invitations exist every household member is one, inside `admin-only` whenever they are on WireGuard. Tested at 2026.8.3: a `jellyfin-users` member was refused Sonarr and admitted to the unbound DMZ API and to Jellyfin; `akadmin` was admitted to Sonarr and Proxmox and refused Jellyfin. `state: created` leaves later membership to the UI; the `!If` keeps a deleted `akadmin` from failing the blueprint, which Authentik validates even for an entry it skips. A group binding also admits the members of every group below the bound one (`User.all_groups`, `core/models.py:416-418` at 2026.8.5), and a group's parents can be set from a blueprint or the UI: observed at 2026.8.3, a `jellyfin-users` member was admitted to Proxmox, Sonarr and Dozzle once `jellyfin-users` had `gateway-admins` as a parent, and the comparison saw nothing. Now `validate.sh` fails a household group at or under `gateway-admins`, and `make smoke` one put there in the UI. The bindings are read as Authentik reads them: negated, disabled or deleted, and however the application is named. An application's bindings live in `access.yaml` beside it, the file a differing comparison applies; one in another blueprint, or bound only under a condition, is refused rather than guessed at | Removing a binding, or binding a household group, gives the household the \*arrs, Proxmox and Dozzle's logs, where Dozzle has no login of its own. So does giving a household group a parent under `gateway-admins` "to organise the groups", with every binding still reading `gateway-admins` alone |
| **`personal` gates every `chain-personal` application and the personal VM's four OpenID clients**; it is **given by hand, never by an invitation**, and **no administrator is in it** unless added by hand as each partner is | Decided on 2026-10-09, with the personal VM. The couple's budget, investments, subscriptions, bookmarks and contacts are theirs, not the household's, and every invitation lands in `jellyfin-users`, so a group of their own is the only binding that keeps an invited member out; unbound, or bound to `jellyfin-users`, every invitee passes. By hand, because an invitation that granted it would open the finances to whoever held a leaked or forwarded link, and the couple are two accounts that rarely change: each partner joins by invitation like anyone, then is added under Directory, Groups, `personal`. Not `akadmin`, nor `gateway-admins`: administering the network is no reason to read the budget, and an administrator who is one of the couple is added like the other partner. The blueprint declares the group with no users, so an apply never changes who is in it, and with no parents. It sits under no group and holds none, because a binding admits the members of the bound group's descendants (`User.all_groups`, the row above): under `gateway-admins` the couple would pass every admin route, and any group under it would pass the couple's. The same group decides Wallos's shared-account claim (the OpenID row below). `make validate` fails the group missing, the invitation's group set to it, a parent on it, and any group under it (invariant 14); `make smoke`, through `authentik-blueprints.sh`, whose live read now lists `personal` with the other three groups, names a parent given to it in the UI and `personal` among the ancestors of `gateway-admins` or of any group a household binding or the invitation names. Run on scratch copies, not against Authentik: each of those `make validate` failures was made and caught; the comparison in `authentik-blueprints.sh`, driven with a live state built from the declaration, found nothing in the declared state and named `personal` under `gateway-admins`, `jellyfin-users` under `personal`, `gateway-admins` under `personal`, and a live read without `personal` in its group list ("group personal does not exist", the drift every run would otherwise have shown). Authentik's image could not be pulled here, so nothing was applied to 2026.8.3 | Binding the couple's apps to `jellyfin-users`, or to nothing, gives every invited member the budget; granting `personal` by invitation does the same through one leaked link. Putting `personal` under `gateway-admins` "to tidy the groups" gives the couple every admin route, and the reverse gives the administrators the finances. The admin dashboard's Actual Budget tile answers an administrator outside `personal` with Authentik's refusal, by design: adding them to make it open is a decision about who reads the budget, not a fix |
| **One provider per host**, in *forward auth (single application)* mode, not one for the domain | A domain provider sets its session cookie on `${DOMAIN}`, which every name then receives - the DMZ's `www` and Jellyfin included - so a compromised DMZ host could replay an administrator's session. Per host, each cookie stays on its host, and a host with no provider answers 404 from the outpost (observed), closed rather than open | Switching to a domain provider "to add a route without editing access.yaml" shares every administrator's session with the least trusted hosts |
| Every provider states **no unauthenticated paths, no cookie domain and no sign-in flow of its own**, and `--check` fails any it finds | The outpost answers 200 with no session for a path matching a forward-single provider's `skip_path_regex`, honours `cookie_domain` in every mode, and a provider's `authentication_flow` replaces the brand's (`src/outpost/proxy/application/handlers/forward.rs:117-119` and `src/outpost/proxy/allowlist.rs`, `src/outpost/proxy/mod.rs:243-247`, `authentik/policies/views.py:94-95` at 2026.8.5). No blueprint set them and nothing read them, and the importer updates partially, so an "Unauthenticated Paths" of `.*` on Dozzle passed `make smoke` and survived every reload. Now the anchor states them, an apply resets them, `--check` fails a value whatever a blueprint says, and `make validate` fails a blueprint that sets one. On 2026.8.3 each, set on a provider, was named and reset | Declaring a skip path "for one API client" is the path-split exemption the row above rejects, and `--check` keeps failing it |
| **The outpost is never sent `Authorization`**: the `authentik` middleware's `authRequestHeaders` names the session cookie and `User-Agent` alone, and the outpost router leaves out `/outpost.goauthentik.io/auth/`. `intercept_header_auth` stays off | The 2026.8.5 outpost signs in an `Authorization` header, Bearer or a Basic app password through the `client_credentials` grant, which runs no flow and so no second factor, whatever `intercept_header_auth` says (`src/outpost/proxy/auth.rs:226-269`; the flag only picks a 401 over the sign-in redirect, `src/outpost/proxy/application/handlers/mod.rs:149-157`). Forward auth sent the client's header, and the outpost router handed a client the forward-auth endpoints directly; run on 2026.8.3 behind Traefik v3.7.13, an app password reached a chain-admin backend as its owner either way, and each now ends at the sign-in redirect. The application still receives the header from the request, which the \*arrs' and Proxmox's own logins need; the flag stays off as upstream advises for them | An empty `authRequestHeaders` sends every header; adding `Authorization` to it, or `/auth/` back to the outpost router, reopens a sign-in without the second factor to anyone holding an app password, which any user can make. `make validate` fails all three |
| The embedded outpost's **`authentik_host` is set** by `access.yaml` | With it empty, the embedded outpost at 2026.8.3 redirected the browser to `http://localhost/application/o/authorize/` (observed), whatever `AUTHENTIK_WEB__BASE_URL` says | Clearing it breaks every forward-auth sign-in while every check of the routes still passes |
| **Invitations replace Wizarr**: `make invite` makes a single-use, expiring link to `household-enrollment` | Wizarr made local Jellyfin accounts, with passwords of their own and no second factor, outside Authentik. The flow refuses anyone without a valid invitation, writes the account into `jellyfin-users` alone, holds the password to the default password-change policy, and runs the shared MFA stage before the login stage, so no session exists without a second factor. Tested: no invitation, an expired one and a spent one were refused; a weak password was refused. Every policy on the flow or its stages is compared too, and any is a fault: a policy that skips the invitation stage skips it for everyone. An invitation never grants `personal`: `make validate` fails the flow's group set to it, and `make invite` says the group is given by hand (the row on `personal`, above) | Letting the flow continue without an invitation, or making it the brand's enrollment flow, opens sign-up to anyone who reaches `auth.${DOMAIN}`. Pointing it at `personal` hands the couple's finances to whoever holds a leaked link |
| **Jellyfin knows an SSO account as `sso-<username>`**, and an invitee's username is **lower-case and unique ignoring case** | selfhost-media's SSO plugin signs `preferred_username` in as whichever Jellyfin account bears that name, ignoring case (`GetUserByName` compares `ToUpperInvariant`), and links the two for good. With the bare username, an invitee who typed `Alex` beside `alex`, or the name of the local administrator selfhost-media keeps for a lost device, signed in as that account. Jellyfin's client now has a profile scope of its own, upstream's code verbatim, comment included, with the prefix on its `preferred_username` line, compared by the hash of its code; `household-enrollment` refuses a username outside `[a-z0-9][a-z0-9._-]{0,39}` or equal to an existing one ignoring case; and `--check` names usernames that differ only in case, which only an administrator can now make. The converge and `--check` also judge the declaration (`profile_drift()` in `authentik-blueprints.sh`), so a fault in it stops the `authentik` step: the client must list that scope and no other profile scope, since Authentik merges every profile scope a client lists, ordered by scope name alone (`providers/oauth2/views/userinfo.py` at 2026.8.5), so a second one may decide the claim; and the copy's `preferred_username` line, found by its key however that is quoted, must put `"sso-" + ` before its value. `--check` also holds the copy to upstream's as Authentik runs it, the row managed as `goauthentik.io/providers/oauth2/scope-profile`, and names the lines that differ: the `preferred_username` line must be upstream's with `"sso-" + ` inserted after its colon and upstream's own spacing, and the rest must hash the same with only line endings and trailing whitespace set aside, since a comment or an indentation upstream changes is still a change to copy. The row, not the image's `blueprints/system/providers-oauth2.yaml`, because `--check` already reads Authentik's models in the worker and the row is the code that runs. It is rewritten from that file as the worker starts on an image whose file changed (`blueprints_discovery`, sent on start-up) and on every apply of `access.yaml`, whose meta entry applies that blueprint whatever its hash (observed: a crafted row was put back), so until one of those `--check` still reads the previous version's, and an edit to the managed row through the API, which Authentik permits, is named as upstream's. A converge does not stop on that comparison, since only an edit to `access.yaml` follows upstream; `make smoke` names it. On 2026.8.3: `Akadmin`, and a username differing from an existing one only in case, were refused, and the scope gave `sso-` and the username as typed. Its first comparison named upstream's three comment lines, which the copy had dropped; restored, `--check` passed, and a worker started on a `providers-oauth2.yaml` with one line changed rewrote the row and was named. A second profile scope on the client, and a copy that dropped the prefix to match an upstream line re-spelt without its space, each failed the converge and `--check`. Depends on selfhost-media, which this checkout cannot see: its plugin must read `preferred_username` (the plugin's default `DefaultUsernameClaim`), and no local Jellyfin account may be named `sso-` anything | Mapping the bare username again hands an invitee whichever Jellyfin account their chosen name matches, the local administrator included. Relaxing the enrollment rule to mixed case or Unicode lets two names that Python and .NET case differently through |
| An apply **detaches the embedded outpost's providers inside its own transaction**, and runs in the live worker | Each save of a provider an outpost serves rebuilds that outpost's permissions for every provider, and queues the worker another rebuild. Applying `access.yaml` with `ak apply_blueprint` took 9½ minutes and then died of a deadlock against those queued rebuilds (observed); detached, the file applies in about a minute and the three together in under two, four times in a row with the worker running. The outpost is never seen empty, because `access.yaml` reattaches the providers before the commit. Stopping the worker instead avoided the deadlock but lost applies it had queued on a first start: `Default - Brand` stayed unapplied until the hourly discovery. A deadlock still comes when the worker is busy with the same rows: twice in a row on a test host where its file watcher had just acted on an edit to `access.yaml`, and twice in a row right after a first start, against the outpost permission rebuilds the worker's own first pass had queued (Postgres logged both sides deleting from `guardian_rolemodelpermission`); a converge a minute later applied cleanly. It is an `OperationalError`, which the importer does not catch (`_save_with_retry` and `apply` catch `IntegrityError` alone at 2026.8.5), so the apply now names it and is tried twice more, a minute apart, where before `ak shell` died with no reason given and nothing retried. Each apply is bounded at `APPLY_TIMEOUT`, an hour, inside the worker and out; a paused Postgres ended one in seconds past its bound (observed). An `access.yaml` apply took about two and a half minutes on that x86 host, and the three 27 minutes on a Pi's first install (§7i) | Replacing the script's apply with `ak apply_blueprint` brings back both the minutes and the deadlock. An unbounded apply holds the authentik step for ever against a database that stops answering |
| `akadmin` is made from **`AUTHENTIK_BOOTSTRAP_PASSWORD`** by Authentik's own bootstrap blueprint, the value is **required**, and `akadmin` is **deactivated, never deleted or renamed** | On an empty database the initial-setup wizard was the one step before the blueprints could work. The worker applies the bootstrap blueprint as it starts, while Authentik has not recorded its setup (`core/setup/signals.py` at 2026.8.5), and does so before it takes any task (`lifecycle/worker_process.py` emits `process_boot` before `worker.start()`), so `akadmin` exists before a blueprint here first applies; a first start without the old dependency on it put `akadmin` in `gateway-admins` (observed). Started with the value empty, the worker skips it, `akadmin` is made with no usable password, and `/` sends every visitor to the initial-setup flow, which offered an anonymous client `akadmin`'s password (observed). So Compose requires the value, `.env.example` ships a placeholder `make validate` refuses, the env step removes an `.env` it could not fill, and `--check` fails while the setup is unrecorded. `access.yaml` no longer applies the bootstrap blueprint as a dependency, and the script disables its instance: either one made a deleted `akadmin` again, a superuser with this password and no device, on every apply of `access.yaml` and on the first discovery after an upgrade that changed the file (both observed). A blueprint cannot disable it: an entry for the instance must name its path, and the serializer then waits on a worker task that the open transaction hides (`ResultTimeout`, observed). The script writes that one row by itself rather than inside `access.yaml`'s apply, which it would otherwise cost every first start. Disabled is not enough, as this row once claimed. Authentik's own `Default - Events Transport & Rules` blueprint applies it by path as its first entry, and the meta entry never asks whether the instance is enabled (`blueprints/v1/meta/apply_blueprint.py` at 2026.8.5). So an upgrade that changes that file, which 2026.2 did, or a restore of an older dump into a newer image, makes a deleted or renamed `akadmin` again, in `authentik Admins` alone, with the password from the worker's environment and no device. Observed at 2026.8.3: with the instance disabled, `akadmin` deleted and that blueprint's hash made stale, the restarted worker made it again within two minutes. Its user entry is `state: created`, so an account still named `akadmin` is left alone whatever it holds: deactivated, it signs nobody in and keeps the name taken, and it stayed so through the same re-apply (observed). The converge and `--check` name any active account that can sign in as a superuser and is not in `gateway-admins`, which is what a remade `akadmin` is and nothing here makes; `--check` also names one with no device, which an install leaves until its first sign-in. Both were run against that database: before, `--check` passed it. `validate.sh` fails a blueprint here that applies the bootstrap or the events blueprint, by name or by path, or an instance it names any other way. It and the Jellyfin secret are in the worker's environment only: the server applies no blueprint | Generating it into an existing install's `.env` records a password `akadmin` never had, which is harmless while an account named `akadmin` exists and is the remade one's password if none does. Making it optional again reopens the initial-setup flow on the next empty database. Deleting or renaming `akadmin` invites it back at the next upgrade, a superuser whoever holds the password can enrol a device for. Applying the bootstrap blueprint from a file here, or enabling its instance, brings it back at once |
| CrowdSec bouncer in **`stream`** mode | Caches decisions locally; a LAPI outage degrades to stale data, not blanket 403s | Switching to `live` makes CrowdSec a hard availability dependency for all ingress |
| Traefik depends on CrowdSec with `service_started`, not `service_healthy` | Follows from stream mode | Reintroduces a 30–60 s boot stall and a single point of failure |
| Authentik runs **on the Pi**, not a VM | The gateway must not depend on the thing it is a gateway to | Moving it means Proxmox downtime breaks authentication, including the route used to fix Proxmox |
| Media VM is on the **LAN**, reached over WireGuard, as everything is | DMZ policy drops DMZ→LAN, so a DMZ media VM cannot mount LAN storage | "Fixing" this by allowing SMB/NFS through the DMZ boundary removes most of the DMZ's value |
| **No path-split auth exemptions** for media APIs | Every exempted prefix is trusted to the application and drifts between releases. A provider answers for a whole host, so every route to it shares one application and its bindings: a path on a looser chain beside a `chain-admin` route answers more of the LAN, and the household binding it seems to need opens the admin route too. `validate.sh` fails one, reading each rule as Traefik matches it: `Host` without regard to case and a `*.` as one label, `HostRegexp` as a search, and `&&`, `||` and `!` as written, so a rule that names no host, negates one or adds a path with `||` answers every name; one it cannot parse counts as answering every name too. Authentik's outpost prefix on `chain-identity` is the one route allowed on every host | Reintroducing it creates an unauthenticated surface that grows silently. Adding `pve.${DOMAIN}/novnc` on `chain-authenticated` for a client that cannot sign in puts Proxmox one binding away from the household |
| The media VM is **its own repository**, selfhost-media | It has an install order, validator, backups and pins of its own, none of which `vms/media/` had | Copying it back in splits one stack across two trees again; `validate.sh` compares the routed ports and the shared values with a sibling checkout instead |
| The apps VM and the personal VM are **repositories of their own**, selfhost-apps and selfhost-personal, and **parity with each is checked from here** | Decided on 2026-10-09, for the media VM's reason (row above): each has an install order, validator, firewall, backups and pins of its own. A contract split across two trees drifts silently, so `validate.sh`'s media-only comparison became one `sibling_parity` run for each VM (invariant 16), and the media VM's Jellyfin and Homarr comparison stays a block of its own, since Jellyfin's client is configured in its SSO plugin, not in its environment, where the generic comparison reads. What it reads is what the two sides keep: ports published in short syntax on the VM's own variable; monitor keys that are Compose service names; each service's health path, Traefik's health check and Kuma's monitor asking what its healthcheck asks — Wallos's `/health.php`, the image's own, and Monica's `/login`, since its `/` redirects to registration at its public address until its first account exists, and a Traefik v3.7.14 health check that followed such a redirect took its server out of the route (run: 503), which would leave no way in to make that account; the shared values and profiles; and the personal VM's client IDs, secrets, issuers, return addresses and scopes. The placeholder `apps.${DOMAIN}`, on `chain-admin`, forwarding to `${VM_APPS_HOST}:8080`, is retired with it: router, service, monitor and tile are gone, `access.yaml` deletes its application with `state: absent`, and its provider, `Apps VM`, is deleted by hand, because `authentik-blueprints.sh` counts every provider entry as declared whatever its state and would look for its router. Run on scratch copies with the three real sibling checkouts, partial as they were and with no `.env`: 89 OK and no FAIL, failover off and on, every port, monitor and client agreeing and each `.env` comparison a note; with copies given a `.env` aligned to this one's, 97 OK. Sixty-two crafted breakages, each on its own copy, were each caught, among them a port moved on one side, a publish in long syntax, Wallos's health path changed, BentoPDF's and IT-Tools' ports swapped, Monica's profile renamed, a client ID or secret that differed, Ghostfolio's issuer without its trailing slash, a Wallos scope its client maps no claim to, and `DOMAIN`, the VM's address or the profiles differing | Copying either VM back into this tree splits each stack across two again. A port published in long syntax, or with `:-`, is one the route check cannot read, which fails. Renaming a Compose service there without its router and monitor here leaves a monitor watching nothing, which the parity fails. Taking `apps` back needs its `absent` entry removed first. Declaring the old provider `absent` instead of deleting it by hand is read by `authentik-blueprints.sh` as a provider still declared, with no host, whose router `make validate` then looks for (read from `declared()`, not run) |
| The media VM is **held by a Proxmox firewall of its own**, which selfhost-media prints and the host enforces; the Pi **keeps answering every LAN host on 80**, and Squid **keeps refusing every destination at home** | Root on the media VM could otherwise rewrite the VM's only firewall and reach the LAN; Proxmox's sits out of its reach (selfhost-media's AGENTS.md section 5), and holds the VM to `DNS_SERVERS`, this Pi's 443 and 3128, and the internet. selfhost-media's `smoke.sh` proves the host enforces it by this Pi's 80 timing out for that VM alone, which `validate.sh` here holds open to the LAN, and it grants the VM Squid because `internal_dst` refuses every destination at home | Closing 80 to the LAN, or narrowing it per host, lets selfhost-media's proof pass whether or not Proxmox enforces anything; letting Squid reach a private destination hands it to a root VM through 3128 |
| **A WireGuard peer reaches AdGuard, Traefik and the internet, and nothing at home directly**: no LAN, VM, Proxmox, router, standby or DMZ address by any protocol, SSH included, no other peer, no published port but AdGuard's and Traefik's, no host service. Nothing opens a connection into `wg0`, and nothing on `wg0` may send from outside `${WG_SUBNET}` | Decided with the user on 2026-10-06: no peer reaches the LAN, and the tunnel stays full. A peer is a device away from home, its key a credential with no second factor, carried by a phone lost unlocked or a laptop copied. wg-easy masquerades it to `${PI_LAN_IP}`, the address the VMs, Proxmox and the standby admit, so whatever it reached at home it reached as the Pi. Until then a peer reached the Pi's sshd and wg-easy's API (`trusted_admin` listed `${WG_SUBNET}`, and `iifname "wg0" accept` admitted it whatever the set held), every LAN host, the router's management page, Proxmox, the VMs' SSH, every DMZ host, every other peer, and Squid, which sits on `gw_edge` beside wg-easy's login; and a LAN host or a container could open a connection to a peer. Now `forward` grants `wg0` what it grants the DMZ, AdGuard's and Traefik's published ports by `ct status dnat`, then the internet out `${LAN_IF}` with every private range dropped first, and drops the rest; `input` admits nothing from `wg0` but ICMP and replies; both drop anything on `wg0` from outside `${WG_SUBNET}` ahead of every grant, since a site-to-site range in wg-easy would otherwise pose as `${ADMIN_SUBNET}` to sshd and `admin-only`. Squid's `http_access` lists the VPN no longer either. Through Traefik each chain still judges a peer by its own `10.8.0.x` address. `validate.sh` walks both chains: a peer must reach AdGuard, Traefik and the public internet over TCP and UDP, and nothing else by TCP, UDP or ICMP; nothing may open a connection into `wg0`, nor send on it from outside `${WG_SUBNET}`; 28 crafted mutations each failed it, origin/dev's template with 19 lines. On a kernel, the rendered ruleset loaded in a namespace standing for the Pi (Linux 6.18, nftables 1.0.9; Docker's DNAT and wg-easy's masquerade stood in by nft rules, `wg0` a veth of that name, so no cryptokey routing), 30 flows went as this row says, the internet host seeing the Pi and Traefik the peer's own address. origin/dev's ruleset on the same bed let a peer reach Squid, the Pi's sshd and wg-easy's API, the media VM's SSH, Proxmox, the router's page, a household host, a DMZ host and another peer, a household host and Traefik's container open a connection to the peer, and a peer given `192.168.0.230/32` pose as `${ADMIN_SUBNET}` to Traefik and sshd | An accept for `wg0` above the private drop, or `iifname "wg0" accept` back in `input`, hands every key the house, since the VMs, Proxmox and the standby admit `${PI_LAN_IP}`. Without the closing `iifname "wg0" drop` a peer reaches every published port through the bridge accept, Squid's among them. SSH back for peers "for administration" gives a key on a phone a shell with no second factor; administration from away is `chain-admin` from `WG_ADMIN_SUBNET` (the next row). Site-to-site went with the source check, and `make smoke` fails a peer whose Server Allowed IPs reach into `${WG_SUBNET}`, where they are a disguise |
| **Administration from away is `chain-admin`, from `WG_ADMIN_SUBNET` alone**: `admin-only` lists `ADMIN_PEERS`, which is `WG_ADMIN_SUBNET`, or `${ADMIN_SUBNET}` again while that is empty, so no peer is admitted | Asked by the user on 2026-10-06: peers may administer only where that adds no risk. An address inside `${WG_SUBNET}` is a credential only while no other peer can take it. At 15.4.0 every peer belongs to wg-easy's first user and only an admin edits one (`ClientService.create` sets `userId: 1`; `UserService.create` makes a CLIENT only through the setup wizard, which `make smoke` fails while open), addresses are unique and inside the CIDR (`clients_table.ipv4_address` is `unique()`; `ClientService.update` checks `containsCidr`), and `wg0` takes a source from a peer only within its AllowedIPs, its own `/32` and its Server Allowed IPs (`wgHelper.ts`, `generateServerPeer`). `wg-easy-config.sh --check`, which `make smoke` runs, reads every peer's Server Allowed IPs from the database, fails one that reaches into `${WG_SUBNET}` or cannot be read, notes one outside it as carrying nothing, and names every enabled peer inside `WG_ADMIN_SUBNET`. A new peer takes the lowest free address from `.2` (`nextIPFromUsedAddresses`, `server/utils/ip.ts`), and a CIDR change re-addresses every peer the same way, so `validate.sh` requires the range strictly inside `${WG_SUBNET}`, in its upper half, and holds config-render's `ADMIN_PEERS` to the host's. The range buys `chain-admin`'s routes, behind Authentik's second factor and `gateway-admins` as from home, and nothing else: no shell, no recovery tool, nothing at home directly. Against wg-easy 15.4.0 built from its tag: a peer moved to `10.8.0.250` was named inside `10.8.0.248/29` and a disabled one was not; a peer given `10.8.0.250/32`, `10.8.0.0/25`, `0.0.0.0/0`, `10.8.0.3` or `10.8.0.248/29` failed the check, naming the range where it was hit; `192.168.50.0/24` was noted as carrying nothing; unreadable values failed it; and `make smoke`'s block printed each | Admitting `${WG_SUBNET}` whole, as before, makes every key an administrator's network position. A range in the lower half fills with ordinary peers as they are made. After `make reload RENUMBER=1` the device is outside the range until its address is set again, and `make smoke`'s note shows it |
| The recovery tools are on **`chain-recovery`**: headers, `home-only`, which is `${LAN_SUBNET}` alone, compress | They ask for no second factor so that they work while Authentik is down (§4), so network position is all they ask for, and a WireGuard key is not to count as that: Traefik's dashboard has no login and maps every router, middleware and backend; AdGuard's UI rewrites every name the house resolves; wg-easy's login is root on this Pi (the wg-easy admin row). On `chain-internal` they answered every peer. `validate.sh` fails `chain-recovery` without `home-only`, or with `lan-only`, `admin-only` or `authentik`; a `home-only` missing part of the LAN, or reaching into `${WG_SUBNET}` or past the LAN; and the `dashboard`, `adguard` and `wireguard` routers on any other chain. Each was made to fail | Moving them back to `chain-internal` hands a key on a phone the service map and root's login page. Putting them behind Authentik makes an identity outage unrecoverable (§4). From away, the way back while Authentik is down is the house |
| **The VMs are refused the recovery tools**: `recovery-refused` answers every request `${VM_MEDIA_HOST}`, `${VM_APPS_HOST}` or `${VM_PERSONAL_HOST}` sends to `traefik.`, `dns.` or `vpn.${DOMAIN}` with Traefik's own 418, on `noop@internal` at priority 500, above the tools' routers and below the outpost's 1000 | `home-only` admits the VMs, which are on the LAN, and they run what answers the internet, the media VM's download clients above all; none needs a recovery tool. `ClientIP` reads the connection's own address, as `home-only` does, never a header (`pkg/muxer/http/matcher.go` L40-59, `pkg/ip/strategy.go` at v3.7.17), and Docker keeps the VM's address through the published 443. A `home-only` narrowed to the LAN but the VMs would say the same as a list of ranges computed from three values, which every reader and check of it would have to recompute. Through Traefik v3.7.13 with the rendered router: both VMs got 418 on all three hosts, on `/api/rawdata` with `X-Forwarded-For`, `X-Real-Ip` and `Forwarded` naming another LAN address, with the host in capitals or ending in a dot, and on a POST over HTTP/1.1; the addresses either side of the two VMs and the first of `${ADMIN_SUBNET}` reached the dashboard (302, and 200 on `/api/rawdata`) and the other two tools' routers; a peer got 403 from `home-only` as before. `validate.sh` requires, on each tool's hosts, a router on `noop@internal` that takes every request any VM sends whatever its path, method and headers, nothing at or above it but another refusal or Authentik's own routes, and every other LAN address it probes reaching the tool's own router. Thirteen breakages failed it, and `clientip` and a missing priority passed, as Traefik reads them. The personal VM joined on 2026-10-09, after those runs through Traefik, which named two VMs: its address is proved by `validate.sh`'s probe alone, which, with `ClientIP(\`${VM_PERSONAL_HOST}\`)` left out, failed "no router on noop@internal takes every request VM_PERSONAL_HOST (192.168.0.23) sends" (run on a scratch copy). The probe reads its VMs from the one list invariant 15 ties to `.env.example` | Traefik drops the whole router over an address it cannot parse, and every VM reaches the tools again: observed with `ClientIP(\`media.lan\`)`, which `make validate` fails. A refusal wider than the VMs takes the recovery tools from the house; one ranked below a tool's router, or a route added above it, hands them back |
| **The VMs are dropped from the Pi's sshd and wg-easy's API**: `input` drops `${VM_MEDIA_HOST}`, `${VM_APPS_HOST}` and `${VM_PERSONAL_HOST}` at TCP 22 and 51821, to every address of the Pi's, above the `trusted_admin` accepts | Each sits inside `trusted_admin` while it is the whole LAN, as the standby does, and runs what answers the internet; none administers anything. Each VM's Proxmox firewall, which its own repository prints, already keeps it from both ports, since it grants the VM nothing of the Pi's but DNS, 443 and 3128, but that firewall is loaded by hand on another host, and a drop on the Pi holds whichever VM it is whether or not it was. `make validate` walks `input` for each VM at each port to any address, with the whole LAN in the set as the switch cleared would load it, and fails a VM address that is not one, since nft loads `192.168.0.022` as `192.168.0.18` and resolves a name (nftables 1.0.9, observed); `dmz-setup.sh`, which runs no validate, refuses anything but a dotted quad. Eight breakages failed `make validate`, among them the drop below the accepts, 51821 left out, the apps VM left out, the drop held to `${PI_LAN_IP}` and the switch on with the drop gone, and the drop on `${LAN_IF}` alone passed. Loaded on a kernel with the test `.env`, both VMs were shut out at `${PI_LAN_IP}` and at a second address of the Pi's, an ordinary LAN host was let in at both, and deleting the rule let both VMs in again. The personal VM joined on 2026-10-09, and was not loaded on a kernel: with it left out of the drop, `make validate` failed "input admits VM_PERSONAL_HOST (192.168.0.23) to the host's tcp 22" (run on a scratch copy) | Removing the drop, or moving it below the accepts, hands every VM sshd and wg-easy's login, which is root on this Pi's host network, while `trusted_admin` is the LAN. A VM address that nft misreads drops some other host, perhaps the administrator's, and leaves the VM in. SSH from a VM to the Pi is refused by design: administer from the LAN or `${ADMIN_SUBNET}` |
| Configuration is **templated** from one `.env` | Traefik static config and Squid cannot interpolate env vars | Hardcoding values scatters the domain and IPs across a dozen files |
| DMZ is a **VLAN sub-interface**, not macvlan | macvlan containers cannot reach the host; the VLAN is switch-enforced | A macvlan "DMZ" is not a security boundary |
| Media stack DNS resolves **through the commercial tunnel** (gluetun's DNS over TLS, in selfhost-media) | Resolving via AdGuard would leak every tracker hostname from the home address while traffic left via VPN | Pointing it at AdGuard for "consistent filtering" reconstructs exactly what the tunnel hides |
| gluetun's outbound exceptions: **none by default**, a `/32` at most, never the Pi | A download client is the most likely to be exploited and least entitled to reach a NAS, and the Pi is a resolver: an exception to it is a DNS path outside the tunnel. selfhost-media's `validate.sh` refuses both | Widening to the LAN `/24` gives a compromised client the whole network |
| **Rejected: tunnel brokers** (e.g. Pangolin) | Requires a public VPS to be useful, and exists to publish services, which this gateway no longer does | Adding one back reintroduces a dependency the user explicitly removed, and reopens the ingress the first row closed |
| Jellyfin stays on `chain-internal`, and **signs in through Authentik by OIDC**, not forward auth | Forward auth breaks non-browser clients. selfhost-media's SSO plugin takes the Authentik login, second factor and all, in a browser, and a television or phone app signs in by Quick Connect, approved from that session | Putting Jellyfin on `chain-authenticated` or `chain-admin` breaks every TV and mobile client |
| Homarr, the household's dashboard at `mediahub.${DOMAIN}`, is **behind forward auth as well as its own sign-in through Authentik**, on `chain-household`; its forward-auth application, `mediahub`, is **unbound and hidden** | Homarr is used in a browser, and both layers are the same Authentik identity, second factor and all, so neither reason that keeps Jellyfin and Seerr on `chain-internal` applies. With forward auth no board answers anyone Authentik has not signed in, whatever Homarr's settings or a release's defaults say, and Homarr's anonymous procedures (`app.byId`, `integration.byIds`, `serverSettings.getBranding`, `integration.getKinds`, `/api/openapi`, at v2.8.2) answer no one who reaches Homarr through Traefik without signing in, and its MCP endpoints no one at all (row below); the containers beside it on the media VM's `media_ingress` and `media_apps` reach them directly (selfhost-media AGENTS.md section 7). The application is unbound, as the DMZ API's is: anyone who can sign in passes the edge, and Homarr's own sign-in decides who gets a board. Binding it as well would admit no one fewer, since every invitation lands in `jellyfin-users`, and would drop `mediahub.${DOMAIN}` from `make invite`'s list. `meta_hide` keeps it out of the library (`core/models.py`, filtered in `core/api/applications.py` L298 at 2026.8.5). Like every media route it exists whatever the VM's profiles, and answers 502 while Homarr is off; its monitor waits for `homarr` in `MEDIA_PROFILES`. Its forward-auth provider stands below the `jellyfin` entries, so the outpost's entry is now the last in `access.yaml`. v2.4.1 removed the board playground, `/debug/board`, whose preview Homarr served outside its own session check, with `ENABLE_BOARD_DEBUG` and the snapshot download (#7130); selfhost-media's `validate.sh` still fails the switch set, should a release bring it back, and behind forward auth it would answer no one Authentik has not signed in, so nothing here refuses it (read at v2.6.0, 2026-10-17, and unchanged at v2.7.0 and v2.8.2) | Taking forward auth off leaves every board to Homarr's own settings, on the whole LAN. Binding the application to `gateway-admins` alone, as a `chain-admin` one is, refuses the household |
| At `mediahub.${DOMAIN}`, **Homarr's MCP endpoints, their discovery documents and any request carrying an `ApiKey` or `Authorization` header are refused**, by `homarr-refused`, on Traefik's `noop@internal` and `chain-internal` | Homarr v2.8.2's MCP OAuth, as v2.6.0's and v2.7.0's, turns any session that reaches it, and clicks through one consent page, into a lasting API key, with no switch to turn it off: `/api/mcp/oauth/register` takes any client and any http(s) redirect without a session, five a minute per address and fifty in all since v2.5.0; `GET authorize` sends a signed-in browser to Homarr's consent page, `/auth/mcp`, whose approval, a `POST` to `authorize`, redirects there with a code; and `token` writes an ordinary `apiKeys` row for that user, naming the client since v2.6.0 (`apps/nextjs/src/app/api/mcp/oauth/`, `apps/nextjs/src/app/[locale]/auth/mcp/page.tsx`). Homarr then accepts the key on tRPC, REST and MCP, ahead of the cookie, with the user's rights as Homarr last read their groups, which it does only at an OpenID sign-in (`apps/nextjs/src/app/api/trpc/[trpc]/route.ts`, `packages/auth/api-key/get-api-key-session.ts`, `packages/auth/events.ts`). So a `gateway-admins` member led to an authorize URL, one click on, would hand `integration-interact-all` to whoever holds the redirect, in either group or neither, and any member could keep a key past selfhost-media's 12-hour session and past their removal from `jellyfin-users`. Walked on a stand-in for the image: register 201 with no cookie, authorize 302 straight to the registered redirect with a code, token 200, and the key alone answered `apiKeys.getAll`; at v2.3.0, whose OAuth code is unchanged, the same from a `gateway-admins` member's session, the key alone reading that member's boards. v2.5.0 reworked `apps/nextjs/src/app/api/mcp/` around the consent page; at v2.6.0, on selfhost-media's stand-in with a `gateway-admins` session, register answered 201, authorize 303 to the consent page, its approval 303 to the redirect with a code and its denial `error=access_denied`, and token 200, the key alone reading the member's boards (selfhost-media AGENTS.md section 8, 2026-10-17). The consent page itself is not refused: it needs a pending request, which only the refused `authorize` makes, and shows an error without one. The `/.well-known` rewrites in `apps/nextjs/next.config.ts` are unchanged; v2.6.0 drops `skipProxyUrlNormalize` again and gives `/api/mcp/oauth/*` and `/auth/mcp` `frame-ancestors 'none'`, `X-Frame-Options: DENY` and `no-store`, none of which changes which handler a path reaches. Through Traefik v3.7.13 with the rendered routes, a signed-in register reached Homarr (201) without the router and got 418 with it, as did `//` and `%6D` spellings, `/.WELL-KNOWN/`, which Next.js rewrites whatever the case, and an `ApiKey` or `Bearer` header in either case of its name; Homarr's own pages and tRPC still answered. No page Homarr serves asks for any of these, and selfhost-media's `homarr.sh` asks the VM's own port. `chain-internal`, because nothing reaches a backend and a LAN client then sees the 418 with no session: `scripts/client-check.sh` asks for it. `make smoke` cannot, since Docker source-NATs the Pi's own probe to a bridge address that `lan-only` refuses on every route (docs/02-networking.md). `make validate` reads each router's rule and priority as Traefik does and fails a register, authorize, consent, token or discovery request, or one with either header, that reaches anything but `noop@internal` ahead of Homarr's router, and Homarr's own pages or sign-in refused; the router is `unmonitored`, with nothing behind it | Removing the router, or ranking it below `homarr`, whose priority is its rule's length, gives every account that can sign in a way to an API key that never expires. An MCP client for Homarr through `mediahub.${DOMAIN}` is not offered |
| At `qui.${DOMAIN}` and `iptv.${DOMAIN}`, **the API pages are refused**: qui's Swagger UI, `/api/docs`, by `qui-refused`, and Dispatcharr's Swagger UI and ReDoc, `/api/swagger/` and `/api/redoc/`, and the redirects to them at `/swagger` and `/redoc`, by `dispatcharr-refused`, each on Traefik's `noop@internal` and `chain-admin`, case and a trailing slash aside | Each page takes its script and styles from `cdn.jsdelivr.net`: qui's `internal/web/swagger/index.html` at v1.35.0, swagger-ui-dist 5.11.0, and drf-spectacular's `SWAGGER_UI_DIST` and `REDOC_DIST` defaults in Dispatcharr 0.33.0 (`dispatcharr/urls.py`, `apps/api/urls.py`). No browser here reaches jsDelivr, and no page of either app's own needs them: the schemas, `/api/openapi.json` and `/api/schema/` or `/api/swagger.json`, still answer. Walked on Traefik v3.7.17 with the template's rules on 2026-11-03: all seven refused paths 418, ten of the apps' own 200, `/api/docsearch` among them. On `chain-admin`, so a caller outside the admin range sees the same 403, and one without a session the same sign-in, as anywhere else on those hosts | Dropping either router serves a page that loads its code from jsDelivr in every admin's browser that opens it; widening one to `/api/` refuses the apps themselves. `validate.sh` walks both ways, with `taken()` |
| Homarr signs in through **its own OpenID client, `homarr`**: upstream's `openid` and `profile` scopes, **no e-mail**, bound to `jellyfin-users` and `gateway-admins`, the groups Homarr gives boards to | Homarr keeps an OpenID account apart from a local one of the same name, finding it by provider (`packages/auth/adapter.ts` at v2.8.2), so upstream's profile scope needs no `sso-` prefix. At each sign-in it puts the account in the Homarr groups the ID token's `groups` claim names (`AUTH_OIDC_GROUPS_ATTRIBUTE`, default `groups`, `packages/auth/events.ts`), which upstream's profile mapping emits by name and Authentik puts in the ID token by default (`blueprints/system/providers-oauth2.yaml`, `include_claims_in_id_token` in `providers/oauth2/models.py` at 2026.8.5). No e-mail scope: Homarr would list every account's address to every signed-in user, and nothing here uses it. The two bindings give a Homarr identity to the household and the administrators alone; the forward-auth application stays unbound (row above). The secret, `HOMARR_OIDC_CLIENT_SECRET`, goes everywhere Jellyfin's does: the env step generates it, `make validate` requires it and holds it to `[A-Za-z0-9._~-]{32,}`, only the worker is given it, and the operator copies it into selfhost-media's `HOMARR_SSO_CLIENT_SECRET`. `make validate` fails a redirect URI other than `strict https://mediahub.${DOMAIN}/api/auth/callback/oidc`, no router on `mediahub.${DOMAIN}`, and an application bound to no group or to anything but groups; with selfhost-media beside, a client ID or secret that differs there, a group its `config/static/homarr/dashboard.yaml` names that the client does not admit or the reverse, an `AUTH_OIDC_ISSUER` not this application's, and an `AUTH_LOGOUT_REDIRECT_URL` that is not the outpost's `sign_out` on the host the redirect URI names. `make smoke` compares the live client as it does Jellyfin's. Not applied to Authentik here: its image would not fit on this host's disk beside the work in progress; the comparison was driven with a live state built from the declaration, and the entries validate against 2026.8.3's `blueprints/schema.json` | The e-mail scope lists every member's address to every signed-in Homarr user. A group bound here and not declared in Homarr signs people in to no board, and one declared there and not bound here is empty for good; `make validate` fails both. Unbinding the application gives everyone who can sign in a Homarr account |
| Homarr is at **`mediahub.${DOMAIN}`**, a name of its own, and `home.${DOMAIN}` is routed nowhere | The owner asked on 2026-10-05 for the media server's dashboard to have an address unique to it rather than `home`, which reads as the household's home page and is left free, and chose `mediahub`, beside `media` (Jellyfin) and `requests` (Seerr). The wildcard certificate and AdGuard's `*.${DOMAIN}` rewrite cover it unchanged. The name is spelled in both Homarr routers, the forward-auth provider's host, its application's slug, the client's redirect URI, `validate.sh` and `client-check.sh`, and in selfhost-media's `AUTH_LOGOUT_REDIRECT_URL`; `make invite` lists it from the provider. An application holds its provider alone (`Application.provider` is a `OneToOneField` at 2026.8.5), so `access.yaml` deletes the old application, slug `home`, with a `state: absent` entry before the new one claims the provider; where it never existed, the entry does nothing. Run against 2026.8.3 with the blueprints applied by `authentik-blueprints.sh`: from the old declaration's state, the new one without that entry was refused whole ("Application with this provider already exists") and Authentik kept what it had; with it, the apply moved the provider's host, its application and the redirect URI, the outpost still served the provider, and a forced re-apply of every blueprint changed nothing | Renaming in one place only: a redirect URI other than the route's host fails every sign-in, and a sign-out sent to another host ends no session; `make validate` fails the first and, with selfhost-media beside, the second. Dropping the `absent` entry before every install has applied it is refused as above, and so is reverting the rename as it stands (observed): a revert needs an `absent` entry for `mediahub` |
| LAPI published on **`127.0.0.1:808` only**, a port below 1024 | The host bouncer is not a container and cannot use `gw_security`; loopback keeps the API off every real interface. Docker DNATs the publish for a packet from any interface, though, so one sent to `127.0.0.1:808` with this Pi as next hop reaches the LAPI unless something drops it: Docker's `raw` rule by default, and `forward`'s drop of what was addressed to `127.0.0.0/8` whatever Docker does (the row on what `forward` admits into the container bridges). The port is privileged because the bouncer runs as root, speaks plain HTTP with nothing to authenticate the server, sends its key on every pull and enforces whatever decision stream comes back. At 8080, above `ip_unprivileged_port_start`, any local account could take the port whenever `gw-crowdsec` did not hold it — at boot before Docker publishes, in the recreate of `make restart` or `make update`, during a restore — and answer as the LAPI. Reproduced: a listener running as `nobody` received the firewall key from `bouncer-setup.sh`, which reported a LAPI that accepts it. A ban forged that way is deleted by no later delta and appears in no `cscli decisions list`. Below 1024 only root can take the port, which on this Pi also means the `docker` group, root by another name, and wg-easy, a host-network container with Docker's default capabilities whose admin is root on the host network already (the wg-easy row below). While the container runs Docker holds the port itself: `dockerd` listens on it behind a filter that drops every connection, so the DNAT reaches the container (`listenTCP` in `portallocator/osallocator_linux.go`, kept open by `mapPorts` while the userland proxy is off, at docker-v29.8.1; `ss` named `dockerd` on 29.6.2, observed). So `bouncer-setup.sh` sends no key unless `ss` names `dockerd` or `docker-proxy`; it and `make smoke` refuse an `ip_unprivileged_port_start` at or below the port; and `make validate` fails a publish that is not the bouncer's `api_url`, sits above 1023 or leaves loopback | Binding it to the LAN address hands anyone on the LAN the ability to add and delete decisions. Moving it back above 1023 "to match the container's port", or lowering `ip_unprivileged_port_start` for a rootless tool, lets any local account pose as the LAPI to a root process during every recreate. Changing the port in `stacks/security.yaml` or the bouncer's template alone leaves the bouncer pulling from a port nothing publishes |
| CrowdSec whitelist is **rendered from `.env`**, not static, is the **only** one, and **leaves the DMZ out** | It listed the subnets a second time; changing `LAN_SUBNET` used to leave the LAN un-whitelisted and CrowdSec then bans your own devices. The image also installs `crowdsecurity/whitelists`, which spares 10/8, 172.16/12, 192.168/16 and 127/8, so the DMZ was whitelisted twice. `DISABLE_PARSERS` removes that list at every start (`prepare_hub` in `docker_start.sh` at v1.8.2), so it goes from a fresh `gw_crowdsec_config` and from one an earlier start populated alike, both observed, and the rendered file keeps loopback in its place. `${DMZ_SUBNET}` is out on purpose: the DMZ is the segment trusted least, and `gateway.nft` lets it reach Traefik, so a DMZ host that probes the routes earns a decision, and the host bouncer drops everything it sends through the Pi, its replies to `dmz-web` and `dmz-api` included. Run against v1.8.1 with `cscli explain`: with the DMZ taken out of this file alone, a DMZ source was still whitelisted, by the image's list; with that list disabled it reached the scenarios, while LAN, VPN and container sources stayed whitelisted. It is a parser whitelist, so it spares sources in the logs CrowdSec reads and no decision that arrives another way: the Central API's community blocklist (`ApplyApicWhitelists`, `pkg/apiserver/apic.go:859-887` at v1.8.2, consults only `capi_whitelists_path` and allowlists), `cscli decisions add`, and the console's orders all reach the bouncers for any address (run). `make validate` reads the rendered file as YAML, as CrowdSec does, and fails a whitelist entry that covers `${DMZ_SUBNET}`, however it is quoted, commented or listed, any `expression`, which can spare the DMZ where no address shows it, a file in which it finds no whitelist at all, and a `crowdsec` service that keeps the image's list | Reverting to a static file recreates a drift that only shows up as a self-inflicted ban. Re-adding `${DMZ_SUBNET}`, or dropping `DISABLE_PARSERS`, makes a hostile DMZ host unbannable while this file still reads as if it were not |
| **No third-party CrowdSec parser for Authentik**, so identity-provider and SSH brute force produce no decision, accepted | Decided with the user on 2026-10-03 (§7.6 (a), (d)). The hub's Authentik support is a third-party author's (`firix/authentik`, whose parser reads `client_ip` from the server's log), and here it could ban no one, because no source outside the whitelist reaches Authentik or sshd. Authentik publishes no port. Its sign-in is served on `chain-identity` alone, whose `lan-only` admits `${LAN_SUBNET}` and `${WG_SUBNET}`; every forward-auth request comes after its own chain's allowlist; and its other callers are `gw_edge` containers, in `${DOCKER_SUBNET}`. No entry point trusts a caller's `X-Forwarded-For` (`DeleteXForwardedHeaders`, `forwarded_header.go` at v3.7.17), so the address Authentik logs is the one Traefik saw, except where an outpost names the client: a request carrying an outpost's service-account token may set `X-authentik-remote-ip` (`_get_outpost_override_ip`, `authentik/root/middleware.py` at 2026.8.5). Only the LDAP and RADIUS outposts do (`DelegateClientIP`, `internal/outpost/flow/executor.go`), and neither runs: this Pi has the embedded proxy outpost alone, and selfhost-media's LDAP outpost was retired on 2026-10-03. sshd is admitted from `lo`, `wg0` and `@trusted_admin` alone. The DMZ reaches neither: `gateway.nft` lets it reach Traefik's 80 and 443, where `lan-only` refuses it before Authentik is asked, and `input` drops it before sshd. That refusal is judged already: the `crowdsec` middleware sits ahead of `lan-only`, and the access log's 403s feed `crowdsecurity/http-probing` | Adopting the parser reads as identity-provider protection and bans no one, the shape of the Authentik acquisition and the `auth.log` mount that the host-log row below records removing, at the cost of a third-party author's parser and scenarios in the agent. It would start to ban only once a source outside the whitelist reaches Authentik, through a chain that admits the DMZ or a forward put back on the router, which is when this is revisited. Inside the trusted ranges the controls stay Authentik's second factor and sshd's own settings |
| Whitelist rendered to `config/rendered/`, bind-mounted as **one file** | CrowdSec owns `/etc/crowdsec`; a volume mounted over `parsers/s02-enrich/` would hide every hub parser installed there | Mounting the directory instead disables `whitelist-good-actors` and the enrichment parsers without any error |
| `crowdsecurity/seo-bots-whitelist` is **disabled** | `whitelist-good-actors`, which `crowdsecurity/linux` also pulls in, spares any overflow whose `reverse_dns` ends in a search-engine crawler's domain (hub `postoverflows/s01-whitelist/crowdsecurity/seo-bots-whitelist.yaml`), and v1.8.2 fills that from a bare PTR lookup with no forward confirmation (`pkg/parser/enrich_dns.go:26`; `ForwardConfirmedNames` serves only AppSec's `MatchKnownBot`). A caller who controls its own reverse zone, as most VPS providers allow, sets `crawl-1.googlebot.com.` and is never banned. Run on v1.8.1 with the stack's collections and a stand-in reverse zone: that source's `http-probing` overflow was "whitelisted, reason [good bots]" while its neighbours got 4 h bans, and the resolver was never asked for the forward name; with `DISABLE_POSTOVERFLOWS` it was banned, and stayed so across a restart's hub upgrade. Nothing is published, so no crawler reaches Traefik and the whitelist could spare only a spoofer. Removing the item taints `crowdsecurity/linux` and `whitelist-good-actors` (`pkg/cwhub/sync.go:392-396`, the taint passed to ancestors at `item.go:413-439`), and neither the entrypoint's `COLLECTIONS` install nor its `cscli hub upgrade`, which runs without `--force`, downloads a tainted item (`pkg/hubops/download.go:47-50`): those two collections stay at the version first installed. Their members are installed items of their own and still move with the hub, but one added to either collection upstream is never installed. `make validate` fails a `crowdsec` service that does not disable it | Dropping the setting lets any caller with a PTR of its choosing escape every scenario-based ban, the day anything is reachable from the internet; a DMZ host cannot do it today only because public resolvers answer RFC 1918 reverse zones themselves. `cdn-whitelist` matches Cloudflare's ranges, not names, and stays: nothing it spares can reach Traefik |
| **No host log is mounted into CrowdSec**, and SSH brute force is not a detection source | The host's `/var/log` was mounted read-only so `crowdsecurity/linux` could read `auth.log`, and `host-prep.sh` installed rsyslog to fill it. No decision could come of it: only `@trusted_admin`, `${LAN_SUBNET}` (or `${ADMIN_SUBNET}` inside it, with `TRUSTED_ADMIN_NARROW=1`) and `${WG_SUBNET}`, reaches sshd in `gateway.nft`, and both are whitelisted. It read as SSH protection and banned no one, which is why the Authentik acquisition went, and it handed an internet-facing parser every host log. Taking the trusted ranges out of the whitelist for sshd alone was the alternative, and is rejected: a decision drops every packet from its source, so a mistyped password would cut the operator's own device, or phone over WireGuard, off DNS, SSH and every recovery tool, which is why §4 keeps CrowdSec off `chain-internal`. `crowdsecurity/linux` stays in `COLLECTIONS` mainly for `syslog-logs`, whose `crowdsecurity/non-syslog` node is the only s00-raw parser that passes the Traefik and AppSec streams on: it sets `evt.Parsed.program` from the acquisition's `type` label, which `traefik-logs` and `appsec-logs` filter on (hub `parsers/s00-raw/crowdsecurity/syslog-logs.yaml:33-47`, `crowdsecurity/traefik` not pulling it). It also brings the date and GeoIP enrichers and `whitelist-good-actors`. §7.6 records SSH as undetected | Re-adding the mount and the acquisition brings back a detection that cannot fire. Making the trusted ranges bannable for SSH lets one fat-fingered login lock the operator out of the recovery path. Disabling `crowdsecurity/linux`, through `DISABLE_COLLECTIONS` or `cscli collections remove`, leaves every Traefik and AppSec line unparsed at s00-raw with no log line, and takes the enrichers and `whitelist-good-actors` with it even when `PARSERS` lists them (run on v1.8.1: 3 of 3 lines unparsed per source, an empty parser table, no warning). Dropping it from `COLLECTIONS` alone changes nothing, since the image installs it at build (`Dockerfile:27`) |
| **Vector**, not Loki or a full log stack | Dozzle keeps nothing. Weighed again across the estate, with Grafana, on 2026-10-17 (the row on Grafana and Loki, below). Vector adds one small process, writes compressed day-partitioned NDJSON, and can ship off-box; a query stack costs several hundred MB the Pi is already spending on Authentik. Each record is filed under the `${TZ}` day of its own time, not the day Vector read it or Squid's entrypoint repeated it: the access log's `time`; for Squid, the `%ts` that opens an access-log line or the local stamp that opens a `cache.log` line; Docker's stamp for the rest. A record on a stamp other than its own carries `gw_time_from`: `read` for a Traefik line with no readable `time`, which is also reported at warn, and `docker` for a `gw-squid` line with neither stamp, whose repeat is still filed under the day of the restart (§7.27). The off-box sink takes its events through `remote_redacted`, which blanks credentials in query strings (`api_key`, `code`, `state`, `password`, `secret` and any name holding `token`, `itoken` and `id_token_hint` among them) on the way out only. The access log and the archive keep them, because CrowdSec's scenarios read query arguments. Traefik keeps every query parameter in `RequestPath` by default: at v3.7.17 `queryParameters` defaults to keep (`pkg/observability/types/logs.go` L113-L115 and L145-L151), and `pkg/middlewares/accesslog/logger.go` L245-L260 copies `RawQuery` into `RequestPath` when it is kept. Jellyfin's web client opens its websocket with `?api_key=` and its access token. Traefik's JSON writes `&` as `\u0026`, because logrus v1.9.4 escapes HTML by default, so that is a separator too; `vector test` on 0.58.0 showed both forms blanked. Two sign-ins added on 2026-10-09 carry a session in the URL: Actual's ends at `/openid-cb?token=`, which the `token` names already cover, and Ghostfolio's at `/<language>/auth/<JWT>`, a token it honours for 180 days, in the path, so `remote_redacted` also blanks `/auth/eyJ…`, a JWT opening with the encoding of `{"`. Run with Vector 0.59.0 over sample access-log lines: Ghostfolio's path and Actual's `token=` came out `REDACTED`, while `/api/v1/auth/anonymous` and `/en/authors/eyJunk` were left whole. Wallos signs out from 5.8.4 with `?id_token_hint=` and its ID token, a JWT carrying the user's name, address and groups, which a name merely ending in `token` let through to the log host (found by the personal repository's bump on 2026-10-22), so since then any name holding `token` is blanked. Run with Vector 0.60.0 over sample lines, with both forms of `&`: `id_token_hint`, `token_type_hint`, `api_key`, `itoken`, `code`, `state` and Actual's `token=` came out `REDACTED`, and Ghostfolio's path, while `/api/v1/auth/anonymous`, `/en/authors/eyJunk` and `q=tokenomics` were left whole; the pattern of before passed the ID token whole. The local log and archive keep both, as they keep every credential in a URL (§7.34). SearXNG's router writes no access log at all (the row on it) | Adding Loki + an agent for a household-sized log volume trades real memory for a search box. The durability claim is per-source: the Traefik access log is a `file` source and is checkpointed, but `docker_logs` stamps `now_timestamp` at start and writes no checkpoint, so container logs produced while Vector is down are lost and no option changes that. Pointing the remote sink back at `traefik_stream` hands every Jellyfin session's token, the administrator's included, to the log host. Dropping the time parse from `traefik_stream` or `container_stream` files a backlog read after a restart across midnight, or the lines Squid's entrypoint repeats when it starts after one, under the day they were read |
| CrowdSec reads the access log **from its end at every start**, and nothing replays what it missed | In tail mode the file source seeks to the end, both for a file found at start and for one created later (`pkg/acquisition/modules/file/run.go:260-267` at v1.8.2), and it keeps no offset; no option changes it, and cat mode is one-shot. Run with v1.8.1 and this `acquis.yaml`: twenty probing lines appended while the agent was stopped were never read and raised nothing, while twenty appended after its start were read and banned. So requests Traefik logs while `gw-crowdsec` is stopped, recreated (`make reload`, `make render`, `make restart`, an image bump), running its entrypoint's hub steps or crash-looping (§8) are never analysed, and nothing says so. AppSec is unaffected. `access.log` and Vector's archive still hold the lines: `docker exec gw-crowdsec crowdsec -c /etc/crowdsec/config.yaml -dsn file:///var/log/traefik/<cut> -type traefik -no-api` replays a cut, repeating the alerts and bans of any line it had already analysed (run) | Making Traefik wait for CrowdSec with `service_healthy` would close only the first bring-up's window and keep every route down for as long as the agent's DNS crash loop lasts (§8). Treat a quiet `cscli alerts list` after a restart as a gap, not as quiet |
| **The router's management answers `${ADMIN_SUBNET}` alone**, and `make smoke` probes it from the Pi: UPnP, NAT-PMP or PCP, SNMP on `public`, SSH, Telnet and the web UI | Everything on the Pi reaches the LAN as `${PI_LAN_IP}` - the host and every container once masqueraded; WireGuard peers leave as it too, for the internet alone, dropped on the Pi to every private address - so the router cannot tell a compromised container from the Pi, and must refuse that address all of it. UPnP is probed by unicast M-SEARCH: the replies to a multicast one come from the router's own address, which conntrack does not match to the group, so the Pi's input chain drops them and the check could never fail. A router that answers nothing and has no ARP entry is a skip, not a pass. Verified against a namespace playing the router, exposed, closed, silently dropping and absent | Probing by multicast passes whatever the router runs. Admitting the Pi to the router's UI hands it to every container, whose masquerade makes them the Pi |
| **Containers never reach the router itself**: `forward` drops the `gw-*` bridges' traffic to `${ROUTER_IP}`, and to `100.64.0.0/10`, beside the DMZ's | None has a reason to: their DNS goes to public resolvers and their traffic only passes through the router. The router's own restriction is the control that covers the host and the peers too; this one does not depend on the router getting it right, but only as far as an address can name the router. Under CGNAT its WAN address is in `100.64.0.0/10`, which the containers' drop and the DMZ's private-range drop both cover. A public WAN address cannot be named when the ruleset renders, so a router that answers its management on that address to LAN-side traffic is reachable from every container and DMZ host, and only a router-side restriction by source refuses them (docs/05-router.md §11). `100.64.0.0/10` is a tailnet's range too, and the drop stays whole: an exception would let every container on the bridge, not the one that wanted it, reach whatever answers there, so `validate.sh` refuses `ALERT_URL`, `LOG_REMOTE_URL`, `DOZZLE_REMOTE_HOSTS`, `DOZZLE_REMOTE_AGENTS`, `PROXMOX_HOST`, every VM's address (invariant 15), the DMZ hosts, `${STANDBY_LAN_IP}` and `${DNS_VIP}` at a literal address in it, an IPv4-mapped IPv6 one included, which Uptime Kuma, Vector, Dozzle, Traefik and adguardhome-sync would otherwise meet only when it was first needed, and a `${LAN_SUBNET}` that overlaps it, and notes a `*.ts.net` name, which it does not resolve. `HEARTBEAT_URL` is not refused: only `heartbeat.sh` sends to it, from the host, which the drop does not cover. Verified in namespaces: a container reaches another LAN host, arriving as `${PI_LAN_IP}`, and times out at the router, while the Pi's own connection, which `make smoke` makes, still arrives. `validate.sh` walks `forward` with every TCP and UDP port and ICMP from each bridge to `${ROUTER_IP}`, so it fails the rule's absence, its placement below the accepts, and a rule narrowed to the ports someone thought of | Removing it leaves the router's web UI, and whatever its next advisory fixes, to any container on the Pi |
| **Uptime Kuma 2.5.9 rebuilt here without jsDelivr**: `gw-uptime-kuma:2.5.9-slim-rootless`, from `images/uptime-kuma` over `louislam/uptime-kuma:2.5.9-slim-rootless`, with its page's flag font served by Kuma — the gateway's one image built on the Pi | Its page adds a font of country flags, wherever the system draws none, from `cdn.jsdelivr.net` (§4, `chain-status`). The image is upstream's with that address made `/assets/TwemojiCountryFlags.woff2`, the copy upstream's image already carries (country-flag-emoji-polyfill 0.1.10, `node_modules`), and each pre-compressed copy of the changed script, which Kuma serves first, made again by its own Node; nothing is fetched to build it, so it builds on the Pi from the pull's base alone. `setup.sh`'s stack step and `make update` build it, and `check-tags.sh` reads its upstream from the Dockerfile, arm64 required as for every pin here. Run on 2026-11-03: 32 s to build, a cached rebuild 1 s; upstream's owners and modes kept; the compressed copies equal to the script; through Traefik the font answered as `font/woff2`, and in Chromium with Windows's emoji drawing simulated Kuma drew its flags from itself (§7v) | Pulling upstream's image again leaves Windows browsers' flags as two letters, the policy refusing the font, rather than asking jsDelivr. `validate.sh` holds the tag to the Dockerfile's, `pull_policy` to never, the context to `images/uptime-kuma`, the Dockerfile to no `ADD`, and every other service to no build |
| **Uptime Kuma is declared** in `config/templates/uptime-kuma` and converged by `scripts/uptime-kuma.sh` over Kuma's own socket.io API, on every install and reload | Kuma keeps its monitors in SQLite, with no configuration file and deliberately no API for writing them. Clicked together, they were state no file recorded, lost with the volume and checked against nothing. The converge signs in as the admin account it makes on an empty database, and adds, changes and removes only monitors tagged `declared`; one made by hand is left alone, and one paused in the UI stays paused. AutoKuma was considered. Its files provider could hold these monitors, but it is a second long-running container keeping Kuma's admin password in its environment, which container inspect, served by the socket proxy, shows Traefik, Dozzle and Vector, and its Docker provider would widen that proxy further. A script run at install, reload and smoke keeps the password in `.env`, and its `--check` puts drift in `make smoke` | Managing monitors in the UI loses them on a rebuild and every check that ties them to the routes. AutoKuma puts the admin password where every socket-proxy reader sees it |
| **A route's monitor asks its backend**, where Traefik forwards, and the certificate monitor alone goes through Traefik | From the Pi every route answers 403, because its connections arrive from a bridge address `lan-only` refuses, so a check through Traefik proves only that Traefik answers. The certificate monitor accepts that 403, which comes after the handshake. The gateway's containers resolve publicly, so `auth.${DOMAIN}` is pinned to `${PI_LAN_IP}` in Kuma's `extra_hosts`. Domain expiry is turned on only where Kuma can look the TLD up over RDAP, since an unsupported one logs a warning at every check | Monitors on `https://<name>.${DOMAIN}` are red for 403, or with 403 accepted green while the backend is down. Dropping the pin makes the certificate monitor fail to resolve |
| **Each scheduled job reports success to a push monitor**, from `ExecStartPost`, with a token derived from `UPTIME_KUMA_PASSWORD` and the unit's name | `OnFailure=` cannot report a job that never ran; silence past the monitor's interval can. A derived token is the same at the unit and the monitor with no file of tokens to keep, and it reaches Kuma through `docker compose exec` on stdin, since an argument is readable by every local user. Kuma publishes no port | A unit without `${KUMAPUSH}` leaves its monitor down for good, and `validate.sh` fails one that has `${ONFAILURE}` without it. The heartbeat is the exception it allows: its ping is its report of success, which its check misses off the Pi, and a push every five minutes would spend a `docker compose exec` on reporting to the Kuma the heartbeat judges. A stored token would be one more credential to rotate |
| **`MEDIA_PROFILES`, `APPS_PROFILES` and `PERSONAL_PROFILES` copy each VM's `COMPOSE_PROFILES`**, and each gates the optional monitors **of its own VM's group alone** (`media`, `apps`, `personal`) | This repository cannot see which optional services a VM runs. A monitor on one switched off is red for good, which teaches everyone to ignore red. A profile is only ever one VM's: read against one list for every group, as `MEDIA_PROFILES` was until 2026-10-09, the apps VM's `paste` would be off for good while `MEDIA_PROFILES` lacked it. So `uptime-kuma.sh` reads each group's monitors against its VM's variable, and refuses a monitor that waits for a profile in a group no VM's variable is read for, which could never be told on or off. `.env.example` ships `APPS_PROFILES` empty and `PERSONAL_PROFILES=people`, as the two VMs ship `COMPOSE_PROFILES`. `validate.sh` notes each variable absent from `.env`, and with a checkout beside compares each copy with that VM's `.env`, every name in it with a profile some service there runs under, each monitor's profile with its service's, and its path with that service's healthcheck. Run with `uptime-kuma.sh --expected`: as shipped, ConvertX, changedetection.io and PrivateBin were set aside with Homarr, Dispatcharr and Tdarr; `APPS_PROFILES=paste` brought PrivateBin back; `PERSONAL_PROFILES` empty set Monica aside; `MEDIA_PROFILES` given `paste` and `people` brought back neither; and a profile on a gateway monitor was refused | Watching every optional service makes a permanent red; watching none leaves them unwatched. One variable for every VM makes a profile name one VM uses decide another's monitors |
| **Kuma's volume is not backed up, and its own two-factor stays off** | Its monitors are declared and its history is expendable: on an empty volume the monitors step makes the account and every monitor again. The monitors step signs in as `admin` and cannot answer a TOTP, and Authentik has already asked for a second factor before Kuma is reached | Kuma's two-factor on fails every monitors step and every smoke test at the login |
| Access log rotated by **signal, not `copytruncate`** | Traefik reopens on `USR1` (`listenSignals` in `pkg/server/server_signals.go` and the access log's `Rotate` at v3.7.17), so the stanza renames the log and signals. `copytruncate` is for a program that cannot be told to reopen, and loses what is written between the copy and the truncation (logrotate(8) at 3.22.0). Run under trixie's logrotate 3.22.0 against v3.7.13: after the rotation every request went to the new file, and without the postrotate every one went on into `access.log.1`. This row once said `copytruncate` leaves a sparse file; Traefik opens the log `O_APPEND`, and in the same run a truncated one stayed dense | Switching to `copytruncate` to drop the host dependency copies the day's log on the Pi's storage at every rotation and loses what is written in its window. Dropping the postrotate leaves CrowdSec reading an empty file. CrowdSec, unlike Vector, misses what Traefik writes between the rename and the `USR1` (nxadm/tail v1.4.11 reopens by path at the rename and never drains the old file; run against Traefik v3.7.13 and Vector 0.58.0: 15 of 40 lines read with 25 written in the window, and two lines lost per rotation under load), so keep the postrotate short |
| Restore drill restores into a **throwaway Postgres**, by **the path a real restore takes** | Proves the dump replays and Authentik's tables come back populated, without stopping the gateway, so it can run unattended every week. It proves the restore only because the two share one path in `restore.sh`: an empty volume the image initialises, readiness asked over TCP, the dump replayed with `psql -1`, and the same assertions afterwards. Until they did, the drill replayed into an empty cluster while a restore replayed over the live one, a path no drill ever ran. A real restore also runs the drill's replay first, into a throwaway of its own, before it stops anything: a dump that fails there leaves the gateway running, where it used to fail after the stack was down and the database set aside (observed with a dump ending in a division by zero). Readiness is TCP because on an empty volume the entrypoint's temporary init server listens on the socket alone: `pg_isready` there said ready before the database existed, and a query straight after it failed every time in ten on 18.6 when polled at 50 ms | A drill that touches the live database will not be run, and an untested backup is a belief. Giving the restore a path of its own again makes every Sunday's pass a statement about a path nobody restores by. Dropping the restore's own throwaway replay takes the gateway down for a backup the drill would have failed. Probing the socket again fails a sound backup at random, at high priority |
| CrowdSec plugin is **`maxlerebourg/...`**, v1.8.1 | The previously pinned `maxlanternier/...` does not exist — 404 on the Go module proxy, absent from the Traefik catalogue. A plugin Traefik cannot fetch stops it under `abortOnPluginFailure: true` (the row below). At the default, which was in force when the wrong path was pinned, Traefik logs "Plugins are disabled", and every router whose chain names `crowdsec` (`chain-authenticated`, `chain-identity`) fails to build and answers 404 (v3.7.17 `cmd/traefik/traefik.go:255-262`; run on v3.7.13). v1.8.1 (2026-10-18) is upstream's newest stable tag; v1.8.0 has the same code but reports itself to the LAPI as v1.7.1, so it was passed over. It fixes three stream-mode faults that applied to this configuration, latent behind `lan-only`, the first two run at both tags (§7j): a decision replaced within one poll by one of another type, a captcha raised to a ban say, was dropped, leaving the address unbanned for the new decision's whole term (#406; a replacement of the same type never reaches the plugin as a deletion, because the LAPI's stream lists an expired decision only when no other of its scope, type and value outlasts it, `longestDecisionForScopeTypeValue` in `pkg/database/decisions.go` at CrowdSec v1.8.1); a decision of an unknown type let the address through (#403); and under Yaegi the stream poll could wait up to twenty minutes behind the metrics ticker (#399) | "Correcting" the spelling back stops Traefik at start (§8, `failed to create plugin builder`); pinning a fork that exists loads someone else's code into every chain that names `crowdsec` |
| Squid caches **plain HTTP only**; no TLS interception | Repositories that installers still configure over plain HTTP — Debian's container images and, by its documentation (unverified against the installer), its netinst, Ubuntu, Proxmox's No-Subscription — are the traffic worth caching, and their packages are signed. Debian's cloud images default to HTTPS, as GitHub copies of `debian-cloud-images` have it (unverified upstream: salsa.debian.org was unreachable), and are cached only once switched to `http://` (docs/02-networking.md). Caching HTTPS needs SSL-bump: a private CA on every device, broken pinning, and a gateway that can read every session | Enabling `ssl_bump` to "improve the hit rate" converts the proxy into an interception device and silently widens exposure further than any other change in this repository |
| **Rejected: a transparent or LAN-wide cache** | LAN traffic does not traverse the Pi, and redirecting it there to enable caching would make the Pi the router for the whole network to accelerate the small fraction of traffic that is still cacheable | Adding a WCCP/DNAT redirect makes the Pi a single point of failure for all internet access, on hardware sized for ingress rather than routing |
| `cache_dir` is **aufs**, not ufs | `ufs` does cache I/O on the main thread, so one slow SD-card read stalls every client. The on-disk format is identical, so the change costs nothing | Reverting to `ufs` reintroduces head-of-line blocking that presents as "the proxy is slow" under concurrent VM updates |
| apt indexes pinned to **`0 0% 0 refresh-ims`** | A stale `Packages` file checked against a fresh signed `Release` is what produces apt's `Hash Sum mismatch`. The catch-all `refresh_pattern .` would otherwise allow it | Removing these patterns breaks apt intermittently on every VM, in a way that looks like a mirror problem rather than a proxy one |
| The router carries VLAN 20 but holds **no address in it** | A router with an interface in `${DMZ_SUBNET}` routes DMZ↔LAN itself, around the Pi. The DMZ keeps working and stops isolating, with nothing to indicate the difference | Creating a VLAN interface on the router "so the DMZ has DHCP" silently voids every DMZ rule in `gateway.nft` |
| DHCP advertises **only one** resolver: `${DNS_VIP}` with failover on, `${PI_LAN_IP}` with it off — amended from `${PI_LAN_IP}` alone when the standby arrived | Clients choose freely between advertised resolvers, so a public secondary sends roughly half of internal lookups past AdGuard's split-horizon rewrite. With failover on, the one address is a floating one, held by whichever of this Pi and the standby is healthy (the floating-address row below). So the rule keeps its meaning and gains a failover. With it off (the optional-failover row below) the one address is `${PI_LAN_IP}` again, and has no failover by choice | Adding `1.1.1.1` as a "backup" makes internal names resolve to public addresses intermittently, per device, with no pattern. Advertising `${PI_LAN_IP}` with failover on still works, and silently removes the failover. Advertising `${STANDBY_LAN_IP}` beside `${DNS_VIP}` runs part of every device's lookups through the standby's lean lists all the time. `client-check.sh` fails all three |
| **IPv6 is off end to end**, and no IPv6 ruleset is written: the router offers the LAN none, and the Pi routes none | Decided with the user on 2026-10-03 (§7.2). Nothing here filters or resolves IPv6: AdGuard publishes 53 on IPv4 addresses, Unbound is `do-ip6: no`, the host bouncer's `ipv6` block is disabled, and `gateway.nft`'s `inet` table sees IPv6 only through rules written for IPv4, among them the DMZ's `iifname "${DMZ_IF}" oifname "${LAN_IF}" accept` and the peers' `iifname "wg0" oifname "${LAN_IF}" accept`, which name no family. Turning it on means all of that at once. Keeping it off is a router setting no file here renders (docs/05-router.md §1), and the Pi cannot see it. `12-lan.network` sets `IPv6AcceptRA=no`, without which networkd solicits and acts on advertisements whatever the kernel's forwarding sysctl says (`link_ndisc_enabled`, systemd v257.13), and networkd sets the kernel's own `accept_ra` to 0 on every link it manages. So from `dmz-setup.sh` on, the Pi takes no IPv6 address or route whatever the router offers. Its input chain drops the advertisements besides: it admits no ICMPv6, and conntrack leaves router advertisements and neighbour discovery untracked (`nf_conntrack_proto_icmpv6.c`, Linux 6.12), so they meet the policy drop ahead of the socket networkd would read them from (`icmp6-util.c`), but only once loaded, and `dmz-setup.sh` hands networkd the link before it loads the ruleset. What NetworkManager took from an advertisement before then, networkd removes as it takes the link over, unless it was advertised without expiry: `KeepConfiguration=static` keeps a foreign address only if it never expires, and a foreign route only if it is static (`networkd-address.c`, `networkd-route.c`). The tripwire is therefore on a client: `client-check.sh` fails an IPv6 resolver beside the advertised one, and docs/05-router.md §1 gives the two commands that show a prefix. A counter on the dropped advertisements was not added: every load of the ruleset restarts it at zero, so it reads clean until the router next advertises unasked, through the `make smoke` that `setup.sh` runs straight after loading it. What the Pi can check, it does: `host-prep.sh` writes `net.ipv6.conf.all.forwarding=0`, and `make smoke` fails any non-zero value, on which the kernel forwards (`ip6_forward`, Linux 6.12). It used to write 1, which nothing needs: wg-easy runs with `DISABLE_IPV6`, and Docker turns forwarding on only for a network with IPv6 (`bridge_linux.go`, moby docker-v29.8.1) | IPv6 on at the router, or an ISP prefix reaching the LAN, gives every device a resolver AdGuard never sees and a path no rule here was written for, while everything at home keeps working. A Pi forwarding IPv6 again would pass a DMZ host's IPv6 to the LAN through that family-less accept once it had somewhere to send it. Today it has no IPv6 route or neighbour on the LAN: it ignores the advertisements, and its input chain drops them and neighbour discovery besides. Removing `IPv6AcceptRA=no` and writing the first ICMPv6 accept toward IPv6 would give it both (traced from the ruleset, the kernel and networkd, not run). Enabling it is a project of its own: IPv6 rules in `gateway.nft`, ICMPv6 in its input chain, `IPv6AcceptRA=no` out of `12-lan.network`, the bouncer's `ipv6` block, `geo_input`'s drop of WireGuard over IPv6 while `GEO_ALLOW` is set, AdGuard and Unbound on IPv6, and this row rewritten |
| **Rejected: the router's own VPN**, though the ER7206 has one | Peers must keep their `${WG_SUBNET}` addresses for `lan-only` and CrowdSec attribution, and a router-terminated tunnel lands on the LAN without traversing the firewall, the bouncer or any chain | Enabling it creates a second remote-access path governed by a policy this repository does not describe or validate |
| `setup.sh` owns the **install order** | The bouncer cannot register before the LAPI is published and the schedule needs the volumes to exist. That order lived only in prose, where it drifted from the scripts it described | Documenting the order again somewhere else creates a second source of truth, and the one people follow will be the stale one |
| The operator reaches Docker through the socket's **`docker` group**, which `setup.sh`'s preflight **offers and never assumes** | Every step that runs docker does so as the checkout's owner, as do the make targets afterwards; only the root steps escalate, one by one. The socket is `root:docker`, mode 660, so without the group every docker command needs sudo, and nothing here used to say so: the preflight only warned, and the stack step then failed. A fresh install run under sudo instead creates `.env` at mode 600 owned by root, which no later command as the operator can read. Docker documents the group as root-equivalent, so the preflight asks before `usermod`, as does the env step when it cannot reach Docker to look for an earlier install's volumes. It then stops, because membership reaches only sessions that start afterwards, and a member whose session predates it is told to log in again rather than offered the group twice | Adding the user without asking hands out root without the question. Opening the socket wider — mode 666, or an ACL — gives the same power to every local account, or is undone by the next daemon restart. Running the install under sudo leaves a root-owned `.env` |
| `make reload` is **`setup.sh --reload`**, not a second script, and its stack step **recreates whatever read a changed render**, or a changed file it mounts from `config/static` | Applying a changed `.env` is the install order without the install-only steps, and that order lives in one place (the `setup.sh` row above). `docker compose up -d` recreates only the services whose own Compose configuration changed, while config-render rewrites every file on each `up`: observed on Compose 5.1.1, an exited one-shot is started again and waited for, and an unchanged dependent keeps running on the old render. So a changed subnet, key or template reached Traefik's watched routes and nothing else. Squid, Vector and CrowdSec went on with what they read at their last start, and Traefik with its static file and, for its decision stream, the LAPI key: the plugin reads `crowdsecLapiKeyFile` in every `New()`, so the next route rebuild hands AppSec the new key, but its stream and metrics tickers start once per process, from the first instance (`bouncer.go:320-344` at plugin v1.8.1; one Yaegi interpreter per process, `pkg/plugins/builder.go` at v3.7.17). A key changed by `make up` therefore turns AppSec's answer into a 401, and so a 403 for every request from outside the trusted ranges, at the next rebuild while CrowdSec still holds the old key; once `bouncer-setup.sh` registers the new one, the stream is refused on every poll and, under `updateMaxFailure: "-1"`, serves its last decisions without marking itself unhealthy until Traefik is recreated (run on v3.7.13 against a stand-in LAPI). The stack step recreates each reader whose files now differ from what it started with, wherever the change came from. It used to compare config-render's output before its own run with the output after, so a change an earlier `make up`, `make update` or `--only host` had already written looked like none, and the readers kept the old configuration: observed, Squid kept its old `SQUID_CACHE_MB` through `make up` and then `make reload`. What each reader read is now recorded in `config/rendered/.readers` at the end of every stack step, against the container's id and start time. A reader started since by anything else, a reboot or `make restart`, read what its files held just before this `up` if none of them was written after it started, judged to the nanosecond. Otherwise what it read is not known, and it is recreated. Run on Docker 29.6.2 and Compose 5.3.1 against config-render, on Alpine 3.24's busybox, and four stand-in readers, each recording at start what it read: the stale reader was recreated after `make up`, after a host-side whitelist render and on a direct reload, and none was after `make render` or a restart. That held for the stack step alone, not for `make reload`, whose host step rendered CrowdSec's whitelist again first: the same file with a new mtime, later than the start of a CrowdSec a reboot or `make restart` had restarted, so the first reload after each recreated CrowdSec for nothing. `host-prep.sh` now renders it aside and installs it only where its content or mode differs. Driven through the stack step and the host step's block, both extracted verbatim, with docker stubbed: a reboot followed by an unchanged reload recreated nothing, and a changed `LAN_SUBNET` still recreated CrowdSec, with a reboot first and without. With no record, each reader whose files had been written since it started was recreated, Traefik included, and after `make restart` followed by `make up` that was all four: the price of not knowing. In a reload the firewall step runs only when what it would install differs from `/etc/nftables.conf` and the network units, or `table inet gateway` is not loaded, and prints the difference before asking for `keep`. `bouncer-setup.sh` restarts the bouncer only for a changed configuration, a key registered again or a bouncer not running, because a restart empties its table. CrowdSec's `acquis.yaml` is mounted from `config/static`, where no render touches it, and a bind mount's contents are not part of Compose's model, so a `git pull` that changed it reached the agent only at its next restart (run against v1.8.1: two stack steps after a pull left the container and its acquisition as they were; a restart picked the new source up). The same held for every other file a service mounts from `config/static` and reads at its start: Unbound's `unbound.conf`, Dozzle's `dozzle.yml` and the socket proxies' configurations went on as they started until something restarted them, and a file `git pull` replaces stays the old one inside the running container. `setup.sh`'s `STATIC_READS` gives each such file to its service, which counts it in that service's tree and makes the service a reader the stack step follows, and `make validate` fails a file mounted from `config/static` that it does not list. Authentik's blueprint directory is the exception: a directory shows each file as it now is, the worker applies a changed blueprint itself, and the authentik step converges. Driven through the stack step, extracted verbatim, with docker stubbed: a change to each of the five files recreated its service alone, an unchanged reload recreated nothing, and the first reload after this change, on a record the older step wrote, recreated none of the four render readers | A separate reload script restates the order and drifts from it. Comparing only this run's render before and after misses every change an earlier `up` or `host-prep.sh` had already written, and treating a reader that cannot be accounted for as current brings that back. Writing the whitelist unconditionally in `host-prep.sh` again restarts the LAPI at the first reload after every reboot, and during a WAN outage the restarted agent can fail its start and stop the reload at the bouncer step. Recreating every reader on each reload restarts Traefik, which fetches its plugin at every start (the `abortOnPluginFailure` row), so a reload during a WAN outage would take every route down with it. Running the firewall step unconditionally asks for `keep` on every reload, which teaches the operator to type it without reading |
| Required variables carry `:?` in Compose | An unset variable interpolates to an empty string, so a bare `docker compose up` produced blank subnets and empty ACLs that look like working configuration | Removing the guards restores a failure mode where the gateway starts and quietly protects nothing |
| `.env` is **plain `KEY=value`**, and `make validate` enforces it | `load_env` reads `.env` literally and never sources it, because sourcing would execute it and expand `$$` into a process ID. Compose reads more: it strips quotes, trims whitespace around the value and the `=`, drops a ` #` comment and a carriage return, and accepts `export` and an indented line. Compared with Compose 5.1.1, each of those seven spellings gives every container one value and every script another, or none: the password wg-easy was seeded with and the one `wg-easy-config.sh` sends, the key the LAPI registered and the one the host bouncer presents. `$` has its own checks, for the variables where it bites | Teaching `load_env` to strip quotes looks kinder and reimplements Compose's parser a piece at a time: escapes inside double quotes, interpolation and multi-line values would still differ, silently. `lib.sh` is also byte-compared with the standby repository's. Relaxing the check to a note lets the mismatch reach a first start, which for wg-easy is permanent |
| `setup.sh` **refuses to generate secrets over an earlier install's volumes**, and while it cannot ask Docker whether any survive | The env step generates thirteen secrets (nine until the personal VM's four OpenID clients arrived on 2026-10-09) and, from 2026-10-17, Dozzle's agent pair, which binds no volume's state. Four volumes hold state bound to the secrets: `gw_wg_easy` the account wg-easy seeds once from `WG_ADMIN_PASSWORD`, `gw_authentik_db` the role whose password initdb takes once from `PG_PASS` and the `akadmin` Authentik made once from `AUTHENTIK_BOOTSTRAP_PASSWORD`, `gw_crowdsec_data` the bouncers registered under the two keys, and `gw_uptime_kuma` the admin account `uptime-kuma.sh` makes once from `UPTIME_KUMA_PASSWORD`. Deleting the checkout keeps all four, and so do `docker volume prune` without `-a` and `docker system prune --volumes` (both observed on Docker 29.3.1) and `docker compose down -v`, which never removes an external volume. A reinstall that regenerated `.env` over them failed at the vpn step and then the bouncer step, and Authentik would have been next, each for a reason the step could not see. A surviving `gw_uptime_kuma` stops the install earlier, at the monitors step, and its contents are expendable (the Kuma row). The env step looks for exactly those four and names both ways out: the old `.env`, or removing them (docs/01-install.md, Reinstalling). When Docker does not answer, as for a user not yet in its group, it offers the group as the preflight does and otherwise refuses: it used to print a note and generate them all, which is the failure above with the check that would have caught it switched off (observed with Docker stubbed out) | Checking every `gw_*` volume instead makes a clean reinstall throw away `gw_traefik_acme` and ask Let's Encrypt for the certificate again, which it issues for the same names only five times a week. Generating anyway, with a warning, reproduces the four failures in order, and so does generating when Docker cannot be asked |
| The nightly **backup is scheduled**, not manual | The weekly drill was verifying a backup nothing produced, so it exited "No backup found" every Sunday and the whole arrangement proved nothing | Removing the timer leaves a drill that passes vacuously or fails permanently, both of which get ignored |
| `dmz-setup.sh` reverts **addressing too**, not just the ruleset | Switching `${LAN_IF}` from DHCP to static is the likelier way to lose a headless box, and enabling systemd-networkd can drop the link by itself. The auto-revert covered only nftables | Narrowing the revert back to the ruleset leaves the more dangerous half of the change one-way |
| `bouncer-setup.sh` **asks** before `curl … \| bash`, and **does not offer it on Debian 13** | Piping a remote script into a root shell is a real supply-chain step; upstream documents it, this repository does not take it silently. On trixie the source it writes names an index packagecloud leaves empty, which then fails every `apt-get update` on the host (§8), so the script prints the key and the distribution-neutral source to add by hand instead. The key stays armoured, as `.asc` in `/etc/apt/keyrings`, where apt's `sources.list(5)` puts a keyring the operator manages: trixie's apt 3.0.3 verifies with sqv 1.3.0 whenever `/usr/bin/sqv` exists and `APT::Key::GPGVCommand` is unset (`pkgAcqMetaBase::QueueForSignatureVerify` in `acquire-item.cc`), and sqv reads an armoured key, while its gpgv path dearmours a file ending `.asc` itself (`gpgv.cc`). So the steps need no `gpg`, which apt only suggests. They set the key's mode 0644, because apt reads it as `_apt` (`sources.list(5)`): written under a root umask of 077 it failed `apt-get update` with `Permission denied`. Run in `debian:trixie` (13.7) on 2026-10-03 against a repository signed for the test: the armoured key passed `apt-get update` under either directory, another key failed it with `Missing key …` and `is not signed`, and the old `gpg --dearmor` step, on a host without gpg, left an empty keyring that failed it the same way. packagecloud's key itself could not be fetched here (its CDN is blocked), so its armour is unverified, and upstream's `gpg --dearmor` says nothing of it, since gpg passes a binary key through unchanged. sqv takes either form under either name, so on trixie nothing rests on it; only apt's gpgv path would refuse a binary key named `.asc` | Making it unconditional buries a network-fetched root execution inside an install script. Offering it on trixie again trades a missing package for a broken apt. Piping the key through `gpg --dearmor` again fails on a host without gnupg; naming the armoured key `.gpg` passes sqv but not apt's gpgv path |
| The DMZ's DNS and Traefik access lives in **`forward`**, against `@docker_nets`, with **`ct status dnat`** | Those services are containers with published ports, so their traffic is DNAT'd and forwarded. The `input` rules that used to grant them could never match, while `iifname DMZ ip daddr @docker_nets drop` in `forward` silently denied all three — the comment on that rule said "DMZ reaches containers only via published ports" and it did the exact opposite. Each grant also requires `ct status dnat`, so a DMZ host, whose default route is this Pi, cannot address a container directly on the same ports: wherever Docker's `raw` drop is off, AdGuard's 53 and Traefik's 443 at the containers' own addresses, as measured (§7.21), and under gateway mode `nat-unprotected` any container listening on 53, 80 or 443, Unbound at `172.28.1.53` among them, around AdGuard's filtering | Moving the grants back to `input` leaves a DMZ with no DNS and no route to Traefik, and a ruleset that reads as though it has both. Dropping `ct status dnat` from them leaves that to Docker's `raw` drop. Spelling it `ct status == dnat` or `ct status { dnat }` loses the DMZ its DNS and Traefik outright: nft then compares the whole status word, which never equals `dnat` alone on a DNAT'd flow (the row on what `forward` admits into the container bridges), and `make validate` fails it |
| Squid **denies private destinations** | It sits on `gw_edge`, so it can reach every routed container by address. It cannot resolve their names: `dns_nameservers ${PI_LAN_IP}` replaces Docker's 127.0.0.11 (Squid 7.2 `src/dns_internal.cc:1602-1605`), and AdGuard and Unbound hold no container names. Source-only ACLs let any LAN client proxy to `gw-dozzle`'s or `authentik-server`'s address and arrive behind the Traefik chain meant to authenticate them. The deny names the containers by `${DOCKER_SUBNET}`, so `make validate` fails a `DOCKER_SUBNET` that does not hold every network `host-prep.sh` makes, or that overlaps the LAN, WireGuard or DMZ range, and `make smoke` asks Squid for AdGuard's `gw_edge` address as well as a LAN host and expects 403 from both. The deny names every private range too, `10.0.0.0/8`, `100.64.0.0/10`, `172.16.0.0/12` and `192.168.0.0/16`: the declared ranges alone left the IoT network, and any other segment at home, to be proxied to for the LAN, the containers and the media VM (observed with Squid 7.2). `make validate` fails an `internal_dst` that leaves out any part of those four ranges or of the LAN, WireGuard, DMZ, container or IoT range, or a deny not ahead of every allow, and `make smoke` asks for an `${IOT_SUBNET}` address as well when there is one. Squid logs `Ignoring earlier ... because it is covered by ...` for each declared range inside a private one at every start: the declared lines stay, so one declared outside the private ranges is still refused | Removing the deny restores an unauthenticated path to every admin UI, reachable with one `curl -x`. So does a `DOCKER_SUBNET` that misses a network: the containers on it are then reached by address, past every chain |
| wg-easy has **`NET_ADMIN` only** | `SYS_MODULE` in the host network namespace is host root by another name — it can load an arbitrary kernel module. `host-prep.sh` inserts the wireguard module and pins it in `/etc/modules-load.d`, so the capability bought nothing | Re-adding it to "fix" a module-loading error hands a container the kernel; load the module on the host instead |
| The Postgres **data volume is never restored** from the archive, and **never replayed over**: a real restore copies it to `gw_authentik_db_prerestore`, empties it, and replays the dump into the cluster the image initialises, in one transaction | A tar of a live data directory is torn; the dump is authoritative. Replaying it over the live cluster, which is what every restore did, failed the other way: `--clean` drops only what the dump names, so a table a later Authentik added stayed behind. With a foreign key into a dumped table the replay stopped at that table's primary key with every drop before it committed and the stack down; without one, the next migrate met a relation that already existed. The first reproduced end to end on 18.6 through `restore.sh`, the second on 16 by the audit that found it; the branch meant to empty the volume was keyed on a MANIFEST line no backup had carried since the volume left the archive. Initialised afresh, the role takes `.env`'s `PG_PASS`. The copy is the way back, and is never overwritten: one already there refuses the next restore until it is removed, unless `/var/lib/gateway-restore/unfinished` says a restore stopped part way, when it is that restore's own and is kept. While that file exists `backup.sh` refuses to dump. `-1` takes a lock per relation for the whole replay: Authentik 2026.8.3 has 1,118 relations in `public`, and a synthetic schema replayed in one transaction at the image's defaults passed with about 5,400 relations and ran out of shared memory at about 9,600 | Re-adding `gw_authentik_db` to the archive restores a torn cluster. Replaying over the live cluster again brings back a rollback that fails half way with the gateway down. Dropping `-1` commits everything before a failure. Overwriting the copy on a re-run loses the only database from before the first attempt |
| A backup and a real restore **share one lock**, drills **another**, the push **a third**, all under `/run/gateway` | A dump taken while a restore replayed its own was a generation that passed the drill without the restored data, and was pushed off-box. Two drills shared one throwaway container and volume, each removed the other's at its start, and both failed a sound backup at high priority. A backup and a restore refuse each other; a drill waits up to 20 minutes for another; only a lock holder writes a staging directory or names a throwaway, so one found at the start was left by a run killed outright and is removed; a restore's throwaway has a name of its own, so a drill beside it is not disturbed. A child still running holds its parent's lock until it exits, so a run killed alone can leave the next one refused for those seconds; systemd stops the whole unit. `/run`, because the world-writable `/run/lock` lets any account create the file first and hold it | One lock for all of them lets an hour-long upload fail the Sunday drill. A lock in `/run/lock` hands every local account a way to stop the backups |
| `dmz-setup.sh` reverts on **any** failure or signal | `revert()` was reachable only when the operator declined at the prompt. A failing `nft -f`, or a Ctrl-C, exited under `set -e` with the addressing already switched and no ruleset loaded — on a headless box. The revert itself ignores `INT`, `TERM`, `HUP` and `PIPE` and attempts every step under `set +e`, because a second Ctrl-C, a hang-up delivered twice or an echo into a dead terminal otherwise stops it half way | Removing the `ERR INT TERM HUP` trap restores a window in which the box is unreachable and nothing puts it back. Resetting the signals in `revert()` rather than ignoring them lets the next one cut it short |
| `dmz-setup.sh`'s revert and `nftables.service`'s stop touch **the gateway's two tables alone**, and the revert **takes down what its units brought up** | The revert used to snapshot `nft list ruleset` and put it back with `nft flush ruleset`. Run in a namespace with iptables-nft 1.8.10 and nftables 1.0.9, that snapshot carried no `xt` lines and reloaded with exit 0, yet iptables-nft then called Docker's `nat` table incompatible and `-C` could not find its DNAT rule. Docker's own deletes go the same way, so a later recreate would leave a stale DNAT ahead of the new one (traced, not run); and the bouncer's ban set came back as it was at the snapshot, a ban made in the window gone and a lifted one back. Now `table inet gateway` and `table ip gateway_nat` are listed, checked with `nft -c` before anything changes, and restored in one transaction, so a failure leaves the candidate loaded rather than nothing; the candidate itself is checked before the trap. Debian's unit stops with `nft flush ruleset`, and its package's postinst runs `deb-systemd-invoke try-restart nftables.service` on every upgrade, read from Ubuntu 24.04's Debian-derived 1.0.9-1ubuntu0.1 (trixie's own `.deb` was not reachable from here; the audit read `--restart-after-upgrade` in Debian 1.1.5-1's `debian/rules`). So the first apt run that upgraded nftables after a reboot took every published port and every kernel ban until Docker and the bouncer restarted. The drop-in clears that stop and runs `/etc/nftables-gateway-stop.nft`, which deletes the two tables; `systemd-analyze verify` (255) loads it cleanly. Replayed, a restart with it kept the bans and Docker's DNAT, and with Debian's stop lost both. networkd never deletes a netdev, nor an address or route it added, so a first run's revert left the DMZ's VLAN up and addressed with no policy on it, and a wrong `ROUTER_IP`'s static default route in place. It now deletes the VLAN link if it is new, and `${PI_LAN_IP}/24`, `${DMZ_PI_IP}/24` and a static default via `${ROUTER_IP}` if each was absent before, and names any step that failed rather than reporting success. All observed against the real script in namespaces, with systemd stubbed | Flushing the ruleset again brings both breakages back; `validate.sh`'s tripwire (invariant 9) fails a flush spelt out in a script or nftables file, and any line in the drop-in beside its two `ExecStop=`. Taking down "every new address" instead removes `${DNS_VIP}` whenever keepalived re-adds it in the window, as an early draft did. Removing the drop-in makes the next nftables upgrade a gateway outage nothing reports before `make smoke`, which fails on it. Not yet run on trixie's nftables 1.1.3 and iptables 1.8.11, nor on the Pi |
| Traffic from the DMZ is judged by **source** as well as interface, and the LAN's accept into it names **`@lan_nets`** | Nothing checks a source address on its way in: rp_filter is off at the kernel default and loose under systemd's `50-default.conf`, and nothing here sets it. So a DMZ host could send DNS as any LAN address, exhaust that device's share of AdGuard's per-client rate limit and cut it off, with keepalived's probe, which uses TCP, never noticing; or ride a LAN client's established flow. The first rule of `input` and of `forward` drops anything on `${DMZ_IF}` not from `${DMZ_SUBNET}`, ahead of `ct state established` and every grant. A rule, not rp_filter: it applies when the ruleset loads, and `validate.sh` reads it. In the other direction, the router reaches the DMZ through its static route via this Pi and keeps the source, so a port forward or "DMZ host" setting there would publish a DMZ host past Traefik, CrowdSec and Authentik; the accept now admits `@lan_nets` alone, the DMZ's equivalent of the anti-publish drop. Peers arrive on `wg0`, which has its own accept. Observed in namespaces: a forged LAN source from the DMZ was forwarded to a DNAT'd AdGuard and accepted in `input` before, and dropped in both after; an outside source to a DMZ host likewise | Moving the source drop below `ct state established` admits forged packets that match a LAN flow; `validate.sh` fails that and its absence. Dropping `ip saddr @lan_nets` from the LAN's accept reopens the DMZ to a forward put back on the router, and so does any other accept towards `${DMZ_IF}`, such as an `oifname` one beside `wg0`'s: `validate.sh` walks `forward` with callers from outside the LAN, a worn DMZ address among them, to every DMZ port over TCP and UDP, and fails any rule that may admit them. A DMZ host configured outside `${DMZ_SUBNET}` now reaches nothing, which is the point |
| `dmz-setup.sh` **proves the gateway** before it offers `keep`, and refuses a `ROUTER_IP` off `PI_LAN_IP`'s /24 before touching anything | SSH from the LAN needs no gateway, so the check the prompt asks of the operator passes a wrong `ROUTER_IP`. The Pi answers, `keep` is typed, and the Pi has lost everything past the LAN: its own lookups, and with them every image pull, which fails as `lookup ghcr.io …` and reads like a bad image URL. So after applying, the default route must go via `ROUTER_IP` and the router must answer ARP there, or the change reverts. `ping` only provokes the ARP, so a router that ignores echo requests still passes. The /24 test comes first because the revert is a risk of its own (the row above on the gateway's two tables). `validate.sh` enforces the same /24 on the file. `setup.sh`'s preflight compares `LAN_SUBNET` and `ROUTER_IP` with the host's own address and default route, because a file that agrees with itself can still describe another network — the example's, before it was moved to the ER7206's `192.168.0.0/24` | Removing the check hands the decision back to someone looking at a terminal that still works. Replacing the ARP test with a ping reply reverts on every router that drops echo requests. Dropping the preflight comparison lets an `.env` copied from another network through every check that reads only the file |
| Backup targets in the Makefile use **sudo** | `backup.sh` creates the tree root-owned at 0700, so an unprivileged drill cannot read the backups the nightly timer writes. Under `pipefail` the denied `find` killed the script before it could say so | Dropping the sudo makes `make drill` fail with no output at all, which reads as a broken backup arrangement rather than a permissions one |
| CrowdSec's SQLite is taken with the **online backup API**, not tarred | The agent *image's* own config file — upstream `build/docker/config.yaml`, `use_wal: false`, byte-identical at v1.7.8, v1.8.1 and v1.8.2 — puts the database in rollback-journal mode; that line is copied into `gw_crowdsec_config` on first start and never overwritten by the entrypoint (`rsync --ignore-existing`), and it is the image's choice rather than the software's, whose default when the key is absent is WAL *on* for a local filesystem. So it runs in rollback-journal mode: the writer edits the main file in place and a reader passing through it once collects pages from two different transactions. This is the same argument the script already makes for not tarring the Postgres data directory, and it is easier to miss because a single file looks copyable. Measured on a stand-in database under a write load — five of six plain copies would not open, six of six online-backup snapshots were sound. `crowdsec.db*` is excluded from the volume archive; `pages=-1` copies it under one read lock, and the agent's DSN carries `_busy_timeout=100000` so a writer arriving mid-copy waits rather than erroring | Putting the file back in the tar produces a backup that is the wrong kind of broken: it restores. The drill asserts both halves, so reverting one without the other fails loudly. Note also `sqlite3.connect(path)` versus `mode=rw` — the plain form CREATES a missing file, so a wrong path yields an empty database that passes every check |
| The off-box copy is a **separate unit**, and refuses to run unencrypted | A push inside `backup.sh` fails `gateway-backup.service`, and `alert.sh` then reports "gateway-backup.service failed / newest backup: 0h old" — a contradiction to untangle before acting. It would also sit inside that script's `ERR` trap, which deletes the staging directory, so a network blip would discard a good backup, and it would run before the retention prune or skip it. `copyto`, never `sync`: a sync makes the far side mirror this host, so a wrong Pi would erase the copy meant to outlive it. That stops this script deleting, and no more: root on a compromised Pi reads the same `rclone.conf`. What keeps the copies is a credential that cannot delete, with versioning on and retention set by another credential (docs/01-install.md gives B2's capabilities and an S3 policy, whose `AbortMultipartUpload`, granted on the bucket's objects, lets rclone abandon the parts of an upload that fails or is stopped with `SIGINT` or `SIGTERM` and reaches no stored object or version, with a lifecycle rule for the uploads whose abort never arrives), and the push asks the remote rather than assuming: every run, a generation already pushed included, it writes a probe beside the backups under a new name, tries to delete it for good (`--b2-hard-delete`, since B2's default hide keeps the version and any key that writes may hide), and fails the unit if the probe is gone. The name is new because rclone 1.60.1's hard delete removes the newest version alone (`backend/b2/b2.go`, `Remove`): under one fixed name, the probe a scoped key left on its first night became current again whenever a later key deleted its own, and a key that could delete passed from then on (observed against a versioned B2 stand-in). Both writes pass `--s3-no-check-bucket`: rclone 1.60.1 otherwise asks S3 to create the bucket before its first write (`backend/s3/s3.go`, `makeBucket`), which a key scoped this way is refused, and the push stopped there (observed against a MinIO stand-in). The probe asks for `b2_delete_file_version` on B2 and `DeleteObject` on S3 and nothing more, so B2's `writeBuckets`, which could set a lifecycle that deletes, and S3's `DeleteObjectVersion` are confirmed once by hand. A provider that cannot issue a key able to write and not delete — OneDrive, Google Drive, Dropbox, plain SFTP — is therefore not supported: the copy is made and the unit fails every night. The remote is a named one in root's `rclone.conf`: an inline connection string carried its credential into rclone's argv, the journal and syslog (shown with rclone 1.60.1), so `validate.sh` and the push refuse one | Folding it back into `backup.sh` reintroduces all three. Dropping the probe returns the off-box copy to a claim nothing establishes; probing under a fixed name again lets the first night's probe answer for every key after it. Dropping `--s3-no-check-bucket` stops every push to a scoped S3 key at its first write. Accepting a connection string again puts the storage key where every local account and CrowdSec can read it. Dropping the `BACKUP_AGE_RECIPIENT` requirement sends the wildcard's private key, every WireGuard peer key, the LAPI credentials and AdGuard's admin hash to third-party storage in the clear — invariant 7 refuses `.env` in a *local* backup directory for a weaker reason. Setting `BACKUP_DEST` to a mounted remote instead means a dropped link leaves no local copy and the drill nothing to verify |
| `abortOnPluginFailure: true`, knowing the plugin is **fetched from `plugins.traefik.io` at every start** | Read at v3.7.17: `Download` always asks the registry, sending the cached archive's hash and expecting 304 (`pkg/plugins/downloader.go:56-124`), and any failure calls `ResetAll()`, which empties the cache (`pkg/plugins/plugins.go:32-34`). The `traefik-plugins` volume therefore saves a download, not a dependency: every start needs the WAN, working DNS and the registry. The plugin builder is made once per process (`cmd/traefik/traefik.go:255-262`). At the default, `false`, a failure logs "Plugins are disabled" and every router whose chain names `crowdsec` fails to build and answers 404 (`pkg/server/middleware/middlewares.go:413`) — broken, not unprotected, as the template comment used to say — and it stays so for the life of the process, after the registry is back. With `true`, Traefik exits (`plugin: failed to create plugin builder ... failed to call service`, observed with `--network none`) and `restart: unless-stopped` retries until the fetch succeeds, so it heals without anyone acting, and a running Traefik implies a loaded plugin — which nothing else here checks (§7.9). The price is every route while the registry is unreachable, `chain-internal`'s recovery tools included, which is a limit on §4's recovery property rather than a breach of it: DNS, WireGuard and SSH do not pass through Traefik. The likeliest trigger is a power cut, when the Pi can start Traefik before the router has the WAN up. Pinning `hash:` does not remove the call. `experimental.localPlugins` from a pinned source would, and is not taken: it moves a supply-chain step into this repository, and has only been run in a test (the Traefik row below) | Setting `false` "so the recovery tools survive a registry outage" leaves every public route answering 404 once the registry is back, with nothing to say so until someone restarts Traefik. Deleting the plugin volume to "force a clean fetch" changes nothing: the fetch happens anyway |
| CrowdSec plugin `updateMaxFailure: "-1"` | The plugin's default, 0, marks the stream unhealthy on the FIRST failed LAPI poll and 403s every request on a chain carrying the middleware — verified in the plugin's own source, where `updateFailure >= updateMaxFailure` is true immediately. That is exactly the outcome the stream-mode row above says was chosen to avoid, and it also fires at every boot before CrowdSec is ready | Removing the line restores the default, and the recorded reason for choosing stream mode stops being true of the configuration |
| Bouncer keys are **converged**, not only registered | CrowdSec's entrypoint registers `BOUNCER_KEY_*` only under a name it does not already hold (`register_bouncer`, `docker_start.sh` at v1.8.2). A database kept from an earlier install, or a key changed in `.env` since, leaves the old key registered and the one in `.env` refused. The host bouncer then exits at start on `access forbidden`: `retry_initial_connect` is unset, so its first failed pull is fatal (go-cs-bouncer v0.0.21 `stream_bouncer.go`). Traefik's plugin is refused on every poll, which `updateMaxFailure: "-1"` keeps quiet, and AppSec answers it 401, which the plugin turns into a 403 for every public request from outside the trusted ranges (`bouncer.go:510-514`, `:545-548`, `:935-937` at plugin v1.8.1, as at v1.7.1), so it cannot be seen from home as an answer; from plugin v1.8.0 Traefik's own log carries it at INFO, as `appsecQuery:unexpectedStatus statusCode:401` (read, not run). `bouncer-setup.sh` asks the LAPI about each key with `HEAD /v1/decisions/stream`, which checks the key and returns before it records an address, a pull or a stream cursor (`api_key.go` and `decisions.go` at v1.8.2), and registers a refused key again: `cscli bouncers delete --ignore-missing`, which deletes the name@address copies with the name, then `add`. Run against v1.8.1: afterwards the old keys were refused, a copy's included, and a second run changed nothing. `make smoke` fails either bouncer if it has not pulled in two minutes. The key reaches the container through `docker exec`'s environment, but cscli takes it only as `--key` (`clibouncer/add.go` at v1.8.2), as the entrypoint's own `register_bouncer` passes it, so while cscli runs the key is in an argv every local account can read in the host's `/proc`. That window is under a second, opens only when a key is registered again, and yields a key that reads decisions and cannot change them. Closing it with `hidepid` on `/proc` (audit finding A34) was declined with the user on 2026-10-03: that window and that key do not justify a host-wide change, which on this systemd host needs `gid=` exemptions for systemd-logind, whose unit drops `CAP_SYS_PTRACE` and reads other users' processes (`units/systemd-logind.service.in`, systemd v257.13), and for polkitd where it is installed, which reads a caller's `/proc/<pid>/stat` as its own user (`polkitunixprocess.c`, read at polkit 126; trixie's package version is not checked). `validate.sh` no longer passes `CROWDSEC_BOUNCER_KEY` and `LOG_REMOTE_TOKEN` to `env(1)` as arguments, and exports them in a subshell instead (observed with `strace`: one `execve` carried the key before, none after) | Probing with `GET` records a pull, binds the probe's address to the bouncer or creates a name@address copy, and a `startup=true` stream request resets the cursor, so Traefik's next delta would miss what arrived in between. Deleting a copy by name is refused ("auto-created and cannot be deleted"). Dropping the step leaves a reinstall whose public surface answers 403 to the internet while every check from the LAN passes |
| `crowdsecAppsecBodyLimit: "65536"`, deliberately **small** | Every caller the plugin inspects is outside `clientTrustedIPs`, which are `lan-only`'s ranges, and `lan-only` refuses it two middlewares later (§4), so AppSec decides bans here, not what reaches a backend. The plugin reads a body up to the limit before it asks AppSec, holds it twice, in a `bytes.Buffer` and in `io.ReadAll`'s slice, and passes the rest on uninspected (`LimitReader`, `TeeReader`, `MultiReader`, `bouncer.go:852-862` at plugin v1.8.1). At the default, 10485760 (`configuration.go:141`), 50 parallel 10 MiB uploads from one address outside the trusted ranges took Traefik v3.7.13 from 102 MB to 2.2 GB and CrowdSec v1.8.1 from 137 MB to 1.1 GB before `lan-only` refused all 50; at 65536 the same load cost Traefik 12 MB, AppSec still inspected all 50, and a pyLoad CVE-2023-0297 payload in a body's first bytes was still blocked (run). The default never let the engine drop an oversized body either, which this row used to imply: the engine drops only a body *longer* than its own 10485760 (`readRequestBody`, `pkg/appsec/request.go:338` at v1.8.2), the plugin sends it at most that, and a 12 MiB body with its payload at the end reached the backend (run) | Restoring the default, or raising the limit to inspect big uploads, lets one DMZ host exhaust the Pi's memory with a few dozen parallel uploads and inspects nothing more that reaches a backend. `0` is not unlimited: it sends AppSec the headers alone. A chain that carried `crowdsec` without `lan-only` after it would pass a body's tail uninspected at any limit; there a buffering middleware with `maxRequestBodyBytes` ahead of it is the bound |
| Both halves of the CrowdSec middleware **fail open on an outage** | LAPI and AppSec are the same container, so one outage takes out both. Having the IP bouncer fail closed while the WAF failed open meant the same event produced opposite behaviours, neither documented | Changing one without the other reintroduces the split. Note the limit, verified in bouncer.go at v1.7.1 and read again at plugin v1.8.1 (`:884-890`, `:902-907`): unreachability (refused, DNS, TLS, timeout, 502/503/504) is governed by `crowdsecAppsecUnreachableBlock` and fails open; a 500 from an engine that is up is governed by `crowdsecAppsecFailureBlock` and fails closed. That is deliberate — an engine answering with an error has inspected nothing — but it is a second posture, not the same one. A third is not an outage, and fails closed: AppSec checks the plugin's key against the LAPI with `HEAD /v1/decisions/stream`, waiting `auth_timeout`, 200 ms by default, and caches a good key for a minute. Once one check has succeeded a slow one only extends the cached key, but with nothing cached, from every agent start until the first check succeeds, a LAPI that does not answer within 200 ms makes AppSec answer 401, and the plugin turns that into a 403 (`config.go:378-412` at CrowdSec v1.8.2, `bouncer.go:935-937` at plugin v1.8.1). A write the size of the community blocklist in rollback-journal mode does exactly that: the Central API insert is one transaction (`alerts.go:257` at v1.8.2), run at start whenever the last pull is more than 1h30 old. Run against v1.8.1 and v3.7.13: a 50,000-decision write held the key check for 2.6 s and refused 7 of 8 outside requests with an empty cache, and none with a cached key. It costs nothing while nothing is published, since `lan-only` refuses every source the plugin inspects; were a route published, `auth_timeout: 0s` in `acquis.yaml` closes it, at the price of a request waiting up to the plugin's 10 s during a LAPI stall |
| The bouncer key is read from a **file**, not inlined | `api@internal` serves plugin option values and the dashboard is on `chain-recovery`, so an inlined key is readable by every LAN client, and was by every WireGuard client while the dashboard was on `chain-internal`. This row previously recorded the opposite conclusion — "the plugin has no key-file option, checked against its v1.7.1 README" — and that premise was wrong: `crowdsecLapiKeyFile` is declared at configuration.go:72, and `GetVariable()` checks `<option>File` *before* the inline field and reads it. The README not documenting an option is not evidence the option is absent. The plugin also checks the key when it builds the middleware (`validateParamsAPIKey`, `configuration.go:380-386`), against a header-token pattern CrowdSec does not enforce: with `abc:def` the LAPI accepted the key while Traefik left `authentik`, `authentik-outpost` and `dmz-api` unbuilt, answering 404 (run on v3.7.13). The pattern admits letters, digits, space and `` ! # $ % & ' * + , - . / = ^ _ ` \| ~ `` and refuses the rest, `( ) : ; < > ? @ [ \ ] { }` and `"` among them. `make validate` holds `CROWDSEC_BOUNCER_KEY` to the narrower A-Z a-z 0-9 `. _ ~ + / = -` that `openssl rand` writes, since Compose rewrites `$` and quotes and `load_env` does not | Inlining the key again to "keep the configuration in one file" republishes it to every LAN client through the dashboard, and `make validate` fails a rendered `traefik/dynamic` that carries it, and a key under 32 characters, which could occur there by chance. Moving the dashboard to `chain-admin` instead makes a DNS or identity outage unrecoverable through the web, which is what §4's recovery property exists to prevent |
| **No entry point trusts `X-Forwarded-For`**, and the plugin's `forwardedHeadersTrustedIPs` is deliberately absent | With no `forwardedHeaders` on an entry point, Traefik deletes `X-Forwarded-For` and its underscore variants from every caller before any middleware runs (`forwarded_header.go:117-120`, wired at `server_entrypoint_tcp.go:662`, HTTP/3 reusing the handler, at v3.7.17), so the CrowdSec plugin falls back to the TCP peer (`GetRemoteIP`, `pkg/ip/ip.go:119-128` at plugin v1.8.1), the address `lan-only` judges too. `forwardedHeadersTrustedIPs: [${LAN_SUBNET}]` was therefore inert, while the "what LAN membership grants" tables and `make inventory` credited every LAN address with declaring its own client address. None could: run against v3.7.13 with the plugin at DEBUG, a LAN client sending `X-Forwarded-For: 198.51.100.7` was logged as itself, and removing the option changed nothing in nine probes. It was misread as well: it names `X-Forwarded-For` entries to skip, not callers allowed to send one (`getIP`, `ip.go:96-116`) | Setting `forwardedHeaders.insecure`, or a `trustedIPs` that covers a caller, on an entry point — for a proxy put in front, say — lets that caller name its address to the plugin: one naming a `${WG_SUBNET}` address skipped the bouncer and the WAF, and one naming an outside address had AppSec file its alert, and the ban it raises, against that address (both run). The plugin's own `forwardedHeadersCustomName` does the same through a header Traefik leaves alone: with no `forwardedHeadersTrustedIPs` its pool is empty, and `getIP` takes the header's rightmost value whoever sent it (`ip.go:23-43, 96-129`). `make validate` fails an entry point that sets `forwardedHeaders`, and a plugin middleware that sets either option, judged from every file and label Traefik reads: it once walked the `.yaml` and `.yml` files alone, and passed the same middleware in a `.toml`. A proxy in front means re-deriving this row, not adding `trustedIPs` |
| Failures are reported by **`OnFailure=` on the units**, not by anything inside the stack | An alert that depends on the thing it reports on is no alert. Vector's off-box sink, CrowdSec's notification plugins and Authentik's mailer are all containers, so they are down in exactly the failure classes worth hearing about — the same argument `schedule.sh` already makes about the backup not depending on the stack. The handler is a *template*, `gateway-alert@%n.service`: systemd drops every `MONITOR_*` variable when several units name one shared handler, so a single handler could not say which unit it was reporting | Consolidating the instances into one `gateway-alert.service` looks tidier and silently produces alerts that do not name the unit. Putting `OnFailure=` on the `.timer` instead of the `.service` is worse: a failing service sends the timer back to waiting, so the timer never fails and the alert never fires |
| **An off-box heartbeat on healthchecks.io**: `HEARTBEAT_URL`, pinged every five minutes by `gateway-heartbeat.timer`, and the standby's own `HEARTBEAT_URL`, a separate check, by its `standby-heartbeat.timer`. Hosted, outside the house's power and WAN | The owner's decision of 2026-10-03 (D8). `OnFailure=` cannot report a Pi that is off, a power cut or a WAN outage, and Kuma cannot report itself (§7.19): that needs something elsewhere that expects a check-in and complains at its absence. A hosted service is the one place a house power cut or WAN outage cannot reach, which a cron on another machine at home is not, and healthchecks is open source, so an instance hosted elsewhere takes the same URL. The ping means healthy, not powered: `heartbeat.sh` sends it only while AdGuard answers keepalived's rewrite probe and Unbound its TTL-0 record on `${PI_LAN_IP}:53`, Traefik answers HTTPS on `:443`, both bouncers pulled within two minutes, and Kuma stored a check within five. Kuma publishes no port, so that is read from its SQLite database, whose newest `heartbeat` row every check writes (uptime-kuma 2.5.7 `server/model/monitor.js` L459-L461, L1070). Otherwise the reasons go to `/fail`, which alerts at once; a first failed run goes to `/log`, which changes no state (healthchecks v4.4 `hc/api/models.py` L517-L539), so a `make restart` pages nobody. The unit fails only when the check could not be told, and `alert.sh` reports the second miss. It is a POST, which a check limited to POST still counts (`hc/api/views.py` L216-L217), with the URL on curl's stdin and each attempt bounded at 10 s. It leaves from the host through the router: `gateway.nft`'s `output` chain accepts, and the host's last resolver is public, so a Pi whose AdGuard is down still reports it. The body is the reasons, naming variables, never values; healthchecks keeps the WAN address and curl's version with each ping (`hc/api/models.py` L553-L557). A check is created with a 5-minute period and a 10-minute grace (docs/01-install.md) | One check pinged by both hosts stays up while either lives and hides the other's silence. A ping sent before the probes, or from an `ExecStartPost=` that runs whatever they found, turns the check into a power light. A grace shorter than a period and a run pages for every held failure, and dropping the hold pages at every restart. Failing the unit on a failed probe as well pages twice, through `ALERT_URL` and the check. An instance on the Pi, or behind it, goes down with what it watches: `validate.sh` fails a `HEARTBEAT_URL` whose host is under `DOMAIN` or an address on `LAN_SUBNET`, `DMZ_SUBNET` or `DOCKER_SUBNET`, but a name in another zone that resolves into the house it cannot place |
| Every scheduled oneshot sets **`TimeoutStartSec=`** | `Type=oneshot` disables the start timeout by default, so a wedged `docker`, a hung `pg_dump` or an SD card that stopped answering leaves the unit in `activating` forever. It never reaches `failed`, so no `OnFailure=` can fire and `systemctl list-timers` shows the timer as running. That is the most likely real failure of a headless Pi, and it was the one the alerting could not have seen | Removing the timeouts restores a class of failure that alerts about nothing and looks, from every command in the documentation, like work in progress |
| The one public record, `${WG_HOST}`, is **DNS-only, never proxied** | A proxied record resolves, so every check at home passes, while WireGuard peers dial a Cloudflare anycast address that does not listen: UDP does not traverse the proxy at all. The private zone has no address record to proxy; DNS-01 only writes `_acme-challenge` TXT, so certificates are indifferent | Turning the orange cloud on for "DDoS protection" leaves the tunnel unreachable from everywhere but home, and nothing inside the house can see it — `make smoke` compares the record with the WAN address for exactly this reason, and with the address the DDNS updater last set while that runs. The updater creates the record DNS-only but leaves a proxy status as it finds it (the DDNS row), so it does not undo the orange cloud either |
| The DMZ may resolve **only** through AdGuard | The DMZ is the one segment the Pi actually routes, so it is the only place AdGuard can be enforced rather than advertised. `gateway.nft` drops DMZ traffic to 53 and 853 anywhere but AdGuard, above the blanket egress accept, which has no port match and is terminal | Removing the two drops restores a segment where the least-trusted hosts pick their own resolver. Note what it still cannot do: DoH on 443 is out of reach here as everywhere else |
| Every router's `tls` block names the **wildcard explicitly** | Traefik v3.7's `applyModel` copies `entryPoints.websecure.http.tls` onto a router only `if cp.TLS == nil`, and it is a whole-struct default rather than a field-wise merge — so a router setting only `certResolver` inherited no `domains`, and ACME fell through to `ParseDomains(rule)`, ordering one certificate per `Host()`. Each is published to Certificate Transparency, which makes the internal service map publicly searchable. The blocks are filled in rather than deleted: a router with no `tls` at all falls off the TLS mux and serves cleartext on :443 if the entrypoint model is ever renamed or misrendered, which is the failure §7.6(c) was afraid of. `validate.sh` now fails any router that names a certResolver and asks for anything but `${DOMAIN}` with `*.${DOMAIN}`, no domains included: a router naming its own host orders a certificate of its own just the same. It matches option names without regard to case, as Traefik's decoder does (paerser v0.2.2, `parser/nodes_metadata.go:159`), because a label's `tls.certResolver` orders a certificate exactly as `tls.certresolver` does and used to pass unseen | Deleting the `domains` to "let the entrypoint handle it" restores per-hostname certificates silently — the routes keep working, and the leak is in a public log rather than in the gateway. Deleting the whole `tls` block risks the worse failure: no TLS at all |
| Traefik at **v3.7.17**, exact, with **`aliasHeadersStrategy: delete`** on every entry point | v3.7.17 (2026-10-29) is the newest release — the Go module proxy and the repository's tags list no v3.8 or v4 release, only v3.8.0-rc.1, a candidate, and Docker Hub has no `v3.8` tag. The floating `v3.7` already resolves to it on the registry, as `latest` does (index `sha256:68ae5fe5…`, with arm64 among its platforms), but a floating tag never upgrades a cached image: `docker compose up` reuses whatever 3.7 patch was pulled first, so the exact pin is what makes the upgrade happen, and what lets `make check-tags` report the next patch. Run, not read, both tags side by side on 2026-10-17 (§7f): v3.7.15, as v3.7.14 did, starts with this repository's full rendered static and dynamic configuration and reports 38 routers, 38 services and 16 middlewares, all enabled and none with an error, logging no warning of its own but the `encodedCharacters` advice below; the CrowdSec plugin v1.7.1 loads (as a local plugin, because the test host could not reach `plugins.traefik.io`: the module proxy's source, checked against sum.golang.org, with its two dependencies placed from their own checked modules), through the same Yaegi v0.16.1; `lan-only` refused a non-LAN source over HTTP/2; the dashboard's label router was built through the socket-proxy template; Authentik 2026.8.4's outpost sent forward auth's requests to sign in; and the access log carries the same fields. Run again on 2026-10-22 (§7j), v3.7.16 with plugin v1.8.1 beside v3.7.15 with v1.7.1, on the same rendered configuration: both report every router, service and middleware enabled and none with an error (44, 41 and 18, the test's own two routers and one service among them), the plugin loads, and v3.7.16 logs no warning v3.7.15 did not; Authentik 2026.8.5's outpost sent forward auth's requests to sign in from an `admin-only` address on `logs.`, `admin.`, `pve.` and `api.`, over HTTP/1.1 and HTTP/2, with no `Authorization`, an NTLM one and a Negotiate one alike, and a connection reused after the NTLM request was sent to sign in too; the access log carries the same fields; and the ping entry point and SearXNG's router still write no line. Its Docker client is v3.7.14's, moby `client` v0.6.0, which asks for API 1.56 at most where v3.7.13's asked for 1.54 (`client.go:112`), and settled on 1.55 against Docker 29.6.2 through the same four calls (run on v3.7.14). v3.7.12 added `aliasHeadersStrategy`, and it closes a real hole here: ForwardAuth overwrites only the dashed form of each `X-authentik-*` header, while Go treats `X_authentik_username` and `X.authentik.username` as distinct headers that WSGI, PHP and CGI backends all read as `HTTP_X_AUTHENTIK_USERNAME`. With a stand-in auth server asserting `alice`, a client's `X_authentik_username: admin` was delivered to the backend beside the real header at Traefik's default `keep`, and stripped under `delete` — both observed. `delete` rather than `reject`: no registered header name uses any other character, and a stray one should cost that header, not the request. v3.7.13 is the floor, not v3.7.12, for its own fixes below that reach this configuration (CVE-2026-88009, CVE-2026-88008). It also stops forwarding request trailer values (CVE-2026-88004, `proxy/httputil/proxy.go:110-121`), which matters only where a middleware reads the body ahead of the proxy. Here that is the CrowdSec plugin's AppSec read (`io.ReadAll`, `bouncer.go:852-862` at plugin v1.8.1), and it runs only for a source outside `clientTrustedIPs`, `lan-only`'s ranges, so on both chains that carry it `lan-only` refuses the request before any backend. Run on v3.7.12: a trailer `X_authentik_username: admin` reached the backend through `crowdsec` alone, the shape `chain-public` had, and through neither `chain-authenticated` nor `chain-identity`. It would open again were those two lists to drift apart or an entry point to trust `X-Forwarded-For`, and v3.7.13 closes it whatever the chains do. The 3.7 line also fixed, among advisories that reach this configuration: an HTTP/3 QPACK memory exhaustion in quic-go (CVE-2026-40898, 3.7.4), CONNECT poisoning the backend keep-alive pool (CVE-2026-71324, 3.7.9), `respondingTimeouts` never applied to HTTP/3 (CVE-2026-88012, 3.7.12), a rootless request-target routed and logged as `/` while forwarded verbatim (CVE-2026-88009, 3.7.13) — which hid such probes from CrowdSec's path scenarios — and h2c upgrade smuggling (CVE-2026-88008, 3.7.13). Twenty-one more in the range, v3.7.16's own among them, need basic or digest auth, mTLS, NTLM, path-rewriting middlewares or Kubernetes, none of which exist here. v3.7.14 was a bug-fix release whose one fix that reaches this configuration gives an HTTP/2 request over TLS whose `:scheme` is `http`, or a CONNECT, its TLS state (`populateRequestTLS`, `server_entrypoint_tcp.go:864-875`, wired at `:731`, at v3.7.17), which Go's HTTP/2 server attaches only to `:scheme https` (`newWriterAndRequestNoBody`). Before it, Traefik took such a request for plain HTTP: it sent `X-Forwarded-Proto: http` (`forwarded_header.go:150-166`), which `security-headers` overwrites with `https` on every chain but `chain-recovery`, and answered without HSTS (unrolled/secure v1.0.9 `secure.go:368` and `:447-458`). Only the sender chooses that scheme, so only its own request was mislabelled. v3.7.15 is a bug-fix release with three advisories, read in full from its source, its diff from v3.7.14 and each advisory's page: two are the Kubernetes Ingress NGINX provider's (GHSA-p8wx-ph99-xgcr, mTLS dropped for a host another Ingress shares; GHSA-28hp-c82p-8vqj, another namespace's CA secret) and one FastProxy's (GHSA-ww7c-q3mv-xx22, a panic after an HTTP/1 upgrade under `experimental.fastProxy`), and none of the three is configured here, nor anything its Gateway API, CRD and FastProxy fixes touch; its dependency bumps are x/net 0.60.0 and gateway-api 1.6.3, and it is built with Go 1.26.9 where v3.7.14 was 1.26.8. What does reach this configuration is CONNECT: every entry point now answers one 501 before routing, over any HTTP version (`denyConnect`, `server_entrypoint_tcp.go:897-908` at v3.7.17, wired at `:702`), where v3.7.14 routed it. Run side by side, a CONNECT over HTTP/1.1 to `mediahub.`, and over HTTP/2 to `mediahub.`, `traefik.` and an unknown host, got on v3.7.14 404 twice from Authentik behind forward auth, 405 from `api@internal` and 404, each logged, and on v3.7.15 501 all four times, none logged, as its migration notes say, so such a probe no longer reaches CrowdSec. No browser sends one: neither tag's HTTP/2 SETTINGS offers extended CONNECT (`ENABLE_CONNECT_PROTOCOL`), so a WebSocket arrives as an HTTP/1.1 upgrade, which v3.7.15 passed to Authentik's `/ws/client/` (101). HTTP/3 reuses the handler; no HTTP/3 client was run. v3.7.16 answered a CONNECT over HTTP/1.1 and HTTP/2 to `test.`, `logs.` and an unknown host 501 all six times, none logged. v3.7.16 is one fix and a toolchain, read in full from its diff from v3.7.15: ForwardAuth shared one pool of connections to the auth server across clients, so a server that binds an identity to a connection, as NTLM and Negotiate do, could hand one client's authenticated connection to another's request (GHSA-hrpp-p4fc-wwf8, High); now a client whose request carries such an `Authorization` keeps a connection of its own (`forward.go:116-120`, `:140-143`, `:149`). It cannot reach this configuration, since the outpost authenticates every request by its cookie and `authRequestHeaders` passes it only `Cookie` and `User-Agent`. It is built with Go 1.26.10, whose one fix has crypto/x509 refuse chains through eight pinned intermediates (CVE-2026-111943), which reaches only Traefik's outbound TLS: ACME, Cloudflare's DNS API and `plugins.traefik.io`. The Authentik forward-auth middleware also gains `maxResponseBodySize: 65536`; unset, Traefik reads that response without a cap and logged a warning for every router using the middleware — seven file-provider routers, plus Dozzle's label router in production — on every configuration load. The value is sized from the outpost's source at 2026.8.5 (`src/outpost/proxy/application/handlers/`): a redirect and a 200 carry no body, and the largest answer is the ~4 KiB error page. It is not generous on purpose, because Traefik allocates the whole cap, plus one byte, on every forward-auth request (`forward.go:431` at v3.7.17) — at 1 MiB, which an earlier draft used, a page load through `chain-admin` would allocate a mebibyte per asset. Over the cap it answers 401 (`forward.go:260-264`), so the failure is closed. `encodedCharacters` is deliberately left at Traefik's defaults, which allow them since v3.6.7: the start-up warning is advice for backends that are not RFC 3986-compliant, the one path-split route here is the outpost prefix whose backend is Authentik itself, and rejecting encoded characters would change behaviour for every backend at once, none of them tested against it — so that warning stays, once per start. **v3.7.17**, from v3.7.16 on 2026-11-03: its 24 commits read, every citation here re-read and moved, three of them to new lines. Three changes reach this configuration. It is built with Go 1.27.3, and a request carrying more than 500 header values is now refused 431 before routing, unlogged, where v3.7.16 answered one with 9,438; the limit is Go's default, which a new entry-point option, `http.maxHeaderValueCount`, would change (`pkg/config/static/entrypoints.go`, wired at `server_entrypoint_tcp.go:795`), and no browser comes near it. Wrapped response writers keep their flush, hijack and deadline methods (#14082), which an event stream through `chain-admin`'s compression needs; it flushed each event at both tags. And `global.aliasHeadersStrategy` now sets a default for every entry point that names none; each here names `delete`, which `validate.sh` requires, so the default is left unset. The rest needs what this stack does not run: NTLM and Kerberos connection leaks, FastProxy, ingress-nginx, the Gateway API and Kubernetes secret references; its dependency bumps include x/net 0.62.0, quic-go 0.64.1, lego 5.6.0 and go-jose 4.1.6. Docker Hub pushed the tag on 2026-11-03, index `sha256:68ae5fe5…`, which `v3.7` and `latest` name. Run beside v3.7.16 on this tree's rendered configuration (§7u): the same 42 routers, 39 services and 18 middlewares, every one enabled, and the same error and warning lines; forward auth, the aliased headers, CONNECT's 501, the plugin's ban and the access log answered as before | Removing `aliasHeadersStrategy` "because it only silences a warning" restores header spoofing past forward auth; `validate.sh` fails any entry point without `delete` or `reject`. `reject` answers 400 to a client that merely sends an odd header name. Returning to the floating `v3.7` lets an older cached patch run — and with this option present, v3.7.11 refuses the whole static configuration (`field not found, node: aliasHeadersStrategy`, observed), which is loud, and the right way for it to fail; relaxing the pin to 3.7.12 "because that is where the option arrived" is quiet, gives up the two fixes above, and leaves the trailer path closed only by the chains. Three behaviours are new and deliberate upstream: an HTTP/3 upload whose body takes longer than `readTimeout` (60 s) is now cut off, as HTTP/1.1 and HTTP/2 always were; a rootless request-target now gets 400 before routing; and from v3.7.15 a CONNECT gets 501 before routing. Neither of the last two appears in the access log or CrowdSec's input. Setting `encodedCharacters` to `false` for hardening is a behaviour change for every routed application and needs testing against each one first |
| `security-headers` **deletes `X-Prerender-Revalidate`** from every request, on every chain | Next.js skips its middleware for a request whose `X-Prerender-Revalidate` holds the preview key the image was built with, which every copy of a tag shares, and up to Homepage v2.5.0 that skipped Homepage's `Host` check on every path (GHSA-qxcr-4rv3-v23r, the row on Homepage). Homarr and Seerr are Next.js applications too, and no browser sends the header, so Traefik takes it off every request, the advisory's own workaround: an empty value deletes it (`pkg/middlewares/headers/header.go:128-129` at v3.7.17), and every router's chain, file and label alike, carries `security-headers`. The underscore form never gets that far: `aliasHeadersStrategy: delete` drops it at the entry point. Run (§7k), from a LAN address through `chain-internal` to a server echoing what it received: at the branch head the header arrived over HTTP/1.1 and HTTP/2, in either case; with it, none did, while `X-Forwarded-Proto: https` and an ordinary header still arrived | Removing it leaves each Next.js application's middleware to its own release's fixes. A chain without `security-headers` would carry the header to its backend |
| Squid logs to the **package default path**, not `/dev/stdout` | The image's entrypoint tails `access.log` and `cache.log` into its own stdout, and `cache-report.sh` reads `access.log` directly inside the container. In the 26.04 rock that stdout belongs to Pebble, which forwards it to `docker logs` only with `PEBBLE_VERBOSE=1` and prefixes each line with a timestamp and `[squid]` — observed, and enough to shift every field the report's filter reads, which is why it reads the file. Squid there starts as `_daemon_` and never changes identity (`tools.cc:574` at 7.2). Under the 24.04 image Squid started as root and dropped to `proxy` before opening its logs — `setEffectiveUser()` at main.cc:1110 precedes `accessLogInit()` at 1171, at 6.6 and 6.13 alike — so `/dev/stdout`, a root-owned pipe, was a `fatalf()` and a crash loop | Pointing `access_log` at `/dev/stdout` leaves `cache-report.sh` nothing to read, and under the 24.04 image it stopped the proxy starting at all |
| Squid on the **26.04 LTS rock**, `ubuntu/squid:7.2-26.04_edge` | The 24.04 track comes from Canonical's legacy pipeline and is re-pushed by hand: `6.6-24.04_beta` was last built on 2025-11-24 and carried Squid 6.13 (observed, `squid -v`), `_edge` 6.14 from 2026-05-06, while noble-security had moved to 6.14-0ubuntu0.24.04.4. The pin therefore lacked CVE-2026-47729 (SQUID-2026:4), an out-of-bounds read in the FTP gateway that any allowed client reaches with an `ftp://` URL. The 26.04 track is built by oci-factory from a commit-pinned recipe and re-released every few days, which is how resolute-security reaches it; it carried 7.2-2ubuntu2.2, the archive's current version, on 2026-09-25, and is supported until 2031-05. `_edge` is the only risk that track publishes — the cost of choosing it. Every directive in `gateway.conf.tmpl` was checked against `cf.data.pre` at `SQUID_7_2`, `aufs` is in the binary's configure string, and `squid.conf`'s active directives, `debian.conf` and `rock.conf` are identical to the 24.04 image's, so the directory-level `conf.d` mount stays load-bearing. The rock is not the old image with a newer Squid: it is chiselled (no `du`; `sh`, `tail`, `grep` and `awk` remain), its entrypoint is Pebble, it runs as `_daemon_` (584792), and its binary is `squid-gnutls`. Run, not read: `internal_dst` and `CONNECT` to a non-TLS port still answer 403; `pinger_enable off` is new because the unprivileged pinger logged `FATAL: Unable to open any ICMP sockets` at every start, for a netdb that only ranks `cache_peer` candidates, of which there are none; `shutdown_lifetime 3 seconds` is new because Pebble SIGKILLs five seconds after SIGTERM, so at the 30-second default Squid was killed mid-wait and the next start rebuilt the cache index from a "dirty log", while at 3 seconds it logs "Exiting normally" | Pinning by digest freezes the rebuilds that are the reason for choosing it, and `check-tags.sh` cannot parse a digest reference. Removing `PEBBLE_VERBOSE` takes Squid out of `docker logs`, Dozzle and the Vector archive with no error. Reusing a `gw_squid_cache` first written by the 24.04 image fails with `Permission denied` on every swap directory — observed — because it belongs to `proxy` (13) and Docker copies an image's ownership only into an empty volume; Pebble then restarts Squid inside a container Docker reports as running with `RestartCount` 0, so only `make smoke`'s :3128 check sees it. `/var/log/squid` is no longer a volume, so the log lives in the container's writable layer and goes with every recreate. Neither Ubuntu line yet carries CVE-2026-61642 (SQUID-2026:6, request smuggling by a trusted client, fixed upstream in 7.6) |
| Vector's file fingerprinting is left at the **0.60 default** | `checksum` over the first line. `device_and_inode` was set explicitly; against logrotate's rename-and-create it resumes at the stale checkpoint offset whenever the new file gets a recycled inode, dropping everything written until the next restart. Verified against `impl Default for FingerprintConfig` in the pinned source (`src/sources/file.rs:316-331` at 0.60.0, as at 0.59.0 and 0.58.0), and run: 0.59.0 took over 0.58.0's checkpoints and read nothing twice, and on 2026-10-22 0.59.0 and then 0.60.0 each took over the other's, the access log growing across both switches, and archived its 320 lines once each (§7j) | Re-adding `strategy: device_and_inode` for "stability" reintroduces silent, intermittent loss of the access log — the one stream §5 says the archive exists to keep |
| Vector **drops a container's line it has already passed** (`container_once`, a `dedupe` on the container, stream, Docker stamp and text, holding the last 5000 lines' keys) | `docker_logs` follows a container from a whole second before its last line and takes a line stamped as the last one, in the same generation, as new (`log_since` and `new_event`, `src/sources/docker_logs/mod.rs:1026-1031` and `:1067` at v0.60.0); when a container it is following exits, it asks Docker again and again, and that container's last line reached the archive, and the off-box copy, 69 to 140 times (§7j, §7k). Docker stamps each line as it copies it (`time.Now`, `daemon/logger/copier.go:121` at docker-v29.8.2), so two lines a container wrote share all four keys only when it wrote the same text twice within one tick of the host's clock, and then the archive keeps one. Run (§7k): a container that wrote three lines and exited ten seconds later had its last line archived 69 times without it and once with it; one line written once, the same text written twice and 300 lines at once were archived 1, 2 and 300 times either way; and a container quiet while 6000 lines of another's passed got one repeat through, since the cache evicts by count, the 6000 all archived | Removing it restores the repeats at every exit of a followed container. Matching on fewer fields drops real lines: `message` alone, every line a container repeats. A cache bounded by age instead of count would need a bound on how long a container stays quiet before it exits, which nothing gives |
| Proxmox moved to **`chain-admin`** | Authentik runs on the Pi, so a Proxmox outage never blocks logging in — Proxmox is not a recovery tool and does not qualify for §4's exemption. It manages the whole virtualisation estate | Returning it to `chain-internal` leaves the hypervisor reachable from any LAN device with no authentication |
| **The Proxmox host is `pve.home.arpa`**, not a name in `${DOMAIN}` | `pve.${DOMAIN}` is Traefik's route, which every LAN client resolves to `${PI_LAN_IP}`; as the host's own name it would mean the Pi everywhere but on the host. RFC 8375 reserves `home.arpa` for home networks, so nothing here uses it (docs/08-proxmox.md §3) | Naming the host into `${DOMAIN}` gives one name two machines: `ssh pve.${DOMAIN}` reaches the Pi |
| **The Proxmox host resolves through `${PI_LAN_IP}`, then `1.1.1.1`**, with `${DNS_VIP}` first once failover is on | docs/05-router.md §2's single resolver is for DHCP clients, which choose among resolvers freely. Debian's resolver asks in order and moves on only when the first fails, so AdGuard answers while it is up and the hypervisor can still update while it is down. It needs no name in `${DOMAIN}` (docs/08-proxmox.md §5) | Without the fallback, the hypervisor cannot update or download while the Pi is down; with the public resolver first, every lookup bypasses AdGuard |
| **Proxmox's firewall admits its UI and SSH from `${ADMIN_SUBNET}` and `${PI_LAN_IP}` alone**, with `local_network` pinned to `${PROXMOX_HOST}/32` | The Pi cannot see a LAN device's direct connection to `${PROXMOX_HOST}:8006`, so only the host can refuse it. Proxmox adds `local_network` to its `management` set and computes it as the whole LAN, so the alias is what makes the set a restriction. The Pi's address carries Traefik and Uptime Kuma, and with them every request through `pve.${DOMAIN}`; a WireGuard peer is dropped on the Pi before it reaches the host (the peer row; docs/08-proxmox.md §8) | Dropping the alias silently readmits the whole LAN, the TV and the vacuum included, to the login page; dropping `${PI_LAN_IP}` takes the route, and with it the one way in from away, and the monitor |
| **Every guest on `vmbr0` but the DMZ's takes VLAN Tag 1**, never no tag | With no tag and no trunks, pve-common's `bridge_add_interface` takes VLANs 1-4094 off the guest's port, adds 2-4094 and then 1 as PVID, untagged (`src/PVE/Network.pm` L265-301 at defd246f), so the port is a trunk for every VLAN `nic0` brings in, and `bridge-vids 2-4094` brings VLAN 20 among them. With the firewall ticked, its `fwpr` port goes through the same function (L443-457). Run on Ubuntu's 6.8.0-146 kernel under QEMU, with iproute2 6.1: a veth port given exactly those commands reached a host on VLAN 20 beyond the uplink through a sub-interface, its untagged traffic flowing as well; given tag 1's commands instead, the same sub-interface reached nothing and the untagged traffic was unchanged. Proxmox's firewall does not close it, read rather than run: its ebtables chain for the port drops a foreign source MAC and ARP from an unlisted address, then accepts (`generate_tap_layer2filter`, `src/PVE/Firewall.pm` L4918-4958 at 9480dd17), and its iptables rules never see a tagged frame, since it sets `bridge-nf-call-iptables` (L2082-2083) and leaves `bridge-nf-filter-vlan-tagged` at the kernel's 0. qemu-server takes a tag from 1 up (`src/PVE/QemuServer/Network.pm` L87-93 at 80e0590e) | Leaving a LAN guest untagged, as these documents said until 2026-10-07, lets root in it stand on VLAN 20 at layer 2, beside the DMZ's hosts and past the Pi, which never sees what it sends them, and answer ARP for `${DMZ_PI_IP}` there. Nothing on the Pi, in the guest or in `make validate` shows it; `bridge -c vlan show` on the host does (docs/08-proxmox.md §11). Tag 1 on a bridge that is not VLAN-aware is wrong the other way: Proxmox builds `vmbr0v1` on `nic0.1` for it (`tap_plug`, L540-546; `activate_bridge_vlan`, L673-684) and the guest's traffic leaves tagged |
| **The Proxmox host is a desktop with a Ryzen 5 2600, a GTX 1070 Ti and 16 GB**, and docs/08-proxmox.md sizes every guest for it: the media VM 6 GiB, pinned; the personal VM 3 GiB, ballooning down to 2; the apps VM 2 GiB down to 1, or 3 down to 2 with `convert`; Proxmox about 2; the DMZ's VMs about 1 each; `ext4`, not ZFS | Told by the owner on 2026-10-11. The guests' own docs asked 14 GiB for the three LAN VMs (15 with `convert`), and Proxmox's 2 GiB and the DMZ's came on top: more than the host has. A passed-through card pins its VM's memory, so the media VM cannot balloon and is held to what its core and default profiles need, the card doing Jellyfin's transcoding; the others balloon above floors their measured idle leaves room in (the personal VM's nine containers at 0.9 to 1.1 GiB, the apps VM's seven at about 225 MiB). Ballooning starts taking memory back at 80% host use and KSM merges pages under the same pressure, which is what lets the maxima, 13 GiB with Proxmox before the DMZ, run a little past 16. ZFS's cache, a tenth of the memory by the installer's default, is the margin the DMZ lives in. The Ryzen 5 2600 has no integrated graphics, so the host boots on the card it hands over: selfhost-media's `initcall_blacklist=sysfb_init` path is this host's, its screen goes dark at the kernel's start, and the media VM starts at boot only once passthrough is proven. 32 GB, the cheapest change in the whole system, is the alternative the doc states | Restoring the old sizes on this host makes the media VM fail to start or Proxmox swap, its 6 GiB taken whole; a floor below the stated ones lets the balloon push a guest's databases into swap; ZFS on 16 GB takes the DMZ's margin; the media VM set to start at boot before its card is proven turns one hang at the handover into one at every boot |
| AdGuard configured through the **API**, never by seeding `AdGuardHome.yaml`. The Pi's setup wizard stays a browser step; the standby's is automated | AdGuard owns that file and rewrites it, so seeding it means fighting for ownership and pinning a schema version that moves. This row used to call the wizard "a browser step nothing here can automate". At v0.107.80 that is false: the wizard is one unauthenticated `POST /control/install/configure`, which exists only until the first account is made (`internal/home/controlinstall.go` L443-L484, `openapi/openapi.yaml` L1299-L1323). The standby's `adguard-setup.sh` makes that call from the host itself, because the standby publishes :3000 and whoever posts first owns the resolver. Its `setup.sh` loads the firewall before starting the stack, and its `make up`, `make restart`, `make update` and `setup.sh`'s stack step refuse while `table inet standby` is not loaded, so nobody else can post first (docs/07-standby.md §7). The Pi's wizard stays manual by choice: its admin port is published nowhere, the account is the operator's to pick, and the wizard is reached through Traefik on `chain-internal`. The price is recorded rather than hidden. Until the Pi's wizard is done, any `lan-only` source that reaches `https://dns.${DOMAIN}` first can complete it — the Dozzle row's shape, for the length of an install | Writing the YAML directly works until AdGuard migrates the schema, then silently reverts or refuses to start. Automating the Pi's wizard would close its window, and needs the same care the standby takes: nothing may reach the port until the call is made |
| Scripts on the Pi call AdGuard's API at its **`gw_dns` address**, never through Traefik | With `userland-proxy: false` (invariant 6), Docker masquerades a connection from the host to its own published port to the bridge's address: `-o <bridge> -m addrtype --src-type LOCAL -j MASQUERADE`, observed on Docker 29.3.1, where the container logged the bridge's gateway as the source. `https://dns.${DOMAIN}` pinned to `${PI_LAN_IP}` therefore reaches `chain-internal` from an address outside `lan-only`, and Traefik answers 403 before AdGuard sees the password. On the Pi, `adguard-filters.sh` reported that as "rejected the credentials", and `lan-inventory.sh`, built the same way, could only report a failed login. Both now ask `http://<gw_dns address>:3000`, as `smoke.sh` and `failover-setup.sh` already did, so the credentials cross only the local bridge. `ADGUARD_URL` still overrides it for a run from another machine. AdGuard v0.107.80 answers a login four ways, and the scripts name each: 302 before its wizard, 403 for a wrong name or password, 429 once an address has failed five times, for `block_auth_min` (15 minutes by default), and 200. All four were observed against v0.107.79 | Going back to the public name makes every run on the Pi fail as a wrong password; `make validate` fails a script that does. Widening `lan-only` to the bridge's address to make it work hands `chain-internal`, the recovery tools included, to every process on the Pi and every host-network container, wg-easy among them |
| **No browser filter lists** in AdGuard's default set | The five uBlock lists were browser lists: AdGuard Home applies only their network rules and ignores the cosmetic ones, so they cost memory and download time at every refresh for little the DNS lists do not already block. `client-check.sh`'s probe names rely on HaGeZi Multi and the AdGuard DNS filter, not on them | Re-adding them for "more blocking" buys mostly rules AdGuard skips; an AdGuard that took them keeps them until they are deleted in its UI, because the script only adds |
| The blocklist file is the **default set, not an enforced one** — and the standby is a **read-only replica** for everything the Pi mirrors | The script adds what is missing and never removes or re-enables anything, so a list the operator disabled in the UI stays disabled. A list *deleted* there is missing by URL, and comes back the next time the script is run — by hand, or by `setup.sh`'s filters step — so disable rather than delete. The AdGuard DNS filter is present at either of its addresses, AdGuard's own `filter_1` and the list's source address, which the file named until October 2026: a `filter_1` deleted beside a copy held at the source address is not added back. That copy is the one list the script disables, and only while `filter_1` is enabled too (§7.22). An enforcing sync would silently undo a deliberate change on the next run. The standby sync *is* an enforcing sync, deliberately and in one direction. For the settings docs/07-standby.md §5 lists, the Pi's rewrites, rules, allowlists, clients and DNS settings replace the standby's every 15 minutes, and a rewrite or allowlist that exists only on the standby is deleted (adguardhome-sync v0.9.4 `internal/sync/action-general.go:73-105`, `:307-350`). The divergence guard is what keeps that from becoming this row's recurring mystery, for what it compares: rewrites and their switch, custom rules, allowlists, the filtering switch and interval, client names and IDs, blocked-service IDs, access lists and thirteen DNS settings. A change to one of those made on the standby since the last push makes the push refuse and alert, naming the difference, until the change is made on the Pi or discarded with `make standby-sync FORCE=1`. Any other mirrored setting changed there, such as a client's other fields, the blocked-services schedule, the remaining DNS settings, parental control, safe browsing or safe search, is overwritten silently (docs/07-standby.md §5). Blocklists are not mirrored, but the guard records the standby's at each push and refuses while they differ, until `FORCE=1` records the new set. The standby's own `filters.tsv` is additive too, though its script re-adds a list that was removed only in the UI, so a removal there is also a comment in that file | Making it authoritative turns "I turned that list off because it broke a site" into a recurring mystery. Editing a compared setting on the standby works until the Pi's next push, which then refuses every 15 minutes until someone decides. Removing the guard makes the edit vanish silently instead, which is already the fate of every setting it does not compare. Naming the AdGuard DNS filter by its source address again, or `filter_1` by another spelling of its own, loads it a second time beside `filter_1`; `make validate` refuses both |
| The `forward` chain accepts container traffic by **named bridge**, not `br-*` | The wildcard matched any bridge Docker happened to create — another Compose project's default network, a hand-made one, or this project's own `gateway_default`, which existed because `config-render` declared no network — and handed its containers the same forwarded-traffic trust as the gateway's own six, eight since Dozzle's two on 2026-10-17. `host-prep.sh` now pins each bridge name with `com.docker.network.bridge.name` (Docker's generated `br-<hash>` changes on every recreate, so it cannot be named in a rule), `config-render` runs `network_mode: none` so the set is closed, and `validate.sh` fails if the two lists drift, rule by rule: a set that names any bridge names all eight, so a drop such as the router's cannot exempt one, and no accept names an interface by wildcard, by exclusion or by a name nothing here creates. All eight are accepted including the `internal` ones: same-bridge container traffic still traverses this chain with `iifname == oifname`, so omitting `gw-identity` would cut Authentik off from its own database, and `gw-logs` Traefik off from Dozzle. `gw-ddns` meets drops of its own first, which leave it public HTTPS and DNS alone (the DDNS row above), and so does `gw-dozzle`, which leaves it the VMs on 7007 and 2375 (the row on Dozzle's networks). The `oifname` accept also requires `ct status dnat` (the row below), and the check counts it only in that shape | A bridge name is fixed at creation and Docker cannot rename one, so a network made before this refuses to work with the new ruleset — `host-prep.sh` detects that and prints the recreate, rather than leaving a ruleset that looks applied. Going back to `br-*` re-opens the hole silently; the validate check is what makes that visible. `docker0` deliberately stays: it is one named interface rather than a pattern, and an ad-hoc `docker run` for troubleshooting lands there |
| Into the container bridges `forward` admits **only what Docker DNAT'd**: `oifname { <the eight> } ct status dnat accept`, the same on `docker0` and on the DMZ's grants; above them all it **drops what was addressed to loopback**, `ct original ip daddr 127.0.0.0/8 drop`; and **`wg0` is granted by port and out-interface**, AdGuard's and Traefik's published ports and `${LAN_IF}` to public addresses, and dropped otherwise (the peer row) | A host that routes `${DOCKER_SUBNET}` via this Pi, a peer, or a DMZ host, whose default route is the Pi, can address a container directly. Docker stops that itself on the internal networks, the socket proxy's and Postgres's: whatever comes from outside their subnet is dropped in `DOCKER-INTERNAL` (`setupInternalNetworkRules`, `iptabler/network.go` at docker-v29.8.1; the same rule in `DOCKER-ISOLATION-STAGE-1` at v27.5.1), in every version and configuration short of `"iptables": false`. On the other four an unpublished port is dropped by the `DOCKER` chain's default rule since Engine 28.0, unless gateway mode is `nat-unprotected`. A published port, though, is stopped at the container's own address only by a `raw` `PREROUTING` drop, per port since 28.0 and for every packet to that address since 28.2 (`filterDirectAccess`, `iptabler/endpoint.go`), and `allow-direct-routing`, `DOCKER_INSECURE_NO_IPTABLES_RAW=1` and the `nat-unprotected` and `routed` modes all remove it. Docker's per-port accept ignores the host address, so every published port then answers there: the LAPI's 8080, published on `127.0.0.1:808` precisely to keep it off every real interface, among them. The loopback publish has a second way in. Docker DNATs it in `nat` `PREROUTING`, whose `DOCKER` chain takes every packet to a local address (`--dst-type LOCAL`, `iptabler/network.go`), whichever interface it came in on while the userland proxy is off (`setPerPortNAT`, `iptabler/port.go`), so a host that sends `127.0.0.1:808` with this Pi as next hop reaches the LAPI as a DNAT'd flow, which `ct status dnat` passes. Docker's `raw` drop of that (`filterPortMappedOnLoopback`, since 28.0) goes with `DOCKER_INSECURE_NO_IPTABLES_RAW=1`. Nothing the Pi forwards was legitimately addressed to loopback: the host's own connections to the LAPI leave by `output`. Every other published port is DNAT'd from a real address, so `ct status dnat` passes all of them, a peer's and the DMZ's included; container egress, same-bridge traffic and a container's connection to another's published port arrive on a bridge and keep the `iifname` accept. Measured on a testbed, §7.21 | Taking `ct status dnat` off any of them, or giving `wg0` its unbounded accept back, leaves the boundary to Docker's `raw` drop: with `allow-direct-routing` a LAN host reached the LAPI at its container address. Without the loopback drop, or with it below the `iifname` accept, `DOCKER_INSECURE_NO_IPTABLES_RAW=1` hands the LAPI to a LAN host that sends `127.0.0.1:808`, and to a container that forges the packet, which Docker's default `NET_RAW` allows; both reached it on the testbed. Spell the test `ct status dnat` alone: nft 1.0.9 and 1.1.3 compile `!= dnat`, `== dnat`, `eq dnat` and `{ dnat }` as a compare of the whole status word with `0x20` (`--debug=netlink`), not as a bit test, and a DNAT'd flow at `forward` holds other bits besides, so the first matches every DNAT'd flow, as it did when it cut peers off Traefik on the testbed, and the others match none. `make validate` walks `forward` with non-DNAT'd TCP, UDP and ICMP from the LAN, from outside it, from the peers and from the DMZ to every bridge `host-prep.sh` creates, `gw-ddns` among them, and `docker0`; with flows DNAT'd from `127.0.0.0/8` from those and from every bridge; with DNAT'd Traefik, AdGuard and Squid traffic from the LAN, and Traefik's and AdGuard's alone from the peers, every other published port refused them; with the peers' TCP, UDP and ICMP to every private address, the DMZ and another peer; and with their TCP and UDP to the internet. It fails what admits the first two, refuses the DNAT'd grants, admits the peers anywhere private or refuses them the internet, reads `ct status` with an operator or braces as unknown, and refuses a `nat` chain on `prerouting` in the gateway's own ruleset, whose DNAT it would take for Docker's |
| Images pinned to **current releases**, nothing held back | This build has never been deployed, so there is no upgrade path to protect; a year-old identity provider is a worse risk than an untested minor. Every pin is its project's newest stable release as of 2026-09-25, checked against each registry and each upstream's own tags rather than taken from `check-tags.sh` alone, which had reported two stale pins current for a year. Three former holds were reopened and moved, each with its own row: Postgres to 18, Squid to the 26.04 rock, and wg-easy to 15. `HELD` in `check-tags.sh` still names Postgres and Squid, but as *future* holds — a Postgres major once there is data, an interim Ubuntu base for Squid — not as pins behind today. Redis was a fourth hold and is gone, below. The media VM's pins are selfhost-media's, outside this row | Holding a pin now needs a reason written in three places — the stack file, `HELD` and this section — or `make check-tags` reports it, and a reason that stops being true should be removed rather than left to excuse the next release |
| Postgres at **18**, the volume mounted at `/var/lib/postgresql` | Moved while nothing is deployed, the one time a major costs a tag rather than a migration. Authentik documents "PostgreSQL 14 - 18" (`website/docs/install-config/configuration/configuration.mdx:68` at 2026.8.5) and enforces only Django 5.2.17's floor of 14. Upstream develops against `postgres:18` (`scripts/compose.yml`), but its production compose still ships `postgres:16-alpine` (`lifecycle/container/compose.yml:17`), so this is inside the supported range and ahead of the stock install. Measured rather than read: Authentik 2026.8.2 applies all 776 migrations to a fresh 18.6 cluster, and a `pg_dump` 16.15 dump of that schema replays into 18.6 through `restore.sh --drill`, after which Authentik reports no migrations to apply. The image changed its layout at 18. `PGDATA` is `/var/lib/postgresql/18/docker`, and the entrypoint **refuses to start** with anything mounted at `/var/lib/postgresql/data`, empty or not, so the volume goes on the parent; that also lets a later major sit beside this one. `restore.sh` reads the mount as well as the image from the stack, and `validate.sh` fails a pairing of the two that disagrees. New clusters initdb with data checksums on. On an SD card that is the point: a damaged heap page fails `pg_dump` with `invalid page in block`, which fails `gateway-backup.service` and alerts, whereas 16's default dumped the same page with exit 0 | Mounting the volume back at `.../data` stops Postgres starting at all. Reverting only the tag is worse, because it is silent: a pre-18 image with the mount on the parent puts its own `VOLUME /var/lib/postgresql/data` on an anonymous volume and initdbs an empty cluster there, and Authentik migrates it, makes `akadmin` from the bootstrap password, records its setup and applies the blueprints: it looks like a working install with every household account gone, a dump of it passes the drill, and the real cluster sits untouched under `18/docker`. The move is **one-way once there is data**. `pg_dump` 18 emits `SET transaction_timeout = 0;` unconditionally and 16 rejects it (`unrecognized configuration parameter`, reproduced), so no dump taken after the move replays into 16; `backup.sh` records `postgres_major` in the `MANIFEST` and `restore.sh` refuses a dump from a newer major before it stops anything. `\restrict` is not the obstacle — 16.15 emits it too; an earlier version of this row said otherwise. The next major is `make backup`, the bump, then `make restore FROM=…`, which is the path the drill already proves every week. `pg_upgrade --link` becomes possible from 18, but needs an image carrying both majors' binaries and matching checksum settings, and nothing here tests it |
| **Redis removed.** Authentik has not used it since 2025.10 | `AUTHENTIK_REDIS__*` is absent from `authentik/lib/default.yml` and from the configuration reference at 2026.8.x, and upstream's own compose file ships no Redis service. A container whose every option is ignored by the software beside it is §6's failure exactly — indistinguishable from one that works, and costing a healthcheck, a volume, a `depends_on` and memory on the Pi for it. Upstream notes Postgres carries roughly 50% more connections after the change; this deployment runs `postgres:18-alpine` at its defaults and nothing here sizes `max_connections`, which is the thing to watch | Re-adding it "because the docs used to say so" restores a dependency the identity provider cannot see; `gw_authentik_redis` is no longer created by `host-prep.sh` and was never in the backup |
| Authentik at **2026.8.5**, and the media volume at `/data` | A maintenance release, not a security one: its "Fixed in 2026.8.5" list carries no security item, and the newest advisories date from 2026-09-09. It is the newest release on GHCR, where no 2026.11 candidate is tagged and `main` reads `2026.11.0-rc1`, unpublished, with linux/arm64; the docker.io copy run here has GHCR's index digest, `sha256:602227a8…`, which the floating `2026.8` resolves to as well. 2026.8.2 remains the floor, and was a security release — its five advisories now carry CVEs (`GHSA-qgqp-xh8r-v73r` CVE-2026-94606, `GHSA-h6c5-mpvq-j4jc` CVE-2026-94609, `GHSA-m9h4-7j9c-55x9` CVE-2026-94611, `GHSA-cqj8-fxxf-9pg7` CVE-2026-94612, `GHSA-cxwx-9x59-28qm` CVE-2026-94613). NVD showed none of them on release day because GitHub is authentik's CNA and publishes an advisory before its CVE is assigned, which `SECURITY.md` now records. None reaches this deployment as provisioned — three need a SAML Source, the email authenticator or delegated group management — but CVE-2026-94611 (stored credentials readable with view permission alone) names proxy providers, which this deployment uses, so it would apply the moment a view-only account is created. What 2026.8.5 changes, read from `version/2026.8.4..version/2026.8.5`, whose 1,254 files are nearly all generated API clients: no migration and no blueprint Authentik ships, so the upgrade re-applies nothing; the internals `authentik-blueprints.sh` reaches into, the outpost and `authentik/lib/default.yml` byte for byte as they were; certifi, webpki-roots and rustls-webpki refreshed for a distrusted CA, which reaches nothing here, since this Authentik makes no outbound TLS (no source, no mailer, the update check and error reporting off, the outpost's backchannel a local socket); and fixes to endpoint devices, Microsoft Entra provisioning and the web flow stages, none of them used here. What 2026.8.4 changed, read from `version/2026.8.3..version/2026.8.4`, whose 1,395 files are nearly all generated API clients, web and documentation: no migration; `authentik/lib/default.yml`, the twelve `X-authentik-*` headers (`src/outpost/proxy/headers.rs`), the forward-auth handler (`handlers/forward.rs`) and the blueprints Authentik ships unchanged; `X-Forwarded-For` from a trusted peer read by its leftmost address where 2026.8.3 took the rightmost untrusted one (`packages/ak-axum/src/extract/client_ip.rs`), which changes nothing behind this Traefik, since no entry point trusts a caller's `X-Forwarded-For` and each request it sends Authentik carries one address, the caller's (run: through v3.7.15, a request naming `X-Forwarded-For: 198.51.100.7` was logged as the LAN client that sent it, on forward auth and on Authentik's own route); the outpost's OAuth backchannel (code exchange, introspection and JWKS) on HTTP/1.1 and, for the embedded outpost, over its unix socket, JWKS no longer fetched from `authentik_host` — none is fetched here, since every forward-auth provider signs with its client secret, `set_oauth_defaults` clearing its signing key; no HTTP/2 to an upstream, which only proxy mode has, where every provider here is `forward_single`; an empty `AUTHENTIK_LISTEN__*` now switching that listener off, where the three set here are one address each and parse as before; PyJWT 2.15.1, past 2.14's hardening of HMAC keys; and rustls 0.23.46. Run rather than read on 2026-10-17 (§7f), with Postgres 18.6 and `stacks/identity.yaml` as it stands: over a database 2026.8.3 had set up and applied the blueprints to, 2026.8.4 found no migration to apply (777 either way) and was healthy in 43 seconds, listening on `0.0.0.0` alone; from empty volumes the server and the worker were healthy in 2 minutes 38 seconds, RestartCount 0, and the worker applied every blueprint, the three here successful; `authentik-blueprints.sh --force` then applied all three in 46 seconds and found Authentik matching them, `--check` naming only `akadmin`'s missing second factor, as on any first install; and `make smoke`'s outpost check sent all thirty forward-auth hosts to sign in all three ways. On both fresh starts Authentik's own `default/flow-oobe.yaml` deadlocked against its own second application, queued at a first start as every blueprint is, after the first had applied it whole: its instance reads `error` until that file next changes, the initial-setup flow is complete, and nothing here reads the instance. Neither of two fresh starts of 2026.8.3 here showed it, the second applying that file twice eight minutes apart, and nothing in the diff explains it, so it is recorded as a race, not held against the pin. Run again on 2026-10-22 (§7j): over a database 2026.8.4 had set up and converged, 2026.8.5 found no migration to apply, recording only its version, and was healthy in 44 seconds, RestartCount 0, listening on `0.0.0.0` alone; `--force` applied all three in 49 seconds and `--check` named only `akadmin`'s second factor; from empty volumes it was healthy in 128 seconds and the converge took 75; the outpost check sent all thirty hosts to sign in all three ways, through Traefik v3.7.16 as well; and `default/flow-oobe.yaml` raced on that fresh start as on 2026.8.4's. Since 2026-10-16 the server and the worker are given IPv4 listeners, `AUTHENTIK_LISTEN__HTTP` `0.0.0.0:9000`, `__HTTPS` `0.0.0.0:9443` and `__METRICS` `0.0.0.0:9300`, as docker-socket-proxy is given `DISABLE_IPV6`: `default.yml`'s own are `[::]:9000`, `[::]:9443` and `[::]:9300`, which on a kernel booted without IPv6 bind nothing, so the server answered no request and the worker stopped as it started, `Up (unhealthy)` and applying no blueprint (observed at 2026.8.3 on such a kernel, and healthy with these three set; at 2026.8.4 without them the server stopped on `Address family not supported by protocol (os error 97)` and was restarted fifteen times in nine minutes, answering nothing, while the worker sat `Up (unhealthy)`); `gw_edge` and `gw_identity` carry IPv4 alone | `restore.sh` still refuses a dump into an older pin, though this bump leaves the schema as it was: Authentik supports no downgrade, and 2026.8.2's `lifecycle.migrate` over the 2026.8.3 schema logged "Unsupported downgrade detected" and exited 0 (observed), leaving a migration row the code did not know. The next minor must be 2026.11 — `ensure_allowed_version` refuses to skip a minor family. Do **not** set `AUTHENTIK_LISTEN__TRUSTED_PROXY_CIDRS`: the default contains `172.16.0.0/12`, which covers `gw_edge`, and setting the variable *replaces* the default rather than adding to it; set empty, from 2026.8.4, it trusts no proxy, as an empty `AUTHENTIK_LISTEN__HTTP` switches that listener off (read, not run) |
| CrowdSec at **v1.8.2** | Every option this stack sets is unchanged in name, default and mechanism at the tag — the image config, the `_busy_timeout=100000` DSN, `BOUNCER_KEY_*` handling, the acquisition and AppSec keys — read from the source, with the commit log as the primary record because release bodies were only reachable as summaries. v1.8.0 carries two security fixes (`GHSA-g2x2-jgfg-pg7g`, HTTP acquisition body cap; `GHSA-rh69-4vqj-9gj8`, kubernetes-audit webhook), neither on a surface this deployment exposes. Two new behaviours are recorded rather than configured: first start migrates the SQLite schema in place (ent append-only plus `DROP INDEX decision_value` replaced by a composite index; `bouncers` gains `stream_cursor`; the four tables `restore.sh` asserts remain), and delta pulls on `/v1/decisions/stream` are keyed on that per-bouncer cursor rather than `last_pull`, so the first pull after the bump re-sends every active decision — a cache `Set` in the plugin, and a skip for addresses already in the nftables set (whose timeouts are not refreshed: that skip is standing behaviour, below). On 2026-09-05 the installed hub closure differed from v1.7.8's frozen hub branch by one parser, `appsec-logs` 0.5 → 0.6; that is one day's measurement, not a property of the tag, since hub content is not pinned (the next row). **v1.8.2**, from v1.8.1 on 2026-10-30: its 63 commits read and every citation here re-read and moved. The entrypoint, the image's `config.yaml`, `profiles.yaml`, `simulation.yaml` and `console.yaml`, the hub-branch choice, the JSON of every cscli command the scripts read, the alert kinds and every key this stack sets are unchanged. First start migrates again: the decisions index gains `simulated`, so a simulated decision no longer hides a real ban on the same address, and machines gain a `features` column. Three behaviours change beneath this configuration. The file source now hands on whole lines only (`CompleteLines`, `run.go:278`), where v1.8.1 sent a line Traefik was still writing in pieces and could skip the lines after it. AppSec runs an out-of-band runner beside each in-band one (`buildRunners`, `appsec/config.go`), so `routines: 1` loads the rules twice. And the Central API's credentials file is read with `${VAR}` expanded, as the Local API's already was; cscli writes both from letters and digits alone (`idgen.GeneratePassword`), so nothing in them changes. The new settings are left at their defaults, which keep v1.8.1's behaviour or bound what had no bound: a decision stream page of 30000 and no limit on concurrent streams, and a queue of 256 alerts before the postoverflows, past which an alert is dropped and counted instead of stalling the pipeline. Not run: its first start needs `version.crowdsec.net`, `hub-cdn.crowdsec.net` and `hub-data.crowdsec.net`, which the test host's proxy refuses (§7t) | Take `make backup` before `make up` for this bump so a pre-migration snapshot exists for `make drill`. A dump from v1.8.1 restored into v1.7.8 is the schema running ahead of the code |
| `make ban` **refuses a whitelisted address**, and **restarts the host bouncer** when the address is already in its sets | The engine's whitelist filters detections, never a decision added by `cscli` (§5's whitelist row), and the host bouncer has no trusted-IP list: `make ban IP=<a LAN device>` was accepted by the LAPI and served to the bouncer, cutting that device off DNS, SSH and WireGuard for 24 hours (run against v1.8.1). The guard reads `config/rendered/crowdsec/whitelists.yaml`, not a copy of it, and refuses every address while that file names no network, as an empty or truncated render would. It judges an IPv4-mapped address (`::ffff:192.168.0.50`, the form a dual-stack socket reports an IPv4 client in) as the IPv4 address the bouncer bans it as (`nftables.go:184-235` at v0.0.36), and refuses that spelling, which `make unban` and the restart below would not find. And the bouncer never lengthens a kernel ban: `commitAddedDecisions` skips an address already in any of its sets (`nftables.go:184-189` at v0.0.36 and v0.0.38), the LAPI sends the longer decision once and never again (its stream cursor, and `longestDecisionForScopeTypeValue` keeping the shorter expiry out of `deleted`), and a restart's first pull sends every active decision at its longest. Run with the v0.0.38 binary against v1.8.1: a 3 m import then a 30 m `cscli` ban left the element at its 3 m timeout and the set empty after three minutes while `cscli decisions list` showed 26 left; after a restart the element held 29m58s. The Traefik plugin takes the longer one regardless (`cache.Set` in `handleStreamCache`) | Dropping the guard lets one mistyped `make ban` lock a household device or the operator's own phone out of DNS and the VPN. Dropping the restart leaves a `make ban DURATION=24h` over a scenario's 4 h ban enforced in Traefik for 24 h and in the kernel for 4: DNS, WireGuard, SSH and Squid open to it for twenty. The restart lifts every kernel ban for the second it takes, so it runs only when the address is already in a set. A Central API refresh that lengthens an entry meets the same skip, and nothing restarts the bouncer for it |
| CrowdSec's remediation policy is **the image's own `profiles.yaml`**, frozen in `gw_crowdsec_config` at first start | No file here declares how long a ban lasts. The image's `config/profiles.yaml` at v1.8.2 bans an Ip- or Range-scoped alert that carries `remediation: true` for a flat 4 h, with no escalation for repeat offenders (`duration_expr` commented out), and `simulation.yaml` has simulation off. Like `config.yaml` (the SQLite row's `use_wal`) and `console.yaml`, both are copied into `gw_crowdsec_config` only on the first start, and then with `rsync --ignore-existing` (`docker_start.sh:321-332`), so an image bump that changes them never reaches an existing install, and an edit inside the volume, or `cscli simulation enable`, stands with nothing here to see it. Run on v1.8.1: a profile edited to 17 h in the volume survived a restart and gave a posted alert a 16h59m ban, and an image whose staged profile said 8 h left the volume's untouched. `profiles.yaml` and `simulation.yaml` are byte-identical from v1.6.4 to v1.8.2, so no install of this repository has missed a change. Community-blocklist decisions carry the Central API's durations, and `make ban` defaults to 24 h | Bumping CrowdSec without diffing `/staging/etc/crowdsec/profiles.yaml` and `simulation.yaml` in the new image against the volume's copies keeps the old policy silently. Editing the profile in the volume changes every ban with no record here: write it down in this row if it is ever done |
| CrowdSec hub content **floats**; only the image is pinned | cscli follows hub `master` while v1.8.2 is the newest release, and the frozen `v1.8.2` branch after that (`cmd/crowdsec-cli/core/require/branch.go:92-112`). The entrypoint downloads the index again once it is more than 24 h old (`docker_start.sh:56-64`, `:82-89`), and both `cscli hub upgrade` (`:91-99`, `:219`) and the `COLLECTIONS` install (`:224-227`; `pkg/hubops/download.go:63-92`) then move every installed item to it but a tainted one (`download.go:47-50`), which since the `seo-bots-whitelist` row are `crowdsecurity/linux` and `whitelist-good-actors`; data files refresh on a seven-day shelf life. Run with v1.8.1 against two hub commits: from 2026-09-05 to 2026-10-03, 90 of 283 installed items moved — 84 AppSec rules, four new virtual patches, `appsec-virtual-patching` 15.8 → 16.2 and `http-logs` 1.3 → 1.4 — with the image tag and every file here unchanged; while the index was under 24 h old, none did. Deliberate: new virtual patches arrive without a bump, and AppSec here only screens callers `lan-only` refuses anyway. `cscli hub list -o json` is the record of what runs | `NO_HUB_UPGRADE=true` pins nothing: the `COLLECTIONS` install moved the same 90 items (run). A real pin is a mounted `config.yaml.local` with `cscli.hub_branch` set to a hub commit and the internal `__hub_url_template__` pointed at `raw.githubusercontent.com/crowdsecurity/hub/%s/%s` (run: nothing moved), and it then stops new virtual patches until moved by hand. Detection and in-band AppSec blocking can change with no commit here to explain it; read `cscli hub list -o json` before blaming a change |
| CrowdSec console enrolment is a **hand step**, made once with **context sharing off**; nothing passes `ENROLL_KEY` | The v1.8.2 entrypoint runs `cscli console enroll` at every start while `ENROLL_KEY` is set, under `set -e` and with no record that it enrolled before (`docker_start.sh:6`, `:425-438`), and cscli exits non-zero on any refusal or error from the console (`cliconsole/console.go:94-96`), so the LAPI and AppSec never start. Run against a stand-in console: a 403 for the key and a 500 each crash-looped `gw-crowdsec`, which healed only once the console answered 200. `cscli console enroll` also turns on `context` by default (`console.go:246`), whose `target_uri` is each request's path with its query string (hub `contexts/crowdsecurity/http_base.yaml`; Traefik keeps the query in `RequestPath`), so a Jellyfin `api_key` reached the stand-in in an `http-probing` alert's signal (run). Enrolment rides on the Central API credentials in `gw_crowdsec_config` and outlives restarts without the key. On a paid plan it also gives the console write access: PAPI orders add decisions that pass the LAPI allowlist alone, never the parser whitelist, and delete any decision (`papi_cmd.go:38-186`), and a stand-in console's ban of a `${LAN_SUBNET}` address reached the host bouncer's stream (run). The console account is then inside the trust boundary of a root process: give it a second factor, and put the trusted ranges in a LAPI allowlist (`cscli allowlists`) before enrolling | Passing `ENROLL_KEY` again brings back a CrowdSec that a console refusal or outage keeps down at every start, with context on. `make smoke` fails while context sharing is on. Enrolling on a paid plan without the allowlist lets a console user, or a compromised console, drop the LAN, WireGuard or Docker range in the Pi's kernel |
| Dozzle at **v11.4.1**, the image check **off**, the release check **manual**, and its setup wizard **never open**: a read-only `dozzle.yml` holding comments alone in `/data`, and the six settings the wizard writes that a variable can hold **locked by environment** as well | **v11.1 was a security release, and not labelled as one**: `GHSA-v879-vjhp-gmhc` (stored XSS in the log viewer, CVSS 6.1, affected "<= 11.0.1", no CVE) let any process that writes a container log forge the U+E002/U+E003 URL markers around a `javascript:` URL, which the viewer rendered as a live link; the v11.1.0 notes call the fix "URL marking improved in logs". v11.1 also added a setup wizard with a no-login write window: for 15 minutes after a start whose `/data` is empty, anyone who reaches Dozzle may write `/data/dozzle.yml` and `users.yml` through `/api/setup` and ask Dozzle to restart itself. Upstream's guard — a reboot "can't open it" — assumes `/data` is a volume; here it is a tmpfs, so every start is a fresh install. Run against v11.1.1: an anonymous `POST /api/setup/account` returned 201 and created an account, `PATCH /api/setup/config` 204, and the restart 202, stopped only by the proxy's `POST=0`; with `DOZZLE_AUTH_PROVIDER`, `DOZZLE_ENABLE_SHELL`, `DOZZLE_AUTO_UPDATE` and `DOZZLE_ENABLE_ACTIONS` set, each locked by environment, every write and the restart answered 409. **v11.3 adds two steps no variable locks** (read in full from the module proxy's source for both tags, at the commits the images' labels name, and run): `POST /api/setup/agents` dials whatever host and port it is given, retrying, and keeps it in `remoteAgents` (`internal/web/setup_agents.go:216`, `:236`), so the window is a port scanner from inside the gateway's networks and an attached host is sent the notification and Cloud settings, Cloud key included (`hostservice/multi_host.go:443-459` at v11.4.0); and `POST /api/setup/agent-cert` writes and returns an agent certificate with its private key. It adds a fifth setting, `updateContainers`, which only `DOZZLE_UPDATE_CONTAINERS` locks (`cli/config_file.go:63`). Anyone who reaches Dozzle is the administrators past `chain-admin` and Uptime Kuma, its one neighbour on `gw_logs` (the row on Dozzle's networks); until 2026-10-17 it was every `gw_edge` and `gw_socket` container as well. Run against v11.3.0 with the four locks alone: an anonymous request attached a stock agent (201), minted a certificate (200) and wrote `updateContainers` (204); `DOZZLE_DISABLE_SETUP_WIZARD` stopped neither the dial nor the certificate, since it only hides the page (`web/index.go:210` at v11.4.0). So `/data` is never empty: `config/static/dozzle/dozzle.yml` is mounted read-only at `/data/dozzle.yml`, and Dozzle takes a `/data` holding any file but a dotfile for an earlier install's (`FreshDataDir`, `internal/config/file.go:88-101` at v11.4.0), for which no window opens (`web/setup.go:136-151`). Run on this stack's own Compose definition: `/api/setup` reported `windowOpen: false` and `canWrite: false`, and the account, config, agent, certificate and restart routes answered 403; recreated without the mount, it reported the window open. Every write to `dozzle.yml` is a setup route's, so read-only costs nothing. The six locks stay for a start without the file; `DOZZLE_UPDATE_CONTAINERS: "off"` is not the default, `labelled`, and changes nothing while actions are off; any value but `off`, `labelled` or `all` stops Dozzle at start (`cli/config_file.go:158-160`). Every other `DOZZLE_*` key set here keeps its name, default and accepted values (`internal/cli/args.go`); `off` still unregisters every image-check route; `main.go` still `log.Fatal`s on a release-check mode other than `automatic` or `manual`; `/dozzle healthcheck` passes; `ServiceList` keeps its swarm-manager guard. v11.3's new routes do nothing here: the log histogram reads a tail, `/usage` counts nothing with analytics off, Cloud patterns answer 204 without Cloud, and bulk update (actions) and MCP (`DOZZLE_ENABLE_MCP` and a login) answer 404. Nothing it fetches is turned on: analytics (`main.go:84-86`), the Cloud client without a key, the update and clean-up schedulers without actions; against a DNS logger for two minutes it resolved no outside name. Two calls the proxy denies need nothing done: `GET /images/{id}/json` behind `GET /api/setup`, discarded without a log since v11.1, and from v11.3 `GET /system/df` for volume sizes, at most every 20 minutes while a page is open, logged at Debug (`container/size_monitor.go:202` at v11.4.0). v11.3.0 also stopped resolving Dozzle Cloud's host for a `/api/cloud/callback` carrying any token, which v11.1.1 did, by checking first for a state it issued (`web/cloud.go:61-65`). **v11.3.2**, from v11.3.0 on 2026-10-17: v11.3.1's and v11.3.2's 72 commits read, at the commit the image's label names (`9c7cb50c`), every citation here re-read and moved; their bodies are v11.3.0's. Three touch this configuration. `config.Update` now writes `dozzle.yml` in place when a rename over a single-file bind mount fails with `EBUSY` (`44dc87b2`); the mount here is read-only, so the write still fails, and only the setup routes write. The auto-update schedule stays writable after the window closes, with no login, while actions are on (`setupCanWriteUpdates`, `df646ae7`); they are off, so the window rules it as before. A webhook's URL and headers may name `${VAR}`s of Dozzle's own environment, but none under `DOZZLE_`, `DOCKER_` or a cloud's prefix (`notification/dispatcher/env.go`), and what is left here is `TZ`, and the `PATH`, `HOSTNAME` and `HOME` the image and Docker set. The rest is the log view (merged streams, log requests as POST, SQL analytics), inspect from the log menu, which shows environment variables by name and their values only to the shell role, a prune from the disk popover, and restarts in a merged view, both behind actions, and dependencies. Run on this stack's own Compose definition at v11.3.2 (§7g): `/api/setup` reported `windowOpen`, `canWrite` and `canWriteUpdates` false; the account, config (actions, the update schedule, its time and `updateContainers`), agent add and removal, certificate, restart and auth routes answered 403; recreated without the mount, the window opened and a certificate was minted, 200. **v11.3.4**, from v11.3.2 on 2026-10-22: v11.3.3's and v11.3.4's 36 commits read and every citation here re-read and moved. Three touch this configuration. A request with an empty host segment, such as `GET /api/hosts//logs/stream`, made v11.3.2 exit (`log.Fatal` in `hostKey`; `web/routes.go:501-505` at v11.4.0), so anyone who reaches Dozzle could crash-loop it; v11.3.4 answers 404 (run at both, §7j: v11.3.2 exited on "Host parameter not found" and its restart policy brought it back, v11.3.4 answered 404 and kept running). A clean-up schedule, `autoPrune` and `autoPruneTime`, pruning unused images, stopped containers and build cache on every host, is written through `PATCH /api/setup/config` under the update schedule's rule and was the one setting the wizard writes that no variable locked (`web/setup.go:74-81` at v11.3.4); its scheduler starts only in server mode with actions on (`web/autoprune.go:76-80`), so the shut window and actions off held it. And the agent logs each call that changes a container as an `agent audit` line, still refusing none (the row on Dozzle's agent). Run on this stack's own Compose definition at v11.3.4 (§7j): `/api/setup` reported the window shut and the clean-up schedule off; the config (actions, the shell, the update schedule, `updateContainers` and the clean-up schedule), agent add and removal, certificate, restart, account and auth routes answered 403 and changed nothing; and `agent-test` reached an agent with the pair. **v11.3.5**, from v11.3.4 on 2026-10-27: its 27 commits read at the release commit, `4be731de`, and every citation here re-read and moved. Two touch this configuration. `DOZZLE_AUTO_CLEANUP` and `DOZZLE_AUTO_CLEANUP_TIME` now hold the clean-up schedule as the update schedule's variables hold theirs (`cli/args.go:45-46`, `cli/config_file.go:65`): set, the wizard answers 409 for it (`web/setup.go:459-466`), and a mode but `off`, `daily` or `weekly` stops Dozzle at start (`cli/config_file.go:142-144`). So it is set, to `off`, a sixth lock. And the agent answers a new `ListReclaimable` call by reading Docker's `/system/df`, which both proxies refuse; the hub asks it only through `/api/hosts/{host}/reclaimable`, registered with actions alone (`web/routes.go:324-329`). The update and clean-up feeds it adds to the event stream carry nothing while actions are off. Run on this stack's definition beside the media VM's agent on its own (§7q): `/api/setup` reported the window shut and the clean-up schedule locked; every setup route answered 403, the reclaimable route 404, and `agent-test` connected; recreated without the file, the clean-up schedule answered 409 with the variable and 204 without it, and `hourly` stopped Dozzle at start. **v11.4.0**, from v11.3.5 on 2026-10-30: its 20 commits read at the release commit, `2650ee0d`, which the image's label names, and every citation here re-read and moved. None reaches this configuration. A new update role gates replacing a container's image, on top of actions (`permitUpdate`, `web/actions.go`), and the route is registered with actions alone (`web/routes.go:324-325`); the `none` provider holds every role, so the role would add nothing here, and the page offers updates only while actions are on (`enableUpdates`, `web/index.go`). Image checks now name the current and the newest version, three fields more in the agent's `CheckImageUpdate` answer, and a newer image can raise an `update_available` alert; both need the image check, and the notification manager starts its own check only in `automatic` mode (`main.go`). A container label, `dev.dozzle.update=check`, checks without updating. Run on this stack's definition beside the media VM's agent (§7t): `/api/setup` reported the window shut and `canWriteUpdates` false; every setup route answered 403, the reclaimable, update and restart routes and `/api/update/self/check` 404, the page carried `"enableUpdates":false`, and `agent-test` connected on the pair; recreated without the file, the clean-up schedule answered 409 with the variable and 204 without it, and `hourly` stopped Dozzle at start. **v11.4.1**, from v11.4.0 on 2026-11-06: its 27 commits read at the release commit, `76517fa1`, which the image's label names, and every citation here re-read and moved. The agent answers three new reads (`agent/server.go`): a container's healthcheck runs, which Dozzle Cloud's tools alone ask for (`cloud/tools_containers.go`), and a network and a volume, which the inspect drawer asks for through two new routes (`web/routes.go:302-303`). Both proxies refuse Docker's `/networks` and `/volumes`, so those two answer an error here; the container's own inspection, which both serve, is as before. A label, `dev.dozzle.keep=true`, keeps a container out of the clean-up, which is off. Run on this stack's definition beside the media VM's agent (§7w): as at v11.4.0, the window shut, every setup route 403 and the reclaimable, update and restart routes and `/api/update/self/check` 404, and `agent-test` connected on the pair; the network and volume routes passed on Docker's 403 from each proxy, and the agent kept running | Removing the mount, or making it writable, opens the window at every restart, and no lock covers agents or the certificate — `make validate` fails both, and `make smoke` asks the running Dozzle. Anything but comments in the file is applied: Dozzle merges its settings into every key the environment leaves unlocked, and dials every agent it lists. Deleting a lock "because it only restates the default" leaves that key to the wizard should the file go — the lock is the point, and `validate.sh` asserts all six. Allowing images, services or `/system/df` in `dozzle.cfg`, Dozzle's own proxy's policy since 2026-10-17, remains the wrong repair, as `IMAGES=1`, `SERVICES=1` or `SYSTEM=1` on the shared proxy was before. A named volume at `/data` would close the window after the first start but not during it, and would add a volume `host-prep.sh` must create and the backup must carry, for a log viewer's preferences. Dozzle Cloud linking stays open to anyone past `chain-admin`, which the `none` provider allows, unchanged since v11.0.1, though Dozzle's own bridge reaches no internet to link through |
| Uptime Kuma at **2.5.9**, the **`-slim-rootless`** image | The slim build leaves out Chromium and the embedded MariaDB, neither of which anything here uses: 849 MB against 2.49 GB for `2.5.5-rootless` (measured at 2.5.5; 2.5.6's slim image is 849 MB too, and 2.5.7's, on a rebuilt base, 858 MB), and no browser in a container that fetches addresses every minute. Rootless runs as uid 1000, so the root filesystem is read-only with every capability dropped; `/app/data` belongs to that user in the image, and Docker copies the ownership into the empty volume on its first mount (observed). `UPTIME_KUMA_DB_TYPE=sqlite` skips the first-start page that asks for a database. The update check is off by the monitors step, like Dozzle's release check. Kuma still fetches IANA's RDAP bootstrap list weekly, which no setting stops (2.5.9 `server/model/domain_expiry.js`). **2.5.6**, from 2.5.5 on 2026-10-10: its one fix reads the average-response badge from Kuma's uptime calculator instead of SQL (`server/routers/api-router.js`, the only server file that changed), and the dependency updates its release lists as security fixes move Express to 4.22.3, engine.io to 6.6.10 and body-parser to 1.20.8, while socket.io and its client stay 4.8.3 and redbean-node 0.3.3. No migration, setting or socket.io event changed. **2.5.7**, from 2.5.6 on 2026-10-24: its one fix lets a TCP Port monitor with SSL or STARTTLS retry a TLS failure, in the only server file that changed (`server/monitor-types/tcp.js`), which this stack's two `port` monitors, a host and a port alone, never reach; the image is rebuilt on a fresh base with Node 22.23.4, the October security release that rejects the compromised eMudhra keys. No migration (56 at both), setting or socket.io event changed. The rebuilt base carries the narrower `sudoers` rule at last: `node` may run `service nscd start` and `service nscd stop` as root and nothing else, where 2.5.6's base let it run `/usr/sbin/service` for any service; `no-new-privileges` ignores `sudo`'s setuid bit here all the same, so Kuma logs that it failed to start nscd (observed at both). Run with this stack's flags on a fresh volume: healthy as uid 1000, the volume taken over by that user, and §7 item 26's walk passed, at 2.5.7 over 2.5.6's data and from empty (§7l). **2.5.8**, from 2.5.7 on 2026-10-27: it takes 2.5.7's TLS retry out of the TCP Port monitor again (#8028), so `server/monitor-types/tcp.js` is 2.5.6's and `expectedTlsAlert` is neither sent with a monitor nor saved (`server/model/monitor.js`, `server/server.js`); it passes the Apprise URL after `--`, so a URL beginning with `-` is not read as an option; it tests a Docker host's answer more strictly (`server/docker.js`); it puts the login page's show-password toggle back as it was; and its dependencies move socket.io to 4.8.4, engine.io to 6.6.11, follow-redirects to 1.16.1 and DOMPurify to 3.4.16, and drop base64id. Nothing here uses Apprise, a Docker host or TLS on a port monitor. No migration (56 at both), setting or socket.io event the script uses changed; Node stays 22.23.4, and the image is 860 MB. Run with this stack's flags, §7 item 26's walk passed again, over 2.5.7's data and from empty (§7q). **2.5.9**, from 2.5.8 on 2026-11-03: its 7 commits read. A push monitor's retries now restart from its newest stored heartbeat by id rather than by time (#8081), which the jobs' push monitors use; a monitor with a timeout of 0 falls back to 80 % of its interval in seconds rather than milliseconds (#8082), where every monitor here sets 30; recurring maintenance shows in its own time zone; the status page drops a duplicated refresh timer; and the cache behind the status page's API is Kuma's own, on `http-cache-semantics`, keyed by host and the forwarded host and scheme, in place of `apicache`. No migration (56 at both), setting or socket.io event the script uses changed; Node stays 22.23.4, and the image is 861 MB. Run with this stack's flags, §7 item 26's walk passed again, over 2.5.8's data and from empty (§7u) | The full image adds 1.6 GB and a browser. A root image puts root in the one container that probes every address it is given |
| Homepage at **v2.7.0**, the admin dashboard at `admin.${DOMAIN}` on `chain-admin`: **a link and a status per tool, Dozzle's in its container tile, Uptime Kuma's tally, a Security group summarising CrowdSec, an Updates group naming the pins with a release three days old, every container's state, and the Pi's own figures, with no credential**, as nobody on a read-only root, its `Host` check admitting `admin.${DOMAIN}` and `homepage:3000` alone | Asked for by the owner on 2026-10-08, "Use homepage to provide an admin dashboard for the raspberry pi (gateway)". v2.7.0 (2026-10-23) is `latest`, `v2` and `v2.7` on Docker Hub and GHCR (index `sha256:19c5c091…`), with linux/arm64 and amd64, and nothing newer is tagged but development builds. Every widget that shows a tool's own figures needs that tool's administrator: AdGuard's signs in with its admin password, CrowdSec's machine credentials can add and delete decisions, wg-easy's password administers every peer, Authentik's wants an API token, and Traefik's API answers only through `dashboard`, on `chain-recovery`, which refuses a container's address. Holding them would put the keys to every tool behind one forward-auth route, in a configuration Homepage hands to the browser, its settings in the page and its tiles from its API; on `docker-socket-proxy` it would be a fourth reader of every container's environment. So a tile is a link and a status Homepage measures itself, asking what Kuma's monitor of that route asks, or for Kuma, which cannot watch itself, Kuma's backend; the resources widget needs no credential, and inside the container `/proc`, `/` and `/sys/class/thermal` are the host's. As nobody, since the image runs as root unless given `PUID`, and then starts as root to `chown` its directories and drop with `su-exec`; a tmpfs for Next's image cache, without which the first image request ends the process; `HOSTNAME=0.0.0.0`, since the image's default, `::`, takes both families and `gw_edge` carries IPv4 alone; `LOG_TARGETS=stdout`, since the default also writes `logs/` into the read-only configuration. A `Host` it does not name gets 400 on the page and every API route, which is what stops a name rebound to the Pi reaching it from a browser at home; up to v2.5.0 that check lived in middleware alone, which Next.js skips for a request carrying the preview key every copy of the image ships, in `x-prerender-revalidate`, so such a request passed it on every path (GHSA-qxcr-4rv3-v23r), and v2.6.0 checks again in each page and API handler (run at both, §7j: under a foreign `Host` such a request read the page, an API route and a public file at v2.5.0, and got 404 and 400 at v2.6.0, the public files, the banner and the CrowdSec summary among them, still answering it, and the same at v2.7.0, §7l); its MCP endpoint answers 404, off by default; its update check is off, since on, page loads ask `api.github.com`, cached for five minutes (`pages/api/releases.js`). No tile, bookmark or widget names an icon: Homepage turns an icon's name, `mdi-`, `si-`, `sh-` or a dashboard-icons file, into a `cdn.jsdelivr.net` address the browser fetches (the resolved-icon bases in `.next/static/chunks/pages/index-*.js` at v2.7.0), and no browser here reaches jsDelivr; `validate.sh` fails an `icon` key anywhere in its configuration. From v2.6.0 the page is rendered per request (`getServerSideProps`) from the configuration a start reads into memory (`utils/config/dashboard.js`), so a start's first view is the configured one and nothing is written, and the health check asks `/api/healthcheck` alone: run on 2026-10-22 (§7j), after `docker compose up`, a `docker restart` and a SIGKILL Docker's restart policy answered, the first request read "Gateway", and no warning was logged, and again at v2.7.0 on 2026-10-24 (§7l). Up to v2.5.0 the page the image shipped was built with no settings, and a browser's first visit only recorded the configuration's hash, so a start's first view drew the defaults (run at v2.5.0 with the health check alone: they stayed): the health check rebuilt it once per start through `/api/revalidate`, ahead of its first healthy result, marking it done in `/tmp`, and the rebuild, which could not be written back, logged one warning (`EROFS` at v2.4.0; at v2.5.0, built on Next.js 16.3.8, `ENOENT` on `mkdir` of `.next/server/route-cache`). Until 2026-10-16 Compose's `post_start` rebuilt it, which no start by Docker's restart policy runs, nor a reboot's: those drew the defaults until a browser that had visited before came back. The rebuild, `/api/revalidate`, was run under that `post_start` (the title "Homepage" without it, "Gateway" with); the health check that now asks it was run in the container on 2026-10-17: after `docker compose up`, a plain `docker restart`, and a SIGKILL of its server that Docker's restart policy answered, the page carried the title Gateway and the four groups' layouts within 16 seconds, with one EROFS warning per start and none from the checks between (§7e). v2.5.0 did the same on 2026-10-17, within 18 seconds of `docker compose up`, 10 of a `docker restart` and 11 of a SIGKILL Docker's restart policy answered, with a new marker and one warning at each start (§7f). What v2.7.0 changes, read from `v2.6.0..v2.7.0`: `src/middleware.js` becomes `src/proxy.js`, Next.js's new name for it, which runs the same `Host` check in Node.js rather than the Edge sandbox (`.next/server/functions-config-manifest.json` registers `/_middleware` with `runtime: nodejs`); Next.js 16.3.8 to 16.4.1, whose three advisories need the App Router or image optimisation, neither used here; the image on Node 24.22.1, the October security release, and Alpine 3.24.3; js-yaml 5.5.0 and follow-redirects 1.16.1, neither reached by anything here; the NetBird widget; and the preview key also in `.next/server/preview-props.json`. Every file the dashboard rests on is byte-identical to v2.6.0's, the entrypoint and `next.config.js` among them. Run with the stack's flags it answered as v2.6.0 did throughout, and held about 50 MiB more at rest: 161 and 188 MiB against 113 and 126 at v2.6.0, sixty seconds after five page loads, on amd64 (§7l). What v2.6.0 changes, read from `v2.5.0..v2.6.0`: the advisory's fix, which moves the `Host` check into `utils/auth.js` and wraps the page and every API route in it; the page rendered per request from a cache in memory, which `/api/revalidate` now only empties; `$` sequences kept in `HOMEPAGE_VAR_*` and `HOMEPAGE_FILE_*` values, which `make validate` refuses here; and the Gitea widget's key sent as a header; its lockfile, Dockerfile, entrypoint and `next.config.js` are unchanged. What v2.5.0 changed, read from `v2.4.0..v2.5.0`: Next.js 16.3.3 to 16.3.8 and React 19.3.0; `customapi`'s rendering moved into `src/widgets/customapi/utils.js`, its functions and markup as they were; opt-in `cardStyle`, `blockStyle` and `font` settings, none set here; new widgets, among them a `customapi` information widget whose route, `/api/widgets/customapi`, takes its address from `widgets.yaml` alone and answered 400 here, where none is configured; and a relative date a day or more old now counts calendar days. The API routes this dashboard asks gained that wrapper at v2.6.0 and nothing else, and what they rest on is byte-identical to v2.5.0's: `utils/docker/status.js` and `stats.js`, the `uptimekuma` and `customapi` widgets, `service-helpers.js`, `api-response.js` and `next.config.js`. Run from the Compose model on `gw_edge`, with `post_start` and the health check of before 2026-10-16: healthy, 137 MiB at rest, nine tiles from `/api/services`, the host's CPU, memory, disk and uptime from the resources widget, and the directory at 0700 unhealthy with `EACCES`. Its Servers group holds one tile per VM since 2026-10-09, each the service that VM runs under no profile, Jellyfin, SearXNG and Actual Budget, so its status means the VM is up rather than that an option is off; the `apps.${DOMAIN}` tile went with that route. Actual Budget's link answers the group `personal` alone, which an administrator is not in unless added by hand, so from this dashboard it opens Authentik's refusal while its status is measured all the same (the row on `personal`) | A tool's widget or a Proxmox token puts a credential where every administrator's browser reads it, and `make validate` fails each; `HOMEPAGE_ALLOWED_HOSTS=*`, which upstream's own error suggests, lets any site rebind a name to the Pi and read the dashboard from a browser on the LAN; a pin back at v2.5.0 or older reopens GHSA-qxcr-4rv3-v23r and needs the health check's rebuild again, without which every start drew the defaults; a status asking another address than the route's monitor is green while the tool is down |
| The admin dashboard's container list reads Docker through **`dashboard-socket-proxy`**: docker-socket-proxy's image running **this repository's whole HAProxy configuration** (`config/static/socket-proxy/dashboard.cfg`), which allows `GET /containers/json` and `GET /containers/{id}/stats` with `stream` false or 0, and **refuses everything else**; **no network**, answering on a Unix socket in `gw_dashboard_socket`, which Homepage alone mounts beside it, read-only | Asked for by the owner on 2026-10-08, "Add the uptime Kuma widget and container list". `docker-socket-proxy` serves `GET /containers/{id}/json`, and its `Config.Env` is every container's environment, secrets included, so Homepage on `gw_socket` would be a fourth reader of every secret here. Homepage v2.7.0 needs less, as v2.4.0 to v2.6.0 did: `utils/docker/status.js` takes each state from the list endpoint, health from its `health` filter, and `utils/docker/stats.js` asks `stats` with `stream: false`; neither inspects. Matched on the raw path, so an escaped one matches nothing; streamed stats are refused, since they hold a connection open. A Unix socket on a volume rather than a network: no bridge, so no firewall rule and no other container can reach it, where `gw_edge` would have handed the list to every container there. Mode 0666 because Homepage is nobody and handing the socket to nobody would need `CHOWN`, which the container does not keep; root with every capability dropped, since Docker's socket is root's (`uid 0` says so, silencing HAProxy's warning). Run against Docker: the list, a versioned list with a health filter, and stats by id and by name with `stream=false` and `stream=0` answered 200; streamed stats, inspect, logs, top, archive, export, an escaped path, a dot-dot path, HEAD, create, stop, delete, images, info, version, `_ping`, events, networks, volumes, `system/df` and exec answered 403, and the list carries no `Env`. From the Compose model, Homepage showed each existing container's state and stats through it. Run again with v2.5.0 on 2026-10-17, from Homepage's own network namespace: the list and one-shot stats 200; inspect, logs, streamed stats, archive, create, images and info 403 (§7f); and with v2.6.0 on 2026-10-22 and v2.7.0 on 2026-10-24, from inside Homepage itself, the same answers (§7j, §7l). The DDNS updater's tile comes from its own labels, since its container exists only with its profile; every other one is declared, and `make validate` holds the policy line for line and the list to the stacks. The policy is read as HAProxy reads it, split at `\n` alone, and a byte beyond printable ASCII, a tab and a newline fails it: a `#` and a `\r` before `http-request deny` made the one refusal a comment to HAProxy, which then served every path, while a check splitting lines as Python does passed (observed). Its entrypoint renders the policy into `/tmp/haproxy.cfg` at each start, so `make reload` recreates it for a changed file, which it once did not (`STATIC_READS`, the `make reload` row), and `make smoke` compares that render with this checkout's file, since a policy changed since the last start passes every probe while it sits unread | Homepage on `docker-socket-proxy`, or this proxy on upstream's template, serves every container's environment to the dashboard, and `make smoke` names it; the socket on `gw_edge` hands the list to every container there; a declared tile for a profiled service reads "not found" whenever its profile is off |
| Homepage shows **the household's banner**, `config/static/homepage/purplecoral-header.jpg`, **mounted as one file, read-only**, in `/app/public/images`, which Homepage serves at `/images/`, and drawn by `custom.css` as a full line of `#information-widgets`' row, above the Pi's figures; **the stylesheet names no other address** | Asked for by the owner on 2026-10-11, "Add the provided image as a header for the dashboards/hubs". The file is the owner's banner, 2064 by 512, with its metadata dropped losslessly, every pixel identical: an EXIF block carrying a unique image ID, and 13.8 KB of APP11, likely a content-credentials manifest, neither of which a dashboard needs; 55,311 bytes. Homepage has no header setting of its own, and serves what it is given, so the browser asks `admin.${DOMAIN}` alone: a CDN would learn every administrator's visits and leave the page bare without the internet, and a data URI would put 74 KB into a stylesheet every page loads. One file, not the directory, since `/app/public/images` holds the image's own files, which a directory mount would hide. The `::before` box takes the row's margins, so its edges meet the widgets' and the tiles'; the brand fills x 483 to 1586 and y 143 to 368 of the image and the edges are glow, so `background-size: cover` keeps it whole from 3 to 1 on a phone to 7.2 to 1 at 1720 px, Homepage's widest column without `fullWidth`: measured on v2.4.0 from 320 to 3840 px wide, with screenshots at 390, 1280 and 1920 (§7c), and looked at again on v2.5.0 at those three widths: the box 350 by 117 px, 1208 by 240 and 1720 by 240, the image served byte for byte, nothing asked of another host and no sideways scroll (§7f), and on v2.6.0 the same to the pixel (§7j). In `STATIC_READS`, so `make reload` recreates Homepage for a changed image | A directory mounted at `/app/public/images` hides the image's own files; a stylesheet naming another host makes every administrator's browser ask it at each visit; `make validate` fails both, and an image mounted writable, from outside `config/static/homepage`, under another name, or not mounted at all. Homepage's markup moving in a release draws the box elsewhere or nowhere, which only a look at the page after a bump shows |
| The admin dashboard's **Security group** reads **a summary of CrowdSec that the host writes**, never CrowdSec: `gateway-crowdsec-summary.timer` runs `scripts/crowdsec-summary.sh` every two minutes, which asks `cscli` inside `gw-crowdsec` for the last 24 hours' alerts and the active decisions' counts by origin and writes `crowdsec.json` into `gw_dashboard_security`; Homepage mounts that volume read-only at `/app/public/security` and its four `customapi` widgets read it at `http://homepage:3000/security/crowdsec.json`, holding nothing | Asked for by the owner on 2026-10-13, "Add a security section to the admin dashboard (homepage) and add crowdsec info to it". Homepage's own CrowdSec widget signs in to the LAPI as a machine, and a machine can add and delete decisions: the key the row above keeps off this dashboard. The owner first listed CrowdSec Web UI's own features, its attack map, drilldowns and shared filters among them, then asked again for the section and CrowdSec's information alone. The Web UI was weighed and left: it needs a machine of its own, it sends `frame-ancestors 'none'`, so it cannot sit inside the dashboard, and it has no token Homepage could read it with (read at 2026.10.3). `cscli` runs on the credentials CrowdSec already holds, and what leaves it is counts, scenarios, sources with their country and network, and times, none of them a key; for `customapi`, Homepage hands the browser the mappings and the refresh alone, never the address (run at v2.4.0 and v2.5.0, and its tiles again at v2.6.0 and v2.7.0). Detections are the alerts CrowdSec raised itself, from its scenarios or AppSec's rules (kind `waf`), never one of kind `cscli`, `console`, `capi`, `papi` or `lists`; simulated ones are counted apart, as no bouncer acts on them (`cscli alerts list -o json` at v1.8.2 includes them, flagged). The decisions come from `cscli metrics show decisions`, the LAPI's own counts by origin, which spares listing the community blocklist's tens of thousands every two minutes. A volume, not a file, since each summary replaces the last by a rename, which a mount of the file alone never sees; and seeded by `host-prep.sh` before the stack starts, since Homepage serves only the files its public directory held at its start and answers 404 for one written later, until it restarts (run at v2.4.0 and v2.5.0). No `OnFailure=` and no push monitor: it is a view, a run that cannot read CrowdSec leaves the last summary and exits 1, the *Updated* row shows its age, and CrowdSec's own outage is the smoke test's and the heartbeat's to raise. Since 2026-10-16 a scenario in simulation is marked *(sim.)*, and the Latest tile names each alert by its scenario alone, cut with that mark to 23 characters: beside its age, four tiles to a row at 1280 px, a row has some 160 px, and scenario and source together wrapped onto two lines, the age with them (measured with Homepage's own row markup, stylesheet and font against the hub's 786 scenarios, and on 2026-10-17 in Homepage v2.4.0 itself at 1280 px: five alerts with long hub names, each row on one line, where the summary of before wrapped every one onto two or three, §7e; and in v2.5.0 at 390, 1280 and 1920 px, every row of the four tiles one line, 24 px, §7f, as in v2.6.0, §7j, and v2.7.0, §7l); the Sources tile names the sources | Homepage's CrowdSec widget puts a key that can lift every ban in the dashboard's configuration, and `make validate` fails it; a `customapi` widget asking anything but Homepage's own summary, or carrying a header, a method or a credential, fails too, as does a mapping with a `target`, which Homepage makes each row a link to that address with the row's fields in it, and a status (`siteMonitor`, `ping`) on a tile that links nowhere; mounting the file alone shows the first summary for ever; a summary written after Homepage's start answers 404, which `make smoke` names; listing every decision with `-a` costs the Pi the whole community blocklist every two minutes |
| The admin dashboard's **Updates group** names **the pins with a newer release at least three days old**, as **each repository's own `check-tags.sh`** reports them: `gateway-updates-summary.timer` runs `scripts/updates-summary.sh` every six hours, which runs `scripts/check-tags.sh --json --min-age 3` in this checkout and in the VMs' checkouts beside it, **each as the user who owns that checkout**, and writes `updates.json` into `gw_dashboard_updates`; Homepage mounts that volume read-only at `/app/public/updates` and its five `customapi` widgets read it at `http://homepage:3000/updates/updates.json`, holding nothing | Asked for by the owner on 2026-10-23, "add a way to view what needs to be updated from the admin dashboard, with a requirement for an update to be at least 3 days old before it appears on the dashboard". **Three days by the registry's date**: Docker Hub's `tag_last_pushed`, else `last_updated`, which a tag pushed again moves on, so a rebuilt official image waits three days from its rebuild (alpine 3.24.3, released on 2026-10-21, reads 2026-10-23, when two platforms were added); on GHCR the image's `org.opencontainers.image.created` annotation, else its configuration's `created`; and for the Traefik plugin the Go module proxy's time. Walking back from the newest release, ten dates at most a pin, the first at least that old is the update, and a release whose date cannot be read makes the pin not checked, never an update. A release younger than three days is left off the dashboard altogether, not even counted, so whatever it lists has had three days in which to be withdrawn or replaced; `make check-tags` still shows everything at once, the young as waiting with `--min-age`. **Each repository decides for itself**, with its own holds and registries and the one document `--json` prints (what `updates-summary.sh` reads of it is described there), so the dashboard keeps no copy of the VMs' pins. The standby runs AdGuard Home and Unbound alone, which `make validate` holds to this repository's pins, so the Pi's tile covers it. **Least privilege**: a check parses what public registries answer, so `setpriv` runs each as its checkout's owner and group, whose code it is, with no supplementary group, Docker's among them, `no_new_privs` and nothing of the unit's environment, and root writes only what each printed; a checkout owned by root is checked as root. The checks make `make check-tags`'s requests, with no credential and none of them a pull Docker Hub counts, four times a day, at six-hourly times spread over twenty minutes, and once at boot after a missed run. A checkout that is missing, a check that fails or runs past ten minutes, and a `check-tags.sh` without `--json` or `--min-age` show on that host's tile as *Not checked*, with why, and the rest are written all the same; a VM's checkout elsewhere is read where `MEDIA_REPO`, `APPS_REPO` or `PERSONAL_REPO` in `.env` puts it, as `make validate` reads it, carried into the unit by `schedule.sh`. Seeded by `host-prep.sh`, replaced by a rename, a volume and not a file, and with no `OnFailure=` and no push monitor, for the Security group's reasons (the row above); `make smoke` fails a summary thirteen hours old, two runs missed. Each tile holds six rows, the last then counting the rest for `make check-tags`, and a name is cut to fit beside its release with its *(major)* kept: one line a row at 390, 1280 and 1920 px, five tiles to a row from 1024 px, in Homepage v2.7.0 (§7l) | Listing a release the day it is tagged puts what may yet be withdrawn on the dashboard, and so does a count of them; a check run as root parses registry answers with root's rights for nothing; a copy of the VMs' pins here drifts from theirs; a check inside a container needs every checkout mounted into it and egress Homepage's network does not have; a summary written after Homepage's start answers 404, which `make smoke` names |
| Uptime Kuma keeps **one declared status page**, `gateway` in `config/templates/uptime-kuma`: every declared monitor by group, no URL, tag or certificate shown; its title and monitors are converged and checked by `uptime-kuma.sh` like the monitors, its look left to the UI | The dashboard's Uptime Kuma widget reads `/api/status-page/{slug}` and its heartbeats, which Kuma serves without a login: the one credential-free way to Kuma's tally. Kuma 2.5.7 publishes each monitor's name and type and whether it is up, and hides every URL unless `sendUrl` is set and every heartbeat's message (`model/monitor.js`, `model/heartbeat.js` `toPublicJSON`), so the page shows nothing the repository does not. Read back through that same public answer, as the dashboard reads it. Run against Kuma 2.5.5 with the gateway's monitors: added and filled on an empty database; then a deleted page, a renamed title with tags shown, a monitor dropped from its group and a URL shown were each reported by `--check` and put back. At 2.5.6 (2026-10-10), whose `server/model/` and status-page router are unchanged, a converge from empty added the page with every monitor, and its public answer named 41 monitors by id, name and type with no URL among them (run), and at 2.5.7 the same, every heartbeat's message empty (§7l) | A page at a new slug leaves the old one behind, to delete in the UI; a monitor shown with its URL publishes an address to whatever reaches Kuma |
| docker-socket-proxy at **`v0.5.0`**, spelled with the `v`, **IPv4 only**, and **`CONTAINERS=1` confined by a template** to the list and each container's `json` and `logs` | Upstream stopped publishing unprefixed tags after `0.3.0` (2024-09-09); every release since carries a `v`, and there is no `0.4` or `0.5`. `check-tags.sh` compared `0.3` only with tags of its own shape, so it reported "current" for a year while the pin sat on HAProxy 2.2.33, a branch docker-library no longer builds. v0.5.0 is HAProxy 3.4.2 on Alpine 3.24; the ghcr and Docker Hub digests are identical. Every variable `stacks/core.yaml` sets keeps its name and default at the tag, `http-request deny unless METH_GET \|\| { env(POST) -m bool }` still precedes every allow, and the two new ACLs, `ALLOW_PAUSE` and `ALLOW_UNPAUSE`, are POST endpoints `POST=0` already refuses. Run, not read: `/version`, `/containers/json` and `/events` pass; `/images/*`, `/services` and every POST answer 403. That run asked for nothing else, and this row used to treat `CONTAINERS=1` as the container list and its metadata. Upstream's allow is `^(/v[\d\.]+)?/containers` with no end (`haproxy.cfg:60` at the tag), so it passes every GET Docker serves there (`daemon/server/router/container/container.go:29-40`, identical at docker-v29.3.1 and v29.8.1): `archive`, which tars any path in a container with its volumes and bind mounts mounted, `export`, `changes`, `top`, and `attach/ws`, a websocket onto the container's stdin. Run against v0.5.0 with this stack's environment: `archive` returned a file out of a named volume, and `attach/ws` answered `101 Switching Protocols`. Code running in Traefik, Dozzle or Vector could therefore read `wg-easy.db`, with the server key and every peer's, Authentik's Postgres files, CrowdSec's LAPI credentials and the host's `/var/log`. `config/static/socket-proxy/haproxy.cfg.template` is now mounted over the image's: upstream's own file, byte for byte, with one marked `http-request deny` ahead of every allow, refusing anything under `/containers` but the list and a container's `json`, `logs` and `stats`. That is all the three readers called, read from source. Dozzle left on 2026-10-17 for a proxy of its own (the row on Dozzle's networks), taking `Info` and stats with it, which neither Traefik nor Vector calls, read from source as below and observed through the proxy at `info` with a container started and stopped (§7h): `INFO` is 0, and the block keeps the list and a container's `json` and `logs` alone. `NETWORKS` went the same day: the only network call in Traefik's Docker providers is its Swarm provider's (`pkg/provider/docker/pswarm.go:177` at v3.7.17), which is not run here, and Vector's `docker_logs` calls `events`, `list_containers`, `inspect_container` and `logs` alone (`src/sources/docker_logs/mod.rs:442-801` at v0.60.0). Traefik v3.7.17's Docker provider calls `ServerVersion`, `ContainerList`, `ContainerInspect` and `Events` (`pkg/provider/docker/pdocker.go:74-159`, `shared.go:43`). Dozzle v11.3.4 adds `Ping`, `Info`, logs and stats, and container sizes through the same list and `json` (`internal/container/docker/client.go:343`, `:360`); its attach and exec, and from v11.3 its update, rollback and prune, are POSTs, which `POST=0` refuses (moby `client/v0.6.2` `container_attach.go:79`). Vector 0.60 calls `events`, `list_containers`, `inspect_container` and `logs` (`src/sources/docker_logs/mod.rs:442-801`, the same four calls as 0.59's `:438-794` and 0.58's `:440-796`, through bollard 0.20.2 at all three). Run as well, the three images against the template: Traefik built a router from a container's labels, Dozzle streamed stats and logs, and Vector archived a container's lines, with nothing they need refused (Dozzle's image inspections and, from v11.3, its `/system/df` are refused, and it logs them at Debug or not at all), while `archive`, `export`, `changes`, `top`, `attach/ws` and their upper-case, percent-encoded and dot-segment spellings answered 403. The entrypoint renders the template into `/tmp/haproxy.cfg` at every start, and a restart mounts the file afresh (observed after a replace, which is how git writes it), so a change reaches the proxy at its next restart and not before. `make up` does not restart it, since a bind mount's contents are not part of Compose's model; `make reload` recreates it when the file differs from what it started with, as it does any service for a file `STATIC_READS` gives it (the `make reload` row). `make validate` fails a missing mount, a block anywhere but between `frontend dockerfrontend`'s `deny unless METH_GET` and its first allow, one holding anything but its rule and comments, one whose regex holds a character beyond printable ASCII, a POSIX class, an escape other than `\d`, `\w`, `\s`, `\b`, their capitals or one before a punctuation mark but a backslash, a quote, a `#` or a `${`, each of which HAProxy's `parse_line`, PCRE2 compiling bytes without UTF, or the entrypoint's `sed` reads otherwise than the check does (HAProxy 3.4.0 `src/tools.c`, `src/regex.c:345-351`), or one that lets any of those paths through, a file that holds any byte but printable ASCII, a tab and a newline, or differs from upstream's outside the block, byte for byte, a pin the file was not taken from, where the image is pulled, an image whose own template differs, and any variable in the proxy's environment, `POST` among them, that HAProxy reads as true but `EVENTS`, `PING`, `VERSION` and `CONTAINERS`: with `POST=1` a container on `gw_socket` created a network and joined a container to it, and a `POST` to `/_ping` reached Docker, which answered 404 (observed); `make smoke` asks the live proxy from a throwaway container on `gw_socket`, that `POST` included, and compares the `/tmp/haproxy.cfg` it is running with this checkout's file, because a block tightened since the last start passes every probe while it sits unread (observed). What `CONTAINERS=1` still exposes is inspect, which carries every container's environment, and every container's logs: the class `PG_PASS` and `WG_ADMIN_PASSWORD` are in. An install that ran before this should treat every key in a container's files as read, WireGuard's first: a peer's key reaches `${WG_SUBNET}` from the internet, and nothing records whether it was taken. `DISABLE_IPV6: 1` is new: both 0.3 and v0.5.0 bind `[::]:2375 v4v6` by default and exit at once on a kernel without IPv6 (observed on both), while `gw_socket` is IPv4-only, so the v6 listener bought a dependency and nothing else. At `LOG_LEVEL: warning` the proxy records **no** denied request — observed; HAProxy logs each request, refusals included, only at `info` | Writing the pin as `0.5` or `0.5.0` names a tag that does not exist. Adding `read_only: true` without a tmpfs at `/tmp` stops it starting, because v0.5.0 renders its configuration to `/tmp/haproxy.cfg` on every start. `BIND_CONFIG` in its environment now overrides the listener, which v0.3 ignored. HAProxy 3 prints three warnings at every start, into the archive — missing timeouts on the `docker-events` backend, and running as root with neither `chroot` nor `user`. All three are upstream's configuration, the second pair because the socket is only reachable as root; they are noise, not a fault. Dropping the mount or the block hands every file in every container to Traefik and Vector again, with nothing failing, and so does moving the block into `backend docker-events`, where it judges only `/events`: the hash outside the block is unchanged, and `archive` and `export` were served again (observed on v0.5.0); `make validate` and `make smoke` both catch it. A `.if` that is never true around the rule, or an allow inside the block with its keyword quoted, does the same with the hash unchanged (observed), and `make validate` fails anything in the block but the rule and comments. So does a regex ending `\|\x2e\x2a` or `\|'.*'`, which HAProxy reads as `\|.*`, matching every path, where a check compiling the text as written does not: archive, export and `attach/ws` were served (observed on 3.4.2), and `make validate` fails such a regex. So does a scope spelt `containerſ` or `contaıners`, which Python's case folding matches to `/containers` and PCRE2's, ASCII alone, never does: the same three were served (observed), and `make validate` fails any character beyond printable ASCII. So does a line in the block holding `# off`, then a form feed or a `\r`, then the rule: HAProxy splits its configuration at `\n` alone and ends a line at a `\r` as at a `#` (`src/tools.c:7636`, `:6655-6661`), so it read one comment where a check splitting lines as Python does read the rule, and the same three were served (observed); `make validate` fails any byte in the file beyond printable ASCII, a tab and a newline, and hashes the file as the bytes it is, which also fails an upstream line joined to the one above it by a lone `\r`. Expecting `make up` to apply an edit to the block leaves the old block running until something restarts the proxy. Editing upstream's lines in the copy leaves a bump nothing to compare with: the block is the only difference allowed, and a bump copies the new tag's `haproxy.cfg`, puts the block back and records the tag and hash in `validate.sh`. Adding a path to the block's list for a new reader is a decision, not a repair: `top` and `changes` describe a container, `archive` and `export` hand it out, and `attach/ws` writes to it |
| Unbound is **`klutchell/unbound`** at 1.26.2, not `mvance/unbound` | `mvance/unbound:1.22.0` published a single image, `linux/amd64`, and its `-rpi` sibling only `arm/v7`; upstream has not committed since 2024-10-19. The resolver could never have run natively on the Pi, while `make check-tags` reported it current — a repository that stops publishing never looks behind — and the README said every image was arm64-capable. klutchell publishes amd64, arm/v6, arm/v7 and arm64 for every NLnet Labs release, checks the tarball's SHA-256 and ships `FROM scratch`. 1.22.0 carried every Unbound CVE fixed since, among them CVE-2025-11411 (promiscuous-NS domain hijacking), CVE-2026-33278 (possible RCE in DNSSEC validation, 1.25.1) and CVE-2026-81642 (heap overflow digesting a DNSKEY, 1.26.1). 1.26.2 fixes five more, two of which reach this configuration: CVE-2026-109125, cache poisoning through a side channel that a non-zero `unwanted-reply-threshold` opens, which `unbound.conf` sets to 10000000 here and on the standby, so 1.26.2 is the floor while it stays set; and CVE-2026-96405, chains of compression pointers in a crafted answer burning CPU, which any recursive resolver takes in. The other three need island trust anchors or DNS over QUIC, neither configured nor built here. Run, not read, under `no-new-privileges` with Docker's default capabilities: the image's own `unbound-checkconf` rejects the previous file (`auto-trust-anchor-file ... does not exist in chrootdir /var/unbound`) and passes this one; the daemon binds 53 and drops to its own user, 101:102 with `CapEff` 0. Its entrypoint is bare `unbound` with no `-d`, hence `do-daemonize: no`; the trust anchor is baked into `/var/unbound`, which that user owns; `chroot: ""` is the image's own setting. The health check puts options before operands because this `drill` is musl-built: a trailing `-p` was observed to be ignored. It exits 0 on SERVFAIL — healthy means answering, `make smoke` proves recursion — and 1 with nothing listening, also observed. Inherited from 1.26.2, as from 1.26.1, and deliberately not overridden: `serve-expired-client-timeout` 1800 (RFC 8767), `so-sndbuf` 4 MiB, `val-clean-additional: no` (part of the CVE-2026-85501 fix) and a `module-config` without `subnetcache` | Removing `do-daemonize: no` makes Unbound fork and exit 0 with an empty log — observed — and `restart: unless-stopped` loops it silently, the shape of the root-hints crash loop. Mounting a volume or tmpfs at `/var/unbound` either starts empty or masks the fresher anchor each image bump carries, and an anchor directory UID 101 cannot write is fatal at the first RFC 5011 update. Adding `NET_ADMIN` to silence the socket-buffer warnings hands the resolver the network stack. Re-adding `root-hints:` points at a file the compiled-in hints make unnecessary. Returning to mvance restores an image that cannot execute on arm64 |
| wg-easy at **15.5.0**, seeded once by `INIT_*`, then **converged** by `wg-easy-config.sh` | v14 has not been rebuilt since its branch last moved on 2025-06-03: its dependencies are frozen (h3 1.12.0 carries CVE-2026-23527), and it writes an unvalidated client name into `wg0.conf`, the pattern CVE-2026-72603 names in 15.3.0 and 15.4.0 fixes; nothing will fix it on the 14 line. The hold existed because v15 keeps its configuration in `/etc/wireguard/wg-easy.db` rather than the environment; with nothing deployed there was no data to migrate, only a design to change. Run, not read — 15.4.0 built from its tag and started with this stack's environment: `INIT_*` seeded the CIDR, DNS, allowed IPs, host, port and the `admin` account and closed setup; a restart with `INIT_HOST` and `INIT_DNS` changed logged "Setup already done" and kept the old values, so `INIT_*` stops reaching wg-easy at the first start. `wg-easy-config.sh`, which `make reload` runs, therefore sets the host, port and DNS peers are given and wg0's listen port through the API, and the CIDR only with `RENUMBER=1`, because that re-addresses every peer. Against a 15.4.0 server (the image built from its tag, `wg` stubbed): each converged, a downloaded configuration carried the new `Endpoint`, `DNS` and `Address` at once, and a second run changed nothing. It reads the database first and logs in only when something differs and `admin` has no TOTP, because wg-easy answers a TOTP account's Basic login with the same 401 "Session failed" as a wrong password (`server/utils/session.ts` L102-108 at 15.4.0; observed): with TOTP on it does not ask, and names each value and where in the UI to set it, so a re-run after setting them reads a database that agrees. `make smoke` runs the same read, as `--check`, names every value that disagrees, and fails while TOTP is off (the next row). The masquerade device and the peer keepalive have no `INIT_*` variable and defaulted to `eth0` and 0; `wg-easy-config.sh` sets them through the API, observed to re-run PostUp with the new device, and must run before the first peer because each peer copies the keepalive when made. The session cookie is `HttpOnly; Secure` (observed). **15.5.0**, from 15.4.0 on 2026-10-27: GHCR, its only registry, would not serve this test host the image's layers, and Alpine's package mirror, which its Dockerfile installs from, refuses this host, so its server was built from the tag with its own lockfile and run on Docker Hub's Node 24, `wg`, `wg-quick` and `iptables` stubbed as for 15.4.0 (§7q). Its notes and its diff against 15.4.0: `WG_INTERFACE` names the interface, `wg0` by default, and every start renames the interface's row to it, the hooks', users' and clients' rows following by cascade (`renameInterface`, `src/server/database/sqlite.ts`); migration 0009 rewrites `wg0` in the stored hooks as `{{interface}}`, which each hook fills in, so PostUp still masquerades through wg0 here, and `validate.sh` now fails any other name, since `gateway.nft` and `wg-easy-config.sh` name wg0. A client's `GET /api/client/:id` no longer carries its private key or preshared key (#2822). A failed sign-in is logged with the user name given and the caller's address, Traefik's here; `TRUSTED_PROXIES`, unset, would only shape the OAuth redirect (#2751), and OAuth is off. The server waits for WireGuard to start before it answers, and AmneziaWG 3.1 is supported, unused here. Unchanged for `wg-easy-config.sh`: the rows it reads, `interfaces_table` and `hooks_table` under `wg0`; `server/utils/session.ts` L102-108, the 401 for a TOTP account's Basic login; the setup steps and their log lines; no `modprobe`; `wireguard-tools` in the image; and the lowest free address a new peer is given. Run so through this stack's definition: `INIT_*` seeded the database and closed setup; `wg-easy-config.sh` set the device and keepalive, then a changed host, port and DNS, each in one run, and a second run changed nothing; the PostUp written to `wg0.conf` masquerades out of `LAN_IF` and forwards on `wg0`, its `{{interface}}` filled in; a peer's configuration carried the new endpoint, DNS and keepalive, and its `GET /api/client/:id` neither key; a restart logged "Setup already done" and changed nothing | Leaving `PASSWORD_HASH` in the stack file stops the container at start — observed, exit 1 with "You are using an invalid Configuration"; the old claim that v15 "locks you out" understated it. An incomplete group 1 is worse than drift: with `INIT_PORT` empty, setup was never closed and an **anonymous** `POST /api/setup/2` created the administrator (observed), which is why `WG_PORT` now carries `:?` and `validate.sh` requires all four. `INIT_IPV4_CIDR` without its IPv6 pair was ignored and 10.8.0.0/24 kept (observed). Dropping `DISABLE_IPV6`, or spelling it anything but `"true"`, gives every peer IPv6 and an ip6tables masquerade out of `${LAN_IF}` that `wg0`'s internet accept, which names no family, admits in `table inet`, its private drop and source check being IPv4's alone — the v6 path §7.2 says does not exist. `INSECURE: "true"` "to make the raw port work" strips `Secure` from the cookie the Traefik route uses. Pinning the floating `15` moves the software under the verification; upstream's `latest` is still v14. Dropping the database read in front of the login makes every reload fail at the vpn step once TOTP is on, as the next row requires; renumbering without being asked breaks every peer's imported configuration at once |
| The wg-easy admin account is **root on the host network namespace**, so its **TOTP is on** | v15's Hooks tab stores arbitrary shell that `wg-quick` evaluates as root, in a container with `NET_ADMIN`, `network_mode: host` and an `nft` binary. Anyone holding that session can delete `table ip crowdsec` or empty `inet gateway`, which invariant 9 exists to prevent. v14 reached the same place only through a bug. TOTP is on, by the owner's decision D9 of 2026-10-03, turned on in the UI after `wg-easy-config.sh` first runs (docs/01-install.md, Post-install step 3), since Basic authentication — which that script uses — is refused for a TOTP account. `make smoke` fails while an enabled admin account with a password has `users_table.totp_verified` 0, read-only through `wg-easy-config.sh --check`, and names the steps; the read needs root, so the daily run and `sudo make smoke` make it, and an unprivileged run without a sudo that does not ask skips it and says so. It reads the flag because the API cannot tell: Basic authentication answers a TOTP account and a wrong password alike (`server/utils/session.ts` L102-108), and only the password login, `/api/auth/password`, answers `TOTP_REQUIRED`, and only to the right password (`api/auth/password.post.ts`). Setup stores the key with `totp_verified` 0, and only a confirming code sets it (`api/me/totp.post.ts`, `UserService.verifyTotp`), so a key never confirmed reads as off. Observed against 15.4.0 built from its tag: off failed the check, a key without its code failed it, on passed it, and a wrong `WG_ADMIN_PASSWORD` changed neither verdict. The password itself now sits in the container's environment as plain text, readable through container inspect, which the socket proxies serve Traefik, Dozzle and Vector, the class `PG_PASS` is already in; rotating it in the UI leaves that copy inert. Until the proxy's template refused `archive`, `wg-easy.db` itself, every private key in it included, was readable the same way (the socket-proxy row) | Treating it as "just the VPN panel" and leaving it on a short password protects the firewall with that password. Turning TOTP off, or `cli db:admin:reset`, which clears it, reopens that password to every `gw_edge` container; the daily `make smoke` fails until it is on again. TOTP slows a holder of the password and does not stop one, since 15.4.0 limits no attempt: `server/middleware/` holds only `setup.ts` and nothing under `server/` answers 429; `api/auth/verify-2fa.post.ts` answers a wrong code `INVALID_TOTP_CODE` and leaves the pending login standing, which the password login holds for five minutes in the session cookie (`api/auth/password.post.ts`), so one cookie carries guesses in parallel; and three codes pass at any moment (`UserService.validateTotpCode`, `window: 1`; otpauth 9.5.1 `HOTP.validate`). Observed against the 15.4.0 build, three runs: 3000 wrong codes on one pending login in 8.6 to 8.8 s, some 340 a second over 8 kept-alive connections, every one answered `INVALID_TOTP_CODE`, and the real code signed in afterwards. At 3 in 10^6 a guess an even chance takes some 231,000 guesses, about 11 minutes at that rate; the Pi's rate is not measured. Dozzle and Vector, which can read the password until it is changed, could therefore reach the Hooks tab; Squid, AdGuard and Authentik's server would have to guess the password first. A limit on new connections to 51821 would not bound it, since one kept-alive connection carried some 375 guesses. So the install changes the password in the UI once TOTP is on (docs/01-install.md, Post-install step 3; `api/me/password.post.ts` asks for the current one), which leaves the copy in the container's environment inert and `WG_ADMIN_PASSWORD` stale, harmless while a reload never logs in under TOTP. `.env` keeps the old value, since a changed one recreates the container with the live password in its environment at the next reload. `make smoke` holds both: `wg-easy-config.sh --check-password` puts the copy in the container's environment, read by container inspect, and `WG_ADMIN_PASSWORD` when it differs, to the password login, never to Basic authentication, which answers a TOTP account as it answers a wrong password. That login answers 401 to a wrong password and to a disabled account, and `TOTP_REQUIRED` or `success` to the right one (`api/auth/password.post.ts`, `UserService.login`); the check fails on either of the last two, and on any other answer or none, and drops the sealed-cookie session it is handed, so asking leaves nothing in wg-easy. Observed against 15.4.0 built from its tag, with `wg` and `wg-quick` stubbed: the copy in the environment failed the check with TOTP off and again with TOTP on, passed once the password was changed in the UI, a `.env` holding the new password failed it, a password too short for the login's schema (400), a stopped container and a missing one each failed it as unknown, and `smoke.sh`'s own block reported each. Left to the owner: pinning Traefik's and Kuma's `gw_edge` addresses, the alternative D9 set aside. Enabling Authentik OIDC login is possible at 15.4.0, but pairing it with `DISABLE_PASSWORD_AUTH` breaks §4's recovery property for a tool on `chain-internal`. One-time links (`/cnf/*`) are an unauthenticated surface with a 1000-candidate token per peer and no rate limit (CVE-2026-63089, only partly fixed at 15.4.0); here they are reachable only from `lan-only` sources and from `gw_edge`'s containers for about five minutes after an admin creates one — prefer downloading the `.conf`. Until TOTP is on, the API answers the same password over Basic authentication too (observed: 200 before, 401 after); the `input` chain admits the API from `@trusted_admin` and from `gw-edge` to `${PI_LAN_IP}`, which is where Traefik's route and Uptime Kuma's monitor ask it. Traefik is on `gw_security` as well, and leaves by `gw_edge` because no service sets `gw_priority`, so Docker picks the default route by network name (moby docker-v29.3.1 `daemon/libnetwork/sandbox.go` `Less`; Compose v5.1.1 passes only a declared `gw_priority`, `pkg/compose/create.go` L436). It used to admit `@docker_nets`, every bridge, and the check that replaced it read only rules spelling 51821, so a range or a blanket container accept passed. `make validate` now walks `input` with a packet from every container bridge, `docker0`, the DMZ and outside the LAN and the VPN, to 22 and 51821 at any of the Pi's addresses, and fails any rule that may admit one, `gw_edge`'s to `${PI_LAN_IP}`:51821 alone excepted. Every `gw_edge` container still reaches the login: Squid, AdGuard, Authentik's server and Vector, which can read the password through its socket proxy (audit finding A5), as Dozzle can through its own, though from 2026-10-17 Dozzle is off `gw_edge`. Telling Traefik and Kuma from them needs their addresses pinned, so an `--ip-range` and a recreated `gw_edge`; D9 chose TOTP instead, which refuses the password over Basic authentication and makes the login page ask for a code as well, without limiting how often it is asked (the next cell) |
| wg-easy's SQLite database is taken with the **online backup API**, not tarred | It holds the server's private key and every peer's. It runs in rollback-journal mode — observed at 15.4.0 (`journal_mode` reads `delete`), despite a `PRAGMA journal_mode=WAL` in its first migration, which runs inside a transaction and does nothing — so the CrowdSec row's argument applies unchanged: the writer edits the file in place and a tar passing through it collects pages from two transactions. `wg-easy.db*` is excluded from the volume archive and snapshotted beside it through the same `sqlite_snapshot` function; the `MANIFEST` records it and the wg-easy tag, the drill asserts integrity, the six tables, a closed setup and a server key, and asserts the archive has stopped carrying a copy. A real restore refuses a database from a newer tag, because the schema migrates forward only. Run end to end against a live 15.4.0: the snapshot was taken while it ran, and the drill passed | Putting the file back in the tar produces a backup that restores the server key and every peer key from whatever instant each page was read at. A snapshot whose setup never finished restores an open setup wizard, so the drill fails it (shown to fail) rather than calling it a backup |
| The wired **TV stays on the LAN**, unsegmented, recorded rather than left unwritten | Nothing is forwarded to it, it resolves through AdGuard with its real source address preserved, and its Jellyfin path works only because it is a LAN client. A VLAN buys containment of lateral movement and nothing else — telemetry and ACR are egress and leave the house identically on any VLAN. §1 requires every exception to be written down, and a consumer appliance inside the source-address trust class that gates `chain-internal` and `trusted_admin` was an unwritten one | Moving it to a new subnet returns 403 on `media.${DOMAIN}`, because `lan-only` is exactly `${LAN_SUBNET}` and `${WG_SUBNET}`. "Fixing" that by adding the subnet to `lan-only` hands it every `chain-internal` route at once — Traefik's dashboard, AdGuard, wg-easy and Jellyfin. `chain-admin` is no longer among them; see the `admin-only` row below |
| **Rejected: commercial-VPN egress for the TV**, on every mechanism | wg0 has no upstream, so a peer's full-tunnel traffic exits by the same address the TV already uses. gluetun's guarantee is namespace sharing, which physical hardware cannot join, and this tree contains no `ip rule`, no fwmark and no secondary routing table. The router's own VPN is already rejected. docs/04-services.md decided the same question one layer down: Jellyfin egresses direct because playback through a commercial VPN is "pointless and slow" | A VPN client on the TV breaks its primary function — the major streaming services block commercial exit addresses — and collides with the AdGuard half of the same question: resolving at home while egressing through a provider is the leak pattern the media stack's DNS-through-the-tunnel row exists to prevent, and resolving through the tunnel loses the `*.${DOMAIN}` rewrite that is the TV's only route to Jellyfin |
| **No mDNS or SSDP reflector**, no Avahi and no IGMP proxy, at any routed boundary | Decided with the user on 2026-10-03 (§7.13). Casting, AirPlay, AirPrint, DLNA, Wake-on-LAN and Jellyfin's UDP 7359 discovery therefore stop at every routed boundary, and that is part of what any segmentation costs (docs/06-segments.md §2.4). A reflector is not a repair for that cost but a policy about what crosses: Avahi's `enable-reflector` repeats mDNS to every interface it runs on, unless its filters narrow it (`avahi-daemon.conf(5)` at v0.8), so each side then browses the other's services, a television's casting receiver and vendor API among them. It is reconsidered only together with a specific segmentation plan that says which services may cross, and in which direction | A reflector added on its own, to bring casting back across a new boundary, hands each side the other's services, which is the lateral reach the segment was built to remove, and nothing here would show it. On the Pi it would also be a host service listening to every segment's multicast, the DMZ's included, which `input`'s `iifname "${DMZ_IF}" drop` refuses every host service today |
| If the TV is ever segmented, the **ER7206 routes that VLAN**, and never VLAN 20 | VLAN 20 is one flat layer-2 segment: intra-subnet traffic is switched and never enters the `forward` chain, so nothing in `gateway.nft` can keep a TV away from `${DMZ_WEB_HOST}` and `${DMZ_API_HOST}` — it would reach them plaintext, behind Traefik, CrowdSec, AppSec and Authentik. A Pi-routed leg is defensible but costs DHCP (nothing here serves it), throughput and availability; the router-routed one costs auditability | A router-routed segment still needs Pi rules: its traffic arrives on `${LAN_IF}`, matches no `iifname "${DMZ_IF}"` rule, and is accepted by the container-bridge `oifname` accept — so it reaches every published container port. It does not reach the DMZ: `iifname "${LAN_IF}" oifname "${DMZ_IF}"` accepts `@lan_nets` alone. Adding its subnet to `lan_nets` to let it in widens the anti-publish drop's notion of the LAN as well, so give it an accept of its own, and keep the router-side deny for `${DMZ_SUBNET}` regardless |
| A downstream Wi-Fi router runs as an **access point in bridge mode** — DHCP, DNS relay, UPnP and any VPN feature off | In router/NAT mode every device behind it collapses to one source address in AdGuard, Traefik and Vector, and that address is inside `${LAN_SUBNET}` so `lan-only` passes and CrowdSec whitelists it. Nothing fails; attribution simply disappears. Bridging costs nothing and changes no template | Leaving its DNS relay running in bridge mode reproduces the same collapse with no clue in its UI, and leaving its DHCP server on puts two DHCP servers on `${LAN_SUBNET}` answering first-response. Bridging also enlarges the trusted set: every wireless device is then individually inside all seven `${LAN_SUBNET}` enumerations |
| **No Omada controller.** The household's **Omada EAP723 runs standalone** and carries the household's SSID untagged and the work network's on VLAN 40; the IoT network keeps **its own access point, an old TP-Link router** in bridge mode | Decided on 2026-10-25 and 26 (§7p). A controller would tag VLAN 20 onto both wall ports while they hang off the router (docs/05-router.md §4), and is one more service holding every device's configuration; standalone, each device is set on its own and works with the WAN down (docs/06-segments.md §3.7). The old router's firmware, which may no longer be maintained, is confined to the segment trusted least, where its compromise reaches what the appliances already reach; on the LAN it would hold every grant of docs/06-segments.md §1. The EAP723 holds no address in a client VLAN, and with Layer-3 accessibility off its UI answers the LAN's subnet alone | Adopting any device into a controller puts VLAN 20 on the wall ports until a switch beside the router carries them (docs/05-router.md §4, step 1). Giving the old router a household SSID, or the EAP723 an IoT one, puts the weaker firmware or the segment trusted least beside the household's |
| `chain-admin` uses **`admin-only`**, a narrower range than `chain-internal`'s | The two chains shared `lan-only`, so every consumer device on the LAN was inside the source range for the Proxmox, Dozzle and \*arr routes, and every WireGuard peer with them. It is one middleware, one substituted line and one variable, it cannot lock anyone out of SSH, and it is recoverable by editing `.env` and re-rendering. Its second range admits no peer outside `WG_ADMIN_SUBNET` (the row above) | Putting `lan-only` back, or widening `${ADMIN_SUBNET}` to the LAN, restores a position-only claim on the administrative surfaces — `validate.sh` fails both, and `${WG_SUBNET}` in it. Applying it to `chain-internal` or `chain-recovery` instead is the opposite error: it puts Jellyfin behind an admin range, or locks the LAN out of the recovery tools |
| **`chain-household`**: headers, `lan-only`, compress, Authentik forward auth, and **no rate limit and no CrowdSec** | Homarr, and since 2026-10-09 the apps VM's utilities (the row below), need the household's range and a session; `chain-personal` copies the composition for the couple's apps. `chain-admin` refuses the household on the LAN outside `${ADMIN_SUBNET}`; `chain-internal` has no forward auth; and `chain-authenticated`'s rate limit (`average: 100`, `burst: 50`, at most 5 ms of delay, `pkg/middlewares/ratelimiter/rate_limiter.go` L76-88 and L160-186 at v3.7.17) answered 4 to 8 of a board's 64 to 65 first-load requests 429 in each of three runs, so the board's own fetches never ran, and with the limiter removed none of 85 was refused (§4: Traefik v3.7.13 over HTTP/2, a rebuild of Homarr v2.1.2's application). Raising that chain's burst would change the DMZ API's decision for a route that is not the DMZ API. No CrowdSec, as on `chain-admin` and `chain-internal`: `lan-only` refuses every caller it would judge. `validate.sh` fails the chain without `authentik`, without `lan-only`'s range alone, or with `rate-limit`; without `authentik` it also fails Homarr's provider as one with no router | Homarr on `chain-authenticated` loads a broken board from a cold cache; on `chain-internal`, every LAN device reaches whatever Homarr itself leaves open; on `chain-admin`, a television or phone outside the admin range is refused 
| **The apps VM's utilities are on `chain-household`, their applications unbound** | Decided on 2026-10-09. SearXNG, BentoPDF, IT-Tools, CyberChef, PrivateBin, ConvertX and changedetection.io are the household's, so anyone who can sign in passes, as at Homarr's edge. Most have no sign-in of their own, ConvertX's local account and changedetection.io's optional password aside, so forward auth is what keeps them from every appliance on the LAN; `chain-internal` would hand them to it. `chain-authenticated`'s rate limit answers part of a single-page app's first load 429 (the row above), and `chain-admin` refuses the household outside `${ADMIN_SUBNET}`. Each slug is its host's first label (`search`, `pdf`, `tools`, `chef`, `paste`, `convert`, `watch`), and `make invite` lists them, since it names every route bound to no group. ConvertX makes its first account at `/setup` whatever its settings say, and changedetection.io asks for no password until one is set, so whichever household member passes forward auth first can claim either: make that account, and set that password, as each comes up (selfhost-apps' `stacks/extras.yaml`). Run: every rendered tree loaded into Traefik v3.7.14 enabled all seven routers on `chain-household`, against the expected backends and health paths, with no warning or error that the tree before them lacked | On `chain-internal`, every LAN device reaches a search engine, a PDF toolkit and a paste service that ask nobody; on `chain-authenticated`, a cold load is cut short by 429s; binding them to a group leaves out every member `make invite` adds |
| **The couple's apps are on `chain-personal`**, a chain of its own with `chain-household`'s composition, rather than on `chain-household` with bindings | Decided on 2026-10-09. The two chains admit the same range in the same way, and only the binding to `personal` sets the couple's apps apart (§4). A distinct name is what lets `validate.sh` hold every route on it to that binding and every route to `${VM_PERSONAL_HOST}` to it or `chain-admin` (invariant 14), as invariant 12 does for `chain-admin`; on `chain-household` a personal app that had lost its binding would read exactly like Homarr's, unbound by design. `validate.sh` holds the two compositions equal, so a fix to one cannot leave the other judged under a range or a limit it was never meant to have. Run on scratch copies: `chain-personal` with `rate-limit`, without `authentik`, and missing; Actual's forward-auth application unbound, Wallos's also bound to `jellyfin-users`, Monica's bound to `gateway-admins`; linkding's router on `chain-household` and Ghostfolio's on `chain-internal` — each was caught. In the prototype run before these checks existed, the others had caught neither an application left unbound or also bound to `jellyfin-users`, nor the route moved to `chain-household` | Moving the couple's routes to `chain-household` keeps them safe only while every binding survives every edit, with nothing to fail the one that does not. Giving `chain-personal` a narrower range, `admin-only` say, refuses the couple from their own phones |
| **SearXNG's router writes no access log**: `observability.accessLogs: false` on `searxng` | Decided on 2026-10-09. SearXNG searches by GET, so every query is in the URL, and the access log keeps query strings for CrowdSec (the Vector row), archives them for `LOG_RETENTION_DAYS` and ships them off-box when `LOG_REMOTE_URL` is set. Nothing here needs a record of the household's searches, and CrowdSec loses little: every caller the route admits is inside `lan-only`, which its whitelist holds, and a DMZ host refused there is still logged on every other route it tries. Run with Traefik v3.7.14 on a file provider writing JSON to a file: a request with a query on a router carrying the option wrote no line, and one on a router without it was logged, query and all, so the option is honoured per router; v3.7.15 did the same on 2026-10-17 with this repository's whole rendered configuration, a search on `search.` with no session drawing Authentik's redirect and no line, and the same request to `mediahub.` a line (§7f), v3.7.16 the same on 2026-10-22 (§7j), and v3.7.17 on 2026-11-03, a search with a session as well (§7u). A signed-out browser is sent to `/outpost.goauthentik.io/start?rd=<the URL it asked for>` on `authentik-outpost`, which logs as every router does, so a search typed with no session may still be logged once there; not verified against the 2026.8.3 outpost, and that router serves every host, so it was left alone (§7.34) | Removing the option puts every search in the archive, and with `LOG_REMOTE_URL` set on another host. Turning the access log off globally blinds CrowdSec and the record for every route |
| **Traefik logs what it answers itself, and its `ping` entry point logs nothing**: `accessLog.addInternals: true`, and `observability.accessLogs: false` on the `ping` entry point (decided 2026-10-17) | Traefik v3.7.17 writes no access-log line for a router whose service is one of its own — `noop@internal`, `api@internal`, a redirect — unless `addInternals` is set (`pkg/server/middleware/observability.go`, `shouldAccessLog`). So the 418s of `homarr-refused` and `recovery-refused`, every request to the dashboard and the redirects to HTTPS reached neither CrowdSec nor the archive (§7.38). `addInternals` alone logs `ping@internal` as well, which Traefik's health check asks every 30 seconds and Homepage's status and Uptime Kuma's monitor ask besides; an entry point's `observability` is the default of every router on it, `ping@internal` included (`pkg/server/aggregator.go`, `applyModel`). Run on 2026-10-17, Traefik v3.7.14 on this repository's rendered static and dynamic configuration (the CrowdSec plugin from a local clone of v1.7.1, ACME pointed at nothing), from an address inside `LAN_SUBNET`: as it was, two refusals, a ping, a redirect and the health check wrote no line, while a 404 control wrote its own; with `addInternals` alone the refusals, the redirect and every ping were logged, Docker's own health checks among them; with both, the refusals as `homarr-refused@file` 418 and the redirect as `web-to-websecure@internal` 301, and no ping through two of Docker's health checks and one by hand. v3.7.15 logged the same lines, and no ping, on 2026-10-17 (§7f), v3.7.16 on 2026-10-22 (§7j), and v3.7.17 on 2026-11-03 (§7u). Those lines carry every field the hub's `crowdsecurity/traefik-logs` parser reads but `ServiceAddr`, which it treats as optional (read, not run) | Dropping `addInternals` loses again the probes a review looks for: Homarr's MCP and discovery paths, a credential sent to Homarr, a VM asking for `traefik.`, `dns.` or `vpn.${DOMAIN}`. Dropping the `ping` entry point's setting puts every health check into what CrowdSec parses and Vector archives, 120 lines an hour from Traefik's own check alone |
| The personal VM's **Actual, Ghostfolio, Wallos and linkding sign in through OpenID clients of their own**, `actual`, `ghostfolio`, `wallos` and `linkding`, **as well as** forward auth; Monica, which has none, behind forward auth and its own password and second factor | Decided on 2026-10-09. Forward auth decides who reaches an app, not who they are inside it, and each partner needs an account of their own in these apps. Forward auth stays in front all the same, bound to `personal` like the client, because what each leaves open to a first visitor is reached only through it: Actual's password bootstrap when its first start could not reach Authentik, Ghostfolio's anonymous sign-up and token sign-in, Wallos's first registration and Monica's first account; each forward-auth application is named `<App> forward auth` and hidden from the library, as Homarr's is, since provider names are unique and the clients take the bare ones. Each client is confidential, its ID its application's slug, which fixes its issuer at `https://auth.${DOMAIN}/application/o/<slug>/`, trailing slash included, as Ghostfolio compares it; it offers `authorization_code` alone, since each exchanges one code per sign-in and keeps its own session after; it returns to one exact address (`/openid/callback`, `/api/auth/oidc/callback`, `/index.php`, `/oidc/callback/`), and carries the self-signed signing key, since Actual and linkding check the ID token's signature. Scopes are upstream's `openid` and `profile` and one e-mail mapping, `Personal email`, in place of upstream's, which has sent `email_verified` false for everyone since 2025.10: Wallos will neither link nor create an account without true, and an invitee types any address at enrolment, so a blanket true would vouch for it; the mapping returns the account's attribute `email_verified`, which an administrator sets by hand once a partner's address is known to be theirs. Wallos keeps one account for the couple: its client alone maps the scope `wallos`, whose claim `wallos_account` is `household` for members of `personal` (`ak_is_group_member`, which reads inherited groups as a binding does) and absent for anyone else, and selfhost-personal names it as `OIDC_USER_IDENTIFIER`. linkding finds an existing account by e-mail alone, so the binding is what keeps a household account that typed a partner's address out. The four secrets go where Jellyfin's do: the env step generates them, `make validate` requires them and holds them to `[A-Za-z0-9._~-]{32,}`, only the worker is given them, and the operator copies each into selfhost-personal's `.env` as `<APP>_SSO_CLIENT_SECRET`. Run without Authentik, whose image could not be pulled here: `authentik-blueprints.sh --expected` resolved the four clients with these IDs, redirects, grants and key, each secret's hash that of its `.env` value; its comparison, driven with a live state built from the declaration, named linkding's client unbound, Wallos's without its `wallos` scope, and a missing secret; `make validate` caught a client also bound to `jellyfin-users`, one unbound, one offering `refresh_token`, one returning by `regex`, one returning to a host no router takes and one to a `chain-household` route. Since 2026-10-16 its parity also holds each client's return path to the one its app builds, where no `*_REDIRECT_URL` or `*_CALLBACK_URL` names it: Actual's `new URL("/openid/callback", ACTUAL_OPENID_SERVER_HOSTNAME)`, Ghostfolio's `ROOT_URL` + `/api/auth/oidc/callback` unless `OIDC_CALLBACK_URL` is set, and linkding's (mozilla-django-oidc) host + `LD_CONTEXT_PATH` + `oidc/callback/`, each read in the app's code at its pinned tag; an app it does not know is noted, not passed. The two expressions were read against 2026.8.3's source, not run | Dropping forward auth leaves each app's first-visitor door to the whole LAN. Upstream's e-mail scope stops Wallos signing anyone in; a blanket `email_verified` true vouches for whatever an invitee typed. Binding a client to a household group, or adding `refresh_token`, or a `regex` redirect, fails `make validate`. Renaming a client's slug without selfhost-personal's discovery and issuer URLs fails every sign-in, which the parity names |
| **`chain-identity` carries no rate limit**: CrowdSec, headers, `lan-only`, compress | Every sign-in starts on Authentik's flow page, a single-page application whose first load is some 90 requests at once. Measured with Authentik 2026.8.3 and its embedded outpost behind Traefik v3.7.13 over HTTP/2, the gateway's blueprints applied: on `rate-limit` (`average: 100`, `burst: 50`, at most 5 ms of delay) a cold-cache load sent 89 requests within 0.4 s and 30 or 31 were answered 429 in each of three runs, the form never drew, and every sign-in, all of which start there, stopped until a reload; without it, 94 requests, none refused, the form drawn each time. A hundred requests a second from one address was never a bound on password guessing, which the second factor is; CrowdSec stays first, and `lan-only` still refuses every caller outside the LAN and WireGuard | `rate-limit` back on `chain-identity`: a first visit from any device shows a spinner and no sign-in form |
| `trusted_admin` is the LAN, and no WireGuard peer, and narrows to `${ADMIN_SUBNET}` only behind **`TRUSTED_ADMIN_NARROW=1`**, off by default as the owner decided on 2026-10-03 | Every LAN device can open a login on sshd and on wg-easy's API at 51821, whose account is root on the host network namespace (the wg-easy row). Narrowed, they answer `${ADMIN_SUBNET}` and loopback, besides `gw_edge`'s accept to `${PI_LAN_IP}`:51821; `vpn.${DOMAIN}`, Traefik's route to the same login, is on `chain-recovery` for §4's recovery property. The set listed `${WG_SUBNET}` as well until 2026-10-06 (the peer row). The narrowing can lock the operator out where nothing here sees it: the session that applies it is established and survives the reload, so the 120-second auto-revert passes and the lockout appears at the next login (§7.10). So it lands off, and is turned on only once a second path is proved: a console on the Pi, since no WireGuard peer reaches sshd whatever the set holds. `.env` never holds the set's LAN half: `scripts/trusted-admin.sh` derives `TRUSTED_ADMIN_LAN` from the switch for every script that renders `nftables` (`dmz-setup.sh`, `setup.sh`'s firewall step, `lan-inventory.sh` and `validate.sh`), so none renders a set `make validate` did not see; it is kept out of `lib.sh`, which is byte-identical with the standby's. `render.sh` fails a rendering without the value rather than blank the set, and `make validate` fails any other script that sets it. `dmz-setup.sh` refuses any value but 1, 0 or empty, and, since `make dmz` runs no validate, 1 with an `${ADMIN_SUBNET}` that is not a dotted quad, with or without a prefix, strictly inside `${LAN_SUBNET}`: nft resolves a name in the set, and loads a mistyped prefix or a leading zero as what it names (`192.168.0.224/2` as `192.0.0.0/2`, `192.168.010.224/28` as `192.168.8.224/28`; nftables 1.0.9, observed). It lists the candidate's set from a network namespace of its own (`unshare`, which it requires), and when that differs from the loaded one, or cannot be listed, which it says, it warns before `Proceed?` and, within the same 120 seconds, asks for a fresh SSH login from `${LAN_SUBNET}`, or with the switch on from `${ADMIN_SUBNET}`, reverting on anything but `y`. `make validate` refuses the switch with `${ADMIN_SUBNET}` apart from `${LAN_SUBNET}` or holding all of it, holds the rendered set to exactly the one range for the setting, and walks `input`: `${ADMIN_SUBNET}` narrowed, or its part of the LAN otherwise, must reach 22 and 51821, an accept that may match only part of them passing the rest on; narrowed, every other LAN address must stop; and a peer must stop at either port, and at every other port of the host's but `${WG_PORT}`. Off, an `${ADMIN_SUBNET}` outside the LAN fails nothing new, since nothing changes for it at the next login. The standby needs no member: `standby_input` drops it either way, and narrowed it is outside the set too, since `${STANDBY_LAN_IP}` may not sit in `${ADMIN_SUBNET}`. Nor do the VMs, which `input` drops at both ports above the accepts (the VM row). `make validate` judges those drops and the standby's jump with the whole LAN in the set in both settings, since §8's way back from a lockout clears the switch through `make dmz`, which runs no validate | Defaulting it on, or applying it outside `dmz-setup.sh`, delivers the lockout the auto-revert cannot see. Deriving `TRUSTED_ADMIN_LAN` a second time lets that script render a set `make validate` never saw. Typing `keep` on the strength of the session that applied it proves nothing about the next login. A second accept on 22 or 51821 for `@lan_nets` undoes the narrowing while the set still reads right, which is why `validate.sh` walks the chain rather than reading the set alone. Judged with the narrowed set, a `jump standby_input` below the accepts passes, since the policy stops the standby, and clearing the switch then hands it sshd and wg-easy's API |
| **Rejected: a guest SSID, or a downstream NAT, as the IoT boundary** | Where a guest bridge does isolate it blocks private-to-private traffic, which includes `${PI_LAN_IP}:53` — so the device trusted least loses AdGuard, the only control that touches its dominant risk. A downstream NAT isolates in the wrong direction: it filters WAN→LAN and passes LAN→WAN, and its WAN address sits inside `${LAN_SUBNET}` | Recording "the vacuum is isolated" on the strength of a checkbox label is §6's failure — an option the software silently ignores is indistinguishable from one that works — and §1's rule that a change widening exposure silently is not acceptable |
| **Appliances live on an IoT network the ER7206 routes**, VLAN 30 in docs/09-iot.md, behind three stateful router rules — permit 53 to `${DNS_VIP}` and `${PI_LAN_IP}`, deny `${LAN_SUBNET}`, deny `${DMZ_SUBNET}` — with a second router bridging it as an access point on an untagged access port | Decided with the user on 2026-10-07, who is adding a second router for the Roborock Qrevo and its like. It keeps the rows around it: the ER7206 routes the segment, since nothing here serves DHCP and an appliance cannot be addressed by hand from its app; never VLAN 20; a bridged radio, not a downstream NAT or a guest SSID; and one radio on an untagged port rather than per-SSID tagging, which reaches the same place (docs/06-segments.md §3.7). Each appliance keeps its own address in AdGuard because the router routes and translates nothing. DNS needs no change on the Pi: a query from the segment arrives on `${LAN_IF}` and meets the container-bridge accept for published ports. `IOT_SUBNET` confines the rest there (the row below). The reflector row's condition is met by its answer: nothing crosses, because every device that is discovered stays on the LAN (docs/09-iot.md §9). The TV stays on the LAN (the TV row) | Adding the segment to `lan_nets` or `lan-only` to make something work hands it the DMZ and every `chain-internal` route. An access point left with its DHCP server or DNS relay on puts a second DHCP server in the segment or hides every appliance behind one address. A household passphrase left unrotated after the move lets a hostile appliance rejoin the LAN at will. The rules themselves live on the router: a firmware update or a re-adoption can drop them silently, `make validate` cannot see them, and docs/09-iot.md §10 is the only proof |
| **`IOT_SUBNET` names the IoT network, on the Pi and on the standby, and confines it on the Pi in a chain of its own, `iot_forward`: DNS to AdGuard, and nothing else forwarded.** Optional: empty, the chain stays empty and jumped to | Found on 2026-10-07, while the network of the row above was planned, and built the same day. Unnamed, the segment's queries met the container-bridge accept for published ports, so every port published on the Pi, now or later, answered it at the TCP handshake, Squid's included, which refused only at layer 7; and the standby admitted DNS from `${LAN_SUBNET}` alone, so a takeover cut the segment's DNS. Set, `iot.nft` (`# requires: IOT_SUBNET`) fills `iot_forward`, jumped to straight after `standby_forward` and so ahead of that accept, with two rules: DNS DNAT'd to `@docker_nets` from `${LAN_IF}` is accepted, and everything else the Pi would forward from the range is dropped. `input` needs nothing, since `trusted_admin` holds `${LAN_SUBNET}` at most. On the standby, `scripts/dns-clients.sh` derives `DNS_CLIENTS`, the LAN and the segment, for the `dns_clients` set its DNS grant names, from the same variable in its own `.env`. `make validate` refuses a range that is not plain dotted quads with its host bits clear, is not private, is longer than /30 or overlaps another segment; holds `iot_forward` to accepts and drops, jumped to ahead of the bridge accept; and walks it: DNS to AdGuard must pass, and every other published port, the DMZ, the peers, anything beyond, sshd and wg-easy's API must stop. `dmz-setup.sh`, which runs no validate, refuses a malformed range and one overlapping the LAN, which nft would load as another range or as a drop of the LAN's own traffic. The standby's `make validate` holds its DNS grant to exactly the LAN and the segment, and with failover on the parity check here fails a standby checkout that cannot take the range. Proved on a real kernel, the router routing the segment and given routes through the Pi: an appliance reached AdGuard over UDP and TCP, at `${PI_LAN_IP}` and `${DNS_VIP}`, and nothing else on the Pi or behind it, while a LAN host's reach was unchanged; with the variable empty, the same appliance completed a handshake with Squid | Adding the range to `lan_nets`, `lan-only` or any allowlist instead hands the segment the DMZ and every `chain-internal` route. Setting it on the Pi alone leaves the segment without DNS while the standby holds `${DNS_VIP}`: neither host reads the other's `.env`, so the Pi's validate reminds rather than proves. A range that is not the router's segment confines the wrong hosts, and nothing here sees the router |
| **No guest access.** The Wi-Fi passphrase is the household's alone, and is **rotated if it is ever shared** | Decided with the user on 2026-10-03 (§7.15). Whoever holds the passphrase joins `${LAN_SUBNET}`, and with it `trusted_admin`'s sshd and wg-easy UI (unless `TRUSTED_ADMIN_NARROW=1` keys that set on `${ADMIN_SUBNET}`), the `lan_nets` accept into the DMZ, every `chain-internal` route, the CrowdSec whitelist, `clientTrustedIPs` and Squid's `allow lan` (docs/02-networking.md, "What LAN membership grants"). Nothing here can tell a visitor's phone from a household one, and nothing records who joined, so changing the passphrase is the only way to take that back. A guest SSID was the alternative, and whether one isolates anything on a bridged access point cannot be shown from here (the row above, docs/06-segments.md §3.4). docs/06-segments.md §3.2 carries the rule beside the access point's other settings | Reading the passphrase out to a visitor hands them the household's position until it is rotated, and every check here passes throughout: `make validate` cannot see the LAN, and `make inventory` sees only a device that volunteers something. A guest SSID offered instead reads as isolation without being shown to be one, which is §6's failure |
| DNS failover is **one floating address**, `${DNS_VIP}`, moved by keepalived between this Pi and a standby — **not** a second advertised resolver | Clients choose freely between advertised resolvers (the DHCP row above), so a second advertised address carries a share of every device's lookups all the time, not only when the Pi fails. The standby's blocklists are deliberately lean (a row below), so that share would be filtered differently from the rest, per device and per query, with no pattern. And how soon a client gives up on an advertised resolver that stopped answering is the client's own timeout, different on every operating system. One advertised address, held by whichever node is healthy, keeps the DHCP row's meaning and moves the failover decision onto two machines this repository configures. docs/07-standby.md is the runbook for both repositories | Advertising `${STANDBY_LAN_IP}` beside `${DNS_VIP}` looks like belt and braces, and runs part of the household on the lean lists permanently. `client-check.sh` fails it |
| DNS failover is **optional**, off while `DNS_VIP` and `STANDBY_LAN_IP` are both empty, as `.env.example` ships them | Decided with the user: the standby is hardware that may never be built, and the install used to fail at the `failover` step without it. The pair is one switch. Off, `keepalived.conf.tmpl` and `nftables/standby.nft.tmpl` do not render (`# requires: DNS_VIP STANDBY_LAN_IP`), AdGuard's `${DNS_VIP:-${PI_LAN_IP}}` entries repeat `${PI_LAN_IP}` and Compose merges them (compose-go `loader/loader.go` `EnforceUnicity`, since v2.0.0), `failover-setup.sh` stops and removes what an earlier run installed, never a keepalived configuration it did not write, and the router advertises `${PI_LAN_IP}`. The standby's rules live in three chains `gateway.nft` declares empty and jumps to, so one template serves both modes with each rule where it must be judged. One address without the other is refused by `make validate` | Making the two addresses required again fails every install without a standby. Filling in only one renders nothing and tells the sync, the router and every check that a standby exists. Putting the standby's rules back inline renders them with blank addresses when failover is off; `make validate` fails a standby template that renders then. Turning failover on without `make up`, `make dmz` and `make failover`, in that order, leaves AdGuard off `${DNS_VIP}` or keepalived refusing for want of the VRRP accept (docs/07-standby.md §8) |
| keepalived's config test runs in a **PID namespace of its own** (`unshare --pid --fork`) | keepalived before 2.2.8 kills its own `--config-test` with SIGTERM whenever a script runs as a non-root `script_user`: `check_script_secure()` compares `getppid()` with `main_pid`, which the test never sets (`lib/notify.c:759-761` at v2.2.7; fixed by upstream aae8e910, in 2.2.8). It exits 143 having printed nothing. Bookworm ships 2.2.7, and `failover-setup.sh` reported "keepalived rejected the rendered configuration" with no detail on a real install. With its parent outside the namespace `getppid()` is 0, which matches, and the whole test runs. Run, not read, under both 2.2.7 and 2.3.3 built from their tags: the template passes, and an unknown keyword, an unknown `unicast_peer` option and a missing script each still fail with exit 5 | Calling `keepalived -t` directly works on trixie and fails every install on bookworm. Treating exit 143 as a pass would also pass a configuration the test never finished reading |
| **Rejected: the standby on the Proxmox host**, the shape §7.3 used to propose | The gateway must not depend on the thing it is a gateway to (the Authentik row above). A VM standby puts the LAN's resolver on the virtualisation host and ties its availability to that host's maintenance. The standby is also the one thing in the house positioned to report the Pi's absence (§7.19), which needs a box of its own; with `HEARTBEAT_URL` set, healthchecks reports it from outside as well (the off-box heartbeat row). Decided with the user: a Pi Zero 2 W, wired through a USB Ethernet adapter, running `selfhost-gateway-failover` | A Proxmox standby shares every Proxmox outage, and adds a hypervisor and a VM to the path the LAN's DNS takes during a Pi failure |
| **Rejected: the standby taking over `${PI_LAN_IP}`** | `${PI_LAN_IP}` is far more than a resolver. It is the target of every port forward, the WireGuard endpoint, Squid, sshd, the next hop of the router's static route to the DMZ, and the answer to the `*.${DOMAIN}` rewrite. A standby holding it would receive all of that and serve none of it. A split-brain on it would take the Pi's own address away from the Pi, including the SSH session needed to repair it. A second, DNS-only address moves without moving anything else | Floating `${PI_LAN_IP}` turns a DNS failover into a whole-gateway failover onto a box that has no gateway on it |
| `${DNS_VIP}` is **added beside** `${PI_LAN_IP}`, as a `/24` secondary, and `${PI_LAN_IP}:53` stays published | The static consumers keep a fixed address and do not fail over, by decision (docs/07-standby.md §1). They are DMZ hosts, WireGuard peers, Squid, the probes and the Pi's own resolver, and each depends on the Pi itself anyway. keepalived adds the VIP inside the interface's own prefix, so Linux makes it a secondary address, and a secondary is never chosen as a source. A `/32` would be its own primary and could become the source of this Pi's traffic, whose replies would then go to whichever node held the VIP. `make smoke` asserts that `ip route get 1.1.1.1` leaves from `${PI_LAN_IP}` | Unpublishing `${PI_LAN_IP}:53` "because DHCP uses the VIP now" cuts the DMZ, every peer and Squid off from DNS. Changing the VIP to `/32` makes this Pi's source address depend on the order the addresses were added |
| `net.ipv4.ip_nonlocal_bind=1` on both hosts is **load-bearing** | Docker binds every published host address even with `userland-proxy: false`. moby docker-v29.8.1 does it at `daemon/libnetwork/drivers/bridge/port_mapping_linux.go:42-104`, with the bind at `portallocator/osallocator_linux.go:221-223`; that is moby#48132 in 28.0.0, and v27's dummy proxy bound too. While the other node holds `${DNS_VIP}`, the bind fails with `EADDRNOTAVAIL` for UDP and TCP alike (Linux v6.12 `net/ipv4/af_inet.c:504-505`). The whole port group then rolls back, and the container does not start — `${PI_LAN_IP}:53` with it. With the sysctl the bind succeeds, and Docker's DNAT, keyed on `--dst-type LOCAL` (`iptabler/network.go:150-155`), starts matching the moment keepalived adds the address. The cost is that a publish on a mistyped address now succeeds and listens on nothing, which is why `make smoke` checks that `${PI_LAN_IP}` is really on `${LAN_IF}`. `make validate` fails on the gateway unless the sysctl is 1 or the VIP is local. With failover off AdGuard publishes `${PI_LAN_IP}` alone, so the check is a note, and `host-prep.sh` sets the sysctl anyway, so that turning failover on is not a trap | Dropping it works for exactly as long as this Pi holds the VIP. The first `make restart` during a takeover then leaves the Pi with no AdGuard at all, on either address |
| VRRP is **unicast**, checked on **TTL 255 and source address**, judged **per packet ahead of conntrack**, and carries **no authentication** | keepalived 2.3.3 checks neither the TTL nor the source of a unicast advert by default. `keepalived/vrrp/vrrp.c:918-920` skips the TTL test for unicast, and `:1204-1207` checks the source only with `check_unicast_src`. `unicast_peer { … min_ttl 255 max_ttl 255 }` turns on both (`doc/man/man5/keepalived.conf.5.in:1838-1845`). Adverts leave with TTL 255 (`vrrp.c:3159-3160`), so anything routed to a node — by a VPN peer, a container, a DMZ host — arrives with 254 or less and fails. Bookworm's 2.2.7 behaves the same (`vrrp.c:848-850`, `:1104-1150` and `:2892-2893` at v2.2.7). Each firewall's `input` chain accepts protocol 112 only from the peer's address on `${LAN_IF}` at TTL 255, **above** `ct state established`: generic conntrack pairs the peer's portless adverts with this node's own, and below that line they would be accepted as replies without either test. On the Pi that accept is the one rule in `standby_vrrp`, which `standby.nft` fills only while failover is on. `input` jumps to it second, after the drop of forged sources on `${DMZ_IF}`, which no advert arriving on `${LAN_IF}` can match, and ahead of `ct state established` and every grant; `make validate` fails the jump placed above that drop as readily as below the established accept. Sent across namespaces, an advert from the standby at TTL 255 arrived and one at TTL 64, or from another source, did not, and with failover off none did (observed). Every other VRRP packet is dropped in `input`, and the Pi's `forward` chain drops any it would route. There is no authentication, because it could not stop the attack that matters. v2's `PASS` is eight cleartext bytes, visible to anyone positioned to read the adverts, and `AH` would change the protocol number to 51 and bypass these rules. Any LAN host can already claim `${DNS_VIP}` with a single gratuitous ARP, without speaking VRRP at all. The residual risk is a LAN host forging TTL-255 adverts from a spoofed source, which is the trust every LAN host already has over ARP | Moving the accept below `ct state established` reads the same and checks nothing. `make validate` fails that, a VRRP drop placed above the accept, a catch-all drop that is missing, sits below an accept that could take VRRP from another source, `ct state established` among them, or spares any interface, destination, conntrack state or TTL, `lo`, the DMZ, docker0 and any `br-*` bridge included, as the text check it replaced required: keepalived 2.3.3 binds its read socket to the instance's `interface`, `${LAN_IF}`, with `SO_BINDTODEVICE` (`vrrp.c:2751-2760`, `vrrp_scheduler.c:509-513`), so an advert arriving on a bridge, docker0, the DMZ or `wg0` never reaches it and the drop there is defence in depth, but one a process on the Pi sends to `${PI_LAN_IP}` does, over `lo`, which the kernel reports as arriving on the device that holds the address (Linux v6.12 `net/ipv4/route.c:2780-2783`; observed past a catch-all on `iifname != "lo"`), or spares the standby's own address anywhere but on `${LAN_IF}` at TTL 255, since nothing checks a source on its way in and a container holds `CAP_NET_RAW` (forged with that source from beyond a router, an advert arrived at TTL 254 through `ct state established` and reached a socket bound as keepalived binds it, and one from a container's bridge reached only a socket bound to no device; observed), or holds only for an output interface, which no packet has in `input`, where `oifname` reads empty and `oif` 0 (Linux v6.12 `net/netfilter/nft_meta.c:201-209`), so a catch-all on `oifname "${LAN_IF}"` drops nothing (observed), and a jump to a standby chain that is missing or below the rules it must precede, the last with failover off too; it reads protocol 112 as nftables 1.1.3's scanner does (`src/scanner.l:854-875`), `0x70`, the octal `0160` and a set member as well as `112` and `vrrp`, and judges the catch-all by what it stops, never by its spelling; `failover-setup.sh` refuses to install unless the accept is the first VRRP rule loaded, jumps read in place. Dropping `min_ttl` drops the source check with it. Adding `authentication` buys a secret in `.env`, `render.sh`'s `is_secret` and a 0600 `keepalived.conf`, and no protection |
| Health moves **weights, never FAULT**; the probes are **local and deterministic**; **the WAN never moves the VIP** | An unweighted tracker puts a node in FAULT, which releases the VIP whether or not anything else can take it (`keepalived/vrrp/vrrp_track.c:544-620`). On a lone Pi, a misfiring probe would then end the LAN's DNS while AdGuard was serving it. With weights a lone node always holds the VIP, and only a link-down faults it. The effective priority is clamped to 1–254 (`vrrp_track.c:584-620`), and the order the weights produce is tabled in docs/07-standby.md §3. The probes: AdGuard's own answer to `vrrp-probe.${DOMAIN}`, the rewrite, asked over TCP because AdGuard's rate limiter acts on UDP only (dnsproxy v0.83.2 `ratelimit/ratelimit.go` L53); `alive.gw-health`, a TTL-0 `local-data` record asked of Unbound directly, which a cache can never serve, because dnsproxy never caches an answer carrying a TTL-0 record (`proxy/cache.go:61-65`, `:406-410`) while `cache_ttl_min` is 0, which `make smoke` asserts; and `NTPSynchronized`, because Unbound checks signature times against the clock, allowing a skew of 10% of the signature's lifetime clamped to one hour to one day (release-1.26.2 `doc/example.conf.in:723-727`). A public-name probe was rejected: each node's cache expires the answer at a different moment, so a WAN outage would move the VIP to the lean-list standby and back, with alerts both ways. `make smoke` reports the WAN instead. Every script is `init_fail` (`keepalived.conf.5.in:1439`), so a booting node counts as failed until each probe has risen | Making the AdGuard probe unweighted turns a probe bug into a LAN outage. A public-name probe makes every WAN outage a pair of failovers. `cache_ttl_min` above 0 lets a dead Unbound pass its probe for that many seconds |
| Planned maintenance is a **track-file handover**, and `make restart`, `make update` and `restore.sh` **wrap it automatically** | `make handover` writes 1 to `/etc/keepalived/handover`, a `track_file` with weight −100 (`keepalived.conf.5.in:1124-1176`), which takes the Pi from 150 to 50. A healthy standby (100) takes over with both nodes answering throughout. A standby with any fault is at 40 or less and does not, so the Pi keeps the VIP rather than handing it to a resolver that cannot serve. Stopping keepalived instead would release the VIP whether or not anything could take it. `failover-ctl.sh` probes the standby first and refuses unless `FORCE=1`. It then waits 15 s for the VIP to leave and puts the flag back to 0 if it has not, or if it is interrupted meanwhile. `init_file 0 overwrite` resets the flag at every keepalived start, but not on a reload or a config test (`keepalived/trackers/track_file.c:496-498`), so a reboot in the middle of maintenance reclaims by itself. The Makefile wrappers print a refused handover and carry on, and reclaim from an `EXIT` trap in the shell that runs Compose. Each recipe line used to be its own shell, so a Ctrl-C or a dropped SSH session during Compose ended `make` before the reclaim line, and a signal during the 15 s wait left the flag at 1: both reproduced, and both now reclaim. `restore.sh` refuses instead, unless `--no-standby` | A handover by `systemctl stop keepalived` turns "no healthy standby" into "no DNS". A flag that survived restarts would leave the Pi demoted indefinitely after one interrupted piece of work. Splitting the wrappers back into one line per step brings the interrupted case back |
| **A complete stop disables what it stops, and a reinstall drills a backup before it removes anything** (`scripts/gateway-ctl.sh`: `make stop`, `make start`, `make purge`, `make reinstall`) | `make down` stops the containers alone: every timer goes on and fails into `ALERT_URL`, the host bouncer polls a LAPI that is gone, keepalived keeps this Pi in VRRP with nothing behind it, and Uptime Kuma, stopped too, says none of it. `stop` hands `DNS_VIP` over by the track file first, as `make handover` does, and refuses before stopping anything when the standby does not take it (`FORCE=1` goes on); only after that is keepalived stopped. It disables as well as stops each part, so a reboot starts none of them, and ends by checking that nothing runs. `start` is `setup.sh --reload`: each step enables and starts what it installed, so no second list of what to start can drift from `schedule.sh`. Containers are removed with `docker rm -v`, which takes the anonymous volumes an image declares and never a named one; `compose down -v` would take any named volume declared without `external`. `reinstall` backs up and drills the backup before it stops anything (with `RESTORE=1` it restores into fresh volumes, then reloads), and from the stop until the install finishes it is recorded in `/var/lib/gateway-reinstall/unfinished`: a second run refuses unless told `FROM=` the backup the first took. The purge keeps `.env`, whose OpenID secrets and Dozzle pair the VMs hold too; `gw_traefik_acme`, five certificates a week; the firewall, which keeps SSH reachable; the standby sync's record, which still describes the standby; the LAN baseline and the geoblock list. Run from `WG_SUBNET` it refuses, since the session ends with wg-easy | Stopping keepalived before the handover is the `systemctl stop keepalived` handover the row above rules out. A list of units to enable kept in `gateway-ctl.sh` drifts from `schedule.sh`'s. A reinstall that backs up after the purge, or never, removes what nothing brings back, and one whose second run backs up again restores the wreck in place of the gateway. Purging `gw_traefik_acme` spends a week's certificates on a few reinstalls; purging the sync's record lets the next push overwrite changes made on the standby |
| **`KeepConfiguration=static`** in `12-lan.network` on both hosts, and **NetworkManager kept off `${LAN_IF}`** with `dns=none` | systemd-networkd 257 removes every address it did not configure whenever it configures a link — on start, restart, `networkctl reconfigure`, or a `reload` of a changed file — unless `KeepConfiguration=` keeps it. `static` keeps addresses with an infinite lifetime, which keepalived's VIP has (systemd v257.13 `src/network/networkd-address.c` L1408-L1467, `man/systemd.network.xml` L1311-L1328). Raspberry Pi OS runs NetworkManager (pi-gen `2026-09-15-raspios-trixie-arm64` stage2). Its reapply, `con up` and `con down` remove addresses it did not add (NetworkManager 1.52.1 `src/core/nm-l3cfg.h` L366-L379 and `src/core/devices/nm-device.c`), and it rewrites `/etc/resolv.conf` on lease events unless `dns=none` (`man/NetworkManager.conf.xml` L358-L398). `dmz-setup.sh` writes the unmanaged-devices file inside its revert, and the standby's `firewall-setup.sh` does the same and also disables cloud-init's network configuration. keepalived re-adds a stripped VIP, but only through a BACKUP/MASTER flap | Removing either brings back a DNS flap at every networkd restart, package upgrade or `dmz-setup.sh` revert. On the standby, `resolv.conf` would also end up pointing wherever the last lease said |
| The standby's AdGuard is **pushed from the Pi** by adguardhome-sync v0.9.6, run as a **profiled oneshot behind a wrapper that decides success**, with `API_PORT "0"` and **global** feature switches | **Direction.** A push needs the standby's account on the Pi. A pull would need the Pi's admin account on the Zero, a lesser box running the same internet-facing parsers. **Wrapper.** The tool exits 0 on every sync failure — an unreachable origin, a refused login, a failed action, an abandoned replica (`internal/sync/sync.go:26-123`, `:197-400`). At the default API port it serves on 8080 and never exits (`internal/config/config.go:137-150`, `cmd/run.go:53-54`). So the service sets `API_PORT "0"`, `RUN_ON_START "true"`, no `CRON` and `LOG_FORMAT json`, and reaches the standby at `https://${STANDBY_LAN_IP}:3443` with `SSL_CERT_FILE` and `SSL_CERT_DIR` both on the standby's certificate (the HTTPS row below). `standby-sync.sh` holds the push if this Pi fails its own probe or lacks the `*.${DOMAIN}` rewrite, because the tool deletes rewrites that exist only on the replica (`internal/sync/action-general.go:73-105`). It refuses to push over edits made on the standby to the sections it compares, or while the standby's blocklists differ from the last push. A standby holding only `adguard-setup.sh`'s seeds, where the last push left more, is taken as freshly rebuilt and pushed. It then judges the tool's log, and reads both AdGuards back, section by section. `make validate` proves the log verdict against canned logs. **Switches.** They are set globally, as literal `"false"`. Any `REPLICA1_FEATURES_*` variable, even an empty one, turns every feature back on for that replica (`internal/config/env.go:49-77`, `internal/types/types.go:211-216`). An empty value means ON (caarlos0/env v11.4.1 `env.go:501-511`), and the README's doubled `…_FEATURES_FILTERS_FEATURES_…` names are never read (`README.md:106-108`). Every interpolation is `${VAR:-}`, because a `:?` in a profiled-off service aborts every Compose command (compose-go v2.15.0 `loader/loader.go:484-489` runs before the profile filter at `:636`). Never `LOG_LEVEL=debug` or `PRINT_CONFIG_ONLY`: both write the passwords to the journal (`internal/client/client-methods.go:48-67`, `internal/config/print-config.go:23-41`). **Ownership.** The DNS settings are pushed whole (`action-general.go:215-230`), and the filtering switch and update interval ride with the user rules (`:106-153`). So the Pi owns those. The standby owns only what the switches leave it — blocklists, query log, statistics — as tabled in docs/07-standby.md §5. **v0.9.4**, from v0.9.3 on 2026-10-10. It reads `NAME_FILE`, the content of the file named, as `NAME` for every setting in its table, per-replica ones included (`internal/config/env_file.go`, called at `config.go:75-78`), so a setting spelt that way passes every rule here that reads names: with a certificate pinned that the standby does not serve, `REPLICA1_INSECURE_SKIP_VERIFY_FILE=/proc/sys/net/ipv4/tcp_syncookies`, a file holding `1`, made the push pass clean, where v0.9.3 refused it (both run). So `make validate` now fails any `*_FILE` variable but `SSL_CERT_FILE`, which is Go's and names no setting of the tool's. Nothing else in the release reaches this configuration: `/readyz` (no API is served), the TLS-config sync's check of what the replica accepted (`FEATURES_TLS_CONFIG` is off), a DNS comparison that ignores `edns_cs_custom_ip` while custom EDNS is off (`internal/client/model/model-functions.go`; `standby-sync.sh` compares `edns_cs_enabled` alone), no `Content-Type` on a POST or PUT without a body, and module updates, `caarlos0/env` staying v11.4.1; `go.mod` moves to Go 1.27.2. GHCR does not serve the image's blobs here, so it ran as a stand-in: upstream's own linux/amd64 release binary, checked against the release's `checksums.txt`, in the tag's image layout, between two AdGuard v0.107.79 containers, the standby's on HTTPS 3443 with a certificate for its address alone, with the service's rendered environment and mount. A push and then a second, each judged by `standby-sync.sh --check-log` and compared section by section with that script's own code, were clean; the `Disabled features` line named the same six; the standby's blocklists, query log, statistics and TLS were left as they were; and with a certificate it does not serve pinned, the push logged `x509: certificate signed by unknown authority` and the log check failed. **v0.9.5**, from v0.9.4 on 2026-10-27: its 16 commits read. `SYNC_TRIGGER_FILE` names a file whose change starts a sync; unset, as here, no watcher starts, and `API_PORT "0"` with `RUN_ON_START` still syncs once and exits (`internal/sync/sync.go:26-123`). A client's blocked-services schedule keeps its time zone when the two sides are compared (#966). And the image is no longer `scratch`: the same commit moved the Dockerfile's final stage to `golang:1.27-alpine` (L39), and the image workflow's substitution of `FROM scratch` no longer finds that line, so every flavour it publishes now carries Alpine, a shell, apk and Go's toolchain beside the binary, still as user 1001: 9 layers and 85 MB for linux/amd64 on GHCR, against v0.9.4's 4 and 10 MB. The tool writes nothing and needs no capability, so the service now runs read-only with every capability dropped, and `validate.sh` fails either missing. GHCR would not serve the layers here, so it ran as a stand-in again: upstream's linux/amd64 release binary, checked against `checksums.txt`, in v0.9.5's own final-stage layout on `golang:1.27-alpine`, between two AdGuard v0.107.79 containers, read-only and with no capability, with the service's rendered environment and mount. Two pushes were clean by `standby-sync.sh --check-log`, the standby's user rules, rewrites and upstreams equal to the Pi's, its blocklists and TLS left alone, and the six disabled features named; a certificate the standby does not serve logged the x509 refusal, and the log check failed (§7q). Holding v0.9.4 keeps the 10 MB scratch image and loses only the trigger file and the time-zone fix; it is the way back should upstream not return to `scratch`. **v0.9.6**, from v0.9.5 on 2026-11-03: its 9 commits read. Upstream did return to `scratch` (#979, #981): the final stage is `FROM ${BASE_IMAGE}`, `scratch` unless a build names another (`Dockerfile` L1 and L43), holding the CA bundle, zoneinfo and the binary as user 1001 (L58-L61), 4 layers and 10 MB for linux/amd64 on GHCR, as at v0.9.4; an `alpine-` flavour carries Alpine for whoever wants a shell. It also takes `golang.org/x/net` to v0.62.0, a security update, and stops listing `linux/arm64/v8` beside `linux/arm64`, which the Pi pulls. Its sync, client, configuration and feature code is v0.9.5's, so every citation here holds. Run as v0.9.5 was (§7u), from upstream's linux/amd64 release binary, checked against `checksums.txt`, in v0.9.6's own `scratch` layout, which has no shell: two pushes clean by `standby-sync.sh --check-log`, the standby's user rules, rewrites and upstreams equal to the Pi's and its blocklists and TLS left alone; a certificate the standby does not serve made the push log `x509: certificate signed by unknown authority`, and the log check failed. Its log lines are v0.9.5's but for the version, which `validate.sh`'s canned logs now carry | Trusting the container's exit status gives a unit that succeeds while the standby drifts. A per-replica switch, or `FEATURES_*: ${VAR:-}`, pushes the Pi's 2.3 million blocklist rules onto 512 MB. A pull would put the Pi's admin password on the Zero |
| AdGuard's upstream is **Unbound by fixed address**, `172.28.1.53:53`, on both hosts | AdGuard resolves an upstream hostname through `bootstrap_dns`, which defaults to Quad9 (AdGuardHome v0.107.80 `internal/dnsforward/dnsforward.go` L49, `upstreams.go` L27-L56), and never through Docker's embedded DNS. dnsproxy v0.83.2 falls back to the system resolver only when it is given no bootstrap at all (`upstream/upstream.go` L393-L419), and AdGuard always gives it one. So `unbound:53`, which these docs used to prescribe, sent the container's service name to Quad9. Both hosts now pin Unbound at the same address on the same subnet (`gw_dns`, `sb_dns`), so the upstream the sync mirrors is right on both, with no bootstrap involved. keepalived's Unbound probe asks the same address | Going back to `unbound:53` breaks every public lookup on the Pi, and the sync carries it to the standby within 15 minutes |
| AdGuard's work volume is **0700 and mounted `nocopy`**, and its wizard **suggests port 3000** | AdGuard v0.107.80 checks its work directory at every start and warns unless it is 0700 (`internal/permcheck/security_unix.go`), but tightens it only while migrating a configuration file whose mode is not 0600 (`migrate_unix.go:18-33`). It writes its own file at 0600, so a fresh install warned at every start, indefinitely. The image makes `/opt/adguardhome/work` 0755 and owned by `nobody`, and Docker copies an image directory's mode and ownership onto an empty named volume at its first mount, over whatever the host set. `nocopy` stops the copy, so `host-prep.sh`'s `chmod 0700` survives the first start, and `restore.sh` sets it again because tar restores the volume root's mode from the archive. AdGuard runs as root in the container, so the root-owned directory is still writable; observed, with no warning. Separately, the wizard suggests admin port 80 unless `ADGUARD_HOME_DEFAULT_WEB_PORT` is set (`internal/home/home.go:731`), and the image leaves it unset. Nothing here listens for 80 | Dropping `nocopy` brings the warning back on every fresh volume, and `make validate` fails it. Unsetting the variable puts 80 back in the wizard. Accepted, it leaves `dns.${DOMAIN}` answering 502, the container unhealthy, and `make smoke`, the sync and `failover-setup.sh` finding nothing on :3000; `make validate` fails a suggestion that differs from the port Traefik routes to. A wizard already finished on 80 is repaired in `AdGuardHome.yaml` (§8) |
| Authentik's media volume is **mounted `nocopy`**, its root **owned by 1000** | Authentik keeps uploads below `/data/media` (`storage.file.path` is `./data`, from `/`), and its image links `/data/media` to `/media` (2026.8.5's Dockerfile). Docker copies an image directory's contents onto an empty named volume at its first mount, the link included, so every upload went into the container's own layer, was lost at its next recreate and was in no backup, while `gw_authentik_media` held the link alone. `nocopy` keeps the link out, and so leaves the volume's root to root: `host-prep.sh` gives it to the image's user, 1000, which creates `/data/media` itself, and removes a link an earlier copy left. `restore.sh` does the same once it has restored the volume, since an archive taken before then holds the link, which tar puts back. An upload made before then went with the container it was made in | Dropping `nocopy` sends uploads back into the container's layer, and `make validate` fails it. Without the `chown` Authentik cannot create `/data/media` on a fresh volume, and no upload succeeds |
| On the LAN, `${PI_LAN_IP}` as a **source** stands for the Pi **and everything it masquerades**, so the Pi **drops what it would forward** to the standby's 22, 3000 and 3443 | wg-easy's PostUp masquerades peers with no protocol match (v15.4.0 `src/server/database/sqlite.ts:127-128`). Docker masquerades every container on a non-internal bridge. Both leave as `${PI_LAN_IP}`. The standby accepts SSH from `${ADMIN_SUBNET}`, and from `${PI_LAN_IP}` to `${STANDBY_LAN_IP}` only, and AdGuard's HTTPS on :3443 from `${PI_LAN_IP}` alone; its plain :3000 from nothing on the LAN. Unguarded, that would admit a compromised Traefik or Authentik container, and did admit every VPN phone until a peer was dropped to every private address (the peer row). AdGuard also counts failed logins per source before it checks the credentials, blocking a source for 15 minutes after five (v0.107.80 `internal/home/authhttp.go:572-593`, `config.go:465-466`), so anything behind the address could lock the sync out indefinitely. The Pi's `forward` chain therefore drops `tcp dport 22` to `${STANDBY_LAN_IP}` and to `${DNS_VIP}`, which is the standby's address while it holds it, `tcp dport 3000` to `${STANDBY_LAN_IP}` from everything, `gw-dns` included, so a sync pointed back at plain HTTP stops at this Pi, and `tcp dport 3443` to `${STANDBY_LAN_IP}` unless `iifname` is `gw-dns`. All four sit in `standby_forward`, which `standby.nft` fills while failover is on and `forward` jumps to above the `wg0` rules and the bridge accepts, and `make validate` asserts each of them and its order. At the standby, `${PI_LAN_IP}` then means, on 22, the Pi host: an `ssh -J` hop, or any host-network process such as wg-easy. On :3443 it means the Pi host or a `gw_dns` container: the sync, `gw-adguardhome` or `gw-unbound`. That is a recorded residual risk: a compromised Unbound or AdGuard on the Pi can lock the sync out with bad logins or, during a standby rebuild, reach the wizard. Narrowing it needs the sync on a pinned `gw_dns` address, and so an `--ip-range` and a recreated network, and is not taken. The reverse holds too: the Pi's `input` chain drops the standby's address to 22 and 51821 above `trusted_admin`, and its `forward` chain drops it to everything Traefik publishes, TCP 80 and 443 and UDP 443, because `lan-only` would otherwise hand it wg-easy's login through `vpn.${DOMAIN}`. The standby's containers egress to the internet only | Moving those drops below the bridge accepts reads the same and admits every container masqueraded to the Pi. Dropping the `${DNS_VIP}` rule changes nothing until the first takeover, and then leaves only the standby's own `ip daddr` test between every such container and its sshd. Writing a rule on another LAN host that treats `${PI_LAN_IP}` as "the Pi" repeats the mistake. Pointing the standby's `ALERT_URL` at a service behind this Pi's Traefik loses every alert it sends |
| The standby's AdGuard API is **HTTPS on `${STANDBY_LAN_IP}:3443`**, trusting **the standby's own certificate and nothing else**, with a **dedicated password** | adguardhome-sync authenticates with HTTP Basic on every request (v0.9.4 `internal/client/client.go:78-87`), so the channel is the password's only protection. The standby's `adguard-setup.sh` makes a self-signed certificate for `${STANDBY_LAN_IP}` alone and applies it through `/control/tls/configure` (AdGuard v0.107.80 `openapi.yaml` L2510-L2546) on 3443, because AdGuard refuses HTTPS on its web port (`internal/home/web.go`, `validatePorts`); its row in that repository's §5 has the details. Only the certificate comes here, by hand over SSH, to the file `STANDBY_ADGUARD_CERT` names; the key stays inside the standby's AdGuard, and this Pi's wildcard key never goes there. The sync's client takes the system roots (`client.go:78` sets only `InsecureSkipVerify`). In its image, built `FROM scratch` with Alpine's bundle at `/etc/ssl/certs/ca-certificates.crt`, Go 1.27.2 (v0.9.4's `go.mod`; these two files are byte-identical to 1.27.1's) reads `SSL_CERT_FILE` in place of the bundle file but still reads every file in `/etc/ssl/certs` unless `SSL_CERT_DIR` names another directory (`crypto/x509/root.go` L153-L204, `root_linux.go` L20-L23). So `stacks/dns.yaml` sets both to `/etc/standby-adguard`, where the one file is mounted read-only; observed with the image rebuilt from the v0.9.3 tag, a CA mounted into `/etc/ssl/certs` was trusted with `SSL_CERT_FILE` alone and refused with both. `standby-sync.sh`'s own reads use Python's `ssl` with that file as the only CA, and refuse an `http://` URL. An unset `STANDBY_ADGUARD_CERT` mounts `/dev/null`, so the sync trusts nothing rather than everything. `make validate` fails an `http://` or other `REPLICA1_URL`, a missing `SSL_CERT_DIR`, any `*_INSECURE_SKIP_VERIFY` and `REDIRECT_POLICY_NO_OF_REDIRECTS`, and either spelt with `_FILE` (any `*_FILE` but `SSL_CERT_FILE`, the row above); a `command` or `entrypoint`, because the image's CMD reads `/config/adguardhome-sync.yaml` when it exists and that file or `--replica-insecure-skip-verify` switches verification off (v0.9.4 `Dockerfile` L52-L53, `internal/config/file.go` L12-L25, `flags.go` L78-L83); and any mount but the pin, whether another volume, `volumes_from`, `configs` or `secrets`. With the sync configured, it fails a `STANDBY_ADGUARD_CERT` that is unset, relative, unreadable, not readable by all (the tool reads it as the image's `USER 1001`, `Dockerfile` L57), holding no PEM certificate, more than one, a CA, carrying a key, or naming anything but `${STANDBY_LAN_IP}`. Expiry is a note there, as are its last 30 days: the sync and both daily `make smoke` runs already fail on it, and a failure would hold up this Pi's `make up`, `restart` and `update`, among them the restart that brings back its AdGuard, and `${DNS_VIP}` with it, before a renewal, for a lapse on the optional standby. It cannot tell a replaced certificate that is still valid from the one the standby serves: only the SHA-256 it prints, against the one the standby's `adguard-setup.sh` printed, does. Its parity check fails a standby checkout that does not publish `REPLICA1_URL`'s port on `${STANDBY_LAN_IP}`, grant it from `${PI_LAN_IP}`, and give it to AdGuard as `port_https`. `make smoke` on both hosts fails from 30 days before expiry. There is no fallback: an expired or replaced certificate fails every sync, loudly, until the new one is copied here, and plain HTTP is refused at three places, `make validate`, this Pi's `standby_forward` and the standby's `forward`. The password still opens only the standby's AdGuard, and `make validate` and every sync refuse it if it equals `ADGUARD_PASSWORD`, because the standby holds it: the Pi's own password never leaves the Pi. On the Pi, both passwords are exposed while each sync runs: they sit in `gw-adguardhome-sync`'s environment as plain text, readable through container inspect, which the socket proxies serve Traefik, Dozzle and Vector, the class `PG_PASS` and `WG_ADMIN_PASSWORD` are in. From v0.9.4 the tool could read both from files instead (`ORIGIN_PASSWORD_FILE`, `REPLICA1_PASSWORD_FILE`); the move kept the configuration as it was, because that puts both on the Pi's disk, readable by the image's uid 1001, behind mounts `make validate` refuses, a decision of its own. Its blast radius is the resolver the LAN uses during a takeover. A change made with it to a section the divergence guard compares, or to the standby's blocklists, fails the next sync rather than being pushed over. Other mirrored settings are silently reverted within 15 minutes, and the standby's query-log and statistics settings are not compared at all, so a change to them persists until someone looks. People reach the UI through `ssh -L`, never across the LAN | Reusing the Pi's password puts the gateway's AdGuard admin on the Zero. `SSL_CERT_FILE` without `SSL_CERT_DIR` reads as pinned and trusts every public root, and `REPLICA1_INSECURE_SKIP_VERIFY`, the `--replica-insecure-skip-verify` flag or `insecureSkipVerify` in a mounted configuration file trusts anyone. Copying this Pi's wildcard certificate and key to the standby "to have a real certificate" puts the key for every `*.${DOMAIN}` name on a lesser box. Pointing the sync back at `http://…:3000` "while the certificate is sorted out" sends the password in clear, if anything still let it through |
| The standby is a **separate repository**, a departure from "versioned as one thing" (§9), and **parity is checked from here** | Decided with the user. The Zero carries none of this tree, none of its secrets and none of its scripts. Everything the two must agree on is compared by this repository's `validate.sh`, against a sibling checkout (`STANDBY_REPO`, default `../selfhost-gateway-failover`, where `git clone` puts it, or `../selfhost-gateway-backup`, the name these documents gave it until 2026-10-03): the AdGuard and Unbound pins; `gateway.conf` against `unbound.conf`, and `dns-health.sh`, byte for byte; `lib.sh`; `render.sh` apart from `VARS` and `is_secret`; keepalived's `vrrp_version`, VRID, `advert_int`, VIP block and scripts, and the priority order docs/07-standby.md §3 sets out: each instance's priority, `preempt_delay` and probe weights, no `nopreempt`, the same scripts tracked, the Pi's handover at −100 and each `unicast_peer` at TTL 255; and the sync's port, which the standby must publish on `STANDBY_LAN_IP`, grant from `PI_LAN_IP` and give to AdGuard's HTTPS as `REPLICA1_URL` names it. Without the checkout it says "not checked", never passes. The standby's own `validate.sh` cannot see this tree, and says so | A drifted `advert_int` is not an error in either node's log. v2 drops an advert whose interval differs (`keepalived/vrrp/vrrp.c:1016-1017`), so the result is two MASTERs. A drifted pin fails every sync. Validating without the sibling checkout reports nothing wrong while both happen |
| The Pi resolves through `${PI_LAN_IP}`, then `${STANDBY_LAN_IP}` while failover is on, then `1.1.1.1`. The standby resolves through itself, then `1.1.1.1`, and never the Pi. **NTP is configured by address** on both | An AdGuard restart on the Pi then costs its own lookups a second rather than every internal name, and it depends on no keepalived state. The public line is load-bearing. Before the stack exists nothing answers locally. After a long power cut, both Unbounds fail DNSSEC against a stale clock — neither board has a real-time clock — until NTP runs, and NTP's server names need DNS. `FallbackNTP=` therefore lists address literals: time.cloudflare.com and time.google.com, resolved 2026-09-26. `timeout:1` keeps the public line out of normal operation. The standby never names the Pi or `${DNS_VIP}`, so it can serve when the Pi is gone. NetworkManager's `dns=none` keeps the file this repository's | Deleting the public line "to fail closed" leaves a Pi that cannot resolve NTP's names after a power cut, whose Unbound then rejects every signed answer. Pointing the standby at `${DNS_VIP}` makes it resolve through itself or through the Pi it exists to outlive |
| The gateway's containers resolve through **`1.1.1.1`, then `9.9.9.9`**, with **`timeout:5 attempts:2`**, from `daemon.json` — never through the Pi's own list above | Unset, Docker's embedded DNS forwards to the host's `resolv.conf` servers — `${PI_LAN_IP}`, `${STANDBY_LAN_IP}`, `1.1.1.1` — from the host's namespace, in order, four seconds each (moby docker-v29.8.1 `daemon/libnetwork/resolver.go` L59, L516; `internal/resolvconf/resolvconf.go` L256-L266). Every container also inherits the host's `options` line, `timeout:1 attempts:1` included (`resolvconf.go` L271-L285). On a fresh install AdGuard runs no DNS server until its wizard is done (AdGuardHome v0.107.80 `internal/home/home.go` L870-L872), and the standby may not exist yet. Docker then spent four seconds on the standby's address before asking `1.1.1.1` (measured), and every client in a container had given up after one. CrowdSec's first start is where it showed: `cscli hub update` asks `version.crowdsec.net`, the entrypoint exits under `set -e`, the LAPI never listens, and `bouncer-setup.sh` refuses. Reproduced on Docker 29.3.1 with a pure-Go client, which failed after 1.0 s with that `i/o timeout`. With the standby present it passed, which is why it went unseen. An override is queried from the container's own namespace (`sandbox_dns_unix.go` L251-L252) and leaves by masquerade like other egress. `timeout:5` outlasts Docker's four seconds per upstream, so a silent first resolver fails over to the second, observed at 4.0 s; with `dns` alone, the inherited one second failed that too. No container needs the `*.${DOMAIN}` rewrite, and Squid, the one consumer meant to use AdGuard, pins it with `dns_nameservers`. So neither Traefik's plugin fetch at every start nor CrowdSec's hub waits on AdGuard, its wizard or the standby any more | Removing the keys brings the failure back on every install without a standby, and ties every container to AdGuard's health at each restart. Pointing `dns` at `127.0.0.1` to reach "our own Unbound" reaches the container's own loopback, because an override is queried from inside the container: observed as SERVFAIL. Dropping `dns-opts` leaves the second resolver unused. The cost is recorded rather than hidden: Cloudflare and Quad9 see the containers' infrastructure lookups — the hub, ACME, the plugin registry — as the host's last-resort line already allowed, and `LOG_REMOTE_URL` must be a public name or an address. A container keeps the resolver settings it was created with, so a changed `daemon.json` needs `docker compose up -d --force-recreate` |
| `host-prep.sh` **merges** its seven keys into `daemon.json`, **refuses an operator's key that contradicts the design**, and restarts Docker only when its own keys change | It used to write a fixed file over whatever was there and restart Docker on every difference. An operator's `data-root`, moved to an SSD, vanished at the next `make reload` (observed against a crafted file), and Docker came back on an empty `/var/lib/docker`: traced, not run, the stack step then fails on missing external networks, and re-running the host step makes empty ones and starts a blank Authentik. Now `userland-proxy`, `live-restore`, `dns`, `dns-opts`, `log-driver`, `log-opts` and, for a dockerd of 28.0 or later, `ip-forward-no-drop` are set, every other key is kept, each owned key that changes is printed, and an unchanged file is not rewritten. It refuses a file that is not a JSON object, and a unit that passes one of those settings as a dockerd flag, since dockerd will not start with both. Each case was run against crafted files: the operator's keys survived, an unchanged file in another key order was left alone, and both refusals left the file untouched. An operator's key that undoes a decision used to be kept as well, and is now refused, named as written with that decision, whether or not the six changed. The merge now runs before anything else in `host-prep.sh` touches Docker, so a refusal leaves the file, the networks and the volumes as they were; it says to restart Docker as well, because a running daemon keeps a key it has already taken up. Refused: `iptables` set to anything but true, under which Docker writes neither DNAT nor masquerade (invariant 11; moby docker-v29.8.1 `daemon/libnetwork/drivers/bridge/bridge_linux.go:197`, and `internal/iptabler/port.go:37-48` and `network.go:48-53` under it); and `ipv6: true`, or `default-network-opts` setting `com.docker.network.enable_ipv6` true for any driver, which every network created without `--ipv6` takes up (`daemon/network.go:320-352`, read with Go's `strconv.ParseBool`; docker/cli v29.6.2 `cli/command/network/create.go:63-67` sends no value without the flag), past a firewall and a bouncer with IPv4 rules alone (§7.2); and a top-level `firewall-backend` other than `iptables`, `null` being unset (the next row). dockerd sets `iptables` and `ipv6` from the top level or from one level inside any object but its flat ones, and pflag's `Set` reads whatever `ParseBool` does not take as true, `null` included, as false; a top-level `true` still wins, since the merge fills only what the file left false (`daemon/config/config.go:86-96`, `504`, `583-592`, `622-633`; pflag v1.0.10 `bool.go:20-24`). Observed in a `docker:29.8.1-dind` container: `{"proxies": {"iptables": false}}`, `{"x": {"iptables": "0"}}`, `{"x": {"iptables": 0}}`, `{"x": {"iptables": "no"}}` and a top-level `"iptables": null` each left no `DOCKER` chain and no masquerade; `{"iptables": true, "x": {"iptables": false}}` kept both; `{"proxies": {"ipv6": true}}` stopped dockerd on `docker0`'s IPv6 setup, as a top-level `"ipv6": true` does on a kernel without IPv6. `host-prep.sh`'s own networks are created with `--ipv6=false`, which discards such a default (`network.go:343-347`; docker/cli `create.go:66-67` sends it only when given): with the default set, the same `create` failed on IPv6 setup without the flag and made `EnableIPv6=false` with it (observed). An existing `gw_*` network with IPv6 is refused, as one on the wrong bridge is. `ip6tables: false`, `ip-forward: false` and `bridge: none` are kept: with IPv6 refused the first has nothing to filter, the sysctl this script writes turns forwarding on whatever Docker does, and `gateway.nft` already records that `docker0` may go. Run in a `python:3.13-slim-trixie` container against crafted files, the whole script with Docker, systemd and the kernel tools stubbed: each refusal left the file, Docker and every network untouched, alone and together beside six keys already correct, and a file of the unusual-but-sound keys merged. `ip-forward-no-drop` is there because dockerd sets iptables' `FORWARD` policy to DROP when it turns forwarding on itself (moby v28.0.0 `libnetwork/drivers/bridge/setup_ip_forwarding.go:36`), as on a fresh install, where it starts before `host-prep.sh`'s sysctl, and nothing sets it back until a reboot. Docker's chain comes after `gateway.nft`'s forward chain, so the DROP took what that chain accepts and no rule of Docker's does, the DMZ's traffic to the internet and the LAN's to the DMZ: in a network namespace with the rendered ruleset, a DMZ host's traffic to the internet and a LAN host's to the DMZ passed at ACCEPT and were dropped at DROP, and a DMZ host's to the LAN was dropped at both. The key came in 28.0 and is absent at v27.5.1, and dockerd refuses to start on a key it does not know, so an older one is not given it. A DROP already set is put back to ACCEPT, the state a reboot leaves, by `dmz-setup.sh` once the ruleset it loads is kept, never on its revert, so the ACCEPT never stands without `gateway.nft`'s forward chain in front of it; the firewall step of `make reload` counts a DROP as a ruleset not yet current and runs, and `make smoke` run as root fails one | Writing the file whole again discards the operator's keys silently. Merging inside `log-opts` instead would keep options for a driver this gateway replaces, which dockerd may refuse. Keeping a contradicting key restarts Docker into a gateway that publishes nothing, or hands the containers IPv6 that nothing filters. Without `ip-forward-no-drop` and the reset, a fresh install's DMZ reaches no internet, and the LAN no DMZ host, until its first reboot |
| The Pi runs Docker's **iptables firewall backend through iptables-nft**, and `host-prep.sh` **refuses any other** | `gateway.nft`, `dmz-setup.sh`'s revert and `nftables.service`'s stop were written and run beside Docker's rules in its own iptables-nft tables, behind this host's `forward` chain at `filter - 10` (invariant 9; docs/02-networking.md, "Interaction with Docker"). moby docker-v29.8.1 takes the backend from `firewall-backend`, `iptables` or `nftables`, and without one uses iptables (`daemon/config/config_linux.go:305-311`, `daemon/libnetwork/firewall_linux.go:15-28`); the nftables backend has no `DOCKER-USER` (`firewall_linux.go:37-40`). `docker info` reports it as `FirewallBackend.Driver`, `iptables` or `nftables`, with `+firewalld` appended while firewalld runs (`daemon/libnetwork/controller_linux.go:18-29`), observed as `iptables` on 29.6.2. The nftables backend came in 28.2, behind dockerd's `DOCKER_FIREWALL_BACKEND=nftables` environment variable (moby v28.2.0 and v28.5.2 `libnetwork/firewall_linux.go:19-21`; nothing calls `nftables.Enable` in v28.1.1), reported as `nftables` from the first (v28.2.0 `libnetwork/controller_linux.go:19-21`), and became the `firewall-backend` key in 29, which Docker's documentation calls experimental, introduced in 29.0.0 (docker/docs `content/manuals/engine/network/firewall-nftables.md`, read from `main` on 2026-10-03). A daemon asked at an API older than 1.49 reports no backend (`daemon/server/router/system/system_routes.go:99-101`; asked at 1.48, the template fails on a nil pointer, observed), so a silent engine passes only before 28.2, and a later one is refused as unverifiable. dockerd looks `ip6tables` up apart from `iptables` and, unless `ip6tables` is turned off, writes IPv6 chains too, `DOCKER-USER` among them (`daemon/libnetwork/iptables/iptables.go:68-84`, `daemon/command/config_unix.go:25`, `controller_linux.go:44-53`); with it off it runs no `ip6tables` at all (`daemon/libnetwork/drivers/bridge/bridge_linux.go:198`): a `docker:29.8.1-dind` starting and making one network called it 65 times by default, and not once with `"ip6tables": false`, `null`, or `false` or `"no"` one level down (observed). Debian installs each as an alternative of its own (iptables 1.8.11-2 `debian/iptables.postinst:6-21`, read from Ubuntu's 1.8.11-2ubuntu1, whose remaining changes from Debian's leave it alone; trixie's own package could not be read from here). `-V` prints `iptables v1.8.11 (nf_tables)` or `(legacy)`, and `ip6tables` likewise (iptables 1.8.11 `iptables/xtables.c:90`, `iptables.c:89`, `ip6tables.c:92`, `xtables-standalone.c:111-119`, `xshared.c:1842-1844`; observed in Alpine's builds). `host-prep.sh` now asserts what the standby's does, and `ip6tables` besides. It refuses a `daemon.json` `firewall-backend` other than `iptables` with the merge's other contradicting keys; then, from the running daemon and before it creates a network, a backend reported as anything but plain `iptables`, `iptables+firewalld` included, an engine of 28.2 or later that reports none, and an `iptables` that is not the nf_tables build, or an `ip6tables` while `daemon.json` leaves it on, each with the commands that put it right. `ip6tables` is read as the merge reads `iptables`, and is taken as on where its settings disagree, since Go's map order then picks one (`daemon/config/config.go:622-633`; `false` at the top level and `true` one level down gave 65 calls in five starts of six, and none in the sixth, observed). Each case was run in a `python:3.13-slim-trixie` container, the whole script with crafted `docker info`, `docker version`, `iptables -V` and `ip6tables -V` output, and with `ip6tables` off by each reading beside a legacy `ip6tables` | The nftables backend moves Docker's rules into `ip docker-bridges` and drops `DOCKER-USER`, and iptables-legacy takes them out of `nft list ruleset` altogether; either changes what the firewall step was proven beside, and before this nothing on the Pi said so (§7.24). Taking a silent `docker info` as iptables passes an engine nobody checked |
| The standby carries **lean blocklists of its own**, about 320,000 rules, and owns them | AdGuard v0.107.80 builds a second filter engine beside the first on every refresh and every filtering write (`internal/filtering/filtering.go` L748-L777; the callers at `http.go` L170, L255, L337, L363 and L489). The fix, AdGuardHome PR #8498, is unmerged. At 2.1 million rules, that PR measured 273 MiB steady and 830–880 MiB at the rebuild peak, and issue #8491 is the same list OOM-killing a 1 GB router. The Pi's set includes HaGeZi TIF, 2.29 million rules on 2026-09-25, and HaGeZi's own README asks at least 2 GB of AdGuard for it. The standby runs HaGeZi's low-memory recipe, Pro mini with TIF mini, plus the bypass list, with AdGuard's default filter switched off (enabled by default: `internal/home/config.go` L551-L561). It sets `GOGC` 20, and a 300 MB memory limit with no swap. Its smoke test fails above 380,000 rules. `FEATURES_FILTERS_BLACKLIST: "false"` keeps the Pi's lists off it. Filtering during a takeover is therefore narrower than the Pi's, which is the second reason the standby is never advertised beside `${DNS_VIP}` | Mirroring blocklists, or copying this `filters.tsv` there, OOM-kills the standby's AdGuard at its first refresh — which may well come during a takeover, when it is the LAN's only resolver |
| Dozzle reads the media VM **through Dozzle's agent** there, named in **`DOZZLE_REMOTE_AGENTS`**, on **this deployment's own pair**: made by `scripts/dozzle-pair.sh` into `.env` as `DOZZLE_AGENT_CERT` and `DOZZLE_AGENT_KEY`, copied into the VM's `.env`, and **bound into Dozzle as root's files** from `/etc/selfhost-gateway/dozzle-pair/`, which `host-prep.sh` writes, **never its environment** | Asked for by the owner on 2026-10-17. Hub and agent authenticate each other with one pair, each presenting it and trusting its certificate alone (`internal/agentcerts/certs.go`, `container/agent/server.go:654-682` and `client.go` at v11.3.4), so the pair is the credential; unset, Dozzle presents the pair built into every copy of its image (`cli/certs.go`), which anyone holds. Run with Dozzle v11.3.2 on both ends, an `openssl`-made Ed25519 pair, as `dozzle-pair.sh` makes it (§7g): the hub listed the agent's containers and streamed, charted and inspected them; `/dozzle healthcheck` in agent mode, an RPC to itself over the pair, passed; a client holding no certificate got the alert "certificate required", one holding another pair "unknown ca", and `agent-test` with the image's own pair or another was refused. `DOZZLE_REMOTE_HOST`, a remote Docker API, offers no credential and every call Docker serves; it stays for a host that cannot run an agent. The pair lives in `.env` because the backup carries it encrypted; in Dozzle's environment the key would be read by Traefik and Vector through container inspect, so `host-prep.sh` writes it out, root's, the key 0600, by a rename and only when it differs, and removes it from a `.env` without one. The directory is bound with `create_host_path: false`, so a Pi `host-prep.sh` never ran on fails at `up` rather than handing Docker an empty directory; without the pair in it, Dozzle presents its image's pair, which no agent here accepts. A new pair changes Dozzle's `selfhost.dozzle-pair` label, its certificate, so the next `up` recreates it to read the new files. The agent does whatever a hub holding the pair asks, writes included, and checks nothing (`container/agent/server.go:330-558` at v11.3.4, which from v11.3.3 logs each call that changes a container as an `agent audit` line with the caller's address and certificate hash, and refuses none), so its own repository puts it behind a socket proxy that refuses every write, which held against a hub with actions and the shell on (selfhost-media AGENTS.md section 5). `make validate` holds the pair to what Dozzle asks of it, a certificate and its key authenticating each other both ways, as hub and as agent, and valid by the host's clock, which it tests first, notes it within 60 days of its end, holds Dozzle's mount, paths and label and its shell and actions at `"false"`, refuses `DOZZLE_CERT_PEM` and `DOZZLE_KEY_PEM`, holds each entry of `DOZZLE_REMOTE_AGENTS` to characters Go's CSV reading, Python's and `smoke.sh` take alike, and, with the media checkout beside, fails an agent running there that `DOZZLE_REMOTE_AGENTS` does not name, one named that does not run, its port without a port monitor keyed by its service, and, while it runs, a pair that differs and a release other than this Dozzle's; `make smoke` holds the pair's files to `.env` and Dozzle's label to both, and runs `agent-test` from inside `gw-dozzle`, at Info, for each agent named | Leaving the pair unset leaves every agent to anyone holding Dozzle's image. The pair in Dozzle's environment is Traefik's and Vector's. An agent named here and not running is dialled and warned of every few seconds; one running and not named is a host nobody sees; a release apart from the hub's shows only as outdated, while an RPC either adds is one the other lacks. One pair serves every agent, so whoever holds one agent VM's `.env`, or is root there, reads every other agent's containers |
| Dozzle is **kept apart**: on **`gw_logs`**, `internal`, with **Traefik and Uptime Kuma alone**, and on **`gw_dozzle`**, alone, which `gateway.nft` narrows to **the VMs on 7007 and 2375**; it reads Docker through **`dozzle-socket-proxy`**, with no network, on a policy of reads alone | Decided on 2026-10-17, when the owner chose to isolate it over recording the exposure (§7.41). Dozzle asks no one to sign in (`none`), so Traefik's `chain-admin` was its whole authentication, and every container beside it on `gw_edge` and `gw_socket` (Squid, AdGuard, Authentik's server, Vector, Homepage, security.txt and the shared proxy) reached its port directly: every container's logs here and on the media VM, notification rules its agents run, and Dozzle Cloud linking. Now it shares `gw_logs` with Traefik, whose route reaches it, and Kuma, whose monitor does. `gw_logs` is internal, so it is nobody's way out or default route: Docker 29.8.2 took a container's default route from the lexically first network that is not internal, whatever the order of attachment (observed), and an internal one is never it. `gw_dozzle` is not internal, since Dozzle dials its agents, and holds Dozzle alone; `gateway.nft` lets it reach `${VM_MEDIA_HOST}`, `${VM_APPS_HOST}` and `${VM_PERSONAL_HOST}` on 7007 and 2375 and drops the rest: no internet, so no Cloud and no notification out, no other LAN host, and no DNS, since every address it dials is written out. Its output chain drops this host's own traffic to Dozzle's port on either bridge: wg-easy, in the host's namespace, and any local account would otherwise open it at Dozzle's address, past Docker's isolation, which covers forwarded traffic alone. `dozzle-socket-proxy` is the dashboard proxy's pattern: docker-socket-proxy's image running this repository's whole policy, `config/static/socket-proxy/dozzle.cfg`, whose rules are selfhost-media's agent policy, with no network, answering on `gw_dozzle_socket`, which Dozzle mounts read-only: the list, a container's `json`, `logs` and `stats`, events, ping, version and info, and 403 for every write and every other read. The shared proxy then serves Traefik and Vector alone, which call `_ping`, `version`, `events`, the list and a container's `json` and `logs` (read from source in the socket proxy's row, and observed through it at `info`, §7h), so `INFO` is 0 and its block keeps no `stats`. Homepage's Dozzle tile shows no status, Homepage being on `gw_edge` alone, and its tile in Containers shows Dozzle's health. `make validate` fails any other service on either network, Dozzle on any other, `gw_logs` not internal or `gw_dozzle` internal, Dozzle's `DOCKER_HOST`, socket mount or Traefik network otherwise, every departure from the proxy's shape and policy, an agent or remote host anywhere but a VM's address on 7007 or 2375, `gateway.nft` letting `gw-dozzle` reach anything else or not those, or this host reach Dozzle's port, an Uptime Kuma monitor or Homepage status asking a container on no network it shares, and `INFO` or `stats` back on the shared proxy; `make smoke` has throwaway containers on `gw_edge` and `gw_socket` ask for Dozzle by name and at its address, which must fail, and asks the proxy's socket for each read and each refusal | Putting Dozzle back on `gw_edge` or `gw_socket` hands every container there every log again, and any other container on `gw_logs` does the same. `gw_logs` made without `internal` would be a way out its members are not narrowed on: `gateway.nft` accepts what `gw-logs` sends as it does `gw-edge`'s, and only the order Docker picks a default route by would keep Dozzle's own traffic on `gw-dozzle`. Widening `gw-dozzle` past the VMs' 7007 and 2375 gives whoever reaches Dozzle the internet, Dozzle Cloud with it. An agent on the standby or on Proxmox needs a rule here first, which `make validate` says. A VM's remote-host proxy copied from the Pi's template must put `stats` back in its block for Dozzle |
| **No Grafana and no Loki**, on the Pi or on a VM: Dozzle is the live view of the Pi's containers and, through its agent, the media VM's (the row on it), Vector the Pi's archive, Uptime Kuma, the heartbeat and `make smoke` the alerting, and Proxmox's own graphs each guest's load | Weighed on 2026-10-17, when the owner asked whether either is essential. Neither is. What they would add is a query over weeks of every host's logs at once, dashboards over metrics nothing here collects, and alerts on what a log line says. What the household needs of its logs is why something failed, now: Dozzle shows that across the Pi and the media VM, over each container's last 30 MB (`json-file`, 10 MB three times, on every host), and the archive keeps the Pi's history, where the parsers that face the internet run. Measured, not estimated (§7g): Loki 3.7.8 as a single binary on its own filesystem store, Grafana 13.2.4 with Loki as its source, and Alloy v1.20.1 shipping every container's logs on the test host held 89, 203 and 63 MiB after nearly ten minutes, 15,000 lines and three queries through Grafana, about 355 MiB before any retention builds up, and their images take 3.1 GB, Grafana's alone 1.94 GB. Neither host has that to give: the Proxmox host's 16 GB is promised past its total already, ballooning and KSM making up the difference (docs/08-proxmox.md §10), and the media VM's 6 GiB is pinned by its card, which is why Tdarr and IPTV are off there; the Pi carries Authentik's ~2 GB beside CrowdSec and AdGuard's lists (README, "Sizing and alternatives"). Both would also be a web UI with logins of its own to put behind Authentik, and a pipeline that moves: Promtail reached its end of life on 2 March 2026 and its users must move to Alloy (Loki's `docs/sources/send-data/promtail/_index.md`). Grafana Cloud's free tier, fed by Vector's off-box sink, was not taken either: every log line would leave the house, to be kept by a third party | Run on today's host they take memory from guests that have none spare, or on the Pi from Authentik. What would change this is 32 GB in the host, the cheaper fix docs/08-proxmox.md §10 already names, with a need to search past days of the VMs' logs or to alert on a log line. Then Loki and Grafana go on a VM of their own, about 1.5 GiB, Grafana on `chain-admin` and signing in through Authentik's OpenID; the Pi feeds Loki through Vector's own `loki` sink, so nothing new runs on it, and each VM through an Alloy of its own; Dozzle stays the live view |

---

## 6. Conventions

- **Stacks**: one file per concern in `stacks/`, merged by `include:` in
  `compose.yaml`. Relative paths inside them resolve from `stacks/`, hence
  `../config/...`.
- **Naming**: containers `gw-*`, networks and volumes `gw_*`.
- **A check must be able to fail.** Before adding one, state what would make it
  report a failure and confirm that situation is reachable. Three have shipped
  here that could not: `nft list set inet crowdsec …` naming a table family that
  never existed; a certificate check that globbed only the rendered directory
  and was blind to Compose labels; and `curl -w '%{http_code}' … || echo 000`,
  which captures `000000`, because curl writes its own `000` *and* exits
  non-zero — leaving every `== "000"` branch unreachable and a dead Traefik
  reported as healthy. A check quoted as evidence that cannot detect its own
  failure is worse than no check. A check that could not run must say so and
  must not count as a pass.
- **A diagram is an artefact, held to the same standard as a check.** The
  documentation's mermaid blocks are drawn from the configuration, not from
  memory: every node and edge label names something that exists in this tree —
  a container, network, chain, middleware, router, nftables table, systemd unit
  or `.env` variable — spelled the way the file spells it. A diagram that shows
  a plausible-but-absent name is the same defect as a check that cannot fail,
  and worse, because a picture is believed faster than prose. Three rules
  follow. Draw the *mechanism*, never a markdown table that already says it
  better. Never blur ENFORCED into ADVERTISED — the deployment's most-corrected
  misreadings (WireGuard as household-wide, AdGuard as enforced on the LAN) are
  exactly the shapes a box-and-arrow drawing flattens into. And use no hardcoded
  colours: GitHub renders in both themes, and a `fill:#fff` is chosen while
  looking at one of them. `make validate` checks the diagram type, the variable
  names and the colours; it cannot check that a diagram parses or is legible, so
  render one before shipping it — several of these were redrawn only after a
  render showed edges that read as a chain, or labels overlapping each other.
- **Third-party option names** are verified against the pinned version's own
  documentation, not from memory. Every option in `crowdsec.yaml.tmpl` was
  checked against the plugin's v1.8.1 source, every Vector key against 0.61,
  every Dozzle key against v11.4.1's `internal/cli/args.go`, the CrowdSec agent's against
  v1.8.2, Authentik's forward-auth surface against 2026.8.5, every Unbound
  option against 1.26.2, where the image's own `unbound-checkconf` passes the file,
  every Squid directive against `cf.data.pre` at `SQUID_7_2`, every wg-easy
  key against 15.5.0's `config.ts` and `sqlite.ts`, every keepalived option in
  both repositories' templates against keepalived 2.3.3's source and man page
  (Debian trixie ships 1:2.3.3-1; the package itself could not be read, so run
  `keepalived -v` on the target), with the gateway's template also run under
  2.2.7, bookworm's, built from its tag (§5), every adguardhome-sync variable
  against v0.9.6's source, its trust store against Go 1.27.3's `crypto/x509`,
  every AdGuard API call the scripts make against v0.107.80's handlers and
  `openapi.yaml`, every key of the host bouncer's template against
  crowdsec-firewall-bouncer v0.0.36 and go-cs-bouncer v0.0.21, which
  `make validate` now holds it to, while `make smoke` fails an installed
  release other than v0.0.36 or v0.0.38, the logrotate stanza against
  logrotate 3.22.0, trixie's, every favonia/cloudflare-ddns setting against
  1.18.0's source and a Cloudflare API stand-in, and every Traefik static and
  dynamic option against v3.7.17, run as well as read; an option the software
  silently ignores is indistinguishable from one that works — which is how a
  Redis container ran here for a version of Authentik that had stopped using
  one.
- **Pinning**: every image has an explicit tag, which `make check-tags` fails
  without, and it reports drift against the registries — across tag shapes as
  well as within one, and with every `stacks/` image required to publish
  linux/arm64, because two pins read as current for a year while they were
  not: the socket proxy's `0.3`,
  whose upstream had moved to `v`-prefixed tags, and `mvance/unbound`, which had
  stopped publishing and had never published for the Pi. A tag that names only a
  line counts once that line has a release — selfhost-personal found Valkey's
  `9.2-alpine` to be a release candidate. A registry that could
  not be asked is counted, not passed over. Pins held back on purpose are listed in the
  script with their reason, next to the pin in the stack file, and in §5, so
  the check reports "current or deliberately held" rather than a standing list
  of things to ignore. Pinning covers images: CrowdSec's hub content moves
  under a tag `make check-tags` reports as current (§5), and the host bouncer's
  package is whatever apt serves (docs/03-security.md). `--min-age DAYS`
  counts a newer release only once its registry dates it that old, reporting
  a younger one as waiting (`~`) instead, and `--json` prints the same as one
  document; the admin dashboard's Updates group asks every repository's
  check for three days (§5).
  **A `stacks/dns.yaml` bump is incomplete without the standby repository.**
  The AdGuard and Unbound tags live in `selfhost-gateway-failover`'s
  `compose.yaml` too, and move there first, then here, in the same sitting
  (docs/07-standby.md §9.4). Every sync in between fails on the version
  difference, and `make validate` compares the two pins whenever the sibling
  checkout is present. The same goes for anything else the parity check reads:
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
  no stale configuration behind. An optional long-running service sits behind
  a Compose profile that `.env`'s `COMPOSE_PROFILES` names together with its
  variables, `validate.sh` refusing one without the other, and the stack step
  removes its container when the profile is cleared, which Compose does not.

### Workflow for any change

```bash
make validate          # variables, rendering, Compose, YAML, nftables, invariants
make render            # re-render config after touching a template
make up
make logs
make drill             # prove the newest backup still restores
```

`make validate` is the gate, and `make up`, `render`, `restart`, `update` and
`schedule` each run it first. It renders every template with the real values,
parses the result, and enforces invariants 2, 3, 4, 5, 7, 9 and 11 to 15,
16 for each sibling checkout it can see, and the socket proxy's half of 1,
mechanically. It is not a formality: the drift check it originally shipped
with was broken, so the suite had never passed and `make up` was unreachable.
Run it with every sibling beside this checkout, or named, for any change one
of them reads:

```bash
MEDIA_REPO=../selfhost-media APPS_REPO=../selfhost-apps \
  PERSONAL_REPO=../selfhost-personal STANDBY_REPO=../selfhost-gateway-failover \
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
where the VM has none yet, the tile go in with it, and a new VM is a
`VM_*_HOST` in `.env.example`, `render.sh`, `stacks/core.yaml`, the `vms`
array, `dmz-setup.sh`'s loop, `gateway.nft`'s drop and `recovery-refused`
all at once (invariant 15).

Firewall changes go through `scripts/dmz-setup.sh`, which snapshots the
gateway's two tables and **auto-reverts after 120 seconds** unless confirmed.
Never apply nftables changes to this host by any other route; it is remote and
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
that need root escalate individually, so `docker compose` never runs as root.
Adding a script under `scripts/` without either wiring it into setup.sh or
listing it in validate.sh's `outside` array fails validation — a step nobody
runs is worse than no step.

---

## 7. Known gaps and the path to done

1. ~~**`forward` chain hardening.** The `br-*` wildcard accepts are broad;
   narrowing them to specific bridge names would be stricter but must be
   re-derived whenever a network is added.~~ **Done** — see §5. The objection
   was the right one and is answered by not deriving the names at all: each
   network pins its bridge with `com.docker.network.bridge.name`, so the name
   is a declared fact in `host-prep.sh` that `validate.sh` compares against
   `gateway.nft`, the way invariant 4 handles every other two-place value.
   Closing the set first required `config-render` to stop taking Compose's
   default network, an unpinned bridge nobody had noticed. What is still
   broad: `docker0` is accepted, deliberately — one named interface, not a
   pattern, and where an ad-hoc `docker run` lands. Nothing in this deployment
   uses it. The media VM's `iifname "br-*"` went with `vms/media/`:
   selfhost-media declares its five networks, pins their bridge names the same
   way, and drops every other bridge in `forward`.
2. **IPv6 stays off end to end, by decision** — see §5's IPv6 row. It is
   disabled everywhere (`do-ip6: no` in Unbound, no IPv6 rules in nftables,
   `ipv6.enabled: false` in the bouncer), and no IPv6 ruleset is written. A
   v4-only policy on a dual-stack host is an open door, so turning it on is
   the project that row describes, not a setting. What remains is accepted:
   off is a router setting no file here renders, and a firmware update or an
   ISP change can turn it on. The Pi cannot see that happen, because it
   ignores the router's advertisements and its input chain drops them;
   `client-check.sh` fails an IPv6 resolver on a client (§7.18), and between
   its runs devices hold a path nothing here polices. The Pi itself used to
   forward IPv6, by a `host-prep.sh` sysctl that nothing needed. It no longer
   does, and `make smoke` fails a kernel that does.
   `host-prep.sh` also creates its networks with `--ipv6=false`, refuses one
   that has IPv6, and refuses a `daemon.json` that would give Docker's
   networks IPv6, by `ipv6` or by `default-network-opts`, with this reason.
3. ~~**Second DNS resolver.** AdGuard is a single point of failure for the whole
   LAN. A secondary on the Proxmox host, with the router advertising both,
   would remove it.~~ **Closed, in a different shape, and optional** — see §5
   and docs/07-standby.md. A Pi Zero 2 W running `selfhost-gateway-failover`
   takes `${DNS_VIP}`, the one address the router advertises, whenever this
   Pi's AdGuard, Unbound or clock fail, and reports that it has. The shape
   proposed here was rejected on both counts: two advertised resolvers, and a
   VM on Proxmox (§5). What remains open:
   - while `DNS_VIP` and `STANDBY_LAN_IP` are empty, as `.env.example` ships
     them, none of this exists and AdGuard is the single point of failure
     this item described;
   - it covers DNS and ad-blocking only;
   - the static consumers — DMZ hosts, VPN peers, Squid — stay on
     `${PI_LAN_IP}` by decision;
   - filtering during a takeover is the standby's lean set, not the Pi's;
   - a power cut that takes both boxes, the router, and the switch between
     them are single points of failure still;
   - a device that ignores DHCP gains nothing;
   - none of it has run on hardware, which docs/07-standby.md §11 is the
     checklist for.
4. **Closed, if configured: the backup can now leave the device.**
   `scripts/backup-push.sh` and `gateway-backup-push.timer` encrypt each
   night's backup to `BACKUP_AGE_RECIPIENT` and `rclone copyto` it to
   `BACKUP_OFFBOX_REMOTE` at 03:45. Guarded per §6: with either variable unset
   the timer is not installed and is removed if it was, and `make validate`
   fails the half-configured state rather than letting the operator believe
   there is a copy off the device. What is still open: the *remote* copy is
   never verified end to end. The drill verifies the local generation, and the
   push checks the uploaded object's size, but nothing decrypts and replays
   what is actually on the far side — that needs somewhere to do it, and doing
   it on the Pi would put the private key back on the machine the copy exists
   to survive. Nor is its origin established: age to a public recipient says
   nothing about who encrypted, and `SHA256SUMS` travels inside the envelope,
   so a drill of a fetched object proves it restores, not that this Pi wrote
   it. After a compromise, restore a generation older than it, through the
   provider's versions. The drill and the restore treat every value a backup
   supplies as data, so a forged one fails them rather than running anything.
   Nothing here backs up the router or the access point either; that is §7.14.
5. **Partly closed: set `ALERT_URL` and failures are reported.**
   `scripts/alert.sh`, wired by `OnFailure=` onto the backup, the drill and the
   new daily smoke test, sends the unit name, its result and the age of the
   newest backup — never log output, which carries tokens and addresses. The
   drill alerts on the first failure because the next signal is a week away;
   the smoke test holds one failure and reports the second, because it
   legitimately fails until the post-install wizards are done and a check that
   cries wolf on every fresh install gets ignored. Its Uptime Kuma push
   monitor waits two days for the same reason, as does the off-box push's,
   which `alert.sh` holds too; at one day each paged for the run it held, two
   hours after holding it. The log prune deliberately
   does not alert: a failed prune costs disk slowly and shows in the archive.
   Unset `ALERT_URL` is a valid state and `make validate` says so rather than
   staying quiet about it.
6. **Closed: two accepted by decision, two answered and fixed.** (a)
   ~~the Authentik container log has no CrowdSec parser in the official hub,
   so IdP brute force produces no decisions — a third-party hub author would
   fix it, which is a supply-chain choice for the operator to make~~
   **Accepted by decision** — see §5's Authentik-parser row. The hub's parser
   is a third-party author's: the community `firix/authentik` (parser
   `firix/authentik-logs`, scenarios `firix/authentik-bf` and
   `-bf_user-enum`, in the hub since 2023-10), which reads a
   `type: authentik` stream; run against 2026.8.3 and v1.8.1, it parsed the
   server's `login_failed` lines and banned after six. It keys on the event's
   `client_ip`, and no source outside the whitelist reaches Authentik, the
   DMZ included, so it could ban no one (run: no decision for LAN, VPN or
   bridge addresses, a ban for a DMZ one as the control). The exception was
   selfhost-media's LDAP outpost, which names whoever binds: a media-VM
   container, reaching the Pi only as `${VM_MEDIA_HOST}`, so neither bouncer
   could act on its ban. Authorship is no boundary either:
   `crowdsecurity/base-http-scenarios` already installs `ltsich/http-w00tw00t`,
   and `http-generic-bf.yaml` defines `LePresidente/http-generic-401-bf` and
   `-403-bf`. IdP brute force produces no decision, and the second factor is
   the control; (b) ~~CrowdSec's own SQLite database is
   archived hot with no quiescing, so a torn copy would pass the drill, unlike
   Postgres which is dumped.~~ **Answered and fixed** — see §5. It was true and
   worse than stated: the database is in rollback-journal mode, and five of six
   plain copies taken under a write load would not open at all. `crowdsec.db*`
   is now excluded from the tar and snapshotted through SQLite's backup API,
   the `MANIFEST` records it, the drill asserts `integrity_check`,
   `foreign_key_check` and the four tables, and it separately asserts the
   archive has *stopped* carrying a hot copy. A backup taken before this has no
   `crowdsec_db=` line and the drill now fails it by name; (c) ~~every Traefik router declares its own `tls`
   block, which may request per-host certificates.~~ **Answered and fixed** —
   see §5. It was true: `applyModel` copies an entrypoint's `http.tls` onto a
   router only when the router has none, so each router's own block discarded
   the entrypoint's `domains` and ACME derived the domain from the `Host()`
   rule. Still verify `acme.json` after first issuance, and see §5 for what to
   expect in it; (d) SSH brute force against the Pi produces no decision, and
   nothing reads `auth.log`. Only `@trusted_admin` reaches sshd and every
   address in it is whitelisted, and making those ranges bannable for SSH
   would let a mistyped password cut the operator off the recovery path (§5).
   sshd's own settings are the control, and a failed login is in the journal
   alone. **Accepted by decision**, with (a), in the same row: `input` drops
   the DMZ before sshd, so no source a decision could name reaches it.
7. ~~**An adversarial audit left 34 findings unverified.** A nine-dimension audit
   confirmed 14 defects (all fixed) and refuted 3, but its verification stage
   was cut short by a session limit, so 34 candidate findings have no verdict
   either way. They cluster on the CrowdSec plugin options
   (`updateMaxFailure: "0"` possibly failing closed, the AppSec body limit,
   `crowdsecAppsecUnreachableBlock`), the Authentik acquisition having no
   parser and several documentation claims. Two are struck: the logrotate
   item does not describe this stanza, which rotates daily and uses neither
   `size` nor `maxsize` (`scripts/schedule.sh`, audited in §7.8), and
   Vector's fingerprinting was confirmed and fixed (see §5). Each is a specific,
   checkable assertion — work through them rather than re-running a broad audit.~~
   **Closed, by re-deriving the list by cluster**, since the 34 were never
   committed. The three clusters became 80 specific candidates: 29 on the
   plugin's options, 29 on the CrowdSec agent and the Authentik acquisition,
   and 22 on the documentation's claims. Each was given a verdict by a second
   agent against the pinned source and, for most, a run of the pinned images:
   **58 confirmed, 21 refuted and 1 unverified**, one entry each under
   "Third pass" in §7a. Every confirmed one is fixed or recorded where its
   entry says; the LDAP outpost's second factor is answered by the outpost's
   retirement (PLAN.md M3, D5). Of the options named above, `updateMaxFailure`
   was already `"-1"`, the AppSec body limit is now 65536 (both §5), and
   `crowdsecAppsecUnreachableBlock: "false"` was refuted as a defect: every
   caller AppSec inspects is refused by `lan-only` anyway. The Authentik
   acquisition's premise was wrong (§7.6 (a)). The unverified one is whether
   a DMZ host can hold AppSec's one runner (`routines` is unset in
   `acquis.yaml`, so 1: v1.8.1 `pkg/acquisition/modules/appsec/config.go:85-86`)
   until the plugin's 10 s timeout passes other requests uninspected; with the
   64 KiB body cap and `lan-only` after it, the cost would be a missed ban, not
   a backend reached. It needs the Pi: from a DMZ host, hold 50 parallel
   64 KiB POSTs to `https://auth.${DOMAIN}` and meanwhile send one request
   carrying a virtual-patching payload; `cscli alerts list` must then show its
   `appsec` alert. If it does not, set `routines` in `acquis.yaml` and repeat.
   Then `cscli decisions delete --ip` the DMZ host, which the test bans.
8. **The rendered options have been audited against the pinned versions, and
   the audit is only half-verified.** Five surfaces were checked against each
   project's own source at its pinned tag — Squid, Vector, the CrowdSec plugin,
   Traefik and the CrowdSec agent; the agent, Dozzle, Authentik, Traefik, the
   plugin and Vector were re-verified at CrowdSec v1.8.1, v11.3.4, 2026.8.5,
   v3.7.16, plugin v1.8.1 and 0.60.0 when those pins moved (§7j), Dozzle
   again at v11.3.5 (§7q), the agent, Dozzle and Vector at v1.8.2, v11.4.0
   and 0.61.0 (§7t), Traefik at v3.7.17 (§7u), and Dozzle at v11.4.1 (§7w);
   `check-tags.sh` watches each for its next stable release.
   Three findings were confirmed against
   primary source and fixed: `crowdsecLapiKeyFile` exists (see §5),
   `dns_v4_first` is `TYPE: obsolete` in Squid 6.6, and Vector's default
   fingerprinting is `checksum`. The host surface is now audited as well:
   crowdsec-firewall-bouncer v0.0.36, what packagecloud's `any` index serves
   (§8), with go-cs-bouncer v0.0.21 and go-cs-lib v0.0.25 (v0.0.38, tagged
   2026-09-17, differs only in its iptables and pf backends), its systemd unit
   and maintainer scripts, and logrotate 3.22.0, trixie's 3.22.0-1, with the
   unit it ships. Each was read at its tag; the bouncer was also built and run
   in a network namespace against a stand-in LAPI, and the stanza run by
   trixie's logrotate against Traefik v3.7.13. Every key in the bouncer's
   template is one it reads, and `validate.sh` now fails one it does not;
   nothing pins the release apt installs, so `smoke.sh` fails any but v0.0.36
   and v0.0.38, the cue to read the next before that key check is trusted
   again; the table, chains, sets, priority and drop are as `smoke.sh` and the
   docs expect; every directive in the stanza does what it is there for, and
   Traefik reopens its log on `USR1` (§5, the rotation row). Fixed:
   `validate.sh` refuses a `$` in either bouncer key: Compose interpolates it
   and `bouncer-setup.sh` registers it literally, which leaves Traefik holding
   a key the LAPI refuses, and the host bouncer expands its own again from its
   environment (`csstring.StrictExpand`, run); `bouncer-setup.sh` keeps its
   configuration through dpkg's conffile question, which without a terminal
   failed the install outright (dpkg 1.22.22, run), and refuses a
   `crowdsec-firewall-bouncer.yaml.local` beside the rendered file, which would
   override any key in it (`cfg.MergedConfig`), as `make smoke` fails one (§7a,
   agent-26); and the comments and docs that said a flush lasts until the
   bouncer's next refresh, that priority −20 is what makes a ban hold (a drop
   in any base chain is final and an accept is not, `nf_hook_slow` in the
   kernel's `net/netfilter/core.c`), and that `copytruncate` leaves a sparse
   file. Recorded rather than fixed: a range decision is enforced at its first
   address alone, which the host bouncer drops, because the Traefik plugin
   matches exact addresses only (v1.7.1, run; plugin v1.8.1 `bouncer.go:387`,
   read), and a v6 one not at all while IPv6 is off; a bouncer that starts while
   the LAPI is down exits, and holds no table until it answers; and `-t` run by
   hand removes the live table, and an upgrade stops the bouncer, which a
   conffile prompt answered Y leaves stopped (§8). Not run: the postrotate's
   docker CLI under the logrotate unit's `MemoryDenyWriteExecute` and
   `RestrictNamespaces`, for want of systemd here; its `logger` reaches the
   journal through the `/dev/log` link systemd 257 makes in a private `/dev`
   (`mount_private_dev`). §7a's Third pass took the host surface up as well: the
   bouncer's sets, restarts and dropped replies against cs-firewall-bouncer
   v0.0.36 (agent-03, agent-12, agent-27, docs-03), its `.yaml.local` against
   go-cs-lib v0.0.25 (agent-26), and the rotation window against logrotate
   3.22.0 (agent-15), each read at the tag and most run. Unbound was audited
   only as far as its own `unbound-checkconf` at 1.26.2 goes. Of the Third
   pass's 80 entries, 79 carry a second agent's verdict and are established;
   agent-17's verifier did not finish, and it stays unverified until the Pi test
   in §7.7 is run. The independent re-check of the items above them in §7a did
   not run, so those are reported rather than established. First bring-up should
   still read the logs of Traefik, Squid and Vector specifically.
9. **Partly closed: `scripts/smoke.sh` now verifies a running deployment.** It
   asserts what only a live system can show — no container crash-looping, DNS
   answering with the split-horizon rewrite in place, one wildcard in
   `acme.json` rather than a certificate per hostname, Squid denying private
   destinations, the host bouncer owning `table ip crowdsec`, and `${WG_HOST}`
   resolving publicly to something that is not a Cloudflare proxy address.
   The chain split is deliberately *not* among them: from the Pi it cannot fail
   (docs/02-networking.md), and this entry used to claim it anyway.
   `scripts/client-check.sh` covers it from a LAN client, along with the
   question the Pi can never answer — whether that client is using AdGuard at
   all — and whether a wireless client is a real LAN member or sits behind a
   box still NATting or relaying. Whether Traefik loaded the CrowdSec plugin
   is now covered too: both bouncers must have pulled decisions in the last two
   minutes, which also proves the LAPI accepts each key. So is detection
   itself, which `cscli lapi status` never showed: the agent must have parsed
   the Traefik lines it read, the last of them must yield its client as
   `source_ip`, and AppSec must answer the plugin's key on 7422 with virtual
   patches enabled, unless `crowdsecAppsecEnabled` is false, as the README's
   way to switch AppSec off leaves it, when a note says so instead. Each was
   failed on purpose against v1.8.1: an unparsable line, a line whose
   `ClientHost` Traefik had renamed (counted as parsed), a refused key and
   nothing listening. ~~What remains uncovered: whether the bouncer drops a
   real packet end to end, and whether Authentik accepts the outpost. Those
   still need the procedures in docs/.~~
   Both are covered now, by `scripts/smoke.sh`. A two-minute decision for
   `203.0.113.250` (RFC 5737, inside none of the four segments, which the run
   checks) must reach a set in `table ip crowdsec` within three of the
   bouncer's pulls, and a rule in its `input` chain and one in its `forward`
   chain must drop every packet from that set, with only counters and other
   drops ahead of either. A datagram forged from the address onto loopback
   must then die on the input rule, its counter rising, while the same
   datagram from `203.0.113.251` arrives. An `EXIT` trap deletes the decision
   when the run ends or is interrupted; its two minutes are the backstop when
   the run is killed outright. And the embedded outpost, asked at
   `authentik-server:9000` as the `authentik` middleware asks it, must send
   every forward-auth host the blueprints declare to sign in at
   `auth.${DOMAIN}`: with no session, with its own session cookie's signature
   altered, which must be given a new session id, and with that cookie as
   issued, whose session never signed in and must keep its id. Run against
   crowdsec v1.8.1 with cs-firewall-bouncer v0.0.36's release binary, the
   version packagecloud serves (§8; v0.0.38's `pkg/nftables` is identical), in
   a network namespace with nftables 1.0.9 on Linux 6.18, and against
   Authentik 2026.8.3 with these blueprints, each failure it names also shown.
   Neither has run on the Pi. What the Pi still cannot show: a ban on the
   `forward` hook, which is read rather than exercised; a packet that crosses
   a wire; and forward auth through Traefik, which from the Pi meets
   `lan-only` or `admin-only` first. `client-check.sh` covers the last from
   inside `${ADMIN_SUBNET}`.
10. **Partly closed: `trusted_admin` covers the whole LAN until
    `TRUSTED_ADMIN_NARROW=1`.** `chain-admin` has been narrowed to
    `${ADMIN_SUBNET}`, but by default every consumer device on `${LAN_SUBNET}`
    remains inside sshd's and wg-easy's source allowlist, and always inside
    `chain-internal`, `chain-recovery`, the CrowdSec whitelist and
    `clientTrustedIPs`, and Squid's `allow lan`. Narrowing `trusted_admin` is the more dangerous half:
    `ct state established,related accept` means the operator's own session
    survives the reload, so `dmz-setup.sh`'s 120-second auto-revert does not
    catch a lockout that only appears at the next login. The narrowing to
    `${ADMIN_SUBNET}` therefore exists behind that switch,
    off by default (§5, `.env.example`), its LAN half derived in
    `scripts/trusted-admin.sh` alone: `dmz-setup.sh` refuses an
    `${ADMIN_SUBNET}` outside the LAN, warns when the set changes and asks for
    a fresh login before `keep`, and `make validate` asserts the set and walks
    `input` in both settings. It narrows sshd and
    wg-easy's port 51821 only; `vpn.${DOMAIN}` stays on `chain-recovery`.
    Turning it on is the operator's: prove a second admin path first — a
    physical console, since no WireGuard peer reaches sshd — set the switch,
    apply it through `dmz-setup.sh`, and log in afresh from `${ADMIN_SUBNET}`
    before typing `keep`. The entry closes when that has been done on the Pi.
    `chain-internal` cannot be narrowed at all while Jellyfin is on it, nor
    `chain-recovery` while the recovery property stands. See
    docs/06-segments.md §2.1.
11. **Partly closed: `scripts/lan-inventory.sh` records who is on the LAN and
    what it grants them.** Eight rendered enumerations key on `${LAN_SUBNET}`
    (`admin-only` arrived with §2.1's split, `lan_nets` with the LAN's accept
    into the DMZ, §5, `home-only` with the recovery tools' own chain, §5, and
    `forwardedHeadersTrustedIPs`, which granted nothing, went, §5), and nothing recorded who held that credential. The script
    reports every address the Pi can see, from AdGuard's persistent clients,
    auto-clients and query stats, from its own neighbour table, and from wg0's
    peers — and for each one, the grants it actually holds. Those grants are
    **parsed from the templates**, not restated here: widen `lan-only` and the
    next run says so, because it read the file rather than a copy of it. The
    firewall's are read by `nft_grants()` from the ruleset `dmz-setup.sh` would
    load, rendered from `.env` rather than read from the kernel, taking every
    rule that admits by source: an accept naming one, and a drop or reject of
    every source outside one, which leaves the rules after it to that range, as
    the LAN's gate on Traefik does. A hand-kept list of sets had left
    `lan_nets` out, and with it a LAN address's reach into the DMZ. Any other
    rule naming a source must drop, reject or masquerade it; one the parse
    cannot read — a negated accept, a jump, a verdict map — fails the run,
    naming `gateway.nft` or `standby.nft`. An accept by interface names no
    address, so a peer's line omits what wg0's own accepts give it. Nor is a
    drop of every other source that matches nothing but the interface a grant:
    `${DMZ_IF}`'s says which addresses arrive there, not what they reach, and
    an earlier draft that read it as one labelled every DMZ host `input`, a
    chain that offers the DMZ nothing. It reads the grants as `render.sh`
    renders them with `.env`, because it used to resolve five subnet variables
    itself and kept only `${VAR}` tokens: a literal range or any other variable
    added to `lan-only` left the device it admitted reported as holding nothing
    (reproduced with both). `trusted_admin` renders with the LAN half
    `scripts/trusted-admin.sh` derives, as `dmz-setup.sh` loads it, so with
    `TRUSTED_ADMIN_NARROW=1` an address outside `${ADMIN_SUBNET}` is reported
    without it (§7.10; observed with the neighbour table stubbed). A template
    whose shape changed enough to break the parse, or a member that is not an
    address range, is a failure, since a grant list read short says less than
    the truth and an empty one reads as "entitled to nothing", the opposite of
    it. `--baseline` records the set and later runs name what has appeared or
    gone, which is the detection half of this gap. A baseline is refused while
    any source did not answer, unless `make inventory-baseline FORCE=1`,
    because every later run that reaches the missing source would list what it
    sees as NEW. wg0's peers are read through `gw-wg-easy`'s own `wg` when the
    host has none, which nothing here installs.
    **What is still open, and is not closable here:** the Pi is not the LAN's
    default gateway, so every source is a device *volunteering* something — a
    DNS query, a packet addressed to the Pi, a handshake. A device that does
    none of those is absent from the inventory and present on the LAN, holding
    every grant in it. Only the router sees the segment. And because the router
    serves DHCP, a renewed lease reads as one arrival plus one departure, so
    the NEW/GONE signal is only as trustworthy as the address reservations
    docs/05-router.md §1 asks for — which is why it is deliberately **not**
    wired to `ALERT_URL`: a check that cries wolf on every lease renewal is one
    people learn to ignore, and §5 already says so about the smoke test.
12. **Router-side DNS enforcement is unconfirmed on this unit.** Whether the
    ER7206 can express an outbound ACL on destination ports 53 and 853 in this
    mode and firmware, and whether "DNS Override" exists at all — it is gated
    on Omada Controller v5.15.20+ with matching gateway firmware — decides
    whether the only available enforcement point exists. Neither has been seen
    on the device. Note also that any such rule must exempt **both**
    `${PI_LAN_IP}` and `${STANDBY_LAN_IP}` as sources, since each node's
    Unbound recurses from its own address. Miss the Pi and the household loses
    DNS while the change reads as hardening. Miss the standby and nothing
    visible happens: its keepalived probes are local, so it keeps its place,
    and the first failover serves SERVFAIL to the whole LAN. Only the
    standby's daily smoke test, which resolves a public name, would say so
    first. `${DNS_VIP}` needs no exemption, because no query to an outside
    resolver is ever sent from it: it is a secondary address, never chosen as
    a source (docs/05-router.md §2).
13. ~~**No mDNS or SSDP reflector, and no decision about one.** There is no
    Avahi, no reflector and no IGMP proxy here, so any routed boundary
    permanently ends casting, AirPlay, AirPrint, DLNA, Wake-on-LAN and
    Jellyfin's UDP 7359 client discovery across it. This is what makes every
    segmentation option cost something the household notices.~~ **Closed by
    decision** — see §5's reflector row. There is still no Avahi, no reflector
    and no IGMP proxy, and discovery stops at every routed boundary by design.
    A reflector is reconsidered only together with a specific segmentation
    plan.
14. **Partly closed: the router's configuration is backed up, if exported.**
    Only the router's own UI can export it, so a person has to, after each
    change. Encrypted to `BACKUP_AGE_RECIPIENT` and put in
    `${BACKUP_DEST}/router/`, the newest export rides along with every nightly
    backup and so leaves the device with it; a plaintext one there is refused
    with a warning (docs/05-router.md §11). An access point's configuration is
    still in no backup, and nothing notices a router export going stale.
    Sits beside §7.4.
15. ~~**No guest access policy.** The only honest current answer is that handing
    out the Wi-Fi passphrase admits a device to `trusted_admin`, `lan_nets`,
    `lan-only`, the CrowdSec whitelist, `clientTrustedIPs` and Squid, and
    nothing here mitigates it.~~ **Closed by decision** — see §5's guest-access
    row. There is no guest access: the passphrase is the household's alone and
    is rotated if it is ever shared (docs/06-segments.md §3.2). Nothing here can
    enforce that, and rotation is the only way back.
16. ~~**AdGuard's per-client capability is unverified against v0.107.79.**~~
    Answered against the pinned version's own documentation and its
    `openapi.yaml`: a persistent client carries filtering, parental,
    safe-browsing and safe-search toggles, blocked services, upstreams and
    tags, and **Custom filtering rules** accepts `$client` and `$ctag`
    modifiers — so a per-device exception is a rule, and filtering can be
    turned off for one client. There is no per-client filter-list field: lists
    are global. A reservation therefore buys a rule-level lever, not a
    per-device list. Recorded in docs/06-segments.md §3.5.
17. ~~**The public DNS records are unowned.** Nothing in this tree creates
    `${DOMAIN}`, `*.${DOMAIN}` or `${WG_HOST}`, records their proxy status, or
    notices when they go stale — and every check here passes without them,
    because DNS-01 writes only TXT and AdGuard answers `*.${DOMAIN}` locally.
    A record is state, not a step. Decide whether the WAN address is static or
    whether a Cloudflare DDNS updater is a component of this deployment; note
    that the ACME token already carries `Zone:DNS:Edit`, so a DDNS updater
    reusing it shares the blast radius, and a separately scoped token is safer.~~
    **Closed by decision D2 (2026-10-03): the WAN address is dynamic.** The
    optional `cloudflare-ddns` service in `stacks/access.yaml` keeps
    `${WG_HOST}`'s A record with `CF_DDNS_API_TOKEN`, a token of its own on
    `${WG_HOST}`'s zone, which `validate.sh` refuses equal to
    `CF_DNS_API_TOKEN`; `smoke.sh` compares the record with the address the
    updater last set and fails a proxied one (§5, the DDNS row). What stays
    open: the updater keeps a proxy status as it finds it, so DNS-only is
    enforced by `make smoke` rather than by the updater; with the updater off,
    `${WG_HOST}` is the operator's record as before; and `${DOMAIN}` stays
    owned by nobody, which is the point of a private zone — `make smoke` fails
    it resolving publicly.
18. ~~**IPv6 is a hole in this analysis as well as in the deployment.**~~
    **An accepted residual, watched from a client** — see §5's IPv6 row.
    AdGuard publishes 53 on an IPv4 literal and Unbound is `do-ip6: no`, so
    AdGuard cannot be the v6 resolver. docs/05-router.md §1 now says the router
    keeps IPv6 off on the LAN, and its §10 lists the setting among those to
    re-check. If the ISP or the router ever enables it on the LAN, devices
    acquire a resolver this deployment does not filter and a path its firewall
    does not police — see §7.2. The Pi cannot notice: from `dmz-setup.sh` on
    it ignores the router's advertisements and its input chain drops them
    (§5's IPv6 row), so it takes no IPv6 address or route whatever is offered,
    and a prefix advertised without a resolver shows only to the two commands
    in docs/05-router.md §1. `client-check.sh` notices the
    resolver half from a client: it reads NetworkManager's IPv6 servers,
    `/etc/resolv.conf` and every systemd-resolved default-route link, and fails
    an address beside the advertised one. On a NetworkManager client it used to
    read IPv4 alone, and passed with an RDNSS resolver in use (reproduced
    against a stub `nmcli`). A loopback forwarder in `resolv.conf` with no
    manager's list behind it is a skip, whatever is listed beside it: nothing
    read says where it forwards, and judging the other lines alone passed one
    in front of an unseen
    upstream (reproduced).
19. **Mostly closed: the silences page from outside the house, once
    `HEARTBEAT_URL` is set** (§5, the off-box heartbeat row).
    `OnFailure=` reports a unit that ran and failed; it cannot
    report a unit that never ran, a Pi that is powered down, or a WAN outage —
    and those are silence, which is indistinguishable from everything being
    well. The construct that covers it is the inverse: an off-box service
    expecting a periodic check-in and complaining when it stops arriving.
    The standby is that other machine for one question, and a healthchecks.io
    check is for the rest.
    `standby-watch.timer` on the Zero fails every five minutes while it holds
    `${DNS_VIP}` — the Pi off, wedged, unhealthy or handed over — and its
    `alert.sh` reports the second consecutive failure to its own ntfy topic,
    then hourly while it lasts. So a Pi that is off, or whose DNS is broken,
    now pages someone within ten minutes. The other direction is covered while
    the sync is configured: with `STANDBY_ADGUARD_*` and `ALERT_URL` set, a
    dead standby fails `gateway-standby-sync.service` at "cannot read the
    standby's AdGuard", which reports its second consecutive failure, about 30
    minutes in, and then reminds hourly.
    **What the heartbeat now covers.** `scripts/heartbeat.sh`, run by
    `gateway-heartbeat.timer` every five minutes, pings `HEARTBEAT_URL` while
    AdGuard, Unbound, Traefik, both CrowdSec bouncers and Uptime Kuma are
    healthy, and sends the reasons to its `/fail` after a second failed run.
    The standby's own `heartbeat.sh` does the same for its AdGuard, its Unbound
    and keepalived, to a check of its own. With each check at a 5-minute
    period and a 10-minute grace:
    - a WAN outage pages within 15 minutes, from both checks, through
      healthchecks' own channels;
    - so does a power cut that takes both boxes, or either one;
    - a Pi that is up with Uptime Kuma wedged, stopped or with every monitor
      paused pages within about 15 minutes, naming Kuma; a Pi wedged as a
      whole falls silent and pages as quickly;
    - a dead standby pages on its own check, sync or no sync.

    **What is still silence:**
    - all of the above on a host whose `HEARTBEAT_URL` is unset;
      `make validate` notes it on each;
    - the alerting path beyond the house: healthchecks.io down, a check
      whose integrations deliver to something in this house, such as an ntfy
      instance behind this Pi, or an instance in the house under a name
      `validate.sh` cannot place (it fails one under `DOMAIN` or on the Pi's
      own networks);
    - Kuma checking but unable to deliver: the heartbeat proves Kuma records
      its checks, not that its notifications to `ALERT_URL` arrive. wg-easy,
      Authentik, Squid, the backups and the certificate stay Kuma's and
      `make smoke`'s to report, through `ALERT_URL`, and during a WAN outage
      those wait for the WAN.

    So "no alerts" means "nothing failed that either heartbeat asserts", where
    both are set, and still only "no alerts were delivered" for the rest.
20. ~~**`dmz-setup.sh`'s revert flushes the whole ruleset, and may not be able to
    put Docker's back.**~~ **Closed** — see §5, the row on the gateway's two
    tables. It was worse than written. On iptables 1.8.10 and nftables 1.0.9 the
    snapshot held no `xt` lines and reloaded with exit 0, so the `' xt '` test
    this item recommended gave an all-clear, while iptables-nft could no longer
    read Docker's `nat` table and every ban made or lifted in the window was
    undone. A first run's revert also left the DMZ's VLAN up and addressed with
    no policy on it. And Debian's `nftables.service` flushed everything not
    only at a hand-run restart but at every nftables upgrade, which its package
    try-restarts. The revert now snapshots and restores `table inet gateway`
    and `table ip gateway_nat` alone and takes down what its units brought up,
    and the unit stops through a drop-in that deletes those two tables. Still
    open: none of it has run on trixie's nftables 1.1.3 and iptables 1.8.11, or
    on the Pi.
21. ~~**The `forward` chain's `oifname { "gw-…" } accept` has no
    `ct status dnat`.** It accepts any packet routed to a container bridge, not
    only published ports. A LAN host that adds
    `ip route add ${DOCKER_SUBNET} via ${PI_LAN_IP}` may reach container ports
    that were never published, the CrowdSec LAPI among them. The LAPI is
    published on `127.0.0.1:808` only, precisely to keep it off every real
    interface (§5). Whether Docker's own protection against direct routing,
    added in Engine 28, drops such packets first has not been checked on the
    Pi: read `docker version` and `sudo nft list table ip raw`. The standby is
    built the other way from the start: every grant in its `forward` chain is
    `ct status dnat` plus a port. Adding `ct status dnat` to the accept here is
    a separate change, made through `dmz-setup.sh` once nothing is shown to
    rely on direct routing.~~ **Closed** — see §5, the row on what `forward`
    admits into the container bridges: `gateway.nft.tmpl`'s bridge, `docker0`
    and DMZ accepts require `ct status dnat`, `forward` drops what was first
    addressed to `127.0.0.0/8` above them all, `wg0` is granted by port and
    out-interface alone (§5, the peer row; then its accept named `${LAN_IF}`
    and `${DMZ_IF}`), and `validate.sh`'s rule-order walk fails each undone.
    Measured on a testbed, not on the Pi: Docker 29.8.1 over iptables 1.8.11
    (nf_tables) and nftables 1.1.3, as Alpine builds them in netshoot v0.14, on
    kernel 6.18 rather than trixie's 6.12, with the five networks made as
    `host-prep.sh` makes them, its `daemon.json` and sysctls, wg-easy 15.4.0's
    PostUp, the rendered ruleset loaded by `nft -f`, and a LAN host, a DMZ host
    and a peer each in a namespace of its own, `${DMZ_IF}` and `wg0` being veths
    of those names; every verdict was read from `nft monitor trace`. `gw_ddns`,
    added after the measurement, was not on the testbed: it is held to the same
    accept, which the rule-order walk checks on it as on the five. Under
    Docker's defaults every packet routed at a container's address was already
    dropped, before this change as after it: on the three non-internal networks
    in `raw` `PREROUTING`, which `forward` never saw, and on `gw_identity` and
    `gw_socket`, which are internal and get no raw rule, in `DOCKER-INTERNAL`
    after `forward` had accepted it. With `allow-direct-routing`, and again with
    `DOCKER_INSECURE_NO_IPTABLES_RAW=1`, a LAN host and a peer reached the
    LAPI's 8080 and Traefik's 443 at the containers' own addresses, a LAN host
    `docker0`'s published port too, and a DMZ host Traefik's 443 and AdGuard's
    53; with the change `forward` dropped each of them. With
    `DOCKER_INSECURE_NO_IPTABLES_RAW=1` a LAN host that routed `127.0.0.1` via
    the Pi also reached the LAPI at `127.0.0.1:808` through the bridge accept,
    `ct status dnat` or not, and Kuma, sending the same to its gateway, through
    the `iifname` accept; with the loopback drop both stopped at it. Under
    Docker's defaults its own `raw` rule stopped both first, but not a LAN
    host's `127.0.0.1:443`, which reached Traefik, published on every address,
    until the loopback drop took it. The 40 other flows tried, published ports
    from the LAN, the media VM, the DMZ and peers, LAN to DMZ, peers to the LAN,
    the DMZ and the internet, container egress, same-bridge traffic on all five
    bridges, hairpin and cross-bridge DNAT, `docker0`, the host to
    `127.0.0.1:808`, and the refusals already in place, ended the same before
    and after under Docker's defaults, `allow-direct-routing` and
    `DOCKER_INSECURE_NO_IPTABLES_RAW=1` alike, and so did eight with failover
    on. Same-bridge traffic does traverse `forward`, `iif` and `oif` both the
    bridge, because Docker sets `bridge-nf-call-iptables` while the userland
    proxy is off (`enableBrNfCallIptables`, `bridge_linux.go` at
    docker-v29.8.1). On the testbed's DNAT'd connection to Traefik,
    `ct status dnat` and `ct status != dnat` each counted all eight packets,
    `ct status == dnat` and `ct status { dnat }` none. Still open: traffic from
    one bridge to a container's own address on another is accepted here by
    `iifname` and stopped only by Docker; with `allow-direct-routing` a
    `gw_edge` container reached the LAPI that way. On the Pi, apply it with
    `dmz-setup.sh`, and inside its 120-second window, before typing `keep`, show
    that the paths it rewrote still work, as docs/05-router.md §9 does: from a
    WireGuard peer, `curl -so /dev/null -w '%{http_code}\n'
    https://media.${DOMAIN}` (200 or 302), `dig @${PI_LAN_IP} example.com`,
    and a connection to the internet, while one to a LAN host times out; from
    a DMZ host, `dig @${PI_LAN_IP} example.com` and
    `curl -sI https://www.${DOMAIN}` (403 from Traefik). `make smoke` sends
    nothing in from either. Then: `docker version`;
    `sudo nft list table ip raw`, which iptables-nft lists with a counter in
    every rule: one `ip daddr … iifname != "gw-…" counter packets … drop` per
    container on a non-internal network and
    `ip daddr 127.0.0.1 iifname != "lo" tcp dport 808 counter packets … drop`;
    `make validate` and `make smoke`; and, from an `${ADMIN_SUBNET}` host with
    `sudo ip route add ${DOCKER_SUBNET} via ${PI_LAN_IP}` for the duration,
    `nc -zv -w 2` to `gw-docker-socket-proxy`'s address on port 2375. It must
    time out, now at `forward`: the `dropped-forward` counter in
    `sudo nft list chain inet gateway forward` rises and `journalctl -k` shows
    `nft-forward-drop` with `OUT=gw-socket`.
22. ~~**`filters.tsv` probably loads the AdGuard DNS filter twice.**~~
    **Closed** — see §5, the row on the blocklist file. Confirmed against
    v0.107.79 in a container, with the lists served from a local mirror of
    their repositories' published branches, because `adguardteam.github.io` was
    out of the test host's reach. Its setup wizard enables `filter_1`, the
    HostlistsRegistry `filter_1.txt` (`internal/home/config.go` L551-L556), and
    the old `adguard-filters.sh` then added the AdGuardSDNSFilter `filter.txt`
    beside it: both enabled, at 177,794 rules each. HostlistsRegistry compiles
    `filter_1` from that one source
    (`filters/general/filter_1_DnsFilter/configuration.json`), and the two
    files held the same rules on 2026-10-03. `filters.tsv` now names
    `filter_1`'s own URL, so a fresh install finds it present and adds nothing.
    `adguard-filters.sh` counts a copy at the source address as the list too,
    enabled or not, so it adds no `filter_1` where the operator turned the list
    off or deleted `filter_1`, nor to an older configuration whose `filter_1`
    is the source address itself, as in AdGuard's `internal/configmigrate` test
    data. While `filter_1` is enabled it disables every enabled copy at the
    source address, never the other way round. Addresses compare without case
    in scheme and host, and without a default port, query or fragment, and
    `validate.sh`, reading both from `adguard-filters.sh`, refuses the source
    address in `filters.tsv` and `filter_1`'s spelt any other way. Whether
    GitHub Pages serves each such spelling is unverified; AdGuard would hold
    any it can download as another list. A second run changes nothing. The
    sync never copies the Pi's blocklists to the standby
    (`FEATURES_FILTERS_BLACKLIST: "false"` in `stacks/dns.yaml`; adguardhome-sync
    v0.9.6 `internal/sync/action-general.go` L106-L124 writes the replica's
    blocklists only with that switch on), so the change stays on the Pi, and
    the standby still switches the same `filter_1` URL off for its memory
    budget. Operator: after the next `make adguard-filters` on the Pi, read
    `/control/filtering/status` (docs/07-standby.md §11, drill 9) and confirm
    one enabled AdGuard DNS filter: `filter_1.txt`, or the copy at
    `AdGuardSDNSFilter/Filters/filter.txt` where `filter_1` was disabled or
    deleted on purpose.
23. ~~**The standby's AdGuard API is cleartext HTTP** (§5).~~ Closed, as laid
    out: the standby's `adguard-setup.sh` makes a certificate on the Zero for
    `${STANDBY_LAN_IP}` and applies it through `/control/tls/configure` on
    3443, with DNS-over-TLS and DNS-over-QUIC at 0; only the certificate comes
    here, as `STANDBY_ADGUARD_CERT`, pinned in the sync container with
    `SSL_CERT_FILE` and `SSL_CERT_DIR` (`stacks/dns.yaml`) and in
    `standby-sync.sh`; `FEATURES_TLS_CONFIG` stays `"false"`. Plain HTTP to
    the standby is dropped in `standby_forward` and refused by `validate.sh`
    (§5, the HTTPS row). What it costs is a certificate lifecycle: two years,
    renewed on the Zero, copied here by hand, with `make smoke` failing on both
    hosts for the last 30 days. Not yet run on the hardware: docs/07-standby.md
    §11, drill 10.
24. **Docker states that nftables rules beside it are unsupported.** Its
    Debian install page says "Firewall rules created with nft are not
    supported on a system with Docker installed", and names `DOCKER-USER` as
    the supported hook (docker/docs `engine/install/debian.md:34-37`). Both
    hosts nonetheless run their own `table inet` with a `forward` hook at
    `filter - 10`, which works mechanically: a drop there is final, and an
    accept still meets Docker's own `FORWARD` chain. Docker's nftables-backend
    documentation itself recommends separate tables of that kind
    (`firewall-nftables.md:49-60`). The risk is a future Engine release that
    changes this, with no obligation on Docker to keep it working. The
    standby's `host-prep.sh` asserts that the firewall backend is iptables and
    that iptables is the nf_tables build, so a changed default is at least
    noticed there. ~~Nothing on this Pi checks either.~~ **Closed** — see §5,
    the row on Docker's firewall backend: this Pi's `host-prep.sh` asserts
    both, and `ip6tables` too, and refuses a `daemon.json` that selects
    another backend. The arrangement Docker calls unsupported stands, and a
    release that changes it within the iptables backend is a change neither
    check can see.
25. **`authentik-blueprints.sh` reaches into Authentik's own modules.** Its
    comparison reads the models, the setup flag, the brand
    `get_brand_for_request` picks for `auth.${DOMAIN}` and the default flow's
    blueprint inside the image, and its apply disables the bootstrap
    blueprint's instance and drives the blueprint
    `Importer` and records `BlueprintInstance` status as the worker's task
    does, where `ak apply_blueprint` records nothing and took minutes before
    deadlocking. Both are internal to Authentik, verified at 2026.8.3 and run
    again at 2026.8.4 (§7f) and 2026.8.5 (§7j). An
    Authentik bump therefore re-runs, on a scratch database: a fresh start,
    `authentik-blueprints.sh`, `--check`, and one drifted value converged.
    A change there fails the `authentik` step and `make smoke` as Authentik
    that could not be read or applied; it cannot pass silently. A change to
    Authentik's own profile scope does not fail that step, whose converge
    cannot follow it: `--check`, and so `make smoke`, names it, and the copy
    in `access.yaml` then takes upstream's new code and keeps its `sso-`
    prefix (§5).
26. **`uptime-kuma.sh` drives Kuma's socket.io API**, the one its UI uses,
    which Kuma does not document as stable: the events, their arguments, the
    fields `editMonitor` copies and the order of the first messages after a
    connection (Kuma drops any event sent before its `info`) were read from
    2.5.5's `server/server.js` and verified against 2.5.5, then 2.5.6. A Kuma
    bump therefore re-runs, on a scratch volume: a converge from empty,
    `--check`, a monitor edited and removed in the UI converged, and `--push`.
    A change fails the monitors step and `make smoke` as Kuma that could not
    be read; it cannot pass silently. At 2.5.6 (2026-10-10) `server/server.js`,
    `server/client.js`, `server/socket-handlers/` and `server/model/` are
    byte-identical to 2.5.5's, and every event the script sends or listens
    for is there. Run against `louislam/uptime-kuma:2.5.6-slim-rootless` with
    the stack's flags: a converge from empty made the account, the settings,
    every group and monitor, and the status page; `--check` was clean; a
    monitor renamed with its interval changed, and another deleted, both
    through the UI's own events, were named by `--check` (exit 1) and put
    back by the next converge, after which `--check` and a second converge
    changed nothing; `--push gateway-backup` exited 0 and its monitor's
    newest beat read up, `OK`, while a push for a job nothing declares exited
    1. `heartbeat.sh`'s read of the newest heartbeat row worked on that
    database. At 2.5.7 (2026-10-24) the four are byte-identical to 2.5.6's,
    `server/monitor-types/tcp.js` the only server file changed, and the walk
    passed again, over 2.5.6's data and from empty (§7l). At 2.5.8
    (2026-10-27) `server/server.js` and `server/model/monitor.js` each lost
    the one line that carried `expectedTlsAlert`, 2.5.7's TCP TLS field,
    which nothing here sends; `server/client.js` and
    `server/socket-handlers/` are 2.5.7's, every event the script sends or
    listens for is there, and the walk passed again, over 2.5.7's data and
    from empty (§7q). At 2.5.9 (2026-11-03) `server/server.js` and the socket
    handlers changed only the module their response cache comes from;
    `server/client.js` is 2.5.8's, and the walk passed again, over 2.5.8's
    data and from empty (§7u).
27. **Squid's entrypoint repeats the end of its logs at every start.** The
    rock's `/usr/local/bin/entrypoint.sh` brings Squid's logs into Pebble with
    `tail --follow=name --retry` on `access.log`, `error.log`, `store.log` and
    `cache.log`, and `tail` begins with the last ten lines of each. Every start
    of the existing container, `docker restart`, a host reboot and Pebble's
    restart of a failed Squid among them, therefore puts up to ten access-log
    and ten `cache.log` lines into Dozzle and the archive again; the lines
    Squid writes while it stops reach Docker only through that repeat
    (observed). A recreated container, as `make render` and an image update
    make, starts with empty logs, because `/var/log/squid` is not a volume.
    `container_stream` files a repeated line by its own stamp (§5). One older
    than `LOG_RETENTION_DAYS`, as after Squid has been idle or stopped that
    long, therefore recreates the day directory `gateway-log-prune` removed,
    holding only repeated lines; the prune goes by a directory's mtime, which
    is then the repeat's, so it keeps that directory another
    `LOG_RETENTION_DAYS` (observed). A line without a stamp keeps the time of
    the repeat, so a start after midnight files it under the new day, marked
    `gw_time_from: docker`: an indented continuation, the resource summary
    Squid writes when it stops (`PrintRusage`, `src/tools.cc` L328-L342 at
    `SQUID_7_2`), and a `cache.log` line stamped in the hour repeated when
    daylight saving ends. `error.log` is written by nothing at that tag, and
    `store.log` only with `cache_store_log`, which defaults to `none`, so their
    tails stay silent. Ending the repeat means replacing the image's
    entrypoint, and a `tail` started at the end would lose the stopping lines
    instead; pruning by the day a directory names, not its mtime, would remove
    a recreated one at the next run. None of these is done.
28. **Homarr's sign-out ends Homarr's session and the outpost's, not
    Authentik's.** selfhost-media sends it to
    `https://mediahub.${DOMAIN}/outpost.goauthentik.io/sign_out`, which ends
    the outpost's sessions for `mediahub` and the provider's tokens and shows
    Authentik's "logged out" page, as §7a item 5 reads from 2026.8.3's source;
    Authentik's own session lives on until that page's "Log out of authentik",
    so the next load of `mediahub.${DOMAIN}` passes without a second factor. Two
    more costs of forward auth in front of an application that signs in
    itself, both accepted: an outpost session that lapses while a board is
    open turns the board's fetches into redirects until the page is loaded
    again, and Homarr reads an account's groups only at sign-in, so a member
    removed from `jellyfin-users` keeps that board until Homarr's session
    ends, up to the 12 hours selfhost-media sets. The sign-out was run
    against Authentik 2026.8.3 with the blueprints applied and a stand-in
    for Homarr's image (selfhost-media AGENTS.md section 8): Homarr's
    Log-out landed on Authentik's "You've logged out of Homarr forward auth"
    page, which offers "Log out of authentik", and the next load of the
    dashboard, then at `home.${DOMAIN}`, signed straight back in with no
    second factor asked.
    The other two were not run against Authentik.
29. **The IoT network's router half is configuration this repository cannot
    render or validate** (docs/09-iot.md). Its Pi and standby halves were
    closed on 2026-10-07 by `IOT_SUBNET` (§5): the segment is declared,
    confined on the Pi to AdGuard, answered by the standby while it holds
    `${DNS_VIP}`, named by `make inventory`, and checked by `client-check.sh`
    run from inside it. Three limits stay open. Whether this unit's firmware
    expresses the one-way rules, statefully, and a port-scoped rule to the
    WAN is read from TP-Link's FAQs, not seen: docs/09-iot.md §10.2 shows the
    first, §10.1's `dig @1.1.1.1` the second. That the standby's `.env` names
    the Pi's `IOT_SUBNET` is checked by neither host, since neither reads the
    other's `.env`; the Pi's validate says so. And the access point's
    configuration is in no backup (§7.14).
30. **The geoblock's list was never fetched from here** (§5).
    `download.db-ip.com` is refused by this environment's proxy, so
    `geo-allow.sh` was proven against files written in DB-IP's documented
    `start,end,country` form, not against a month DB-IP published: the size
    of Australia's list and the time a Pi takes to build it are unmeasured.
    The first `make schedule` with `GEO_ALLOW` set shows both, and a file in
    another form fails the build rather than loading. The kernel the proofs
    ran on has no IPv6, so `geo_input`'s IPv6 drop was loaded, never sent a
    packet; and the restore unit ran under a user manager, not the Pi's
    system one, whose services order after `sysinit.target` and
    `basic.target` instead, so at boot it runs once those are reached,
    later than `nftables.service`, with every country admitted meanwhile.
    What the list gets wrong is DB-IP's to correct, and an Australian
    address placed abroad is refused until it is. The geoblock admits any
    Australian address by design, and the router's own country filter
    (docs/03-security.md) was not examined.
31. **security.txt reaches no outside reader** (§5). It is served where every
    route here is, to the LAN and the peers, and RFC 9116's audience is
    outside. Publishing it is the owner's: copied to a public site of the
    domain's, or served by Cloudflare at the public zone's edge, which needs a
    proxied hostname that is not `WG_HOST` and was not verified, its
    documentation being out of reach from here (docs/03-security.md). A copy
    published elsewhere is not checked by `make smoke`, so its `Expires` is
    renewed by hand when this one is.
32. **Forward auth refuses the apps and personal VMs' non-browser clients,
    and no carve-out is made.** Every route to both VMs carries forward auth,
    which answers anything that is not a browser holding the outpost's
    cookie with a redirect to `auth.${DOMAIN}`. So linkding's browser
    extension and mobile apps, which send `Authorization: Token <key>`
    across origins, Monica's CardDAV and CalDAV at `/dav` and its REST API,
    Ghostfolio's and Actual's APIs, `@actual-app/api` scripts run from
    elsewhere and any phone app all fail; a top-level navigation, such as
    linkding's bookmarklet, works. Traefik never sends `Authorization` to the
    outpost (§5), so a token is no way past it either. A carve-out would be a
    router on the same host for those paths on a chain without forward auth,
    which is the path split §5 rejects for Jellyfin's API for the same
    reason: every exempted prefix is trusted to the application and drifts
    between its releases, and `validate.sh` fails a provider's
    `skip_path_regex`. Choosing one, for linkding's extension or Monica's
    phone sync, is the owner's decision and a §5 row; the jobs selfhost-
    personal runs itself, its household mirror among them, talk to Actual
    on the VM, not through this Pi, and are unaffected.
33. **A forward-auth session lapses after about an hour, and a single-page
    app open across it fails its background requests until reloaded.** No
    provider in `access.yaml` sets `access_token_validity`, so each takes
    Authentik's default, `hours=1`, and the outpost's cookie lives that long
    (`providers/oauth2/models.py` and `src/outpost/proxy/application/mod.rs`
    at 2026.8.3, read). A navigation then signs back in silently from
    Authentik's own session, but a script's `fetch` gets a redirect to
    another origin and fails. Homarr already bears this (item 28); Actual
    and Ghostfolio, which sync in the background, now do too. Lengthening
    those providers' validity is a gateway decision not taken: a longer
    cookie is a longer replay for a stolen one.
34. **Credentials in URLs stay in the local access log and the archive.**
    Actual's sign-in ends at `/openid-cb?token=<session token>`, a token
    that by default never expires, and Ghostfolio's at
    `/<language>/auth/<JWT>`, valid 180 days. `remote_redacted` blanks both
    on the way off-box (§5, the Vector row), and the archive keeps them, as
    it keeps every credential in a URL, because CrowdSec's scenarios read
    the access log as written. Anyone who can read `gw_logs_archive`, or the
    live log, holds a session for each sign-in kept there. The option, not
    taken, is `observability.accessLogs: false` on the `actual` and
    `ghostfolio` routers, as `searxng` has, at the cost of the record for
    two routes. And a signed-out browser asking for a search is sent to
    `/outpost.goauthentik.io/start?rd=<that URL>` on `authentik-outpost`,
    which logs like every router, so its query may land in the log once
    there; whether the 2026.8.3 outpost carries `rd` that way was not
    checked, and that router serves every host, so it was left alone.
35. **The personal VM's Authentik side was never applied to Authentik.**
    Authentik's image could not be pulled where this was built, so the
    group `personal`, the twelve forward-auth providers, the four clients,
    `Personal email` and `Wallos household account` were checked by
    `authentik-blueprints.sh --expected`, by its comparison driven with a
    live state built from the declaration, and by `make validate`, never by
    an apply. The two mappings' expressions, `request.user.attributes` and
    `ak_is_group_member`, were read against 2026.8.3's source, not run; nor
    was the live read that now lists `personal`. The first `make reload` on
    the Pi is therefore the first apply: run `make smoke` after it. Four
    things stay by hand and are named in PLAN.md §0, step 12: deleting the
    orphan `Apps VM` provider, which serves nothing once the outpost list
    is replaced; adding the couple to `personal`; setting
    `email_verified: true` on each partner's account once their address is
    known to be theirs, without which Wallos signs nobody in; and the
    router's reservation and pool exclusion for `${VM_PERSONAL_HOST}`.
36. **Some of the apps VM's utilities meet the gateway's headers and lose a
    feature.** `security-headers` sends `X-Frame-Options: DENY` on every
    route, replacing an app's own `SAMEORIGIN`, and IT-Tools' visual subnet
    calculator loads a page of its own in a frame, with no CSP
    `frame-ancestors` to override the header, so it is blocked. BentoPDF
    frames its PDF viewer too, but sends `frame-ancestors 'self'`, which
    browsers honour over the header. BentoPDF's Office conversions need
    cross-origin isolation, which it asks for itself with
    `Cross-Origin-Embedder-Policy: credentialless`, and Traefik passes
    through; Safari does not support `credentialless`, so there they likely
    fail. And SearXNG's OpenSearch one-click add and its suggestions fail
    behind forward auth, so the engine is added by hand as
    `https://search.${DOMAIN}/search?q=%s`. The headers were run through
    Traefik v3.7.14 with this `security-headers` in front of BentoPDF 2.8.8
    and IT-Tools 2026.9.27; no browser was tried. A `SAMEORIGIN` variant of
    `security-headers` for those routes would restore the frames; it is a
    decision about one header on one chain, not taken.
37. **The sibling parity was first proved against checkouts still being
    built.** The real selfhost-apps and selfhost-personal have no `.env`, as
    no checkout does, so their shared values, profiles and client secrets
    are compared only in scratch copies given one (§7b). Their docs exist
    now, and docs/08-proxmox.md section 10 matches them: each VM's
    docs/01-proxmox.md gives its settings, and its `make proxmox-firewall`
    prints Proxmox's firewall. Its reading has limits worth knowing: a
    service's scopes are compared only where it sets a variable ending in
    `SCOPE` or `SCOPES`, so Actual's fixed `openid email profile` is not
    read, while linkding's default is, since selfhost-personal names it as
    `OIDC_RP_SCOPES` for this comparison; a routed service that names
    another route's host in its environment fails, which none does today but
    a future cross-link would; and a healthcheck that names no
    `http://127.0.0.1` or `localhost` URL leaves that monitor's path, and
    Traefik's health check's, uncompared, with a note, as for four of the
    media VM's. Monica's `/login` health path rests on reading laravel/ui's
    `showLoginForm` at 4.1.2, a plain form before its first account and
    after; it was not run with a database. A client's return path is
    compared where a `*_REDIRECT_URL` or `*_CALLBACK_URL` names it, or, for
    Actual, Ghostfolio and linkding, as the app builds it (§5, the personal
    clients' row); for any other app that names none, it is noted, not
    compared.
38. ~~**What Traefik answers itself leaves no access-log line.** Traefik v3
    logs a request to one of its internal services only under
    `accessLog.addInternals`, which is off here. So the 418s of
    `homarr-refused` (Homarr's MCP endpoints and discovery documents, an API
    key or an `Authorization` header) and of `recovery-refused` (a VM asking
    for `traefik.`, `dns.` or `vpn.${DOMAIN}`), every request to Traefik's
    dashboard and the redirects to HTTPS reach neither CrowdSec nor the
    archive, and the probes a review would look for are not kept. Turning it
    on was weighed on 2026-10-16 and left until it can be run: it logs
    `ping@internal` too, which Traefik's health check asks every 30 seconds
    and Homepage's status and Uptime Kuma's monitor ask besides, each a line
    CrowdSec parses and Vector archives, so it wants the `ping` entry point's
    `observability.accessLogs: false` beside it. Neither was run against
    v3.7.14 here. Set both once a run shows the 418s logged and the pings
    not.~~ **Closed** — see §5, the row on what Traefik answers itself.
    Both were set on 2026-10-17, once a run of v3.7.14 on this repository's
    rendered configuration showed the 418s and a redirect logged with them, and
    no ping, Docker's health checks included (§7e).
39. **A forward of 53 put on the router by mistake would make AdGuard an
    open resolver.** `gateway.nft`'s drop of a source outside `lan_nets`
    arriving on `LAN_IF` covers the bridges' 80 and 443 alone, against a
    forward put back by mistake. AdGuard's 53 is published on `PI_LAN_IP` the
    same way and admitted as forwarded to a container, so with a forward of
    53 the internet would get the household's rewrites and filtering, and
    only the router's one forward of WireGuard (§5) holds that. Adding 53 to
    the drop was weighed on 2026-10-16 and not done: a routed segment's DNS
    also comes from outside `lan_nets`, and docs/09-iot.md relies on it
    working with no change on the Pi while `IOT_SUBNET` is unset. A narrower
    rule, refusing 53 from a source that is not private, would close it and
    keep that working; it is a new rule, wanting its own packet walk in a
    namespace and docs/09-iot.md beside it.
40. **The media VM's environment sits in Dozzle's memory.** Its agent
    sends every container's environment to Dozzle as inspect returns it,
    values included: the \*arrs' keys, qBittorrent's password, the
    databases' passwords. Dozzle shows the names alone while
    `DOZZLE_ENABLE_SHELL` is false, which `validate.sh` holds, so the values
    are readable by code running as Dozzle, or as root on the Pi, as the
    Pi's own containers' environments already are through its socket proxy.
    The media VM's proxy refusing inspect broke the agent's view of every
    container, health and ports included (selfhost-media AGENTS.md section
    5). A secret passed to a container as a file does not travel: since
    2026-10-17 the VPN's private key reaches gluetun so, a file only root
    reads on the VM, and the rest could follow where their images read one.
41. ~~**Whoever reaches Dozzle reads the media VM's logs.** Dozzle asks no
    one to sign in (`none`), and every container on `gw_edge` and
    `gw_socket` reaches it directly, as do the administrators past
    `chain-admin` (docs/03-security.md, "Dozzle"). With the agent each of
    them reads every media container's logs as it reads the Pi's, pushes
    a notification rule the agent then runs, and can link a Dozzle Cloud
    account whose tools read every host's logs through Dozzle
    (`cloudLinkOwner` in `internal/web/cloud_link_state.go`,
    `internal/cloud/tools_logs.go` at v11.3.2).~~ **Done** on 2026-10-17,
    at the owner's word — see §5, the row on Dozzle's networks. Dozzle is
    on `gw_logs`, internal, with Traefik and Uptime Kuma alone, and on
    `gw_dozzle`, alone, which reaches the VMs on 7007 and 2375 and nothing
    else, so no Cloud either; it reads Docker through a proxy of its own.
    What remains is the administrators past `chain-admin`, Kuma, which
    monitors it there, and root on the Pi, through Docker: the host's own
    traffic to Dozzle's port is dropped. The values in item 40 stay hidden
    from them while the shell is off, which `validate.sh` holds.
42. **Work-issued devices are LAN members.** On the household passphrase an
    employer's laptop holds every grant of docs/06-segments.md §1:
    `trusted_admin`'s login prompts on sshd and wg-easy's API while the
    narrowing is off, every port of every DMZ host, `lan-only`, the CrowdSec
    whitelist and `clientTrustedIPs`, and Squid. Its endpoint agent may
    inventory the household for its employer, and the household's AdGuard
    logs the employer's lookups. docs/10-work-devices.md plans a network of
    their own, VLAN 40, routed by the ER7206 and closed in both directions,
    with public resolvers and nothing asked of the Pi. Three of its nine
    decisions were taken on 2026-10-25 and 26 (§7p): that network, one
    802.1Q switch where the work docks are, its model still to choose, and a
    work SSID on the household's new Omada EAP723. Six are open, and nothing
    is built.
43. **The architecture review's findings are open**
    (docs/11-architecture-review.md, 2026-11-06). Twelve, ranked; the design
    itself stands. Those that reach this Pi: the host's operating system is
    outside the repository, with no unattended security updates and no SSH
    policy but the firewall's (F2); nothing runs `validate.sh` or `smoke.sh`
    on a pull request (F3); images are pinned by tag, not digest, and Uptime
    Kuma is rebuilt here at deploy (F4); the Pi is a single point of failure
    for all but DNS, its restore never timed (F6); this file mixes current
    state with its history (F7); Dozzle's and the standby's versions are held
    equal by reading sibling checkouts (F9); status is up or down only (F10);
    and secrets reach containers through the environment (F11). §5 of that
    page is the path, §6 what is the owner's to decide. Each closes as its
    remedy lands, as the gaps above do.

---

---

## 7a. Audit findings reported but not verified

From the configuration audit in §7.8. Each is a specific, checkable assertion
made by one agent against a pinned version's source. Ordered by what it would
cost if true.

**Eleven of the twelve are now settled** — struck through below, with the
outcome under "Second pass" at the end of this section. **One remains open:**
item 5 (the outpost `HostRegexp`) is rewritten and run against Traefik v3.7.13,
and merged (PR #30) before the operator's test against the live deployment,
which is still owed.
Do not act on a struck item again; do not assume an unstruck one is wrong.
§7.7's lost findings, re-derived, are recorded under "Third pass", last.

1. ~~**Squid may never start.**~~ Acted on. The mechanism was confirmed
   against Squid 6.6's own source — `setEffectiveUser()` at main.cc:1110
   precedes `accessLogInit()` at 1171, and `logfile_mod_stdio_open()` calls
   `fatalf()` on EACCES when the log's fatal flag is set, which `access_log`
   passes. Both directives are removed and the package default is used; see §5.
   The remaining link is now confirmed: the 24.04 image's own
   `/usr/local/bin/entrypoint.sh`, read from its layer, runs `tail -F` on both
   files as root. The move to the 26.04 rock puts Pebble between that tail and
   `docker logs`, so `cache-report.sh` now reads the file inside the container
   — see §5.
2. ~~**`max_filedescriptors` is lost.**~~ Confirmed and fixed — see below. `squid-conf:/etc/squid/conf.d` mounts
   *over* the directory, so the image's own snippets are replaced rather than
   added to, and Squid then sizes its fd table from the container's
   `RLIMIT_NOFILE` (commonly 1048576) instead of the 1024 the image chose.
   Note the trap recorded with it: narrowing that mount to a single file, the
   way §5 requires for the CrowdSec whitelist, would restore the image's
   `debian.conf` and its `http_access allow localnet`, which loads *before*
   ours and would silently reopen every `gw_edge` admin UI to any RFC1918
   client. The directory-level mount is load-bearing and was not written down.
3. ~~**`ubuntu/squid:6.6-24.04_beta` is a channel, not a pin.**~~ Confirmed,
   and answered by moving — see below. The tag is
   claimed to track the 24.04 archive, currently carrying Squid 6.13. If so,
   `check-tags.sh` reports no drift because the tag never moves, while the
   software under it does.
4. ~~**The per-router `tls:` blocks answer §7.6(c) — badly.**~~ Confirmed by
   three independent readings of Traefik v3.7's source, one of them trying to
   refute it, and fixed by the safe direction — see §5. Original text: Each of the eleven
   file-provider routers declares `tls: certResolver: letsencrypt` with no
   `domains`, which is claimed to discard the entrypoint's wildcard and order a
   separate single-hostname certificate per router, publishing the internal
   service map to Certificate Transparency. The entrypoint's
   `http.tls.domains` block would become live only once they are removed. The
   `authentik-outpost` router is worse: its rule is `HostRegexp`, from which
   `ParseDomains` extracts nothing, so its resolver is inert. **This is the one
   to check against `acme.json` after first issuance**, per §7.6(c) — getting
   it wrong serves no TLS at all.
5. **`HostRegexp(`^.+\.${DOMAIN}$`)` leaves the domain's dots unescaped**, so
   the outpost router also matches `a.exampleXcom`. Rewritten as
   ``Host(`*.${DOMAIN}`)`` in `authentik.yaml.tmpl`; the live test remains —
   see below.
6. ~~**`clientTrustedIPs` bypasses AppSec entirely.**~~ Confirmed in the
   plugin's `bouncer.go` at v1.7.1: `ServeHTTP` returns at
   `if isTrusted { bouncer.next.ServeHTTP(rw, req); return }`, which precedes
   both the AppSec branch and the decision cache. The WAF therefore never
   inspects `${LAN_SUBNET}` or `${WG_SUBNET}` on any chain carrying the
   middleware. No behaviour changed — that is what a trusted list is for — but
   it is now stated at the option, and in both "what LAN membership grants"
   tables, which described it only as "treated as trusted".
7. ~~**`crowdsecAppsecFailureBlock: "true"` does not fail open**~~ Confirmed; the claim was wrong, not the value — on an AppSec
   *error* (engine up, returning 500) — only on an outage. §5's row claims both
   halves fail the same way; that is true for unreachability and not for
   failure.
8. ~~**`crowdsecAppsecUnreadableBodyBlock` defaults to true**~~ Partly true, now stated explicitly —, refusing h2/h3
   bodies without a `Content-Length` on public routes, as a 403 that reads like
   a ban.
9. ~~**Vector's archive partitions by UTC day, not `${TZ}`.**~~ Confirmed, and
   fixed in two halves — see below. It happened because no `timezone` option was set — 10–11 hours out in Australia, against a header
   comment that says "day-partitioned". ~~Separately, records are filed by the
   day Vector *read* them, not the day in the record, so a restart across
   midnight files the backlog into the wrong day.~~ Fixed by `traefik_stream`
   and `container_stream` in `config/templates/vector/vector.yaml.tmpl`, save
   the unstamped Squid lines §7.27 records.
10. ~~**`docker_logs` has no checkpoint.**~~ Confirmed, and §5 now carries the
    limit — container logs written while Vector is down are lost. The Traefik access log is unaffected — it is a file
    source — but §5's durability claim is broader than that.
11. ~~**CrowdSec's file acquisition may not watch for a file that does not exist
    yet.**~~ Confirmed and fixed — Without `force_inotify: true`, a literal path matching nothing at
    startup is warned about and dropped, and `traefik` starts *after*
    `crowdsec`, so on a first bring-up the access log may never be read.
12. ~~**`DOCKER_HOST` and the `gw_socket` attachment on the CrowdSec agent are
    unused.**~~ Confirmed by reading `acquis.yaml`, which declares only file
    sources and the AppSec listener, so the docker datasource is never
    instantiated. Removed, along with the socket-proxy dependency. Re-add all
    three together with any docker acquisition.

### Second pass — resolved

Items 1, 6 and 12 were settled earlier. This pass settled the rest, each
against the pinned project's own source. Docker was unavailable throughout that
pass, so nothing below was confirmed by running it — except items 3, 5 and 9,
revisited later with the images run.

- **2 (`max_filedescriptors`) — confirmed and fixed.** The image ships
  `max_filedescriptors 1024` in `/etc/squid/conf.d/rock.conf`, which the
  directory-level mount hides. Restated in `gateway.conf.tmpl`, along with why
  the mount must stay a directory: mounting a single file instead restores the
  image's `debian.conf` and its enabled `http_access allow localnet`, which
  loads first and would undo the `internal_dst` deny.
- **3 (the Squid tag) — confirmed, and answered by moving.** `6.6-24.04_beta`
  carried Squid 6.13, built on 2025-11-24 (observed with `squid -v`); `_edge`
  carried 6.14, built on 2026-05-06; the archive was at 6.14-0ubuntu0.24.04.4.
  Both tags lacked a fix this deployment exposes (CVE-2026-47729). The pin is
  now `7.2-26.04_edge`, also a channel, but one rebuilt every few days — see
  §5. A digest pin was rejected because it freezes exactly those rebuilds.
- **5 (`HostRegexp` dots) — confirmed and rewritten; the live test remains.**
  The substituted domain's dots were unescaped, so the outpost router also
  matched `a.exampleXcom`. The impact was nil, since every name it admitted
  reached the same outpost on the same chain, but the rule in
  `config/templates/traefik/dynamic/authentik.yaml.tmpl` is now
  ``Host(`*.${DOMAIN}`) && PathPrefix(`/outpost.goauthentik.io/`)``, and since
  the L4 audit ``&& !PathPrefix(`/outpost.goauthentik.io/auth/`)`` too (§5, the
  outpost and `Authorization`); no path measured or probed below lies under
  `auth/`. At v3.7.13 a leading `*.` in `Host` stands for exactly one label,
  empty or not, compared without regard to case, and a trailing dot on the
  request or the rule is ignored (`DomainMatchHostExpression`,
  `pkg/muxer/muxer.go:23-31`; `host`, `pkg/muxer/http/matcher.go:71-122`; the
  v3 migration notes say the same since v3.7.0). Every host routed here is one
  label. Run on `traefik:v3.7.13` with all 25 routers rendered from this tree,
  file and label, on two entry points, the old rule on one and the new on the
  other, each router tagging its responses:
  - Unchanged: every one-label name, in any case and with a port. The outpost
    takes `/outpost.goauthentik.io/` on `auth`, `media`, `pve`, `requests` and
    an unrouted `x` under both rules, and `/` reaches the same router as before.
    Neither matches `${DOMAIN}` itself, nor `x` joined to it by anything but a
    dot, since the template always escaped that one.
  - No longer matched, the outpost before and 404 now: names with any or all
    of the domain's own dots replaced by another character (for
    `home.example.com`, `x.homeXexampleXcom`, `x.home-example-com`,
    `x.homeXexample.com` and `x.home.exampleXcom`), and names two or three
    labels deep.
  - Newly matched: a name with a trailing dot, and one whose first label is
    empty. `media.${DOMAIN}.` reached `jellyfin` and now reaches the outpost,
    as `media.${DOMAIN}` always has: `Host()` ignores the dot, and the regular
    expression did not. `.${DOMAIN}` answered 404 and now reaches the outpost,
    since `DomainMatchHostExpression` puts `*` in place of the first label
    whatever it holds. Both reach the same outpost on the same chain as any
    other name.

  Precedence is unchanged: both rules carry `priority: 1000`, and every other
  router on `websecure` takes its rule's length, which no legal name brings
  near 1000. The rule now names a domain, so Traefik adds an SNI route for
  `*.${DOMAIN}` with the default TLS options (logged at debug as `Adding route
  for *.<domain> with TLS options default`) in place of the catch-all that a
  rule with no domain adds (`pkg/server/router/tcp/manager.go:144`). Every
  router here uses the default options, and an SNI no router names still gets
  them from the entry point's fallback
  (`pkg/server/router/tcp/router.go:235-239`), so no connection's TLS changes;
  ACME still orders from the router's own `domains`
  (`pkg/provider/acme/provider.go:564`).

  A host the outpost's rule misses loses `sign_out` and the outpost's other
  paths, not sign-in. At Authentik 2026.8.3 forward auth handles the callback
  itself, recognised by its query, and a logout signed the same way
  (`src/outpost/proxy/application/handlers/forward.rs:98-108`); any other
  `/outpost.goauthentik.io/` path it lets through to the protected route once
  signed in. `sign_out` is served only by the outpost's own handlers
  (`application/mod.rs:127-139`), which for a protected host only the outpost
  router reaches. The access check in `validate.sh` (`covers`) now fails a
  forward-auth host on which that router's rule does not answer every path under
  the prefix but the forward-auth endpoints under `auth/`, which no router may
  hand a client (§5, the outpost and `Authorization`), and (`strays`) a rule
  that may answer any path outside it, which at priority 1000 would hand that
  path, on every host it names, to Authentik on `chain-identity`. It reads
  `Host` and `PathPrefix` alone, in the four spellings Traefik's parser
  registers for each (`pkg/rules/parser.go:43-46`) and with arguments Traefik
  accepts, and calls any other rule unreadable rather than passing it.

  It merged (PR #30) before this ran. The operator runs it from a LAN client
  inside `${ADMIN_SUBNET}`, with `D` and `P` set to `${DOMAIN}` and
  `${PI_LAN_IP}`:

  ```bash
  for h in "auth.$D" "media.$D" "pve.$D" "x.$D" "a.b.$D" "x.${D//./X}" "$D"; do
    curl -sk --resolve "$h:443:$P" -o /dev/null -w "%{http_code} $h\n" \
      "https://$h/outpost.goauthentik.io/ping"
  done
  ```

  and then reads, on the Pi, which router took each request:

  ```bash
  docker exec gw-traefik grep -F '"RequestPath":"/outpost.goauthentik.io/ping"' \
    /var/log/traefik/access.log | tail -n 7 | python3 -c '
  import json, sys
  for d in map(json.loads, sys.stdin):
      print(d["RequestHost"], d.get("RouterName") or "-", d["DownstreamStatus"])'
  ```

  once on the old rule, and again after pulling the change and running
  `make render`, whose `make validate` refuses to run until
  `HOMARR_OIDC_CLIENT_SECRET` is in `.env` (PLAN.md section 0 step 1).
  Both times `authentik-outpost@file` takes the first four
  names and never the apex; it takes `a.b` and the lookalike before the change
  only. Then, in a private window on that client, `https://pve.${DOMAIN}/`
  signs in through Authentik and lands back on Proxmox, and
  `https://pve.${DOMAIN}/outpost.goauthentik.io/sign_out` lands on Authentik's
  page at `auth.${DOMAIN}` saying "You've logged out of Proxmox VE." Only the
  outpost sends a browser there; the protected route would hand the path to
  Proxmox. That ends the outpost's sessions and the provider's tokens, not the
  Authentik session, so a later load of `pve` passes through `auth.${DOMAIN}`
  and lands on Proxmox without asking; the page's "Log out of authentik" ends
  that session too, and only after it does `pve` ask for a sign-in again. This
  step is read from Authentik 2026.8.3's source and has not been run:
  `handle_sign_out` (`handlers/mod.rs:317-360`) ends the outpost's sessions for
  the user and redirects to the provider's `end-session` endpoint, whose view
  (`authentik/providers/oauth2/views/end_session.py:133-215`) deletes the
  provider's tokens and runs its invalidation flow,
  `default-provider-invalidation-flow` per `access.yaml`, which has no stages,
  and then `SessionEndStage` (`authentik/flows/stage.py:301-349`), which shows
  the page and offers the brand's invalidation flow only as that link.
  `make validate` and `make smoke` pass on the Pi, and
  `./scripts/client-check.sh` on the client. Strike this item once all of that
  holds.
- **7 (`crowdsecAppsecFailureBlock`) — confirmed; the claim was wrong, not the
  value.** See the §5 row above.
- **8 (`crowdsecAppsecUnreadableBodyBlock`) — partly true, now stated.** The
  default is true, but the trigger is narrower than reported: it needs a body,
  HTTP/2 or 3, no `Content-Length`, *and* a POST/PUT/PATCH/DELETE. Written out
  explicitly at its existing value. One consequence at v1.7.1 turned out to be
  a defect rather than a posture: over HTTP/3 quic-go reports no
  `Content-Length` for *every* request, so, until `chain-public` was removed and
  `lan-only` added to `chain-identity` (§5, "Nothing is public but WireGuard"),
  a bodyless `DELETE` from outside the trusted ranges was refused with 403 over
  HTTP/3 while the same call over HTTP/2 succeeded. Since then no caller can
  tell the difference: a trusted one skips the plugin, and any other is refused
  by `lan-only` on both protocols. Upstream fixed it in #386 by dropping DELETE
  from the method list, which plugin v1.8.0 shipped and this repository pins
  at v1.8.1 since 2026-10-22 (§7j). Recorded in §8; the template comment says
  the list is tag-specific. Do not work around it with
  `crowdsecAppsecUnreadableBodyBlock: "false"` — at either tag that also forwards
  unreadable POST/PUT/PATCH bodies to AppSec headers-only, which is the gap the
  option exists to close.
- **9 (Vector's UTC partitions) — confirmed and fixed.** `timezone: local` now
  cuts the day directories on the container's own TZ. The second half, that
  records were filed by the day Vector *read* them, so a restart across
  midnight filed the backlog into the wrong day, needed the record's own time
  parsed in the remap, and is fixed in
  `config/templates/vector/vector.yaml.tmpl`. `traefik_stream` makes the
  access log's own `time`, logrus's RFC 3339 stamp with Traefik's offset, the
  event timestamp. `container_stream` does the same for Squid, because the
  image's entrypoint tails `access.log`, `error.log`, `store.log` and
  `cache.log` into Pebble and `tail` repeats the last ten lines of each at
  every start, which Docker stamps with the time of the repeat: an access-log
  line is filed by the `%ts.%03tu` that opens it, and a `cache.log` line by
  Squid's local stamp (`debugLogTime`), read in `${TZ}`, which `gw-squid` and
  `gw-vector` share. Nothing writes `error.log` at `SQUID_7_2`, and
  `store.log` only with `cache_store_log`, which defaults to `none`. Other
  containers' lines keep Docker's stamp, taken as they are written. A Squid
  line with no stamp of its own, such as the indented continuation of a
  message, keeps Docker's stamp, and its repeat the day of the restart; so
  does a `cache.log` line stamped in the hour that repeats when daylight
  saving ends, a time that names two instants, which chrono 0.4.45 refuses
  (`Parsed::to_datetime_with_timezone`). §7.27 records that residue. A Traefik
  line without a readable `time` keeps the time Vector read it, is marked
  `gw_time_from: read`, and is reported at warn; a `gw-squid` line on Docker's
  stamp is marked `gw_time_from: docker` and is not reported, because Pebble's
  own lines and Squid's unstamped ones are part of normal running. Days are
  `${TZ}` days, not UTC ones, but the sink fixes its offset when it is built
  (`timezone_to_offset` at 0.59.0), so where `${TZ}` keeps daylight saving the
  boundary is an hour out from each change until Vector next starts: under
  `Australia/Sydney`, started at +10:00, a line stamped 00:30 +11:00 after the
  first midnight of daylight saving went to the day before. Run on
  `timberio/vector:0.58.0-alpine` with the rendered pipeline: a Traefik line
  stamped 23:59:30 on one day and a backlog stamped 00:00:30 the next, read on
  a third day either side of a restart, went to the first two days' files,
  where the old remap put both in the third; a line with no readable time went
  to the third, marked. With the real `docker_logs` source and the rock
  running the rendered `gateway.conf`, access-log and `cache.log` lines
  stamped either side of that midnight, written while Squid was stopped and
  repeated by `tail` when it started on the third day, went to their own days,
  and an indented continuation to the third, marked; the old remap put them
  all in the third.
- **10 (`docker_logs` has no checkpoint) — confirmed.** §5's Vector row now
  carries the limit.
- **11 (`force_inotify`) — confirmed and fixed.** Added to `acquis.yaml`.

### Third pass — §7.7 re-derived

The 80 candidates §7.7 closes with, one entry each: the claim, the verdict, the
source at the pinned tag, and where a confirmed one was fixed or recorded.
Plugin v1.7.1, CrowdSec v1.8.1, cs-firewall-bouncer v0.0.36, Traefik v3.7.13,
Authentik 2026.8.3 and Squid `SQUID_7_2` unless a line names another. A
refuted one's mechanism is usually real and harmless here; the line says why.
Do not act on these again.

- **plugin-01, AppSec's 401 at start-up fails the WAF closed — refuted.** The
  LAPI starts first in the same process and the entrypoint registers
  `BOUNCER_KEY_*` before `exec crowdsec` (`cmd/crowdsec/serve.go:358-385`,
  `build/docker/docker_start.sh:471-512`); the cold-cache case that does occur
  is agent-18.
- **plugin-02, the default 10 MiB body limit makes the engine drop an oversized
  body — confirmed false.** Only the first 10485760 bytes reach AppSec
  (`bouncer.go:762-772`; engine `pkg/appsec/request.go:338`). Fixed:
  `crowdsecAppsecBodyLimit: "65536"` (§5).
- **plugin-03, a request that outlasts the 10 s AppSec timeout passes
  uninspected — refuted.** True (`bouncer.go:252-258, 790-796`), but `lan-only`
  refuses every such caller and the engine still alerts and bans.
- **plugin-04, an expiring decision deletes a longer one for the same address —
  refuted.** The LAPI lists a value as deleted only when no longer decision for
  it remains (`pkg/database/decisions.go:159-184`).
- **plugin-05, `updateMaxFailure: "-1"` never resyncs after an outage, a restore
  or a re-registration — refuted.** The per-bouncer cursor moves only on a
  successful pull (`pkg/apiserver/controllers/v1/decisions.go:306-326`),
  `restore.sh` restarts Traefik, and a re-registered key starts at cursor 0.
- **plugin-06, the community blocklist's start-up pull always times out on a Pi
  — refuted.** 15,000 decisions took 1.3-1.4 s at a quarter of a CPU
  (`bouncer.go:250, 721`).
- **plugin-07, `streamStartupBlock` stalls every route at boot — refuted.** The
  LAPI refuses connections until it answers
  (`pkg/apiserver/apiserver.go:367-411`); only a wedged one costs a single 10 s
  stall per Traefik process.
- **plugin-08, `forwardedHeadersTrustedIPs` let a LAN source declare its client
  address — confirmed false.** The entry point deletes `X-Forwarded-For`
  (`pkg/middlewares/forwardedheaders/forwarded_header.go`; plugin
  `pkg/ip/ip.go:96-116`). Fixed: the option is gone from `crowdsec.yaml.tmpl`
  (§5).
- **plugin-09, the plugin would take a forged `X-Forwarded-For` once an entry
  point trusts one — confirmed, latent.** Traefik
  `forwarded_header.go:117-120`; plugin `pkg/ip/ip.go:96-129`. Fixed:
  `validate.sh` fails an entry point that sets `forwardedHeaders`, and a plugin
  middleware that sets `forwardedHeadersCustomName`, which reaches the same end
  through a header Traefik leaves alone (`ip.go:23-43`), or
  `forwardedHeadersTrustedIPs`.
- **plugin-10, docs/03 and the README promise AppSec protection that no admitted
  request gets — refuted.** The mechanism is real (agent-19,
  `bouncer.go:355-358`), but those sentences were true.
- **plugin-11, every untrusted body is buffered twice before `lan-only` refuses
  it — confirmed.** `bouncer.go:763-772`; 50 parallel 10 MiB uploads took
  Traefik to 2.2 GB. Fixed with plugin-02.
- **plugin-12, no caller here can see §8's HTTP/3 `DELETE` 403 — confirmed.**
  Only an untrusted caller reaches the refusal (`bouncer.go:341-358, 736-760`),
  and HTTP/3 shares HTTP/2's handler (Traefik
  `server_entrypoint_tcp_http3.go:67`). Recorded: §8's row and §7a item 8.
- **plugin-13, at INFO the plugin logs no ban and no AppSec refusal —
  confirmed.** `bouncer.go:443-472, 491`. Recorded: the §8 row and
  `crowdsec.yaml.tmpl` say to read it at DEBUG.
- **plugin-14, an outage keeps both protection and availability — confirmed
  false.** With `updateMaxFailure: "-1"` the stream never turns unhealthy and
  cached bans expire (`bouncer.go:393-399, 499-511`). Fixed:
  docs/03-security.md says stream mode picks availability.
- **plugin-15, AppSec inspects the Pi's own bridge-sourced requests — refuted.**
  True (`bouncer.go:347-358`), but `lan-only` refuses them whatever AppSec says.
- **plugin-16, only a forward put back on the router reaches the tripwire —
  confirmed false.** DMZ hosts and the Pi's containers do too. Fixed:
  `middlewares.yaml.tmpl`, §4, the README and docs/03.
- **plugin-17, nothing holds `clientTrustedIPs` equal to `lan-only` — refuted.**
  True, and no invariant asks it: a caller in one list alone is either refused
  by `lan-only` uninspected or inspected and then admitted
  (`bouncer.go:341-358`), and neither opens a route. `validate.sh` holds the
  two equal all the same: a range added to the list alone, such as the DMZ's,
  is let through with no ban lookup and no AppSec, so the tripwire never
  judges it.
- **plugin-18, unreadable bodies on methods other than POST, PUT, PATCH and
  `DELETE` pass uninspected — refuted.** True (`bouncer.go:735-761`), but no
  inspected caller reaches a backend.
- **plugin-19, range decisions are not matched at the HTTP layer — confirmed,
  and the host bouncer misses them too.** `bouncer.go:367, 672`. Recorded: §8's
  range row and docs/03.
- **plugin-20, a key outside the plugin's header pattern leaves every `crowdsec`
  chain unbuilt — confirmed.** `pkg/configuration/configuration.go:380-386`.
  Fixed: `validate.sh` holds `CROWDSEC_BOUNCER_KEY` to an alphabet narrower
  than the pattern's (§5).
- **plugin-21, option names might be matched by case and dropped — refuted.**
  Traefik decodes with `strings.EqualFold` on field names
  (`pkg/plugins/middlewareyaegi.go:94-98`, mapstructure 8508981c8b6c).
- **plugin-22, the decision stream keeps the key Traefik started with —
  confirmed.** `bouncer.go:300-324`. Fixed: §5's reload row, `setup.sh`'s
  comment and `make smoke`'s message.
- **plugin-23, the README's AppSec opt-out breaks the agent or saves nothing —
  confirmed.** An acquisition naming an absent appsec-config ends the agent
  (`pkg/acquisition/modules/appsec/config.go:248-262`), and leaving
  `COLLECTIONS` removes nothing installed
  (`build/docker/docker_start.sh:224-226`). Fixed: the README names all three
  files.
- **plugin-24, the v3.7.13 floor rested on a trailer path no backend sees —
  confirmed.** The plugin reads a body only for an untrusted caller
  (`bouncer.go:341-358, 762-772`), whom `lan-only` refuses; the trailer fix is
  Traefik `pkg/proxy/httputil/proxy.go:110-121`. Fixed: the §5 Traefik row
  rests it on CVE-2026-88009 and CVE-2026-88008.
- **plugin-25, decisions other than ban are not enforced — refuted.** True
  (`bouncer.go:662-672`), but nothing here makes another type, and a captcha
  fails closed.
- **plugin-26, the plugin's 403 carries no security headers — refuted.**
  Deliberate and harmless (`bouncer.go:443-453`).
- **plugin-27, usage metrics are refused and logged every 10 minutes —
  refuted.** The LAPI accepts them; only the boot-time line is real
  (`bouncer.go:513-533, 820-879`).
- **plugin-28, `defaultDecisionSeconds` caps streamed decisions — refuted.**
  Read only in live mode (`bouncer.go:536-596`).
- **plugin-29, §7.7 called the plugin cluster unverified — confirmed.** Fixed:
  §7.7 is closed.
- **agent-01, the community blocklist is enforced on every port, WireGuard's
  included, past the parser whitelist — confirmed.**
  `pkg/apiserver/apic.go:850-878`. Recorded: docs/03, the README and a §8 row,
  with the allowlist remedy.
- **agent-02, a refused enrol key stops the agent at every start — confirmed.**
  `build/docker/docker_start.sh:6, 425-438`. Fixed: `stacks/security.yaml` no
  longer enrols (§5).
- **agent-03, a bouncer restart during an outage drops every kernel ban —
  confirmed, narrowed.** `cmd/root.go:188-192`,
  `pkg/nftables/nftables_context.go:421-436`. Recorded: docs/03 and §8.
- **agent-04, hub content floats under the pinned image — confirmed.**
  `docker_start.sh` runs `cscli hub upgrade`. Recorded: a §5 row and §6.
- **agent-05, an enrolled console can add decisions no whitelist sees —
  confirmed.** `pkg/apiserver/papi.go`. Fixed with agent-02.
- **agent-06, the agent runs offline without an enrol key — confirmed false.**
  `pkg/apiserver/apic.go:36, 565-610`; `build/docker/docker_start.sh:414-438`.
  Fixed: docs/03 says what the Central API sees.
- **agent-07, the hub has no Authentik parser — confirmed false.**
  `firix/authentik-logs`. Fixed: §7.6 (a), `acquis.yaml` and docs/03.
- **agent-08, adopting it would ban no one — confirmed.** Every caller is
  whitelisted (`pkg/parser/whitelist.go:40-70`; hub
  `parsers/s01-parse/firix/authentik-logs.yaml`). Recorded: §7.6 (a).
- **agent-09, third-party hub items already run here — confirmed.**
  `ltsich/http-w00tw00t` and `LePresidente/http-generic-401-bf`, `-403-bf`.
  Recorded: §7.6 (a).
- **agent-10, the reason for keeping `crowdsecurity/linux` omitted `non-syslog`
  — confirmed.** Fixed: `stacks/security.yaml` and its §5 row.
- **agent-11, a whitelisted address can still be banned by hand — confirmed.**
  `pkg/parser/whitelist.go:42-74` runs on parsed events only. Fixed: `make ban`
  refuses one, in its IPv4-mapped spelling too (`Makefile`).
- **agent-12, the host bouncer never lengthens a kernel ban — confirmed.**
  `pkg/nftables/nftables.go:173-251`. Fixed: `make ban` restarts it when the
  address is already banned.
- **agent-13, the ban policy lives in the image's `profiles.yaml`, frozen by the
  volume — confirmed.** `config/profiles.yaml`;
  `build/docker/docker_start.sh:321-332` copies it once. Recorded: a §5 row.
- **agent-14, CrowdSec reads the access log from its end at every start —
  confirmed.** `pkg/acquisition/modules/file/run.go`. Recorded: a §5 row with
  the replay command, and `acquis.yaml`.
- **agent-15, lines between logrotate's rename and Traefik's reopen are never
  read — confirmed.** logrotate 3.22.0 `logrotate.c:2206-2268`. Recorded:
  `schedule.sh`, docs/03, §5 and §8.
- **agent-16, nothing checked that CrowdSec parses, attributes and inspects —
  confirmed, one mode refuted.** `pkg/acquisition/acquisition.go:319-412`,
  `pkg/acquisition/modules/appsec/config.go:187-297`. Fixed: `make smoke`
  checks all three, AppSec only while the plugin asks it (§7.9).
- **agent-17, one AppSec runner can be held so other requests pass uninspected —
  unverified.** Its verifier did not finish; §7.7 gives the test on the Pi.
- **agent-18, AppSec answers 401 while its key cache is cold and the LAPI slow —
  confirmed.** `pkg/acquisition/modules/appsec/config.go:389-436`. Recorded: the
  §5 fail-open row, `crowdsec.yaml.tmpl` and docs/03.
- **agent-19, AppSec stops no payload before a backend — confirmed.** A caller
  `lan-only` admits returns before AppSec (`bouncer.go:355-358, 488-496`), and
  both judge the TCP peer (Traefik `forwarded_header.go:117-120`). Fixed: §4,
  the README and docs/03.
- **agent-20, as plugin-23 — confirmed.** Fixed there.
- **agent-21, enrolment shares query strings with the console — confirmed.**
  `pkg/csconfig/console.go`. Fixed: hand enrolment with context off, which
  `make smoke` checks.
- **agent-22, metrics and pprof on 6060 leak to the bridge — refuted.** Real
  (`cmd/crowdsec/metrics.go:92-94`), but whoever reaches it already holds what
  it shows.
- **agent-23, a caller's own PTR record spares it every ban — confirmed.**
  `pkg/parser/enrich_dns.go`. Fixed: `stacks/security.yaml` disables
  `seo-bots-whitelist`, which `validate.sh` checks; the two collections it
  taints are no longer upgraded (`pkg/hubops/download.go:47-50`, §5).
- **agent-24, `cdn-whitelist` spares Cloudflare's addresses — refuted.** None
  reaches the logs CrowdSec reads (hub
  `postoverflows/s01-whitelist/crowdsecurity/cdn-whitelist.yaml`; nothing is
  published, and Traefik logs the TCP peer, `forwarded_header.go:118-119`).
- **agent-25, a changed `acquis.yaml` never reaches the agent — confirmed.**
  Acquisition is read at start and on SIGHUP alone (`cmd/crowdsec/serve.go:72,
  263, 378`). Fixed: `setup.sh`'s `rendered_state` hashes `STATIC_READS`, and
  `validate.sh` fails a file mounted from `config/static` that it omits.
- **agent-26, a `.yaml.local` overrides the bouncer's file — confirmed.**
  go-cs-lib v0.0.25 `csyaml`. Fixed: `bouncer-setup.sh` and `make smoke` refuse
  one.
- **agent-27, the host bouncer drops replies to the Pi's own connections —
  confirmed.** `pkg/nftables/nftables_context.go:275-335`. Recorded: docs/03,
  the README and §8.
- **agent-28, v0.0.38 makes "0.0.36, the newest stable bouncer" stale —
  refuted.** v0.0.38 is a pre-release the apt source does not serve.
- **agent-29, Authentik may not log a failed login at INFO — refuted.**
  `authentik/stages/password/stage.py:65-71`,
  `authentik/events/signals.py:94-109`.
- **docs-01, WireGuard peers reach the apps VM past Traefik — confirmed.**
  Fixed: `gateway.nft.tmpl` drops them, and `validate.sh`'s walk requires it.
- **docs-02, an outage leaves the kernel layer as it was — confirmed false.**
  Fixed with agent-03.
- **docs-03, a flush loses bans until the next refresh — confirmed false: until
  the bouncer restarts.** The sets are built at start and only added to
  (`cmd/root.go:183-192`, `pkg/nftables/nftables_context.go:393-419`). Fixed:
  docs/03, `gateway.nft.tmpl` and §8.
- **docs-04, as agent-06 — confirmed.** Fixed there.
- **docs-05, as plugin-23 — confirmed.** Fixed there.
- **docs-06, docs/02 listed `forwardedHeadersTrustedIPs` as a grant —
  confirmed.** Fixed with plugin-08.
- **docs-07, Squid resolves containers by name — confirmed false.**
  `dns_nameservers` replaces Docker's resolver
  (`src/dns_internal.cc:1602-1605`). Fixed: the README, `gateway.conf.tmpl`, §5
  and §8.
- **docs-08, DMZ and VPN clients pass through Squid — confirmed false.** Fixed:
  docs/02, and `validate.sh` fails a DMZ grant to any other container port on
  any bridge.
- **docs-09, an unfetchable plugin is fatal, and otherwise serves without the
  bouncer — confirmed false.** Fatal only with `abortOnPluginFailure`, else 404
  (`cmd/traefik/traefik.go:248-255`). Fixed: docs/03 and the §5 module-path row.
- **docs-10, the bouncer's package name is the one thing not pinned — confirmed
  false: its version floats.** Fixed: docs/03 and `bouncer-setup.sh`.
- **docs-11, the media VM sits behind `chain-internal` and the tunnel is its
  login — confirmed false.** `media.yaml.tmpl` puts only `jellyfin` and `seerr`
  on `chain-internal` and twelve routers on `chain-admin`. Fixed:
  docs/04-services.md's placement section.
- **docs-12, an LDAP bind appends a TOTP code — confirmed, conditional on the
  hand-made provider.** Only with `mfa_support` on and the second factor in its
  bind flow (Authentik `internal/outpost/flow/solvers_mfa.go:11-37`,
  `internal/outpost/ldap/bind/direct/bind.go:17`). Recorded: answered by the
  outpost's retirement (PLAN.md M3, D5).
- **docs-13, `intercept_header_auth` off stops an app password skipping the
  second factor — confirmed false.** The outpost signs the header in either way
  (Authentik `src/outpost/proxy/auth.rs:214-269`). Fixed: `authRequestHeaders`
  in `middlewares.yaml.tmpl`, `authentik-outpost` leaves out `/auth/`, and
  `validate.sh` checks both, a list written as a string and every path under
  `/auth/` included (§5).
- **docs-14, CrowdSec loses the access log after a rotation — refuted.** It
  follows the new file (nxadm/tail v1.4.11); the reopen window is agent-15.
- **docs-15, `curl -sI` proves `chain-internal` admits the LAN — confirmed
  false.** `api@internal` answers HEAD 405 (`pkg/api/dashboard/dashboard.go`).
  Fixed: docs/02, docs/05 and docs/06 use a GET.
- **docs-16, `make validate` fails every looser route sharing a host with
  `chain-admin` — confirmed, bar `authentik-outpost`.** Fixed: docs/03,
  invariant 12 and `validate.sh`'s message name it.
- **docs-17, the Proxmox routes are on `chain-authenticated` and pass only on
  200 — confirmed false.** `chain-admin`, any 2xx
  (`pkg/middlewares/auth/forward.go:285`). Fixed: docs/03 and its first diagram.
- **docs-18, the bouncer key is rendered into the middleware — confirmed
  false.** Fixed: docs/03, and `validate.sh` fails a rendered `traefik/dynamic`
  that carries it, and a key too short to tell from chance.
- **docs-19, the hub has no Authentik parser — confirmed false.** Fixed with
  agent-07.
- **docs-20, Debian, Ubuntu and Proxmox repositories are plain HTTP by default —
  confirmed false for Debian's cloud images and Proxmox's enterprise
  repositories.** `debian-cloud-images`
  `config_space/13/files/etc/apt/mirrors/`, read from GitHub copies,
  salsa.debian.org being unreachable (unverified upstream); pve-docs
  `pve-package-repos.adoc`. Fixed: docs/02 and the §5 Squid row.
- **docs-21, package indexes fetched by hash escape revalidation — refuted.**
  apt's `Cache-Control: max-age=0` still forces it (`src/refresh.cc:405-423`;
  apt 3.0.3).
- **docs-22, the plugin screens only DMZ hosts and router mistakes — confirmed
  false: the Pi's containers too.** Fixed with plugin-16.

---

## 7b. The apps and personal VMs — what was run, 2026-10-09

The wiring of selfhost-apps and selfhost-personal was proved on scratch
copies of this tree, never the repository, with a test `.env` made by
`./scripts/setup.sh --only env` and given non-placeholder `DOMAIN`,
`WG_HOST`, `ACME_EMAIL`, `CF_DNS_API_TOKEN` and `SECURITY_CONTACT`. What each
showed is in the §5 row it supports; this is the list, with what was only
read.

Run:

- **Before the change**, `validate.sh` at 3318c9b passed: exit 0, 79 OK.
- **The env step** wrote "thirteen generated secrets", the four new ones
  distinct 64-hex values, no `generate-with` left.
- **The old `validate.sh` against the new tree** failed three lines, all from
  the recovery probe at `192.168.0.23`, the address the VM list it held did
  not name: the drift invariant 15 now fails directly.
- **`validate.sh` as changed**, with the real sibling checkouts, partial and
  with no `.env`: exit 0, 89 OK, no FAIL, failover off and on
  (`DNS_VIP=192.168.0.53`, `STANDBY_LAN_IP=192.168.0.3`); 7 apps and 5
  personal ports and monitors agreeing, the four clients' IDs, issuers,
  endpoints, return addresses and scopes agreeing, each `.env` comparison a
  note. With copies of the three siblings given a `.env` aligned to the test
  one: 97 OK, shared values, profiles and client secrets agreeing.
- **Sixty-two crafted breakages**, each on its own copy, each caught by name:
  the VM lists, addresses, the firewall drop and the recovery refusal (§5);
  `chain-personal` and the bindings on it; the four clients' binding,
  grants, redirect matching and return route; `personal`'s place among the
  groups; the worker's and the server's secrets; the four secrets in `.env`;
  and on the siblings' side ports, syntax, health paths, profiles, service
  names, self-addresses, discovery slug, issuer, redirect, scopes, client
  IDs and secrets, shared values and profiles, and a checkout or `.env`
  missing (each a note). In the full run 61 matched; the sibling with no
  `.env` gave its note in words the harness did not yet expect, and matched
  when rerun against the wording the check now prints.
- **Traefik v3.7.14**, on a file provider: a router with
  `observability.accessLogs: false` logged nothing for a request with a
  query, one without it logged the query; a health check that followed an
  absolute redirect failed and took its server out (503), one told not to
  follow stayed healthy. Every rendered tree loaded with the API on: 26
  routers before, 37 after, the only disabled ones in both `dmz-api` and
  `authentik-outpost`, whose CrowdSec plugin could not be downloaded there;
  all twelve new routers enabled on their chains, backends and health paths;
  the set of warnings and errors unchanged.
- **`authentik-blueprints.sh --expected`**: four groups; 30 forward-auth
  providers, `api`, `mediahub` and the apps VM's seven unbound, the personal
  VM's five bound to `personal` alone; the outpost listing all 30; four
  clients with their IDs, redirects, grants and key, each secret's hash that
  of its `.env` value. Its comparison, driven with a live state built from
  the declaration and read back through the live read's group filter, named
  nothing, then each crafted drift (§5, the row on `personal`); one run that
  had not loaded `.env` passed a missing secret vacuously, and was rerun with
  it loaded.
- **`uptime-kuma.sh --expected`**: 39 monitors, six set aside, groups in
  status-page order; each VM's profiles gating its own group alone (§5).
- **Vector 0.59.0** running `remote.yaml.tmpl`'s remap over access-log
  lines: Ghostfolio's `/auth/<JWT>`, Actual's `token=` and a `code` and
  `state` joined by `\u0026` came out `REDACTED`; `/api/v1/auth/anonymous`
  and `/en/authors/eyJunk` were left whole.
- **`dmz-setup.sh`'s address check**, lifted out, since the script loads the
  host's firewall: `192.168.0.23` passed; `192.168.0.023`, `personal.lan`
  and an empty value were refused.
- **Compose** parsed the full `.env`, and refused it without
  `VM_PERSONAL_HOST`, `ACTUAL_OIDC_CLIENT_SECRET` or
  `LINKDING_OIDC_CLIENT_SECRET`, each by name.
- **`bash -n`, and `shellcheck -x -S warning`** 0.11.0, from the
  shellcheck-py wheel in a scratch environment: `validate.sh` and the eight
  other changed scripts clean.
- **The documentation**: `validate.sh`'s diagram check passed all 17, and
  failed `docs/08-proxmox.md`'s with `VM_PERSONAL_HOST` taken out of
  `.env.example`; mermaid 11.4.1's own parser, under jsdom, parsed all 17
  and refused a broken block. No browser was at hand, so none was rendered,
  and whether the new labels overlap is unseen.

Read, not run:

- Anything applied to Authentik: its image could not be pulled, so the new
  group, providers, clients and the two mappings' expressions were never
  applied to 2026.8.3, nor was the live read that now lists `personal`
  (§7.35).
- The nftables drop and the recovery refusal for the personal VM on a kernel
  or through Traefik: each was proved by `validate.sh`'s walk and probe
  alone (§5).
- Monica's `/login` with a database behind it, the headers' effect in a
  browser (§7.36), and whether the 2026.8.3 outpost logs a search through
  `rd` (§7.34).
- The sibling `.env` comparisons against the real checkouts, which had none
  (§7.37).

Re-run once both siblings had had two rounds of fixes (linkding naming
`OIDC_RP_SCOPES`, Monica's mail on 465, ConvertX one conversion at a time),
on scratch copies of this tree, the three siblings and the standby, with
`.env` files made to agree: this one's by `./scripts/setup.sh --only env`
and the values it leaves to the owner, with `APPS_PROFILES=paste,watch`;
each sibling's from its `.env.example`, holding this one's `DOMAIN`,
`PI_LAN_IP`, `ADMIN_SUBNET` and its address, its `COMPOSE_PROFILES` equal
to the copy here, the client secrets equal to these, and its own secrets in
the shapes its env step makes:

- **`validate.sh`** with `MEDIA_REPO`, `APPS_REPO`, `PERSONAL_REPO` and
  `STANDBY_REPO` at the copies: exit 0, 100 OK, no FAIL; against the real
  sibling checkouts, which have no `.env`: 92 OK, no FAIL. Each sibling's own
  `validate.sh` on its copy, shellcheck on the path: exit 0 and no FAIL for
  each, 16 OK for selfhost-apps and for selfhost-personal, 14 for
  selfhost-media.
- **A hole, closed.** Nothing compared Traefik's health check of a VM's route
  with anything, though the §5 row on the siblings and the §8 row on a 503
  said the parity did: Wallos's health path changed there and corrected in
  its monitor alone, Wallos's check here asking `/`, and linkding's asking
  Actual's port each passed, exit 0 and no FAIL — a route that would answer
  503 with its service up. `sibling_parity` now holds each such check to the
  service's own healthcheck, on the container port the port it checks maps
  to, as it holds the monitor (invariant 16); those three, and SearXNG's
  path changed there and in its monitor, now fail by name.
- **Thirty-one crafted breakages**, each on its own copy, each caught by
  name: a port moved on either side, and a container port; a health path
  changed there, in a monitor, or in Traefik's check alone, and its port; a
  client secret differing on either side, Jellyfin's among them; a client
  ID, an issuer, a JWKS slug, a return address, a scope and a host
  differing; `COMPOSE_PROFILES` differing from either side's copy, a
  profile renamed and a service renamed; and `DOMAIN`, `PI_LAN_IP`,
  `ADMIN_SUBNET` and the VM's address differing.
- **`bash -n`, and `shellcheck -x -S warning`** 0.11.0: `validate.sh` clean,
  its one style note (SC2001, line 363) as at 39833fd.

## 7c. The banner and the host — what was run, 2026-10-11

The banner was proved on scratch copies of this tree and its siblings, never
the repositories, with a test `.env` made as §7b's was. Homepage v2.4.0
(`sha256:643bd0be…`) ran from the Compose model, on stand-ins for its external
network and volume. What each showed is in the §5 row it supports; this is
the list, with what was only read.

Run:

- **The image.** The owner's file, 70,784 bytes, with its APP1 (EXIF, 1,666
  bytes) and APP11 (13,803 bytes) segments dropped and nothing else: 55,311
  bytes, sha256 `3a17116c…82299`, every decoded pixel the same as the
  original's.
- **Before the change**, `validate.sh` through the contract harness: exit 0,
  100 OK.
- **Homepage with the mount**, as nobody on a read-only root: the image
  read-only at `/app/public/images/purplecoral-header.jpg`;
  `/images/purplecoral-header.jpg` with `admin.${DOMAIN}`'s `Host` 200,
  `image/jpeg`, the same 55,311 bytes, and with `homepage:3000`'s 200; a
  foreign `Host` 400; the image's own file in that directory still served;
  an image not mounted 404; `custom.css` served as rendered.
- **In Playwright's Chromium**, screenshots at 390, 1280 and 1920 px wide:
  the banner 350 by 116.7, 1208 by 240 and 1720 by 240 px, its edges on the
  tiles', its corners theirs, 16 px above the widgets. Swept from 320 to
  3840 px: the brand whole at every width and no sideways scroll.
- **`validate.sh` as changed**: exit 0, 100 OK, no FAIL, its Homepage line
  naming `purplecoral-header.jpg` alone.
- **Eleven crafted breakages**, each on its own copy, each caught by name:
  the image's mount removed, made writable, widened to the directory or
  renamed, or joined by a file from outside `config/static/homepage`; the
  image deleted; the stylesheet naming another host, importing one, or
  naming the image by a relative path or another name; the image left out of
  `STATIC_READS`. Two benign variants passed, 100 OK and no FAIL: the image
  named in single quotes with a query string, and another host's address in a
  comment.

Read, not run:

- **docs/08-proxmox.md's sizing**: arithmetic from the guests' own
  measurements and Proxmox's stated defaults (ballooning's 80% target,
  `ksmtuned`'s fifth, the installer's ZFS cache at a tenth of memory). There
  is no Proxmox host here.

## 7d. The Security group — what was run, 2026-10-13

The Security group was proved on scratch copies of this tree and its siblings,
never the repositories, with a test `.env` made as §7b's was. CrowdSec v1.8.1
ran offline as `gw-crowdsec`, from what its image ships, since this host
cannot reach the hub: its `crowdsecurity/linux` collection, the GeoLite2
databases, and a machine registered locally. Homepage v2.4.0 ran from the
Compose model, on stand-ins for its external networks and volumes. What each
showed is in the §5 row it supports; this is the list, with what was only
read.

Run:

- **Before the change**, `validate.sh` through the contract harness: exit 0,
  100 OK, as §7c left it.
- **The alerts.** Failed SSH logins written to a file CrowdSec tails gave one
  `ssh-bf` alert with the scenario in simulation and three without, from
  sources in Russia, Germany and Hong Kong, enriched with their country and
  network; then a ban by hand and three imported. `cscli alerts list -o json -l
  0 --since 24h` held all six, the simulated one flagged, each with its kind;
  `cscli metrics show decisions -o json` counted three bans from `crowdsec`,
  one from `cscli` and three from `cscli-import`.
- **`crowdsec-summary.sh`.** `--seed` wrote the placeholder, and again left
  it; a run wrote 3 detections, 1 in simulation, 0 AppSec blocks and 7 bans,
  the scenarios, sources and newest detections. With `gw-crowdsec` stopped it
  exited 1, naming why, and left the summary as it was, with no file beside it.
- **Homepage**, as nobody on a read-only root, with the volume read-only at
  `/app/public/security`: each of the four tiles read the summary through
  Homepage's own proxy, 200, and `/api/services` gave the browser each
  widget's mappings and refresh alone, no address. A summary replaced by a
  rename was served at once. Started with no summary, the CrowdSec tile read
  404, and still did once the placeholder was seeded, until Homepage
  restarted; then the placeholder, then the next summary.
- **In Playwright's Chromium**, at 390, 1280 and 1920 px: the Security group
  between Gateway and Servers, four tiles to a row from 1280 and one on a
  phone, no sideways scroll, and no request to any host but
  `admin.${DOMAIN}`.
- **`smoke.sh`'s new block**, its probe run in that Homepage and its verdict
  fed what came back: 4 tiles read, 2 minutes old, passed; an hour old, and
  404s, each failed by name; a dashboard with no Security group, silent.
- **`validate.sh` as changed**: exit 0, 100 OK, no FAIL.
- **Twelve crafted breakages**, each on its own copy, each caught by name: a
  widget asking the LAPI, given basic auth, a header or a method; the volume
  mounted writable, as a bind of another directory, or another volume in its
  place, or not at all; `host-prep.sh` not seeding it or not making it;
  `schedule.sh` not starting the timer; a Security tile linking to a name no
  router takes. Two benign variants passed, 100 OK and no FAIL: no Security
  group at all, and another refresh interval.
- **`bash -n`, and `shellcheck -x -S warning`** 0.11.0: clean, and no style
  note more than `dev` had.

Read, not run:

- **AppSec's alerts as `waf`.** The kind is taken from `cscli alerts list
  --kind` at v1.8.1; the offline CrowdSec had no AppSec rules to raise one.
- **The timer itself.** `schedule.sh`'s units were read, not installed: there
  is no systemd here.

## 7e. The verification's fixes — what was run, 2026-10-16 and 17

The verification of 2026-10-16 confirmed twenty-one findings here, two of
them one defect, and left two contested; the owner asked for the confirmed
ones fixed in one round. Each fix was proved on scratch copies of this tree
and its siblings, never the repositories, with §7b's contract `.env` set.
Docker's daemon was not running on the host this round ran on, and starting
it was not permitted, so on 2026-10-16 nothing here ran in a container. On
2026-10-17, with Docker running, Authentik, Homepage and Traefik were run
from this tree, which closed §7.38 too: *Run in containers, 2026-10-17*
below. *Read, not run* keeps what still was not. The decisions are in §5's
rows, dated; the gap left is §7.39. A review of the fixes, the same day,
found three of the new checks wrong and some of this record missing; its
corrections are below with the rest.

Run:

- **Before**, `validate.sh` at `HEAD` through the contract harness: exit 0,
  100 OK.
- **The personal clients' return paths.** At `HEAD`, linkding's client
  returning to `/oidc/callback`, without its slash, passed with 100 OK. Now
  Actual's at `/openid/callback/`, Ghostfolio's at `/api/oidc/callback` and
  linkding's at `/oidc/callback` each fail by name, the path the app builds
  beside the one the client allows, as Wallos's named one does. Ghostfolio
  given `OIDC_CALLBACK_URL` is held to that: the right path passed and a wrong
  one failed. An image the check does not know is noted, and the OK line then
  claims no return path.
- **The dashboard's checks**, each crafted breakage on its own copy, at `HEAD`
  and now: a Security tile given `siteMonitor` or `ping`; a mapping given
  `target`; `host-prep.sh`'s seed, `schedule.sh`'s `enable --now` and the
  unit's `ExecStart` each commented out; a stylesheet asking another host
  through `URL(`, `image-set(`, `-webkit-image-set(`, `u\72l(` and `@IMPORT`.
  At `HEAD` all eleven passed, 100 OK; now each fails by name. Benign
  variants, each 100 OK and no FAIL: the volume's line with a trailing
  comment, which `HEAD` failed; the seed's with one; `URL( "/images/…" )` and
  an `image-set()` naming the served image; and §7d's two, no Security group
  at all and another refresh interval.
- **`cache-report.sh`** on a crafted `access.log` of Squid 7.2's own lines, a
  stand-in answering for `docker`, under mawk. At `HEAD` five refusals and
  three connections that sent no request made 3 tunnels and 10 plain
  requests, 8 of them "fetched from upstream", four clients using the proxy,
  and two refused LAN addresses among the cacheable origins. Now 1 tunnel, 4
  plain requests of which 2 came from the cache, 5 refused and 3 never a
  request; one client, and the two refused sources listed apart with the last
  address each asked for. A request that went upstream and failed still
  counts as fetched, and its origin as cacheable: one of those 2 is
  `TCP_MISS_ABORTED/503` to `ftp.example.org`. The report counts what Squid
  asked of the internet, not what came back, so that was left as it is.
- **`adguard-filters.sh`** with no credentials in `.env` and stdin closed,
  stand-ins for `docker` and `curl`: at `HEAD` it posted
  `{"name": "", "password": ""}` to `/control/login` and blamed the wizard's
  account; now it asks AdGuard nothing and exits 1, saying why.
- **`restore.sh`'s exit message**: its own `restore_exit` and traps, with a
  restore's state file present, sent SIGINT, SIGTERM or SIGHUP as a process
  group. At `HEAD` each killed it with nothing said; now it exits 130, 143 or
  129, saying where the old database is and how a second run resumes.
- **The summary timer**: `systemd-analyze verify` (systemd 255) passed the
  unit with `AccuracySec=1s`, and `calendar` reads `*:0/2:30` as
  `*-*-* *:00/2:30`.
- **Homepage's health check**: the command in `stacks/observability.yaml`,
  run by dash against a stand-in answering `/api/healthcheck` and
  `/api/revalidate`, busybox's `wget` options mapped onto curl, and a new
  directory for `/tmp` at each start. A start's first check rebuilt the page
  once and its later checks did not; the next start rebuilt it again; a
  rebuild that failed left the check passing and was made at the next one;
  and a Homepage not answering failed the check, with no rebuild asked. Its
  timeout is ten seconds now, not five, for the two requests a start's first
  check makes.
- **The Latest tile**, in Playwright's Chromium: rows drawn with Homepage
  v2.4.0's own `dynamic-list` markup (`src/widgets/customapi/component.jsx`),
  compiled stylesheet and Manrope font, read from its image's layers, in a
  column 287 px wide, reproduce the verification's 1280 px screenshot line for
  line: the simulated row and its age on two lines each, the others on one.
  There, the summary code's Latest names for every one of the hub's 786
  scenarios, simulated and not, sat on one line beside "59 minutes ago". A
  crafted summary of five alerts wrapped four of its five rows at `HEAD`, and
  none now.
- **`re.split`'s `maxsplit` by keyword** in the reading of keepalived's
  configuration: Python 3.13.16 warns `'maxsplit' is passed as positional
  argument` for the old form, and splits the same line the same way, with
  nothing said, for the new.
- **The review's three**, each on its own copy, before its correction and
  after. An `@import` with no space before its string, which Chromium
  fetches (the review's run): `@import"…"`, `@IMPORT'…'` and
  `@import/**/"…"` passed with 100 OK, and now fail naming the address. The
  unit's `ExecStart` given a trailing `  # …` passed with 100 OK, though
  systemd hands the `#` and what follows to the command (systemd 255's
  `systemd-analyze verify` read `Type=oneshot # …` whole and refused it); it
  now fails, as it did at `HEAD`, and so does one commented out with `;`. An
  `image-set()` naming the served image with a `type("image/jpeg")` hint
  failed, naming `image/jpeg`, and now passes, while one naming another host
  beside a `type()` fails. The dashboard's breakages and benign variants
  above gave the same results again. And the OK line now says security.txt's router takes
  its path on both names, not that it answers on the apex.
- **`validate.sh` as changed**: exit 0, 100 OK, no FAIL, with the three VM
  siblings and the standby as copies of their checkouts as they then stood.
- **`bash -n`, and `shellcheck -x -S warning`** 0.11.0 on each changed script:
  clean, and no style note more than `HEAD` had.

Run in containers, 2026-10-17, with Docker 29.8.2 and Compose 5.6.0 on the
same host, whose kernel boots with `ipv6.disable=1`. Each from a scratch copy
of this tree with the contract `.env`, and removed afterwards. Authentik and
Homepage ran under Compose, their networks, volumes and containers renamed
by a test-only override, on bridges made as `host-prep.sh` makes the Pi's,
with `--ipv6=false` and `gw_identity` internal; Traefik and the offline
CrowdSec ran as plain `docker run` containers named `pxgateway-*`:

- **Authentik's IPv4 listeners.** 2026.8.3, from the docker.io copy of the
  pin (index `sha256:ab9b4e8c…`, the same digest as on GHCR), with Postgres
  18.6, from `stacks/identity.yaml` as it stands. The server and the worker
  were healthy about three minutes after the start, RestartCount 0, and
  still so a minute and a half later; the server listened on `0.0.0.0` at 9000, 9443 and 9300,
  the worker at 9000 and 9300, and `/-/health/ready/` and `/-/health/live/`
  answered 200 over IPv4. With `HEAD`'s file, without the three variables, on
  fresh volumes: the server logged `starting server server [::]:9000` and,
  about three minutes later, `Address family not supported by protocol (os
  error 97)` for all three of its `[::]` listeners, then shut down, and was restarted by Docker twice in four minutes, answering
  nothing on 9000; the worker logged `worker has exited` and sat
  `Up (unhealthy)` with RestartCount 0.
- **Homepage across real restarts.** v2.4.0 with the health check from
  `stacks/observability.yaml`, started with `config-render` and
  `dashboard-socket-proxy` by `docker compose up`. The page's `__NEXT_DATA__`
  carried `initialSettings` with the title Gateway and the layouts of
  Containers, Gateway, Security and Servers 16 seconds after the start (at 11,
  still the defaults); after a plain `docker restart`, at 11 seconds (at 6,
  the defaults); and after its `next-server` was sent SIGKILL from the host
  and Docker's restart policy started it again (RestartCount 1), at 11 seconds
  (at 5, the defaults). Docker ran the check every 5 seconds until it
  first passed and every 30 after, so the rebuild came with the first passing
  check, 5 to 10 seconds in, and the settings held at every look
  after it, 5 seconds apart for well over a minute each time. One EROFS
  warning per start, three in the container's three starts, and none from the
  checks between; `/tmp/revalidated` was new at each start. A reboot was not
  run.
- **The Latest tile in Homepage itself**, at 1280 px in Playwright's
  Chromium, with summaries `crowdsec-summary.sh` wrote (a scratch copy, its
  container and volume names changed). From an offline CrowdSec v1.8.1
  whose own sshd scenarios raised four `ssh-bf` alerts and a simulated
  `ssh-bf_user-enum` from a crafted `auth.log`: each of the five rows on one
  line, 24 px high, beside "16 minutes ago". With five crafted alerts naming
  long hub scenarios, two simulated, handed to the script's
  `cscli alerts list` by a stand-in: each row on one line beside "57 minutes
  ago" to "2 hours ago", where `HEAD`'s script made the same alerts into
  rows of two and three lines, 40 to 56 px, every one wrapped.
- **Traefik's internal services in the access log** (§7.38, now closed by
  §5's row). Traefik v3.7.14 on this tree's rendered static and dynamic
  configuration, the CrowdSec plugin from a local clone of v1.7.1 and ACME
  pointed at nothing, asked from an address inside `LAN_SUBNET`: Homarr's
  `/api/mcp` and a request with an `Authorization` header, both 418 from
  `homarr-refused`; `/ping` on 8081; a redirect from port 80; a 404 for an
  unknown host as the control; and `traefik healthcheck --ping` by hand,
  beside Docker's own health check. As the template was, only the 404 was
  logged. With `addInternals` alone, the two 418s, the redirect, the 404 and
  every ping, the health checks' among them. With `addInternals` and the
  `ping` entry point's `observability.accessLogs: false`: the two 418s as
  `homarr-refused@file`, the redirect as `web-to-websecure@internal` and the
  404, and no ping, through two of Docker's health checks. The changed
  template, rendered and run the same way, gave the same four lines.
- **`validate.sh` with all of it**, on a fresh scratch copy beside copies of
  the four siblings as they stood on 2026-10-17, uncommitted fixes included,
  `STANDBY_REPO` the copy of selfhost-gateway-failover: exit 0, 100 OK, no
  FAIL, and the nine notes of 2026-10-16, the keepalived templates' comparison
  among the OKs. `bash -n` and `shellcheck -x -S warning` 0.11.0 on every
  script changed since `HEAD`: clean, with the one style note `HEAD` had too
  (SC2001, `validate.sh` line 363).

On 2026-10-17 too, read, not run: **the standby's own statements**, from
selfhost-gateway-failover's fixes. Its smoke test's budget is now 380,000
rules and its lists measure about 320,000 (318,975 on 2026-10-16), in §5's
standby row, §8's OOM row and docs/07-standby.md; and keepalived 2.3.3 checks
a script's ownership and mode only when it would run it as root
(`lib/notify.c` at v2.3.3, `check_script_secure`, which sets
`need_script_protection` only for a script run as uid or gid 0, or one setuid
or setgid root), so not as `keepalived_script`: §8's row on a dropped track
script, its docs/07-standby.md row, and the comments in `keepalived.conf.tmpl`
and `failover-setup.sh` now say so, in the failover repository's words.

Read, not run:

- **The timer's firing**, and the three scripts above against a real Squid,
  AdGuard and restore: stand-ins only.
- **A reboot** of the Pi with Homepage on it, though Docker's restart policy
  starting it, which a reboot also relies on, was run.

Not fixed:

- **53 beside 80 and 443 in the anti-publish drop** (contested). The change
  proposed would refuse a routed segment's DNS too, which docs/09-iot.md says
  works with no change on the Pi while `IOT_SUBNET` is unset, since such a
  source is outside `lan_nets` as the internet is; and docs/09-iot.md already
  lists AdGuard among what a source outside the LAN is offered. Refusing
  non-private sources alone would keep that working, but it is a new rule
  wanting its own packet walk, not a fix: §7.39.

## 7f. Three pins moved — what was run, 2026-10-17

`make check-tags` reported Traefik v3.7.15, Authentik 2026.8.4 and Homepage
v2.5.0 newer than their pins on 2026-10-17, each the newest stable release,
each publishing linux/arm64; §5's rows say what was read in each. They were run
on the host of §7e, Docker 29.8.2 and Compose 5.6.0 on a kernel booted with
`ipv6.disable=1`, from a scratch copy of this tree with the contract `.env` and
`AUTHENTIK_TAG=2026.8.4`, and removed afterwards. Authentik and Homepage ran
under Compose, renamed by a test-only override (networks and volumes `b4g_*`,
containers `b4g-*`) on bridges made as `host-prep.sh` makes the Pi's, the GHCR
images from their docker.io copies, whose index digests are GHCR's own. Traefik
ran by `docker run` with `stacks/core.yaml`'s labels, health check and
`no-new-privileges`, on a stand-in LAN, `192.168.0.0/24`, whose gateway,
192.168.0.241, asked as a LAN client, and on the renamed edge and socket
networks, beside docker-socket-proxy v0.5.0 on this repository's template. Its
static configuration was the rendered one with three test-only changes: the
CrowdSec plugin v1.7.1 as a local plugin, from the module proxy's source
checked against sum.golang.org with its two dependencies from their own checked
modules; ACME pointed at nothing; and the Docker provider on the renamed edge
network, held to the run's containers.

Run:

- **Traefik, both tags side by side**, on the same rendered tree with Authentik
  2026.8.4 behind it: each healthy, with 38 routers, 38 services and 16
  middlewares, all enabled and none with an error, and `Plugins loaded` for
  `crowdsec`; at warning and above, Traefik's own log held the
  `encodedCharacters` advice and the ACME stand-in alone, and the plugin's only
  the LAPI it could not reach, on both. §7e's probes again: Homarr's `/api/mcp`
  and an `Authorization` header 418, logged as `homarr-refused@file`; port 80's
  redirect logged as `web-to-websecure@internal`; the 404 control logged;
  `/ping` on 8081, `traefik healthcheck --ping` by hand and Docker's health
  checks not logged. A search on `search.` with no session drew Authentik's
  redirect and no line; the same on `mediahub.` was logged, query and all. From
  172.28.0.1, outside every allowlist, `lan-only` answered 403 over HTTP/2. A
  CONNECT over HTTP/1.1 to `mediahub.`, and over HTTP/2 to `mediahub.`,
  `traefik.` and an unknown host: 404, 404, 405 and 404 on v3.7.14, each
  logged; 501 four times on v3.7.15, none logged. Neither tag's HTTP/2 SETTINGS
  offered `ENABLE_CONNECT_PROTOCOL`. A WebSocket upgrade over HTTP/1.1 to
  Authentik's `/ws/client/` through v3.7.15: 101. The access log's field names
  were the same on both.
- **Authentik's client address.** Through v3.7.15, a forward-auth request
  carrying `X-Forwarded-For: 198.51.100.7` and a request to `auth.` carrying
  `198.51.100.8` were both logged by 2026.8.4 with `remote` 192.168.0.241, the
  client that sent them.
- **Authentik over 2026.8.3's data.** 2026.8.3 from empty volumes, healthy in 2
  minutes 42 seconds with every blueprint applied, then 2026.8.4 recreated over
  its database: `No migrations to apply`, 777 rows either way, healthy 43
  seconds after the recreate, RestartCount 0; `/-/health/ready/` and
  `/-/health/live/` 200 over IPv4, 9443 and 9300 answering; the server
  listening on `0.0.0.0` at 9000, 9443 and 9300, the worker at 9000 and 9300.
- **Authentik from empty volumes**, twice: healthy 2 minutes 38 seconds after
  the first start, RestartCount 0, and the worker applied all 34 blueprint
  instances, `access.yaml`, `enrollment.yaml` and `require-mfa.yaml`
  successful. Then `authentik-blueprints.sh`, from the scratch copy, pointed at
  the renamed project: `--check` named the enabled bootstrap blueprint and
  `akadmin`'s missing second factor; `--force` disabled the first and applied
  all three blueprints in 46 seconds, "Authentik matches the blueprints";
  `--check` again named `akadmin` alone, as on any first install before that
  account signs in. `make smoke`'s outpost block, verbatim but for the names:
  all thirty forward-auth hosts sent to sign in at `auth.`, with no session,
  with the cookie's signature altered, which was replaced, and with the cookie
  as issued, which was kept. The six OpenID clients sign RS256 with claims in
  the ID token, each with a JWKS of one RSA key; the thirty proxy providers are
  `forward_single` with no signing key; the embedded outpost serves all thirty
  at `https://auth.home.contract.dev`. Against 2026.8.4's
  `blueprints/schema.json`, 2026.8.3's but for its title, the three blueprints
  validate with their tags let through, but for what the schema cannot say: the
  `authentication_flow: null` every provider states (§5), which it types as a
  UUID string and Authentik takes as no flow.
- **The first-start race.** On both fresh starts of 2026.8.4, Authentik's own
  `default/flow-oobe.yaml`, which the worker queues twice at a first start, as
  every blueprint on either version, deadlocked in Postgres
  (`deadlock detected`, updating `authentik_flows_stage`) against its own
  second application, after the first had applied it in one transaction. Its
  instance then reads `error` with the file's hash recorded, so the hourly
  discovery leaves it until the file changes; the initial-setup flow is whole,
  its three stages bound. Two fresh starts of 2026.8.3 did not show it: the
  first applied everything within five minutes, the second applied that file
  twice, eight minutes apart, both clean.
- **Without the IPv4 listeners**, 2026.8.4 on fresh volumes with the three
  `AUTHENTIK_LISTEN__*` lines taken out of both services: the server logged
  `starting server server [::]:9000` and, two and a half minutes later,
  `Address family not supported by protocol (os error 97)`, shut down, and was
  restarted by Docker fifteen times in nine minutes, answering nothing on 9000;
  the worker logged `worker has exited` every five seconds and sat
  `Up (unhealthy)` with RestartCount 0, as 2026.8.3 did (§7e).
- **Homepage, both tags**, on the same Compose model and summary: each healthy
  with the page's settings, title Gateway and the four groups' layouts, at the
  first passing check, 21 seconds in on v2.4.0 and 18 on v2.5.0, with
  `/tmp/revalidated` written then and one warning: v2.4.0's
  `EROFS ... open '/app/.next/server/pages/en.html'`, v2.5.0's
  `ENOENT ... mkdir '/app/.next/server/route-cache'`. On v2.5.0 a
  `docker restart` brought the settings back in 10 seconds, and a SIGKILL of
  `next-server`, which Docker's restart policy answered (RestartCount 1), in
  11, each with a new marker and one more warning. On both: `Host`
  `admin.home.contract.dev` and `homepage:3000` 200, `evil.example` 400, page
  and `/api/healthcheck` alike; the banner 200, 55,311 bytes, the file's own
  SHA-256; `custom.css` with its `#information-widgets::before` rule; the
  summary 200 to either `Host`, and a summary replaced by a rename served at
  once; a file written into `/app/public/security` after the start 404, and
  still 404 five seconds on; the four Security widgets read through
  `/api/services/proxy`, 200. On v2.5.0 their tiles carried mappings and
  refresh but no address; `/api/mcp` answered 404, and the new
  `/api/widgets/customapi` 400, "Missing Custom API URL", a route v2.4.0
  answers 404; and from Homepage's own network namespace, through
  `dashboard-socket-proxy`, the list and one-shot stats answered 200 and
  inspect, logs, streamed stats, archive, create, images and info 403.
- **The dashboard in a browser**: v2.5.0 in Playwright's Chromium at 390, 1280
  and 1920 px, its container tiles pointed at the run's containers (test-only):
  the banner first, 350 by 117 px, 1208 by 240 and 1720 by 240, no sideways
  scroll and no request to another host; the Security group populated from a
  summary `crowdsec-summary.sh`'s own code wrote from crafted alerts with long
  hub names, two of them simulated, every row of the four tiles one line, 24 px
  high; each running container's state on its tile.
- **`validate.sh`** on a scratch copy of this tree with the contract `.env`,
  beside the three VM repositories and selfhost-gateway-failover as their
  `HEAD`s: exit 0, 101 OK, no FAIL and eight notes, one fewer than §7e's
  because the socket proxy's image was on the host to compare its template
  with.
- **`check-tags.sh`**: Traefik, Authentik (from `.env.example`) and Homepage
  current; Dozzle v11.3.2 newer, which these three moves leave.

Read, not run:

- **HTTP/3**: v3.7.15's CONNECT refusal sits in the handler HTTP/3 reuses; no
  HTTP/3 client was run.
- **A sign-in**, so neither an OpenID client's ID token from PyJWT 2.15.1 nor a
  code exchange over the outpost's new HTTP/1.1 backchannel; the discovery
  documents, the keys and the redirect to sign in were.
- **arm64**: every image ran on amd64; the arm64 ones were read from their
  registries' indexes.
- **Uptime Kuma's tile**: no Kuma ran, so its widget answered 500, as it does
  with Kuma down; its files are unchanged at v2.5.0.

## 7g. Dozzle's agent, Dozzle v11.3.2, and Grafana and Loki weighed — what was run, 2026-10-17

The owner asked for a Dozzle agent on the media VM, for a judgement on
Grafana and Loki, and for every pin at its newest release. Run on the test
host, with this checkout's and selfhost-media's own files:

- **Dozzle v11.3.2 as the hub, on this stack's own definition**, from
  `stacks/observability.yaml` by Compose's `extends`, beside
  `docker-socket-proxy` from `stacks/core.yaml`, on renamed networks:
  healthy; `/api/setup` reported `windowOpen`, `canWrite` and
  `canWriteUpdates` false; the account, the config (actions, the update
  schedule, its time, `updateContainers`), agent add and removal, the
  certificate, restart and auth routes answered 403. Recreated without
  `dozzle.yml`, the window opened and the certificate route answered 200.
- **The agent and its pair.** Dozzle v11.3.2 at both ends, an Ed25519 pair
  made by `openssl` as `dozzle-pair.sh` makes it. The hub listed the
  agent's containers, streamed a container's log, charted it and inspected
  it, environment names alone; `agent-test` with the pair connected and
  named the agent and its release; with the image's own pair, or another,
  it was refused; a TLS client holding no certificate got the agent's
  alert "certificate required", one holding another pair "unknown ca".
  What the agent asked of Docker, through a proxy logging every request, is
  what selfhost-media's policy allows, and a hub with actions and the shell
  on was refused every write there (selfhost-media AGENTS.md section 8).
- **`dozzle-pair.sh`**, in a scratch copy: it filled the empty lines of an
  `.env` and kept it 600; a second run left the pair; an `.env` without the
  lines had them appended; one half alone was refused, exit 1; `--renew`
  replaced the pair; the pair it made passed `validate.sh`'s check.
  ShellCheck 0.11.0 found nothing.
- **`host-prep.sh`'s writer**, alone: root's directory 0700, certificate
  0644, key 0600, the key matching the certificate; a second run wrote
  nothing; a key set to 0644 was put back; a `.env` without a pair removed
  both files.
- **`make validate`**, `run-gw.sh` against copies, selfhost-media from its
  worktree with the agent: with no agent and no pair, and with
  `DOZZLE_REMOTE_AGENTS` naming the media VM, `logs` in `MEDIA_PROFILES`
  and the pair in both `.env` files, each exit 0, with "no Dozzle pair and
  no agents", or the pair "until 2031-10-17" and one agent, and the media
  VM's agent "on this hub's release, named in DOZZLE_REMOTE_AGENTS with its
  monitor and this .env's pair". Seventeen crafted breakages each
  failed: the pair differing between the two `.env` files, the agent
  running and not named, named while `MEDIA_PROFILES` leaves `logs` out, a
  named port no agent publishes, an agent on another release, no port
  monitor, agents named with no pair, half a pair, a key that is not
  base64, a key that is not the certificate's, an entry that is not
  `host:port`, an agent in `100.64.0.0/10`, `DOZZLE_KEY_PEM` in Dozzle's
  environment, the pair's bind without `create_host_path: false`, a stale
  label, a `DOZZLE_REMOTE_AGENT` that is not `.env`'s and a `DOZZLE_CERT`
  naming another path, each with its own line; the media VM's profiles
  without `logs` while `MEDIA_PROFILES` names it failed on the profiles'
  comparison, as it should. A pair with ten days left passed with a note.
  ShellCheck 0.11.0 found nothing at warning level in the five scripts
  changed.
- **Grafana and Loki, measured.** Loki 3.7.8 as a single binary on its
  filesystem store (the image's own `local-config.yaml`), Grafana 13.2.4
  with Loki provisioned as its source, and Alloy v1.20.1 shipping every
  container's log on the test host through Docker's socket: after nearly
  ten minutes, 15,019 lines and three queries through Grafana's data-source
  proxy, Loki held 89 MiB, Grafana 203 MiB and Alloy 63 MiB, about 355 MiB;
  their images were 211 MB, 1.94 GB and 946 MB. Loki's own documentation
  says Promtail reached its end of life on 2 March 2026
  (`docs/sources/send-data/promtail/_index.md`, read from `main`). The
  newest releases were read from Docker Hub's tags on the day.
- **End to end, on the test host:** Dozzle from this checkout's
  `stacks/observability.yaml` by `extends`, its pair written by
  `host-prep.sh`'s own code into `/etc/selfhost-gateway/dozzle-pair/`
  (root's, 0644 and 0600), bound read-only, healthy and logging "Loaded
  custom dozzle certificate and key" from `/run/dozzle-pair/`, dialling
  selfhost-media's agent started from that repository's `stacks/logs.yaml`.
  `make smoke`'s new block, cut from the script: the agent accepted the
  pair, "on v11.3.2"; an agent named at a port nothing answers failed,
  connection refused; with another pair in the hub's files, the agent
  failed it at the handshake; put back, it passed. `docker compose up` with
  the pair unchanged kept the container, and with another certificate in
  `.env` recreated it, by the label.
- **A second reading, by a reviewer who wrote none of it**, found the
  docs saying `validate.sh` held Dozzle's shell off while it checked only
  that the key was set: with `"true"` it passed, and the `none` provider
  would have shown every variable's value to every caller. Now it fails
  any value of `DOZZLE_ENABLE_SHELL` or `DOZZLE_ENABLE_ACTIONS` but
  `"false"`. It also found the media VM's logs open to whoever reaches
  Dozzle, now §7.41; a false OK, "and this .env's pair", with no media
  `.env`; two FAILs naming faults that were not there without PyYAML; an
  expiry message that could never print, the handshake failing first; the
  release held equal while the agent was off, on a reason Dozzle does not
  give; webhooks said to go nowhere; entries with a quote read three ways;
  `dozzle-pair.sh`'s fixed staging name, and `.env` left root's under
  sudo; and `make smoke` trusting `agent-test`, which reads the files as
  they are now and reports at Info alone. Each is changed as the rows and
  §7.40 and 7.41 now say. Run on copies with the contract's `.env`
  files: 103 OK and no FAIL with the agent off and on; twelve crafted
  breakages each failed or noted as meant (the shell `"true"` and
  `"False"`, actions `"true"`, a pair expired ten days, one valid from
  tomorrow, a quote and a `;` in a name, no media `.env`, the agent's
  release apart while off, passing, and while on, failing, and on
  selfhost-media's side the two pairs); without PyYAML, notes and no
  false FAIL. `dozzle-pair.sh` ran past a leftover `.env.dozzle-pair`,
  kept a `.env` of uid 1000 at 1000:1000 under root, and wrote through a
  symlinked `.env`, keeping the link. The smoke block, cut from the
  script, against a stand-in hub at `DOZZLE_LEVEL=warn` and an agent:
  passed, where the old block failed the agent for want of the Info
  line; failed a key at 0644, the files holding another pair, and a hub
  created on another pair's label while `agent-test` passed.
- **Not run:** the agent on the media VM with Proxmox's firewall around it,
  the hub on the Pi dialling it, and the setup env step on a fresh
  checkout.

## 7h. Dozzle kept apart — what was run, 2026-10-17

The owner chose to isolate Dozzle over recording its exposure (§7.41). Each
part below was run on the test host from this tree's own files, Docker
29.8.2, Dozzle v11.3.2, docker-socket-proxy v0.5.0's HAProxy 3.4.2, Traefik
v3.7.15 and Vector 0.59.0.

- **Which network gives a container its default route.** Three networks, a
  container joined to them in two orders and one by Compose: the default
  route was the lexically first network that is not internal each time,
  whatever the order. So `gw_logs` is internal, and Traefik's and Kuma's
  traffic leaves by `gw_edge` as before; Traefik, on `gw_edge`, `gw_socket`,
  `gw_security` and `gw_logs` in the run below, routed by `gw_edge`'s
  gateway.
- **What Traefik and Vector ask the shared proxy for**, through a copy at
  `LOG_LEVEL: info` with this checkout's template, over two runs with a
  labelled container, one with `traefik.docker.network`, a container
  started and stopped, and the streams closed to log them: `HEAD /_ping`,
  `/version`, `/events`, `/containers/json`, a container's `json` and
  `logs`, nothing refused, and no `/info`, `/networks` or stats. So `INFO`
  is 0 and the block keeps no `stats`. `NETWORKS` is 0 as well, after both
  sources were read for it: only Traefik's Swarm provider lists networks.
- **Dozzle and its proxy from `stacks/observability.yaml`**, by `extends`, on
  `gw_logs` and `gw_dozzle` made as `host-prep.sh` makes them, with the pair
  in `/etc/selfhost-gateway/dozzle-pair/`: healthy, its proxy with no
  network, Dozzle's `/run/dozzle` and pair read-only. Through a copy of the
  policy at `info`, while the event stream, a log stream, inspect and the
  log histogram were asked and the streams then closed: the list, a
  container's `json`, `logs` and `stats`, `/events`, `HEAD /_ping`, `/info`
  and `/version` answered 200, and only `/system/df` and an image
  inspection, which Dozzle logs at Debug or not at all, 403. Actions and
  prune answered 404, as they do with actions off.
- **Who reaches it.** A container on `gw_logs` got `/healthcheck`. From
  `gw_edge`, the name did not resolve and the address timed out; from
  `gw_socket`, the name did not resolve and the address was unreachable.
- **Its agents.** An agent with the pair, published on the test host, was
  dialled over `gw_dozzle`: the hub's event stream carried that host's
  containers beside its own, with stats.
- **Traefik's route.** Traefik, through the shared proxy as narrowed, built
  router `dozzle` enabled on `chain-admin@file` and service `dozzle` at
  Dozzle's `gw_logs` address, which answered it 200.
- **`make smoke`'s blocks**, cut from the script, against that: the setup
  window shut, Dozzle on `gw_logs` and `gw_dozzle` alone and reached from
  neither old network, its proxy running this checkout's policy, and each
  read served and each write refused. They failed a proxy started on another
  policy, Dozzle joined to `gw_edge` by hand, with its alias and without,
  and a proxy allowing everything, whose stop, restart, attach, archive and
  export the probe named.
- **`make validate`**, `run-gw.sh` with the contract's `.env` files, the
  media agent off and on: 105 OK and no FAIL. Twenty-two crafted breakages
  each failed with their own line: Dozzle on `gw_edge`, Homepage on
  `gw_logs`, Vector on `gw_dozzle`, `gw_logs` not internal, Dozzle's
  `DOCKER_HOST` on the shared proxy, the policy allowing `POST`, a `\r`
  before its deny, the socket volume shared with Vector, Dozzle mounting it
  writable, its proxy given a network, `gateway.nft` letting `gw-dozzle`
  reach 443, without its drop, and without 2375, an agent at another
  address and at another port, a remote host at another port and address,
  Kuma off `gw_logs`, Homepage's Dozzle tile asking Dozzle for its status,
  `INFO` on, `stats` kept in the block, Dozzle's Traefik network
  `gw_edge`, and Traefik off `gw_logs`. ShellCheck 0.11.0 finds what it found
  before.
- **`gateway.nft` in a kernel.** Rendered with the contract's `.env` and
  loaded, with `geo.nft`, into a network namespace standing in for the Pi,
  with veths named `gw-dozzle`, `gw-edge` and `eth0` and a LAN namespace
  holding the three VMs, another host, the router and an internet address,
  each listening on 7007, 2375, 8080, 443 and 53. From `gw-dozzle`: the VMs
  answered on 7007 and 2375, and the VM's 8080 and 443, the other host's
  7007, the router, the internet's 443 and 53 and a ping to a VM did not.
  From `gw-edge`, the control: the other host and the internet answered, the
  router did not.
- **Uptime Kuma itself**, its pinned rootless image read-only with every
  capability dropped, on a network like `gw_edge` and an internal one like
  `gw_logs`: healthy, its default route on the first, reaching Dozzle on the
  second and a service on the first, while a container on the first alone
  could not resolve Dozzle.
- **A second review**, by a reader who wrote none of it, found eight things:
  Dozzle's proxy at `maxconn 64`; `make reload` moving the containers before
  loading the rules that admit them; smoke counting a 500 as unreached; three
  ways past the new checks; the host left out of who reaches Dozzle; and
  stale or loose words. Each fix was run as below.
- **Dozzle's proxy under load.** Dozzle and its proxy as in the stack, 27
  containers running, and the event stream and host pages held open by a
  client on Dozzle's network. At `maxconn 64` the event stream and one host
  page fitted, and the second filled it: a new ping through the proxy timed
  out at 10 s and `/dozzle healthcheck` exited 1, as the review found;
  closing the pages recovered it, the stats streams still held. At 4000, six
  host pages, about 190 connections: the ping answered in a millisecond and
  the health check passed each time. HAProxy 3.4 asks about 8,000
  descriptors for 4000 and will not start under a lower hard limit; the
  image's entrypoint raises the limit to 10,000 for it, and a soft limit of
  1,024 under a higher hard one, as Docker gives containers, started
  cleanly. The shared proxy has always asked the same.
- **Smoke's probe of Dozzle's neighbours**, with Dozzle on a network and its
  proxy stopped, so `/healthcheck` answered 500: the old probe counted that
  unreached and the new one reached, by name and at its address; from a
  network Dozzle is not on, neither did. Its checks of the pair's files and
  of Dozzle's proxy, run by an account with `sudo -n` alone, passed as they
  do for root, failed a key edited and a `.env` holding another, and
  skipped without sudo.
- **`gateway.nft` in a kernel, again**, with `gw-logs` and `gw-dozzle` real
  bridges with bridge netfilter on, as Docker runs them, Dozzle one
  namespace on both and Traefik one on `gw-logs`. Under this tree's rules
  the Pi's own connections to Dozzle's 8080 were dropped at both its
  addresses, while its 3001 on `gw-logs` and 8080 on `gw-edge` stayed open;
  Traefik reached Dozzle across `gw-logs`; Dozzle reached the VMs on 7007
  and 2375 and nothing else. Under `dev`'s, as loaded on a Pi today, the
  host reached Dozzle, Traefik did not, and Dozzle reached no agent: the
  window `make reload` opened before `setup.sh` ran the firewall step first.
  `bridges_unknown` printed `gw-logs gw-dozzle` under `dev`'s rules, and
  nothing under this tree's or with no table loaded.
- **`make validate`**, as above: 105 OK and no FAIL, the agent off and on;
  with PyYAML hidden the Dozzle checks still ran, and the two FAILs were
  PyYAML's own. Seven more breakages each failed with their own line:
  `dozzle.cfg` and `dashboard.cfg` holding comments alone, Squid mounting
  `gw_dozzle_socket` and Vector the dashboard's socket volume under other
  keys, Vector in Dozzle's network namespace, the output drop on `gw-logs`
  removed, and `maxconn 64`. ShellCheck 0.11.0's one new note is SC2329 on
  `bridges_unknown`, which `setup.sh` reaches through a step, as it does
  the 27 functions noted before.
- **Not run:** any of it on the Pi, and an agent on a real VM dialled through
  `gw-dozzle`'s rule.

## 7i. The Pi's first install — what it showed, 2026-10-18

The owner's `make setup` on the Pi, arm64 with Docker on the iptables backend
over nf_tables 1.8.9, from an earlier install's volumes and ruleset: every
step through `schedule` passed, and `make smoke` failed on what the
post-install steps settle, on the router and on public DNS.

- **What §7h left unrun, run on the Pi.** `make smoke` passed every Dozzle
  block: `gw-dozzle` on `gw_logs` and `gw_dozzle` alone and reached from
  neither old network at either of its addresses, its proxy on this
  checkout's policy serving each read and refusing each write, its setup
  window shut, and the shared proxy refusing `/info` and `/networks`. The
  stack step named the three bridges the loaded ruleset lacked, `gw-ddns`
  among them, and ran the firewall step first.
- **The firewall asked twice.** In an install the firewall step proper then
  applied the same rules again and asked for `keep` a second time. Once
  `dmz-setup.sh` has run in the same invocation, the step now skips while
  the rules match, as a reload's does. Its text, run with `dmz-setup.sh` and
  the comparison stubbed: one apply where the rules matched, two where they
  changed in between, one in a reload, none in a dry run; `dev`'s text
  applied twice.
- **The blueprints' apply took 27 minutes**, of `APPLY_TIMEOUT`'s 30, with 22
  of the worker's own first-pass blueprints still queued; the test host's
  takes under two. `APPLY_TIMEOUT` is now an hour.
- **`host-prep.sh` printed each new network's ID and volume's name bare.** It
  now says what it created, and nothing for what exists: run twice against
  Docker 29.8.2, the first run named two networks, one internal, and two
  volumes, and the second printed nothing.
- **The filters step said to wait for AdGuard's wizard** after AdGuard had
  refused `.env`'s account, the wizard long done. It now points at the reason
  printed above it, and docs/01-install.md says how to set a forgotten
  password anew in AdGuard's own file: v0.107.79 keeps each account under
  `users` as a name and a bcrypt hash (`internal/home/auth.go`).
- **Left to the owner, as `make smoke` said:** AdGuard's account in `.env`;
  wg-easy's TOTP and password; `akadmin`'s second factor; the router's
  management narrowed to `ADMIN_SUBNET`; `WG_HOST`'s public A record; and
  the VMs, Proxmox and the DMZ hosts, which no container reached. Their
  `EHOSTUNREACH` means nothing answered at those addresses, `.env.example`'s
  own: no rule under `config/templates/nftables` rejects.

## 7j. Seven pins moved — what was run, 2026-10-22

Seven pins had a newer stable release on 2026-10-22, the six images among them
each publishing linux/arm64: Traefik v3.7.16, the CrowdSec plugin v1.8.1,
Authentik 2026.8.5, Homepage v2.6.0, Vector 0.60.0, Dozzle v11.3.4 and Unbound
1.26.2; §5's rows say what was read in each. The host bouncer stays at
v0.0.36, since v0.0.38 is a pre-release (`BOUNCER_AUDITED` already holds
both). They were run on the host of §7e, Docker 29.8.2 and Compose 5.6.0, from
a scratch copy of this tree with the contract `.env`, under Compose renamed by
a test-only override (networks and volumes `b5g_*`, containers `b5g-*`), and
removed afterwards. Traefik ran as the `traefik` service itself with its ports
dropped and the rendered static configuration changed as in §7f: the plugin as
a local plugin, each tag's module zip checked against sum.golang.org and
identical to its git tag; ACME pointed at nothing; the Docker provider on the
renamed edge network; and, besides, `api.insecure` to count what it built, and
a router of the test's own carrying `crowdsec` alone in front of a static
backend. CrowdSec v1.8.1 stood in as a LAPI alone under the `crowdsec` alias,
holding the rendered bouncer key, since the stack's own needs the hub and the
CAPI, which the test host could not reach; AppSec was therefore unreachable,
which
`crowdsecAppsecUnreachableBlock: "false"` lets through. A stand-in LAN,
`192.168.0.0/24`, whose gateway, 192.168.0.225, inside `admin-only`'s range,
asked as an administrator; 172.28.0.1, the edge bridge's own address, asked
from outside every range.

Run:

- **Traefik v3.7.15 with plugin v1.7.1, then v3.7.16 with v1.8.1**, on the
  same rendered tree: each built 44 routers, 41 services and 18 middlewares,
  the test's two routers and one service among them, every one enabled and
  none with an error, and logged `Plugins loaded.`; v3.7.16 logged no warning
  v3.7.15 did not, and was healthy 6 seconds after a `docker restart`, the
  plugin loaded again.
- **The plugin's stream**, from 172.28.0.1 through the test router, polling
  every 15 seconds. At both tags a ban answered 403 within one poll and its
  deletion 200 again, and a ban deleted and added again between two polls
  stayed 403, since the LAPI never lists the replaced decision as deleted
  (§5, the plugin row). A captcha replaced by a ban between two polls
  answered 200 at v1.7.1 for as long as the ban lasted, and 403 at v1.8.1
  (#406). A decision of type `throttle` answered 200 at v1.7.1 and 403 at
  v1.8.1 (#403), each tag logging `handleStreamCache:unknownType throttle` at
  INFO. A ban on 198.51.100.7 left a request from 172.28.0.1 naming it in
  `X-Forwarded-For` or `X-Real-Ip` answered 200, and a ban on 172.28.0.1 held
  whatever `X-Forwarded-For` it sent. The LAPI listed the bouncer as v1.7.1
  and then v1.8.1.
- **A body without `Content-Length`**, sent over HTTP/2, where Go reports
  what quic-go reports for every HTTP/3 request: POST, PUT and PATCH answered
  403 at both tags; DELETE 403 at v1.7.1, and at v1.8.1 the backend's own
  answer (#386, §8).
- **Forward auth through v3.7.16**, from 192.168.0.225, on `logs.`, `admin.`,
  `pve.` (`chain-admin`) and `api.` (`chain-authenticated`), over HTTP/1.1
  and HTTP/2: with no `Authorization`, an NTLM one and a Negotiate one, each
  was sent to Authentik 2026.8.5's sign-in, and so was a request reusing the
  connection of an NTLM one (GHSA-hrpp-p4fc-wwf8, §5).
- **What v3.7.16 logs**: a CONNECT over HTTP/1.1 and HTTP/2 to `test.`,
  `logs.` and an unknown host answered 501 six times, none logged; a search
  on `search.` drew the sign-in and wrote no line, where a request to another
  router wrote one; `homarr-refused@file`'s 418 and
  `web-to-websecure@internal`'s 301 were logged; the ping entry point logged
  nothing; and each line carried the fields of before.
- **Authentik**: 2026.8.4 from empty volumes was healthy in 171 seconds, and
  `authentik-blueprints.sh --force` converged it in 382 seconds, one apply
  retried after a deadlock. 2026.8.5 over that database found no migration to
  apply, recording only its version, and was healthy in 44 seconds,
  RestartCount 0, the server listening on `0.0.0.0` 9000, 9443 and 9300 and
  the worker on 9000 and 9300; `--check` named only `akadmin`'s second factor,
  and `--force` took 49 seconds. From empty volumes 2026.8.5 was healthy in
  128 seconds and converged in 75; `default/flow-oobe.yaml` raced as at
  2026.8.4 (§8), its instance in error beside 33 successful. Until the
  worker's queue had drained, the embedded outpost answered 404; then
  `make smoke`'s outpost block sent all thirty hosts to sign in all three
  ways.
- **Homepage**: at v2.5.0 with the health check's rebuild dropped, the page
  kept the defaults, "Homepage", until it was rebuilt; with the stack's check
  the title came with the rebuild, and two prerender warnings. At v2.6.0 with
  `/api/healthcheck` alone, the first request after `docker compose up`, a
  `docker restart` and a SIGKILL Docker's restart policy answered read
  "Gateway", and no warning was logged. With each image's preview key in
  `x-prerender-revalidate` and `Host: evil.example`, v2.5.0 answered the
  page, an API route and a public file 200, and v2.6.0 answered 404, 400 and,
  for the public file, still 200 (GHSA-qxcr-4rv3-v23r). At both, `admin.` and
  `homepage:3000` answered 200 and `evil.example` 400, `/api/mcp` 404, the
  `customapi` route 400, the banner byte for byte, `custom.css` with its two
  rules, the Security tiles 200 and Kuma's 500, with no Kuma to ask; statuses
  and stats came through `dashboard-socket-proxy`, which answered v2.6.0 the
  list and one-shot stats 200 and inspect, logs, streamed stats, archive,
  create, images and info 403. In Chromium at 390, 1280 and 1920 px the
  banner's box was 350 by 117, 1208 by 240 and 1720 by 240, the image byte for
  byte, no other host asked and no sideways scroll, and each Security row one
  line.
- **Vector**: 0.59.0 and 0.60.0 each healthy and archiving container logs;
  0.60.0, then 0.59.0, then 0.60.0 took over the access log's checkpoint
  while the log grew across each switch, and its 320 lines were archived once
  each. Found at both and not new: when a container Vector was following
  exited, Vector asked Docker for its logs again and again, each time from a
  whole second before its last line, and that line was archived once per
  answer, under one Docker timestamp: 85 times at 0.59.0 and 128 at 0.60.0
  for a container that wrote three lines and exited ten seconds later. One
  that exited before Vector began to follow it, and a quiet running one,
  showed no repeat. Fixed the same day (§7k).
- **The off-box redaction**: run with Vector 0.60.0 over sample lines (§5,
  the row on Vector), and the pattern of before passed Wallos's
  `id_token_hint` whole.
- **Dozzle**: hubs at v11.3.2 and v11.3.4 healthy on this stack's own
  definition, and `agent-test` reached an agent with the pair. `GET
  /api/hosts//logs/stream` made v11.3.2 exit, "Host parameter not found", and
  its restart policy brought it back; v11.3.4 answered 404 and kept running.
  At v11.3.4 `/api/setup` reported the window shut and the clean-up schedule
  off, and every setup route answered 403 and changed nothing: the config
  route for actions, the shell, the update schedule, `updateContainers` and
  the clean-up schedule, agent add and removal, the certificate, the restart,
  the account and the auth.
- **Unbound 1.26.1 and 1.26.2**, each with the gateway's file and with the
  standby's: `unbound-checkconf` passed all four, and each answered the
  local `alive.gw-health` record and refused `version.bind`, from inside the
  container and from a client on the renamed DNS network. With no upstream
  DNS on the test host, recursion and the health check's `drill` were not run.

Not run: an HTTP/3 client; the stack's own CrowdSec, so no AppSec answer,
and with it neither `appsecQuery:unexpectedStatus` nor the 499 of an aborted
upload; and the plugin's download from `plugins.traefik.io`, which the test
host cannot reach. Under `abortOnPluginFailure: true` a failed download stops
Traefik, every route with it, so on the Pi, before `make reload`, ask for it
and expect 200; while it answers anything else, keep `version: v1.7.1`:

```sh
curl -sS -o /dev/null -w '%{http_code}\n' https://plugins.traefik.io/public/download/github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin/v1.8.1
```

## 7k. Two follow-ups — what was run, 2026-10-22

The repeats §7j found in Vector's archive were taken out, and Traefik now
takes the preview header of Homepage's GHSA-qxcr-4rv3-v23r off every request
(§5, the rows on `container_once` and on `security-headers`). Both were run on
the host of §7e from two scratch copies of this tree, the branch head and the
working tree, each rendered by `config-render` with the contract `.env` under
Compose renamed as in §7j; dockerd ran only for the length of each test.

Run:

- **Vector 0.60.0**, from each copy, with four probes: one line written, then
  exit; the same text written twice; three lines a second apart, then ten quiet
  seconds and exit; and 300 lines at once. At the branch head the third's last
  line was archived 69 times; with `container_once`, once. The others were
  archived 1, 2 and 300 times from both, the twin lines under their own two
  Docker stamps.
- **The cache**, from the working tree: a container that wrote one line and
  exited 30 seconds later, and the three-line one, while another wrote 6000
  lines at once, more than the 5000 keys held: each of the quiet two had its
  last line archived twice, one repeat through, and the 6000 were all
  archived.
- **Traefik v3.7.16**, from each copy, a router of the test's own on
  `chain-internal` in front of a server echoing the headers it received, asked
  from a LAN address: `X-Prerender-Revalidate`, sent as `k1` and in lower case
  as `k2`, over HTTP/1.1 and HTTP/2, reached the server at the branch head and
  never with the change; `X-Forwarded-Proto: https` and an ordinary header
  arrived both times; and `X_Prerender_Revalidate` arrived at neither,
  `aliasHeadersStrategy: delete` dropping it first.

Not run: a Next.js application behind that router. The advisory's bypass needs
the header to arrive, and the echo shows that it no longer does.

## 7l. Three pins moved and the Updates group — what was run, 2026-10-24

Three pins had a newer stable release on 2026-10-23, each publishing
linux/arm64: Homepage v2.7.0, favonia/cloudflare-ddns 1.18.0 and Uptime Kuma
2.5.7; §5's rows say what was read in each. All three were under a day old by
their registries' dates when moved, on the owner's request of that day for
every service's newest release; the Updates group added with them would have
listed each from 2026-10-26. They were run on the host of §7e, Docker 29.8.2
and Compose 5.6.0, from a scratch copy of the working tree with the contract
`.env`, under Compose renamed as in §7j (networks and volumes `b6g_*`,
containers `b6g-*`), and removed afterwards.

Run:

- **Homepage v2.7.0**, from the Compose model with `config-render`,
  `dashboard-socket-proxy`, a seeded summary of CrowdSec and a summary of the
  pins: healthy in 11 seconds as nobody, its first page "Gateway" with the five
  groups' layouts; after a `docker restart`, and after a SIGKILL of its server
  that Docker's restart policy answered, the first request read "Gateway"
  within a second. `admin.` and `homepage:3000` were answered 200 on the page,
  `/api/services`, both summaries and the banner, and `evil.example` 400 on
  each; `/api/mcp` 404, a POST too; the `customapi` route 400; and
  `/_next/image` 404, the container still running. With the image's preview
  key in `x-prerender-revalidate` and `Host: evil.example`, the page answered
  404, an API route 400 and the public files 200, as at v2.6.0. Its proxy is
  registered with `runtime: nodejs`, on Node 24.22.1. Through
  `dashboard-socket-proxy` came each state and one container's one-shot
  figures, now `cpu`, `mem`, `rx` and `tx` by container, while inspect, logs,
  streamed stats, archive, create, images and info answered 403. The nine
  `customapi` widgets answered 200 and Kuma's 500, with no Kuma to ask, and a
  file written into the summary's directory after the start 404. In Chromium
  at 390, 1280 and 1920 px the banner's box was 350 by 117, 1208 by 240 and
  1720 by 240, the image byte for byte, with no other host asked and no
  sideways scroll. Sixty seconds after five page loads, twice each, it held
  161 and 188 MiB, where v2.6.0 held 113 and 126 (amd64). Nothing was logged
  with `warn`, `EROFS`, `EACCES` or `DeprecationWarning`; its errors were the
  probes' foreign `Host` and the tiles' targets, none of them here.
- **`make smoke`'s Homepage probe**, its node script run in that container and
  its age check over what it printed: both groups' tiles read their summaries;
  the same output with an Updates tile aged 50,000 seconds failed as 13 h old,
  and with one tile answering 404 as a summary it cannot read.
- **cloudflare-ddns 1.17.1 and 1.18.0**, each as the stack's own service with
  its profile on, as 65534:65534 on a read-only root with no capability, and
  `api.cloudflare.com`, `www.cloudflare.com` and
  `connectivity.cloudflareclient.com` pointed at a stand-in that served TLS
  under a CA only the test's container trusted: with no record, one was added;
  a proxied one at an old address was patched with `"proxied":true` and the
  fallback notice logged; a current one was left as it was; writes refused
  with 500 were tried four times and logged, the container still up; and a
  token refused with 9109 logged the hint, still up. The two versions agreed
  request for request and line for line, `docker stop` ended every run with
  0 and no DELETE, and `make smoke`'s `ddns_state` read each log alike, `ok`
  with the address or `failed` with its line. 1.18.0's binary was built with
  Go 1.27.3, 1.17.1's with 1.27.1.
- **Uptime Kuma**, §7 item 26: 2.5.6 converged from empty and checked clean;
  then 2.5.7 over that volume was healthy and `--check` clean; a monitor
  renamed with its interval changed, and another deleted, through the UI's
  own events, were named by `--check` (exit 1) and put back, after which
  `--check` and a second converge changed nothing; `--push gateway-backup`
  exited 0 and its newest beat read up, `OK`, a push for a job nothing
  declares exited 1, and `heartbeat.sh`'s read of the newest row worked. From an
  empty volume 2.5.7 converged all 49 objects and checked clean. Inside it ran
  as uid 1000 on Node 22.23.4, with `sudoers` allowing `service nscd start` and
  `stop` alone and "Failed to start nscd" logged as before; its status page
  named 41 monitors by id, name, type and `sendUrl`, with no URL, and every
  heartbeat's message was empty.
- **`check-tags.sh`**, before the pins moved: with no option its output was
  byte for byte the script's of before; `--min-age 3` reported the three as
  waiting (`~`) and every pin current or deliberately held; `--json --min-age 3`
  printed one document of 19 pins, 16 current and 3 waiting, and nothing on
  stderr; `--json` alone gave the three as updates with their Docker Hub dates;
  and a bad option exited 2. GHCR's dating by a configuration's `created`, which
  this host's proxy refuses, ran against stand-in answers.
- **`updates-summary.sh`**, from fake checkouts whose `check-tags.sh` printed
  chosen answers, owned by nobody and by uid 1000: each check ran as its
  checkout's owner with no other group, no capability, `NoNewPrivs` 1 and
  `PATH`, `LANG` and `HOME` alone in its environment. Updates, a major whose
  long name was cut with its mark kept, a pin not checked, more rows than a
  tile holds, a missing checkout, a check past its limit (cut to five seconds
  for the test), one that failed, one that printed text and one that ignored
  `--min-age` each came out as §5's row says, and a release under three days
  stayed off. Against the real checkouts, while the VMs' scripts had no
  `--json` yet, the gateway's check ran and each VM read *no --json option*;
  once selfhost-media, selfhost-apps and selfhost-personal had committed
  theirs, the same run read the Pi's 19 pins, the apps VM's 8 and the
  personal VM's 12 as up to date, and two of the media VM's as not checked,
  their dates being on GHCR's blob host, which this host's proxy refuses.
  `--seed` wrote its placeholder once and left it the second time; Homepage
  served it, and the tiles read *Not checked yet*.
- **`make validate`** passed 105 checks, and failed in turn the Updates mount
  removed, made writable or another volume's, the seed commented out, a
  widget asking another file, a row given a `target` and a status on a
  summary tile.

Not run: the timer under systemd, which this host lacks, so the `Environment=`
lines `schedule.sh` writes for a checkout elsewhere were read against
systemd.syntax(7) alone; and the summary on the Pi, where the registries are
asked without this host's proxy.

## 7m. The complete stop and the reinstall — what was run, 2026-10-24

Asked for by the owner on 2026-10-24: a way to stop everything on the
gateway, and to reinstall all of it. `scripts/gateway-ctl.sh` holds the four
actions, behind `make stop`, `make start`, `make purge` and `make reinstall`
(§5, docs/01-install.md, Stopping everything and Reinstalling). Run on the
host of §7e, Docker 29.8.2 and Compose 5.6.0:

- **A harness of 185 checks**, with `sudo`, `systemctl`, `docker` and `ip`
  replaced by stubs that log each call and keep their state in files, the
  root-owned paths mapped into a fake root, and the script run as `nobody`
  from a checkout `nobody` owned, so each part needing root went through
  `sudo`. Proved: the handover before anything stops, and a refused one
  stopping nothing, unless `FORCE=1`; with failover off, no handover and
  keepalived untouched; the timers disabled before their services stop, the
  one enabled service disabled, an alert instance stopped; every profile
  named to Compose; a container outside Compose (`gw-adguardhome-sync`)
  stopped and removed by name; a left `wg0` removed; one that will not stop
  failing the run and named. The purge removing every `gw_` volume but
  `gw_traefik_acme` (and that too with `ACME=1`), every `gw_` network, the
  `gateway-*` unit files and their links, the logrotate file, three state
  directories and the rendered files, and keeping `.gitkeep`, `.env`, the
  nftables and keepalived drop-ins, the standby sync's, inventory's and
  geoblock's state, and a volume of another name. Refusals that change
  nothing: a WireGuard session, a held backup lock, an unfinished restore,
  `gw_authentik_db_prerestore`, a wrong confirmation, a failing validate,
  backup or drill, a missing `FROM=`, root on another user's checkout, and
  each misplaced option. The reinstall in its order, from nothing and with
  `RESTORE=1` (`host-prep.sh`, its empty `gw_authentik_db` dropped,
  `restore.sh --yes`, then `setup.sh --reload`); Postgres started alone when
  stopped; a failure after the stop keeping the record and printing the line
  to resume with, a second run refused, and resumed with `FROM=`, or with
  `NO_BACKUP=1` after a run that took none.
- **The purge against real Docker**, from a root-owned scratch checkout with
  the contract `.env` and `systemctl` stubbed: containers labelled as the
  project's service, as an orphan and as a one-off, one with no labels and
  one created but never started were removed; so were every `gw_` volume
  but `gw_traefik_acme`, every `gw_` network, and the anonymous volume of a
  removed container (one before, none after). A container, a volume and a
  network of other names stayed. Compose 5.6.0 did not count hand-labelled
  containers as the project's, so its `stop` passed them by and the sweep by
  name and label removed them; containers Compose made carry its full set.
- **ShellCheck** is clean on the script, and `make validate` passes with it
  named among the scripts `setup.sh` does not run.

Not run: on the Pi, so systemd, `sudo`, the bouncer, keepalived and a real
handover, and a reinstall through a real backup, drill, install and restore.
The first `make stop` and `make start` there, then `make reinstall
RESTORE=1`, are the proof of those.

## 7n. The IoT network and the VLANs checked, and work devices weighed — what was run, 2026-10-24

Asked for by the owner on 2026-10-24: verify the IoT router and VLAN setup,
and consider how work-issued devices should be handled. No ER7206 was at
hand, and this host's proxy refuses TP-Link's sites, so its FAQs and guides
were read through search results, a secondary source; what each step must
achieve is still proved only by docs/09-iot.md §10 and docs/05-router.md §4
step 8 on the router itself.

- **Confirmed**: the ER7206's ports, 1 SFP WAN, 1 RJ45 WAN, 2 changeable
  WAN/LAN and 2 LAN (retail specifications), so four LAN-capable ports;
  FAQ 3309's one-way block, V1 hardware on firmware 1.2, standalone only,
  Direction ALL; FAQ 3745's controller rule, Omada Controller 5.9,
  LAN→LAN, Deny, IoT to LAN, States Type Auto; FAQ 4279, a new LAN joining
  every LAN port in standalone mode and only the chosen ones under a
  controller; FAQ 3157, a network of purpose *VLAN* added to every gateway
  LAN port and one of purpose *Interface* to the ports chosen; FAQ 4073, the
  default LAN untagged on every gateway LAN port, for good; the user guides'
  **Network > VLAN > VLAN**. The DMZ's controller-mode claims in
  docs/05-router.md §4 and §8 stand on these.
- **Changed**: docs/09-iot.md §4.2 gives the managed switch its true reason
  under a controller, which can hold an *Interface* network to chosen ports
  but cannot take the default LAN off a gateway port; the router's own UI,
  which a community report on V1 firmware 1.2.3 says standalone access
  control does not cover, in §1's table, §4.1 and §13, and in
  docs/05-router.md §11; the DMZ and rule 3 in §1's diagram. In
  docs/06-segments.md, an edge label still read "oifname accepr-*", from the
  `br-*` wildcard the bridges' names replaced; it now names the
  `ct status dnat` accept, and Traefik's ports as the exception. In
  docs/02-networking.md the DMZ diagram's Traefik branch now carries HTTP/3's
  udp 443 as the chain does.
- **Read against the code**: `iot.nft` admits the segment's DNS DNAT'd on 53
  and drops the rest, jumped to ahead of the bridge accept, and the
  standby's `standby.nft` and `dns-clients.sh` grant DNS to `${LAN_SUBNET}`
  and `IOT_SUBNET` alone, as docs/09-iot.md §7 says.
- **Found and closed**: `make validate` checked none of the DMZ's own
  values. `DMZ_VLAN_ID` 1, the LAN's VLAN, passed, which puts the DMZ in the
  LAN's broadcast domain past every rule here; so did 0, 4095 and `020`, a
  `DMZ_SUBNET` of any size but the /24 `11-dmz.network` writes, a
  `DMZ_PI_IP` or DMZ host outside it or on its network or broadcast address,
  two of them alike, a `DMZ_IF` past the kernel's 15 characters, and
  `DMZ_IF` equal to `LAN_IF`. A check of its own now refuses each: 16
  crafted values, each failing alone; the contract `.env` passes, at 105 OK;
  and with `DMZ_VLAN_ID=1` it was the only check in the run to fail.
- **Not confirmed**: FAQ 4040, which the pages cite and no search finds;
  whether Omada's *Gateway Management Page* rule also catches DHCP renewals
  sent to the gateway, which docs/10-work-devices.md §4.2 has proved after
  adding it.
- **Work devices**: docs/10-work-devices.md, proposed and not built (§7
  item 42).

## 7o. The pages set to the house's cabling — what was found, 2026-10-24

The owner described the cabling on 2026-10-24: the Pi and the Proxmox host
on two of the ER7206's ports, and on the other two the house's two wall
ports, whose cables run straight back to it. Each wall port feeds an
unmanaged switch, one of which feeds a third, and personal and work
computers share them. The work laptops dock on Ethernet and have Wi-Fi too.
No router or switch was at hand; what follows reads the pages against that
description.

- **The DMZ holds as cabled, in standalone mode only.** VLAN 20's members are
  the Pi's and Proxmox's ports, tagged, and both wall ports' are VLAN 1
  alone, which docs/05-router.md §4's table now names. An unmanaged switch
  forwards a tagged frame like any other, so a wall port carrying VLAN 20
  would put every device behind it one `ip link add` from the DMZ hosts,
  past the Pi; §4 step 8 gains that check, from a laptop behind each wall
  port while the Pi captures. Under an Omada controller a network of purpose
  *VLAN* is tagged on every gateway LAN port (FAQ 3157, §7n), the wall
  ports' included, so adoption now waits for a managed switch beside the
  router holding the Pi, Proxmox and both wall ports (§4 step 1, §8).
- **The pages assumed ports the house does not have.** docs/09-iot.md §3 put
  the household access point and the TV's wall port on router ports and the
  IoT access point on a managed switch beside the router, and its §6 offered
  "any free wall port"; docs/10-work-devices.md §6 gave the office a wall
  port of its own; docs/06-segments.md §3.1 called a managed switch
  something VLAN 20 requires; docs/05-router.md §10 and docs/07-standby.md
  step 2 gave the household access point and the standby router ports. Each
  now follows the cabling: the IoT access point and the work docks share a
  wall port through an 802.1Q switch put in place of that room's unmanaged
  one, the router port feeding it a trunk (VLAN 1 untagged with PVID 1,
  VLAN 30 and 40 tagged, never 20), one switch serving both; or, for work, a
  wall port given to it alone, in standalone mode only, since a controller
  keeps the default LAN on every gateway port (FAQ 4073).
- **Added to the work-device proposal**: a docked laptop is on every network
  its Wi-Fi remembers, so it forgets the household's before it moves
  (docs/10-work-devices.md §6 and §9); the switch's UI must not answer from a
  work port (§10); and Ethernet as a decision of its own, making nine (§11).
- **Not confirmed**: whether the ER7206 drops, on ingress, a frame tagged for
  a VLAN its port is not a member of. docs/05-router.md §4 step 8's capture
  on the Pi answers that either way; the ping alone would not, were only the
  replies dropped on the way out.

## 7p. The access points chosen — what was decided, 2026-10-26

The owner bought the Omada EAP723 recommended on 2026-10-24, decided on
2026-10-25 against an Omada controller and for one 802.1Q switch for now,
its model still open, and on 2026-10-26 to run the IoT network on an old
TP-Link dual-band router in access-point mode. Asked which networks each
access point carries, the owner chose the EAP723 for the household's SSID
and the work network's, and the old router for the IoT network alone. The
aim for later is switches that are reliable, preferably open source, and
from vendors without national-security concerns.

- **docs/10-work-devices.md**: decisions 1 to 3 taken; §5 is now the
  EAP723's settings, standalone, its address on the LAN, Layer-3
  accessibility off, Guest Network off, and 802.3at power from the switch
  or an injector, since none comes in the box. An access point that holds
  no address in the segment needs no rule letting the administrator in, so
  the router's first rule, the permit to `192.168.40.2`, and its
  `WORK_AP` and `ADMIN` groups are gone: three rules standalone, four under
  a controller, renumbered throughout, the diagram and §10 included. §10
  runs once per SSID, and checks the EAP723's UI from the work SSID.
- **docs/09-iot.md**: the old router named as the access point, with a note
  that unmaintained firmware is acceptable in that segment alone; the
  EAP723's port, on the same switch, out of VLAN 30; the household
  passphrase rotated where the household's SSID moves to the EAP723.
- **docs/06-segments.md §3 and §3.7, docs/05-router.md §4 step 1 and §8**:
  the EAP723 replaces the downstream router once it covers the house, and
  every controller section is marked unused.
- **§5** gains the row on the controller and the access points' roles.
- **Not confirmed**: the EAP723's standalone menus, its PoE draw (18.6 W in
  a third-party table, 802.3at in TP-Link's datasheet), and whether its
  standalone firmware offers any limit on who reaches its UI beyond the
  subnet. The pages state what each setting must achieve; §10 proves it.

## 7q. Four pins moved — what was run, 2026-10-27

The owner asked for every service at its newest release on 2026-10-27. Four
of this repository's pins had one, each publishing linux/arm64: wg-easy
15.5.0, adguardhome-sync v0.9.5, Dozzle v11.3.5 and Uptime Kuma 2.5.8; §5's
rows say what was read in each. All four were under four days old by their
registries' dates, so the Updates group would not have listed them yet; the
owner's request moved them. Everything else here was current or deliberately
held (`HELD` in `check-tags.sh`). Two changes ride with the pins: Dozzle's
clean-up schedule is locked by `DOZZLE_AUTO_CLEANUP: "off"`, and
adguardhome-sync, whose image is now Alpine with Go's toolchain, runs
read-only with no capability; `validate.sh` requires both, refuses a
`DOZZLE_AUTO_CLEANUP` that would stop Dozzle at start, and refuses a
`WG_INTERFACE` other than wg0. Runs were on a test host with Docker 29.8.2
and Compose 5.6.0, removed afterwards; GHCR's and quay.io's blob hosts
refused it, so wg-easy and adguardhome-sync could not be pulled.

Run:

- **Dozzle v11.3.5**, Docker Hub's image, as this stack's hub (its
  environment, `DOZZLE_AUTO_CLEANUP: "off"` among it, read-only, `/tmp` and
  `/data` tmpfs, `dozzle.yml` read-only, its own socket proxy on
  `dozzle.cfg`) beside the media VM's agent as `stacks/logs.yaml` defines it,
  with its own proxy on `dozzle-agent.cfg`, and a pair made as
  `dozzle-pair.sh` makes it: both healthy and on the pair; `agent-test`
  connected. `/api/setup` reported `windowOpen`, `canWrite` and
  `canWriteUpdates` false and `autoPruneMode` locked; `PATCH /api/setup/config`
  for actions, the shell, the update schedule, `updateContainers` and the
  clean-up schedule, agent add and removal, the certificate, the restart,
  the account and the auth each answered 403. The agent's
  `/api/hosts/{host}/reclaimable` answered 404, and through both proxies
  `/system/df` answered 403 and `/containers/json` 200. Recreated without
  `dozzle.yml`, the window open: with the variable the clean-up schedule
  answered 409 and stayed off, and actions 409; without it the schedule
  answered 204 and became daily. `DOZZLE_AUTO_CLEANUP=hourly` exited 1,
  "invalid auto cleanup mode". With hub and agent on one daemon in the test,
  the hub logged that an agent with its own host ID was found and dropped
  the duplicate, which two hosts never share.
- **Uptime Kuma**, §7 item 26, from a scratch copy of the working tree with
  the contract `.env`, under Compose renamed as in §7j (`b7g_*`, `b7g-*`):
  2.5.7 converged from empty and checked clean; 2.5.8 over that volume
  answered in 2 seconds as uid 1000 on Node 22.23.4 and `--check` was clean;
  a monitor renamed with its interval changed, and another deleted, through
  the UI's own events, were named by `--check` (exit 1) and put back, after
  which `--check` and a second converge changed nothing;
  `--push gateway-backup` exited 0 and its newest beat read up, `OK`, a push
  for a job nothing declares exited 1, and `heartbeat.sh`'s read of the newest
  row worked. 49 objects, one status page, 56 migrations. From an empty volume
  2.5.8 converged and checked clean, the volume taken over by uid 1000.
- **adguardhome-sync v0.9.5** as a stand-in, as §5's row says: upstream's
  linux/amd64 release binary, whose SHA-256 matched `checksums.txt`, in the
  tag's final-stage layout on `golang:1.27-alpine` (uid 1001, `/bin/sh`, Go
  1.27.3), with the service's rendered environment and pin mount, read-only,
  no capability and `no-new-privileges`, between two AdGuard v0.107.79
  containers, the standby on HTTPS 3443 with a certificate for its address.
  The first push set the Pi's user rules, rewrite and DNS settings, and the
  log check passed; the two AdGuards then agreed on user rules, rewrites and
  upstreams, the standby keeping its two blocklists and TLS. A second push was
  clean. A certificate the standby does not serve logged
  `x509: certificate signed by unknown authority` at ERROR, exit 0 all the
  same, and the log check failed. Its first line reads `"version":"0.9.5"`,
  which `validate.sh`'s canned logs now carry, with v0.9.5's callers.
- **`validate.sh`** on fresh copies of all five repositories with the contract
  `.env` files and ShellCheck: exit 0, 105 OK, no FAIL and its nine notes, as
  before the moves but for the wg-easy tag in one line. Six breakages, each on
  its own copy, each failed alone and for its own reason: the sync service's
  `read_only`, its `cap_drop` and its `no-new-privileges` each removed;
  `WG_INTERFACE: wg1` given to wg-easy; `DOZZLE_AUTO_CLEANUP: "hourly"`, named
  as stopping Dozzle at start; and the variable removed, named among the
  settings the wizard could then write.
- **wg-easy 15.5.0**, its server built from the tag with its own lockfile (pnpm
  12.14.0; `pnpm build`, Nitro, 33 seconds), not the image: GHCR's blob host and
  Alpine's package mirror both refuse this test host. It ran on Docker Hub's
  `node:24-bookworm-slim` through `stacks/access.yaml` as written, with the
  contract `.env` but `LAN_IF=end0`, and an override that mounted the build and
  stubs for `wg` (X25519 keys made by Node's own crypto), `wg-quick`,
  `iptables`, `ip6tables` and `modinfo`, so no interface or rule was made. The
  first start ran the migrations, 0009 included, logged "Creating initial user"
  and closed setup, its hooks stored with `{{interface}}`. `wg-easy-config.sh`
  set the device from `eth0` to `end0` and the keepalive from 0 to 25 and
  restarted wg0; a second run read the database, needed no login and changed
  nothing; `--check` and `--check-password` failed only on admin's missing TOTP,
  as they must. The PostUp it wrote to `wg0.conf` masquerades 10.8.0.0/24 out of
  `end0` and accepts forwarding in and out of `wg0`, the template filled in.
  With `WG_HOST`, `WG_PORT` and `PI_LAN_IP` changed in `.env`, one run moved the
  listen port, the peers' endpoint and their DNS and named the router forward
  and public record to move; the next changed nothing. A peer made through the
  API got 10.8.0.2, and its configuration the new endpoint, DNS and keepalive
  25; its `GET /api/client/:id` carried 37 fields, the public key but neither
  the private key nor the preshared key. Restarted, it logged "Setup already
  done", and a converge changed nothing. The server logged no error.

Not run: wg-easy 15.5.0's and adguardhome-sync v0.9.5's own images, which only
GHCR and quay.io serve, and wg-easy's WireGuard and iptables, stubbed above;
Kuma's monitors against real targets; Dozzle on the Pi's Docker.

## 7r. qui on the media VM — what was run, 2026-10-27

The owner asked for qui, autobrr's web interface for qBittorrent, on 2026-10-27.
selfhost-media runs it under the `qui` profile, its account made before it
serves anyone and its External Programs shut (its AGENTS.md, sections 5 and 8);
here it gains what every admin route has:

- **The route** `qui.${DOMAIN}` on `chain-admin`, to `${VM_MEDIA_HOST}:7476`
  with the Host passed through, which qui's allowlist names.
- **Its application in Authentik**, `qui`, a forward-auth provider in the
  embedded outpost, bound to `gateway-admins` alone, in `access.yaml`.
- **Its monitor**, `${VM_MEDIA_HOST}:7476/health` under the `qui` profile, which
  `.env.example`'s `MEDIA_PROFILES` now lists. selfhost-media declares the
  image's own healthcheck, so `make validate` compares the two paths.
- **docs/04-services.md**: qui on `media_ingress` in the diagram.

`make validate` against its siblings with the contract's `.env` files: 105 OK
and no FAIL, the media VM's 16 routed ports its 16 published, and the 12
monitors whose services' healthchecks name a URL asking what those ask, qui's
among them. Each failed alone: the monitor asking `/healthz`, the service sent
to 7477, `qui` missing from `MEDIA_PROFILES`, and the application's binding to
`gateway-admins` removed, "anyone who can sign in reaches it".

On 2026-10-30, as the owner asked, the route ran: Traefik v3.7.16 with this
repository's own rendering of qui's router, service, `chain-admin` and TLS
options, a test CA's certificate in place of Let's Encrypt, and a stand-in
answering as Authentik's outpost, in front of qui on its published port. Without
a session it sent the browser to sign in; from outside `ADMIN_SUBNET`, 403; with
one, qui's page with the security headers, its assets gzipped, its own sign-in
with a `Secure` cookie, and its event stream unbuffered (selfhost-media's
AGENTS.md, section 8). Not run: the real outpost and Let's Encrypt.

## 7s. openGym on the personal VM — what was run, 2026-10-27

The owner asked for openGym, a workout and body-weight tracker, on 2026-10-27.
selfhost-personal runs it under the `gym` profile, its nginx on
`personal_ingress` and its server on an internal network of its own, signing
each partner in by passkey, its sign-up closed once both profiles exist (its
AGENTS.md, sections 5 and 7, item 39); here it gains what every personal route
has:

- **The route** `gym.${DOMAIN}` on `chain-personal`, the name openGym's passkeys
  are bound to (its `RP_ID`), to `${VM_PERSONAL_HOST}:8383`, with Traefik's
  health check on `/api/health`.
- **Its application in Authentik**, `gym`, a forward-auth provider in the
  embedded outpost, bound to `personal` alone: openGym has no OpenID sign-in.
- **Its monitor**, `${VM_PERSONAL_HOST}:8383/api/health` under the `gym`
  profile, which `.env.example`'s `PERSONAL_PROFILES` now lists.
- **docs/04-services.md**: its row, its health path, and openGym's sign-up among
  what forward auth guards.

`make validate` against its siblings with the contract's `.env` files: 105 OK
and no FAIL, the personal VM's 6 routed ports its 6 published, and its 6
monitors and Traefik's checks asking what each service's healthcheck asks,
openGym's among them. Each failed alone: the application's binding to `personal`
removed, "admits anyone who can sign in"; Traefik's check on `/`; and the
published port moved to 8384.

Not run: openGym itself, whose images the proxy here refuses, and so the route
to it.

## 7t. Three pins moved — what was run, 2026-10-30

The owner asked for every service at its newest release on 2026-10-30. Three of
this repository's pins had one, each publishing linux/arm64: Dozzle v11.4.0 and
Vector 0.61.0, both of 2026-10-29, and CrowdSec v1.8.2 of 2026-10-26; §5's rows
say what was read in Dozzle and CrowdSec. All three were under four days old by
their registries' dates, so the Updates group would not have listed them yet;
the owner's request moved them. Everything else here was current or held (`HELD`
in `check-tags.sh`), and the host bouncer's newest release is v0.0.38, which
`smoke.sh` already lists as audited. Runs were on a test host with Docker 29.8.2
and Compose 5.6.0, removed afterwards.

Vector 0.61.0, read from its tag: its one breaking change makes a `vector`
sink's address without a scheme mean HTTPS, and this stack has no `vector` sink.
The `file` and `docker_logs` sources, `dedupe`, `remap` and the `file` sink are
byte-identical to 0.60.0's, and with them every line cited here and in the
template; `timezone_to_offset` is unchanged. The rest is other components',
VRL's new `range` and the bundled root store, which drops the roots Mozilla has
since distrusted, `emSign ECC Root CA - G3` among them: a log host behind
`LOG_REMOTE_URL` whose chain ends at one now fails validation.

Run:

- **Dozzle v11.4.0**, Docker Hub's image (its label names the release commit),
  as this stack's hub beside the media VM's agent, each behind its own proxy,
  exactly as §7q ran v11.3.5: both healthy, and `agent-test` connected on the
  pair. `/api/setup` reported `windowOpen`, `canWrite` and `canWriteUpdates`
  false; the config route for actions, the shell, the update schedule,
  `updateContainers` and the clean-up schedule, agent add and removal, the
  certificate, the restart, the account and the auth each answered 403. The new
  update route, a restart, the reclaimable route and `/api/update/self/check`
  each answered 404, and the page carried `"enableUpdates":false`. Through both
  proxies `/system/df` answered 403 and `/containers/json` 200. Recreated
  without `dozzle.yml`, the window open: with `DOZZLE_AUTO_CLEANUP` the clean-up
  schedule answered 409 and stayed off, and actions 409; without it the schedule
  answered 204 and became daily. `DOZZLE_AUTO_CLEANUP=hourly` exited 1, "invalid
  auto cleanup mode".
- **Vector 0.61.0** on this tree's own rendering of `vector.yaml` and, with a
  test `LOG_REMOTE_URL`, `remote.yaml`, the shared socket proxy's policy in
  front of Docker: `vector validate` passed at 0.60.0 and 0.61.0. 0.60.0,
  0.61.0, 0.60.0 and 0.61.0 in turn took over the access log's checkpoint, each
  healthy, while the log grew during each run and between them, and its 320
  lines were archived once each, none missing. A container that wrote three
  lines a second apart and exited ten seconds later had its last line archived
  once; the same text written twice, twice; 300 lines at once, 300. Over nine
  sample access-log lines, the copy a stand-in log host received carried none of
  eight credentials, each `REDACTED` (`api_key`, `id_token_hint` behind
  `\u0026`, Ghostfolio's `/auth/eyJ…`, `token`, `code`, `state`,
  `token_type_hint`, `itoken`), and `q=tokenomics`, `/api/v1/auth/anonymous` and
  `/en/authors/eyJunk` whole; the local archive kept all eight, as §5 says it
  does. The host saw the `Authorization` header from `LOG_REMOTE_TOKEN`. Neither
  release logged anything at `warn`.
- **`validate.sh`** on fresh copies of all five repositories with the contract
  `.env` files and ShellCheck: exit 0, 106 OK, no FAIL and eight notes, as
  before the moves but that, with Docker running, the socket proxy's template
  was compared with its image, OK, rather than noted.

Not run: CrowdSec v1.8.2. Its entrypoint asks `version.crowdsec.net` for the hub
branch, and the collections fetch `hub-cdn.crowdsec.net` and
`hub-data.crowdsec.net`; the test host's proxy refuses all three, so neither
v1.8.1 nor v1.8.2 could install this stack's collections, and each exited at
start. Nor were Dozzle and Vector run on the Pi's Docker.

## 7u. Three pins moved — what was run, 2026-11-03

The owner asked again for every service at its newest release on 2026-11-03.
Three of this repository's pins had one, each publishing linux/arm64: Traefik
v3.7.17, tagged on 2026-10-29 and pushed to Docker Hub on 2026-11-03; Uptime
Kuma 2.5.9 of 2026-10-31; and adguardhome-sync v0.9.6 of 2026-11-01. §5's rows
say what was read in each. Everything else here was current or held (`HELD` in
`check-tags.sh`), the plugin at v1.8.1 and the host bouncer at v0.0.38 among
them, and so were the standby's Unbound and AdGuard. Runs were on a test host
with Docker 29.8.2, removed afterwards.

Run:

- **Traefik v3.7.16, then v3.7.17**, on this tree's rendered static and dynamic
  configuration, changed as §7j's run changed it — the plugin as a local
  plugin, ACME pointed at nothing, `api.insecure` to count what it built — and
  with the Docker provider dropped, there being no socket proxy, so only the
  file provider's routers were built, with two of the test's own in front of an
  echo backend, one on `chain-admin` and one on `crowdsec`. A stand-in answered
  as Authentik's outpost, and CrowdSec v1.8.2 as a LAPI alone. Each tag built
  42 routers, 39 services and 18 middlewares, every one enabled, and logged the
  same error and warning lines, the plugin loaded. From `ADMIN_SUBNET`,
  `chain-admin` sent a request without a session to sign in and passed one with
  it; from outside, 403. With a session, a client's `X_authentik_username` and
  `X.authentik.username` never reached the backend, only the outpost's
  `X-Authentik-Username`. A CONNECT over HTTP/1.1 and HTTP/2 answered 501. An
  event stream through `chain-admin`, gzip asked, came back gzipped with its
  first event in 12 to 18 ms over both. A ban on the edge bridge's address
  answered 403 within one poll, a LAN address beside it 200, and the deletion
  200 again; the LAPI listed the bouncer as v1.8.1. A search on SearXNG's
  router, with a session and without, wrote no access-log line and its query
  nowhere, where `homarr-refused`'s 418, `web-to-websecure`'s 301 and the test
  router's 200 each wrote one, and the ping none. Each was healthy within two
  seconds of a restart. One answer differed: on the ping entry point v3.7.16
  answered 200 to a request with 9,438 header lines, where v3.7.17 answered
  500 and refused 501 with 431, before routing and unlogged.
- **Uptime Kuma 2.5.9** over 2.5.8's volume, with this stack's flags, as §7q
  ran 2.5.8: `uptime-kuma.sh` filled 2.5.8 from empty and checked clean; 2.5.9
  over it checked clean; a monitor renamed with a new interval and another
  deleted, through the UI's own socket events, made `--check` fail naming both,
  and a converge put both back; a second converge changed nothing; a push for
  `gateway-backup` stored `OK`, and one for a job nothing declares exited 1;
  `heartbeat.sh`'s read of the newest row worked; 56 migrations, 50 monitors in
  7 groups and one status page. Kuma logged one `FOREIGN KEY` failure, the
  daily statistics of the monitor deleted while its check was in flight. From
  empty, 2.5.9 converged and checked clean, the volume taken over by uid 1000.
- **adguardhome-sync v0.9.6** as a stand-in, GHCR serving no layers here:
  upstream's linux/amd64 release binary, checked against `checksums.txt`, in
  v0.9.6's own final-stage layout — `scratch`, the CA bundle, zoneinfo and the
  binary as 1001, four layers as GHCR's manifest lists — between two AdGuard
  v0.107.79 containers, read-only and with no capability, with the service's
  rendered environment and mount. It has no shell. Two pushes were clean by
  `standby-sync.sh --check-log`; the standby's user rules, rewrites and
  upstreams equalled the Pi's, its two blocklists and TLS left alone; the six
  disabled features were named; and a certificate the standby does not serve
  made the push log `x509: certificate signed by unknown authority` and the
  log check fail. Its log lines carried v0.9.5's callers, and
  `"version":"0.9.6"`.
- **The architecture**, read against the code, as on 2026-10-24: the README's
  and §2's account of the VMs, docs/04-services.md's diagram of the media VM
  and its tables of the apps and personal VMs' routes held, each route's host,
  chain and port as the rendered routers have them, and each service named on
  the network its VM's Compose puts it on. qui and openGym, new since, each
  have a route, a monitor and an Authentik application; the dashboard keeps
  one tile per VM, as designed. The standby's README diagram and §2 held
  against its `compose.yaml`. Nothing here changed; two VM repositories'
  pages did (their AGENTS.md, section 8).
- **`validate.sh`** on fresh copies of all five repositories with the contract
  `.env` files and ShellCheck: exit 0, 105 OK, no FAIL and nine notes, the
  same as before the moves; Docker was not running there, so the socket
  proxy's template was noted rather than compared with its image, as §7t's
  run compared it.

Not run: the three on the Pi's Docker; Traefik's Docker provider and its label
routers, Authentik's own outpost and Let's Encrypt; and adguardhome-sync's
published image, which GHCR alone serves and would not let the test host pull.

## 7v. jsDelivr off the gateway's pages — what was run, 2026-11-03

The owner asked on 2026-11-03 that nothing here use jsDelivr, then that what
remained of it go. The test: no page, script or server of the house asks
`cdn.jsdelivr.net` for anything; an address in a file nothing runs — a README,
a default the application overrides, a route nothing serves — is not a use.
Every image the gateway runs was searched file by file for the name. Traefik,
AdGuard and Dozzle hold none. wg-easy 15.5.0, built from its tag, holds none in
`.output`. Authentik's are Django's GIS widgets and drf-spectacular's defaults,
neither routed (only `SpectacularAPIView` and `APIBrowserView` are). Three
uses were live, and each is now refused at Traefik:

- **qui's and Dispatcharr's API pages**, Swagger UI and ReDoc, whose code comes
  from jsDelivr: `qui-refused` and `dispatcharr-refused` on `noop@internal`,
  the schemas left answering (§5). On Traefik v3.7.17 with the template's
  rules and an echo backend: the seven refused paths 418, in any case and with
  a trailing slash or a doubled one, and ten of the apps' own paths 200.
- **Uptime Kuma's flag font**: `chain-status`, with `fonts-self` (§4). In
  Chromium with Windows's emoji drawing simulated, Kuma's own polyfill asked
  jsDelivr for the font on Kuma's port and was refused it, with nothing sent,
  through Traefik.
- **Homepage's icons**, none of which is set: `validate.sh` now fails an
  `icon` key in its configuration, since every icon name becomes a jsDelivr
  address (§5).

`validate.sh` was run on nine broken copies: either refusal dropped, narrowed
to Swagger, widened to all of `/api/`, made case-sensitive or pointed at the
app; a tile with an icon; Kuma back on `chain-admin`; the policy admitting
jsDelivr; and `chain-status` without forward auth. Each failed, naming what
broke.

Asked then to resolve what remained, Kuma's flags among it, the same day:
Kuma is built here (`images/uptime-kuma`, §5), its flag font its own, and
the policy kept as the guard. Built through `stacks/observability.yaml`
from a copy of this tree with the contract's environment in 32 s, a cached
rebuild in 1; upstream's owners and modes kept; no script of its page,
plain, gzipped or brotli'd, named jsDelivr, and each compressed copy
decompressed to the changed script. Behind Traefik v3.7.17 with
`fonts-self` the font answered 200 as `font/woff2`, the script with brotli
asked named no jsDelivr, and in Chromium with Windows's emoji drawing
simulated the polyfill ran, its font loaded from
`/assets/TwemojiCountryFlags.woff2`, no other host was asked and the policy
refused nothing. `validate.sh` on six more broken copies — the tag apart
from the Dockerfile, pullable, built from elsewhere, an `ADD`, another
service built here, and a `gw-` image nothing builds — failed each.

## 7w. Two pins moved, the standby's with them, and the architecture reviewed — what was run, 2026-11-06

The owner asked on 2026-11-06 for everything at its newest release, and for
the architecture to be audited and its improvements and ideal recorded. Two
of this repository's pins had a release, each publishing linux/arm64:
AdGuard Home v0.107.80 of 2026-11-03 and Dozzle v11.4.1 of 2026-11-05. The
standby's AdGuard moved with this one's, its Unbound staying at 1.26.2,
still `klutchell/unbound`'s newest version tag (its newer tags name builds,
not releases). Everything else was current or held. The review is
docs/11-architecture-review.md, and its open findings §7's item 43.

Read:

- **AdGuard Home v0.107.80**, five commits from v0.107.79: Go 1.27.3 for its
  security fixes, Multipath TCP turned off for CVE-2026-98432, newer
  `x/crypto` and `x/net`, a query-log decoding fix, a Windows fix and the
  release scripts. No handler, `openapi.yaml` or file cited here or in the
  standby changed, so every citation moved.
- **Dozzle v11.4.1**, §5's row: three new reads in the agent, two new hub
  routes that both proxies refuse, and a clean-up label.

Run, on a test host with Docker 29.8.2, removed afterwards:

- **AdGuard Home v0.107.79, then v0.107.80 over its configuration and work
  directory**, the work directory 0700 and bind-mounted as the standby's
  `compose.yaml` mounts it: v0.107.79 set up from empty through the calls
  `adguard-setup.sh` makes — the unauthenticated wizard, a rewrite, the
  query-log and statistics settings, and the TLS pair for 3443 made for one
  address — then both answered alike: status, `filtering/status` in the
  shape `adguard-filters.sh` reads, the rewrite over DNS, HTTPS on 3443 with
  the made certificate pinned and refused with the public roots, and a
  login answered 200, 403 five times and then 429, for `block_auth_min`.
  Neither warned of its work directory's mode; after setup v0.107.80's
  wizard answered 404, a second install 404. The setup script itself was not
  run: it reaches the blocklists through AdGuard's own upstream, Unbound,
  which the test host had not.
- **Dozzle v11.4.1**, as the hub beside the media VM's agent, each behind
  its own proxy, as §7t ran v11.4.0, with the same results (§5's row); the
  new network and volume routes passed on each proxy's 403.
- **`validate.sh`** on fresh copies of all five repositories with the
  contract `.env` files and ShellCheck: exit 0 in each, this one 107 OK, no
  FAIL and eight notes, Docker running, so the socket proxy's template was
  compared with its image; media 17 OK, apps 16, personal 16 and the
  standby 17. The VMs' new rules each failed a broken copy (their AGENTS.md,
  section 8).

Not run: either release on the Pi's or the Zero's own Docker, and
`adguard-setup.sh` and `adguard-filters.sh` end to end.

## 8. Failure modes worth knowing

| Symptom | Likely cause |
|---|---|
| `docker compose up` stops with `network gw_logs declared as external, but could not be found`, or `gw_dozzle` or volume `gw_dozzle_socket` | A checkout from 2026-10-17 on, where Dozzle is kept apart, on a host whose networks predate it. `make reload` runs the host step, which makes all three, then, since the loaded ruleset names neither bridge, the firewall step, before its stack step recreates Dozzle, Traefik and Uptime Kuma on them; `make up` alone does neither (§5, the row on Dozzle's networks) |
| `logs.${DOMAIN}` answers 502, Uptime Kuma marks Dozzle down and Dozzle reaches no agent, after the update that kept Dozzle apart | The loaded ruleset names neither `gw-logs` nor `gw-dozzle`, so `forward` drops their traffic, Traefik's and Kuma's to Dozzle on the same bridge included: Dozzle was moved by `sudo ./scripts/host-prep.sh && make up`, or the firewall step's `keep` was not typed and the ruleset reverted. `make dmz` loads it; `make reload` loads it before it moves anything. Or the agent alone is unreachable: it is named at an address or port that bridge cannot reach, which `make validate` fails, a VM's address on 7007 |
| Uptime Kuma marks Dozzle down while `make smoke` finds it healthy | Kuma is off `gw_logs`, the one network it shares with Dozzle, which `make validate` fails as a monitor asking a container on no network Kuma shares, and `make up` puts back; or the loaded ruleset does not name `gw-logs` (the row above) |
| VPN clients denied by `lan-only` | `userland-proxy` not `false`; peers appear as the bridge gateway |
| Pages load but video stalls over VPN | MSS clamping missing or MTU mismatch; check the `maxseg` rule |
| Traefik route returns 404 after a template edit | `render` not re-run, or the variable is missing from `render.sh` |
| Config contains a literal `${VAR}` | Same cause; the render now fails outright rather than emitting it |
| A subnet renders as empty rather than missing | The variable is set but blank, or absent from `config-render`'s environment; `validate.sh` catches the latter |
| `make validate` says a rendered file has a `mapping key … already defined` | A key given twice in one mapping, typically a copied router block that kept its name. Traefik's YAML decoder refuses the file, and one such file empties the whole file provider at its next start: every file router, and every label router on a `chain-*@file`, answers 404. Remove the repeat |
| `make validate` says a router, middleware or service is defined in two files | Traefik loads the dynamic directory in file-name order and serves the first definition of a name, logging the rest as skipped. A second `admin-only` in a later file changes nothing, and one in an earlier file replaces the real one. Keep one |
| `make validate` says a service `is exposed to Traefik and has no router` | Traefik makes a router for it anyway, on ``Host(`<service>-gateway`)`` and with no middleware. Give it a router with a chain, or remove `traefik.enable`; if the service has no such label, `exposedByDefault` has been turned on in Traefik's static file, which exposes every container |
| `make validate` says `.env.example` ships values the placeholder patterns do not recognise | A real name or secret went into the example, so a copy made from an older example would no longer be caught. Put an `example.com`, `example.net` or `generate-with-…` placeholder back |
| `make validate` says the firewall rule-order check did not run to completion, because the rendered ruleset runs a command outside a table block, includes a file, or hooks a second chain at `input` or `forward` | The check reads `table inet gateway` the way `nft` does and walks its two base chains; a rule added with `add rule` or `insert rule`, an `include`, or another base chain on the same hook changes what it walks without appearing there, so every order result is reported unverified rather than passed. Write the rule inside its chain block in `gateway.nft.tmpl`; a second chain needs the check taught to read it first |
| `make validate` says `forward` or `input` admits something at a rule that cannot match it | The rule-order check reads a rule it cannot fully read as one that may match: everything after a word it does not know, as in `ct reply ip saddr`, which names the reply's address rather than the packet's (`ct original ip daddr`, the address before DNAT, it reads); a protocol by a name only `/etc/protocols` knows, or a connection state by number; an interface name holding `?`, `[` or a `*` before its end, which `nft` reads as letters and a glob as a pattern; and a jump back into a standby chain already being read, or one more than 16 chains deep. Write the protocol as a number, the name outright, or the rule below the drop it would otherwise precede; do not teach the check to read it as a non-match without reading `nft`'s own source |
| Certificates fail to issue | Cloudflare token scope; needs `Zone:DNS:Edit` + `Zone:Zone:Read` |
| A media route answers 502 | Its service's profile is off on the VM, or its port moved on one side only; `make validate` with selfhost-media checked out beside this one names the port |
| An apps or personal route answers 502, then 503 | The same, on that VM: its service's profile is off there (`paste`, `convert` or `watch` on the apps VM, `people` on the personal VM), its port moved on one side only, or the VM is down. `make validate` with selfhost-apps or selfhost-personal beside this one names a moved port; a 503 with the service up is a health check asking a path the service does not answer, which the same comparison names |
| `make validate` says `apps parity NOT checked` or `personal parity NOT checked` | No checkout with `compose.yaml` and `stacks/` at `../selfhost-apps` or `../selfhost-personal`. Clone it there, or set `APPS_REPO` or `PERSONAL_REPO`; until then that VM's ports, monitors, values and clients are unverified, not passed |
| `make validate` says a sibling's service `publishes ..., which the route check cannot read` | That port is in long syntax, carries a `:-` default or a literal address. Write it `${VM_X_HOST:?...}:HOST:CONTAINER`, a short-syntax list item, on the VM's own variable |
| `make validate` says the VMs it judges are not the ones `.env.example` defines, or that `dmz-setup.sh` checks other VMs | A VM was added, or renamed, in one list only. Add its `VM_*_HOST` to `.env.example`, the `vms` array in `validate.sh`, `dmz-setup.sh`'s loop, `render.sh`'s `VARS`, `config-render`'s environment, `gateway.nft`'s drop and `recovery-refused` together (invariant 15) |
| A forward-auth route answers 404 | Authentik has no provider for the host, or the embedded outpost does not serve it: `make validate` names a route missing from `access.yaml`, and `make smoke` one missing from Authentik |
| `make validate` says no router is named `authentik-outpost`, or that router `authentik-outpost` does not answer `/outpost.goauthentik.io/` on a host or is not shown to answer every path under it but `auth/` | The first: the router was renamed or removed from `authentik.yaml.tmpl`. The second: a forward-auth route on a name other than exactly one label below `${DOMAIN}` — two or more labels below it, `${DOMAIN}` itself, or a name outside it — which the outpost's `Host` wildcard does not cover; name that host in the outpost's rule too, bracketed with the wildcard ahead of `&& PathPrefix`, rather than returning to a regular expression. The third: a `PathPrefix` narrower than `/outpost.goauthentik.io/`, or a `!PathPrefix` that leaves out more than `/outpost.goauthentik.io/auth/` |
| `make validate` says router `authentik-outpost` may answer paths outside `/outpost.goauthentik.io/`, or that it cannot read the router's rule | The first: a rule some branch of which matches without a `PathPrefix` at or under `/outpost.goauthentik.io/`, such as a `Host` with no `PathPrefix`, a host joined with `\|\|` outside the brackets, or a shorter prefix, `/outpost.goauthentik.io` included. At priority 1000 the router would take those paths from the routes they belong to and send them to Authentik on `chain-identity`. The second: a matcher other than `Host` and `PathPrefix`, double-quoted arguments, or a spelling or argument Traefik refuses (`hOsT`, `pathPrefix`, a prefix without its leading `/`) |
| Signing in to a forward-auth route lands on `http://localhost/...` | The embedded outpost's `authentik_host` is empty; `./scripts/authentik-blueprints.sh` sets it again |
| A household member reaches an admin UI | An application lost its `gateway-admins` binding, or gained another; `make smoke` names it, and an extra binding is removed in Authentik by hand |
| `make smoke` says a group inherits `gateway-admins` | A household group was given a parent at or under `gateway-admins` in Authentik's UI (Directory, Groups), so each of its members passes every `chain-admin` binding. Remove the parent there: an apply never removes one |
| `make smoke` or the authentik step says Authentik holds an OpenID provider no blueprint declares | It was made in Authentik's UI, a sign-in no file records. An apply never deletes one: delete it and its application under Applications, or declare it in `access.yaml` |
| `make validate`, `make smoke` or the authentik step says a blueprint binds an application outside `access.yaml`, or only under a condition | Move the binding into `access.yaml`, beside its application, and bind it outright: a differing comparison applies `access.yaml`, and a condition cannot be judged before Authentik evaluates it (§5) |
| An invitation link says "Invalid invite" | It was opened once already, in some browser, or it expired; `make invite` makes another |
| An invitation refuses the username someone chose | It is not lower-case letters, digits, `.`, `_` and `-`, or it matches an existing account ignoring case. Both are on purpose: Jellyfin would sign the two names in as one account (§5) |
| Jellyfin shows a household member as `sso-<username>`, beside an older local account of the same name | Expected: SSO accounts are prefixed so no username, chosen or guessed, lands on a local Jellyfin account (§5). Move what the old account had, then delete it in Jellyfin; never name a local account `sso-` anything |
| Every Compose command stops with `required variable AUTHENTIK_BOOTSTRAP_PASSWORD is missing a value` | `.env` predates the requirement, or the line was emptied. Set it to `openssl rand -base64 24`: Authentik reads it only on a database it has not set up, so an existing `akadmin` keeps the password it has |
| `make smoke` says Authentik has not finished its setup and `akadmin` has no password | The worker first started with the bootstrap password empty, so `https://auth.${DOMAIN}/` offers `akadmin`'s password to the first visitor. Close it before anything else, as the message says: set the value, recreate the worker, then `ak create_recovery_key 15 akadmin` |
| `make smoke` says an account can sign in as a superuser and is not in `gateway-admins` | Usually `akadmin` made again: it was deleted or renamed, and Authentik's events blueprint applied the bootstrap blueprint on an upgrade that changed it, or an older dump was restored into a newer image (§5). It has `AUTHENTIK_BOOTSTRAP_PASSWORD` and no device. If it is not meant, deactivate it under Directory, Users; deleting it only invites it back. Someone added to `authentik Admins` alone reads the same: add them to `gateway-admins` if that is meant |
| `make smoke` says a superuser has no second factor enrolled | Expected after an install until `akadmin` first signs in, which makes it enrol one (docs/01-install.md, Post-install). Otherwise anyone holding that account's password can sign in and enrol the device themselves: sign in as it and enrol, or deactivate it |
| `make smoke` says a stage, or a flow, "runs only when" a policy allows it | Someone bound a policy in Authentik's UI to the sign-in flow or to `household-enrollment`. An apply never removes a binding, so remove it under Flows and Stages, on the flow's Stage Bindings tab |
| Authentik's System, Blueprints lists `Default - Out-of-box-experience flow` in error after a first start | Its file, one of Authentik's own, is queued twice at a first start, as every blueprint is, and on both fresh starts of 2026.8.4 here the second application deadlocked in Postgres against the first, which had applied it whole (§7f); 2026.8.5's fresh start left it in error the same way (§7j). The initial-setup flow is complete and nothing here reads that status; it clears when an upgrade changes the file. Applying it again by hand was not tried |
| The authentik step says the apply did not finish, stopped after `APPLY_TIMEOUT` | Postgres stopped answering part way, or a slow board needs longer than an hour, where a Pi took 27 minutes on its first install: `APPLY_TIMEOUT=7200 ./scripts/authentik-blueprints.sh`. Authentik kept what it had either way |
| Jellyfin's sign-in fails with `invalid_client` | `JELLYFIN_SSO_CLIENT_SECRET` on the media VM is not this `.env`'s `JELLYFIN_OIDC_CLIENT_SECRET`, or the change has not been applied here: `make reload`, then `make sso` there |
| Every Compose command stops with `required variable HOMARR_OIDC_CLIENT_SECRET is missing a value` | `.env` predates Homarr's client. Set it to `openssl rand -hex 32`, `make reload`, and copy it into selfhost-media's `.env` as `HOMARR_SSO_CLIENT_SECRET` |
| Homarr's sign-in fails with `invalid_client` | `HOMARR_SSO_CLIENT_SECRET` on the media VM is not this `.env`'s `HOMARR_OIDC_CLIENT_SECRET`, or the change has not been applied here: `make reload`, then `make reload` there, which recreates Homarr with it |
| Every Compose command stops with `required variable VM_PERSONAL_HOST`, or one of the four `*_OIDC_CLIENT_SECRET`s of the personal VM, `is missing a value` | `.env` predates the personal VM. Add `VM_PERSONAL_HOST`, with its router reservation and pool exclusion, `APPS_PROFILES`, `PERSONAL_PROFILES` and the four secrets, each `openssl rand -hex 32`, then `make reload` (PLAN.md §0, step 12) |
| Actual's, Ghostfolio's, Wallos's or linkding's sign-in fails with `invalid_client` | That app's `<APP>_SSO_CLIENT_SECRET` in selfhost-personal's `.env` is not this `.env`'s `<APP>_OIDC_CLIENT_SECRET`, or the change has not been applied here: `make reload`, then `make reload` there. `make validate` with that checkout beside compares the two |
| One of the couple is refused by Authentik at `budget.`, `wealth.`, `subs.`, `links.` or `people.${DOMAIN}` | They are not in `personal`, which is given by hand under Directory, Groups, never by an invitation. An administrator outside it is refused there by design, the admin dashboard's Actual Budget tile included (§5) |
| Wallos's sign-in through Authentik signs nobody in | Its e-mail claim says `email_verified` false: the Authentik account has no attribute `email_verified: true`, which an administrator sets by hand. Or the account is not in `personal`, so the `wallos` scope gives no `wallos_account` claim, which Wallos finds its one account by. Or that Wallos account does not exist yet: selfhost-personal sets `OIDC_AUTO_CREATE_USER` false, so no sign-in makes it, and it is made first by hand (its `stacks/subscriptions.yaml`) |
| linkding's browser extension, a linkding or Monica phone app, or a CardDAV client gets a sign-in page or an error | Forward auth answers anything that is not a browser holding its cookie with a redirect, by design; no carve-out is made (§7.32) |
| Actual or Ghostfolio, left open in a tab, stops saving or syncing after about an hour | The forward-auth session lapsed and the app's background requests are redirected to `auth.${DOMAIN}`. Reload the page (§7.33) |
| A search on `search.${DOMAIN}` appears in no access log | By design: the `searxng` router writes none (§5) |
| Authentik lists a provider named `Apps VM` serving nothing | The retired `apps.${DOMAIN}` placeholder's. The blueprint deleted its application and the outpost dropped it; delete the provider under Applications, Providers |
| Authentik refuses Homarr's sign-in for its redirect URI | Homarr builds it from the host and scheme it is asked on, so it was reached another way than `https://mediahub.${DOMAIN}` through Traefik, whose `security-headers` sets `X-Forwarded-Proto: https`; at `${VM_MEDIA_HOST}:7575` directly it asks for `http://` and that address, which `access.yaml` does not list |
| `https://mediahub.${DOMAIN}` shows Homarr's onboarding page | Homarr started before selfhost-media's `homarr.sh` made its account, so its onboarding is open to whoever passes forward auth first. On the VM, `make dashboard`, which names the remedy if the database was onboarded through that page |
| `client-check.sh` says `mediahub.${DOMAIN}` answered Homarr's MCP registration with anything but 418 | `homarr-refused` is not what Traefik serves: the Pi has not run `make reload` since the change was pulled, or the router was removed or ranked below `homarr`, which `make validate` names. A 302 is forward auth on Homarr's own route, a 201 or 400 Homarr itself |
| Locked out after a firewall change | Wait 120 s; `dmz-setup.sh` reverts automatically. A lockout found only at a later login, after `keep`, is not reverted: come in through the console, since no WireGuard peer reaches sshd, clear `TRUSTED_ADMIN_NARROW` or correct `ADMIN_SUBNET`, and run `make dmz` again (§7.10) |
| Every image pull fails on a lookup (`lookup ghcr.io …`, `registry-1.docker.io`, or `failed to resolve reference`), though the Pi answers SSH from the LAN | Not the image names. Either the Pi has no route past the LAN — `ROUTER_IP` is not this LAN's router, and the addressing was kept before `dmz-setup.sh` checked the gateway; `ip route get 1.1.1.1` shows what it routes through, so correct `.env` and run `make dmz` again — or nothing on its path answers DNS: until AdGuard runs, the resolver `host-prep.sh` writes falls through to `1.1.1.1`, which a router rule on outbound DNS without the Pi's exemption removes (§7.12). `make validate` and `setup.sh`'s preflight now refuse the first |
| CrowdSec bans a LAN device | `DOCKER_SUBNET`/`LAN_SUBNET` wrong, or `clientTrustedIPs` not covering the range |
| Bans apply to HTTP but not DNS or SSH | The host bouncer is not running: `systemctl status crowdsec-firewall-bouncer` |
| Every ban vanishes after a firewall reload | Someone flushed the whole ruleset — see invariant 9. The bouncer builds its table only when it starts, so the bans stay gone until `sudo systemctl restart crowdsec-firewall-bouncer` (run at v0.0.36: after a flush, five pulls and a new decision left no table, and the new decision's commit failed with `no such file or directory`) |
| Every published port and every kernel ban went at once, after `apt upgrade` or `systemctl restart nftables` | `nftables.service` stopped with Debian's `nft flush ruleset`: the gateway's drop-in is missing, so the install predates it or it was removed, and `make smoke` says so. `sudo systemctl restart docker crowdsec-firewall-bouncer` puts Docker's tables and the bans back; `make dmz` installs the drop-in, and `make reload` runs the firewall step for it |
| `dmz-setup.sh` ends with "The revert did NOT finish" | It names each step that failed and keeps the previous units and the gateway's tables in the directory it prints. A failed table restore leaves the candidate ruleset loaded, never none |
| A DMZ host reaches nothing at all, not even AdGuard | Its address is outside `${DMZ_SUBNET}`, and the first rule of `input` and `forward` drops anything else on `${DMZ_IF}` as forged (§5). Correct the host's addressing |
| Uptime Kuma's wg-easy monitor, or `vpn.${DOMAIN}`, stops answering though wg-easy runs | The `input` chain admits wg-easy's API from `gw-edge` to `${PI_LAN_IP}` only. A route or monitor asking another address, or a service moved off `gw_edge`, is refused |
| `host-prep.sh` refuses: "docker.service passes --… to dockerd" | A drop-in on Docker's unit sets something this gateway sets in `daemon.json`, and dockerd will not start with both. Remove the flag from the drop-in; `host-prep.sh` writes nothing until then |
| `host-prep.sh` refuses: "daemon.json holds settings this gateway is not built for" | A key of the operator's turns off Docker's firewall rules or gives its networks IPv6, and each line names the key as written and the decision it contradicts (§5). Remove those keys and restart Docker, which may already run with them; `host-prep.sh` writes nothing and restarts nothing until then |
| `host-prep.sh` refuses: "Docker's firewall backend is '…', not the iptables backend" | `--firewall-backend=nftables` on Docker's unit, `DOCKER_FIREWALL_BACKEND=nftables` on a Docker 28, or firewalld running (`iptables+firewalld`); `daemon.json`'s key is refused before this (§5). The message prints the commands: remove the setting or stop firewalld, restart Docker, and run it again |
| `host-prep.sh` refuses: "iptables is '…', not the nf_tables variant", or the same of `ip6tables` | That alternative points at iptables-legacy, or the command is missing, so Docker's rules would sit outside `nft list ruleset`. The message prints the `update-alternatives` lines and the restart. `ip6tables` is not checked while `daemon.json` turns it off, since Docker then never runs it (§5) |
| `host-prep.sh` refuses: "Network gw_… has IPv6" | The network was made with IPv6, by hand or under a `default-network-opts` that enabled it before `host-prep.sh` passed `--ipv6=false` (§5). Recreate it as the message shows |
| Bouncer will not start | Nothing on `127.0.0.1:808`; CrowdSec is down, or its loopback port binding was removed |
| `crowdsec-firewall-bouncer` exits at start, and the journal shows `process terminated with error` and `access forbidden` | The LAPI holds another key under `firewall`: `gw_crowdsec_data` survived a reinstall, or `CROWDSEC_FIREWALL_BOUNCER_KEY` changed since CrowdSec registered it (§5). `sudo ./scripts/bouncer-setup.sh` registers it again. With `log_mode: file` only fatal lines reach the journal; the rest is in `/var/log/crowdsec/crowdsec-firewall-bouncer.log`, which the script now prints when the service will not start |
| `gw-crowdsec` restarts continuously, its log ends in `i/o timeout` for `version.crowdsec.net` or `hub-cdn.crowdsec.net`, and `bouncer-setup.sh` finds nothing on `127.0.0.1:808` | Containers cannot resolve. They inherited the Pi's resolver list and its `timeout:1`, and on a fresh install neither AdGuard, before its wizard, nor the standby, before it is built, answers in time (§5). `host-prep.sh` now writes `dns` and `dns-opts` into `daemon.json`: run it again, then `docker compose up -d --force-recreate`, because a container keeps the resolver settings it was created with. The same loop follows any start without the internet, a reboot during a WAN outage included: every start asks `version.crowdsec.net` which hub branch to use and exits when it cannot (`cmd/crowdsec-cli/core/require/branch.go` at v1.8.2), so CrowdSec comes back with the WAN |
| `gw-crowdsec` restarts continuously, and its log ends in `cscli console enroll: could not enroll instance` | A stack from before the enrolment row in §5 still passes `ENROLL_KEY`, and the console refused it or failed. Remove the `ENROLL_*` variables from the `crowdsec` service and `make up`: the enrolment already made persists |
| CrowdSec sees no SSH activity | Expected: nothing reads `auth.log`, because no source that can reach sshd could be banned (§5) |
| `bouncer-setup.sh` refuses: "127.0.0.1:808 is held by …, not by Docker" | A root process other than Docker holds the LAPI's loopback port, and no key was sent to it. `sudo ss -ltnp 'sport = :808'` names it. Stop it, then `docker compose up -d crowdsec`, which cannot publish the port while it is taken |
| `bouncer-setup.sh` or `make smoke` says `ip_unprivileged_port_start` is at or below 808 | Something lowered it, often for a rootless container tool, and any local account may then pose as the LAPI to the root bouncer while CrowdSec is down (§5). `grep -rs ip_unprivileged_port_start /etc/sysctl.conf /etc/sysctl.d /usr/lib/sysctl.d` finds it; remove it and set 1024 |
| `make smoke` says `table ip crowdsec does not exist` while the bouncer is active and pulling | Its table was removed under it, and it builds one only when it starts, so nothing is enforced until `sudo systemctl restart crowdsec-firewall-bouncer`. Either something flushed the ruleset, or `crowdsec-firewall-bouncer -c … -t`, the configuration test, was run by hand while the service ran: at v0.0.36 `-t` sets up the nftables backend before it tests, and on exit deletes `table ip crowdsec`, the live one (`cmd/root.go:188-209`; run in a namespace, the daemon ran on with no table). `-T` prints the merged configuration and touches nothing |
| After `apt upgrade`, `crowdsec-firewall-bouncer` is inactive, and its configuration names `127.0.0.1:8080` and `<API_KEY>` | dpkg asked whether to keep `/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml`, because the new version ships a changed default, and the maintainer's version was taken. Its `postinst` then finds no key and no local `cscli`, and does not start the bouncer (`set_api_key` in `_bouncer.sh` at v0.0.36; read, not run). `sudo ./scripts/bouncer-setup.sh` installs the rendered one again and restarts it; at the prompt, N, the default, is the answer. Any upgrade stops the bouncer in `prerm` and starts it in `postinst`, so every ban is out of the kernel until its first pull |
| A range decision (`cscli decisions add --range`) stops only the range's first address: HTTP, DNS, SSH and Squid all still answer the rest | Neither bouncer matches an address against a range, and the LAPI sends both of them ranges (`ip,range`, `decisions.go` at v1.8.2). The Traefik plugin in stream mode caches a decision under its value as written and looks a request up by its exact address (`handleStreamCache` and `ServeHTTP`, `bouncer.go:764` and `:387` at plugin v1.8.1): with `10.66.0.16/28` and `10.66.0.40` banned, Traefik v3.7.13 answered 200 to `10.66.0.20` and to `10.66.0.16` itself and 403 to `10.66.0.40`. CrowdSec's AppSec consults no decisions; it uses the LAPI only to check the plugin's key (`appsec/config.go` at v1.8.2). The host bouncer's set holds single addresses (`ipv4_addr`, no intervals), and at v0.0.36 it cuts a value at its `/`, so `198.51.100.0/24` drops `198.51.100.0` alone, on every port (`normalizedDecisions`, `nftables.go:280`; run in a namespace). Run through both: with `203.0.113.0/26` banned, `.5` and `.63` answered, through Traefik and the bouncer, and only `.0` was in the set. Ban the addresses that matter one by one, or refuse the range in `gateway.nft` |
| A WireGuard peer connects from home and most networks, but never from one — a mobile carrier, a hotel, a café | Its public address there is on the community blocklist, which this instance pulls whenever `DISABLE_ONLINE_API` is false, enrolled or not, and the host bouncer drops on `input` at −20, `${WG_PORT}` included, before `gateway.nft` accepts it. `whitelists.yaml.tmpl` cannot spare it (§5). From another network, `docker compose exec crowdsec cscli decisions list -a --ip <address>` names it, then `cscli allowlists create roaming -d 'WireGuard peer egress'` and `cscli allowlists add roaming <address>`: the decision expires, the bouncer clears it within its update interval, and later pulls skip the address (run against a stand-in Central API) |
| One internet address times out from the Pi, a container or a DMZ host while everything else works; through Squid a page hangs that loads from a LAN device directly; Unbound answers SERVFAIL for a zone whose every nameserver is listed | The address is under a decision, often from the community blocklist (origin CAPI), and the host bouncer drops by source address, replies to this site's own connections included (docs/03-security.md). `sudo nft list table ip crowdsec \| grep <address>`, or `docker compose exec crowdsec cscli decisions list -a --ip <address>`. An accept in `gateway.nft` cannot override the bouncer's drop; a CrowdSec allowlist can |
| `bouncer-setup.sh` refuses, or `make smoke` fails, on `crowdsec-firewall-bouncer.yaml.local` | The bouncer deep-merges that file over the one `bouncer-setup.sh` writes (`cfg.MergedConfig` in cs-firewall-bouncer v0.0.36, go-cs-lib v0.0.25 `csyaml`), and upstream's documentation recommends it for local changes. Every check here reads the template, so an `api_url` there on a port above 1023 undoes §5's privileged LAPI port unseen (run: the bouncer pulled from 8080, bound by `nobody`, and enforced its decision). Fold what it sets into `config/templates/bouncer/`, then remove it; `crowdsec-firewall-bouncer -c /etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml -T` prints the merged result |
| A scan during a `gw-crowdsec` restart, or across midnight's rotation, produced no ban | CrowdSec reads the access log from its end at each start and never reads what Traefik wrote between logrotate's rename and its `USR1` (§5, the two rows on the access log). Replay the window from `access.log` or `access.log.1` with `crowdsec -dsn file://… -type traefik -no-api` inside `gw-crowdsec` |
| HTTP abuse earns no decision; `make smoke` says CrowdSec parsed few of the Traefik lines it read, or that the last one yields no `source_ip` | The acquisition's `type` label, the hub's `traefik-logs` (which floats, §5) or Traefik's field names stopped matching, and everything else about CrowdSec looks healthy. `docker compose exec crowdsec cscli metrics show acquisition` counts the unparsed lines; `cscli explain --file <a copy of one line> --type traefik -v` shows which stage drops it, or which field is missing. Run against v1.8.1: a label of `treafik` left 4 of 4 lines unparsed, and a renamed `ClientHost` left them parsed with no `source_ip`, both with the container healthy |
| The host bouncer stops pulling after an update, and `make smoke` says it last pulled minutes ago | The LAPI moved from `127.0.0.1:8080` to `127.0.0.1:808` (§5), and the installed `/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml` still names the old port: `make up` recreated CrowdSec, but only `make reload` or `sudo ./scripts/bouncer-setup.sh` rewrites the bouncer's file. Until then nothing holds 8080, and any local account could |
| A DMZ host's route answers 502 or 504, and the host loses DNS and the internet at the same moment | It earned a CrowdSec decision, four hours long by the image's default profile (§5): the DMZ is deliberately not whitelisted (§5), and the host bouncer drops everything it sends through the Pi, replies to Traefik included. `docker compose exec crowdsec cscli decisions list -a --ip <address>` names it; without `-a`, decisions from the community blocklist are hidden. Find out what it sent before `cscli decisions delete --ip` |
| Access log grows without bound | `schedule.sh` was never run, so nothing signals Traefik to rotate |
| The journal shows `gateway-logrotate: docker did not answer within 20 s`, or `USR1 to gw-traefik failed or timed out` | dockerd is wedged. The rotation went ahead and the postrotate gave up rather than hold every later log on the host, so Traefik is still writing to `access.log.1` and CrowdSec, reading `access.log`, sees nothing. Once `docker ps` answers again: `docker kill --signal=USR1 gw-traefik` |
| The drill fails with "No backup found" | `schedule.sh` was never run, so the nightly backup timer is not installed |
| The drill verifies a stale backup | The nightly timer has been failing. No unit names `BACKUP_DEST` — both scripts resolve it from `.env` at run time — so the drill simply picks the newest directory it can find. Check `systemctl list-units --failed 'gateway-*'` |
| A container starts with an empty subnet or ACL | Only possible by bypassing both `make up` and the `:?` guards — check the variable is in `config-render`'s environment |
| Archive fills the disk | `LOG_RETENTION_DAYS` lowered without re-running `schedule.sh`, which `make reload` runs: it bakes the value into `gateway-log-prune.service`, so the prune keeps the old, longer age. Or `schedule.sh` has never run, and nothing prunes at all |
| Squid's cache hit rate is near zero | Expected: the traffic is HTTPS and tunnels through. `make cache-report` separates tunnelled bytes from cacheable ones |
| Nothing appears in `make cache-report` | Squid is opt-in and no client was configured; VMs need `Acquire::http::Proxy` or `http_proxy` |
| `make inventory-baseline` says no baseline was written: not every source answered | A source was skipped or failed, and the run names it: usually `ADGUARD_USER` and `ADGUARD_PASSWORD` missing from `.env`, or wg-easy down. Fix it and run again. `FORCE=1` records what was seen, and every later run then reports what the missing source sees as NEW |
| `make inventory` says it could not read the membership of a grant | A member of that grant, as rendered, is not an address range — a host name, an nft variable, a CrowdSec `expression`, a Squid `http_access allow` by something other than a `src` acl — or the file's shape changed: in `gateway.nft` or `standby.nft`, whichever the line names, a rule naming a source that is neither an accept of it, a drop or reject of it or of every source outside it, nor a masquerade — a negated accept, a jump, a verdict map, a comparison by order — or an accept naming a set with no elements. The script will not print grants it would understate; fix the template, or teach the parse the new shape |
| apt reports `Hash Sum mismatch` | An index was served stale — check the `refresh_pattern` lines for `InRelease`/`Packages` are still first in the file |
| DMZ hosts can reach the LAN despite the firewall | The router has an address in `${DMZ_SUBNET}` and is routing around the Pi — docs/05-router.md §4 |
| LAN clients cannot reach DMZ hosts, but the Pi can, or DMZ hosts cannot reach the internet | For the first alone, a missing static route `${DMZ_SUBNET}` via `${PI_LAN_IP}` on the router. For both, iptables' `FORWARD` policy is DROP: dockerd sets it when it turns forwarding on itself, as on a fresh install before `host-prep.sh`'s sysctl, and until a reboot it drops the DMZ's traffic to the internet and the LAN's to the DMZ, which `gateway.nft` accepts. `make smoke` run as root fails it, and `sudo ./scripts/dmz-setup.sh`, or `make reload`, sets ACCEPT once its ruleset is kept (§5, the `daemon.json` row) |
| Internal names resolve publicly on some devices only | A second DNS server is advertised by DHCP alongside the one resolver: `${DNS_VIP}`, or `${PI_LAN_IP}` with failover off |
| Nothing resolves and nothing answers away from home | Expected without the tunnel: `${DOMAIN}` publishes no records (§5). Connect WireGuard; its peers resolve through AdGuard |
| CrowdSec bans the router's address | Something between the WAN and the Pi is rewriting source addresses; destination NAT alone preserves them |
| DMZ hosts have no DNS and cannot reach Traefik | The `forward` grants against `@docker_nets` were removed or reordered after the drop — invariant 11 |
| A LAN host reaches the \*arr UIs directly | The media VM's `table inet media` is not loaded or has drifted (`make firewall-check` there says which); filtering those ports in `input` does nothing |
| A WireGuard peer reaches a LAN host, a VM, the router or the Pi's sshd directly, or a media or apps UI without Authentik | An accept for `wg0` sits above the private drop, `iifname "wg0" accept` is back in `input`, or the closing `iifname "wg0" drop` is gone; `make validate` names the flow and the rule (§5, the peer row) |
| A WireGuard peer gets 403 from `traefik.`, `dns.` or `vpn.${DOMAIN}`, and cannot reach SSH anywhere | By design: the recovery tools are on `chain-recovery`, the LAN alone, and no peer reaches sshd (§5). From away, administration is `chain-admin` from `WG_ADMIN_SUBNET`, whose Proxmox route opens a console on the host and every VM |
| SSH to the Pi from a VM times out, as does wg-easy's API on 51821 | By design: `input` drops `${VM_MEDIA_HOST}`, `${VM_APPS_HOST}` and `${VM_PERSONAL_HOST}` at both ports (§5). Administer the Pi from the LAN or `${ADMIN_SUBNET}`; if a device that is no VM is refused, it holds a VM's address |
| A LAN device gets 418 from `traefik.`, `dns.` or `vpn.${DOMAIN}` | `recovery-refused` takes it for a VM: the device holds `${VM_MEDIA_HOST}`, `${VM_APPS_HOST}` or `${VM_PERSONAL_HOST}`, which the router's DHCP pool must exclude (docs/05-router.md), or a VM moved and its old address went to the device |
| A VM's `make smoke` (selfhost-media's, selfhost-apps' or selfhost-personal's) says `traefik.`, `dns.` or `vpn.${DOMAIN}` answered that VM anything but 418 | `recovery-refused` is not what Traefik serves for it: the Pi has not run `make reload` since the change was pulled, that VM's `VM_MEDIA_HOST`, `VM_APPS_HOST` or `VM_PERSONAL_HOST` here is not its address, or the router was removed, narrowed or outranked, which `make validate` names |
| An administrator's peer gets 403 from `pve.` or another `chain-admin` route | Its address is outside `WG_ADMIN_SUBNET`: never set there, or moved by `make reload RENUMBER=1`, which re-addresses every peer from the bottom; or `WG_ADMIN_SUBNET` is empty, or `make reload` has not run since it was set. `make smoke` names every enabled peer inside the range. Set the address on the device's page in wg-easy, import its configuration again, and `make reload` |
| `make smoke` fails a peer given Server Allowed IPs inside `WG_SUBNET`, or notes one outside it | Inside, they let it send as another peer, an administrator's included: clear them on its page in wg-easy. Outside, site-to-site, they carry nothing, since the firewall takes nothing from `wg0` but `WG_SUBNET`'s own addresses; site-to-site is not supported |
| An admin UI is reachable without Authentik | Someone removed Squid's `internal_dst` deny, or a container sits on a network outside `${DOCKER_SUBNET}` and is reached by address |
| `make drill` exits with no message at all | Run without sudo against a root-owned backup tree, before the readability check existed |
| A restore finishes but Authentik is broken | Postgres never became ready and the dump was piped at it anyway — fixed, but check `docker compose logs authentik-postgres` |
| `make setup` aborts at the validate step | `nft -c` needs root; validate now notes rather than fails, so an older copy of the script is in play |
| `setup.sh` stops at the env step: "These volumes survive from an earlier install" | Expected when reinstalling over kept Docker state: `gw_wg_easy`, `gw_authentik_db`, `gw_crowdsec_data` or `gw_uptime_kuma` still holds the old install's secrets (§5). Put back the `.env` that made them, or remove them; docs/01-install.md, Reinstalling, has both |
| `setup.sh` stops at the env step: "Docker is not answering" | It must ask Docker for an earlier install's volumes before it generates secrets, and refuses when it cannot (§5). Start Docker (`systemctl status docker`), or take the `docker` group the step offers and log in again, then run the step again |
| `make validate` says `.env` is mode 644, or the preflight says it narrowed it | `.env` was restored with a redirect or copied in, so it was made at the umask and every local account could read it. `chmod 600 .env`, which the preflight does itself when this user owns the file. Decrypt a backup's copy with `(umask 077; age -d -i <key> -o .env env.age)` |
| `make validate` says `.env` has lines Compose and the scripts read differently | Rewrite each named line as bare `KEY=value`. A quoted `WG_ADMIN_PASSWORD` seeds wg-easy with one password while `wg-easy-config.sh` sends another, including the quotes (§5) |
| `docker`, or a `make` target, says `permission denied while trying to connect to the Docker daemon socket` | This user is not in the socket's group, or joined it in a session that began before. `./scripts/setup.sh --from preflight` offers the group, or names the second case: log in again, or run `newgrp docker`. Do not reach for sudo — an install run under it leaves a root-owned `.env` |
| The drill fails on a fresh install, at a volume archive | `restore.sh` before 2026-10-08 refused an archive of fewer than two entries, and an empty volume archives as `./` alone, as `gw_authentik_templates` does on a default install: every drill failed and every restore was refused, so an older copy of the script is in play. It now notes an empty volume, and fails only an archive tar cannot list or finds nothing in, which is damaged: take a new backup |
| AdGuard's memory climbs after a rebuild | The default blocklists total ~65 MB of rules; HaGeZi TIF is about 47 MB of that. Comment it out in `config/static/adguard/filters.tsv` |
| `make adguard-filters` reports a list `FAILED` with HTTP 400 | AdGuard v0.107.80 downloads a list while adding it, and refuses one it could not fetch or that holds no rules, with the reason in the 400 (`internal/filtering/http.go` L65-L184). A refused list is not loaded. Check that the URL is still live and the Pi reaches it, then run it again; it is safe to re-run. An older copy of the script read any answer without "error", "cannot" or "failed" in it as success, so it reported such a list as added |
| `make adguard-filters` reports `FAILED   to disable` the AdGuard DNS filter, or says AdGuard may still load it twice | AdGuard held the list twice, as `filter_1` and at the list's source address, and the switch did not take: `set_url` was refused, or AdGuard still showed the copy enabled afterwards. Or its blocklists could not be read after the adds, so whether it holds two is unknown (§7.22). No URL is at fault and nothing is missing. Disable any enabled copy at `AdGuardSDNSFilter/Filters/filter.txt` in Filters, DNS blocklists, or run the script again; it is safe to re-run |
| An image is missing from `make check-tags` | Its tag uses a variable the script could not resolve; it now reports `?` and counts it rather than skipping silently |
| `gw-squid` is running but nothing answers on `${PI_LAN_IP}:3128` | Squid is failing inside the container. Pebble restarts it with a backoff and never exits, so `restart:` never fires and `RestartCount` stays 0. `docker logs gw-squid` shows `[pebble] Service "squid" stopped unexpectedly`, and `docker exec gw-squid pebble logs squid` shows Squid's own FATAL line. A log directive pointed at `/dev/stdout` was the 24.04 image's version of this — see §5 |
| Squid logs `FATAL: Failed to make swap directory ... (13) Permission denied` after the image change | `gw_squid_cache` was first written by the 24.04 image, whose Squid ran as `proxy` (13); the rock runs as 584792, and Docker copies an image's ownership only into an empty volume. The cache is not backed up: `docker compose rm -sf squid && docker volume rm gw_squid_cache && sudo ./scripts/host-prep.sh` |
| Archived access-log records carry `gw_time_from: read`, and Vector warns that a Traefik access log line has no readable time | The access log no longer carries an RFC 3339 `time`: `format: json` was changed in `traefik.yaml.tmpl`, or a Traefik bump changed its formatter. Those records are filed by the day Vector read them, so a backlog read after a restart across midnight lands in the wrong day again |
| Archived `gw-squid` access-log or `cache.log` lines carry `gw_time_from: docker`, and the lines Squid repeats when it restarts land under the day it restarted | `container_stream` no longer recognises Squid's stamps: `gateway.conf` gained a `logformat`, or an `access_log` with another format, so access-log lines no longer open with `%ts.%03tu`, or an image update changed Pebble's `<time> [squid] ` prefix or Squid's `cache.log` stamp. Nothing warns, because Pebble's own lines and Squid's unstamped ones carry the mark in normal running: `sudo zcat /var/lib/docker/volumes/gw_logs_archive/_data/<day>/gw-squid.ndjson.gz \| jq -r 'select(.gw_time_from) \| .message'` should show only those, and `cache.log` lines stamped in the hour repeated when daylight saving ends (§7.27) |
| Squid's lines are missing from Dozzle and the log archive while the proxy works | `PEBBLE_VERBOSE` was removed from `stacks/access.yaml`. Pebble keeps service output in its own buffer unless told otherwise; `docker exec gw-squid pebble logs squid` still shows it |
| `make smoke` says the private zone resolves publicly | An address record for `${DOMAIN}` or `*.${DOMAIN}` is still at the DNS provider, from before the zones split. Delete it; only `${WG_HOST}` is public |
| Authentik asks a user who already signs in to enrol a passkey or TOTP | Expected, once: the blueprint makes every account enrol a second factor at its next login (§5) |
| The authentik step or `make smoke` says `require-mfa.yaml` sets the MFA stage to `skip` | The file itself was changed, so a login with no second factor would get through. `not_configured_action` is judged as well as compared: such a file used to apply and then compare clean, and now fails the converge and `make smoke` (observed at 2026.8.3), while `make validate` fails it first. Put `configure` back |
| WireGuard peers connect at home and never from outside | The same proxied or stale record: `${WG_HOST}` must resolve publicly to the WAN address, and UDP cannot traverse Cloudflare's proxy at all |
| `make smoke`: `${WG_HOST}` resolves to a Cloudflare address, but the DDNS updater last set the WAN address | The record was proxied by hand. favonia 1.18.0 keeps the proxy status it finds and only logs `is proxied, which is different from the fallback proxy setting`; set it DNS-only in the dashboard (§5) |
| `gw-cloudflare-ddns` logs `Failed to check if a zone named … exists: Invalid access token (9109)` | `CF_DDNS_API_TOKEN` is wrong, expired or revoked: that is Cloudflare's answer to a well-formed token it does not know, as favonia records it, reproduced here against a stand-in. A token without `Zone:Zone:Read` on `${WG_HOST}`'s zone fails the same lookup, with an answer not observed here |
| `gw-cloudflare-ddns` logs `No valid IPv4 addresses were detected` after it was turned on | The firewall step has not loaded `gateway.nft`'s `gw-ddns` rules yet, and the ruleset loaded before them names five bridges, so this one reaches nothing; `make reload` applies them, asks for `keep`, and restarts the updater, whose next cycle runs at once. Once the rules are loaded the line means it reached neither Cloudflare nor DNS through `${LAN_IF}`. Each failed address lookup is logged above it, as `Cloudflare trace IPv4 detection via … failed` |
| A unit sits in `activating` for hours and nothing alerts | It has no `TimeoutStartSec=`, so it can never reach `failed`. Every scheduled oneshot here sets one; a hand-written unit that does not is invisible to the alerting |
| Alerts stopped arriving and nothing looks wrong | `systemctl list-units --failed 'gateway-*'` — `alert.sh` exits non-zero when it cannot reach `ALERT_URL`, so the handler instance itself shows as failed. Nothing watches the watcher; putting `OnFailure=` on it would recurse |
| An `OnFailure=` was added and nothing alerts | It is in `[Service]`. systemd warns once and carries on — `systemd-analyze verify` exits 0 on it — so it reads as installed. `make validate` now asserts the placement |
| An alert names no unit | The `OnFailure=` lines were consolidated onto one shared handler, so systemd dropped the `MONITOR_*` variables. It must stay a template |
| The heartbeat check pages that the gateway is down while it is answering at home | The WAN is down, which is the check being right: nothing outside can reach the Pi. Or the check's event log shows the `/fail` reasons, named for what failed. Or its grace is shorter than ten minutes, so a held failed run reads as a missed ping. Or its filtering rules read the body, and the empty success ping is ignored or counted as a failure (healthchecks v4.4 `hc/api/views.py` L219-L230) |
| `gateway-heartbeat.service` fails, and `ALERT_URL` reports it | The check could not be told: `journalctl -u gateway-heartbeat.service` shows curl's error. A 404 is a check deleted, or a `HEARTBEAT_URL` mistyped; a connection error is the WAN or healthchecks |
| `make smoke` says a check "did not run" | It means what it says — the tool was missing or root was needed. A skipped check is not a passed one, and the summary refuses to report success while any remain |
| `make smoke` fails on containers that restarted, and they have run cleanly since | Expected once per restart. Docker zeroes `RestartCount` only at a start or restart by hand, a recreate or its own restore at boot, and a `docker compose up` that changes nothing leaves the container alone (moby docker-v29.8.1 `daemon/start.go:182-183`), so the daily run records when it listed the containers in `/var/lib/gateway-smoke/containers-listed` and reports a count only for a container that started after that, or within the hour. A crash loop starts again and fails every run; one that healed is a note from the next daily run on, and `docker restart <name>` zeroes it. An older copy failed on any count above 0, so one restart that healed itself, Traefik's after a power cut (§5), failed every daily run and paged from the second |
| `make smoke` still reports a dropped track script after `make failover` fixed it and reloaded keepalived | It reads keepalived's log from the VRRP process's last bare `Reloading` line, the point from which it read its configuration again. If the reload was refused, the parent logged `Cannot change … at a reload - please restart keepalived`, signalled no child, and the old configuration, the dropped script with it, is still what runs: `sudo systemctl restart keepalived`. `failover-setup.sh` fails on that line when it is in the journal since its own reload (`REFUSED`), and `smoke.sh` when it follows the last bare `Reloading` (`KA_REFUSED`). An older copy of each passed it, and an older copy of `smoke.sh` read the whole run, which a reload keeps, and failed until the next restart |
| `make smoke` skips the public record and the private zone because 1.1.1.1 did not answer | This Pi gets no reply from 1.1.1.1 on port 53: the WAN is down, or a router rule on outbound DNS does not exempt `${PI_LAN_IP}` (§7.12). Neither record was asked, so nothing is known about either. An older copy read dig's own `;; no servers could be reached`, which 9.18.39 and 9.20.18 both print on stdout, as `${WG_HOST}`'s address: it could report the record as stale, and passed the private zone without asking. Do not change the record on that evidence. A private name whose reply is neither NOERROR nor NXDOMAIN, such as SERVFAIL or REFUSED, is skipped the same way, its status named: it says nothing about whether the name has a record. For `${WG_HOST}` a REFUSED is a skip too, but a SERVFAIL fails, since the record must resolve. An older copy asked with `dig +short`, which printed nothing and exited 0 for SERVFAIL and REFUSED alike, and passed the private zone on a refusing resolver |
| DNS goes intermittent for the whole LAN under load | AdGuard's `ratelimit` defaults to 20 queries/sec and buckets by masked prefix, `ratelimit_subnet_len_ipv4: 24` — so every device in a `/24` LAN shares one budget. The post-install step sets it to 32 for a per-device limit, the sync mirrors it to the standby, and `make smoke` fails anything else, so seeing this means the setting was changed back. It applies to UDP only, and `ratelimit_whitelist` is not wired through in v0.107.80 |
| `make validate` says admin-only contains `VM_MEDIA_HOST`, or another VM | `${ADMIN_SUBNET}` overlaps a declared server. The media VM source-NATs its download containers to its own address, so a range containing it puts the containers §5 calls most likely to be exploited inside the admin allowlist; every VM runs what answers the internet, and none administers anything |
| `make validate` says a check "did not run to completion" | Its Python raised, or python3 is missing, and the lines under it are what it printed, usually a traceback. It is neither a pass nor a finding about the configuration: a check to repair, or a file it could not read. Before, such a crash printed nothing and counted as a pass |
| A device that was never given a reservation can reach `pve.${DOMAIN}` | The router's DHCP pool was not narrowed to exclude `${ADMIN_SUBNET}`, so a lease inside the range is an administrative grant — docs/05-router.md §1 |
| Proxmox, Dozzle or an \*arr UI returns 403 from a machine that used to reach it | Its address is outside `${ADMIN_SUBNET}`. Reserve it into that range on the router, or widen the range — but not to `${LAN_SUBNET}`, which `validate.sh` rejects as vacuous |
| The largest downloads are never cached | `SQUID_MAX_OBJECT_MB` is below the object size, or so close to `SQUID_CACHE_MB` that one object evicts the cache |
| A device stops appearing in AdGuard's query log | It has a hardcoded resolver or a DoH endpoint. The advertised resolver is compliance, not enforcement, and the Pi cannot enforce it for a LAN client — LAN egress never crosses the Pi |
| Every wireless device shows one address in AdGuard's Top clients | A downstream Wi-Fi router is still NATting, or still running a DNS relay in bridge mode. Confirm with `tcpdump -ni ${LAN_IF} icmp` on the Pi while a wireless client pings it |
| Random devices lose internal name resolution after a reboot | Two DHCP servers on `${LAN_SUBNET}` answering first-response — a downstream router bridged with its DHCP server left on |
| Wireless clients can reach DMZ hosts | The access point's uplink port is a tagged member of VLAN `${DMZ_VLAN_ID}`. A consumer AP is a transparent bridge; the passphrase is then the only barrier. Under an Omada controller, TP-Link describes a network of purpose *VLAN* as tagged on every LAN port of the gateway, so an access point on the router itself is a member whatever its own settings say (docs/05-router.md §4) |
| `bridge -c vlan show` on the Proxmox host lists 2-4094 under a guest's `tap` or `fwpr` port | That guest has no VLAN tag, and is a member of VLAN `${DMZ_VLAN_ID}` and every other VLAN the bridge carries. Give it VLAN Tag 1 (docs/08-proxmox.md §5); if Hardware shows the change pending, shut the guest down and start it from Proxmox |
| A LAN client's connection to a DMZ host opens, then stalls | The router forwards the client's half of each flow to the Pi, and the replies return through the Pi straight to the client, so the router's stateful firewall sees half a flow. Route `${DMZ_SUBNET}` via `${PI_LAN_IP}` on that client, which takes the router out of the path (docs/05-router.md §4, step 8) |
| A segmented device gets 403 on `media.${DOMAIN}` | `lan-only` is exactly `${LAN_SUBNET}` and `${WG_SUBNET}`. Do not widen it — every `chain-internal`, `chain-household`, `chain-personal`, `chain-identity` and `chain-authenticated` route is on it, and widening hands a device all of them at once. Give the `jellyfin` router its own chain |
| A segmented device loses DNS and Jellyfin at the same moment | It earned a CrowdSec decision: its subnet is outside `whitelists.yaml.tmpl` and `clientTrustedIPs`, and the host bouncer drops in the kernel |
| A TV or IoT device declares the network broken and disables its apps | A blocklist covers its vendor connectivity-check hostname. Indistinguishable from a dead network from the device's side |
| Casting, AirPlay or Wake-on-LAN stops after a segmentation change | Expected and permanent: nothing here reflects mDNS or SSDP, and a unicast permit does not restore discovery |
| An appliance on the IoT network stops resolving, and its app with it, while the standby holds `${DNS_VIP}` | The standby's `.env` lacks the Pi's `IOT_SUBNET`, so its `dns_clients` set is `${LAN_SUBNET}` alone (§5): set it there and run its `make firewall`. It resolves again when the Pi takes the address back |
| AdGuard shows one address, the IoT access point's, for every appliance | The access point is still relaying DNS, or still routing: docs/09-iot.md §5 |
| A laptop on the IoT SSID reaches a LAN device | The router's second rule is missing, disabled or below a permit; the access point's port is still in VLAN 1; or the laptop is also on the LAN by cable (docs/09-iot.md §10.1) |
| From the IoT SSID, `nc -vz ${PI_LAN_IP} 3128` connects, or `client-check.sh` lists a port of the Pi's | `IOT_SUBNET` is empty in the Pi's `.env`, or `make dmz` has not run since it was set: `nft list chain inet gateway iot_forward` shows its two rules once it has (docs/09-iot.md §7) |
| `make smoke` fails "security.txt expires in N days", or "expired on" | `SECURITY_EXPIRES` is near or past: set the next date, under a year ahead, and `make reload`. Nothing restarts; `config-render` renders and the server reads the new file at once |
| `make smoke` fails "security.txt does not carry the SECURITY_CONTACT and SECURITY_EXPIRES in .env" | `.env` changed since `config-render` last ran: `make reload` |
| A peer abroad cannot connect, while one at home can | `GEO_ALLOW` does not name the country its network leaves from, which a travel eSIM or foreign Wi-Fi decides (§5). Add it and run `make geo` before travelling; from abroad there is no way in, by design. `nft list chain inet gateway geo_input` shows the drop's counter rising |
| A peer in Australia cannot start a tunnel; one already up stays up | DB-IP places its address elsewhere, or the list has not loaded and the set holds something else: `make smoke` compares the set with the list. Name the country it is placed in as well until a later list corrects it |
| `make smoke` fails "geo_allow admits every country" | The ruleset loaded since the list was put back and nothing restored it: `gateway-geo-restore.service` is missing (`make schedule`) or failed (`journalctl -u gateway-geo-restore`), or no list was ever built. `make geo` loads one now |
| `gateway-geo.service` fails with "under half the … of the last" | The month's list holds less than half the addresses of the last for the same countries, likelier a broken download than a shrunken country; the last stays loaded. `make geo FORCE=1` loads the new one once it is believed |
| The Roborock app cannot pair the vacuum | Band steering, a hidden SSID, WPA3 alone, unusual characters in the name or passphrase, or no 2.4 GHz radio under that name (docs/09-iot.md §8) |
| The drill fails with `MANIFEST has no crowdsec_db line` | The backup predates the SQLite snapshot, so its `gw_crowdsec_data` archive holds a hot copy that cannot be verified. Take a new backup; the old generations age out on their own |
| The drill fails with `database disk image is malformed` | The snapshot itself is torn, which should not happen through the backup API — check whether something reverted `backup.sh` to tarring `crowdsec.db`, and whether the volume's real file is already damaged: `sqlite3` is absent from the image, so read it with `python3` from the host |
| CrowdSec starts with no bans and every bouncer unregistered after a restore | The `crowdsec.db` snapshot was not put back. `restore.sh` does it after extracting `gw_crowdsec_data`, because the archive deliberately does not carry it — a hand-run `tar x` of the volume alone is not a restore |
| `backup.sh` exits immediately with "python3 with the sqlite3 module is required" | Checked up front on purpose: it takes the CrowdSec snapshot, and finding it missing after ten minutes of tarring means the ERR trap deletes the run for a reason that was knowable at the start |
| `make validate` fails on `BACKUP_OFFBOX_REMOTE` with no recipient | The half-configured state. `schedule.sh` installs no push timer without both, so nothing is leaving the device while the configuration suggests otherwise |
| `gateway-backup-push.service` fails but the backup is fine | Read it that way: two units, two facts. The local backup exists and the copy off the device did not happen. `alert.sh` holds one failure and reports the second, because a home upstream drops occasionally |
| `gateway-backup-push.service` fails: "This credential deleted the probe it had just written" | The copy went off the device, and the key that sent it can delete it, so root on a compromised Pi could too. Give rclone a key that can write and list but not delete (docs/01-install.md, Copying it off the device) |
| `make validate` or the push refuses `BACKUP_OFFBOX_REMOTE` as an inline connection string | Its credential was in the value, and so in rclone's argv, the journal and syslog. Configure the remote with `sudo rclone config` and name it |
| `restore.sh` refuses: "gw_authentik_db_prerestore already exists" | An earlier restore's copy of the database it replaced. Nothing has been stopped. Once Authentik works on the restored database, `docker volume rm gw_authentik_db_prerestore` |
| A restore stops at "the dump could not be replayed" with nothing stopped | Its replay into a throwaway Postgres failed before the stack was touched, so the backup would not restore and the gateway still runs. Drill an older generation with `sudo ./scripts/restore.sh --drill --from <dir>` and restore that |
| A drill or a restore fails: "the MANIFEST names …, a volume backup.sh does not write" | No backup this gateway wrote lists it: `backup.sh`'s volumes, and `gw_authentik_db` before 2026-08-30, are the only names taken. The MANIFEST was edited or forged, and the backup is not one to restore |
| A restore stopped part way and the gateway is down | Its exit message says where the old database is. Run the same restore again: it keeps `gw_authentik_db_prerestore` and starts the database from empty. To go back to the old one instead, docs/01-install.md, Backup and restore |
| `gateway-backup.service` fails: "A restore has not finished" | `/var/lib/gateway-restore/unfinished` is still there, so the live database may be the empty one a failed replay left. Finish the restore; remove the file only once the gateway is known good |
| `backup.sh` or a restore says a backup or a restore is already running | They share `/run/gateway/backup.lock`, so the other is still going: `pgrep -af 'backup.sh\|restore.sh'`. A drill that waits for another drill is expected |
| Backups stop arriving off-box but nothing fails | `BACKUP_OFFBOX_REMOTE` or `BACKUP_AGE_RECIPIENT` was cleared from `.env` and `schedule.sh` re-run, which removes the timer by design. `make validate` notes the unset state; a removed timer alerts about nothing, since it is not running to fail |
| Proxmox's outbound traffic never appears in CrowdSec, and the Pi cannot ban or filter it | It egresses via the router; only *inbound* crosses the Pi, as a Traefik route or through `wg0`. The `forward` chain accepts no LAN→LAN traffic, so re-pointing Proxmox's default route at the Pi drops its traffic rather than routing it. The construct for Pi-enforced egress is the DMZ — docs/04-services.md |
| `host-prep.sh` refuses with "Network gw_edge is on bridge '<Docker-generated>'" | The network predates the pinned bridge names. Docker cannot rename a bridge, so it has to be recreated: `docker compose down && docker network rm gw_edge && sudo ./scripts/host-prep.sh`. The script refuses rather than leaving a ruleset that loads and drops every container packet |
| Every container loses connectivity after a firewall reload, but the ruleset loaded cleanly | A bridge name in `gateway.nft` no longer matches the real interface. `nft -c` cannot see this — the rule is valid, it just matches nothing. `make validate` compares the two lists; `ip -br link show type bridge` says what actually exists |
| A second Compose project on the Pi has no network access | Expected since the `forward` chain stopped accepting `br-*`. Its bridge is not one of the eight, and that is the point — §5. Give it a pinned bridge name and add it to both lists, or run it somewhere else |
| `DELETE` returned 403 over HTTP/3 but worked over HTTP/2, up to plugin v1.7.1; the access log showed the 403 on its router with no service (`OriginStatus` 0), like a ban | Fixed upstream by #386, which plugin v1.8.0 shipped and this repository pins at v1.8.1 since 2026-10-22. quic-go reports `ContentLength -1` for every HTTP/3 request without the header, and v1.7.1 listed DELETE among the methods that must carry a readable body, so a bodyless DELETE looked unreadable; v1.8.1's list is POST, PUT and PATCH, and a DELETE goes to AppSec with its headers alone (run over HTTP/2 without a `Content-Length`, which Go reports the same way: 403 at v1.7.1, the backend's answer at v1.8.1, §7j). It was never reachable as configured: the plugin skips a `clientTrustedIPs` caller before AppSec (`bouncer.go:375-378` at plugin v1.8.1, `:355-358` at v1.7.1), and those ranges are `lan-only`'s, which every chain carrying `crowdsec` also has (run on Traefik v3.7.13 with the rendered templates: 200 and 200 from the LAN, 403 and 403 from outside). The same shape remains for a POST, PUT or PATCH whose body is empty, which over HTTP/3 has no `Content-Length` either, and is refused with a bare 403 (upstream #405, open at v1.8.1); it too reaches only a caller `lan-only` refuses. At `logLevel: INFO`, which `crowdsec.yaml.tmpl` sets, the plugin logs nothing for such a refusal, nor for a ban or a WAF match: it logs the reason only at Debug (`bouncer.go:512` at plugin v1.8.1), and all three answer the same bodyless 403; from plugin v1.8.0 only an unexpected AppSec status, a refused key's 401 among them, is logged at INFO. To see which, set `logLevel: DEBUG`, `make render`, repeat the request and read `docker logs gw-traefik` for `isWaf:true appsecQuery:unreadableBody dropped`; Debug writes several lines per request, so set it back and render again. Not a reason to set `crowdsecAppsecUnreadableBodyBlock: "false"` — §7a item 8 |
| Dozzle logs `Failed to update profile` at ERROR on every settings change | Its profile store is `/data`, on a read-only root. A tmpfs at `/data` is mounted now; an older copy of `stacks/observability.yaml` is in play |
| Dozzle shows an image-update error on every container | `DOZZLE_IMAGE_CHECK_MODE` is not `off`. The check needs an image path in `dozzle.cfg`, Dozzle's own proxy's policy, which is the wrong repair — §5. That proxy logs at `warning`, so it records no refusal; Dozzle's own log names the call. From v11.1 one refusal each time Settings or the setup wizard opens is expected and is not this: Dozzle inspecting its own image for the auto-update panel, which it discards silently |
| `make smoke` says Dozzle's agent at an address did not accept this pair, or did not answer | The VM's `.env` holds another pair than this one's, or one side has not run `make reload` since the pair changed, so its files or its container are on the old one; or the agent is not running: its profile is off there, or its VM is down. `make validate` with the VM's checkout beside compares the pairs and profiles; the VM's own `make smoke` says whether its agent serves its `.env`'s pair |
| Dozzle shows a VM's host as gone, and its log warns of the agent every few seconds | `DOZZLE_REMOTE_AGENTS` names an agent that does not run, or that refuses this pair. `make validate` fails an agent named while its profile is off, with the VM's checkout beside |
| `docker compose up` stops on gw-dozzle with "bind source path does not exist: /etc/selfhost-gateway/dozzle-pair" | `host-prep.sh` has not run since this checkout began binding the pair: `make reload`, whose host step makes the directory |
| Dozzle's setup wizard accepts a change, or `make smoke` reports its window open | The running container has no `/data/dozzle.yml`: it was started from another definition, or recreated without the mount, so its tmpfs `/data` was empty at start (§5). `docker compose up -d --force-recreate dozzle`; `make validate` says what the definition lacks. With the file there, `/api/setup` reports `windowOpen: false` and every setup route answers 403 |
| `gw-homepage` logs `warn: Failed to update prerender cache for /en Error: ENOENT: no such file or directory, mkdir '/app/.next/server/route-cache'`, or before v2.5.0 `... EROFS: read-only file system, open '/app/.next/server/pages/en.html'` | An image at v2.5.0 or older is running: it rebuilt the page once per start and once per configuration change a browser noticed, and could not write the rebuild back on the read-only root. From v2.6.0 the page is rendered per request and nothing is written (§5), so `make check-tags` and `make up` |
| The admin dashboard shows Homepage's own title and default theme | From v2.6.0 a start reads the configuration before its first page (§5), so the defaults mean the rendered configuration did not reach it: `make render`, then `make reload`. At v2.5.0 or older, the page was not rebuilt after the start, which the health check does once per start, at its first pass: the container is not healthy yet, or `/api/revalidate` failed and is tried again at the next check, 30 seconds on. A reload of the page does not rebuild it, and a browser that has never visited never asks. `docker exec gw-homepage wget -q -O - -Y off http://127.0.0.1:3000/api/revalidate` rebuilds it at once, as does the dashboard's refresh icon |
| `admin.${DOMAIN}` answers 400 `Host validation failed`, or `gw-homepage` logs `Host validation failed for: ...` | The request's `Host` is not one `HOMEPAGE_ALLOWED_HOSTS` names exactly: `admin.${DOMAIN}` from Traefik, `homepage:3000` from Uptime Kuma. A name with a port, or another name routed to it, gets 400 by design. Do not set it to `*`, as upstream's hint suggests: that admits any name a site can rebind to the Pi |
| `gw-homepage` is unhealthy and logs `EACCES: permission denied, copyfile '/app/src/skeleton/settings.yaml' -> '/app/config/settings.yaml'` | It cannot read `config/rendered/homepage` as nobody, typically a checkout made under `umask 077` (observed with the directory at 0700): `chmod 755 config/rendered/homepage`, then `docker compose restart homepage`. A file missing from the tree stops it the same way, logging `EROFS` for the skeleton it tries to copy there (observed), and `make validate` fails that |
| The Security group shows dashes, or *Updated* says hours ago | Dashes are the placeholder `host-prep.sh` seeds, which `gateway-crowdsec-summary.timer` has never replaced: the schedule step has not run, so `make schedule`. An old time is a summary the timer can no longer replace, usually because `gw-crowdsec` is down or does not answer: `journalctl -u gateway-crowdsec-summary` says which, and `make smoke` fails one more than ten minutes old |
| The Security group's tiles show an API error, and `make smoke` says they cannot read the summary (404) | Homepage started while `gw_dashboard_security` held no `crowdsec.json`, and serves only the files it found at its start: `sudo ./scripts/crowdsec-summary.sh --seed` if the file is missing, then `docker compose restart homepage` |
| The Updates group shows *Not checked yet* on every tile, or *Checked* says a day ago | *Not checked yet* is the placeholder `host-prep.sh` seeds, which `gateway-updates-summary.timer` has never replaced: the schedule step has not run, so `make schedule`. An old time is a timer that no longer runs or a run that could not write: `systemctl status gateway-updates-summary.service` and `journalctl -u gateway-updates-summary` say which, and `make smoke` fails a summary thirteen hours old |
| A tile of the Updates group says *Not checked*: *no checkout*, *no --json option*, *no --min-age option*, *check failed* or *timed out* | *no checkout*: no checkout of that repository is beside this one, nor where `MEDIA_REPO`, `APPS_REPO` or `PERSONAL_REPO` in `.env` puts it; clone it there, or set the variable and `make schedule` again. *no --json option* and *no --min-age option*: the checkout predates them, so pull it. *check failed* and *timed out*: `journalctl -u gateway-updates-summary` gives the check's last line, usually a registry that did not answer, and the next run tries again. One pin *not checked* is one its own check could not read or date, which `scripts/check-tags.sh --min-age 3` in that checkout explains |
| The Updates group's tiles show an API error, and `make smoke` says they cannot read the summary (404) | Homepage started while `gw_dashboard_updates` held no `updates.json`: `sudo ./scripts/updates-summary.sh --seed` if the file is missing, then `docker compose restart homepage` |
| `make check-tags` reports a release the Updates group does not show | By design until its registry's date is three days old (§5, the Updates group's row): `scripts/check-tags.sh --min-age 3` shows it as waiting (`~`), with its age |
| Every container tile on the admin dashboard shows an error, and `make smoke` says Homepage cannot read the containers' states | `dashboard-socket-proxy` is down, or its socket is gone from `gw_dashboard_socket`: `docker compose up -d dashboard-socket-proxy`. If `make smoke` also says it answers otherwise than its policy, or that it started from another policy than `config/static/socket-proxy/dashboard.cfg`, it runs another configuration than that file: `make reload` recreates it when the file changed since it started; otherwise recreate it, and `make validate` says what the definition lacks |
| A container tile reads "not found" | Docker has no container by that name: it was removed, renamed, or never started. `make up` starts it; `make validate` fails a tile for a container the stacks do not run |
| The admin dashboard's Uptime Kuma tile shows an error, or `make smoke` says it cannot read the status page | The status page at the declared slug is missing, or Kuma is down: `make monitors` makes it again; `make monitors CHECK=1` says what differs |
| Traefik and Vector lose the Docker API; `gw-docker-socket-proxy` exits with `cannot create receiving socket ... [:::2375]` | `DISABLE_IPV6` was removed and the host kernel has no IPv6. The proxy's default listener is dual-stack; `gw_socket` is not |
| `gw-docker-socket-proxy` or `gw-dozzle-socket-proxy` restarts again and again, logging `Cannot raise FD limit` | The containers' hard open-files limit is under the 8,000 or so that `maxconn 4000` needs: a `default-ulimits` in Docker's `daemon.json`, or a `LimitNOFILE` on its unit, below the 10,000 the image's entrypoint raises it to. Raise it; a lower `maxconn` starves Dozzle (§7h) |
| Every forward-auth route and every OpenID sign-in fails; `gw-authentik-server` refuses connections on 9000 and restarts, its log ending in `Address family not supported by protocol (os error 97)`, and `gw-authentik-worker` sits `Up (unhealthy)`, having applied no blueprint | An `AUTHENTIK_LISTEN__*` line was removed from `stacks/identity.yaml` and the host kernel has no IPv6: Authentik's own listeners are `[::]`, which bind nothing there. Put the three back on the server and the worker |
| Traefik stops picking up routes, or Vector archives nothing from containers, after one of them was bumped; at `LOG_LEVEL: info` the socket proxy logs 403 for a `/containers/...` path | The new version calls a container endpoint the socket proxy's template refuses. Find out what it is for before adding it to the block's list: `archive` and `export` hand out every container's files and `attach/ws` writes into one (§5) |
| Dozzle shows no logs or stats after it was bumped, or its health check fails | The new release calls a Docker path `dozzle.cfg`, its own proxy's policy, refuses, which Dozzle's own log names; `validate.sh` holds that policy line for line, so a path added there is added in both. Or the proxy is full: it holds 4000 connections, and Dozzle keeps one per running container for six hours after a page asked for stats, and one per container for each host or stack page open |
| `make validate` says the socket proxy's template is no longer upstream's, or that the stack pins a tag it was not taken from | The pin moved, or upstream's lines in the copy were edited. Copy the new tag's `haproxy.cfg` over `config/static/socket-proxy/haproxy.cfg.template`, put the marked block back, and record the tag and the `sha256sum` of the file without the block in `validate.sh` |
| `make smoke` says the socket proxy hands every `gw_socket` member what it should refuse | The running proxy was created before the template was mounted: `docker compose up -d --force-recreate docker-socket-proxy`. If `make validate` fails too, the template lost its block |
| `make smoke` says `gw-docker-socket-proxy` started from another template than `config/static/socket-proxy/haproxy.cfg.template` | The file changed after the proxy last started, by a pull or an edit no `make reload` has followed since: `make reload` recreates it (§5), or `docker compose restart docker-socket-proxy`. Or it was created before the template was mounted, which a restart does not change: `docker compose up -d --force-recreate docker-socket-proxy`, which also covers the first |
| `gw-traefik` restarts continuously and every route is down, the recovery tools included; its log says `plugin: failed to create plugin builder` | `plugins.traefik.io` was unreachable when Traefik started: the WAN was still coming up after a power cut, DNS was not answering, or the registry is down. Traefik fetches the plugin at every start (§5). It recovers by itself once the fetch succeeds; meanwhile DNS, WireGuard and SSH still work. Do not set `abortOnPluginFailure: false` to get the dashboard back — the public routes then stay 404 until the next restart |
| Traefik exits at start with `field not found, node: aliasHeadersStrategy` | The image is older than v3.7.12 — the pin was loosened to the floating `v3.7` and an older cached patch ran, or it was downgraded. Pin `traefik:v3.7.17`; do not delete the option to make an old image start |
| A backend stops receiving a request header whose name contains `_`, `.` or another non-dash separator | `aliasHeadersStrategy: delete`, by design: such names alias the headers forward auth asserts. Rename the header with dashes; do not set the entry point back to `keep` |
| Every forward-auth route answers an empty 401 while Authentik is up, with no redirect to sign in | Authentik's forward-auth response exceeded `maxResponseBodySize` (64 KiB). At 2026.8.5 its largest answer is a ~4 KiB error page, so an outpost change is the likely cause; Traefik's debug log says `Response body is too large`. Look at what Authentik is returning, and re-size the cap from its source — Traefik allocates the whole cap on every forward-auth request, so do not simply raise it |
| A large upload through a route stops at about a minute over HTTP/3 but completes over HTTP/2 | Expected from Traefik v3.7.12: `readTimeout: 60s` on `websecure` now applies to HTTP/3 as it always did to the others. A Proxmox ISO upload through `pve.${DOMAIN}` is the likely case. Upload over HTTP/2, or to Proxmox directly from the admin range; do not raise the timeout for every public route to suit one administrative one |
| `gw-wg-easy` restarts continuously; its log says "You are using an invalid Configuration for wg-easy" | `PASSWORD` or `PASSWORD_HASH` is still set. v15 refuses to start with either; the admin password is `WG_ADMIN_PASSWORD`, applied on the first start |
| Editing `WG_HOST`, `WG_PORT`, `WG_SUBNET` or `PI_LAN_IP` in `.env` changes nothing in new peer configurations | `make reload` has not run since: `INIT_*` is applied once, and `wg-easy-config.sh` applies the rest. A changed `WG_SUBNET` needs `make reload RENUMBER=1`, which gives every peer a new address. Devices keep the configuration they imported until they import it again, and the vpn step lists them. `make smoke` names each value that disagrees |
| Squid, Vector or CrowdSec still act on the old value after `.env` was edited and `make up` run | `up` recreates only services whose Compose configuration changed, and these read rendered files. `make reload` recreates each one still running on an older render; `make render` recreates all four. An older `setup.sh` compared only the render before and after its own run, so after a `make up` it recreated nothing |
| `make reload` stops at the vpn step and names the values to set in wg-easy's UI | TOTP is on, as the script reads from the database, so it does not try a Basic login wg-easy would refuse, and a value differs from `.env`. Set each where its line says, in Admin → Config or Admin → Interface, restarting the interface after a device or CIDR change, then resume as the message says: the database then agrees, and no login is needed. A changed `WG_SUBNET` is usually better put back in `.env`, since Change CIDR breaks every imported configuration, and a leftover ip6tables PostUp goes when wg-easy is recreated with `DISABLE_IPV6`. The step lists no peers under TOTP: re-import the devices, and move the public record or the router's forward, by hand (docs/01-install.md, Changing `.env` after the install). Reading the database needs root, which the script asks sudo for when it runs in a terminal; elsewhere, without a sudo that does not ask, it cannot read it, and the login is refused again: run `sudo ./scripts/wg-easy-config.sh` |
| A reload that changed `PI_LAN_IP` reverted the addressing by itself | The SSH session ran on the old address, and `dmz-setup.sh` reverts on a hang-up. Run the reload in `tmux` or from a console, connect to the new address, and type `keep` there |
| Peers connect and reach Traefik and AdGuard, but not the internet | The interface device is still wg-easy's default `eth0`: `wg-easy-config.sh` has not run, or `${LAN_IF}` changed since. PostUp, which carries the masquerade, re-runs only when the interface restarts, which the script does. That a peer reaches nothing on the LAN is by design (§5) |
| Login at `http://${PI_LAN_IP}:51821` returns to the login page | The session cookie is `Secure` and a browser discards it over plain HTTP. Use `https://vpn.${DOMAIN}`, or an SSH tunnel to `localhost` when Traefik is down; do not set `INSECURE: "true"` |
| `make smoke` reports wg-easy's setup is not finished | The wizard is open to every LAN and VPN client and will create an administrator for whoever gets there first. One of `INIT_USERNAME`, `INIT_PASSWORD`, `INIT_HOST` or `INIT_PORT` was empty at the first start. Set all four, then `docker compose rm -sf wg-easy && docker volume rm gw_wg_easy && sudo ./scripts/host-prep.sh && docker compose up -d wg-easy` — no peers exist yet, and the volume is external, so it must be recreated — and run `./scripts/wg-easy-config.sh` again |
| `make smoke` says a password Dozzle and Vector can read opens wg-easy's admin account | The password in `gw-wg-easy`'s environment is still admin's: Post-install step 3 has not changed it in the UI, or `cli db:admin:reset` set it back. Change it under Account > Password and leave `WG_ADMIN_PASSWORD` as it is. When the line names `WG_ADMIN_PASSWORD`, `.env` holds the live password, and the next reload that recreates the container would put it in the environment: change the password in the UI once more, or set the line back to the value `gw-wg-easy` holds (`docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' gw-wg-easy` reads it). "Unknown" means wg-easy did not answer on `127.0.0.1:51821`, or answered other than 401, `TOTP_REQUIRED` or `success`, so nothing was learned |
| `wg-easy-config.sh` says the login was refused | It says which of these it is, from the container's log. `gw_wg_easy` survived from an earlier install, so this container never created the account (docs/01-install.md, Reinstalling). Or `WG_ADMIN_PASSWORD` no longer matches the account: it was changed in the UI, as Post-install step 3 does once TOTP is on, or in `.env` after the first start. Or TOTP is on, which refuses Basic authentication; that is offered only when the script could not read the database, since a read that shows TOTP on stops it before any login, and one that shows it off says TOTP is not the cause. Put the account's password in `.env`, reset the account to `.env`'s with `docker compose exec -it wg-easy cli db:admin:reset`, which also turns TOTP off, or set the values in the UI instead; then turn TOTP on again and give the account a password `.env` does not hold (docs/01-install.md, Post-install step 3) |
| `make smoke` says `admin` has no TOTP, or began TOTP and never confirmed a code | A fresh install, `cli db:admin:reset`, or a key whose confirming code was never entered: each leaves `totp_verified` 0, and the password alone then opens the Hooks tab (§5). Turn it on as the line says (docs/01-install.md, Post-install step 3), after the vpn step has run, since TOTP refuses its login. Only a run that can read the database sees it: an unprivileged `make smoke` without a sudo that does not ask skips the check, and `sudo make smoke` and the daily run fail on it |
| New peers never keep a NAT mapping alive | They were created before `wg-easy-config.sh` set the default keepalive to 25; each peer copies the default at creation. Edit the peer |
| `gw-unbound` exits immediately, restarts continuously and logs nothing | `do-daemonize: no` was removed from `unbound.conf`. The image's entrypoint is bare `unbound`, which forks and sends stderr to /dev/null |
| `gw-unbound` crash-loops with `could not open autotrust file for writing` | Something is mounted over `/var/unbound` that UID 101 cannot write. The anchor is rewritten through a temp file beside it, and failure is fatal. Remove the mount; the image carries the anchor |
| Unbound logs `so-sndbuf 4194304 was not granted` at start | 1.24 raised the default send buffer to 4 MiB, and without `CAP_NET_ADMIN` the grant is capped by `net.core.wmem_max`. `host-prep.sh` now sets it to 4 MiB beside `rmem_max`, so the warning means that step has not run since. Re-run it; do not add the capability |
| A container fails with `exec format error`, or Docker warns that the image's platform does not match the host | The pin publishes no linux/arm64 image. This is how `mvance/unbound` was wrong for as long as it was pinned |
| A pull fails with `no match for platform in manifest: not found`, or `no matching manifest for linux/arm/v7` | A 32-bit OS, not a wrong tag: Docker asks for linux/arm/v7, and wg-easy 15 and Authentik publish only arm64 and amd64 images. No tag fixes it; install the 64-bit Raspberry Pi OS. `setup.sh`'s preflight checks Docker's architecture before the first pull |
| `bouncer-setup.sh` finds no `crowdsec-firewall-bouncer-nftables` package on Debian 13 | The apt source names `trixie`. Re-observed 2026-09-25: packagecloud's `trixie` index is still empty and its `InRelease` returns 404, so `apt-get update` errors on that source as well — which also breaks the `apt-get update` in `host-prep.sh` on a re-run. Both `bookworm` and the distribution-neutral `any/any` serve 0.0.36, the newest stable bouncer. On Debian 13 `bouncer-setup.sh` no longer offers upstream's installer, which writes that source: it prints the key's fetch and the `any any main` line, which replaces a `trixie` source an earlier run left, and it runs `apt-get update` itself when a CrowdSec source is present but apt has not read it. Use that rather than pointing the source at bookworm. The trixie InRelease still answered 404 on 2026-10-02 |
| `restore.sh` refuses with "Authentik does not support downgrading" | The dump's `MANIFEST` names a newer `authentik_tag` than `.env` pins. Bump `AUTHENTIK_TAG` first; the container migrates forward on start, never backward |
| `gw-authentik-server` and `gw-authentik-worker` restart, and their log says `password authentication failed for user "authentik"` | `gw_authentik_db` was initialised by an earlier install with another `PG_PASS`, and Postgres takes the password only at initdb. Put back the old value, or, with nothing in Authentik yet, recreate the volume (docs/01-install.md, Reinstalling) |
| `gw-authentik-postgres` exits at once with "in 18+, these Docker images are configured to store database data in a format which is compatible with \"pg_ctlcluster\"" | The volume is mounted at `/var/lib/postgresql/data`, or it still holds a pre-18 cluster; the message names the path. Mount it at `/var/lib/postgresql`, which `make validate` asserts. Migrate an old cluster with `make backup`, the bump, then `make restore FROM=…`. Do not set `PGDATA` to silence the message: the entrypoint only checks when `PGDATA` is its default, so that switches off the check that caught it |
| After a Postgres change Authentik signs in only `akadmin`, with `AUTHENTIK_BOOTSTRAP_PASSWORD`, and every other account is gone; `make smoke` names `akadmin` as a superuser with no second factor; or `make drill` fails on `transaction_timeout` | The image was set below 18 while the volume stayed on `/var/lib/postgresql`, so the old image initdb'd an empty cluster on an anonymous volume. Authentik offers no first-run setup on it: the worker makes `akadmin` from the bootstrap password and records its setup, and its own discovery applies the blueprints. The real data is intact under `18/docker` in `gw_authentik_db`. Put the tag back to 18. `make drill` passes a dump of the empty database, since it asks only that users, applications and flows exist: read its `authentik_core_user` count against the accounts you expect, and the `MANIFEST`'s `postgres_major`, before trusting a generation. Every nightly backup taken in the meantime is such a dump, and fifteen of them rotate the last good one away |
| `restore.sh` refuses with "A dump does not replay into an older major" | The `MANIFEST`'s `postgres_major` is newer than the stack's image. Set the image to that major or newer first; a backup taken before this line existed carries none and is not checked |
| The standby holds `${DNS_VIP}` while this Pi looks healthy | `make failover-status` says which of these it is. The handover flag was left at 1 (`make reclaim`). The Pi recovered less than `preempt_delay`, 30 s, ago. One of its probes still fails, and after a boot the clock is the slow one. Or keepalived is not running here. The standby pages after five to ten minutes, and `make smoke` names the state. The standby's watch line narrows it: this Pi's Unbound not answering `alive.gw-health`, or else its clock, a handover, or VRRP not arriving ("split-brain not confirmed") |
| `gateway-standby-sync.service` fails | `journalctl -u gateway-standby-sync.service -n 60` names the step. "push held": this Pi's own AdGuard or its `*.${DOMAIN}` rewrite is missing. HTTP 401: a password no longer matches its account, or contains a `$`, which Compose interpolates. "cannot read the standby's AdGuard" with `CERTIFICATE_VERIFY_FAILED` and `self-signed certificate`, from `standby-sync.sh`'s own read before the tool runs, or the tool's `x509: certificate signed by unknown authority`: `STANDBY_ADGUARD_CERT` is not the certificate the standby serves, because it made a new one (a rebuild, `RENEW=1`, its last 30 days); copy its `tls/adguard.crt` here. `certificate has expired`: renew it on the standby with `make adguard`, then copy it. The tool's `x509: failed to load system roots and no roots provided; open /etc/standby-adguard/adguard.crt: permission denied`: the file is not readable by the container's uid 1001, though `standby-sync.sh`, as root, read it; `chmod 644` it (Go 1.27.1 `crypto/x509/verify.go` L179-L182). "the standby was changed since the last push": an edit on the standby to a section the guard compares, to be made on the Pi or discarded with `make standby-sync FORCE=1`; or a change to the standby's blocklists, never pushed over, which the same `FORCE=1` records once it is known to be yours; or a standby rebuilt, or its `sb_adguard_*` volumes recreated, that the script did not recognise as fresh. It recognises one holding only `adguard-setup.sh`'s seeds when the last push left more; one that lost only part of its settings, whose blocklists changed, or whose Pi holds nothing beyond the seeds either and differs from a fresh install in a DNS setting or the filtering interval, needs `make standby-sync FORCE=1` as its first push (docs/07-standby.md §10). A push that failed after the run is recorded as it left the standby, so its failure is not a cause, unless the standby could not be read back straight after it ("the standby could not be read back"): then the record still describes the push before it, and if the tool had written by then, the Pi's next change reads as the standby's. Check that the difference shown is what this Pi sent, then `make standby-sync FORCE=1`. A version difference: a pin bump half done (§6). After five refused logins AdGuard blocks the Pi's address for 15 minutes, so fix the value before retrying |
| Both nodes hold `${DNS_VIP}` — `make smoke`'s `arping -D` sees a second MAC, and the standby's watch pages "split-brain CONFIRMED" | A split brain: adverts are not arriving in one direction. Look for a firewall table loaded without the VRRP accept; anything between the two that routes (TTL below 255) or filters protocol 112; a VRID or `advert_int` mismatch, which `make validate` catches with the sibling checkout; or the standby's USB adapter dropping packets under low voltage (`vcgencmd get_throttled` there). Clients follow whichever gratuitous ARP they heard last. `higher_prio_send_advert` and `garp_master_refresh 60` repair it within a minute of adverts flowing again |
| `sb-adguardhome` restarts, its `RestartCount` climbs, and Docker reports `OOMKilled` | A filter rebuild reached its 300 MB limit. The lean lists grew (the standby's smoke test fails above 380,000 rules), a list was added there, the Pi's mirrored cache size was raised, or a push landed during the standby's daily refresh. If the memory controller is inactive — the reboot `host-prep.sh` asked for has not happened — the limit is not enforced at all and the kernel picks the victim. keepalived's `OOMScoreAdjust=-900` keeps it from being keepalived. The standby's daily smoke reports a restart on the first run that sees it, without the usual hold for a second failing day, because a single OOM restart was otherwise never reported |
| After a power cut, both nodes fail signed names and both clock probes fail | Neither board has a real-time clock, so both booted with a stale one, and Unbound rejects the signatures. This Pi keeps `${DNS_VIP}`, 90 against 40. timesyncd reaches its `FallbackNTP=` addresses without DNS and recovers by itself once the WAN is back — `timedatectl`. If it does not, look for a router ACL on outbound NTP |
| A sub-second `Entering BACKUP STATE` then `Entering MASTER STATE` on the holder, at a network change | Something deleted `${DNS_VIP}` and keepalived put it back. `KeepConfiguration=static` is missing from `12-lan.network`: an older render, so run `make dmz` on the Pi or `make firewall` on the standby. Or NetworkManager manages `${LAN_IF}`, because its unmanaged-devices file is gone. Or someone ran `nmcli con up`, `con down` or `device reapply` on that interface |
| The `failover` step stops at "rejected the rendered configuration" with nothing after it | keepalived before 2.2.8, bookworm's 2.2.7 among them, kills its own config test (exit 143) whenever a script runs as `script_user` (§5). `failover-setup.sh` now runs the test in a PID namespace of its own and prints keepalived's version and the exit status on that line, so an older copy of the script is in play. Pull, then `make failover` |
| `make validate` says DNS_VIP and STANDBY_LAN_IP must be set together | Failover is one switch with two addresses. Set both to turn it on (docs/07-standby.md §8), or empty both to leave it off. Half renders neither keepalived nor the standby's rules |
| `make smoke` fails with "failover is off, yet keepalived runs this repository's configuration" | The two addresses were emptied without re-running the step that removes it. `make failover` stops keepalived and removes what it installed; `make dmz` drops the standby's firewall rules |
| `make validate` says adguardhome publishes the same address twice | Compose older than compose-go v2.0.0 does not merge the identical entries that `${DNS_VIP:-${PI_LAN_IP}}` produces with failover off, and Docker would then refuse the second bind. Install a current `docker-compose-plugin` from Docker's repository |
| keepalived is active, yet `${DNS_VIP}` never leaves a Pi whose AdGuard is down | keepalived dropped a track script and runs on without it: `journalctl -u keepalived -b` shows `Disabling track script`, `Unable to set default user` or `not executable for uid`. The usual cause is no `keepalived_script` user, or `/etc/keepalived/dns-health.sh` missing or not executable by it. Permissions that are too open are not among the causes: keepalived 2.3.3 checks a script for them only when it would run it as root (`lib/notify.c`, `check_security`), never as `keepalived_script`, so a probe made writable by others runs on with nothing in the journal, and only `make failover`, which installs it root-owned at 0755 again, puts that right. `make failover` refuses to finish with any of those lines, and `make smoke` fails on them |
| `gw-adguardhome` will not start after `make up`, and `${PI_LAN_IP}:53` goes with it | `net.ipv4.ip_nonlocal_bind` is 0 while the standby holds `${DNS_VIP}`, so Docker's bind of the VIP fails and takes the whole container down (§5). Run `sudo ./scripts/host-prep.sh`. `make validate` checks this on the gateway |
| `gw-adguardhome` reports unhealthy once AdGuard's setup wizard is done, and `make smoke` fails on it every day | A gateway bug that predates the standby, now fixed. The healthcheck asked `/control/status`, which answers 401 once the wizard has made the account, so the container was healthy only before setup. It now asks `/login.html`, which needs no login, so seeing this means an older `stacks/dns.yaml` is in play, or a container created before the fix: `make up` recreates it. The standby's `compose.yaml` carried the same check and has the same fix |
| `make smoke` says AdGuard's setup wizard has not been run, and nothing answers on `${PI_LAN_IP}:53` | Expected on a fresh install: AdGuard serves no DNS until its wizard is done. The `serving url=http://…:3000` lines in its log are the wizard's addresses inside the container, not published ports. Nothing resolves `dns.${DOMAIN}` yet either, so reach the wizard through a hosts-file entry or an SSH tunnel (docs/01-install.md, Post-install) |
| `make adguard-filters` says AdGuard rejected the credentials (HTTP 403), though they are right | An older copy of the script, which asked through Traefik. From the Pi that connection arrives from the bridge's address, and `lan-only` refuses it before AdGuard sees the password (§5). Pull; the script now asks the container on `gw_dns`, and says which of four answers it got |
| `make adguard-filters` says AdGuard is refusing logins from this host | Five failed logins from one address block it for `block_auth_min`, 15 minutes by default, and the script, `smoke.sh` and `failover-setup.sh` all log in from the same bridge address. Correct `ADGUARD_USER` or `ADGUARD_PASSWORD`, wait, and run it once |
| Every device on the LAN loses DNS as soon as the router advertises the Pi | The Pi answers none yet: AdGuard's wizard is not done, or its DNS server was bound to one interface rather than All interfaces. Put the router's DNS back until `make smoke` passes its DNS lines, then switch (docs/05-router.md §2) |
| `dns.${DOMAIN}` answers 502 and `gw-adguardhome` turns unhealthy the moment the wizard finishes | The wizard was finished on admin port 80, AdGuard's own default. Traefik, the healthcheck and every script use 3000, which `ADGUARD_HOME_DEFAULT_WEB_PORT` now makes the wizard's suggestion. The port is not in the UI; with the container stopped, set `http.address` in `AdGuardHome.yaml` on `gw_adguard_conf`: `docker compose stop adguardhome`, then `sudo sed -i 's/^\(  address: \)0\.0\.0\.0:80$/\10.0.0.0:3000/' "$(docker volume inspect -f '{{.Mountpoint}}' gw_adguard_conf)/AdGuardHome.yaml"`, then `docker compose start adguardhome` |
| AdGuard logs `found unexpected permissions` for `/opt/adguardhome/work`, `perm=0755 want=0700`, at every start | The volume was created, or first mounted, before `stacks/dns.yaml` mounted it `nocopy`, so Docker copied the image's 0755 directory onto it, and AdGuard never tightens it on a fresh install (§5). `sudo ./scripts/host-prep.sh` sets 0700, then `make up` |
| `make handover` refuses, or gives up after 15 s | Refused: the standby failed a probe, and the output names which. Gave up: the standby answers DNS but did not take the address, because its keepalived is stopped or its firewall does not admit VRRP from `${PI_LAN_IP}`. The flag is back at 0 either way |
| `gateway-smoke.service` fails every day and nothing is broken | Under `--strict` a skipped check is a failure. Usually no iputils `arping`: `failover-setup.sh` installs `iputils-arping`, so re-run it. `ADGUARD_*` or `STANDBY_ADGUARD_*` unset is reported as a note and does not fail the run |
| DMZ hosts, VPN peers or Squid lose DNS while the LAN keeps it | By design: they use `${PI_LAN_IP}`, and the Pi's AdGuard is down (docs/07-standby.md §1) |
| The authentik or monitors step, or `make validate`, says `PyYAML is missing`, or an older copy fails with `ModuleNotFoundError: No module named 'yaml'` | Raspberry Pi OS installs python3 without PyYAML, and the blueprints and monitors are YAML read on the host: `sudo apt install python3-yaml`. The preflight step asks for it now |
| A step prints `Killed  timeout … docker compose exec …` and waits minutes for each probe | A copy from before the stdin fix: each probe read the terminal and was stopped until killed. Update, and `make validate` fails any call still doing so |
| The authentik step stops with `Authentik will not finish starting: …` | The line names which container stopped, restarted or went quiet, and prints what it last logged. A worker that restarts on `password authentication failed` has a `PG_PASS` other than the one `gw_authentik_db` was created with (docs/01-install.md, Reinstalling). Ten quiet minutes with no migrations applied is Postgres not answering: `docker compose ps authentik-postgres` |
| The monitors step fails with `Uptime Kuma refused the login: UPTIME_KUMA_PASSWORD is not the admin account's password` | The password was changed in Kuma's settings or in `.env`, not both. Put the same value in each, then `make reload`, which also moves the push tokens |
| The monitors step fails with `the admin account has Kuma's own 2FA on` | Someone enabled two-factor in Kuma's settings. Turn it off there: Authentik already asks for a second factor, and the step cannot answer one |
| A push monitor is down although its job's journal shows success | Its unit has no `${KUMAPUSH}` line (`make validate` fails that), or `UPTIME_KUMA_PASSWORD` changed without a `make reload`, so the token the unit derives is not the one the monitor holds |
| Uptime Kuma pages the daily smoke test or the off-box copy about two hours after one failed run that `alert.sh` held | The monitor waits one day, from an older `config/templates/uptime-kuma`. Those two wait two days, so the run after a held failure reports in time: `make reload` converges them |
| An optional service's monitor is down for good while nothing is wrong | The VM's variable here, `MEDIA_PROFILES`, `APPS_PROFILES` or `PERSONAL_PROFILES`, lists a profile that VM does not run. Copy its `COMPOSE_PROFILES`; `make validate` compares them when it can see that checkout's `.env`. Each variable gates its own group alone, so a profile listed under another VM's does nothing |
| The certificate monitor reports `getaddrinfo ENOTFOUND auth.<domain>` | `gw-uptime-kuma` predates its `extra_hosts` pin, or the pin was removed (`make validate` fails that): `docker compose up -d uptime-kuma` |
| `make stop`, `make purge` or `make reinstall` refuses: "This session comes from …, inside WG_SUBNET" | The session is a WireGuard peer's, and it would end when wg-easy stopped, part way through the run. Run it from the LAN or a console, or inside `tmux` with `FORCE=1` |
| `make stop` refuses: "The standby has not taken DNS_VIP" | `failover-ctl.sh`'s probes of the standby failed, or the address did not leave this Pi within 15 s; nothing was stopped. `make failover-status` says which. Fix the standby (docs/07-standby.md), or accept the LAN's DNS going with it, `FORCE=1` |
| `make stop` ends with `still running` and "Not everything stopped" | The line names what: a container Docker would not stop, a `gateway-*` unit still active, the host bouncer, keepalived or `wg0`. Stop that one by hand (`docker rm -f`, `sudo systemctl disable --now`), then run `make stop` again, which finishes the rest |
| `make reinstall` refuses: "A reinstall stopped part way" | An earlier run stopped after it began removing (§5). Run it again with what that run started from, which the message prints: `FROM=` its backup, `RESTORE=1` if it had it, or `NO_BACKUP=1` if it took none. Finished by hand instead: `sudo rm /var/lib/gateway-reinstall/unfinished` |
| `make reinstall` or `make purge` refuses over `gw_authentik_db_prerestore`, or an unfinished restore | Both are `restore.sh`'s way back, kept until someone decides (docs/01-install.md, Backup and restore). Finish the restore, or remove the copy once Authentik works without it, then run it again |

---

## 9. Deployment targets

- **`/opt/gateway`** on the Raspberry Pi — the whole of this tree.
- The Proxmox media VM runs selfhost-media, cloned from its own repository to
  `/opt/media` there. This tree holds only its routes and the peer drop.
- The apps VM runs selfhost-apps and the personal VM selfhost-personal, each
  cloned from its own repository onto that VM, where its own docs put it.
  This tree holds only their routes, forward-auth providers, monitors and
  tiles, the personal VM's four OpenID clients and the group `personal`, and
  the drops and refusals that name their addresses; the client secrets live
  in both `.env` files, and are copied from here to there (§5).

The host units the scripts install reference the deployment root and the
Docker volume mountpoints by absolute path:

- `gateway-backup.timer`, `gateway-log-prune.timer`,
  `gateway-restore-drill.timer`, `gateway-smoke.timer`,
  `gateway-crowdsec-summary.timer` and `gateway-updates-summary.timer`;
- `gateway-backup-push.timer`, `gateway-standby-sync.timer` and
  `gateway-heartbeat.timer`, when configured;
- `gateway-alert@.service`, when `ALERT_URL` is set;
- `/etc/logrotate.d/gateway-traefik`;
- `crowdsec-firewall-bouncer`;
- `keepalived`, when failover is on, whose `/etc/keepalived/keepalived.conf`
  and `dns-health.sh` are copies rendered and installed from the root, with an
  `OOMScoreAdjust` drop-in. With failover off `failover-setup.sh` removes them.

Moving the deployment means re-running the installers, not editing the units.
The file `STANDBY_ADGUARD_CERT` names is outside the backup, which archives
`.env` alone, so a move or a restore onto a new card also means copying the
standby's `tls/adguard.crt` again (docs/07-standby.md §8 step 4).

- **The standby, a Pi Zero 2 W,** runs the separate repository
  `selfhost-gateway-failover`, checked out wherever its owner puts it (§5).
  Its scripts install, as root, and name that checkout by absolute path:
  - `standby-watch.timer`, `standby-smoke.timer` and `standby-alert@.service`,
    and `standby-heartbeat.timer` when its `HEARTBEAT_URL` is set;
  - keepalived, with `/etc/keepalived`;
  - an `/etc/nftables.conf` holding only `table inet standby`;
  - the networkd unit, and NetworkManager's unmanaged-devices and
    `dns=none` files;
  - `resolv.conf`, timesyncd and journald settings;
  - the boot-partition edits, which enable the memory controller and
    switch off the radios.

  Outside both repositories are its router reservation and pool exclusions,
  its switch port's VLAN membership (docs/05-router.md), and Docker Engine
  itself, installed by hand from Docker's Debian repository. **Nothing on it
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

- **The Proxmox host** holds configuration this repository cannot render or
  validate: its static address and default route, its resolvers, the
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
  re-checks; docs/06-segments.md §3 covers the downstream router until it
  retires.
- **The IoT access point**, the old TP-Link router, and the 802.1Q switch it
  shares with the EAP723 and the work docks, are two more: the access
  point's mode and radio settings,
  the switch's VLANs, and on the router the IoT network, its port membership
  and its three rules. docs/09-iot.md is the procedure, §10 the proof and
  §12 the re-checks.

Physical prerequisite: a **managed switch** carrying VLAN 20 tagged to the Pi
and the Proxmox host. Without it the DMZ is not a boundary — any host can
assign itself a DMZ address. There is no software substitute. Here the ER7206
is that switch, in standalone mode: the Pi and the Proxmox host hold two of
its four LAN-capable ports, and the two wall ports the others, VLAN 1 alone,
since each feeds an unmanaged switch (docs/05-router.md §4). A controller
cannot hold VLAN 20 to two ports, so adopting the router waits for a managed
switch beside it.
