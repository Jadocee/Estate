# Raspberry Pi 4 Gateway Stack

Containerised edge gateway: Traefik (ingress), CrowdSec (IPS, with AppSec's
virtual patches as a ban source, enforced both in Traefik and in the host's
nftables), AdGuard Home + Unbound (DNS, with an optional standby on a Pi Zero 2
W that takes the LAN's resolver address when they fail,
[docs/07-standby.md](docs/07-standby.md)), Authentik (SSO), Squid (egress
proxy), WireGuard via wg-easy (inbound remote access, which does nothing for a
device that stays at home, as [docs/02-networking.md](docs/02-networking.md)
explains), Dozzle and Vector (live logs, the media VM's through Dozzle's agent
there, and a durable archive), Uptime Kuma (every route, service and scheduled
job watched, with its monitors declared in the repository), Homepage (the admin
dashboard: every admin tool's link and live status, Dozzle's in its container
tile, Uptime Kuma's tally, a Security group summarising CrowdSec, an Updates
group naming the pins with a release three days old, every container's state,
and the Pi's own figures, holding no credential), and docker-socket-proxy (no
raw socket exposure), with narrower ones for the dashboard, the container list
and its stats and nothing else, and for Dozzle, its reads and no write.

Nothing is published to the internet but WireGuard. Every service, the DMZ's
and the Proxmox host's included, answers the LAN under `${DOMAIN}`, a private
zone with no public records, whose names only AdGuard resolves. A WireGuard
peer reaches the household's routes through Traefik, AdGuard and the internet,
and nothing at home directly: no recovery tool, no shell, and the
administrative routes only from an administrator's own device, behind
Authentik. The one public name is the WireGuard endpoint, `${WG_HOST}`, in a
zone of its own, which an optional Cloudflare DDNS updater, with a token of
its own, keeps at a dynamic WAN address. Every Authentik login presents a
second factor, and Authentik itself is declared rather than clicked together:
which group reaches each route, the OpenID clients of Jellyfin, Homarr and the
personal VM's four apps, and sign-up by single-use invitation alone.

## Topology

```mermaid
flowchart TB
  NET(["Internet"])
  RTR["Edge router<br/>forwards ${WG_PORT}/udp, nothing else"]
  LANC(["LAN clients<br/>route to the router, not to the Pi"])

  subgraph PI["Raspberry Pi 4, ${PI_LAN_IP}"]
    direction TB
    PRE["netfilter prerouting<br/>netavark DNATs a published port here,<br/>which is why it is filtered in forward, never in input"]
    CS{"table crowdsec, priority -20<br/>the host bouncer, hooked ahead of everything below"}
    GW["table inet gateway<br/>input priority 0, forward priority -10, both policy drop"]
    TFK["Traefik<br/>CrowdSec plugin in-process: sees HTTP, and only HTTP"]
    WGE["wg-easy in the host netns, so wg0 really terminates here"]
    AG["AdGuard Home<br/>on ${PI_LAN_IP}:53 and ${DNS_VIP}:53"]
    UB["Unbound, 172.28.1.53"]
    SQ["Squid"]
    KA["keepalived on the host<br/>holds ${DNS_VIP} while AdGuard, Unbound and the clock pass"]
  end

  SBY["standby: Pi Zero 2 W, ${STANDBY_LAN_IP}<br/>standby/: AdGuard and Unbound only"]
  DROP(["DROP<br/>one decision costs HTTP, DNS, WireGuard, SSH and Squid alike"])
  ROOT(["Root servers"])

  NET --> RTR --> PRE
  RTR -.->|"DHCP ADVERTISES ${DNS_VIP} as the only resolver:<br/>advertised, never enforced"| LANC
  LANC -->|"only what is addressed to the Pi:<br/>DNS on ${DNS_VIP} while the Pi holds it, Squid 3128,<br/>ingress 80/443, SSH and the wg-easy UI from @trusted_admin"| PRE
  LANC -.->|"DNS on ${DNS_VIP} while the standby holds it"| SBY
  PRE --> CS
  CS -->|"this source has a decision"| DROP
  CS -->|"no decision"| GW
  GW -->|"forward: oifname { the eight }<br/>ct status dnat"| TFK
  GW -->|"forward: oifname { the eight }<br/>ct status dnat"| AG
  GW -->|"forward: oifname { the eight }<br/>ct status dnat"| SQ
  GW -->|"input: udp ${WG_PORT}"| WGE
  GW -->|"input: VRRP from ${STANDBY_LAN_IP} only,<br/>TTL 255, ahead of conntrack"| KA
  KA <-->|"VRRP, unicast: whichever outbids the other<br/>holds ${DNS_VIP}"| SBY
  AG -->|"upstream 172.28.1.53:53"| UB --> ROOT
  AG -.->|"its rewrites, rules and clients, copied every<br/>15 minutes by gateway-standby-sync.timer"| SBY
  TFK --> BACK(["local containers via the docker provider,<br/>Proxmox VMs and DMZ hosts via the file provider"])
```

