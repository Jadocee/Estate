# Services

## Every service

| Service | Container | Port | Egress | Sees of DATA_ROOT |
|---|---|---|---|---|
| gluetun | `media-gluetun` | publishes the namespace's ports | the tunnel, and only it | – |
| qBittorrent | `media-qbittorrent` | 8080 | tunnel, bound to `wg0` | `torrents/` |
| Prowlarr | `media-prowlarr` | 9696 | tunnel | – |
| FlareSolverr | `media-flaresolverr` | 8191, loopback only | tunnel | – |
| Sonarr | `media-sonarr` | 8989 | tunnel | all of it, at `/data` |
| Radarr | `media-radarr` | 7878 | tunnel | all of it, at `/data` |
| Lidarr | `media-lidarr` | 8686 | tunnel | all of it, at `/data` |
| Bookshelf | `media-bookshelf` | 8787 | tunnel | all of it, at `/data` |
| Bazarr | `media-bazarr` | 6767 | tunnel | `media/` |
| autobrr | `media-autobrr` | 7474 | tunnel | – |
| Dispatcharr | `media-dispatcharr` | 9191 | tunnel | – |
| Jellyfin | `media-jellyfin` | 8096 | internet only, and Authentik on the Pi's 443 | `media/`, read-only |
| Seerr | `media-seerr` | 5055 | internet only | – |
| Profilarr | `media-profilarr` | 6868 | internet only | – |
| Tdarr | `media-tdarr` | 8265 | internet only | `media/` and `transcode/` |
| Jellystat | `media-jellystat` | 3000 | none | – |
| Unpackerr | `media-unpackerr` | – | none | `torrents/` |
| Decluttarr | `media-decluttarr` | – | none | – |
| Janitorr | `media-janitorr` | – | none | all of it, at `/data` |
| Jellystat's Postgres | `media-jellystat-db` | – | none, `media_db` only | – |
| LDAP outpost, the alternative to SSO | `media-authentik-ldap` | 3389 on `media_apps` | the Pi's 443, nothing else | – |
| config-render | `media-config-render` | – | no network at all | – |

"Tunnel" means gluetun's namespace. "Internet only" means `media_direct`:
anything public, DNS to `DNS_SERVERS`, and no other LAN address. "None" means
`media_ingress` or `media_apps`, from which nothing leaves the VM.

## Reaching one service from another

Every service answers to its own name on `media_apps`, including the ones
inside gluetun's namespace, which gluetun carries as aliases. So
`http://<service>:<port>` works from anywhere in the stack, and is what every
setting below uses unless noted.

| From | To | Address |
|---|---|---|
| any \*arr | qBittorrent | `localhost:8080` - same namespace, no name lookup |
| any \*arr | Jellyfin | `jellyfin:8096` |
| Prowlarr | an \*arr | `http://sonarr:8989`, and Prowlarr itself as `http://prowlarr:9696` |
| Prowlarr | FlareSolverr | `http://localhost:8191` - loopback is the only way in |
| Bazarr | Sonarr, Radarr | `localhost:8989`, `localhost:7878` |
| Seerr | Jellyfin, Sonarr, Radarr | `jellyfin:8096`, `sonarr:8989`, `radarr:7878` |
| Jellystat | Jellyfin | `http://jellyfin:8096` |
| Jellyfin | Authentik, for sign-in | `https://auth.${DOMAIN}/application/o/jellyfin/`, through the Pi |
| Jellyfin | the LDAP outpost, if used instead | `ldap://authentik-ldap:3389` |
| Jellyfin | Dispatcharr's tuner and guide | `http://dispatcharr:9191` |
| Unpackerr, Decluttarr, Janitorr | everything | rendered for you from `config/templates/` |

The rendered configurations list only what their profiles enable: Decluttarr
exits at start if any client it was given does not answer, so its list follows
`COMPOSE_PROFILES` rather than naming everything. Each one's download client
must be called `qBittorrent` in the \*arrs, which Decluttarr checks.

## Notes, service by service

**gluetun.** The WireGuard client and the namespace's firewall. DNS inside the
namespace goes to gluetun's own resolver on 127.0.0.1 and from there over DNS
over TLS through the tunnel; sibling names are answered by Docker's resolver,
which gluetun forwards local names to. Its control server listens on loopback
only, and `config/static/gluetun/auth.toml` grants nothing but the version
route. `config/static/gluetun/post-rules.txt` keeps Dispatcharr's internal
servers and FlareSolverr off `media_apps`.

**Port forwarding.** Mullvad offers none; everything still works, seeding
less. A provider with a static port (AirVPN): set `FIREWALL_VPN_INPUT_PORTS`
and `TORRENT_PORT` to it. A provider with a dynamic one (ProtonVPN, PIA): set
`VPN_PORT_FORWARDING=on`, and gluetun hands each new port to qBittorrent
through `qbittorrent-port.sh` and qBittorrent's API key.

**qBittorrent 5.2.** Answers a login with 204 and no body where earlier
releases said "Ok."; Sonarr 4.0.20's client accepts it (tested). Its API key
(`QBITTORRENT_API_KEY`) opens the API but not the web UI.

**Seeding.** None, by default. `QBITTORRENT_SEED_RATIO=0` gives qBittorrent
one share limit, a ratio of 0, with the action Stop, so each torrent stops the
moment it completes. Sonarr and Radarr then find it complete and past its
limit: they import it by moving the file, a rename on the one filesystem, and,
with Remove Completed on as it is by default, remove the torrent and whatever
is left of it. A ratio of 1 would seed each torrent until it had uploaded its
own size; empty seeds without limit. `make seeding` applies a change and
`make smoke` compares it daily. On a running install, whatever was seeding
stops within ten seconds, and the \*arrs then remove the torrents they
grabbed; the library keeps its hardlinked copies.

