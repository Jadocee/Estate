# Backend services

## Forwarding to Proxmox

Edit `config/templates/traefik/dynamic/proxmox.yaml.tmpl` and re-run
`docker compose up -d --force-recreate config-render traefik`. Each backend is
a router plus a service with an active health check; `serversTransport: insecure`
is applied only to Proxmox itself, which serves a self-signed certificate on
8006. Add further VMs by copying the `apps` router/service pair, and its
provider, application and `gateway-admins` binding in
`config/static/authentik/blueprints/access.yaml`, with the provider added to
the outpost's list there: without them the route answers 404, and
`make validate` fails until both halves exist. Copy the apps VM's `wg0` drop
in `gateway.nft.tmpl` too: a VM that admits only `${PI_LAN_IP}` admits every
WireGuard peer with it (below).

Because Traefik terminates TLS at the Pi, VM services stay HTTP-only on the LAN
and are never published by the Proxmox host.

### What reaches Proxmox, and what Proxmox reaches

`${PROXMOX_HOST}` is an ordinary LAN member: its default route is `${ROUTER_IP}`,
not the Pi. The two directions have different answers, and the second is easy
to assume from the first.

**Inbound, from outside the house: only through WireGuard.** The router
forwards one thing, WireGuard, to `${PI_LAN_IP}` (docs/05-router.md §3), and
`${DOMAIN}` publishes no records, so from the internet `pve.${DOMAIN}` does not
even resolve. A peer reaches `pve.${DOMAIN}` and `apps.${DOMAIN}` as Traefik
routes them, on `chain-admin`, or `${PROXMOX_HOST}:8006` directly through
`wg0`, source-NATted to `${PI_LAN_IP}`. That is the tunnel, and it is the only
path in.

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

Verify the direction that *is* enforced, from a phone on mobile data with
WireGuard off — by name, not a remembered address:

```bash
dig +short pve.${DOMAIN} @1.1.1.1                       # nothing: the private zone publishes no records
nc -vz -w3 "$(dig +short ${WG_HOST} | tail -n1)" 8006   # must FAIL: nothing forwards to Proxmox
nc -vz -w3 "$(dig +short ${WG_HOST} | tail -n1)" 443    # must FAIL: nothing forwards to Traefik either
```

On the router, the NAT / Virtual Server list has exactly the one row of
docs/05-router.md §3, which does not name `${PROXMOX_HOST}`. And on Proxmox itself,
`ip route show default` names `${ROUTER_IP}` — the outbound premise confirmed
false by reading it, rather than assumed either way.

## The media VM

