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
- [x] Published ports admitted from the Pi only, filtered in `forward`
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

---

## 2. Architecture

```
Pi (PI_LAN_IP) ──► VM_MEDIA_HOST:<port> ──► table inet media, forward
                                              │ DNAT'd from @pi: accept
                                              │ anything else from LAN_IF: drop
      ┌───────────────────────────────────────┼──────────────────────────┐
      ▼                                       ▼                          ▼
 gluetun (media_vpn + media_apps)       media_direct                media_ingress
 └ namespace: qbittorrent prowlarr      jellyfin seerr              jellystat
   flaresolverr sonarr radarr lidarr    profilarr tdarr
   bookshelf bazarr autobrr dispatcharr authentik-ldap
      │                                       │                          │
      ▼ UDP VPN_ENDPOINT_PORT only            ▼ internet, DNS_SERVERS    ✗ no egress
   the provider                            (never the LAN)

 media_apps (internal): every service by name. media_db (internal): Jellystat's Postgres.
```

| Network | Bridge | Internal | Egress the firewall allows |
|---|---|---|---|
| `media_vpn` | `media-vpn` | no | the tunnel's UDP to a public address, nothing else |
| `media_direct` | `media-direct` | no | the internet; DNS to `DNS_SERVERS`; the LDAP outpost and Jellyfin to the Pi's 443, for Authentik |
| `media_ingress` | `media-ingress` | no | none: it exists so a container can publish a port |
| `media_apps` | `media-apps` | yes | none |
| `media_db` | `media-db` | yes | none |

---

## 3. Invariants - do not break these

1. **Every published port binds to `VM_MEDIA_HOST`**, and only the forward
   chain decides who reaches it. `validate.sh` fails a port on any other
   address.
2. **A published port is filtered in `forward`, never in `input`.** Docker
   DNATs it before routing, so it never reaches `input`: a rule there reads as
   protection and enforces nothing. This is the gateway's invariant 11, and
   the reason its old `vms/media` template needed a forward chain.
3. **Anything that talks to indexers, trackers or providers joins gluetun's
   namespace** (`network_mode: service:gluetun`), depends on gluetun healthy
   with `restart: true`, and has an alias on gluetun's `media_apps` endpoint.
   `validate.sh` checks all three.
4. **No resolver outside the tunnel for the namespace.** `DNS_SERVER` on,
   `DNS_UPSTREAM_RESOLVER_TYPE: dot`, and no `FIREWALL_OUTBOUND_SUBNETS` entry
   that is the Pi or a `DNS_SERVERS` address.
5. **Networks are external, declared once** in `MEDIA_NETWORKS` in
   `scripts/lib.sh`, with the bridge names the firewall template names.
   Every service declares its networks or its `network_mode`; Compose's
   project default network is an undeclared bridge, and is dropped.
6. **`userland-proxy: false`**, written by `host-prep.sh`. With the userland
   proxy, a connection can arrive from the bridge's address instead of the
   Pi's, and the one accept in the forward chain stops matching - or, worse,
   matches everything if someone "fixes" it by admitting the bridge.
