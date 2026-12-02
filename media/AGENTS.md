# AGENTS.md

Briefing for any LLM or engineer picking this project up. Read it before
changing anything. It records what exists and **why**, so that a decision
already argued through is not quietly reverted by a later change optimising
for something else. It follows the conventions of the gateway's
AGENTS.md, which this VM serves.

---

## 1. The goal

The media stack for one Proxmox VM on the LAN, behind the Raspberry Pi that
runs gateway/. The Pi terminates TLS, authenticates and routes. This
VM runs Jellyfin, the \*arr apps and their helpers.

The gateway's design assumes two things about the VM that only the VM can
enforce: that it answers the Pi and nothing else, and that its download side
has no path to the internet but a commercial VPN. Both are enforced here,
each twice.

### Definition of done

- [x] Jellyfin, qBittorrent, Prowlarr, Sonarr, Radarr, and the old stack's
      optional services, each behind a Compose profile
- [x] Download side confined to gluetun's namespace. DNS through the tunnel
- [x] A second kill switch in the VM's own firewall, outside gluetun
- [x] Published ports admitted from the Pi only, filtered in `forward`, and
      from no container
- [x] Declared networks with pinned bridge names. Undeclared bridges dropped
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
      each codec proven on the card before Jellyfin is told of it. Run
      against a stand-in card, not the card itself (section 7)
- [x] Homarr, the household's dashboard, signing in through Authentik alone,
      declared by `homarr.sh` and checked daily. Its image's own packaging
      not run here (section 7)
- [x] The household's banner atop every Homarr board, uploaded, drawn and
      checked by `homarr.sh`. Run on stand-ins for v2.4.0 and v2.6.0 and on
      Docker Hub's copies of v2.9.1, v2.10.0 and v2.10.1, and read, not run, at
      v2.7.0 and v2.8.2 (section 8)
- [x] The download side wired from one declaration, converged and checked
      daily: each app's login, qBittorrent's categories, each \*arr's root
      folder and client, and Prowlarr's applications, proxy and indexers,
      the Internet Archive's among them. Run on the pinned images in a
      namespace as gluetun's, not through its tunnel (section 8)
- [x] The Internet Archive's releases named with their quality, a book's
      with its author, by the estate's copy of Prowlarr's definition, and
      its trailers refused. Jellyfin connected to each \*arr, and Seerr to
      Radarr and Sonarr, once each one's setup is done. Run on the pinned
      images, with Jellyfin and Seerr, but not through the tunnel
      (section 8)
- [x] Five public indexers chosen by reputation, each with a priority and
      a minimum of seeders, nothing seeding by the household's rule,
      qBittorrent refusing programs by name, Prowlarr's own client,
      Profilarr's curated quality in Sonarr and Radarr, and Bazarr wired,
      each converged and checked daily. Run on the pinned images, not
      through the tunnel (section 8)
- [x] qui, qBittorrent's frontend at `qbit.${DOMAIN}`, with qBittorrent's
      own page whenever qui does not answer, its instance and orphan scan
      converged and checked daily, signing in through Authentik once its
      secret is here. Run on the pinned images with the gateway's Authentik
      and Traefik, not through its TLS or in a real browser (section 8)
- [x] Usenet and Soulseek beside the torrents: SABnzbd, every \*arr's
      Usenet client, its port and keys seeded and the rest converged and
      checked daily, slskd configured by a read-only rendered file that
      shares nothing, and soularr fetching what Lidarr wants with its web
      interface off. Run on the pinned images with stand-ins for a news
      server and a Usenet indexer, not through the tunnel, and without
      reaching Soulseek's server (section 8)
- [x] The provider's preshared key, where it gives one, mixed into the
      tunnel's every handshake, so a recording stays unreadable once
      Curve25519 falls. Run on the pinned gluetun with and without one
      (section 8)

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
   sabnzbd slskd
      │                                       │                          │
      ▼ UDP VPN_ENDPOINT_PORT only            ▼ internet, DNS_SERVERS,   ✗ no egress but Homarr
   the provider                            Jellyfin to the Pi's 443        and qui to the Pi's 443
                                           (nothing else at home)

 media_apps (internal): every service by name but tdarr, jellystat-db, config-render and the
   Dozzle agent and its socket proxy.
 media_db (internal): jellystat and jellystat-db, its Postgres.
 no network: config-render, and dozzle-socket-proxy, the agent's Podman API on a Unix socket.