Order is what the diagram's boxes cannot show: it decides what each table
sees, and in which hook. The bouncer's `crowdsec` table hooks at priority
`-20`, below the gateway table's own hooks, so a ban is the first verdict a
packet meets. Being first keeps banned sources out of the gateway's counters
and drop log. The ban itself would hold at any priority, since an accept hands
the packet on to the next base chain and a drop is final. Because the bouncer
hooks `forward` as well as `input`, one decision costs the source DNS and Squid
too, not just HTTP. netavark's DNAT happens earlier still, in `prerouting`: by the
time a packet for a published port reaches a filter hook its destination is
already the container's address and it is being *forwarded*, which is why
Traefik, AdGuard and Squid are granted in `forward` and a rule for them in
`input` would never match (invariant 11).

The Pi is not the LAN's default gateway. LAN clients route to the router, so
the only LAN traffic in this picture is traffic addressed to the Pi on purpose,
which is also why AdGuard is *advertised* to the LAN by DHCP and *enforced*
only on the DMZ, the one segment the Pi actually routes.

The picture shows failover on. What DHCP then advertises is `${DNS_VIP}`, not
the Pi. keepalived, a host service rather than a container, keeps that address
on this Pi while AdGuard, Unbound and the clock pass their probes, and a Pi
Zero 2 W running standby/ takes it over when they do not. The
standby covers DNS and ad-blocking and nothing else. Traefik, WireGuard, the
DMZ, Authentik and Squid all stop with the Pi. DMZ hosts, VPN peers and Squid
keep resolving at `${PI_LAN_IP}` by decision (docs/07-standby.md §1).

Failover is optional, and off while `DNS_VIP` and `STANDBY_LAN_IP` are empty,
as `.env.example` ships them. The router then advertises `${PI_LAN_IP}`, and
there is no keepalived, no `${DNS_VIP}`, no standby and none of the firewall
rules for one. Nothing covers DNS while the Pi's AdGuard is down.


| Network | Purpose | Internal |
|---|---|---|
| `gw_edge` | Traefik to any routed service | no |
| `gw_dns` | AdGuard to Unbound (at `172.28.1.53`), and the standby sync's run container | no |
| `gw_identity` | Authentik to Postgres | yes |
| `gw_socket` | Traefik/Vector to docker-socket-proxy | yes |
| `gw_security` | Traefik to CrowdSec LAPI + AppSec | no |
| `gw_ddns` | the DDNS updater alone. `gateway.nft` lets it reach public addresses on 443 and 53 and nothing else | no |
| `gw_logs` | Traefik and Uptime Kuma to Dozzle, which asks no one to sign in, so nothing else is on it | yes |
| `gw_dozzle` | Dozzle alone. `gateway.nft` lets it reach its agents and remote hosts on the VMs, on 7007 and 2375, and nothing else | no |

The table gives membership. Three things it cannot show are worth a picture,
and drawing the full membership graph on top of them only produces crossings:

