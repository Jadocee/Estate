# Backend services

## Forwarding to Proxmox

Edit `config/templates/traefik/dynamic/proxmox.yaml.tmpl` and re-run
`docker compose up -d --force-recreate config-render traefik`. Each backend is
a router plus a service with an active health check; `serversTransport: insecure`
is applied only to Proxmox itself, which serves a self-signed certificate on
8006. Add further VMs by copying the `apps` router/service pair.

Because Traefik terminates TLS at the Pi, VM services stay HTTP-only on the LAN
and are never published by the Proxmox host.

### What reaches Proxmox, and what Proxmox reaches

`${PROXMOX_HOST}` is an ordinary LAN member: its default route is `${ROUTER_IP}`,
not the Pi. The two directions have different answers, and the second is easy
to assume from the first.

**Inbound, from outside the house: only through the Pi.** The router forwards
exactly three things, all to `${PI_LAN_IP}` (docs/05-router.md §3); nothing
points at Proxmox. The internet sees `pve.${DOMAIN}` and `apps.${DOMAIN}` only
as Traefik routes them, on `chain-admin` — whose `admin-only` range the internet
is not in — so from outside they are 403 before Authentik is consulted. A
WireGuard peer reaches `${PROXMOX_HOST}:8006` through `wg0` on the Pi,
source-NATted to `${PI_LAN_IP}`. That is the tunnel, and it is the only path in.

**Outbound, from Proxmox to the internet: via the router, not the Pi.** Its
egress never crosses the Pi. That is AGENTS.md §2's design rather than an
oversight — making the Pi the LAN's router puts every LAN↔WAN packet through one
1 GbE interface twice — and three things follow from it. AdGuard is *advertised*
to Proxmox and not enforced. CrowdSec never sees Proxmox's egress, and the host
bouncer cannot police it. And pointing Proxmox's default route at the Pi would
not route its traffic through the Pi, it would drop it: `gateway.nft`'s
`forward` chain accepts no `${LAN_IF}` → `${LAN_IF}` traffic, and its policy is
drop.

The media VM's download clients are the exception in the other direction: they
egress only through gluetun's tunnel to the commercial provider (below), which
is not the Pi either. Jellyfin egresses via the router like its host. What "via
the Pi" exists for egress today is Squid, opt-in, on `${PI_LAN_IP}:3128`, for
package fetching (docs/02-networking.md) — a proxy a VM is pointed at, not a
tunnel, and not enforced.

**If Proxmox's egress should be forced through the Pi**, the design already
holds the construct: the DMZ. A host on VLAN `${DMZ_VLAN_ID}` is routed by the
Pi, masqueraded by it, and has AdGuard enforced by `gateway.nft`'s two DNS
drops. Moving the Proxmox *host* there is a topology decision, not a setting.
It carries the Pi-routed costs docs/06-segments.md §2.5 tabulates — the Pi
becomes a packet single point of failure for the whole virtualisation estate,
and every byte crosses one interface twice — plus three of its own: LAN→Proxmox
management then crosses the Pi (permitted, "LAN administers the DMZ"); `DMZ →
LAN drop` stops Proxmox reaching any LAN storage; and every VM bridged to
`vmbr0` moves with the host unless re-bridged. It is recorded rather than done,
because it has lockout potential and the trade is the operator's.

Verify the direction that *is* enforced, from a phone on mobile data — by name,
not a remembered address:

```bash
curl -sI https://pve.${DOMAIN}                          # 403: chain-admin, before Authentik
nc -vz -w3 "$(dig +short ${WG_HOST} | tail -n1)" 8006   # must FAIL: nothing forwards to Proxmox
```

On the router, the NAT / Virtual Server list has exactly the three rows of
docs/05-router.md §3, none naming `${PROXMOX_HOST}`. And on Proxmox itself,
`ip route show default` names `${ROUTER_IP}` — the outbound premise confirmed
false by reading it, rather than assumed either way.

## Media stack with VPN-only internet

This is *outbound* VPN to a commercial provider, and it is unrelated to the
inbound WireGuard on the Pi. The two coexist without interacting: peers connect
in to the Pi, while the media VM's download clients egress through a provider
tunnel.

`vms/media/compose.yaml` uses **gluetun** as a network namespace provider. The
download clients declare `network_mode: service:gluetun` and therefore have no
network interface of their own — if the tunnel drops, they have no route to the
internet. This is a structural kill switch rather than a firewall rule, which is
why it is preferred to running a VPN client alongside the containers: there is
no misconfiguration that leaks, because there is no second path to leak through.

