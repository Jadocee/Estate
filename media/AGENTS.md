# AGENTS.md

Briefing for any LLM or engineer picking this project up. Read it before
changing anything. It records what exists and **why**, so that a decision
already argued through is not quietly reverted by a later change optimising
for something else. It follows the conventions of selfhost-gateway's
AGENTS.md, which this repository serves.

---

## 1. The goal

The media stack for one Proxmox VM on the LAN, behind the Raspberry Pi that
runs selfhost-gateway. The Pi terminates TLS, authenticates and routes; this
VM runs Jellyfin, the \*arr apps and their helpers.

The gateway's design assumes two things about the VM that only the VM can
enforce: that it answers the Pi and nothing else, and that its download side
has no path to the internet but a commercial VPN. Both are enforced here,
each twice.

### Definition of done

- [x] Jellyfin, qBittorrent, Prowlarr, Sonarr, Radarr, and the old stack's
      optional services, each behind a Compose profile
- [x] Download side confined to gluetun's namespace; DNS through the tunnel
- [x] A second kill switch in the VM's own firewall, outside gluetun
- [x] Published ports admitted from the Pi only, filtered in `forward`, and
      from no container
- [x] Declared networks with pinned bridge names; undeclared bridges dropped
- [x] \*arr authentication pinned from `.env`, not left to their UIs
- [x] One-filesystem layout for hardlinks, refused when split
- [x] Secrets generated once and never replaced over state bound to them
- [x] Namespace repair after a gluetun restart, on a host timer
- [x] Nightly consistent backup, weekly non-destructive restore drill
- [x] `validate.sh` and `smoke.sh`, each check seen to fail (section 8)
- [x] Jellyfin signs in through the gateway's Authentik, second factor and all:
      the SSO plugin pinned by SHA-256, groups for access and administration,
      Quick Connect for televisions and phones, tested end to end (section 8)
- [x] Intro Skipper's skip prompts for intros and credits, from a plugin
      pinned by SHA-256 whose build validate.sh ties to the Jellyfin pin
- [x] Jellyfin transcodes on an NVIDIA card passed through, a GTX 1070 Ti,
      each codec proven on the card before Jellyfin is told of it; run
      against a stand-in card, not the card itself (section 7)
- [x] Homarr, the household's dashboard, signing in through Authentik alone,
      declared by `homarr.sh` and checked daily; its image's own packaging
      not run here (section 7)
- [x] The household's banner atop every Homarr board, uploaded, drawn and
      checked by `homarr.sh`; run on stand-ins for v2.4.0 and v2.6.0 and on
      Docker Hub's copies of v2.9.1, v2.10.0 and v2.10.1, and read, not run, at
      v2.7.0 and v2.8.2 (section 8)

---

## 2. Architecture

```
Pi (PI_LAN_IP) ──► VM_MEDIA_HOST:<port> ──► table inet media, forward
                                              │ DNAT'd from @pi: accept
                                              │ anything else from LAN_IF: drop
                                              │ any other DNAT'd, a container's: drop
      ┌───────────────────────────────────────┼──────────────────────────┐
      ▼                                       ▼                          ▼
 gluetun (media_vpn + media_apps)       media_direct                media_ingress
 └ namespace: qbittorrent prowlarr      jellyfin seerr              jellystat homarr
   flaresolverr sonarr radarr lidarr    profilarr tdarr             qui dozzle-agent
   bookshelf bazarr autobrr dispatcharr
      │                                       │                          │
      ▼ UDP VPN_ENDPOINT_PORT only            ▼ internet, DNS_SERVERS,   ✗ no egress but Homarr
   the provider                            Jellyfin to the Pi's 443        to the Pi's 443
                                           (nothing else at home)

 media_apps (internal): every service by name but tdarr, jellystat-db, config-render and the
   Dozzle agent and its socket proxy.
 media_db (internal): jellystat and jellystat-db, its Postgres.
 no network: config-render, and dozzle-socket-proxy, the agent's Docker on a Unix socket.
```

| Network | Bridge | Internal | Egress the firewall allows |
|---|---|---|---|
| `media_vpn` | `media-vpn` | no | the tunnel's UDP to a public address, nothing else |
| `media_direct` | `media-direct` | no | the internet; DNS to `DNS_SERVERS`; Jellyfin to the Pi's 443, for Authentik |
| `media_ingress` | `media-ingress` | no | none but Homarr's to the Pi's 443, for Authentik: it exists so a container can publish a port, Homarr's, Jellystat's, qui's and Dozzle's agent's |
| `media_apps` | `media-apps` | yes | none |
| `media_db` | `media-db` | yes | none |
| `bridge`, Docker's default | `docker0` | no | DNS to `DNS_SERVERS` and the internet, for an ad hoc `docker run`; no container, nothing else at home |

---

## 3. Invariants - do not break these

1. **Every published port binds to `VM_MEDIA_HOST`**, and only the forward
   chain decides who reaches it. `validate.sh` fails a port on any other
   address, and a `VM_MEDIA_HOST` that is not private or is unspecified,
   loopback, link-local or reserved, such as `0.0.0.0`.
2. **A published port is filtered in `forward`, never in `input`.** Docker
   DNATs it before routing, so it never reaches `input`: a rule there reads as
   protection and enforces nothing. This is the gateway's invariant 11, and
   the reason its old `vms/media` template needed a forward chain. After the
   Pi's accept and the LAN's drop, the chain drops every other DNAT'd
   connection, unconditionally and before anything else accepts: a container
   that opens a port at the VM's own address is DNAT'd and forwarded from its
   bridge like the Pi's, and Docker accepts it from any bridge, round the
   gateway's forward authentication. No service reaches another that way:
   each is given the other's name (docs/03-services.md). `firewall.sh`
   refuses to keep a ruleset without that drop below the Pi's accept,
   `validate.sh` fails it missing, narrowed, ahead of the Pi's accept, or
   behind any accept but one of replies alone and the `LAN_IF` rules, and
   `smoke.sh` fails a container on any network with a way out, or on
   `docker0`, that opens a published port.
3. **Anything that talks to indexers, trackers or providers joins gluetun's
   namespace** (`network_mode: service:gluetun`), depends on gluetun healthy
   with `restart: true`, and has an alias on gluetun's `media_apps` endpoint.
   `validate.sh` checks all three, that the members are exactly the services
   `MEDIA_TUNNELLED` in `scripts/lib.sh` names, so a service taken out of the
   namespace fails rather than dropping out of the check, and that no service
   outside it has an alias there; `smoke.sh` fails one running outside it.
4. **No resolver outside the tunnel for the namespace.** `DNS_SERVER` on,
   `DNS_UPSTREAM_RESOLVER_TYPE: dot`, and no `FIREWALL_OUTBOUND_SUBNETS` entry
   that is the Pi or a `DNS_SERVERS` address.
5. **Networks are external, declared once** in `MEDIA_NETWORKS` in
   `scripts/lib.sh`, with the bridge names the firewall template names.
   Every service declares its networks or its `network_mode`; Compose's
   project default network is an undeclared bridge, and is dropped.
6. **`userland-proxy: false`**, merged into `daemon.json` by `host-prep.sh`,
   which sets its own five keys whole, keeps every other key the owner set,
   and refuses a file it cannot read as one JSON object or that names a key
   twice (section 5). With the userland proxy, a connection can arrive from
   the bridge's address instead of the Pi's, and the one accept in the
   forward chain stops matching - or, worse, matches everything if someone
   "fixes" it by admitting the bridge.
7. **The \*arrs' authentication comes from `.env`**: `<APP>__AUTH__METHOD:
   Forms` and `<APP>__AUTH__REQUIRED: Enabled`. Never
   `DisabledForLocalAddresses` and never `External` (section 5).
8. **`.env` is never committed, never archived in plaintext**, and holds
   plain `KEY=value` lines only; `load_env` parses it literally, never by
   sourcing it. With `BACKUP_AGE_RECIPIENT` set, every archive carries it
   encrypted, and `validate.sh` checks the recipient's checksum; a night age
   refuses the recipient writes the archive with the variable names alone,
   and `backup.sh` fails it.
9. **Never `nft flush ruleset`.** Docker's rules are in tables of their own.
   `firewall.sh` replaces `table inet media` and nothing else, and restores
   only that table on revert. `validate.sh` reads the rendered file's
   statements as nft's scanner does and fails any but `table inet media`,
   `delete table inet media` and then the table, and fails any table nft
   makes of the file beside this one: a flush, or a delete of another table,
   leaves nothing nft lists.
10. **A check must be able to fail.** Every check in `validate.sh` and
    `smoke.sh` was made to fail on purpose (section 8), but the ping of
    `ff02::1` with table inet media loaded, which section 7, item 31,
    records as read and not run. A check that cannot run says so and does
    not count as a pass.
11. **Proxmox's firewall around the VM drops by default both ways, ends each
    way in a drop of its own, and lists the internet it grants**, rendered
    from `.env` by `proxmox_firewall` in `scripts/lib.sh` alone. `validate.sh`
    walks it, at the ports and protocols its rules name as well as a fixed
    set, from and to every address a rule names, at its edges and in its
    own family, IPv6 included, as well as a fixed few, a second time with
    both policies read as ACCEPT, and holds its internet to the complement
    of table inet media's private set; `smoke.sh` fails while the host does
    not enforce it (section 5).
12. **table inet media keeps its shape, which `validate.sh` reads** from the
    rendered template as nft lists it in a scratch namespace, where it is the
    only table the file makes (invariant 9). The input chain drops by policy
    and accepts nothing but replies, loopback, the listed ICMP, DHCP's
    answer, SSH on `LAN_IF` from `@ssh_from`, which holds the Pi and
    `ADMIN_SUBNET` alone, and ICMPv6 echo replies on `LAN_IF`, ahead of its
    first drop, without which `smoke.sh`'s IPv6 check could never fail. The
    forward chain accepts the Pi's DNAT'd connections, `@pi` being
    `PI_LAN_IP` alone, then drops everything else from `LAN_IF`, then every
    other DNAT'd connection (invariant 2), with no accept ahead of either
    drop that could take what it drops. What each declared bridge and
    `docker0` sends out of `LAN_IF` ends in a drop, of every private address
    from `media_direct` and `docker0` and of everything from the rest, with
    nothing accepted ahead of it but its network's class (section 2): from
    `media_vpn` the tunnel's UDP to a public address on
    `VPN_ENDPOINT_PORT`; from `media_direct` DNS to `@resolvers`, which is
    `DNS_SERVERS`, the internet and the Pi's 443; from `media_ingress` the
    Pi's 443; from `docker0` DNS and the internet. An exception to the Pi's
    443 names its sources as plain addresses, which the invariants then tie
    to the services that fix them. `@private` is exactly the reserved ranges
    `proxmox_firewall` leaves out of the internet. What `docker0` sends
    anywhere but `LAN_IF` is dropped. Both undeclared-bridge drops name
    exactly `LAN_IF` and the five bridges, with nothing ahead that hands an
    undeclared bridge the LAN, or it or `docker0` anything new but the Pi's.
    No chain but these two, no jump, goto, queue or verdict map, and no
    named set of interfaces, none of which this reads; a network
    `MEDIA_NETWORKS` adds fails until this check gives it a class.
    `firewall.sh --check` compares the loaded table with whatever the
    template says, and `smoke.sh` cannot see the LAN's side from the VM, so
    without this an edit that let the LAN or SSH in would pass every check
    here and meet Proxmox's firewall alone.

---

## 4. Relationship to the gateway

This repository was `vms/media/` inside selfhost-gateway until it outgrew it;
the gateway now points here, as it does to `selfhost-gateway-failover` for the
standby, and compares what it must agree with from its own `validate.sh` when
this checkout sits beside it (`MEDIA_REPO`, default `../selfhost-media`).

The contract, all of it:

- `VM_MEDIA_HOST`, `PI_LAN_IP`, `ADMIN_SUBNET` and `DOMAIN` mean the same
  thing in both `.env` files, and the gateway's `MEDIA_PROFILES` is this
  `.env`'s `COMPOSE_PROFILES`, so its Uptime Kuma watches the optional
  services that run here and no others. The gateway's `validate.sh` fails
  when either differs.
- Each port the gateway routes to - 8096, 8080, 9696, 8989, 7878, 8686, 8787,
  6767, 7474, 9191, 5055, 3000, 6868, 8265, 7575 - is published here on
  `VM_MEDIA_HOST`. The gateway's `validate.sh` checks that against
  `stacks/*.yaml`.
- Each Uptime Kuma monitor the gateway keeps of this VM is keyed by a
  Compose service's name here, waits for the profile that service runs
  under, asks a port that service publishes, or the one whose network it
  shares, and asks the path its healthcheck here asks. The gateway's
  `validate.sh` compares each with `stacks/*.yaml`, and fails one that
  differs.
- The gateway drops WireGuard peers' traffic to `VM_MEDIA_HOST` on every
  port, SSH included, as to every private address, because from here a peer
  is indistinguishable from Traefik (section 5). A peer reaches the stack
  through Traefik alone.
- `DOMAIN` is the gateway's private zone, published nowhere. The gateway
  publishes nothing to the internet but WireGuard, so every URL in these docs
  works on the LAN or through the tunnel only.
- The Pi answers every LAN host on 80, and its Squid refuses every
  destination at home (the gateway's `internal_dst`). `smoke.sh` proves
  Proxmox's firewall around this VM by the first, the Pi's 80 timing out for
  this VM alone, and that firewall grants the VM 3128 on the strength of the
  second. The gateway's `validate.sh` requires the LAN to reach 80, 443 and
  3128 on the Pi.
- The gateway's recovery tools, Traefik's dashboard, AdGuard and wg-easy,
  answer the LAN with no second factor, and refuse `VM_MEDIA_HOST` by its
  address: its `recovery-refused` answers 418 at `traefik.`, `dns.` and
  `vpn.${DOMAIN}`, which `smoke.sh` checks from here. The gateway's
  `validate.sh` holds the refusal to the VMs' three addresses,
  `VM_MEDIA_HOST`, `VM_APPS_HOST` and `VM_PERSONAL_HOST`.
- Authentik is at `https://auth.${DOMAIN}`, on `chain-identity`, which admits
  `VM_MEDIA_HOST` as a LAN address: Jellyfin's and Homarr's code exchanges
  arrive from there. The gateway requires a second factor on every Authentik login; this
  repository relies on it and does not repeat it.
- Jellyfin's OpenID client is the gateway's: its
  `config/static/authentik/blueprints/access.yaml` declares the client ID,
  the redirect URI and the two groups, and `JELLYFIN_SSO_CLIENT_SECRET` here is
  its `JELLYFIN_OIDC_CLIENT_SECRET`. People join those groups by its
  `make invite`, never by an account made here. The gateway's `validate.sh`
  compares the ID, the secret and the group names with this `.env`.
- Jellyfin knows a single-sign-on account as `sso-<username>`: the gateway's
  Jellyfin profile scope prefixes `preferred_username`, which the plugin reads
  (`defaultUsernameClaim`), so no username an invitee chooses lands on a local
  account. In return, no local Jellyfin account here may be named `sso-`
  anything, ignoring case; `jellyfin-sso.sh --check` fails one (section 5).
- Homarr's OpenID client is the gateway's too: its `access.yaml` declares
  the client ID `homarr`, the redirect URI
  `https://mediahub.${DOMAIN}/api/auth/callback/oidc` and the two groups
  the client admits, `jellyfin-users` and `gateway-admins`, and
  `HOMARR_SSO_CLIENT_SECRET` here is its `HOMARR_OIDC_CLIENT_SECRET`. The
  gateway's `validate.sh` compares the ID, the secret, the issuer's slug and
  the groups `config/static/homarr/dashboard.yaml` declares with what its
  blueprint admits. The route, `mediahub.${DOMAIN}`, is on
  `chain-household`, so every request has passed Authentik before it
  arrives, and Homarr's sign-out sends the browser to the outpost's
  `sign_out` there, `AUTH_LOGOUT_REDIRECT_URL`, which the gateway's
  `validate.sh` holds to the host of that redirect URI.
- Dozzle's agent, with `logs` on, is dialled by the gateway's Dozzle at
  `VM_MEDIA_HOST:7007`, which its `DOZZLE_REMOTE_AGENTS` names while its
  `MEDIA_PROFILES` names `logs`, and is watched by a port monitor keyed
  `dozzle-agent`. Its pair is the gateway's, made by its
  `scripts/dozzle-pair.sh`: `DOZZLE_AGENT_CERT` and `DOZZLE_AGENT_KEY` here
  are its own, copied. It runs the gateway's Dozzle release. 7007 is no
  route, so the port list above leaves it out; the gateway's `validate.sh`
  holds it to `DOZZLE_REMOTE_AGENTS` instead, and compares the pair, the
  release and the monitor, and its `make smoke` asks the agent with the pair.

---

## 5. Decisions already made - do not silently revert

| Decision | Rationale | What a naive change would break |
|---|---|---|
| A **VM**, not an LXC container or the Proxmox host | The VM's kernel owns its nftables table and its Docker daemon, so neither can touch the hypervisor or another guest, and "an ordinary LAN host that answers the Pi" is literally true | Docker in an LXC shares the host's kernel and nftables; on the host itself, a firewall mistake reaches every guest |
| **Proxmox's firewall around the VM**, printed by `make proxmox-firewall` and written to `/etc/pve/firewall/<vmid>.fw` by hand: in, the Pi and `ADMIN_SUBNET`'s SSH and ping; out, `DNS_SERVERS`' 53, the Pi's 443 and 3128, and the public IPv4 internet as listed ranges; no IPv6, no DHCP, and no address or MAC but the VM's own; both policies drop, and each way ends in a drop of its own | Root on the VM can rewrite table inet media and Docker's rules, and nothing else stood between it and the LAN. Proxmox enforces this one at the VM's network device, out of its reach, so a compromised Jellyfin or Seerr that escapes its container lands with about a DMZ host's reach. Chosen with the user on 2026-10-06 over moving the VM onto the DMZ's VLAN, which would route every download through the Pi's one port, need VLAN tagging on Proxmox and the switch, and re-address the VM in both repositories. pve-firewall 6.0.6, run on the file (section 8), skips a rule line it cannot parse and reads an option line it cannot parse as the default, which for `policy_out` is ACCEPT; its daemon logs neither, and `pve-firewall compile` names both. So the internet is listed, not granted as "everything but home", and a lost rule takes reach away and never grants it; and the closing drops decide every flow the rules above leave, so a lost policy changes nothing. Nothing here writes it to the host: a VM that could write the host's configuration could unwrite it. From 2026-10-10 the walk visits every address an IN rule names, at its edges, as a sender and as where it sends, and every IPv6 block a rule names, each in its own family: an accept keyed on one LAN host, on one host inside `ADMIN_SUBNET`, on the LAN's broadcast, on an IPv6 host, or on 192.168.0.50 written as `::c0a8:32` each passed it before and fails now (section 8); it walks some 3,400 flows, where it walked 1,764. Ported from selfhost-personal | A drop of the private ranges ahead of an accept-all hands the LAN back the moment Proxmox skips the drop; `policy_out: ACCEPT` passes IPv6 link-local to every device in the house, and without the closing drops so does `policy_out: ACCPT`, which opened 472 flows in Proxmox's own simulator; DHCP on lets a root VM starve the router's pool; another grant to the Pi opens that service to a root VM; a value typed on the host rather than printed from `.env` drifts unseen |
| The VM's network device carries **VLAN Tag 1** | Proxmox's firewall judges what the VM sends untagged. On the gateway's VLAN-aware `vmbr0` a device with no tag is a trunk for VLANs 2-4094 as well as 1 (pve-common `src/PVE/Network.pm` L265-301 at defd246f), so root on the VM could open a sub-interface on the DMZ's VLAN and reach its hosts at layer 2, and the firewall would not stand in the way: its ebtables chain for the port checks a tagged frame's source MAC and then accepts it, and its iptables rules never see one (pve-firewall `src/PVE/Firewall.pm` L4918-4958 and L2082-2083 at 9480dd17, read, not run). Tag 1 confines the port to VLAN 1, untagged, with nothing the VM sends or receives changed (section 8). Found on 2026-10-07, while the gateway's IoT segment was planned; the gateway's AGENTS.md section 5 has the whole derivation | Clearing the tag, as section 1 said until then, hands a compromised VM the DMZ's VLAN past both Proxmox's firewall and the Pi, and nothing on the VM sees it: the host's `bridge -c vlan show` is the only check (docs/01-proxmox.md, section 6). On a bridge that is not VLAN-aware a tag sends the VM's traffic tagged instead, so it belongs on the gateway's `vmbr0` alone |
| **One commercial tunnel**, gluetun, as a **namespace** | A member has no interface of its own, so no setting can route it around the tunnel. This is the gateway's decision, kept | A VPN client beside the containers, or per-container proxies, each is a misconfiguration away from the home address |
| **A second kill switch in the VM firewall**: `media-vpn` may send the tunnel's UDP to a public address and nothing else | gluetun's firewall lives in the container that holds `NET_ADMIN`; a compromised or misconfigured gluetun could flush it. Tested with gluetun's rules flushed and its tunnel rule deleted: nothing left the bridge (section 8). It filters `media-vpn` alone, so `validate.sh` refuses gluetun on any network but `media_vpn` that is not internal | Removing it leaves one layer, inside the component with the most privilege. Widening it to "any UDP" lets DNS out |
| `VPN_ENDPOINT_PORT` is a **separate variable** from `WIREGUARD_ENDPOINT_PORT` | gluetun v3.41.3 refuses `WIREGUARD_ENDPOINT_PORT` for ProtonVPN, NordVPN, Surfshark and FastestVPN (`wireguardselection.go`), yet the firewall needs the port for every provider. `validate.sh` requires them equal when both are set, and refuses 53 and 853, as `firewall.sh` does before it renders the ruleset; it reads the provider's name in lower case, as gluetun does (`settings/provider.go`), so `ProtonVPN` is refused the port as `protonvpn` is | One variable would either break those providers or leave the firewall guessing |
| **DNS through the tunnel**, spelled `DNS_SERVER: "on"` and `DNS_UPSTREAM_RESOLVER_TYPE: dot` | The gateway's row says why: resolving at home while egressing through the provider reconstructs what the tunnel hides. At v3.41.3 `DOT` is only a retro alias for `DNS_SERVER` (`settings/dns.go`), and the upstream type is its own switch | Setting `DOT` works today and stops working when the alias goes; `validate.sh` refuses it |
| **No outbound exception for the Pi** | The gateway's `vms/media` allowed `PI_LAN_IP/32` out of the namespace. With it, anything in the namespace that asks Docker's resolver - which forwards to the VM's resolvers, the Pi's AdGuard - has a DNS path outside the tunnel, the exact leak the gateway's DNS row exists to prevent. Nothing needs it: siblings are reached over shared Docker networks, which gluetun admits by itself (`firewall/enable.go`, `localNetworks`), and the Pi reaches the namespace through published ports, whose replies gluetun routes back out by source (`routing/inbound.go`) | Re-adding it "so the UIs load" fixes nothing - they load without it - and opens the resolver path |
| gluetun's **control server on loopback, with a role file** | With no role file, v3.41.3 applies a built-in role with `auth = "none"` to sixteen routes, `PUT /v1/vpn/status` among them, on `:8000` - every container on `media_apps` could stop the tunnel or read its exit address (`middlewares/auth/settings.go`). Defining any role removes that default. `HTTP_CONTROL_SERVER_AUTH_DEFAULT_ROLE`, `{}` unless set, would give a role of its own every route the file leaves out (`SetDefaultRole`). `validate.sh` requires the address, `HTTP_CONTROL_SERVER_AUTH_CONFIG_FILEPATH` naming `/gluetun-auth/config.toml`, that path mounted read-only from `config/static/gluetun/auth.toml`, the file to define one role, `auth = "none"` for `GET /v1/version` alone, and no default role but `{}` | Deleting `auth.toml` "because nothing uses the control server" restores the anonymous role; binding `:8000` again exposes it. So does unsetting the file's path: gluetun then reads `/gluetun/auth/config.toml`, in its own writable tree, and finding no file there applies the anonymous role (`server.go`, `setupAuthMiddleware`); and a default role opens every route the file does not name |
| **gluetun post-rules** refuse 5432, 5656, 6379, 8001 and 8191 except on loopback | gluetun admits its Docker networks on every port. Dispatcharr's all-in-one Postgres listens on every interface with `md5` (`docker/init/02-postgres.sh`) and a default password of `secret` (`docker/entrypoint.sh`), its Redis and backends likewise, and FlareSolverr is an unauthenticated browser. Their only clients are on loopback | Without them, any container on `media_apps` could try Dispatcharr's database or borrow FlareSolverr to fetch through the tunnel |
| `DISPATCHARR_DB_PASSWORD` **generated** | The same Postgres takes its password once, at initdb, and the image's default is public: `POSTGRES_PASSWORD:-secret` in `docker/entrypoint.sh`. Observed with it set: `secret` refused over TCP from `media_apps`, the generated one accepted | Leaving it unset keeps `secret` for a database every member of the namespace can reach on loopback |
| **Dispatcharr 0.33.0**, pinned by tag; its digest when chosen was `sha256:96bc548978c68e684677da7895692eeeefb7f0b2edfa38311dac2b702c61d236`, GHCR's and Docker Hub's `0.33.0` alike, not the dated builds Docker Hub carries beside it | Its newest release, a day old when chosen, read at its tag, commit c52bf87a. It is 0.31.0's base layers with the application above them, so the same Postgres 17, Redis and Python, and the bundled database needs no upgrade; its five migrations each have a reverse. What this stack relies on holds at that tag: the password default and the migration under `set -e` (`docker/entrypoint.sh`), md5 on every interface (`docker/init/02-postgres.sh`), the servers' binds (`docker/uwsgi.ini`) and `/data/recordings` (`apps/channels/tasks.py`). Run under the stack's definition without `NET_RAW`, fresh and over 0.31.0's database, with `backup.sh`'s dump and `restore.sh`'s load (section 8). 0.33.0, released on 2026-10-24, replaced it that day, read at its tag, commit 2fa13a6: 122 commits, Django 6.0.9 and Django REST framework 3.18.3 for their security fixes, failed API-key and XC sign-ins limited per client address, and every view without a permission of its own held to administrators; seven migrations, each with a reverse. Its entrypoint only passes two more optional keys on, and `docker/init`, `uwsgi.ini`, the client-address code that reads `DISPATCHARR_TRUSTED_PROXIES` (`dispatcharr/utils.py`) and `/data/recordings` are as they were. Run the same way, over 0.32.0's database and fresh; a 0.32.0 dump does not load over it (section 7, item 42; section 8) | Turning on its Reverse Proxy Auth, new in 0.32.0 and off by default: with `DISPATCHARR_TRUSTED_PROXIES` naming the Pi, it signs in whoever the configured header names on any request from the Pi (`dispatcharr/utils.py`, `proxy_auth_identity`), so anything on the Pi, or anyone whose copy of the header the gateway passes on, is any user. Going back to 0.32.0 needs 0.33.0 to reverse its migrations first, or `make backup` from before the move, restored under 0.32.0's pin (section 7, item 42); read, not run |
| Published ports admitted by **`ct status dnat` from `@pi`**, not by a port list, **and every other DNAT'd connection dropped** after the LAN's | Every published port is covered, including one added later; there is nothing to keep in step. The gateway's old template listed five ports. A container that opens a port at `VM_MEDIA_HOST` is DNAT'd too, and forwarded from its own bridge to the app's, where Docker accepts it from any bridge: on Docker 29.8.2 a container on one user-defined bridge opened a port another published, Docker's `DOCKER` chain accepting it from every interface but the app's own bridge, and in scratch namespaces with the rendered template and Docker's NAT written by hand, Jellyfin's address opened Homarr's 7575, Homarr's opened Jellyfin's 8096 and Sonarr's 8989 through gluetun, and `docker0` both, round the gateway's forward authentication (section 8). selfhost-personal measured the same on its own VM's design and closed it on 2026-10-09. So once the Pi's connections are accepted and the rest of the LAN's dropped, `ct status dnat counter drop` takes what is left, `docker0`'s included. Nothing here needs a published port from inside: every service is given another's name on `media_apps`, or loopback in gluetun's namespace, which the stack files, the templates, `dashboard.yaml` and docs/02-install.md use throughout and docs/03-services.md now lists whole, Profilarr and autobrr included; the VM's own connections - `smoke.sh`, `homarr.sh`, `jellyfin-sso.sh`, the healthchecks - never cross the forward chain. `firewall.sh` refuses to keep a ruleset without the drop below the Pi's accept, unconditional, with nothing but its counter before the verdict; `validate.sh` fails it missing, narrowed by an interface, a connection state or a source, ahead of the Pi's accept, where it would take the Pi's connections too, or behind any accept but one of replies and the LAN's; `smoke.sh` probes every published port from each network with a way out, and from `docker0`. Decided on 2026-10-10 | A port list drifts, and the drift is a port open to the LAN; without the drop, a compromised container reaches every other app without Authentik; a service given `VM_MEDIA_HOST` and a port for another meets the drop, and is to be given the name |
| The \*arrs' **API keys and Forms authentication from `.env`** | Every request reaches the VM from `PI_LAN_IP`: Traefik's, whoever it proxies for, and every container's on the Pi after Docker's masquerade. `DisabledForLocalAddresses` would exempt all of them. The keys in `.env` also let Unpackerr, Decluttarr, Janitorr and Prowlarr be configured without copying them out of four UIs. Verified at Sonarr v4.0.20: `Sonarr:Auth` binds `ApiKey`, `Method` and `Required` (`Bootstrap.cs`, `ConfigFileProvider.cs`); the environment wins over the UI. `validate.sh` fails an \*arr that lacks any of the three, Bookshelf's under `READARR__` | Removing the variables hands the choice back to a UI setting that every peer satisfies |
| **Lidarr loads no plugin**: an empty, read-only tmpfs at `/config/plugins`, owned by `PUID` (2026-10-27) | From 3.1.6 Lidarr loads, at every start, any assembly under `/config/plugins/<owner>/<name>/`, and installs one from any GitHub repository's release on an `InstallPlugin` command, for whoever holds its API key or a session (`src/NzbDrone.Host/Bootstrap.cs`, `src/NzbDrone.Core/Plugins/InstallPluginService.cs` at v3.1.6.5079); nothing switches either off, and 3.1.0 had neither. The key is Homarr's, Unpackerr's and Decluttarr's too, and a plugin would run as Lidarr, with all of `DATA_ROOT` writable. Read-only, the folder takes nothing, as Lidarr's account or as root, and holds nothing to load; owned by `PUID`, the image's chown at start passes it by, where a root-owned one made it warn at every start. `validate.sh` fails the mount missing or writable. Run: healthy, its plugins and health empty, a write refused (section 8) | Removing the mount, or making it writable, lets anything holding `LIDARR_API_KEY` run code in Lidarr at its next restart, with the whole library writable |
| **The gateway drops WireGuard peers to `VM_MEDIA_HOST`**, SSH included | The VM cannot tell a peer from Traefik, so only the Pi can make peers go through `chain-admin`. Bazarr ships with no login, and Tdarr shipped with its own off until 3.00.00. `ssh_from` admits `PI_LAN_IP`, so a peer masqueraded to it would reach sshd with a key on a phone and no second factor; since 2026-10-06 the gateway drops peers to every private address and SSH with them (the gateway's AGENTS.md §5) | Without it, a peer reaches anything whose login is off, around Authentik, and this VM's sshd as the Pi |
| **Tdarr's `auth` on**, with `seededApiKey` and the node's `apiKey` from `TDARR_API_KEY` | Tdarr shipped with authentication off until 3.00.00 (2.95.01 wrote `"auth": false` into `Tdarr_Server_Config.json`); since then a new install starts with it on, and takes the first registration as its administrator. On, it keeps local bcrypt accounts, and its internal node is refused 401 without a key; with the shared key the node registers. Given the seeded key and no account, it makes `admin` as it starts, with the key as its password (`create_seeded_api_key` in `Tdarr_Server_Rust` at 3.01.00 and 3.03.00, `server/createSeededApiKey.js` before 3.00.00), which 2.91.01 did not, and so takes no registration from the first start. Observed at 2.95.01, 3.01.00 and 3.03.00: anonymous calls to the data API get 401, the key is accepted, `admin` signs in with it, and every registration is refused 403. Without the stack's environment, 3.01.00 wrote `"auth": true` and took a first registration (section 8) | Turning it off to "avoid a second login" leaves Tdarr open to every WireGuard peer until the gateway's rule is loaded, and to anything on the Pi after |
| **Tdarr 3.06.00**, pinned by tag; its digest when chosen was `sha256:0880fd036a4ac6ef8a2fef2a7b8ddedf5d0898c9ee1a495580356dc922f54d62`, GHCR's and Docker Hub's alike | 2.95.01 was its newest release, under an hour old when chosen. Tdarr is closed source: its server ships as JavaScript obfuscated anew at each build, its strings split afresh, and no changelog was within reach, so what changed was read from the images, 2.91.01 against 2.94.03 and 2.94.03 against 2.95.01. Each pair is built by the same steps on the same base layers, FFmpeg 7.1.4 and HandBrake 1.10.2 among them, with the same environment and the same 559 server modules. Of the init scripts only `01-setup-perms` changed, at 2.94.03, to chown the directories under `/app/Tdarr_Server` and `/app/Tdarr_Node` and not their files; at 2.95.01 the node's service waits rather than exits when the internal node is off, which here it is not; and the seeded `admin` of the row above came after 2.91.01, its module's logic and messages the same at 2.95.01. Run under the stack's definition without `NET_RAW`, fresh and over 2.94.03's tree (section 8). 3.01.00, released 2026-10-15, replaced it on 2026-10-17, the newest release then, after 2.96.01 and 3.00.00 of 2026-10-10. 3.00.00 made Tdarr's rewrite in Rust its only server and node (upstream's issue #1387): 2.95.01 carried both, and started whichever upstream's rollout named, NodeJS here, where it could not ask. No release notes were within reach but a third party's quote of 3.00.00's, that authentication is on by default for new installs and existing installs are unchanged. Read from the images against 2.95.01's: the same nine base layers, FFmpeg 7.1.4 and HandBrake 1.10.2 byte for byte, the same environment, entrypoint and ports; NodeJS's 559 server modules gone, and the Rust server, whose symbols name its functions, keeps 2.95.01's seeded `admin`, messages and all, and adds a key for the internal node, which here has its own. The init scripts gained a branch for a start as a user other than root, which this stack does not use, and now chown the directories of `node_modules` as well; each service applies `UMASK` itself, and one more build step gives group 0 the image's directories. Run under the stack's definition, fresh and over trees 2.95.01 had made on each engine, and 2.95.01 then ran again on what 3.01.00 had touched (section 8). 3.03.00, released 2026-10-26, replaced it on 2026-10-27, the newest release then, after 3.02.00 of 2026-10-25. Again no notes were within reach, and the images were read against 3.01.00's: the same entrypoint, ports and environment, the base's first eight layers identical, and the init scripts, services and accounts byte for byte. The build now installs its packages from an Ubuntu snapshot taken two weeks before the build day and upgrades them, so 160 of its 715 packages moved, OpenSSL, curl, glibc, systemd and Python among them, with Node.js 24.22.1, mkvtoolnix 102.0 and the Intel media stack newer; jellyfin-ffmpeg7 and HandBrake are the same. The Rust server gained one function and swapped another, 1,080 in 90 modules, `create_seeded_api_key` and its messages unchanged; the node changed a handful, in its configuration, path translation and version check. Run under the stack's definition, fresh and over 3.01.00's tree (section 8). 3.04.00, released 2026-10-27, replaced it on 2026-10-30, the newest release then. Again no notes were within reach, and the images were read against 3.03.00's: built by the same steps, their arguments differing in the version and dates alone; the base's first eight layers, the init scripts, services and accounts identical; the package snapshot a day later, moving five packages, libX11's security update among them. The Rust server and node define the same functions by name, on the same toolchain, many rebuilt, `create_seeded_api_key`'s the same size and its messages unchanged; the plugin runner's and scanners' scripts and the bundled pnpm changed. Run under the stack's definition, fresh and over 3.03.00's tree (section 8). 3.05.00, of 2026-11-02, replaced it on 2026-11-03, and again no notes were within reach; the images were read against 3.04.00's: the same 715 packages at the same versions. The Rust server gains some 240 functions, mostly a statistics engine with a SQL store of its own, new API endpoints and the duplicate finder's passes by metadata and by checksum, and loses some 90; `create_seeded_api_key`'s functions are the same size and its messages unchanged, and the sign-in's timing guard and the bind and dual-stack options are in both. The node changes a dozen functions. Run under the stack's definition, fresh and over 3.04.00's tree (section 8). 3.06.00, of 2026-11-03, replaced it on 2026-11-06, and again no notes were within reach; the images were read against 3.05.00's: the same environment, entrypoint and ports, the first nine of 17 layers alike, the same 715 packages at the same versions, and the init scripts, services and everything outside `/app` byte for byte. The Rust server gains some 70 functions and loses some 50, in its statistics cache and requests, the node relay, the plugin registry, external sign-on and its endpoints; the node defines the same 525. `create_seeded_api_key`'s functions are the same size, and every message of its this stack reads is in both. The page still asks jsDelivr for monaco-editor 0.36.1. Run under the stack's definition, fresh and over 3.05.00's tree (section 8) | Moving the pin unread: no changelog says what a release changes, and one can change how Tdarr signs people in, as 2.94.03 did |
| **Tdarr 3.06.00, rebuilt here without jsDelivr**: `media-tdarr:3.06.00`, from `images/tdarr` over `ghcr.io/haveagitgat/tdarr:3.06.00`, with Monaco served by Tdarr at `/monaco/vs` | Tdarr's plugin and flow pages open Monaco, its code editor, through `@monaco-editor/loader`, whose default asks `cdn.jsdelivr.net` for monaco-editor 0.36.1 (`static/js/main.ecfb22de.js` at 3.06.00, the server's page and the node's copy alike), and the image holds no copy of it. No browser here reaches jsDelivr, so the editor would not open. The image is upstream's with that one address made `/monaco/vs`, and `min/vs` of monaco-editor 0.36.1 (MIT, 12 MB), fetched from the npm registry against its sha256, in both public folders; the build fails if a page asks jsDelivr for anything else or another release. Tdarr answers its files as JavaScript, CSS and so on, which the gateway's `nosniff` requires. Run on 2026-11-03, and at 3.06.00 on 2026-11-06 (section 8) | Pulling upstream's image again sends every admin who opens the editor to jsDelivr, or leaves it empty; a Monaco other than the one the page asks for fails the build. `validate.sh` holds the tag to the Dockerfile's, `pull_policy` to never and each `ADD` to the npm registry's monaco-editor with a sha256 |
| **Bazarr 1.6.2, rebuilt here without jsDelivr**: `media-bazarr:1.6.2`, from `images/bazarr` over `ghcr.io/linuxserver/bazarr:1.6.2`, its announcements asked of GitHub | Every six hours Bazarr fetches its announcements from `cdn.jsdelivr.net/gh/morpheus65535/bazarr-binaries@latest`, and only on a failure the same file from GitHub's raw host (`bazarr/app/announcements.py` and the scheduler at v1.6.2); nothing else of its code names jsDelivr, one comment aside. The image is upstream's with the fallback's address made the first, and its log line for a failure naming GitHub; it fetches nothing to build | Pulling upstream's image again has Bazarr ask jsDelivr four times a day. `validate.sh` holds the tag to the Dockerfile's, `pull_policy` to never and the Dockerfile to no `ADD` at all |
| **Bazarr's login is the operator's to set, and `make smoke` fails until it is**: the check fails while Bazarr's page at `/` carries its API key to an anonymous request | Bazarr 1.6.2 ships with no login (`auth.type` null), and with none writes its key into the page it serves anyone; with Form or Basic, only into a signed-in session's (`bazarr/app/ui.py`, `catch_all`). Its API takes the key alone whatever the login (`api/utils.py`, `authenticate`), so an anonymous API call cannot tell the two apart. Observed on its image (section 8). The check also looks for the key from `.env`, should the name the page gives it change. Under Basic, `/` answers 401, so Bazarr's healthcheck takes 401 as well as 200, as the check does | Seeding a login into Bazarr's `config.yaml` before its first start, as qBittorrent's account is: Bazarr keeps the password as an unsalted MD5 (`utilities/helper.py`, `check_credentials`), and it would put one more password in `.env`. Probing Bazarr's API anonymously: it answers 401 with no login at all. A healthcheck that takes 200 alone, as `curl -f` does, holds Bazarr unhealthy under Basic, and with it the stack step's `up --wait` and `make smoke` |
| **Five networks, four egress classes** | Each container gets the least that works: tunnel, internet-only, none, internal. `media_ingress` exists because a container must sit on a non-internal network to publish a port, and Jellystat and qui need to publish and nothing more; Homarr publishes there too, and reaches nothing but the Pi's 443, by the one exception its own row records | Putting everything on one network gives every container the egress of the most demanding one |
| **Direct egress reaches no LAN address** but `DNS_SERVERS` | The most exposed services - Jellyfin, Seerr - then cannot reach the NAS, the router, Proxmox or the Pi's recovery tools | Allowing the LAN "for convenience" makes a compromised Jellyfin a foothold on the whole house |
| **`docker0` held to `media_direct`'s rule, and to no container**: DNS to `DNS_SERVERS` and the public internet, never a private address, and nothing it sends but out of `LAN_IF` | Docker's default bridge carries what is not the stack's: an ad hoc `docker run`, for troubleshooting. The table accepted it whole both ways, so it was the one way out of the VM that only Proxmox's firewall held: in scratch namespaces with the rendered template, a container on a stand-in `docker0` opened the Pi's 22, 80, 443 and 3128, a television's 8080 and Homarr's own address, where one on `media_direct` opened none of them (section 8). Now `iifname docker0 oifname LAN_IF` accepts DNS to `@resolvers`, drops `@private` and accepts the rest, as `media_direct`'s rules do, with no exception to the Pi's 443, since nothing there signs in; all else it sends is dropped, so it reaches no container by address, and the undeclared-bridge drop of what is sent to a bridge takes new connections into it. Its DNAT'd connections were already the published-port drop's. The same run with the rule in place: the internet and the Pi's 53, and nothing else. selfhost-apps holds it the same way; selfhost-personal leaves the containers to Docker's own isolation. `validate.sh` holds it there (section 3, invariant 12). Not run on the VM. Decided on 2026-10-10 | Accepting `docker0` whole again hands a container started by hand every host in the house, Proxmox's firewall the one thing in its way; dropping it whole leaves a troubleshooting container no internet |
| Fixed addresses **outside each network's dynamic range** | The firewall's two address-keyed exceptions - Jellyfin's `172.30.1.96` on `media_direct` and Homarr's `172.30.2.75` on `media_ingress`, each to the Pi's 443 - must not fall to another container. `--ip-range` keeps Docker's own assignments in the upper half. `validate.sh` ties each fixed address to the firewall, as a whole address its template names, and each address in `172.30.0.0/16` the firewall names to a service that fixes it. It reads the second from nft's own listing of the rendered file, loaded in a scratch namespace, and takes what nft lists there as an address, a prefix or a range: `172.30.1.53/32`, `2887647541` and `0xac1e0135` are all `172.30.1.53`, and a prefix or a range counts address by address. It does not read a raw payload match, such as `@nh,96,32 0xac1e0135`, which nft lists as a bare integer; and a span holding the whole of `172.30.0.0/16`, as the private set's `172.16.0.0/12` does, singles out no container and is not compared, so a rule that opened the Pi to every container that way would pass it. Where nft cannot load the file there, it says the comparison was not made | A fixed address inside the range can be handed to the first container that starts; an exception left behind by a service that is gone passes to the next one fixed at its address |
| Bridges accepted **by name**; any other bridge dropped | Closes, for this VM, the `br-*` wildcard the gateway's old `vms/media` template carried; the gateway's AGENTS.md section 7.1 records it closed here. The networks are declared now, with their bridge names pinned | A `br-*` wildcard trusts whatever Docker creates next |
| **`firewall.sh --check` compares the live table**, loaded side by side in a scratch namespace, **and what the next boot loads**: `/etc/nftables.conf`, `nftables.service` enabled, and its drop-in | Comparing files reported a table with a rule deleted as correct, and a re-run then left the rule deleted - found by the mutation test in section 8. The live table and the file alone passed a disabled unit and a missing drop-in, which only the end of a kept apply writes, so an apply cut short after installing the file, or `systemctl disable nftables`, read as nothing to do until a reboot loaded no table. A run that finds only the unit or its drop-in missing writes them without asking for `keep`: the table in force and `/etc/nftables.conf` are already what `.env` renders. A stale `/etc/nftables.conf` beside a correct table is applied and kept like any other change, prompt and all | Reverting to a file comparison makes the check unable to see live drift; leaving the unit and the drop-in out of it passes a VM whose next boot opens every published port to the LAN |
| **`validate.sh` reads the firewall's shape**, and holds the rendered file to its one table | It judged only that the template parsed, and the invariants read only the addresses exceptions are keyed to, so an edit that let the LAN or SSH in met Proxmox's firewall alone: of 51 templates crafted against it, each a fresh copy with one change, 48 passed the `validate.sh` before this round - the input chain's policy accept, SSH from the whole LAN, the LAN's drop, the published-port drop and every way-out drop removed, `docker0` accepted whole, a second table and a `flush ruleset` among them. Each fails now, by its own line (section 8). It reads the table as nft lists it from a scratch load (section 3, invariant 12), each network held to its class in section 2; an exception to the Pi's 443 must name its sources as plain addresses, which the invariants tie to the services that fix them. The rendered file is read statement by statement, as nft's scanner reads it, since nft lists no trace of a flush or a delete, and the tables nft makes of it in an empty namespace are listed too. A jump, a goto, a queue, a verdict map, a third chain or a named set of interfaces fails rather than passing unread, and a network `MEDIA_NETWORKS` adds fails until the check gives it a class. Ported from selfhost-personal (its section 3, invariants 13 and 16), given media's classes. Decided on 2026-10-10 | Reading the syntax alone passes an edit that opens the LAN or SSH; reading only what nft lists passes a flush of Docker's tables |
| `nftables.service` **stops by deleting this table only** | Debian's unit stops with `nft flush ruleset`, which also empties Docker's tables: `systemctl restart nftables` would cut every container off until Docker restarted | Removing the drop-in turns a routine restart into an outage |
| **The input chain accepts ICMPv6 echo replies on `LAN_IF` ahead of `ct state invalid drop`** | `smoke.sh` proves that Proxmox passes no IPv6 by pinging `ff02::1`. Each host answers from its own address, which matches no connection conntrack keeps for a ping sent to a group, and conntrack starts none for an echo reply (`nf_conntrack_icmpv6_packet`, `net/netfilter/nf_conntrack_proto_icmpv6.c`), so every answer is invalid: dropped there, before any accept, the check could never fail on a VM with table inet media loaded. Its run on a kernel with IPv6 (section 8) judged the VM's traffic on a stand-in for Proxmox's bridge, with no table inet media in the VM's namespace, so it never met the drop. The kernel discards an echo reply no ping asked for, so the line opens nothing. Its IPv4 analogue ran against the rendered table in a scratch namespace: a broadcast echo heard no answer and a unicast one did; at this line's place, the analogue let the router, the Pi and a television answer; after the invalid drop, none (section 8). selfhost-apps, whose table was ported from this one, found it on 2026-10-09. `validate.sh` fails the line missing, after the first drop, folded into the chain's ICMPv6 set or widened past `LAN_IF`. Decided on 2026-10-10 | Folding it into the ICMPv6 set, which comes after the invalid drop, or deleting it as an unsolicited accept, leaves the IPv6 check passing whatever Proxmox does |
| **One HDD for this VM, with the archives on a partition of their own**: `DATA_ROOT` and `BACKUP_DEST` are two filesystems on the HDD passed whole to the VM. The host's other HDD is its owner's, and nothing here touches it; **no Proxmox-level backups** | The archives must not sit on the disk they protect, so they are on the HDD, while `CONFIG_ROOT` is on the SSD: either disk's loss is recovered from the other. They stay outside `DATA_ROOT` because the \*arrs mount it whole, and an archive holds every app's keys; and outside `CONFIG_ROOT`, which `backup.sh` archives whole, or each archive would hold every earlier one. `validate.sh` refuses `BACKUP_DEST` inside either. Proxmox's own backups would land on the SSD, in the host's small root filesystem, and a VM with a passed-through disk cannot be snapshotted, so a lost SSD is rebuilt from this repository and the newest archive (docs/01-proxmox.md, section 4). `backup.sh` stages there and `restore.sh` unpacks there, never in `/tmp`, which Debian 13 makes a tmpfs of half the VM's memory (systemd 257.13's `tmp.mount`, enabled by its package); what a run killed outright leaves there, the next run removes (next row) | `BACKUP_DEST` under `DATA_ROOT` lets every \*arr read every app's keys; on the SSD it dies with what it protects; scheduling Proxmox backups to `local` fills the host's root filesystem for a copy on the same disk; unpacking in `/tmp` fails the drill and the restore once an archive outgrows half the VM's memory, and holds it in RAM beside the stack until then |
| **The media VM has 6 GiB, pinned**, on a 16 GB host it shares with Proxmox, about 2 GiB, the personal VM, 3 GiB, and the apps VM, 2 GiB, both ballooning, and the DMZ's VMs, about 1 GiB each (2026-10-11; docs/01-proxmox.md, section 1) | The owner gave the host on 2026-10-11: a desktop PC with an AMD Ryzen 5 2600 (Zen+, 6 cores and 12 threads, AVX2, no AVX-512, no integrated graphics), the GTX 1070 Ti and 16 GB of DDR4, a little under 16 GiB to Linux. The sizing asked 14 GiB for the three LAN VMs, 15 with apps' `convert`, besides about 2 GiB for Proxmox and the DMZ's VMs: more than the host has. Passthrough pins this VM's memory, so it cannot balloon; the others may. 2 + 6 + 3 + 2 is 13 GiB before the DMZ, 14 with `convert`, and ballooning and KSM (`ksmtuned`) take back what the others leave unused as the DMZ's two bring it to 15 or 16. The core and the default profiles should idle well under 6 GiB, since Jellyfin transcodes on the card, not in memory: reckoned, not measured (section 7, item 38). 8 GiB was an allowance for Tdarr, Dispatcharr and transcoding on the CPU, which a 16 GB host cannot give, so `tdarr` and `iptv` wait for more memory (`.env.example` says so). The cheapest change in the whole system is 32 GB of DDR4, two 16 GB modules or two more 8 GB ones where the board has free slots, which gives this VM its 8 GiB back and the personal VM its 4 GiB, with room to spare. With `ext4` and LVM-thin, as the gateway's docs/08-proxmox.md section 3 sets up one disk, no ZFS cache competes for the rest. The 4 + 2 + 2 vCPUs of the LAN VMs, with the DMZ's, fit the 12 threads | 8 GiB again on this host: the guests' maxima pass its memory, and a pinned VM gives none back, so a start fails or the host's OOM killer chooses a guest. `tdarr` or `iptv` on 6 GiB: the VM's own OOM killer chooses a container |
| **This host boots on the GTX 1070 Ti**: `initcall_blacklist=sysfb_init` beside `iommu=pt` on its kernel command line, GRUB's editor the way back for one boot, the VM's **Start at boot** off until passthrough is proven, and the AMD firmware's settings by their usual names (2026-10-11; docs/01-proxmox.md, sections 1, 3 and 5) | The Ryzen 5 2600 has no integrated graphics, so the card the VM takes is the host's only display, and the firmware's framebuffer on it keeps part of the card's memory (`BAR 1: can't reserve`) unless the kernel leaves it alone: section 3's path for such a host is this host's. Its screen goes dark as the kernel starts, and its web UI and SSH, from `ADMIN_SUBNET`, are the way in. With both out of reach, the firmware still drives the card until the kernel starts, so `e` at the GRUB menu takes the parameter out for one boot, with a console and no passthrough; GRUB, since the root is `ext4`, not ZFS. Started by hand, a passthrough that misbehaves fails one start someone is watching, not every boot of a host whose screen is dark: proven means the host back from a reboot with the card on `vfio-pci`, `nvidia-smi` naming it in the VM and `make transcode` passing, as the gateway's docs/08-proxmox.md section 10 also asks. The firmware's names vary by board, and the docs say so: SVM Mode on, IOMMU Enabled rather than Auto (AMD CBS > NBIO Common Options on many boards), Above 4G Decoding on, CSM off so the card starts through its UEFI GOP, Restore on AC Power Loss: Power On, and the card in the top, CPU-attached x16 slot, where it normally has an IOMMU group of its own; on an AMD board its PCI address may not be the docs' `01:00`. The card decodes no AV1, which falls to this VM's four Zen+ threads, and a 4K stream may outrun them; direct play avoids it | **Start at boot** on before passthrough is proven: a failing passthrough at every boot, with no screen to show it. `initcall_blacklist=sysfb_init` left out: the card fails in the VM |
| **One lock for `backup.sh`, the drill and `restore.sh`**, `/run/selfhost-media/backup.lock`, taken before any working file is made; holding it, each removes what a run killed outright left in `BACKUP_DEST`, by name and a link as a link. A backup waits up to an hour for it and a drill half an hour; a restore refuses | A run ended by SIGKILL or a power cut runs no trap, and its `.staging-*`, a copy of `CONFIG_ROOT`, its `media-*.tar.gz.partial`, or a drill's or a restore's `.unpack-*`, a whole archive unpacked with every app's keys, stayed for good, each taking room every later night needs (section 8). While the lock is held none of them is a live run's: every process that inherited it holds it, so a `tar` outliving its killed script keeps the next run waiting until it exits. The timers can overlap: a backup still running at 04:40 on a Sunday meets the drill, and `Persistent=true` starts both within twenty minutes of the boot after a Sunday morning the VM was off (systemd.timer(5) at v257, with `RandomizedDelaySec`). Refused, a drill would fail and alert for nothing, and a backup would leave the night without an archive, for a drill or a person's backup that takes minutes; so each waits up to half its unit's `TimeoutStartSec`, saying so, then fails naming the lock, and a drill that waited takes the archive just written. A restore is a person's, who can run it again, and refuses at once: one queued behind another is never wanted. At its prompt it holds the lock too, its `.unpack-*` in place. Neither script runs the other, and a restore's checks run in its own process, so nothing waits on a lock it holds. Under `/run`, at 0700, as the gateway's `backup.sh` keeps its own: in `/run/lock` any account can make the file first and hold it. Where it cannot be made the run refuses, having written nothing | Sweeping without the lock removes a drill's `.unpack-*` from under it, or a backup's staging. A lock in `/run/lock`, or in a file another account can open, lets that account hold every backup off. A drill that refuses fails whenever the timers overlap; a restore that waits begins again, prompt and all, once the one it queued behind has finished; a wait past the unit's `TimeoutStartSec` ends in systemd's stop instead, which names no lock |
| **A drill or a restore makes `BACKUP_DEST`**, as `backup.sh` does | On a VM rebuilt from nothing, a restore or a drill of an archive fetched back comes before any backup, and both unpack beside the archives, in `BACKUP_DEST`, which only a backup made: `mktemp` failed, and nothing ran. On a scratch copy, the drill of a minimal archive into a `BACKUP_DEST` that did not exist failed at `mktemp` before and passed after (section 8). selfhost-apps found it on 2026-10-09. Decided on 2026-10-10 | Leaving it to `backup.sh` fails the rebuild's first restore before it starts |
| **A night whose recipient age refuses still writes its archive**, with `.env`'s variable names alone, and fails; `validate.sh` checks the recipient's checksum | `age -r` ran under `set -e`, so a recipient it refused - a character mistyped, the private key's line pasted - ended the run with every database snapshotted and nothing written: no archive that night, nor any night until someone noticed. Now the archive is written as with no recipient, and the run fails once it is, naming why, so the timer's alert fires and the night is kept. An age recipient is bech32, so `validate.sh` fails a mistyped character or a private key's line before the timer meets it, as selfhost-personal's does; an empty recipient stays allowed, and noted at each run. Run on copies of the tree with one SQLite database: a mistyped recipient left no archive before, and one with `env.names` and exit 1 after; a valid and an empty one as before (section 8). Decided on 2026-10-10 | Encrypting under `set -e` again turns a typo into nights without backups |
| The backup **copies plain files live**, and takes tar's exit 1 as a copy | Stopping the stack nightly would take Jellyfin and the downloads down for the length of the copy. A database read while it is written can restore to something that does not open, so SQLite goes through its backup API and Postgres through `pg_dump`; every other file is taken as tar finds it. GNU tar 1.35 exits 1 for a file that changed, shrank or went while it read the tree, and, as this backup runs it, for nothing else (`src/create.c`, `src/misc.c`; Debian 13's tar 1.35+dfsg-3.1 was observed doing the same). It archives the rest, and a file that shrank as what it had read, padded with zeros to the size it began with: a copy of no moment of that file, torn as a file rewritten in place at its own size is torn, and taken with the rest. `--warning=no-file-changed` hides the message and keeps the 1. 2 is a failure, and fails the run. Each app's account owns its tree and can swap a database there for a link, and SQLite, given a path, follows one; so the snapshot step finds databases by descriptor, never through a link, and keeps a copy only if SQLite opened the very file it checked, by device and inode | Treating 1 as a failure fails every night a writer overlaps the run - qBittorrent saving resume data, Jellyfin's trickplay task, daily at 03:00 (`TrickplayImagesTask.cs`) - and that night has no archive at all. Checking a database by name and then opening it by name archived another app's database under the first's name, for a restore to hand to the first (section 8) |
| **One `/data` tree**; the \*arrs mount it whole, qBittorrent, Unpackerr and qui see `torrents/`, Jellyfin reads `media/` | `link()` refuses to cross mounts, so two mounts of one filesystem are two devices to it; one mount makes every import a hardlink or an atomic move. The narrower mounts keep the download side out of the library and Jellyfin read-only, and `validate.sh` holds them to it: it fails any other mount of `DATA_ROOT` on qBittorrent and Unpackerr, and one on Jellyfin that is writable or beyond `media/` | Mounting downloads and library separately doubles every import's disk use without an error. A second mount for the download side, or a writable one for Jellyfin, hands it the library |
| **`PUID` 2000**, a service account, by default | 1000 is usually the admin's own login, and every file the containers write would be theirs. `host-prep.sh` creates the account with no login and no home | Using the admin's ID makes a container compromise write as the admin |
| `host-prep.sh` **walks the data tree by file descriptor**, never through a link | That account owns every directory under `DATA_ROOT`, so any container that mounts one can replace an entry in it with a link to a host directory. Root's `install -d`, `chown` and `chmod` by path followed the link, and handed its target to `PUID` at 2775 on the next `make reload`. Each component is now opened beneath the one before with `O_NOFOLLOW`, and a link or a file stops the script with nothing changed through it. A test with `-L` in front would lose the race to a container exchanging the entry between the test and the change: observed, with `renameat2(RENAME_EXCHANGE)` in a loop, a root-owned directory re-owned in 18 of 40 runs before and in none after | Going back to changing the tree by path, or guarding it with a test, turns a compromised container into ownership of any directory on the VM |
| `cap_drop: ALL` plus **CHOWN, DAC_OVERRIDE, FOWNER, SETGID, SETUID, KILL** for linuxserver images; **`NET_RAW` dropped from every service but gluetun** | Enough for their init to chown `/config` and drop to `PUID`, verified by every one passing its healthcheck. `NET_RAW` is the notable absence: nothing may craft packets on a shared bridge or in the namespace. A service run as `PUID` drops `ALL`, Jellystat's Postgres included: as that account it holds no capability anyway. Jellystat, Dispatcharr, Profilarr and Tdarr start as root under an init of their own and keep Docker's other defaults for it, but not `NET_RAW` (section 7, item 4). `validate.sh` fails a service but gluetun whose `cap_drop` holds neither `ALL` nor `NET_RAW`, and any `cap_add` of `NET_RAW`, `NET_ADMIN`, `SYS_ADMIN`, `SYS_MODULE`, `SYS_PTRACE`, `SYS_RAWIO` or `ALL` but gluetun's `NET_ADMIN`, in any spelling Docker reads | Default capabilities include `NET_RAW`, which is ARP spoofing on `media_apps`: from a root container with the defaults `arping` went out, and without `NET_RAW` it was refused its socket, while `chown` and a change of user still worked (section 8) |
| qBittorrent's **account seeded before its first start**, PBKDF2 as 5.3.0 stores it, in its `[WebUI]` section | Its password otherwise exists only in a log line, and every consumer needs it. The hash is `PBKDF2-HMAC-SHA512`, 100000 iterations, 16-byte salt, 64-byte key (`src/base/utils/password.cpp`); a login with the seeded password was accepted and a wrong one refused. From 5.3.0 the WebUI's settings are a `[WebUI]` section of their own: as it first starts on a file, 5.3.0 moves 5.2.4's `[Preferences]` `WebUI\` keys there over what `[WebUI]` holds, and reads them nowhere else after (`src/app/upgrade.cpp`, `migrateWebUISettings`). So `seed.sh` seeds `[WebUI]`, and compares and converges each key where qBittorrent will read it at its next start, as `setup.sh` adopts the API key; 5.2.4 does not read `[WebUI]` and starts without the account, so going back after 5.3.0 has started is to the archive from before (run, section 8). The name is written as plain INI, which Qt reads back otherwise when it holds a comma, a semicolon, a quote or a backslash, starts with `@` or a space or ends with one, and rewrites at its next save when it holds an equals sign or a control character (`qsettings.cpp`), so `seed.sh` refuses such a name in every mode, and `validate.sh` refuses it too, by the same pattern, `QBT_USER_REFUSED` in `scripts/lib.sh` | Letting qBittorrent generate one means copying it out of the log into four places. Comparing `[Preferences]` alone fails `make reload`'s seed step once 5.3.0 has moved the keys, and converging there changes nothing qBittorrent reads (run) |
| qBittorrent **bound to `wg0`**, localhost authentication **on** | Belt and braces inside the namespace. The namespace's loopback is shared by every member, FlareSolverr's browser included, so an auth bypass for localhost would hand qBittorrent to anything that browser runs. The smoke test reads both bypasses from qBittorrent's live preferences, since its own anonymous request reaches qBittorrent from `media-vpn`'s gateway, where Docker masquerades the VM's connections, and neither bypass would admit that address (`isAuthNeeded` in `webapplication.cpp` at 5.3.0). From 5.3.0 a forwarded address is believed from the Pi only as far as the nearest hop it does not vouch for, where 5.2.4 took the first public one a client named (`resolveForwardedClientAddress`, `src/base/utils/net.cpp`), so a client behind Traefik no longer chooses the address its failed logins count against | Enabling "bypass authentication for localhost" to save a password entry, or the subnet whitelist for the LAN to skip a second login behind Authentik, which admits the Pi and everything on it |
| The port-forward hook **returns at once** | gluetun runs the up command synchronously before it starts the port's keep-alive (`portforward/service/start.go`); a ProtonVPN mapping lapses within a minute without one. The retries run detached, writing to gluetun's own stdout, because gluetun also waits for the command's pipes to close. Measured: 82 ms | A hook that waits for qBittorrent can lose the forwarded port it is waiting to set |
| **No seeding by default**: one global share limit, a ratio of `QBITTORRENT_SEED_RATIO`, 0, with the action Stop, both time limits off, and the limits matched as any, converged through qBittorrent's API by `qbittorrent-seeding.sh` | qBittorrent 5.3.0 applies share limits as a torrent finishes and every ten seconds after, and, matched as any, its default, stops a torrent at the first it reaches (`sessionimpl.cpp`, `processTorrentShareLimits`); every finished torrent has reached a ratio of 0. Matched as all, which 5.3.0 adds for the global limits, a category and a torrent, a torrent seeds on until it has reached every limit it has, so a Seed Time an \*arr hands a public indexer's torrent seeds it past the ratio's 0 (run). Stop, because Sonarr 4.0.20 counts a stopped torrent past its limit as done with: it imports by moving and, with Remove Completed on, removes the torrent and its data (`QBittorrent.cs`, `CanMoveFiles`), while its client test refuses Remove outright. The ratio is the only global limit because the \*arrs give a torrent only what its indexer sets and leave the rest to the globals (`QBittorrentProxyV2.cs`, `AddTorrentSeedingFormParameters`), the inactive limit always; at 0, the one field a private indexer needs is its Seed Ratio, which the script checks for in Prowlarr, and autobrr's actions are held to it too (next row). A force-started torrent ignores every limit, so one seeding fails the check | A global time limit of 0, instead or as well, turns every private indexer that sets only a ratio into a hit-and-run; Remove, or Remove with content, takes the torrent before an \*arr imports it, and Sonarr then refuses the client; a limit set only in qBittorrent's options has nothing to put it back. Matching as all turns any indexer's Seed Time into seeding |
| **With the ratio at 0, only a private tracker's torrent seeds**: `qbittorrent-seeding.sh` fails a torrent not marked private that seeds on, by a ratio limit of its own or its category's, a share limit action of Enable super seeding or a time limit matched as all, and an enabled public indexer in Prowlarr with a Seed Ratio; it notes a private tracker's torrent seeding so, and a semi-private indexer's Seed Ratio | The owner asked on 2026-10-06 for no seeding, and anyone can join a public torrent's swarm. qBittorrent 5.3.0 reports each torrent's private flag from its metadata, the ratio and time limits it answers to, its own, its category's or the global ones, whether it super seeds, and its own share limits mode, Default unless set (`serialize_torrent.cpp`); the check resolves Default as qBittorrent does, through the category, its parents and the global mode (`torrentimpl.cpp`, `effectiveShareLimits`; `sessionimpl.cpp`, `categoryShareLimits`). An action of Enable super seeding, the torrent's own or its category's, keeps a torrent seeding once it reaches a limit (`sessionimpl.cpp`, `processTorrentShareLimits`), so a check of ratios alone passed it. An \*arr hands each torrent its indexer's Seed Ratio as a ratio limit of its own: any but 0 seeds it, a negative one without limit (`torrentimpl.cpp`, `setShareLimits`), while a Seed Time alone seeds nothing under the global 0, which stops the torrent first, matched as any. Observed on qBittorrent 5.2.3, 5.2.4 and 5.3.0 (section 8) | Failing every torrent that seeds on: a private tracker's must, or it is a hit-and-run. Noting public ones, as the check did: it passed while they seeded. Failing a semi-private indexer's Seed Ratio: its tracker may ask for one, and any of its torrents not marked private fails as it seeds |
| **autobrr's qBittorrent actions are held to the Seed Ratio and Seed Time Prowlarr gives the same tracker**, read by `qbittorrent-seeding.sh` through `AUTOBRR_API_KEY`, a key the operator makes in autobrr | autobrr v1.90.0 sends a torrent's ratio and seeding time only when its action's are above 0, the ratio to two decimal places (`internal/action/run_qbittorrent.go`; go-qbittorrent v1.19.0, `domain.go`), and never an inactive limit; a limit sent none comes from the torrent's category, its parents, then the global one (qBittorrent 5.3.0, `torrentimpl.cpp`, `effectiveShareLimits`; `sessionimpl.cpp`, `categoryShareLimits`): the 0 its form calls no limit is, here, a stop at completion. The torrent stops at whichever limit it reaches first, matched as any (`sessionimpl.cpp`, `processTorrentShareLimits`), so a ratio may not be below the tracker's Seed Ratio, and a time limit - the action's Seed time, or a category's seeding or inactive limit - may not be shorter than its Seed Time, or a longer Pack Seed Time; a category matched as all only holds the torrent longer. Prowlarr syncs the Pack Seed Time to Sonarr for season packs and to Lidarr for discographies, and not to Radarr (`Applications/Sonarr/Sonarr.cs`, `Lidarr/Lidarr.cs`, `Radarr/Radarr.cs`); a filter may take packs and single releases alike, and nothing in an action says which, so every action is held to it, a film's too, and the failure names which of the two it fell short of. A tracker with no Seed Time is held to its ratio, and any time limit fails. The category is read as autobrr sends it, trimmed; one holding a template, filled per release (`internal/domain/action.go`, `ParseMacros`), is judged by the lowest limit any category would give, or none, as a new one has no limits of its own (`sessionimpl.cpp`, `addCategory`). Prowlarr's Seed Ratio is where each private tracker's ratio is already recorded and synced to the \*arrs, so the script reads it there rather than from a second copy in `.env`, which would be one number for trackers that each set their own, and could drift from Prowlarr's. The two are matched by the tracker's host, or a subdomain of it, autobrr's definition URLs and base URL against Prowlarr's `indexerUrls` and `legacyUrls`; or, for a Torznab feed read through Prowlarr, by the indexer ID in the feed's URL. autobrr's generic feeds all say `private` (`definitions/generic_torznab.yaml`), so a feed with no match is noted and not judged; a private tracker Prowlarr lacks is held to seeding at all, the Prowlarr check's own floor. An action that hands the release to an \*arr is noted (section 7). autobrr makes every API key itself, replacing one a request supplies (`internal/api/service.go`, `Store`), keeps it in its database, and takes none from its environment (`internal/config/config.go`), so the key is pasted, like Jellyfin's. With it empty the check fails once `GET /api/auth/onboard` answers 503, autobrr having an account, and before that, at 204, notes that autobrr can have no filters. v1.90.0, of 2026-11-01, replaced v1.89.0 on 2026-11-03, its 16 commits read: no migration, the API, its routes, `run_qbittorrent.go`, `config.go` and `generic_torznab.yaml` unchanged; a feed gains a processing order and paging for Torznab and Newznab, and indexers' announce formats and sizes are updated. Read, not run, since GHCR's image will not pull here (section 7, item 4) | Taking autobrr's "0 is no limit" at its word makes every action without a ratio a hit-and-run on a private tracker under the default 0; judging the ratio alone passes an action whose Seed time, or whose category's time limit, stops the torrent first. Holding each action to the Seed Time alone passes one that stops a season pack short of the tracker's Pack Seed Time; the conservative rule only over-holds an action that takes no packs, whose remedy, clearing its Seed time so it seeds to its ratio, is the one already advised. Seeding a key `setup.sh` generates through `autobrrctl db:seed`, which the image carries (`Dockerfile`) and which runs any SQL file against autobrr's database (`internal/database/tools/seed.go`), where `ValidateAPIKey` would find it (`internal/api/service.go`), writes autobrr's internal `api_key` table from outside, after its first start has made the database and while autobrr holds it open, to do what `Store` deliberately refuses; read in the source only, not run, as the image would not pull here. Failing an empty key outright fails `setup.sh`'s seeding step on every fresh install, before autobrr has an account to make a key in; skipping it quietly leaves autobrr unread for good |
| **Profile-aware configs rendered on every `up`** by a one-shot `config-render`, **which carries the profiles of the three services that read them**: `unpack`, `declutter` and `janitorr` | Decluttarr v2.2.0 skips an instance it was given that does not answer, and reports it unreachable at every cycle until it does (`src/utils/startup.py`, `retry_degraded_instances`), where v2.1.0 exited; so its list must follow `COMPOSE_PROFILES`. The renderer is the gateway's pattern: one list of variables, an unset one fails the render. The stack step's `up --wait` fails on an enabled service that has exited, with status 0 too, unless an enabled service waits for it to complete (`getDependencyCondition`, `pkg/compose/start.go` at v5.3.1): with none of the three on, every `make setup` and `make reload` stopped there on `container media-config-render exited (0)`, reproduced on Compose 5.3.1 (section 8). With their profiles it starts only beside one of them, and `smoke.sh` checks it only then | Listing every app always has Decluttarr report each one whose profile is off as unreachable at every cycle, among any that has really failed; under v2.1.0 it crash-looped. Taking its profiles away fails the stack step whenever all three are off |
| **`make reload` removes the containers of a profile switched off** | Compose counts a service whose profile is off as declared, not orphaned, so `--remove-orphans` leaves its container running (`isOrphaned`, `pkg/compose/containers.go` at v5.3.1; observed). Janitorr or Decluttarr switched off went on deleting on the configuration it last loaded, and `heal.sh` recreated a namespace member left stranded by gluetun. The stack step removes, with `docker compose rm`, the container of every service the stack files declare and `COMPOSE_PROFILES` leaves off: one `docker compose --profile '*' config --services` lists and `docker compose config --services` does not (a `--profile` replaces `COMPOSE_PROFILES`, and `*` enables every profile: compose-go v2.13.0, `cli/options.go`, `WithDefaultProfiles`, and `types/project.go`, `HasProfile`). It fails, removing nothing, when either listing fails. A service no stack file declares any more, such as the retired LDAP outpost, is an orphan: `rm` refuses it by name, and `--remove-orphans` removes it. `make up`, `update` and `restart` call Compose directly and leave the containers of a profile switched off | Dropping it makes switching a profile off a change to the next render only, while the service runs on. Removing every container the enabled listing omits names the orphans too, which `rm` answers `no such service`: every reload after a service's retirement then failed at the stack step (observed) |
| Janitorr's **policy lives in the template** | It deletes media; its rules belong in version control. v1.8.0 binds every client's fields even when disabled and refuses unknown `application` keys, so the template carries placeholders for unused clients | Editing the rendered file loses the change at the next `up` |
| **`make reload` recreates every container once `daemon.json` has changed** since it started | `host-prep.sh` restarts Docker when `daemon.json` changes, and with `live-restore` the containers run on through it. One restored that way keeps the DNS servers it started with: Docker skips rebuilding its resolver configuration on a restore (moby docker-v29.6.2, `sandbox_dns_unix.go`, `startResolver`). No stack file names `DNS_SERVERS`, so Compose sees nothing to recreate, and the firewall's DNS exception follows the new value. The stack step therefore recreates the stack whenever a running `media-*` container started before `daemon.json` was last written | Without it, a new `DNS_SERVERS` leaves Jellyfin and Seerr forwarding DNS to a server the firewall then drops, with every step passing; recreating on every reload restarts the namespace for nothing |
| **`daemon.json` merged, never replaced**: `host-prep.sh` sets its five keys, `userland-proxy`, `live-restore`, `dns`, `log-driver` and `log-opts`, keeps every other, and refuses a file it cannot read | The five are this stack's (section 3, invariant 6); every other key is the owner's, a registry mirror under Docker Hub's pull limit say. Written whole, as `host-prep.sh` did, the file lost such a key at every run, and the same settings in another layout restarted Docker. Each of the five is set whole: `log-opts` belongs to its driver, and another driver's option would stop Docker starting. A file that is not one JSON object, does not parse or names a key twice is refused, exit 1, nothing changed, since what it holds would otherwise be lost unseen; an empty or missing one counts as `{}`. A byte order mark, UTF-8 or UTF-16 either way round, is read as Docker reads it, and the file written back as UTF-8. The comparison is of JSON, not bytes, so the same settings in another layout restart nothing, and the recreate in the row above follows a real change alone. It names the keys it kept when it writes. Ported from selfhost-personal and selfhost-apps; run on twelve files in a scratch `/etc/docker`, each file it wrote passing `dockerd --validate` of Docker 29.8.2 (section 8); never against a running daemon. Decided on 2026-10-10 | Writing the file whole drops a registry mirror, and the next pull meets Docker Hub's limit; replacing a file it cannot parse loses the owner's settings unseen; merging `log-opts` key by key keeps another driver's option, and Docker does not start |
| **The nightly backup `Wants=` Docker**, where heal, drill and smoke `Requires=` it; all four are ordered `After=` it | A unit that requires another, and is ordered after it, is not started when that one fails to start (`systemd.unit(5)`, systemd 257), and `backup.sh` needs Docker only for the Postgres dumps. With `Requires=`, a Docker that would not start - a bad `daemon.json`, a failed upgrade, a full disk - cancelled every night's archive while it lasted. `After=` still starts a stopped Docker first. Observed on systemd 257.13: with Docker failing, the backup's job ended `dependency` before and ran after, and a Docker slow to start was waited for. With `stats` or `iptv` on, as `stats` is by default, that run then fails by design, naming the server it could not dump (docs/05-operations.md, Backups), and its alert reports that failure, as it reports a cancelled start as one (next row) | Going back to `Requires=` loses, with no Postgres profile on, the archives exactly while the host is being repaired, and, with one on, alerts that the backup did not start rather than naming the server it could not dump; dropping `After=` starts the backup beside a Docker still coming up |
| **Each scheduled unit's start job ends fifteen minutes after the unit's own bound**, and **`alert.sh` reports a start that never ran as one** | A unit's `TimeoutStartSec=` runs once it starts, and one ordered `After=` a Docker that never reports itself started never does: docker-ce 29.9.0's `docker.service`, byte for byte moby's `contrib/init/systemd/docker.service` at docker-v29.9.0, gives dockerd `TimeoutStartSec=0`, which systemd reads as no bound (`parse_sec_fix_0`), and dockerd answers the API only once its start is complete, as it reports itself ready (`daemon/command/daemon.go`). `JobTimeoutSec=` runs from the job's queueing, through the wait and the run (`systemd.unit(5)`; `job_start_timer` in `src/core/job.c` at v257.13), so it is the unit's own bound and fifteen minutes, written `5min 15min`, which systemd adds up. A job that ends `timeout` or `dependency` triggers `OnFailure=` without the unit changing state (`job_finish_and_invalidate`), and only a start resets `Result` (`service.c`, `service_start`), so the alert gave the previous run's result. `alert.sh` reads instead how the newest start job ended, from the manager's own records (`JOB_RESULT=` under `_PID=1`), once `journalctl --sync` has had journald write what it held: one that is `dependency` or `timeout`, written after the unit last changed state, is reported as a start that never ran - or, with the unit running, as one still starting - with each unit it pulls in that is not active and its state as `systemctl status` gives it; any other record, or none, gives the unit's `Result`, as before, and no alert carries a log line. journald stamps a record as it writes it (`journald-server.c`), so the comparison holds while journald keeps up with the manager. A hung Docker still costs the backup that night: its job ends at 2 h 15 min, and `backup.sh` could not have dumped anything meanwhile, its first `docker` command waiting on the socket with no daemon behind it (section 8) | Dropping `JobTimeoutSec=` as covered by `TimeoutStartSec=` leaves a Docker that never starts holding the four units for good, reported by nothing; a job bound under the unit's own ends runs that would pass, and alerts for them. Reporting `Result` alone gives a cancelled start the previous run's result; reading the newest record without the comparison reports a unit that failed on its own after its job ran out as never started; without `_PID=1` any local account can make a unit's own failure read as a start that never ran, as `nobody` did; and without `--sync`, a record journald had not yet written gave the previous run's result (section 8) |
| **Heal on a host timer**, not a container | Recreating containers needs the Docker API, and a container with the socket is root on the host. The check compares namespace inodes and recreates only stranded members; tested with `docker restart media-gluetun`. A member stopped and joined to a gluetun that is gone is recreated only while `COMPOSE_PROFILES` enables it: naming a service to Compose turns its profile on (compose-go v2.13.0, `WithServicesEnabled`). From 2026-10-16 a stranded member whose service no stack file declares any more, an orphan, which `make down`, `make restore` and a plain `docker compose up -d` leave running, is named and left, and heal fails once the rest are recreated: named to Compose with them, it made Compose refuse the whole call (`no such service`), so every member stayed without a network (section 8) | An "autoheal" container with the socket; or nothing, and members that stay without a network; or recreating every stopped member, which starts one its operator stopped with its profile off; or naming an orphan to Compose with the rest, which strands them all |
| **Postgres 18** for Jellystat, as the stack's account | The gateway moved to 18 while nothing was deployed; Jellystat 1.1.12 ran against it. The user is named `jfstat` like its database, because Jellystat first connects to a database named after its user | Naming the user differently logs an error at every start |
| **Seerr**, not Jellyseerr; **Bookshelf**, not Readarr; **Profilarr V1** | Jellyseerr's last release was 2.7.3 before the merge into Seerr; Readarr was retired upstream in 2025; Profilarr V2's README calls it a closed beta | Returning to the old images returns to unmaintained code |
| **Seerr v3.5.1**, pinned by tag; its digest when chosen was `sha256:d8fab675b55ad293ded98fd71efcfd46054cbad9746534ae1cc4794a88c0b3be`, GHCR's and Docker Hub's alike | v3.5.0 was its newest release, ten days old when chosen, read at its tag, commit e2f24cb4. It closes GHSA-8j73-j6rc-q8xh, by which a request carried its requester's notification settings, Pushover and Pushbullet tokens, PGP key and Telegram chat among them, to whoever could read it (`server/entity/User.ts`, `toJSON`), and GHSA-xc6j-6p6h-p799, by which `GET /movie/:id` and `/tv/:id` carried other users' e-mail addresses, and issue comments to users refused the issues (`server/entity/Media.ts`, `filter`). Run on its image against Jellyfin 10.11.11 and 12.2: every call Homarr and Janitorr make that needs no TMDB, Quick Connect sign-in, and an upgrade from v3.4.1 (section 8). It answers 409 to approving or declining a request no longer pending, where v3.4.1 answered 200 (`server/routes/request.ts`). v3.5.1, released 2026-10-21, replaced it on 2026-10-22, the newest release then: commit 564bfb08, amd64 and arm64, v3.5.0's source on Node.js 22.23.4 (`node:22.23.4-alpine3.23`, Alpine 3.23.6), which distrusts eMudhra's compromised intermediate certificates (CVE-2026-113470), and nothing else; its application's files are v3.5.0's but for the build's ID and manifests, so nothing migrates. Run under `stacks/requests.yaml` on Docker Hub's copy: healthy, as 2000 with no capability (section 8) | Moving the pin unread: Seerr migrates its database as it starts, and v3.5.0's `RemapOverseerrDeletedStatus` turns status 6 to 7 with an empty `down`, so only `make backup` undoes it, though v3.4.1 runs on the result (section 8). Going back to v3.4.1 reopens both advisories |
| **No Dragonfly** | Dispatcharr's all-in-one image runs its own Redis; the old stack's external one served nothing | Re-adding it is a container whose every client is elsewhere |
| Tdarr's **`ffmpegVersion` unset** | With `6`, as the old stack had it, the image's init apt-installs a jellyfin-ffmpeg6 package downloaded from GitHub at every start, as root (`/etc/cont-init.d/03-setup-ffmpeg`). Unset, it uses the FFmpeg 7 the image carries | Setting it back adds an unpinned download to every start |
| Images from **GHCR**, not `lscr.io` or Docker Hub | `lscr.io` is a redirect in front of GHCR, one more service to be up; Docker Hub limits anonymous pulls. Postgres and Profilarr V1 are published only on Docker Hub | A second registry path fails independently of the first |
| **Jellyfin 12.4**, pinned as `version-12.4ubu2604`; its digest when chosen was `sha256:3894d9eae88418d3cf9ac6349392d2c4dad818365a59565d19edc38098897044` | 10.11.11 lets any signed-in account read another's playlist by naming that account's ID (`PlaylistsController.cs` L521 at v10.11.11, `userId ?? User.GetUserId()`). The fix, GHSA-9x85-gx46-6522, is in 12.x alone; there is no 10.11.12. linuxserver publishes 12.x with no plain release tag, only a tag per build such as `12.4ubu2604-ls57`, and `version-12.4ubu2604`, which follows the newest build of 12.4 as `10.11.11` followed 10.11.11's, so `make update` still brings the weekly rebuilds in. 12.4 runs on .NET 10.0.14 with jellyfin-ffmpeg 8.1.3 at the same path, as the same account under the same capabilities and healthcheck, and keeps its database in `jellyfin/data/data/jellyfin.db`. It migrates that database as it first starts, one way: 10.11.11 started on the result and failed its queries (`no such column: b.ExtraIds`), so `make backup` comes first, and its archive is the way back (docs/05-operations.md). As it upgrades it turns legacy authorisation off (`20260531160000_DisableLegacyAuthorization`; off by default, `ServerConfiguration.cs` L290 at v12.4), and then refuses `X-Emby-Authorization`, `X-Emby-Token`, `X-MediaBrowser-Token`, `?api_key=` and the `Emby` scheme. Every service here sends `Authorization: MediaBrowser`, which it takes, but Seerr before v3.5.0 signs a person's Jellyfin device out with `X-Emby-Authorization`, so with Jellyfin 12 Seerr must be at v3.5.0 or later. The SSO plugin's build for 10.11 runs on 12.4, and Intro Skipper moves to its build for 12 (the plugin rows). 12.3, released on 2026-10-23, replaced 12.2 that day: its notes list seven changes, Microsoft's libraries (.NET 10.0.13, EF Core 10.0.12), quieter logging, and fixes to ratings, TMDb's ranking, subtitle charsets, probing and a 3D filter. Its source against v12.2's, 13 commits and 23 files, adds no migration and touches no API, authentication, plugin loading or encoding setting the stack uses; linuxserver's build changed nothing but its packages. It ran over 12.2's database with both plugins (section 8). 12.4, released on 2026-10-26, replaced 12.3 on 2026-10-27: one commit, the .NET runtime and Microsoft's packages to 10.0.14, and nothing else; linuxserver's build changed nothing but its packages. It ran over 12.3's database with both plugins, no migration applied (section 8) | Holding 10.11.11 keeps the playlist leak. A `-ls` tag holds one build, so the weekly rebuilds stop; there is no plain `12.4`. Moving the tag without `make backup` leaves no way back, and moving it back starts 10.11.11 on a database it cannot read. Seerr v3.4.1 with Jellyfin 12 leaves the person's device, and its token, in Jellyfin at every sign-out from Seerr |
| **Jellyfin signs in through Authentik by the SSO plugin**, and devices by Quick Connect | Forward auth reaches browsers only. The plugin takes the Authentik login, with the gateway's second factor, and Quick Connect lets a television or phone app sign in from a session Authentik opened; Seerr signs in through Jellyfin the same way. LDAP, the other option, is retired (the next row). The plugin also signs in through any other provider enabled on its page, OpenID or SAML, by its name, and one without roles admits everyone its identity provider does (`SSOController.cs`, `OidPost` and `SamlPost`), so `jellyfin-sso.sh --check` fails any provider enabled there but `authentik` | Returning to local Jellyfin accounts, or to LDAP, makes the household's sign-in the one login in the house without a second factor; a second provider on the plugin's page is a way in that never meets Authentik |
| **The LDAP outpost is retired**, with its `ldap` profile, its fixed `172.30.1.53` and that address's exception to the Pi's 443: the owner's decision of 2026-10-03, over declaring its provider and outpost in the gateway's blueprints | Its binds used the bare username, while single sign-on's accounts are `sso-<username>`, so each person had two Jellyfin accounts. Its provider and outpost were made by hand in Authentik, outside the gateway's blueprints, so nothing declared, compared or restored them. A bind cannot enrol a second factor: it carried none, or a TOTP code typed after the password, on a television too. Browsers sign in through the SSO plugin and devices by Quick Connect instead. Compose leaves running the container of a service no stack file declares unless given `--remove-orphans` (`create.go` at v2.20.0, `isOrphaned` in `containers.go` at v5.3.1; observed at 5.3.1), which `make reload`, `up`, `update` and `restart` pass. docs/05-operations.md has the steps for a VM that ran it, and the gateway's docs/01-install.md those for Authentik | Bringing it back brings back two accounts per person and a sign-in outside the blueprints and the second factor. `validate.sh` fails `ldap` left in `COMPOSE_PROFILES`, naming the replacement, and `172.30.1.53` left in the firewall, in any notation nft lists as an address, a prefix or a range short of the whole of `172.30.0.0/16` (not a raw payload match; see the fixed-address row), where it would pass to the next service fixed at it |
| The plugin is **pinned by SHA-256** and installed from its release, not the catalogue | It runs inside Jellyfin and decides who gets in; the catalogue checks only an MD5 from a manifest the same party publishes. `jellyfin-sso.sh` refuses a download that does not match. Release 4.0.0.4 is built for Jellyfin 10.11 (`targetAbi` 10.11.0.0), and none for 12 yet; Jellyfin loads a plugin whose target is no newer than its own version (`PluginManager.cs` L755 at v12.2), and on 12.2 this one signed in, made, linked and marked accounts as on 10.11.11 (section 8), so `check-tags.sh` compares builds for 10.11 until one for 12 appears. What is installed is held to a second pin on every run, one SHA-256 over every assembly in its directory and every link there, each entry opened from its directory without following a link or blocking (`plugin_assemblies`): Jellyfin loads each `.dll` in the directory and reports the version the assembly itself declares, so the file's presence and Jellyfin's own account pass a build replaced in place. A check fails another build, and a converge installs the pin again. `jellyfin_plugin` in `scripts/lib.sh` sets the files' owner and modes in a temporary directory only root reaches, then puts them in the plugins directory as Jellyfin's account, from its parent: that account owns the directory and whatever is planted in it, so a link planted there leads nowhere it could not already write. A step that fails removes the half-copied plugin and is reported, never followed by SET | Installing from the catalogue takes whatever the manifest says today, and the version then moves by itself. Trusting the DLL's presence passed a same-version build Jellyfin's account had written over it, and an assembly added beside it, for good (section 8). Writing there as root follows a link Jellyfin plants: root moved the plugin into `/etc`, stripped its tree of every permission for others, and handed `/usr/local` to Jellyfin's account (section 8). Comparing only builds for the pinned Jellyfin's own line finds none for 12, and `check-tags.sh` can then only say it could not query (section 7, item 14) |
| `jellyfin-sso.sh` **carries the plugin's links** on every rewrite | The plugin's Add replaces a provider's configuration whole, `CanonicalLinks` included - the map from Authentik accounts to Jellyfin users. Tested: a rotated secret was applied and a seeded link survived | A plain rewrite unlinks every account, and each person then signs in as a stranger |
| **Every `sso-` account is the plugin's and refuses a password, and no linked account takes an empty one**: the provider's `defaultProvider` names the plugin; `jellyfin-sso.sh --check` fails any `sso-` account that names another provider, and any account linked to Authentik that names another and has no password, which a converge gives a random one before marking it; a converge also gives one to each linked account the plugin marked that has none. Whether an account has a password is read from Jellyfin's database, and an account it cannot read fails `--check` | Plugin 4.0.0.4 means each account it makes to name the plugin as its authentication provider, `Jellyfin.Plugin.SSO_Auth.Api.SSOController`, with a random password (`SSOController.cs`, `CreateCanonicalLinkAndUserIfNotExist`). On Jellyfin 10.11.11 and 12.2 neither is saved: `CreateUserAsync` hands back a user detached from its database context, and `Authenticate` reads the user again by ID before saving it (`UserManager.cs`, `GetUserById` is `AsNoTracking`; L123-143 at v12.2). Observed: the account was made with Jellyfin's default provider and no password, and Jellyfin's own login accepted it with an empty password, around Authentik and its second factor. The plugin saves `DefaultProvider` at the end of every sign-in, so the plugin's name there marks an account before its first sign-in returns; Jellyfin has no provider of that name and refuses every password (`InvalidAuthProvider`), while Quick Connect, which takes none, still signs in. The plugin also signs `sso-bob` in as any Jellyfin account of that name, ignoring case (`GetUserByName`), and links it. An `sso-` account without the mark is therefore a local one, which a converge and `--check` both fail by name, or one the plugin linked before the mark, which a converge marks. Jellyfin's dashboard also undoes the mark: its user page offers only enabled providers, so Jellyfin's default is the one option, selected, and Save posts it back (jellyfin-web 10.11.11, `profile.tsx`; `Profile.tsx` L244 at v12.2); a rename there keeps the link. Observed: an account so saved took an empty password again, and so did one renamed `carol`, which `--check` then passed while it looked at `sso-` names only. Jellyfin sets a password through the account's current provider, and for a marked account that does nothing (`InvalidAuthProvider.ChangePassword`), so a converge sets one while the account still names Jellyfin's default, then marks it; Jellyfin signs out the account's devices as it does (`UserController.UpdateUserPassword`, `RevokeUserTokens`), any the empty password let in among them. Observed: a later save left a password nobody knew, and an empty one was refused; re-marking an account that had a password signed nothing out, and a second converge changed nothing. Jellyfin's API does not say which account has none: 10.11.11 reports a password for every marked account (`InvalidAuthProvider.HasPassword`), and Jellyfin 12 for every account, `UserDto.HasPassword` being always `true` (`MediaBrowser.Model/Dto/UserDto.cs` L59 at v12.2, after Jellyfin's #14950). `jellyfin-sso.sh` therefore reads `Users.Password` in `jellyfin/data/data/jellyfin.db` itself, NULL or empty meaning none: as root, read-only (`mode=ro`), only when it, and its `-wal` and `-shm` where they exist, are plain files, and only the very file SQLite opened, since Jellyfin's account owns the tree and could plant a link to a file only root may write; given up after thirty seconds. A converge gives a linked account without one Jellyfin's default provider for the moment it sets a random password, marks it again, the mark in a `finally` so that an error between leaves it marked, and calls it sealed only once the database holds the password; the password, and the sign-out with it, comes once per account, and an account that has one is not written at all. A database that cannot be read fails `--check`, naming why and the accounts it could not judge, and a converge then sets no password and fails the same way. Observed: of three such accounts, two given a password by an earlier run and one made since, it set one on the third only and signed out only its devices; the next run set none and signed nobody out, and a save then left each refusing an empty password. The previous script, run on the same state, set none, and a save then let an empty password in. A linked account with a password and another name is left alone: it may be the administrator, linked on the plugin's `/SSOViews/linking` page while Jellyfin was 10.11. On 12.x that page neither links nor unlinks: its client (`Views/jellyfin-apiClient.esm.min.js`) sends `X-Emby-Authorization`, which 12.x refuses (401). Jellyfin logs a warning whenever it looks up a marked account's provider | Clearing `defaultProvider`, or setting Jellyfin's default provider there as the plugin's page suggests, leaves every new household account open to an empty password. A local `sso-` account is taken over, with whatever it can reach, by the first Authentik user of that name to sign in; once taken it is linked and marked, and nothing can tell it from one the plugin made, so the check must find it first. Looking at `sso-` names alone misses a renamed account. Without that read and set, every account the plugin made keeps no password, and a save on its user page lets an empty one in: going back to the API's `HasPassword` does exactly that on Jellyfin 12, and `--check` then passes a renamed linked account and Janitorr's account, each taking an empty password (section 8). Reading the database through a link, or waiting on it, lets Jellyfin's account answer for it or hang the daily check; an empty-password sign-in as the probe counts a failure towards Jellyfin's lockout on every account that has a password (`UserManager.cs` L680-684 at v12.2). An account made since the last converge has none yet, so a save then lets an empty password in until `make sso`, its next sign-in through Authentik, or the daily smoke test's alert (section 7). A converge writes two policies for each linked account without a password, and during the first, for a moment, that account takes an empty one. Marking a linked account that has a password would take the administrator's fallback; the plugin does so itself at the administrator's next sign-in through Authentik once it is linked, and sets its administrator right from that identity's groups (`Authenticate`, with `enableAuthorization`), taking the right as well unless the identity is in `JELLYFIN_SSO_ADMIN_GROUP`. docs/05-operations.md restores both, and removes the link, with the API key, the last through the plugin's own Add: the linking page's call to remove a link refuses an API key (`RequestHelpers.AssertCanUpdateUser` reads the session's user, which an API key has not), and on 12.x the page cannot make it at all |
| One **local Jellyfin administrator**, from the first-run wizard, and no other person's account | Authentik down means no new sign-in; devices already signed in keep playing, and the local administrator is the way in meanwhile. Janitorr's service account, named in `JANITORR_JELLYFIN_USER`, is the one other local account, a program's. `jellyfin-sso.sh --check` and a converge both fail a second enabled local account, one that is not an administrator, and one without a password; a local account here is one neither marked as the plugin's nor linked to Authentik, as a linked one is judged by the accounts row above | Local household accounts skip Authentik and its second factor. People join through the gateway's `make invite` instead, whose account is an Authentik one |
| **Jellyfin may reach the Pi's 443**, from its fixed address | The browser carries only the redirect; the code is exchanged server to server, so Jellyfin must reach Authentik. Through Traefik it is then one more LAN client: `chain-internal` routes, which every LAN device reaches, and not `chain-admin`. Tested: its address opened the Pi's 443, a neighbour on `media_direct`, the Pi's 80 and another LAN host did not | Widening the exception to `media_direct` hands the Pi's routes to every direct container |
| **`make sso` and `make dashboard` wait for Authentik**, up to `SSO_WAIT`, fifteen minutes, and name what stands in the way | This VM is often installed while the gateway is still coming up, and Authentik's first start runs some 780 migrations. One ten-second try failed the step for causes that would have cleared by themselves, and named none. Each attempt is sorted by curl's exit status and the HTTP code: what can clear by itself - a name that does not resolve yet, nothing listening, a certificate not yet issued, 502 to 504, a 404 from Traefik before its route exists or from Authentik before the gateway declares the client - is waited on and reported each minute; what cannot - a 403, an issuer naming another `DOMAIN` - ends the wait at once. A timeout is waited on as well, since the gateway may be slow, and names this VM's own firewall: its forward chain drops and never rejects, so a stale exception for Jellyfin shows as a timeout, never as a refused connection. Time is wall-clock, and each attempt bounded. `SSO_WAIT` is refused before anything runs unless it is a whole number of seconds: bash reads a variable's value as an expression in arithmetic, a command substituted in a subscript included, and a leading 0 as octal. `--check`, which `make smoke` runs, asks once. All ten outcomes were reproduced against a stand-in. `homarr.sh` waits the same way before Homarr's own discovery, since the `sso` step before it waits for nothing while `JELLYFIN_SSO_CLIENT_SECRET` is empty; there a name that does not resolve is the `extra_hosts` pin missing, which ends the wait | One try fails installs that were only early. Waiting on a 403 spends fifteen minutes on something only a person can fix |
| **Jellyfin's NVENC settings come from `.env`, set only once the card has done each codec** | Jellyfin takes a codec in its hardware list as one the card decodes. When NVDEC refuses it, the pipeline built on `-hwaccel_output_format cuda` has no way back to the CPU, so every stream in that codec fails. `jellyfin-transcode.sh` runs Jellyfin's own FFmpeg in its container, as its account, the way Jellyfin builds its commands (`-hwaccel cuda`, `-c:v av1` for AV1, `tonemap_cuda` for HDR; `EncodingHelper.cs` L6766-6767 and L3785 at v12.2, as at 10.11.11). A decode passes only if its frames reach `scale_cuda` in GPU memory, and the probe must end with its sentinel, or a run cut short would pass the codecs it never reached. A codec whose sample could not be made fails too, never having been tried on the card; VC-1 alone, for which FFmpeg has no encoder, is taken on trust, and the smoke test shows the note. The names are the ones the transcoding page offers for NVENC, the same in 10.11.11 and 12.2 (`features/playback/constants/codecs.ts`), MPEG-4 Part 2 among them. The defaults are a GTX 1070 Ti's: Pascal has no AV1 and no HEVC range extensions | Ticking codecs in the dashboard, or copying another card's list, breaks playback in whatever the card cannot do, and the next `make reload` puts `.env`'s list back anyway. Trusting the list unproven turns a driver update that took the card into films that fail to play, not a smoke failure |
| **Debian's own NVIDIA driver**, 550 in trixie, on trixie's own kernel | The 580 branch is Pascal's last. NVIDIA's CUDA repository for Debian 13 carries only 590 and later, which does not know the card, and 590 has been reported to leave a GTX 1070 Ti's machine unable to boot. The 550 module does not build against trixie-backports' newer kernels. The toolkit comes from NVIDIA's `libnvidia-container` repository, which carries no drivers | Adding NVIDIA's CUDA repository, or a backports kernel, trades a working card for one that no longer loads |
| **Intro Skipper, pinned by SHA-256 and tied to the Jellyfin pin**, from `scripts/jellyfin-plugins.sh`; no File Transformation plugin | Like the SSO plugin, it runs inside Jellyfin with all of Jellyfin's access, and its catalogue is a manifest carrying an MD5 its publisher also writes, so the release archive is checked against a SHA-256 here. Each build targets one Jellyfin release line, from a given release on, as 10.11.11 loaded 1.10.11.24, built for 10.11.11.0; Intro Skipper lists its builds for 12 in its `12.0/` manifest. That release is read from the build's own assembly references as well as the manifest's `targetAbi`, and the later kept: its archive carries no `meta.json`, and Jellyfin writes its own version as the `targetAbi` of the one it makes, so only those references stop a build loading on an older release. 12.0.5.0 replaced 12.0.4.0 on 2026-10-10, and 12.0.6.0 replaced it on 2026-10-23, released that day: its manifest says 12.0.0.0, as 12.0.4.0's did, but it references Jellyfin 12.2.0.0's assemblies, as 12.0.5.0 referenced 12.1's, so `INTRO_SKIPPER_ABI` is 12.2.0.0, which the pinned 12.3 passes. What changed matters to detection alone: recaps and previews found from subtitles, and chapters read from the file itself, both off by default; a season's Chromaprint matches settled by consensus, on by default; the credits rules reworked. A failed registration with the File Transformation plugin no longer stops Jellyfin starting, which matters only where that plugin is. Nothing here sets the plugin's settings, and its saved `IntroSkipper.xml` was kept as it was. It migrates its own database as it loads, one migration this time, which 12.0.5.0, put back, ran over without undoing, so the archive holds the way back (section 8). Jellyfin refuses a build for a newer release, and one for an older line may load and then fail; 12.2 refused 1.10.11.24 outright (`NotSupported`). So validate.sh fails a pin for another line than the Jellyfin image's, or for a later release, and check-tags.sh offers only builds that would load. Since Jellyfin 10.10 the plugin writes Jellyfin's own media segments and changes no web page. The File Transformation plugin its README offers would rewrite Jellyfin's web client at run time, in the UI every household member signs in to, for cosmetic extras. Jellyfin writes a manually installed plugin's `meta.json` with `autoUpdate: false`, and the script replaces another version in the pin's place with the pin, and fails one beside it (the next row). The install routine, and the pin on the assemblies installed, are the SSO plugin's, moved into `scripts/lib.sh` | Installing from its catalogue takes whatever the manifest says that day; adding its repository lets Jellyfin replace the pin; moving the Jellyfin tag alone leaves the plugin unloaded, with every skip button gone and nothing said outside Jellyfin's log. `INTRO_SKIPPER_ABI` from the manifest alone would pass 12.0.6.0 for a Jellyfin 12.0 or 12.1, whose own assemblies cannot meet its references to 12.2's (read, not run) |
| **Nothing in Jellyfin's plugins directory but the pins in force and what Jellyfin keeps there**: `jellyfin-plugins.sh` names anything else, in a converge and `--check` alike, and removes none of it; setup's `sso` step runs before `plugins` | Jellyfin 12.2 takes every directory there for a plugin, `configurations` among them, and loads every assembly in one at any depth unless its `meta.json` lists them; a file at the top it never loads (`PluginManager.cs` L793-872, `DiscoverPlugins`, and L891-934, `TryGetPluginDlls`, at v12.2). Beside the plugins it keeps its marker, `.jellyfin-plugin`, made at every start (`BaseApplicationPaths.cs` L89, `Program.cs` L90), and the plugins' settings in `configurations` (`BaseApplicationPaths.cs` L61). A catalogue install writes into its own `<name>_<version>` directory alone, its image too (`InstallationManager.cs` L538-619; `PluginManager.cs` L388-430), and a version superseded or awaiting deletion is marked in its own `meta.json` (L564-574, L866, L957). Observed on 12.2 (section 8): a directory planted there was listed as a plugin; an assembly put in `configurations` made a plugin of that name; a link to a directory outside the tree was followed, and the assembly there taken for that plugin's. So the directory may hold Intro Skipper's pin while `JELLYFIN_INTRO_SKIPPER` is true and the SSO plugin's while `JELLYFIN_SSO_CLIENT_SECRET` is set, each a directory its own script holds to its assemblies, the second's version read from `jellyfin-sso.sh` as `check-tags.sh` reads it; the marker as a file; and `configurations` as a directory with no assembly and no link in it. With `JELLYFIN_INTRO_SKIPPER=false`, Intro Skipper's directories stay the removal's. Anything else is named and left: an administrator's plugin is theirs to remove, and a planted one is evidence. This script judges it because `make smoke` runs it whatever single sign-on's state, and `jellyfin-sso.sh --check` only while that is configured. The tree is opened from `CONFIG_ROOT` down by descriptor, `jellyfin`, `data` and `plugins` each without following a link, and nothing below is opened but a directory, so a link is read and never followed, and a pipe is never waited on. `GET /Plugins` is not compared: it is Jellyfin's own account, which a compromised Jellyfin gives; it lists what loaded at the last start, so not a plugin planted since; and it lists Jellyfin's six built-in providers beside the plugins, which would need a list of their own kept with each release. A converge that installs a pin removes every other version of that plugin first, as before, so an old one planted while the pin was missing is named by `--check` alone. With `JELLYFIN_INTRO_SKIPPER=false` the converge removes Intro Skipper as Jellyfin's account, from the plugins directory's parent, as `jellyfin_plugin` removes a version: that account owns the tree, so the removal reaches nothing it could not already remove | Judging the pins' directories alone, as before, passed a third plugin, an assembly in `configurations`, a link and a pipe for good (section 8). Following a link at `data` or `plugins` judges whatever it names on the host, while Jellyfin resolves it inside its container and may load from elsewhere. Deleting what is found destroys the evidence of a compromise along with an administrator's plugin. Allowing the SSO plugin's directory while single sign-on is off passes a plugin nothing holds to its pin. Running `plugins` before `sso` again stops `make reload` at `plugins` whenever the SSO pin moves, on the very version `sso` replaces (section 8) |
| **Unpackerr serves nothing and keeps no history on disk**: `[webserver] listen_addr = ""` and `keep_history = 0` in its rendered configuration (2026-10-27) | 1.0.0 adds a web interface and an API, listening on `0.0.0.0:5656` unless `listen_addr` is empty, that read and rewrite its configuration, the \*arrs' API keys with it (`pkg/unpackerr/webserver.go` and `configapi.go` at 1.0.1). With no `ui_password` it makes one at every start and logs it in clear, makes an admin API key, and tries to write both into its configuration, which the read-only `/config` refuses (`password.go`, `apikeys.go`); with history on, it keeps `unpackerr.history.jsonl` beside that file, to resume an extract after a restart, and the same mount refuses every write (`historyfile.go`). Run with the template of before: 5656 listening, the password in the log, and five write errors; with this one: "Webserver Disabled", nothing listening and nothing written, the extract the same (section 8). 0.16 listened only with `metrics` on, and kept no history on disk | The defaults put a password in the log, which the gateway's Dozzle shows, and an API on `media_apps` that hands out the \*arrs' keys to whoever holds it; making `/config` writable to quiet the errors would let that API rewrite which servers Unpackerr trusts |
| **Unpackerr starts under `.env`'s `UMASK`**: its entrypoint is the image's shell, `umask "$$UMASK" && exec /unpackerr`, with `UMASK` in its environment (2026-10-27) | Unpackerr reads no `UMASK`, and Docker starts it under `0022`, which takes the group's write from the template's `file_mode` and `dir_mode`: at 1.0.0 an extract landed `0644`, so no other member of `PGID` could change it (`pkg/unpackerr/start.go` at 1.0.1 logs the umask and sets none; section 7, item 43). The shell sets `.env`'s, as the \*arrs and Tdarr apply it, and `exec` hands PID 1 to the binary, the image's own entrypoint, which still takes the stop signal. Run through Compose on this definition: at `002` both files of an archive landed `0664` and its folder `0775`, at `022` `0644` and `0755` (section 8). `validate.sh` fails another entrypoint, or a `UMASK` other than `.env`'s | Without it the extracts are `0644` again; a umask written into the entrypoint parts from `.env`'s; an image that drops `/bin/sh` or moves `/unpackerr` stops at start, which a pin move must check |
| **Decluttarr in test mode, Janitorr in dry-run** until told otherwise | Both delete things. Private-tracker torrents are tagged `Obsolete` rather than removed, and removed only once seeding is done, because an early removal there is a hit-and-run | Starting live removes what nobody has seen it would remove |
| **Homarr v2.11.1, rebuilt here without jsDelivr**: `media-homarr:v2.11.1`, from `images/homarr` over `ghcr.io/homarr-labs/homarr:v2.11.1`, pinned by tag; its digest when chosen was `sha256:f7b31d2dee7b14cfaabd78a5e844362ccd736d09c1b5b4d498b0f2d21c0d17d0` | The owner asked for Homarr V2. v2.1.2 was its newest stable release when chosen; v2.3.0, released 2026-10-07, replaced it on 2026-10-08, the newest then. Every behaviour `homarr.sh` relies on was read in its source at that tag, commit e8d67b9b0, against v2.1.2's, 473b6cb7c: no migration, every procedure it calls taking and returning what it did but for one field more from `user.getById`, the same procedures open to a caller with no session, and sign-in, the entrypoint, `run.sh` and the runtime libraries unchanged. It builds with Bun now, on a runner of `alpine:3.24.1` with Node's binary copied in. A stand-in built from it as v2.1.2's was bootstrapped, converged, held drift and signed in as v2.1.2's did, and took over a v2.1.2 database with nothing in it changed (section 8). v2.4.0, released 2026-10-09, replaced it on 2026-10-10, read and not run: GHCR's blob host refuses this session, and no stand-in was built, since every path `homarr.sh` takes runs source unchanged from what v2.3.0's stand-in ran. On 2026-10-11 a stand-in built the same way from v2.4.0's own tag bootstrapped, converged, held drift and drew both boards with the header (section 7, item 17; section 8). Its source, commit cd126e8df, against v2.3.0's: no file changed under `packages/db`, so no migration and v2.3.0 still runs on its database, nor under `packages/definitions`, `validation`, `server-settings`, `cron-jobs`, `cli` or `redis`, `scripts/` (the entrypoint and `run.sh`) or `nginx.conf`. `packages/api` lost one procedure, the onboarding's `returnToWelcome`, which `homarr.sh` never calls, so the 46 it calls, and every one open with no session, are as they were; `packages/auth` gained one client export; under `apps/nextjs/src/app/api` only the uploaded-image route changed, to answer with an ETag. Every Homarr file cited here is the same but two, whose cited parts are: the custom CSS's `<style>` in `[locale]/layout.tsx`, and the notebook's extensions, given an image attribute for a snapshot's replay alone. The lockfile moves no version and adds two packages, the runner is `alpine:3.24.2` for 3.24.1, and the amd64 image has 13 layers, as v2.3.0's. New, and off here: a board playground at `/debug/board` behind `ENABLE_BOARD_DEBUG`, whose preview sits outside the session guard, so `validate.sh` now fails the stack if it is turned on. The rest is the pages, among them bookmark groups, Docker filter options and a snapshot any viewer can download of what their browser holds, the widgets' request cache, reworked for speed, and integrations not used here (section 8). v2.6.0, released 2026-10-15, replaced it on 2026-10-17, the newest stable release then, with v2.4.1 of 2026-10-10 and v2.5.0 to v2.5.2 of 2026-10-13 between: commit a25fadb18, amd64 and arm64. Its source against v2.4.0's, 52 commits and 474 files, 36 of them translations: one migration, `0049_add_api_key_oauth_provenance`, four nullable columns on `apiKey`, so v2.4.0 still starts on its database; every one of the 55 procedures `homarr.sh` called takes and returns what it did but `apiKeys.getAll`, which now names each key's OAuth client, and `user.initUser`, which now refuses a second first administrator in the same transaction; three procedures are new, two for a user to list and revoke their own OAuth keys and `widget.releases.getServiceVersions`, open as the other widgets' are (section 7, item 19). `packages/auth` is the same but for a groups claim given as one string, now read as a list, and an expired session refused on the websocket; MCP's OAuth now asks consent on a page of Homarr's own and limits registrations by address. The entrypoint, `redis.conf`, the server settings' defaults, the background jobs and their schedules, the secrets of the integration kinds used here, the kinds each widget `homarr.sh` places takes from them, and the CLI's `reset-password` are the same. `run.sh` and `nginx.conf` now hand Next.js each client's address with a secret made at every start, and test nginx's configuration before starting it; `HOMARR_TRUSTED_PROXIES`, unset here, trusts no proxy's forwarded address. The runtime libraries are the same, version for version: Next.js 16.3.6, Auth.js 0.41.3, tRPC 11.18.0, better-sqlite3 12.11.1, TipTap 3.31.3, DOMPurify 3.4.11; the lockfile adds a Tabler icon sprite. The amd64 image has 14 layers, the new one `scripts/trusted-proxies.mjs`, on the same `alpine:3.24.2`. v2.4.1 took the board playground, its switch and the snapshot download out again, and since v2.5.0 Homarr seeds its assistant on, which `homarr.sh` now holds off (the assistant's row). A stand-in built from the tag as v2.4.0's was bootstrapped, converged, held 29 kinds of drift, drew both boards with the banner, and took over a v2.4.0 database with its sessions, nothing in it changed but the migration and the assistant (section 8). v2.7.0, released 2026-10-20, replaced it on 2026-10-22, the newest stable release then: commit 18405bfb1, amd64 and arm64. Its source against v2.6.0's, 38 commits and 308 files, 36 of them translations: nothing under `packages/db`, so no migration, and v2.6.0 still starts on its database; of the procedures `homarr.sh` calls only `integration.update` changed, now reusing the stored secrets only for the same URL, where `homarr.sh` sends the key every time; the integration middleware loads only the caller's own grants and its groups' (the group permission's row); and `icons.detectFavicon` is new, behind `app-create` and doing nothing under `NO_EXTERNAL_CONNECTION`. The session's payload is now a fixed set of fields, and an app's link is no longer refused for a `javascript:` scheme (#7238), where `homarr.sh --expected` holds every app's to `http` or `https`. The entrypoint, `run.sh`, `nginx.conf`, the Dockerfile, `redis.conf`, the seed, the server settings' defaults, the background jobs, the CLI, the integration kinds used here and the widgets `homarr.sh` places are the same, but for the calendar's new `viewMode` option, left at its default, and the downloads widget's query, which now asks qBittorrent for its torrents a sorted page at a time; the lockfile moves no version, adding `@mantine/schedule` 9.6.0 and `rrule` 2.8.1. The runner is still `alpine:3.24.2`, its first layer 3.24.2's, and the amd64 image has 14 layers. Its DNS cache is on by default again, which the stack turns off (the DNS cache's row). Read and not run: GHCR's blob host refuses this session, Docker Hub holds no copy, and a stand-in's build needs more disk than the test host had to spare (section 8). v2.8.2, released 2026-10-23, replaced it that day, the newest stable release, with v2.8.0 of 2026-10-22 and v2.8.1 of 2026-10-23 between: commit 3c3c3314c, amd64 and arm64. Its source against v2.7.0's, 21 commits and 151 files, 36 of them translations: nothing under `packages/db`, so no migration, and v2.7.0 still starts on its database; no procedure added or removed, and none `homarr.sh` calls changed. The entrypoint, `run.sh`, `nginx.conf`, `redis.conf`, the seed, the server settings' defaults, `packages/auth`, the CLI, the integration middleware, the integration kinds used here and every other Homarr file cited here are the same; of the widgets `homarr.sh` places only the calendar changed, gaining `hideHeader`, off by default, and Jellyfin's release tiles now name an episode's series. The Dockerfile moves Node.js to 24.22.1, a security release, and Bun to 1.4.3, and v2.8.1 Next.js to 16.4.2 for its security fixes; the runner is still `alpine:3.24.2`, and the amd64 image has 14 layers. v2.8.0 also took out the custom widgets' network filter (#7120): a custom widget's HTTP source may now ask any address Homarr reaches, as an integration's already could; only `admin` makes one, which here only `credentials-admin`, the script's account, holds, and the declaration makes none. Read and not run, as v2.7.0 was (section 8). v2.9.0, released 2026-10-24, and v2.9.1 of 2026-10-25 replaced v2.8.2 on 2026-10-27, read first, GHCR alone carrying the image, and run the same day from a copy on Docker Hub at GHCR's own digest (below). One migration, `0050`, a `user_item_state` table for a widget's per-person state. Three changes reach `homarr.sh`, which now meets each: an app's widget opens by `openIn`, `newTab` here, in place of `openInNewTab`, and saving a board rewrites the old key to the new (`normalizeAppWidgetOptions`, `packages/validation/src/app.ts`), so declaring the old one would read as a difference at every run and fail the read-back; an upload answers each file as `{id, url}`, where it answered the ID alone (`packages/api/src/router/medias/media-router.ts`); and saving a board refuses a placement past its section's columns, which `homarr.sh` already refuses in the declaration. Uploads take MP4 and WebM besides the five image types, each but SVG checked by its first bytes (`packages/validation/src/media.ts`), and the media route answers HEAD and ranges, still without a session and with the same DOMPurify 3.4.11 profiles for SVG. Unchanged: the entrypoint and `run.sh`, the invite checks, the middlewares, the definitions and the widget map, the stats providers, the DNS cache, Redis, the environment schemas, the server settings and the cron jobs; the runner is Alpine 3.24.3 with Bun 1.4.4. Run on 2026-10-27 from `garage1118/homarr`, a Docker Hub copy whose v2.8.2 and v2.9.1 carry GHCR's index digests, pulled by digest: the old `homarr.sh` set v2.8.2 up from empty, Compose recreated it on v2.9.1, and the new `--check` found nothing to change over v2.8.2's data, the app widgets' `openIn` included, as two converges then confirmed; from empty, v2.9.1 took the whole declaration, the header image's upload with it, in 24 seconds, and a second converge changed nothing (section 8). v2.10.0, released 2026-10-30, replaced it the same day, read and run: 29 commits, the image GHCR's and `garage1118/homarr`'s at one digest. No migration, and nothing changed under `packages/db`, `validation`, `core`, `cron-jobs` or `redis`, in the entrypoint, `run.sh` or the middlewares, or in `packages/definitions` but for two integrations not used here, Homebox gaining an API key and WUD a personal access token; every Homarr file cited here is the same. Two changes reach this stack. The image declares a health check, the one `stacks/dashboard.yaml` already gives it. And a branding setting, `showSignInMarquee`, hides the sign-in pages' backdrop, every integration's icon drawn from `cdn.jsdelivr.net` in the visitor's browser (`packages/onboarding/src/onboarding-auth-shell.tsx`): the sign-in page as served carried 776 such URLs, which `NO_EXTERNAL_CONNECTION`, keeping Homarr itself from jsDelivr, never reached. The declaration turns it off, and `homarr.sh` holds it with the other branding defaults. The Dockerfile pins its base images by digest and upgrades Alpine's packages as it builds. Run on 2026-10-30 as v2.9.1 was (section 8): the old `homarr.sh` set v2.9.1 up from empty, Compose recreated it on v2.10.0, the new `--check` named the marquee alone, a converge set it and the sign-in page then carried 2; from empty, v2.10.0 took the whole declaration in 26 seconds, and a second converge changed nothing. v2.10.1, of 2026-10-30, replaced v2.10.0 on 2026-11-03: its one change moves `@tabler/icons` to ^3.50.0. Run on 2026-11-03 as v2.10.0 was (section 8): `homarr.sh` set v2.10.0 up from empty, Compose recreated it on v2.10.1, its `--check` passed, a converge changed nothing, and from empty v2.10.1 took the whole declaration in 28 seconds. From 2026-11-03, as the owner asked, Homarr sends no browser to jsDelivr. Its code names jsDelivr for every integration's and sample widget's icon, which its widgets drew on the boards, so the stack builds `media-homarr` over upstream's image: every address its code gives jsDelivr, in Next's server and client chunks, the seed and migration bundles and the CLI, is rewritten to `ORIGIN`, `https://mediahub.${DOMAIN}`, under `/icons/`. Absolute, since its seed refuses a sample widget's icon that is not an HTTP or HTTPS address and Homarr then stops at start (`seedDefaultCustomWidgetsAsync`, run). The 17 icons its pages showed, the integrations', the declared apps', its logo, the sign-in page's wordmark and the language menu's live translation, come from one commit of homarr-labs/dashboard-icons (Apache 2.0), each checked against a sha256, and Homarr serves them from Next's `public/`; any other answers 404 and draws nothing. The declaration names those paths, relative, which `homarr.sh` requires and `validate.sh` holds to the Dockerfile's list; the build fails if any file outside `node_modules` and the source's tests still names jsDelivr. A database upstream's image made keeps two sample widgets whose stored copies name jsDelivr, which `homarr.sh` removes and Homarr's next start seeds again from this image. The image is upstream's with one layer of 23.9 MB, built in under 30 seconds and never pulled; `setup.sh`'s stack step and `make build` build it. Run on 2026-11-03 from empty and over upstream's database, in Chromium (section 8). v2.11.1, of 2026-11-05, replaced v2.10.1 on 2026-11-06, read at its tag against v2.10.1's. Its image is built on Debian 13, not Alpine, with Node 24.22.2 and Redis 8.8.0's own binaries, nginx's pid under `/run/nginx`, and `setpriv` dropping to PUID where `su-exec` did (`Dockerfile`, `scripts/entrypoint.sh` and `run.sh` at v2.11.1). It has neither wget nor curl, so its own health check asks through Node, and so now does the stack's, which `validate.sh` holds. API keys gain a read-only flag, and `apiKeys.create` takes an object or nothing, refusing the `null` a call with no input sends, so `homarr.sh` asks for a key that writes and fails a run on a read-only one. An integration may carry an external address, optional. The nginx template, every integration's icon, every file cited here and the outside addresses its code names are the same. Run on 2026-11-06 (section 8): `homarr.sh` set v2.10.1 up from empty, Compose recreated it on v2.11.1, healthy in 7 seconds, and its `--check`, two converges and a `--check` passed; from empty, v2.11.1 took the whole declaration in 24 seconds once `homarr.sh` sent the key's object | Moving the pin unread: `homarr.sh` speaks Homarr's internal tRPC API, which no release promises to keep, and Homarr migrates its database one way, so `make backup` comes first (docs/05-operations.md); upstream's image alone sends each browser to jsDelivr for every icon, and a release whose icons move needs them fetched here |
| **Homarr is declared** in `config/static/homarr/dashboard.yaml`, converged by `homarr.sh`, and `make smoke` fails drift | Homarr keeps its configuration in its database and offers its UI to change it; a declaration is reviewed, survives a lost database, and is what the next reload puts back. Each part is read back, compared and repaired only where it differs: every server setting, held to the file or to Homarr's default where the file says nothing (`packages/server-settings/src/index.ts`), the background jobs an administrator may switch off or reschedule, held on and at the schedules Homarr gives them (`packages/cron-jobs/src/jobs`), the search engine, apps, integrations, groups, boards by item ID with each item's kind, options, integrations and positions, the boards' settings and layouts, permissions, home boards, API keys, invitations, accounts and providers, and its assistant, held off (its row). An integration is rewritten only when it differs or its stored key fails Homarr's own connection test, since no read returns a key, so a second converge changed nothing: a logical dump of the database was the same either side of it (section 8). `--expected` resolves the file without Docker, and `validate.sh` fails one it could not converge. Not read back: trusted certificates and hostnames, custom widgets, the assistant's settings but whether it is on, and uploaded images but the header image's, `homarr-converge`'s own named `header-` (the banner's row), which only an administrator, the converge key, can change. Run on the stand-in, a branding `customCss` that injects into every page, a changed app name and `crawlingAndIndexing.noIndex` off each passed the previous `--check` and fail this one, and a converge puts them back; so with the status pings' job switched off and the icon updater rescheduled, which passed `--check` before the jobs were read (section 8) | Changing a board in Homarr's UI: the next reload undoes it, and the change is recorded nowhere |
| **One search engine, Jellyfin's**, declared | Homarr seeds Google's, YouTube's and its documentation's at every start that finds none (`packages/db/migrations/seed.ts` at v2.7.0), so declaring none would last only to the next restart. Jellyfin's web client searches from `#/search?query=` (`src/apps/legacy/routes/search.tsx` L15 at v12.2), and a search then goes to the library and nowhere else. The design left search engines out; this row is the change, an owner's to reverse | `search_engines` emptied: `homarr.sh --expected` refuses it, as the three would be back after any restart |
| **Homarr signs in through Authentik alone**: `AUTH_PROVIDERS=oidc`, and one local account, `homarr-converge`, the script's | With `credentials`, Homarr offers a password sign-in that never meets the second factor, and invitations and registration with it (`packages/api/src/router/invite/checks.ts`). Homarr's onboarding is first come, first served (`/api/onboarding/claim`), so the account and its API key are made before the service starts on a database without them, on a one-off with `credentials` on that publishes nothing. Whether one is needed is read from the database Compose would start Homarr on, not from `.env`: `homarr.sh` reads its onboarding step with the image's own node, in a container with no network, and makes the account wherever the database is missing or not `finish`, whatever `HOMARR_API_KEY` holds, as after a lost disk or a restore from before the profile was on, and fails rather than start Homarr on one it cannot read, after waiting five seconds for a write of Homarr's, which locks the whole file. Who finished the onboarding is not read: a database finished on Homarr's own page is left to the converge, which fails on it, naming the remedy. The password is generated, used once and never stored; a lost key is replaced through Homarr's CLI, `reset-password`, on the same one-off. The stack step, `make up`, `make restart`, `make update`, `make dashboard` and `make restore` bootstrap before Compose starts Homarr, and stop there, starting no service, when the bootstrap fails. Run on the stand-in: with a key in `.env` and `CONFIG_ROOT/homarr` emptied, `--bootstrap` made the account and a new key on the one-off, Compose then started Homarr at `finish`, and an anonymous onboarding claim was refused (section 8) | `credentials` in `AUTH_PROVIDERS` is a way in around Authentik. A plain `docker compose up -d` with the profile on, before `homarr.sh` has onboarded the database Homarr finds, starts Homarr with its onboarding open to the first person through Authentik who opens it |
| **Homarr is at `mediahub.${DOMAIN}`**, the gateway's route, and signs out to the outpost's `sign_out` there | The owner asked on 2026-10-05 for the media server's dashboard to have an address of its own, not `home`, and chose `mediahub`. The name is the gateway's: its routers, the forward-auth provider's host and the client's redirect URI (its AGENTS.md section 5). Here it is spelled once, in `AUTH_LOGOUT_REDIRECT_URL`: Homarr builds its sign-in redirect from the host it is asked on, and `homarr.sh` asks the VM's own port. The gateway's `validate.sh` holds that URL to the host its Homarr client's redirect URI names | Renaming it here alone sends a sign-out to a host whose outpost holds no session, so it ends nothing and the next visit signs straight back in; the gateway's `make validate` fails it |
| **Homarr may reach the Pi's 443**, from its fixed `172.30.2.75` on `media_ingress`, with `auth.${DOMAIN}` pinned to `PI_LAN_IP` by `extra_hosts` | As Jellyfin's row: the code is exchanged server to server, and Homarr is then one more LAN client through Traefik. `media_ingress` has no DNS path off the VM, so the name is pinned, not resolved. Homarr trusts Node's bundled roots and `/appdata/trusted-certificates`, not `NODE_EXTRA_CA_CERTS`, which the gateway's public wildcard does not need. Tested in a stand-in: its address opened the Pi's 443; a neighbour at a dynamic address, the Pi's 80 and another LAN host's 443 did not; with the rule moved below ingress's drop, Homarr's did not either; and with Homarr's packets to it dropped, `homarr.sh --check` named this VM's firewall | Widening the exception to `media_ingress` hands the Pi's routes to Jellystat and whatever joins it later |
| **The media board is view-only, and requests are made in Seerr**; Seerr's and Jellyfin's integrations are on the admin board alone | Homarr asks Seerr with its administrator key only, so a request through Homarr's widget is made as Seerr's first user, approved at once and outside each person's quota, and `interact` lets whoever holds it approve or decline everyone's (`overseerr-integration.ts`; Seerr's `server/middleware/auth.ts`). An integration on a board opens every query of it to the board's viewers (`integration-query-permissions.ts`), through every widget that takes its kind, wherever that widget is (`createManyWidgetIntegrationMiddleware` checks kinds, not boards), so Jellyfin's would show every media user what everyone is watching, and Seerr's everyone's requests. The owner chose on 2026-10-05 to show both to `gateway-admins` alone, on the admin board: what is playing and what Jellyfin added last, and everyone's requests with their counts, which `gateway-admins` may approve or decline. `--expected`, so `make validate`, refuses a widget on either on a board any other group views. Run on the stand-in: alice, in `jellyfin-users`, got 403 from every query of Jellyfin and Seerr, from approving a request and from Seerr's search; bob, in `gateway-admins`, read them all and approved one, which reached Seerr (section 8) | Adding Seerr's request widget, or Jellyfin's "recently added", to the media board; `make validate` refuses either |
| **Homarr reads every service here it has an integration for**: the \*arrs, Bookshelf as Readarr, qBittorrent, Bazarr, autobrr, Jellyfin, Seerr and Jellystat, each with its key from `.env`; not Tdarr or gluetun | The owner asked on 2026-10-05 for the \*arrs', Jellystat's and the rest's integrations. Each kind is one Homarr v2.7.0 reads with an API key alone (`packages/definitions/src/integration.ts`), and Bookshelf kept Readarr's API, so it is a `readarr`. Profilarr and Dispatcharr have no integration at that tag. Tdarr sits on `direct` alone, which Homarr does not join, and gluetun's control server answers on its own loopback with a role for its version alone (`config/static/gluetun/auth.toml`): reading either needs a new network path, or a wider control server on the kill switch's container, and the owner chose to leave both out. The media board gets the \*arrs' calendar, Bookshelf's included, and Jellystat's four counts of the last 30 days' plays by kind, which are all Homarr can ask Jellystat for (`packages/integrations/src/stats/providers/jellystat.ts`); the rest go on the admin board. A key that only its app makes - Jellyfin's, Seerr's, Jellystat's, autobrr's or Bazarr's - may be empty: its integration then waits, with every widget it leaves with none, and `homarr.sh`, `make validate` and `make smoke` say where to get the key, rather than failing an install before the apps have started. Homarr tests Jellyfin with `/System/Ping`, which Jellyfin answers to anyone (`SystemController.cs` L102-106 at v12.2), so a stale key passes Homarr's own test: `homarr.sh` also puts the stored key to `/System/Info` through Homarr's `integration.request`, which needs full access, `homarr-converge`'s alone, and a refused key is a difference a converge repairs (section 8). A widget on one profile's integrations alone carries that profile | Tdarr or gluetun's control server on `media_apps` for a widget: each widens what reaches what. A widget on one profile's integrations declared without that profile: `make validate` refuses the declaration whenever the profile is off |
| **The media board shows what the server costs to run**: a `notebook` whose table `homarr.sh` works out from `costs:` in `dashboard.yaml`, in Australian dollars per month and per year, as at the date declared | The owner asked for the running cost to be in front of the media server's users, household and outside alike. The figures sit in the declaration, reviewed with the rest, and the table is computed rather than typed, so a total cannot disagree with its lines: electricity is each device's watts over 8,766 hours at the tariff, a monthly bill counts twelve times a year, and hardware is its price over its expected years. A figure not yet known is null, shown as a dash and left out of every total, and `make validate` lists each. The HTML is the form Homarr's editor saves (TipTap 3.31.3 with the notebook's extensions, `notebook.tsx` L154-230 at v2.7.0, v2.3.0's again now that v2.4.0's image attribute for a snapshot's replay has gone), so it reads back byte for byte and a save from the UI would leave it as it is; `showToolbar` and `allowReadOnlyCheck` are false, and no integration feeds it. Only `modify` on the board changes it (`widget.notebook.updateContent`, `widget.options.saveItemOptions`, `board.saveBoard`), and no group holds that | Typing the figures into Homarr's own notebook leaves them unreviewed and outside `--check`; giving a group `modify` lets its members rewrite what every viewer reads. Everyone who views the media board sees the table, outside users over WireGuard included, so it holds only what the household is content to share (section 7, item 22) |
| **Homarr's look is `config/static/homarr/custom.css`**, its custom CSS, named by `css:` in `dashboard.yaml` and held by `homarr.sh` like every other server setting | The owner gave the stylesheet on 2026-10-05, and it is kept as given, but for the banner's rule, added at its end on 2026-10-11 (the next row). A file of its own reads and diffs as CSS, where a YAML block scalar would not, and is checked like the rest: `--expected` refuses a name that is not a `.css` file beside the declaration, a file that cannot be read or is not UTF-8, one over the 16,384 characters Homarr keeps, counted as JavaScript counts them (`packages/server-settings/src/index.ts`), with the header image's rule where `header:` names one, one holding `</`, and `settings.branding.customCss` beside `css:`. A byte-order mark is dropped: in a `<style>` it voids the first rule, here the `:root` that holds every colour. Homarr renders the text unescaped in a `<style>` in every page's head, the sign-in page included (`apps/nextjs/src/app/[locale]/layout.tsx`), so the look is everyone's, and `--check` names a difference by length and SHA-256, not by the text | Restyling in Homarr's settings: `make smoke` names the difference and the next reload puts the file's back. A stylesheet grown past 16,384 characters fails `make validate` before Homarr's own schema refuses it at `make dashboard` (`brandingServerSettingsUpdateSchema`, `packages/api/src/router/serverSettings.ts`), and one holding `</` fails it rather than ending Homarr's `<style>` early |
| **The boards open under the household's banner**, `config/static/homarr/purplecoral-header.jpg`, which `header:` in `dashboard.yaml` names (2026-10-11): `homarr.sh` uploads it as a media of `homarr-converge`'s named for its content, `header-` and the first 12 hex of its SHA-256, ends the custom CSS with a rule setting `--header-image` to its address and `--header-content` to `""`, and removes the account's other `header-` medias once the CSS has moved off them; `custom.css` draws it as the `::before` of the board's canvas | The owner asked on 2026-10-11 for the image given as the header of the dashboards. It is the household's purplecoral banner, a JPEG of 2064 x 512 and 55,311 bytes (SHA-256 `3a17116c1559...`), whose EXIF block and a 13.8 KB APP11 segment were dropped losslessly before it came here. It cannot be inlined: as a data URI it would be some 74,000 characters, where Homarr keeps 16,384 of custom CSS. Homarr serves an uploaded media at `/api/user-medias/<id>` to anyone, with no session check (`apps/nextjs/src/app/api/user-medias/[id]/route.ts` at v2.7.0), and its CSP allows any image (`img-src * data:`, `next.config.ts`). The ID is `createId`'s, random, so it is known only after the upload: `media.uploadMedia`, which takes multipart form data that tRPC 11.18.0 hands the procedure untransformed (`formDataContentTypeHandler`) and answers as any other call. Named for its content, a changed file is a new media. `--check` judges the media by what its address serves, byte for byte but for an SVG, which Homarr rewrites as it serves it (DOMPurify; the next row), and names an image missing, a copy or an older one left over, and a CSS that differs; with the image missing it compares the CSS once it is there, since the rule names an ID not yet given. The banner's rule is static, readable CSS that draws nothing until the generated rule sets `--header-content` (`content: var(--header-content, none)`), so the file works with no header at all. It sits in the canvas, `main[data-advanced-focus-background] [data-board-canvas-content]::before`, and not in `<main>` as first designed: Homarr zooms the canvas to fit the window (`scaled-board-canvas.tsx`, the same at v2.7.0, whose wider UI scale above 100% touches neither the banner nor the cards' inset), so in it the banner has the cards' corners at every width, `--card-radius` zoomed alike, lines up with their edges by Homarr's own inset of each card, `calc(10px * var(--board-canvas-inverse-scale))` (`section-grid.module.css`), and pushes them down. In `<main>` it overhung the cards by 10 pixels a side at 1280 wide, with corners twice theirs (section 8). Its height follows the width as padding does: 35% of it on a phone, at most 208 pixels, and never under 12.5%, past which `cover` would crop the brand, about x 479 to 1585 and y 144 to 365 of the image; in a window 480 pixels high or less, a phone on its side, 12.5% alone. No viewport unit is used inside the canvas: Chromium 141 scales `vh` and `vw` there by the canvas's zoom, and another browser may not. `--expected`, so `make validate`, refuses a name that is not an image file beside the declaration, one that cannot be read, one that is not PNG, JPEG, WebP, GIF or SVG by its first bytes or whose name says another type, one over 32 MiB (`packages/validation/src/media.ts`), a stylesheet that does not use both variables, and custom CSS that with the rule, its ID counted at cuid2's longest, 32 characters, would pass 16,384 | Embedding the image in the CSS: Homarr refuses a stylesheet that long. Uploading it in Homarr's UI instead: its ID is one the CSS does not name, and `make smoke` names it until `make dashboard`. Moving the rule into `<main>`: its edges and corners no longer match the cards'. Replacing `custom.css` with a new theme and no banner rule: `make validate` refuses the declaration until the rule is back or `header:` goes |
| **An SVG banner is held to what Homarr's sanitiser keeps** (2026-10-16): `--expected`, so `make validate`, refuses an SVG that does not parse as XML, has no `<svg>` root in the SVG namespace, or holds an element DOMPurify's svg and svgFilters profiles drop, such as `<use>`, `<foreignObject>` or `<script>`; `make dashboard` and `make smoke` judge what an SVG's address serves by its parsing as XML and by the elements in the SVG namespace the file draws with, each counted | Homarr v2.7.0, as v2.4.0 and v2.6.0, runs an SVG media through DOMPurify's `sanitize` with those two profiles as it serves it (`apps/nextjs/src/app/api/user-medias/[id]/route.ts`; isomorphic-dompurify 3.18.0, DOMPurify 3.4.11 and jsdom 29.1.1 in its `bun.lock`), which drops every element outside the profiles' lists and writes what is left back as HTML. A banner drawn through `<use>`, as Illustrator's symbols, Figma's image fills and cairo's glyphs are, came out as the empty fallback box while `make validate`, `make dashboard` and `make smoke` passed it: the last two compared only the Content-Type. The list in `homarr.sh` is DOMPurify 3.4.11's, and refuses such a file before anything is uploaded. What is served is judged as well, because two files the list passes came out with nothing drawn in the run: an Illustrator export whose namespace is an entity, which the HTML parser leaves unexpanded, and an Inkscape file with a non-breaking space, written back as `&nbsp;`, which XML does not define (section 8). A file that does not parse as XML is refused even where Homarr's parser would repair it, since a browser would then be given something other than the file. Attributes the sanitiser drops are not compared (section 7, item 40) | Comparing an SVG's served bytes with the file's: Homarr rewrites every one, so none would pass. Taking `<use>` off the refused list: the banner is an empty box that every check passes. Judging a served SVG by its Content-Type alone, as before |
| **A replaced header image is removed only once the custom CSS Homarr holds no longer names it** (2026-10-16), read back after the settings are saved; `--check` says which image the stored CSS names | The banner row promised it, but the converge removed the replaced images whenever the save did not raise, so a save Homarr acknowledged and did not keep, which the settings check reports, left the CSS naming an image already deleted, and every board drew the empty box until a later converge's save held. In v2.7.0, as v2.4.0 and v2.6.0, `saveSettings` and `getAll` read and write the branding setting in the database directly, so that takes a write lost after it was acknowledged, which is the case the read-back exists for. `--check` called the declared image the one the custom CSS names after an upload whose settings save had failed, while the CSS still named the old one (section 8) | Removing the replaced images straight after the save, as before: a lost save leaves the CSS on a deleted image |
| **One group permission, `gateway-admins`' `integration-interact-all`**; boards hold `view`, no integration holds a grant of its own, and only `credentials-admin`, which holds `homarr-converge` alone, is `admin` | Up to v2.6.0, as at v2.3.0 and v2.4.0, Homarr counted every group's grant on an integration as the caller's, member or not, and a grant of any kind made the integration answer its queries to a caller with no session (`packages/api/src/middlewares/integration.ts`, `packages/auth/permissions/integration-permissions.ts`). Run against Authentik 2026.8.3 with `interact` granted to `gateway-admins` on each integration, alice, in `jellyfin-users` alone, paused every torrent and tested every indexer by their IDs, and a request with no session read qBittorrent's torrents. A global permission counts only for the groups a user is in (`packages/auth/callbacks.ts`): with `integration-interact-all` on `gateway-admins` and no grant on any integration, the same calls got 403, and bob, in `gateway-admins`, paused torrents and tested indexers from the admin board. It changes nothing a converge would undo, which is why no group holds any other: what each group may see is in the file. `everyone` holds nothing and has no home board, and users, made by Authentik sign-ins, hold nothing of their own. The owner's split is held by `--expected`, so `make validate`: it refuses `interact` on any group but `gateway-admins`, and a widget on qBittorrent, Prowlarr, Jellyfin or Seerr on a board any other group views; both passed before, and fail now (section 8). v2.7.0's middleware loads only the caller's own grants and its groups' (#7243, `getCallerPermissionRelationsAsync`), as Homarr's other readers of them already did, so a grant counts for its holders alone; read, not run. That changes nothing here: the global permission is all the split needs, and a grant made in the UI is still drift | A grant on an integration again, for any group: up to v2.6.0 it was everyone's who named the integration, and going back to v2.6.0, which no migration prevents, would make it so again. A wider permission for `gateway-admins` "to manage it from the UI": each change made with it is undone by the next reload |
| Homarr on **the PUID path, with CHOWN, DAC_OVERRIDE, SETGID and SETUID**; root file system writable | Its `run.sh` rewrites `/etc/nginx/nginx.conf` at every start and runs nginx and Redis in the container; its entrypoint chowns `/appdata` and nginx's paths, then drops to `PUID` with `su-exec` (`scripts/entrypoint.sh`, the same from v2.3.0 to v2.8.2). With `user:`, nginx's root-owned paths are not writable and it never listens. Each capability was removed in turn on the stand-in, and Homarr stopped where it is needed: the chown of `/appdata`, a `mkdir` in it, `setgroups`, `setuid`; again at v2.6.0 (section 8). FOWNER and KILL, which the linuxserver images get, are not | `read_only: true` or a `user:` stops the entrypoint before Homarr serves; dropping any of the four stops it at that step |
| **Homarr reaches out for nothing itself**: `NO_EXTERNAL_CONNECTION=true`, `ENABLE_DOCKER=false`, status pings to the services' own health paths on `media_apps` | Without the first, Homarr sends analytics and asks GitHub, jsDelivr and a weather service; with Docker on and no host given it reads `/var/run/docker.sock` (`packages/docker/src/singleton.ts`), never mounted here. The public addresses have no DNS path from `media_ingress`, so a ping there would fail every minute. `validate.sh` fails other values, and a `_FILE` variable the entrypoint would read in their place. Its assistant, which Homarr seeds on whatever these say, is held off (the next row) | Docker turned on, with the socket mounted to make it work: root on the host for whoever reaches Homarr's administrator |
| **Homarr looks names up as the system does, `/etc/hosts` first**: `ENABLE_DNS_CACHING=false` (2026-10-22) | From v2.7.0 Homarr caches the names it resolves unless this is false (`packages/core/src/infrastructure/dns/env.ts` and `init.ts`, #7207), as at v2.0.0; from v2.1.0 to v2.6.0 the cache was off unless turned on, so no Homarr run here had it. The cache, dns-caching 0.2.9 as `bun.lock` pins it, replaces Node's `dns.lookup`: it asks the resolver for A and AAAA records first and reads `/etc/hosts` only when that fails, keeps an answer five minutes at least (`forceMinTtl`), and once a name stops resolving goes on using the last address it had. Here Homarr reaches every service by its Compose name, whose address can change whenever the container is recreated, and Authentik's name through `extra_hosts`, which only `/etc/hosts` holds, with no DNS path off the VM. Upstream's research for #6997 reproduced, with the cache on, a request failing after a service was recreated at a new address and a hosts entry overridden, and its documentation at v2.7.0 and v2.8.2 says to set it false for both. `validate.sh` fails any other value, unset included, and an `ENABLE_DNS_CACHING_FILE`. Read in the source and in the library's published package, whose checksum is the lockfile's; not run, as no v2.7.0 or v2.8.2 image ran here (section 8) | Leaving it unset: after a `make reload` recreates a service at a new address, Homarr's widgets and `homarr.sh --check` ask the old one for five minutes or more, and Authentik's name goes first to a resolver that cannot answer it |
| **Homarr's assistant is held off** (2026-10-17): `homarr.sh` reads it with `assistant.getAdminConfiguration`, a converge turns it off with `assistant.clearCredentials`, and `--check`, so `make smoke`, fails it on | Since v2.5.0 Homarr seeds an assistant at every start that finds none, on, with its own hosted provider, `homarr` at `https://homarr.dev/api/ai/v1` and the model `homarr/model`, which needs no API key, whatever `NO_EXTERNAL_CONNECTION` says (`packages/db/migrations/seed.ts`, `seedAssistantConfigurationAsync`; `packages/definitions/src/assistant.ts` at v2.7.0). Every signed-in user is then offered a chat whose tools read what that user can read, sent to the provider once they sign in to Homarr's Community Workshop. Homarr has no way out to it from this VM, but the household would be offered it all the same, and nothing here declares one. `clearCredentials` turns it off and clears its model without asking the provider anything, where `updateConfiguration` asks the provider for its models first (`packages/api/src/router/assistant.ts`); the seed adds nothing where a configuration exists, so it stays off across restarts. Run on the stand-in: v2.6.0's first start on a v2.4.0 database seeded it on, which the previous `--check` passed and this one fails; a converge turned it off, and a restart left it off. With its configuration deleted, the next start seeded it on again, and the same followed (section 8) | Leaving it as Homarr seeds it: every member is offered a chat with a third party's model. Declaring a provider, hosted or local: it sees whatever the asking member can read, the admin board's integrations for `gateway-admins` included |
| **The gateway's Dozzle reads this VM's containers through Dozzle's agent** (`logs`), `media-dozzle-agent` on `media_ingress`, publishing 7007 on `VM_MEDIA_HOST`, at the hub's release, v11.4.1 | Asked for by the owner on 2026-10-17. The agent serves a hub the container list, each container's logs, stats, events and inspect, over gRPC with mutual TLS: each end presents one pair and trusts its certificate alone (`internal/agentcerts/certs.go`, `internal/container/agent/server.go` and `client.go` at v11.4.1), so the pair is the credential. The gateway's `DOZZLE_REMOTE_HOST`, a Docker API on the LAN, was the other way: a socket proxy here would answer anyone who reached it, with no credential at all, where the agent refuses a client without the pair (no certificate: alert "certificate required"; another pair: "unknown ca"; run) and the hub refuses an agent without it. On `media_ingress` it answers the Pi, and what the hub sends it reaches little: its Cloud link would go out from here, which the firewall drops, and its webhooks, which Dozzle sends to any private address (`internal/notification/dispatcher/webhook.go` at v11.4.1), reach only Homarr and Jellystat on the same network, whose ports the Pi reaches already. The hub's version, because the hub only marks an agent on another release outdated (`HostCard.vue` at v11.4.1) and an RPC either adds is one the other lacks: the gateway's `validate.sh` holds the two tags equal while `logs` is on. The profile is off by default, as `homarr` is, since it needs the gateway's pair; 16 MiB for the agent and 18 MiB for its proxy, measured, beside the VM's 6 GiB. From v11.4.1 the agent answers three reads more, a container's healthcheck runs, a network and a volume (`internal/container/agent/server.go`); its proxy refuses Docker's `/networks` and `/volumes`, so the hub's inspect drawer shows an error for those two, and the healthcheck runs, which only Dozzle Cloud's tools ask for, come from the container inspection it already serves (run on 2026-11-06, section 8) | Without the profile the gateway's Dozzle shows the Pi alone, and this VM's logs are read over SSH. On another network than `media_ingress` the agent could post the hub's webhooks to the internet or the rest of the house |
| **The agent reaches Docker through `dozzle-socket-proxy` alone**, docker-socket-proxy's image running this repository's whole policy (`config/static/socket-proxy/dozzle-agent.cfg`), **no network**, answering on a Unix socket in `media_dozzle_socket`, which the agent alone mounts beside it; **no other service mounts Docker's socket** | The agent checks nothing a hub holding the pair asks: start, stop, restart, remove, update, rollback, exec, attach and prune are each one RPC, carried out as asked (`internal/container/agent/server.go` at v11.3.5), and a hub's actions and shell switches live in the hub. Since v11.3.3 the agent logs each of them, at Warn with the error when it fails and at Info otherwise, naming the asking hub's address and its certificate's SHA-256, which is the pair's own, and an exec or attach as it starts as well (`internal/container/agent/audit.go`); commands and input are never logged. So Docker's socket is the boundary: the policy allows `HEAD` and `GET /_ping`, `GET /version`, `/info`, `/events`, `/containers/json` and a container's `json`, `logs` and `stats`, which is everything the agent called while a hub listed, streamed, inspected and charted (observed, through a proxy that logged each request), and refuses the rest, matched on the raw path. `GET /system/df`, which it asks for disk usage, is refused, as on the Pi; it logs that at Debug. From v11.3.5 a hub may also ask the agent what a prune would reclaim, `ListReclaimable`, which reads the same refused path; a hub asks only with its actions on, and the gateway's are off. Inspect stays allowed: refused, the agent logged an error on every container event and showed no health, ports or mounts (run). Run: every allowed read answered 200; a stop, restart, exec, attach, delete, archive, export, pull, prune, image list, disk usage, network and volume list, an escaped path and a dot-dot path answered 403; and a hub with actions and the shell on, holding the pair, was refused a stop, a restart, a remove and an update of a container here, which kept running. Before this no service mounted Docker's socket at all; `validate.sh` now fails any other that mounts it or a directory above it, takes it by `volumes_from`, or mounts the agent's socket volume, holds the proxy to no network, read-only with no capability, and the policy line for line, read as HAProxy reads it; `smoke.sh` compares the policy the proxy started from with the checkout's and asks it each allowed and refused request | The agent on Docker's socket, read-only or not, starts, stops, execs into and pulls for any hub holding the pair. The proxy on upstream's template serves archive and export, every file in every container. A policy changed in the checkout reaches the proxy only when it restarts |
| **The agent's pair is the gateway's, copied into `.env`** as `DOZZLE_AGENT_CERT` and `DOZZLE_AGENT_KEY`, the base64 of each DER on one line, **and reaches the agent as root's files**, which `host-prep.sh` writes to `/etc/selfhost-media/dozzle-pair/` and the agent binds read-only with `create_host_path: false`, never through its environment | `.env` is where every secret here lives, and the backup carries it encrypted. In the agent's environment, the key would be read by whatever reads container inspect, and the agent sends every container's environment to the hub; a file under `CONFIG_ROOT` would sit in a directory the stack's account owns, and in the plaintext archive. Dozzle reads a pair from `DOZZLE_CERT_PEM`, then from its files, then from the pair built into every copy of its image (`internal/cli/certs.go` at v11.3.5), which anyone holds, and since v11.3.3 warns at start when it falls back to that one (`internal/cli/agent_command.go`): so without both files Compose refuses to create the container, rather than the agent falling back to that. A new pair changes the agent's `selfhost.dozzle-pair` label, its certificate, so the next up recreates it to read the new files. `host-prep.sh` writes the files only with `logs` on and the pair set, each by a rename and only when it differs, and removes them otherwise; `validate.sh` holds the pair to what Dozzle asks of it, a certificate and its key authenticating each other both ways, as hub and as agent, and not expired, and the gateway's compares it with its own; `smoke.sh` checks the files' owner, modes and content against `.env` and that the running agent serves that pair and refuses a client holding none | A pair in the environment is every inspect reader's. Files missing with the bind's default would leave Docker to make empty directories, and Dozzle to present its image's pair. Without the label, a new pair reaches the agent only when something else recreates it |
| **gluetun's WireGuard key reaches it as root's file**, which `host-prep.sh` writes from `.env` to `/etc/selfhost-media/wireguard_private_key`, 0600, and gluetun binds read-only at `/run/secrets/wireguard_private_key` with `create_host_path: false`, **never through an environment** | In gluetun's environment the key was every inspect reader's, the gateway's Dozzle through the agent among them (item 41), and it is the one secret here that is an account elsewhere, the provider's. gluetun v3.41.3 reads each setting from its secret files, then its config files, then its environment, the first holding a value winning (`cmd/gluetun/main.go` and `sources/secrets/reader.go`; gosettings v0.4.4's `internal/parse/get.go`), and `WIREGUARD_PRIVATE_KEY_SECRETFILE`, set to the image's own default, names the file. Run on its image: it read the key from the file, the file won over another key in its environment, inspect showed the path and no key, and with neither it stopped, "private key is not set". The image declares `WIREGUARD_PRIVATE_KEY` empty, so inspect always lists the name; a value is what travels. Compose sees no change in a file, nor in a secret it injects from its environment (run, Compose v5.6.0), so `host-prep.sh` rewrites the file only when the key differs, by a rename, and the stack step recreates gluetun when it started before the file's date; a recreate of gluetun alone leaves its members in the namespace that went with it, and the up after it recreates them into the new one (run). `validate.sh` fails a key in any service's environment, under any name, a bind of it other than gluetun's read-only one, and another service mounting it, a directory above it or gluetun's mounts; `smoke.sh` checks the file's owner, mode and content against `.env`, every container's environment, and that gluetun started after the file last changed | The key back in an environment is every inspect reader's, the gateway's Dozzle's included. With the bind's default, a missing file becomes an empty directory and gluetun starts with no key. Without the recreate, a changed key reaches gluetun only when something else recreates it. `make up`, `make update` and `make restart` skip the host step, so they refuse while the file is missing, rather than let Compose remove gluetun and fail to create the next |
| **qui** (`qui`), autobrr's web interface for qBittorrent, at `qui.${DOMAIN}` on `chain-admin`, **v1.35.0**, pinned by tag; its index digest when chosen was `sha256:a5b2f5faf6388cce257137c88e4b189458fd799cf9119ed476c980e5a69341b2`, GHCR's, as v1.34.0's was `sha256:e320bfff0780caff49fee18a6738659c629f863f2dd9347f32b41d287eddde25` and v1.33.1's `sha256:c83ce0370ab372c931ccb3f0ddd0eb1bc850026ce9eafc13ce94443f6f2a2cd3`. It runs as the stack's account with no capability, a read-only root and `/tmp` a `noexec` tmpfs, on `media_ingress` and `media_apps` alone, and sees `torrents/` alone of `DATA_ROOT`, at qBittorrent's own path, `/data/torrents` (2026-10-30) | Asked for by the owner on 2026-10-27; its newest release then. Started as non-root, its entrypoint runs the binary itself, with no su-exec or chown (`distrib/docker/entrypoint.sh` at v1.34.0), and it writes only `/config` and `/tmp`, where it unpacks a backup it is asked to import (`internal/api/handlers/backups.go`). It reaches qBittorrent at gluetun's alias with `QBITTORRENT_API_KEY`, the bearer key qBittorrent 5.3.0 takes for its API, chosen in its instance form as Authentication Type API Key (`web/src/components/instances/InstanceForm.tsx`). Local Filesystem Access, which the owner asked for on 2026-10-30, needs qBittorrent's files at the paths qBittorrent names (`documentation/docs/_partials/_local-filesystem-docker.mdx`): orphan scan, hardlink cross-seeding, file downloads and MediaInfo. Orphan scan deletes what no torrent names under a torrent's save path, older than its grace period, after a preview, or without one with Auto-cleanup on; an extract Unpackerr made waits there, named by no torrent, until its \*arr imports it (`documentation/docs/features/orphan-scan.md`). So the docs keep Auto-cleanup off and the grace period at a day, and the library stays out of reach, as it does for the rest of the download side. What it does to a torrent goes through qBittorrent's API, where `make smoke`'s seeding check judges it as any client's. v1.34.0, of 2026-10-30, replaced v1.33.1 the same day, read and run: of its 193 commits none touches the entrypoint, the configuration, sign-in, `create-user`, the backup import, or the allow list but on Windows. Orphan scan keeps more: a torrent's hardlinked files, the folders qBittorrent monitors, the files of a save path behind a symlink, and every download folder (`internal/services/orphanscan/protected.go`); an extract no torrent names is listed as before. It can also delete on a remote instance, which this one is not. Run from its release binary, rebuilt as v1.33.1's was, over v1.33.1's database and behind the stand-in (section 8). v1.35.0, of 2026-11-01, replaced v1.34.0 on 2026-11-03, read and run: of its 58 commits none touches the entrypoint, the configuration but a comment, sign-in, `create-user`, the backup import or the allow list. Three migrations add cross-seed routes, a season pack's added instance and an instance's SSH hardlink flag. Orphan scan keeps more again: the files of another instance behind a symlink, an empty folder reached through an alias and the files a Cross-seed instance uses, and it checks a file's identity again just before deleting it; without Local Filesystem Access its routes still answer 403. Peer clients' logos are new, fetched from raw.githubusercontent.com at pinned commits, and the tracker icons' switch stops them too (`internal/services/peerclienticons`). Its proxy to qBittorrent drops a caller's Referer and Origin. Run from its release binary, rebuilt as v1.34.0's was, over v1.34.0's database and behind the stand-in (section 8) | `media_direct` would give it the internet for fetches it is told not to make; the library mounted would let its orphan scan or its hardlinks reach what Jellyfin serves; a capability or a writable root would outlast the session that used it |
| **qui's account is made before it serves anyone**, by `scripts/qui-account.sh` from `QUI_USER` and `QUI_PASSWORD`, through qui's own `create-user` on a one-off that publishes nothing, the password on its standard input; `make up`, `make restart`, `make update` and the stack step run it before Compose starts anything | Its setup page makes the one account for whoever opens it first (`internal/api/handlers/auth.go`, `Setup`), and anything on `media_ingress` or `media_apps`, or on the Pi, reaches its port without the gateway's sign-in. `create-user` reads the password from standard input when that is not a terminal, refuses one under 8 characters, and makes the account only when there is none, saying which (`cmd/qui/main.go`, `readPassword` and `RunCreateUserCommand`), so one whose password was changed in qui keeps it. The script asks `/api/auth/check-setup` first and stops there when the account exists; otherwise it stops qui, which closes the page while the account is made, and Compose starts it again. `make smoke` fails while the page is open, as with Homarr's onboarding | Leaving the account to the first visit, as the \*arrs' first sign-in is, hands qui, and through it every torrent and the use of qBittorrent's key, to whichever neighbour asks first; `--password` would put the password in the one-off's command line, and a variable in its environment |
| **qui's configuration file is the repository's**, `config/static/qui/config.toml`, read-only at `/etc/qui`, through `serve --config-dir /etc/qui/config.toml`, with its database and themes in `/config`; **its External Programs allow list names only a path under `/dev/null`** | With the list empty, qui starts any executable its settings name, by hand or from an automation, in its container, whose image carries curl and bash for it (`internal/services/externalprograms/service.go`, `IsPathAllowed`; `distrib/docker/Dockerfile`); with any entry, only one at or under a listed path, compared after `filepath.Abs` and `EvalSymlinks`, and nothing can exist under `/dev/null`. The list comes from the file alone, never the environment (`internal/config/config.go`, `loadFromEnv`), and qui writes its file only when it is missing (`writeDefaultConfig`), so a file in `/config` would be its own, with no list. Read-only, the one write refused is a log setting saved from its UI (`internal/config/persist.go`), whose level the stack sets anyway. `validate.sh` reads the file, the mount, the command and the data directory | A file qui writes for itself has no allow list, so anyone signed in to qui, or holding a key of its, runs a shell in the container; a writable mount is one its own settings could rewrite |
| **`QUI_SESSION_SECRET`** in `.env`, 64 hex characters the `env` step generates and never over a database that exists, **reaching qui as root's file**, `/etc/selfhost-media/qui_session_secret`, 0440 to `PGID`, which `host-prep.sh` writes with the `qui` profile on and qui reads through `QUI__SESSION_SECRET_FILE` (2026-10-30), never an environment | qui takes the key for every credential it stores, qBittorrent's API key among them, from its session secret by HKDF (`GetEncryptionKey`), and makes a random one at each start when it is given none (`defaults`), which only its own file would have kept. Under another secret, the stored key fails to decrypt and qui says so; the account's password, a hash, still signs in (section 8). `.env` is where the backup carries it, encrypted. In qui's environment it was every inspect reader's, the gateway's Dozzle through the agent among them, and, required by Compose, it stopped every Compose command after the pull that added it, the heal timer's included, until `make reload`. As a file, read by `bindOrReadFromFile` (`internal/config/config.go`) and bound with `create_host_path: false` as gluetun's key is, only qui needs it: Compose resolves without it, `validate.sh` asks for it only with the profile on, and `qui-account.sh` refuses while the file is missing. qui runs as `PUID:PGID`, so the file is its group's to read, not root's alone. The secret is the one it had, so what qui stored before opens after | A secret made per start would lose qBittorrent's key at every restart; one written into the repository's file would publish it; one in the environment travels with every inspect, and a required variable halts Compose for every install that lacks it |
| **qui asks for nothing outside**: `QUI__CHECK_FOR_UPDATES=false`, `QUI__DISABLE_SELF_UPDATE=true` and `QUI__TRACKER_ICONS_FETCH_ENABLED=false`; **its Host allowlist** is `qui.${DOMAIN}` and `VM_MEDIA_HOST`; `QUI__LOG_LEVEL=INFO` | Its release check asks api.autobrr.com, a self-update replaces the binary from GitHub, and each tracker's icon comes from the tracker's own site, as from v1.35.0 each peer client's logo comes from raw.githubusercontent.com under the same switch; none has a way out from its networks, so each would only fail, every time. With `allowedHosts` set, any other Host is answered 400, `/health` included, but for loopback's own probes of its health endpoints, by which the healthcheck passes; qui adds `localhost`, the loopback addresses and its container's hostname itself (section 8). The gateway's monitor asks by `VM_MEDIA_HOST`. Its default log level is DEBUG | An empty allowlist answers any Host, which a DNS rebinding needs; a self-update would move the binary off the pin `make check-tags` watches |

| **`check-tags.sh --json` is the Pi's contract** (2026-10-23): one document on stdout, `repo`, `checked`, `min_age_days` and `pins`, each pin's `name`, `ref`, `pin`, `status` (`update`, `waiting`, `current`, `held` or `unverified`), `candidate`, `published`, `major` and `note`, and exit 0 but for a usage error or a failure; `--min-age DAYS` counts a newer release only once it was published DAYS days ago | The gateway's admin dashboard shows which pins have an update at least three days old: a timer on the Pi runs each repository's own script, from checkouts beside the gateway's, as `--json --min-age 3`, and merges the documents. Each status is the text line's: a pin the text calls held is held, whatever is newer, and one with nothing newer is current. Docker Hub dates a tag by its last push, from the listing the script already reads; GHCR by the OCI `org.opencontainers.image.created` annotation on the index or its manifests, else the image config's creation time, the blob the test host's network refuses; a plugin by its GitHub release's `published_at`. A release whose date cannot be read leaves the pin unverified, never an update; the candidate is the newest release old enough, at most ten dated per pin. With no option the script prints and exits as before (section 8) | A renamed field, another status, or anything else on stdout breaks the Pi's merge for every repository; an undated release shown as an update defeats the three days |

---

## 6. Conventions

- **Comments** convey intent; no narration of what a line obviously does.
- **Australian English** in prose.
- **Pins** are exact releases; `make check-tags` reports drift, including
  across tag shapes, and dates candidates so a years-old tag in the same
  shape (linuxserver's `qbittorrent:14.3.9`) is not reported as newer. A tag
  that names only a line counts once that line has a release:
  selfhost-personal's Valkey `9.2-alpine` was a release candidate's alias. Holds
  live in `HELD` in `check-tags.sh`, beside the pin and in section 5.
  `validate.sh` refuses a tag that names less than a whole release, three
  version parts or Postgres's two, since a shorter one moves with each
  release. Jellyfin's from 12 have two as well, and its pin is linuxserver's
  `version-12.3ubu2604`, which follows one release's rebuilds as a plain
  tag does (section 5). Since 2026-10-23 `check-tags.sh --min-age DAYS`
  counts a newer release only once it was published DAYS days ago,
  reporting a pin whose newer releases are all younger as waiting, and
  `--json` prints one document, which the Pi's admin dashboard reads as
  `--json --min-age 3` (section 5).
- **Option names** are verified against the pinned release's source, not
  memory. Each row above names the file it came from.
- **Secrets** come from `.env` only, never a stack file or template.
- **Optional services** are Compose profiles, never commented out.
- **Scripts**: `setup.sh` is the install order and the only place it exists;
  a script is either a step, a scheduled unit or listed in `validate.sh`'s
  `outside` array.
- **A name is matched against a list** in the shell or against a here-string,
  never by `printf` piped into `grep -q` under `pipefail`: bash's `printf`
  writes a line at a time, `grep -q` leaving at its first match can cost it a
  SIGPIPE, and the pipeline then reads as no match. `validate.sh`'s script
  check and `setup.sh`'s `--only` and `--from` did, so now and then a sound
  tree failed or a step that exists was refused (section 8).

### Workflow for any change

```bash
make validate     # the gate
make up
make smoke
```

---

## 7. Known gaps

1. **Loopback inside the namespace is shared.** Every member reaches every
   other member's loopback listeners. One gluetun per trust group would close
   it, at a tunnel each.
2. ~~**Tdarr's first registration is its administrator.** With `auth` on,
   registration is open until one account exists (tested: the second attempt
   is refused 403). From the first start until someone registers, anyone who
   reaches the route could claim it; behind `chain-admin` and the gateway's
   peer rule that is the operator, the AdGuard-wizard shape the gateway
   records for itself.~~ **Closed** - Tdarr since 2.94.03, given
   `seededApiKey` and no account, makes `admin` as it starts, with that key
   as its password, so registration is refused from the first start
   (section 5); 3.01.00, rewritten in Rust, does so as 2.95.01 did. An
   install that already has an account keeps it, and gets no `admin`.
3. **`media_direct` allows any public destination on any port.** Narrowing it
   would break metadata sources and live TV on non-web ports.
4. **Not run here, only read**: images that could not be pulled in the test
   environment - autobrr, Decluttarr, Bookshelf and Janitorr. Their options
   were verified against their source at the pinned tags; run `make smoke`
   after enabling each. autobrr's API was run from its v1.89.0 source
   instead, for the seeding check, and Decluttarr v2.2.0 built from its tag,
   as the stack runs it (section 8). The reading missed that
   Decluttarr v2.1.0 writes a file of its own: its log, `./logs/logs.txt`
   under its working directory, `/app`, made and opened as it starts
   (`src/settings/_constants.py`, `Paths`; `src/utils/log_setup.py`,
   `configure_logging`). Read-only and as `PUID`, it stopped at every start,
   so the default profiles never got past the stack step;
   `CONFIG_ROOT/decluttarr/logs` is bound there now. Those two calls were
   run on the image's base, as the stack runs it (section 8); the image
   itself was not.
   It missed, too, where Janitorr v1.8.0 reads its configuration. Its image
   has no working directory, nor has its base,
   `eclipse-temurin:24-jre-noble`, so Spring's `./config/` is `/config/`,
   and Jib's `jvmFlags` add `/config/application.yaml` and
   `/workspace/application.y[a]ml` alone (`build.gradle.kts`). The render
   bound at `/workspace/config` was never read: Janitorr would have run on
   its defaults, with no client set and `dryRun` false
   (`ApplicationProperties.kt`), whatever `JANITORR_DRY_RUN` said, and its
   healthcheck passed all the same, the defaults serving 8081 too. The
   render is bound over `/workspace` now; read, not run (section 8).
   Nor have Jellystat and Profilarr run
   without `NET_RAW`, or Jellystat's Postgres with every capability dropped
   (section 5): GHCR's blob host was out of reach, and Docker Hub refused
   the pulls with 429. Dropping `NET_RAW` takes away raw and packet sockets
   alone, which none of them is known to open, and a process run as `PUID`
   holds no capability to lose; `make smoke` after enabling each is the
   proof. Dispatcharr 0.31.0 to 0.33.0, and Tdarr 2.95.01 and 3.01.00,
   have since run without it, from Docker Hub's copies under GHCR's digests
   (section 8).
5. **No GPU in the test environment.** The Intel file was resolved by
   Compose, not exercised. `jellyfin-transcode.sh` ran against Jellyfin
   10.11.11, and against 12.2 for the GTX 1070 Ti's lists, with a stand-in
   for the card: an `nvidia-smi`, and a wrapper around jellyfin-ffmpeg 7.1.4,
   8.1.3 on 12.2, that answers NVENC and CUDA calls, refusing
   the codecs it is told to as NVDEC and NVENC refuse them. The samples it
   decodes were made by the real FFmpeg, for all twelve names, and the
   tone-mapping filter's options were checked against it. The card's own
   answers are first seen on the VM, by `make transcode` there.
6. **Single sign-on was tested without TLS to Authentik.** The round trip in
   section 8 pointed the plugin at Authentik over plain HTTP inside the test
   network, with the plugin's `DisableHttps`; in the house it reaches
   `https://auth.${DOMAIN}` through Traefik under the gateway's certificate,
   which `jellyfin-sso.sh --check` proves on every smoke run. Seerr's Quick
   Connect sign-in ran at v3.5.0, on Docker Hub's copy of its image under
   GHCR's digest, against Jellyfin 10.11.11 and 12.2 directly, approved
   from a session signed in by password rather than through Authentik
   (section 8).
7. **Intro Skipper's detection was not run on real episodes**: the test
   library held none. Its install, its load, its scheduled tasks and every
   converge path were. On 2026-10-23, 12.0.5.0 on Jellyfin 12.2 and
   12.0.6.0 on 12.3 found the intros of generated episodes, a melody
   shared at one offset among sounds of their own (section 8); real
   episodes, and their credits, recaps and previews, still were not.
8. ~~**autobrr's seeding limits are not read.** `qbittorrent-seeding.sh`
   checks each private indexer's Seed Ratio in Prowlarr; a torrent autobrr
   pushes straight to qBittorrent takes its limits from the autobrr action,
   which nothing here reads.~~ **Closed** - `autobrr_limits` in
   `qbittorrent-seeding.sh` reads every enabled autobrr action through
   `AUTOBRR_API_KEY` and fails one that would stop a private tracker's
   torrent short of the Seed Ratio or Seed Time Prowlarr gives the same
   tracker, by its own limits or its category's (section 5).
   Prowlarr's side was tested with its indexers enabled in its database,
   because it tests an indexer on saving and the trackers were out of reach;
   autobrr's against v1.89.0 built from its tag, since its image would not
   pull (section 8).
9. **autobrr's actions that hand a release to an \*arr are noted, not
   judged.** autobrr names the release's indexer by its External Identifier
   (`internal/action/run_sonarr.go`), and Sonarr 4.0.20 looks for an indexer
   of that name (`ReleasePushController.cs`, `ResolveIndexer`); finding none,
   it hands qBittorrent no seed configuration (`SeedConfigProvider.cs`), and
   the torrent takes qBittorrent's limit, 0 by default. Prowlarr names the
   indexers it syncs `<name> (Prowlarr)` (`Applications/Sonarr/Sonarr.cs`).
   Radarr and Lidarr were not read, and are presumed the same. Judging these
   would mean reading each \*arr's indexers and its client's category;
   `qbittorrent-seeding.sh` names such an action for a private tracker in a
   note instead.
10. **An account single sign-on made has no password of its own until the
    next `make sso`**, which gives it a random one (`jellyfin-sso.sh`, `seal`).
    Saved meanwhile on its user page in Jellyfin's dashboard, a rename
    included, it takes Jellyfin's default provider back and with it an empty
    password, until `make sso`, its next sign-in through Authentik, or the
    daily smoke test, which fails it. `--check` reads the missing password
    from Jellyfin's database and does not fail it: marked, the account
    refuses every password. Only a converge, which writes, gives it one,
    through Jellyfin's own provider, and for that moment, once per account,
    an account without one takes an empty password. A run cut short
    between the two writes leaves the account with Jellyfin's provider: the
    next `--check` fails it if it has no password or an `sso-` name, and
    passes one with a password and another name, as it passes the
    administrator.
11. ~~**The rendered YAML is parsed only where `yq` is installed**, and the
    install in docs/02-install.md does not install it. Without it,
    `validate.sh` notes that Decluttarr's and Janitorr's rendered
    configurations were not parsed, and each app then finds a mistake in
    them at its start. Whether Debian 13's `yq` package parses as the check
    expects was not verified here: its package pages were out of reach.~~
    **Closed** - `validate.sh` parses them with PyYAML, and refuses a key
    given twice, as Janitorr does; docs/01-proxmox.md and docs/02-install.md
    install PyYAML, as `python3-yaml`, before `setup.sh` first runs the
    check. On twenty files, nothing either app's own loader refused passed
    the check but a mapping nested past SnakeYAML's 50 levels (section 8).
    Where PyYAML is missing, `yq` parses them as before, and the check
    notes that no key given twice was looked for; with neither, it notes
    that nothing was parsed, as it notes a missing `nft`, and names the
    package. Debian's `yq` parses with PyYAML itself: 3.1.0-3, which
    Ubuntu 24.04 carries from Debian, depends on `python3-yaml`; trixie's
    was not read. Nor was Debian 13's `python3-yaml` run: PyYAML 6.0.2,
    the version it is understood to package, ran from PyPI.
12. **Dispatcharr's recordings are on the SSD, and in no backup.**
    Dispatcharr v0.33.0 records to `/data/recordings`, fixed
    (`apps/channels/tasks.py`), which is `CONFIG_ROOT/dispatcharr/recordings`
    on the 64 GiB OS disk. `backup.sh` leaves them out as media, too large to
    copy nightly and growing while a recording runs, so a lost SSD loses
    them, and a long recording can fill that disk. A restore moves them aside
    with the rest of `CONFIG_ROOT` and brings none back: removing that tree
    removes them, unless they are moved back first, as docs/05-operations.md,
    Backups, gives. Moving them to the HDD would give Dispatcharr a mount of
    `DATA_ROOT`, a decision of its own beside the one-`/data`-tree row
    (section 5).
13. ~~**A backup, a drill or a restore killed outright leaves its working
    files.** A run ended by SIGKILL or a power cut runs no trap, so a backup's
    `.staging-*` directory, a copy of `CONFIG_ROOT`, and its
    `media-*.tar.gz.partial`, and a drill's or a restore's `.unpack-*`, a
    whole archive unpacked, every app's keys and dumps included, stay in
    `BACKUP_DEST`, and no later run removes them; each takes room every later
    night needs. In `/tmp` the next boot would clear an `.unpack-*`, but an
    archive can outgrow `/tmp` (section 5, the one-HDD row). Sweeping them at
    the start would need a lock, as the gateway's `backup.sh` takes, so that
    one run cannot remove another's work, and would cover `.unpack-*` as well;
    neither `backup.sh` nor `restore.sh` here takes one.~~ **Closed** -
    `backup.sh`, the drill and `restore.sh` take one lock,
    `/run/selfhost-media/backup.lock`, before any working file is made, and
    with it held remove what a run killed outright left in `BACKUP_DEST`, by
    name and a link as a link, naming each (`backup_lock` in
    `scripts/lib.sh`). A backup and a drill wait for it, and a restore
    refuses (section 5). Run on scratch trees with a stand-in for `docker`,
    on this host and in Debian 13's userland; the timers were not run under
    systemd (section 8).
14. ~~**A Jellyfin 12 pin needs `validate.sh` and `check-tags.sh` moved
    first.** Jellyfin's releases from 12 have two version parts (`12.0`,
    `12.1`), and linuxserver publishes them only as build tags such as
    `12.1ubu2604-ls51`, one per build, and as `version-12.1ubu2604`, which
    today names the same image as `-ls51`. `validate.sh` refuses either as
    not an exact tag, its rule asking for three version parts, and both
    scripts read Jellyfin's version from `stacks/library.yaml` as three parts
    to judge the plugins against it. With Jellyfin pinned to
    `12.1ubu2604-ls51` on a copy of the tree, `validate.sh` failed the tag
    and could not read the version for Intro Skipper, and `check-tags.sh`
    printed "could not query" for both plugins; each fails closed. The pin
    moves once both scripts read that shape and it is decided which tag to
    pin: a `-ls<N>` tag holds one build, so `make update` would no longer
    bring linuxserver's weekly rebuilds in.~~ **Closed** - Jellyfin is
    pinned as `version-12.3ubu2604`, the newest build of one release, as
    `10.11.11` was (section 5). `validate.sh` takes that tag, and two
    version parts from 12, and compares Intro Skipper's build by release
    line, the major alone from 12. `check-tags.sh` reads the `version-`
    prefix and still reports a later release in either shape, asks Intro
    Skipper's `12.0/` manifest for any 12.x, and takes the SSO plugin's
    build for 10.11 while none is built for 12. Each was run with crafted
    tags and releases (section 8).
15. ~~**A scheduled unit cancelled because Docker would not start is reported
    with its previous result.** Heal, drill and smoke require Docker, and
    systemd runs their `OnFailure=` handler for a start that failed as a
    dependency, but only a start resets `Result`, which `alert.sh` reports:
    observed on systemd 257.13, the alert said `success`. And a Docker that
    never reports itself started, which moby's own unit allows indefinitely
    (`TimeoutStartSec=0` in `contrib/init/systemd/docker.service`; the
    docker-ce package's unit was not read), holds the backup behind `After=`
    for as long.~~ **Closed** - `alert.sh` reads how the unit's newest start
    job ended from the manager's own journal records, and reports a start
    that never ran as one, naming each unit it pulls in that is not active,
    Docker among them, with its state. Each scheduled unit's job now ends
    fifteen minutes after the unit's own bound: docker-ce 29.9.0's unit, read
    since, is moby's, and gives dockerd no bound. A Docker that never reports
    itself started is reported by heal twenty minutes after its timer queues
    it, and by the backup at 2 h 15 min, which then has no archive that night
    (section 5). Run on systemd 257.13 around docker-ce's own units, with a
    stand-in in place of dockerd (section 8).
16. ~~**A plugin beside the pinned two is not judged.** Jellyfin loads one
    from every directory in its plugins directory (`PluginManager.cs`,
    `DiscoverPlugins`). `jellyfin_plugin` holds the SSO plugin's and
    Intro Skipper's directories to their pins on every run; a third,
    installed from Jellyfin's catalogue by an administrator or written
    there by a compromised Jellyfin, is reported by nothing here. Judging
    it would mean a list of the directories allowed, kept beside both
    scripts' pins.~~ **Closed** - `jellyfin-plugins.sh` judges every entry
    there, in a converge and in `--check`, which `make smoke` runs daily:
    only the pins in force, each a directory, Jellyfin's marker and
    `configurations`, with no assembly or link in it, may be there, and
    anything else is named and left where it is (section 5). It reads the
    SSO plugin's version from `jellyfin-sso.sh`, and setup's `plugins`
    step now follows `sso`. Run on 12.2 with each kind of entry planted as
    Jellyfin's account (section 8). An old version planted while its pin
    is missing is named by `--check`, but a converge that installs the pin
    removes it first, as it removes every other version of that plugin.
17. **Homarr's image was not run here.** GHCR's blob host refused the pull,
    so every Homarr run in section 8 used a stand-in: the tag's app rebuilt
    on `node:24.18.0-slim`, with the tag's own `entrypoint.sh` and `run.sh`
    unchanged, nginx, Redis, `envsubst` and `openssl` from Debian images,
    busybox as `wget` and `sh`, and `su-exec` v0.3 built from its source.
    The real image is Alpine's: its PUID path under the four capabilities,
    busybox `wget` in the healthcheck, Alpine's nginx and Redis, the
    `extra_hosts` lookup through musl and Homarr's own `reset-password` are
    first proven by `make reload` and `make smoke` on the VM. One difference
    is known. The stand-in's Redis, from docker-library's image, reported
    protected mode off with nothing setting it, and answered `PONG` on
    `media_apps` until it was set: docker-library's build edits Redis's
    compiled default to off (seen in `redis:8.2-alpine`'s build history).
    Alpine's package patches only `redis.conf` (aports, `community/redis`),
    which `/app/redis.conf` replaces, so the real image keeps upstream's
    default, on. `make smoke` fails it if that is wrong. v2.4.0 was not run
    even as a stand-in until 2026-10-11, when one was built the same way
    from its tag, cd126e8df: nginx 1.28.0 and `envsubst` taken from
    `nginx:1.28.0-bookworm`, Redis 8.2.10 from `redis:8.2.10-bookworm`,
    `openssl` 3.0.20 and its libraries from `node:24.18.0`, and busybox
    1.37.0's static musl build, since its glibc build needs a newer glibc
    than bookworm's. It bootstrapped, converged and held drift with the
    header image, and drew both boards in Chromium (section 8), beside
    stand-ins for Sonarr, Radarr, Prowlarr and qBittorrent alone and a
    stand-in discovery document in place of Authentik; v2.3.0's sign-in,
    session and integration runs were not repeated on it. The real image's
    own packaging is still first run by `make reload` and `make smoke` on
    the VM. v2.6.0's stand-in, built the same way from its tag, a25fadb18,
    on 2026-10-17, bootstrapped, converged, held drift, drew both boards and
    took over a v2.4.0 stand-in's database (section 8); its `nginx -t` at
    start, new in `run.sh`, passed as `PUID` with Debian's nginx, not
    Alpine's. v2.7.0, pinned on 2026-10-22, and v2.8.2, pinned on
    2026-10-23, have not run even as stand-ins: a build needs more disk than
    the test host had to spare, and their changes were read alone (section
    8).
18. **Sign-in has not run through the Pi itself.** It ran against
    Authentik 2026.8.3 with the gateway's blueprints, its embedded outpost
    and Traefik v3.7.13 serving the gateway's rendered routes and
    middlewares (section 8), but under a test CA in place of Let's
    Encrypt's wildcard, on one Docker bridge standing for both the LAN and
    `media_ingress`, with CrowdSec's plugin a no-op, without this VM's
    firewall in the path, and with Seerr and Jellyfin as stand-ins behind
    their routes. WireGuard was not in it.
19. **Homarr answers its neighbours around nginx, and around forward
    auth.** Next.js on 3000 and the websocket server on 3001 listen on every
    interface, so every container on `media_ingress` and `media_apps`
    reaches them without nginx; Redis on 6379 relies on protected mode to
    refuse them, which `make smoke` checks. None of those containers passes
    the gateway's forward auth on its way in, gluetun's namespace among
    them, where qBittorrent and the \*arrs face the internet through the
    tunnel: each reaches what Homarr answers with no session, run at v2.3.0
    and again at v2.6.0: `board.getPublicBoards` and `getAllBoards`,
    `app.byId` and `byIds`, `integration.byIds` and MCP's client
    registration, which since v2.5.0 takes five a minute from all of them
    together, nginx vouching for no address of theirs. No board is public,
    so none of them shows a board. v2.6.0's new
    `widget.releases.getServiceVersions` answers as every widget's query
    does: nothing with no session, and to a member the versions of the
    \*arrs on a board they view. v2.7.0's only new procedures open with no
    session are Thingport's widget queries, which answer as every widget's
    query does; read and not run. v2.8.2 adds none. Any uploaded image is
    served to them too, by its ID, with no session: here only the header
    image, the household's banner, which hides nothing (section 5, from
    2026-10-11).
20. **The converge key is an administrator's credential that never meets
    Authentik.** `HOMARR_API_KEY` opens Homarr's whole API to anything that
    reaches port 7575: the VM itself, and anything on the Pi. It lives in
    `.env` alone.
21. **A member taken out of a group keeps its boards until their next
    sign-in.** Homarr reads the groups claim at sign-in only, and its
    sessions last 12 hours (`AUTH_SESSION_EXPIRY_TIME`), renewed silently
    while Authentik's session lives. An API key would outlast both, with
    the groups Homarr last read, and Homarr's MCP endpoints make one from
    any session that reaches them and consents on Homarr's page, so the
    gateway refuses those endpoints, and any request carrying a key, at
    `mediahub.${DOMAIN}` (its AGENTS.md section 5). `homarr.sh --check`
    names any key but `HOMARR_API_KEY`'s, and a converge removes it.
22. **What a board shows reaches everyone who views it.** The calendar shows
    every media user what Sonarr and Radarr monitor, and any signed-in user
    can list every app with its link and the internal address Homarr pings
    (`app.selectable`, `packages/api/src/router/app.ts`), the admin apps'
    included. The cost summary shows every media user what the household
    spends on the server, line by line, and Homarr adds a "words ·
    characters" count under it that no option hides (`notebook/display.ts`
    L12).
23. **The bootstrap's one-off answers its networks for its minute.** It
    runs with `credentials` on and publishes nothing, but a container on
    `media_ingress` or `media_apps` could reach its sign-in form while it
    runs, about 13 seconds here.
24. **An icon the image lacks draws nothing.** From 2026-11-03 Homarr's
    addresses for jsDelivr point at its own origin, and only the icons its
    boards and their pages showed are served (section 5): an integration the
    boards do not use, or an icon repository's picture, in the admin pages,
    answers 404 and draws an empty box. A browser that cached Homarr's
    scripts before the change, which Next marks immutable under the same
    names, empties its cache of Homarr on its first page from the image of
    2026-11-03: Homarr's nginx sends `Clear-Site-Data: "cache"` with a
    page while the browser lacks the cookie `homarr_cache` of that date,
    and the cookie with it (`images/homarr/clear-site-data.*.conf`). A
    browser that keeps no cookie is cleared at each page. A later change
    that again alters scripts under their names moves the date, in both
    places, to ask every browser once more.
25. **Homarr counted a grant on an integration as everyone's, up to
    v2.6.0.** v2.6.0, as v2.3.0 and v2.4.0, loads every group's grants on
    an integration (`packages/api/src/middlewares/integration.ts`,
    `groupPermissions: true`) and counts them for whoever asks
    (`packages/auth/permissions/integration-permissions.ts`,
    `constructIntegrationPermissions`), never checking that the caller is
    in the group, or signed in at all. Run against Authentik 2026.8.3 with
    `interact` granted to `gateway-admins` on each integration: alice, in
    `jellyfin-users`, paused every torrent through `widget.downloads.pause`
    and tested every indexer by their IDs, and the stand-ins received both;
    with no session the pause got 401, but the downloads list answered with
    the torrents. So no integration holds a grant here (section 5), and
    `gateway-admins` act through Homarr's global `integration-interact-all`,
    which counts only for its members: the same calls then got 403. What
    remains: a grant made in Homarr's UI would open its integration so
    until the next converge removes it, and `--check` names it. v2.7.0's
    middleware, as v2.8.2's, loads only the caller's own grants and its
    groups' (#7243), so at the pin a grant should count for its holders
    alone; that was read in the source and not run, and going back to
    v2.6.0 would open it again.
    Upstream's to fix; worth reporting.
26. **What would seed a public torrent is read only from Prowlarr.** With
    the ratio at 0, `make seeding` fails a public indexer's Seed Ratio
    there, but not one set on an indexer added to an \*arr itself, nor an
    autobrr action's Ratio limit, or its category's, for a public tracker.
    Each torrent so given a limit fails the check while it seeds, which a
    daily smoke test misses for one that reaches its ratio within the day.
    Judging them would mean reading each \*arr's indexers, and holding
    autobrr's actions for public trackers to a ratio of 0 as those for
    private trackers are held to theirs.
27. **Proxmox's code was run on the file; a Proxmox host was not.** Its
    packages, source and documentation (`download.proxmox.com`,
    `git.proxmox.com`, `pve.proxmox.com`) are outside the test environment's
    network policy, so pve-firewall 6.0.6 and pve-common 9.2.3 were run from
    their GitHub mirrors, cluster and VM modules stubbed: its parser, its
    iptables compiler and its simulator (section 8). Not run: the compiled
    rules loaded around a running VM, which `make smoke` on the VM is the
    proof of, and Proxmox's nftables backend, `proxmox-firewall`, which a
    host may run instead and which reads the same file through its own
    parser.
28. **A restore that fails after moving `CONFIG_ROOT` aside leaves the
    half-restored tree in its place**, and the next backup, nightly or
    `make backup`, archives it as the newest, which the drill then checks
    and the prune counts. The gateway's `restore.sh` records an unfinished
    restore in `/var/lib/gateway-restore/unfinished` and refuses a backup
    while it stands; this repository's does not. Found closing item 13;
    the lock keeps a backup from running beside a restore, not after one
    that failed.
29. **`plugin_assemblies` and `jellyfin_plugin` follow a link in the middle
    of the path** to a plugin's directory: `data` or `plugins` replaced by a
    link would have them read, as root, a tree Jellyfin may not load. The
    whole-directory check of item 16 opens `jellyfin`, `data` and `plugins`
    without following one and fails such a link by name, daily in
    `make smoke`, and the install writes as Jellyfin's account; but
    `jellyfin-sso.sh --check` run alone passes it.
30. ~~**A container can open a published port at `VM_MEDIA_HOST`.** Docker
    DNATs a connection from any bridge to the VM's own address, forwards it
    to the app's bridge and accepts it there; the forward chain accepted the
    Pi's DNAT'd connections from `LAN_IF` and dropped the rest of the LAN,
    and said nothing of one from a bridge. selfhost-personal and
    selfhost-apps, built from this design, found it in theirs. Here, with
    the rendered template in scratch namespaces, nine flows from containers
    opened a published port, Jellyfin's address to Homarr's 7575 and
    Homarr's to Sonarr's 8989 among them, round the gateway's forward
    authentication.~~ **Closed** - the forward chain drops every DNAT'd
    connection left after the Pi's accept and the LAN's drop, `firewall.sh`
    refuses to keep a ruleset without it, `validate.sh` fails it missing,
    narrowed or misplaced, and `smoke.sh` probes the published ports from
    inside (section 5). Every URL one service is given for another was read
    first, in the stack files, the templates, `dashboard.yaml`,
    `homarr.sh`, `jellyfin-sso.sh` and docs/02-install.md: each is a name
    on `media_apps` or loopback in the namespace, none `VM_MEDIA_HOST`, so
    nothing that works is cut off. Profilarr's and autobrr's, which the
    docs left to the owner, are now listed in docs/03-services.md. Run in
    scratch namespaces with Docker's NAT written by hand, and the smoke
    probe on a test host's Docker against a stand-in for the drop (section
    8); not on the VM. A hairpin, a container opening a port its own
    bridge's app publishes, was run only in the namespaces: the test host's
    userland proxy relays one itself, which the VM's, off, does not.
31. **`smoke.sh`'s ping of `ff02::1` has not run with table inet media
    loaded.** Until 2026-10-10 the input chain dropped every answer as
    invalid ahead of any accept, so the check could not fail on the VM;
    its runs in section 8, on a kernel with IPv6, had no table inet media
    in the VM's namespace. The line that accepts ICMPv6 echo replies on
    `LAN_IF` ahead of that drop (section 5) was proven by its IPv4
    analogue alone: the test kernel here has no IPv6. Until a run on the
    VM, or on a kernel with IPv6 and this table loaded, its pass is read,
    not run.
32. ~~**A container on `docker0` reached every host at home.** table inet
    media accepted Docker's default bridge whole, both ways: in scratch
    namespaces a container on a stand-in `docker0` opened the Pi's 22, 80,
    443 and 3128, a television's 8080 and Homarr's own address, where one
    on `media_direct` opened none. Proxmox's firewall alone stood in its
    way, where section 1 holds every limit twice.~~ **Closed** - `docker0`
    is held to `media_direct`'s rule, DNS to `DNS_SERVERS` and the
    internet, never a private address, and reaches no container; the same
    run then opened the internet and the Pi's 53 alone (section 5). Not run
    on the VM.
33. ~~**`validate.sh` read the firewall's syntax, not its shape.** It passed
    a template whose input chain accepted everything, whose LAN drop,
    published-port drop or any way-out drop was gone, whose `docker0` was
    accepted whole, or which flushed the ruleset or made a second table:
    48 of 51 crafted templates, each with one such change, passed it.~~
    **Closed** - it reads the table's shape and the file's one table
    (section 3, invariants 9 and 12), and the Proxmox walk visits every
    address a rule names, each in its own family (invariant 11); the 51
    templates and five Proxmox files each fail now (section 8). One part
    stays open, as in selfhost-personal: `make firewall` loads the file
    without `validate.sh`, so a template edited to flush the ruleset is
    refused only where `validate.sh` runs - `make validate`, `setup`,
    `reload`, `up`, `restart` and `update`.
34. ~~**`host-prep.sh` replaced `daemon.json` whole**, dropping every key the
    owner set, a registry mirror among them, at each run.~~ **Closed** - it
    merges its five keys and refuses a file it cannot read (section 5).
    Run on twelve files in a scratch `/etc/docker` with Docker stubbed;
    never against a running daemon.
35. ~~**A drill or a restore on a VM rebuilt from nothing failed before it
    began**: it unpacked in `BACKUP_DEST`, which only a backup made.~~
    **Closed** - both make it (section 5).
36. ~~**A night age refused the recipient wrote no archive at all.**~~
    **Closed** - the archive is written with `.env`'s variable names, the
    run fails, and `validate.sh` checks the recipient (section 5).
37. ~~**`validate.sh` failed a sound tree now and then**, and `setup.sh
    --only` or `--from` refused a step that exists: each piped `printf`
    into `grep -q` under `pipefail`.~~ **Closed** - each matches in the
    shell or a here-string (section 6, and section 8).
38. **The media VM's 6 GiB is reckoned, not measured.** No run here has
    held the whole stack's memory: the core and the default profiles are
    expected to idle well under 6 GiB, Jellyfin transcoding on the card
    (section 5). `free -m` and `docker stats --no-stream` on the VM after a
    week of use say whether that holds; if not, a profile goes, or the host
    gets the 32 GB docs/01-proxmox.md section 1 sets out.
39. **The banner was seen in Chromium alone, and not through the
    gateway.** Chromium 141 drew it at 390, 844, 1280, 1920 and 2560
    pixels wide, straight from Homarr's port with sessions written into its
    database (section 8). Firefox and Safari were not run: Homarr's canvas
    rests on `zoom`, which both support, and inside it the banner measures
    itself as Homarr's inset of each card does, in pixels times the inverse
    scale and in percentages of the width, leaving out viewport units,
    which Chromium zooms there and another browser might not. Through the
    gateway the image is one more request under forward auth, carrying
    neither `ApiKey` nor `Authorization`, which the gateway's refusal router
    turns away at `mediahub.${DOMAIN}`; not run.
40. **An SVG banner's attributes are not compared, and no Homarr has served
    one through the checks of 2026-10-16.** `homarr.sh` judges a served SVG
    by its parsing as XML and by its elements (section 5). DOMPurify also
    drops attributes outside its list; Inkscape's and Sodipodi's, which draw
    nothing, are among them, but a drawing resting on another it drops would
    pass. The checks ran against a fake of Homarr's API serving DOMPurify
    3.4.11's own output for each file, and Chromium 141 drew each file and
    that output (section 8); Homarr's image was not run for them (item 17).
    A Homarr pin that moves DOMPurify can change what it keeps: the served
    SVG is still judged, but `--expected`'s list is 3.4.11's until it is
    moved with the pin.
41. **The gateway's Dozzle holds this VM's environment.** With `logs` on,
    the agent sends every container's environment to the hub as inspect
    returns it, values and all: the \*arrs' keys, qBittorrent's password,
    the databases' passwords. The hub shows the names alone while its shell is
    off, which the gateway's `validate.sh` holds, so the values are readable
    by code running as the gateway's Dozzle, or as root on the Pi. Whoever
    reaches that Dozzle reads every container's logs here and pushes
    notification rules the agent runs: since 2026-10-17 the gateway keeps
    it on a network only Traefik and its Uptime Kuma share, with no way to
    the internet, and drops the Pi's own traffic to it, so the
    administrators past `chain-admin`, Kuma and root on the Pi alone, and no
    Dozzle Cloud. And the one pair every agent shares lets any agent
    VM's `.env` read this VM's containers (the gateway's AGENTS.md section
    7, items 40 and 41, and section 5's row on Dozzle's networks). Refusing
    inspect at the proxy broke the agent's view instead (section 5). A
    secret passed as a file rather than a variable does not travel: since
    2026-10-17 the VPN's private key, the one secret here that is an
    account elsewhere, reaches gluetun so (section 5). The rest could follow
    where their images read a file; not done for them.
42. **A Dispatcharr dump from before its pin's release may not restore
    under it.** `restore.sh` loads each dump with `pg_restore --clean
    --if-exists` into the database the pinned image has just made, which
    drops only what the dump names. 0.33.0's `accounts_userappdata`
    (migration 0008) refers to `accounts_user`, which a 0.32.0 dump cannot
    drop and make again, so its load failed on `accounts_user_pkey`; in
    one transaction, it committed nothing, and Dispatcharr kept the empty
    database it had made, the old tree moved aside. An archive from before
    a Dispatcharr move restores under the pin it was taken with
    (docs/05-operations.md). The same dump loaded into an emptied schema,
    and 0.33.0 migrated it at its next start with the account and channel
    intact (section 8, 2026-10-24), so `restore_pg` could empty the schema
    first; not done.

---

43. ~~**Unpackerr's extracts are not group-writable.** The template's
    `file_mode` and `dir_mode`, `0664` and `0775`, pass through Docker's
    umask, `0022`, so an extract lands `0644` (observed at 1.0.0, which
    logged "Umask: 18"; 0.16.1 kept a zip entry's own mode). Every \*arr
    runs as the same `PUID` and owns what it hardlinks, so imports work;
    what fails is any other member of `PGID` changing an extract. Unpackerr
    reads no `UMASK`; an entrypoint that sets one before it starts would be
    the fix, and is not made.~~ **Closed** - Unpackerr starts under `.env`'s
    `UMASK`: its entrypoint is the image's shell, which sets it and hands
    over to the binary (section 5). Through Compose, an archive's files
    landed `0664` and its folder `0775` at `002` (section 8).

44. **qui ran from a rebuilt image, and behind a stand-in for Authentik.**
    GHCR serves qui's manifests, but its blobs come from
    pkg-containers.githubusercontent.com, which this host's proxy refuses,
    and no other registry carries qui. Its runs used v1.33.1's, v1.34.0's
    and v1.35.0's release binaries, each checked against the release's
    `checksums.txt`, in an image rebuilt from its Dockerfile's final stage
    on Docker Hub's `alpine:3.23`, without the apk extras Alpine's mirror
    refused: curl, bash, tzdata and su-exec. The stack's path uses none of
    them, the entrypoint's non-root branch and busybox `wget` for the
    healthcheck, but the published image itself was not run. Behind the
    gateway, Traefik v3.7.16, and v3.7.17 on 2026-11-03, ran the gateway's
    own route and chain for it with a test CA's certificate, and a stand-in
    answered as Authentik's outpost; the real outpost, its sign-in and Let's
    Encrypt were not run. Nor were its time zones without tzdata, its
    hardlink cross-seeding, or its automations and backups against real
    torrents.
45. **The architecture review's findings are open** (selfhost-gateway's
    docs/11-architecture-review.md, 2026-11-06). The first is this VM's:
    its nightly archives sit on the Proxmox host's own HDD and never leave
    it, where the gateway, apps and personal can each push theirs off-site,
    encrypted, once given a remote (F1), so one disk or host failure loses
    every \*arr database, Jellyfin's users and history and Seerr's
    requests. The rest reach it as they reach the others: the host's
    operating system outside the repository (F2), no check run on a pull
    request (F3), images pinned by tag and three rebuilt here at deploy
    (F4), no whole-VM backup (F5), this file mixing current state with its
    history (F7), and Homarr's, Tdarr's and Bazarr's patches re-read by
    hand at each release (F8). Its section 5 is the path; each closes as
    its remedy lands.

## 8. What was run, and what it showed

A stand-in for the house was built around a test host playing the VM: a
switch in its own network namespace, the Pi, a television and a router on it,
and beyond the router a userspace WireGuard server as the provider, a
resolver at 1.1.1.1 and an address echo at 1.1.1.4. The stack ran from this
repository unchanged except for one override file (plain DNS upstream, a
plain health target, no public-IP lookup), because the stand-in internet has
no DNS over TLS and no Cloudflare. `validate.sh` now fails that file, for
its plain DNS upstream, once `COMPOSE_FILE` names it: the invariants read the
model `COMPOSE_FILE` starts.

- The Pi reached every published port; the television reached none.
- The namespace egressed as the tunnel's address; the direct network as the
  VM's.
- With the provider stopped, the namespace had no egress at all.
- With gluetun's firewall policies set to ACCEPT and flushed and its tunnel
  rule deleted, the namespace's traffic left by the VPN bridge and the VM's
  forward chain dropped every packet (counter 7 to 24).
- Sibling names resolved inside the namespace (`jellyfin`, `seerr`,
  `sonarr`), and external names through the tunnel.
- Sonarr's qBittorrent client accepted qBittorrent 5.2.3's 204 login with the
  seeded password and refused a wrong one; Prowlarr's sync tests to Sonarr,
  Radarr and Lidarr passed with the `.env` keys.
- The port-forward hook returned in 82 ms and qBittorrent took the port.
- `docker restart media-gluetun` stranded seven members; `heal.sh` recreated
  exactly those, and a second run did nothing.
- `heal.sh` against a stand-in for the Docker CLI that handed the recreate to
  Compose 5.3.1's own `--dry-run`: a Lidarr stopped with `music` out of
  `COMPOSE_PROFILES`, joined to a gluetun since recreated, was recreated, and
  Compose turned its profile on to do it. It is now left stopped; with `music`
  on it is recreated, as are a stopped Sonarr joined to the gone gluetun and a
  running one in an old namespace. With a variable Compose requires missing
  from `.env`, a run with nothing stranded passed, and one with a stopped
  member failed, naming the variable.
- Dispatcharr's Postgres refused `secret` and accepted the generated password;
  after the post-rules, it and FlareSolverr were refused from `media_apps`.
- A backup, a deleted marker in Sonarr, and a restore brought the marker back
  with every container healthy; the drill refused a corrupted database and a
  tampered archive.
- The nightly backup, against copies of `backup.sh` and `lib.sh` run as root
  on scratch trees shaped like `CONFIG_ROOT`, with a stand-in for `docker`:
  - a finished Dispatcharr recording of 44 MB, made by FFmpeg with
    Dispatcharr's own HLS arguments and remuxed as it remuxes, made the
    archive 44 MB. A 13-minute recording continued live by the same command
    at four times real time grew the archive from 606 to 920 MB over four
    runs, and one run in five failed on `file changed as we read it` in its
    `.dvr_9_hls`. With `dispatcharr/recordings` left out, five runs beside
    it passed, each archive holding no recording and still Dispatcharr's
    `jwt` and `backups/`. A restore of such an archive left a recording
    only in the tree moved aside; Debian 13's `mv` moved it back over the
    empty `recordings` Dispatcharr makes at start, and refused one it had
    recorded into;
  - with `stats` on and Jellystat's Postgres 18.6 stopped, the backup wrote
    an archive holding neither a dump nor the data directory and exited 0,
    and the drill passed it. It now fails, naming the container, and writes
    nothing. Running, the server was dumped, 500 rows, and the drill read
    the dump; with `stats` off it was dumped while it ran and passed over
    while it did not; with `iptv` on and no Dispatcharr, the backup failed.
    With `stats` on and a `docker` that could not reach its daemon, it had
    written an archive without the dump and exited 0; it now fails too;
  - in Debian 13's userland (tar 1.35+dfsg-3.1), beside a writer moving
    trickplay folders in as Jellyfin does and saving qBittorrent's resume
    data as `QSaveFile` does, three runs in five ended at tar's `BT_backup:
    file changed as we read it` with no archive. With tar's 1 taken, five
    of five wrote an archive whose `MANIFEST` verified, two of them after
    that warning. A 300 MB file cut to 1 MB while tar read it failed the
    old run at `File shrank by 241579776 bytes; padding with zeros`; the
    new one exited 0, the file archived at 300 MB, all but its first 52 MB
    zeros. A file root could not read, with its DAC capabilities dropped,
    failed both at tar's 2, with no archive;
  - with `BACKUP_AGE_RECIPIENT` set and `age` off the `PATH`, the backup
    wrote an archive holding `env.names` and no `env.age`, and exited 0. It
    now refuses at the start, naming the package, and writes nothing; with
    `age` present, the archive's `env.age` decrypted to `.env` byte for
    byte, and with no recipient the names are recorded as before;
  - with `BACKUP_DEST` a 64 MiB tmpfs holding two archives of 15 MB, a
    night 8 MiB larger ended in `gzip: stdout: No space left on device` and
    left a 14 MiB `.partial`, which no prune matches; each normal night
    after it failed the same way and left another. A run stopped by SIGTERM
    to its group while tar wrote left its `.partial` too. Now neither leaves
    one, and the normal nights after the large one wrote and pruned;
  - a database named `sonarr/a#b.db` was snapshotted empty, from an empty
    `sonarr/a` the snapshot step created as root, and was left out of
    `config.tar` as live, and the run exited 0; `c?d.db` did the same, and
    `e%41.db` failed every backup as unable to open. With each path quoted
    in its URI, those, `Backups #1/x.db` and `sp ace é.db` were snapshotted
    with their rows, nothing was created, and the drill passed them, where
    the previous drill failed four of them;
  - a named pipe at `sonarr/pipe` held the snapshot step in `open`, waiting
    for a writer, until `timeout` ended the run at 20 s. Passed over now, it
    is archived by tar as a pipe and the run ends at once;
  - a database named `sonarr/x`, a newline, then `config.xml`, split its
    line in the snapshot step's exclude list, and tar then left
    `sonarr/config.xml` and `radarr/config.xml` out of `config.tar`, while
    the run exited 0. Debian 13's tar 1.35 split a NUL-separated list given
    with `--null` the same way. A database named `sonarr/t.db` and a space,
    a tab or a carriage return, which tar trims from the line, was archived
    live and a plain `sonarr/t.db` beside it left out, while the run exited
    0. Such a path now fails the run by name, as does a newline in a
    directory above a database; a plain file so named is archived;
  - the prune, its lines cut from the script and run on scratch archives:
    with `BACKUP_KEEP` at 0 or empty it removed every archive, the one just
    written included, and with an archive stamped later than tonight's, as
    a clock set back leaves one, `BACKUP_KEEP=1` kept that one and removed
    tonight's. The run now refuses such a value as it starts, before it
    writes anything, `BACKUP_DEST` included, and never counts tonight's
    archive among those to prune; with 2 and three older archives it kept
    tonight's and the newest of them, as before;
  - the snapshot step, cut from the script, with `sonarr/sonarr.db` and a
    link beside it to another app's database exchanged in a loop by
    `renameat2(RENAME_EXCHANGE)`, as Sonarr's account could in its own
    tree: the other database was in the snapshot in 26 and 16 of 60 runs,
    12 of the 16 in runs that went on to an archive. Walked by descriptor,
    each file judged by a descriptor of its own and SQLite's held to it by
    device and inode, it was in none of 300; 52 runs dropped the copy and
    failed, naming it, and 61 failed as SQLite, opening by name, refused
    the link, as before. On a tree of the cases above, with Radarr's WAL
    held open, not checkpointed, by a writer, and again through a link to
    the tree, the old step and the new gave the same status, summary,
    failures, live list and rows, the WAL's included. `backup.sh` run whole
    on it wrote an archive the drill passed. SQLite 3.45.1 followed a link
    given as the main file, and refused one in place of its WAL with
    `unable to open database file`.
- The failure alert, `alert.sh` with real curl 8.5.0 against a local
  listener answering after six seconds:
  - the `nobody` account read the whole `ALERT_URL`, topic and all, in
    curl's `/proc/<pid>/cmdline` and in `ps`. Handed to curl on stdin, as
    the gateway's `alert.sh` hands it, it appeared in no process's
    arguments, and the listener had the same POST at the same path; with
    the listener stopped, the alert failed, curl's 7;
  - a listener answering 301, 302, 303, 307 or 308 had the alert pass:
    curl follows no redirect without `-L`, and `-f` fails 400 and above
    only, so the alert went nowhere. Any reply outside 2xx now fails it,
    naming the code and not the URL; 200 and 204 pass, and 404 and 500
    still fail at curl's 22.
- With `/tmp` a tmpfs of 8 MiB, as Debian 13's `tmp.mount` mounts it, and an
  archive of 12 MiB of incompressible data, the drill and a restore each
  failed in `tar` ("Wrote only 8192 of 10240 bytes"), the restore before its
  prompt. Unpacked in `BACKUP_DEST`, the drill passed, the restore reached its
  prompt, a tampered archive was still refused, and nothing was left behind;
  with `BACKUP_DEST` missing, the restore stopped at `mktemp` before touching
  anything. Held once unpacked and sent SIGKILL, a drill left its
  `.unpack-*`, which the next drill did not remove; sent SIGTERM, it removed
  its own.
- The lock and the sweep, with copies of `backup.sh`, `restore.sh` and
  `lib.sh` run as root on scratch trees of two SQLite databases and 150 MiB
  of random data, a stand-in for `docker`, and stubs for `host-prep.sh` and
  `homarr.sh` that recorded whether the lock was held; on this host, and
  the first five again in Debian 13.7's userland (bash 5.2.37, util-linux
  2.41.5, findutils 4.10.0, coreutils 9.7):
  - a backup SIGKILLed with its process group while tar wrote the archive
    left its `.staging-*`, 157 MB, and a 22 MB `.partial`, and a drill so
    killed while it unpacked left its `.unpack-*`. Every backup and drill
    after them exited 0 and left them, and one more of each killed left
    six. Now the next run, a backup or a drill, removes each, naming it,
    and exits 0, and the one after finds none;
  - a backup and a drill started 0.3 s apart, either way round, and two
    backups or two drills, ran side by side, the drill checking the archive
    before the one being written. Now the second says it is waiting and for
    how long, and starts as the first ends: a drill behind a backup checks
    the archive just written, and a backup behind a drill is stamped when
    it took the lock;
  - a restore started beside a backup, a drill or a restore at its prompt
    unpacked beside it and reached its prompt; answered `restore` beside a
    backup, it replaced `CONFIG_ROOT` while the backup read it, and that
    backup's archive, the newest, held the tree from before the restore.
    Now a restore refuses at once, exit 1, having made nothing and called no
    Compose. A whole restore, with a backup and a drill started while it
    waited at its prompt, held the lock through `host-prep.sh` and
    `homarr.sh` and finished; the backup then archived the restored tree,
    and the drill checked that archive;
  - links named `.staging-x`, `.unpack-x` and
    `media-20261009-000000.tar.gz.partial`, to two directories and a file
    outside `BACKUP_DEST`, and a `.staging-y` holding a link to a third, were
    removed, the links as links, with every entry and checksum outside as
    before; `media-x.tar.gz`, two prior archives and nine other near names,
    `.staging`, `.unpackx` and `media-x.tar.gz.part` among them, were kept;
  - on five sets of archives, with `BACKUP_KEEP` from 1 to 5 and a stamp
    later than tonight's among them, the prune removed and the drill chose
    the same archives as before;
  - on this host alone: a backup's script SIGKILLed alone while its tar
    wrote left the tar running, holding the lock, and the next backup
    waited, swept 7 ms after the tar exited, and wrote its archive, where
    before it ran beside the tar and the staging and a whole `.partial`
    stayed. With `/run` read-only, a backup, a drill and a restore each
    refused, `BACKUP_DEST` not made. With the lock held past the wait, a
    minute read as a second in a copy, the drill failed after 30 seconds
    and a backup after 60, naming the lock. `nobody` could not open the
    lock file, and made and locked one in `/run/lock`. Run as `nobody`, with
    no archive named, one missing, `BACKUP_KEEP=0` or `BACKUP_DEST` missing,
    each script said and did what it did before. Not run: the timers under
    systemd, and a power cut, for which the process group's SIGKILL stood.
  - `BACKUP_DEST` given as a link to a directory: the prune kept all three
    archives with `BACKUP_KEEP=1`, the drill said "No backup found", and
    the sweep, listing it with the same `find`, would find nothing, since
    `find` follows no link it starts from. `validate.sh` passed it, with or
    without a trailing slash; it now fails it, naming the directory to give
    instead, and its output for the test `.env` is unchanged.
- The drill, against the pinned Postgres image: a dump truncated, replaced
  with text or with its header changed, and a good one with an image Docker
  could not pull (its exit 125), the daemon unreachable (exit 1) or an image
  without `pg_restore` (127), each ended "does not parse". The last three now
  end "docker could not run pg_restore", naming the dump unchecked, as does a
  `pg_restore` killed (137), and the three dumps still do not parse.
  `pg_restore --list` reads only the table of contents: it passed a dump of
  3.7 MB cut short at eight points from 20 KB to a byte short of its end, and
  one with a byte of its data changed. Read to its end, as the drill now
  reads every dump, each is refused, and a restore of one, which had reached
  its prompt, stops before it. Every case exits 1; the good dump still
  parses, and one of 120 MB took 1.9 s to read to its end, 0.2 s to list.
- A restore with `CONFIG_ROOT` written with a trailing slash, or two,
  stopped the stack and then failed at `mv` ("cannot move ... to a
  subdirectory of itself"), leaving it down. `restore.sh` now normalises the
  path first, and each spelling restored the archive, with the old tree kept
  beside it; an empty `CONFIG_ROOT` stops it before anything is stopped.
- Archives taken under umask 022, 077 and 000 restored `jellyfin/data`,
  0775, as 0755, 0700 and 0777, and under 077 `jellyfin.db`, 0644, as 0600:
  `cp -a` laid each snapshot directory's mode over the tree. With
  `--no-preserve=mode` every directory keeps the mode `config.tar` recorded,
  and a database is created 0666 less the restore's umask (coreutils 9.7,
  `copy.c`), 0644 here, under all three.
- Restores of Dispatcharr's dump, against a stand-in for its 0.31.0 image
  built from the tag around its own entrypoint, as GHCR's blobs could not be
  fetched here: loaded as soon as `pg_isready` answered, while the entrypoint
  was still migrating, the container restarted in each of ten runs, its
  `migrate` failing (`relation "django_migrations" does not exist`, in the log
  read); two ended with 173 migration records for 172, and one failed in
  `pg_restore`. Loaded once uWSGI had started, in one transaction, then
  restarted, eight of eight restored the marker with all 66 foreign keys and
  246 indexes, and nothing restarted on its own. A dump holding a table owned
  by a role the new server lacks failed, with none of it committed, where
  before its marker was committed beside the failure. Postgres 18.6's initdb
  answered `pg_isready` on its socket from the temporary server it stopped
  0.2 s later, and a load started then failed five times of five; probed over
  127.0.0.1, where only the final server listens, five of five loaded.
- Tdarr 2.91.01 with `auth` on: its internal node was refused 401 until
  given the seeded key, then registered; anonymous calls to its data API got
  401; the first registration succeeded and a second was refused 403.
- Seerr v3.5.0 under `stacks/requests.yaml` as it stands but for the names
  of its image, container and networks: Docker Hub's copy, pulled through
  mirror.gcr.io under GHCR's index digest. It was healthy by its own
  healthcheck, as `2000:2000` with every capability dropped. Against
  Jellyfin 10.11.11 and 12.2 it was set up as the local administrator,
  synced both libraries and signed alice in by Quick Connect, approved
  from her Jellyfin session; against 12.2 its scan, given the test
  network's CA for its Anime-List download, recorded a film available by
  the IDs in its NFO. Every call Homarr v2.1.2 and Janitorr v1.8.0 make
  that needs no TMDB, which the test network refused, answered with every
  field their code requires: `auth/me`, the request lists, counts and
  users, approve, decline and delete, and the Radarr and Sonarr settings.
  Approving a request already approved got 409, where v3.4.1 answered 200.
  - Upgraded from v3.4.1's tree, it applied `DropPushSubscriptionAuthUnique`
    and `RemapOverseerrDeletedStatus`: status 6 became 7 for a season and
    for a film outside the blocklist, a blocklisted film stayed 6, and a
    request on the remapped film reappeared in the lists. The API key held,
    and `settings.json` gained `hideRequested`. v3.4.1 then started healthy
    on the migrated database and answered the same calls.
  - v3.4.1 returned the requester's planted Pushover and Pushbullet tokens,
    PGP key and Telegram chat from `GET /request/:id`; v3.5.0 did not.
  - Signing out, v3.5.0 asks Jellyfin to remove the user's recorded device
    with its key in `Authorization`, which both servers authenticated;
    v3.4.1 sends `X-Emby-Authorization`, which 12.2 refused 401. The
    session's own device survives either way, as Seerr records another: for
    a Quick Connect sign-in, and for the administrator's, it records
    `BOT_seerr_<name>` while the session was made as `BOT_seerr`
    (`server/routes/auth.ts`).
- Dispatcharr under `stacks/vpn.yaml` as it stands, `cap_drop: NET_RAW` and
  all, but for the names of its image, container and networks, and with
  gluetun replaced by a container that only holds the namespace, as no tunnel
  can come up here: Docker Hub's copies, pulled through mirror.gcr.io under
  GHCR's index digests. 0.31.0 started, made its database with the generated
  password and took a superuser, a group and a channel; 0.32.0 over it applied
  its five migrations and served them back, the channel with `is_radio` false,
  Reverse Proxy Auth off and the default profiles renamed `FFmpeg` and
  `Streamlink`; a fresh 0.32.0 from an empty `/data` served in 16 s. None
  restarted on its own. Its root processes held Docker's defaults less
  `NET_RAW` (`CapEff` `a80405fb`), and a packet socket and a raw ICMP socket
  were refused; Postgres 17.11, Redis 8.10.1, uWSGI, Daphne and nginx listened
  on 5432, 6379, 5656, 8001 and 9191 on every interface, as before. `secret`
  was refused over TCP and the generated password accepted. `backup.sh`'s
  `pg_dump` ran on both, and `restore.sh`'s sequence loaded 0.31.0's dump into
  0.32.0, whose restart migrated it again with the account and channel intact.
- Tdarr 2.94.03 under `stacks/automation.yaml` as it stands but for the
  names of its image, container and networks: Docker Hub's copy, pulled
  through mirror.gcr.io under GHCR's index digest. Without `NET_RAW`, its
  init made `abc` 2000:2000, chowned in under a second and kept the FFmpeg
  7.1.4 it carries; the server and its internal node ran as 2000 with no
  capability and listened on 8265 and 8266 alone, and a packet socket and
  a raw ICMP socket were refused. It still asked GitHub for its plugin
  repository at start, which the test network refused. `smoke.sh`'s check
  held: the data API refused an anonymous call and a wrong key 401, took
  the `.env` key, and the internal node registered with it. It logged
  `Created "admin" user with seeded API key as password`, and a first
  registration was refused 403. `admin` signed in with the key and changed
  its password, which the key then no longer opened while the API still
  took it; a restart changed neither. Started without the stack's
  environment, it wrote `"auth": false` and no seeded key.
- Tdarr 2.95.01 the same way, with `UMASK` as the stack now passes it. Fresh,
  its init made `abc` 2000:2000 and kept the FFmpeg 7.1.4 it carries; the
  server and node ran as 2000 with no capability and umask 0002, PID 1 held
  Docker's defaults less `NET_RAW` (`a80405fb`), a packet socket and a raw
  ICMP socket were refused, and it listened on 8265 and 8266 alone.
  `smoke.sh`'s check held, and a wrong key got 401; it logged `Created "admin"
  user with seeded API key as password`, refused a first registration 403, and
  `admin` signed in with the key. Started on the `/app/server`, `/app/configs`
  and `/app/logs` that 2.94.03 had made, where `admin` had changed its
  password and a global setting had been toggled, it logged `Seeded API key
  already exists` and made no `admin`: the users table still held one row, the
  changed password signed in and the key did not, the setting held,
  registration was refused 403, and the internal node registered. With
  `UMASK=022` in `.env` the server and node ran at 0022. Without the stack's
  environment and with the internal node off, it wrote `"auth": false`, and
  the node's service waited on `sleep infinity` rather than restarting. Its
  call at start to `api.tdarr.io/api/v2/verify-key`, made by 2.94.03 too, sent
  the empty `tdarrKey`, not the seeded key.
- Single sign-on, against Authentik 2026.8.3 with the gateway's MFA blueprint
  applied and Jellyfin 10.11.11: `jellyfin-sso.sh` downloaded plugin 4.0.0.4,
  matched its SHA-256, installed it and restarted Jellyfin once; a second run
  and `--check` changed nothing; a rotated secret was reported by `--check`,
  then applied with a seeded account link kept. A user in `jellyfin-admins`
  went from the plugin's button through Authentik's password stage, was made
  to enrol a second factor (offered WebAuthn or TOTP; TOTP was enrolled), and
  came back an administrator; a user in `jellyfin-users` came back an ordinary
  user; a user in neither group was refused and no account was made. A
  television's Quick Connect code, approved by the ordinary user's SSO
  session, signed the television in with a token of its own.
- Single-sign-on accounts, against Jellyfin 10.11.11 (the pinned image,
  pulled from Docker Hub under the index digest GHCR serves) with plugin
  4.0.0.4 and a stand-in OpenID provider over TLS, whose `preferred_username`
  carried the gateway's `sso-` prefix. `jellyfin-sso.sh` ran as it stands,
  through a wrapper that gave `docker` the test container's name:
  - with the provider as the script wrote it before, a sign-in made
    `sso-alice` with Jellyfin's default provider and no password, and
    Jellyfin's login accepted `sso-alice` with an empty password. That
    script's `--check` passed it, and a local `sso-dave` made in the
    dashboard;
  - `--check` failed `defaultProvider`, `sso-alice` and `sso-dave`; a
    converge set the first, keeping the link, marked `sso-alice`, which then
    refused the empty password, and failed `sso-dave` by name. With
    `sso-dave` deleted, `--check` passed;
  - a new sign-in, as an administrator, made `sso-bob` marked, and it refused
    an empty password; Quick Connect signed a television in for both, and
    `sso-alice` signed in again through the plugin;
  - a local `sso-erin` with a password was taken over, under its own ID, at
    the first sign-in of the stand-in's `erin`, linked and marked, and its
    password was then refused;
  - against a stand-in for Jellyfin's API answering with the JSON the live
    Jellyfin returned, `--check` failed `sso-dave`, `SSO-Dave`, a linked
    account without the mark, the same renamed `alice`, an unmarked linked
    `sso-` account with a password and a provider without `defaultProvider`,
    and passed the plugin's accounts beside the administrator, linked or
    not, and a local `janitorr`. A converge set a random password on the
    linked accounts without one, marked every linked one and left `sso-dave`
    failed, posting nothing for it;
  - a save on the dashboard's user page, made through the API as
    `profile.tsx` makes it, renamed the plugin's `sso-carol` to `carol` and
    wrote Jellyfin's default provider back, and an empty password signed in
    as `carol`. The previous `--check`, looking at `sso-` names only, passed
    it; `--check` failed it, and a converge gave it a random password, which
    signed out its browser and its television, and marked it, and the empty
    password was refused. Saved again, it took Jellyfin's default provider
    and still refused an empty password; `--check` passed it, and Authentik
    signed it in again as `carol`;
  - a save of `sso-dan` without a change did the same: `--check` failed it,
    a converge set a random password and marked it, and a second save left
    it refusing an empty password; `--check` then failed it as signing in
    with a password, and a converge marked it without signing out its
    television. A second converge changed nothing;
  - a password set on a marked `sso-bob` was answered 204 and not kept: after
    a save, that password was refused and an empty one accepted;
  - the administrator, linked to Authentik's `root`, kept its password
    through `--check` and a converge. Its first sign-in through Authentik
    marked it, and its password was refused; the linking page's own call to
    remove the link, from that session, and a save on its user page restored
    it;
  - on a fresh Jellyfin, `sso-gil` and `sso-hal` were made by sign-ins, each
    marked and with no password. The previous script's converge changed
    neither, and a save of `sso-hal` then let an empty password in. This
    one's converge gave both a random password, signing out their browsers
    and televisions, and marked both. The next, after `sso-ina` was made by
    a sign-in, gave a password to it alone and signed out its devices alone;
    `sso-gil`'s television, paired again, stayed signed in through that run
    and the one after, which changed nothing. Saved afterwards,
    `sso-ina` and `sso-gil`, renamed `gil`, refused an empty password;
    `--check` failed `sso-ina` as signing in with a password, and a converge
    marked it and signed nothing out;
  - the administrator, linked to Authentik's `root` in
    `JELLYFIN_SSO_USER_GROUP` only, passed `--check` and a converge
    unchanged. `root`'s sign-in then marked it and took its administrator
    right, and its password was refused; a converge left both so. The
    linking page's call to remove the link answered 500 to the API key. The
    commands in docs/05-operations.md, run as written, gave it Jellyfin's
    provider and the right back, its password signed in, and the same call
    from that session removed the link;
  - against the stand-in API, now reporting a password for every marked
    account and storing one only through Jellyfin's own provider, a
    converge posted Jellyfin's provider for each linked, marked account,
    read it, set a password only where none was stored, and marked it again;
    `--check` posted nothing. With Jellyfin answering 500 to the read, the
    account was marked again and the run failed.
- Whether an account has a password, read from Jellyfin's database, against
  Jellyfin 10.11.11 and 12.2 (`linuxserver/jellyfin:version-12.2ubu2604`,
  Docker Hub's copy under GHCR's index digest) with plugin 4.0.0.4 and a
  stand-in OpenID provider built from oidc-provider 9.12.2, over TLS:
  - on 12.2, before the read, the converge set no password on `sso-alice`
    and `sso-bob`, which the plugin made with none, as `UserDto.HasPassword`
    is `true` for every account there; a save on the user page then let
    `sso-alice` in with an empty password after every converge, and
    `--check` passed a linked account renamed `alice` and Janitorr's
    account, each taking an empty password. 10.11.11, on the same steps,
    failed both;
  - with the read, on both releases alike, a converge gave each new account
    a random password, which signed out its browser (401), and the next
    converge wrote nothing: the `Users`, `Permissions` and `Preferences`
    tables hashed the same before and after it. A save on the user page left
    `sso-alice` refusing an empty password, and `--check` failed it as
    signing in with a password until a converge marked it again; `sso-dave`,
    renamed `dave` before any converge, took an empty password, `--check`
    failed it, and a converge gave it a password and marked it; Janitorr's
    account without a password failed `--check` until it had one;
  - with the script pointed at a copy of `CONFIG_ROOT` whose `jellyfin.db`
    was missing, held under an exclusive lock, without `Users.Password`,
    without `Users`, not a database, a link to the real one, a FIFO or a
    directory, `--check` and a converge each failed, naming the cause and the
    six accounts they could not judge, and the converge left a new account
    without a password untouched; locked, the run took ten seconds. Against
    a copy that never changes, the converge set that account's password
    through the API, read none back, failed naming it, and left it marked;
  - run as an account other than root the script stopped, and its reader,
    run alone, answered "only root may read it"; given a connection that
    never opened, it gave up after thirty seconds;
  - with Jellyfin's account (uid 2000) planting `jellyfin.db-wal`, then
    `jellyfin.db-shm`, then both, as links to a root-only canary beside a
    copy of 12.2's database, and replacing `jellyfin.db` itself with one,
    `--check` and a converge each failed, "cannot tell whether ...", and
    sealed nothing, and the canary kept its hash, size and owner; the
    `-shm` link beside a copy of 10.11.11's did the same. SQLite 3.45.1
    alone, as root and `mode=ro`, refused either link as well ("unable to
    open database file"), which covers a link planted after the script's
    own check. With the links gone the check passed, and on a clean database
    with neither file present SQLite made both, owned by the database's
    account with its mode, not by root.
- `jellyfin-sso.sh` against Jellyfin 10.11.11 and plugin 4.0.0.4, through a
  wrapper giving `docker` the test container's name and answering the
  discovery fetch:
  - after its own restart to load the plugin, `/health` answered 200 from the
    setup server about a second in, and the API 503 until some eleven
    seconds; with a stand-in for a health probe landing in that window, the
    install failed at its first call ("Jellyfin answered HTTP 503 to
    /Plugins"), stopping setup at `sso`. Its calls now wait that out for up
    to two minutes, as the `transcode` step's do, and the install passed; a
    stand-in answering 503 throughout failed after two minutes, named as
    still starting.
  - the plugin page's three "(Insecure)" switches, `DisableHttps`,
    `DoNotValidateEndpoints` and `DoNotValidateIssuerName`, each turn off a
    check of the discovery document (`SSOController.cs`, `Policy.Discovery`).
    Set together, or each alone with a seeded account link, `--check` passed
    them and a converge left them on; each now fails `--check` by name, a
    converge puts it back keeping the link, and the next `--check` passes.
  - `--check` read no other provider and judged no local account but an
    `sso-` one. A second local administrator with a password, signing in;
    a local account with an empty password, not an administrator; an
    OpenID provider `other` enabled with no roles, whose start route sent
    the browser to its own identity provider; a SAML provider enabled; and
    a local `janitorr` with `JANITORR_JELLYFIN_USER` empty each passed it.
    Each now fails `--check` and a converge alike, naming the accounts or
    providers, and so does `Authentik`, which the plugin keeps apart from
    `authentik`, a local account alone that is not an administrator, and
    Janitorr's without a password. The administrator and Janitorr's named
    account pass, as do a disabled local account, a disabled provider, and
    linked accounts with a password and another name, the administrator
    linked to `root` and a renamed `carol`, which the accounts row judges.
  - converged for `DOMAIN=old.example` and then `new.example`, the login
    page held a Sign in with Authentik button for each, the old one leading
    to a name that no longer resolved, and `--check` passed it. `--check`
    now fails a page offering the button more than once; a converge leaves
    the current one alone, keeping an operator's line beside it, and the
    next `--check` passes. An empty page, and one an earlier run wrote,
    behave as before.
  - the discovery fetch run with the image's curl 8.18.0 from Jellyfin's
    `172.30.1.96`, behind this firewall rendered from `.env`, to a stand-in
    Pi: with the table rendered for another `PI_LAN_IP`, the request timed
    out (exit 28) and the drop counter rose by 14 packets, reported as
    "did not answer within 10 seconds" with no word of the firewall, which
    a converge waited out in full; with the current table and nothing on
    the Pi's 443, the refusal (exit 7, counter 0) was the one case that
    named this VM's firewall. The hint now goes with the timeout, and the
    refusal names the gateway alone.
  - `SSO_WAIT` holding a subscript with a command in backticks or `$(...)`
    ran the command twice, as root, while Authentik was not answering, and
    `15m`, `0900` and `1e3` each stopped the wait on a bash error and ended
    the run with status 0 after its FAIL, which would have passed setup's
    `sso` step. Each, and `-5`, is now refused before anything runs, and
    the command never ran; `15`, `0` and an unset value wait as before.
- The firewall's Authentik exception: Jellyfin's `172.30.1.96` opened the
  Pi's 443; a neighbour at `172.30.1.130` did not, nor did the Pi's 80, nor
  another LAN host's 443.
- Intro Skipper, against Jellyfin 10.11.11:
  - release 1.10.11.24 matched the MD5 in the plugin's manifest and the
    SHA-256 pinned here;
  - it was installed, and loaded after one restart. Jellyfin listed it
    Active, registered its two tasks, and wrote its `meta.json` with
    `autoUpdate: false`;
  - a second run, and `--check`, changed nothing;
  - another version in its place was replaced by the pin, and a download
    that did not match the pin installed nothing;
  - disabled in the dashboard, it was reported, before and after the
    restart that applies that;
  - `JELLYFIN_INTRO_SKIPPER=false` removed it, and `true` put it back;
  - the SSO plugin's install, moved into the same routine, installed 4.0.0.4,
    which loaded beside it;
  - a Jellyfin in a restart loop, a paused one, and an FFmpeg that hung past
    thirty seconds were each reported as lacking Chromaprint, since `docker
    exec`'s refusal and status were discarded; each now fails naming the
    exit and Docker's reason, and an FFmpeg without Chromaprint still fails
    as lacking it.
- Jellyfin's plugins directory judged whole by `jellyfin-plugins.sh`
  (section 5; section 7, item 16), against Jellyfin 12.2 (Docker Hub's copy
  under GHCR's index digest, `sha256:1bb4f88d...`) run from
  `stacks/library.yaml` with only the image reference, the name and the
  network changed, its `CONFIG_ROOT` below a 0700 directory, through a
  stand-in for `docker` that gave the scripts the test container's name and
  answered the discovery fetch:
  - both scripts installed their pins, and both passed, converge and
    `--check`. 12.2 had made `.jellyfin-plugin` and `configurations`
    there, the plugins' settings in the second, and kept Intro Skipper's
    databases outside it, in `data/data/introskipper`.
  - planted as Jellyfin's account, one at a time: a third plugin's
    directory, an assembly at the top, a link to a directory outside the
    tree and one to a root-only file outside it, a named pipe, Intro
    Skipper 1.10.11.24's directory beside 12.0.4.0's, the SSO plugin
    4.0.0.3's beside 4.0.0.4's, an assembly in `configurations` and a link
    there. Both scripts' `--check` passed each before, and both converges,
    with all nine planted, reported nothing and removed nothing. Now
    `jellyfin-plugins.sh` fails each by name, within a second, while
    `jellyfin-sso.sh` still passes. It fails as well the plugins directory
    replaced by a link, the marker by a pipe and `configurations` by a
    link, each of which passed before too. Under strace, with all nine
    planted, the links were read by `readlinkat` alone and the pipe by
    `fstatat`; nothing in the tree was opened but `jellyfin`, `data`,
    `plugins` and `configurations`, each without following a link, and the
    pinned Intro Skipper assembly its own pin reads; and neither link's
    target was touched, though the directory linked held a pipe named
    `planted.dll`. A converge failed the same way and left all nine as
    they were, inode for inode. smoke.sh's own block, run alone, passed
    the clean directory and failed a third plugin, showing the check's
    lines.
  - Jellyfin, restarted with some of them, listed the planted directory as
    a plugin, `Malfunctioned` for want of a real assembly, and wrote its
    `meta.json`; with an assembly in `configurations` it listed a plugin
    named `configurations`; through the link to a directory outside the
    tree it tried to load the assembly there, and wrote that plugin's
    `meta.json` through the link. The assembly at the top it ignored.
  - with `JELLYFIN_INTRO_SKIPPER=false`, `--check` failed the installed
    pin once, as before, and named a third plugin and a link named
    `Intro Skipper_9.9.9.9`; a converge removed Intro Skipper's two
    directories, as before, and named and left the other two. Cleaned, a
    converge and `--check` passed, and `true` installed the pin again.
  - the removal under `JELLYFIN_INTRO_SKIPPER=false`, on scratch trees with
    `docker` stubbed: as root before, it removed a directory owned by
    `PUID` and one owned by root alike. Run now as Jellyfin's account, it
    removed the first as before, and left the second, the converge failing
    and naming the plugins directory.
  - with `JELLYFIN_SSO_CLIENT_SECRET` empty, the SSO plugin's directory,
    which Jellyfin still ran, passed both checks before, the SSO one by
    skipping; it now fails `jellyfin-plugins.sh`. An `SSO_VERSION` line
    the check could not read failed it too.
  - with the SSO plugin's directory renamed 4.0.0.3, as a moved pin leaves
    it, the `plugins` step failed on it, and setup.sh, then running
    `plugins` first, would have stopped there; with `sso` first, as
    setup.sh now runs them, `sso` installed 4.0.0.4 in its place and
    `plugins` passed. With Intro Skipper's renamed 1.10.11.24 the same
    way, `--check` named it beside the missing pin, and a converge
    installed 12.0.4.0 in its place, removing it unnamed, and passed.
- Transcoding, against Jellyfin 10.11.11 with the stand-in card: a converge
  set NVENC and the declared codecs; a second run and `--check` changed
  nothing; settings changed through the API made `--check` fail and a
  converge put them back, confirmed by reading them again. A codec refused by
  the decoder or the encoder, a failed tone map, a driver that does not
  answer, a container without `nvidia-smi`, a probe killed part-way and a
  refused API key each failed with Jellyfin left as it was; an empty API key
  proved the card and set nothing. Every call ran as Jellyfin's account.
  Straight after a restart, with `/health` already answering, Jellyfin's API
  still answered 503, the window the `transcode` step can land in after
  `sso` restarts Jellyfin: its calls now wait that out, for up to two
  minutes, and give up once those pass with nothing answering.
  Eight mutations of the codec lists and of `compose.gpu-nvidia.yaml` each
  made `validate.sh` fail, and the toolkit's absence failed setup's
  preflight.
- Jellyfin 12.2 (`linuxserver/jellyfin:version-12.2ubu2604`, Docker Hub's copy
  under GHCR's index digest, `sha256:1bb4f88d...`), run from
  `stacks/library.yaml` with only the names, networks and the test CA changed,
  with plugin 4.0.0.4, Intro Skipper 12.0.4.0 and the stand-in OpenID provider
  over TLS:
  - it ran as `PUID` under the six capabilities and `no-new-privileges`, and
    its healthcheck passed. After the wizard, `/health` and `/System/Ping`
    answered anyone and `/System/Info` refused them (401), as `smoke.sh` and
    `homarr.sh` expect;
  - with the API key, `Authorization: MediaBrowser` and `?ApiKey=` were taken,
    and `X-Emby-Authorization`, `X-Emby-Token`, `X-MediaBrowser-Token`,
    `?api_key=` and `Authorization: Emby` refused (401). Read in their source,
    not run: Seerr v3.4.1 signs a device out with the first
    (`server/routes/auth.ts`, `/logout`), and v3.5.0 with `Authorization`;
    Seerr's other calls, Homarr's at v2.1.2 and v2.3.0 (`@jellyfin/sdk`
    0.13.0), Jellystat 1.1.12's, its websocket included, and Janitorr v1.8.0's
    send `Authorization: MediaBrowser`, each to a route 12.2 still has;
  - `jellyfin-sso.sh` installed 4.0.0.4, which loaded Active. A user in
    `jellyfin-users` came back an ordinary user and one in `jellyfin-admins`
    an administrator, Jellyfin itself redeeming the code and reading the user
    and the keys from the provider; one in neither was refused, and no account
    was made. Quick Connect signed a television in;
  - `jellyfin-plugins.sh` installed Intro Skipper 12.0.4.0, whose archive
    matched the MD5 in Intro Skipper's `12.0/` manifest and the SHA-256 pinned
    here. After one restart Jellyfin listed it Active with its two tasks and
    wrote its `meta.json` with `autoUpdate: false`; a second run and `--check`
    changed nothing, and 12.2's FFmpeg has Chromaprint;
  - `jellyfin-transcode.sh`, with the stand-in card around jellyfin-ffmpeg
    8.1.3, proved the GTX 1070 Ti's lists and HDR tone mapping and set them; a
    second run and `--check` changed nothing, a change made through the API
    failed `--check` until a converge put it back, and a refused HEVC decode,
    or encode, failed with Jellyfin left as it was;
  - `backup.sh` snapshotted `jellyfin.db` and Intro Skipper's two databases,
    the drill passed, and 12.2 started on the archive, unpacked as
    `restore.sh` unpacks it, with its accounts, both plugins Active and the
    links kept. A `network.xml` written as `seed.sh` writes it read back
    through the API with the Pi as a known proxy;
  - the linking page's client, sending `X-Emby-Authorization`, was refused
    (401) at `sso/OID/links`; with `Authorization` and the API key the call
    answered 500. The removal docs/05-operations.md now gives, run as written
    against 10.11.11 and 12.2, took the administrator's link out and left the
    rest of the provider's configuration as it was, byte for byte. The
    administrator, marked as the plugin's and stripped of its right through
    the API, got both back from the steps before it, and its password signed
    in.
- Jellyfin 10.11.11 moved to 12.2 on its own tree: six accounts, links to the
  stand-in provider and both plugins at their previous pins, but no library,
  so how 12.2 migrates a library's items was not seen. `backup.sh` wrote an
  archive, and the drill passed. 12.2, started from the stack file on that
  tree, migrated the database as it started, from 71 recorded migrations to
  107, set `EnableLegacyAuthorization` to false, loaded 4.0.0.4 and refused
  Intro Skipper 1.10.11.24 (`NotSupported`). `jellyfin-plugins.sh` then
  replaced it with 12.0.4.0, Active after one restart, and `jellyfin-sso.sh`
  passed; alice signed in again through the provider, the administrator with
  its password, and every account was kept. 10.11.11, started on the migrated
  tree, passed its healthcheck and failed its queries (`no such column:
  b.ExtraIds`). The archive, unpacked as `restore.sh` unpacks it, brought
  10.11.11 back with both plugins Active and the `Users`, `Permissions` and
  `Preferences` tables as they were before the move.
- Seeding, against qBittorrent 5.2.3 with Prowlarr 2.6.5 and Sonarr 4.0.20
  in its namespace:
  - `qbittorrent-seeding.sh` converged qBittorrent's defaults, then drift
    set through its API as the options page sets it (a time limit, an
    inactive limit, Remove), and `--check` failed each first; ratios of 1.5,
    empty and absent converged too, and the limit survived a restart in
    `qBittorrent.conf`;
  - a 24 MiB episode downloaded from a stand-in seeder stopped in the second
    it finished, having uploaded nothing ("Torrent reached the share ratio
    limit. Torrent stopped."). Started again by hand, it was stopped within
    ten seconds; force-started, it seeded on and the check failed; given a
    ratio of its own, it seeded and the check noted it, as it now does only
    for a private torrent (below);
  - Prowlarr's answers for an enabled private indexer failed the check with
    no Seed Ratio and with 0, and passed with 1.0; an enabled public one and
    a disabled private one were passed over. A refused key, and a stopped
    Prowlarr or qBittorrent, each failed with the cause named;
  - autobrr v1.87.0, built from its tag, beside stand-ins for qBittorrent
    and Prowlarr, with filters, actions, indexers and a Torznab feed made
    through its API, whose answers then shaped a stand-in autobrr's. An
    action at ratio 0.5 for BeyondHD, whose Prowlarr indexer had 1.0,
    failed, as did one with no ratio inheriting the global 0, and a feed read
    through Prowlarr's indexer 7 below that indexer's 2.0; raised through the
    API, all three passed, and an action handing BeyondHD to Sonarr was
    noted. A key it never made was refused (401); with the key empty, the
    check failed once autobrr had an account and noted it before, passing
    setup's step on a fresh install. A key supplied to autobrr was replaced
    with one of its own;
  - against the stand-ins, thirty-three crafted cases: an action below its
    tracker's ratio failed (0.99 against 1.0, and 0.004, which autobrr sends
    as 0.00), at and above it passed; an action without a ratio was judged by
    qBittorrent's global ratio (0, 0.5, 1, none), its category's and its
    parent category's; a public indexer, by Prowlarr or by autobrr, was
    passed over, and failed once Prowlarr called it private; a private
    tracker Prowlarr lacks was noted and held to seeding at all; a tracker
    was matched through a subdomain and a feed through Prowlarr's newznab
    route; a feed outside Prowlarr was noted and not judged; a disabled
    filter, action and indexer were passed over, and each failed once
    enabled. autobrr stopped, with a key and without, the profile off, and
    Prowlarr refusing its key each failed or noted with the cause named;
  - against the same stand-ins, time limits: an action with Ratio 1.0 and a
    Seed time of 1 minute, or 4319 against BeyondHD's Seed Time of 4320,
    failed, and 4320 passed; any Seed time failed while Prowlarr gave the
    tracker none, and 4320 failed against a Pack Seed Time of 10080, named as
    the Pack Seed Time, as did a category's inactive limit of 4320; 4319
    against that pair was named short of the Seed Time. Without one of its
    own, a category's seeding limit (0, 60, a parent's 1) and inactive limit
    (0, 60) each failed, and 4320, 10080 and -1 passed. A category `tv ` was
    read as `tv`, and the template `{{ .Indexer }}` was judged by category
    `beyondhd`'s 0.5. Each of these had passed before. One action for two
    private trackers was counted once, Prowlarr refusing its key failed once
    rather than twice, and so did qBittorrent refusing its key or stopped,
    with autobrr on; with `COMPOSE_PROFILES` absent the check noted autobrr
    off, where it had stopped on an unbound variable;
  - qBittorrent 5.2.3 itself, with category limits written to its
    `categories.json`, answered them as the check reads them, -2 for unset;
    the check, run against it, failed an action under `autobrr`'s inactive
    limit of 0 and one under `tv/hd`, inheriting `tv`'s seeding limit of 60,
    and passed once each action had a Seed time of 4320 of its own and
    neither used `autobrr`'s category. Against a Pack Seed Time of 10080 the
    two failed again, named as falling short of the Pack Seed Time; with a
    key qBittorrent refused (403), the check failed once;
  - Sonarr's client test passed with Stop and refused Remove ("qBittorrent is
    configured to remove torrents when they reach their Share Ratio Limit").
    Its debug log tracked the stopped torrent as `Completed`, free to move
    and remove, under the global 0, and as `Completed (readonly)` under a
    ratio of its own;
  - the `seeding` step ran from `setup.sh` as the operator, and `validate.sh`
    failed seven malformed ratios and three malformed autobrr keys.
- qBittorrent 5.2.4 (section 5's seeding rows):
  `linuxserver/qbittorrent:5.2.4` from Google's mirror of Docker Hub, index
  `sha256:b522f9f4b769f8f36d49d22d5eb6a92e9aa18904c6a1830b1439df511ec21983`,
  the index GHCR serves for the tag (build `5.2.4_v2.0.15-ls479`, 2026-09-29),
  run by the stack's own service definition as `docker compose config`
  resolves it, in the namespace of a stand-in for gluetun on gluetun's image,
  beside Sonarr 4.0.20, Radarr 6.4.4, autobrr v1.88.0 and a stand-in Prowlarr:
  - against 5.2.3's build it differs in `/app/qbittorrent-nox` alone: its
    Alpine packages, init scripts and other files of its own are the same.
    5.2.3 and 5.2.4, run in turn on one configuration, answered every call the
    scripts make with the same keys and values, WebAPI 2.15.1, and the same Qt
    6.11.2, libtorrent 2.0.15.0 and OpenSSL 4.0.2. Between the tags upstream
    changed no file under `src/webui/api`, nor `webapplication.cpp`,
    `sessionimpl.cpp`, `torrentimpl.cpp`, `password.cpp` or `apikey.cpp`;
  - it passed its healthcheck under the stack's capabilities. `seed.sh` seeded
    it and checked the file it rewrote; a static `TORRENT_PORT` and a changed
    password, each converged while it was stopped, took: it listened on 51413,
    and the new password logged in with 204 and the old one got 401;
  - `qbittorrent-seeding.sh` converged its share limit; a time limit, an
    inactive limit and Remove, each set through its API, failed `--check` and
    were put back, an empty ratio converged too, and the limit survived a
    restart in `qBittorrent.conf`. Category limits written to its
    `categories.json` answered as the check reads them, -2 for unset;
  - ten complete torrents made for the test, as for 5.2.3 further down: the
    defaults, public and private, and one with a seeding time limit of 60
    alone stopped as they completed; a ratio limit of 2 of their own, public
    and private, a category with no ratio limit, and Enable super seeding of
    their own, public and private, and of their category's seeded on. The
    check failed the four public ones and a force-started one and noted the
    two private ones; at 1.5 it noted the six; with the public ones stopped,
    it passed;
  - smoke.sh's qBittorrent block, cut from the script as it stands, passed.
    With `bypass_local_auth` on, qBittorrent's loopback answered 200 and the
    VM 403, and with the subnet whitelist on, a caller inside it 200; the
    block failed each;
  - the port-forward hook, run in gluetun v3.41.3's image as gluetun runs it,
    returned in 98 ms, and qBittorrent took the port; given a wrong key, it
    kept its port and the hook went on retrying;
  - Sonarr 4.0.20's client test passed with Stop, refused Remove with the
    message it gave 5.2.3, and refused a wrong password; Sonarr and Radarr
    each saved the client;
  - not rerun: a download from a seeder, which needs the tunnel's `wg0`,
    absent from the stand-in; share limits were seen on torrents complete when
    added.
- autobrr v1.88.0 (section 5's autobrr row; section 7, item 8), whose GHCR
  image, index
  `sha256:e200008d43fe6cd2d944c9bcf20900cfb8ba8a8e509625bb78ee51910b994005`,
  would not pull, as v1.87.0's would not: built from its tag in a container,
  by the tag's `distrib/docker/ci.Dockerfile`, from which GHCR's image is
  built, without its `apk add`, Alpine's mirror being refused, or the profile
  its release workflow makes; on curlimages/curl 8.22.0 and Alpine 3.24.1
  where GHCR's has Alpine 3.24.2 and apk's curl. Run by the stack's own
  service definition, as `2000:2000` with every capability dropped, beside
  qBittorrent 5.2.4 and a stand-in Prowlarr:
  - its healthcheck passed; `/api/config` read back the host, the port and
    update checks off as the environment sets them, and its new alerts
    answered none;
  - on a fresh database the onboarding probe answered 204, which the check
    noted, and with an account 503, which with the key empty it failed; a key
    supplied to `/api/keys` was replaced with one of its own, 32 hex
    characters, and the supplied one got 401, which the check failed;
  - on a copy of the database v1.87.0 had made for the runs above, it kept a
    backup, `autobrr.db_sv0_<date>.backup`, applied its two migrations,
    `98_irc_update_nordicbytes_network` and `99_add_notification_inbox`, and
    answered for the same filters, actions, indexers and feed with every field
    the check reads as v1.87.0 had, an IRC channel's `sizeunits` the one key
    added. v1.87.0 refuses a database that has applied more migrations than it
    defines (`pkg/migrator/migrator.go`, read, not run), so going back is to
    that backup or to `make backup`'s;
  - the real cases above again, the limits set through its API: an action at
    0.5 for BeyondHD against Prowlarr's 1.0, one with no ratio under the
    global 0, and a feed read through Prowlarr's indexer 7 below its 2.0 each
    failed, and raised, passed, an action handing BeyondHD to Sonarr noted;
    under qBittorrent 5.2.4's own categories, the four steps of the run
    against 5.2.3's gave the same verdicts, and qBittorrent refusing its key
    failed once; autobrr stopped failed, naming the cause, and its profile off
    was noted;
  - the crafted cases of the earlier runs, seventy-nine of them, against
    stand-ins answering as v1.88.0 and as v1.87.0 had, printed the same for
    both, and, but for the public-indexer line added since, what they printed
    for v1.87.0.
- The LDAP outpost's retirement, with Compose 5.3.1 and a stand-in for its
  container: with the service gone from the Compose file, `up -d` warned of
  the container and left it running, `down` left it too, and
  `up -d --remove-orphans` removed it; with the service still declared and
  its profile off, `--remove-orphans` left it running. `172.30.1.53` left in
  the firewall with no service fixed at it - bare, as `/32`, as `2887647541`
  or `0xac1e0135`, inside `172.30.1.0/26` or `172.30.1.50-172.30.1.60`, in
  the rule's set, in a rule of its own or in a named set - and `ldap` left in
  `COMPOSE_PROFILES`, each made `validate.sh` fail; the same firewall with the
  service still declared passed, and `172.30.1.52/31` there failed for `.52`.
  With nft's listing refused, `validate.sh` noted the comparison as not made;
  with the listing unreadable, the invariants failed instead of passing.
  `@nh,96,32 0xac1e0135`, and `ip saddr 172.30.0.0/16`, each in a rule of
  its own to the Pi's 443, passed, as section 5 records.
- `check-tags.sh` across tag shapes, against GHCR's and Docker Hub's live tag
  lists. GHCR's blob downloads were refused by the test network's proxy, so
  each image's build date was Docker Hub's push date for the same tag, whose
  linux/amd64 digest matched GHCR's. Jellyfin 10.11.11, which linuxserver
  follows with 12.0 and 12.1 tagged only `12.0ubu2604-ls48` and
  `12.1ubu2604-ls49` to `-ls51`, read as current before and now reads `!`,
  newer in another tag shape, `12.1ubu2604-ls51`; the case the gateway's
  script cites, `docker.io/tecnativa/docker-socket-proxy:0.3`, went from
  current to `v0.5.0`. Every other linuxserver pin and every Docker Hub pin
  read as before. Sonarr 4.0.20's eleven `5.14-2.0.0.5344-ls*` tags, and with
  qBittorrent pinned at 5.2.4, its newest, thirty-three `14.x` build tags, all
  built in 2020 or 2021, were dated and passed over, taking the run from 29 to
  68 seconds. With a `12.1.1ubu2604-ls55` added to Jellyfin's list and dated
  after the pin, ordering the candidates by every run of digits, as a first
  draft did, put `ubu2604` above the third component and named
  `12.1ubu2604-ls51`; ordered by the leading version first, it names
  `12.1.1ubu2604-ls55`.
- The plugin lines in `check-tags.sh`, against the live 9p4 and Intro Skipper
  manifests with one release added each time, and Jellyfin at 10.11.11. An SSO
  4.0.0.5 built for 10.11.12.0 was offered as newer before, by a prefix match
  on 10.11, and is passed over now. Built for 10.11.11.1, it was offered by
  that match, and an Intro Skipper 1.10.11.25 by a comparison that stopped at
  three components; both are passed over now. Built for 10.11.11.0 or 10.11.11
  the SSO release is offered, and 5.0.0.0 for 10.12.0.0, or 4.0.0.5 for
  10.10.0.0, is not. `validate.sh` read `INTRO_SKIPPER_ABI` to three
  components as well, and passed 10.11.11.1; it fails it now, as it fails
  10.11.12.0 and 10.10.11.0 and passes the pinned 10.11.11.0.
  `linuxserver/jellyfin:10.11.11` itself, given the pinned SSO archive with
  its `meta.json` set to each target in turn, skipped the plugin at 10.11.12.0
  and 10.11.11.1 and loaded it at 10.11.11.0 and 10.11.11 (`PluginManager.cs`,
  `LoadManifest`, `_appVersion >= targetAbi`, with `_appVersion` the
  assembly's 10.11.11.0).
- `check-tags.sh` and `validate.sh` with Jellyfin at `version-12.2ubu2604`:
  - against the live tag lists and manifests, Jellyfin, plugin 4.0.0.4 and
    Intro Skipper 12.0.4.0, the last from the `12.0/` manifest, read as
    current, and every other pin read as before the move;
  - against GHCR's tag list and both manifests, answered by a stand-in with
    one tag or release added each time: a `version-12.3ubu2604` built after
    the pin was named newer, and passed over when dated before it;
    `version-13.0ubu2604` was named newer and marked `!`; a
    `12.2.1ubu2604-ls61` was named, newer in another tag shape, where a first
    draft, comparing the two by every run of digits, read the pin as current,
    the pin's `ubu2604` outranking the third component; a rebuild of 12.2
    alone, `12.2ubu2604-ls54`, left the pin current. The previous pin,
    `10.11.11`, read newer in another tag shape, `12.2ubu2604-ls53`;
  - the SSO plugin's 4.0.0.4, for 10.11.0.0, read as current on 12.2, where
    the script before the move could not query it (section 7, item 14). A
    4.0.0.5 for 10.11.0.0 and a 5.0.0.0 for 12.0.0.0 were each offered, the
    second when both were listed, and a 5.1.0.0 for 12.3.0.0 was passed over;
    a manifest without the pinned build could not be queried, and said why;
  - an Intro Skipper 12.0.5.0 for 12.0.0.0 was offered, and a 12.3.0.0 for
    12.3.0.0 and a 1.10.11.30 for 10.11.11.0 passed over; with the manifest at
    `12.2/` alone, the `12.0/` it asked for answered 404 and it could not
    query. With the tree at 10.11.11 it asked `10.11/`, offered the SSO
    plugin's 4.0.0.5 for 10.11.0.0 and Intro Skipper 1.10.11.25, and passed
    over a 4.0.0.5 for 10.11.12.0;
  - `validate.sh` passed `version-12.2ubu2604` and `12.2ubu2604-ls53` with
    `INTRO_SKIPPER_ABI` at 12.0.0.0, the first at 12.2.0.0 as well, and
    `10.11.11` and `version-10.11.11ubu2604` with it at 10.11.11.0. It failed
    `version-12ubu2604`, `version-10.11ubu2604`, `10.11` and `latest` as not
    exact, and Intro Skipper's pin at 10.11.11.0, 12.3.0.0 and 13.0.0.0
    against 12.2, at 12.0.0.0 against 10.11.11, and at 10.11.11.1 against
    10.11.11.
- `firewall.sh` against the values it renders, run as `make firewall` runs it,
  `keep` typed, in a scratch network namespace with `/etc` overlaid, with nft
  1.0.9. `VPN_ENDPOINT_PORT` at `1-65535` and at `53`, `PI_LAN_IP` naming a
  second host and `ADMIN_SUBNET` at `10.0.0.0/8` each passed `nft -c` and were
  loaded and persisted before, without `validate.sh`, which refuses all four;
  whether trixie's nft 1.1.3 accepts them too is unverified, and no longer
  matters, since the refusal now comes before nft runs. Each is refused now,
  before anything is rendered, with nothing loaded or written, as are `LAN_IF`
  at `ens*` or with a quote in it, a public or a `/24` entry in `DNS_SERVERS`,
  the Pi at `172.30.1.96` or at `fd00::2`, two admin ranges or an IPv6 one,
  the port `{ 51820, 53 }` and 853. `validate.sh` printed the same line for
  each of the fourteen, both scripts now taking the rules from
  `firewall_values` in `scripts/lib.sh`. Before, `firewall.sh` checked none of
  these values, and `validate.sh`'s value checks passed an IPv6 Pi, resolver
  or admin range, which only its `nft -c` check then failed: the template's
  sets are `ipv4_addr`. With `firewall_values` made to fail, `validate.sh`
  failed and `firewall.sh` stopped with nothing rendered. The test `.env`
  applied as before, and `--check`, which passed the table it had loaded,
  refused a port range written in afterwards.
- The smoke test, run whole as it stands, in a network namespace of its own,
  against stand-ins for the docker CLI and for the apps' APIs:
  - a container Docker had restarted seven times, the last twelve seconds
    before, as Decluttarr's thirty-second loop leaves it, passed as running
    and healthy, and failed only while its healthcheck was starting. Reading
    its restart count, the smoke test failed it either way, and one restart
    290 seconds old; one three days old passed. On Docker 29.6.2, a real
    container that exits after twelve seconds under `unless-stopped`, with
    Decluttarr's healthcheck timings, read running and healthy in 65 of 120
    half-second samples, running and starting in 55, and restarting in
    none; standing in for Decluttarr, it passed the container check in five
    runs of ten before and failed in ten of ten after. One restarted once,
    eight minutes before, passed, and `docker restart` set the count to 0.
  - Prowlarr taken out of gluetun's namespace, onto `media_direct` and
    `media_apps` with its own port, and gluetun without that port or its
    alias, passed `validate.sh` with output identical to the stack's, and
    the smoke test printed nothing for it. Against `MEDIA_TUNNELLED`, both
    failed it by name; so did `validate.sh` for a name in the list that no
    stack declares and for a member missing from it.
  - with Sonarr's request to the trace address failing, the smoke test
    blamed DNS through the tunnel, which that request never uses: curl,
    given `https://1.1.1.1/cdn-cgi/trace` in a namespace with no network and
    no resolver, went straight to the connection, and given a name failed at
    the lookup. The failure now names the address and gluetun's log.
  - with the iptv profile on and Dispatcharr's 5656, 6379 and 8001
    answering on `media_apps`, as a post-rules line narrowed to
    `--dports 5432,8191` leaves them, the smoke test probed 5432 alone and
    passed all of them as loopback only. It now probes each of the four,
    and failed those three by name; each failure, and FlareSolverr's, says
    the file does not refuse the port or gluetun did not apply it, where it
    had blamed gluetun alone.
  - an account without privileges, polling every `/proc/<pid>/cmdline`
    while the smoke test ran, read all seven API keys it sends - the
    \*arrs', qBittorrent's and Tdarr's - from curl's arguments. Handed to
    curl on its standard input instead, none appeared; every check still
    passed, and with every key changed each one failed.
  - the port-forward hook, run in gluetun v3.41.3's image as gluetun runs
    it, against a stand-in that answered after three seconds: the same
    account read qBittorrent's key from wget's arguments. That wget is GNU
    Wget 1.25.0, which refuses a `--config` on its standard input ("Exiting
    due to error in /dev/stdin"; `file_exists_p` admits only a regular file,
    read at v1.24.5, the newest tag reachable here). The key now reaches it
    in a wgetrc of mode 0600, removed when the hook ends: the account saw
    `--config=/tmp/tmp.cEofIa` and no key, the stand-in received the
    header, and qBittorrent 5.2.3 took the forwarded port. Given a wrong
    key, it kept its own port and the hook went on retrying.
  - qBittorrent 5.2.3, seeded with an API key, then given each bypass
    through its API: with `bypass_local_auth`, an anonymous caller from
    outside the container was refused 403 and one on its loopback answered
    200; with the subnet whitelist on, a caller inside it answered 200. The
    preferences it returned in each state, served to the smoke test, passed
    its refusal check every time; read for the two flags, each bypass, and
    a preferences answer without the flag, failed, and both off passed.
  - `qbittorrent-seeding.sh` and `jellyfin-plugins.sh`, run as they stand
    against the same stand-ins: with qBittorrent's limits as `.env` gives
    them, a force-started torrent and a private indexer without a Seed
    Ratio, the smoke test said the seeding differed from `.env` and sent the
    operator to `make seeding`, which changed nothing and failed the same
    two; it said the same of FFmpeg without Chromaprint, which
    `jellyfin-plugins.sh` cannot change either. Each header now says only
    that the check failed, over every line it printed, and the drift a
    converge repairs names it: a time limit set in qBittorrent, which
    `make seeding` then put back, the next smoke test passing; Intro Skipper
    present under `JELLYFIN_INTRO_SKIPPER=false`; and the plugin missing.
  - `jellyfin-sso.sh` against Jellyfin 10.11.11 with the pinned plugin: with
    a second local administrator, which a converge leaves for the operator
    to delete, the smoke test said single sign-on had drifted and sent the
    operator to `sudo ./scripts/jellyfin-sso.sh`, which failed the same way.
    Its header now says only that the check failed, and the drift a
    converge repairs names `make sso`: Quick Connect off, and the provider's
    authorisation switched off on the plugin's page, each of which
    `make sso` put back, the next smoke test passing.
  - `jellyfin-transcode.sh`, run as it stands with a stand-in card
    answering in the probe's own terms: with the default
    `JELLYFIN_HW_DECODE`, the smoke test said the card did every codec
    `.env` gives it and dropped the note that VC-1 was taken on trust, and
    with HEVC's sample failing it dropped that note too. Both notes now
    follow the pass line, which claims only the codecs that could be tried.
  - with HEVC's sample failing, `jellyfin-transcode.sh` noted HEVC as taken
    on trust, passed `--check`, and a converge put `hevc` in Jellyfin's
    hardware list. It now fails it, as a codec never tried on the card, and
    leaves Jellyfin as it was; VC-1 alone is still noted. The card may well
    decode such a codec, so the closing line says to run it again or take
    out what the card cannot do or FFmpeg cannot make a sample of; a codec
    the card refused still gets the advice to take it out. The smoke test's
    header says only that the check failed, and the drift `make transcode`
    repairs, Jellyfin's settings differing from `.env`, now names it.
  - with nft and `firewall.sh` run as they stand, the rendered table loaded
    in the test's own namespace and a copy bound over `/etc/nftables.conf`:
    the Pi's accept missing from that file alone, from the loaded table
    alone, and `LAN_IF` emptied in `.env` each gave the smoke test's one
    line saying the loaded table differed. It now prints `firewall.sh`'s
    own account under its failure: the file and its diff, the table and its
    diff, and the render's error.
  - the same, with the table and `/etc/nftables.conf` as `.env` renders
    them but `nftables.service` disabled, or its drop-in removed:
    `firewall.sh` named each, under a header saying the firewall was not
    what `.env` renders. The header now says that of the firewall as loaded
    or as persisted, and the pass line names the boot as well;
    `sudo ./scripts/firewall.sh` wrote the boot side back each time, and the
    next smoke run passed.
  - `media-smoke.service` as `schedule.sh` writes it, on systemd 257.13 in a
    Debian 13 container, ran the smoke test against the same stand-ins with
    a card whose `nvidia-smi` never returns. The test's own probes took 29
    seconds to reach the card's, and systemd ended the unit at fifteen
    minutes, before the probe's own fifteen-minute bound: no line on the
    card, none of the host checks, and a result of `timeout`. Given thirty
    minutes, the probe's bound ended it, the card's failure was printed,
    the host checks ran, and the unit failed with the test's exit code. That
    failure gave no reason when the probe printed nothing; it now says the
    card did not answer within fifteen minutes.
- The smoke test's egress block, as it stands, with its own probe helpers
  pointed at networks made for the run and a stand-in for the trace address
  on the test host. docs/04-security.md counted `media_db` among the
  networks the smoke test probes, and the block probed `media_vpn`,
  `media_ingress` and `media_apps` only. With `media_db` made without
  `--internal`, the previous block said nothing of it; it now fails "media_db
  reached the internet", and with the network internal, as `host-prep.sh`
  makes it, passes it. A network Docker does not have used to read as no
  egress, for it and the three probes beside it alike; each now prints its
  command's status from inside the container, so with a stand-in `docker`
  that could not start the probe, the old block passed "media_db has no
  egress" and the new one fails "no probe ran on media_db, so whether it has
  egress is unverified", while a blocked probe still passes and an open one
  fails.
- `firewall.sh` in a scratch network namespace, with `/etc` an overlay and a
  stand-in `systemctl`: after a kept apply, `systemctl disable nftables`, the
  drop-in removed or altered, and an apply cut short by a hangup between
  installing `/etc/nftables.conf` and writing the drop-in each read as
  nothing to do, to `--check` and to a rerun. Each now fails `--check`,
  naming which, and a rerun writes the drop-in and enables the unit without
  asking for `keep`; with everything in place, both still do nothing. A
  masked unit had ended the apply without a word, and is now named: on
  systemd 257.13, `systemctl enable --quiet nftables` printed `Failed to
  enable unit: Unit /etc/systemd/system/nftables.service is masked` and
  exited 1, and `systemctl is-enabled` answered `not-found` for a unit no
  package installed, which `--check` reports as not installed. Its
  prompt asks for the Pi's route only while `media-jellyfin` runs: on a
  first install the `stack` step comes later, and Traefik v3.7.13, given
  the gateway's Jellyfin service with nothing listening behind it,
  answered 502 and, from its first health check, 503.
- `host-prep.sh` with `/etc` an overlay and stand-ins for Docker and
  systemd: with `torrents/` and `media/tv`, or the leaves `torrents/tv` and
  `transcode`, replaced by the containers' account with links to root-owned
  directories, the previous script made each target 2000:2000 2775 and passed.
  It now stops at the first link, naming it, and leaves every target as it
  was; with the directories put back it passes. Against a loop exchanging
  `torrents/` with such a link, the previous script re-owned the target in
  18 of 40 runs, this one in none. With `/srv/backup`'s mount failed, so
  that `BACKUP_DEST` would land beside `CONFIG_ROOT`, the previous script said
  nothing until `backup.sh` had made `BACKUP_DEST`, and then named a Proxmox
  backup this host does not take; the note now comes at the install run,
  without it, and not at all with the archives on a filesystem of their own.
  Its hardlink probe, cut from the script, linked to the fixed
  `media/.hardlink-probe`, which any container that mounts the library can
  make: a file there had it report no hardlink support, and a directory
  took the link in and stopped the script at the `rm`, the link left inside.
  With a name of its own from `mktemp -u` and `ln -T`, both passed and left
  nothing of the probe's, and across two filesystems it still failed.
- `daemon.json` and live-restore, against Docker 29.8.1 in a privileged
  container with containerd run apart from it: a container started with
  `dns` 192.0.2.1 still had `ExtServers: [192.0.2.1]` after `daemon.json`
  moved to 192.0.2.2 and Docker restarted, while a new one had 192.0.2.2.
  The previous stack step's `up -d` left it so; the stack step now recreated
  it onto 192.0.2.2, and a second run recreated nothing.
- The scheduled units, on Debian 13's systemd 257.13 as PID 1 in a
  container, with stand-ins for `docker.service`, `backup.sh` and
  `alert.sh`: with Docker failing to start, the previous units' backup job
  ended "failed with result 'dependency'", wrote nothing, and alerted with
  result `success`; with `Wants=` the backup ran and nothing alerted. A
  stopped Docker that took two seconds to start was started first, and the
  backup ran after it.
- The scheduled units and their alert as this tree's `schedule.sh` installs
  them, against the previous ones, on Debian 13's systemd 257.13 as PID 1 in
  a container on a cgroup2 tree of its own, from `jrei/systemd-debian:13`,
  as Debian's own image carries no systemd and Debian's archive was out of
  reach; `dpkg --verify` passed that image's systemd. Around them,
  docker-ce 29.9.0's own `docker.service` and `docker.socket` with a
  stand-in in place of `dockerd`, docker-ce-cli 29.9.0, the real `alert.sh`,
  `backup.sh` and `restore.sh`, Debian's curl 8.14.1, and a local listener
  as `ALERT_URL`:
  - with the stand-in failing at once, heal, the drill and the smoke test,
    started together, each ended "Dependency failed", and the previous
    units alerted each with its previous result: heal `success`, the drill
    `exit-code`, from its own failure the run before, and the smoke test,
    never run, `success`; heal queued by its timer two minutes later,
    `success` again. Each now reads "did not start: its start job ended
    'dependency'; docker.service is activating (auto-restart) (Result:
    exit-code)";
  - with the stand-in never reporting itself started, the previous units'
    four jobs, heal's queued by its timer, waited behind it for the two and
    a half hours watched, and nothing alerted. Now heal's job ended
    `timeout` at 20 minutes, "did not start: its start job ended 'timeout'
    after 20min; docker.service is activating (start)", and again every
    twenty minutes, its timer queuing the next at once; the smoke test's at
    45 minutes, the drill's at 1 h 15 min and the backup's at 2 h 15 min,
    the same. Meanwhile `docker inspect`, as `backup.sh` first runs it,
    waited on the socket until `timeout` ended it at 20 s;
  - before and after alike: the drill failing on its own, with no archive,
    alerted `exit-code`, the run after a cancellation too, and a unit that
    outlasted its own `TimeoutStartSec=` alerted `timeout`; heal, and a
    backup with no Postgres profile on, passed and alerted nothing; and a
    stand-in that took 30 s to start was waited for, and heal ran after
    it. Under `Wants=`, the backup with the stand-in failing ran at once,
    and its first `docker inspect` waited on the socket while systemd
    restarted Docker, until Docker's start limit failed the socket 6.6 s
    in: with `stats` on, the run then failed naming `media-jellystat-db`
    and alerted `exit-code`; with no Postgres profile on, it wrote an
    archive and alerted nothing;
  - crafted: a unit whose 10 s job ran out while it ran, and which then
    exited 3, had alerted `success` and then `exit-code`; it now reads "is
    still starting: its start job ended 'timeout' after 10s", then
    `exit-code`. A unit requiring one that failed at once had alerted
    `success`, and now names it, "gap-broken.service is failed (Result:
    exit-code)". Each guard taken out in turn failed its case: without
    `_PID=1`, a `JOB_RESULT=dependency` that `nobody` journalled for the
    drill made its own failure read as a start that never ran; without the
    comparison with the unit's last change of state, the crafted unit's
    exit read as never started; and without `--sync`, with journald held
    for 5 s, a cancelled heal alerted the previous run's `success` before
    journald had written the record, where the script waited for it and
    named Docker.
- `schedule.sh`, as it wrote the units with a redirection and as it now
  installs them, as root in Debian 13's image with `systemctl` stubbed,
  coreutils 9.7: under umask 0000 the redirection left all nine units
  0666, writable by any account for root to run what they name, and under
  0077, 0600; run again under 0022 over units left 0666, it kept 0666, as a
  redirection keeps a file's mode. `install -T -m 0644` gave 0644 in all
  four runs, each unit's text byte for byte the redirection's. Without
  `-T`, a directory in a unit's place took a file named `stdin` and the run
  went on; with it the run stops there, as the redirection's did, before
  `systemctl`. A link in a unit's place, which the redirection wrote
  through to its target, is replaced, its target untouched.
- `setup.sh --only env` as the operator, on an `.env` with every secret
  empty, while a second account polled `/proc/*/cmdline`: it read all
  eleven generated secrets from the command lines of the python3 runs that
  wrote them. With each value passed in the environment, it saw the same
  runs and none of the secrets. With an old Sonarr `config.xml`, a
  `qBittorrent.conf` and a Jellystat cluster in place and `sudo` failing,
  wrong passwords or no terminal for its prompt (sudo 1.9.15), the env step
  had read each as absent and generated every secret over them; it now stops
  at the first, saying it could not tell, with `.env` unchanged, and with
  `sudo` working it adopts and refuses as before. A migrated
  `qBittorrent.conf` without an API key had failed the env step for good:
  the `seed.sh --converge` it named wrote an empty key, and the step refused
  again. The step now adopts the key such a configuration holds, or makes
  one, which the seed step then converges into it; it still refuses an empty
  password beside an existing configuration. Run on to the stack step in
  the same process, with `docker compose pull` and `up` standing in as
  `docker compose config -q`, a first install had failed there on "required
  variable BOOKSHELF_API_KEY is missing a value", as had a reload adopting
  only Sonarr's key, though `.env` held every value: `load_env` had exported
  them empty, and Compose takes the environment over `.env`. Each value the
  step writes is now exported too, and both runs pass the stack step.
- Profiles switched off, with Compose 5.3.1 against Docker 29.8.1 and
  stand-ins for gluetun, Jellyfin, Janitorr and an autobrr in gluetun's
  namespace: with `janitorr` and `autobrr` taken out of `COMPOSE_PROFILES`,
  the previous stack step left both running; the stack step now removed
  both, a second run removed nothing, and switched back on both started.
  Run without `--reload`, as `make setup` runs it, it removed both alike.
  With `docker compose config` failing, it failed and removed nothing.
  With the LDAP outpost's service deleted from the stack files and its
  container running, a stack step that named it to `docker compose rm`
  got `no such service: authentik-ldap` and failed every reload; the step
  now leaves it to `--remove-orphans`, which removed it, alone or in the
  reload that also switched `janitorr` and `autobrr` off.
- `setup.sh` ran each step as an `if` condition, which switches `set -e`
  off for the whole step: with `.env` the operator could read and not
  write, the env step printed eleven tracebacks, eleven "generated" lines
  and "Done."; with `docker compose pull` failing, the stack step ran `up`
  and passed. Each step now runs bare, under `set -e`, and both stop at the
  first failure, naming the step to resume from; the other runs above
  were repeated that way.
- `scripts/lib.sh`:
  - `load_env` exported a line with no `=`, such as a bare
    `JELLYFIN_API_KEY`, as its own name, `JELLYFIN_API_KEY=JELLYFIN_API_KEY`,
    and `jellyfin-plugins.sh --check` sent that to Jellyfin as the key and
    failed on its 401, while `validate.sh` said the scripts skip the line.
    It now skips it, as `validate.sh` says, and the plugins check skipped
    the API for an empty key; `EMPTY=`, `EQ=a=b` and `PLAIN=v` read as
    before, and `validate.sh` still fails the line.
  - `jellyfin_plugin`, in a Debian 13 container with coreutils 9.7, the
    pinned Intro Skipper archive and a stand-in download: with
    `CONFIG_ROOT` on a tmpfs short of the DLL's 673096 bytes, `mv` failed
    on ENOSPC and the routine still said SET, leaving 208896 bytes that
    every later run and `--check` called installed; it now fails, leaves
    no directory, and installs whole once there is room. With Jellyfin's
    account linking the plugin's directory to `/etc`, a converge moved
    the plugin there and left `/etc` 750 and `/etc/passwd` 640, refused to
    an ordinary login; with the plugins directory linked to `/usr/local`,
    that went to 2000:2000 750; with `data` linked to `/etc`, and with both
    links flipped through 60 converges, host directories changed too. Now
    the link to `/etc` is replaced by the plugin, every other case fails
    with nothing changed outside `CONFIG_ROOT`, and an install below a
    0700 directory, a fresh install, a repeat and an upgrade beside
    another plugin behave as before. Both plugins then installed and
    loaded in Jellyfin 10.11.11.
  - `jellyfin_plugin` against Jellyfin 10.11.11: with one byte of a string
    in the installed `SSO-Auth.dll` changed by Jellyfin's account, its
    version kept, Jellyfin ran it as SSO-Auth 4.0.0.4, Active, and
    `jellyfin-sso.sh --check` passed it, as `jellyfin-plugins.sh --check`
    passed an `Extra.dll` written beside Intro Skipper; a converge left
    both. Each now fails `--check`, and a converge installed the pinned
    build again from its release and restarted Jellyfin, after which
    `--check` passed. In a Debian 13 container, an added `EXTRA.DLL`,
    and a link `evil.dll` to a host file, one to `/dev/zero` and one to a
    host directory, each failed as well, without being followed; an
    archive matching its SHA-256 but not the assemblies' pin installed
    nothing. A `meta.json` Jellyfin rewrote passed, as it is not hashed.
    A first form of the hash listed the files with `find` and had
    `sha256sum` open each by name. With the DLL swapped for a link to
    `/dev/zero` and back as fast as Jellyfin's account could, it hung 26
    runs in 60; with an extra assembly's directory moved aside and back,
    `--check` passed it 65 times in 200, `sha256sum` skipping the file it
    no longer found; a sparse 1 TiB `.dll` outlasted a 20 s limit. Opening
    each entry from its directory's descriptor, the form kept, nothing hung
    or passed in 300 and 200 runs, the sparse file failed in 25 ms, and 13
    trees, both pins' among them, hashed as before.
- `scripts/seed.sh`:
  - as root in a Debian 13 container, with a file and a directory of root's
    standing for the host's, and links made as Jellyfin's and qBittorrent's
    account, uid 2000: with `qBittorrent.conf.seeding`, or
    `network.xml.seeding`, a link to the host's file, the plain seed step
    wrote qBittorrent's settings, or Jellyfin's network XML, into that file
    and gave it to 2000:2000, 0600 or 0640; with qBittorrent's directory a
    link to the host's, it wrote `qBittorrent.conf` there and gave the
    directory to 2000:2000; with `qBittorrent.conf` a link to `/etc/shadow`,
    `--converge` wrote shadow's lines into a `qBittorrent.conf` of uid
    2000's, and `--check` read it. Now a link at the temporary name is
    removed, any other fails naming the file, and the host's file and
    directory were unchanged; a fresh seed, `--check` and a converged
    account leave the same files, owners and modes as before.
  - `QBITTORRENT_USER=ops,team`, seeded, left qBittorrent 5.2.3 with no
    WebUI ("Credentials are not set"), and `ops;team` let only `ops` log
    in, while `validate.sh` passed both; once a converge had written
    `ops,team` back over qBittorrent's `ops, team`, `--check` said the
    account matched `.env` with the WebUI still shut. `@@ops` logged in as
    `@ops`. `ops=team`, and `ops` and `team` joined by the control
    character 0x01, logged in, and then qBittorrent's next stop saved them
    as `"ops=team"` and `ops\x1team`, which `--check` failed as drift
    every time, a converge holding only until the next save. Each, and a
    leading space, is now refused before anything is read or written;
    `admin`, `ops-team.1` and `opsteam` seed as before, and `opsteam`
    logged in.
  - with the stack seeded while every port setting was empty, so at 6881,
    `TORRENT_PORT` and `FIREWALL_VPN_INPUT_PORTS` set to 51413 passed
    `validate.sh`, and `--check`, `--converge` and the plain step each said
    ok; qBittorrent 5.2.3 went on listening on 6881, as on 40000 after
    the hook's port with forwarding then turned off. Each now fails
    `--check` as the port differing, and a converge wrote 51413 into
    `[BitTorrent]`, under which qBittorrent listened and its login still
    answered 204; a file without the key, or the section, took it there.
    With `VPN_PORT_FORWARDING=on` the hook's port is left alone, as is any
    port while `TORRENT_PORT` is empty.
- Mutation tests: deleting the VPN bridge's drop made the smoke test fail, and
  `firewall.sh --check` - which then still passed - was rewritten to compare
  the live table. Twenty-five mutations of the stacks, the firewall template,
  the renderer's variables and `.env` each made `validate.sh` fail; one did so
  with a message naming the network instead of the service, since corrected.
- An audit of `validate.sh`'s own checks, each crafted case run on a copy of
  the repository with the test `.env`. Unless a case says otherwise, each
  passed before its change and fails after it, and the test `.env` as it
  stands still passes:
  - `BACKUP_DEST` at or under `CONFIG_ROOT` (`/srv/media/config`, with or
    without a trailing `/`, and `/srv/media/config/backup`) or `DATA_ROOT`
    (`/srv/media/data/backup`), and `DATA_ROOT` equal to `CONFIG_ROOT`;
    `/srv/media/config-backup` and `/srv/media/backup` pass. With
    `BACKUP_DEST` under `CONFIG_ROOT`, four runs of `backup.sh` wrote
    archives of 1.5, 2.9, 5.8 and 11.6 MB, each holding every earlier one.
  - `VPN_SERVICE_PROVIDER=ProtonVPN` or `PROTONVPN` with
    `WIREGUARD_ENDPOINT_PORT` set, and `Custom` with no endpoint, which the
    pinned gluetun refused at start ("endpoint port is set", "endpoint IP is
    not set") as it does the lower-case names.
  - a mis-indented line in either `#% else` block of Janitorr's template,
    with `janitorr` on and `requests` and `stats` off, which only the render
    with this `.env` holds; the same line in an `#% if` block failed before
    too. With `yq` off the `PATH`, a mis-indented key in the template passed
    with nothing said, and is now noted as not parsed (section 7).
  - `run-once:` under `application:` in Janitorr's template given a third
    leading space, or indented by a tab; `timer:` in Decluttarr's given a
    third; and the `url:` in Janitorr's `jellyseerr` `#% else` given a
    fifth, with `janitorr` on and `requests` and `stats` off (section 7,
    item 11). With `yq` off the `PATH`, each passed with the note alone;
    each now fails under PyYAML, read by `python3 -I`, naming the render,
    the problem, its line and column, and quoting no line, the render
    holding every key: "mapping values are not allowed here", "found
    character '\t' that cannot start any token". Janitorr's `jellyseerr`
    given twice, its first `#% else` deleted, passed with `yq` too, which
    keeps the last; it now fails, "found duplicate key jellyseerr". With
    PyYAML hidden behind a virtual environment's `python3` and `yq` left,
    the check takes the old path, failing the first four with the old line
    and passing the fifth, and notes that no key given twice was looked
    for; with neither, it notes that nothing was parsed, naming
    `python3-yaml`, and fails nothing. The test `.env` passes, as it does
    with `janitorr` on, or every profile; where `yq` is installed the
    output is the old one, and without it lacks only the note.
  - the check's loader beside each app's own, on twenty files: seven
    renders - the two plain ones, four of the crafted ones above, and
    Decluttarr's with `timer:` given twice - and thirteen written to tell
    the parsers apart. Decluttarr v2.2.0's `_load_from_yaml_file`
    (`src/settings/_user_config.py`), PyYAML's full `Loader` given `!ENV`,
    ran on `python:3.10.13-slim` with the tag's `docker/requirements.txt`,
    which brings PyYAML 6.0.3; refusing, it logs the error and runs on an
    empty configuration, which then finds no instance and exits (read, not
    run). Janitorr v1.8.0 builds on Spring Boot 3.5.5, so SnakeYAML 2.4
    and Spring Framework 6.2.10: SnakeYAML, compiled from the 2.4 release
    commit in its GitHub repository, was set up as `OriginTrackedYamlLoader`
    sets it up at v3.5.5, its origin tracking left out, and read as
    `YamlProcessor` reads a file at v6.2.10, every document. Nothing either
    refused passed the loader but a mapping nested past SnakeYAML's 50
    levels; the templates go four deep. The loader also refuses what
    Decluttarr takes, a key given twice, of which it keeps the last, and
    `!ENV`, which nothing here writes; what Janitorr takes, a second
    document, a tab inside or after a value and a list as a key, each of
    which Decluttarr refuses too; and keys `1` and `true` in one mapping,
    which Python counts as one. It gave the same verdict and message on
    every file under PyYAML 6.0.1 here and 6.0.2 and 6.0.3 from PyPI on
    Python 3.13.5; Debian 13's `python3-yaml` was not run, its archive
    being refused.
  - `VARS` in `scripts/render.sh` re-quoted with double quotes, which `sh`
    reads the same, alone and with `JANITORR_JELLYFIN_PASSWORD` dropped from
    config-render's environment; `scripts/jellyfin-plugins.sh` renamed; and
    Jellyfin's service renamed in the stack and both GPU files. Each stopped
    its check's Python with a traceback, and the check then passed on the
    empty output; each now fails, saying the check stopped.
  - an override file in `COMPOSE_FILE` making Jellyfin privileged,
    publishing 8097 on every address and mounting the Docker socket,
    setting gluetun's upstream resolver to plain DNS, or giving gluetun's
    `FIREWALL_OUTBOUND_SUBNETS` the Pi's `/32` or a `DNS_SERVERS` address's;
    and `privileged` added to `compose.gpu-nvidia.yaml`'s anchor with that
    file in `COMPOSE_FILE`. The invariants read only `compose.yaml` with the
    Intel file, and the resolver entries only in `.env`; they now read the
    model `COMPOSE_FILE` starts as well. When the two models give the same
    failures they are listed once; otherwise each model's are listed under
    its name, a failure both share under both. The same change in the Intel
    file failed before too. A `COMPOSE_FILE` naming a missing file leaves
    the Intel model and the NVIDIA file checked, and only its own model
    reported as not checked.
  - an image tag that names less than a whole release: gluetun's `v3`,
    `v3.41`, `nightly` and `edge`, Postgres's `18-alpine`, and `alpine:3.24`,
    which config-render and `smoke.sh`'s probe were pinned to. Docker Hub
    gave `3.24` the digest of `3.24.2`, pushed after `3.24.0` and `3.24.1`
    had held it, and `check-tags.sh` called `3.24` and gluetun's `v3` current
    while it reported `3.24.1` behind `3.24.2`. Both now pin `3.24.2`, the
    same image; `latest` failed before too.
  - Sonarr's three `SONARR__AUTH__` variables, or Bookshelf's
    `READARR__AUTH__` ones, deleted from `stacks/vpn.yaml`, and Prowlarr's
    `PROWLARR__AUTH__APIKEY` alone: the check judged only the variables
    present, and required the method and requirement only beside a key.
    Radarr's `RADARR__AUTH__REQUIRED` alone failed before too.
  - Jellyfin given a fixed address on a network missing from
    `MEDIA_NETWORKS`, alone and with gluetun's control server on `:8000` and
    Jellyfin's media mount writable. The invariants' Python stopped on the
    address, which already failed rather than passed, but in place of the
    network it was reporting and every check after it; all three are now
    listed, as they were with the network attached without an address.
  - Seerr fixed at `172.30.1.9`, and Jellyfin moved there, an address the
    firewall names only as the start of `172.30.1.96`: the template was
    searched for it as a substring. With nft's listing at hand, Jellyfin's
    move already failed for leaving `172.30.1.96` behind; without nft it
    passed. `172.30.1.97` failed before too.
  - qBittorrent taken out of gluetun's namespace onto `media_direct`, with
    its alias on gluetun's `media_apps` endpoint kept or removed, and an alias
    there for Jellyfin, which is not a member: the namespace checks ran only
    for services already in it, so nothing said which must be.
  - gluetun joined to `media_direct` or `media_ingress` beside `media_vpn`:
    nothing read gluetun's own networks but for its aliases. Joined to
    `media_db`, an internal network, it passes.
  - `VM_MEDIA_HOST` set to `0.0.0.0`, `127.0.0.1`, `255.255.255.255` or
    `169.254.1.1`, and `DNS_SERVERS` to `127.0.0.53`. Python counts each as
    private, both at 3.11 and in 3.13.5's `ipaddress`, and with `0.0.0.0`
    every port was published on every address while the ports invariant,
    which compares each binding with `VM_MEDIA_HOST`, held. `8.8.8.8`
    failed before too. `192.0.2.1`, a documentation address, still passes:
    Python counts it as private and as none of unspecified, loopback,
    link-local or reserved. For `PI_LAN_IP` and `DNS_SERVERS` the rule is
    in `firewall_values`, so `firewall.sh` refuses `PI_LAN_IP=0.0.0.0` and
    `DNS_SERVERS=127.0.0.53` before it renders; with the rule in
    `validate.sh` alone, it rendered both.
  - `QBITTORRENT_USER` at `ops,team`, `ops;team`, `ops=team` and `@ops`,
    each of which the seed step refuses in every mode (the `seed.sh`
    bullet above). With a control character in it, it failed before only
    because Decluttarr's rendered YAML then did not parse. A quote or a
    backslash failed before too, and now names the seed step's rule as
    well. `admin`, `ops-team.1` and `opsteam` still pass, and
    `seed.sh --check` refuses what it refused before, from the same
    pattern, `QBT_USER_REFUSED` in `scripts/lib.sh`.
- Where Janitorr v1.8.0 reads its configuration (section 7, item 4), read, not
  run: the image configuration of `eclipse-temurin:24-jre-noble`, read from
  Docker Hub through mirror.gcr.io, holds no `WorkingDir`; the Jib block in
  `build.gradle.kts` at v1.8.0 sets none, and Jib keeps the base's (Jib 3.4.5,
  `BuildImageStep.java` L109 and L146-147); its `jvmFlags` add
  `optional:file:/config/application.yaml` and `/workspace/application.yaml`
  and `.yml` to Spring's search, and nothing else of the image lives under
  `/workspace`. The render at `/workspace/config/application.yml` was in no
  place Spring looks, and the bundled `application.yml` serves the management
  port, 8081, that the healthcheck asks. GHCR's blobs being refused, the
  image's own configuration was not read.
- The script audit, the gateway's PLAN.md item M5, on 52d4ecf. Its findings
  were fixed on this branch, and the runs that showed each are in the
  bullets above; this is the audit's own record. The eighteen scripts were
  read in five groups - core (`lib.sh`, `render.sh`, `validate.sh`,
  `check-tags.sh`), host (`setup.sh`, `host-prep.sh`, `firewall.sh`,
  `schedule.sh`), data (`backup.sh`, `restore.sh`, `heal.sh`, `alert.sh`),
  apps (`seed.sh`, `qbittorrent-seeding.sh`, `jellyfin-plugins.sh`,
  `jellyfin-sso.sh`, `jellyfin-transcode.sh`) and smoke (`smoke.sh`) - by
  two auditors each, one per lens: correctness and failure handling, and
  security and boundaries. Eight of the ten finished; core's and data's
  security auditors did not. Their 62 reports were merged into 60
  candidates, M5-01 to M5-60, two reports each becoming M5-09 and M5-23,
  and each candidate went to a verifier that had not reported it, told to
  refute what it could neither reproduce nor show from the pinned source.
  Fifty-nine were confirmed; M5-32's verifier did not finish. A second pass
  stood in for the two missing lenses with an operational-safety review of
  core and of data: core's reported M5-core-s01 to -s05, each confirmed by
  a verifier. Data's did not finish there and was run again on its own; it
  reported M5-data-s01 to -s05 with reproductions, which nothing verified
  until the fix stage, whose units, not having found them, reproduced each
  before fixing it. M5-32's verifier did not finish in the second pass
  either, and one run on its own confirmed it. No candidate was refuted:
  70 were confirmed. The fix stage reproduced each again on 0b97487 before
  fixing it, except M5-23, which cba3591 had already fixed, and M5-59,
  half of which 0b97487 had. Each is listed with the commits that fixed or
  recorded it; every one of them names it, but cba3591 and 0b97487, which
  came before the audit's fixes.
  - M5-01, `backup.sh`: its header said Proxmox backs up the VM's disks,
    which section 5 rules out. 195d270.
  - M5-02, `backup.sh`: Dispatcharr's recordings were archived every night.
    dc4f73d.
  - M5-03, `backup.sh`: a Postgres not running was passed over without a
    word, and the drill passed the archive without its dump. 3547698,
    7126ee5.
  - M5-04, `backup.sh`: tar's exit 1 for a file that changed failed a
    backup meant to run live. 13f62b0.
  - M5-05, `backup.sh`: with `BACKUP_AGE_RECIPIENT` set and `age` missing,
    `.env` was left out and the run passed. de9343a.
  - M5-06, `backup.sh`: a failed or killed run left a `.partial` archive
    that nothing removed. 07a11b7.
  - M5-07, `check-tags.sh`: nothing compared across tag shapes, so Jellyfin
    10.11.11 read as current with 12.1 out. 06ceaf0; 2389457 records what
    a Jellyfin 12 pin needs (section 7).
  - M5-08, `check-tags.sh`: SSO plugin builds were filtered by an ABI
    prefix alone, offering builds Jellyfin refuses. f057e5e.
  - M5-09, `firewall.sh`: the firewall read as persisted with
    `nftables.service` disabled or its drop-in missing. ef118ad, e08e4bc.
  - M5-10, `firewall.sh`: on a first install the keep prompt asked for a
    check that cannot pass before the stack step. 5dbe1e3.
  - M5-11, `heal.sh`: members stopped on purpose, a switched-off profile's
    among them, were recreated. 9d162a5.
  - M5-12, `host-prep.sh`: root's `install`, `chown` and `chmod` followed
    links the containers' account can plant under `DATA_ROOT`. c99dd94.
  - M5-13, `host-prep.sh`: the `BACKUP_DEST` note could not fire at
    install, and named a Proxmox backup this host does not take. d4fbda2.
  - M5-14, `host-prep.sh`: after a `DNS_SERVERS` change, `make reload` left
    the direct containers on the old resolver. 9952afe.
  - M5-15, `jellyfin-plugins.sh`: any failure of `docker exec` read as
    FFmpeg lacking Chromaprint. 24f6ed5.
  - M5-16, `jellyfin-sso.sh`: the API was called straight after the
    script's own restart of Jellyfin, into its 503. 437abe4.
  - M5-17, `jellyfin-sso.sh`: the plugin's switches that turn off the
    discovery checks were neither checked nor put back. d741f0a.
  - M5-18, `jellyfin-sso.sh`: `--check`, which docs/04-security.md names
    as the proof against local accounts, read no account and no provider
    but `authentik`. e39d623, dd9ad4d.
  - M5-19, `jellyfin-sso.sh`: a `DOMAIN` change left a second Sign in
    button, pointing at the old domain. 2c95f57.
  - M5-20, `jellyfin-sso.sh`: the firewall hint went with a refusal, where
    this firewall's drop gives a timeout. 8dee107.
  - M5-21, `jellyfin-sso.sh`: `SSO_WAIT` was read as bash arithmetic as
    root, so a value could run a command. 83b3b5b.
  - M5-22, `lib.sh`: `load_env` exported a bare `KEY` line as `KEY=KEY`.
    ef34c4a.
  - M5-23, `lib.sh`: `profile_on` stopped `smoke.sh` when `.env` had no
    `COMPOSE_PROFILES`. cba3591, of PLAN.md item M6, made before the
    audit's fixes began.
  - M5-24, `lib.sh`: a plugin's pin was checked at download only. d0acd7f.
  - M5-25, `lib.sh`: `jellyfin_plugin` hid a failed install, and a
    truncated plugin then passed. e9d1d99.
  - M5-26, `lib.sh`: `jellyfin_plugin`'s `install -d` and `chmod -R`
    followed links in Jellyfin's plugins directory. e9d1d99.
  - M5-27, `restore.sh`: the drill and the restore unpacked into `/tmp`, a
    tmpfs on Debian 13. 6ae9a11.
  - M5-28, `restore.sh`: any failure of `docker run` read as a dump that
    does not parse. 62fbc01.
  - M5-29, `restore.sh`: a trailing slash on `CONFIG_ROOT` failed the
    restore after the stack was down. 08ed822.
  - M5-30, `restore.sh`: Dispatcharr's dump was loaded while Dispatcharr
    was still migrating the same database. f6ed51b.
  - M5-31, `schedule.sh`: `Requires=docker.service` cancelled the nightly
    backup while Docker would not start. f9aeed7, 7126ee5.
  - M5-32, `seed.sh`: its writes followed links the container can plant
    under its `/config`, so root wrote and re-owned host files. 4eaf9eb.
  - M5-33, `seed.sh`: `QBITTORRENT_USER` went into the INI unescaped, and
    the check passed with qBittorrent's WebUI shut. a540ad3.
  - M5-34, `seed.sh`: a changed `TORRENT_PORT` never reached qBittorrent,
    and `--check` and `--converge` both said it matched. 5286a00.
  - M5-35, `setup.sh`: every generated secret was on python3's command
    line. 7dee653.
  - M5-36, `setup.sh`: a failed `sudo` read as no state, and secrets were
    generated over those an app held. 91665b6.
  - M5-37, `setup.sh`: a migrated qBittorrent without an API key could
    never pass the env step. 8e16c61.
  - M5-38, `setup.sh`: the stack step did not see the secrets the env step
    had just written. c322b8b.
  - M5-39, `setup.sh`: a profile switched off left its service running
    through `make reload`. 3649566.
  - M5-40, `setup.sh`: each step ran as an `if` condition, with `set -e`
    off inside it. ffd0e64.
  - M5-41, `smoke.sh`: a container in a crash loop read as running and
    healthy. 21fcafc; c678ee7 runs the check against a real loop.
  - M5-42, `smoke.sh`: a member moved out of gluetun's namespace was passed
    over. a99cf31, 803b92f.
  - M5-43, `smoke.sh`: the tunnel's failure blamed DNS for a request that
    looks nothing up. 4198bf2.
  - M5-44, `smoke.sh`: Dispatcharr's probe tried 5432 alone and passed its
    other servers. f8ed364.
  - M5-45, `smoke.sh`: seven API keys were on curl's command line. 33ea6a3.
  - M5-46, `smoke.sh`: qBittorrent's refusal was seen from an address
    neither of its bypasses names. 1179067.
  - M5-47, `smoke.sh`: the seeding failure sent the operator to
    `make seeding`, which cannot repair every cause. d9784a9, dd9ad4d.
  - M5-48, `smoke.sh`: under `media-smoke.service` the card probe's own
    bound could not fire. d48960e.
  - M5-49, `smoke.sh`: the card's pass line claimed every codec and dropped
    the notes on those never tried. 26f421b, 3e9e2a3.
  - M5-50, `smoke.sh`: the firewall's failure named the wrong cause and hid
    `firewall.sh`'s own. 79e34c3, e08e4bc.
  - M5-51, `validate.sh`: `BACKUP_DEST` inside `CONFIG_ROOT` passed.
    d32b791.
  - M5-52, `validate.sh`: the provider checks were case-sensitive, where
    gluetun lowercases the name. 34aeed8.
  - M5-53, `validate.sh`: without `yq` the rendered YAML went unparsed,
    with nothing said. 3c795f9.
  - M5-54, `validate.sh`: the YAML was parsed in the all-profiles render
    only. 3c795f9.
  - M5-55, `validate.sh`: the template-variable check passed when its
    parser crashed. 1beb6ec.
  - M5-56, `validate.sh`: the invariants never read the model
    `COMPOSE_FILE` starts. 9bd6846.
  - M5-57, `validate.sh`: the exact-tag check passed floating tags,
    `alpine:3.24` among them. 2362098, 2389457.
  - M5-58, `validate.sh`: an \*arr without its three `AUTH` variables
    passed. f79639b.
  - M5-59, `validate.sh`: the invariants check crashed on what it should
    report, then printed OK. By 0b97487 the crash failed the check;
    ba3667c reports the failure it hid.
  - M5-60, `validate.sh`: fixed addresses were matched by substring.
    22c9aaf.
  - M5-core-s01, `validate.sh`: nothing required the services that talk to
    indexers and trackers to stay in gluetun's namespace. 43fc328,
    803b92f.
  - M5-core-s02, `validate.sh`: gluetun's own networks were never checked.
    264bb64.
  - M5-core-s03, `render.sh`: the firewall was rendered and applied from
    values nothing on that path checked. 48eb485, 25a6ce0.
  - M5-core-s04, `alert.sh`: `ALERT_URL` was on curl's command line.
    bf318f8.
  - M5-core-s05, `validate.sh`: `VM_MEDIA_HOST=0.0.0.0` passed. e130864,
    25a6ce0.
  - M5-data-s01, `backup.sh`: the snapshot and the drill opened each
    database through an unquoted `file:` URI. 8e6c6b0.
  - M5-data-s02, `alert.sh`: a 3xx from `ALERT_URL` counted as delivered.
    975cb22.
  - M5-data-s03, `backup.sh`: a named pipe in the configuration tree hung
    the backup. 60a5054.
  - M5-data-s04, `backup.sh`: a newline in a database's name split the
    exclude list. 2fab294.
  - M5-data-s05, `restore.sh`: `cp -a` laid the snapshots' directory modes
    over the restored tree. a468831.
- Homarr, against the stand-in for its v2.1.2 image (section 7, item 17),
  with stand-ins for Sonarr, Radarr, Lidarr, Prowlarr and qBittorrent
  answering on their aliases with the `.env` keys, an OpenID provider under
  TLS at the Pi's address (item 18), and Traefik v3.7.13 routing
  `home.${DOMAIN}` to port 7575:
  - The stand-in was healthy in 9 seconds under the four capabilities, every
    process as `PUID`. With any one dropped it stopped where that one is
    needed: the chown of `/appdata`, a `mkdir` in it, `setgroups`, `setuid`.
  - `make up`, with the profile on, an empty `CONFIG_ROOT/homarr` and an
    empty `HOMARR_API_KEY`, bootstrapped first: the one-off made
    `homarr-converge` and its key in 13 seconds, held `172.30.2.75` on
    `media_ingress` and an address on `media_apps`, and published nothing
    (`docker port` empty, no bindings). While it ran there was no
    `media-homarr`, and `VM_MEDIA_HOST:7575` refused connections. The
    service started after it; `.env` kept mode 600 and gained a key of
    Homarr's form. `/api/auth/providers` then listed `oidc` alone, and a
    credentials sign-in was sent to `error=Configuration` with no session.
    A second `make up` did nothing before Compose.
  - With the key emptied, `make dashboard` reset the account's password
    through Homarr's CLI on the one-off, deleted the old key, which then got
    401, and made a new one, which worked.
  - A database onboarded on Homarr's own page with OpenID on (its `group`
    step), and one onboarded with a local account named `admin`: each
    `--bootstrap` failed, naming `sudo rm -r ${CONFIG_ROOT}/homarr`, and left
    the service as it found it, running, with no one-off and the key
    unchanged. Its first run on the second left the service stopped, a
    trap's argument lost to an unset value, which is fixed. Following the
    remedy, `make dashboard` bootstrapped and converged, and `--check`
    passed.
  - The first converge set every part. A second set nothing, and logical
    dumps of the database before and after it were the same, 587 lines.
    `--check` passed, discovery included.
  - Drift, each made through Homarr's API as its UI makes it, named by
    `--check`, put back by a converge, and `--check` passing after: the
    media board made public; a permission on `everyone`; `jellyfin-users`
    given `modify` on media; an item moved, one deleted, one added; an
    item's option changed; custom CSS on a board; a layout added; an
    integration's URL changed; an integration deleted; `gateway-admins`
    given `full` on qBittorrent; a user's own permission on a board; an
    extra API key, group, board, app and search engine; a home board
    changed; the groups' order swapped; analytics turned on. Homarr itself
    refused an invitation, and an integration key its own test refused.
    Radarr's key rotated in Radarr and in `.env` was named by `--check`
    (`authorization`) and stored again by a converge.
  - With `music` switched off, Lidarr's app, integration, tile and calendar
    entry went and the rest stayed; switched on, they came back.
  - Homarr seeded its three search engines again at a start that found
    none; with Jellyfin's declared, a restart seeded nothing.
  - Sign-in, end to end through Traefik and the provider with Playwright:
    alice, in `jellyfin-users`, landed on the media board with its tiles
    and calendar, had no e-mail and no permission of her own, and got 404
    asking for the admin board by name, whose page said "Board not found",
    404 saving the media board, and 403 listing users. bob, in both groups, landed on the admin board, saw
    both, paused a torrent through `widget.downloads`, and got 404 saving a
    board. carol, in neither, saw no board and had no home. Anonymous, `/`
    and `/boards/media` went to the provider, `board.getAllBoards` was
    empty, and the onboarding claim got 409. alice, taken out of
    `jellyfin-users`, kept the media board until her next sign-in and lost
    it then. Sign-out landed on
    `https://home.${DOMAIN}/outpost.goauthentik.io/sign_out` with no session
    left.
  - The gap in item 25, on a fresh database: carol, in no group, and alice,
    in `jellyfin-users`, each paused every torrent with qBittorrent's ID,
    and the stand-in qBittorrent received `POST /api/v2/torrents/pause
    hashes=all` each time; the integration listings gave both nothing.
    Without a session the pause got 401, while the downloads list answered
    with the torrent; an unknown ID got 404.
  - Through Traefik with the gateway's middlewares, without the outpost and
    CrowdSec: three cold-cache loads of bob's board on
    `chain-authenticated`'s rate limit each had 6 of 65 requests answered
    429, script chunks and the logo; on `chain-household`, none of 88.
  - The firewall, rendered from the template and loaded in a scratch network
    namespace standing for the VM, `ens18` a bridge to the Pi and another LAN
    host, `media-ingress` one to Homarr at `172.30.2.75` and a neighbour at
    `172.30.2.130`, with Docker's masquerade. With no table, all four probes
    opened. With the rendered table, Homarr opened the Pi's 443; the
    neighbour to the Pi's 443, Homarr to the Pi's 80 and Homarr to the other
    host's 443 did not, and the drop's counter rose. With the exception
    moved below ingress's drop, Homarr's did not either. With Homarr's
    packets to the Pi's 443 dropped in its own namespace, standing for
    that, `--check`'s discovery timed out and named this VM's firewall; its
    first run said `error 23`, a timeout's DOMException code, which
    `homarr.sh` now reads by name.
  - The smoke test's Homarr block, as it stands: with the stand-in Pi open
    on `media_ingress` to every address there, it failed the Pi's 443 from
    a neighbour; with 443 dropped in the Pi's namespace for every address
    but `172.30.2.75`, it passed; with Redis's protected mode off it failed
    Redis answering on `media_apps`, and with it on, answered `DENIED`, it
    passed.
  - `backup.sh` with the profile on snapshotted `homarr/db/db.sqlite`
    (`quick_check` ok, five integrations, both boards) and left
    `homarr/redis` out, and the drill passed. `restore.sh`'s file steps,
    taken by hand into a fresh `CONFIG_ROOT` because the script also runs
    `host-prep.sh` and the whole stack: Homarr started healthy with no
    `dump.rdb`, and `--check` passed. With `HOMARR_SECRET_ENCRYPTION_KEY`
    emptied over that database, `setup.sh --only env` as the operator
    refused, naming the old value, or a new key and `make dashboard`; over
    an empty `CONFIG_ROOT` it made a key. With a new key set by hand,
    `--check` named every integration's stored key as unreadable, a
    converge stored them again, and `--check` passed.
  - `validate.sh` passed with `homarr` off and on, and failed each crafted
    input: `homarr` misspelt in `COMPOSE_PROFILES`; an encryption key of 63
    hex characters; `HOMARR_API_KEY` in another form; a client secret with
    a space in it; the secret empty with the profile on, which passed with
    it off; `AUTH_PROVIDERS: oidc,credentials`, `AUTH_PROVIDERS_FILE` and
    `ENABLE_DOCKER: "true"` in an override; `NO_EXTERNAL_CONNECTION`
    removed; Homarr fixed at `172.30.2.200`; the firewall's address
    `172.30.2.76`; `ipv4_address` removed; and in the declaration an
    unknown key, `${PI_LAN_IP}`, a secret it does not allow, an unknown
    widget kind, an integration a widget does not take, an unknown
    integration kind, `public: true`, an undeclared group in `view`,
    overlapping items and no search engine. With PyYAML hidden, its Homarr
    line failed with the profile on and was a note with it off; the
    rendered YAML checks of item 11 failed in both, this host's `yq` being
    the one that parses with PyYAML.
  - `make check-tags`: `ghcr.io/homarr-labs/homarr:v2.1.2 current`. Every
    icon the declaration names was found in the dashboard-icons repository
    on GitHub; jsDelivr itself was out of reach here.
  - The gateway's `validate.sh`, from its own Homarr change (958d9cc), with
    `MEDIA_REPO` this tree and the two `.env` files sharing Homarr's client
    secret, in both failover modes: the 15 routed ports were the 15
    published, the media monitors' profiles and paths agreed, and Homarr's
    client ID, secret, groups and issuer were what its `access.yaml`
    declares. Its one failure was Jellyfin's client secret, which the two
    test `.env` files do not share.
- Homarr against Authentik 2026.8.3 (`authentik/server:2026.8.3`, the same
  index digest as GHCR's), from the gateway's `identity.yaml` with its
  blueprints applied by its own `authentik-blueprints.sh`, and Traefik
  v3.7.13 serving the gateway's rendered `media.yaml`, `middlewares.yaml` and
  `authentik.yaml` under a test CA, the outpost answering forward auth for
  `home.${DOMAIN}` (section 7, item 18, says what stood in). Homarr ran from
  `stacks/dashboard.yaml` on the stand-in image, with a test override for
  names and the CA. alice was in `jellyfin-users`, bob in `gateway-admins`,
  carol in neither, each with a TOTP device; Playwright drove Chromium:
  - From an empty `CONFIG_ROOT/homarr`, `homarr.sh` bootstrapped and
    converged, its discovery reaching Authentik through Traefik from
    `172.30.2.75`; a second converge set nothing. `--check` passed before
    the sign-ins and after them, which it counted as two accounts made
    through Authentik.
  - Anonymous, `/`, `/boards/media`, `/boards/admin`, `/manage` and a tRPC
    path each ended on Authentik's sign-in form.
  - alice, through her password and second factor, landed on the media
    board, with Jellyfin's and Seerr's tiles and the calendar showing the
    stand-in Radarr's film; her account had no e-mail and no permission.
    Seerr's tile opened `https://requests.${DOMAIN}` through the gateway's
    route. `/boards/admin` said "Board not found"; the admin board by name,
    saving the media board and the qBittorrent integration each got 404,
    and `integration.all` was empty. With the IDs, `widget.downloads.pause`
    and `widget.indexerManager.testAllIndexers` got 403, and neither
    stand-in heard from her.
  - bob landed on the admin board, saw the stand-in's torrent, and its
    "Pause all clients/items" reached qBittorrent; testing the indexers
    reached Prowlarr. He opened the media board too, and saving the admin
    board got 404.
  - carol passed forward auth, `home` being unbound, and Authentik refused
    her Homarr's client ("Permission denied"); Homarr had no session for her
    and listed her no board.
  - Homarr's Log-out landed on Authentik's "You've logged out of Homarr
    forward auth" page, and the next visit signed straight back in.
  - With `interact` granted per integration, as first declared, alice's two
    calls succeeded and reached the stand-ins, and a request with no session
    read the download list (section 7, item 25).
  - Through the gateway's `chain-identity` as it stood, a cold-cache load of
    Authentik's sign-in page had 30 or 31 of 89 requests answered 429 and
    never drew its form (the gateway's AGENTS.md section 5). Without its
    rate limit, none of 94, and no 429 on `home.${DOMAIN}` in any run.
- Homarr after the review of its first branch, against the stand-in for
  its image (section 7, item 17), the stand-in \*arrs and the OpenID provider
  as above, from a copy of this tree under test names:
  - The bootstrap reads the database, not `.env`. With a key in `.env`, the
    service stopped and `CONFIG_ROOT/homarr` emptied, the previous
    `--bootstrap` exited 0 saying nothing, and Compose started Homarr at its
    onboarding's `start`; now `--bootstrap` made `homarr-converge` and a new
    key on the one-off, and Homarr started at `finish`, refusing an
    anonymous claim (409). From an absent `CONFIG_ROOT/homarr` it did the
    same; on a database at `finish` with its key it did nothing; on one
    `PUID` cannot open it failed, naming the file, and started nothing. An
    archive made with `homarr` absent, restored by the previous
    `restore.sh`, left Homarr at `start` and an anonymous claim got 200; by
    this one, it bootstrapped before Compose and the claim got 409.
  - With another writer holding for four seconds the exclusive lock Homarr
    takes to commit every write, the previous `--bootstrap` failed at once,
    `database is locked`, which stops `make up` before Compose; this one
    waited and passed in 4.0 seconds, and against a lock held for eight
    failed after five. A database finished anonymously as Homarr's own
    page does with OpenID on (claim, group, setup) was left by `--bootstrap`
    in 0.4 seconds; a converge failed, `HOMARR_API_KEY` refused, and with
    the key emptied named `sudo rm -r ${CONFIG_ROOT}/homarr`, after which it
    bootstrapped and converged, and `--check` passed.
  - Every server setting is compared. Made through the API with the
    converge key, a branding `customCss` loading an outside URL, the app
    name `Pwned` and `crawlingAndIndexing.noIndex` off passed the previous
    `--check`, which compared only the fields the file names; this one
    failed naming all three, a converge set them back, and `--check` then
    passed.
  - With the stand-in \*arrs stopped, the previous `--check` gave five
    "differs: its stored key does not work (request) - make dashboard",
    and a converge failed rewriting each; now both name each service as
    down or not answering, with no remedy a converge cannot give, and a
    converge rewrites nothing. With Radarr's key changed under it, `--check`
    still names the integration as differing, refused (authorization), and
    sends to `make dashboard`. With the OpenID provider stopped, `--check`
    failed at once; a converge waited, saying why, and passed when it was
    started 35 seconds in; with `SSO_WAIT=15` it failed after the wait,
    saying `make dashboard` tries again, and `SSO_WAIT=x1` was refused.
  - `validate.sh`, each case in a copy of this tree with `homarr` on:
    `interact: true` on `jellyfin-users`, a `downloads` widget on
    qBittorrent on the media board, an `indexerManager` on Prowlarr there,
    and `jellyfin-users` added to the admin board's viewers. The first two
    passed before; each now fails, naming the group or the widget, and the
    file as it stands passes.
  - The groups' order is named as Homarr holds it. With `jellyfin-users`,
    `gateway-admins` and `credentials-admin` saved in that order, the
    previous `--check` named them sorted, `credentials-admin,
    gateway-admins, jellyfin-users`, and its converge said the same; this
    one names them in Homarr's order, a converge put `gateway-admins` and
    `jellyfin-users` first, and `--check` passed.
  - The background jobs are read. Through the API with the converge key,
    `ping` switched off and `iconsUpdater` moved to `0 0 1 1 *` passed the
    previous `--check`; this one failed naming both, a converge put both
    back, Homarr's log showed ping's schedule started again, and `--check`
    passed, and passed again after a restart. `ping` off and hourly at once
    was named and put back the same way. With `ping` left out of the jobs
    `homarr.sh` knows, `--check` and a converge each failed, naming it.
- The cost summary (section 5), on the stand-in for Homarr's v2.1.2 image
  (section 7, item 17) with stand-ins for the \*arrs:
  - A converge made the `media-costs` notebook; `board.getBoardByName` gave
    back its options equal to the declaration's, byte for byte, with no
    integration, and `--check` passed. Its content changed through
    `widget.notebook.updateContent`, as the UI saves it, was named by
    `--check` ("differs in options"), put back by a converge, and
    `--check` passed after.
  - With sessions written into Homarr's database for alice, in
    `jellyfin-users`, and bob, in `gateway-admins`, each read the media
    board and got 404 from `widget.notebook.updateContent` and from
    `widget.options.saveItemOptions`; with none, 401; `--check` passed
    after. In Chromium, alice saw the table and no edit control. At four
    columns its lines wrapped past the tile, so it spans eight, under the
    calendar.
  - The generated HTML, run through TipTap with the notebook's extensions
    at the versions Homarr's lock file pins, came back unchanged, with the
    figures null and filled in, and with `&`, `<` and quotes in a name.
  - `--expected` refused each of 21 crafted declarations, naming the line:
    a negative figure, a figure given as a string or as true, a period other
    than month or year, years of 0 or null, a date not in ISO form, no
    `as_at`, a name twice in one part, `$` in a name, a line without its
    name or its figure, an unknown key in a line or in `costs`, `costs` with
    no line, a notebook without `content: costs` or with an integration,
    `content` on a calendar, a notebook with no `costs`, and a notebook on
    the calendar's cells.
- The integrations (section 5), on the stand-in for Homarr's v2.1.2 image
  (section 7, item 17), with one stand-in answering as each pinned service
  does and checking its key the same way, Jellyfin 10.11.11's `/System/Ping`
  answered to anyone included:
  - With the five keys that only their apps make empty, a converge on an empty
    database made the account, the \*arrs', Bookshelf's and qBittorrent's
    integrations and both boards, and printed one `skip` line for each of the
    five, naming the key, where its app shows it and the widgets it holds
    back; `--check` passed. With the keys set, a converge added the five
    integrations, each through Homarr's own connection test, and the seven
    widgets; `--check` passed, and a third converge changed nothing.
  - The stats widgets' entries came back from `board.getBoardByName` as
    written, Homarr's integration IDs in them. One hidden through
    `board.saveBoard` was named by `--check` ("differs in options") and put
    back by a converge.
  - With `JELLYFIN_API_KEY` replaced in `.env` and in the stand-in, Homarr's
    own test of the stale stored key still answered success; `--check` failed,
    "Jellyfin refuses its stored key (HTTP 401 on /System/Info)", a converge
    stored the new key, and `--check` passed. Seerr's, Bazarr's, autobrr's,
    Jellystat's and Bookshelf's stand-ins, each given another key in turn,
    were each named as refusing its stored key; with every stand-in stopped,
    `--check` named all eleven as down.
  - With `requests` and `stats` off, a converge removed Seerr's and
    Jellystat's integrations, apps and widgets and `--check` passed; with them
    on again, a converge put all of it back.
  - With sessions written into Homarr's database for alice, in
    `jellyfin-users`, and bob, in `gateway-admins`: alice read Jellystat's
    counts and Bookshelf's calendar, and got 403 from every query of autobrr,
    Bazarr, Jellyfin and Seerr, from approving a request and from Seerr's
    search; bob read them all and approved a request, which reached Seerr's
    stand-in; neither could send a request of their own through Jellyfin's key
    (`integration.request`, 403, full access only); with no session, every
    call was refused. In Chromium, alice saw the media board with the four
    counts beside the calendar, and "Board not found" for the admin board; bob
    saw every widget on it. At six columns by two rows Seerr's request counts
    showed only their icons, so they stand three by four.
  - `--expected` refused each of 14 crafted declarations, naming the line: a
    Jellyfin widget on the media board, a Seerr widget there, two integrations
    on a Bazarr widget, a widget whose profile is not its integration's,
    Sonarr on a stats widget, a widget that needs an integration naming none,
    Jellystat's widget without its profile with `stats` off, `integrations`
    not a list, an unknown profile, Bookshelf on the missing-media widget,
    Tdarr with its key and with its kind, and a widget on the calendar's
    cells, with the keys set and with them empty.
  - The overlap check had skipped every tile and widget with a profile since
    the cost summary, whose list of the figures each part adds up took the
    name `known`, until then the profiles'. On `dev` at d7a0a16, the
    missing-media widget laid on Lidarr's tile passed `--expected`; with the
    list renamed, it fails, naming both.
- The custom CSS (section 5), on the stand-in for Homarr's v2.1.2 image
  (section 7, item 17), with the integrations' stand-ins:
  - A converge stored `custom.css`, 8,093 characters, as
    `branding.customCss`; `--check` passed, and a further converge changed
    nothing. The CSS changed through `serverSettings.saveSettings`, as
    Homarr's settings page saves it, with one declaration edited, was named
    by `--check`: "branding.customCss is 8,092 characters (sha256
    9af1e8e51471), not 8,093 characters (sha256 5670d87f5942)", the second
    digest the start of `sha256sum`'s for the file. A converge put it back
    and `--check` passed.
  - Homarr's HTML for the media board and for its sign-in page held the
    file's text byte for byte in `<style data-homarr-global-custom-css>`.
    In Chromium, in the dark and light schemes, the media board as alice and
    the admin board as bob showed the aurora, the frosted header and the
    glass cards, and with the style taken out of the page the admin board
    was laid out the same. The rule for `[data-board-selection-toolbar]`
    matches nothing: v2.1.2's selection toolbar is a Mantine `ActionBar`
    without that attribute, shown only in edit mode, which no one here
    reaches. The transparent background the CSS gives everything inside a
    card also clears the fill of buttons and tiles in widgets, Prowlarr's
    "Test all" and autobrr's counts among them.
  - The missing-media widget, on the admin board since the first branch,
    had shown an error in the integrations' screenshots: the stand-in
    answered Sonarr's and Radarr's `/api/v3/queue` with a list, where both
    return a page, as Homarr's parser expects. Answered with a page, it
    showed "Missing (0/0)" and "Queued (0/0)".
  - A `<style>` whose text began with a byte-order mark lost its first rule
    in Chromium: the custom property `:root` set was unset, and the fallback
    applied.
  - `--expected` refused each of 13 crafted cases, naming the line: `css`
    as `custom.txt`, `../custom.css`, `/etc/passwd.css`, `.custom.css`, 5
    and a list; a missing file and a directory; a file with a byte that is
    not UTF-8; 16,385 ASCII characters; a comment of 8,191 characters
    outside the Basic Multilingual Plane, 8,195 characters as Python counts
    them and 16,386 as JavaScript does; a file holding `</style><script>`;
    and `settings.branding.customCss` beside `css`. It resolved 16,384 ASCII
    characters; the file behind a byte-order mark, and with CRLF line ends,
    to the file's own text; no `css` to Homarr's empty default; and
    `settings.branding.customCss` alone to its text.
- The move to `mediahub.${DOMAIN}` (section 5), with the gateway's tree
  beside this one:
  - The gateway's `validate.sh` passed in both failover modes, its media
    check reading this tree: "selfhost-media's Homarr gives boards to
    exactly the groups its client admits (gateway-admins, jellyfin-users),
    asks the issuer access.yaml declares, and signs out on its own host".
    Copies of both trees with the rename left half done each failed it,
    naming the part: `AUTH_LOGOUT_REDIRECT_URL` still on `home`, missing,
    or on Homarr's host with another path; and the client's redirect URI,
    the Homarr router, the refusal router and the forward-auth provider,
    each left on `home`. The URL written with `${DOMAIN:?...}` passed.
  - Against Authentik 2026.8.3 (`authentik/server:2026.8.3` from Google's
    mirror of Docker Hub, the same index digest as GHCR's, whose blob host
    refused this session), with the gateway's blueprints applied by its own
    `authentik-blueprints.sh`: from the old declaration's state, the new
    one without its `absent` entry was refused whole, and Authentik kept
    what it had; with it, the forward-auth application became `mediahub`,
    its host and the client's redirect URI moved, and a forced re-apply
    changed nothing. The old declaration applied over that was refused the
    same way.
  - `validate.sh` passed with the `homarr` profile off and on.
- Homarr v2.3.0 (section 5), on a stand-in for its image built as v2.1.2's was
  (section 7, item 17): the tag's builder steps on `node:24.18.0`, with Bun
  1.4.2 from npm and better-sqlite3 compiled from source, and its runner's
  layout on `node:24.18.0-slim` with the same stand-ins for its apk packages;
  Next.js's and Turbo's caches were left out, which builds nothing
  differently. With one stand-in for each service Homarr integrates, each
  checking its key as its pinned release does, and the OpenID provider at the
  Pi's address:
  - From an empty `CONFIG_ROOT/homarr` and an empty `HOMARR_API_KEY`, a
    converge bootstrapped on the one-off, which published nothing and held
    `172.30.2.75` while `VM_MEDIA_HOST:7575` refused connections, then set
    every part, 27 seconds in all. Compose's healthcheck passed under the four
    capabilities, every process as `PUID`. A second converge set nothing,
    logical dumps either side of it the same, 580 lines, and `--check` passed,
    discovery included.
  - With each capability dropped in turn it stopped where v2.1.2's did: the
    chown of `/appdata`, a `mkdir` in it, `setgroups`, `setuid`. Read-only, or
    with `--user`, the entrypoint's `mkdir` of Next.js's cache failed.
  - Drift, the 26 cases of the earlier runs, each made through the API as the
    UI makes it, was named by `--check`, put back by a converge, and `--check`
    passed after: the media board public; a permission on `everyone`; `modify`
    for `jellyfin-users`; an item moved, one deleted, one added; an item's
    option; custom CSS on a board; a layout added; an integration's URL; an
    integration deleted; `full` on qBittorrent; a user's own permission; an
    extra API key, group, board, app and search engine; a home board; the
    groups' order; analytics on; the app name and custom CSS; `noIndex` off;
    `ping` off and the icon updater rescheduled; the cost notebook rewritten;
    a stats entry hidden.
  - Jellyfin's key replaced in `.env` and in its stand-in was named as refused
    on `/System/Info` and stored by a converge. With every stand-in stopped,
    `--check` named all eleven as down, and a converge rewrote nothing.
  - With sessions written for alice, bob and carol, each got what they did at
    v2.1.2: alice the media board and Jellystat's counts, and 403 from
    qBittorrent, Prowlarr, Jellyfin and Seerr; bob both boards, and paused
    torrents and tested indexers; carol nothing; no session 401 or 403. The
    gap in section 7, item 25, remains: with `interact` on qBittorrent granted
    to `gateway-admins`, alice, carol and bob each paused every torrent, each
    pause reaching the stand-in, and with no session the downloads list
    answered with the torrent. `--check` named the grant, a converge removed
    it, and alice and carol got 403 again.
  - Through the provider, Homarr asked as Traefik asks it for
    `mediahub.${DOMAIN}`: the redirect URI
    `https://mediahub.${DOMAIN}/api/auth/callback/oidc` and the scope
    `openid profile`; alice's session listed the media board alone, bob's both
    and carol's none, and none had an e-mail. A password sign-in got
    `error=Configuration` and no session, and `/api/auth/providers` listed
    `empty` and `oidc`. Authentik was not run: v2.3.0's sign-in code and
    Auth.js 0.41.3 are v2.1.2's.
  - MCP's OAuth with bob's session, as the gateway's refusal router assumes
    it: registration 201 with no session, authorize 302 straight to the
    redirect with a code, token 200, and the token alone read bob's boards. It
    was an API key of bob's, which `--check` named and a converge removed.
  - From a container on `media_apps`, straight to 3000, with no session: no
    board from `board.getPublicBoards` or `getAllBoards`, no app from
    `app.byIds` and 404 from `app.byId`, an ID and its kind from
    `integration.byIds`, 409 from the onboarding claim and 201 from MCP's
    registration. The REST routes v2.3.0 adds, for board settings, layouts and
    content, user preferences and root certificates, each answered 401.
  - A database made and converged on the v2.1.2 stand-in, with the three
    sessions in it, taken over as `make update` takes it: `--bootstrap` did
    nothing, Compose recreated Homarr on the v2.3.0 stand-in, healthy within 9
    seconds, its migrations had nothing to do, a converge set nothing and
    `--check` passed. The sessions answered as before, and logical dumps
    before and after were the same, 592 lines and 49 migrations.
  - With `HOMARR_API_KEY` emptied, a converge reset the account's password
    through v2.3.0's own CLI on the one-off and made a new key; the old one
    got 401. A database onboarded on Homarr's own page with OpenID on was left
    by `--bootstrap` in 0.4 seconds; a converge found the key refused, and
    with it emptied named `sudo rm -r ${CONFIG_ROOT}/homarr`, the service left
    running. After that it bootstrapped and converged, and `--check` passed.
  - The custom CSS was in the sign-in page and in alice's media board byte for
    byte, 8,093 characters.
  - `validate.sh` passed with the `homarr` profile off and on, and shellcheck
    found the same in the three scripts changed as before. `make check-tags`:
    `ghcr.io/homarr-labs/homarr:v2.3.0 current`.
- The seeding check's hold on public torrents and indexers (section 5),
  against `linuxserver/qbittorrent:5.2.3` from Google's mirror of Docker
  Hub, holding ten complete torrents made for the test, beside a stand-in
  Prowlarr, with the ratio at 0:
  - qBittorrent stopped the defaults, public and private, and one with a
    seeding time limit of 60 alone, as they completed. One with a ratio
    limit of 2 of its own, one in a category with no ratio limit, and one
    each with an action of Enable super seeding of its own and of its
    category's seeded on, the last two at a ratio limit of 0, super
    seeding. Each answered its private flag as made.
  - The check failed the four public ones seeding on and noted the two
    private ones. The base check noted two of the four and passed the
    super seeding two by, failing only on a force-started torrent; with
    that one stopped, it passed. Prowlarr's answers for public indexers
    with a Seed Ratio of 1 and of -1 failed, none and 0 passed, a
    semi-private one's 1.5 was noted, and a disabled one's 5 was passed over.
  - With the four stopped and the two Seed Ratios cleared, the check
    passed. At a ratio of 1.5 the six seeding on were noted, and nothing
    failed.
  - `validate.sh` passed with the `homarr` profile off and on.
- Bazarr's login (section 5), against `linuxserver/bazarr:1.6.2` from the
  same mirror, with `smoke.sh`'s block cut from the script as it stands:
  - with Bazarr's defaults the anonymous page at `/` carried its API key,
    and the check failed, `BAZARR_API_KEY` empty and set. With Form and a
    password it passed, the anonymous page carrying no key and the login
    answering 204; with Basic it passed on a 401; with the `subtitles`
    profile off it said nothing. Bazarr stopped, another page on 6767, and
    a page naming the key otherwise but holding `.env`'s each failed; that
    page passed with `.env`'s key empty, the one case the check cannot see.
  - `validate.sh` passed with the `homarr` profile off and on.
  - Its healthcheck, on the same image: with Basic and a password set in
    its `config.yaml`, Bazarr answered `/` with 401, and the stack's
    command, run by Docker, held it healthy, as it did with no login on a
    200; the healthcheck it replaced, `curl -fsS`, exited 22 there. Against
    a listener in the image answering each code, the command passed 200 and
    401 and failed 302, 403, 500, 503 and no answer, where the old one had
    passed 302 too. `docker compose config` gives it unchanged: it holds no
    `$` for Compose to read.
- Proxmox's firewall around the VM (section 5), printed from the test `.env`:
  - `validate.sh` walked it over 923 flows and passed, with the test `.env`'s
    profiles, with none and with every profile but janitorr. Twenty-six
    crafted files each failed it: each of the eight options turned, the
    ipfilter set widened and emptied, 192.168.0.0/16 and multicast let into
    the internet, a range of the internet left out, the Pi's 80 granted,
    `ADMIN_SUBNET` admitted on every port, a whole /24 admitted to SSH, IPv6
    granted out, a flag the walk does not model, DNS over TCP and Squid left
    out, a drop ahead of DNS, the Pi admitted on 443 alone, a section the
    walk does not model, table inet media's private set without
    100.64.0.0/10, and either closing drop removed, which left 512 and 89 of
    the flows to a policy an unreadable option would read as ACCEPT. The
    private set passed until the walk took the address either side of every
    range's edge.
  - Proxmox's own code on the printed file: pve-firewall 6.0.6 (9480dd1) and
    pve-common 9.2.3 from their GitHub mirrors, its cluster, Corosync, SDN
    and QEMU modules stubbed. `pve-firewall compile`'s parser read every line
    with no warning. The compiled chains hold, out, the MAC filter, the
    ipfilter set, the grants, the 51 public ranges and the closing drop, and
    in, the Pi, `ADMIN_SUBNET`'s SSH and ping and the closing drop; IPv6
    holds drops alone, and ebtables lets ARP claim `VM_MEDIA_HOST` alone.
    Its simulator walked 3268 flows, 2643 expected to pass, and no verdict
    differed from the walk's. It reads no comma list in `-source` or `-dest`,
    which `iptables-restore` 1.8.10 expands into a rule per element (shown in
    a network namespace), nor `-m limit` ahead of `-j NFLOG`, which decides no
    verdict, so the harness expanded the one and dropped the other.
  - Crafted files through the same code. Before the closing drops,
    `policy_out: ACCPT` was read as ACCEPT and opened 472 flows, as
    `policy_out: ACCEPT` did; `policy_in: ACCEPT` opened 149, the firewall
    disabled 625, and `ipfilter: 0` with the set removed 4. With them, a garbled policy either way, both policies
    deleted, `ipfilter: one` and either closing drop removed each changed no
    verdict, `pve-firewall compile` naming each unreadable line, and a
    `-dprot` typo and an unreadable line of the internet each took reach
    away, 1 and 510 flows, never granted it. The daemon logs none of this
    (`run` sets `$SIG{__WARN__}` to IGNORE), so docs/01-proxmox.md section 6
    says to run `pve-firewall compile`; it said `journalctl` until then.
  - `smoke.sh`'s block, cut from the script as it stands, on a kernel: a
    namespace for the VM (linuxserver's qBittorrent image, for bash with
    BusyBox `ip` and `ping`), a bridge for Proxmox whose nft bridge table
    stood for the file, and the Pi answering on 80 and 443. With the table
    off it failed on the Pi's 80; on, it passed; with the Pi's 443 down it
    failed as unverified.
  - The same block against iproute2's and iputils' output as Debian 13
    prints them, connections stubbed: it failed a DHCP lease and an address
    not held, passed a VM that heard only itself on `ff02::1`, failed one the
    router and the host answered, and failed with no `ping` installed.
  - The block again on a kernel, with iproute2 6.1 and iputils 20240117 in
    network namespaces: off it failed on the Pi's 80, on it passed, with the
    Pi's 443 down it failed as unverified, and it failed a leased address,
    which iproute2 prints `dynamic`, and another address held.
  - And IPv6 on a kernel: Ubuntu's 6.8.0-146 under QEMU, IPv6 on, with the
    same iproute2 and iputils and nftables 1.0.9, the stand-in's rules on the
    bridge's prerouting hook, where all the VM sends is judged as Proxmox
    judges it at the VM's port. Off, the Pi and the bridge answered
    `ff02::1` and it failed naming both, its own reply left out; on, it
    passed; with IPv6 let through it failed; with no `ping` it failed as
    unverified; with IPv6 disabled on the interface it passed.
  - The gateway's recovery tools (section 4), the block cut from
    `smoke.sh`, through Traefik v3.7.13 with the gateway's rendered router:
    from the VM's address it passed on three 418s, from its neighbour it
    failed on a 302 and two 502s, and with Traefik stopped it failed as
    unverified.
  - The VM's VLAN tag (section 5), on Ubuntu's 6.8.0-146 kernel under QEMU
    with iproute2 6.1, a VLAN-aware bridge standing for `vmbr0` and an uplink
    carrying VLANs 2-4094 to a host on VLAN 20. A port given pve-common's
    commands for a device with no tag reached that host through a VLAN 20
    sub-interface, its untagged traffic flowing too; given tag 1's, the same
    sub-interface reached nothing and the untagged traffic was unchanged.
  - The copy from an admin machine in docs/01-proxmox.md section 6, its
    commands as the guide gives them, with `ssh` stubbed by a scratch copy of
    the tree and a scratch `/etc/pve/firewall`. Piped straight to the host,
    it wrote an empty `<vmid>.fw` with the VM unreachable, and a cut-short
    one when the printing stopped after 20 lines. Proxmox reads a VM's file
    without `enable: 1` as its firewall off: the option defaults to 0, and
    the compiler then skips the VM's rules (pve-firewall
    `src/PVE/Firewall.pm` L1527-1533 and L4547 at 9480dd17, read, not run).
    Printed to a file and checked first, it wrote nothing in either case,
    and with the VM up it wrote the printed file byte for byte.
  - Grants on a port or protocol the walk did not probe, each added to
    `proxmox_firewall` on a copy of the tree: `OUT ACCEPT -dest
    192.168.0.0/16 -p tcp -dport 2049`, `IN ACCEPT -source 192.168.0.0/24
    -p tcp -dport 8080`, `OUT ACCEPT -dest 192.168.0.0/16 -p gre`, and
    `ADMIN_SUBNET` admitted on TCP 8080 or on all of UDP, each passed
    `validate.sh`, which walked fixed ports alone, and `ADMIN_SUBNET` on 80,
    443 and 8096. The walk now takes as well each end of every port span a
    rule names and the port either side, over TCP and UDP, and every
    protocol a rule names, wherever it walks what must be dropped at home,
    `ADMIN_SUBNET` past SSH and ping included: 1,764 flows for the test
    `.env`. It fails each grant, naming the flows it decides wrongly.
- Decluttarr's log (section 7, item 4), on `python:3.10.13-slim`, the base of
  its v2.1.0 image: its two calls at start, from `src/utils/log_setup.py`,
  run from `/app` as the stack runs the image, read-only, as `2000:2000` and
  with every capability dropped, stopped on `Read-only file system: 'logs'`.
  With the directory `host-prep.sh`'s trees now make, owned by `PUID`, bound
  at `/app/logs`, they wrote `logs.txt` there. `backup.sh`, run on a scratch
  tree, left `decluttarr/logs` out of the archive and of its database walk
  by the name `logs`, as it leaves out Janitorr's.
- Decluttarr v2.2.0 (section 5's `config-render` row; section 7, item 4),
  whose GHCR image, index
  `sha256:fd3dc206c17df32190cda1bed2ef3ee1cb9726bd108aa7e97e83e47cb3e72d78`,
  would not pull: built from its tag in a container, by the tag's
  `docker/Dockerfile` on the same `python:3.10.13-slim`, whose five layers
  GHCR's image starts with, and with BusyBox 1.38.0's `pgrep` in place of
  procps', Debian's archive being refused, so that the image's own healthcheck
  ran. Run by the stack's own service definition, read-only, as `2000:2000`
  with every capability dropped and the logs bind, on the configuration
  `config-render` rendered, against qBittorrent 5.2.4, Sonarr 4.0.20 and
  Radarr 6.4.4:
  - it read its configuration, logged in to qBittorrent with the rendered
    account, passed its checks of Sonarr and Radarr, ran its first cycle on
    each and wrote `logs.txt` into the bind, and Docker held it healthy,
    which says only that it ran: the image's healthcheck,
    `pgrep -f main.py`, also matches the `sh -c` that runs it, and
    BusyBox's `pgrep` passed it with no `main.py` running. Without the bind
    it stopped on `Read-only file system: 'logs'`, as v2.1.0 did;
  - rendered with the test `.env`'s `music` and `books` on, and no Lidarr or
    Bookshelf running, it reported both unreachable, skipped them and ran its
    cycle on the other two, and after 65 seconds was running and healthy,
    never restarted, where v2.1.0 exits thirty seconds after start
    (`wait_and_exit`, read, not run). With qBittorrent's password wrong it
    skipped qBittorrent alone and ran on; with every client refused, a key or
    the password wrong for each, it said so, waited thirty seconds and exited,
    and Docker restarted it;
  - not run: GHCR's image itself, with Debian's procps; a cycle that removes
    or tags a download, the queues being empty and test mode on.
- `config-render`'s profiles (section 5), with Compose 5.3.1 against Docker
  29.6.2: a one-shot with no profile, beside a service that waits for it to
  complete under a profile switched off, failed `up --wait` on `exited (0)`;
  given that profile, it was not started with the profile off, and
  `up --wait` passed off and on. On the stack, `docker compose config
  --services` listed `config-render` with `unpack`, `declutter` or
  `janitorr` on, and not with the test `.env`'s other profiles or none;
  `--profile '*'` lists it, so the stack step removes a container it left.
  `smoke.sh`'s check, cut from the script with `docker` stubbed, said
  nothing with none of the three on, and with one on failed an absent or a
  failed render.
- The layout check (section 5, the one-tree row), on copies of the tree with
  the test `.env`: qBittorrent given `DATA_ROOT/media` at `/data/media`,
  writable; Unpackerr given `DATA_ROOT` whole; and Jellyfin given `DATA_ROOT`
  read-only, `DATA_ROOT/torrents` writable, or the library a second time,
  writable, at `/library`, each passed `validate.sh`, which checked only that
  the expected mounts were there, and each now fails naming the mount.
  qBittorrent's download mount pointed at the library through `..`, which
  Compose leaves unresolved, failed before only as a missing mount, and now
  names `DATA_ROOT/media` as well. Jellyfin given `media/tv` read-only at a
  second path passes, as it did.
- Capabilities (section 5), on copies of the tree with the test `.env`: the
  stack files as they were, with Jellystat, its Postgres, Dispatcharr,
  Profilarr and Tdarr on Docker's defaults, passed `validate.sh`, which
  checked no capability, and now fail each of the five by name. So do
  Jellystat's Postgres with its drop removed, Jellyfin given `NET_RAW`,
  Homarr given `cap_sys_admin`, gluetun given `NET_RAW` beside its
  `NET_ADMIN`, and Tdarr given `all` with its drop written `cap_net_raw`,
  which the check reads as `NET_RAW`. On Docker 29.6.2 with Alpine 3.24.2,
  `NET_RAW`, `net_raw`, `CAP_NET_RAW` and `cap_net_raw` each dropped the
  same bit; a process as `2000:2000` held no capability with the defaults
  or with every one dropped; and a root one without `NET_RAW` still
  chowned a file and changed to another user, while `arping`, which with
  the defaults went out, was refused `socket(AF_PACKET)`.
- gluetun's control server (section 5, its row), on copies of the tree with
  the test `.env`. Each of these passed `validate.sh` and now fails it,
  named: `HTTP_CONTROL_SERVER_AUTH_CONFIG_FILEPATH` removed;
  `HTTP_CONTROL_SERVER_AUTH_DEFAULT_ROLE` set to `{"auth":"none"}`; the
  role file mounted writable, and another file of the tree or
  `/etc/hostname` mounted in its place; and `auth.toml` given
  `PUT /v1/vpn/status` beside the version, `auth = "apikey"`, a second
  role, no role, or a line that is not TOML. The default role written as
  `{}` passes.
- table inet media with the Pi inside `ADMIN_SUBNET`, which both
  repositories accept: nftables 1.0.9 refused the rendered file,
  `conflicting intervals specified` in `ssh_from`, so `validate.sh` failed
  and `firewall.sh` could not apply it. With `auto-merge` on that set, the
  file loaded in a scratch namespace as one `192.168.0.0/28`, admitting the
  Pi and the range and nothing beside them; a Pi apart from the range, as
  the test `.env` has it, lists as before, and one next to it merges into
  a range of the same addresses. The table's listing, as `firewall.sh`
  keeps it to revert to, loaded back and listed as the rendered file does,
  and `validate.sh` passes with either value.
- The fixes ported on 2026-10-10 from selfhost-personal and selfhost-apps,
  whose reviews and stand-in runs found these defects in the design they
  took from this one (section 5's rows of that date; section 7, items 30 to
  37). Each was first shown here, on this tree before the change, then
  proven on scratch copies, in private network and mount namespaces and on a
  test host's Docker 29.8.2, whose own namespace, `/etc` and daemon were
  never changed but for one stand-in table scoped to a test subnet. Nothing
  here ran on the VM:
  - Docker's part of the published-port hole: on the test host, a container
    on one user-defined bridge opened a port published at the host's address
    by a container on another, and so did one on `docker0`, while the
    listener's own address was refused it. The kernel's DNAT rule counted
    the packet, so no `docker-proxy` relayed it (the host's userland proxy
    was on), and Docker's `DOCKER` chain accepted the port from every
    interface but the listener's own bridge.
  - The table's part, in a namespace standing for the VM: `lan0` on a switch
    with the Pi (22, 53, 80, 443, 3128), a television (8080) and a router to
    a stand-in internet at 1.1.1.4; the five bridges, `docker0` and an
    undeclared bridge, each with a container at media's fixed addresses or a
    dynamic one; Docker's NAT written by hand for Jellyfin's 8096, Homarr's
    7575 and Sonarr's 8989 through gluetun, as Docker writes it with the
    userland proxy off, hairpin included; and the rendered template loaded
    as `firewall.sh` loads it. Docker's filter rules were not written:
    forward's policy accept stood for them. With the template as it was,
    the Pi opened all three ports and the television none, but nine flows
    from containers opened one: a dynamic address on `media_direct` to all
    three, its own Jellyfin's by hairpin, Jellyfin's address to Homarr's,
    Homarr's to Jellyfin's and Sonarr's, a dynamic address on
    `media_ingress` to Jellyfin's, and `docker0` to Jellyfin's and Homarr's.
    `docker0` also opened the Pi's 22, 80, 443 and 3128, a television's
    8080 and Homarr's own address, and reached the router's 80, which
    refused it. With the template now, all 37 flows came out as intended:
    the Pi still opened the three ports, every container's connection to
    one timed out, the drop counting 20 packets; `docker0` reached the
    internet's 80 and 443 and the Pi's 53 over UDP and TCP and nothing
    else; `media_direct`'s DNS and internet, Jellyfin's and Homarr's 443 to
    the Pi and the tunnel's UDP were unchanged, and each other way out
    still timed out.
  - Before the drop was added, every address one service is given for
    another was read: the stack files' environments, the rendered
    templates, `dashboard.yaml`'s pings and integrations, `homarr.sh`,
    `jellyfin-sso.sh`, `seed.sh` and docs/02-install.md's wiring. Each is a
    name on `media_apps`, loopback in the namespace, or Authentik through
    the Pi; `VM_MEDIA_HOST` is used only by scripts on the VM itself, whose
    connections are never forwarded. docs/03-services.md had no row for
    Profilarr's \*arrs or autobrr's clients, which the owner types in; it
    has now, by name.
  - `firewall.sh` in a scratch network namespace with the stand-in's values,
    answering "no" at its prompt, as every case did: it applied the
    template and reverted on the answer, and refused, "lacks the drop of a
    container's connection to a published port", the drop removed, moved
    above the Pi's accept, narrowed to `media-direct`, to `ct state new` or
    to a source range, and made an accept, reverting each.
  - `smoke.sh`'s new probe, its helpers and block cut from the script, on
    the test host's Docker: a listener labelled as the media project's,
    publishing two ports at the host's address from a network of its own,
    and `MEDIA_NETWORKS` standing for an outward network, an internal one
    and one that does not exist. As the host is, the outward network and
    `docker0` each opened both ports, and it failed naming them; with a
    stand-in for the drop, `ct status dnat ip daddr 10.213.0.0/16 drop`,
    the test's own subnets and nothing else, both passed and the stand-in
    counted 12 packets; the internal network was skipped, the missing one
    failed as unverified, and with the listener gone it failed with no
    port to probe. Not run: a hairpin on the app's own bridge, which this
    host's userland proxy relays; the VM's has none.
  - The input chain's echo-reply line, in the same namespace. The test
    kernel has no IPv6 (`/proc/sys/net/ipv6` absent), so its IPv4 analogue
    stood in: three raw-socket echoes to 192.168.0.255, each round with a
    fresh identifier. With the template as it was, the broadcast heard no
    answer and a unicast echo to the Pi heard the Pi; with
    `iifname "lan0" icmp type echo-reply accept` inserted at the line's
    place, the router, the Pi and the television answered; placed after
    the invalid drop, none. That an ICMPv6 echo reply starts no connection
    was read in `nf_conntrack_icmpv6_packet`. The template now lists the
    line between `ct state established,related accept` and
    `ct state invalid drop`; the ping of `ff02::1` itself was not run
    (section 7, item 31).
  - `validate.sh`, on 58 crafted cases and three controls, each a fresh
    copy of the tree with the contract's test `.env` and one change, run
    through this `validate.sh` and the one before it, six at once. All 58
    fail now, each by its own line; 55 passed before. The templates, 51:
    the input chain's policy accept, SSH from the whole LAN, a host port
    opened, `ssh_from` widened, the echo-reply line removed, put after the
    invalid drop, folded into the ICMPv6 set or taken off `LAN_IF`; `@pi`
    holding a television, the LAN's drop removed, the Pi's accept without
    `@pi`, a port accepted ahead of the LAN's drop; the published-port drop
    removed, put above the Pi's accept, narrowed to `media-direct` or to
    `ct state new`, a bridge or `ct state new` accepted ahead of it;
    `media_vpn`'s drop removed, the tunnel on any port or to any address,
    DNS let off it; `media_direct`'s drop removed, the Pi's 443 for any
    address or with its 80, a host at home, the resolvers on any port;
    `media_ingress`'s drop removed, the Pi's 443 for any address, the
    internet, DNS; `media_db`'s drop gone; `docker0` accepted whole as
    before, its private drop removed, the Pi's 443, its drop of all else
    removed, a bridge accepted ahead of that, new connections into it; each
    undeclared-bridge drop removed, sparing `br-extra` or taking `media-db`,
    `br-*` accepted ahead; `@private` without 192.168.0.0/16; a second
    table, `flush ruleset`, a table made and deleted, an `include`; a jump
    to a third chain, a verdict map, a named set of interfaces. Of those,
    the Pi's 443 for any address, on either network, and `@private`
    narrowed had failed before, on the invariants and the Proxmox walk.
    The Proxmox files, five, each with one rule added: one LAN host let in
    on 8096, one host inside `ADMIN_SUBNET` on 8080, the LAN's broadcast as
    a destination, one IPv6 host, and 192.168.0.50 written as `::c0a8:32`;
    the walk, 1,764 flows before, met none of them, and with the test `.env`
    it now walks 3,380. The recipients, two: a character mistyped, and a
    private key's line. The controls, the tree as it is, a comment reworded
    and two exceptions swapped, passed both.
  - The same readings with nft 1.1.3, Debian 13's, where the cases above had
    the test host's 1.0.9: `nft` and the scratch namespace stood in for by
    `nicolaka/netshoot:v0.14`, whose Alpine ships 1.1.3, in a container with
    no network. The contract tree passed with 16 OK and no FAIL, as did the
    Pi inside `ADMIN_SUBNET` and at its edge, two resolvers and a static
    forwarded port; the published-port drop removed or narrowed, a bridge
    accepted ahead of it, `docker0` accepted whole, the echo-reply line
    removed, SSH from the whole LAN, `@private` narrowed and a
    `flush ruleset` each failed, naming the change, as with 1.0.9. Its listing
    of the forward chain matched `firewall.sh`'s two greps.
  - `restore.sh --drill` of a minimal archive, one SQLite database,
    `config.tar` and its `MANIFEST`, into a `BACKUP_DEST` that did not exist,
    in a mount namespace with its own `/run`: before, `mktemp` failed and
    the drill with it; after, "drill passed".
  - `backup.sh` on copies of the tree, `CONFIG_ROOT` holding one SQLite
    database and no profile with a database server, in a mount namespace
    with its own `/run`: with a recipient one character off, age 1.1.1
    refused it, "invalid checksum", and the run before wrote no archive,
    exit 1; now it wrote the archive with `env.names`, said why, and exited
    1. A valid recipient wrote `env.age`, and none wrote `env.names` with
    its note, both exit 0, before and after.
  - `host-prep.sh`'s `daemon.json` section, cut from the script, in a mount
    namespace whose `/etc/docker` was a tmpfs, `systemctl` and `docker`
    stubbed, on twelve files. Before, every one was rewritten with the five
    keys alone and Docker restarted, the owner's mirror dropped, a file
    already right and the same in another layout included, and a trailing
    comma, an array and a key named twice overwritten. Now: none or empty
    written with the five; the mirror, a UTF-8 mark, and UTF-16 either way
    round with its mark each kept the mirror, named it, and were written as
    UTF-8; an owner's `dns` replaced and `data-root` kept; the file already
    right, and the same in another layout, left alone with no restart; a
    trailing comma, an array and a key named twice refused, exit 1, the
    file unchanged. `dockerd --validate` of Docker 29.8.2 passed every file
    written. The host's own `/etc/docker/daemon.json` was untouched.
  - The `pipefail` race: `strace` showed bash 5.2.21's `printf` writing the
    list of scripts run by hand a line at a time; on one CPU with four runs
    beside each other, `printf ... | grep -qx lib.sh` read as no match once
    in 6,000, and render.sh, check-tags.sh and proxmox-firewall.sh, which
    neither `setup.sh` nor `schedule.sh` names, would then fail a sound
    tree. With the list padded by 20,000 lines on a scratch copy, the old
    check failed all three every time and the new one none.
    `setup.sh --only` and `--from`, matched against a here-string now,
    still refused an unknown step and took a known one.
  - The tree, with the contract's `media.env`, passed `validate.sh` with 16
    OK and no FAIL, as root and as uid 1000 in a user namespace, which takes
    nft through `unshare -rn`, each printing the same lines. Every script
    parsed with `bash -n`, `render.sh` and the port-forward hook with
    `sh -n`; ShellCheck 0.11.0 found nothing at warning level, and at its
    default level the same findings as before the change. No image pin was
    moved.
- The pin moves of 2026-10-10 (section 5's Homarr and Intro Skipper rows):
  - Intro Skipper 12.0.5.0, against `linuxserver/jellyfin:version-12.2ubu2604`
    from Google's mirror of Docker Hub, under GHCR's index digest
    `sha256:1bb4f88d...`, run with the stack file's flags (the six
    capabilities, `no-new-privileges`, `PUID` 2000, the library read-only, the
    healthcheck) under a test name, its port on a loopback address, and
    `jellyfin-plugins.sh` run from scratch copies of this tree, before and
    after the change, with the contract's `.env`, `CONFIG_ROOT` in a scratch
    directory and the scripts given the test name:
    - Each archive, fetched from its release URL, matched the MD5 in Intro
      Skipper's `12.0/` manifest, and 12.0.4.0's the SHA-256 and assemblies
      pinned before. Each holds `IntroSkipper.dll` alone. Read with dnfile
      0.18.0's metadata tables, 12.0.4.0 references Jellyfin's assemblies at
      12.0.0.0 and 12.0.5.0 at 12.1.0.0, each Entity Framework Core 10.0.11.0;
      12.2 ships its own at 12.2.0.0, and that EF Core.
    - After the wizard and a key, the old tree installed 12.0.4.0, Active
      after one restart, its database at two migrations. The new tree's
      `--check` then failed 12.0.4.0 as not the pin and as a directory beside
      it; a converge replaced it with 12.0.5.0, restarted Jellyfin once and
      read it back Active; a second converge and `--check` changed nothing.
      Jellyfin wrote its `meta.json` with `targetAbi` 12.2.0.0, its own
      version, and `autoUpdate: false`. As it loaded, 12.0.5.0 applied four
      migrations to its database (`AddAnalyzedItemFileVersion`,
      `DropDisabledItemSeasonId`, `AddSeasonAnalysisOverrides`,
      `AddPreviewFromCreditsEndOverride`), and left the saved
      `IntroSkipper.xml` as it was, byte for byte. Its two tasks and
      Jellyfin's segment scan completed, with no library.
    - 12.0.4.0, put back over the migrated database by the old tree, loaded
      Active and its tasks completed; with no episodes nothing read its
      tables, so what it makes of a database holding segments was not seen,
      and the way back is the archive's databases.
    - Not run: detection on real episodes (section 7, item 7), and a Jellyfin
      12.0, on which 12.0.5.0's 12.1 references should fail to load.
  - Homarr v2.4.0, read and not run (section 7, item 17): GHCR answered both
    tags' indexes, v2.3.0's at the digest recorded, v2.4.0's at
    `sha256:b6597539...`, and refused their blobs. Each amd64 manifest holds 13
    layers in the same order and nearly the same sizes, the app's 76.4 MB
    before and 78.7 MB now. The source, cloned from GitHub, at cd126e8df
    against e8d67b9b0: 19 commits and 115 files, 36 of them translations and
    14 the board snapshot and its playground.
    - Unchanged, file for file: `packages/db` (49 migrations at both),
      `definitions`, `validation`, `server-settings`, `cron-jobs`,
      `cron-jobs-core`, `cli`, `redis`, `docker`, `scripts/` and `nginx.conf`;
      under `apps/nextjs/src/app`, `api/trpc`, `api/auth`, `api/onboarding`,
      `api/health`, `api/openapi`, `api/mcp` and `well-known`; and in
      `packages/api` and `packages/auth` everything but the onboarding router,
      `client.ts`, and `packages/api`'s new `board-replay.tsx`, a browser-side
      flag for a snapshot's replay, and its export in `package.json`, neither
      a procedure. The onboarding router lost `returnToWelcome`, a
      revert, which `homarr.sh` never calls; the 46 procedures it calls are
      in files unchanged. Every Homarr file cited in this tree is unchanged
      but `[locale]/layout.tsx`, where only the font's import moved and the
      custom CSS's `<style>` is still in the head, and `notebook.tsx`, where
      an image attribute is added only in a snapshot's replay.
    - The proxy's matcher still skips `/api`, so no call `homarr.sh` makes
      meets it; ahead of the onboarding redirect it now answers
      `/debug/board` with 404 unless `ENABLE_BOARD_DEBUG` is on, and each
      playground page calls `notFound()` as well. The lockfile adds
      `css-tree` and its types, makes `@babel/parser` a direct dependency
      and moves no version:
      Next.js 16.3.6, Auth.js 0.41.3, `@jellyfin/sdk` 0.13.0 and TipTap
      3.31.3 are v2.3.0's. The Dockerfile moves the runner to
      `alpine:3.24.2`. The release notes name no breaking change, migration,
      security fix or setting; the playground's switch is in the source and
      its environment-variable docs, off by default.
    - `validate.sh` now fails `ENABLE_BOARD_DEBUG` at `true`, `TRUE`, `1`,
      `yes`, `t` or `on`, and `ENABLE_BOARD_DEBUG_FILE` set, and passes it at
      `false`, `0`, `No` and unset; the script before the change passed
      `true`.
  - The tree, with the contract's `media.env`, passed `validate.sh` with 16 OK
    and no FAIL, with the `homarr` profile off and on, and ShellCheck 0.11.0
    found nothing at warning level. `check-tags.sh` read
    `ghcr.io/homarr-labs/homarr:v2.4.0` and Intro Skipper 12.0.5.0 as
    current; qBittorrent and Sonarr stayed `?`, as GHCR's blob host refuses
    the image configs that date their candidates.
- The header and the host of 2026-10-11 (section 5's rows for the banner,
  the stylesheet, the media VM's 6 GiB and the host booting on the card;
  section 7, items 17, 38 and 39):
  - A stand-in for Homarr v2.4.0 (section 7, item 17), from its tag cloned
    from GitHub, cd126e8df: `bun install --frozen-lockfile` and Turbo's build
    of `@homarr/nextjs...` and `@homarr/cli` on `node:24.18.0`, with Bun
    1.4.2 from npm and better-sqlite3's binding from its own install script
    (`prebuild-install`, else `node-gyp`; which one was not logged), in
    about five minutes; the runner on `node:24.18.0-slim`. Its first build stopped at
    the runner's first shell: busybox 1.37.0's default build needs glibc
    2.38, and bookworm has 2.36; the static musl build replaced it. It was
    healthy under the four capabilities, nginx 1.28.0, Redis and Next.js
    16.3.6 each running as `PUID`.
  - The run: the stack's `homarr` service from a copy of this tree,
    `stacks/dashboard.yaml` unchanged but for a test override giving Node
    the test CA (`NODE_EXTRA_CA_CERTS`); the contract's `media.env` with
    `COMPOSE_PROFILES=homarr`, `VM_MEDIA_HOST` 127.0.0.1, `PI_LAN_IP` the
    address of `media_ingress`'s bridge, where a stand-in served Authentik's
    discovery document for `homarr` under that CA, and `JELLYFIN_API_KEY`
    empty, so Jellyfin's integration waited; `media_ingress` and
    `media_apps` made as `host-prep.sh` makes them, and one stand-in on
    `media_apps` answering as Sonarr, Radarr, Prowlarr and qBittorrent, each
    checking its `.env` key.
  - `make dashboard` from an empty `CONFIG_ROOT/homarr`: the one-off made
    `homarr-converge` and its key, then the converge set every part, the
    header image among them, uploaded as `header-3a17116c1559.jpg`, in 24
    seconds. `--check` passed, 22 OK and one skip, Jellyfin's key. A second
    and a third converge set nothing, and full logical dumps of the
    database either side of each were the same, 554 lines.
  - `/api/user-medias/<id>`, asked with no session: 200, `image/jpeg`,
    55,311 bytes the same as the file's, `Cache-Control: private,
    no-cache` and an ETag of their SHA-256. alice's media board held
    `custom.css` byte for byte in `<style data-homarr-global-custom-css>`,
    then the rule naming that ID; with the final stylesheet the two are
    9,643 and 154 characters.
  - The image changed, the same pixels saved again at JPEG quality 80,
    41,079 bytes: `--check` failed, naming `header-a1cddcd1b1ea.jpg` as
    missing and the old image as nothing declares, and left the CSS to be
    compared once the image is there; a converge uploaded the new one, set
    the CSS, and only then removed the old. Its address then answered 404,
    the new one served the new file's bytes, and `--check` passed. Put
    back, the same again.
  - Drift, each made through Homarr's API, named by `--check`, put back by
    a converge, and `--check` passing after: the image deleted; a second
    copy uploaded under the same name with curl's multipart form, as
    Homarr's UI uploads, answered `{"result":{"data":{"json":["<id>"]}}}`,
    named as besides the one the CSS names, and removed while that one
    stayed; the CSS saved without the rule, named by length and digest; and
    `header:` taken out of the declaration, when a converge removed the rule
    and the image, and the media board drew no banner and no empty box. An
    SVG declared in its place was uploaded, served as `image/svg+xml`, and
    passed `--check`.
  - In Chromium 141 through Playwright, with sessions written into Homarr's
    database for alice, in `jellyfin-users`, on the media board, and bob, in
    `gateway-admins`, on the admin board, at 390 x 844, 1280 x 800 and
    1920 x 1080, and the media board at 844 x 390 and 2560 x 1440: the
    banner 138, 210, 240, 105 and 320 pixels high, the brand whole in each;
    its edges on the cards' (x 20 to 1260 at 1280 wide, 10 to 380 at 390),
    its corners theirs, and 20 pixels to the cards below it, the gutter
    between cards. In the light scheme it stood as a dark card. alice's
    `/boards/admin` said "Board not found", with no banner. The first
    design, the banner as `<main>`'s `::before`, injected over the same
    page: at 1280 wide it overhung the cards by 10 pixels a side, with
    corners of 20 pixels to their 10, and at 390 its corners were 20 to
    their 12.
  - The banner's first place in the canvas took its margin from
    `--board-grid-item-inset`, 5 pixels on screen, and overhung the cards by
    5 a side: Homarr insets each card by
    `calc(10px * var(--board-canvas-inverse-scale))`
    (`section-grid.module.css`), which the banner now takes. A cap of
    `min(15rem, 30vh)` drew 242 pixels at 1280 x 800; on a test page
    Chromium drew `50vw` under `zoom: 0.5` at a quarter of the window, so
    the cap is now in pixels, with a query for short windows.
  - `--expected` refused 13 crafted declarations, naming the line: `header`
    as 5, as `../purplecoral-header.jpg` and as a `.txt`; a missing file
    and a directory; a text file and a PNG each named `.jpg`; a file over
    32 MiB; a stylesheet without the banner's variables; no `css:` at all;
    `headers:` misspelt; and custom CSS of 16,223 characters, which with
    the rule, 162 characters with its ID counted at 32, is one over 16,384.
    It passed the file as declared, a PNG, a WebP, a GIF and an SVG, and
    custom CSS of 16,222 characters.
  - `validate.sh` with the contract's `media.env`, the `homarr` profile off
    and on: 17 OK and no FAIL each, the header's own line among them; with
    the header file replaced by text, it failed naming it. ShellCheck
    0.11.0 found nothing at warning level, and at every level the same
    three notes as before the change; `bash -n` passed on both scripts.
  - docs/01-proxmox.md's host, read and not run: no Proxmox host was used.
    Its firmware settings, the GRUB line and its recovery, the card's
    address and the memory table follow the owner's description of the
    host and the gateway's docs/08-proxmox.md; the 6 GiB is reckoned
    (section 7, item 38).
- The verification's fixes of 2026-10-16 (section 5's rows for the SVG
  banner, the replaced header image and heal; section 7, item 40), each
  defect shown on a copy of the tree before the change, then gone after it:
  - Ten crafted SVGs, run through `sanitize` as Homarr's route calls it,
    with isomorphic-dompurify 3.18.0, DOMPurify 3.4.11 and jsdom 29.1.1
    installed as Homarr's `bun.lock` pins them, and each file and its output
    drawn by Chromium 141 as `custom.css` draws the banner, a CSS background
    of 200 x 50 pixels. Painted, of 10,000, as uploaded and as served: a
    `<symbol>` drawn through `<use>`, 7,200 and 0; Figma's image fill,
    `<pattern>` then `<use>` then `<image>`, 2,500 and 0; a
    `<foreignObject>` with a `<script>`, 10,000 and 0; an Illustrator export
    whose `xmlns` is the entity `&ns_svg;`, 7,200 and 0, its output starting
    `]&gt;` before the root; an Inkscape file with a `&#160;`, 10,000 and 0,
    written back as `&nbsp;`; the same without it, and a plain gradient,
    rectangle, path and text, 10,000 each way; no `xmlns`, 0 each way; a
    file that does not parse as XML, 0 and 7,200, as Homarr's parser
    repaired it; and `<svg:svg>` with a prefix, refused by its first bytes
    before and after.
  - Before: `--expected` passed every one of them but the prefixed; against
    a fake of Homarr's API, which keeps medias and settings as v2.4.0 does
    and serves an SVG as DOMPurify's output, the converge uploaded the
    `<use>`, Figma, Illustrator and Inkscape files and set the CSS, and
    `--check` passed each. After: `--expected`, so `make validate`, refused
    the `<use>` and Figma files for `<use>`, the `<foreignObject>` one for
    `<foreignObject>` and `<script>`, the one with no `xmlns` for its root,
    and the one that does not parse; the converge refused the Illustrator
    and Inkscape files at upload, as an SVG that does not parse as XML
    ("syntax error", "undefined entity"), removed what it had uploaded and
    left the CSS as it was, and `--check` then named the image missing; the
    `<use>` and Figma files, let past `--expected` in the harness, were
    refused the same way, "without `<use>` (1 of 1)"; and with the `<use>`
    file already in Homarr, as the converge before left it, `--check` named
    it so. The plain and the Inkscape file without `&#160;` were uploaded,
    and `--check` passed each, "every element it draws with kept".
  - The shipped JPEG: `--expected`'s output the same, byte for byte, before
    and after; a first converge uploaded it and set the CSS, `--check`
    passed, and a second converge set nothing.
  - An upload whose settings save failed, the CSS still naming the old
    image: `--check` said "besides header-3a17116c1559.jpg (...), which the
    custom CSS names", of the image it did not name; now "which the
    declaration names", and "the custom CSS names header-0123456789ab.jpg",
    the old one.
  - A save Homarr acknowledged and did not keep: the converge reported the
    CSS not kept, then removed the replaced image, which the CSS still
    named. Now it fails naming the image, which stays; a converge whose
    save held then removed it, and `--check` passed. With `header:` taken
    out, the same: the image the CSS still named was removed before, and is
    kept now.
  - `heal.sh` with a stand-in for Docker's CLI, gluetun's and the members'
    namespaces made with `unshare -n`, and Compose 5.6.0 resolving this
    tree with the contract's `media.env`, while Docker's daemon was not
    running, so Compose's refusal of an undeclared service, which comes
    before it asks the daemon, was run, and no recreate was. The live run
    below recreated two stranded running members; prowlarr stopped and
    joined to a gluetun that is gone, and tdarr stranded with its profile
    off, were recreated in no run. With an orphan, readarr, stranded beside sonarr and
    qbittorrent, and prowlarr stopped and joined to a gluetun that is gone:
    before, Compose refused all four with "no such service: readarr", and
    heal exited 1; now readarr is named, the other three pass Compose's
    check, and heal exits 1 naming `docker rm -f media-readarr`. With no
    orphan, and tdarr, its profile off, running stranded: all four named,
    and heal exits 0, as before.
  - The orphan, run live on 2026-10-17 against Docker 29.8.2 and Compose
    5.6.0, on a copy of the tree with the contract's `media.env`, its
    `DATA_ROOT`, `CONFIG_ROOT` and `BACKUP_DEST` pointed at scratch and a
    test override added to `COMPOSE_FILE`: a
    stand-in gluetun, Alpine 3.24.2 under gluetun's service and container
    name, with its published ports left off, this host having no
    `VM_MEDIA_HOST`; two members, qBittorrent 5.2.4 and Prowlarr 2.6.5,
    from Docker Hub's copies of the pinned images, with the same index
    digests as GHCR's, under the stack's definitions, their container names
    and the external networks renamed for the test; and an orphan joined to
    gluetun's namespace, made by Compose under the project `media` as a
    service, readarr, that no stack file declares. A plain `docker restart
    media-gluetun` gave gluetun a new namespace and left all three in the
    old one, with loopback alone. `heal.sh` as it was before the change
    named the three, asked
    Compose to recreate "readarr qbittorrent prowlarr", was refused, "no
    such service: readarr", and exited 1, with nothing recreated: the same
    containers, still with no network. The changed one, on that state,
    named the orphan and its service, recreated qbittorrent and prowlarr
    into gluetun's new namespace, where both were healthy and answered 200
    at gluetun's address on the apps network, then said the orphan was
    left with no network, gave `docker rm -f` with its name, and exited 1.
    Compose's warning that the project has an orphan container stopped
    nothing. A second run recreated nothing and failed the same way; with
    the orphan removed by the command it named, heal exited 0 with nothing
    to do.
  - `smoke.sh`'s IPv6 check, cut from the script and run with `LAN_IF`
    ens18, which this host lacks: before, "ens18 has no IPv6 address, so
    this VM sends nothing over IPv6", a pass; now a failure naming the
    missing interface. eth0 and lo pass as before, with no IPv6 address on
    a kernel booted without it; the `ff02::1` branch was not run.
  - docs/01-proxmox.md section 1's address in the guest, the gateway's
    contract in section 4, docs/02-install.md section 2 and the README, the
    VMs' three addresses, the item cited in section 8 and `.env.example`'s
    peers: read, not run.
  - `validate.sh` with the contract's `media.env`, the `homarr` profile off
    and on: 17 OK and no FAIL each; with `<use>` in a declared SVG it
    failed naming it, and with the plain SVG it passed, "an SVG of 425
    bytes". ShellCheck 0.11.0, run with `-x`, found nothing at warning
    level in `homarr.sh`, `heal.sh` and `smoke.sh`, and at every level the
    same 17 notes as before the change (14 SC2015, 1 SC2016, 1 SC2153, 1
    SC2329);
    `bash -n` passed on each.
  - A review of these fixes found that a refusal named the elements in
    DOMPurify's lower case, `<foreignobject>`, which a search of a file
    that says `<foreignObject>` does not find. `homarr.sh` now counts each
    element as the file spells it and compares the names in lower case, as
    DOMPurify does. Run again on copies before and after: `--expected` on
    the ten SVGs and the JPEG differed only in the `<foreignObject>` file's
    line, and the converge and `--check` only in the lines naming
    `<foreignObject>`; a file spelling `<lineargradient>`, served as
    `<linearGradient>`, was not reported lost, before or after, and its
    lost `<clipPath>` was named so, not `<clippath>`.
- Homarr v2.6.0, on 2026-10-17 (section 5's rows for its pin, its
  declaration and its assistant; section 7, items 17, 19, 21 and 25):
  - Read: GHCR answered its index, `sha256:1e077fc7...`, `latest` at the
    same digest, amd64 and arm64, and refused its blobs; the amd64 manifest
    has 14 layers, one more than v2.4.0's, on the same `alpine:3.24.2`. The
    tag's source, cloned from GitHub, at a25fadb18 against cd126e8df: 52
    commits and 474 files, 36 of them translations.
    - One migration, `0049_add_api_key_oauth_provenance`, four nullable
      columns on `apiKey` (50 in all). The seed adds the assistant's
      configuration, on, with Homarr's own provider, at every start that
      finds none (`seedAssistantConfigurationAsync`); the search engines'
      seed is unchanged.
    - Of the 55 procedures `homarr.sh` called, the routers of `apiKeys`,
      `app`, `board`, `integration`, `invite`, `onboard`, `serverSettings`
      and `user` changed: `apiKeys.getAll` returns each key's OAuth client
      as well, `user.initUser` moves the onboarding off `user` in its own
      transaction and refuses a second first administrator, a board setting
      saved through `saveSettings` is now validated as through
      `saveBoardSettings`, and the rest is tool descriptions for MCP and
      lookups by set; `group`, `media`, `searchEngine` and `cronJobs` are
      unchanged. Three procedures are new, `apiKeys.getOwnOAuth` and
      `revokeOwnOAuth`, for a signed-in user's own OAuth keys, and
      `widget.releases.getServiceVersions`, a public procedure behind the
      widgets' integration check, so 88 public procedures where there were
      87.
    - Unchanged, file for file: `scripts/entrypoint.sh`,
      `packages/redis/redis.conf`, `packages/server-settings`,
      `packages/validation/src/media.ts`, the uploaded-image route,
      `packages/api/src/middlewares/integration.ts`,
      `packages/auth/permissions/integration-permissions.ts`,
      `packages/auth/callbacks.ts`, `adapter.ts` and `api-key/`,
      `router/invite/checks.ts`, `packages/docker/src/singleton.ts`,
      `scaled-board-canvas.tsx`, the cards' inset in
      `section-grid.module.css` (L71), the `/.well-known` rewrites, and
      under `apps/nextjs/src/app/api` the tRPC, auth, onboarding, health and
      OpenAPI routes. `[locale]/layout.tsx` moved only its font's import
      back, the custom CSS's `<style>` where it was; `notebook.tsx` lost
      v2.4.0's image attribute for a snapshot's replay, its extensions now
      L154-230. `packages/auth/events.ts` reads a groups claim given as one
      string as a list of one, which Authentik never sends; `session.ts`
      refuses an expired session on the websocket.
    - `run.sh` now makes a secret at each start, which nginx adds to every
      request with the client's address, and checks nginx's configuration
      before starting it; `HOMARR_TRUSTED_PROXIES` names the proxies whose
      forwarded address nginx believes, none unset. Next.js uses the address
      for MCP's limits and the custom widgets' anonymous budget alone.
    - MCP's OAuth: registration still takes no session, five a minute per
      address and fifty in all; authorize sends a signed-in browser to a
      consent page of Homarr's own, `/auth/mcp`, which posts the decision
      back from the same origin; the token is an API key of that user's,
      with its client recorded.
    - The integrations used here: Jellyfin's latest media now shows a
      series once for several new episodes, asking Jellyfin for the series
      (`GET /Items/{itemId}?userId=`, `@jellyfin/sdk` 0.13.0, which Jellyfin
      serves: `UserLibraryController.cs` L82-85 at v12.2); Seerr's request
      list names smaller TMDB images; Prowlarr's test of every indexer is a
      POST now; and each \*arr gains its version, read from
      `/api/vN/system/status` with its key. Their connection tests are
      unchanged.
    - v2.4.1 removed the board playground, `ENABLE_BOARD_DEBUG` and the
      snapshot download; nothing at v2.6.0 reads the switch. `bun.lock`
      moves no version, adding `@tabler/icons-sprite` and dropping
      `@types/css-tree`. The release notes name no breaking change; v2.5.1's
      fix keeps an integration's credentials out of the error messages
      Homarr shows.
  - Stand-ins for v2.4.0 and v2.6.0, built from their tags as on
    2026-10-11 but outside BuildKit: the tag's build on `node:24.18.0` in a
    container whose tree was a scratch directory, Bun 1.4.2 from npm, its
    cache shared by the two builds, better-sqlite3's binding the prebuilt
    one its install script fetched (dated 15 June), in 6 and 4 minutes;
    then the runner's layout on `node:24.18.0-slim` with the legacy
    builder: nginx 1.28.0 and `envsubst` from `nginx:1.28.0-bookworm`,
    Redis 8.2.10 from `redis:8.2.10-bookworm`, OpenSSL 3.0.20 from
    `node:24.18.0`, busybox 1.37.0's static musl build as `wget` and `sh`,
    and `su-exec` v0.3 built from its source; v2.6.0's with
    `scripts/trusted-proxies.mjs` as its Dockerfile copies it.
  - The runs: the stack's `homarr` service from copies of this tree, HEAD's
    for v2.4.0 and the changed one for v2.6.0, with the image, container,
    project and network names changed for the test and `NODE_EXTRA_CA_CERTS`
    given the test CA by an override; the contract's `media.env` with
    `COMPOSE_PROFILES=homarr`, `VM_MEDIA_HOST` 127.0.0.1, `PI_LAN_IP` the
    test `media_ingress` bridge's address, where a stand-in served
    Authentik's discovery document for `homarr` under that CA, and
    `JELLYFIN_API_KEY` empty, so Jellyfin's integration waited; the two
    networks made as `host-prep.sh` makes them; one stand-in on `media_apps`
    answering as Sonarr, Radarr, Prowlarr and qBittorrent, each checking
    its key.
  - v2.4.0 with HEAD's `homarr.sh`: from an empty `CONFIG_ROOT/homarr`, a
    converge bootstrapped and set every part in 25 seconds; a second set
    nothing, logical dumps either side the same, 554 lines, and `--check`
    passed, 22 OK. Sessions written for alice, in `jellyfin-users`, bob, in
    `gateway-admins`, and carol, in neither: alice read the media board and
    Sonarr through the calendar's query and got 403 from qBittorrent,
    Prowlarr and a pause; bob read both boards and paused; carol and a
    caller with no session got nothing, the pause 401.
  - That database taken over as `make update` takes it: `--bootstrap` did
    nothing in 0.5 seconds, and Compose recreated Homarr on v2.6.0, healthy
    in 7 seconds, `nginx -t` passing as `PUID`. A full dump before and
    after its first start differed in the migration's row, `apiKey`'s four
    columns, NULL for the converge key, and the assistant's configuration,
    on with `https://homarr.dev/api/ai/v1` and `homarr/model`: nothing
    else, sessions included. HEAD's `--check` passed it, 22 OK; this tree's
    failed, "the assistant is on, asking the provider homarr at
    https://homarr.dev/api/ai/v1". A converge turned the assistant off and
    set nothing else; a second set nothing, dumps either side the same, 561
    lines; `--check` passed, 23 OK, and again after a restart, the
    assistant still off. alice, bob, carol and no session got what they got
    on v2.4.0, call for call, and from `getServiceVersions` alice read
    Sonarr's and Radarr's versions and got 403 for Prowlarr's, bob read all
    three, and carol and no session got 403.
  - The way back: v2.4.0, started again on that database, was healthy,
    found nothing to migrate, passed HEAD's `--check`, and answered the
    sessions as before.
  - v2.6.0 from an empty `CONFIG_ROOT/homarr` and an empty key: the one-off
    held `172.30.2.75` and published nothing while the published port
    refused connections, and the converge set every part, the assistant
    off among them, in 28 seconds. Compose's healthcheck passed under the
    four capabilities, every process as `PUID`. A second converge set
    nothing, dumps the same, 556 lines; `--check` passed, 23 OK and the
    Jellyfin key's skip.
  - The banner: the sign-in page and alice's and bob's boards held
    `custom.css` byte for byte, 9,643 characters, then the 154-character
    rule naming the uploaded image, whose address, asked with no session,
    served the file's 55,311 bytes as `image/jpeg`, `Cache-Control:
    private, no-cache`, with an ETag. In Chromium 141 through Playwright,
    the media board at 390 x 844, 1280 x 800, 1920 x 1080, 844 x 390 and
    2560 x 1440 and the admin board at the first three drew it 136.5, 208,
    237.5, 103 and 317.5 pixels high, its border aside, as on 2026-10-11,
    its edges on the cards' (x 20 to 1260 at 1280 wide, 10 to 380 at 390)
    and its corners the widget cards'; alice's `/boards/admin` said "Board
    not found".
  - Drift, each made through Homarr's API, named by `--check`, put back by
    a converge, and `--check` passing after, 29 cases: the media board
    public; a permission on `everyone`; `modify` for `jellyfin-users`; an
    item moved, one deleted, one added; an item's option; the cost
    notebook rewritten; custom CSS on a board; a layout added; an
    integration's URL; an integration deleted; `full` on qBittorrent; a
    user's own permission; an extra API key, group, board, app and search
    engine; a home board; the groups' order; analytics on; the app name and
    custom CSS; `noIndex` off; `enableStatusByDefault` on, which v2.6.0 now
    validates as a board setting; `ping` off and the icon updater
    rescheduled; the assistant's configuration deleted and Homarr
    restarted, which seeded it on again; the header image deleted; and a
    second copy of it uploaded. The stats entry hidden in earlier runs was
    not, the stats profile being off.
  - MCP's OAuth with bob's session, through nginx: registration 201 with
    no session; authorize 303 to `/auth/mcp?pending=...`, not to the
    redirect; the consent page named the client and its redirect, and
    approving it gave 303 to the redirect with a code; the token 200, and
    the key alone read bob's boards. `--check` named it as bob's key, and a
    converge removed it. Denying gave the redirect `error=access_denied`.
  - From a container on `media_apps`, straight to 3000, with no session: no
    board from `board.getPublicBoards`, no app from `app.byIds` and 404
    from `app.byId`, the branding and the integration kinds, 409 from the
    onboarding claim, the OpenAPI document, 401 from a board's REST
    settings, from `assistant.getAvailability` and from
    `apiKeys.getOwnOAuth`, and MCP's registration 201 five times, then 429.
  - With `HOMARR_API_KEY` emptied, a converge reset the account's password
    through v2.6.0's own CLI on the one-off and made a new key in 21
    seconds; the old one got 401, and `--check` passed.
  - With `CONFIG_ROOT/homarr` as `host-prep.sh` makes it, PUID's at 0750,
    each capability dropped in turn stopped v2.6.0 where v2.3.0's stopped:
    the chown of `/appdata`, a `mkdir` in it, `setgroups`, `setuid`.
    Read-only, or with `--user`, the entrypoint's `mkdir` of Next.js's
    cache failed. With all four it was healthy.
  - Not run: the image itself, Alpine's nginx, Redis, busybox and musl
    among it (section 7, item 17); a sign-in through Authentik, or through
    a stand-in provider, `packages/auth` changing only as above; the
    assistant's chat, which nothing here offers.
  - `validate.sh` with the contract's `media.env`, on the tree with both
    of the day's moves, the `homarr` profile off and on: 17 OK and no FAIL
    each; with `ENABLE_BOARD_DEBUG: "true"` it failed naming it.
    `homarr.sh --expected`'s output was the same, byte for byte, before and
    after. ShellCheck 0.11.0, run with `-x` on every script, found nothing
    at warning level, and at every level the same 32 findings as before (15
    SC2015, 13 SC2016, 2 SC2094, 1 SC2153, 1 SC2329); `bash -n` passed on
    `homarr.sh`, `validate.sh` and `backup.sh`. `check-tags.sh`:
    `ghcr.io/homarr-labs/homarr:v2.6.0 current`.
- Tdarr 3.01.00, on 2026-10-17 (section 5's rows for its pin and `auth`;
  section 7, items 2 and 4):
  - Read: GHCR lists 2.96.01, 3.00.00 and 3.01.00 after 2.95.01, and
    3.01.00 is `latest`, its index `sha256:5b3b8d4e54f4...`, amd64 and
    arm64; Docker Hub's 2.96.01, 3.00.00 and 3.01.00 carry GHCR's index
    digests. No release notes were within reach: GitHub's releases stop at
    v1, and the test network refused Tdarr's own sites and `api.tdarr.io`.
    Upstream's issue #1387 says v3, released 2026-10-10, has the Rust system
    as its default and NodeJS deprecated, and a third party quotes 3.00.00's
    note that authentication is on by default for new installs, existing
    ones unchanged. 2.96.01's and 3.00.00's image configurations, read from
    the mirror, have 15 layers each: 2.96.01's build tests with
    `TDARR_ENGINE` emptied, as 2.95.01's does, and 3.00.00's sets no engine
    and lacks 3.01.00's group 0 step.
  - The images, 2.95.01 against 3.01.00: the same entrypoint, ports,
    environment and labels but the version, revision and date; the same
    nine base layers, `jellyfin-ffmpeg7` 7.1.4-3 and `HandBrakeCLI` 1.10.2
    the same binaries by SHA-256; 15 layers to 16, the new step making
    `/app`, `/home/Tdarr`, `/logs`, `/temp` and `/run` writable by group 0
    for a start as another user. 2.95.01 carried both servers, NodeJS's 559
    modules beside `Tdarr_Server_Rust`; 3.01.00 the Rust one alone, its
    `srcug` 24 files. That binary is not stripped: 1,645 functions in 46
    modules against 2.95.01's 1,659 in 45, `create_seeded_api_key` in
    both, and a new `local_node_api_key` that writes a key into the
    internal node's configuration, as its messages say; local passwords
    are bcrypt. The init scripts gained a branch for a start as a user
    other than root, `01-setup-perms` now chowns the directories of
    `node_modules` too, `03-setup-ffmpeg` installs no FFmpeg without root,
    and each service applies `UMASK` itself; the node's wait while the
    internal node is off is unchanged.
  - Run under `stacks/automation.yaml` as it stands but for the names of
    its image, container and network, Docker Hub's copies pulled through
    mirror.gcr.io by GHCR's digests. 2.95.01 here started NodeJS, as its
    launcher could not ask `api.tdarr.io` for its engine, and Rust with
    `TDARR_ENGINE=rust` as a test override, as a rollout may have started
    it on the VM.
    - 3.01.00 fresh: Rust; it logged `Created seeded API key` and `Created
      "admin" user with seeded API key as password`. `smoke.sh`'s check
      held, anonymous 401 and the key 200; a wrong key got 401; `admin`
      signed in with the key; a first registration got 403; the internal
      node registered. The server and node ran as 2000 with no capability
      and umask 0002, PID 1 with Docker's defaults less `NET_RAW`
      (`a80405fb`); a packet socket and a raw ICMP socket were refused,
      as root and as `abc`; Tdarr listened on 8265 and 8266 alone, beside
      Docker's resolver on 127.0.0.11. With `UMASK=022` both ran at 0022.
    - Over each 2.95.01 tree, where `admin` had changed its password,
      `verboseLogs` had been turned on and a library added: `Seeded API key
      already exists`, one user and one key in its database, the changed
      password signed in and the key did not, the key still opened the API,
      the setting and the library held, a registration got 403, and the
      internal node registered.
    - The way back: 2.95.01, on NodeJS, started on the tree 3.01.00 had
      run on and answered the same.
    - Without the stack's environment, 3.01.00 wrote `"auth": true`, where
      2.95.01 wrote false, refused the API 401, and took a first
      registration, 201 with a token; a second got 403.
  - Not run: a transcode, a GPU, the plugin repository's download, which
    the test network's certificate refused, and `api.tdarr.io`; what the
    closed server changed beyond its symbols, strings and behaviour here.
  - `validate.sh` passed on the same tree, as above, and `check-tags.sh`
    read `ghcr.io/haveagitgat/tdarr:3.01.00 current`; qBittorrent stayed
    `?`, as GHCR's blob host refuses the configs that date its candidates.
- The Dozzle agent of 2026-10-17 (section 5's three rows on it), each part
  run on the test host from this tree's own files, Dozzle v11.3.2 at both
  ends, docker-socket-proxy v0.5.0's HAProxy 3.4.2 under the agent:
  - What the agent asks of Docker, through a proxy that logged every
    request while a hub listed, streamed, charted and inspected its
    containers: `HEAD /_ping`, `GET /version`, `/info`, `/events`,
    `/containers/json` with `all` and `size`, a container's `json` with and
    without `size`, its `logs` with `follow`, `since`, `until`, `tail` and
    `timestamps`, its `stats` streamed, and `GET /system/df`, which the
    policy refuses and the agent logs at Debug.
  - The policy, through its socket: those reads 200, and a stop, restart,
    exec, attach, attach over websocket, archive, export, top, changes,
    delete, archive upload, image list, pull, image, container, build-cache
    and volume prune, disk usage, network and volume list, an exec's
    inspect, an escaped path, dot-dot paths, a doubled slash, a trailing
    slash and the version or path in capitals 403, and a fragment in the
    request line 400.
  - A hub with actions and the shell on, holding the pair: stop, restart
    and remove answered 500, carrying the proxy's 403, and an update
    reported its pull refused; the container kept running, started when it
    had been.
  - With inspect refused as well, the agent logged an error on every
    container event and showed no health, ports or mounts, so inspect
    stays.
  - The pair, made by `openssl` as the gateway's `dozzle-pair.sh` makes it:
    the agent answered a hub and `agent-test` holding it; a client holding
    no certificate got "certificate required", one holding another pair
    "unknown ca", and `agent-test` with the image's own pair or another was
    refused. `/dozzle healthcheck`, exec form, with `DOZZLE_CERT` and
    `DOZZLE_KEY` naming the bound files, passed.
  - `stacks/logs.yaml` up from `compose.yaml` with an override renaming
    `media_ingress` and adding a host ID, since the test host's hub saw the
    same Docker: both containers up, the agent healthy, the label the 488
    characters of the certificate. Agent 16 MiB, proxy 18 MiB.
  - `host-prep.sh`'s writer: root's directory 0700, certificate 0644, key
    0600, the key matching the certificate; a second run wrote nothing; a
    key set to 0644 was put back; an empty pair removed both.
  - `smoke.sh`'s new block against them: the policy as started, each
    allowed and refused request, the files and the agent serving `.env`'s
    pair and refusing a bare client, all passing; it failed a policy edited
    in the checkout since the start, a key at 0644, a `.env` holding
    another pair than the files and the agent, an agent on the image's own
    pair, and a proxy running a policy that allows every read (archive,
    export, images, disk usage, networks, volumes and an escaped path each
    answered 200). A TCP connection to 7007 opened and closed, as Uptime
    Kuma's port monitor makes, left nothing in the agent's log.
  - `validate.sh` with the contract's `media.env`, `logs` off and on with a
    pair: 17 OK and no FAIL each. Nineteen crafted breakages each failed
    with its own message: the pair missing, mismatched or not base64, a
    `DOZZLE_KEY_PEM` in the agent's environment, a pair bind without
    `create_host_path: false`, the agent on `media_direct` too, the proxy
    on a network, a policy allowing POST, a `#` and `\r` before its deny,
    Docker's socket or `/run` mounted by Jellystat, the agent publishing
    7008, another healthcheck, no `cap_drop`, a stale label, upstream's
    template, the socket volume shared with Jellystat, another command and
    another `DOCKER_HOST`. ShellCheck 0.11.0 found nothing at warning level
    in the four scripts changed, and the same 17 notes in `smoke.sh` as
    before.
  - A second reading, by a reviewer who wrote none of it, found the
    shell-off claim untrue at the gateway, whose `validate.sh` then
    checked only that the key was set; it now fails anything but
    `"false"`. Here it found the expiry message unreachable, the handshake
    failing an expired pair first, so the pair's dates are now tested
    before it, a pair valid only from tomorrow failing too; webhooks said
    to reach nothing, where Dozzle sends them to any private address, so
    Homarr and Jellystat beside the agent; the release reason overstated,
    Dozzle only marking another release outdated; and the logs' widening
    to whoever reaches the gateway's Dozzle unrecorded. Item 41, the rows
    and docs/04-security.md now say each. `validate.sh` with `logs` on: a
    pair expired ten days failed "expired on", one valid from tomorrow
    "valid only from", and the test pair passed, 17 OK and no FAIL.
  - The gateway's second review found its Dozzle's proxy, like the
    agent's, at `maxconn 64`. Dozzle holds a stats stream for each running
    container for six hours after a page asks, and a log stream for each
    container of every host or stack page open. With 27 containers running,
    the gateway's proxy was full at the second host page, a new ping timing
    out and Dozzle's health check failing; at upstream's 4000, six pages,
    about 190 connections, left the ping answering in a millisecond. The
    agent uses the same client, so its proxy takes 4000 as well.
    `validate.sh` with 64 failed "line 4 of its directives is
    'maxconn 64'", and the tree passed, 17 OK and no FAIL, `logs` off and
    on. Item 41 and docs/04-security.md now count root on the Pi among who
    reaches the gateway's Dozzle, the Pi's own traffic to its port dropped.
  - Not run: the agent on the VM, Proxmox's firewall around 7007, the
    gateway's Dozzle on the Pi dialling it, and its `make smoke`.
- gluetun's key as a file, 2026-10-17 (section 5's row on it), each part run
  on the test host from this tree's own files, Compose v5.6.0, and gluetun
  v3.41.3 from Docker Hub, whose index digest,
  `sha256:fa19cc76b2af13d57a8d3dc3066f2ada061b1c761b8aecf989b3877c0486e027`,
  is GHCR's, whose blob host refused the pull here:
  - gluetun, on `VPN_SERVICE_PROVIDER=custom` and a test endpoint: with the
    key in the bound file alone, its settings showed that key's ends, the
    rest masked; with another key in its environment as well, still the
    file's; with neither, it stopped, "private key is not set". Inspect
    showed the bound path, read-only, and the key in no variable; the
    image's own `WIREGUARD_PRIVATE_KEY`, empty, is always listed.
  - Compose: a secret it injects from its environment stayed out of
    inspect, but a changed value left the container as it was, as a changed
    file does. A recreate of gluetun alone left its member in the old
    namespace; the plain up after it recreated the member into the new one.
  - `host-prep.sh`'s writer: the key and a newline, root's, 0600; a second
    run wrote nothing; a mode put back kept the date; a new key, a link in
    its place and a file of another owner were each replaced; spaces round
    the key changed nothing; no key removed the file.
  - The stack step's lines, against a stand-in gluetun and member: nothing
    while the key was older than gluetun; with a newer key, gluetun was
    recreated and read it, and the member followed into its namespace;
    nothing on a second pass, and nothing of their own while daemon.json's
    recreate was due. Without the file, Compose refused: "bind source path
    does not exist", and `make up` stopped before Compose, naming
    `make reload`.
  - `smoke.sh`'s new block: passed as meant, gluetun's empty variable beside
    it; failed a key at 0644, another key in the file, the key in another
    container's environment, a key under its name, a key newer than gluetun,
    and no file.
  - `validate.sh` with the contract's `media.env`, `logs` off and on: 17 OK
    and no FAIL. Nine crafted breakages each failed with its own message:
    the key back in gluetun's environment, `WIREGUARD_PRIVATE_KEY_SECRETFILE`
    gone, the bind writable, without `create_host_path: false`, or gone,
    Jellystat binding `/etc/selfhost-media` or `/etc`, or taking gluetun's
    mounts, and Homarr given the key as another variable. ShellCheck 0.11.0
    found what it found before in the four scripts changed.
  - Not run: a tunnel up on the key, which needs the provider's account, and
    any of it on the VM.
- The Dozzle agent at v11.3.4, on 2026-10-22 (section 5's three rows on
  it), the release the gateway's hub moves to as well:
  - Read: Docker Hub lists v11.3.3, of 2026-10-19, and v11.3.4, of
    2026-10-20, after v11.3.2, and nothing newer; v11.3.4 is `latest`, its
    index `sha256:8796ae7e1ecb...`, amd64, arm64 and arm. The source,
    cloned from GitHub, v11.3.2..v11.3.4: 36 commits. The agent's one
    change is #5442: it logs each action, update, prune, exec and attach a
    hub asks of it, at Warn with the error when it fails and at Info
    otherwise, with the hub's address and the SHA-256 of the certificate it
    presented (`internal/container/agent/audit.go`), and warns at start when
    it falls back to the pair built into its image
    (`internal/cli/agent_command.go`). Unchanged: the Docker client, the
    `agentcerts` package, `client.go`, the RPC definitions, the healthcheck,
    the arguments, the Dockerfile, the webhook dispatcher, `HostCard.vue`,
    the stats collector and `store_refresh.go`; the modules move chi alone,
    v5.3.2 to v5.5.0, and Go 1.27.2 to 1.27.3, the moby client v0.6.2, its
    API v1.56.1 and gRPC v1.84.0 staying. The hub's own changes are the
    gateway's: a daily or weekly prune in `dozzle.yml`, run only in server
    mode with actions on; an empty host in a path no longer stopping the hub
    (#5453); MCP's protocol of 2026-07-28.
  - Run on the test host, v11.3.2 and v11.3.4 in turn, each from this
    tree's `stacks/logs.yaml` with its names changed for the test,
    docker-socket-proxy v0.5.0 running `config/static/socket-proxy/
    dozzle-agent.cfg`, and a hub of the same release holding the pair. The
    proxy logged the same requests from both while the hub listed,
    streamed, searched, charted, downloaded and inspected a container:
    `HEAD /_ping`, `GET /version`, `/info`, `/containers/json` with `all`
    and with `size`, a container's `json` with and without `size`, its
    `logs` with `follow`, `since`, `tail` and `timestamps`, with `since` and
    `until`, and with `tail`, and its `stats` streamed, all 200, and
    `GET /system/df` 403; the events stream stayed open throughout, as the
    hub's container events show.
  - With the hub's actions and shell on, on both: stop, restart, remove and
    start answered 500, carrying the proxy's 403, an update reported its
    pull refused, a prune failed at `POST /containers/prune`, and exec and
    attach were refused at their POST; the container kept running and never
    restarted. v11.3.4 logged each in its audit lines with the pair's
    fingerprint, `bf6bce43...`; v11.3.2 logged none.
  - v11.3.4 as `stacks/logs.yaml` has it: healthy in about 8 seconds, the
    healthcheck's exec 0, read-only with every capability dropped; the
    proxy ran the policy file as it stands, and the probe's 8 reads got 200
    and its 13 refusals 403. A client with no certificate got "certificate
    required", the pair TLS 1.3 over h2, and another pair "unknown ca"; a
    hub holding another pair logged "agent certificate is not trusted by
    this dozzle", and a hub with actions and shell off, as the gateway's,
    got 404 for stop, restart, prune and exec. Idle, the agent held 13.3
    MiB, as v11.3.2's did. Without the pair's files, v11.3.4 warned that it
    was using the built-in certificate.
  - The policy file changed in its comments alone, but `make smoke`
    compares the policy the proxy started with to the file byte for byte,
    so after the pull the proxy wants `docker compose up -d
    --force-recreate dozzle-socket-proxy` (docs/05-operations.md).
  - Not run: the agent on the VM, and the gateway's Dozzle on the Pi
    dialling it.
- Alpine 3.24.3, on 2026-10-22 (`config-render` in `stacks/automation.yaml`
  and `smoke.sh`'s probe):
  - Read: Docker Hub's `alpine:3.24.3`, of 2026-10-21, its index
    `sha256:1b7232cda4ca...`, six platforms, ppc64le and riscv64 not yet
    pushed, and its amd64 manifest, `sha256:c26612752c78...`, the one
    `3.24` and `latest` name. aports v3.24.2..v3.24.3, 229 commits; the
    image's packages move in five: OpenSSL 3.5.8 to 3.5.9, for ten CVEs;
    musl 1.2.6-r2 to r3, for CVE-2026-107891 in `regcomp`; zlib 1.3.2-r0
    to r1, for CVE-2026-85091 in `gzwrite`; the CA bundle 20260909 to
    20261020, which drops three of eMudhra's emSign roots and adds none;
    and `alpine-release`. BusyBox is the same.
  - Run, 3.24.2 against 3.24.3: `config-render` from this tree, with the
    contract's profiles and with every profile on, rendered the same files
    byte for byte; `smoke.sh`'s probe commands, `wget`, `nc -z`, `nslookup`,
    a Redis `PING`, an open port and a refused one, answered the same five
    times each; HTTPS verified on both.
  - Not run: the probes on the VM's own networks.
- qBittorrent 5.3.0, on 2026-10-22 (section 5's rows for its account, its
  binding and the seeding):
  - Read: upstream's 5.3.0, `release-5.3.0` at 9213075dd5, of 2026-10-19,
    386 commits on a branch of its own beside 5.2.4's; linuxserver's
    `5.3.0`, the build `5.3.0_v2.1.2-ls484` of 2026-10-20, its index
    `sha256:e887804fa9de...`, amd64 and arm64, GHCR's, Docker Hub's and
    `latest` alike, on Alpine 3.24.2 as 5.2.4's: libtorrent 2.1.2 where
    5.2.4's had 2.0.15, Qt 6.12.0, Boost 1.92.0, OpenSSL 4.0.3. Its WebAPI
    is 2.16.2, for 2.15.1.
    - The WebUI's settings move from `[Preferences]`' `WebUI\` keys to a
      `[WebUI]` section as 5.3.0 starts on a file whose migration is below
      11, over what `[WebUI]` holds, and are read there alone
      (`src/app/upgrade.cpp`, `migrateWebUISettings`; the migration goes
      from 8 to 12); UPnP is `[Network]`'s `PortForwardingEnabled`.
    - Share limits are matched as any, the default, or as all, for the
      global limits, a category and a torrent (`ShareLimitsMode`);
      `torrents/setShareLimits` needs the mode now, and `torrents/add`
      ignores `skip_checking`.
    - Fifteen web sessions at most, the least recently used dropped; a
      forwarded address believed only as far as the nearest hop not vouched
      for (`resolveForwardedClientAddress`); the cross-site check takes a
      browser's `Sec-Fetch-Site`, passing `same-origin` and `none`, before
      `Origin` and `Referer`.
    - The clients: the \*arrs and Bookshelf call `setShareLimits` only below
      WebAPI 2.8.1, sending their limits with the add; Decluttarr never
      calls it; go-qbittorrent, autobrr's, signs in again on a 403, as the
      \*arrs and Decluttarr do when a session is dropped.
  - Run on Docker Hub's copies, at GHCR's digests, under `stacks/vpn.yaml`
    with its names changed for the test and a stand-in for gluetun whose
    interface is `wg0`:
    - HEAD's `seed.sh` seeded `[Preferences]`, and 5.3.0 moved the keys to
      `[WebUI]` as it started; HEAD's `--check` then failed naming all five,
      and its converge wrote `[Preferences]` keys 5.3.0 ignores: the new
      password got 401 and the old 204.
    - This tree's `seed.sh`, from nothing: `[WebUI]`, which 5.3.0 read,
      bound to `wg0`, no UPnP, the Pi its proxy, matched as any; `--check`
      passed before and after its start, and a converge of a changed
      password and of a static port each took.
    - 5.2.4's configuration with four torrents taken over: the keys moved,
      the check passed, and each torrent's state, category, limit and
      private flag held.
    - The seeding check: two public torrents with a time limit beside the
      global ratio of 0, one matched as all and one in a category matched
      as all, seeded on; HEAD's check passed them and this tree's failed
      both; a global match as all failed, and a converge put it back to any.
    - Sixteen web sign-ins: the first was dropped, 403, the rest 200, and
      the API key 200 throughout.
    - The way back: 5.2.4 on the moved file started without the account,
      logging a temporary password, the key 403 and the password 401; its
      ten torrents came back, those with libtorrent 2.1.2's resume data
      among them, and 5.3.0 again was as before.
    - gluetun's hook set the port in 85 ms and a wrong key was refused;
      `smoke.sh`'s qBittorrent block passed; an \*arr's add, signed in by
      cookie, kept its ratio 2 and time 4320; `setShareLimits` without the
      mode answered 400; `setup.sh` adopted the key from either layout.
  - Not run: a tunnel, a real tracker and the \*arrs themselves.
- autobrr v1.89.0, on 2026-10-22 (section 5's autobrr row; section 7,
  items 4 and 8):
  - Read: GHCR's v1.89.0, of 2026-10-21, at aae51db48, `latest` at the
    same index, `sha256:60efc357e185...`, 15 platforms with linux/amd64;
    Docker Hub holds no copy. Its 21 commits after v1.88.0, from the log,
    GitHub's release page not read: a cobra command line whose root runs
    `serve`, keeping `--config`, so the image's `autobrr --config /config`
    is the same (`ci.Dockerfile` unchanged, on `alpine:3.24`); one SQLite
    migration, 100, adding an action's ratio group; the server's listening
    and shutdown reworked; `seed.go` in one transaction. Unchanged:
    go-qbittorrent v1.19.0, which signs in again on a 403,
    `run_qbittorrent.go`, `config.go`, the API's service and routes, the
    health check, the Torznab definition, authentication and the filter's
    fields.
  - Built from both tags with Go 1.27.3 and the CI's flags, a placeholder
    for the web UI, onto `curlimages/curl:8.23.0`, Alpine 3.24.2, since
    GHCR's image would not pull, and run as the stack's `autobrr` runs, as
    2000 with no capability and `no-new-privileges`:
    - v1.88.0, set up through its API with what the seeding check reads:
      the BeyondHD IRC indexer, a Torznab indexer and feed, a filter, and
      actions of 0.5, of none and to Sonarr; the check failed four and
      noted Sonarr's.
    - v1.89.0 over that database: a backup, migration 100, healthy in 9
      seconds, and every answer the check reads the same, so its verdicts;
      with the ratio raised to 2.0 it passed, and back, it failed the same.
    - The way back: v1.88.0 refused the migrated database, "applied
      migration number on db cannot be greater than the defined migration
      list", and restarted on it.
    - A fresh v1.89.0: onboarding 204, then 503; a key it was given was
      stored as one of its own, 32 hex, the given one 401 and the stored
      one 200; `/api/config` `0.0.0.0`, 7474 and update checks off.
  - Not run: GHCR's image, the web UI, IRC and a real tracker.
- Homarr v2.7.0, on 2026-10-22 (section 5's rows for its pin, its group
  permission and its DNS cache; section 7, items 17, 19 and 25), read and
  not run:
  - GHCR answered its index, `sha256:f532ce7cb2a3...`, `latest` at the same
    digest, amd64 and arm64, and refused its blobs; Docker Hub holds no
    copy, `homarrlabs/homarr` not existing and `ajnart/homarr`, Homarr 1's,
    having no such tag. The amd64 manifest has 14 layers, the first
    `alpine:3.24.2`'s, `sha256:e2de96513ba9...`; whether the packages the
    build adds carry 3.24.3's fixes could not be read. The tag's source,
    cloned from GitHub, 18405bfb1 against a25fadb18: 38 commits and 308
    files, 36 of them translations. The release notes name no breaking
    change.
  - Nothing under `packages/db` changed, so no migration. Of the
    procedures `homarr.sh` calls only `integration.update` changed: it
    reuses the stored secrets only for the same URL (#7243), and
    `homarr.sh` sends the key every time. Unchanged, file for file: the
    entrypoint, `run.sh`, `nginx.conf`, the Dockerfile, `redis.conf`,
    `packages/server-settings`, the seed, the routers of `app`, `group`,
    `serverSettings`, `media`, `assistant` and `invite`, and `board.ts`,
    its access check gaining only a helper, the CLI's `reset-password`,
    `packages/validation/src/media.ts`, the uploaded-image route,
    `next.config.ts`, `notebook.tsx`, `scaled-board-canvas.tsx`,
    `section-grid.module.css`, `integration-permissions.ts` and
    `integration-query-permissions.ts`, autobrr's and Jellystat's stats
    providers, and the widgets `homarr.sh` places, but the calendar, which
    gains a `viewMode` option, compact by default, and the downloads
    widget, whose query now asks qBittorrent for its torrents a sorted page
    at a time, with `/transfer/info` beside them. The lockfile moves no
    version, adding `@mantine/schedule` 9.6.0 and `rrule` 2.8.1.
    `homarr.sh --expected` printed the same, byte for byte, before and
    after.
  - #7243: the integration middleware loads only the caller's own grants
    and its groups' (`getCallerPermissionRelationsAsync`), where v2.6.0
    loaded every one (`groupPermissions: true`), as Homarr's other readers
    of them already did; the session's payload is a fixed set of fields;
    the releases widget takes a provider's address only from those who may
    change its board, and the RSS feeds answer only for boards the caller
    may view. #7238 took out the refusal of an app's link with a
    `javascript:` scheme and its sanitising where links are drawn;
    `homarr.sh --expected` holds every app's link to `http` or `https`,
    `--check` names one changed in the UI, and only `homarr-converge` may
    make apps. `icons.detectFavicon` is new, needs `app-create` and returns
    nothing under `NO_EXTERNAL_CONNECTION`. A failed password sign-in logs
    the client's address.
  - #7207 turned the DNS cache on by default again
    (`packages/core/src/infrastructure/dns/env.ts`), the documentation now
    saying to set it false for changing Docker addresses and `extra_hosts`.
    dns-caching 0.2.9, read from npm's package, whose SHA-512 is the
    lockfile's, under Homarr's patch, which only marks it a module:
    it replaces `dns.lookup` and `dns.promises.lookup`, asks `resolve4` and
    `resolve6` first and the native lookup only once they have failed three
    retries, keeps an answer at least `forceMinTtl`, five minutes, and once
    it has expired still serves it whenever DNS fails. #6997's research, in
    Homarr's history, reproduced with the cache on a request failing after
    a service's address changed, and an `extra_hosts` entry overridden.
    Homarr reads the switch at run time, `false` in any case turning the
    cache off and unset leaving it on (`schemas.ts`,
    `emptyStringAsUndefined`); the runner sets neither `CI` nor
    `SKIP_ENV_VALIDATION`, either of which would have the raw string read.
  - Not run: the image, or a stand-in, whose build needs more disk than
    the test host had to spare. The takeover, the converge, the boards, the
    grants' fix and the DNS switch are read, not proven; `make reload` and
    `make smoke` on the VM run them first.
  - `validate.sh` with the contract's `media.env`, `homarr` and `logs` on:
    17 OK and no FAIL; with `ENABLE_DNS_CACHING` unset, or `"true"`, or an
    `ENABLE_DNS_CACHING_FILE` set, it failed naming each, and an
    integration declaring `interact` failed with the new message.
- Seerr v3.5.1, on 2026-10-22 (section 5's row for its pin):
  - Read: GHCR's v3.5.1, of 2026-10-21, `latest` at the same index,
    `sha256:d8fab675b55a...`, amd64 and arm64, Docker Hub's alike. Its
    release notes name one change, Node.js 22.23.4 for CVE-2026-113470,
    which distrusts eMudhra's compromised intermediate certificates, and
    note two advisories for v3.5.0 still awaiting CVEs. Its source against
    v3.5.0's: two commits, the Dockerfile's base,
    `node:22.23.4-alpine3.23` by digest for 22.23.2's, and the version.
    The images, file for file: the application's files the same but for
    the build's ID, its manifests and the chunks naming them,
    `committag.json` and `package.json`'s version; beneath, Alpine 3.23.6
    for 3.23.5, its CA bundle 20260909 for 20260611, `libcrypto3` 3.5.8 for
    3.5.7, and `libatomic` added; Node's own OpenSSL 3.5.9 for 3.5.7, its
    module ABI 127 as before.
  - Run under `stacks/requests.yaml` as it stands but for the names of its
    image, container and networks, on Docker Hub's copy: from an empty
    configuration it made its database and was healthy, as 2000 with no
    capability and `no-new-privileges`, `/api/v1/status` naming 3.5.1 at
    564bfb08 within 7 seconds; every call but the public settings got 401
    with no key, and 403 with its own key, as before a first user exists;
    restarted over its data, it was healthy again.
  - Not run: v3.5.1 over v3.5.0's data, as nothing in the application
    changed and so nothing migrates, the 1.3 GB of v3.5.0's image was more
    than the test host had to spare, and its Docker then stopped for good;
    Jellyfin, setup and the calls Homarr and Janitorr make, run at v3.5.0
    (above).
- The checks of 2026-10-22, on the tree with all six moves: `validate.sh`
  with the contract's `media.env`, 17 OK and no FAIL, and with `homarr`
  and `logs` on and the test pair in `.env`, 17 OK and no FAIL. ShellCheck
  0.11.0, run with `-x` on every script, found nothing at warning level,
  and the same 32 findings as HEAD (15 SC2015, 13 SC2016, 2 SC2094, 1
  SC2153, 1 SC2329); `bash -n` passed on the seven scripts changed.
  `check-tags.sh`: every pin current but qBittorrent's `?`, as GHCR's blob
  host refuses the configurations that date its candidates, 14.3.9 and
  20.04.1, which Docker Hub dates 2022-01-06 and 2021-11-29; its `5.3.0`
  is Docker Hub's of 2026-10-21, at the index above.
- Jellyfin 12.3 and Intro Skipper 12.0.6.0, on 2026-10-23 (section 5's rows
  for Jellyfin and Intro Skipper; docs/05-operations.md):
  - Read, Jellyfin: GHCR's `version-12.3ubu2604`, `12.3ubu2604-ls56` and
    `latest` at one index, `sha256:4212ca390fbc...`, amd64 and arm64, built
    at 00:26 UTC on 2026-10-23; Docker Hub's copy at the same index, pushed
    at 00:47. Upstream's v12.3 was released that day, its version commit of
    23:27 UTC the day before: 13 commits and 23 files against v12.2, its
    notes naming no breaking change. Changed: the HalfTopAndBottom filter in
    `MediaEncoder.cs`, a subtitle whose charset .NET lacks passed on as it
    is, a probe without a frame size, ratings and gains that are not finite
    numbers stored as none, TMDb's ranking, three loggers held to errors in
    `logging.json`, and Microsoft's packages, EF Core 10.0.12 and
    System.Text.Json 10.0.13. Unchanged: the migrations, the API's
    controllers, authentication, `PluginManager.cs` (L755 still
    `LoadManifest`'s comparison), `EncodingOptions.cs` and
    `ServerConfiguration.cs` (L290, `EnableLegacyAuthorization`).
    linuxserver's ls55 to ls56 changed `package_versions.txt` alone:
    `jellyfin-server` and `jellyfin-web` 12.3+ubu2604, the .NET runtime
    10.0.13, and Ubuntu's `ca-certificates` 20260816, `curl`
    8.18.0-1ubuntu2.8, `liblzma5`, systemd's libraries and `tzdata` 2026e;
    `jellyfin-ffmpeg8` is 8.1.3-1 in both.
  - Read, Intro Skipper: its `12.0/` manifest lists 12.0.6.0 for 12.0.0.0,
    stamped 19:18:12 UTC on 2026-10-23, its release's time. The archive from
    the release matched the manifest's MD5, `05c5d373...`; its SHA-256 is
    `28cb2b92...`, it holds `IntroSkipper.dll` alone, and its assemblies
    hash, as `plugin_assemblies` takes them, to `12aabc8a...`, where the same
    method gives 12.0.5.0's pin, `2fc80563...`. Read with dnfile 0.18.0's
    metadata tables, it references Jellyfin's assemblies at 12.2.0.0, where
    12.0.5.0 referenced 12.1.0.0, and EF Core 10.0.11.0; 12.3 ships its own at
    12.3.0.0 and EF Core 10.0.12.0, and upstream's notes for its builders say
    a plugin fails to load only on a server whose EF Core is older than its
    own. Its source against 12.0.5.0's, 66 commits and 182 files: one
    migration, `20261010120000_AddSeasonSubtitleDetectionOverrides`; recaps
    and previews found from subtitles, and chapters read from the file
    itself, each off by default; a season's Chromaprint matches settled by
    consensus, on by default; and its File Transformation registration
    wrapped, so a failure there no longer stops Jellyfin. No new network
    access, and its databases keep their names.
  - Run on Docker Hub's copies, at GHCR's index digests, from
    `stacks/library.yaml` with only the image, the names, the networks and a
    loopback address changed: the six capabilities, `no-new-privileges`,
    `PUID` 2000, the library read-only and the healthcheck. The plugin
    scripts ran from scratch copies of the tree before and after the change,
    with the contract's `.env`, `CONFIG_ROOT` in a scratch directory and the
    container's test name:
    - 12.2 (`12.2ubu2604-ls55`, `sha256:38f6ad3b...`): the wizard, an
      administrator, an API key and a TV library of four generated episodes
      sharing a 25-second intro, all through the API. HEAD's
      `jellyfin-plugins.sh` installed 12.0.5.0 and `jellyfin-sso.sh` the SSO
      plugin, both Active, and the plugin's task with Jellyfin's segment scan
      gave each episode an intro. `jellyfin.db` held 105 migrations, the
      plugin's database six and four segments.
    - 12.3 over that data, 12.0.5.0 still installed: healthy in 12 seconds,
      12.3.0, both plugins Active, `jellyfin.db` still at 105 migrations and
      the segments kept. The new tree's `--check` failed 12.0.5.0, as not
      the pin and as a directory beside it; a converge installed 12.0.6.0,
      restarted Jellyfin once and read it back Active, and a second converge
      and `--check` changed nothing. Jellyfin wrote its `meta.json` with
      `targetAbi` 12.3.0.0 and `autoUpdate: false`, and `IntroSkipper.xml`
      stayed byte for byte. 12.0.6.0 applied its one migration, kept the
      segments, queued the first season's recaps again for its new
      settings, and found the intros of a second season's three new
      episodes, 7.3 to 36.3 seconds against the 8 to 38 they were made with.
    - The way back: HEAD's tree put 12.0.5.0 over 12.0.6.0's database, and
      it loaded Active and its task completed, the segments intact; the new
      tree put 12.0.6.0 back, Active, and the final tree's converge and
      `--check` passed against it.
    - On 12.3 as on 12.2: `/health` and `/System/Ping` answered anyone and
      `/System/Info` refused them (401); the key was taken as
      `Authorization: MediaBrowser` and `?ApiKey=`, and refused (401) as
      `?api_key=`, `X-Emby-Token`, `X-MediaBrowser-Token`,
      `X-Emby-Authorization` and `Authorization: Emby`. Jellyfin ran as 2000
      with no effective capability and `NoNewPrivs`, its FFmpeg 8.1.3 with
      Chromaprint; a direct stream answered 206, a software HLS transcode
      served its first segment and `/web/` the client. Every encoding
      setting `jellyfin-transcode.sh` writes is in 12.3's, and a write of
      them read back. `jellyfin-sso.sh --check` passed the plugin, the
      provider, the accounts, the button and Quick Connect, and failed only
      on Authentik's discovery document, which nothing here serves. A fresh
      12.3 on an empty `CONFIG_ROOT` was healthy in 12 seconds, its wizard
      waiting.
  - Not run: the card (`jellyfin-transcode.sh`), sign-in through Authentik,
    `backup.sh` and its drill on 12.3 (it snapshots every SQLite file under
    `CONFIG_ROOT` by its header, and the plugin's file names are the same),
    and 12.0.6.0 on a Jellyfin 12.0 or 12.1, where its references to 12.2
    should keep it from loading.
- Homarr v2.8.2, on 2026-10-23 (section 5's rows for its pin, its PUID path
  and its DNS cache; section 7, items 17, 19 and 25; docs/04-security.md),
  read and not run:
  - GHCR answered its index, `sha256:21f5ef759181...`, `latest` at the same
    digest, amd64 and arm64, with v2.8.0's at `sha256:f8d5a9db38...` and
    v2.8.1's at `sha256:9010cf72c1...` between, and refused their blobs;
    v2.8.2's index and amd64 manifest carry no
    `org.opencontainers.image.created`. Docker Hub holds no copy:
    `homarrlabs/homarr`, `homarr/homarr` and `homarr-labs/homarr` answer
    404. The amd64 manifest has 14 layers, the first `alpine:3.24.2`'s, as
    v2.7.0's. v2.8.0 was released on 2026-10-22 and v2.8.1 and v2.8.2 on
    2026-10-23, none a pre-release, their notes naming no breaking change.
  - The tag's source, 3c3c3314c against 18405bfb1: 21 commits and 151 files,
    36 of them translations. Nothing changed under `packages/db`,
    `packages/auth`, `packages/core`, `packages/definitions`,
    `packages/server-settings`, `packages/redis` or `packages/cli`, nor in
    `scripts/`, `nginx.conf` or `redis.conf`; the integration middleware,
    the invite checks, the seed, the media validation and every other file
    cited here are the same. Under `packages/api` only the custom widgets'
    routers, a helper in `integration-http.ts` and the Coolify and Uptime
    Kuma widgets' queries changed, adding and removing no procedure. Of the
    widgets `homarr.sh` places the calendar gained `hideHeader`, off by
    default, its view now a widget option alone, and the Jellyfin
    integration names an episode's series on release tiles, calling
    Jellyfin as before. The Dockerfile moves Node.js to 24.22.1 and Bun to
    1.4.3, and v2.8.1 moves Next.js from 16.3.6 to 16.4.2 for its security
    fixes. `homarr.sh --expected` printed the same 30,065 bytes before and
    after.
  - #7120 took out the custom widgets' network scope, with its DNS,
    redirect and private-address checks: an HTTP source may now ask any
    address the server reaches. An integration's connection was already
    given the widest scope, and the integration request tool needs full
    access to integrations, which no group here holds. Every custom-widget
    procedure requires `admin`, which only `credentials-admin` holds, and
    nothing here declares a custom widget.
  - Not run: the image, or a stand-in, whose build needs more disk than the
    test host had to spare. The takeover, the converge and the boards are
    read, not proven; `make reload` and `make smoke` on the VM run them
    first.
- The other pins, on 2026-10-23: upstream's newest qBittorrent is 5.3.0 and
  linuxserver's newest build `5.3.0_v2.1.2-ls484`, GHCR's `5.3.0` and
  `latest` at its index, `sha256:e887804fa9de...`, which Docker Hub has
  pushed since 2026-10-21. `check-tags.sh` read every other image current,
  and the SSO plugin's manifest offers nothing after 4.0.0.4, nor any build
  for 12.
- The checks of 2026-10-23, on the tree with the three moves: `validate.sh`
  with the contract's `media.env`, 17 OK and no FAIL, and with `homarr` on,
  17 OK and no FAIL; with `INTRO_SKIPPER_ABI` at 12.4.0.0, or Jellyfin at
  `version-12.1ubu2604`, it failed naming each. ShellCheck 0.11.0, run with
  `-x` on every script, found nothing at warning level, and HEAD's 32
  findings. `check-tags.sh`: every pin current but qBittorrent's `?`, as
  GHCR's blob host refuses the configurations that date its candidates,
  14.3.9 and 20.04.1, which Docker Hub dates 2022-01-06 and 2021-11-29.
- `check-tags.sh --json` and `--min-age`, on 2026-10-23 (section 5's row for
  its contract; section 6):
  - With no option, and with `--min-age 0`, it printed what the script
    before the change printed, byte for byte, and exited as it did, on three
    trees: this one, HEAD's, and HEAD's with Dozzle, Alpine, Profilarr,
    Postgres and Seerr pinned back, 1,849, 2,123 and 2,308 bytes.
  - Against the live registries, `--min-age 3` and `--min-age 100000`, each
    with and without `--json`: Dozzle v11.3.2's v11.3.4, last pushed 3.2
    days before, was an update at 3 and waiting at 100000; Alpine 3.24.2's
    3.24.3 waited at both, Docker Hub dating its last push, 0.8 days before,
    where the release was 2026-10-21; Profilarr v1.1.4 stayed held, its
    v1.1.5 dated; Postgres's missing `18.5-alpine` stayed unverified; every
    GHCR pin with a candidate stayed unverified, as the blob host refuses
    this session; Intro Skipper 12.0.5.0's 12.0.6.0 was an update at 0 and
    unverified at 3, as GitHub's API refuses this session too. Each of the
    twelve documents passed `python3 -m json.tool`, exited 0 and wrote
    nothing to stderr.
  - The script's own Python, its HTTP calls answered from canned registry
    and GitHub replies: an annotation on the index outweighed the config's
    date, the walk passing v2.8.2 and v2.8.1, 1.5 and 2.5 days old, for
    v2.8.0, 4; an annotation on the amd64 manifest was read where the index
    had none; a relic built before the pin was passed over; a refused blob
    left the pin unverified; GitHub's `published_at` made Intro Skipper an
    update, waiting or unverified as the release's age and the API's answer
    had it.
  - `--min-age` with nothing after it, a negative, a fraction or a word, an
    unknown option and `-j` each exited 2, the usage on stderr and nothing
    on stdout. `validate.sh`: 17 OK and no FAIL. ShellCheck 0.11.0 found
    what it found before, the script's one SC2016, at info.
  - Not run: GHCR's dating against its real blob host and GitHub's API,
    both refused here, and the Pi's timer and merge.
- Dispatcharr 0.33.0, on 2026-10-24 (section 5's row for its pin; section
  7, items 4, 12 and 42; docs/05-operations.md):
  - Read: GHCR's `0.33.0` and `latest` at one index,
    `sha256:96bc548978c6...`, amd64 and arm64, Docker Hub's the same, pushed
    at 00:46 UTC on 2026-10-24; its release commit, 2fa13a6 of 00:44,
    against 0.32.0's: 122 commits and 247 files. Django 6.0.9 and Django
    REST framework 3.18.3 for their security fixes; failed API-key and XC
    sign-ins limited to ten a minute per client address; every view and
    action without a permission of its own held to administrators, and a
    channel's access rules applied on every path; XC stream URLs judged by
    the XC API network rule, not the streams one; and features: native HLS
    output, guide history kept, a per-user app-data API. Seven migrations,
    each with a reverse. Under `docker/` only `entrypoint.sh` changed,
    passing `TMDB_API_KEY` and `OMDB_API_KEY` on to Celery; `docker/init`,
    `uwsgi.ini`, `nginx.conf` and the Dockerfile are the same, and so are
    the client-address code that reads `DISPATCHARR_TRUSTED_PROXIES`
    (`dispatcharr/utils.py`) and `/data/recordings`
    (`apps/channels/tasks.py`).
  - Run under `stacks/vpn.yaml`'s definition as it stands but for the names
    of its image, container and network, with gluetun replaced by a
    container that only holds the namespace, on Docker Hub's copies at
    GHCR's index digests: 0.32.0 started, made its database with the
    generated password and took a superuser, a group and a channel through
    the API; 0.33.0 over it applied its seven migrations, 177 to 184, and
    served all three back within 7 seconds, the channel's UUID the same; a
    fresh 0.33.0 on an empty `/data` answered in 14 seconds. Neither
    restarted on its own. On both, the root processes held Docker's
    defaults less `NET_RAW` (`CapEff` `a80405fb`) and `NoNewPrivs`; a
    packet socket and a raw ICMP socket were refused; Postgres 17.11,
    Redis (8.10.1, then 8.10.2), uWSGI, Daphne and nginx listened on 5432,
    6379, 5656, 8001 and 9191 on every interface; `secret` was refused over
    TCP and the generated password taken; the account was 2000; and
    `backup.sh`'s `pg_dump` ran.
  - `restore.sh`'s load, `pg_restore --clean --if-exists
    --single-transaction` once `pgrep -f bin/uwsgi` answered, into a fresh
    0.33.0: its own dump loaded, and after the restart the account and
    channel were back; 0.32.0's failed (`cannot drop constraint
    accounts_user_pkey on table public.accounts_user because other objects
    depend on it`, `accounts_userappdata`) and committed nothing. Loaded
    into an emptied schema instead, 0.32.0's dump came back at 177
    migrations, and the restart migrated it to 184 with the account and
    channel intact (section 7, item 42).
  - Not run: the namespace behind a tunnel, `post-rules.txt` on a real
    gluetun, a client tuning a channel, and going back to 0.32.0.
- The checks of 2026-10-24, on the tree with Dispatcharr's move:
  `validate.sh` with the contract's `media.env`, 17 OK and no FAIL, and
  with `iptv` on, 17 OK and no FAIL. ShellCheck 0.11.0, run with `-x` on
  every script, found nothing at warning level, and HEAD's 32 findings.
  `check-tags.sh`: Dispatcharr's `0.33.0` current, and every other pin as
  on 2026-10-23, qBittorrent's `?` included.
- docs/01-proxmox.md and docs/02-install.md, section 1, against their
  sources, on 2026-10-24: read, not run, as no Proxmox host or Debian 13 VM
  was used. Proxmox VE 9.2 is the newest stable release (pve-manager 9.2.0,
  "bump for Proxmox VE 9.2", of 2026-05-20; master at 9.2.24, no 9.3), and
  Debian 13.7, of 2026-09-12, trixie's newest point release (its
  `InRelease`):
  - Read: the Create VM wizard in pve-manager 299fddc2 (`CreateWizard.js`,
    `SystemEdit.js`, `HDEfi.js`, `HDEdit.js`, `ProcessorEdit.js`,
    `MemoryEdit.js`, `NetworkEdit.js`), its tabs, labels and defaults as
    section 1 gives them; `x86-64-v2-AES` without AVX or AVX2 (qemu-server
    71ea0ac7, `CPUConfig.pm` L71-79); `hostpci`, `pcie` and `balloon`, and
    no snapshot of a VM that holds a raw disk (`QemuConfig.pm` L75-94,
    pve-storage `Storage.pm` L502-516); a port on a VLAN-aware bridge given
    VLANs 2-4094 with no tag, and VLAN 1 alone with tag 1 (pve-common
    0b3129a, `Network.pm` L275-298); the VM firewall's defaults, `enable` 0
    and `policy_out` ACCEPT, and `pve-firewall compile` naming an unreadable
    line while the daemon ignores warnings (pve-firewall 9480dd1); the
    passthrough, boot and Secure Boot chapters of pve-docs c673ee6; the GTX
    1070 Ti's IDs in pci.ids 2026.10.24; and, in the archive's own lists as
    copied on 2026-10-23, trixie's `nvidia-driver`, `nvidia-smi`,
    `libcuda1`, `libnvcuvid1` and `libnvidia-encode1` at 550.163.01-2 and
    `firmware-intel-graphics` at 20250410-2.
  - Changed in docs/01-proxmox.md: the wizard's EFI Storage, which it leaves
    empty and requires once BIOS is OVMF (`HDEfi.js` L61, `SystemEdit.js`
    L135, `DiskStorageSelector.js` L17-19); the vfio modules into
    `/etc/modules-load.d/vfio.conf`, as pve-docs has given since 2026-09-01
    (1f8454b), `/etc/modules` being obsolete; `intel_iommu=on` dropped, the
    IOMMU being on by default on Intel from kernel 6.8 as on AMD;
    systemd-boot for a ZFS root only with Secure Boot off; the i915 firmware
    from `firmware-intel-graphics`, which trixie split out of
    `firmware-misc-nonfree`; Primary GPU, which is not under Advanced
    (`PCIEdit.js` L254-276 and L314-317); the kernel, not the firmware,
    refusing an unsigned module (pve-docs `system-booting.adoc` L522); and
    Dozzle among what the Pi carries in, as `proxmox_firewall` prints it.
  - Not verified, and left as they were: the board's firmware labels;
    `BAR 1: can't reserve` and the cure for it, beyond `sysfb_init` being a
    `device_initcall` in Linux's `drivers/firmware/sysfb.c`; the codec
    table, where Jellyfin's documentation agrees on HEVC and AV1; and 580
    being Pascal's last branch, NVIDIA's CUDA repository for Debian 13
    carrying 590 and later, and the 550 module failing on trixie-backports'
    kernels, for which only secondary sources were found.
  - `validate.sh` with the contract's `media.env`, before and after the
    change: 17 OK and no FAIL, its output the same.
- The README's diagram and the overview around it, and section 2, against
  the stacks, the firewall template, `scripts/lib.sh` and `.env.example`,
  and against the gateway's view of this VM, on 2026-10-24: read, not run.
  - Changed in the README: the diagram gains the dotted edge from
    `media_direct` to the Pi's 443, Jellyfin's single sign-on, which the
    firewall accepts from 172.30.1.96 alone (`media.nft.tmpl` L104) and the
    diagram had left out beside Homarr's; its Pi names Dozzle beside
    Traefik, since the agent's 7007 is no route and the gateway's Dozzle
    dials it (`stacks/logs.yaml` L7-12 and L57-58); and the gateway's DNS
    rewrite, which the README put in its `media.yaml.tmpl`, is its
    AdGuard's, `*.${DOMAIN}` to the Pi, set at its install (its `setup.sh`
    L849-851).
  - Changed in section 2: the drawing gave `media_direct` the internet and
    `DNS_SERVERS` and never the LAN; it now names Jellyfin's 443 to the Pi,
    as the table beneath it does.
  - Unchanged, and as the code has them: every network, member, bridge and
    fixed address in both drawings and the table; the routes, chains,
    ports, monitors and health paths against the gateway's
    `media.yaml.tmpl` and `monitors.yaml.tmpl`; its Jellyfin tile; and its
    `DOZZLE_REMOTE_AGENTS` and Dozzle release, v11.3.4 on both sides. The
    gateway's docs/04-services.md draws this VM's direct egress as reaching
    no LAN address and names no agent, which is the gateway's to correct.
  - `validate.sh` with the contract's `media.env`, before and after the
    change: 17 OK and no FAIL, its output the same.
- The pin moves of 2026-10-27, on the owner's request for every service at
  its newest release: Jellyfin 12.4, Homarr v2.9.1, Lidarr 3.1.6, Tdarr
  3.03.00, Unpackerr 1.0.0 and the Dozzle agent at v11.3.5 (section 5's rows
  for each). `check-tags.sh` dates GHCR images from their configurations,
  which this test host's proxy refuses, so the six GHCR pins it could not date
  were judged from its candidate lists and dated by upstream's tags and
  Docker Hub's copies; each moved image's GHCR index matched Docker Hub's but
  Unpackerr's, whose amd64 manifest matched. Run with Docker 29.8.2, each
  image beside the one it replaces where a database or tree carries over,
  removed afterwards.
  - Jellyfin 12.4: upstream's v12.4 of 2026-10-26 is one commit against
    v12.3, the .NET runtime and Microsoft's packages to 10.0.14; no
    migration, and nothing in the API, authentication, plugin loading or
    encoding; `PluginManager.cs` L755 unchanged. linuxserver's ls56 to ls57
    changed `package_versions.txt` alone, jellyfin-ffmpeg8 8.1.3-1 in both.
    From a scratch copy of the tree with the contract's `.env`, `CONFIG_ROOT`
    and `DATA_ROOT` in scratch, and `stacks/library.yaml`'s capabilities,
    `no-new-privileges`, `PUID` 2000, the library read-only and the
    healthcheck: 12.3 (`12.3ubu2604-ls56`) took the wizard, an administrator
    and an API key through the API; `jellyfin-plugins.sh` installed Intro
    Skipper 12.0.6.0 against its SHA-256 and restarted Jellyfin once;
    `jellyfin-sso.sh` installed the SSO plugin 4.0.0.4 and converged its
    provider, accounts, button and Quick Connect, then waited its fifteen
    minutes for Authentik's discovery, which the test host cannot reach, and
    failed that alone. 12.4 over that data: healthy in 10 seconds, 12.4.0,
    both plugins Active, `jellyfin.db` still at 105 migrations;
    `jellyfin-plugins.sh --check` passed; `jellyfin-sso.sh --check` passed
    all but discovery; `Authorization: MediaBrowser` and `?ApiKey=` 200,
    `X-Emby-Authorization`, `X-Emby-Token` and none 401; Jellyfin ran as
    `abc` and stopped with exit 0. A fresh 12.4 was healthy in 10 seconds.
  - Homarr v2.9.1, read and not run: GHCR alone carries it, and its layers
    are refused here. v2.8.2 to v2.9.1's routers, validation and widgets were
    read against every procedure `homarr.sh` calls: the app widget's
    `openIn` and the board save's rewrite of `openInNewTab`, the upload's
    `{id, url}` answer, and the board save's column bounds, the first two met
    in `homarr.sh` (an app's options declare `openIn: newTab`, and the upload
    takes the ID from the object), the third already refused in the
    declaration. Every Homarr citation in the tree was re-read at v2.9.1 and
    moved: `media.ts` and `seed.ts` changed, the rest did not. The first
    `make dashboard` after the move is the run: a wrong reading fails it,
    naming the board or the header image.
  - Lidarr 3.1.6: upstream's 70 commits from v3.1.0.4875 add hostname
    validation (Allowed Hosts, empty here, which accepts any host and, with
    `AUTH__REQUIRED` Enabled, raises no health warning) and Trusted Networks
    (which only `DisabledForLocalAddresses` consults), merge the plugin loader
    of upstream's plugins branch, and add three gap-filling migrations, 43,
    46 and 81. Run with `stacks/vpn.yaml`'s flags on a bridge in place of
    gluetun's namespace, from Docker Hub's copies: 3.1.0 fresh, `/ping` in 5
    seconds, the API refusing no key 401 and taking the key 200, the UI
    sending an anonymous browser to its login, health empty; 3.1.6 over that
    data migrated the main and log databases to 43, 46 and 81, added
    `AllowedHosts` and `TrustedNetworks` to `config.xml` empty, and answered
    the same, health empty, a foreign `Host` with the key 200 and an
    anonymous `X-Forwarded-For` 401; 3.1.0 started again on the migrated
    database and answered the same. 3.1.6 with `/config/plugins` a read-only
    tmpfs owned by 2000: healthy, its plugin list and health empty, a
    directory refused there as `abc` and as root, and nothing logged about
    permissions, where a root-owned one made the image's chown warn at start.
    An `InstallPlugin` command reached GitHub, which the test host cannot,
    and so proved nothing about the mount; the refused write does.
    `validate.sh` failed the tmpfs made writable.
  - Unpackerr 1.0.0, 312 commits from 0.16.1: a web interface and API on
    `0.0.0.0:5656` by default, a UI password generated and logged when none
    is set, an admin API key, named instances that still read the template's
    `[[sonarr]]` arrays, and a history file beside the configuration; the
    image is Alpine 3.24 with the binary as before. Run from the template
    rendered by `render.sh`, as 2000:2000, read-only, with no capability and
    the stack's mount, beside stand-in Sonarr, Radarr and Lidarr each serving
    a queue, Sonarr's holding one finished download, a zip: with this
    template, "Webserver Disabled", nothing listening but Docker's resolver,
    nothing logged at ERROR, the archive extracted and awaiting import, and
    `/config` untouched; with the template of before, a password logged in
    clear, "Could not persist config" twice, the API on `0.0.0.0:5656`, an
    admin key made, and "Opening history file ... read-only file system"
    three times around the same extract; 0.16.1 with that template listened
    on nothing and extracted the same. The extract was `0644` at 1.0.0 and
    the zip entry's own `0600` at 0.16.1 (section 7, item 43). `validate.sh`
    failed `listen_addr` and `keep_history` each changed back.
  - Tdarr 3.03.00: read from the images as section 5's row says, and run
    under `stacks/automation.yaml`'s definition, Docker Hub's copies at
    GHCR's digests: 3.01.00 fresh logged `Created seeded API key` and
    `Created "admin" user with seeded API key as password`; `smoke.sh`'s
    check held, anonymous 401 and the key 200; a wrong key 401; `admin`
    signed in with the key, 200, and a wrong password 401; a registration
    403; the internal node registered; Tdarr listened on 8265 and 8266
    alone; server and node ran as 2000 with no capability and umask 0002.
    3.03.00 over that tree logged `Seeded API key already exists` and
    answered every one of those the same, and 3.03.00 fresh made `admin`
    again and answered the same. Each stopped with exit 0.
  - The Dozzle agent at v11.3.5, the hub's release: the agent's
    `internal/container/agent/server.go` and `client.go` gain
    `ListReclaimable`, the rest of its files the same. Run as
    `stacks/logs.yaml` defines it, with its proxy on `dozzle-agent.cfg`,
    beside the gateway's hub on its own definition (the gateway's AGENTS.md
    section 7q): healthy, the hub's `agent-test` connected on a fresh pair,
    and through the agent's proxy `/system/df` answered 403 and
    `/containers/json` 200.
  - The other pins: Profilarr stays V1, its V2 being upstream's closed beta,
    and qBittorrent's newest release is still 5.3.0, its floating tag on
    libtorrent 2.1.2 as before (ls485 of 2026-10-25); every other pin was
    current.
  - `validate.sh` with the contract's `media.env`, before and after: 17 OK
    and no FAIL.
  - Not run: Homarr; Lidarr, Unpackerr and Tdarr against real \*arrs,
    trackers or media; Jellyfin's card and a transcode; sign-in through
    Authentik.
- **Unpackerr's umask, on 2026-10-27** (section 7, item 43, now closed), run
  through Compose on `stacks/automation.yaml` as written but for a test-only
  override, Docker Hub's copy of 1.0.0, no `config-render`, a throwaway
  network and a 15-second cycle, with the contract's `media.env`,
  `CONFIG_ROOT` and `DATA_ROOT` in scratch, the template as `render.sh`
  renders it, and stand-in Sonarr, Radarr and Lidarr, Sonarr's queue holding
  one finished download, a zip whose two files are `0600` and whose folder
  is `0700`:
  - Docker was handed the entrypoint
    `["/bin/sh","-c","umask \"$UMASK\" && exec /unpackerr"]` and no command;
    PID 1 was `unpackerr`, as 2000:2000 with `Umask: 0002`, no capability
    and `NoNewPrivs`, and it logged `Umask: 2` and "Webserver Disabled";
  - the archive extracted, both files `0664` and the folder `0775`, the zip
    untouched; stopped, it logged "Caught Signal: terminated" and exited 0;
  - with `UMASK=022` the same run gave `0644` and `0755`, logging
    `Umask: 18`;
  - `validate.sh` with the contract's `media.env`: 17 OK and no FAIL, line
    for line as before. The entrypoint removed, `UMASK` removed from its
    environment, and `umask 0022` written in, each failed alone.
- **Homarr v2.9.1 run, on 2026-10-27**, its GHCR-only image pulled by digest
  from `garage1118/homarr` on Docker Hub, whose `v2.9.1` and `v2.8.2` carry
  GHCR's index digests (`sha256:9421086c541f...` and
  `sha256:21f5ef759181...`), Docker checking each layer against them. The
  stack's `homarr` service from copies of this tree, the one before the pin
  move for v2.8.2, through Compose with the contract's `media.env` but
  `COMPOSE_PROFILES=homarr`, `VM_MEDIA_HOST` 127.0.0.1 and `PI_LAN_IP` a
  stand-in for Authentik's discovery document on `media_ingress` under a
  test CA, which an override gave Homarr as `NODE_EXTRA_CA_CERTS`; the five
  networks made as `host-prep.sh` makes them; one stand-in on `media_apps`
  answering as Sonarr, Radarr, Prowlarr, qBittorrent and Jellyfin, each
  checking its key as Homarr's test of it asks (`/api` with `X-Api-Key`,
  `/api/v2/app/version` with a bearer key, `/System/Info` with a token):
  - v2.8.2 with the old `homarr.sh`, from an empty `CONFIG_ROOT/homarr`: the
    one-off made `homarr-converge` and its key, and the converge set every
    part in 25 seconds, the five apps and integrations, both boards, their
    viewers, the groups' home boards and the header image; its `--check`
    then passed;
  - Compose recreated Homarr on v2.9.1, as `make update` would, healthy in 7
    seconds; the new `--check` passed on v2.8.2's data, every part as
    declared, the boards' app widgets reading `openIn` as the declaration
    has it; two converges set nothing, and `--check` passed again;
  - v2.9.1 with the new `homarr.sh`, from an empty `CONFIG_ROOT/homarr`:
    everything set in 24 seconds, the header image uploaded and its media
    read back byte for byte at the address the new `{id, url}` answer gave;
    a second converge set nothing, and `--check` passed;
  - each integration's stored key reached its stand-in, and Homarr read the
    discovery document with the issuer it asks for. Homarr logged no error
    but `invite.getAll`, refused as `homarr.sh` expects while sign-in is
    Authentik's alone;
  - not run: sign-in through Authentik itself, and the views of members in
    each group, which v2.6.0's run covered (above).
- **qui v1.33.1 run, on 2026-10-27** (section 7, item 44), from v1.33.1's
  release binary, its SHA-256 matching the release's `checksums.txt`, in an
  image rebuilt from its Dockerfile's final stage on Docker Hub's
  `alpine:3.23`; through Compose on `compose.yaml` as written but for a
  test-only override taking the restart policy away, with the contract's
  `media.env`, `CONFIG_ROOT` and `DATA_ROOT` in scratch, `VM_MEDIA_HOST`
  192.168.0.22 on the test host's loopback, the networks made as
  `host-prep.sh` makes them, and Docker Hub's `linuxserver/qbittorrent`
  5.3.0 on `media_apps` as `qbittorrent`, its configuration from `seed.sh`:
  - qBittorrent refused an anonymous `/api/v2/app/version` 403, and answered
    `QBITTORRENT_API_KEY` as a bearer key with `v5.3.0`;
  - from an empty `/config`, qui started by hand served its setup page,
    `setupRequired` true, and the smoke check failed it; `qui-account.sh`
    then stopped qui and made the account on its one-off, which was removed,
    and started again qui said none was required and the check passed. With
    qui serving and the account there, the script stopped at its check; with
    qui stopped, its one-off found the account and made none. An API setup
    was refused 400, "Setup already completed", a login as that intruder
    401, and an anonymous `/api/instances` 403;
  - signed in with `QUI_USER` and `QUI_PASSWORD`, an instance at
    `http://qbittorrent:8080` with the API key answered "Connection
    successful", its answer carrying `hasApiKey` and not the key, and a
    torrent added to qBittorrent showed through qui;
  - the control, a configuration with qui's default, an empty allow list: a
    program `/bin/sh -c "id > /config/probe-ran"` was made and, started on
    that torrent, wrote `uid=2000 gid=2000`;
  - the stack's definition, recreated over the same `/config`: the command
    `serve --config-dir /etc/qui/config.toml`, user 2000:2000, a read-only
    root, every capability dropped, `no-new-privileges`, `/tmp` `noexec`,
    the repository's directory read-only at `/etc/qui`, on `media_apps` and
    `media_ingress`, published on 192.168.0.22:7476; PID 1 with
    `Umask: 0002`, no effective or bounding capability, and `NoNewPrivs`.
    The control's program was refused 403, "Program path is not allowed",
    and did not run; making `/bin/sh` again, or through
    `/dev/null/qui-starts-no-program/../../../bin/sh`, was refused 403, each
    logged as blocked by the allow list. A log setting saved from the UI
    failed 400 on the read-only file system. Writes to `/etc/qui`,
    `/usr/local/bin` and `/` were refused, `/tmp` and `/config` taken, and a
    binary copied to `/tmp` would not run;
  - with Host `qui.home.contract.dev` or `192.168.0.22`,
    `/api/auth/check-setup` and `/health` answered 200, and with
    `evil.example` 400; the healthcheck passed. qui logged its allowlist
    with `localhost`, the loopback addresses and the container's hostname
    added, and "Tracker icon remote fetching disabled by configuration", and
    nothing of an update check;
  - the session cookie from before the recreate still signed in, and the
    instance still connected: `QUI_SESSION_SECRET` from `.env` opened the
    stored key. `/config` held `qui.db` and its WAL, `0600`, and `backups/`,
    `themes/` and `tracker-icons/`, all 2000:2000, and no `config.toml`;
  - `qui change-password --config-dir /etc/qui/config.toml` changed the
    password and wrote no `config.toml` into `/config`; after a restart the
    new one signed in and the instance connected;
  - under another `QUI_SESSION_SECRET` the account still signed in, and the
    instance answered "failed to decrypt password; instance will be
    unavailable until password is re-entered via web UI"; back on the first
    secret it connected again;
  - `validate.sh` with the contract's `media.env`, `qui` in
    `COMPOSE_PROFILES` and a declared healthcheck: 17 OK and no FAIL. Each
    failed alone: the allow list emptied, removed, or set to
    `/dev/null/../usr/bin`; a `sessionSecret` in the file; the command
    removed; the mount writable; `QUI__DATA_DIR` removed; the release check
    on; `QUI__AUTH_DISABLED` set; the Host allowlist without
    `VM_MEDIA_HOST`; `DATA_ROOT/torrents` mounted; `media_direct` joined;
    `QUI_SESSION_SECRET` not 64 hex characters; `QUI_USER` empty;
    `QUI_PASSWORD` holding a space;
  - not run: the published image (section 7, item 44), qui behind Traefik
    and Authentik, and its automations, cross-seed and backups.
- **qui's secret file, its downloads and the gateway, on 2026-10-30**, as
  the owner asked, with the same rebuilt image and qBittorrent 5.3.0 as
  before, over the database the first run made:
  - `host-prep.sh`'s section, run on its own, wrote the file root's, group
    2000 and 0440, holding `.env`'s secret and a newline. A second run
    changed nothing; with its mode and group changed it put both back and
    kept the date; with the profile off it removed the file, and
    `qui-account.sh` then refused, naming the file and `make reload`;
  - qui, recreated on the file, was healthy on its 127.0.0.1 check.
    `QUI__SESSION_SECRET_FILE` was the only name of its secret in its
    environment, and the secret was in no container's; the instance the
    first run stored, with the secret in the environment, connected. smoke's
    qui block passed; with the file's date moved past qui's start it failed,
    and setup's recreate made it pass;
  - the downloads: with Local Filesystem Access off, a scan was refused 403;
    on, qui reported its file system local, able to read, write and give
    content. A scan of `/data/torrents/tv` listed two strays, 2 and 3 hours
    old, and not the torrent's own file, a stray inside its 10-minute grace
    period, nor `/data/torrents/movies`, where no torrent saves; confirmed,
    it deleted those two alone. A file downloaded through qui had the file's
    SHA-256, and qui logged no warning;
  - behind the gateway: Traefik v3.7.16 with the gateway's own rendering of
    qui's router, service, `chain-admin` and TLS options, a test CA's
    certificate for `*.home.contract.dev`, and a stand-in answering as
    Authentik's outpost. Without the outpost's cookie, 302 to Authentik's
    sign-in; from outside `ADMIN_SUBNET` with it, 403; with it, 200, with
    HSTS, `X-Frame-Options: DENY`, `nosniff`, the referrer policy and no
    `Server`, and a script asset gzipped. Through it qui signed in, its
    cookie `Secure` and `HttpOnly`, and listed the instance connected; the
    outpost's cookie alone was refused 403 by qui, and qui's alone sent to
    sign in by the gateway. The event stream's first heartbeat arrived in 10
    ms, `text/event-stream`, and the stream held open;
  - `validate.sh` with the contract's `media.env`: 17 OK and no FAIL; with
    `qui` off and no `QUI_` value in `.env`, the same, Compose resolving the
    stack without them. Each failed alone: the secret in qui's environment;
    `QUI__SESSION_SECRET_FILE` removed; the bind writable, or without
    `create_host_path: false`; another service mounting
    `/etc/selfhost-media`; another carrying the secret; `torrents/`
    unmounted; the library mounted as well; `QUI_SESSION_SECRET` empty with
    `qui` on;
  - not run: the published image, the real outpost and Let's Encrypt
    (section 7, item 44).
- The pin moves of 2026-10-30, on the owner's request for every service at
  its newest release: the Dozzle agent at v11.4.0, Tdarr 3.04.00, Homarr
  v2.10.0, Prowlarr 2.7.0, Unpackerr 1.0.1 and qui v1.34.0 (section 5's rows
  for each); qBittorrent 5.3.0 and every other pin were current.
  `check-tags.sh` could not date five GHCR pins, the configurations it reads
  being refused here, so their newest tags were read from GHCR's tag lists
  and their copies found on Docker Hub, at GHCR's own index digests but
  Unpackerr's, whose amd64 manifest matched; Docker Hub's anonymous limit
  was reached once, and the same images were then read through Google's
  mirror of it, `mirror.gcr.io`, each digest checked. Run with Docker
  29.8.2, each image beside the one it replaces where a database or tree
  carries over, removed afterwards.
  - The Dozzle agent v11.4.0: run with the gateway's hub, as the gateway's
    AGENTS.md records in its section 7t: the pair connected, `agent-test`
    passed, and through this repository's `dozzle-agent.cfg` `/system/df`
    answered 403 and the container list 200.
  - Tdarr 3.04.00, read from its layers against 3.03.00's (section 5's row),
    then run with the stack's definition, without `NET_RAW`: 3.03.00 made a
    tree from empty; 3.04.00 over it said its seeded key already existed,
    and fresh made it and the `admin` account again. Each answered 401 to
    `cruddb` without the key or with a wrong one and 200 with it; signed
    `admin` in with the key and refused a wrong password; refused
    registration, 403; registered the internal node; listened on 8265 and
    8266 alone; ran its server and node as 2000 with no capability and umask
    0002; and stopped with exit 0. Each logged the plugin repository
    unreachable from the test host, as before.
  - Homarr v2.10.0, from `garage1118/homarr` pulled by digest, with the
    stand-ins of v2.9.1's run: the old `homarr.sh` set v2.9.1 up from empty
    in 48 seconds and its `--check` passed; Compose recreated it on v2.10.0,
    healthy in 6 seconds on the stack's health check, and the new `--check`
    failed on `branding.showSignInMarquee` alone, true where the declaration
    says false. A converge set it, the next changed nothing and `--check`
    passed; the sign-in page went from 776 jsDelivr icon URLs to 2. From
    empty, v2.10.0 took the whole declaration, the header's upload and the
    marquee with it, in 26 seconds; a second converge changed nothing and
    `--check` passed. Homarr logged only `invite.getAll`'s expected
    refusals.
  - Prowlarr 2.7.0 (`2.7.0.5723-ls166`), outside gluetun with the stack's
    capabilities and environment: 2.6.5 from empty and 2.7.0 over its
    `/config` each answered `/ping` within 4 seconds, reported Forms sign-in
    on SQLite at migration 44, with no migration new, refused the API
    without its key or with a wrong one, 401, sent the interface to
    `/login`, ran as 2000 with no capability and umask 0002, and stopped
    with exit 0. Upstream's 15 commits since 2.6.5 fix Allowed Hosts'
    wildcard addresses and two indexers, and sweep expired cache entries.
  - Unpackerr 1.0.1, run as the umask fix was (section 7, item 43): logged
    `Umask: 2` and `Webserver Disabled`, extracted Sonarr's queued download
    to 0664 files and 0775 directories as 2000, with no capability, and
    under `UMASK=022` to 0644 and 0755; it stopped with exit 0. Its 1.0.1
    changes the queue log's default interval from 61 seconds to 60, and
    checks a web server's API keys after expanding `filepath:` secrets; the
    web server stays off here.
  - qui v1.34.0, its release binary checked against `checksums.txt` and
    rebuilt as v1.33.1's was, over v1.33.1's database, with the run of the
    secret file and the downloads repeated: the file written, left, put back
    and removed as before; qui healthy, the old password signing in, and the
    instance stored under v1.33.1 connecting; smoke's qui block passing,
    failing once the file's date moved past qui's start, and passing after
    setup's recreate. A scan of `/data/torrents/tv` listed the two strays
    and not the torrent's file, `movies/` or a file inside its grace period;
    confirmed, it deleted those two alone; a later scan, cancelled, deleted
    nothing. A file downloaded through qui had the file's SHA-256. Behind
    the gateway's route and the stand-in outpost, the answers were
    v1.33.1's, the cookie `Secure` and `HttpOnly` and the event stream's
    first frame in 11 ms; qui logged no warning.
  - not run: qui's published image, which GHCR alone serves (section 7, item
    44); the others ran from Docker Hub's copies, at GHCR's digests.
- The pin moves of 2026-11-03, on the owner's request for every service at
  its newest release, and the architecture checked: autobrr v1.90.0, qui
  v1.35.0, Tdarr 3.05.00 and Homarr v2.10.1 (section 5's rows for each);
  qBittorrent 5.3.0 and every other pin were current. `check-tags.sh`
  could not date the five GHCR pins, so their newest tags were read from
  GHCR's tag lists; Tdarr's and Homarr's copies on Docker Hub,
  `haveagitgat/tdarr` and `garage1118/homarr`, carry GHCR's index digests.
  Run with Docker 29.8.2, each image beside the one it replaces, removed
  afterwards; the last runs' test certificates had expired, and were made
  again.
  - qui v1.35.0, its release binary checked against `checksums.txt` and
    rebuilt as v1.34.0's was, over v1.34.0's database: the secret file
    written, left, put back and removed as before; qui healthy, the secret
    in no container's environment, the old password signing in and the
    stored instance connecting; smoke's qui block passing, failing once
    the file's date moved past qui's start, and passing after setup's
    recreate. With Local Filesystem Access off a scan answered 403; on, a
    scan of `/data/torrents/tv` listed three strays, two made for the run
    and one an earlier attempt left, and not the torrent's file,
    `fresh.part` inside its grace period or `movies/`; confirmed, it
    deleted those three alone. A preview left open answers the next scan
    409 until it is confirmed or cancelled. A file downloaded through qui
    had the file's SHA-256. Behind Traefik v3.7.17 with the gateway's own
    route and the stand-in outpost: no session, 302 to sign in; from
    outside `ADMIN_SUBNET`, 403; a session, 200 with HSTS,
    `X-Frame-Options: DENY`, `nosniff` and the referrer policy, a script
    asset gzipped; qui's sign-in set its cookie `Secure` and `HttpOnly`;
    the outpost's cookie alone was refused 403 by qui, and qui's alone sent
    to sign in; the event stream's first frame came in 13 ms. qui logged
    no warning.
  - Homarr v2.10.1, from `garage1118/homarr` pulled by digest, with the
    stand-ins of v2.10.0's run: `homarr.sh` set v2.10.0 up from empty in 37
    seconds and its `--check` passed; Compose recreated it on v2.10.1,
    healthy in 7 seconds; the `--check` passed, two converges changed
    nothing, and the sign-in page carried 2 jsDelivr icon URLs. From empty,
    v2.10.1 took the whole declaration in 28 seconds, and a second converge
    changed nothing.
  - Tdarr 3.05.00, read from its image against 3.04.00's (section 5's row),
    then run with the stack's definition, without `NET_RAW`: 3.04.00 made
    a tree from empty; 3.05.00 over it said its seeded key already existed,
    and fresh made it and the `admin` account again. Each answered 401 to
    `cruddb` without the key or with a wrong one and 200 with it; signed
    `admin` in with the key and refused a wrong password; refused
    registration, 403; registered the internal node; listened on 8265 and
    8266 alone; ran its server and node as 2000 with no capability and
    umask 0002; and stopped with exit 0. Each logged the plugin repository
    unreachable from the test host, as before.
  - autobrr v1.90.0: read, not run (section 5's row; section 7, item 4).
  - The architecture, read against the stacks: the README's diagram and
    section 2 held as the code has them, the five networks and their
    members, gluetun's namespace, the published ports and the two
    exceptions to the Pi's 443, but for `media_db`, which section 2 lists
    and the diagram did not draw. It now draws it, rendered in Chromium
    with mermaid 11. The gateway's view of this VM held as well: its
    diagram in docs/04-services.md, each route's host, chain and port, and
    qui's monitor and application.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `media.env`, ShellCheck on the path: exit 0, 17 OK, no FAIL and its two
    notes, as before the moves.
  - not run: qui's and autobrr's published images, which GHCR alone serves
    (section 7, item 44); a VM.
- On 2026-11-03, as the owner asked, Homarr stopped sending browsers to
  jsDelivr: the stack builds `media-homarr:v2.10.1` from `images/homarr`
  over upstream's image (section 5).
  - Read: where Homarr v2.10.1 names jsDelivr: 84 of Next's chunk files,
    server and client, the seed and migration bundles, the CLI and three
    tests in its source, none in `node_modules`; every integration's icon
    in `packages/definitions/src/integration.ts`, the sample widgets' icons
    and templates, and the icon repositories. Its nginx passes everything
    but the WebSocket to Next, which serves `public/`; an app's and a search
    engine's icon may be any non-empty string, a sample widget's only an
    HTTP or HTTPS address.
  - Built through `stacks/dashboard.yaml` from a copy of the tree with the
    contract's `media.env`: 54 seconds the first time and 24 to 26 after,
    upstream's 692 MB with one layer of 23.9 MB, the build's own check
    finding no file outside `node_modules` and the tests that still named
    jsDelivr. A first build rewrote to a relative `/icons/`, which the
    seed's check of a sample widget's icon refused, so migrations stopped
    Homarr at start; with `ORIGIN` absolute it started.
  - From empty, with the stand-ins of the pin moves above: `homarr.sh` set
    it up in 28 to 30 seconds, a second converge changed nothing and
    `--check` passed; healthy; the icons answered 200 as `image/svg+xml`
    and `image/png`, one it lacks 404; the database held no address for
    jsDelivr. In Chromium, the sign-in page and both boards, made public
    through the API for the test and private again after, asked no host but
    Homarr, every image drew, and no page named jsDelivr. A first run found
    the sign-in page's wordmark and the language menu's live translation
    missing; both were added.
  - Over upstream's database: `homarr.sh` at HEAD set upstream's image up
    from empty, the database then naming jsDelivr in 5 apps' icons, the
    search engine's and two sample widgets'. As `make update` would,
    Compose built the image and recreated Homarr on it, whose first start
    left all of them; `make dashboard` set the apps and the search engine
    and removed the two samples, Jellyfin Library and Pokédex, and
    Homarr's next start seeded them again from this image, with its own
    addresses. A second converge and `--check` found no custom widget
    naming jsDelivr, and the three pages were as from empty.
  - Seven breakages each failed as meant: the tag apart from the
    Dockerfile, `pull_policy` dropped, `ORIGIN` on another host, an icon
    fetched from elsewhere, a declared icon the image lacks, and a jsDelivr
    icon, which `validate.sh` and `homarr.sh --expected` both refused. Then
    `validate.sh` on a fresh copy of the tree with the contract's
    `media.env`, ShellCheck on the path: exit 0, 17 OK, no FAIL and its two
    notes, as before.
  - Not run: Homarr behind the gateway, its admin pages, and a browser that
    had cached the old scripts (section 7, item 24).
- Later on 2026-11-03, as the owner asked, the rest of jsDelivr went: Tdarr's
  editor and Bazarr's announcements no longer use it, and a browser that
  cached Homarr's scripts before the change empties its cache once
  (section 5, section 7 item 24).
  - Read: every image of this stack, file by file, for jsDelivr's name.
    None in qBittorrent, Jellyfin, Lidarr, Prowlarr, Radarr, Sonarr or
    Profilarr; Bookshelf's source and autobrr's release binary, with its
    page in it, none. Inert: Seerr's and Jellystat's are READMEs, a type
    file and Next's image renderer for link previews, unused, in
    `node_modules`; Dispatcharr's are Django and drf-spectacular defaults
    whose two pages the gateway now refuses, as it does qui's, whose only
    use is its API page. Live: Tdarr's editor, which no copy in the image
    serves, and Bazarr's announcements, asked of jsDelivr first.
  - Built through the stack's files from a copy of the tree with the
    contract's environment, the GHCR bases tagged from their Docker Hub
    copies: all three in 93 seconds, again in 1; Tdarr's layer 40 MB over
    upstream's 6.0 GB, Bazarr's a few kilobytes. Every directory the images
    write kept upstream's owner and mode, `abc`'s in Tdarr among them.
  - Tdarr as the stack runs it, `auth` on: its page's script named no
    jsDelivr, and asked `/monaco/vs`; the loader, the editor, its styles and
    its worker answered 200 as JavaScript and CSS, the font as a file; an
    anonymous API call 401. In Chromium on Tdarr's own origin, with
    `nosniff` added as the gateway adds it, Monaco loaded from Tdarr, drew
    an editor, and its JavaScript worker answered, no other host asked. Its
    start logged the same two `chmod` refusals as upstream's.
  - Bazarr: its page answered 200, its file asked GitHub, and its log
    named GitHub where the fetch failed, this host having no route out.
  - Homarr from empty by `homarr.sh`, 30 seconds, no failure. A page asked
    with no cookie, or one of an older date, carried `Clear-Site-Data:
    "cache"` and the cookie; with the cookie, a script, or no
    `Sec-Fetch-Dest`, neither. In Chromium, each page in a new tab: the
    first visit fetched its 39 scripts, the second took all 39 from the
    disk cache, the third, its cookie gone, fetched all 39 again, and the
    fourth took them from the cache once more.
  - `validate.sh` on nine broken copies, each failing as meant: Tdarr's tag
    apart from its Dockerfile, Tdarr pullable, built from another
    directory, Monaco from jsDelivr or with no checksum, Bazarr adding a
    file, pulled from GHCR again or built from an inexact tag, and a Homarr
    icon from elsewhere. Then on a fresh copy of the tree: exit 0, 17 OK,
    no FAIL and its two notes.
  - Not run: Tdarr's own editor, opened from its plugin or flow pages
    behind the gateway; Bazarr fetching its announcements, with no route
    out here; a VM.
- The pin moves of 2026-11-06, on the owner's request for every service at
  its newest release, with the architecture reviewed (section 7, item 45):
  the Dozzle agent v11.4.1, Alpine 3.24.4, Tdarr 3.06.00 and Homarr v2.11.1
  (section 5's rows for each); every other pin was current. Run with Docker
  29.8.2, each image beside the one it replaces, removed afterwards. GHCR
  served its blobs to this host now, so Homarr came from GHCR; Tdarr came
  from Docker Hub at GHCR's digest.
  - Tdarr 3.06.00, read from its image against 3.05.00's (section 5's row),
    then run with the stack's definition, without `NET_RAW`: 3.05.00 made
    a tree from empty; 3.06.00 over it said its seeded key already existed,
    and fresh made it and the `admin` account again. Each answered 401 to
    `cruddb` without the key or with a wrong one and 200 with it; signed
    `admin` in with the key and refused a wrong password; refused
    registration, 403; registered the internal node; listened on 8265 and
    8266 alone; ran its server and node as 2000 with no capability and
    umask 0002; and stopped with exit 0. `media-tdarr:3.06.00` built from
    the tree with upstream's owners and modes on the eight paths asked; its
    page asked `/monaco/vs` and no jsDelivr, and the loader, the editor, its
    styles and its worker answered 200 as JavaScript and CSS.
  - Homarr v2.11.1, `media-homarr` built beside v2.10.1's, upstream's owners
    and modes kept: `homarr.sh` set v2.10.1 up from empty in 25 seconds and
    its `--check` passed; Compose recreated it on v2.11.1, healthy through
    the Node check in 7 seconds, Homarr running its migrations once; the
    `--check`, two converges and a `--check` passed, changing nothing. From
    empty, v2.11.1 first failed: `apiKeys.create answered HTTP 400`,
    "expected object, received null". With `homarr.sh` sending
    `{"readOnly": false}` it took the whole declaration in 23 seconds, a
    second converge changed nothing and its `--check` passed. On v2.11.1:
    Debian 13 with neither wget nor curl, a `wget` check unhealthy with
    `wget: not found`; nginx, Redis and Next's server as 2000 after the
    entrypoint's `setpriv`; the sign-in page naming no jsDelivr and its own
    icon; `Clear-Site-Data` and the cookie on a document without the
    cookie, neither with it; the icons 200 and an unknown one 404; and the
    key `readOnly` false. The key made read-only in Homarr's database made
    the `--check` fail, "HOMARR_API_KEY's key is read-only", and made
    writable again passed.
  - The Dozzle agent v11.4.1, with the gateway's hub, as the gateway's
    AGENTS.md section 7w records: healthy, connected on the pair, its proxy
    403 for `/networks`, `/volumes` and `/system/df` and 200 for the
    container list and inspection; the hub's new network and volume routes
    passed the 403 on, and the agent did not restart.
  - Alpine 3.24.4 against 3.24.3: their packages differ in apk-tools and
    libapk, 3.0.8 to 3.0.9, for a crash on malformed data, and in
    `alpine-release`; BusyBox is the same build. Alpine's announcement was
    read; its ports tree was not, GitHub's mirror stopping before 3.24.4
    and gitlab.alpinelinux.org refused here. `config-render`, as the stack
    runs it, with the contract's profiles and with every rendering profile
    on, rendered the same files byte for byte; `smoke.sh`'s probe commands,
    `wget` over HTTP and HTTPS to a certificate it trusts, `nc -z` open and
    closed, `nslookup` through Docker's DNS and a Redis `PING`, answered the
    same at each, and HTTPS to a certificate it does not trust failed at
    each.
  - `validate.sh` on three broken copies, Homarr's healthcheck asking
    `wget`, a `CMD-SHELL` and Node asking `/`: each failed, naming the
    check. Then on a fresh copy of the tree: exit 0, 17 OK, no FAIL and
    its two notes.
  - Not run: a VM; Tdarr's editor behind the gateway; Homarr's sign-in
    through a real Authentik.