```mermaid
flowchart LR
  SOCK[("/run/podman/podman.sock")] --> DSP["docker-socket-proxy<br/>POST=0"]
  DSP --- NS{{"gw_socket, internal"}}
  NS --- USERS["traefik, vector<br/>read Podman's API and cannot create a container"]
  SOCK --> DASH["dashboard-socket-proxy<br/>no network, the container list and stats alone"]
  DASH --- VOL[("gw_dashboard_socket<br/>a Unix socket")]
  VOL --- HP["homepage<br/>never sees an environment"]
  SOCK --> DZP["dozzle-socket-proxy<br/>no network, reads alone, every write refused"]
  DZP --- DZV[("gw_dozzle_socket<br/>a Unix socket")]
  DZV --- DZ["dozzle<br/>asks no one to sign in"]
  DZ --- NLOGS{{"gw_logs, internal"}}
  NLOGS --- READERS["traefik, uptime-kuma<br/>the only containers that reach it"]

  CS["crowdsec"] --- NSEC{{"gw_security, NOT internal"}}
  NSEC -.->|"the agent needs hub updates and<br/>the community blocklist"| OUT(["the internet"])

  SQ["squid"] --- NEDGE{{"gw_edge"}}
  NEDGE -.->|"so Squid can reach every other container<br/>by address, which is why its own config<br/>denies internal_dst"| ANY(["authentik-server,<br/>everything else on it"])
```

`gw_security` is deliberately not `internal`: sealing it would break detection
rather than harden it. And Squid sitting on `gw_edge` is why its configuration
has to deny `internal_dst`: without that deny a LAN client could proxy to
a container's `gw_edge` address and arrive behind the Traefik chain that was
supposed to authenticate them. Container names do not resolve through Squid:
`dns_nameservers ${PI_LAN_IP}` replaces the resolvers Podman gives it, no
network here has a name service, and AdGuard holds no container names. The deny would refuse them anyway, since a `dst` ACL
matches the resolved address.

## Design decisions

1. **No raw API socket.** Podman's API socket, which speaks Docker's, is
   root's. Traefik reaches `tcp://docker-socket-proxy:2375` with `POST=0`, so
   a Traefik compromise cannot create containers. The admin
   dashboard has a proxy of its own, with no network, that serves the
   container list and one-shot stats and refuses inspect, so the dashboard
   never sees a container's environment. So does Dozzle, whose proxy serves
   the reads it makes and refuses every write, and Dozzle itself sits on a
   network only Traefik and Uptime Kuma share, since it asks no one to sign
   in.
2. **Templated configuration.** Traefik static/dynamic config and Squid config
   cannot interpolate environment variables natively, so a throwaway
   `config-render` init container renders `config/templates/**/*.tmpl` into
   named volumes before the services start. One `.env` drives everything, and
   `scripts/render.sh` is the only place that knows how: the host scripts use
   the same renderer, so the firewall and the proxy cannot disagree about what
   `LAN_SUBNET` means.
3. **Split DNS, with an optional standby.** AdGuard is authoritative for the LAN,
   forwards to a private recursive Unbound at a fixed address (no third-party
   resolver sees your queries), and holds a DNS rewrite
   `*.${DOMAIN} -> ${PI_LAN_IP}` so internal clients reach services directly
   rather than hairpinning through the router. Publicly, `${DOMAIN}` holds no
   address records at all, so its names resolve only here: on the LAN, and
   over WireGuard, whose peers resolve through AdGuard. The router advertises one
   resolver: `${PI_LAN_IP}`, or with failover on `${DNS_VIP}`, a floating
   address that keepalived moves to a Pi
   Zero 2 W running
   [standby/](../standby)
   whenever this Pi's AdGuard, Unbound or clock fail. The standby answers the
   same rewrite and carries the Pi's rules, allowlists and clients, pushed
   every 15 minutes and read back. It has lean blocklists of its own, because
   512 MB cannot hold the Pi's. One advertised address rather than two keeps
   every device on the same filtering, and moves the failover decision onto
   hardware this repository configures.