```mermaid
flowchart TB
  subgraph NS["one network namespace — gluetun owns the only interfaces in it"]
    direction TB
    GLU["gluetun<br/>publishes 8080, 9696, 8989 and 7878<br/>on the VM's bind address"]
    QB["qbittorrent"]
    PR["prowlarr"]
    SN["sonarr"]
    RA["radarr"]
  end

  JF["jellyfin — its own namespace, publishing 8096.<br/>Playback through a commercial VPN<br/>would be pointless and slow"]

  GLU ==>|"wireguard to the provider.<br/>DOT on, so DNS resolves through the<br/>tunnel and never via AdGuard"| PROV(["commercial VPN provider"])
  GLU -->|"FIREWALL_OUTBOUND_SUBNETS — clear-text exceptions,<br/>and NOT conditioned on tunnel state"| LOCAL(["the Pi, the VM's own address,<br/>plus EXTRA_OUTBOUND_SUBNETS"])
  GLU -.->|"tunnel down"| DEAD(["no internet path at all —<br/>the local exceptions above keep working"])
  LOCAL --> JF
  PI(["Traefik on the Pi"]) -->|"${VM_MEDIA_HOST}:8096, chain-internal"| JF
  PI -->|"${VM_MEDIA_HOST}, chain-admin"| GLU
```

The namespace is the guarantee, which is why it is drawn as a boundary: a
container inside it cannot be misconfigured onto a second path, because there is
no second interface to configure. Note what the kill switch does *not* cover —
the `FIREWALL_OUTBOUND_SUBNETS` exceptions are plain accept rules that do not
depend on the tunnel being up, which is exactly why the Pi keeps loading the
qBittorrent UI, and the \*arr containers keep reaching Jellyfin, while the
tunnel is down.

| Container | Egress | Reasoning |
|---|---|---|
| qBittorrent | provider VPN | the reason the tunnel exists |
| Prowlarr | provider VPN | indexer queries should not come from home |
| Sonarr, Radarr | provider VPN | they talk to indexers |
| **Jellyfin** | direct | needs to be reachable and serve at line rate; sending playback through a commercial VPN would be pointless and slow |

### Points that decide whether it works

- **`FIREWALL_OUTBOUND_SUBNETS`** must list your LAN and VM subnets, or the
  *arr containers cannot reach Jellyfin, your NAS, or each other. Omitting this
  is the single most common cause of "everything broke after I added gluetun".
- **Published ports belong to gluetun**, not to the containers sharing its
  namespace. That is why 8080, 9696, 8989 and 7878 appear on the gluetun
  service. They are bound to `${VM_BIND_IP}` rather than `0.0.0.0`, so the VM
  firewall governs who reaches them.
- **DNS resolves through the tunnel** (`DOT: "on"`), not via AdGuard. Sending
  these queries to AdGuard would have leaked the interesting half of the
  activity: the traffic would leave through the provider while every tracker and
  indexer hostname was resolved recursively from your home address. Consistent
  filtering is not worth a lookup trail that reconstructs what the tunnel was
  hiding. The consequence is that \*arr queries no longer appear in AdGuard's
  log, which is the intended outcome rather than a regression.
- **Outbound access is scoped to two addresses**, `${PI_LAN_IP}` and the VM
  itself, rather than the whole LAN. A download client is the container most
  likely to be exploited and the least entitled to reach a NAS. If you do need
  network storage, add its address to `EXTRA_OUTBOUND_SUBNETS` as a `/32` —
  never the enclosing `/24`.
- **Port forwarding** from the provider is required for healthy torrent
  connectivity. Providers differ; where gluetun supports it natively, set
  `VPN_FORWARDED_PORT` and configure qBittorrent to match.
- **Hardware transcoding is opt-in** via an override file, because a `devices:`
  entry for a GPU that the VM does not have prevents the container starting at
  all. Once `/dev/dri` is passed through:

  ```bash
  docker compose -f compose.yaml -f compose.gpu.yaml up -d
  ```

- **The \*arr UIs are published only to `${VM_BIND_IP}`** and accepted by the VM
  firewall only from `${PI_LAN_IP}`. They were previously unreachable from
  anywhere at all, having no Traefik router; they now have routers on
  `chain-admin`. Apply the firewall with `sudo ./vm-prep.sh`, which templates
  the ruleset from the VM's own `.env` and auto-reverts after 120 seconds unless
  confirmed.

### Placement — resolved

**The media VM stays on the LAN, behind `chain-internal`, reached from outside
over WireGuard.** A media stack wants LAN storage, and the DMZ policy drops
DMZ → LAN; placing it in the DMZ would force storage onto a virtual disk or a
passthrough controller to avoid punching an SMB/NFS hole through the boundary.
That is a large structural cost to make a service publicly reachable that has
no business being publicly reachable.

Consequences, accepted deliberately:

- Jellyfin is not on the public internet. Remote playback goes over the VPN,
  where the tunnel is the authentication and no HTTP-layer auth is needed.
- Set Jellyfin's **Known proxies** to `${PI_LAN_IP}` in Networking settings, or
  its logs and session list will attribute every client to the Pi.
- The path-split router that exempted `/api` and streaming prefixes has been
  removed. It only existed to let non-browser clients past forward auth, and
  with `chain-internal` there is no forward auth to get past. Every exempted
  prefix was a prefix trusted to the application and liable to drift between
  releases; deleting it removes a maintenance liability.
- If you later want Jellyfin public, add Authentik as an OIDC provider inside
  Jellyfin via its SSO plugin and move the VM to the DMZ with local storage.
  Do not reach for forward auth — it will break every client that is not a
  browser.