7. **The \*arrs' authentication comes from `.env`**: `<APP>__AUTH__METHOD:
   Forms` and `<APP>__AUTH__REQUIRED: Enabled`. Never
   `DisabledForLocalAddresses` and never `External` (section 5).
8. **`.env` is never committed, never archived in plaintext**, and holds
   plain `KEY=value` lines only; `load_env` parses it literally, never by
   sourcing it.
9. **Never `nft flush ruleset`.** Docker's rules are in tables of their own.
   `firewall.sh` replaces `table inet media` and nothing else, and restores
   only that table on revert.
10. **A check must be able to fail.** Every check in `validate.sh` and
    `smoke.sh` was made to fail on purpose (section 8). A check that cannot
    run says so and does not count as a pass.

---

## 4. Relationship to the gateway

This repository was `vms/media/` inside selfhost-gateway until it outgrew it;
the gateway now points here, as it does to `selfhost-gateway-backup` for the
standby, and compares what it must agree with from its own `validate.sh` when
this checkout sits beside it (`MEDIA_REPO`, default `../selfhost-media`).

The contract, all of it:

- `VM_MEDIA_HOST`, `PI_LAN_IP` and `ADMIN_SUBNET` mean the same thing in both
  `.env` files.
- Each port the gateway routes to - 8096, 8080, 9696, 8989, 7878, 8686, 8787,
  6767, 7474, 9191, 5055, 3000, 6868, 8265 - is published here on
  `VM_MEDIA_HOST`. The gateway's `validate.sh` checks that against
  `stacks/*.yaml`.
- The gateway drops WireGuard peers' traffic to `VM_MEDIA_HOST` on every port
  but SSH, because from here a peer is indistinguishable from Traefik
  (section 5).
- `DOMAIN` is the gateway's private zone, published nowhere. The gateway
  publishes nothing to the internet but WireGuard, so every URL in these docs
  works on the LAN or through the tunnel only.
- Authentik is at `https://auth.${DOMAIN}`, on `chain-identity`, which admits
  `VM_MEDIA_HOST` as a LAN address: Jellyfin's code exchange and the LDAP
  outpost arrive from there. The gateway requires a second factor on every
  Authentik login; this repository relies on it and does not repeat it.
- Jellyfin's OpenID client is the gateway's: its
  `config/static/authentik/blueprints/access.yaml` declares the client ID,
  the redirect URI and the two groups, and `JELLYFIN_SSO_CLIENT_SECRET` here is
  its `JELLYFIN_OIDC_CLIENT_SECRET`. People join those groups by its
  `make invite`, never by an account made here. The gateway's `validate.sh`
  compares the ID, the secret and the group names with this `.env`.
- The LDAP outpost's tag moves with the gateway's `AUTHENTIK_TAG`.

---

## 5. Decisions already made - do not silently revert

| Decision | Rationale | What a naive change would break |
|---|---|---|
| A **VM**, not an LXC container or the Proxmox host | The VM's kernel owns its nftables table and its Docker daemon, so neither can touch the hypervisor or another guest, and "an ordinary LAN host that answers the Pi" is literally true | Docker in an LXC shares the host's kernel and nftables; on the host itself, a firewall mistake reaches every guest |
| **One commercial tunnel**, gluetun, as a **namespace** | A member has no interface of its own, so no setting can route it around the tunnel. This is the gateway's decision, kept | A VPN client beside the containers, or per-container proxies, each is a misconfiguration away from the home address |
| **A second kill switch in the VM firewall**: `media-vpn` may send the tunnel's UDP to a public address and nothing else | gluetun's firewall lives in the container that holds `NET_ADMIN`; a compromised or misconfigured gluetun could flush it. Tested with gluetun's rules flushed and its tunnel rule deleted: nothing left the bridge (section 8) | Removing it leaves one layer, inside the component with the most privilege. Widening it to "any UDP" lets DNS out |
| `VPN_ENDPOINT_PORT` is a **separate variable** from `WIREGUARD_ENDPOINT_PORT` | gluetun v3.41.3 refuses `WIREGUARD_ENDPOINT_PORT` for ProtonVPN, NordVPN, Surfshark and FastestVPN (`wireguardselection.go`), yet the firewall needs the port for every provider. `validate.sh` requires them equal when both are set, and refuses 53 and 853 | One variable would either break those providers or leave the firewall guessing |
| **DNS through the tunnel**, spelled `DNS_SERVER: "on"` and `DNS_UPSTREAM_RESOLVER_TYPE: dot` | The gateway's row says why: resolving at home while egressing through the provider reconstructs what the tunnel hides. At v3.41.3 `DOT` is only a retro alias for `DNS_SERVER` (`settings/dns.go`), and the upstream type is its own switch | Setting `DOT` works today and stops working when the alias goes; `validate.sh` refuses it |
| **No outbound exception for the Pi** | The gateway's `vms/media` allowed `PI_LAN_IP/32` out of the namespace. With it, anything in the namespace that asks Docker's resolver - which forwards to the VM's resolvers, the Pi's AdGuard - has a DNS path outside the tunnel, the exact leak the gateway's DNS row exists to prevent. Nothing needs it: siblings are reached over shared Docker networks, which gluetun admits by itself (`firewall/enable.go`, `localNetworks`), and the Pi reaches the namespace through published ports, whose replies gluetun routes back out by source (`routing/inbound.go`) | Re-adding it "so the UIs load" fixes nothing - they load without it - and opens the resolver path |
| gluetun's **control server on loopback, with a role file** | With no role file, v3.41.3 applies a built-in role with `auth = "none"` to fifteen routes, `PUT /v1/vpn/status` among them, on `:8000` - every container on `media_apps` could stop the tunnel or read its exit address (`middlewares/auth/settings.go`). Defining any role removes that default | Deleting `auth.toml` "because nothing uses the control server" restores the anonymous role; binding `:8000` again exposes it |
| **gluetun post-rules** refuse 5432, 5656, 6379, 8001 and 8191 except on loopback | gluetun admits its Docker networks on every port. Dispatcharr's all-in-one Postgres listens on every interface with `md5` (`docker/init/02-postgres.sh`) and a default password of `secret` (`docker/entrypoint.sh`), its Redis and backends likewise, and FlareSolverr is an unauthenticated browser. Their only clients are on loopback | Without them, any container on `media_apps` could try Dispatcharr's database or borrow FlareSolverr to fetch through the tunnel |
| `DISPATCHARR_DB_PASSWORD` **generated** | The same Postgres takes its password once, at initdb, and the image's default is public: `POSTGRES_PASSWORD:-secret` in `docker/entrypoint.sh`. Observed with it set: `secret` refused over TCP from `media_apps`, the generated one accepted | Leaving it unset keeps `secret` for a database every member of the namespace can reach on loopback |
| Published ports admitted by **`ct status dnat` from `@pi`**, not by a port list | Every published port is covered, including one added later; there is nothing to keep in step. The gateway's old template listed five ports | A port list drifts, and the drift is a port open to the LAN |
| The \*arrs' **API keys and Forms authentication from `.env`** | Every request reaches the VM from `PI_LAN_IP`: Traefik's, and every WireGuard peer's after wg-easy's masquerade. `DisabledForLocalAddresses` would exempt all of them. The keys in `.env` also let Unpackerr, Decluttarr, Janitorr and Prowlarr be configured without copying them out of four UIs. Verified at Sonarr v4.0.20: `Sonarr:Auth` binds `ApiKey`, `Method` and `Required` (`Bootstrap.cs`, `ConfigFileProvider.cs`); the environment wins over the UI | Removing the variables hands the choice back to a UI setting that every peer satisfies |
| **The gateway drops WireGuard peers to `VM_MEDIA_HOST`** except SSH | The VM cannot tell a peer from Traefik, so only the Pi can make peers go through `chain-admin`. Bazarr ships with no login, and Tdarr ships with its own off | Without it, a peer reaches anything whose login is off, around Authentik |
| **Tdarr's `auth` on**, with `seededApiKey` and the node's `apiKey` from `TDARR_API_KEY` | Tdarr 2.91.01 ships with authentication off (`Tdarr_Server_Config.json`, `"auth": false`). On, it keeps local bcrypt accounts, and its internal node is refused 401 without a key; with the shared key the node registers. Observed: anonymous calls to the data API get 401, the key is accepted, a second registration is refused 403 | Turning it off to "avoid a second login" leaves Tdarr open to every WireGuard peer until the gateway's rule is loaded, and to anything on the Pi after |
| **Five networks, four egress classes** | Each container gets the least that works: tunnel, internet-only, none, internal. `media_ingress` exists because a container must sit on a non-internal network to publish a port, and Jellystat needs to publish and nothing more | Putting everything on one network gives every container the egress of the most demanding one |
| **Direct egress reaches no LAN address** but `DNS_SERVERS` | The most exposed services - Jellyfin, Seerr - then cannot reach the NAS, the router, Proxmox or the Pi's recovery tools | Allowing the LAN "for convenience" makes a compromised Jellyfin a foothold on the whole house |
| Fixed addresses **outside each network's dynamic range** | The firewall's one address-keyed exception - the LDAP outpost's `172.30.1.53` and Jellyfin's `172.30.1.96`, to the Pi's 443 - must not fall to another container. `--ip-range` keeps Docker's own assignments in the upper half | A fixed address inside the range can be handed to the first container that starts |
| Bridges accepted **by name**; any other bridge dropped | Closes, for this VM, the gap the gateway's AGENTS.md section 7.1 left open: "closing it would mean declaring the media stack's networks first". They are declared now | A `br-*` wildcard trusts whatever Docker creates next |
| **`firewall.sh --check` compares the live table**, loaded side by side in a scratch namespace | Comparing files reported a table with a rule deleted as correct, and a re-run then left the rule deleted - found by the mutation test in section 8 | Reverting to a file comparison makes the check unable to see live drift |
| `nftables.service` **stops by deleting this table only** | Debian's unit stops with `nft flush ruleset`, which also empties Docker's tables: `systemctl restart nftables` would cut every container off until Docker restarted | Removing the drop-in turns a routine restart into an outage |
| **One HDD for this VM, with the archives on a partition of their own**: `DATA_ROOT` and `BACKUP_DEST` are two filesystems on the HDD passed whole to the VM. The host's other HDD is its owner's, and nothing here touches it; **no Proxmox-level backups** | The archives must not sit on the disk they protect, so they are on the HDD, while `CONFIG_ROOT` is on the SSD: either disk's loss is recovered from the other. They stay outside `DATA_ROOT` because the \*arrs mount it whole, and an archive holds every app's keys. Proxmox's own backups would land on the SSD, in the host's small root filesystem, and a VM with a passed-through disk cannot be snapshotted, so a lost SSD is rebuilt from this repository and the newest archive (docs/01-proxmox.md, section 4) | `BACKUP_DEST` under `DATA_ROOT` lets every \*arr read every app's keys; on the SSD it dies with what it protects; scheduling Proxmox backups to `local` fills the host's root filesystem for a copy on the same disk |
| **One `/data` tree**; the \*arrs mount it whole, qBittorrent and Unpackerr see `torrents/`, Jellyfin reads `media/` | `link()` refuses to cross mounts, so two mounts of one filesystem are two devices to it; one mount makes every import a hardlink or an atomic move. The narrower mounts keep the download side out of the library and Jellyfin read-only | Mounting downloads and library separately doubles every import's disk use without an error |
| **`PUID` 2000**, a service account, by default | 1000 is usually the admin's own login, and every file the containers write would be theirs. `host-prep.sh` creates the account with no login and no home | Using the admin's ID makes a container compromise write as the admin |
| `cap_drop: ALL` plus **CHOWN, DAC_OVERRIDE, FOWNER, SETGID, SETUID, KILL** for linuxserver images | Enough for their init to chown `/config` and drop to `PUID`, verified by every one passing its healthcheck. `NET_RAW` is the notable absence: nothing may craft packets on a shared bridge | Default capabilities include `NET_RAW`, which is ARP spoofing on `media_apps` |
| qBittorrent's **account seeded before its first start**, PBKDF2 as 5.2.3 stores it | Its password otherwise exists only in a log line, and every consumer needs it. The hash is `PBKDF2-HMAC-SHA512`, 100000 iterations, 16-byte salt, 64-byte key (`src/base/utils/password.cpp`); a login with the seeded password was accepted and a wrong one refused | Letting qBittorrent generate one means copying it out of the log into four places |
| qBittorrent **bound to `wg0`**, localhost authentication **on** | Belt and braces inside the namespace. The namespace's loopback is shared by every member, FlareSolverr's browser included, so an auth bypass for localhost would hand qBittorrent to anything that browser runs | Enabling "bypass authentication for localhost" to save a password entry |
| The port-forward hook **returns at once** | gluetun runs the up command synchronously before it starts the port's keep-alive (`portforward/service/start.go`); a ProtonVPN mapping lapses within a minute without one. The retries run detached, writing to gluetun's own stdout, because gluetun also waits for the command's pipes to close. Measured: 82 ms | A hook that waits for qBittorrent can lose the forwarded port it is waiting to set |
| **No seeding by default**: one global share limit, a ratio of `QBITTORRENT_SEED_RATIO`, 0, with the action Stop and both time limits off, converged through qBittorrent's API by `qbittorrent-seeding.sh` | qBittorrent 5.2.3 applies share limits as a torrent finishes and every ten seconds after (`sessionimpl.cpp`, `processTorrentShareLimits`), and every finished torrent has reached a ratio of 0. Stop, because Sonarr 4.0.20 counts a stopped torrent past its limit as done with: it imports by moving and, with Remove Completed on, removes the torrent and its data (`QBittorrent.cs`, `CanMoveFiles`), while its client test refuses Remove outright. The ratio is the only global limit because the \*arrs give a torrent only what its indexer sets and leave the rest to the globals (`QBittorrentProxyV2.cs`, `AddTorrentSeedingFormParameters`), the inactive limit always; at 0, the one field a private indexer needs is its Seed Ratio, which the script checks for in Prowlarr. A force-started torrent ignores every limit, so one seeding fails the check | A global time limit of 0, instead or as well, turns every private indexer that sets only a ratio into a hit-and-run; Remove, or Remove with content, takes the torrent before an \*arr imports it, and Sonarr then refuses the client; a limit set only in qBittorrent's options has nothing to put it back |
| **Profile-aware configs rendered on every `up`** by a one-shot `config-render` | Decluttarr v2.1.0 exits at start when any instance it was given does not answer (`_instances.py`, `wait_and_exit`), so its list must follow `COMPOSE_PROFILES`. The renderer is the gateway's pattern: one list of variables, an unset one fails the render | Listing every app always crash-loops Decluttarr whenever a profile is off |
| Janitorr's **policy lives in the template** | It deletes media; its rules belong in version control. v1.8.0 binds every client's fields even when disabled and refuses unknown `application` keys, so the template carries placeholders for unused clients | Editing the rendered file loses the change at the next `up` |
| **Heal on a host timer**, not a container | Recreating containers needs the Docker API, and a container with the socket is root on the host. The check compares namespace inodes and recreates only stranded members; tested with `docker restart media-gluetun` | An "autoheal" container with the socket; or nothing, and members that stay without a network |
| **Postgres 18** for Jellystat, as the stack's account | The gateway moved to 18 while nothing was deployed; Jellystat 1.1.12 ran against it. The user is named `jfstat` like its database, because Jellystat first connects to a database named after its user | Naming the user differently logs an error at every start |
| **Seerr**, not Jellyseerr; **Bookshelf**, not Readarr; **Profilarr V1** | Jellyseerr's last release was 2.7.3 before the merge into Seerr; Readarr was retired upstream in 2025; Profilarr V2's README calls it a closed beta | Returning to the old images returns to unmaintained code |
| **No Dragonfly** | Dispatcharr's all-in-one image runs its own Redis; the old stack's external one served nothing | Re-adding it is a container whose every client is elsewhere |
| Tdarr's **`ffmpegVersion` unset** | With `6`, as the old stack had it, the image's init apt-installs a jellyfin-ffmpeg6 package downloaded from GitHub at every start, as root (`/etc/cont-init.d/03-setup-ffmpeg`). Unset, it uses the FFmpeg 7 the image carries | Setting it back adds an unpinned download to every start |
| Images from **GHCR**, not `lscr.io` or Docker Hub | `lscr.io` is a redirect in front of GHCR, one more service to be up; Docker Hub limits anonymous pulls. Postgres and Profilarr V1 are published only on Docker Hub | A second registry path fails independently of the first |
| **Jellyfin signs in through Authentik by the SSO plugin**, and devices by Quick Connect | Forward auth reaches browsers only. The plugin takes the Authentik login, with the gateway's second factor, and Quick Connect lets a television or phone app sign in from a session Authentik opened; Seerr signs in through Jellyfin the same way. LDAP, the other option, cannot enrol a second factor, so every bind would need a TOTP code typed after the password, on a television too | Returning to local Jellyfin accounts, or to LDAP without TOTP, makes the household's sign-in the one login in the house without a second factor |
| The plugin is **pinned by SHA-256** and installed from its release, not the catalogue | It runs inside Jellyfin and decides who gets in; the catalogue checks only an MD5 from a manifest the same party publishes. `jellyfin-sso.sh` refuses a download that does not match | Installing from the catalogue takes whatever the manifest says today, and the version then moves by itself |
| `jellyfin-sso.sh` **carries the plugin's links** on every rewrite | The plugin's Add replaces a provider's configuration whole, `CanonicalLinks` included - the map from Authentik accounts to Jellyfin users. Tested: a rotated secret was applied and a seeded link survived | A plain rewrite unlinks every account, and each person then signs in as a stranger |
| One **local Jellyfin administrator**, from the first-run wizard, and no other person's account | Authentik down means no new sign-in; devices already signed in keep playing, and the local administrator is the way in meanwhile. Janitorr's service account is the one other local account, a program's | Local household accounts skip Authentik and its second factor. People join through the gateway's `make invite` instead, whose account is an Authentik one |
| **Jellyfin may reach the Pi's 443**, from its fixed address | The browser carries only the redirect; the code is exchanged server to server, so Jellyfin must reach Authentik. Through Traefik it is then one more LAN client: `chain-internal` routes, which every LAN device reaches, and not `chain-admin`. Tested: its address opened the Pi's 443, a neighbour on `media_direct`, the Pi's 80 and another LAN host did not | Widening the exception to `media_direct` hands the Pi's routes to every direct container |
| **`make sso` waits for Authentik**, up to `SSO_WAIT`, fifteen minutes, and names what stands in the way | This VM is often installed while the gateway is still coming up, and Authentik's first start runs some 780 migrations. One ten-second try failed the step for causes that would have cleared by themselves, and named none. Each attempt is sorted by curl's exit status and the HTTP code: what can clear by itself - a name that does not resolve yet, nothing listening, a certificate not yet issued, 502 to 504, a 404 from Traefik before its route exists or from Authentik before the gateway declares the client - is waited on and reported each minute; what cannot - a 403, an issuer naming another `DOMAIN` - ends the wait at once. Time is wall-clock, and each attempt bounded. `--check`, which `make smoke` runs, asks once. All ten outcomes were reproduced against a stand-in | One try fails installs that were only early. Waiting on a 403 spends fifteen minutes on something only a person can fix |
| **Jellyfin's NVENC settings come from `.env`, set only once the card has done each codec** | Jellyfin takes a codec in its hardware list as one the card decodes. When NVDEC refuses it, the pipeline built on `-hwaccel_output_format cuda` has no way back to the CPU, so every stream in that codec fails. `jellyfin-transcode.sh` runs Jellyfin's own FFmpeg in its container, as its account, the way Jellyfin 10.11.11 builds its commands (`-hwaccel cuda`, `-c:v av1` for AV1, `tonemap_cuda` for HDR). A decode passes only if its frames reach `scale_cuda` in GPU memory, and the probe must end with its sentinel, or a run cut short would pass the codecs it never reached. The names are the ones the transcoding page offers for NVENC in 10.11.11, MPEG-4 Part 2 among them. The defaults are a GTX 1070 Ti's: Pascal has no AV1 and no HEVC range extensions | Ticking codecs in the dashboard, or copying another card's list, breaks playback in whatever the card cannot do, and the next `make reload` puts `.env`'s list back anyway. Trusting the list unproven turns a driver update that took the card into films that fail to play, not a smoke failure |
| **Debian's own NVIDIA driver**, 550 in trixie, on trixie's own kernel | The 580 branch is Pascal's last. NVIDIA's CUDA repository for Debian 13 carries only 590 and later, which does not know the card, and 590 has been reported to leave a GTX 1070 Ti's machine unable to boot. The 550 module does not build against trixie-backports' newer kernels. The toolkit comes from NVIDIA's `libnvidia-container` repository, which carries no drivers | Adding NVIDIA's CUDA repository, or a backports kernel, trades a working card for one that no longer loads |
| **Intro Skipper, pinned by SHA-256 and tied to the Jellyfin pin**, from `scripts/jellyfin-plugins.sh`; no File Transformation plugin | Like the SSO plugin, it runs inside Jellyfin with all of Jellyfin's access, and its catalogue is a manifest carrying an MD5 its publisher also writes, so the release archive is checked against a SHA-256 here. Each build targets one Jellyfin release: 1.10.11.24's `targetAbi` is 10.11.11.0. Jellyfin refuses a build for a newer release, and one for an older line may load and then fail, so validate.sh fails a pin that does not match the Jellyfin image, and check-tags.sh offers only builds that would load. Since Jellyfin 10.10 the plugin writes Jellyfin's own media segments and changes no web page. The File Transformation plugin its README offers would rewrite Jellyfin's web client at run time, in the UI every household member signs in to, for cosmetic extras. Jellyfin writes a manually installed plugin's `meta.json` with `autoUpdate: false`, and the script replaces any other version with the pin. The install routine is the SSO plugin's, moved into `scripts/lib.sh` | Installing from its catalogue takes whatever the manifest says that day; adding its repository lets Jellyfin replace the pin; moving the Jellyfin tag alone leaves the plugin unloaded, with every skip button gone and nothing said outside Jellyfin's log |
| **Decluttarr in test mode, Janitorr in dry-run** until told otherwise | Both delete things. Private-tracker torrents are tagged `Obsolete` rather than removed, and removed only once seeding is done, because an early removal there is a hit-and-run | Starting live removes what nobody has seen it would remove |

---

## 6. Conventions

- **Comments** convey intent; no narration of what a line obviously does.
- **Australian English** in prose.
- **Pins** are exact releases; `make check-tags` reports drift, including
  across tag shapes, and dates candidates so a years-old tag in the same
  shape (linuxserver's `qbittorrent:14.3.9`) is not reported as newer. Holds
  live in `HELD` in `check-tags.sh`, beside the pin and in section 5.
- **Option names** are verified against the pinned release's source, not
  memory. Each row above names the file it came from.
- **Secrets** come from `.env` only, never a stack file or template.
- **Optional services** are Compose profiles, never commented out.
- **Scripts**: `setup.sh` is the install order and the only place it exists;
  a script is either a step, a scheduled unit or listed in `validate.sh`'s
  `outside` array.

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
2. **Tdarr's first registration is its administrator.** With `auth` on,
   registration is open until one account exists (tested: the second attempt
   is refused 403). From the first start until someone registers, anyone who
   reaches the route could claim it; behind `chain-admin` and the gateway's
   peer rule that is the operator, the AdGuard-wizard shape the gateway
   records for itself.
3. **`media_direct` allows any public destination on any port.** Narrowing it
   would break metadata sources and live TV on non-web ports.
4. **Not run here, only read**: images that could not be pulled in the test
   environment - autobrr, Decluttarr, Bookshelf, Janitorr and the LDAP
   outpost. Their options were verified against their source at the pinned
   tags; run `make smoke` after enabling each.
5. **No GPU in the test environment.** The Intel file was resolved by
   Compose, not exercised. `jellyfin-transcode.sh` ran against Jellyfin
   10.11.11 with a stand-in for the card: an `nvidia-smi`, and a wrapper
   around jellyfin-ffmpeg 7.1.4 that answers NVENC and CUDA calls, refusing
   the codecs it is told to as NVDEC and NVENC refuse them. The samples it
   decodes were made by the real FFmpeg, for all twelve names, and the
   tone-mapping filter's options were checked against it. The card's own
   answers are first seen on the VM, by `make transcode` there.
6. **Single sign-on was tested without TLS to Authentik.** The round trip in
   section 8 pointed the plugin at Authentik over plain HTTP inside the test
   network, with the plugin's `DisableHttps`; in the house it reaches
   `https://auth.${DOMAIN}` through Traefik under the gateway's certificate,
   which `jellyfin-sso.sh --check` proves on every smoke run. Seerr's Quick
   Connect sign-in was read in its source at v3.4.1, not run: its image
   could not be pulled here.
7. **Intro Skipper's detection was not run on real episodes**: the test
   library held none. Its install, its load, its scheduled tasks and every
   converge path were.
8. **autobrr's seeding limits are not read.** `qbittorrent-seeding.sh` checks
   each private indexer's Seed Ratio in Prowlarr; a torrent autobrr pushes
   straight to qBittorrent takes its limits from the autobrr action, which
   nothing here reads. Prowlarr's side was tested with its indexers enabled in
   its database, because it tests an indexer on saving and the trackers were
   out of reach.

---

## 8. What was run, and what it showed

A stand-in for the house was built around a test host playing the VM: a
switch in its own network namespace, the Pi, a television and a router on it,
and beyond the router a userspace WireGuard server as the provider, a
resolver at 1.1.1.1 and an address echo at 1.1.1.4. The stack ran from this
repository unchanged except for one override file (plain DNS upstream, a
plain health target, no public-IP lookup), because the stand-in internet has
no DNS over TLS and no Cloudflare.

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
- Dispatcharr's Postgres refused `secret` and accepted the generated password;
  after the post-rules, it and FlareSolverr were refused from `media_apps`.
- A backup, a deleted marker in Sonarr, and a restore brought the marker back
  with every container healthy; the drill refused a corrupted database and a
  tampered archive.
- Tdarr with `auth` on: its internal node was refused 401 until given the
  seeded key, then registered; anonymous calls to its data API got 401; the
  first registration succeeded and a second was refused 403.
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
    which loaded beside it.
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
    ratio of its own, it seeded and the check noted it;
  - Prowlarr's answers for an enabled private indexer failed the check with
    no Seed Ratio and with 0, and passed with 1.0; an enabled public one and
    a disabled private one were passed over. A refused key, and a stopped
    Prowlarr or qBittorrent, each failed with the cause named;
  - Sonarr's client test passed with Stop and refused Remove ("qBittorrent is
    configured to remove torrents when they reach their Share Ratio Limit").
    Its debug log tracked the stopped torrent as `Completed`, free to move
    and remove, under the global 0, and as `Completed (readonly)` under a
    ratio of its own;
  - the `seeding` step ran from `setup.sh` as the operator, and `validate.sh`
    failed seven malformed ratios.
- Mutation tests: deleting the VPN bridge's drop made the smoke test fail, and
  `firewall.sh --check` - which then still passed - was rewritten to compare
  the live table. Twenty-five mutations of the stacks, the firewall template,
  the renderer's variables and `.env` each made `validate.sh` fail; one did so
  with a message naming the network instead of the service, since corrected.