4. **Ten middleware chains, one per router, none open to the internet.**
   `chain-internal` (the LAN and VPN), `chain-recovery` (the LAN alone, the VMs
   refused, for the tools that must work while Authentik is down and so ask for
   no second factor), `chain-authenticated` (the LAN and VPN, plus forward auth
   and a rate limit), `chain-household` (the same without the rate limit, which
   a single-page app's first load exceeds: Homarr and the apps VM's utilities,
   open to anyone who can sign in), `chain-personal` (the same again, its
   applications bound to the group `personal` alone, the couple, which is given
   by hand and never by invitation), `chain-household-sameorigin`
   (`chain-household`'s, with the frame IT-Tools' own page needs),
   `chain-identity` (Authentik's own routes), `chain-identity-admin` (the same,
   for the admin interface's page, whose help panels build their script from
   their text), `chain-admin` (a narrower admin range, plus forward auth) and
   `chain-status` (the same, for Uptime Kuma, its fonts from Kuma alone). A
   television on the LAN is not in the admin range, so `pve.${DOMAIN}`, Dozzle
   and the \*arr UIs refuse it, and of the peers only those in
   `WG_ADMIN_SUBNET` are. A direct connection to `${PROXMOX_HOST}:8006` is
   switched LAN traffic, which only the host's own firewall can refuse
   (docs/08-proxmox.md §8). Every router picks exactly one, and validation
   fails if any router has none, or has one that would answer a caller from
   outside the LAN and WireGuard, so a forward put back on the router would
   publish nothing.
5. **CrowdSec as a Traefik plugin, not a sidecar.** The bouncer runs in-process
   inside Traefik rather than as a separate container, which removes a network
   hop on every request: material on a Pi 4. With nothing published it screens
   only callers from outside the trusted ranges: DMZ hosts, and the Pi's own
   containers, which reach Traefik from a bridge address. `lan-only`, next in
   the chain, refuses every one of them: a tripwire now, not the front door,
   and AppSec a source of bans rather than a filter in front of a backend. A
   forward put back on the router brings no one in, since `gateway.nft` drops
   it before Traefik. CrowdSec itself only needs to be reachable on
   `gw_security`, which is why that network is not `internal`: the agent
   requires egress for hub updates and the community blocklist.
6. **Decisions are also enforced in the kernel.** The Traefik plugin only sees
   HTTP. `crowdsec-firewall-bouncer-nftables` runs on the host, hooked ahead of
   the gateway's own tables, so a banned address loses DNS, WireGuard, SSH and
   Squid as well, and nothing here can reach it either: its replies are dropped
   too. It enforces addresses, never ranges. The LAPI is published on loopback
   for it and nowhere else.
7. **Default-deny at every layer.** `input` and `forward` are both default-drop.
   Traefik exposes nothing without an explicit router. Admin interfaces carry a
   source restriction regardless of whether authentication also protects them,
   and `chain-admin`'s is narrower than the LAN.
8. **Modular stacks, run by systemd.** `compose.yaml` uses `include:` so
   stacks can be reasoned about separately while remaining a single project,
   which `../tools/quadlet.py` renders to a Quadlet unit for each service under
   `gateway.target` ([docs/podman.md](../docs/podman.md)). Networks and
   volumes are external, created once by `host-prep.sh`, so no stack owns
   shared state.
9. **Backups are verified, not assumed.** `restore.sh --drill` replays the
   Authentik dump into a throwaway Postgres and asserts the tables come back
   populated, weekly, without touching the running gateway. No database is
   tarred: Postgres is dumped, and CrowdSec's and wg-easy's SQLite databases are
   taken through the online-backup API, because both run in rollback-journal
   mode and a plain copy of either restores while being wrong. Set `BACKUP_OFFBOX_REMOTE` and
   an age recipient and each night's backup is encrypted and copied off the
   device too, with a storage key that cannot delete, which every push checks
   on a probe, so the copy can outlive a compromise of this host.
10. **Monitoring is declared, and asks the backend.** Uptime Kuma's monitors
    live in `config/templates/uptime-kuma`, and `scripts/uptime-kuma.sh` makes
    Kuma hold exactly those on every install and reload, through the same
    socket.io API its UI uses. Each route's monitor asks the address Traefik
    forwards to, since the Pi's own requests through Traefik answer 403, and
    `make validate` fails a router with no monitor. Each scheduled job reports
    its success to a push monitor, so a job that stops running alerts as
    surely as one that fails.

## Repository layout

