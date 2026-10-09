# Security

## What the gateway assumes, and where it is enforced

The gateway authenticates on the VM's behalf: `chain-admin` puts the \*arr UIs
behind the admin range and an Authentik session, `chain-internal` gives
Jellyfin to the LAN and WireGuard, and `chain-household` gives them Homarr
behind an Authentik session. Each means something only if the VM cannot be
reached around it, and the gateway's own docs/03-security.md says so: "If
`192.168.0.21:8080` answers anyone on the LAN, the authentication is
decorative." The Pi cannot enforce that - LAN traffic to the VM never crosses
it. This repository does.

| Layer | Stops | Proven by |
|---|---|---|
| Proxmox's firewall around the VM, from `make proxmox-firewall` (docs/01-proxmox.md, section 6) | root on the VM, which can rewrite every layer below: anything sent into the LAN but `DNS_SERVERS`' 53 and the Pi's 443 and 3128, anything over IPv6, broadcast or multicast, a packet sent as another address or MAC; and every LAN host but the Pi, and `ADMIN_SUBNET`'s SSH and ping, reaching the VM at all | `validate.sh` walks the file over some 1,800 flows, at every port and protocol a rule names as well as a fixed set; smoke test: the Pi's 80, which it answers every LAN host, does not answer the VM while its 443 does, and no IPv6 neighbour answers |
| Ports bind to `VM_MEDIA_HOST` | publishing on an address the firewall does not guard | `validate.sh` fails any other binding |
| Forward chain: DNAT'd connections from `@pi` only | every LAN host but the Pi, at every published port, including ports added later | smoke test; the check below, from a LAN client |
| Forward chain: `iifname LAN_IF drop` | a LAN host routing to container addresses directly | the same rule; nothing else from the LAN is forwarded |
| gluetun's namespace | the download side having any interface but gluetun's, a service moved out of it included | `validate.sh`: the members are the services `MEDIA_TUNNELLED` names; smoke test: each running one shares gluetun's namespace |
| gluetun's firewall | traffic leaving the namespace outside the tunnel | smoke test: INPUT, OUTPUT, FORWARD policies DROP |
| Forward chain: `media-vpn` sends the tunnel's UDP only | a leak even with gluetun's firewall flushed | smoke test, with a probe beside gluetun on `media_vpn` |
| DNS through the tunnel | lookups leaving from the home address | smoke test: the namespace resolves via 127.0.0.1 |
| No outbound exception for the Pi | a resolver outside the tunnel | `validate.sh` refuses a resolver in `FIREWALL_OUTBOUND_SUBNETS` |
| `media_direct`: internet only | a compromised Jellyfin or Seerr reaching the NAS, the router, Proxmox | smoke test: a probe cannot open the Pi's port 80 |
| Authentik's two ways in: 443 on the Pi, from Jellyfin's fixed address on `media_direct` and Homarr's on `media_ingress` | any other container reaching Traefik; the exception drifting to a container Docker addressed, or outliving the service it was for | `validate.sh` ties each fixed address to the firewall, and each address in `172.30.0.0/16` that nft lists in it - as an address, a prefix or a range short of the whole `/16`, not a raw payload match - to a service; tested with the neighbours refused |
| Jellyfin accounts come from Authentik, gated by group | a local Jellyfin account that skips the second factor, beyond the one administrator and Janitorr's; another provider enabled in the plugin; a local `sso-` account an Authentik user would sign in as; an `sso-` account that takes a password, or a linked one an empty password; an Authentik user outside the groups | `jellyfin-sso.sh --check` in the smoke test; the round trip in AGENTS.md section 8 |
| `media_ingress`, `media_apps`, `media_db` | egress from what needs none | smoke test, one probe per network; on `media_ingress`, the Pi's 443 refused to any address but Homarr's |
| Homarr signs in through Authentik alone | a password sign-in around the second factor, an invitation or a registration, an onboarding page left for anyone to claim, a permission granted in Homarr's UI | `validate.sh`: `AUTH_PROVIDERS=oidc`, `ENABLE_DOCKER=false`, `NO_EXTERNAL_CONNECTION=true`, and no `_FILE` variable to replace them; `homarr.sh --check` in the smoke test: the providers, the one local account, every group's and board's permissions |
| Homarr's Redis in protected mode | another container reading or writing Homarr's caches and its sessions with the \*arrs | smoke test: `PING` from `media_apps` is not answered `PONG` |
| Undeclared bridges dropped | a container on a network nobody declared | `validate.sh` compares the three lists |
| Forms auth pinned from `.env` | "disabled for local addresses", which every request here satisfies | `validate.sh`; smoke test: anonymous API calls get 401 |
| Tdarr's `auth` on, node key from `.env` | an open Tdarr, which ships with authentication off | smoke test: its data API refuses anonymous calls |
| Control server on loopback, with a role file | any container stopping the tunnel or reading its exit address | `validate.sh`: the address, the file's path, mounted read-only from `config/static/gluetun/auth.toml`, its one role, which grants the version alone, and no default role; smoke test: `gluetun:8000` refused on `media_apps` |
| gluetun post-rules | Dispatcharr's Postgres, Redis, uWSGI and Daphne, and FlareSolverr, answering `media_apps` | smoke test, a probe per port, for each enabled profile |
| `cap_drop: ALL` plus what an image's start needs, six for the linuxserver images and four for Homarr; Docker's defaults but `NET_RAW` for Jellystat, Dispatcharr, Profilarr and Tdarr, whose own init keeps the rest; `no-new-privileges` | raw sockets, on a shared bridge or in the namespace, and privilege gained after start | `validate.sh` fails a service but gluetun that keeps `NET_RAW`, one that adds `NET_RAW`, `NET_ADMIN`, `SYS_ADMIN`, `SYS_MODULE`, `SYS_PTRACE`, `SYS_RAWIO` or `ALL` but gluetun's `NET_ADMIN`, and one without `no-new-privileges`; the linuxserver images passed their healthchecks under theirs |
| qBittorrent and Unpackerr see `torrents/`; Jellyfin reads `media/` | the download side and the most exposed service damaging the library | `validate.sh` requires those mounts, and fails any other of `DATA_ROOT` on qBittorrent and Unpackerr, and one on Jellyfin that is writable or beyond `media/` |
| Firewall compared live and at boot, not by file alone | a rule deleted from the running table reading as correct; a next boot that loads no table, or whose stop flushes Docker's | `firewall.sh --check`; smoke test |
| Firewall values checked where they are applied | a port range, 53, a second Pi, a wide admin range, or a Pi or resolver at an unspecified, loopback, link-local or reserved address, which `nft -c` accepts, reaching the ruleset through `make firewall`, which skips `validate.sh` | `firewall.sh` refuses them before it renders, `--check` included, by the rules `validate.sh` applies (`firewall_values` in `scripts/lib.sh`) |

