# Raspberry Pi 4 Gateway Stack

Containerised edge gateway: Traefik (ingress), CrowdSec (IPS + WAF),
AdGuard Home + Unbound (DNS), Authentik (SSO), Squid (egress proxy),
WireGuard via wg-easy (VPN in/out), and docker-socket-proxy (no raw socket
exposure).

## Topology

```
Internet
   |
 Router  --- 80/443/TCP + 51820/UDP forwarded --> Pi 4 (192.168.1.2)
   |                                                |
   |                                    Traefik ----+--> local containers (gw_edge)
   |                                                +--> Proxmox VMs (file provider)
   |
 LAN clients -- DNS 53 --> AdGuard --> Unbound --> root servers
             -- 3128 ---> Squid
```

| Network | Purpose | Internal |
|---|---|---|
| `gw_edge` | Traefik to any routed service | no |
| `gw_dns` | AdGuard to Unbound | no |
| `gw_identity` | Authentik to Postgres/Redis | yes |
| `gw_socket` | Traefik/CrowdSec to docker-socket-proxy | yes |
| `gw_security` | Traefik to CrowdSec LAPI + AppSec | no |

## Design decisions

1. **No raw Docker socket.** Traefik reaches `tcp://docker-socket-proxy:2375`
   with `POST=0`, so a Traefik compromise cannot create containers.
2. **Templated configuration.** Traefik static/dynamic config and Squid config
   cannot interpolate environment variables natively, so a throwaway
   `config-render` init container renders `config/templates/**/*.tmpl` into
   named volumes before Traefik and Squid start. One `.env` drives everything.
3. **Split DNS.** AdGuard is authoritative for the LAN, forwards to a private
   recursive Unbound (no third-party resolver sees your queries), and holds a
   DNS rewrite `*.${DOMAIN} -> ${PI_LAN_IP}` so internal clients reach services
   directly rather than hairpinning through the router.
4. **Three middleware chains.** `chain-public` (headers, rate limit, compress),
   `chain-authenticated` (adds Authentik forward auth), `chain-internal`
   (LAN/VPN source ranges only). Every router picks exactly one.
5. **CrowdSec as a Traefik plugin, not a sidecar.** The bouncer runs in-process
   inside Traefik rather than as a separate container, which removes a network
   hop on every request — material on a Pi 4. CrowdSec itself only needs to be
   reachable on `gw_security`, which is why that network is not `internal`:
   the agent requires egress for hub updates and the community blocklist.
6. **Default-deny at every layer.** `input` and `forward` are both default-drop;
   Traefik exposes nothing without an explicit router; admin interfaces are
   `chain-internal` regardless of whether authentication also protects them.
7. **Modular Compose.** `compose.yaml` uses `include:` so stacks can be reasoned
   about separately while remaining a single project. Networks and volumes are
   external, created once by `host-prep.sh`, so no stack owns shared state.

## Repository layout

```
.
├── compose.yaml              project root; includes the five stacks
├── .env.example              single source of truth for all substitution
├── Makefile                  common operations
├── stacks/                   one Compose file per concern
│   ├── core.yaml             config renderer, docker-socket-proxy, Traefik
│   ├── security.yaml         CrowdSec agent, AppSec, LAPI
│   ├── dns.yaml              AdGuard Home, Unbound
│   ├── identity.yaml         Authentik server, worker, Postgres, Redis
│   └── access.yaml           wg-easy, Squid
├── config/
│   ├── templates/            rendered from .env at start — never edit output
│   │   ├── traefik/          static config plus dynamic/ routers
│   │   ├── nftables/         host firewall policy
│   │   ├── network/          systemd-networkd VLAN units
│   │   └── squid/            forward proxy policy
│   └── static/               bind-mounted verbatim, no substitution
│       ├── unbound/
│       └── crowdsec/         acquisition and whitelist parsers
├── scripts/
│   ├── host-prep.sh          networks, volumes, sysctls, Docker daemon
│   ├── dmz-setup.sh          VLAN and firewall, with 120 s auto-revert
│   ├── render.sh             runs inside the config-render container
│   ├── validate.sh           pre-flight checks — run before every change
│   └── backup.sh             volumes, Postgres dump, .env
├── AGENTS.md                 handover briefing: decisions, invariants, roadmap
├── docs/                     detailed reference, see index below
└── vms/media/                NOT for the Pi — copy to the Proxmox VM
```

The distinction that matters: **`config/templates/` is rendered, `config/static/`
is not.** Anything needing a value from `.env` belongs in the former, and its
variable must be added to the `substitute()` list in `scripts/render.sh`.

`vms/media/` is deliberately inside this tree so the whole deployment is
versioned together, but it is deployed to the media VM rather than the Pi.

## Documentation

| Document | Covers |
|---|---|
| [AGENTS.md](AGENTS.md) | invariants, decision log, known gaps — read before changing anything |
| [docs/01-install.md](docs/01-install.md) | bring-up, secrets, post-install wizards, router configuration |
| [docs/02-networking.md](docs/02-networking.md) | WireGuard reachability, exposure model, DMZ, Squid |
| [docs/03-security.md](docs/03-security.md) | CrowdSec, forward auth, where it does and does not fit |
| [docs/04-services.md](docs/04-services.md) | Proxmox backends, media stack with VPN-only egress |

## Common operations

```bash
make validate     # pre-flight checks — variables, Compose, nftables
make up           # start everything
make render       # re-render config after editing a template
make logs         # follow all logs
make ban IP=x     # add a CrowdSec decision
make backup       # snapshot volumes and Postgres
```

## Sizing and alternatives

Authentik (server + worker + Postgres + Redis) wants ~2 GB RAM and CrowdSec a
further ~200–400 MB with AppSec enabled; an 8 GB Pi 4 is comfortable, 4 GB is
tight, 2 GB is not viable.
**Authentik stays on the Pi.** Moving it to a Proxmox VM would save memory but
makes authentication depend on Proxmox being up — including the route you use
to reach Proxmox when it is misbehaving. The gateway should not require the
thing it is a gateway to. Budget for the 8 GB board.

If genuinely constrained, drop the two AppSec collections and set
`crowdsecAppsecEnabled: "false"`; IP-based detection is retained at a fraction
of the memory cost.

Verify image tags and the plugin version before deployment (`AUTHENTIK_TAG`,
`traefik:v3.3`, `crowdsecurity/crowdsec:v1.6.4`, plugin `v1.4.4`,
`adguard/adguardhome`, `ubuntu/squid`); all are arm64-capable, but pin to
current releases. Unbound uses `mvance/unbound` for 64-bit Raspberry Pi OS —
use `mvance/unbound-rpi` only on a 32-bit installation.
