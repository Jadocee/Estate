# Security

## What the gateway assumes, and where it is enforced

The gateway authenticates on the VM's behalf: `chain-admin` puts the \*arr UIs
behind the admin range and an Authentik session, and `chain-internal` gives
Jellyfin to the LAN and WireGuard. Both mean something only if the VM cannot be
reached around them, and the gateway's own docs/03-security.md says so: "If
`192.168.0.21:8080` answers anyone on the LAN, the authentication is
decorative." The Pi cannot enforce that - LAN traffic to the VM never crosses
it. This repository does.

| Layer | Stops | Proven by |
|---|---|---|
| Ports bind to `VM_MEDIA_HOST` | publishing on an address the firewall does not guard | `validate.sh` fails any other binding |
| Forward chain: DNAT'd connections from `@pi` only | every LAN host but the Pi, at every published port, including ports added later | smoke test; the check below, from a LAN client |
| Forward chain: `iifname LAN_IF drop` | a LAN host routing to container addresses directly | the same rule; nothing else from the LAN is forwarded |
| gluetun's namespace | the download side having any interface but gluetun's | smoke test: members share gluetun's namespace |
| gluetun's firewall | traffic leaving the namespace outside the tunnel | smoke test: INPUT, OUTPUT, FORWARD policies DROP |
| Forward chain: `media-vpn` sends the tunnel's UDP only | a leak even with gluetun's firewall flushed | smoke test, with a probe beside gluetun on `media_vpn` |
| DNS through the tunnel | lookups leaving from the home address | smoke test: the namespace resolves via 127.0.0.1 |
| No outbound exception for the Pi | a resolver outside the tunnel | `validate.sh` refuses a resolver in `FIREWALL_OUTBOUND_SUBNETS` |
| `media_direct`: internet only | a compromised Jellyfin or Seerr reaching the NAS, the router, Proxmox | smoke test: a probe cannot open the Pi's port 80 |
| Authentik's one way in: 443 on the Pi, from two fixed addresses | any other direct container reaching Traefik; the exception drifting to a container Docker addressed | `validate.sh` ties each fixed address to the firewall; tested with the neighbours refused |
| Jellyfin accounts come from Authentik, gated by group | a local Jellyfin account that skips the second factor; an Authentik user outside the groups | `jellyfin-sso.sh --check` in the smoke test; the round trip in AGENTS.md section 8 |
| `media_ingress`, `media_apps`, `media_db` | egress from what needs none | smoke test, one probe per network |
| Undeclared bridges dropped | a container on a network nobody declared | `validate.sh` compares the three lists |
| Forms auth pinned from `.env` | "disabled for local addresses", which every request here satisfies | `validate.sh`; smoke test: anonymous API calls get 401 |
| Tdarr's `auth` on, node key from `.env` | an open Tdarr, which ships with authentication off | smoke test: its data API refuses anonymous calls |
| Control server on loopback, with a role file | any container stopping the tunnel or reading its exit address | smoke test: `gluetun:8000` refused on `media_apps` |
| gluetun post-rules | Dispatcharr's Postgres and Redis, and FlareSolverr, answering `media_apps` | smoke test, for each enabled profile |
| `cap_drop: ALL` plus six, `no-new-privileges` | raw sockets, and privilege gained after start | `validate.sh`; every container passed its healthcheck under them |
| qBittorrent sees `torrents/`; Jellyfin reads `media/` | the most exposed services damaging the library | `validate.sh` checks the mounts |
| Firewall compared live, not by file | a rule deleted from the running table reading as correct | `firewall.sh --check`; smoke test |

Every "smoke test" row was also run against a stand-in LAN and provider before
release, and each negative one was made to fail on purpose: AGENTS.md section 8
records what was run and what it showed.

## Why the apps keep their own logins

From the VM, the Pi is one address, and it stands for more than Traefik.
wg-easy masquerades every WireGuard peer to `PI_LAN_IP` before it reaches the
LAN, and Docker masquerades the Pi's containers. A peer can therefore open
`http://192.168.0.22:8989` directly, and the VM sees the same source as a
request Traefik forwarded after Authentik approved it.