```

| Network | Bridge | Internal | Egress the firewall allows |
|---|---|---|---|
| `media_vpn` | `media-vpn` | no | the tunnel's UDP to a public address, nothing else |
| `media_direct` | `media-direct` | no | the internet, DNS to `DNS_SERVERS`, and Jellyfin to the Pi's 443, for Authentik |
| `media_ingress` | `media-ingress` | no | none but Homarr's and qui's to the Pi's 443, for Authentik: it exists so a container can publish a port, Homarr's, Jellystat's, qui's and Dozzle's agent's |
| `media_apps` | `media-apps` | yes | none |
| `media_db` | `media-db` | yes | none |
| `podman`, Podman's default | `podman0` | no | DNS to `DNS_SERVERS` and the internet, for an ad hoc `podman run`. No container, nothing else at home |

---

## 3. Invariants: do not break these

1. **Every published port binds to `VM_MEDIA_HOST`**, and only the forward
   chain decides who reaches it. `validate.sh` fails a port on any other
   address, and a `VM_MEDIA_HOST` that is not private or is unspecified,
   loopback, link-local or reserved, such as `0.0.0.0`.
2. **A published port is filtered in `forward`, never in `input`.** netavark
   DNATs it before routing, so it never reaches `input`: a rule there reads as
   protection and enforces nothing. This is the gateway's invariant 11, and
   the reason its old `vms/media` template needed a forward chain. After the
   Pi's accept and the LAN's drop, the chain drops every other DNAT'd
   connection, unconditionally and before anything else accepts: a container
   that opens a port at the VM's own address is DNAT'd and forwarded from its
   bridge like the Pi's, and netavark accepts it from any bridge, round the
   gateway's forward authentication. No service reaches another that way:
   each finds the other by its hosts line, at the address the stacks fix for
   it (docs/03-services.md). `firewall.sh`
   refuses to keep a ruleset without that drop below the Pi's accept,
   `validate.sh` fails it missing, narrowed, ahead of the Pi's accept, or
   behind any accept but one of replies alone and the `LAN_IF` rules, and
   `smoke.sh` fails a container on any network with a way out, or on
   `podman0`, that opens a published port.
3. **Anything that talks to indexers, trackers or providers joins gluetun's
   namespace** (`network_mode: service:gluetun`), depends on gluetun healthy
   with `restart: true`, and is found at gluetun's fixed address on
   `media_apps`, every consumer's hosts lines naming it there. `validate.sh`
   checks all three, that the members are exactly the services
   `MEDIA_TUNNELLED` in `scripts/lib.sh` names, so a service taken out of the
   namespace fails rather than dropping out of the check, and that every
   hosts list on `media_apps` is the one the stacks fix. `smoke.sh` fails one
   running outside it.
4. **No resolver outside the tunnel for the namespace.** `DNS_SERVER` on,
   `DNS_UPSTREAM_RESOLVER_TYPE: dot`, and no `FIREWALL_OUTBOUND_SUBNETS` entry
   that is the Pi or a `DNS_SERVERS` address.
5. **Networks are external, declared once** in `MEDIA_NETWORKS` in
   `scripts/lib.sh`, with the bridge names the firewall template names.
   Every service declares its networks or its `network_mode`. The project's
   default network is an undeclared bridge, and is dropped. No network has a
   name service: each service on `media_apps` has a fixed address there,
   below the range Podman hands out (docs/03-services.md).
6. **A published port keeps the Pi's address.** netavark translates each in
   nftables and conmon only holds it open, relaying nothing, and `smoke.sh`
   fails a relay, a `rootlessport` among them. With a relay, a connection
   would arrive from the bridge's address instead of the Pi's, and the one
   accept in the forward chain would stop matching, or, worse, match
   everything if someone "fixed" it by admitting the bridge.
7. **The \*arrs' authentication comes from `.env`**: `<APP>__AUTH__METHOD:
   Forms` and `<APP>__AUTH__REQUIRED: Enabled`. Never
   `DisabledForLocalAddresses` and never `External` (section 5).
8. **`.env` is never committed, never archived in plaintext**, and holds
   plain `KEY=value` lines only. `load_env` parses it literally, never by
   sourcing it. With `BACKUP_AGE_RECIPIENT` set, every archive carries it
   encrypted, and `validate.sh` checks the recipient's checksum. A night age
   refuses the recipient writes the archive with the variable names alone,
   and `backup.sh` fails it.
9. **Never `nft flush ruleset`.** netavark's rules are in a table of its own.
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
    of table inet media's private set. `smoke.sh` fails while the host does
    not enforce it (section 5).
12. **table inet media keeps its shape, which `validate.sh` reads** from the
    rendered template as nft lists it in a scratch namespace, where it is the
    only table the file makes (invariant 9). The input chain drops by policy
    and accepts nothing but replies, loopback, the listed ICMP, DHCP's answer,
    SSH on `LAN_IF` from `@ssh_from`, which holds the Pi and `ADMIN_SUBNET`
    alone, and ICMPv6 echo replies on `LAN_IF`, ahead of its first drop,
    without which `smoke.sh`'s IPv6 check could never fail. The forward chain
    accepts the Pi's DNAT'd connections, `@pi` being `PI_LAN_IP` alone, then
    drops everything else from `LAN_IF`, then every other DNAT'd connection
    (invariant 2), with no accept ahead of either drop that could take what it
    drops. What each declared bridge and `podman0` sends out of `LAN_IF` ends
    in a drop, of every private address from `media_direct` and `podman0` and
    of everything from the rest, with nothing accepted ahead of it but its
    network's class (section 2). From `media_vpn` that is the tunnel's UDP to
    a public address on `VPN_ENDPOINT_PORT`, and from `media_direct` DNS to
    `@resolvers`, which is `DNS_SERVERS`, the internet and the Pi's 443. From
    `media_ingress` it is the Pi's 443, and from `podman0` DNS and the
    internet. An exception to the Pi's 443 names its sources as plain
    addresses, which the invariants then tie to the services that fix them.
    `@private` is exactly the reserved ranges `proxmox_firewall` leaves out of
    the internet. What `podman0` sends anywhere but `LAN_IF` is dropped. Both
    undeclared-bridge drops name exactly `LAN_IF` and the five bridges, with
    nothing ahead that hands an undeclared bridge the LAN, or it or `podman0`
    anything new but the Pi's. No chain but these two, no jump, goto, queue or
    verdict map, and no named set of interfaces, none of which this reads. A
    network `MEDIA_NETWORKS` adds fails until this check gives it a class.
    `firewall.sh --check` compares the loaded table with whatever the template
    says, and `smoke.sh` cannot see the LAN's side from the VM, so without
    this an edit that let the LAN or SSH in would pass every check here and
    meet Proxmox's firewall alone.

---

## 4. Relationship to the gateway

This directory was `vms/media/` inside the gateway until it outgrew it,
then a repository of its own from 2026-10-03 to 2026-11-06, when the owner
chose one repository for the estate. The gateway points here, as it does to
`standby/`, and compares what it must agree with from its own `validate.sh`
whenever this directory sits beside it, as in a full clone (`MEDIA_REPO`,
default `../media`).

The contract, all of it:

- `VM_MEDIA_HOST`, `PI_LAN_IP`, `ADMIN_SUBNET` and `DOMAIN` mean the same
  thing in both `.env` files, and the gateway's `MEDIA_PROFILES` is this
  `.env`'s `COMPOSE_PROFILES`, so its Uptime Kuma watches the optional
  services that run here and no others. The gateway's `validate.sh` fails
  when either differs.
- Each port the gateway routes to (8096, 8080, 9696, 8989, 7878, 8686, 8787,
  6767, 7474, 9191, 8085, 5030, 5055, 3000, 6868, 8265, 7575) is published
  here on `VM_MEDIA_HOST`. The gateway's `validate.sh` checks that against
  `stacks/*.yaml`.
- Each Uptime Kuma monitor the gateway keeps of this VM is keyed by a
  service's name here, waits for the profile that service runs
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
  `VM_MEDIA_HOST` as a LAN address: Jellyfin's, Homarr's and qui's code
  exchanges arrive from there. The gateway requires a second factor on every Authentik login. This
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
  anything, ignoring case. `jellyfin-sso.sh --check` fails one (section 5).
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
- qui's OpenID client is the gateway's as well: its `access.yaml` declares
  the client ID `qui`, the one redirect URI
  `https://qbit.${DOMAIN}/api/auth/oidc/callback` and `gateway-admins`
  alone, and `QUI_SSO_CLIENT_SECRET` here is its `QUI_OIDC_CLIENT_SECRET`.
  Without the secret qui signs in with its own password alone. The
  gateway's `validate.sh` compares the ID, the secret, the issuer's slug and
  the return address with this repository's. The route, `qbit.${DOMAIN}`,
  is on `chain-admin`, and the gateway's Traefik serves qBittorrent's own
  page there whenever qui's `/health` does not answer. Its health check
  names `VM_MEDIA_HOST`, so qui's Host allowlist holds that beside
  `qbit.${DOMAIN}`, which `validate.sh` requires.
- Dozzle's agent, with `logs` on, is dialled by the gateway's Dozzle at
  `VM_MEDIA_HOST:7007`, which its `DOZZLE_REMOTE_AGENTS` names while its
  `MEDIA_PROFILES` names `logs`, and is watched by a port monitor keyed
  `dozzle-agent`. Its pair is the gateway's, made by its
  `scripts/dozzle-pair.sh`: `DOZZLE_AGENT_CERT` and `DOZZLE_AGENT_KEY` here
  are its own, copied. It runs the gateway's Dozzle release. 7007 is no
  route, so the port list above leaves it out. The gateway's `validate.sh`
  holds it to `DOZZLE_REMOTE_AGENTS` instead, and compares the pair, the
  release and the monitor, and its `make smoke` asks the agent with the pair.

---

## 5. Decisions already made: do not silently revert

Each decision, why it stands and what a naive change would break is now
[docs/decisions.md](docs/decisions.md), one row each, under this number, so
a reference to section 5 reads there. Before changing a component, search
that page for its name and read every row that names it: a change to
behaviour a row describes updates that row in the same commit.

---

## 6. Conventions

- **Comments** convey intent. No narration of what a line obviously does.
- **Australian English** in prose.
- **Pins** are exact releases. `make check-tags` reports drift, including
  across tag shapes, and dates candidates so a years-old tag in the same
  shape (linuxserver's `qbittorrent:14.3.9`) is not reported as newer. A tag
  that names only a line counts once that line has a release:
  the personal VM's Valkey `9.2-alpine` was a release candidate's alias. Holds <!-- not a pin -->
  live in `HELD` in `check-tags.sh`, beside the pin and in section 5.
  `validate.sh` refuses a tag that names less than a whole release, three
  version parts or Postgres's two, since a shorter one moves with each
  release. Jellyfin's from 12 have two as well, and its pin is linuxserver's
  `version-<release>ubu<Ubuntu release>` tag, which follows one release's
  rebuilds as a plain tag does (section 5). Since 2026-10-23 `check-tags.sh --min-age DAYS`
  counts a newer release only once it was published DAYS days ago,
  reporting a pin whose newer releases are all younger as waiting, and
  `--json` prints one document, which the Pi's admin dashboard reads as
  `--json --min-age 3` (section 5).
- **Option names** are verified against the pinned release's source, not
  memory. Each row above names the file it came from.
- **Secrets** come from `.env` only, never a stack file or template.
- **Optional services** are Compose profiles, never commented out.
- **Scripts**: `setup.sh` is the install order and the only place it exists.
  A script is either a step, a scheduled unit or listed in `validate.sh`'s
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

The known gaps, open and closed, are now [docs/gaps.md](docs/gaps.md),
numbered as they were, so a reference to an item of section 7 reads there.
Read the open ones before changing what they name.

---

## 8. What was run, and what it showed

The records of what was run and what it showed, from the first stand-in of
the house to the pin moves of 2026-11-06, are now
[docs/records.md](docs/records.md), verbatim and in the order they were
written, so a reference to section 8 reads there. New records go at its end.
This file keeps what is true now.