```
.
├── compose.yaml              project root, including the six stacks
├── .env.example              single source of truth for all substitution
├── Makefile                  common operations
├── stacks/                   one Compose file per concern
│   ├── core.yaml             config renderer, docker-socket-proxy, Traefik, security.txt's server
│   ├── security.yaml         CrowdSec agent, AppSec, LAPI
│   ├── dns.yaml              AdGuard Home, Unbound, and the standby sync (profiled, run by its timer)
│   ├── identity.yaml         Authentik server, worker, Postgres
│   ├── access.yaml           wg-easy, Squid, and the DDNS updater for WG_HOST (profiled, optional)
│   └── observability.yaml    Dozzle (live), Vector (archive), Uptime Kuma (status), Homepage (admin dashboard), and Dozzle's and Homepage's socket proxies
├── config/
│   ├── templates/            rendered from .env, so never edit the output
│   │   ├── traefik/          static config plus dynamic/ routers
│   │   ├── nftables/         host firewall policy, with standby.nft, iot.nft and geo.nft only while failover, IOT_SUBNET and GEO_ALLOW are set
│   │   ├── network/          systemd-networkd VLAN units
│   │   ├── keepalived/       the floating DNS address, with failover on: VRRP, probes, weights
│   │   ├── squid/            forward proxy policy
│   │   ├── crowdsec/         whitelist, derived from the real subnets
│   │   ├── vector/           log archive and the optional remote sink
│   │   ├── uptime-kuma/      every monitor Uptime Kuma runs, host-side only
│   │   ├── security-txt/     security.txt (RFC 9116), from SECURITY_CONTACT and SECURITY_EXPIRES
│   │   ├── homepage/         the admin dashboard's tiles, settings and the Pi's figures, with no credential
│   │   └── bouncer/          host firewall bouncer configuration
│   ├── static/               bind-mounted or installed verbatim, no substitution
│   │   ├── unbound/          byte-identical on the standby, as its gateway.conf
│   │   ├── adguard/          default DNS blocklists, one per line, and theme/, AdGuard's liquid glass
│   │   ├── keepalived/       dns-health.sh, the probes, byte-identical on the standby
│   │   ├── authentik/        blueprints: every route's access, Jellyfin's, Homarr's and the personal VM's clients, invitations, the second factor, sign-in by Apple, Google and GitHub, and look.yaml and look.css, PurpleCoral's look, with brand/, its logo, icon and a reef for each kind of page, which Authentik serves itself
│   │   ├── socket-proxy/     docker-socket-proxy's own template, plus the block that confines CONTAINERS=1, and the dashboard's and Dozzle's policies
│   │   ├── homepage/         the household's banner, which the admin dashboard serves itself
│   │   ├── dozzle/           dozzle.yml, empty on purpose, so Dozzle never opens its setup wizard
│   │   ├── nftables/         nftables.service's stop: the gateway's own tables, not flush ruleset
│   │   └── crowdsec/         acquisition
│   └── rendered/             gitignored: output that must be bind-mounted
├── scripts/
│   ├── setup.sh              the install order: start here
│   ├── gateway-ctl.sh        stop and start all of it, purge, or reinstall from a drilled backup
│   ├── wg-easy-config.sh     wg-easy's masquerade device and peer keepalive, via its API
│   ├── authentik-blueprints.sh  Authentik compared with its blueprints, and converged on them
│   ├── invite.sh             a single-use link that adds someone to the household
│   ├── uptime-kuma.sh        Uptime Kuma compared with its declared monitors, and converged on them
│   ├── lib.sh                shared .env parsing and rendering helpers
│   ├── render.sh             the one substitution list, host and container
│   ├── trusted-admin.sh      trusted_admin's LAN half, for every script that renders the firewall
│   ├── host-prep.sh          networks, volumes, sysctls, Podman's settings
│   ├── dmz-setup.sh          VLAN and firewall, with 120 s auto-revert
│   ├── geo-allow.sh          GEO_ALLOW's countries into the WireGuard geoblock, from DB-IP's monthly list
│   ├── bouncer-setup.sh      host CrowdSec firewall bouncer
│   ├── failover-setup.sh     keepalived: this Pi holds DNS_VIP while healthy
│   ├── failover-ctl.sh       handover, reclaim and status, for planned work
│   ├── standby-sync.sh       push AdGuard's settings to the standby, and prove it worked
│   ├── schedule.sh           rotation, pruning, nightly backup and its off-box copy, weekly drill, daily smoke, the dashboard's summaries, standby sync, heartbeat, geoblock list
│   ├── log-prune.sh          the log archive's days past LOG_RETENTION_DAYS, by the day each names, daily
│   ├── validate.sh           pre-flight checks: run before every change
│   ├── smoke.sh              post-deployment: is the running system actually working
│   ├── client-check.sh       run on a LAN client: is THIS device using AdGuard, and does the chain split hold
│   ├── lan-inventory.sh      who is on the LAN, what it grants them, what is new
│   ├── alert.sh              reports a failed unit to ALERT_URL, via systemd OnFailure=
│   ├── heartbeat.sh          tells HEARTBEAT_URL, off-site, every 5 minutes that this Pi is healthy, or why not
│   ├── crowdsec-summary.sh   CrowdSec's last day and active decisions, every 2 minutes, for the dashboard's Security group
│   ├── updates-summary.sh    every checkout's pins with a release 3 days old, every 6 hours, for the dashboard's Updates group
│   ├── dozzle-pair.sh        the certificate pair Dozzle and its agents authenticate with, into .env
│   ├── check-tags.sh         registry drift for every pinned image, with --min-age DAYS and --json
│   ├── cache-report.sh       who uses Squid, and what the cache saves
│   ├── adguard-setup.sh      AdGuard's wizard completed from the host, its settings and look held
│   ├── adguard-filters.sh    apply the default blocklists, idempotently, and the vacuum's rules
│   ├── backup.sh             volumes, Postgres dump, SQLite snapshots, manifest
│   ├── backup-push.sh        encrypted off-box copy of the newest backup
│   └── restore.sh            restore, and --drill to prove one works
├── AGENTS.md                 handover briefing: decisions, invariants, roadmap
├── PLAN.md                   outstanding work, in order, each item with its owner
└── docs/                     detailed reference, see index below
```