- **Private trackers** count seeding against the account, and a torrent that
  stops as it completes is a hit-and-run. Give each private indexer a Seed
  Ratio in Prowlarr (Indexers, edit), and a Seed Time too to stop at whichever
  comes first. Prowlarr syncs both to the \*arrs, which hand them to
  qBittorrent with each torrent, and that torrent seeds to them. A Seed Time
  alone is not enough, since a blank ratio falls back to the global 0, and
  `make seeding` fails while an enabled private indexer has no Seed Ratio.
  autobrr, which pushes straight to qBittorrent, sets the same in each
  action's Limits.
- **A force-started torrent** ignores every share limit. Keep the \*arrs'
  qBittorrent client at Initial State "Started"; the check fails while one
  seeds.
- **The time limits stay off**, and are switched off again if set in
  qBittorrent's options. The \*arrs pass only what an indexer sets, and never
  the inactive-seeding limit, so a global time limit would cut a private
  tracker's seeding short whatever its indexer says.
- Uploading while a torrent downloads is how BitTorrent trades pieces, not
  seeding; capping it would slow every download.

**Bookshelf** is the maintained fork of Readarr, which was retired upstream in
2025. It still reports itself as Readarr, which is what Decluttarr and
Unpackerr expect.

**Seerr** replaced Jellyseerr when Overseerr and Jellyseerr merged; a
Jellyseerr configuration directory migrates in place.

**Profilarr** is pinned at V1. V2 is published, and its own README calls it a
closed beta not ready for production.

**Tdarr** runs with its own authentication on (`auth`), which it ships
without; its internal node presents `TDARR_API_KEY`, which the server is seeded
with, or the server refuses it. The first account registered in the UI is its
administrator. It uses the FFmpeg 7 its image carries. The old stack's
`ffmpegVersion=6` made the container download and apt-install another FFmpeg
from GitHub on every start.

**Janitorr** deletes media. Its policy is `config/templates/janitorr/`, in this
repository, where a change is versioned; it runs in dry-run mode until
`JANITORR_DRY_RUN=false`.

**Invitations** are the gateway's, not a service here. Its `make invite`
prints a link that works once and expires; the person who opens it chooses a
username and password, enrols a second factor, and becomes an Authentik
account in `jellyfin-users`, which Jellyfin's sign-in admits and nothing
else does. The link opens on the LAN or over WireGuard only, since nothing
here is public. Wizarr, which did this before, made local Jellyfin accounts
with passwords of their own, outside Authentik and its second factor, and is
gone.

**Jellyfin's single sign-on** is the SSO plugin, installed and configured by
`scripts/jellyfin-sso.sh` (`make sso`, and the `sso` step of `make setup` and
`make reload`). It pins release 4.0.0.4 by SHA-256, points the plugin at
Authentik's `jellyfin` provider, maps `JELLYFIN_SSO_USER_GROUP` and
`JELLYFIN_SSO_ADMIN_GROUP` from the `groups` claim, and adds "Sign in with
Authentik" to the login page. The provider's settings are the script's: change
them in `.env`, not on the plugin's page, where a rewrite would undo them. A
rewrite carries the plugin's links from Authentik accounts to Jellyfin users
with it, because the plugin replaces a provider's configuration whole. Browsers sign in through
Authentik; television and phone apps by Quick Connect, approved from a signed-in
browser; Seerr through Jellyfin, by the same Quick Connect.

**Intro Skipper** is the other pinned plugin, installed by
`scripts/jellyfin-plugins.sh` (`make plugins`, and the `plugins` step of
`make setup` and `make reload`). It pins release 1.10.11.24, the build for
Jellyfin 10.11.11, by SHA-256. It finds each episode's intro, recap, preview
and credits by their audio, which it fingerprints with the Chromaprint in
Jellyfin's FFmpeg, and by chapter names and black frames.

- **When it runs.** It analyses an episode as soon as it is added. Its
  *Detect and Analyze Media Segments* task, under Dashboard > Scheduled
  Tasks, catches up on the rest every night at midnight, two files at a
  time and at below-normal priority.
- **What viewers see.** It records what it finds as Jellyfin's own media
  segments, and since Jellyfin 10.10 it changes nothing in Jellyfin's web
  pages. Each device skips, or offers a skip button, as its **Settings >
  Playback > Media Segment Actions** say. The default is *Ask to Skip* for
  intros and credits; it is kept per device.
- **Leaving a library out.** Untick Intro Skipper under the library's
  **Media segment providers**.
- **Removing it.** `JELLYFIN_INTRO_SKIPPER=false`, then `make plugins`.

**The LDAP outpost** is the alternative: Jellyfin household accounts from the
Authentik on the Pi, checked by password. Create an LDAP provider and outpost
in Authentik, put the outpost's token in `AUTHENTIK_LDAP_TOKEN`, enable
`ldap`, and point Jellyfin's LDAP plugin at `authentik-ldap:3389`. LDAP is
checked by Jellyfin, server-side, so a television app types the same password
as a browser. With the gateway requiring a second factor, a bind cannot enrol
one, so every user must already hold TOTP and type the code after the password
(`password;123456`) - on a television too. That is why single sign-on, with
Quick Connect, is the chosen path.