Every "smoke test" row was also run against a stand-in LAN and provider before
release, and each negative one was made to fail on purpose: AGENTS.md section 8
records what was run and what it showed.

## Why the apps keep their own logins

From the VM, the Pi is one address, and it stands for more than Traefik.
wg-easy masquerades every WireGuard peer to `PI_LAN_IP` before it reaches the
LAN, and Docker masquerades the Pi's containers. A peer that the gateway let
through could therefore open `http://192.168.0.22:8989` directly, and the VM
would see the same source as a request Traefik forwarded after Authentik
approved it.

So the forward-auth layer is not the only lock, and the admin apps keep their
own logins behind it: the gateway's peer drop closes the WireGuard half, but
every container on the Pi still arrives as `PI_LAN_IP`. The \*arrs are fixed at Forms
authentication, required for every address, by environment variable; the
setting cannot be relaxed in their UIs. Tdarr's authentication is switched on
the same way, with its internal node given the API key it then needs.
qBittorrent, Seerr, Jellyfin, Jellystat, autobrr, Profilarr and Dispatcharr
have logins of their own, and Homarr signs its users in through Authentik
itself. Bazarr ships without one, and with none hands its API key to anyone
who opens it: turn it on (docs/02-install.md); `make smoke` fails until it
is. And the gateway closes the gap from its side as well, by refusing
WireGuard peers everything on `VM_MEDIA_HOST`, SSH included, as on every other
address at home, so they reach the stack through Traefik and nothing else.

## Jellyfin's single sign-on

Jellyfin is the one app whose users are the household, on televisions as well
as browsers, and forward auth reaches browsers only. So it takes the
Authentik login itself, by the SSO plugin, and the gateway's Authentik
requires a second factor on every login.

- **The plugin is pinned by hash.** `jellyfin-sso.sh` downloads release
  4.0.0.4 and refuses it unless its SHA-256 matches the one recorded in the
  script; the plugin runs inside Jellyfin and decides who gets in, so a
  release that changed under the same tag must not load. Every run,
  `make smoke`'s included, hashes the assemblies in place as well, so one
  replaced or added after the install fails the check, and `make sso`
  installs the pinned build again. Jellyfin loads a plugin from every
  directory in its plugins directory, so `make smoke` also fails anything
  there but this plugin, Intro Skipper and what Jellyfin keeps itself, and
  leaves it in place.