The distinction that matters: **`config/templates/` is rendered, `config/static/`
is not.** Anything needing a value from `.env` belongs in the former, and its
variable must be added to `VARS` in `scripts/render.sh`. A variable that is used
but not set fails the render rather than substituting an empty string, because
an empty `ipAllowList` or ACL does not look like a failure until it is one.

Four neighbours live in directories of their own beside this one, in the
same repository. Three are the Proxmox host's VMs, each fronted through a
routes file of its own under `config/templates/traefik/dynamic/`:

| VM | Directory | Routes here | Compared with |
|---|---|---|---|
| media, `${VM_MEDIA_HOST}` | [media/](../media): Jellyfin, Seerr, Homarr and the \*arrs | `media.yaml.tmpl` | `../media`, or `MEDIA_REPO` |
| apps, `${VM_APPS_HOST}` | [apps/](../apps): the household's browser utilities, SearXNG, BentoPDF, IT-Tools, CyberChef and, optionally, PrivateBin, ConvertX and changedetection.io | `apps.yaml.tmpl`, on `chain-household` | `../apps`, or `APPS_REPO` |
| personal, `${VM_PERSONAL_HOST}` | [personal/](../personal): the couple's Actual Budget, Ghostfolio, Wallos, linkding and, optionally, Monica | `personal.yaml.tmpl`, on `chain-personal`, for the group `personal` alone | `../personal`, or `PERSONAL_REPO` |

For each, `make validate` compares the routes with the ports that VM
publishes, each Uptime Kuma monitor with the service it is named
after, its profile and its healthcheck's path, `DOMAIN`, `PI_LAN_IP`, the
VM's address and `ADMIN_SUBNET` in both `.env` files, and the VM's
`COMPOSE_PROFILES` with its copy here (`MEDIA_PROFILES`, `APPS_PROFILES`,
`PERSONAL_PROFILES`). It compares the OpenID clients as well: Jellyfin's and
Homarr's with what media/ configures, and the personal VM's four,
`actual`, `ghostfolio`, `wallos` and `linkding`, with the ID, secret, issuer,
return address and scopes each app there is given. A Dozzle agent a VM runs,
as the media VM does under its `logs` profile, must be named in
`DOZZLE_REMOTE_AGENTS` exactly while it runs, with a port monitor, on
Dozzle's release here and holding this `.env`'s pair.

