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
the LAN and WireGuard peers only, under a private zone with no public records.

The design objective is **default-deny at every layer**, with each exception
written down and justified. A change that widens exposure is acceptable; a
change that widens exposure *silently* is not.

### Definition of done

- [x] Traefik ingress with wildcard TLS via DNS-01
- [x] AdGuard + Unbound recursive DNS with split horizon
- [x] Authentik SSO with forward auth across hosts, and a second factor on
      every login
- [x] Authentik declared, not clicked: every route's provider, the
      administrators' group, Jellyfin's client and invitation-only sign-up
- [x] Nothing public but WireGuard: every router refuses the internet by
      itself, and the private zone publishes no records
- [x] CrowdSec IPS + AppSec, the hub's virtual patches with no CRS, as a ban
      source for callers outside the trusted ranges
- [x] WireGuard remote access reaching the whole LAN
- [x] Squid forward proxy
- [x] Docker socket never exposed directly
- [x] VLAN DMZ with enforced inter-segment policy
- [x] Media stack with commercial-VPN-only egress
- [x] Dozzle log aggregation
- [x] Uptime Kuma, declared rather than clicked: every route watched at its
      backend, the certificate, DNS, and every scheduled job by the success it
      reports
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
   ├── Dozzle (live logs, via socket proxy)
   ├── Vector (durable log archive, optional remote sink)
   ├── Uptime Kuma (declared monitors, alerts through ALERT_URL)
   ├── Cloudflare DDNS updater (optional; keeps WG_HOST's A record)
   ├── gateway-heartbeat.timer (host) ──► HEARTBEAT_URL, off-site, every 5 min
   └── wg-easy (host netns)
```

| Network | Purpose | Internal |
|---|---|---|
| `gw_edge` | Traefik ↔ routed services | no |
| `gw_dns` | AdGuard ↔ Unbound (fixed at 172.28.1.53), and the standby sync's run container | no |
| `gw_identity` | Authentik ↔ Postgres | yes |
| `gw_socket` | Traefik/Dozzle/Vector ↔ socket proxy | yes |
| `gw_security` | Traefik ↔ CrowdSec LAPI + AppSec | no |
| `gw_ddns` | the DDNS updater alone, to public HTTPS and DNS and nothing else | no |

**The Pi is not the LAN's default gateway.** LAN clients route to the router;
the Pi's only NAT rule is DMZ→internet. It therefore sees DMZ traffic, VPN
traffic, and anything explicitly addressed to it — ingress on 80/443, DNS on
53, Squid on 3128. Anything premised on the Pi observing ordinary LAN egress —
a transparent proxy, traffic shaping, per-client accounting — does not work
without making the Pi the router, which puts every LAN↔WAN packet through one
1 GbE interface twice. The router's own required configuration is in
docs/05-router.md; three of this design's properties depend on settings that
exist only there.

Four things live outside Docker because they cannot live inside it: the
nftables policy, the CrowdSec firewall bouncer, the log rotation that has
to signal Traefik with `USR1` — which the socket proxy refuses by design
(`POST=0`) — and keepalived, when failover is on. keepalived has to add
`${DNS_VIP}` to the host's own interface, and it has to keep advertising while
Docker stops and restarts the very containers it is judging. Each is installed
by a script in `scripts/`, never by hand.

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
   container path but the list, `json`, `logs` and `stats` (§5). If a new
   service needs Docker access, add it to `gw_socket` and set `DOCKER_HOST`.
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
   middlewares, chains expanded, carry `lan-only` or `admin-only`, so a forward
   put back on the router by mistake publishes nothing. A TCP router carries
   an `ipAllowList` of `lan-only`'s or `admin-only`'s range, and there is no
   UDP router, which can carry no middleware at all. `gateway.nft` drops such
   callers before Traefik too. `chain-identity` stays confined to Authentik's
   own two routes, `authentik` and `authentik-outpost`, router by router.
   `validate.sh` enforces all three.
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
6. **`userland-proxy: false`** in `/etc/docker/daemon.json` on both the Pi and
   the media VM. Without it Docker may rewrite source addresses on published
   ports, which silently breaks `ipAllowList` and CrowdSec attribution.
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
    `gateway-admins` admits.
13. **Every Traefik router has an Uptime Kuma monitor, or a reason not to.**
    A monitor lives in `config/templates/uptime-kuma` and asks the address its
    router forwards to; a router with none is listed under `unmonitored` with
    why. `validate.sh` fails a router in neither, and a monitor asking anything
    but its router's backend.

---

## 4. Middleware chains

| Chain | Composition | Use for |
|---|---|---|
| `chain-internal` | headers, `lan-only`, compress | the LAN and VPN |
| `chain-authenticated` | CrowdSec, headers, `lan-only`, rate limit, compress, Authentik forward auth | the LAN and VPN, **and** a session |
| `chain-identity` | CrowdSec, headers, `lan-only`, rate limit, compress | **Authentik only** — see below |
| `chain-admin` | headers, `admin-only`, compress, Authentik forward auth | the admin range or VPN, **and** a session |

Every chain carries an `ipAllowList`, so no router answers the internet
whatever the router forwards (invariant 3). `chain-public`, the one chain
without one, went with the decision to publish nothing (§5).

```mermaid
flowchart LR
  REQ(["a request from the LAN<br/>or a WireGuard peer"]) --> R{"which router?"}

  R -->|"dmz-api"| CAUTH
  R -->|"authentik,<br/>authentik-outpost"| CIDT
  R -->|"dashboard, adguard, wireguard, dmz-web,<br/>jellyfin, seerr"| CINT
  R -->|"pve, apps, dozzle, status,<br/>every other media route"| CADM

  subgraph TRIP["crowdsec first, as a tripwire for a caller from outside"]
    direction TB
    CAUTH["chain-authenticated<br/>crowdsec, security-headers, lan-only,<br/>rate-limit, compress, authentik"]
    CIDT["chain-identity<br/>the same, without authentik"]
  end

  subgraph POS["position is the credential — no crowdsec, deliberately"]
    direction TB
    CINT["chain-internal<br/>security-headers, lan-only, compress"]
    CADM["chain-admin<br/>security-headers, admin-only, compress, authentik"]
  end

  CAUTH --> LAN(["lan-only = ${LAN_SUBNET} + ${WG_SUBNET}"])
  CIDT --> LAN
  CINT --> LAN
  CADM --> ADM(["admin-only = ${ADMIN_SUBNET} + ${WG_SUBNET}"])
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
body limit is what bounds it (§5). `chain-internal` and `chain-admin` put the
`ipAllowList` second, immediately after the headers, for the same reason. This
table listed CrowdSec last for two chains until the diagram was drawn against
`middlewares.yaml.tmpl` and disagreed with it.

`chain-internal` deliberately omits CrowdSec: internal ranges are whitelisted
anyway, and banning yourself out of the recovery tools is a bad failure mode.

**Recovery tools stay on `chain-internal`, not `chain-admin`.** Traefik's
dashboard, AdGuard and wg-easy must remain reachable when Authentik is down —
otherwise a DNS or identity outage prevents you logging in to fix the DNS or
identity outage. Everything else administrative uses `chain-admin`.

**`chain-admin` uses `admin-only`, not `lan-only`.** The two chains shared one
`ipAllowList` until the segmentation questions in docs/06-segments.md made the
consequence explicit: every consumer appliance on the LAN — a television, a
robot vacuum, a guest's phone, everything behind a bridged access point — was
inside the source range for Proxmox, Dozzle and the \*arr UIs, needing only an
Authentik session to go further. `admin-only` is `${ADMIN_SUBNET}` plus
`${WG_SUBNET}`. `chain-internal` deliberately keeps `lan-only`, because §4's
recovery property requires the whole LAN to reach the recovery tools, and
because Jellyfin is on that chain for the television. Seerr joins it for the
same household, signing people in through Jellyfin, and keeps its own login.
`validate.sh` asserts
both halves and rejects an `admin-only` range that covers `${LAN_SUBNET}`,
which would pass a name-only check while enforcing nothing.

`chain-identity` exists because Authentik serves the login page every
protected route redirects to, so it cannot sit behind its own forward auth.
Every household device signs in there — Jellyfin's single sign-on included —
so it admits `lan-only`, not `admin-only`, and the media VM's server-side code
exchange arrives from `${VM_MEDIA_HOST}`, inside `${LAN_SUBNET}`. It applies to
exactly two routes — `auth.${DOMAIN}` and the `/outpost.goauthentik.io/` prefix
on every name one label below `${DOMAIN}` — and validation fails it on any other
router, and the outpost's router on a rule that may answer a path outside that
prefix. Before this existed, those two routers had no chain at all, which is
how an invariant is broken quietly.

---

## 5. Decisions already made — do not silently revert

| Decision | Rationale | What a naive change would break |
|---|---|---|
| **Nothing is public but WireGuard.** The router forwards `${WG_PORT}/udp` alone; the DMZ's hosts, Authentik and every other route answer the LAN and WireGuard peers only | Every service here has a household audience that WireGuard already reaches, with a key held on the device; a public route adds an attack surface and a login page to the internet for no one who could not use the tunnel. WireGuard answers nothing to a packet it cannot authenticate, so the internet sees no service at all | Forwarding 80/443 again publishes nothing by itself — invariant 3 and `gateway.nft`'s drop stop it — but a route put on a chain without an allowlist would then be live: publishing anything is a reversal of this row, not an edit |
| **Two zones.** `${DOMAIN}` is private: AdGuard answers every name in it and publicly it holds no address records. `${WG_HOST}` sits in a public zone of its own and is the only public record | A public wildcard pointed the internet at a gateway that now serves it nothing; the only thing it still did was confirm each name existed. The wildcard certificate needs the zone on Cloudflare for DNS-01, never an address record | A `${WG_HOST}` inside `${DOMAIN}` needs the public record the zone exists not to have; `validate.sh` refuses it and `make smoke` fails a private zone that resolves publicly |
| **`${WG_HOST}`'s A record is kept by favonia/cloudflare-ddns 1.17.1**, optional, with **a token of its own** on `${WG_HOST}`'s zone, `PROXIED "false"`, IPv4 alone, unprivileged on a read-only root, from **a bridge of its own that reaches public HTTPS and DNS alone** | **Decided by the owner on 2026-10-03 (D2): the WAN address is dynamic**, so the record goes stale at the next lease while every check at home passes (§7.17). **Choice.** Two updaters were read at the tag each would be pinned at. timothymiller/cloudflare-ddns 2.2.0 lists the record on every cycle and resets its proxy status, and its TTL unless that is automatic (`src/cloudflare.rs` L303, L413-L417), but its Docker tag is not a pin: `image.yml` L48 re-pushes the `Cargo.toml` version from every push to master, and the image under `timothyjmiller/cloudflare-ddns:2.2.0` carries revision `7c6d5b4`, master on 2026-09-12, 21 commits past the `v2.2.0` tag (`6cb1e0c`), observed. It also runs as root by default and checks nothing in the trace it reads but the address. favonia's semver tags are built on a release alone (`.github/workflows/build.yaml` L8, L92), the image's revision label is the `v1.17.1` commit (`10895f1`), it publishes linux/arm64 among eight platforms, and runs as 1000:1000 from scratch, writing nothing. **Detection.** `cloudflare.trace` asks `/cdn-cgi/trace` at api.cloudflare.com, www.cloudflare.com and connectivity.cloudflareclient.com over IPv4 alone (`internal/provider/protocol/split_dialer.go` L29) and takes the first answer that passes: its `h` must be the host asked, `warp` not `on`, and the address outside Cloudflare's ranges (`cloudflare_trace.go` L165, L184, L217). The party trusted with the address is the one that holds the record; no third-party echo service. It does accept a private or CGNAT address as global (`internal/ipnet/ipnet.go` L107-L130); under CGNAT no inbound WireGuard works anyway. **Scope.** It lists and writes `A` records named exactly `IP4_DOMAINS` and nothing else (`internal/api/cloudflare_records.go` L259), so `${WG_HOST}`'s record and its duplicates are all it touches. It reads that name as UTS #46 maps it, case folded, a full-width letter or dot made ASCII, a final dot or an empty final `xn--` label dropped without a word, and leading or further final dots with a notice (`internal/domain/domain.go`, observed), so `validate.sh` holds `WG_HOST` to labels of ASCII letters, digits and inner hyphens with a final dot at most, which the mapping changes only in case, and reads it folded when it refuses one inside `${DOMAIN}`. A Cloudflare token cannot be narrower than a zone, so the token is `Zone:DNS:Edit` and `Zone:Zone:Read` on `${WG_HOST}`'s zone: the zone lookup is `GET /zones?name=` (`listZoneMeta`, L114, observed), which Cloudflare's schema grants to `Zone Zone Read` alone (cloudflare/api-schemas `openapi.json`, not checked against Cloudflare itself). Never `CF_DNS_API_TOKEN`: one token would give each container the other's zone, and revoking it would stop both. **Proxy status and TTL are fallbacks at this tag, not rules**: a record it creates is DNS-only at automatic TTL, while one that exists keeps its own (`internal/setter/setter.go` L130-L143), and a difference is only logged (`cloudflare_records.go` L59). Observed against a stand-in API: a proxied record moved to a new address was written back with `"proxied":true`. So no candidate both forces DNS-only and can be pinned; this one never makes a record proxied, `validate.sh` refuses any `PROXIED` but `"false"`, and `make smoke` fails a proxied `${WG_HOST}`. **Guard.** Profile `ddns`, named by `COMPOSE_PROFILES` in `.env` together with `CF_DDNS_API_TOKEN`, both or neither, and nothing but `ddns` there. Compose leaves a container running when its profile is switched off, through `up -d` and `down` alike (Compose v5.3.1, observed), so the stack step removes it. **Egress.** `gw_ddns`, with no other member. Docker's embedded DNS forwards from the container's own namespace (moby docker-v29.8.1 `daemon/libnetwork/resolver.go` L483-L499), so its lookups cross the bridge too; `gateway.nft` drops every private destination from it, accepts 443 and 53 out of `${LAN_IF}`, and drops the rest, above the VPN and bridge accepts, and `validate.sh` walks all three, for every protocol number and every interface out. Into it, as into every bridge, `forward` admits from outside the bridges only what Docker DNAT'd, and the updater publishes nothing (the row on what `forward` admits into the container bridges, below). The walk reads what the updater must reach as connections it addressed itself, never DNAT'd, and what it must not reach as either, since a connection to a port published on the host's address is DNAT'd onto another bridge. Its first cycle runs as the stack step starts it, and the next five minutes later. The rules and `gw_ddns` do not depend on the token, so the first reload after they arrive loads them whether or not it turns the updater on; when it does turn it on, that first cycle ran before them and reached nothing, so the firewall step restarts the updater whenever it loads a ruleset (`setup.sh` `step_firewall`). On a later reload that turns it on, the rules are loaded already and its first cycle succeeds. **Watch.** Nothing on `gw_ddns` reaches Uptime Kuma, and a push token is derived from the password, which Compose cannot compute, so the updater does not push. Kuma asks `1.1.1.1` for `${WG_HOST}` instead, and `validate.sh` requires that monitor while the updater runs; `make smoke` reads the updater's log for the address it last set and whether its newest cycle finished. **Hardening.** User `65534:65534` exactly, not the image's 1000:1000, which on Raspberry Pi OS is the first login account; `validate.sh` compares the whole string, since a uid read as text passes `00` or `0000`, which Docker runs as root (observed); no capability; `DELETE_ON_STOP "false"`. The token is in its environment, readable through container inspect, the class `CF_DNS_API_TOKEN` in Traefik's is in already: Compose refuses an environment-sourced secret in a read-only service ("`file` is the sole supported option", observed) | Reusing `CF_DNS_API_TOKEN` hands the updater the private zone's `_acme-challenge` and Traefik the public zone. A proxied `PROXIED` makes a new record proxied, which WireGuard cannot cross, and nothing then puts it back. Moving to timothymiller "to force DNS-only" trades it for a tag that moves under the pin. On `gw_edge` it would reach wg-easy's login and every routed service. `DELETE_ON_STOP` on deletes `${WG_HOST}` at every `make down`; `QUIET` on blinds `make smoke`. Without the stack step's removal, a cleared token leaves the updater running with it. Without the firewall step's restart, a reload that turns it on and loads its rules in the same run fails its own `make smoke` on the updater's first cycle |
| **Every Authentik login presents a second factor**, by the blueprint in `config/static/authentik/blueprints/` | Authentik's default flow skips its MFA stage for anyone without a device, which made the second factor optional per account. The blueprint sets that stage to force enrolment of a passkey or TOTP; mounted, it is versioned rather than clicked. Verified on 2026.8.3: a first login is made to enrol before it completes. The stage's settings are only half of it, so the comparison also reads what decides whether it runs: the brand that answers for `auth.${DOMAIN}` must sign people in through `default-authentication-flow`, which `require-mfa.yaml` now states because upstream's brand blueprint sets it once; that flow must run the stage before any login stage; and every policy on the flow or its stages must be the one upstream's own blueprint in the image binds there, compared by name and the hash of its code. Before, a deleted binding, a policy edited to `return False` or a brand pointed at another flow each left every login without a second factor while `--check` passed. Each was made on 2026.8.3 and named; the apply restored the brand, the binding and the code, and named for removal by hand a deny policy bound to the stage | An edit in the UI stands until the file changes, because Authentik re-applies a blueprint only on a new hash; `make smoke` reads the live stage with the rest of what the blueprints declare, and `make reload` applies them again. An extra policy binding is never removed by an apply, so `make smoke` names it until someone does |
| **Authentik is declared in blueprints**, `access.yaml`, `enrollment.yaml` and `require-mfa.yaml`, and converged by `scripts/authentik-blueprints.sh` on every install and reload | Clicked together, the providers, bindings and outpost were state no file recorded, lost on a rebuild and unreviewable. The worker applies a blueprint only on its first sight of the file and after the file changes, so what the files read from the worker's environment - `DOMAIN` in every host, the OpenID clients' secrets - reached nothing on a change, and an edit in the UI stood. The script reads Authentik back, compares it with the files as they resolve against `.env`, and applies only the ones that differ; `make smoke` runs the comparison daily. The worker's file watcher is not relied on: at 2026.8.3 neither a changed nor a new file under `/blueprints` was acted on within minutes, from the host or inside the container | Editing in the UI instead lasts until the next reload. Applying on every reload instead costs minutes each time (below) |
| `authentik-blueprints.sh` holds **every OpenID client by its provider's name**, and names a live OpenID provider no blueprint declares | It held one: the last `oauth2provider` it read in `access.yaml` was the client, and it read back only the provider named `Jellyfin`, so a second client would have had Jellyfin's comparison, `validate.sh`'s Jellyfin checks and the media parity check read its redirect URI and bindings. Now the declared and the live state each map a provider's name to its client, every client is compared on the same keys, its secret by hash and named by the `.env` variable its `!Env` reads, and the profile-scope rules (`profile_drift()`) and `validate.sh`'s Jellyfin checks read Jellyfin's by name. Every live OAuth2 provider is read, so one made in the UI is named until it is deleted there or declared: an apply never deletes one. Proved without Authentik, on a live state built from the declaration: nothing differed, and a missing Jellyfin provider, a changed secret, a removed binding and another redirect URI were each named in the words the single-client comparison used; an undeclared provider was named | Reading one provider by name again leaves every other client unchecked, and a second `oauth2provider` in `access.yaml` would replace Jellyfin's in every check |
| **The `authentik` step waits on progress, not a clock** | A first start runs some 780 migrations: measured on an x86 test host, the table went from 0 to 777 between 30 s and 126 s, the server turned healthy at 133 s and the worker at 167 s. On a Pi 4 it had 341 applied at three minutes and all 777 by eleven. A fixed timeout is too short there and far too long for a crash. The step reads the migration count and Authentik's own state every ten seconds, reports each minute, and stops, with the log lines that say why, at the first sign it will not arrive: a container gone or stopped, two restarts, or ten minutes without a change (`STALL_TIMEOUT`). A command that is not one, and a worker given the wrong database password, both restart in a loop and were caught within a minute. Every probe is bounded and time is wall-clock, because `ak shell` against a database that accepts and never answers waits for ever, which a paused Postgres reproduced | A fixed fifteen minutes can fail a slow first start, and lets a crash loop cost a quarter of an hour. An unbounded probe hangs the install, and every `make smoke` after it |
| **A docker command under `timeout` gets its stdin from `/dev/null` or a pipe**, never the terminal | `timeout` runs its command outside the terminal's foreground process group, and `docker compose exec`, `docker compose run` and `docker exec -i` read stdin. From a terminal, which is how `setup.sh` runs, such a command is stopped by SIGTTIN when it reads, and lasts until `timeout` kills it: on a Pi every Authentik probe took its whole 190 s, printed bash's `Killed` report, and read as a database that was not answering. Kuma's readiness probe could never pass. The same calls from systemd, which has no terminal, and from a test harness without one, were instant, which is how it shipped. Reproduced under `script`: 20 s and exit 137 against 0 s with `</dev/null`. `validate.sh` fails any such call left reading the terminal | Dropping the redirect passes every test run without a terminal, and hangs every install that has one |
| **`gateway-admins` gates every `chain-admin` application**, and `akadmin` joins it once, when the blueprint creates the group | An application with no binding admits every authenticated user (`empty_result = True` in the policy engine), and once invitations exist every household member is one, inside `admin-only` whenever they are on WireGuard. Tested at 2026.8.3: a `jellyfin-users` member was refused Sonarr and admitted to the unbound DMZ API and to Jellyfin; `akadmin` was admitted to Sonarr and Proxmox and refused Jellyfin. `state: created` leaves later membership to the UI; the `!If` keeps a deleted `akadmin` from failing the blueprint, which Authentik validates even for an entry it skips. A group binding also admits the members of every group below the bound one (`User.all_groups`, `core/models.py:416-418` at 2026.8.3), and a group's parents can be set from a blueprint or the UI: observed at 2026.8.3, a `jellyfin-users` member was admitted to Proxmox, Sonarr and Dozzle once `jellyfin-users` had `gateway-admins` as a parent, and the comparison saw nothing. Now `validate.sh` fails a household group at or under `gateway-admins`, and `make smoke` one put there in the UI. The bindings are read as Authentik reads them: negated, disabled or deleted, and however the application is named. An application's bindings live in `access.yaml` beside it, the file a differing comparison applies; one in another blueprint, or bound only under a condition, is refused rather than guessed at | Removing a binding, or binding a household group, gives the household the \*arrs, Proxmox and Dozzle's logs, where Dozzle has no login of its own. So does giving a household group a parent under `gateway-admins` "to organise the groups", with every binding still reading `gateway-admins` alone |
| **One provider per host**, in *forward auth (single application)* mode, not one for the domain | A domain provider sets its session cookie on `${DOMAIN}`, which every name then receives - the DMZ's `www` and Jellyfin included - so a compromised DMZ host could replay an administrator's session. Per host, each cookie stays on its host, and a host with no provider answers 404 from the outpost (observed), closed rather than open | Switching to a domain provider "to add a route without editing access.yaml" shares every administrator's session with the least trusted hosts |
| Every provider states **no unauthenticated paths, no cookie domain and no sign-in flow of its own**, and `--check` fails any it finds | The outpost answers 200 with no session for a path matching a forward-single provider's `skip_path_regex`, honours `cookie_domain` in every mode, and a provider's `authentication_flow` replaces the brand's (`src/outpost/proxy/application/handlers/forward.rs:117-119` and `src/outpost/proxy/allowlist.rs`, `src/outpost/proxy/mod.rs:231-235`, `authentik/policies/views.py:94-95` at 2026.8.3). No blueprint set them and nothing read them, and the importer updates partially, so an "Unauthenticated Paths" of `.*` on Dozzle passed `make smoke` and survived every reload. Now the anchor states them, an apply resets them, `--check` fails a value whatever a blueprint says, and `make validate` fails a blueprint that sets one. On 2026.8.3 each, set on a provider, was named and reset | Declaring a skip path "for one API client" is the path-split exemption the row above rejects, and `--check` keeps failing it |
| **The outpost is never sent `Authorization`**: the `authentik` middleware's `authRequestHeaders` names the session cookie and `User-Agent` alone, and the outpost router leaves out `/outpost.goauthentik.io/auth/`. `intercept_header_auth` stays off | The 2026.8.3 outpost signs in an `Authorization` header, Bearer or a Basic app password through the `client_credentials` grant, which runs no flow and so no second factor, whatever `intercept_header_auth` says (`src/outpost/proxy/auth.rs:226-269`; the flag only picks a 401 over the sign-in redirect, `src/outpost/proxy/application/handlers/mod.rs:149-157`). Forward auth sent the client's header, and the outpost router handed a client the forward-auth endpoints directly; run on 2026.8.3 behind Traefik v3.7.13, an app password reached a chain-admin backend as its owner either way, and each now ends at the sign-in redirect. The application still receives the header from the request, which the \*arrs' and Proxmox's own logins need; the flag stays off as upstream advises for them | An empty `authRequestHeaders` sends every header; adding `Authorization` to it, or `/auth/` back to the outpost router, reopens a sign-in without the second factor to anyone holding an app password, which any user can make. `make validate` fails all three |
| The embedded outpost's **`authentik_host` is set** by `access.yaml` | With it empty, the embedded outpost at 2026.8.3 redirected the browser to `http://localhost/application/o/authorize/` (observed), whatever `AUTHENTIK_WEB__BASE_URL` says | Clearing it breaks every forward-auth sign-in while every check of the routes still passes |
| **Invitations replace Wizarr**: `make invite` makes a single-use, expiring link to `household-enrollment` | Wizarr made local Jellyfin accounts, with passwords of their own and no second factor, outside Authentik. The flow refuses anyone without a valid invitation, writes the account into `jellyfin-users` alone, holds the password to the default password-change policy, and runs the shared MFA stage before the login stage, so no session exists without a second factor. Tested: no invitation, an expired one and a spent one were refused; a weak password was refused. Every policy on the flow or its stages is compared too, and any is a fault: a policy that skips the invitation stage skips it for everyone | Letting the flow continue without an invitation, or making it the brand's enrollment flow, opens sign-up to anyone who reaches `auth.${DOMAIN}` |
| **Jellyfin knows an SSO account as `sso-<username>`**, and an invitee's username is **lower-case and unique ignoring case** | selfhost-media's SSO plugin signs `preferred_username` in as whichever Jellyfin account bears that name, ignoring case (`GetUserByName` compares `ToUpperInvariant`), and links the two for good. With the bare username, an invitee who typed `Jaydon` beside `jaydon`, or the name of the local administrator selfhost-media keeps for a lost device, signed in as that account. Jellyfin's client now has a profile scope of its own, upstream's code verbatim, comment included, with the prefix on its `preferred_username` line, compared by the hash of its code; `household-enrollment` refuses a username outside `[a-z0-9][a-z0-9._-]{0,39}` or equal to an existing one ignoring case; and `--check` names usernames that differ only in case, which only an administrator can now make. The converge and `--check` also judge the declaration (`profile_drift()` in `authentik-blueprints.sh`), so a fault in it stops the `authentik` step: the client must list that scope and no other profile scope, since Authentik merges every profile scope a client lists, ordered by scope name alone (`providers/oauth2/views/userinfo.py` at 2026.8.3), so a second one may decide the claim; and the copy's `preferred_username` line, found by its key however that is quoted, must put `"sso-" + ` before its value. `--check` also holds the copy to upstream's as Authentik runs it, the row managed as `goauthentik.io/providers/oauth2/scope-profile`, and names the lines that differ: the `preferred_username` line must be upstream's with `"sso-" + ` inserted after its colon and upstream's own spacing, and the rest must hash the same with only line endings and trailing whitespace set aside, since a comment or an indentation upstream changes is still a change to copy. The row, not the image's `blueprints/system/providers-oauth2.yaml`, because `--check` already reads Authentik's models in the worker and the row is the code that runs. It is rewritten from that file as the worker starts on an image whose file changed (`blueprints_discovery`, sent on start-up) and on every apply of `access.yaml`, whose meta entry applies that blueprint whatever its hash (observed: a crafted row was put back), so until one of those `--check` still reads the previous version's, and an edit to the managed row through the API, which Authentik permits, is named as upstream's. A converge does not stop on that comparison, since only an edit to `access.yaml` follows upstream; `make smoke` names it. On 2026.8.3: `Akadmin` and `jaydon` beside `Jaydon` were refused, and the scope gave `sso-Jaydon`. Its first comparison named upstream's three comment lines, which the copy had dropped; restored, `--check` passed, and a worker started on a `providers-oauth2.yaml` with one line changed rewrote the row and was named. A second profile scope on the client, and a copy that dropped the prefix to match an upstream line re-spelt without its space, each failed the converge and `--check`. Depends on selfhost-media, which this checkout cannot see: its plugin must read `preferred_username` (the plugin's default `DefaultUsernameClaim`), and no local Jellyfin account may be named `sso-` anything | Mapping the bare username again hands an invitee whichever Jellyfin account their chosen name matches, the local administrator included. Relaxing the enrollment rule to mixed case or Unicode lets two names that Python and .NET case differently through |
| An apply **detaches the embedded outpost's providers inside its own transaction**, and runs in the live worker | Each save of a provider an outpost serves rebuilds that outpost's permissions for every provider, and queues the worker another rebuild. Applying `access.yaml` with `ak apply_blueprint` took 9½ minutes and then died of a deadlock against those queued rebuilds (observed); detached, the file applies in about a minute and the three together in under two, four times in a row with the worker running. The outpost is never seen empty, because `access.yaml` reattaches the providers before the commit. Stopping the worker instead avoided the deadlock but lost applies it had queued on a first start: `Default - Brand` stayed unapplied until the hourly discovery. A deadlock still comes when the worker is busy with the same rows: twice in a row on a test host where its file watcher had just acted on an edit to `access.yaml`, and twice in a row right after a first start, against the outpost permission rebuilds the worker's own first pass had queued (Postgres logged both sides deleting from `guardian_rolemodelpermission`); a converge a minute later applied cleanly. It is an `OperationalError`, which the importer does not catch (`_save_with_retry` and `apply` catch `IntegrityError` alone at 2026.8.3), so the apply now names it and is tried twice more, a minute apart, where before `ak shell` died with no reason given and nothing retried. Each apply is bounded at `APPLY_TIMEOUT`, 30 minutes, inside the worker and out; a paused Postgres ended one in seconds past its bound (observed). An `access.yaml` apply took about two and a half minutes on that x86 host | Replacing the script's apply with `ak apply_blueprint` brings back both the minutes and the deadlock. An unbounded apply holds the authentik step for ever against a database that stops answering |
| `akadmin` is made from **`AUTHENTIK_BOOTSTRAP_PASSWORD`** by Authentik's own bootstrap blueprint, the value is **required**, and `akadmin` is **deactivated, never deleted or renamed** | On an empty database the initial-setup wizard was the one step before the blueprints could work. The worker applies the bootstrap blueprint as it starts, while Authentik has not recorded its setup (`core/setup/signals.py` at 2026.8.3), and does so before it takes any task (`lifecycle/worker_process.py` emits `process_boot` before `worker.start()`), so `akadmin` exists before a blueprint here first applies; a first start without the old dependency on it put `akadmin` in `gateway-admins` (observed). Started with the value empty, the worker skips it, `akadmin` is made with no usable password, and `/` sends every visitor to the initial-setup flow, which offered an anonymous client `akadmin`'s password (observed). So Compose requires the value, `.env.example` ships a placeholder `make validate` refuses, the env step removes an `.env` it could not fill, and `--check` fails while the setup is unrecorded. `access.yaml` no longer applies the bootstrap blueprint as a dependency, and the script disables its instance: either one made a deleted `akadmin` again, a superuser with this password and no device, on every apply of `access.yaml` and on the first discovery after an upgrade that changed the file (both observed). A blueprint cannot disable it: an entry for the instance must name its path, and the serializer then waits on a worker task that the open transaction hides (`ResultTimeout`, observed). The script writes that one row by itself rather than inside `access.yaml`'s apply, which it would otherwise cost every first start. Disabled is not enough, as this row once claimed. Authentik's own `Default - Events Transport & Rules` blueprint applies it by path as its first entry, and the meta entry never asks whether the instance is enabled (`blueprints/v1/meta/apply_blueprint.py` at 2026.8.3). So an upgrade that changes that file, which 2026.2 did, or a restore of an older dump into a newer image, makes a deleted or renamed `akadmin` again, in `authentik Admins` alone, with the password from the worker's environment and no device. Observed at 2026.8.3: with the instance disabled, `akadmin` deleted and that blueprint's hash made stale, the restarted worker made it again within two minutes. Its user entry is `state: created`, so an account still named `akadmin` is left alone whatever it holds: deactivated, it signs nobody in and keeps the name taken, and it stayed so through the same re-apply (observed). The converge and `--check` name any active account that can sign in as a superuser and is not in `gateway-admins`, which is what a remade `akadmin` is and nothing here makes; `--check` also names one with no device, which an install leaves until its first sign-in. Both were run against that database: before, `--check` passed it. `validate.sh` fails a blueprint here that applies the bootstrap or the events blueprint, by name or by path, or an instance it names any other way. It and the Jellyfin secret are in the worker's environment only: the server applies no blueprint | Generating it into an existing install's `.env` records a password `akadmin` never had, which is harmless while an account named `akadmin` exists and is the remade one's password if none does. Making it optional again reopens the initial-setup flow on the next empty database. Deleting or renaming `akadmin` invites it back at the next upgrade, a superuser whoever holds the password can enrol a device for. Applying the bootstrap blueprint from a file here, or enabling its instance, brings it back at once |
| CrowdSec bouncer in **`stream`** mode | Caches decisions locally; a LAPI outage degrades to stale data, not blanket 403s | Switching to `live` makes CrowdSec a hard availability dependency for all ingress |
| Traefik depends on CrowdSec with `service_started`, not `service_healthy` | Follows from stream mode | Reintroduces a 30–60 s boot stall and a single point of failure |
| Authentik runs **on the Pi**, not a VM | The gateway must not depend on the thing it is a gateway to | Moving it means Proxmox downtime breaks authentication, including the route used to fix Proxmox |
| Media VM is on the **LAN**, reached over WireGuard, as everything is | DMZ policy drops DMZ→LAN, so a DMZ media VM cannot mount LAN storage | "Fixing" this by allowing SMB/NFS through the DMZ boundary removes most of the DMZ's value |
| **No path-split auth exemptions** for media APIs | Every exempted prefix is trusted to the application and drifts between releases. A provider answers for a whole host, so every route to it shares one application and its bindings: a path on a looser chain beside a `chain-admin` route answers more of the LAN, and the household binding it seems to need opens the admin route too. `validate.sh` fails one, reading each rule as Traefik matches it: `Host` without regard to case and a `*.` as one label, `HostRegexp` as a search, and `&&`, `||` and `!` as written, so a rule that names no host, negates one or adds a path with `||` answers every name; one it cannot parse counts as answering every name too. Authentik's outpost prefix on `chain-identity` is the one route allowed on every host | Reintroducing it creates an unauthenticated surface that grows silently. Adding `pve.${DOMAIN}/novnc` on `chain-authenticated` for a client that cannot sign in puts Proxmox one binding away from the household |
| The media VM is **its own repository**, selfhost-media | It has an install order, validator, backups and pins of its own, none of which `vms/media/` had | Copying it back in splits one stack across two trees again; `validate.sh` compares the routed ports and the shared values with a sibling checkout instead |
| **WireGuard peers reach the media and apps VMs through Traefik only**, SSH aside: `forward` drops `wg0` to `${VM_MEDIA_HOST}` and `${VM_APPS_HOST}` above the `wg0` accept | wg-easy masquerades peers to `${PI_LAN_IP}`, the one address each VM admits, so only the Pi can tell a peer from a route. The apps VM had no drop until the L4 audit: in a network namespace stand-in a peer reached its 8080 past `chain-admin`, logged there as `${PI_LAN_IP}`. `validate.sh` checks both rules, that each drops every port but 22 over TCP and UDP alike, their order, and that the `wg0` accept still grants peers 22 on each. A VM added to the file provider needs a third | Removing it, or moving it below the accept, puts every peer past `chain-admin` with only each app's own login in the way |
| Configuration is **templated** from one `.env` | Traefik static config and Squid cannot interpolate env vars | Hardcoding values scatters the domain and IPs across a dozen files |
| DMZ is a **VLAN sub-interface**, not macvlan | macvlan containers cannot reach the host; the VLAN is switch-enforced | A macvlan "DMZ" is not a security boundary |
| Media stack DNS resolves **through the commercial tunnel** (gluetun's DNS over TLS, in selfhost-media) | Resolving via AdGuard would leak every tracker hostname from the home address while traffic left via VPN | Pointing it at AdGuard for "consistent filtering" reconstructs exactly what the tunnel hides |
| gluetun's outbound exceptions: **none by default**, a `/32` at most, never the Pi | A download client is the most likely to be exploited and least entitled to reach a NAS, and the Pi is a resolver: an exception to it is a DNS path outside the tunnel. selfhost-media's `validate.sh` refuses both | Widening to the LAN `/24` gives a compromised client the whole network |
| **Rejected: tunnel brokers** (e.g. Pangolin) | Requires a public VPS to be useful, and exists to publish services, which this gateway no longer does | Adding one back reintroduces a dependency the user explicitly removed, and reopens the ingress the first row closed |
| Jellyfin stays on `chain-internal`, and **signs in through Authentik by OIDC**, not forward auth | Forward auth breaks non-browser clients. selfhost-media's SSO plugin takes the Authentik login, second factor and all, in a browser, and a television or phone app signs in by Quick Connect, approved from that session | Putting Jellyfin on `chain-authenticated` or `chain-admin` breaks every TV and mobile client |
| LAPI published on **`127.0.0.1:808` only**, a port below 1024 | The host bouncer is not a container and cannot use `gw_security`; loopback keeps the API off every real interface. Docker DNATs the publish for a packet from any interface, though, so one sent to `127.0.0.1:808` with this Pi as next hop reaches the LAPI unless something drops it: Docker's `raw` rule by default, and `forward`'s drop of what was addressed to `127.0.0.0/8` whatever Docker does (the row on what `forward` admits into the container bridges). The port is privileged because the bouncer runs as root, speaks plain HTTP with nothing to authenticate the server, sends its key on every pull and enforces whatever decision stream comes back. At 8080, above `ip_unprivileged_port_start`, any local account could take the port whenever `gw-crowdsec` did not hold it — at boot before Docker publishes, in the recreate of `make restart` or `make update`, during a restore — and answer as the LAPI. Reproduced: a listener running as `nobody` received the firewall key from `bouncer-setup.sh`, which reported a LAPI that accepts it. A ban forged that way is deleted by no later delta and appears in no `cscli decisions list`. Below 1024 only root can take the port, which on this Pi also means the `docker` group, root by another name, and wg-easy, a host-network container with Docker's default capabilities whose admin is root on the host network already (the wg-easy row below). While the container runs Docker holds the port itself: `dockerd` listens on it behind a filter that drops every connection, so the DNAT reaches the container (`listenTCP` in `portallocator/osallocator_linux.go`, kept open by `mapPorts` while the userland proxy is off, at docker-v29.8.1; `ss` named `dockerd` on 29.6.2, observed). So `bouncer-setup.sh` sends no key unless `ss` names `dockerd` or `docker-proxy`; it and `make smoke` refuse an `ip_unprivileged_port_start` at or below the port; and `make validate` fails a publish that is not the bouncer's `api_url`, sits above 1023 or leaves loopback | Binding it to the LAN address hands anyone on the LAN the ability to add and delete decisions. Moving it back above 1023 "to match the container's port", or lowering `ip_unprivileged_port_start` for a rootless tool, lets any local account pose as the LAPI to a root process during every recreate. Changing the port in `stacks/security.yaml` or the bouncer's template alone leaves the bouncer pulling from a port nothing publishes |
| CrowdSec whitelist is **rendered from `.env`**, not static, is the **only** one, and **leaves the DMZ out** | It listed the subnets a second time; changing `LAN_SUBNET` used to leave the LAN un-whitelisted and CrowdSec then bans your own devices. The image also installs `crowdsecurity/whitelists`, which spares 10/8, 172.16/12, 192.168/16 and 127/8, so the DMZ was whitelisted twice. `DISABLE_PARSERS` removes that list at every start (`prepare_hub` in `docker_start.sh` at v1.8.1), so it goes from a fresh `gw_crowdsec_config` and from one an earlier start populated alike, both observed, and the rendered file keeps loopback in its place. `${DMZ_SUBNET}` is out on purpose: the DMZ is the segment trusted least, and `gateway.nft` lets it reach Traefik, so a DMZ host that probes the routes earns a decision, and the host bouncer drops everything it sends through the Pi, its replies to `dmz-web` and `dmz-api` included. Run against v1.8.1 with `cscli explain`: with the DMZ taken out of this file alone, a DMZ source was still whitelisted, by the image's list; with that list disabled it reached the scenarios, while LAN, VPN and container sources stayed whitelisted. It is a parser whitelist, so it spares sources in the logs CrowdSec reads and no decision that arrives another way: the Central API's community blocklist (`ApplyApicWhitelists`, `pkg/apiserver/apic.go:850-878` at v1.8.1, consults only `capi_whitelists_path` and allowlists), `cscli decisions add`, and the console's orders all reach the bouncers for any address (run). `make validate` reads the rendered file as YAML, as CrowdSec does, and fails a whitelist entry that covers `${DMZ_SUBNET}`, however it is quoted, commented or listed, any `expression`, which can spare the DMZ where no address shows it, a file in which it finds no whitelist at all, and a `crowdsec` service that keeps the image's list | Reverting to a static file recreates a drift that only shows up as a self-inflicted ban. Re-adding `${DMZ_SUBNET}`, or dropping `DISABLE_PARSERS`, makes a hostile DMZ host unbannable while this file still reads as if it were not |
| **No third-party CrowdSec parser for Authentik**, so identity-provider and SSH brute force produce no decision, accepted | Decided with the user on 2026-10-03 (§7.6 (a), (d)). The hub's Authentik support is a third-party author's (`firix/authentik`, whose parser reads `client_ip` from the server's log), and here it could ban no one, because no source outside the whitelist reaches Authentik or sshd. Authentik publishes no port. Its sign-in is served on `chain-identity` alone, whose `lan-only` admits `${LAN_SUBNET}` and `${WG_SUBNET}`; every forward-auth request comes after its own chain's allowlist; and its other callers are `gw_edge` containers, in `${DOCKER_SUBNET}`. No entry point trusts a caller's `X-Forwarded-For` (`DeleteXForwardedHeaders`, `forwarded_header.go` at v3.7.13), so the address Authentik logs is the one Traefik saw, except where an outpost names the client: a request carrying an outpost's service-account token may set `X-authentik-remote-ip` (`_get_outpost_override_ip`, `authentik/root/middleware.py` at 2026.8.3). Only the LDAP and RADIUS outposts do (`DelegateClientIP`, `internal/outpost/flow/executor.go`), and neither runs: this Pi has the embedded proxy outpost alone, and selfhost-media's LDAP outpost was retired on 2026-10-03. sshd is admitted from `lo`, `wg0` and `@trusted_admin` alone. The DMZ reaches neither: `gateway.nft` lets it reach Traefik's 80 and 443, where `lan-only` refuses it before Authentik is asked, and `input` drops it before sshd. That refusal is judged already: the `crowdsec` middleware sits ahead of `lan-only`, and the access log's 403s feed `crowdsecurity/http-probing` | Adopting the parser reads as identity-provider protection and bans no one, the shape of the Authentik acquisition and the `auth.log` mount that the host-log row below records removing, at the cost of a third-party author's parser and scenarios in the agent. It would start to ban only once a source outside the whitelist reaches Authentik, through a chain that admits the DMZ or a forward put back on the router, which is when this is revisited. Inside the trusted ranges the controls stay Authentik's second factor and sshd's own settings |
| Whitelist rendered to `config/rendered/`, bind-mounted as **one file** | CrowdSec owns `/etc/crowdsec`; a volume mounted over `parsers/s02-enrich/` would hide every hub parser installed there | Mounting the directory instead disables `whitelist-good-actors` and the enrichment parsers without any error |
| `crowdsecurity/seo-bots-whitelist` is **disabled** | `whitelist-good-actors`, which `crowdsecurity/linux` also pulls in, spares any overflow whose `reverse_dns` ends in a search-engine crawler's domain (hub `postoverflows/s01-whitelist/crowdsecurity/seo-bots-whitelist.yaml`), and v1.8.1 fills that from a bare PTR lookup with no forward confirmation (`pkg/parser/enrich_dns.go:26`; `ForwardConfirmedNames` serves only AppSec's `MatchKnownBot`). A caller who controls its own reverse zone, as most VPS providers allow, sets `crawl-1.googlebot.com.` and is never banned. Run on v1.8.1 with the stack's collections and a stand-in reverse zone: that source's `http-probing` overflow was "whitelisted, reason [good bots]" while its neighbours got 4 h bans, and the resolver was never asked for the forward name; with `DISABLE_POSTOVERFLOWS` it was banned, and stayed so across a restart's hub upgrade. Nothing is published, so no crawler reaches Traefik and the whitelist could spare only a spoofer. Removing the item taints `crowdsecurity/linux` and `whitelist-good-actors` (`pkg/cwhub/sync.go:392-396`, the taint passed to ancestors at `item.go:413-439`), and neither the entrypoint's `COLLECTIONS` install nor its `cscli hub upgrade`, which runs without `--force`, downloads a tainted item (`pkg/hubops/download.go:47-50`): those two collections stay at the version first installed. Their members are installed items of their own and still move with the hub, but one added to either collection upstream is never installed. `make validate` fails a `crowdsec` service that does not disable it | Dropping the setting lets any caller with a PTR of its choosing escape every scenario-based ban, the day anything is reachable from the internet; a DMZ host cannot do it today only because public resolvers answer RFC 1918 reverse zones themselves. `cdn-whitelist` matches Cloudflare's ranges, not names, and stays: nothing it spares can reach Traefik |
| **No host log is mounted into CrowdSec**, and SSH brute force is not a detection source | The host's `/var/log` was mounted read-only so `crowdsecurity/linux` could read `auth.log`, and `host-prep.sh` installed rsyslog to fill it. No decision could come of it: only `@trusted_admin`, `${LAN_SUBNET}` (or `${ADMIN_SUBNET}` inside it, with `TRUSTED_ADMIN_NARROW=1`) and `${WG_SUBNET}`, reaches sshd in `gateway.nft`, and both are whitelisted. It read as SSH protection and banned no one, which is why the Authentik acquisition went, and it handed an internet-facing parser every host log. Taking the trusted ranges out of the whitelist for sshd alone was the alternative, and is rejected: a decision drops every packet from its source, so a mistyped password would cut the operator's own device, or phone over WireGuard, off DNS, SSH and every recovery tool, which is why §4 keeps CrowdSec off `chain-internal`. `crowdsecurity/linux` stays in `COLLECTIONS` mainly for `syslog-logs`, whose `crowdsecurity/non-syslog` node is the only s00-raw parser that passes the Traefik and AppSec streams on: it sets `evt.Parsed.program` from the acquisition's `type` label, which `traefik-logs` and `appsec-logs` filter on (hub `parsers/s00-raw/crowdsecurity/syslog-logs.yaml:33-47`, `crowdsecurity/traefik` not pulling it). It also brings the date and GeoIP enrichers and `whitelist-good-actors`. §7.6 records SSH as undetected | Re-adding the mount and the acquisition brings back a detection that cannot fire. Making the trusted ranges bannable for SSH lets one fat-fingered login lock the operator out of the recovery path. Disabling `crowdsecurity/linux`, through `DISABLE_COLLECTIONS` or `cscli collections remove`, leaves every Traefik and AppSec line unparsed at s00-raw with no log line, and takes the enrichers and `whitelist-good-actors` with it even when `PARSERS` lists them (run on v1.8.1: 3 of 3 lines unparsed per source, an empty parser table, no warning). Dropping it from `COLLECTIONS` alone changes nothing, since the image installs it at build (`Dockerfile:27`) |
| **Vector**, not Loki or a full log stack | Dozzle keeps nothing. Vector adds one small process, writes compressed day-partitioned NDJSON, and can ship off-box; a query stack costs several hundred MB the Pi is already spending on Authentik. Each record is filed under the `${TZ}` day of its own time, not the day Vector read it or Squid's entrypoint repeated it: the access log's `time`; for Squid, the `%ts` that opens an access-log line or the local stamp that opens a `cache.log` line; Docker's stamp for the rest. A record on a stamp other than its own carries `gw_time_from`: `read` for a Traefik line with no readable `time`, which is also reported at warn, and `docker` for a `gw-squid` line with neither stamp, whose repeat is still filed under the day of the restart (§7.27). The off-box sink takes its events through `remote_redacted`, which blanks credentials in query strings (`api_key`, `itoken`, `code`, `state`, `password`, `secret` and any name ending in `token`) on the way out only. The access log and the archive keep them, because CrowdSec's scenarios read query arguments. Traefik keeps every query parameter in `RequestPath` by default: at v3.7.13 `queryParameters` defaults to keep (`pkg/observability/types/logs.go` L113-L115 and L145-L151), and `pkg/middlewares/accesslog/logger.go` L238-L253 copies `RawQuery` into `RequestPath` when it is kept. Jellyfin's web client opens its websocket with `?api_key=` and its access token. Traefik's JSON writes `&` as `\u0026`, because logrus v1.9.4 escapes HTML by default, so that is a separator too; `vector test` on 0.58.0 showed both forms blanked | Adding Loki + an agent for a household-sized log volume trades real memory for a search box. The durability claim is per-source: the Traefik access log is a `file` source and is checkpointed, but `docker_logs` stamps `now_timestamp` at start and writes no checkpoint, so container logs produced while Vector is down are lost and no option changes that. Pointing the remote sink back at `traefik_stream` hands every Jellyfin session's token, the administrator's included, to the log host. Dropping the time parse from `traefik_stream` or `container_stream` files a backlog read after a restart across midnight, or the lines Squid's entrypoint repeats when it starts after one, under the day they were read |
| CrowdSec reads the access log **from its end at every start**, and nothing replays what it missed | In tail mode the file source seeks to the end, both for a file found at start and for one created later (`pkg/acquisition/modules/file/run.go:260-267` at v1.8.1), and it keeps no offset; no option changes it, and cat mode is one-shot. Run with v1.8.1 and this `acquis.yaml`: twenty probing lines appended while the agent was stopped were never read and raised nothing, while twenty appended after its start were read and banned. So requests Traefik logs while `gw-crowdsec` is stopped, recreated (`make reload`, `make render`, `make restart`, an image bump), running its entrypoint's hub steps or crash-looping (§8) are never analysed, and nothing says so. AppSec is unaffected. `access.log` and Vector's archive still hold the lines: `docker exec gw-crowdsec crowdsec -c /etc/crowdsec/config.yaml -dsn file:///var/log/traefik/<cut> -type traefik -no-api` replays a cut, repeating the alerts and bans of any line it had already analysed (run) | Making Traefik wait for CrowdSec with `service_healthy` would close only the first bring-up's window and keep every route down for as long as the agent's DNS crash loop lasts (§8). Treat a quiet `cscli alerts list` after a restart as a gap, not as quiet |
| **The router's management answers `${ADMIN_SUBNET}` alone**, and `make smoke` probes it from the Pi: UPnP, NAT-PMP or PCP, SNMP on `public`, SSH, Telnet and the web UI | Everything on the Pi reaches the LAN as `${PI_LAN_IP}` - the host, every container once masqueraded, every WireGuard peer - so the router cannot tell a compromised container from the Pi, and must refuse that address all of it. UPnP is probed by unicast M-SEARCH: the replies to a multicast one come from the router's own address, which conntrack does not match to the group, so the Pi's input chain drops them and the check could never fail. A router that answers nothing and has no ARP entry is a skip, not a pass. Verified against a namespace playing the router, exposed, closed, silently dropping and absent | Probing by multicast passes whatever the router runs. Admitting the Pi to the router's UI hands it to every container, and to every peer, whose masquerade makes them the Pi |
| **Containers never reach the router itself**: `forward` drops the `gw-*` bridges' traffic to `${ROUTER_IP}`, and to `100.64.0.0/10`, beside the DMZ's | None has a reason to: their DNS goes to public resolvers and their traffic only passes through the router. The router's own restriction is the control that covers the host and the peers too; this one does not depend on the router getting it right, but only as far as an address can name the router. Under CGNAT its WAN address is in `100.64.0.0/10`, which the containers' drop and the DMZ's private-range drop both cover. A public WAN address cannot be named when the ruleset renders, so a router that answers its management on that address to LAN-side traffic is reachable from every container and DMZ host, and only a router-side restriction by source refuses them (docs/05-router.md §11). `100.64.0.0/10` is a tailnet's range too, and the drop stays whole: an exception would let every container on the bridge, not the one that wanted it, reach whatever answers there, so `validate.sh` refuses `ALERT_URL`, `LOG_REMOTE_URL`, `DOZZLE_REMOTE_HOSTS`, `PROXMOX_HOST`, `VM_APPS_HOST`, `VM_MEDIA_HOST`, the DMZ hosts, `${STANDBY_LAN_IP}` and `${DNS_VIP}` at a literal address in it, an IPv4-mapped IPv6 one included, which Uptime Kuma, Vector, Dozzle, Traefik and adguardhome-sync would otherwise meet only when it was first needed, and a `${LAN_SUBNET}` that overlaps it, and notes a `*.ts.net` name, which it does not resolve. `HEARTBEAT_URL` is not refused: only `heartbeat.sh` sends to it, from the host, which the drop does not cover. Verified in namespaces: a container reaches another LAN host, arriving as `${PI_LAN_IP}`, and times out at the router, while the Pi's own connection, which `make smoke` makes, still arrives. `validate.sh` walks `forward` with every TCP and UDP port and ICMP from each bridge to `${ROUTER_IP}`, so it fails the rule's absence, its placement below the accepts, and a rule narrowed to the ports someone thought of | Removing it leaves the router's web UI, and whatever its next advisory fixes, to any container on the Pi |
| **Uptime Kuma is declared** in `config/templates/uptime-kuma` and converged by `scripts/uptime-kuma.sh` over Kuma's own socket.io API, on every install and reload | Kuma keeps its monitors in SQLite, with no configuration file and deliberately no API for writing them. Clicked together, they were state no file recorded, lost with the volume and checked against nothing. The converge signs in as the admin account it makes on an empty database, and adds, changes and removes only monitors tagged `declared`; one made by hand is left alone, and one paused in the UI stays paused. AutoKuma was considered. Its files provider could hold these monitors, but it is a second long-running container keeping Kuma's admin password in its environment, which container inspect, served by the socket proxy, shows Traefik, Dozzle and Vector, and its Docker provider would widen that proxy further. A script run at install, reload and smoke keeps the password in `.env`, and its `--check` puts drift in `make smoke` | Managing monitors in the UI loses them on a rebuild and every check that ties them to the routes. AutoKuma puts the admin password where every socket-proxy reader sees it |
| **A route's monitor asks its backend**, where Traefik forwards, and the certificate monitor alone goes through Traefik | From the Pi every route answers 403, because its connections arrive from a bridge address `lan-only` refuses, so a check through Traefik proves only that Traefik answers. The certificate monitor accepts that 403, which comes after the handshake. The gateway's containers resolve publicly, so `auth.${DOMAIN}` is pinned to `${PI_LAN_IP}` in Kuma's `extra_hosts`. Domain expiry is turned on only where Kuma can look the TLD up over RDAP, since an unsupported one logs a warning at every check | Monitors on `https://<name>.${DOMAIN}` are red for 403, or with 403 accepted green while the backend is down. Dropping the pin makes the certificate monitor fail to resolve |
| **Each scheduled job reports success to a push monitor**, from `ExecStartPost`, with a token derived from `UPTIME_KUMA_PASSWORD` and the unit's name | `OnFailure=` cannot report a job that never ran; silence past the monitor's interval can. A derived token is the same at the unit and the monitor with no file of tokens to keep, and it reaches Kuma through `docker compose exec` on stdin, since an argument is readable by every local user. Kuma publishes no port | A unit without `${KUMAPUSH}` leaves its monitor down for good, and `validate.sh` fails one that has `${ONFAILURE}` without it. The heartbeat is the exception it allows: its ping is its report of success, which its check misses off the Pi, and a push every five minutes would spend a `docker compose exec` on reporting to the Kuma the heartbeat judges. A stored token would be one more credential to rotate |
| **`MEDIA_PROFILES` copies the media VM's `COMPOSE_PROFILES`**, and gates the optional media monitors | This repository cannot see which optional services the VM runs. A monitor on one switched off is red for good, which teaches everyone to ignore red. `validate.sh` compares the copy with the sibling checkout's `.env`, each monitor's profile with its service's, and its path with that service's healthcheck | Watching every optional service makes a permanent red; watching none leaves them unwatched |
| **Kuma's volume is not backed up, and its own two-factor stays off** | Its monitors are declared and its history is expendable: on an empty volume the monitors step makes the account and every monitor again. The monitors step signs in as `admin` and cannot answer a TOTP, and Authentik has already asked for a second factor before Kuma is reached | Kuma's two-factor on fails every monitors step and every smoke test at the login |
| Access log rotated by **signal, not `copytruncate`** | Traefik reopens on `USR1` (`listenSignals` in `pkg/server/server_signals.go` and the access log's `Rotate` at v3.7.13), so the stanza renames the log and signals. `copytruncate` is for a program that cannot be told to reopen, and loses what is written between the copy and the truncation (logrotate(8) at 3.22.0). Run under trixie's logrotate 3.22.0 against v3.7.13: after the rotation every request went to the new file, and without the postrotate every one went on into `access.log.1`. This row once said `copytruncate` leaves a sparse file; Traefik opens the log `O_APPEND`, and in the same run a truncated one stayed dense | Switching to `copytruncate` to drop the host dependency copies the day's log on the Pi's storage at every rotation and loses what is written in its window. Dropping the postrotate leaves CrowdSec reading an empty file. CrowdSec, unlike Vector, misses what Traefik writes between the rename and the `USR1` (nxadm/tail v1.4.11 reopens by path at the rename and never drains the old file; run against Traefik v3.7.13 and Vector 0.58.0: 15 of 40 lines read with 25 written in the window, and two lines lost per rotation under load), so keep the postrotate short |
| Restore drill restores into a **throwaway Postgres**, by **the path a real restore takes** | Proves the dump replays and Authentik's tables come back populated, without stopping the gateway, so it can run unattended every week. It proves the restore only because the two share one path in `restore.sh`: an empty volume the image initialises, readiness asked over TCP, the dump replayed with `psql -1`, and the same assertions afterwards. Until they did, the drill replayed into an empty cluster while a restore replayed over the live one, a path no drill ever ran. A real restore also runs the drill's replay first, into a throwaway of its own, before it stops anything: a dump that fails there leaves the gateway running, where it used to fail after the stack was down and the database set aside (observed with a dump ending in a division by zero). Readiness is TCP because on an empty volume the entrypoint's temporary init server listens on the socket alone: `pg_isready` there said ready before the database existed, and a query straight after it failed every time in ten on 18.6 when polled at 50 ms | A drill that touches the live database will not be run, and an untested backup is a belief. Giving the restore a path of its own again makes every Sunday's pass a statement about a path nobody restores by. Dropping the restore's own throwaway replay takes the gateway down for a backup the drill would have failed. Probing the socket again fails a sound backup at random, at high priority |
| CrowdSec plugin is **`maxlerebourg/...`**, v1.7.1 | The previously pinned `maxlanternier/...` does not exist — 404 on the Go module proxy, absent from the Traefik catalogue. A plugin Traefik cannot fetch stops it under `abortOnPluginFailure: true` (the row below). At the default, which was in force when the wrong path was pinned, Traefik logs "Plugins are disabled", and every router whose chain names `crowdsec` (`chain-authenticated`, `chain-identity`) fails to build and answers 404 (v3.7.13 `cmd/traefik/traefik.go:248-255`; run) | "Correcting" the spelling back stops Traefik at start (§8, `failed to create plugin builder`); pinning a fork that exists loads someone else's code into every chain that names `crowdsec` |
| Squid caches **plain HTTP only**; no TLS interception | Repositories that installers still configure over plain HTTP — Debian's container images and, by its documentation (unverified against the installer), its netinst, Ubuntu, Proxmox's No-Subscription — are the traffic worth caching, and their packages are signed. Debian's cloud images default to HTTPS, as GitHub copies of `debian-cloud-images` have it (unverified upstream: salsa.debian.org was unreachable), and are cached only once switched to `http://` (docs/02-networking.md). Caching HTTPS needs SSL-bump: a private CA on every device, broken pinning, and a gateway that can read every session | Enabling `ssl_bump` to "improve the hit rate" converts the proxy into an interception device and silently widens exposure further than any other change in this repository |
| **Rejected: a transparent or LAN-wide cache** | LAN traffic does not traverse the Pi, and redirecting it there to enable caching would make the Pi the router for the whole network to accelerate the small fraction of traffic that is still cacheable | Adding a WCCP/DNAT redirect makes the Pi a single point of failure for all internet access, on hardware sized for ingress rather than routing |
| `cache_dir` is **aufs**, not ufs | `ufs` does cache I/O on the main thread, so one slow SD-card read stalls every client. The on-disk format is identical, so the change costs nothing | Reverting to `ufs` reintroduces head-of-line blocking that presents as "the proxy is slow" under concurrent VM updates |
| apt indexes pinned to **`0 0% 0 refresh-ims`** | A stale `Packages` file checked against a fresh signed `Release` is what produces apt's `Hash Sum mismatch`. The catch-all `refresh_pattern .` would otherwise allow it | Removing these patterns breaks apt intermittently on every VM, in a way that looks like a mirror problem rather than a proxy one |
| The router carries VLAN 20 but holds **no address in it** | A router with an interface in `${DMZ_SUBNET}` routes DMZ↔LAN itself, around the Pi. The DMZ keeps working and stops isolating, with nothing to indicate the difference | Creating a VLAN interface on the router "so the DMZ has DHCP" silently voids every DMZ rule in `gateway.nft` |
| DHCP advertises **only one** resolver: `${DNS_VIP}` with failover on, `${PI_LAN_IP}` with it off — amended from `${PI_LAN_IP}` alone when the standby arrived | Clients choose freely between advertised resolvers, so a public secondary sends roughly half of internal lookups past AdGuard's split-horizon rewrite. With failover on, the one address is a floating one, held by whichever of this Pi and the standby is healthy (the floating-address row below). So the rule keeps its meaning and gains a failover. With it off (the optional-failover row below) the one address is `${PI_LAN_IP}` again, and has no failover by choice | Adding `1.1.1.1` as a "backup" makes internal names resolve to public addresses intermittently, per device, with no pattern. Advertising `${PI_LAN_IP}` with failover on still works, and silently removes the failover. Advertising `${STANDBY_LAN_IP}` beside `${DNS_VIP}` runs part of every device's lookups through the standby's lean lists all the time. `client-check.sh` fails all three |
| **IPv6 is off end to end**, and no IPv6 ruleset is written: the router offers the LAN none, and the Pi routes none | Decided with the user on 2026-10-03 (§7.2). Nothing here filters or resolves IPv6: AdGuard publishes 53 on IPv4 addresses, Unbound is `do-ip6: no`, the host bouncer's `ipv6` block is disabled, and `gateway.nft`'s `inet` table sees IPv6 only through rules written for IPv4, among them the DMZ's `iifname "${DMZ_IF}" oifname "${LAN_IF}" accept`, which names no family. Turning it on means all of that at once. Keeping it off is a router setting no file here renders (docs/05-router.md §1), and the Pi cannot see it. `12-lan.network` sets `IPv6AcceptRA=no`, without which networkd solicits and acts on advertisements whatever the kernel's forwarding sysctl says (`link_ndisc_enabled`, systemd v257.13), and networkd sets the kernel's own `accept_ra` to 0 on every link it manages. So from `dmz-setup.sh` on, the Pi takes no IPv6 address or route whatever the router offers. Its input chain drops the advertisements besides: it admits no ICMPv6, and conntrack leaves router advertisements and neighbour discovery untracked (`nf_conntrack_proto_icmpv6.c`, Linux 6.12), so they meet the policy drop ahead of the socket networkd would read them from (`icmp6-util.c`), but only once loaded, and `dmz-setup.sh` hands networkd the link before it loads the ruleset. What NetworkManager took from an advertisement before then, networkd removes as it takes the link over, unless it was advertised without expiry: `KeepConfiguration=static` keeps a foreign address only if it never expires, and a foreign route only if it is static (`networkd-address.c`, `networkd-route.c`). The tripwire is therefore on a client: `client-check.sh` fails an IPv6 resolver beside the advertised one, and docs/05-router.md §1 gives the two commands that show a prefix. A counter on the dropped advertisements was not added: every load of the ruleset restarts it at zero, so it reads clean until the router next advertises unasked, through the `make smoke` that `setup.sh` runs straight after loading it. What the Pi can check, it does: `host-prep.sh` writes `net.ipv6.conf.all.forwarding=0`, and `make smoke` fails any non-zero value, on which the kernel forwards (`ip6_forward`, Linux 6.12). It used to write 1, which nothing needs: wg-easy runs with `DISABLE_IPV6`, and Docker turns forwarding on only for a network with IPv6 (`bridge_linux.go`, moby docker-v29.8.1) | IPv6 on at the router, or an ISP prefix reaching the LAN, gives every device a resolver AdGuard never sees and a path no rule here was written for, while everything at home keeps working. A Pi forwarding IPv6 again would pass a DMZ host's IPv6 to the LAN through that family-less accept once it had somewhere to send it. Today it has no IPv6 route or neighbour on the LAN: it ignores the advertisements, and its input chain drops them and neighbour discovery besides. Removing `IPv6AcceptRA=no` and writing the first ICMPv6 accept toward IPv6 would give it both (traced from the ruleset, the kernel and networkd, not run). Enabling it is a project of its own: IPv6 rules in `gateway.nft`, ICMPv6 in its input chain, `IPv6AcceptRA=no` out of `12-lan.network`, the bouncer's `ipv6` block, AdGuard and Unbound on IPv6, and this row rewritten |
| **Rejected: the router's own VPN**, though the ER7206 has one | Peers must keep their `${WG_SUBNET}` addresses for `lan-only` and CrowdSec attribution, and a router-terminated tunnel lands on the LAN without traversing the firewall, the bouncer or any chain | Enabling it creates a second remote-access path governed by a policy this repository does not describe or validate |
| `setup.sh` owns the **install order** | The bouncer cannot register before the LAPI is published and the schedule needs the volumes to exist. That order lived only in prose, where it drifted from the scripts it described | Documenting the order again somewhere else creates a second source of truth, and the one people follow will be the stale one |
| The operator reaches Docker through the socket's **`docker` group**, which `setup.sh`'s preflight **offers and never assumes** | Every step that runs docker does so as the checkout's owner, as do the make targets afterwards; only the root steps escalate, one by one. The socket is `root:docker`, mode 660, so without the group every docker command needs sudo, and nothing here used to say so: the preflight only warned, and the stack step then failed. A fresh install run under sudo instead creates `.env` at mode 600 owned by root, which no later command as the operator can read. Docker documents the group as root-equivalent, so the preflight asks before `usermod`, as does the env step when it cannot reach Docker to look for an earlier install's volumes. It then stops, because membership reaches only sessions that start afterwards, and a member whose session predates it is told to log in again rather than offered the group twice | Adding the user without asking hands out root without the question. Opening the socket wider — mode 666, or an ACL — gives the same power to every local account, or is undone by the next daemon restart. Running the install under sudo leaves a root-owned `.env` |
| `make reload` is **`setup.sh --reload`**, not a second script, and its stack step **recreates whatever read a changed render**, or a changed file it mounts from `config/static` | Applying a changed `.env` is the install order without the install-only steps, and that order lives in one place (the `setup.sh` row above). `docker compose up -d` recreates only the services whose own Compose configuration changed, while config-render rewrites every file on each `up`: observed on Compose 5.1.1, an exited one-shot is started again and waited for, and an unchanged dependent keeps running on the old render. So a changed subnet, key or template reached Traefik's watched routes and nothing else. Squid, Vector and CrowdSec went on with what they read at their last start, and Traefik with its static file and, for its decision stream, the LAPI key: the plugin reads `crowdsecLapiKeyFile` in every `New()`, so the next route rebuild hands AppSec the new key, but its stream and metrics tickers start once per process, from the first instance (`bouncer.go:300-324` at v1.7.1; one Yaegi interpreter per process, `pkg/plugins/builder.go` at v3.7.13). A key changed by `make up` therefore turns AppSec's answer into a 401, and so a 403 for every request from outside the trusted ranges, at the next rebuild while CrowdSec still holds the old key; once `bouncer-setup.sh` registers the new one, the stream is refused on every poll and, under `updateMaxFailure: "-1"`, serves its last decisions without marking itself unhealthy until Traefik is recreated (run on v3.7.13 against a stand-in LAPI). The stack step recreates each reader whose files now differ from what it started with, wherever the change came from. It used to compare config-render's output before its own run with the output after, so a change an earlier `make up`, `make update` or `--only host` had already written looked like none, and the readers kept the old configuration: observed, Squid kept its old `SQUID_CACHE_MB` through `make up` and then `make reload`. What each reader read is now recorded in `config/rendered/.readers` at the end of every stack step, against the container's id and start time. A reader started since by anything else, a reboot or `make restart`, read what its files held just before this `up` if none of them was written after it started, judged to the nanosecond. Otherwise what it read is not known, and it is recreated. Run on Docker 29.6.2 and Compose 5.3.1 against config-render, on Alpine 3.24's busybox, and four stand-in readers, each recording at start what it read: the stale reader was recreated after `make up`, after a host-side whitelist render and on a direct reload, and none was after `make render` or a restart. That held for the stack step alone, not for `make reload`, whose host step rendered CrowdSec's whitelist again first: the same file with a new mtime, later than the start of a CrowdSec a reboot or `make restart` had restarted, so the first reload after each recreated CrowdSec for nothing. `host-prep.sh` now renders it aside and installs it only where its content or mode differs. Driven through the stack step and the host step's block, both extracted verbatim, with docker stubbed: a reboot followed by an unchanged reload recreated nothing, and a changed `LAN_SUBNET` still recreated CrowdSec, with a reboot first and without. With no record, each reader whose files had been written since it started was recreated, Traefik included, and after `make restart` followed by `make up` that was all four: the price of not knowing. In a reload the firewall step runs only when what it would install differs from `/etc/nftables.conf` and the network units, or `table inet gateway` is not loaded, and prints the difference before asking for `keep`. `bouncer-setup.sh` restarts the bouncer only for a changed configuration, a key registered again or a bouncer not running, because a restart empties its table. CrowdSec's `acquis.yaml` is mounted from `config/static`, where no render touches it, and a bind mount's contents are not part of Compose's model, so a `git pull` that changed it reached the agent only at its next restart (run against v1.8.1: two stack steps after a pull left the container and its acquisition as they were; a restart picked the new source up). `setup.sh`'s `STATIC_READS` counts it in CrowdSec's tree, and `make validate` fails a reader's `config/static` mount it does not list | A separate reload script restates the order and drifts from it. Comparing only this run's render before and after misses every change an earlier `up` or `host-prep.sh` had already written, and treating a reader that cannot be accounted for as current brings that back. Writing the whitelist unconditionally in `host-prep.sh` again restarts the LAPI at the first reload after every reboot, and during a WAN outage the restarted agent can fail its start and stop the reload at the bouncer step. Recreating every reader on each reload restarts Traefik, which fetches its plugin at every start (the `abortOnPluginFailure` row), so a reload during a WAN outage would take every route down with it. Running the firewall step unconditionally asks for `keep` on every reload, which teaches the operator to type it without reading |
| Required variables carry `:?` in Compose | An unset variable interpolates to an empty string, so a bare `docker compose up` produced blank subnets and empty ACLs that look like working configuration | Removing the guards restores a failure mode where the gateway starts and quietly protects nothing |
| `.env` is **plain `KEY=value`**, and `make validate` enforces it | `load_env` reads `.env` literally and never sources it, because sourcing would execute it and expand `$$` into a process ID. Compose reads more: it strips quotes, trims whitespace around the value and the `=`, drops a ` #` comment and a carriage return, and accepts `export` and an indented line. Compared with Compose 5.1.1, each of those seven spellings gives every container one value and every script another, or none: the password wg-easy was seeded with and the one `wg-easy-config.sh` sends, the key the LAPI registered and the one the host bouncer presents. `$` has its own checks, for the variables where it bites | Teaching `load_env` to strip quotes looks kinder and reimplements Compose's parser a piece at a time: escapes inside double quotes, interpolation and multi-line values would still differ, silently. `lib.sh` is also byte-compared with the standby repository's. Relaxing the check to a note lets the mismatch reach a first start, which for wg-easy is permanent |
| `setup.sh` **refuses to generate secrets over an earlier install's volumes**, and while it cannot ask Docker whether any survive | The env step generates eight secrets, and four volumes hold state bound to them: `gw_wg_easy` the account wg-easy seeds once from `WG_ADMIN_PASSWORD`, `gw_authentik_db` the role whose password initdb takes once from `PG_PASS` and the `akadmin` Authentik made once from `AUTHENTIK_BOOTSTRAP_PASSWORD`, `gw_crowdsec_data` the bouncers registered under the two keys, and `gw_uptime_kuma` the admin account `uptime-kuma.sh` makes once from `UPTIME_KUMA_PASSWORD`. Deleting the checkout keeps all four, and so do `docker volume prune` without `-a` and `docker system prune --volumes` (both observed on Docker 29.3.1) and `docker compose down -v`, which never removes an external volume. A reinstall that regenerated `.env` over them failed at the vpn step and then the bouncer step, and Authentik would have been next, each for a reason the step could not see. A surviving `gw_uptime_kuma` stops the install earlier, at the monitors step, and its contents are expendable (the Kuma row). The env step looks for exactly those four and names both ways out: the old `.env`, or removing them (docs/01-install.md, Reinstalling). When Docker does not answer, as for a user not yet in its group, it offers the group as the preflight does and otherwise refuses: it used to print a note and generate all eight, which is the failure above with the check that would have caught it switched off (observed with Docker stubbed out) | Checking every `gw_*` volume instead makes a clean reinstall throw away `gw_traefik_acme` and ask Let's Encrypt for the certificate again, which it issues for the same names only five times a week. Generating anyway, with a warning, reproduces the four failures in order, and so does generating when Docker cannot be asked |
| The nightly **backup is scheduled**, not manual | The weekly drill was verifying a backup nothing produced, so it exited "No backup found" every Sunday and the whole arrangement proved nothing | Removing the timer leaves a drill that passes vacuously or fails permanently, both of which get ignored |
| `dmz-setup.sh` reverts **addressing too**, not just the ruleset | Switching `${LAN_IF}` from DHCP to static is the likelier way to lose a headless box, and enabling systemd-networkd can drop the link by itself. The auto-revert covered only nftables | Narrowing the revert back to the ruleset leaves the more dangerous half of the change one-way |
| `bouncer-setup.sh` **asks** before `curl … \| bash`, and **does not offer it on Debian 13** | Piping a remote script into a root shell is a real supply-chain step; upstream documents it, this repository does not take it silently. On trixie the source it writes names an index packagecloud leaves empty, which then fails every `apt-get update` on the host (§8), so the script prints the key and the distribution-neutral source to add by hand instead. The key stays armoured, as `.asc` in `/etc/apt/keyrings`, where apt's `sources.list(5)` puts a keyring the operator manages: trixie's apt 3.0.3 verifies with sqv 1.3.0 whenever `/usr/bin/sqv` exists and `APT::Key::GPGVCommand` is unset (`pkgAcqMetaBase::QueueForSignatureVerify` in `acquire-item.cc`), and sqv reads an armoured key, while its gpgv path dearmours a file ending `.asc` itself (`gpgv.cc`). So the steps need no `gpg`, which apt only suggests. They set the key's mode 0644, because apt reads it as `_apt` (`sources.list(5)`): written under a root umask of 077 it failed `apt-get update` with `Permission denied`. Run in `debian:trixie` (13.7) on 2026-10-03 against a repository signed for the test: the armoured key passed `apt-get update` under either directory, another key failed it with `Missing key …` and `is not signed`, and the old `gpg --dearmor` step, on a host without gpg, left an empty keyring that failed it the same way. packagecloud's key itself could not be fetched here (its CDN is blocked), so its armour is unverified, and upstream's `gpg --dearmor` says nothing of it, since gpg passes a binary key through unchanged. sqv takes either form under either name, so on trixie nothing rests on it; only apt's gpgv path would refuse a binary key named `.asc` | Making it unconditional buries a network-fetched root execution inside an install script. Offering it on trixie again trades a missing package for a broken apt. Piping the key through `gpg --dearmor` again fails on a host without gnupg; naming the armoured key `.gpg` passes sqv but not apt's gpgv path |
| The DMZ's DNS and Traefik access lives in **`forward`**, against `@docker_nets`, with **`ct status dnat`** | Those services are containers with published ports, so their traffic is DNAT'd and forwarded. The `input` rules that used to grant them could never match, while `iifname DMZ ip daddr @docker_nets drop` in `forward` silently denied all three — the comment on that rule said "DMZ reaches containers only via published ports" and it did the exact opposite. Each grant also requires `ct status dnat`, so a DMZ host, whose default route is this Pi, cannot address a container directly on the same ports: wherever Docker's `raw` drop is off, AdGuard's 53 and Traefik's 443 at the containers' own addresses, as measured (§7.21), and under gateway mode `nat-unprotected` any container listening on 53, 80 or 443, Unbound at `172.28.1.53` among them, around AdGuard's filtering | Moving the grants back to `input` leaves a DMZ with no DNS and no route to Traefik, and a ruleset that reads as though it has both. Dropping `ct status dnat` from them leaves that to Docker's `raw` drop. Spelling it `ct status == dnat` or `ct status { dnat }` loses the DMZ its DNS and Traefik outright: nft then compares the whole status word, which never equals `dnat` alone on a DNAT'd flow (the row on what `forward` admits into the container bridges), and `make validate` fails it |
| Squid **denies private destinations** | It sits on `gw_edge`, so it can reach every routed container by address. It cannot resolve their names: `dns_nameservers ${PI_LAN_IP}` replaces Docker's 127.0.0.11 (Squid 7.2 `src/dns_internal.cc:1602-1605`), and AdGuard and Unbound hold no container names. Source-only ACLs let any LAN client proxy to `gw-dozzle`'s or `authentik-server`'s address and arrive behind the Traefik chain meant to authenticate them. The deny names the containers by `${DOCKER_SUBNET}`, so `make validate` fails a `DOCKER_SUBNET` that does not hold every network `host-prep.sh` makes, or that overlaps the LAN, WireGuard or DMZ range, and `make smoke` asks Squid for AdGuard's `gw_edge` address as well as a LAN host and expects 403 from both | Removing the deny restores an unauthenticated path to every admin UI, reachable with one `curl -x`. So does a `DOCKER_SUBNET` that misses a network: the containers on it are then reached by address, past every chain |
| wg-easy has **`NET_ADMIN` only** | `SYS_MODULE` in the host network namespace is host root by another name — it can load an arbitrary kernel module. `host-prep.sh` inserts the wireguard module and pins it in `/etc/modules-load.d`, so the capability bought nothing | Re-adding it to "fix" a module-loading error hands a container the kernel; load the module on the host instead |
| The Postgres **data volume is never restored** from the archive, and **never replayed over**: a real restore copies it to `gw_authentik_db_prerestore`, empties it, and replays the dump into the cluster the image initialises, in one transaction | A tar of a live data directory is torn; the dump is authoritative. Replaying it over the live cluster, which is what every restore did, failed the other way: `--clean` drops only what the dump names, so a table a later Authentik added stayed behind. With a foreign key into a dumped table the replay stopped at that table's primary key with every drop before it committed and the stack down; without one, the next migrate met a relation that already existed. The first reproduced end to end on 18.6 through `restore.sh`, the second on 16 by the audit that found it; the branch meant to empty the volume was keyed on a MANIFEST line no backup had carried since the volume left the archive. Initialised afresh, the role takes `.env`'s `PG_PASS`. The copy is the way back, and is never overwritten: one already there refuses the next restore until it is removed, unless `/var/lib/gateway-restore/unfinished` says a restore stopped part way, when it is that restore's own and is kept. While that file exists `backup.sh` refuses to dump. `-1` takes a lock per relation for the whole replay: Authentik 2026.8.3 has 1,118 relations in `public`, and a synthetic schema replayed in one transaction at the image's defaults passed with about 5,400 relations and ran out of shared memory at about 9,600 | Re-adding `gw_authentik_db` to the archive restores a torn cluster. Replaying over the live cluster again brings back a rollback that fails half way with the gateway down. Dropping `-1` commits everything before a failure. Overwriting the copy on a re-run loses the only database from before the first attempt |
| A backup and a real restore **share one lock**, drills **another**, the push **a third**, all under `/run/gateway` | A dump taken while a restore replayed its own was a generation that passed the drill without the restored data, and was pushed off-box. Two drills shared one throwaway container and volume, each removed the other's at its start, and both failed a sound backup at high priority. A backup and a restore refuse each other; a drill waits up to 20 minutes for another; only a lock holder writes a staging directory or names a throwaway, so one found at the start was left by a run killed outright and is removed; a restore's throwaway has a name of its own, so a drill beside it is not disturbed. A child still running holds its parent's lock until it exits, so a run killed alone can leave the next one refused for those seconds; systemd stops the whole unit. `/run`, because the world-writable `/run/lock` lets any account create the file first and hold it | One lock for all of them lets an hour-long upload fail the Sunday drill. A lock in `/run/lock` hands every local account a way to stop the backups |
| `dmz-setup.sh` reverts on **any** failure or signal | `revert()` was reachable only when the operator declined at the prompt. A failing `nft -f`, or a Ctrl-C, exited under `set -e` with the addressing already switched and no ruleset loaded — on a headless box. The revert itself ignores `INT`, `TERM`, `HUP` and `PIPE` and attempts every step under `set +e`, because a second Ctrl-C, a hang-up delivered twice or an echo into a dead terminal otherwise stops it half way | Removing the `ERR INT TERM HUP` trap restores a window in which the box is unreachable and nothing puts it back. Resetting the signals in `revert()` rather than ignoring them lets the next one cut it short |
| `dmz-setup.sh`'s revert and `nftables.service`'s stop touch **the gateway's two tables alone**, and the revert **takes down what its units brought up** | The revert used to snapshot `nft list ruleset` and put it back with `nft flush ruleset`. Run in a namespace with iptables-nft 1.8.10 and nftables 1.0.9, that snapshot carried no `xt` lines and reloaded with exit 0, yet iptables-nft then called Docker's `nat` table incompatible and `-C` could not find its DNAT rule. Docker's own deletes go the same way, so a later recreate would leave a stale DNAT ahead of the new one (traced, not run); and the bouncer's ban set came back as it was at the snapshot, a ban made in the window gone and a lifted one back. Now `table inet gateway` and `table ip gateway_nat` are listed, checked with `nft -c` before anything changes, and restored in one transaction, so a failure leaves the candidate loaded rather than nothing; the candidate itself is checked before the trap. Debian's unit stops with `nft flush ruleset`, and its package's postinst runs `deb-systemd-invoke try-restart nftables.service` on every upgrade, read from Ubuntu 24.04's Debian-derived 1.0.9-1ubuntu0.1 (trixie's own `.deb` was not reachable from here; the audit read `--restart-after-upgrade` in Debian 1.1.5-1's `debian/rules`). So the first apt run that upgraded nftables after a reboot took every published port and every kernel ban until Docker and the bouncer restarted. The drop-in clears that stop and runs `/etc/nftables-gateway-stop.nft`, which deletes the two tables; `systemd-analyze verify` (255) loads it cleanly. Replayed, a restart with it kept the bans and Docker's DNAT, and with Debian's stop lost both. networkd never deletes a netdev, nor an address or route it added, so a first run's revert left the DMZ's VLAN up and addressed with no policy on it, and a wrong `ROUTER_IP`'s static default route in place. It now deletes the VLAN link if it is new, and `${PI_LAN_IP}/24`, `${DMZ_PI_IP}/24` and a static default via `${ROUTER_IP}` if each was absent before, and names any step that failed rather than reporting success. All observed against the real script in namespaces, with systemd stubbed | Flushing the ruleset again brings both breakages back; `validate.sh`'s tripwire (invariant 9) fails a flush spelt out in a script or nftables file, and any line in the drop-in beside its two `ExecStop=`. Taking down "every new address" instead removes `${DNS_VIP}` whenever keepalived re-adds it in the window, as an early draft did. Removing the drop-in makes the next nftables upgrade a gateway outage nothing reports before `make smoke`, which fails on it. Not yet run on trixie's nftables 1.1.3 and iptables 1.8.11, nor on the Pi |
| Traffic from the DMZ is judged by **source** as well as interface, and the LAN's accept into it names **`@lan_nets`** | Nothing checks a source address on its way in: rp_filter is off at the kernel default and loose under systemd's `50-default.conf`, and nothing here sets it. So a DMZ host could send DNS as any LAN address, exhaust that device's share of AdGuard's per-client rate limit and cut it off, with keepalived's probe, which uses TCP, never noticing; or ride a LAN client's established flow. The first rule of `input` and of `forward` drops anything on `${DMZ_IF}` not from `${DMZ_SUBNET}`, ahead of `ct state established` and every grant. A rule, not rp_filter: it applies when the ruleset loads, and `validate.sh` reads it. In the other direction, the router reaches the DMZ through its static route via this Pi and keeps the source, so a port forward or "DMZ host" setting there would publish a DMZ host past Traefik, CrowdSec and Authentik; the accept now admits `@lan_nets` alone, the DMZ's equivalent of the anti-publish drop. Peers arrive on `wg0`, which has its own accept. Observed in namespaces: a forged LAN source from the DMZ was forwarded to a DNAT'd AdGuard and accepted in `input` before, and dropped in both after; an outside source to a DMZ host likewise | Moving the source drop below `ct state established` admits forged packets that match a LAN flow; `validate.sh` fails that and its absence. Dropping `ip saddr @lan_nets` from the LAN's accept reopens the DMZ to a forward put back on the router, and so does any other accept towards `${DMZ_IF}`, such as an `oifname` one beside `wg0`'s: `validate.sh` walks `forward` with callers from outside the LAN, a worn DMZ address among them, to every DMZ port over TCP and UDP, and fails any rule that may admit them. A DMZ host configured outside `${DMZ_SUBNET}` now reaches nothing, which is the point |
| `dmz-setup.sh` **proves the gateway** before it offers `keep`, and refuses a `ROUTER_IP` off `PI_LAN_IP`'s /24 before touching anything | SSH from the LAN needs no gateway, so the check the prompt asks of the operator passes a wrong `ROUTER_IP`. The Pi answers, `keep` is typed, and the Pi has lost everything past the LAN: its own lookups, and with them every image pull, which fails as `lookup ghcr.io …` and reads like a bad image URL. So after applying, the default route must go via `ROUTER_IP` and the router must answer ARP there, or the change reverts. `ping` only provokes the ARP, so a router that ignores echo requests still passes. The /24 test comes first because the revert is a risk of its own (the row above on the gateway's two tables). `validate.sh` enforces the same /24 on the file. `setup.sh`'s preflight compares `LAN_SUBNET` and `ROUTER_IP` with the host's own address and default route, because a file that agrees with itself can still describe another network — the example's, before it was moved to the ER7206's `192.168.0.0/24` | Removing the check hands the decision back to someone looking at a terminal that still works. Replacing the ARP test with a ping reply reverts on every router that drops echo requests. Dropping the preflight comparison lets an `.env` copied from another network through every check that reads only the file |
| Backup targets in the Makefile use **sudo** | `backup.sh` creates the tree root-owned at 0700, so an unprivileged drill cannot read the backups the nightly timer writes. Under `pipefail` the denied `find` killed the script before it could say so | Dropping the sudo makes `make drill` fail with no output at all, which reads as a broken backup arrangement rather than a permissions one |
| CrowdSec's SQLite is taken with the **online backup API**, not tarred | The agent *image's* own config file — upstream `build/docker/config.yaml`, `use_wal: false`, byte-identical at v1.7.8 and v1.8.1 — puts the database in rollback-journal mode; that line is copied into `gw_crowdsec_config` on first start and never overwritten by the entrypoint (`rsync --ignore-existing`), and it is the image's choice rather than the software's, whose default when the key is absent is WAL *on* for a local filesystem. So it runs in rollback-journal mode: the writer edits the main file in place and a reader passing through it once collects pages from two different transactions. This is the same argument the script already makes for not tarring the Postgres data directory, and it is easier to miss because a single file looks copyable. Measured on a stand-in database under a write load — five of six plain copies would not open, six of six online-backup snapshots were sound. `crowdsec.db*` is excluded from the volume archive; `pages=-1` copies it under one read lock, and the agent's DSN carries `_busy_timeout=100000` so a writer arriving mid-copy waits rather than erroring | Putting the file back in the tar produces a backup that is the wrong kind of broken: it restores. The drill asserts both halves, so reverting one without the other fails loudly. Note also `sqlite3.connect(path)` versus `mode=rw` — the plain form CREATES a missing file, so a wrong path yields an empty database that passes every check |
| The off-box copy is a **separate unit**, and refuses to run unencrypted | A push inside `backup.sh` fails `gateway-backup.service`, and `alert.sh` then reports "gateway-backup.service failed / newest backup: 0h old" — a contradiction to untangle before acting. It would also sit inside that script's `ERR` trap, which deletes the staging directory, so a network blip would discard a good backup, and it would run before the retention prune or skip it. `copyto`, never `sync`: a sync makes the far side mirror this host, so a wrong Pi would erase the copy meant to outlive it. That stops this script deleting, and no more: root on a compromised Pi reads the same `rclone.conf`. What keeps the copies is a credential that cannot delete, with versioning on and retention set by another credential (docs/01-install.md gives B2's capabilities and an S3 policy, whose `AbortMultipartUpload`, granted on the bucket's objects, lets rclone abandon the parts of an upload that fails or is stopped with `SIGINT` or `SIGTERM` and reaches no stored object or version, with a lifecycle rule for the uploads whose abort never arrives), and the push asks the remote rather than assuming: every run, a generation already pushed included, it writes a probe beside the backups under a new name, tries to delete it for good (`--b2-hard-delete`, since B2's default hide keeps the version and any key that writes may hide), and fails the unit if the probe is gone. The name is new because rclone 1.60.1's hard delete removes the newest version alone (`backend/b2/b2.go`, `Remove`): under one fixed name, the probe a scoped key left on its first night became current again whenever a later key deleted its own, and a key that could delete passed from then on (observed against a versioned B2 stand-in). Both writes pass `--s3-no-check-bucket`: rclone 1.60.1 otherwise asks S3 to create the bucket before its first write (`backend/s3/s3.go`, `makeBucket`), which a key scoped this way is refused, and the push stopped there (observed against a MinIO stand-in). The probe asks for `b2_delete_file_version` on B2 and `DeleteObject` on S3 and nothing more, so B2's `writeBuckets`, which could set a lifecycle that deletes, and S3's `DeleteObjectVersion` are confirmed once by hand. A provider that cannot issue a key able to write and not delete — OneDrive, Google Drive, Dropbox, plain SFTP — is therefore not supported: the copy is made and the unit fails every night. The remote is a named one in root's `rclone.conf`: an inline connection string carried its credential into rclone's argv, the journal and syslog (shown with rclone 1.60.1), so `validate.sh` and the push refuse one | Folding it back into `backup.sh` reintroduces all three. Dropping the probe returns the off-box copy to a claim nothing establishes; probing under a fixed name again lets the first night's probe answer for every key after it. Dropping `--s3-no-check-bucket` stops every push to a scoped S3 key at its first write. Accepting a connection string again puts the storage key where every local account and CrowdSec can read it. Dropping the `BACKUP_AGE_RECIPIENT` requirement sends the wildcard's private key, every WireGuard peer key, the LAPI credentials and AdGuard's admin hash to third-party storage in the clear — invariant 7 refuses `.env` in a *local* backup directory for a weaker reason. Setting `BACKUP_DEST` to a mounted remote instead means a dropped link leaves no local copy and the drill nothing to verify |
| `abortOnPluginFailure: true`, knowing the plugin is **fetched from `plugins.traefik.io` at every start** | Read at v3.7.13: `Download` always asks the registry, sending the cached archive's hash and expecting 304 (`pkg/plugins/downloader.go:56-124`), and any failure calls `ResetAll()`, which empties the cache (`pkg/plugins/plugins.go:32-34`). The `traefik-plugins` volume therefore saves a download, not a dependency: every start needs the WAN, working DNS and the registry. The plugin builder is made once per process (`cmd/traefik/traefik.go:248-255`). At the default, `false`, a failure logs "Plugins are disabled" and every router whose chain names `crowdsec` fails to build and answers 404 (`pkg/server/middleware/middlewares.go:408`) — broken, not unprotected, as the template comment used to say — and it stays so for the life of the process, after the registry is back. With `true`, Traefik exits (`plugin: failed to create plugin builder ... failed to call service`, observed with `--network none`) and `restart: unless-stopped` retries until the fetch succeeds, so it heals without anyone acting, and a running Traefik implies a loaded plugin — which nothing else here checks (§7.9). The price is every route while the registry is unreachable, `chain-internal`'s recovery tools included, which is a limit on §4's recovery property rather than a breach of it: DNS, WireGuard and SSH do not pass through Traefik. The likeliest trigger is a power cut, when the Pi can start Traefik before the router has the WAN up. Pinning `hash:` does not remove the call. `experimental.localPlugins` from a pinned source would, and is not taken: it moves a supply-chain step into this repository, and has only been run in a test (the Traefik row below) | Setting `false` "so the recovery tools survive a registry outage" leaves every public route answering 404 once the registry is back, with nothing to say so until someone restarts Traefik. Deleting the plugin volume to "force a clean fetch" changes nothing: the fetch happens anyway |
| CrowdSec plugin `updateMaxFailure: "-1"` | The plugin's default, 0, marks the stream unhealthy on the FIRST failed LAPI poll and 403s every request on a chain carrying the middleware — verified in the plugin's own source, where `updateFailure >= updateMaxFailure` is true immediately. That is exactly the outcome the stream-mode row above says was chosen to avoid, and it also fires at every boot before CrowdSec is ready | Removing the line restores the default, and the recorded reason for choosing stream mode stops being true of the configuration |
| Bouncer keys are **converged**, not only registered | CrowdSec's entrypoint registers `BOUNCER_KEY_*` only under a name it does not already hold (`register_bouncer`, `docker_start.sh` at v1.8.1). A database kept from an earlier install, or a key changed in `.env` since, leaves the old key registered and the one in `.env` refused. The host bouncer then exits at start on `access forbidden`: `retry_initial_connect` is unset, so its first failed pull is fatal (go-cs-bouncer v0.0.21 `stream_bouncer.go`). Traefik's plugin is refused on every poll, which `updateMaxFailure: "-1"` keeps quiet, and AppSec answers it 401, which v1.7.1 turns into a 403 for every public request from outside the trusted ranges (`bouncer.go:490-492`, `:810-811`), so it cannot be seen from home. `bouncer-setup.sh` asks the LAPI about each key with `HEAD /v1/decisions/stream`, which checks the key and returns before it records an address, a pull or a stream cursor (`api_key.go` and `decisions.go` at v1.8.1), and registers a refused key again: `cscli bouncers delete --ignore-missing`, which deletes the name@address copies with the name, then `add`. Run against v1.8.1: afterwards the old keys were refused, a copy's included, and a second run changed nothing. `make smoke` fails either bouncer if it has not pulled in two minutes. The key reaches the container through `docker exec`'s environment, but cscli takes it only as `--key` (`clibouncer/add.go` at v1.8.1), as the entrypoint's own `register_bouncer` passes it, so while cscli runs the key is in an argv every local account can read in the host's `/proc`. That window is under a second, opens only when a key is registered again, and yields a key that reads decisions and cannot change them. Closing it with `hidepid` on `/proc` (audit finding A34) was declined with the user on 2026-10-03: that window and that key do not justify a host-wide change, which on this systemd host needs `gid=` exemptions for systemd-logind, whose unit drops `CAP_SYS_PTRACE` and reads other users' processes (`units/systemd-logind.service.in`, systemd v257.13), and for polkitd where it is installed, which reads a caller's `/proc/<pid>/stat` as its own user (`polkitunixprocess.c`, read at polkit 126; trixie's package version is not checked). `validate.sh` no longer passes `CROWDSEC_BOUNCER_KEY` and `LOG_REMOTE_TOKEN` to `env(1)` as arguments, and exports them in a subshell instead (observed with `strace`: one `execve` carried the key before, none after) | Probing with `GET` records a pull, binds the probe's address to the bouncer or creates a name@address copy, and a `startup=true` stream request resets the cursor, so Traefik's next delta would miss what arrived in between. Deleting a copy by name is refused ("auto-created and cannot be deleted"). Dropping the step leaves a reinstall whose public surface answers 403 to the internet while every check from the LAN passes |
| `crowdsecAppsecBodyLimit: "65536"`, deliberately **small** | Every caller the plugin inspects is outside `clientTrustedIPs`, which are `lan-only`'s ranges, and `lan-only` refuses it two middlewares later (§4), so AppSec decides bans here, not what reaches a backend. The plugin reads a body up to the limit before it asks AppSec, holds it twice, in a `bytes.Buffer` and in `io.ReadAll`'s slice, and passes the rest on uninspected (`LimitReader`, `TeeReader`, `MultiReader`, `bouncer.go:762-772` at v1.7.1). At the default, 10485760 (`configuration.go:141`), 50 parallel 10 MiB uploads from one address outside the trusted ranges took Traefik v3.7.13 from 102 MB to 2.2 GB and CrowdSec v1.8.1 from 137 MB to 1.1 GB before `lan-only` refused all 50; at 65536 the same load cost Traefik 12 MB, AppSec still inspected all 50, and a pyLoad CVE-2023-0297 payload in a body's first bytes was still blocked (run). The default never let the engine drop an oversized body either, which this row used to imply: the engine drops only a body *longer* than its own 10485760 (`readRequestBody`, `pkg/appsec/request.go:338` at v1.8.1), the plugin sends it at most that, and a 12 MiB body with its payload at the end reached the backend (run) | Restoring the default, or raising the limit to inspect big uploads, lets one DMZ host exhaust the Pi's memory with a few dozen parallel uploads and inspects nothing more that reaches a backend. `0` is not unlimited: it sends AppSec the headers alone. A chain that carried `crowdsec` without `lan-only` after it would pass a body's tail uninspected at any limit; there a buffering middleware with `maxRequestBodyBytes` ahead of it is the bound |
| Both halves of the CrowdSec middleware **fail open on an outage** | LAPI and AppSec are the same container, so one outage takes out both. Having the IP bouncer fail closed while the WAF failed open meant the same event produced opposite behaviours, neither documented | Changing one without the other reintroduces the split. Note the limit, verified in bouncer.go at v1.7.1: unreachability (refused, DNS, TLS, timeout, 502/503/504) is governed by `crowdsecAppsecUnreachableBlock` and fails open; a 500 from an engine that is up is governed by `crowdsecAppsecFailureBlock` and fails closed. That is deliberate — an engine answering with an error has inspected nothing — but it is a second posture, not the same one. A third is not an outage, and fails closed: AppSec checks the plugin's key against the LAPI with `HEAD /v1/decisions/stream`, waiting `auth_timeout`, 200 ms by default, and caches a good key for a minute. Once one check has succeeded a slow one only extends the cached key, but with nothing cached, from every agent start until the first check succeeds, a LAPI that does not answer within 200 ms makes AppSec answer 401, and the plugin turns that into a 403 (`config.go:389-423` at v1.8.1, `bouncer.go:810-811` at v1.7.1). A write the size of the community blocklist in rollback-journal mode does exactly that: the Central API insert is one transaction (`alerts.go:256`), run at start whenever the last pull is more than 1h30 old. Run against v1.8.1 and v3.7.13: a 50,000-decision write held the key check for 2.6 s and refused 7 of 8 outside requests with an empty cache, and none with a cached key. It costs nothing while nothing is published, since `lan-only` refuses every source the plugin inspects; were a route published, `auth_timeout: 0s` in `acquis.yaml` closes it, at the price of a request waiting up to the plugin's 10 s during a LAPI stall |
| The bouncer key is read from a **file**, not inlined | `api@internal` serves plugin option values and the dashboard is on `chain-internal`, so an inlined key is readable by every LAN and WireGuard client. This row previously recorded the opposite conclusion — "the plugin has no key-file option, checked against its v1.7.1 README" — and that premise was wrong: `crowdsecLapiKeyFile` is declared at configuration.go:72, and `GetVariable()` checks `<option>File` *before* the inline field and reads it. The README not documenting an option is not evidence the option is absent. The plugin also checks the key when it builds the middleware (`validateParamsAPIKey`, `configuration.go:380-386`), against a header-token pattern CrowdSec does not enforce: with `abc:def` the LAPI accepted the key while Traefik left `authentik`, `authentik-outpost` and `dmz-api` unbuilt, answering 404 (run on v3.7.13). The pattern admits letters, digits, space and `` ! # $ % & ' * + , - . / = ^ _ ` \| ~ `` and refuses the rest, `( ) : ; < > ? @ [ \ ] { }` and `"` among them. `make validate` holds `CROWDSEC_BOUNCER_KEY` to the narrower A-Z a-z 0-9 `. _ ~ + / = -` that `openssl rand` writes, since Compose rewrites `$` and quotes and `load_env` does not | Inlining the key again to "keep the configuration in one file" republishes it to every LAN and VPN client through the dashboard, and `make validate` fails a rendered `traefik/dynamic` that carries it, and a key under 32 characters, which could occur there by chance. Moving the dashboard to `chain-admin` instead makes a DNS or identity outage unrecoverable through the web, which is what §4's recovery property exists to prevent |
| **No entry point trusts `X-Forwarded-For`**, and the plugin's `forwardedHeadersTrustedIPs` is deliberately absent | With no `forwardedHeaders` on an entry point, Traefik deletes `X-Forwarded-For` and its underscore variants from every caller before any middleware runs (`forwarded_header.go:117-120`, wired at `server_entrypoint_tcp.go:661`, HTTP/3 reusing the handler, at v3.7.13), so the CrowdSec plugin falls back to the TCP peer (`GetRemoteIP`, `pkg/ip/ip.go:119-128` at v1.7.1), the address `lan-only` judges too. `forwardedHeadersTrustedIPs: [${LAN_SUBNET}]` was therefore inert, while the "what LAN membership grants" tables and `make inventory` credited every LAN address with declaring its own client address. None could: run against v3.7.13 with the plugin at DEBUG, a LAN client sending `X-Forwarded-For: 198.51.100.7` was logged as itself, and removing the option changed nothing in nine probes. It was misread as well: it names `X-Forwarded-For` entries to skip, not callers allowed to send one (`getIP`, `ip.go:96-116`) | Setting `forwardedHeaders.insecure`, or a `trustedIPs` that covers a caller, on an entry point — for a proxy put in front, say — lets that caller name its address to the plugin: one naming a `${WG_SUBNET}` address skipped the bouncer and the WAF, and one naming an outside address had AppSec file its alert, and the ban it raises, against that address (both run). The plugin's own `forwardedHeadersCustomName` does the same through a header Traefik leaves alone: with no `forwardedHeadersTrustedIPs` its pool is empty, and `getIP` takes the header's rightmost value whoever sent it (`ip.go:23-43, 96-129`). `make validate` fails an entry point that sets `forwardedHeaders`, and a plugin middleware that sets either option. A proxy in front means re-deriving this row, not adding `trustedIPs` |
| Failures are reported by **`OnFailure=` on the units**, not by anything inside the stack | An alert that depends on the thing it reports on is no alert. Vector's off-box sink, CrowdSec's notification plugins and Authentik's mailer are all containers, so they are down in exactly the failure classes worth hearing about — the same argument `schedule.sh` already makes about the backup not depending on the stack. The handler is a *template*, `gateway-alert@%n.service`: systemd drops every `MONITOR_*` variable when several units name one shared handler, so a single handler could not say which unit it was reporting | Consolidating the instances into one `gateway-alert.service` looks tidier and silently produces alerts that do not name the unit. Putting `OnFailure=` on the `.timer` instead of the `.service` is worse: a failing service sends the timer back to waiting, so the timer never fails and the alert never fires |
| **An off-box heartbeat on healthchecks.io**: `HEARTBEAT_URL`, pinged every five minutes by `gateway-heartbeat.timer`, and the standby's own `HEARTBEAT_URL`, a separate check, by its `standby-heartbeat.timer`. Hosted, outside the house's power and WAN | The owner's decision of 2026-10-03 (D8). `OnFailure=` cannot report a Pi that is off, a power cut or a WAN outage, and Kuma cannot report itself (§7.19): that needs something elsewhere that expects a check-in and complains at its absence. A hosted service is the one place a house power cut or WAN outage cannot reach, which a cron on another machine at home is not, and healthchecks is open source, so an instance hosted elsewhere takes the same URL. The ping means healthy, not powered: `heartbeat.sh` sends it only while AdGuard answers keepalived's rewrite probe and Unbound its TTL-0 record on `${PI_LAN_IP}:53`, Traefik answers HTTPS on `:443`, both bouncers pulled within two minutes, and Kuma stored a check within five. Kuma publishes no port, so that is read from its SQLite database, whose newest `heartbeat` row every check writes (uptime-kuma 2.5.5 `server/model/monitor.js` L459-L461, L1070). Otherwise the reasons go to `/fail`, which alerts at once; a first failed run goes to `/log`, which changes no state (healthchecks v4.4 `hc/api/models.py` L517-L539), so a `make restart` pages nobody. The unit fails only when the check could not be told, and `alert.sh` reports the second miss. It is a POST, which a check limited to POST still counts (`hc/api/views.py` L216-L217), with the URL on curl's stdin and each attempt bounded at 10 s. It leaves from the host through the router: `gateway.nft`'s `output` chain accepts, and the host's last resolver is public, so a Pi whose AdGuard is down still reports it. The body is the reasons, naming variables, never values; healthchecks keeps the WAN address and curl's version with each ping (`hc/api/models.py` L553-L557). A check is created with a 5-minute period and a 10-minute grace (docs/01-install.md) | One check pinged by both hosts stays up while either lives and hides the other's silence. A ping sent before the probes, or from an `ExecStartPost=` that runs whatever they found, turns the check into a power light. A grace shorter than a period and a run pages for every held failure, and dropping the hold pages at every restart. Failing the unit on a failed probe as well pages twice, through `ALERT_URL` and the check. An instance on the Pi, or behind it, goes down with what it watches: `validate.sh` fails a `HEARTBEAT_URL` whose host is under `DOMAIN` or an address on `LAN_SUBNET`, `DMZ_SUBNET` or `DOCKER_SUBNET`, but a name in another zone that resolves into the house it cannot place |
| Every scheduled oneshot sets **`TimeoutStartSec=`** | `Type=oneshot` disables the start timeout by default, so a wedged `docker`, a hung `pg_dump` or an SD card that stopped answering leaves the unit in `activating` forever. It never reaches `failed`, so no `OnFailure=` can fire and `systemctl list-timers` shows the timer as running. That is the most likely real failure of a headless Pi, and it was the one the alerting could not have seen | Removing the timeouts restores a class of failure that alerts about nothing and looks, from every command in the documentation, like work in progress |
| The one public record, `${WG_HOST}`, is **DNS-only, never proxied** | A proxied record resolves, so every check at home passes, while WireGuard peers dial a Cloudflare anycast address that does not listen: UDP does not traverse the proxy at all. The private zone has no address record to proxy; DNS-01 only writes `_acme-challenge` TXT, so certificates are indifferent | Turning the orange cloud on for "DDoS protection" leaves the tunnel unreachable from everywhere but home, and nothing inside the house can see it — `make smoke` compares the record with the WAN address for exactly this reason, and with the address the DDNS updater last set while that runs. The updater creates the record DNS-only but leaves a proxy status as it finds it (the DDNS row), so it does not undo the orange cloud either |
| The DMZ may resolve **only** through AdGuard | The DMZ is the one segment the Pi actually routes, so it is the only place AdGuard can be enforced rather than advertised. `gateway.nft` drops DMZ traffic to 53 and 853 anywhere but AdGuard, above the blanket egress accept, which has no port match and is terminal | Removing the two drops restores a segment where the least-trusted hosts pick their own resolver. Note what it still cannot do: DoH on 443 is out of reach here as everywhere else |
| Every router's `tls` block names the **wildcard explicitly** | Traefik v3.7's `applyModel` copies `entryPoints.websecure.http.tls` onto a router only `if cp.TLS == nil`, and it is a whole-struct default rather than a field-wise merge — so a router setting only `certResolver` inherited no `domains`, and ACME fell through to `ParseDomains(rule)`, ordering one certificate per `Host()`. Each is published to Certificate Transparency, which makes the internal service map publicly searchable. The blocks are filled in rather than deleted: a router with no `tls` at all falls off the TLS mux and serves cleartext on :443 if the entrypoint model is ever renamed or misrendered, which is the failure §7.6(c) was afraid of. `validate.sh` now fails any router that names a certResolver and asks for anything but `${DOMAIN}` with `*.${DOMAIN}`, no domains included: a router naming its own host orders a certificate of its own just the same. It matches option names without regard to case, as Traefik's decoder does (paerser v0.2.2, `parser/nodes_metadata.go:159`), because a label's `tls.certResolver` orders a certificate exactly as `tls.certresolver` does and used to pass unseen | Deleting the `domains` to "let the entrypoint handle it" restores per-hostname certificates silently — the routes keep working, and the leak is in a public log rather than in the gateway. Deleting the whole `tls` block risks the worse failure: no TLS at all |
| Traefik at **v3.7.13**, exact, with **`aliasHeadersStrategy: delete`** on every entry point | v3.7.13 is the newest release — `git ls-remote` shows no v3.8 or v4, not even a candidate. The floating `v3.7` already resolved to it on the registry (identical digest), but a floating tag never upgrades a cached image: `docker compose up` reuses whatever 3.7 patch was pulled first, so the exact pin is what makes the upgrade happen, and what lets `make check-tags` report the next patch. Run, not read: v3.7.13 starts with this repository's full rendered static and dynamic configuration, the CrowdSec plugin v1.7.1 loads (as a local plugin from the same module source, because the test host could not reach `plugins.traefik.io`), and `lan-only` refused a non-LAN source. v3.7.12 added `aliasHeadersStrategy`, and it closes a real hole here: ForwardAuth overwrites only the dashed form of each `X-authentik-*` header, while Go treats `X_authentik_username` and `X.authentik.username` as distinct headers that WSGI, PHP and CGI backends all read as `HTTP_X_AUTHENTIK_USERNAME`. With a stand-in auth server asserting `alice`, a client's `X_authentik_username: admin` was delivered to the backend beside the real header at Traefik's default `keep`, and stripped under `delete` — both observed. `delete` rather than `reject`: no registered header name uses any other character, and a stray one should cost that header, not the request. v3.7.13 is the floor, not v3.7.12, for its own fixes below that reach this configuration (CVE-2026-88009, CVE-2026-88008). It also stops forwarding request trailer values (CVE-2026-88004, `proxy/httputil/proxy.go:110-121`), which matters only where a middleware reads the body ahead of the proxy. Here that is the CrowdSec plugin's AppSec read (`io.ReadAll`, `bouncer.go:762-772` at v1.7.1), and it runs only for a source outside `clientTrustedIPs`, `lan-only`'s ranges, so on both chains that carry it `lan-only` refuses the request before any backend. Run on v3.7.12: a trailer `X_authentik_username: admin` reached the backend through `crowdsec` alone, the shape `chain-public` had, and through neither `chain-authenticated` nor `chain-identity`. It would open again were those two lists to drift apart or an entry point to trust `X-Forwarded-For`, and v3.7.13 closes it whatever the chains do. The 3.7 line also fixed, among advisories that reach this configuration: an HTTP/3 QPACK memory exhaustion in quic-go (CVE-2026-40898, 3.7.4), CONNECT poisoning the backend keep-alive pool (CVE-2026-71324, 3.7.9), `respondingTimeouts` never applied to HTTP/3 (CVE-2026-88012, 3.7.12), a rootless request-target routed and logged as `/` while forwarded verbatim (CVE-2026-88009, 3.7.13) — which hid such probes from CrowdSec's path scenarios — and h2c upgrade smuggling (CVE-2026-88008, 3.7.13). Twenty more in the range need basic or digest auth, mTLS, NTLM, path-rewriting middlewares or Kubernetes, none of which exist here. The Authentik forward-auth middleware also gains `maxResponseBodySize: 65536`; unset, Traefik reads that response without a cap and logged a warning for every router using the middleware — seven file-provider routers, plus Dozzle's label router in production — on every configuration load. The value is sized from the outpost's source at 2026.8.3 (`src/outpost/proxy/application/handlers/`): a redirect and a 200 carry no body, and the largest answer is the ~4 KiB error page. It is not generous on purpose, because Traefik allocates the whole cap, plus one byte, on every forward-auth request (`forward.go:416` at v3.7.13) — at 1 MiB, which an earlier draft used, a page load through `chain-admin` would allocate a mebibyte per asset. Over the cap it answers 401 (`forward.go:245-249`), so the failure is closed. `encodedCharacters` is deliberately left at Traefik's defaults, which allow them since v3.6.7: the start-up warning is advice for backends that are not RFC 3986-compliant, the one path-split route here is the outpost prefix whose backend is Authentik itself, and rejecting encoded characters would change behaviour for every backend at once, none of them tested against it — so that warning stays, once per start | Removing `aliasHeadersStrategy` "because it only silences a warning" restores header spoofing past forward auth; `validate.sh` fails any entry point without `delete` or `reject`. `reject` answers 400 to a client that merely sends an odd header name. Returning to the floating `v3.7` lets an older cached patch run — and with this option present, v3.7.11 refuses the whole static configuration (`field not found, node: aliasHeadersStrategy`, observed), which is loud, and the right way for it to fail; relaxing the pin to 3.7.12 "because that is where the option arrived" is quiet, gives up the two fixes above, and leaves the trailer path closed only by the chains. Two behaviours are new and deliberate upstream: an HTTP/3 upload whose body takes longer than `readTimeout` (60 s) is now cut off, as HTTP/1.1 and HTTP/2 always were; and a rootless request-target now gets 400 before routing, so such probes appear in neither the access log nor CrowdSec's input. Setting `encodedCharacters` to `false` for hardening is a behaviour change for every routed application and needs testing against each one first |
| Squid logs to the **package default path**, not `/dev/stdout` | The image's entrypoint tails `access.log` and `cache.log` into its own stdout, and `cache-report.sh` reads `access.log` directly inside the container. In the 26.04 rock that stdout belongs to Pebble, which forwards it to `docker logs` only with `PEBBLE_VERBOSE=1` and prefixes each line with a timestamp and `[squid]` — observed, and enough to shift every field the report's filter reads, which is why it reads the file. Squid there starts as `_daemon_` and never changes identity (`tools.cc:574` at 7.2). Under the 24.04 image Squid started as root and dropped to `proxy` before opening its logs — `setEffectiveUser()` at main.cc:1110 precedes `accessLogInit()` at 1171, at 6.6 and 6.13 alike — so `/dev/stdout`, a root-owned pipe, was a `fatalf()` and a crash loop | Pointing `access_log` at `/dev/stdout` leaves `cache-report.sh` nothing to read, and under the 24.04 image it stopped the proxy starting at all |
| Squid on the **26.04 LTS rock**, `ubuntu/squid:7.2-26.04_edge` | The 24.04 track comes from Canonical's legacy pipeline and is re-pushed by hand: `6.6-24.04_beta` was last built on 2025-11-24 and carried Squid 6.13 (observed, `squid -v`), `_edge` 6.14 from 2026-05-06, while noble-security had moved to 6.14-0ubuntu0.24.04.4. The pin therefore lacked CVE-2026-47729 (SQUID-2026:4), an out-of-bounds read in the FTP gateway that any allowed client reaches with an `ftp://` URL. The 26.04 track is built by oci-factory from a commit-pinned recipe and re-released every few days, which is how resolute-security reaches it; it carried 7.2-2ubuntu2.2, the archive's current version, on 2026-09-25, and is supported until 2031-05. `_edge` is the only risk that track publishes — the cost of choosing it. Every directive in `gateway.conf.tmpl` was checked against `cf.data.pre` at `SQUID_7_2`, `aufs` is in the binary's configure string, and `squid.conf`'s active directives, `debian.conf` and `rock.conf` are identical to the 24.04 image's, so the directory-level `conf.d` mount stays load-bearing. The rock is not the old image with a newer Squid: it is chiselled (no `du`; `sh`, `tail`, `grep` and `awk` remain), its entrypoint is Pebble, it runs as `_daemon_` (584792), and its binary is `squid-gnutls`. Run, not read: `internal_dst` and `CONNECT` to a non-TLS port still answer 403; `pinger_enable off` is new because the unprivileged pinger logged `FATAL: Unable to open any ICMP sockets` at every start, for a netdb that only ranks `cache_peer` candidates, of which there are none; `shutdown_lifetime 3 seconds` is new because Pebble SIGKILLs five seconds after SIGTERM, so at the 30-second default Squid was killed mid-wait and the next start rebuilt the cache index from a "dirty log", while at 3 seconds it logs "Exiting normally" | Pinning by digest freezes the rebuilds that are the reason for choosing it, and `check-tags.sh` cannot parse a digest reference. Removing `PEBBLE_VERBOSE` takes Squid out of `docker logs`, Dozzle and the Vector archive with no error. Reusing a `gw_squid_cache` first written by the 24.04 image fails with `Permission denied` on every swap directory — observed — because it belongs to `proxy` (13) and Docker copies an image's ownership only into an empty volume; Pebble then restarts Squid inside a container Docker reports as running with `RestartCount` 0, so only `make smoke`'s :3128 check sees it. `/var/log/squid` is no longer a volume, so the log lives in the container's writable layer and goes with every recreate. Neither Ubuntu line yet carries CVE-2026-61642 (SQUID-2026:6, request smuggling by a trusted client, fixed upstream in 7.6) |
| Vector's file fingerprinting is left at the **0.58 default** | `checksum` over the first line. `device_and_inode` was set explicitly; against logrotate's rename-and-create it resumes at the stale checkpoint offset whenever the new file gets a recycled inode, dropping everything written until the next restart. Verified against `impl Default for FingerprintConfig` in the pinned source | Re-adding `strategy: device_and_inode` for "stability" reintroduces silent, intermittent loss of the access log — the one stream §5 says the archive exists to keep |
| Proxmox moved to **`chain-admin`** | Authentik runs on the Pi, so a Proxmox outage never blocks logging in — Proxmox is not a recovery tool and does not qualify for §4's exemption. It manages the whole virtualisation estate | Returning it to `chain-internal` leaves the hypervisor reachable from any LAN device with no authentication |
| **The Proxmox host is `pve.home.arpa`**, not a name in `${DOMAIN}` | `pve.${DOMAIN}` is Traefik's route, which every LAN client resolves to `${PI_LAN_IP}`; as the host's own name it would mean the Pi everywhere but on the host. RFC 8375 reserves `home.arpa` for home networks, so nothing here uses it (docs/08-proxmox.md §3) | Naming the host into `${DOMAIN}` gives one name two machines: `ssh pve.${DOMAIN}` reaches the Pi |
| **The Proxmox host resolves through `${PI_LAN_IP}`, then `1.1.1.1`**, with `${DNS_VIP}` first once failover is on | docs/05-router.md §2's single resolver is for DHCP clients, which choose among resolvers freely. Debian's resolver asks in order and moves on only when the first fails, so AdGuard answers while it is up and the hypervisor can still update while it is down. It needs no name in `${DOMAIN}` (docs/08-proxmox.md §5) | Without the fallback, the hypervisor cannot update or download while the Pi is down; with the public resolver first, every lookup bypasses AdGuard |
| **Proxmox's firewall admits its UI and SSH from `${ADMIN_SUBNET}` and `${PI_LAN_IP}` alone**, with `local_network` pinned to `${PROXMOX_HOST}/32` | The Pi cannot see a LAN device's direct connection to `${PROXMOX_HOST}:8006`, so only the host can refuse it. Proxmox adds `local_network` to its `management` set and computes it as the whole LAN, so the alias is what makes the set a restriction. The Pi's address carries Traefik, Uptime Kuma and every WireGuard peer (docs/08-proxmox.md §8) | Dropping the alias silently readmits the whole LAN, the TV and the vacuum included, to the login page; dropping `${PI_LAN_IP}` takes the route, the monitor and WireGuard's way in with it |
| AdGuard configured through the **API**, never by seeding `AdGuardHome.yaml`. The Pi's setup wizard stays a browser step; the standby's is automated | AdGuard owns that file and rewrites it, so seeding it means fighting for ownership and pinning a schema version that moves. This row used to call the wizard "a browser step nothing here can automate". At v0.107.79 that is false: the wizard is one unauthenticated `POST /control/install/configure`, which exists only until the first account is made (`internal/home/controlinstall.go` L443-L484, `openapi/openapi.yaml` L1299-L1323). The standby's `adguard-setup.sh` makes that call from the host itself, because the standby publishes :3000 and whoever posts first owns the resolver. Its `setup.sh` loads the firewall before starting the stack, and its `make up`, `make restart`, `make update` and `setup.sh`'s stack step refuse while `table inet standby` is not loaded, so nobody else can post first (docs/07-standby.md §7). The Pi's wizard stays manual by choice: its admin port is published nowhere, the account is the operator's to pick, and the wizard is reached through Traefik on `chain-internal`. The price is recorded rather than hidden. Until the Pi's wizard is done, any `lan-only` source that reaches `https://dns.${DOMAIN}` first can complete it — the Dozzle row's shape, for the length of an install | Writing the YAML directly works until AdGuard migrates the schema, then silently reverts or refuses to start. Automating the Pi's wizard would close its window, and needs the same care the standby takes: nothing may reach the port until the call is made |
| Scripts on the Pi call AdGuard's API at its **`gw_dns` address**, never through Traefik | With `userland-proxy: false` (invariant 6), Docker masquerades a connection from the host to its own published port to the bridge's address: `-o <bridge> -m addrtype --src-type LOCAL -j MASQUERADE`, observed on Docker 29.3.1, where the container logged the bridge's gateway as the source. `https://dns.${DOMAIN}` pinned to `${PI_LAN_IP}` therefore reaches `chain-internal` from an address outside `lan-only`, and Traefik answers 403 before AdGuard sees the password. On the Pi, `adguard-filters.sh` reported that as "rejected the credentials", and `lan-inventory.sh`, built the same way, could only report a failed login. Both now ask `http://<gw_dns address>:3000`, as `smoke.sh` and `failover-setup.sh` already did, so the credentials cross only the local bridge. `ADGUARD_URL` still overrides it for a run from another machine. AdGuard v0.107.79 answers a login four ways, and the scripts name each: 302 before its wizard, 403 for a wrong name or password, 429 once an address has failed five times, for `block_auth_min` (15 minutes by default), and 200. All four were observed against v0.107.79 | Going back to the public name makes every run on the Pi fail as a wrong password; `make validate` fails a script that does. Widening `lan-only` to the bridge's address to make it work hands `chain-internal`, the recovery tools included, to every process on the Pi and every host-network container, wg-easy among them |
| **No browser filter lists** in AdGuard's default set | The five uBlock lists were browser lists: AdGuard Home applies only their network rules and ignores the cosmetic ones, so they cost memory and download time at every refresh for little the DNS lists do not already block. `client-check.sh`'s probe names rely on HaGeZi Multi and the AdGuard DNS filter, not on them | Re-adding them for "more blocking" buys mostly rules AdGuard skips; an AdGuard that took them keeps them until they are deleted in its UI, because the script only adds |
| The blocklist file is the **default set, not an enforced one** — and the standby is a **read-only replica** for everything the Pi mirrors | The script adds what is missing and never removes or re-enables anything, so a list the operator disabled in the UI stays disabled. A list *deleted* there is missing by URL, and comes back the next time the script is run — by hand, or by `setup.sh`'s filters step — so disable rather than delete. The AdGuard DNS filter is present at either of its addresses, AdGuard's own `filter_1` and the list's source address, which the file named until October 2026: a `filter_1` deleted beside a copy held at the source address is not added back. That copy is the one list the script disables, and only while `filter_1` is enabled too (§7.22). An enforcing sync would silently undo a deliberate change on the next run. The standby sync *is* an enforcing sync, deliberately and in one direction. For the settings docs/07-standby.md §5 lists, the Pi's rewrites, rules, allowlists, clients and DNS settings replace the standby's every 15 minutes, and a rewrite or allowlist that exists only on the standby is deleted (adguardhome-sync v0.9.3 `internal/sync/action-general.go:73-105`, `:305-348`). The divergence guard is what keeps that from becoming this row's recurring mystery, for what it compares: rewrites and their switch, custom rules, allowlists, the filtering switch and interval, client names and IDs, blocked-service IDs, access lists and thirteen DNS settings. A change to one of those made on the standby since the last push makes the push refuse and alert, naming the difference, until the change is made on the Pi or discarded with `make standby-sync FORCE=1`. Any other mirrored setting changed there, such as a client's other fields, the blocked-services schedule, the remaining DNS settings, parental control, safe browsing or safe search, is overwritten silently (docs/07-standby.md §5). Blocklists are not mirrored, but the guard records the standby's at each push and refuses while they differ, until `FORCE=1` records the new set. The standby's own `filters.tsv` is additive too, though its script re-adds a list that was removed only in the UI, so a removal there is also a comment in that file | Making it authoritative turns "I turned that list off because it broke a site" into a recurring mystery. Editing a compared setting on the standby works until the Pi's next push, which then refuses every 15 minutes until someone decides. Removing the guard makes the edit vanish silently instead, which is already the fate of every setting it does not compare. Naming the AdGuard DNS filter by its source address again, or `filter_1` by another spelling of its own, loads it a second time beside `filter_1`; `make validate` refuses both |
| The `forward` chain accepts container traffic by **named bridge**, not `br-*` | The wildcard matched any bridge Docker happened to create — another Compose project's default network, a hand-made one, or this project's own `gateway_default`, which existed because `config-render` declared no network — and handed its containers the same forwarded-traffic trust as the gateway's own six. `host-prep.sh` now pins each bridge name with `com.docker.network.bridge.name` (Docker's generated `br-<hash>` changes on every recreate, so it cannot be named in a rule), `config-render` runs `network_mode: none` so the set is closed, and `validate.sh` fails if the two lists drift, rule by rule: a set that names any bridge names all six, so a drop such as the router's cannot exempt one, and no accept names an interface by wildcard, by exclusion or by a name nothing here creates. All six are accepted including the `internal` ones: same-bridge container traffic still traverses this chain with `iifname == oifname`, so omitting `gw-identity` would cut Authentik off from its own database. `gw-ddns` meets drops of its own first, which leave it public HTTPS and DNS alone (the DDNS row above). The `oifname` accept also requires `ct status dnat` (the row below), and the check counts it only in that shape | A bridge name is fixed at creation and Docker cannot rename one, so a network made before this refuses to work with the new ruleset — `host-prep.sh` detects that and prints the recreate, rather than leaving a ruleset that looks applied. Going back to `br-*` re-opens the hole silently; the validate check is what makes that visible. `docker0` deliberately stays: it is one named interface rather than a pattern, and an ad-hoc `docker run` for troubleshooting lands there |
| Into the container bridges `forward` admits **only what Docker DNAT'd**: `oifname { <the six> } ct status dnat accept`, the same on `docker0` and on the DMZ's grants; above them all it **drops what was addressed to loopback**, `ct original ip daddr 127.0.0.0/8 drop`; and **`wg0`'s accept names its out-interfaces**, `${LAN_IF}` and `${DMZ_IF}` | A host that routes `${DOCKER_SUBNET}` via this Pi, a peer, or a DMZ host, whose default route is the Pi, can address a container directly. Docker stops that itself on the internal networks, the socket proxy's and Postgres's: whatever comes from outside their subnet is dropped in `DOCKER-INTERNAL` (`setupInternalNetworkRules`, `iptabler/network.go` at docker-v29.8.1; the same rule in `DOCKER-ISOLATION-STAGE-1` at v27.5.1), in every version and configuration short of `"iptables": false`. On the other four an unpublished port is dropped by the `DOCKER` chain's default rule since Engine 28.0, unless gateway mode is `nat-unprotected`. A published port, though, is stopped at the container's own address only by a `raw` `PREROUTING` drop, per port since 28.0 and for every packet to that address since 28.2 (`filterDirectAccess`, `iptabler/endpoint.go`), and `allow-direct-routing`, `DOCKER_INSECURE_NO_IPTABLES_RAW=1` and the `nat-unprotected` and `routed` modes all remove it. Docker's per-port accept ignores the host address, so every published port then answers there: the LAPI's 8080, published on `127.0.0.1:808` precisely to keep it off every real interface, among them. The loopback publish has a second way in. Docker DNATs it in `nat` `PREROUTING`, whose `DOCKER` chain takes every packet to a local address (`--dst-type LOCAL`, `iptabler/network.go`), whichever interface it came in on while the userland proxy is off (`setPerPortNAT`, `iptabler/port.go`), so a host that sends `127.0.0.1:808` with this Pi as next hop reaches the LAPI as a DNAT'd flow, which `ct status dnat` passes. Docker's `raw` drop of that (`filterPortMappedOnLoopback`, since 28.0) goes with `DOCKER_INSECURE_NO_IPTABLES_RAW=1`. Nothing the Pi forwards was legitimately addressed to loopback: the host's own connections to the LAPI leave by `output`. Every other published port is DNAT'd from a real address, so `ct status dnat` passes all of them, a peer's and the DMZ's included; container egress, same-bridge traffic and a container's connection to another's published port arrive on a bridge and keep the `iifname` accept. Measured on a testbed, §7.21 | Taking `ct status dnat` off any of them, or giving `wg0` its unbounded accept back, leaves the boundary to Docker's `raw` drop: with `allow-direct-routing` a LAN host reached the LAPI at its container address. Without the loopback drop, or with it below the `iifname` accept, `DOCKER_INSECURE_NO_IPTABLES_RAW=1` hands the LAPI to a LAN host that sends `127.0.0.1:808`, and to a container that forges the packet, which Docker's default `NET_RAW` allows; both reached it on the testbed. Spell the test `ct status dnat` alone: nft 1.0.9 and 1.1.3 compile `!= dnat`, `== dnat`, `eq dnat` and `{ dnat }` as a compare of the whole status word with `0x20` (`--debug=netlink`), not as a bit test, and a DNAT'd flow at `forward` holds other bits besides, so the first matches every DNAT'd flow, as it did when it cut peers off Traefik on the testbed, and the others match none. `make validate` walks `forward` with non-DNAT'd TCP, UDP and ICMP from the LAN, from outside it, from the peers and from the DMZ to every bridge `host-prep.sh` creates, `gw-ddns` among them, and `docker0`; with flows DNAT'd from `127.0.0.0/8` from those and from every bridge; with DNAT'd Traefik, AdGuard and Squid traffic from the LAN and the peers; and with the peers' TCP and UDP to every LAN host but the Pi and the standby, whose drops are their own, to port 22 alone on the media and apps VMs, whose drops take the rest, and to the DMZ and the internet. It fails what admits the first two or refuses the last two, reads `ct status` with an operator or braces as unknown, and refuses a `nat` chain on `prerouting` in the gateway's own ruleset, whose DNAT it would take for Docker's |
| Images pinned to **current releases**, nothing held back | This build has never been deployed, so there is no upgrade path to protect; a year-old identity provider is a worse risk than an untested minor. Every pin is its project's newest stable release as of 2026-09-25, checked against each registry and each upstream's own tags rather than taken from `check-tags.sh` alone, which had reported two stale pins current for a year. Three former holds were reopened and moved, each with its own row: Postgres to 18, Squid to the 26.04 rock, and wg-easy to 15. `HELD` in `check-tags.sh` still names Postgres and Squid, but as *future* holds — a Postgres major once there is data, an interim Ubuntu base for Squid — not as pins behind today. Redis was a fourth hold and is gone, below. The media VM's pins are selfhost-media's, outside this row | Holding a pin now needs a reason written in three places — the stack file, `HELD` and this section — or `make check-tags` reports it, and a reason that stops being true should be removed rather than left to excuse the next release |
| Postgres at **18**, the volume mounted at `/var/lib/postgresql` | Moved while nothing is deployed, the one time a major costs a tag rather than a migration. Authentik documents "PostgreSQL 14 - 18" (`website/docs/install-config/configuration/configuration.mdx:68` at 2026.8.3) and enforces only Django 5.2.17's floor of 14. Upstream develops against `postgres:18` (`scripts/compose.yml`), but its production compose still ships `postgres:16-alpine` (`lifecycle/container/compose.yml:17`), so this is inside the supported range and ahead of the stock install. Measured rather than read: Authentik 2026.8.2 applies all 776 migrations to a fresh 18.6 cluster, and a `pg_dump` 16.15 dump of that schema replays into 18.6 through `restore.sh --drill`, after which Authentik reports no migrations to apply. The image changed its layout at 18. `PGDATA` is `/var/lib/postgresql/18/docker`, and the entrypoint **refuses to start** with anything mounted at `/var/lib/postgresql/data`, empty or not, so the volume goes on the parent; that also lets a later major sit beside this one. `restore.sh` reads the mount as well as the image from the stack, and `validate.sh` fails a pairing of the two that disagrees. New clusters initdb with data checksums on. On an SD card that is the point: a damaged heap page fails `pg_dump` with `invalid page in block`, which fails `gateway-backup.service` and alerts, whereas 16's default dumped the same page with exit 0 | Mounting the volume back at `.../data` stops Postgres starting at all. Reverting only the tag is worse, because it is silent: a pre-18 image with the mount on the parent puts its own `VOLUME /var/lib/postgresql/data` on an anonymous volume and initdbs an empty cluster there, and Authentik migrates it, makes `akadmin` from the bootstrap password, records its setup and applies the blueprints: it looks like a working install with every household account gone, a dump of it passes the drill, and the real cluster sits untouched under `18/docker`. The move is **one-way once there is data**. `pg_dump` 18 emits `SET transaction_timeout = 0;` unconditionally and 16 rejects it (`unrecognized configuration parameter`, reproduced), so no dump taken after the move replays into 16; `backup.sh` records `postgres_major` in the `MANIFEST` and `restore.sh` refuses a dump from a newer major before it stops anything. `\restrict` is not the obstacle — 16.15 emits it too; an earlier version of this row said otherwise. The next major is `make backup`, the bump, then `make restore FROM=…`, which is the path the drill already proves every week. `pg_upgrade --link` becomes possible from 18, but needs an image carrying both majors' binaries and matching checksum settings, and nothing here tests it |
| **Redis removed.** Authentik has not used it since 2025.10 | `AUTHENTIK_REDIS__*` is absent from `authentik/lib/default.yml` and from the configuration reference at 2026.8.x, and upstream's own compose file ships no Redis service. A container whose every option is ignored by the software beside it is §6's failure exactly — indistinguishable from one that works, and costing a healthcheck, a volume, a `depends_on` and memory on the Pi for it. Upstream notes Postgres carries roughly 50% more connections after the change; this deployment runs `postgres:18-alpine` at its defaults and nothing here sizes `max_connections`, which is the thing to watch | Re-adding it "because the docs used to say so" restores a dependency the identity provider cannot see; `gw_authentik_redis` is no longer created by `host-prep.sh` and was never in the backup |
| Authentik at **2026.8.3**, and the media volume at `/data` | A maintenance release, not a security one: its "Fixed in 2026.8.3" list carries no security backport, and no advisory published by 2026-09-25 names it. 2026.8.2 remains the floor, and was a security release — its five advisories now carry CVEs (`GHSA-qgqp-xh8r-v73r` CVE-2026-94606, `GHSA-h6c5-mpvq-j4jc` CVE-2026-94609, `GHSA-m9h4-7j9c-55x9` CVE-2026-94611, `GHSA-cqj8-fxxf-9pg7` CVE-2026-94612, `GHSA-cxwx-9x59-28qm` CVE-2026-94613). NVD showed none of them on release day because GitHub is authentik's CNA and publishes an advisory before its CVE is assigned, which `SECURITY.md` now records. None reaches this deployment as provisioned — three need a SAML Source, the email authenticator or delegated group management — but CVE-2026-94611 (stored credentials readable with view permission alone) names proxy providers, which this deployment uses, so it would apply the moment a view-only account is created. What 2026.8.3 changes here: one empty merge migration, `authentik_core.0065_merge_20260916_1253`, with `0064`'s dependencies rewired; the embedded outpost re-authorising a session when an administrator starts or ends impersonation; and rustls 0.23.45 (RUSTSEC-2026-0285, on the server's own TLS listener, which is not published here). Verified at the tag against 2026.8.2: `authentik/lib/default.yml`, `packages/ak-common`, `authentik/root` and the embedded outpost's `src/outpost/` are byte-identical, so every `AUTHENTIK_*` variable in `stacks/identity.yaml`, the `/outpost.goauthentik.io/auth/traefik` route and all twelve `X-authentik-*` headers are unchanged. Run rather than read: `lifecycle.migrate` from 2026.8.3 over a database migrated by 2026.8.2 on Postgres 18.6 applies exactly that one migration (777 in all) and exits 0 | `restore.sh` still refuses a post-bump dump into an older pin, and at this bump it is the only thing that does: running 2026.8.2's `lifecycle.migrate` over the 2026.8.3 schema logs "Unsupported downgrade detected" and exits 0 (observed), leaving a migration row the code does not know. The next minor must be 2026.11 — `ensure_allowed_version` refuses to skip a minor family. 2026.8.4 is pending on `version-2026.8` and touches the forward-auth surface (leftmost rather than rightmost `X-Forwarded-For`, no HTTP/2 to upstreams), so re-read it when tagged. Do **not** set `AUTHENTIK_LISTEN__TRUSTED_PROXY_CIDRS`: the default contains `172.16.0.0/12`, which covers `gw_edge`, and setting the variable *replaces* the default rather than adding to it |
| CrowdSec at **v1.8.1** | Every option this stack sets is unchanged in name, default and mechanism at the tag — the image config, the `_busy_timeout=100000` DSN, `BOUNCER_KEY_*` handling, the acquisition and AppSec keys — read from the source, with the commit log as the primary record because release bodies were only reachable as summaries. v1.8.0 carries two security fixes (`GHSA-g2x2-jgfg-pg7g`, HTTP acquisition body cap; `GHSA-rh69-4vqj-9gj8`, kubernetes-audit webhook), neither on a surface this deployment exposes. Two new behaviours are recorded rather than configured: first start migrates the SQLite schema in place (ent append-only plus `DROP INDEX decision_value` replaced by a composite index; `bouncers` gains `stream_cursor`; the four tables `restore.sh` asserts remain), and delta pulls on `/v1/decisions/stream` are keyed on that per-bouncer cursor rather than `last_pull`, so the first pull after the bump re-sends every active decision — a cache `Set` in the plugin, and a skip for addresses already in the nftables set (whose timeouts are not refreshed: that skip is standing behaviour, below). On 2026-09-05 the installed hub closure differed from v1.7.8's frozen hub branch by one parser, `appsec-logs` 0.5 → 0.6; that is one day's measurement, not a property of the tag, since hub content is not pinned (the next row) | Take `make backup` before `make up` for this bump so a pre-migration snapshot exists for `make drill`. A dump from v1.8.1 restored into v1.7.8 is the schema running ahead of the code |
| `make ban` **refuses a whitelisted address**, and **restarts the host bouncer** when the address is already in its sets | The engine's whitelist filters detections, never a decision added by `cscli` (§5's whitelist row), and the host bouncer has no trusted-IP list: `make ban IP=<a LAN device>` was accepted by the LAPI and served to the bouncer, cutting that device off DNS, SSH and WireGuard for 24 hours (run against v1.8.1). The guard reads `config/rendered/crowdsec/whitelists.yaml`, not a copy of it, and refuses every address while that file names no network, as an empty or truncated render would. It judges an IPv4-mapped address (`::ffff:192.168.0.50`, the form a dual-stack socket reports an IPv4 client in) as the IPv4 address the bouncer bans it as (`nftables.go:184-235` at v0.0.36), and refuses that spelling, which `make unban` and the restart below would not find. And the bouncer never lengthens a kernel ban: `commitAddedDecisions` skips an address already in any of its sets (`nftables.go:184-189` at v0.0.36 and v0.0.38), the LAPI sends the longer decision once and never again (its stream cursor, and `longestDecisionForScopeTypeValue` keeping the shorter expiry out of `deleted`), and a restart's first pull sends every active decision at its longest. Run with the v0.0.38 binary against v1.8.1: a 3 m import then a 30 m `cscli` ban left the element at its 3 m timeout and the set empty after three minutes while `cscli decisions list` showed 26 left; after a restart the element held 29m58s. The Traefik plugin takes the longer one regardless (`cache.Set` in `handleStreamCache`) | Dropping the guard lets one mistyped `make ban` lock a household device or the operator's own phone out of DNS and the VPN. Dropping the restart leaves a `make ban DURATION=24h` over a scenario's 4 h ban enforced in Traefik for 24 h and in the kernel for 4: DNS, WireGuard, SSH and Squid open to it for twenty. The restart lifts every kernel ban for the second it takes, so it runs only when the address is already in a set. A Central API refresh that lengthens an entry meets the same skip, and nothing restarts the bouncer for it |
| CrowdSec's remediation policy is **the image's own `profiles.yaml`**, frozen in `gw_crowdsec_config` at first start | No file here declares how long a ban lasts. The image's `config/profiles.yaml` at v1.8.1 bans an Ip- or Range-scoped alert that carries `remediation: true` for a flat 4 h, with no escalation for repeat offenders (`duration_expr` commented out), and `simulation.yaml` has simulation off. Like `config.yaml` (the SQLite row's `use_wal`) and `console.yaml`, both are copied into `gw_crowdsec_config` only on the first start, and then with `rsync --ignore-existing` (`docker_start.sh:321-332`), so an image bump that changes them never reaches an existing install, and an edit inside the volume, or `cscli simulation enable`, stands with nothing here to see it. Run on v1.8.1: a profile edited to 17 h in the volume survived a restart and gave a posted alert a 16h59m ban, and an image whose staged profile said 8 h left the volume's untouched. `profiles.yaml` and `simulation.yaml` are byte-identical from v1.6.4 to v1.8.1, so no install of this repository has missed a change. Community-blocklist decisions carry the Central API's durations, and `make ban` defaults to 24 h | Bumping CrowdSec without diffing `/staging/etc/crowdsec/profiles.yaml` and `simulation.yaml` in the new image against the volume's copies keeps the old policy silently. Editing the profile in the volume changes every ban with no record here: write it down in this row if it is ever done |
| CrowdSec hub content **floats**; only the image is pinned | cscli follows hub `master` while v1.8.1 is the newest release, and the frozen `v1.8.1` branch after that (`cmd/crowdsec-cli/core/require/branch.go:92-112`). The entrypoint downloads the index again once it is more than 24 h old (`docker_start.sh:56-64`, `:82-89`), and both `cscli hub upgrade` (`:91-99`, `:219`) and the `COLLECTIONS` install (`:224-227`; `pkg/hubops/download.go:63-92`) then move every installed item to it but a tainted one (`download.go:47-50`), which since the `seo-bots-whitelist` row are `crowdsecurity/linux` and `whitelist-good-actors`; data files refresh on a seven-day shelf life. Run with v1.8.1 against two hub commits: from 2026-09-05 to 2026-10-03, 90 of 283 installed items moved — 84 AppSec rules, four new virtual patches, `appsec-virtual-patching` 15.8 → 16.2 and `http-logs` 1.3 → 1.4 — with the image tag and every file here unchanged; while the index was under 24 h old, none did. Deliberate: new virtual patches arrive without a bump, and AppSec here only screens callers `lan-only` refuses anyway. `cscli hub list -o json` is the record of what runs | `NO_HUB_UPGRADE=true` pins nothing: the `COLLECTIONS` install moved the same 90 items (run). A real pin is a mounted `config.yaml.local` with `cscli.hub_branch` set to a hub commit and the internal `__hub_url_template__` pointed at `raw.githubusercontent.com/crowdsecurity/hub/%s/%s` (run: nothing moved), and it then stops new virtual patches until moved by hand. Detection and in-band AppSec blocking can change with no commit here to explain it; read `cscli hub list -o json` before blaming a change |
| CrowdSec console enrolment is a **hand step**, made once with **context sharing off**; nothing passes `ENROLL_KEY` | The v1.8.1 entrypoint runs `cscli console enroll` at every start while `ENROLL_KEY` is set, under `set -e` and with no record that it enrolled before (`docker_start.sh:6`, `:425-438`), and cscli exits non-zero on any refusal or error from the console (`cliconsole/console.go:94-96`), so the LAPI and AppSec never start. Run against a stand-in console: a 403 for the key and a 500 each crash-looped `gw-crowdsec`, which healed only once the console answered 200. `cscli console enroll` also turns on `context` by default (`console.go:246`), whose `target_uri` is each request's path with its query string (hub `contexts/crowdsecurity/http_base.yaml`; Traefik keeps the query in `RequestPath`), so a Jellyfin `api_key` reached the stand-in in an `http-probing` alert's signal (run). Enrolment rides on the Central API credentials in `gw_crowdsec_config` and outlives restarts without the key. On a paid plan it also gives the console write access: PAPI orders add decisions that pass the LAPI allowlist alone, never the parser whitelist, and delete any decision (`papi_cmd.go:38-186`), and a stand-in console's ban of a `${LAN_SUBNET}` address reached the host bouncer's stream (run). The console account is then inside the trust boundary of a root process: give it a second factor, and put the trusted ranges in a LAPI allowlist (`cscli allowlists`) before enrolling | Passing `ENROLL_KEY` again brings back a CrowdSec that a console refusal or outage keeps down at every start, with context on. `make smoke` fails while context sharing is on. Enrolling on a paid plan without the allowlist lets a console user, or a compromised console, drop the LAN, WireGuard or Docker range in the Pi's kernel |
| Dozzle at **v11.1.1**, the image check **off**, the release check **manual**, and the setup wizard's four settings **locked by environment** | **A security release, and not labelled as one**: `GHSA-v879-vjhp-gmhc` (stored XSS in the log viewer, CVSS 6.1, affected "<= 11.0.1", no CVE) let any process that writes a container log forge the U+E002/U+E003 URL markers around a `javascript:` URL, which the viewer rendered as a live link; the v11.1.0 notes call the fix "URL marking improved in logs". Every `DOZZLE_*` key set here keeps its name and default, now in `internal/cli/args.go`; `off` still unregisters every image-check route, including the new `/api/update/self/check`; `main.go` still `log.Fatal`s on a release-check mode other than `automatic` or `manual`; `/dozzle healthcheck` is byte-identical; `ServiceList` keeps its swarm-manager guard. v11.1 adds a setup wizard with a no-login write window: for 15 minutes after a start whose `/data` is empty, anyone who reaches Dozzle may write `/data/dozzle.yml` and `users.yml` through `/api/setup` and ask Dozzle to restart itself. Upstream's guard — a reboot "can't open it" — assumes `/data` is a volume; here it is a tmpfs, so every start is a fresh install, and Dozzle's persistence probe counts any mount at `/data` as persisted. Run against v11.1.1 with this stack's previous environment: an anonymous `POST /api/setup/account` returned 201 and created an account, `PATCH /api/setup/config` 204, and the restart 202, stopped only by the proxy's `POST=0`. `DOZZLE_AUTH_PROVIDER`, `DOZZLE_ENABLE_SHELL` and `DOZZLE_AUTO_UPDATE` are therefore set beside `DOZZLE_ENABLE_ACTIONS`; with all four locked every write and the restart answer 409, also observed. One new call is denied by the proxy and needs nothing done: `GET /api/setup` inspects Dozzle's own image (`GET /images/{id}/json`), and Dozzle discards the error without logging it | Deleting any of the three new keys "because it only restates the default" reopens the write window after every restart — the value is the default; the lock is the point, and `validate.sh` asserts all four. `IMAGES=1` or `SERVICES=1` on the proxy remain the wrong repairs. A named volume at `/data` would close the window after the first start but not during it, and would add a volume `host-prep.sh` must create and the backup must carry, for a log viewer's preferences. The wizard still opens once in each new browser after a restart; with everything locked it can offer only Dozzle Cloud, whose linking the `none` provider leaves to anyone past `chain-admin` — unchanged from v11.0.1, and not switchable off at this version |
| Uptime Kuma at **2.5.5**, the **`-slim-rootless`** image | The slim build leaves out Chromium and the embedded MariaDB, neither of which anything here uses: 849 MB against 2.49 GB for `2.5.5-rootless` (measured), and no browser in a container that fetches addresses every minute. Rootless runs as uid 1000, so the root filesystem is read-only with every capability dropped; `/app/data` belongs to that user in the image, and Docker copies the ownership into the empty volume on its first mount (observed). `UPTIME_KUMA_DB_TYPE=sqlite` skips the first-start page that asks for a database. The update check is off by the monitors step, like Dozzle's release check. Kuma still fetches IANA's RDAP bootstrap list weekly, which no setting stops (2.5.5 `server/model/domain_expiry.js`) | The full image adds 1.6 GB and a browser. A root image puts root in the one container that probes every address it is given |
| docker-socket-proxy at **`v0.5.0`**, spelled with the `v`, **IPv4 only**, and **`CONTAINERS=1` confined by a template** to the list and each container's `json`, `logs` and `stats` | Upstream stopped publishing unprefixed tags after `0.3.0` (2024-09-09); every release since carries a `v`, and there is no `0.4` or `0.5`. `check-tags.sh` compared `0.3` only with tags of its own shape, so it reported "current" for a year while the pin sat on HAProxy 2.2.33, a branch docker-library no longer builds. v0.5.0 is HAProxy 3.4.2 on Alpine 3.24; the ghcr and Docker Hub digests are identical. Every variable `stacks/core.yaml` sets keeps its name and default at the tag, `http-request deny unless METH_GET \|\| { env(POST) -m bool }` still precedes every allow, and the two new ACLs, `ALLOW_PAUSE` and `ALLOW_UNPAUSE`, are POST endpoints `POST=0` already refuses. Run, not read: `/version`, `/containers/json` and `/events` pass; `/images/*`, `/services` and every POST answer 403. That run asked for nothing else, and this row used to treat `CONTAINERS=1` as the container list and its metadata. Upstream's allow is `^(/v[\d\.]+)?/containers` with no end (`haproxy.cfg:60` at the tag), so it passes every GET Docker serves there (`daemon/server/router/container/container.go:29-40`, identical at docker-v29.3.1 and v29.8.1): `archive`, which tars any path in a container with its volumes and bind mounts mounted, `export`, `changes`, `top`, and `attach/ws`, a websocket onto the container's stdin. Run against v0.5.0 with this stack's environment: `archive` returned a file out of a named volume, and `attach/ws` answered `101 Switching Protocols`. Code running in Traefik, Dozzle or Vector could therefore read `wg-easy.db`, with the server key and every peer's, Authentik's Postgres files, CrowdSec's LAPI credentials and the host's `/var/log`. `config/static/socket-proxy/haproxy.cfg.template` is now mounted over the image's: upstream's own file, byte for byte, with one marked `http-request deny` ahead of every allow, refusing anything under `/containers` but the list and a container's `json`, `logs` and `stats`. That is all the three readers call, read from source. Traefik v3.7.13's Docker provider calls `ServerVersion`, `ContainerList`, `ContainerInspect` and `Events` (`pkg/provider/docker/pdocker.go:74-159`, `shared.go:43`). Dozzle v11.1.1 adds `Ping`, `Info`, logs and stats (`internal/container/docker/client.go`); its attach and exec are POSTs, which `POST=0` refuses (moby `client/v0.6.0` `container_attach.go:78`). Vector 0.58 calls `events`, `list_containers`, `inspect_container` and `logs` (`src/sources/docker_logs/mod.rs:440-796`). Run as well, the three images against the template: Traefik built a router from a container's labels, Dozzle streamed stats and logs, and Vector archived a container's lines, with nothing refused, while `archive`, `export`, `changes`, `top`, `attach/ws` and their upper-case, percent-encoded and dot-segment spellings answered 403. The entrypoint renders the template into `/tmp/haproxy.cfg` at every start, and a restart mounts the file afresh (observed after a replace, which is how git writes it), so a change reaches the proxy at its next restart and not before. `make reload` does not restart it: it fingerprints only what config-render writes, and this file is in `config/static`, so after a pull that changes it the step is `docker compose restart docker-socket-proxy`. `make validate` fails a missing mount, a block anywhere but between `frontend dockerfrontend`'s `deny unless METH_GET` and its first allow, one holding anything but its rule and comments, one whose regex holds a character beyond printable ASCII, a POSIX class, an escape other than `\d`, `\w`, `\s`, `\b`, their capitals or one before a punctuation mark but a backslash, a quote, a `#` or a `${`, each of which HAProxy's `parse_line`, PCRE2 compiling bytes without UTF, or the entrypoint's `sed` reads otherwise than the check does (HAProxy 3.4.0 `src/tools.c`, `src/regex.c:345-351`), or one that lets any of those paths through, a file that holds any byte but printable ASCII, a tab and a newline, or differs from upstream's outside the block, byte for byte, a pin the file was not taken from, and, where the image is pulled, an image whose own template differs; `make smoke` asks the live proxy from a throwaway container on `gw_socket`, and compares the `/tmp/haproxy.cfg` it is running with this checkout's file, because a block tightened since the last start passes every probe while it sits unread (observed). What `CONTAINERS=1` still exposes is inspect, which carries every container's environment, and every container's logs: the class `PG_PASS` and `WG_ADMIN_PASSWORD` are in. An install that ran before this should treat every key in a container's files as read, WireGuard's first: a peer's key reaches `${WG_SUBNET}` from the internet, and nothing records whether it was taken. `DISABLE_IPV6: 1` is new: both 0.3 and v0.5.0 bind `[::]:2375 v4v6` by default and exit at once on a kernel without IPv6 (observed on both), while `gw_socket` is IPv4-only, so the v6 listener bought a dependency and nothing else. At `LOG_LEVEL: warning` the proxy records **no** denied request — observed; HAProxy logs each request, refusals included, only at `info` | Writing the pin as `0.5` or `0.5.0` names a tag that does not exist. Adding `read_only: true` without a tmpfs at `/tmp` stops it starting, because v0.5.0 renders its configuration to `/tmp/haproxy.cfg` on every start. `BIND_CONFIG` in its environment now overrides the listener, which v0.3 ignored. HAProxy 3 prints three warnings at every start, into the archive — missing timeouts on the `docker-events` backend, and running as root with neither `chroot` nor `user`. All three are upstream's configuration, the second pair because the socket is only reachable as root; they are noise, not a fault. Dropping the mount or the block hands every file in every container to Traefik, Dozzle and Vector again, with nothing failing, and so does moving the block into `backend docker-events`, where it judges only `/events`: the hash outside the block is unchanged, and `archive` and `export` were served again (observed on v0.5.0); `make validate` and `make smoke` both catch it. A `.if` that is never true around the rule, or an allow inside the block with its keyword quoted, does the same with the hash unchanged (observed), and `make validate` fails anything in the block but the rule and comments. So does a regex ending `\|\x2e\x2a` or `\|'.*'`, which HAProxy reads as `\|.*`, matching every path, where a check compiling the text as written does not: archive, export and `attach/ws` were served (observed on 3.4.2), and `make validate` fails such a regex. So does a scope spelt `containerſ` or `contaıners`, which Python's case folding matches to `/containers` and PCRE2's, ASCII alone, never does: the same three were served (observed), and `make validate` fails any character beyond printable ASCII. So does a line in the block holding `# off`, then a form feed or a `\r`, then the rule: HAProxy splits its configuration at `\n` alone and ends a line at a `\r` as at a `#` (`src/tools.c:7636`, `:6655-6661`), so it read one comment where a check splitting lines as Python does read the rule, and the same three were served (observed); `make validate` fails any byte in the file beyond printable ASCII, a tab and a newline, and hashes the file as the bytes it is, which also fails an upstream line joined to the one above it by a lone `\r`. Expecting `make reload` to apply an edit to the block leaves the old block running until something restarts the proxy. Editing upstream's lines in the copy leaves a bump nothing to compare with: the block is the only difference allowed, and a bump copies the new tag's `haproxy.cfg`, puts the block back and records the tag and hash in `validate.sh`. Adding a path to the block's list for a new reader is a decision, not a repair: `top` and `changes` describe a container, `archive` and `export` hand it out, and `attach/ws` writes to it |
| Unbound is **`klutchell/unbound`** at 1.26.1, not `mvance/unbound` | `mvance/unbound:1.22.0` published a single image, `linux/amd64`, and its `-rpi` sibling only `arm/v7`; upstream has not committed since 2024-10-19. The resolver could never have run natively on the Pi, while `make check-tags` reported it current — a repository that stops publishing never looks behind — and the README said every image was arm64-capable. klutchell publishes amd64, arm/v6, arm/v7 and arm64 for every NLnet Labs release, checks the tarball's SHA-256 and ships `FROM scratch`. 1.22.0 carried every Unbound CVE fixed since, among them CVE-2025-11411 (promiscuous-NS domain hijacking), CVE-2026-33278 (possible RCE in DNSSEC validation, 1.25.1) and CVE-2026-81642 (heap overflow digesting a DNSKEY, 1.26.1). Run, not read, under `no-new-privileges` with Docker's default capabilities: the image's own `unbound-checkconf` rejects the previous file (`auto-trust-anchor-file ... does not exist in chrootdir /var/unbound`) and passes this one; the daemon binds 53 and drops to its own user, 101:102 with `CapEff` 0. Its entrypoint is bare `unbound` with no `-d`, hence `do-daemonize: no`; the trust anchor is baked into `/var/unbound`, which that user owns; `chroot: ""` is the image's own setting. The health check puts options before operands because this `drill` is musl-built: a trailing `-p` was observed to be ignored. It exits 0 on SERVFAIL — healthy means answering, `make smoke` proves recursion — and 1 with nothing listening, also observed. Inherited from 1.26.1 and deliberately not overridden: `serve-expired-client-timeout` 1800 (RFC 8767), `so-sndbuf` 4 MiB, `val-clean-additional: no` (part of the CVE-2026-85501 fix) and a `module-config` without `subnetcache` | Removing `do-daemonize: no` makes Unbound fork and exit 0 with an empty log — observed — and `restart: unless-stopped` loops it silently, the shape of the root-hints crash loop. Mounting a volume or tmpfs at `/var/unbound` either starts empty or masks the fresher anchor each image bump carries, and an anchor directory UID 101 cannot write is fatal at the first RFC 5011 update. Adding `NET_ADMIN` to silence the socket-buffer warnings hands the resolver the network stack. Re-adding `root-hints:` points at a file the compiled-in hints make unnecessary. Returning to mvance restores an image that cannot execute on arm64 |
| wg-easy at **15.4.0**, seeded once by `INIT_*`, then **converged** by `wg-easy-config.sh` | v14 has not been rebuilt since its branch last moved on 2025-06-03: its dependencies are frozen (h3 1.12.0 carries CVE-2026-23527), and it writes an unvalidated client name into `wg0.conf`, the pattern CVE-2026-72603 names in 15.3.0 and 15.4.0 fixes; nothing will fix it on the 14 line. The hold existed because v15 keeps its configuration in `/etc/wireguard/wg-easy.db` rather than the environment; with nothing deployed there was no data to migrate, only a design to change. Run, not read — 15.4.0 built from its tag and started with this stack's environment: `INIT_*` seeded the CIDR, DNS, allowed IPs, host, port and the `admin` account and closed setup; a restart with `INIT_HOST` and `INIT_DNS` changed logged "Setup already done" and kept the old values, so `INIT_*` stops reaching wg-easy at the first start. `wg-easy-config.sh`, which `make reload` runs, therefore sets the host, port and DNS peers are given and wg0's listen port through the API, and the CIDR only with `RENUMBER=1`, because that re-addresses every peer. Against a 15.4.0 server (the image built from its tag, `wg` stubbed): each converged, a downloaded configuration carried the new `Endpoint`, `DNS` and `Address` at once, and a second run changed nothing. It reads the database first and logs in only when something differs and `admin` has no TOTP, because wg-easy answers a TOTP account's Basic login with the same 401 "Session failed" as a wrong password (`server/utils/session.ts` L102-108 at 15.4.0; observed): with TOTP on it does not ask, and names each value and where in the UI to set it, so a re-run after setting them reads a database that agrees. `make smoke` runs the same read, as `--check`, names every value that disagrees, and fails while TOTP is off (the next row). The masquerade device and the peer keepalive have no `INIT_*` variable and defaulted to `eth0` and 0; `wg-easy-config.sh` sets them through the API, observed to re-run PostUp with the new device, and must run before the first peer because each peer copies the keepalive when made. The session cookie is `HttpOnly; Secure` (observed) | Leaving `PASSWORD_HASH` in the stack file stops the container at start — observed, exit 1 with "You are using an invalid Configuration"; the old claim that v15 "locks you out" understated it. An incomplete group 1 is worse than drift: with `INIT_PORT` empty, setup was never closed and an **anonymous** `POST /api/setup/2` created the administrator (observed), which is why `WG_PORT` now carries `:?` and `validate.sh` requires all four. `INIT_IPV4_CIDR` without its IPv6 pair was ignored and 10.8.0.0/24 kept (observed). Dropping `DISABLE_IPV6`, or spelling it anything but `"true"`, gives every peer IPv6 and an ip6tables masquerade out of `${LAN_IF}` that the `wg0` accept admits in `table inet` — the v6 path §7.2 says does not exist. `INSECURE: "true"` "to make the raw port work" strips `Secure` from the cookie the Traefik route uses. Pinning the floating `15` moves the software under the verification; upstream's `latest` is still v14. Dropping the database read in front of the login makes every reload fail at the vpn step once TOTP is on, as the next row requires; renumbering without being asked breaks every peer's imported configuration at once |
| The wg-easy admin account is **root on the host network namespace**, so its **TOTP is on** | v15's Hooks tab stores arbitrary shell that `wg-quick` evaluates as root, in a container with `NET_ADMIN`, `network_mode: host` and an `nft` binary. Anyone holding that session can delete `table ip crowdsec` or empty `inet gateway`, which invariant 9 exists to prevent. v14 reached the same place only through a bug. TOTP is on, by the owner's decision D9 of 2026-10-03, turned on in the UI after `wg-easy-config.sh` first runs (docs/01-install.md, Post-install step 3), since Basic authentication — which that script uses — is refused for a TOTP account. `make smoke` fails while an enabled admin account with a password has `users_table.totp_verified` 0, read-only through `wg-easy-config.sh --check`, and names the steps; the read needs root, so the daily run and `sudo make smoke` make it, and an unprivileged run without a sudo that does not ask skips it and says so. It reads the flag because the API cannot tell: Basic authentication answers a TOTP account and a wrong password alike (`server/utils/session.ts` L102-108), and only the password login, `/api/auth/password`, answers `TOTP_REQUIRED`, and only to the right password (`api/auth/password.post.ts`). Setup stores the key with `totp_verified` 0, and only a confirming code sets it (`api/me/totp.post.ts`, `UserService.verifyTotp`), so a key never confirmed reads as off. Observed against 15.4.0 built from its tag: off failed the check, a key without its code failed it, on passed it, and a wrong `WG_ADMIN_PASSWORD` changed neither verdict. The password itself now sits in the container's environment as plain text, readable through container inspect, which the socket proxy serves Traefik, Dozzle and Vector, the class `PG_PASS` is already in; rotating it in the UI leaves that copy inert. Until the proxy's template refused `archive`, `wg-easy.db` itself, every private key in it included, was readable the same way (the socket-proxy row) | Treating it as "just the VPN panel" and leaving it on a short password protects the firewall with that password. Turning TOTP off, or `cli db:admin:reset`, which clears it, reopens that password to every `gw_edge` container; the daily `make smoke` fails until it is on again. TOTP slows a holder of the password and does not stop one, since 15.4.0 limits no attempt: `server/middleware/` holds only `setup.ts` and nothing under `server/` answers 429; `api/auth/verify-2fa.post.ts` answers a wrong code `INVALID_TOTP_CODE` and leaves the pending login standing, which the password login holds for five minutes in the session cookie (`api/auth/password.post.ts`), so one cookie carries guesses in parallel; and three codes pass at any moment (`UserService.validateTotpCode`, `window: 1`; otpauth 9.5.1 `HOTP.validate`). Observed against the 15.4.0 build, three runs: 3000 wrong codes on one pending login in 8.6 to 8.8 s, some 340 a second over 8 kept-alive connections, every one answered `INVALID_TOTP_CODE`, and the real code signed in afterwards. At 3 in 10^6 a guess an even chance takes some 231,000 guesses, about 11 minutes at that rate; the Pi's rate is not measured. Dozzle and Vector, which can read the password, could therefore reach the Hooks tab; Squid, AdGuard and Authentik's server would have to guess the password first. A limit on new connections to 51821 would not bound it, since one kept-alive connection carried some 375 guesses. Left to the owner: pinning Traefik's and Kuma's `gw_edge` addresses, the alternative D9 set aside, or changing the password in the UI once TOTP is on, which leaves the copy in the container's environment inert and `WG_ADMIN_PASSWORD` stale, harmless while a reload never logs in under TOTP. Enabling Authentik OIDC login is possible at 15.4.0, but pairing it with `DISABLE_PASSWORD_AUTH` breaks §4's recovery property for a tool on `chain-internal`. One-time links (`/cnf/*`) are an unauthenticated surface with a 1000-candidate token per peer and no rate limit (CVE-2026-63089, only partly fixed at 15.4.0); here they are reachable only from `lan-only` sources and from `gw_edge`'s containers for about five minutes after an admin creates one — prefer downloading the `.conf`. Until TOTP is on, the API answers the same password over Basic authentication too (observed: 200 before, 401 after); the `input` chain admits the API from `@trusted_admin` and from `gw-edge` to `${PI_LAN_IP}`, which is where Traefik's route and Uptime Kuma's monitor ask it. Traefik is on `gw_security` as well, and leaves by `gw_edge` because no service sets `gw_priority`, so Docker picks the default route by network name (moby docker-v29.3.1 `daemon/libnetwork/sandbox.go` `Less`; Compose v5.1.1 passes only a declared `gw_priority`, `pkg/compose/create.go` L436). It used to admit `@docker_nets`, every bridge, and the check that replaced it read only rules spelling 51821, so a range or a blanket container accept passed. `make validate` now walks `input` with a packet from every container bridge, `docker0`, the DMZ and outside the LAN and the VPN, to 22 and 51821 at any of the Pi's addresses, and fails any rule that may admit one, `gw_edge`'s to `${PI_LAN_IP}`:51821 alone excepted. Every `gw_edge` container still reaches the login: Squid, AdGuard, Authentik's server, Dozzle and Vector, the last two of which can read the password through the socket proxy (audit finding A5). Telling Traefik and Kuma from them needs their addresses pinned, so an `--ip-range` and a recreated `gw_edge`; D9 chose TOTP instead, which refuses the password over Basic authentication and makes the login page ask for a code as well, without limiting how often it is asked (the next cell) |
| wg-easy's SQLite database is taken with the **online backup API**, not tarred | It holds the server's private key and every peer's. It runs in rollback-journal mode — observed at 15.4.0 (`journal_mode` reads `delete`), despite a `PRAGMA journal_mode=WAL` in its first migration, which runs inside a transaction and does nothing — so the CrowdSec row's argument applies unchanged: the writer edits the file in place and a tar passing through it collects pages from two transactions. `wg-easy.db*` is excluded from the volume archive and snapshotted beside it through the same `sqlite_snapshot` function; the `MANIFEST` records it and the wg-easy tag, the drill asserts integrity, the six tables, a closed setup and a server key, and asserts the archive has stopped carrying a copy. A real restore refuses a database from a newer tag, because the schema migrates forward only. Run end to end against a live 15.4.0: the snapshot was taken while it ran, and the drill passed | Putting the file back in the tar produces a backup that restores the server key and every peer key from whatever instant each page was read at. A snapshot whose setup never finished restores an open setup wizard, so the drill fails it (shown to fail) rather than calling it a backup |
| The wired **TV stays on the LAN**, unsegmented, recorded rather than left unwritten | Nothing is forwarded to it, it resolves through AdGuard with its real source address preserved, and its Jellyfin path works only because it is a LAN client. A VLAN buys containment of lateral movement and nothing else — telemetry and ACR are egress and leave the house identically on any VLAN. §1 requires every exception to be written down, and a consumer appliance inside the source-address trust class that gates `chain-internal` and `trusted_admin` was an unwritten one | Moving it to a new subnet returns 403 on `media.${DOMAIN}`, because `lan-only` is exactly `${LAN_SUBNET}` and `${WG_SUBNET}`. "Fixing" that by adding the subnet to `lan-only` hands it every `chain-internal` route at once — Traefik's dashboard, AdGuard, wg-easy and Jellyfin. `chain-admin` is no longer among them; see the `admin-only` row below |
| **Rejected: commercial-VPN egress for the TV**, on every mechanism | wg0 has no upstream, so a peer's full-tunnel traffic exits by the same address the TV already uses. gluetun's guarantee is namespace sharing, which physical hardware cannot join, and this tree contains no `ip rule`, no fwmark and no secondary routing table. The router's own VPN is already rejected. docs/04-services.md decided the same question one layer down: Jellyfin egresses direct because playback through a commercial VPN is "pointless and slow" | A VPN client on the TV breaks its primary function — the major streaming services block commercial exit addresses — and collides with the AdGuard half of the same question: resolving at home while egressing through a provider is the leak pattern the media stack's DNS-through-the-tunnel row exists to prevent, and resolving through the tunnel loses the `*.${DOMAIN}` rewrite that is the TV's only route to Jellyfin |
| **No mDNS or SSDP reflector**, no Avahi and no IGMP proxy, at any routed boundary | Decided with the user on 2026-10-03 (§7.13). Casting, AirPlay, AirPrint, DLNA, Wake-on-LAN and Jellyfin's UDP 7359 discovery therefore stop at every routed boundary, and that is part of what any segmentation costs (docs/06-segments.md §2.4). A reflector is not a repair for that cost but a policy about what crosses: Avahi's `enable-reflector` repeats mDNS to every interface it runs on, unless its filters narrow it (`avahi-daemon.conf(5)` at v0.8), so each side then browses the other's services, a television's casting receiver and vendor API among them. It is reconsidered only together with a specific segmentation plan that says which services may cross, and in which direction | A reflector added on its own, to bring casting back across a new boundary, hands each side the other's services, which is the lateral reach the segment was built to remove, and nothing here would show it. On the Pi it would also be a host service listening to every segment's multicast, the DMZ's included, which `input`'s `iifname "${DMZ_IF}" drop` refuses every host service today |
| If the TV is ever segmented, the **ER7206 routes that VLAN**, and never VLAN 20 | VLAN 20 is one flat layer-2 segment: intra-subnet traffic is switched and never enters the `forward` chain, so nothing in `gateway.nft` can keep a TV away from `${DMZ_WEB_HOST}` and `${DMZ_API_HOST}` — it would reach them plaintext, behind Traefik, CrowdSec, AppSec and Authentik. A Pi-routed leg is defensible but costs DHCP (nothing here serves it), throughput and availability; the router-routed one costs auditability | A router-routed segment still needs Pi rules: its traffic arrives on `${LAN_IF}`, matches no `iifname "${DMZ_IF}"` rule, and is accepted by the container-bridge `oifname` accept — so it reaches every published container port. It does not reach the DMZ: `iifname "${LAN_IF}" oifname "${DMZ_IF}"` accepts `@lan_nets` alone. Adding its subnet to `lan_nets` to let it in widens the anti-publish drop's notion of the LAN as well, so give it an accept of its own, and keep the router-side deny for `${DMZ_SUBNET}` regardless |
| A downstream Wi-Fi router runs as an **access point in bridge mode** — DHCP, DNS relay, UPnP and any VPN feature off | In router/NAT mode every device behind it collapses to one source address in AdGuard, Traefik and Vector, and that address is inside `${LAN_SUBNET}` so `lan-only` passes and CrowdSec whitelists it. Nothing fails; attribution simply disappears. Bridging costs nothing and changes no template | Leaving its DNS relay running in bridge mode reproduces the same collapse with no clue in its UI, and leaving its DHCP server on puts two DHCP servers on `${LAN_SUBNET}` answering first-response. Bridging also enlarges the trusted set: every wireless device is then individually inside all seven `${LAN_SUBNET}` enumerations |
| `chain-admin` uses **`admin-only`**, a narrower range than `chain-internal`'s | The two chains shared `lan-only`, so every consumer device on the LAN was inside the source range for the Proxmox, Dozzle and \*arr routes. It is one middleware, one substituted line and one variable, it cannot lock anyone out of SSH, and it is recoverable by editing `.env` and re-rendering | Putting `lan-only` back, or widening `${ADMIN_SUBNET}` to the LAN, restores a position-only claim on the administrative surfaces — `validate.sh` fails both. Applying it to `chain-internal` instead is the opposite error: it locks the LAN out of the recovery tools and puts Jellyfin behind an admin range |
| `trusted_admin` narrows to `${ADMIN_SUBNET}` and `${WG_SUBNET}` only behind **`TRUSTED_ADMIN_NARROW=1`**, off by default as the owner decided on 2026-10-03 | Every LAN device can open a login on sshd and on wg-easy's API at 51821, whose account is root on the host network namespace (the wg-easy row). Narrowed, they answer `${ADMIN_SUBNET}`, WireGuard peers and loopback, besides `gw_edge`'s accept to `${PI_LAN_IP}`:51821; `vpn.${DOMAIN}`, Traefik's route to the same login, stays on `chain-internal` for §4's recovery property. The narrowing can lock the operator out where nothing here sees it: the session that applies it is established and survives the reload, so the 120-second auto-revert passes and the lockout appears at the next login (§7.10). So it lands off, and is turned on only once a second path is proved, a console or a WireGuard peer, which `iifname "wg0" accept` admits whatever the set holds. `.env` never holds the set's LAN half: `scripts/trusted-admin.sh` derives `TRUSTED_ADMIN_LAN` from the switch for every script that renders `nftables` (`dmz-setup.sh`, `setup.sh`'s firewall step, `lan-inventory.sh` and `validate.sh`), so none renders a set `make validate` did not see; it is kept out of `lib.sh`, which is byte-identical with the standby's. `render.sh` fails a rendering without the value rather than blank the set, and `make validate` fails any other script that sets it. `dmz-setup.sh` refuses any value but 1, 0 or empty, and, since `make dmz` runs no validate, 1 with an `${ADMIN_SUBNET}` that is not a dotted quad, with or without a prefix, strictly inside `${LAN_SUBNET}`: nft resolves a name in the set, and loads a mistyped prefix or a leading zero as what it names (`192.168.0.224/2` as `192.0.0.0/2`, `192.168.010.224/28` as `192.168.8.224/28`; nftables 1.0.9, observed). It lists the candidate's set from a network namespace of its own (`unshare`, which it requires), and when that differs from the loaded one, or cannot be listed, which it says, it warns before `Proceed?` and, within the same 120 seconds, asks for a fresh SSH login from `${LAN_SUBNET}`, or with the switch on from `${ADMIN_SUBNET}` and from a peer, reverting on anything but `y`. `make validate` refuses the switch with `${ADMIN_SUBNET}` apart from `${LAN_SUBNET}` or holding all of it, holds the rendered set to exactly the two ranges for the setting, and walks `input`: peers, and `${ADMIN_SUBNET}` narrowed or its part of the LAN otherwise, must reach 22 and 51821, an accept that may match only part of them passing the rest on, and, narrowed, every other LAN address must stop. Off, an `${ADMIN_SUBNET}` outside the LAN fails nothing new, since nothing changes for it at the next login. The standby needs no member: `standby_input` drops it either way, and narrowed it is outside the set too, since `${STANDBY_LAN_IP}` may not sit in `${ADMIN_SUBNET}`. `make validate` judges that drop and its jump with the whole LAN in the set in both settings, since §8's way back from a lockout clears the switch through `make dmz`, which runs no validate | Defaulting it on, or applying it outside `dmz-setup.sh`, delivers the lockout the auto-revert cannot see. Deriving `TRUSTED_ADMIN_LAN` a second time lets that script render a set `make validate` never saw. Typing `keep` on the strength of the session that applied it proves nothing about the next login. A second accept on 22 or 51821 for `@lan_nets` undoes the narrowing while the set still reads right, which is why `validate.sh` walks the chain rather than reading the set alone. Judged with the narrowed set, a `jump standby_input` below the accepts passes, since the policy stops the standby, and clearing the switch then hands it sshd and wg-easy's API |
| **Rejected: a guest SSID, or a downstream NAT, as the IoT boundary** | Where a guest bridge does isolate it blocks private-to-private traffic, which includes `${PI_LAN_IP}:53` — so the device trusted least loses AdGuard, the only control that touches its dominant risk. A downstream NAT isolates in the wrong direction: it filters WAN→LAN and passes LAN→WAN, and its WAN address sits inside `${LAN_SUBNET}` | Recording "the vacuum is isolated" on the strength of a checkbox label is §6's failure — an option the software silently ignores is indistinguishable from one that works — and §1's rule that a change widening exposure silently is not acceptable |
| **No guest access.** The Wi-Fi passphrase is the household's alone, and is **rotated if it is ever shared** | Decided with the user on 2026-10-03 (§7.15). Whoever holds the passphrase joins `${LAN_SUBNET}`, and with it `trusted_admin`'s sshd and wg-easy UI (unless `TRUSTED_ADMIN_NARROW=1` keys that set on `${ADMIN_SUBNET}`), the `lan_nets` accept into the DMZ, every `chain-internal` route, the CrowdSec whitelist, `clientTrustedIPs` and Squid's `allow lan` (docs/02-networking.md, "What LAN membership grants"). Nothing here can tell a visitor's phone from a household one, and nothing records who joined, so changing the passphrase is the only way to take that back. A guest SSID was the alternative, and whether one isolates anything on a bridged access point cannot be shown from here (the row above, docs/06-segments.md §3.4). docs/06-segments.md §3.2 carries the rule beside the access point's other settings | Reading the passphrase out to a visitor hands them the household's position until it is rotated, and every check here passes throughout: `make validate` cannot see the LAN, and `make inventory` sees only a device that volunteers something. A guest SSID offered instead reads as isolation without being shown to be one, which is §6's failure |
| DNS failover is **one floating address**, `${DNS_VIP}`, moved by keepalived between this Pi and a standby — **not** a second advertised resolver | Clients choose freely between advertised resolvers (the DHCP row above), so a second advertised address carries a share of every device's lookups all the time, not only when the Pi fails. The standby's blocklists are deliberately lean (a row below), so that share would be filtered differently from the rest, per device and per query, with no pattern. And how soon a client gives up on an advertised resolver that stopped answering is the client's own timeout, different on every operating system. One advertised address, held by whichever node is healthy, keeps the DHCP row's meaning and moves the failover decision onto two machines this repository configures. docs/07-standby.md is the runbook for both repositories | Advertising `${STANDBY_LAN_IP}` beside `${DNS_VIP}` looks like belt and braces, and runs part of the household on the lean lists permanently. `client-check.sh` fails it |
| DNS failover is **optional**, off while `DNS_VIP` and `STANDBY_LAN_IP` are both empty, as `.env.example` ships them | Decided with the user: the standby is hardware that may never be built, and the install used to fail at the `failover` step without it. The pair is one switch. Off, `keepalived.conf.tmpl` and `nftables/standby.nft.tmpl` do not render (`# requires: DNS_VIP STANDBY_LAN_IP`), AdGuard's `${DNS_VIP:-${PI_LAN_IP}}` entries repeat `${PI_LAN_IP}` and Compose merges them (compose-go `loader/loader.go` `EnforceUnicity`, since v2.0.0), `failover-setup.sh` stops and removes what an earlier run installed, never a keepalived configuration it did not write, and the router advertises `${PI_LAN_IP}`. The standby's rules live in three chains `gateway.nft` declares empty and jumps to, so one template serves both modes with each rule where it must be judged. One address without the other is refused by `make validate` | Making the two addresses required again fails every install without a standby. Filling in only one renders nothing and tells the sync, the router and every check that a standby exists. Putting the standby's rules back inline renders them with blank addresses when failover is off; `make validate` fails a standby template that renders then. Turning failover on without `make up`, `make dmz` and `make failover`, in that order, leaves AdGuard off `${DNS_VIP}` or keepalived refusing for want of the VRRP accept (docs/07-standby.md §8) |
| keepalived's config test runs in a **PID namespace of its own** (`unshare --pid --fork`) | keepalived before 2.2.8 kills its own `--config-test` with SIGTERM whenever a script runs as a non-root `script_user`: `check_script_secure()` compares `getppid()` with `main_pid`, which the test never sets (`lib/notify.c:759-761` at v2.2.7; fixed by upstream aae8e910, in 2.2.8). It exits 143 having printed nothing. Bookworm ships 2.2.7, and `failover-setup.sh` reported "keepalived rejected the rendered configuration" with no detail on a real install. With its parent outside the namespace `getppid()` is 0, which matches, and the whole test runs. Run, not read, under both 2.2.7 and 2.3.3 built from their tags: the template passes, and an unknown keyword, an unknown `unicast_peer` option and a missing script each still fail with exit 5 | Calling `keepalived -t` directly works on trixie and fails every install on bookworm. Treating exit 143 as a pass would also pass a configuration the test never finished reading |
| **Rejected: the standby on the Proxmox host**, the shape §7.3 used to propose | The gateway must not depend on the thing it is a gateway to (the Authentik row above). A VM standby puts the LAN's resolver on the virtualisation host and ties its availability to that host's maintenance. The standby is also the one thing in the house positioned to report the Pi's absence (§7.19), which needs a box of its own; with `HEARTBEAT_URL` set, healthchecks reports it from outside as well (the off-box heartbeat row). Decided with the user: a Pi Zero 2 W, wired through a USB Ethernet adapter, running `selfhost-gateway-failover` | A Proxmox standby shares every Proxmox outage, and adds a hypervisor and a VM to the path the LAN's DNS takes during a Pi failure |
| **Rejected: the standby taking over `${PI_LAN_IP}`** | `${PI_LAN_IP}` is far more than a resolver. It is the target of every port forward, the WireGuard endpoint, Squid, sshd, the next hop of the router's static route to the DMZ, and the answer to the `*.${DOMAIN}` rewrite. A standby holding it would receive all of that and serve none of it. A split-brain on it would take the Pi's own address away from the Pi, including the SSH session needed to repair it. A second, DNS-only address moves without moving anything else | Floating `${PI_LAN_IP}` turns a DNS failover into a whole-gateway failover onto a box that has no gateway on it |
| `${DNS_VIP}` is **added beside** `${PI_LAN_IP}`, as a `/24` secondary, and `${PI_LAN_IP}:53` stays published | The static consumers keep a fixed address and do not fail over, by decision (docs/07-standby.md §1). They are DMZ hosts, WireGuard peers, Squid, the probes and the Pi's own resolver, and each depends on the Pi itself anyway. keepalived adds the VIP inside the interface's own prefix, so Linux makes it a secondary address, and a secondary is never chosen as a source. A `/32` would be its own primary and could become the source of this Pi's traffic, whose replies would then go to whichever node held the VIP. `make smoke` asserts that `ip route get 1.1.1.1` leaves from `${PI_LAN_IP}` | Unpublishing `${PI_LAN_IP}:53` "because DHCP uses the VIP now" cuts the DMZ, every peer and Squid off from DNS. Changing the VIP to `/32` makes this Pi's source address depend on the order the addresses were added |
| `net.ipv4.ip_nonlocal_bind=1` on both hosts is **load-bearing** | Docker binds every published host address even with `userland-proxy: false`. moby docker-v29.8.1 does it at `daemon/libnetwork/drivers/bridge/port_mapping_linux.go:42-104`, with the bind at `portallocator/osallocator_linux.go:221-223`; that is moby#48132 in 28.0.0, and v27's dummy proxy bound too. While the other node holds `${DNS_VIP}`, the bind fails with `EADDRNOTAVAIL` for UDP and TCP alike (Linux v6.12 `net/ipv4/af_inet.c:504-505`). The whole port group then rolls back, and the container does not start — `${PI_LAN_IP}:53` with it. With the sysctl the bind succeeds, and Docker's DNAT, keyed on `--dst-type LOCAL` (`iptabler/network.go:150-155`), starts matching the moment keepalived adds the address. The cost is that a publish on a mistyped address now succeeds and listens on nothing, which is why `make smoke` checks that `${PI_LAN_IP}` is really on `${LAN_IF}`. `make validate` fails on the gateway unless the sysctl is 1 or the VIP is local. With failover off AdGuard publishes `${PI_LAN_IP}` alone, so the check is a note, and `host-prep.sh` sets the sysctl anyway, so that turning failover on is not a trap | Dropping it works for exactly as long as this Pi holds the VIP. The first `make restart` during a takeover then leaves the Pi with no AdGuard at all, on either address |
| VRRP is **unicast**, checked on **TTL 255 and source address**, judged **per packet ahead of conntrack**, and carries **no authentication** | keepalived 2.3.3 checks neither the TTL nor the source of a unicast advert by default. `keepalived/vrrp/vrrp.c:918-920` skips the TTL test for unicast, and `:1204-1207` checks the source only with `check_unicast_src`. `unicast_peer { … min_ttl 255 max_ttl 255 }` turns on both (`doc/man/man5/keepalived.conf.5.in:1838-1845`). Adverts leave with TTL 255 (`vrrp.c:3159-3160`), so anything routed to a node — by a VPN peer, a container, a DMZ host — arrives with 254 or less and fails. Bookworm's 2.2.7 behaves the same (`vrrp.c:848-850`, `:1104-1150` and `:2892-2893` at v2.2.7). Each firewall's `input` chain accepts protocol 112 only from the peer's address on `${LAN_IF}` at TTL 255, **above** `ct state established`: generic conntrack pairs the peer's portless adverts with this node's own, and below that line they would be accepted as replies without either test. On the Pi that accept is the one rule in `standby_vrrp`, which `standby.nft` fills only while failover is on. `input` jumps to it second, after the drop of forged sources on `${DMZ_IF}`, which no advert arriving on `${LAN_IF}` can match, and ahead of `ct state established` and every grant; `make validate` fails the jump placed above that drop as readily as below the established accept. Sent across namespaces, an advert from the standby at TTL 255 arrived and one at TTL 64, or from another source, did not, and with failover off none did (observed). Every other VRRP packet is dropped in `input`, and the Pi's `forward` chain drops any it would route. There is no authentication, because it could not stop the attack that matters. v2's `PASS` is eight cleartext bytes, visible to anyone positioned to read the adverts, and `AH` would change the protocol number to 51 and bypass these rules. Any LAN host can already claim `${DNS_VIP}` with a single gratuitous ARP, without speaking VRRP at all. The residual risk is a LAN host forging TTL-255 adverts from a spoofed source, which is the trust every LAN host already has over ARP | Moving the accept below `ct state established` reads the same and checks nothing. `make validate` fails that, a VRRP drop placed above the accept, a catch-all drop that is missing, sits below an accept that could take VRRP from another source, `ct state established` among them, or spares any interface, destination, conntrack state or TTL, `lo`, the DMZ, docker0 and any `br-*` bridge included, as the text check it replaced required: keepalived 2.3.3 binds its read socket to the instance's `interface`, `${LAN_IF}`, with `SO_BINDTODEVICE` (`vrrp.c:2751-2760`, `vrrp_scheduler.c:509-513`), so an advert arriving on a bridge, docker0, the DMZ or `wg0` never reaches it and the drop there is defence in depth, but one a process on the Pi sends to `${PI_LAN_IP}` does, over `lo`, which the kernel reports as arriving on the device that holds the address (Linux v6.12 `net/ipv4/route.c:2780-2783`; observed past a catch-all on `iifname != "lo"`), or spares the standby's own address anywhere but on `${LAN_IF}` at TTL 255, since nothing checks a source on its way in and a container holds `CAP_NET_RAW` (forged with that source from beyond a router, an advert arrived at TTL 254 through `ct state established` and reached a socket bound as keepalived binds it, and one from a container's bridge reached only a socket bound to no device; observed), or holds only for an output interface, which no packet has in `input`, where `oifname` reads empty and `oif` 0 (Linux v6.12 `net/netfilter/nft_meta.c:201-209`), so a catch-all on `oifname "${LAN_IF}"` drops nothing (observed), and a jump to a standby chain that is missing or below the rules it must precede, the last with failover off too; it reads protocol 112 as nftables 1.1.3's scanner does (`src/scanner.l:854-875`), `0x70`, the octal `0160` and a set member as well as `112` and `vrrp`, and judges the catch-all by what it stops, never by its spelling; `failover-setup.sh` refuses to install unless the accept is the first VRRP rule loaded, jumps read in place. Dropping `min_ttl` drops the source check with it. Adding `authentication` buys a secret in `.env`, `render.sh`'s `is_secret` and a 0600 `keepalived.conf`, and no protection |
| Health moves **weights, never FAULT**; the probes are **local and deterministic**; **the WAN never moves the VIP** | An unweighted tracker puts a node in FAULT, which releases the VIP whether or not anything else can take it (`keepalived/vrrp/vrrp_track.c:544-620`). On a lone Pi, a misfiring probe would then end the LAN's DNS while AdGuard was serving it. With weights a lone node always holds the VIP, and only a link-down faults it. The effective priority is clamped to 1–254 (`vrrp_track.c:584-620`), and the order the weights produce is tabled in docs/07-standby.md §3. The probes: AdGuard's own answer to `vrrp-probe.${DOMAIN}`, the rewrite, asked over TCP because AdGuard's rate limiter acts on UDP only (dnsproxy v0.83.2 `ratelimit/ratelimit.go` L53); `alive.gw-health`, a TTL-0 `local-data` record asked of Unbound directly, which a cache can never serve, because dnsproxy never caches an answer carrying a TTL-0 record (`proxy/cache.go:61-65`, `:406-410`) while `cache_ttl_min` is 0, which `make smoke` asserts; and `NTPSynchronized`, because Unbound checks signature times against the clock, allowing a skew of 10% of the signature's lifetime clamped to one hour to one day (release-1.26.1 `doc/example.conf.in:723-727`). A public-name probe was rejected: each node's cache expires the answer at a different moment, so a WAN outage would move the VIP to the lean-list standby and back, with alerts both ways. `make smoke` reports the WAN instead. Every script is `init_fail` (`keepalived.conf.5.in:1439`), so a booting node counts as failed until each probe has risen | Making the AdGuard probe unweighted turns a probe bug into a LAN outage. A public-name probe makes every WAN outage a pair of failovers. `cache_ttl_min` above 0 lets a dead Unbound pass its probe for that many seconds |
| Planned maintenance is a **track-file handover**, and `make restart`, `make update` and `restore.sh` **wrap it automatically** | `make handover` writes 1 to `/etc/keepalived/handover`, a `track_file` with weight −100 (`keepalived.conf.5.in:1124-1176`), which takes the Pi from 150 to 50. A healthy standby (100) takes over with both nodes answering throughout. A standby with any fault is at 40 or less and does not, so the Pi keeps the VIP rather than handing it to a resolver that cannot serve. Stopping keepalived instead would release the VIP whether or not anything could take it. `failover-ctl.sh` probes the standby first and refuses unless `FORCE=1`. It then waits 15 s for the VIP to leave and puts the flag back to 0 if it has not, or if it is interrupted meanwhile. `init_file 0 overwrite` resets the flag at every keepalived start, but not on a reload or a config test (`keepalived/trackers/track_file.c:496-498`), so a reboot in the middle of maintenance reclaims by itself. The Makefile wrappers print a refused handover and carry on, and reclaim from an `EXIT` trap in the shell that runs Compose. Each recipe line used to be its own shell, so a Ctrl-C or a dropped SSH session during Compose ended `make` before the reclaim line, and a signal during the 15 s wait left the flag at 1: both reproduced, and both now reclaim. `restore.sh` refuses instead, unless `--no-standby` | A handover by `systemctl stop keepalived` turns "no healthy standby" into "no DNS". A flag that survived restarts would leave the Pi demoted indefinitely after one interrupted piece of work. Splitting the wrappers back into one line per step brings the interrupted case back |
| **`KeepConfiguration=static`** in `12-lan.network` on both hosts, and **NetworkManager kept off `${LAN_IF}`** with `dns=none` | systemd-networkd 257 removes every address it did not configure whenever it configures a link — on start, restart, `networkctl reconfigure`, or a `reload` of a changed file — unless `KeepConfiguration=` keeps it. `static` keeps addresses with an infinite lifetime, which keepalived's VIP has (systemd v257.13 `src/network/networkd-address.c` L1408-L1467, `man/systemd.network.xml` L1311-L1328). Raspberry Pi OS runs NetworkManager (pi-gen `2026-09-15-raspios-trixie-arm64` stage2). Its reapply, `con up` and `con down` remove addresses it did not add (NetworkManager 1.52.1 `src/core/nm-l3cfg.h` L366-L379 and `src/core/devices/nm-device.c`), and it rewrites `/etc/resolv.conf` on lease events unless `dns=none` (`man/NetworkManager.conf.xml` L358-L398). `dmz-setup.sh` writes the unmanaged-devices file inside its revert, and the standby's `firewall-setup.sh` does the same and also disables cloud-init's network configuration. keepalived re-adds a stripped VIP, but only through a BACKUP/MASTER flap | Removing either brings back a DNS flap at every networkd restart, package upgrade or `dmz-setup.sh` revert. On the standby, `resolv.conf` would also end up pointing wherever the last lease said |
| The standby's AdGuard is **pushed from the Pi** by adguardhome-sync v0.9.3, run as a **profiled oneshot behind a wrapper that decides success**, with `API_PORT "0"` and **global** feature switches | **Direction.** A push needs the standby's account on the Pi. A pull would need the Pi's admin account on the Zero, a lesser box running the same internet-facing parsers. **Wrapper.** The tool exits 0 on every sync failure — an unreachable origin, a refused login, a failed action, an abandoned replica (`internal/sync/sync.go:26-82`, `:156-358`). At the default API port it serves on 8080 and never exits (`internal/config/config.go:132-145`, `cmd/run.go:51-52`). So the service sets `API_PORT "0"`, `RUN_ON_START "true"`, no `CRON` and `LOG_FORMAT json`, and reaches the standby at `https://${STANDBY_LAN_IP}:3443` with `SSL_CERT_FILE` and `SSL_CERT_DIR` both on the standby's certificate (the HTTPS row below). `standby-sync.sh` holds the push if this Pi fails its own probe or lacks the `*.${DOMAIN}` rewrite, because the tool deletes rewrites that exist only on the replica (`internal/sync/action-general.go:73-105`). It refuses to push over edits made on the standby to the sections it compares, or while the standby's blocklists differ from the last push. A standby holding only `adguard-setup.sh`'s seeds, where the last push left more, is taken as freshly rebuilt and pushed. It then judges the tool's log, and reads both AdGuards back, section by section. `make validate` proves the log verdict against canned logs. **Switches.** They are set globally, as literal `"false"`. Any `REPLICA1_FEATURES_*` variable, even an empty one, turns every feature back on for that replica (`internal/config/env.go:49-77`, `internal/types/types.go:210-215`). An empty value means ON (caarlos0/env v11.4.1 `env.go:501-511`), and the README's doubled `…_FEATURES_FILTERS_FEATURES_…` names are never read (`README.md:104-106`). Every interpolation is `${VAR:-}`, because a `:?` in a profiled-off service aborts every Compose command (compose-go v2.15.0 `loader/loader.go:484-489` runs before the profile filter at `:636`). Never `LOG_LEVEL=debug` or `PRINT_CONFIG_ONLY`: both write the passwords to the journal (`internal/client/client-methods.go:48-60`, `internal/config/print-config.go:23-41`). **Ownership.** The DNS settings are pushed whole (`action-general.go:213-228`), and the filtering switch and update interval ride with the user rules (`:106-151`). So the Pi owns those. The standby owns only what the switches leave it — blocklists, query log, statistics — as tabled in docs/07-standby.md §5 | Trusting the container's exit status gives a unit that succeeds while the standby drifts. A per-replica switch, or `FEATURES_*: ${VAR:-}`, pushes the Pi's 2.3 million blocklist rules onto 512 MB. A pull would put the Pi's admin password on the Zero |
| AdGuard's upstream is **Unbound by fixed address**, `172.28.1.53:53`, on both hosts | AdGuard resolves an upstream hostname through `bootstrap_dns`, which defaults to Quad9 (AdGuardHome v0.107.79 `internal/dnsforward/dnsforward.go` L49, `upstreams.go` L27-L56), and never through Docker's embedded DNS. dnsproxy v0.83.2 falls back to the system resolver only when it is given no bootstrap at all (`upstream/upstream.go` L393-L419), and AdGuard always gives it one. So `unbound:53`, which these docs used to prescribe, sent the container's service name to Quad9. Both hosts now pin Unbound at the same address on the same subnet (`gw_dns`, `sb_dns`), so the upstream the sync mirrors is right on both, with no bootstrap involved. keepalived's Unbound probe asks the same address | Going back to `unbound:53` breaks every public lookup on the Pi, and the sync carries it to the standby within 15 minutes |
| AdGuard's work volume is **0700 and mounted `nocopy`**, and its wizard **suggests port 3000** | AdGuard v0.107.79 checks its work directory at every start and warns unless it is 0700 (`internal/permcheck/security_unix.go`), but tightens it only while migrating a configuration file whose mode is not 0600 (`migrate_unix.go:18-33`). It writes its own file at 0600, so a fresh install warned at every start, indefinitely. The image makes `/opt/adguardhome/work` 0755 and owned by `nobody`, and Docker copies an image directory's mode and ownership onto an empty named volume at its first mount, over whatever the host set. `nocopy` stops the copy, so `host-prep.sh`'s `chmod 0700` survives the first start, and `restore.sh` sets it again because tar restores the volume root's mode from the archive. AdGuard runs as root in the container, so the root-owned directory is still writable; observed, with no warning. Separately, the wizard suggests admin port 80 unless `ADGUARD_HOME_DEFAULT_WEB_PORT` is set (`internal/home/home.go:731`), and the image leaves it unset. Nothing here listens for 80 | Dropping `nocopy` brings the warning back on every fresh volume, and `make validate` fails it. Unsetting the variable puts 80 back in the wizard. Accepted, it leaves `dns.${DOMAIN}` answering 502, the container unhealthy, and `make smoke`, the sync and `failover-setup.sh` finding nothing on :3000; `make validate` fails a suggestion that differs from the port Traefik routes to. A wizard already finished on 80 is repaired in `AdGuardHome.yaml` (§8) |
| On the LAN, `${PI_LAN_IP}` as a **source** stands for the Pi **and everything it masquerades**, so the Pi **drops what it would forward** to the standby's 22, 3000 and 3443 | wg-easy's PostUp masquerades peers with no protocol match (v15.4.0 `src/server/database/sqlite.ts:127-128`). Docker masquerades every container on a non-internal bridge. Both leave as `${PI_LAN_IP}`. The standby accepts SSH from `${ADMIN_SUBNET}`, and from `${PI_LAN_IP}` to `${STANDBY_LAN_IP}` only, and AdGuard's HTTPS on :3443 from `${PI_LAN_IP}` alone; its plain :3000 from nothing on the LAN. Unguarded, that would admit every VPN phone and a compromised Traefik or Authentik container. AdGuard also counts failed logins per source before it checks the credentials, blocking a source for 15 minutes after five (v0.107.79 `internal/home/authhttp.go:572-593`, `config.go:465-466`), so anything behind the address could lock the sync out indefinitely. The Pi's `forward` chain therefore drops `tcp dport 22` to `${STANDBY_LAN_IP}` and to `${DNS_VIP}`, which is the standby's address while it holds it, `tcp dport 3000` to `${STANDBY_LAN_IP}` from everything, `gw-dns` included, so a sync pointed back at plain HTTP stops at this Pi, and `tcp dport 3443` to `${STANDBY_LAN_IP}` unless `iifname` is `gw-dns`. All four sit in `standby_forward`, which `standby.nft` fills while failover is on and `forward` jumps to above the `wg0` accept and the bridge accepts, and `make validate` asserts each of them and its order. At the standby, `${PI_LAN_IP}` then means, on 22, the Pi host: an `ssh -J` hop, or any host-network process such as wg-easy. On :3443 it means the Pi host or a `gw_dns` container: the sync, `gw-adguardhome` or `gw-unbound`. That is a recorded residual risk: a compromised Unbound or AdGuard on the Pi can lock the sync out with bad logins or, during a standby rebuild, reach the wizard. Narrowing it needs the sync on a pinned `gw_dns` address, and so an `--ip-range` and a recreated network, and is not taken. The reverse holds too: the Pi's `input` chain drops the standby's address to 22 and 51821 above `trusted_admin`, and its `forward` chain drops it to everything Traefik publishes, TCP 80 and 443 and UDP 443, because `lan-only` would otherwise hand it wg-easy's login through `vpn.${DOMAIN}`. The standby's containers egress to the internet only | Moving those drops below the `wg0` accept reads the same and admits every peer. Dropping the `${DNS_VIP}` rule changes nothing until the first takeover, and then leaves only the standby's own `ip daddr` test between every peer and its sshd. Writing a rule on another LAN host that treats `${PI_LAN_IP}` as "the Pi" repeats the mistake. Pointing the standby's `ALERT_URL` at a service behind this Pi's Traefik loses every alert it sends |
| The standby's AdGuard API is **HTTPS on `${STANDBY_LAN_IP}:3443`**, trusting **the standby's own certificate and nothing else**, with a **dedicated password** | adguardhome-sync authenticates with HTTP Basic on every request (v0.9.3 `internal/client/client.go:78-87`), so the channel is the password's only protection. The standby's `adguard-setup.sh` makes a self-signed certificate for `${STANDBY_LAN_IP}` alone and applies it through `/control/tls/configure` (AdGuard v0.107.79 `openapi.yaml` L2510-L2546) on 3443, because AdGuard refuses HTTPS on its web port (`internal/home/web.go`, `validatePorts`); its row in that repository's §5 has the details. Only the certificate comes here, by hand over SSH, to the file `STANDBY_ADGUARD_CERT` names; the key stays inside the standby's AdGuard, and this Pi's wildcard key never goes there. The sync's client takes the system roots (`client.go:78` sets only `InsecureSkipVerify`). In its image, built `FROM scratch` with Alpine's bundle at `/etc/ssl/certs/ca-certificates.crt`, Go 1.27.1 reads `SSL_CERT_FILE` in place of the bundle file but still reads every file in `/etc/ssl/certs` unless `SSL_CERT_DIR` names another directory (`crypto/x509/root.go` L153-L204, `root_linux.go` L20-L23). So `stacks/dns.yaml` sets both to `/etc/standby-adguard`, where the one file is mounted read-only; observed with the image rebuilt from the v0.9.3 tag, a CA mounted into `/etc/ssl/certs` was trusted with `SSL_CERT_FILE` alone and refused with both. `standby-sync.sh`'s own reads use Python's `ssl` with that file as the only CA, and refuse an `http://` URL. An unset `STANDBY_ADGUARD_CERT` mounts `/dev/null`, so the sync trusts nothing rather than everything. `make validate` fails an `http://` or other `REPLICA1_URL`, a missing `SSL_CERT_DIR`, any `*_INSECURE_SKIP_VERIFY` and `REDIRECT_POLICY_NO_OF_REDIRECTS`; a `command` or `entrypoint`, because the image's CMD reads `/config/adguardhome-sync.yaml` when it exists and that file or `--replica-insecure-skip-verify` switches verification off (v0.9.3 `Dockerfile` L52-L53, `internal/config/file.go` L12-L25, `flags.go` L72-L76); and any mount but the pin, whether another volume, `volumes_from`, `configs` or `secrets`. With the sync configured, it fails a `STANDBY_ADGUARD_CERT` that is unset, relative, unreadable, not readable by all (the tool reads it as the image's `USER 1001`, `Dockerfile` L57), holding no PEM certificate, more than one, a CA, carrying a key, or naming anything but `${STANDBY_LAN_IP}`. Expiry is a note there, as are its last 30 days: the sync and both daily `make smoke` runs already fail on it, and a failure would hold up this Pi's `make up`, `restart` and `update`, among them the restart that brings back its AdGuard, and `${DNS_VIP}` with it, before a renewal, for a lapse on the optional standby. It cannot tell a replaced certificate that is still valid from the one the standby serves: only the SHA-256 it prints, against the one the standby's `adguard-setup.sh` printed, does. Its parity check fails a standby checkout that does not publish `REPLICA1_URL`'s port on `${STANDBY_LAN_IP}`, grant it from `${PI_LAN_IP}`, and give it to AdGuard as `port_https`. `make smoke` on both hosts fails from 30 days before expiry. There is no fallback: an expired or replaced certificate fails every sync, loudly, until the new one is copied here, and plain HTTP is refused at three places, `make validate`, this Pi's `standby_forward` and the standby's `forward`. The password still opens only the standby's AdGuard, and `make validate` and every sync refuse it if it equals `ADGUARD_PASSWORD`, because the standby holds it: the Pi's own password never leaves the Pi. On the Pi, both passwords are exposed while each sync runs: they sit in `gw-adguardhome-sync`'s environment as plain text, readable through container inspect, which the socket proxy serves Traefik, Dozzle and Vector, the class `PG_PASS` and `WG_ADMIN_PASSWORD` are in. Its blast radius is the resolver the LAN uses during a takeover. A change made with it to a section the divergence guard compares, or to the standby's blocklists, fails the next sync rather than being pushed over. Other mirrored settings are silently reverted within 15 minutes, and the standby's query-log and statistics settings are not compared at all, so a change to them persists until someone looks. People reach the UI through `ssh -L`, never across the LAN | Reusing the Pi's password puts the gateway's AdGuard admin on the Zero. `SSL_CERT_FILE` without `SSL_CERT_DIR` reads as pinned and trusts every public root, and `REPLICA1_INSECURE_SKIP_VERIFY`, the `--replica-insecure-skip-verify` flag or `insecureSkipVerify` in a mounted configuration file trusts anyone. Copying this Pi's wildcard certificate and key to the standby "to have a real certificate" puts the key for every `*.${DOMAIN}` name on a lesser box. Pointing the sync back at `http://…:3000` "while the certificate is sorted out" sends the password in clear, if anything still let it through |
| The standby is a **separate repository**, a departure from "versioned as one thing" (§9), and **parity is checked from here** | Decided with the user. The Zero carries none of this tree, none of its secrets and none of its scripts. Everything the two must agree on is compared by this repository's `validate.sh`, against a sibling checkout (`STANDBY_REPO`, default `../selfhost-gateway-failover`, where `git clone` puts it, or `../selfhost-gateway-backup`, the name these documents gave it until 2026-10-03): the AdGuard and Unbound pins; `gateway.conf` against `unbound.conf`, and `dns-health.sh`, byte for byte; `lib.sh`; `render.sh` apart from `VARS` and `is_secret`; keepalived's `vrrp_version`, VRID, `advert_int`, VIP block and scripts; and the sync's port, which the standby must publish on `STANDBY_LAN_IP`, grant from `PI_LAN_IP` and give to AdGuard's HTTPS as `REPLICA1_URL` names it. Without the checkout it says "not checked", never passes. The standby's own `validate.sh` cannot see this tree, and says so | A drifted `advert_int` is not an error in either node's log. v2 drops an advert whose interval differs (`keepalived/vrrp/vrrp.c:1016-1017`), so the result is two MASTERs. A drifted pin fails every sync. Validating without the sibling checkout reports nothing wrong while both happen |
| The Pi resolves through `${PI_LAN_IP}`, then `${STANDBY_LAN_IP}` while failover is on, then `1.1.1.1`. The standby resolves through itself, then `1.1.1.1`, and never the Pi. **NTP is configured by address** on both | An AdGuard restart on the Pi then costs its own lookups a second rather than every internal name, and it depends on no keepalived state. The public line is load-bearing. Before the stack exists nothing answers locally. After a long power cut, both Unbounds fail DNSSEC against a stale clock — neither board has a real-time clock — until NTP runs, and NTP's server names need DNS. `FallbackNTP=` therefore lists address literals: time.cloudflare.com and time.google.com, resolved 2026-09-26. `timeout:1` keeps the public line out of normal operation. The standby never names the Pi or `${DNS_VIP}`, so it can serve when the Pi is gone. NetworkManager's `dns=none` keeps the file this repository's | Deleting the public line "to fail closed" leaves a Pi that cannot resolve NTP's names after a power cut, whose Unbound then rejects every signed answer. Pointing the standby at `${DNS_VIP}` makes it resolve through itself or through the Pi it exists to outlive |
| The gateway's containers resolve through **`1.1.1.1`, then `9.9.9.9`**, with **`timeout:5 attempts:2`**, from `daemon.json` — never through the Pi's own list above | Unset, Docker's embedded DNS forwards to the host's `resolv.conf` servers — `${PI_LAN_IP}`, `${STANDBY_LAN_IP}`, `1.1.1.1` — from the host's namespace, in order, four seconds each (moby docker-v29.8.1 `daemon/libnetwork/resolver.go` L59, L516; `internal/resolvconf/resolvconf.go` L256-L266). Every container also inherits the host's `options` line, `timeout:1 attempts:1` included (`resolvconf.go` L271-L285). On a fresh install AdGuard runs no DNS server until its wizard is done (AdGuardHome v0.107.79 `internal/home/home.go` L870-L872), and the standby may not exist yet. Docker then spent four seconds on the standby's address before asking `1.1.1.1` (measured), and every client in a container had given up after one. CrowdSec's first start is where it showed: `cscli hub update` asks `version.crowdsec.net`, the entrypoint exits under `set -e`, the LAPI never listens, and `bouncer-setup.sh` refuses. Reproduced on Docker 29.3.1 with a pure-Go client, which failed after 1.0 s with that `i/o timeout`. With the standby present it passed, which is why it went unseen. An override is queried from the container's own namespace (`sandbox_dns_unix.go` L251-L252) and leaves by masquerade like other egress. `timeout:5` outlasts Docker's four seconds per upstream, so a silent first resolver fails over to the second, observed at 4.0 s; with `dns` alone, the inherited one second failed that too. No container needs the `*.${DOMAIN}` rewrite, and Squid, the one consumer meant to use AdGuard, pins it with `dns_nameservers`. So neither Traefik's plugin fetch at every start nor CrowdSec's hub waits on AdGuard, its wizard or the standby any more | Removing the keys brings the failure back on every install without a standby, and ties every container to AdGuard's health at each restart. Pointing `dns` at `127.0.0.1` to reach "our own Unbound" reaches the container's own loopback, because an override is queried from inside the container: observed as SERVFAIL. Dropping `dns-opts` leaves the second resolver unused. The cost is recorded rather than hidden: Cloudflare and Quad9 see the containers' infrastructure lookups — the hub, ACME, the plugin registry — as the host's last-resort line already allowed, and `LOG_REMOTE_URL` must be a public name or an address. A container keeps the resolver settings it was created with, so a changed `daemon.json` needs `docker compose up -d --force-recreate` |
| `host-prep.sh` **merges** its six keys into `daemon.json`, **refuses an operator's key that contradicts the design**, and restarts Docker only when its own keys change | It used to write a fixed file over whatever was there and restart Docker on every difference. An operator's `data-root`, moved to an SSD, vanished at the next `make reload` (observed against a crafted file), and Docker came back on an empty `/var/lib/docker`: traced, not run, the stack step then fails on missing external networks, and re-running the host step makes empty ones and starts a blank Authentik. Now `userland-proxy`, `live-restore`, `dns`, `dns-opts`, `log-driver` and `log-opts` are set, every other key is kept, each owned key that changes is printed, and an unchanged file is not rewritten. It refuses a file that is not a JSON object, and a unit that passes one of those settings as a dockerd flag, since dockerd will not start with both. Each case was run against crafted files: the operator's keys survived, an unchanged file in another key order was left alone, and both refusals left the file untouched. An operator's key that undoes a decision used to be kept as well, and is now refused, named as written with that decision, whether or not the six changed. The merge now runs before anything else in `host-prep.sh` touches Docker, so a refusal leaves the file, the networks and the volumes as they were; it says to restart Docker as well, because a running daemon keeps a key it has already taken up. Refused: `iptables` set to anything but true, under which Docker writes neither DNAT nor masquerade (invariant 11; moby docker-v29.8.1 `daemon/libnetwork/drivers/bridge/bridge_linux.go:197`, and `internal/iptabler/port.go:37-48` and `network.go:48-53` under it); and `ipv6: true`, or `default-network-opts` setting `com.docker.network.enable_ipv6` true for any driver, which every network created without `--ipv6` takes up (`daemon/network.go:320-352`, read with Go's `strconv.ParseBool`; docker/cli v29.6.2 `cli/command/network/create.go:63-67` sends no value without the flag), past a firewall and a bouncer with IPv4 rules alone (§7.2); and a top-level `firewall-backend` other than `iptables`, `null` being unset (the next row). dockerd sets `iptables` and `ipv6` from the top level or from one level inside any object but its flat ones, and pflag's `Set` reads whatever `ParseBool` does not take as true, `null` included, as false; a top-level `true` still wins, since the merge fills only what the file left false (`daemon/config/config.go:86-96`, `504`, `583-592`, `622-633`; pflag v1.0.10 `bool.go:20-24`). Observed in a `docker:29.8.1-dind` container: `{"proxies": {"iptables": false}}`, `{"x": {"iptables": "0"}}`, `{"x": {"iptables": 0}}`, `{"x": {"iptables": "no"}}` and a top-level `"iptables": null` each left no `DOCKER` chain and no masquerade; `{"iptables": true, "x": {"iptables": false}}` kept both; `{"proxies": {"ipv6": true}}` stopped dockerd on `docker0`'s IPv6 setup, as a top-level `"ipv6": true` does on a kernel without IPv6. `host-prep.sh`'s own networks are created with `--ipv6=false`, which discards such a default (`network.go:343-347`; docker/cli `create.go:66-67` sends it only when given): with the default set, the same `create` failed on IPv6 setup without the flag and made `EnableIPv6=false` with it (observed). An existing `gw_*` network with IPv6 is refused, as one on the wrong bridge is. `ip6tables: false`, `ip-forward: false` and `bridge: none` are kept: with IPv6 refused the first has nothing to filter, the sysctl this script writes turns forwarding on whatever Docker does, and `gateway.nft` already records that `docker0` may go. Run in a `python:3.13-slim-trixie` container against crafted files, the whole script with Docker, systemd and the kernel tools stubbed: each refusal left the file, Docker and every network untouched, alone and together beside six keys already correct, and a file of the unusual-but-sound keys merged | Writing the file whole again discards the operator's keys silently. Merging inside `log-opts` instead would keep options for a driver this gateway replaces, which dockerd may refuse. Keeping a contradicting key restarts Docker into a gateway that publishes nothing, or hands the containers IPv6 that nothing filters |
| The Pi runs Docker's **iptables firewall backend through iptables-nft**, and `host-prep.sh` **refuses any other** | `gateway.nft`, `dmz-setup.sh`'s revert and `nftables.service`'s stop were written and run beside Docker's rules in its own iptables-nft tables, behind this host's `forward` chain at `filter - 10` (invariant 9; docs/02-networking.md, "Interaction with Docker"). moby docker-v29.8.1 takes the backend from `firewall-backend`, `iptables` or `nftables`, and without one uses iptables (`daemon/config/config_linux.go:305-311`, `daemon/libnetwork/firewall_linux.go:15-28`); the nftables backend has no `DOCKER-USER` (`firewall_linux.go:37-40`). `docker info` reports it as `FirewallBackend.Driver`, `iptables` or `nftables`, with `+firewalld` appended while firewalld runs (`daemon/libnetwork/controller_linux.go:18-29`), observed as `iptables` on 29.6.2. The nftables backend came in 28.2, behind dockerd's `DOCKER_FIREWALL_BACKEND=nftables` environment variable (moby v28.2.0 and v28.5.2 `libnetwork/firewall_linux.go:19-21`; nothing calls `nftables.Enable` in v28.1.1), reported as `nftables` from the first (v28.2.0 `libnetwork/controller_linux.go:19-21`), and became the `firewall-backend` key in 29, which Docker's documentation calls experimental, introduced in 29.0.0 (docker/docs `content/manuals/engine/network/firewall-nftables.md`, read from `main` on 2026-10-03). A daemon asked at an API older than 1.49 reports no backend (`daemon/server/router/system/system_routes.go:99-101`; asked at 1.48, the template fails on a nil pointer, observed), so a silent engine passes only before 28.2, and a later one is refused as unverifiable. dockerd looks `ip6tables` up apart from `iptables` and, unless `ip6tables` is turned off, writes IPv6 chains too, `DOCKER-USER` among them (`daemon/libnetwork/iptables/iptables.go:68-84`, `daemon/command/config_unix.go:25`, `controller_linux.go:44-53`); with it off it runs no `ip6tables` at all (`daemon/libnetwork/drivers/bridge/bridge_linux.go:198`): a `docker:29.8.1-dind` starting and making one network called it 65 times by default, and not once with `"ip6tables": false`, `null`, or `false` or `"no"` one level down (observed). Debian installs each as an alternative of its own (iptables 1.8.11-2 `debian/iptables.postinst:6-21`, read from Ubuntu's 1.8.11-2ubuntu1, whose remaining changes from Debian's leave it alone; trixie's own package could not be read from here). `-V` prints `iptables v1.8.11 (nf_tables)` or `(legacy)`, and `ip6tables` likewise (iptables 1.8.11 `iptables/xtables.c:90`, `iptables.c:89`, `ip6tables.c:92`, `xtables-standalone.c:111-119`, `xshared.c:1842-1844`; observed in Alpine's builds). `host-prep.sh` now asserts what the standby's does, and `ip6tables` besides. It refuses a `daemon.json` `firewall-backend` other than `iptables` with the merge's other contradicting keys; then, from the running daemon and before it creates a network, a backend reported as anything but plain `iptables`, `iptables+firewalld` included, an engine of 28.2 or later that reports none, and an `iptables` that is not the nf_tables build, or an `ip6tables` while `daemon.json` leaves it on, each with the commands that put it right. `ip6tables` is read as the merge reads `iptables`, and is taken as on where its settings disagree, since Go's map order then picks one (`daemon/config/config.go:622-633`; `false` at the top level and `true` one level down gave 65 calls in five starts of six, and none in the sixth, observed). Each case was run in a `python:3.13-slim-trixie` container, the whole script with crafted `docker info`, `docker version`, `iptables -V` and `ip6tables -V` output, and with `ip6tables` off by each reading beside a legacy `ip6tables` | The nftables backend moves Docker's rules into `ip docker-bridges` and drops `DOCKER-USER`, and iptables-legacy takes them out of `nft list ruleset` altogether; either changes what the firewall step was proven beside, and before this nothing on the Pi said so (§7.24). Taking a silent `docker info` as iptables passes an engine nobody checked |
| The standby carries **lean blocklists of its own**, about 276,000 rules, and owns them | AdGuard v0.107.79 builds a second filter engine beside the first on every refresh and every filtering write (`internal/filtering/filtering.go` L748-L777; the callers at `http.go` L170, L255, L337, L363 and L489). The fix, AdGuardHome PR #8498, is unmerged. At 2.1 million rules, that PR measured 273 MiB steady and 830–880 MiB at the rebuild peak, and issue #8491 is the same list OOM-killing a 1 GB router. The Pi's set includes HaGeZi TIF, 2.29 million rules on 2026-09-25, and HaGeZi's own README asks at least 2 GB of AdGuard for it. The standby runs HaGeZi's low-memory recipe, Pro mini with TIF mini, plus the bypass list, with AdGuard's default filter switched off (enabled by default: `internal/home/config.go` L551-L561). It sets `GOGC` 20, and a 300 MB memory limit with no swap. Its smoke test fails above 320,000 rules. `FEATURES_FILTERS_BLACKLIST: "false"` keeps the Pi's lists off it. Filtering during a takeover is therefore narrower than the Pi's, which is the second reason the standby is never advertised beside `${DNS_VIP}` | Mirroring blocklists, or copying this `filters.tsv` there, OOM-kills the standby's AdGuard at its first refresh — which may well come during a takeover, when it is the LAN's only resolver |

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
  checked against the plugin's v1.7.1 source, every Vector key against 0.58,
  every Dozzle key against v11.1.1's `internal/cli/args.go`, the CrowdSec agent's against
  v1.8.1, Authentik's forward-auth surface against 2026.8.3, every Unbound
  option against 1.26.1, where the image's own `unbound-checkconf` passes the file,
  every Squid directive against `cf.data.pre` at `SQUID_7_2`, every wg-easy
  key against 15.4.0's `config.ts` and `sqlite.ts`, every keepalived option in
  both repositories' templates against keepalived 2.3.3's source and man page
  (Debian trixie ships 1:2.3.3-1; the package itself could not be read, so run
  `keepalived -v` on the target), with the gateway's template also run under
  2.2.7, bookworm's, built from its tag (§5), every adguardhome-sync variable
  against v0.9.3's source, its trust store against Go 1.27.1's `crypto/x509`,
  every AdGuard API call the scripts make against v0.107.79's handlers and
  `openapi.yaml`, every key of the host bouncer's template against
  crowdsec-firewall-bouncer v0.0.36 and go-cs-bouncer v0.0.21, which
  `make validate` now holds it to, while `make smoke` fails an installed
  release other than v0.0.36 or v0.0.38, the logrotate stanza against
  logrotate 3.22.0, trixie's, every favonia/cloudflare-ddns setting against
  1.17.1's source and a Cloudflare API stand-in, and every Traefik static and
  dynamic option against v3.7.13, run as well as read; an option the software
  silently ignores is indistinguishable from one that works — which is how a
  Redis container ran here for a version of Authentik that had stopped using
  one.
- **Pinning**: every image has an explicit tag, which `make check-tags` fails
  without, and it reports drift against the registries — across tag shapes as
  well as within one, and with every `stacks/` image required to publish
  linux/arm64, because two pins read as current for a year while they were
  not: the socket proxy's `0.3`,
  whose upstream had moved to `v`-prefixed tags, and `mvance/unbound`, which had
  stopped publishing and had never published for the Pi. A registry that could
  not be asked is counted, not passed over. Pins held back on purpose are listed in the
  script with their reason, next to the pin in the stack file, and in §5, so
  the check reports "current or deliberately held" rather than a standing list
  of things to ignore. Pinning covers images: CrowdSec's hub content moves
  under a tag `make check-tags` reports as current (§5), and the host bouncer's
  package is whatever apt serves (docs/03-security.md).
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
parses the result, and enforces invariants 2, 3, 4, 5, 7, 9, 11, 12 and 13,
and the socket proxy's half of 1, mechanically. It is not a formality: the
drift check it originally shipped with was broken, so the suite had never
passed and `make up` was unreachable.

A route that carries forward auth is two edits: the router, and its provider,
application and binding in `config/static/authentik/blueprints/access.yaml`,
with the provider in the outpost's list there. `make validate` fails until
both exist, and `make reload` puts the second into Authentik. Authentik's
configuration is changed in those files, never in its UI, where the next
reload or smoke run reports it as drift.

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
   Traefik and the CrowdSec agent; the agent, Dozzle, Authentik and Traefik
   were re-verified at v1.8.1, v11.1.1, 2026.8.3 and v3.7.13 when those pins moved, and the
   plugin's v1.7.1 is upstream's newest stable tag — `v1.8.0-alpha` is a
   pre-release — which `check-tags.sh` now watches.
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
   matches exact addresses only (v1.7.1, run), and a v6 one not at all while
   IPv6 is off; a bouncer that starts while the LAPI is down exits, and holds
   no table until it answers; and `-t` run by hand removes the live table, and
   an upgrade stops the bouncer, which a conffile prompt answered Y leaves
   stopped (§8). Not run: the postrotate's docker CLI under the logrotate
   unit's `MemoryDenyWriteExecute` and `RestrictNamespaces`, for want of
   systemd here; its `logger` reaches the journal through the `/dev/log` link
   systemd 257 makes in a private `/dev` (`mount_private_dev`). §7a's Third
   pass took the host surface up as well: the bouncer's sets, restarts and
   dropped replies against cs-firewall-bouncer v0.0.36 (agent-03, agent-12,
   agent-27, docs-03), its `.yaml.local` against go-cs-lib v0.0.25 (agent-26),
   and the rotation window against logrotate 3.22.0 (agent-15), each read at
   the tag and most run. Unbound was audited only as far as its own
   `unbound-checkconf` at 1.26.1 goes. Of the Third pass's 80 entries, 79 carry
   a second agent's verdict and are established; agent-17's verifier did not
   finish, and it stays unverified until the Pi test in §7.7 is run. The
   independent re-check of the items above them in §7a did not run, so those
   are reported rather than established. First bring-up should still read the
   logs of Traefik, Squid and Vector specifically.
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
    `chain-internal`, the CrowdSec whitelist and `clientTrustedIPs`, and
    Squid's `allow lan`. Narrowing `trusted_admin` is the more dangerous half:
    `ct state established,related accept` means the operator's own session
    survives the reload, so `dmz-setup.sh`'s 120-second auto-revert does not
    catch a lockout that only appears at the next login. The narrowing to
    `${ADMIN_SUBNET}` and `${WG_SUBNET}` therefore exists behind that switch,
    off by default (§5, `.env.example`), its LAN half derived in
    `scripts/trusted-admin.sh` alone: `dmz-setup.sh` refuses an
    `${ADMIN_SUBNET}` outside the LAN, warns when the set changes and asks for
    a fresh login before `keep`, and `make validate` asserts the set and walks
    `input` in both settings. It narrows sshd and
    wg-easy's port 51821 only; `vpn.${DOMAIN}` stays on `chain-internal`.
    Turning it on is the operator's: prove a second admin path first — a
    physical console, or a WireGuard peer — set the switch, apply it through
    `dmz-setup.sh`, and log in afresh from `${ADMIN_SUBNET}` and from the peer
    before typing `keep`. The entry closes when that has been done on the Pi.
    `chain-internal` cannot be narrowed at all while Jellyfin is on it and the
    recovery property stands. See docs/06-segments.md §2.1.
11. **Partly closed: `scripts/lan-inventory.sh` records who is on the LAN and
    what it grants them.** Seven rendered enumerations key on `${LAN_SUBNET}`
    (`admin-only` arrived with §2.1's split, `lan_nets` with the LAN's accept
    into the DMZ, §5, and `forwardedHeadersTrustedIPs`, which granted nothing,
    went, §5), and nothing recorded who held that credential. The script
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
    addressed to `127.0.0.0/8` above them all, `wg0`'s accept names `${LAN_IF}`
    and `${DMZ_IF}`, and `validate.sh`'s rule-order walk fails each undone.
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
    https://traefik.${DOMAIN}` (200 or 302; a HEAD is answered 405),
    `dig @${PI_LAN_IP} example.com`, and a connection to a LAN host and to the
    internet; from a DMZ host, `dig @${PI_LAN_IP} example.com` and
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
    v0.9.3 `internal/sync/action-general.go` L106-L123 writes the replica's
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
    deadlocking. Both are internal to Authentik, verified at 2026.8.3 only. An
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
    2.5.5's `server/server.js` and verified against 2.5.5 only. A Kuma bump
    therefore re-runs, on a scratch volume: a converge from empty, `--check`,
    a monitor edited and removed in the UI converged, and `--push`. A change
    fails the monitors step and `make smoke` as Kuma that could not be read;
    it cannot pass silently.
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

---

---

## 7a. Audit findings reported but not verified

From the configuration audit in §7.8. Each is a specific, checkable assertion
made by one agent against a pinned version's source. Ordered by what it would
cost if true.

**Eleven of the twelve are now settled** — struck through below, with the
outcome under "Second pass" at the end of this section. **One remains open:**
item 5 (the outpost `HostRegexp`) is rewritten and run against Traefik v3.7.13,
and waits on the operator's test against the live deployment before it merges.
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

  Before it merges, the operator runs this from a LAN client inside
  `${ADMIN_SUBNET}`, with `D` and `P` set to `${DOMAIN}` and `${PI_LAN_IP}`:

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
  `make render`. Both times `authentik-outpost@file` takes the first four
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
  from the method list; as of 2026-09-25 only the `v1.8.0-alpha` pre-release
  carries it. Recorded in §8; the template comment says the list is
  tag-specific. Do not work around it with
  `crowdsecAppsecUnreadableBodyBlock: "false"` — at this tag that also forwards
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
  saving ends, a time that names two instants, which chrono 0.4.44 refuses
  (`Parsed::to_datetime_with_timezone`). §7.27 records that residue. A Traefik
  line without a readable `time` keeps the time Vector read it, is marked
  `gw_time_from: read`, and is reported at warn; a `gw-squid` line on Docker's
  stamp is marked `gw_time_from: docker` and is not reported, because Pebble's
  own lines and Squid's unstamped ones are part of normal running. Days are
  `${TZ}` days, not UTC ones, but the sink fixes its offset when it is built
  (`timezone_to_offset` at 0.58.0), so where `${TZ}` keeps daylight saving the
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
  (`bouncer.go:341-358`), and neither opens a route.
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
  `validate.sh` fails a mount it omits or lists outside the reader's own
  directory.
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

## 8. Failure modes worth knowing

| Symptom | Likely cause |
|---|---|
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
| The authentik step says the apply did not finish, stopped after `APPLY_TIMEOUT` | Postgres stopped answering part way, or a slow board needs longer than 30 minutes: `APPLY_TIMEOUT=3600 ./scripts/authentik-blueprints.sh`. Authentik kept what it had either way |
| Jellyfin's sign-in fails with `invalid_client` | `JELLYFIN_SSO_CLIENT_SECRET` on the media VM is not this `.env`'s `JELLYFIN_OIDC_CLIENT_SECRET`, or the change has not been applied here: `make reload`, then `make sso` there |
| Locked out after a firewall change | Wait 120 s; `dmz-setup.sh` reverts automatically. A lockout found only at a later login, after `keep`, is not reverted: come in through the console or a WireGuard peer, clear `TRUSTED_ADMIN_NARROW` or correct `ADMIN_SUBNET`, and run `make dmz` again (§7.10) |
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
| `gw-crowdsec` restarts continuously, its log ends in `i/o timeout` for `version.crowdsec.net` or `hub-cdn.crowdsec.net`, and `bouncer-setup.sh` finds nothing on `127.0.0.1:808` | Containers cannot resolve. They inherited the Pi's resolver list and its `timeout:1`, and on a fresh install neither AdGuard, before its wizard, nor the standby, before it is built, answers in time (§5). `host-prep.sh` now writes `dns` and `dns-opts` into `daemon.json`: run it again, then `docker compose up -d --force-recreate`, because a container keeps the resolver settings it was created with. The same loop follows any start without the internet, a reboot during a WAN outage included: every start asks `version.crowdsec.net` which hub branch to use and exits when it cannot (`cmd/crowdsec-cli/core/require/branch.go` at v1.8.1), so CrowdSec comes back with the WAN |
| `gw-crowdsec` restarts continuously, and its log ends in `cscli console enroll: could not enroll instance` | A stack from before the enrolment row in §5 still passes `ENROLL_KEY`, and the console refused it or failed. Remove the `ENROLL_*` variables from the `crowdsec` service and `make up`: the enrolment already made persists |
| CrowdSec sees no SSH activity | Expected: nothing reads `auth.log`, because no source that can reach sshd could be banned (§5) |
| `bouncer-setup.sh` refuses: "127.0.0.1:808 is held by …, not by Docker" | A root process other than Docker holds the LAPI's loopback port, and no key was sent to it. `sudo ss -ltnp 'sport = :808'` names it. Stop it, then `docker compose up -d crowdsec`, which cannot publish the port while it is taken |
| `bouncer-setup.sh` or `make smoke` says `ip_unprivileged_port_start` is at or below 808 | Something lowered it, often for a rootless container tool, and any local account may then pose as the LAPI to the root bouncer while CrowdSec is down (§5). `grep -rs ip_unprivileged_port_start /etc/sysctl.conf /etc/sysctl.d /usr/lib/sysctl.d` finds it; remove it and set 1024 |
| `make smoke` says `table ip crowdsec does not exist` while the bouncer is active and pulling | Its table was removed under it, and it builds one only when it starts, so nothing is enforced until `sudo systemctl restart crowdsec-firewall-bouncer`. Either something flushed the ruleset, or `crowdsec-firewall-bouncer -c … -t`, the configuration test, was run by hand while the service ran: at v0.0.36 `-t` sets up the nftables backend before it tests, and on exit deletes `table ip crowdsec`, the live one (`cmd/root.go:188-209`; run in a namespace, the daemon ran on with no table). `-T` prints the merged configuration and touches nothing |
| After `apt upgrade`, `crowdsec-firewall-bouncer` is inactive, and its configuration names `127.0.0.1:8080` and `<API_KEY>` | dpkg asked whether to keep `/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml`, because the new version ships a changed default, and the maintainer's version was taken. Its `postinst` then finds no key and no local `cscli`, and does not start the bouncer (`set_api_key` in `_bouncer.sh` at v0.0.36; read, not run). `sudo ./scripts/bouncer-setup.sh` installs the rendered one again and restarts it; at the prompt, N, the default, is the answer. Any upgrade stops the bouncer in `prerm` and starts it in `postinst`, so every ban is out of the kernel until its first pull |
| A range decision (`cscli decisions add --range`) stops only the range's first address: HTTP, DNS, SSH and Squid all still answer the rest | Neither bouncer matches an address against a range, and the LAPI sends both of them ranges (`ip,range`, `decisions.go` at v1.8.1). The Traefik plugin in stream mode caches a decision under its value as written and looks a request up by its exact address (`handleStreamCache` and `ServeHTTP`, `bouncer.go:672` and `:367` at v1.7.1): with `10.66.0.16/28` and `10.66.0.40` banned, Traefik v3.7.13 answered 200 to `10.66.0.20` and to `10.66.0.16` itself and 403 to `10.66.0.40`. CrowdSec's AppSec consults no decisions; it uses the LAPI only to check the plugin's key (`appsec/config.go` at v1.8.1). The host bouncer's set holds single addresses (`ipv4_addr`, no intervals), and at v0.0.36 it cuts a value at its `/`, so `198.51.100.0/24` drops `198.51.100.0` alone, on every port (`normalizedDecisions`, `nftables.go:280`; run in a namespace). Run through both: with `203.0.113.0/26` banned, `.5` and `.63` answered, through Traefik and the bouncer, and only `.0` was in the set. Ban the addresses that matter one by one, or refuse the range in `gateway.nft` |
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
| Archive fills the disk | `LOG_RETENTION_DAYS` raised without re-running `schedule.sh`, which bakes it into the timer |
| Squid's cache hit rate is near zero | Expected: the traffic is HTTPS and tunnels through. `make cache-report` separates tunnelled bytes from cacheable ones |
| Nothing appears in `make cache-report` | Squid is opt-in and no client was configured; VMs need `Acquire::http::Proxy` or `http_proxy` |
| `make inventory-baseline` says no baseline was written: not every source answered | A source was skipped or failed, and the run names it: usually `ADGUARD_USER` and `ADGUARD_PASSWORD` missing from `.env`, or wg-easy down. Fix it and run again. `FORCE=1` records what was seen, and every later run then reports what the missing source sees as NEW |
| `make inventory` says it could not read the membership of a grant | A member of that grant, as rendered, is not an address range — a host name, an nft variable, a CrowdSec `expression`, a Squid `http_access allow` by something other than a `src` acl — or the file's shape changed: in `gateway.nft` or `standby.nft`, whichever the line names, a rule naming a source that is neither an accept of it, a drop or reject of it or of every source outside it, nor a masquerade — a negated accept, a jump, a verdict map, a comparison by order — or an accept naming a set with no elements. The script will not print grants it would understate; fix the template, or teach the parse the new shape |
| apt reports `Hash Sum mismatch` | An index was served stale — check the `refresh_pattern` lines for `InRelease`/`Packages` are still first in the file |
| DMZ hosts can reach the LAN despite the firewall | The router has an address in `${DMZ_SUBNET}` and is routing around the Pi — docs/05-router.md §4 |
| LAN clients cannot reach DMZ hosts, but the Pi can | Missing static route `${DMZ_SUBNET}` via `${PI_LAN_IP}` on the router |
| Internal names resolve publicly on some devices only | A second DNS server is advertised by DHCP alongside the one resolver: `${DNS_VIP}`, or `${PI_LAN_IP}` with failover off |
| Nothing resolves and nothing answers away from home | Expected without the tunnel: `${DOMAIN}` publishes no records (§5). Connect WireGuard; its peers resolve through AdGuard |
| CrowdSec bans the router's address | Something between the WAN and the Pi is rewriting source addresses; destination NAT alone preserves them |
| DMZ hosts have no DNS and cannot reach Traefik | The `forward` grants against `@docker_nets` were removed or reordered after the drop — invariant 11 |
| A LAN host reaches the \*arr UIs directly | The media VM's `table inet media` is not loaded or has drifted (`make firewall-check` there says which); filtering those ports in `input` does nothing |
| A WireGuard peer reaches a media or apps UI without Authentik | The `wg0` drop to `${VM_MEDIA_HOST}` or `${VM_APPS_HOST}` is gone or below the `wg0` accept; `make validate` says which |
| An admin UI is reachable without Authentik | Someone removed Squid's `internal_dst` deny, or a container sits on a network outside `${DOCKER_SUBNET}` and is reached by address |
| `make drill` exits with no message at all | Run without sudo against a root-owned backup tree, before the readability check existed |
| A restore finishes but Authentik is broken | Postgres never became ready and the dump was piped at it anyway — fixed, but check `docker compose logs authentik-postgres` |
| `make setup` aborts at the validate step | `nft -c` needs root; validate now notes rather than fails, so an older copy of the script is in play |
| `setup.sh` stops at the env step: "These volumes survive from an earlier install" | Expected when reinstalling over kept Docker state: `gw_wg_easy`, `gw_authentik_db`, `gw_crowdsec_data` or `gw_uptime_kuma` still holds the old install's secrets (§5). Put back the `.env` that made them, or remove them; docs/01-install.md, Reinstalling, has both |
| `setup.sh` stops at the env step: "Docker is not answering" | It must ask Docker for an earlier install's volumes before it generates secrets, and refuses when it cannot (§5). Start Docker (`systemctl status docker`), or take the `docker` group the step offers and log in again, then run the step again |
| `make validate` says `.env` is mode 644, or the preflight says it narrowed it | `.env` was restored with a redirect or copied in, so it was made at the umask and every local account could read it. `chmod 600 .env`, which the preflight does itself when this user owns the file. Decrypt a backup's copy with `(umask 077; age -d -i <key> -o .env env.age)` |
| `make validate` says `.env` has lines Compose and the scripts read differently | Rewrite each named line as bare `KEY=value`. A quoted `WG_ADMIN_PASSWORD` seeds wg-easy with one password while `wg-easy-config.sh` sends another, including the quotes (§5) |
| `docker`, or a `make` target, says `permission denied while trying to connect to the Docker daemon socket` | This user is not in the socket's group, or joined it in a session that began before. `./scripts/setup.sh --from preflight` offers the group, or names the second case: log in again, or run `newgrp docker`. Do not reach for sudo — an install run under it leaves a root-owned `.env` |
| The drill fails on a fresh install | An empty volume used to be treated as a damaged archive; also check no aborted `.partial-*` directory is being picked |
| AdGuard's memory climbs after a rebuild | The default blocklists total ~65 MB of rules; HaGeZi TIF is about 47 MB of that. Comment it out in `config/static/adguard/filters.tsv` |
| `make adguard-filters` reports a list `FAILED` with HTTP 400 | AdGuard v0.107.79 downloads a list while adding it, and refuses one it could not fetch or that holds no rules, with the reason in the 400 (`internal/filtering/http.go` L65-L184). A refused list is not loaded. Check that the URL is still live and the Pi reaches it, then run it again; it is safe to re-run. An older copy of the script read any answer without "error", "cannot" or "failed" in it as success, so it reported such a list as added |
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
| `make smoke`: `${WG_HOST}` resolves to a Cloudflare address, but the DDNS updater last set the WAN address | The record was proxied by hand. favonia 1.17.1 keeps the proxy status it finds and only logs `is proxied, which is different from the fallback proxy setting`; set it DNS-only in the dashboard (§5) |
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
| DNS goes intermittent for the whole LAN under load | AdGuard's `ratelimit` defaults to 20 queries/sec and buckets by masked prefix, `ratelimit_subnet_len_ipv4: 24` — so every device in a `/24` LAN shares one budget. The post-install step sets it to 32 for a per-device limit, the sync mirrors it to the standby, and `make smoke` fails anything else, so seeing this means the setting was changed back. It applies to UDP only, and `ratelimit_whitelist` is not wired through in v0.107.79 |
| `make validate` says admin-only contains `VM_MEDIA_HOST` | `${ADMIN_SUBNET}` overlaps a declared server. The media VM source-NATs its download containers to its own address, so a range containing it puts the containers §5 calls most likely to be exploited inside the admin allowlist |
| `make validate` says a check "did not run to completion" | Its Python raised, or python3 is missing, and the lines under it are what it printed, usually a traceback. It is neither a pass nor a finding about the configuration: a check to repair, or a file it could not read. Before, such a crash printed nothing and counted as a pass |
| A device that was never given a reservation can reach `pve.${DOMAIN}` | The router's DHCP pool was not narrowed to exclude `${ADMIN_SUBNET}`, so a lease inside the range is an administrative grant — docs/05-router.md §1 |
| Proxmox, Dozzle or an \*arr UI returns 403 from a machine that used to reach it | Its address is outside `${ADMIN_SUBNET}`. Reserve it into that range on the router, or widen the range — but not to `${LAN_SUBNET}`, which `validate.sh` rejects as vacuous |
| The largest downloads are never cached | `SQUID_MAX_OBJECT_MB` is below the object size, or so close to `SQUID_CACHE_MB` that one object evicts the cache |
| A device stops appearing in AdGuard's query log | It has a hardcoded resolver or a DoH endpoint. The advertised resolver is compliance, not enforcement, and the Pi cannot enforce it for a LAN client — LAN egress never crosses the Pi |
| Every wireless device shows one address in AdGuard's Top clients | A downstream Wi-Fi router is still NATting, or still running a DNS relay in bridge mode. Confirm with `tcpdump -ni ${LAN_IF} icmp` on the Pi while a wireless client pings it |
| Random devices lose internal name resolution after a reboot | Two DHCP servers on `${LAN_SUBNET}` answering first-response — a downstream router bridged with its DHCP server left on |
| Wireless clients can reach DMZ hosts | The access point's uplink port is a tagged member of VLAN `${DMZ_VLAN_ID}`. A consumer AP is a transparent bridge; the passphrase is then the only barrier. Under an Omada controller, TP-Link describes a network of purpose *VLAN* as tagged on every LAN port of the gateway, so an access point on the router itself is a member whatever its own settings say (docs/05-router.md §4) |
| A LAN client's connection to a DMZ host opens, then stalls | The router forwards the client's half of each flow to the Pi, and the replies return through the Pi straight to the client, so the router's stateful firewall sees half a flow. Route `${DMZ_SUBNET}` via `${PI_LAN_IP}` on that client, which takes the router out of the path (docs/05-router.md §4, step 8) |
| A segmented device gets 403 on `media.${DOMAIN}` | `lan-only` is exactly `${LAN_SUBNET}` and `${WG_SUBNET}`. Do not widen it — the recovery tools are on it, and widening hands a device all of them at once. Give the `jellyfin` router its own chain |
| A segmented device loses DNS and Jellyfin at the same moment | It earned a CrowdSec decision: its subnet is outside `whitelists.yaml.tmpl` and `clientTrustedIPs`, and the host bouncer drops in the kernel |
| A TV or IoT device declares the network broken and disables its apps | A blocklist covers its vendor connectivity-check hostname. Indistinguishable from a dead network from the device's side |
| Casting, AirPlay or Wake-on-LAN stops after a segmentation change | Expected and permanent: nothing here reflects mDNS or SSDP, and a unicast permit does not restore discovery |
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
| A second Compose project on the Pi has no network access | Expected since the `forward` chain stopped accepting `br-*`. Its bridge is not one of the six, and that is the point — §5. Give it a pinned bridge name and add it to both lists, or run it somewhere else |
| `DELETE` returns 403 over HTTP/3 but works over HTTP/2; the access log shows the 403 on its router with no service (`OriginStatus` 0), like a ban | Not reachable as configured. The plugin skips a `clientTrustedIPs` caller before AppSec (`bouncer.go:355-358` at v1.7.1), and those ranges are `lan-only`'s, which every chain carrying `crowdsec` also has: a LAN or WireGuard caller's HTTP/3 `DELETE` passes, and any other caller is refused by `lan-only` over HTTP/2 as well (run on Traefik v3.7.13 with the rendered templates: 200 and 200 from the LAN, 403 and 403 from outside). It would show only on a chain carrying `crowdsec` without an allow-list, which `make validate` refuses (invariant 3), or with `clientTrustedIPs` narrower than `lan-only`; a router carrying `crowdsec` alone answered an outside caller 200 over HTTP/2 and 403 over HTTP/3. The cause then: plugin v1.7.1 lists DELETE among the methods that must carry a readable body, and quic-go reports `ContentLength -1` for every HTTP/3 request without the header, so a bodyless DELETE looks unreadable. At `logLevel: INFO`, which `crowdsec.yaml.tmpl` sets, the plugin logs nothing for this refusal, nor for a ban or a WAF match: it logs the reason only at Debug (`bouncer.go:491`), and all three answer the same bodyless 403. To see which, set `logLevel: DEBUG`, `make render`, repeat the request and read `docker logs gw-traefik` for `isWaf:true appsecQuery:unreadableBody dropped`; Debug writes several lines per request, so set it back and render again. Fixed upstream by #386, which as of 2026-09-25 only the `v1.8.0-alpha` pre-release carries; that pre-release also brings bot detection (#343) and new live-mode outage behaviour (#373), so bump when a stable tag carries it and re-read the method list then. Not a reason to set `crowdsecAppsecUnreadableBodyBlock: "false"` — §7a item 8 |
| Dozzle logs `Failed to update profile` at ERROR on every settings change | Its profile store is `/data`, on a read-only root. A tmpfs at `/data` is mounted now; an older copy of `stacks/observability.yaml` is in play |
| Dozzle shows an image-update error on every container, or the socket proxy logs `GET /images` denials on every container view | `DOZZLE_IMAGE_CHECK_MODE` is not `off`. The check needs `IMAGES=1` on the proxy, which is the wrong repair — §5. The proxy logs denials only at `LOG_LEVEL: info`; at the stack's `warning` it logs none. From v11.1 one denial each time Settings or the setup wizard opens is expected and is not this: Dozzle inspecting its own image for the auto-update panel, which it discards silently |
| Dozzle opens a setup wizard after every restart | Expected from v11.1: it opens when the server-side profile is empty, and `/data` is a tmpfs. Dismiss it once per browser. If it offers login, actions, shell or auto-update rather than only Cloud, one of `DOZZLE_AUTH_PROVIDER`, `DOZZLE_ENABLE_ACTIONS`, `DOZZLE_ENABLE_SHELL` or `DOZZLE_AUTO_UPDATE` is missing from `stacks/observability.yaml` — §5, and `make validate` says which |
| Traefik, Dozzle and Vector all lose the Docker API; `gw-docker-socket-proxy` exits with `cannot create receiving socket ... [:::2375]` | `DISABLE_IPV6` was removed and the host kernel has no IPv6. The proxy's default listener is dual-stack; `gw_socket` is not |
| Traefik stops picking up routes, Dozzle shows no logs or stats, or Vector archives nothing from containers, after one of them was bumped; at `LOG_LEVEL: info` the socket proxy logs 403 for a `/containers/...` path | The new version calls a container endpoint the socket proxy's template refuses. Find out what it is for before adding it to the block's list: `archive` and `export` hand out every container's files and `attach/ws` writes into one (§5) |
| `make validate` says the socket proxy's template is no longer upstream's, or that the stack pins a tag it was not taken from | The pin moved, or upstream's lines in the copy were edited. Copy the new tag's `haproxy.cfg` over `config/static/socket-proxy/haproxy.cfg.template`, put the marked block back, and record the tag and the `sha256sum` of the file without the block in `validate.sh` |
| `make smoke` says the socket proxy hands every `gw_socket` member what it should refuse | The running proxy was created before the template was mounted: `docker compose up -d --force-recreate docker-socket-proxy`. If `make validate` fails too, the template lost its block |
| `make smoke` says `gw-docker-socket-proxy` started from another template than `config/static/socket-proxy/haproxy.cfg.template` | The file changed after the proxy last started, by a pull or an edit, and `make reload` does not restart it (§5): `docker compose restart docker-socket-proxy`. Or it was created before the template was mounted, which a restart does not change: `docker compose up -d --force-recreate docker-socket-proxy`, which also covers the first |
| `gw-traefik` restarts continuously and every route is down, the recovery tools included; its log says `plugin: failed to create plugin builder` | `plugins.traefik.io` was unreachable when Traefik started: the WAN was still coming up after a power cut, DNS was not answering, or the registry is down. Traefik fetches the plugin at every start (§5). It recovers by itself once the fetch succeeds; meanwhile DNS, WireGuard and SSH still work. Do not set `abortOnPluginFailure: false` to get the dashboard back — the public routes then stay 404 until the next restart |
| Traefik exits at start with `field not found, node: aliasHeadersStrategy` | The image is older than v3.7.12 — the pin was loosened to the floating `v3.7` and an older cached patch ran, or it was downgraded. Pin `traefik:v3.7.13`; do not delete the option to make an old image start |
| A backend stops receiving a request header whose name contains `_`, `.` or another non-dash separator | `aliasHeadersStrategy: delete`, by design: such names alias the headers forward auth asserts. Rename the header with dashes; do not set the entry point back to `keep` |
| Every forward-auth route answers an empty 401 while Authentik is up, with no redirect to sign in | Authentik's forward-auth response exceeded `maxResponseBodySize` (64 KiB). At 2026.8.3 its largest answer is a ~4 KiB error page, so an outpost change is the likely cause; Traefik's debug log says `Response body is too large`. Look at what Authentik is returning, and re-size the cap from its source — Traefik allocates the whole cap on every forward-auth request, so do not simply raise it |
| A large upload through a route stops at about a minute over HTTP/3 but completes over HTTP/2 | Expected from Traefik v3.7.12: `readTimeout: 60s` on `websecure` now applies to HTTP/3 as it always did to the others. A Proxmox ISO upload through `pve.${DOMAIN}` is the likely case. Upload over HTTP/2, or to Proxmox directly from the admin range; do not raise the timeout for every public route to suit one administrative one |
| `gw-wg-easy` restarts continuously; its log says "You are using an invalid Configuration for wg-easy" | `PASSWORD` or `PASSWORD_HASH` is still set. v15 refuses to start with either; the admin password is `WG_ADMIN_PASSWORD`, applied on the first start |
| Editing `WG_HOST`, `WG_PORT`, `WG_SUBNET` or `PI_LAN_IP` in `.env` changes nothing in new peer configurations | `make reload` has not run since: `INIT_*` is applied once, and `wg-easy-config.sh` applies the rest. A changed `WG_SUBNET` needs `make reload RENUMBER=1`, which gives every peer a new address. Devices keep the configuration they imported until they import it again, and the vpn step lists them. `make smoke` names each value that disagrees |
| Squid, Vector or CrowdSec still act on the old value after `.env` was edited and `make up` run | `up` recreates only services whose Compose configuration changed, and these read rendered files. `make reload` recreates each one still running on an older render; `make render` recreates all four. An older `setup.sh` compared only the render before and after its own run, so after a `make up` it recreated nothing |
| `make reload` stops at the vpn step and names the values to set in wg-easy's UI | TOTP is on, as the script reads from the database, so it does not try a Basic login wg-easy would refuse, and a value differs from `.env`. Set each where its line says, in Admin → Config or Admin → Interface, restarting the interface after a device or CIDR change, then resume as the message says: the database then agrees, and no login is needed. A changed `WG_SUBNET` is usually better put back in `.env`, since Change CIDR breaks every imported configuration, and a leftover ip6tables PostUp goes when wg-easy is recreated with `DISABLE_IPV6`. The step lists no peers under TOTP: re-import the devices, and move the public record or the router's forward, by hand (docs/01-install.md, Changing `.env` after the install). Reading the database needs root, which the script asks sudo for when it runs in a terminal; elsewhere, without a sudo that does not ask, it cannot read it, and the login is refused again: run `sudo ./scripts/wg-easy-config.sh` |
| A reload that changed `PI_LAN_IP` reverted the addressing by itself | The SSH session ran on the old address, and `dmz-setup.sh` reverts on a hang-up. Run the reload in `tmux` or from a console, connect to the new address, and type `keep` there |
| Peers connect but reach nothing on the LAN | The interface device is still wg-easy's default `eth0`: `wg-easy-config.sh` has not run, or `${LAN_IF}` changed since. PostUp, which carries the masquerade, re-runs only when the interface restarts, which the script does |
| Login at `http://${PI_LAN_IP}:51821` returns to the login page | The session cookie is `Secure` and a browser discards it over plain HTTP. Use `https://vpn.${DOMAIN}`, or an SSH tunnel to `localhost` when Traefik is down; do not set `INSECURE: "true"` |
| `make smoke` reports wg-easy's setup is not finished | The wizard is open to every LAN and VPN client and will create an administrator for whoever gets there first. One of `INIT_USERNAME`, `INIT_PASSWORD`, `INIT_HOST` or `INIT_PORT` was empty at the first start. Set all four, then `docker compose rm -sf wg-easy && docker volume rm gw_wg_easy && sudo ./scripts/host-prep.sh && docker compose up -d wg-easy` — no peers exist yet, and the volume is external, so it must be recreated — and run `./scripts/wg-easy-config.sh` again |
| `wg-easy-config.sh` says the login was refused | It says which of these it is, from the container's log. `gw_wg_easy` survived from an earlier install, so this container never created the account (docs/01-install.md, Reinstalling). Or `WG_ADMIN_PASSWORD` no longer matches the account: it was changed in the UI, or in `.env` after the first start. Or TOTP is on, which refuses Basic authentication; that is offered only when the script could not read the database, since a read that shows TOTP on stops it before any login, and one that shows it off says TOTP is not the cause. Put the account's password in `.env`, reset the account to `.env`'s with `docker compose exec -it wg-easy cli db:admin:reset`, which also turns TOTP off, so turn it on again afterwards, or set the values in the UI instead |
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
| `sb-adguardhome` restarts, its `RestartCount` climbs, and Docker reports `OOMKilled` | A filter rebuild reached its 300 MB limit. The lean lists grew (the standby's smoke test fails above 320,000 rules), a list was added there, the Pi's mirrored cache size was raised, or a push landed during the standby's daily refresh. If the memory controller is inactive — the reboot `host-prep.sh` asked for has not happened — the limit is not enforced at all and the kernel picks the victim. keepalived's `OOMScoreAdjust=-900` keeps it from being keepalived. The standby's daily smoke reports a restart on the first run that sees it, without the usual hold for a second failing day, because a single OOM restart was otherwise never reported |
| After a power cut, both nodes fail signed names and both clock probes fail | Neither board has a real-time clock, so both booted with a stale one, and Unbound rejects the signatures. This Pi keeps `${DNS_VIP}`, 90 against 40. timesyncd reaches its `FallbackNTP=` addresses without DNS and recovers by itself once the WAN is back — `timedatectl`. If it does not, look for a router ACL on outbound NTP |
| A sub-second `Entering BACKUP STATE` then `Entering MASTER STATE` on the holder, at a network change | Something deleted `${DNS_VIP}` and keepalived put it back. `KeepConfiguration=static` is missing from `12-lan.network`: an older render, so run `make dmz` on the Pi or `make firewall` on the standby. Or NetworkManager manages `${LAN_IF}`, because its unmanaged-devices file is gone. Or someone ran `nmcli con up`, `con down` or `device reapply` on that interface |
| The `failover` step stops at "rejected the rendered configuration" with nothing after it | keepalived before 2.2.8, bookworm's 2.2.7 among them, kills its own config test (exit 143) whenever a script runs as `script_user` (§5). `failover-setup.sh` now runs the test in a PID namespace of its own and prints keepalived's version and the exit status on that line, so an older copy of the script is in play. Pull, then `make failover` |
| `make validate` says DNS_VIP and STANDBY_LAN_IP must be set together | Failover is one switch with two addresses. Set both to turn it on (docs/07-standby.md §8), or empty both to leave it off. Half renders neither keepalived nor the standby's rules |
| `make smoke` fails with "failover is off, yet keepalived runs this repository's configuration" | The two addresses were emptied without re-running the step that removes it. `make failover` stops keepalived and removes what it installed; `make dmz` drops the standby's firewall rules |
| `make validate` says adguardhome publishes the same address twice | Compose older than compose-go v2.0.0 does not merge the identical entries that `${DNS_VIP:-${PI_LAN_IP}}` produces with failover off, and Docker would then refuse the second bind. Install a current `docker-compose-plugin` from Docker's repository |
| keepalived is active, yet `${DNS_VIP}` never leaves a Pi whose AdGuard is down | keepalived dropped a track script and runs on without it: `journalctl -u keepalived -b` shows `Disabling track script`, `Unsafe permissions` or `Unable to set default user`. The usual cause is a probe script or directory that is not root-owned, or no `keepalived_script` user. `make failover` refuses to finish with any of those lines, and `make smoke` fails on them |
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
| An optional media service's monitor is down for good while nothing is wrong | `MEDIA_PROFILES` lists a profile the VM does not run. Copy selfhost-media's `COMPOSE_PROFILES`; `make validate` compares them when it can see that checkout's `.env` |
| The certificate monitor reports `getaddrinfo ENOTFOUND auth.<domain>` | `gw-uptime-kuma` predates its `extra_hosts` pin, or the pin was removed (`make validate` fails that): `docker compose up -d uptime-kuma` |

---

## 9. Deployment targets

- **`/opt/gateway`** on the Raspberry Pi — the whole of this tree.
- The Proxmox media VM runs selfhost-media, cloned from its own repository to
  `/opt/media` there. This tree holds only its routes and the peer drop.

The host units the scripts install reference the deployment root and the
Docker volume mountpoints by absolute path:

- `gateway-backup.timer`, `gateway-log-prune.timer`,
  `gateway-restore-drill.timer` and `gateway-smoke.timer`;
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
  VLAN-aware `vmbr0` that carries VLAN 20, and its firewall's `management` set
  and `local_network` alias. docs/08-proxmox.md has each of them, and the
  checks that re-verify them after a reinstall or a major upgrade.
- **The edge router** holds configuration this repository cannot render or
  validate: the one WireGuard forward, the advertised resolver, VLAN 20's port
  membership and the static route to the DMZ. It is documented in
  docs/05-router.md and re-verified by hand, particularly after a firmware
  update or an Omada re-adoption, either of which can re-push defaults.
- **Any downstream access point** becomes the second such device: its mode, its
  DHCP and DNS settings and its uplink VLAN membership are all outside this
  repository, and none of them is backed up. docs/06-segments.md §3 is the
  procedure and the re-verification block.

Physical prerequisite: a **managed switch** carrying VLAN 20 tagged to the Pi
and the Proxmox host. Without it the DMZ is not a boundary — any host can
assign itself a DMZ address. There is no software substitute.