- **Groups decide.** Members of `JELLYFIN_SSO_USER_GROUP` get an account, of
  `JELLYFIN_SSO_ADMIN_GROUP` an administrator's; anyone else Authentik
  authenticates is refused, and no account is made. The groups come from the
  `groups` claim of Authentik's `profile` scope.
- **Accounts made this way refuse every password**, an empty one included,
  so they sign in through Authentik or not at all. Each names the plugin as
  its authentication provider, which Jellyfin does not have. The plugin means
  to set that, and a random password, itself, but on 10.11.11 and 12.2 both
  are lost as the account is made, and Jellyfin's own login then accepted it
  with an empty password. `jellyfin-sso.sh` therefore sets the plugin's
  default provider to the same name, which the plugin saves at every
  sign-in, and fails any `sso-` account without it (AGENTS.md section 5).
  Saving such an account on its user page in Jellyfin's dashboard, to rename
  it or change anything else there, writes Jellyfin's default provider back,
  and Jellyfin then takes the account's stored password until `make sso` or
  its next sign-in through Authentik. `make smoke` fails it every day
  meanwhile, under a new name too, because its link to Authentik stays. The
  plugin makes each account with no password at all, so `make sso` gives
  every linked account without one a random password, which signs out its
  devices once, and a save then leaves a password nobody knows. Jellyfin's
  API does not say which accounts have one, so `make sso` reads that from
  Jellyfin's database, and `make smoke` fails when it cannot. An account
  made since the last `make sso` has none yet, and saved, it takes an empty
  password. Run `make sso` after someone first signs in, and after saving an
  account. A television or phone app signs in by Quick Connect: it shows a
  code, which its owner approves from a browser session Authentik opened.