Bring-up order: the gateway, then the Proxmox host
([docs/08-proxmox.md](docs/08-proxmox.md)), whenever it comes, then, on a
gateway already running, the `.env` lines of PLAN.md §0 step 12, then each
VM from its own `docs/02-install.md`. The host and each of its guests are
optional: while a VM's address is empty in `.env`, as `.env.example` ships
it, nothing here routes to it, watches it or compares its directory, and
setting it then `make reload` brings all of that in (docs/08-proxmox.md
§13).

The standby is the fourth: standby/, deployed to the Pi Zero
2 W. Its AdGuard and Unbound pins, its copies of `unbound.conf`,
`dns-health.sh`, `lib.sh` and `render.sh`, and its VRRP parameters must match
these. `make validate` compares them against `standby/` beside this
directory, or `STANDBY_REPO`. Each comparison says "not checked" when its
directory is absent, and a VM's names what it could not compare when that
directory has no `.env`.

## Documentation

| Document | Covers |
|---|---|
| [AGENTS.md](AGENTS.md) | invariants, decision log, known gaps: read before changing anything |
| [docs/01-install.md](docs/01-install.md) | bring-up, secrets, post-install steps, backup and restore |
| [docs/02-networking.md](docs/02-networking.md) | WireGuard reachability, exposure model, DMZ, Squid |
| [docs/03-security.md](docs/03-security.md) | CrowdSec in Traefik and in nftables, the WireGuard geoblock, security.txt, forward auth, logging |
| [docs/04-services.md](docs/04-services.md) | Proxmox backends, and what the gateway expects of the media, apps and personal VMs |
| [docs/05-router.md](docs/05-router.md) | the TP-Link ER7206 edge router: forwards, DNS, VLAN 20, static routes |
| [docs/06-segments.md](docs/06-segments.md) | consumer devices: the TV, a downstream Wi-Fi router, and what LAN membership grants |
| [docs/07-standby.md](docs/07-standby.md) | the standby resolver, for both directories: mechanism, priorities, who owns which AdGuard setting, the sync, maintenance, failure modes, acceptance drills |
| [docs/08-proxmox.md](docs/08-proxmox.md) | the Proxmox VE host: the address plan, the installer's network values, and the web UI setup, firewall included |
| [docs/09-iot.md](docs/09-iot.md) | the IoT network: a second router as an access point for appliances, the router's rules, the vacuum, and the proof that it isolates |
| [docs/10-work-devices.md](docs/10-work-devices.md) | work-issued laptops and phones: a network of their own, closed both ways, planned, with the decisions still open |
| [docs/architecture-review.md](../docs/architecture-review.md) | the estate reviewed on 2026-11-06: what holds, twelve findings ranked, the design to grow into and the path there |

## Common operations

```bash
make validate     # pre-flight checks: variables, rendering, the stacks, nftables, invariants
make smoke        # post-deployment: containers, DNS, certificates, bouncer, monitors, the router
                  # set ALERT_URL in .env to be told when a scheduled one fails
make client-env   # then run scripts/client-check.sh on a laptop: is it using AdGuard,
                  # is it a real LAN member, does the chain split hold (smoke cannot see these)
make inventory    # who is on the LAN, what membership grants them, what is new
make up           # start everything
make reload       # apply a changed .env: containers, Authentik, Uptime Kuma, wg-easy, firewall and host units, in install order
make invite FOR=x # a one-use, expiring link that adds someone to the household: Jellyfin, Homarr and api.<domain>
                  # GROUPS=a,b names other groups marked for invitations in jellyfin-users' place
make monitors     # Uptime Kuma made to hold exactly its declared monitors (CHECK=1 compares only)
make restart      # recreate everything. With failover on, DNS_VIP moves to a healthy standby meanwhile (so does make update)
make stop         # stop everything, timers, bouncer and keepalived too, through reboots, until make start
make start        # bring all of it back after make stop: make reload, then make reclaim
make reinstall    # back up, drill it, remove the install and install again. RESTORE=1 puts the data back
make purge        # remove what the install made, keeping .env, the backups and the certificate
make render       # re-render config after editing a template
make logs         # follow all logs
make failover-status  # who holds DNS_VIP, the handover flag, and whether the standby answers
make handover     # hand DNS_VIP to the standby for planned work, if it answers (FORCE=1 overrides)
make reclaim      # take it back
make standby-sync # push AdGuard's settings to the standby now, and verify them (FORCE=1: over standby-side edits, recording its blocklists)
make ban IP=x     # add a CrowdSec decision. It refuses a whitelisted address, and restarts the host
                  # bouncer when the address is already in its sets, so the longer ban holds
make crowdsec     # CrowdSec's Central API, console options and allowlist to .env now (HUB=1: hub items too)
make crowdsec-enrol  # enrol CrowdSec in a console by a link, no key (NAME=pi-gateway)
make backup       # snapshot volumes, Postgres, and the CrowdSec and wg-easy SQLite databases
make backup-push  # copy it off the device, encrypted (needs BACKUP_OFFBOX_REMOTE)
make drill        # prove the newest backup restores
```