So the forward-auth layer is not the only lock, and the admin apps keep their
own logins behind it: the peer drop closes the WireGuard half, but every
container on the Pi still arrives as `PI_LAN_IP`. The \*arrs are fixed at Forms
authentication, required for every address, by environment variable; the
setting cannot be relaxed in their UIs. Tdarr's authentication is switched on
the same way, with its internal node given the API key it then needs.
qBittorrent, Seerr, Jellyfin, Jellystat, autobrr, Profilarr and Dispatcharr
have logins of their own. Bazarr ships without one - turn it on
(docs/02-install.md). And the gateway closes the gap from its side as well, by
refusing WireGuard peers everything on `VM_MEDIA_HOST` but SSH, so they reach
the stack through Traefik like everyone else.

## Jellyfin's single sign-on

Jellyfin is the one app whose users are the household, on televisions as well
as browsers, and forward auth reaches browsers only. So it takes the
Authentik login itself, by the SSO plugin, and the gateway's Authentik
requires a second factor on every login.

- **The plugin is pinned by hash.** `jellyfin-sso.sh` downloads release
  4.0.0.4 and refuses it unless its SHA-256 matches the one recorded in the
  script; the plugin runs inside Jellyfin and decides who gets in, so a
  release that changed under the same tag must not load.
- **Groups decide.** Members of `JELLYFIN_SSO_USER_GROUP` get an account, of
  `JELLYFIN_SSO_ADMIN_GROUP` an administrator's; anyone else Authentik
  authenticates is refused, and no account is made. The groups come from the
  `groups` claim of Authentik's `profile` scope.
- **Accounts made this way have no password anyone knows** — the plugin sets
  a random one — so they sign in through Authentik or not at all. A
  television or phone app signs in by Quick Connect: it shows a code, which
  its owner approves from a browser session Authentik opened.
- **One local administrator stays.** The account made in Jellyfin's first-run
  wizard keeps its password, for the day Authentik is down: devices already
  signed in keep playing, but no new sign-in works until it is back. Make no
  other local accounts: someone new joins through the gateway's
  `make invite`, as an Authentik account that enrols a second factor first.
- **Jellyfin talks to Authentik directly.** The browser only carries the
  redirect; the code is exchanged server to server. Jellyfin's fixed
  `172.30.1.96` may therefore reach the Pi's 443, as the LDAP outpost's
  `172.30.1.53` may, and no other container on `media_direct` can. Through
  Traefik that makes Jellyfin one more LAN client: it reaches `chain-internal`
  routes, which every LAN device already reaches, and nothing on `chain-admin`,
  whose range does not hold `VM_MEDIA_HOST`.

## Checking it from the LAN

The VM cannot test its own forward chain: it is the destination, and its own
connections are never forwarded. From any LAN machine that is not the Pi:

```bash
nc -vz -w3 192.168.0.22 8096    # Jellyfin: must time out
nc -vz -w3 192.168.0.22 8989    # Sonarr: must time out
nc -vz -w3 192.168.0.22 22      # SSH: times out unless this machine is in ADMIN_SUBNET
curl -sI https://media.${DOMAIN} # through the Pi: 200 or 302
```

From a WireGuard peer, the first two must time out as well once the gateway's
rule is in place, and `https://sonarr.${DOMAIN}` must ask for Authentik.

## What remains

- **Inside the namespace, loopback is shared.** Every member can reach every
  other member's loopback services: Dispatcharr's Redis and Postgres,
  FlareSolverr's unauthenticated browser, qBittorrent's API. Splitting them
  means one gluetun per trust group, at the cost of a tunnel each. Recorded,
  not taken.
- **The namespace is only as trustworthy as gluetun.** gluetun holds
  `NET_ADMIN`; the VM's second kill switch is what keeps a compromised gluetun
  from leaking, and it cannot stop one from misrouting the tunnel itself.
- **Direct egress is anything public.** A compromised Jellyfin cannot reach
  the LAN, and can still reach the internet on any port. Restricting
  `media_direct` to 443 would break metadata providers and live TV sources that
  use other ports.
- **Images come from their publishers.** Every tag is exact, and a pin is
  moved by a decision (`make check-tags` reports drift); a publisher that
  re-pushes a tag is trusted to have pushed what it says.