- **One local administrator stays.** The account made in Jellyfin's first-run
  wizard keeps its password, for the day Authentik is down: devices already
  signed in keep playing, but no new sign-in works until it is back. Make no
  other local accounts: someone new joins through the gateway's
  `make invite`, as an Authentik account that enrols a second factor first.
  `make smoke` fails a second local account, one that is not an
  administrator, and one without a password; Janitorr's, named in
  `JANITORR_JELLYFIN_USER`, may be the second. Add no other provider on the
  plugin's page either: it would sign people in without Authentik, and
  `make smoke` fails it.
  Never name a local account `sso-` anything: single sign-on would sign the
  Authentik user of that name in as it, and `make smoke` fails one. Nor link
  the administrator to Authentik on the plugin's `/SSOViews/linking` page.
  Its next sign-in through Authentik marks it as the plugin's, so Jellyfin
  refuses its password, and sets its administrator right from that
  Authentik identity's groups, as at every sign-in, so it is no longer an
  administrator unless the identity is in `JELLYFIN_SSO_ADMIN_GROUP`. The
  API key gives both back (docs/05-operations.md, "Restoring the local
  administrator").
- **Jellyfin talks to Authentik directly.** The browser only carries the
  redirect; the code is exchanged server to server. Jellyfin's fixed
  `172.30.1.96` may therefore reach the Pi's 443, and no other container on
  `media_direct` can. Through Traefik that makes Jellyfin one more LAN
  client: it reaches `chain-internal` routes, which every LAN device already
  reaches, and nothing on `chain-admin`, whose range does not hold
  `VM_MEDIA_HOST`.

## Homarr's sign-in

Homarr is behind forward auth like the admin apps, and signs its users in
through Authentik itself as well, because it shows each person what their
groups allow and so has to know who they are.

- **Authentik alone.** `AUTH_PROVIDERS=oidc` leaves Homarr no password
  sign-in, and with it no invitation and no registration: Homarr refuses all
  three without its `credentials` provider
  (`packages/api/src/router/invite/checks.ts` at v2.3.0). `validate.sh`
  fails any other value, and a `_FILE` variable that would replace it as
  Homarr starts.
- **One local account, the script's.** `homarr-converge` is made on a one-off
  Homarr with `credentials` on, before the service starts on a database
  without it, as `homarr.sh` reads the database itself. The one-off
  publishes nothing, so for its minute only the VM and the containers on its
  two networks reach it; it is removed before the service starts. Its
  password is generated, used once to make the key, and never stored. The
  key, `HOMARR_API_KEY`, is an administrator's credential that never meets
  Authentik: it is kept in `.env`, and reaches Homarr from anything that
  reaches port 7575, the VM and the Pi. Emptied, the next `make dashboard`
  resets the account's password through Homarr's own CLI and makes a new key,
  and the old one stops working.
- **Groups decide, boards hold the permissions.** Homarr takes each person's
  groups from the `groups` claim at every sign-in. `jellyfin-users` and
  `gateway-admins` may view the boards made for them, and `gateway-admins`
  hold the one permission any group holds: to act through every
  integration (`integration-interact-all`). A member removed from a group
  keeps its boards until their next sign-in, within the 12-hour session.
  An API key would outlast that, and Homarr's MCP endpoints make one from
  any session, so the gateway refuses them, and any request carrying a key,
  at `mediahub.${DOMAIN}`.
- **Homarr talks to Authentik directly** to exchange the sign-in's code, as
  Jellyfin does. Its fixed `172.30.2.75` may reach the Pi's 443, and no other
  container on `media_ingress` may, which makes Homarr one more LAN client
  through Traefik.
- **No grant on an integration.** Homarr v2.3.0 counts a permission granted to
  any group on an integration as granted to whoever asks: the integration
  middleware loads every group's grants
  (`packages/api/src/middlewares/integration.ts`), and
  `constructIntegrationPermissions` does not ask whether the caller is in the
  group, or signed in
  (`packages/auth/permissions/integration-permissions.ts`). With `interact`
  granted to `gateway-admins` on qBittorrent, a household member who knew its
  ID paused every torrent through Homarr's API, and a caller with no session
  read the download list. So `homarr.sh` grants nothing on any integration and
  refuses a declaration that would; `gateway-admins`' global permission counts
  only for its members, and the same calls were refused. Tested, and recorded
  in AGENTS.md section 7. It also refuses that permission for any other group,
  and a widget on qBittorrent, Prowlarr, Jellyfin or Seerr on a board anyone
  else views: whoever may view a board may query each integration on it
  through every widget Homarr has for its kind
  (`integration-query-permissions.ts`), so Jellyfin's would show every
  media user what everyone watches, and Seerr's everyone's requests. No
  group may send a request of its own through an integration's key
  (`integration.request`), which needs full access, held by
  `homarr-converge` alone.

## Checking it from the LAN

The VM cannot test its own forward chain: it is the destination, and its own
connections are never forwarded. From any LAN machine that is not the Pi:

```bash
nc -vz -w3 192.168.0.22 8096    # Jellyfin: must time out
nc -vz -w3 192.168.0.22 8989    # Sonarr: must time out
nc -vz -w3 192.168.0.22 7575    # Homarr: must time out
nc -vz -w3 192.168.0.22 22      # SSH: times out unless this machine is in ADMIN_SUBNET
ping -c2 -W2 192.168.0.22       # times out unless this machine is in ADMIN_SUBNET: Proxmox's firewall
curl -sI https://media.${DOMAIN} # through the Pi: 200 or 302
```

From a WireGuard peer all five must time out, SSH and ping included, and
`https://sonarr.${DOMAIN}` must answer 403, or, from a peer inside the
gateway's `WG_ADMIN_SUBNET`, ask for Authentik.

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
  the LAN, and can still reach the internet on any port; with root on the VM
  it would meet Proxmox's firewall, which holds it to the same. Restricting
  `media_direct` to 443 would break metadata providers and live TV sources that
  use other ports.
- **Through the Pi's 443 the VM is one more LAN client**, Proxmox's firewall
  or not: Traefik admits it to every route a LAN device reaches, each behind
  its own login or Authentik. The gateway's recovery tools are the exception:
  Traefik's dashboard, which has no login, and AdGuard and wg-easy, which ask
  for no second factor, refuse this VM by its address with a 418, which
  `make smoke` checks.
- **Proxmox's firewall is copied by hand.** Nothing on the VM may write to the
  host, so the host's file can lag `.env`. `make smoke` fails a lag that moves
  the Pi, the resolvers or the VM's address; a changed `ADMIN_SUBNET` shows as
  SSH refused.
- **Homarr answers its neighbours around nginx.** Its Next.js server on 3000
  and its websocket server on 3001 answer every container on `media_ingress`
  and `media_apps` directly, and its Redis on 6379 relies on protected mode
  to refuse them. Those containers, gluetun's namespace among them, meet no
  forward auth on the way: they reach what Homarr answers with no session,
  which shows no board, since none is public, but lists apps and
  integrations by ID (AGENTS.md section 7).
- **Images come from their publishers.** Every tag is exact, and a pin is
  moved by a decision (`make check-tags` reports drift); a publisher that
  re-pushes a tag is trusted to have pushed what it says.