Installing, or resuming an install:

```bash
make setup                          # every step, in order, idempotent
./scripts/setup.sh --list           # what the steps are
./scripts/setup.sh --from bouncer   # resume after fixing something
./scripts/setup.sh --dry-run        # print what would run, change nothing
```

The order matters (the bouncer cannot register before the LAPI is published,
keepalived cannot hear the standby before the firewall admits VRRP, and the
schedule needs the volumes to exist), so it lives in one script rather than in
prose. Validation fails if a script is added without being wired into it. The
standby has an install order of its own, in its own directory.
docs/07-standby.md §8 has what surrounds it.

## Sizing and alternatives

Authentik (server + worker + Postgres) wants ~2 GB RAM, CrowdSec a
further 100–400 MB with AppSec enabled (about 100 MB idle on amd64, more under
load, not yet measured on the Pi), and Vector under 100 MB. An 8 GB Pi 4 is
comfortable, 4 GB is tight, 2 GB is not viable.
**Authentik stays on the Pi.** Moving it to a Proxmox VM would save memory but
makes authentication depend on Proxmox being up, including the route you use
to reach Proxmox when it is misbehaving. The gateway should not require the
thing it is a gateway to. Budget for the 8 GB board.

If genuinely constrained, turn AppSec off in three places at once, or CrowdSec
will not start. Delete the `source: appsec` document from
`config/static/crowdsec/acquis.yaml`, move
`crowdsecurity/appsec-virtual-patching` and `crowdsecurity/appsec-generic-rules`
from `COLLECTIONS` to `DISABLE_COLLECTIONS` in `stacks/security.yaml`, and set
`crowdsecAppsecEnabled: "false"` in
`config/templates/traefik/dynamic/crowdsec.yaml.tmpl`. CrowdSec v1.8.2 exits at
start, its Local API with it, when the acquisition names an appsec-config that
is not installed, and taking the collections out of `COLLECTIONS` alone
uninstalls nothing from `gw_crowdsec_config`, so on an existing install it saves
nothing. IP-based detection is retained. The saving is modest: about 5 MiB idle
and 25 MiB under load on amd64. Vector can be scaled down by archiving only the
Traefik access log: remove the `container_stream` input from the archive sink.

Every image carries an explicit tag, and `make check-tags` reports which have
moved on upstream, including deliberately held pins and their reasons, so the
output stays actionable rather than perpetually noisy. The admin dashboard's
Updates group shows the same for this Pi and each VM, a release only once it is
three days old, and in its Host packages tile each of Debian's floors in
`../tools/host-packages.txt` that the archive has a newer build of. Every image
under `stacks/` publishes linux/arm64, and `make check-tags` reports any pin
that does not. Unbound is `klutchell/unbound`, a multi-architecture build of
each NLnet Labs release: `mvance/unbound`, used before, stopped at 1.22.0 with
amd64-only tags, so the resolver could not have run on the Pi. A 64-bit
Raspberry Pi OS is required: wg-easy 15 and Authentik publish no 32-bit ARM
image. On a 32-bit OS their pulls fail as `no match for platform in manifest:
not found`, which reads like a wrong tag, so `setup.sh`'s preflight checks
Podman's architecture before the first pull.
