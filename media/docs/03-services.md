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
| Jellyfin | `media-jellyfin` | 8096 | internet only | `media/`, read-only |
| Seerr | `media-seerr` | 5055 | internet only | – |
| Profilarr | `media-profilarr` | 6868 | internet only | – |
| Tdarr | `media-tdarr` | 8265 | internet only | `media/` and `transcode/` |
| Jellystat | `media-jellystat` | 3000 | none | – |
| Wizarr | `media-wizarr` | 5690 | none | – |
| Unpackerr | `media-unpackerr` | – | none | `torrents/` |
| Decluttarr | `media-decluttarr` | – | none | – |
| Janitorr | `media-janitorr` | – | none | all of it, at `/data` |
| Jellystat's Postgres | `media-jellystat-db` | – | none, `media_db` only | – |
| LDAP outpost | `media-authentik-ldap` | 3389 on `media_apps` | the Pi's 443, nothing else | – |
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
| Wizarr | Jellyfin | `http://jellyfin:8096` |
| Jellyfin | the LDAP outpost | `ldap://authentik-ldap:3389` |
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

**Wizarr** can only invite people who can already reach the house: Jellyfin is
not public (the gateway decided that), so an invitation is useful on the LAN or
over WireGuard.

**The LDAP outpost** gives Jellyfin household accounts from the Authentik on
the Pi. Create an LDAP provider and outpost in Authentik, put the outpost's
token in `AUTHENTIK_LDAP_TOKEN`, enable `ldap`, and point Jellyfin's LDAP
plugin at `authentik-ldap:3389`. LDAP is checked by Jellyfin, server-side, so a
television app logs in with the same password as a browser - which neither
forward auth nor OIDC can offer it.