The media VM runs [selfhost-media](https://github.com/Jadocee/selfhost-media),
a repository of its own; its README and docs are the reference for what runs
there and why. This section is the gateway's half of the contract.

Its download clients egress through a commercial VPN provider, which is
unrelated to the inbound WireGuard on the Pi. The two never interact: peers
connect in to the Pi, while the VM's tunnel connects out to the provider.

```mermaid
flowchart TB
  CLIENT(["LAN client"]) -->|"https, *.${DOMAIN}"| TRAEFIK
  PEER(["WireGuard peer"]) -->|"https, *.${DOMAIN}"| TRAEFIK
  PEER -.->|"straight to ${VM_MEDIA_HOST}"| DROP(["dropped in the Pi's forward chain,<br/>SSH included"])

  TRAEFIK["Traefik on the Pi<br/>chain-internal: media, requests<br/>chain-household: home<br/>chain-admin: every other media route"] -->|"${VM_MEDIA_HOST}:port,<br/>from ${PI_LAN_IP}"| VMFW

  subgraph VM["media VM - selfhost-media"]
    direction TB
    VMFW["its nftables: the published ports<br/>admit ${PI_LAN_IP} alone"]
    NS["gluetun's namespace:<br/>qBittorrent, Prowlarr and the *arrs"]
    DIRECT["Jellyfin, Seerr and the rest:<br/>their own networks"]
    VMFW --> NS
    VMFW --> DIRECT
  end

  NS ==>|"WireGuard, the only way out"| PROV(["commercial VPN provider"])
  DIRECT --> NET(["the internet, no LAN address"])
```

| Concern | The gateway | selfhost-media |
|---|---|---|
| Routes | `config/templates/traefik/dynamic/media.yaml.tmpl`: Jellyfin and Seerr on `chain-internal`, Homarr on `chain-household`, whose provider in `access.yaml` is unbound like the DMZ API's, with its MCP endpoints and any request carrying an API key refused by `homarr-refused` ahead of it, every other UI on `chain-admin`, whose providers and `gateway-admins` bindings are in `access.yaml` | publishes each on `${VM_MEDIA_HOST}` and nowhere else |
| Who reaches a published port | Traefik, as `${PI_LAN_IP}` | its firewall admits `${PI_LAN_IP}` alone, SSH from `${ADMIN_SUBNET}` too |
| WireGuard peers | `forward` drops `wg0` to every private address, `${VM_MEDIA_HOST}` and SSH included | cannot tell a peer from Traefik: both arrive as `${PI_LAN_IP}` |
| Names | AdGuard's `*.${DOMAIN}` rewrite sends every name to the Pi, and nothing else resolves them | the VPN namespace resolves through its tunnel; everything else through `DNS_SERVERS`, the Pi's AdGuard by default |
| Sign-in | Authentik at `auth.${DOMAIN}`, on `chain-identity`, which admits `${VM_MEDIA_HOST}` as a LAN address; every login presents a second factor | Jellyfin's SSO plugin exchanges its code from Jellyfin's pinned `172.30.1.96`, and Homarr from its pinned `172.30.2.75`, the two addresses the VM's firewall lets reach the Pi's 443 |
| Jellyfin's client | `access.yaml` declares it - client ID `jellyfin`, the redirect to `media.${DOMAIN}`, `jellyfin-users` and `jellyfin-admins` - with `JELLYFIN_OIDC_CLIENT_SECRET` as its secret; `make invite` adds people to `jellyfin-users` | `JELLYFIN_SSO_CLIENT_SECRET` holds the same value, and the gateway's `make validate` compares the two |
| Homarr's client | `access.yaml` declares it - client ID `homarr`, the redirect to `mediahub.${DOMAIN}/api/auth/callback/oidc`, upstream's `openid` and `profile` scopes and no e-mail, `jellyfin-users` and `gateway-admins` - with `HOMARR_OIDC_CLIENT_SECRET` as its secret | `HOMARR_SSO_CLIENT_SECRET` holds the same value, `config/static/homarr/dashboard.yaml` names the same two groups, and `AUTH_OIDC_ISSUER` the application `homarr`; the gateway's `make validate` compares all three |
| Monitoring | Uptime Kuma asks each service at its published port, as `${PI_LAN_IP}` like Traefik, on the path its own healthcheck asks; an optional one only while its profile is in `MEDIA_PROFILES` | `COMPOSE_PROFILES`, which `MEDIA_PROFILES` copies, and the monitors are keyed by its service names |
| Shared values | `VM_MEDIA_HOST`, `PI_LAN_IP`, `ADMIN_SUBNET` | the same names, holding the same values |

Jellyfin stays out of the tunnel: it needs to be reachable and serve at line
rate; sending playback through a commercial VPN would be pointless and slow.

`make validate` checks the first row and the last against a sibling checkout
(`../selfhost-media`, or `MEDIA_REPO`): every routed port must be one the
stacks publish on `${VM_MEDIA_HOST}` and the reverse, and the three shared
values must agree when that checkout has a `.env`. It also walks `forward`
from `wg0` to both VMs on every port, SSH among them, and fails a rule that
admits one.

### Why the peer drop is here

wg-easy masquerades peer traffic out of `${LAN_IF}`, so a peer that connects
to `${VM_MEDIA_HOST}` directly arrives as `${PI_LAN_IP}` - the one address
the VM admits, because it is Traefik's. Only this Pi still sees the peer's own
address, on `wg0`, before the masquerade, so this is the one place a peer can
be told from a route. Without the drop, every peer would reach every media UI
past `chain-admin`, and the apps' own logins would be all that stood in the
way. SSH is dropped as well: the VM admits SSH from `${PI_LAN_IP}`, so a peer
masqueraded to that address would reach it with a key on a phone and no
second factor. A shell from away is Proxmox's console, through `chain-admin`
on an administrator's own peer (docs/02-networking.md, Administering from
away). The drop is not one rule per VM: `forward` drops `wg0` to every private
address, so the apps VM at `${VM_APPS_HOST}`, and any VM added later, is held
the same way without a line of its own.

The optional services are Compose profiles on the VM, which this repository
cannot see, so every one has its route here. A route whose service is off
answers 502 rather than reaching anything else. Its monitor is another matter:
one watching a service that is off would be down for good, so each optional
monitor waits for its profile in `MEDIA_PROFILES`, and `make validate`
compares that with the checkout's `COMPOSE_PROFILES` when it has a `.env`, and
each monitor's profile and path with the service it watches.

### Placement — resolved

**The media VM stays on the LAN, reached from outside over WireGuard**, with
Jellyfin and Seerr on `chain-internal`, Homarr on `chain-household` and every
other UI on `chain-admin`. A media stack wants LAN storage, and the DMZ policy
drops DMZ → LAN; placing it in the DMZ would force storage onto a virtual disk
or a passthrough controller to avoid punching an SMB/NFS hole through the
boundary, and would publish nothing: the DMZ answers the LAN and WireGuard
peers only, like every route.

Consequences, accepted deliberately:

- Jellyfin is not on the public internet. Remote playback goes over the VPN,
  which is the way in, not the login: Jellyfin signs every client in itself,
  through Authentik by its SSO plugin or by Quick Connect, and Traefik puts no
  forward auth in front of it.
- Jellyfin's **Known proxies** must hold `${PI_LAN_IP}`, or its logs and
  session list attribute every client to the Pi. selfhost-media's `seed` step
  sets it.
- The path-split router that exempted `/api` and streaming prefixes has been
  removed. It only existed to let non-browser clients past forward auth, and
  with `chain-internal` there is no forward auth to get past. Every exempted
  prefix was a prefix trusted to the application and liable to drift between
  releases; deleting it removes a maintenance liability.
- Making Jellyfin public is a reversal of "Nothing is public but WireGuard"
  (AGENTS.md §5), not an edit, and moving the VM to the DMZ would not do it.
  Its Authentik sign-in is already in place; do not reach for forward auth —
  it will break every client that is not a browser.
