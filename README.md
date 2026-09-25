# Raspberry Pi 4 Gateway Stack

Containerised edge gateway: Traefik (ingress), CrowdSec (IPS + WAF, enforced
both in Traefik and in the host's nftables), AdGuard Home + Unbound (DNS),
Authentik (SSO), Squid (egress proxy), WireGuard via wg-easy (inbound remote
access — it does nothing for a device that stays at home; see
[docs/02-networking.md](docs/02-networking.md)),
Dozzle and Vector (live logs and a durable archive), and docker-socket-proxy
(no raw socket exposure).

## Topology

```mermaid
flowchart TB
  NET(["Internet"])
  RTR["Edge router<br/>forwards 80/tcp, 443/tcp, 443/udp, ${WG_PORT}/udp — nothing else"]
  LANC(["LAN clients<br/>route to the router, not to the Pi"])

  subgraph PI["Raspberry Pi 4 — ${PI_LAN_IP}"]
    direction TB
    PRE["netfilter prerouting<br/>Docker DNATs a published port here,<br/>which is why it is filtered in forward, never in input"]
    CS{"table crowdsec — priority -20<br/>the host bouncer, hooked ahead of everything below"}
    GW["table inet gateway<br/>input priority 0, forward priority -10, both policy drop"]
    TFK["Traefik<br/>CrowdSec plugin in-process — sees HTTP, and only HTTP"]
    WGE["wg-easy — host netns, so wg0 really terminates here"]
    AG["AdGuard Home"]
    UB["Unbound"]
    SQ["Squid"]
  end

  DROP(["DROP<br/>one decision costs HTTP, DNS, WireGuard, SSH and Squid alike"])
  ROOT(["Root servers"])

  NET --> RTR --> PRE
  LANC -->|"only what is addressed to the Pi:<br/>DNS 53, Squid 3128, ingress 80/443,<br/>SSH and the wg-easy UI from @trusted_admin"| PRE
  PRE --> CS
  CS -->|"this source has a decision"| DROP
  CS -->|"no decision"| GW
  GW -->|"forward — oifname gw-*"| TFK
  GW -->|"forward — oifname gw-*"| AG
  GW -->|"forward — oifname gw-*"| SQ
  GW -->|"input — udp ${WG_PORT}"| WGE
  AG -->|"upstream unbound:53"| UB --> ROOT
  TFK --> BACK(["local containers via the docker provider,<br/>Proxmox VMs and DMZ hosts via the file provider"])
```

Order is the part the box diagram has to earn. The bouncer's `crowdsec` table
hooks at priority `-20`, below the gateway table's own hooks, so a ban is
enforced before any gateway rule can accept the packet — and because it hooks
`forward` as well as `input`, one decision costs the source DNS and Squid too,
not just HTTP. Docker's DNAT happens earlier still, in `prerouting`: by the
time a packet for a published port reaches a filter hook its destination is
already the container's address and it is being *forwarded*, which is why
Traefik, AdGuard and Squid are granted in `forward` and a rule for them in
`input` would never match (invariant 11).

The Pi is not the LAN's default gateway. LAN clients route to the router, so
the only LAN traffic in this picture is traffic addressed to the Pi on purpose
— which is also why AdGuard is *advertised* to the LAN by DHCP and *enforced*
only on the DMZ, the one segment the Pi actually routes.


| Network | Purpose | Internal |
|---|---|---|
| `gw_edge` | Traefik to any routed service | no |
| `gw_dns` | AdGuard to Unbound | no |
| `gw_identity` | Authentik to Postgres | yes |
| `gw_socket` | Traefik/Dozzle/Vector to docker-socket-proxy | yes |
| `gw_security` | Traefik to CrowdSec LAPI + AppSec | no |

The table gives membership. Three things it cannot show are worth a picture,
and drawing the full membership graph on top of them only produces crossings:

```mermaid
flowchart LR
  SOCK[("/var/run/docker.sock")] --> DSP["docker-socket-proxy<br/>the only container that mounts it, POST=0"]
  DSP --- NS{{"gw_socket — internal"}}
  NS --- USERS["traefik, dozzle, vector<br/>read Docker's API and cannot create a container"]

  CS["crowdsec"] --- NSEC{{"gw_security — NOT internal"}}
  NSEC -.->|"the agent needs hub updates and<br/>the community blocklist"| OUT(["the internet"])

  SQ["squid"] --- NEDGE{{"gw_edge"}}
  NEDGE -.->|"so Squid can resolve and reach every other<br/>container by name — which is why its own config<br/>denies internal_dst"| ANY(["authentik-server, dozzle,<br/>everything else on it"])
```

`gw_security` is deliberately not `internal`: sealing it would break detection
rather than harden it. And Squid sitting on `gw_edge` is why its configuration
has to deny `internal_dst` — without that deny a LAN client could proxy to
`gw-dozzle` or `authentik-server` by name and arrive behind the Traefik chain
that was supposed to authenticate them.

## Design decisions

1. **No raw Docker socket.** Traefik reaches `tcp://docker-socket-proxy:2375`
   with `POST=0`, so a Traefik compromise cannot create containers.
2. **Templated configuration.** Traefik static/dynamic config and Squid config
   cannot interpolate environment variables natively, so a throwaway
   `config-render` init container renders `config/templates/**/*.tmpl` into
   named volumes before the services start. One `.env` drives everything, and
   `scripts/render.sh` is the only place that knows how — the host scripts use
   the same renderer, so the firewall and the proxy cannot disagree about what
   `LAN_SUBNET` means.
3. **Split DNS.** AdGuard is authoritative for the LAN, forwards to a private
   recursive Unbound (no third-party resolver sees your queries), and holds a
   DNS rewrite `*.${DOMAIN} -> ${PI_LAN_IP}` so internal clients reach services
   directly rather than hairpinning through the router.
4. **Five middleware chains, one per router.** `chain-public`,
   `chain-authenticated` (both require a DMZ backend), `chain-identity`
   (Authentik's own routes, the single recorded exception), `chain-internal`
   (LAN/VPN source ranges) and `chain-admin` (a narrower admin range, plus
   forward auth — a television on the LAN is not in the admin range, so
   `pve.${DOMAIN}`, Dozzle and the \*arr UIs refuse it; a direct connection to
   `${PROXMOX_HOST}:8006` is switched LAN traffic and unaffected).
   Every router picks exactly one, and validation fails if any router has none.
5. **CrowdSec as a Traefik plugin, not a sidecar.** The bouncer runs in-process
   inside Traefik rather than as a separate container, which removes a network
   hop on every request — material on a Pi 4. CrowdSec itself only needs to be
   reachable on `gw_security`, which is why that network is not `internal`:
   the agent requires egress for hub updates and the community blocklist.
6. **Decisions are also enforced in the kernel.** The Traefik plugin only sees
   HTTP. `crowdsec-firewall-bouncer-nftables` runs on the host, hooked ahead of
   the gateway's own tables, so a banned address loses DNS, WireGuard, SSH and
   Squid as well. The LAPI is published on loopback for it and nowhere else.
7. **Default-deny at every layer.** `input` and `forward` are both default-drop;
   Traefik exposes nothing without an explicit router; admin interfaces carry a
   source restriction regardless of whether authentication also protects them,
   and `chain-admin`'s is narrower than the LAN.
8. **Modular Compose.** `compose.yaml` uses `include:` so stacks can be reasoned
   about separately while remaining a single project. Networks and volumes are
   external, created once by `host-prep.sh`, so no stack owns shared state.
9. **Backups are verified, not assumed.** `restore.sh --drill` replays the
   Authentik dump into a throwaway Postgres and asserts the tables come back
   populated, weekly, without touching the running gateway. No database is
   tarred: Postgres is dumped, and CrowdSec's and wg-easy's SQLite databases are
   taken through the online-backup API, because both run in rollback-journal
   mode and a plain copy of either restores while being wrong. Set `BACKUP_OFFBOX_REMOTE` and
   an age recipient and each night's backup is encrypted and copied off the
   device too — `copyto`, never `sync`, so this host cannot erase the copy that
   is meant to outlive it.

## Repository layout

```
.
├── compose.yaml              project root; includes the six stacks
├── .env.example              single source of truth for all substitution
├── Makefile                  common operations
├── stacks/                   one Compose file per concern
│   ├── core.yaml             config renderer, docker-socket-proxy, Traefik
│   ├── security.yaml         CrowdSec agent, AppSec, LAPI
│   ├── dns.yaml              AdGuard Home, Unbound
│   ├── identity.yaml         Authentik server, worker, Postgres
│   ├── access.yaml           wg-easy, Squid
│   └── observability.yaml    Dozzle (live), Vector (archive)
├── config/
│   ├── templates/            rendered from .env — never edit the output
│   │   ├── traefik/          static config plus dynamic/ routers
│   │   ├── nftables/         host firewall policy
│   │   ├── network/          systemd-networkd VLAN units
│   │   ├── squid/            forward proxy policy
│   │   ├── crowdsec/         whitelist, derived from the real subnets
│   │   ├── vector/           log archive and the optional remote sink
│   │   └── bouncer/          host firewall bouncer configuration
│   ├── static/               bind-mounted verbatim, no substitution
│   │   ├── unbound/
│   │   ├── adguard/          default DNS blocklists, one per line
│   │   └── crowdsec/         acquisition
│   └── rendered/             gitignored; output that must be bind-mounted
├── scripts/
│   ├── setup.sh              the install order — start here
│   ├── wg-easy-config.sh     wg-easy's masquerade device and peer keepalive, via its API
│   ├── lib.sh                shared .env parsing and rendering helpers
│   ├── render.sh             the one substitution list, host and container
│   ├── host-prep.sh          networks, volumes, sysctls, Docker daemon
│   ├── dmz-setup.sh          VLAN and firewall, with 120 s auto-revert
│   ├── bouncer-setup.sh      host CrowdSec firewall bouncer
│   ├── schedule.sh           rotation, pruning, nightly backup, weekly drill
│   ├── validate.sh           pre-flight checks — run before every change
│   ├── smoke.sh              post-deployment: is the running system actually working
│   ├── client-check.sh       run on a LAN client: is THIS device using AdGuard, and does the chain split hold
│   ├── lan-inventory.sh      who is on the LAN, what it grants them, what is new
│   ├── alert.sh              reports a failed unit to ALERT_URL, via systemd OnFailure=
│   ├── check-tags.sh         registry drift for every pinned image
│   ├── cache-report.sh       who uses Squid, and what the cache saves
│   ├── adguard-filters.sh    apply the default blocklists, idempotently
│   ├── backup.sh             volumes, Postgres dump, SQLite snapshots, manifest
│   ├── backup-push.sh        encrypted off-box copy of the newest backup
│   └── restore.sh            restore, and --drill to prove one works
├── AGENTS.md                 handover briefing: decisions, invariants, roadmap
├── docs/                     detailed reference, see index below
└── vms/media/                NOT for the Pi — copy to the Proxmox VM
```

The distinction that matters: **`config/templates/` is rendered, `config/static/`
is not.** Anything needing a value from `.env` belongs in the former, and its
variable must be added to `VARS` in `scripts/render.sh`. A variable that is used
but not set fails the render rather than substituting an empty string, because
an empty `ipAllowList` or ACL does not look like a failure until it is one.

`vms/media/` is deliberately inside this tree so the whole deployment is
versioned together, but it is deployed to the media VM rather than the Pi.

## Documentation

| Document | Covers |
|---|---|
| [AGENTS.md](AGENTS.md) | invariants, decision log, known gaps — read before changing anything |
| [docs/01-install.md](docs/01-install.md) | bring-up, secrets, post-install wizards, backup and restore |
| [docs/02-networking.md](docs/02-networking.md) | WireGuard reachability, exposure model, DMZ, Squid |
| [docs/03-security.md](docs/03-security.md) | CrowdSec in Traefik and in nftables, forward auth, logging |
| [docs/04-services.md](docs/04-services.md) | Proxmox backends, media stack with VPN-only egress |
| [docs/05-router.md](docs/05-router.md) | the TP-Link ER7206 edge router: forwards, DNS, VLAN 20, static routes |
| [docs/06-segments.md](docs/06-segments.md) | consumer devices: the TV, a downstream Wi-Fi router, and what LAN membership grants |

## Common operations

```bash
make validate     # pre-flight checks — variables, rendering, Compose, nftables, invariants
make smoke        # post-deployment: containers, DNS, certificates, bouncer
                  # set ALERT_URL in .env to be told when a scheduled one fails
make client-env   # then run scripts/client-check.sh on a laptop: is it using AdGuard,
                  # is it a real LAN member, does the chain split hold (smoke cannot see these)
make inventory    # who is on the LAN, what membership grants them, what is new
make up           # start everything
make render       # re-render config after editing a template
make logs         # follow all logs
make ban IP=x     # add a CrowdSec decision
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

The order matters — the bouncer cannot register before the LAPI is published,
and the schedule needs the volumes to exist — so it lives in one script rather
than in prose. Validation fails if a script is added without being wired into
it.

## Sizing and alternatives

Authentik (server + worker + Postgres) wants ~2 GB RAM, CrowdSec a
further ~200–400 MB with AppSec enabled, and Vector under 100 MB; an 8 GB Pi 4
is comfortable, 4 GB is tight, 2 GB is not viable.
**Authentik stays on the Pi.** Moving it to a Proxmox VM would save memory but
makes authentication depend on Proxmox being up — including the route you use
to reach Proxmox when it is misbehaving. The gateway should not require the
thing it is a gateway to. Budget for the 8 GB board.

If genuinely constrained, drop the two AppSec collections and set
`crowdsecAppsecEnabled: "false"`; IP-based detection is retained at a fraction
of the memory cost. Vector can be scaled down by archiving only the Traefik
access log — remove the `container_stream` input from the archive sink.

Every image carries an explicit tag, and `make check-tags` reports which have
moved on upstream — including deliberately held pins and their reasons, so the
output stays actionable rather than perpetually noisy. Every image under
`stacks/` publishes linux/arm64, and `make check-tags` reports any pin that
does not. Unbound is `klutchell/unbound`, a multi-architecture build of each
NLnet Labs release: `mvance/unbound`, used before, stopped at 1.22.0 with
amd64-only tags, so the resolver could not have run on the Pi. A 64-bit
Raspberry Pi OS is required: wg-easy 15 publishes no 32-bit ARM image.
