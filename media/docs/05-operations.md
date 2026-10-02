# Operations

## Updating

Every image is pinned to an exact release. `make check-tags` asks each
registry what is newer and changes nothing; a pin moves by editing its stack
file, reading the release notes first when the leading version changes (marked
`!`), and recording anything surprising in AGENTS.md. Then:

```bash
make update        # validate, pull, recreate what changed
make smoke
```

linuxserver rebuilds a release tag weekly with its base image's security
fixes, so `make update` also brings those in without a version change. Three
pins are held on purpose, each with its reason in `scripts/check-tags.sh`:
Postgres (a major is a migration once there is data), Profilarr (V2 is a
closed beta) and the LDAP outpost (it moves with the gateway's `AUTHENTIK_TAG`).

One pin is not an image: Jellyfin's SSO plugin, whose version and SHA-256 sit
together in `scripts/jellyfin-sso.sh`. `make check-tags` reports a newer
release built for the pinned Jellyfin. To move it, read its changelog, set
`SSO_VERSION`, download the release and set `SSO_SHA256` to its `sha256sum`,
then `make sso`: the script refuses a download that does not match, installs
the new version, removes the old one and restarts Jellyfin once. A Jellyfin
major needs a plugin built for it first, which is why `check-tags` compares
only releases with the pinned Jellyfin's ABI.

## Backups

`media-backup.timer` runs `scripts/backup.sh` nightly at about 03:15:

- every SQLite database under `CONFIG_ROOT`, found by its header rather than a
  list, copied through SQLite's online backup API and checked with
  `quick_check` - a database file copied while it is written can restore to
  something that does not open, or opens and is wrong;
- Jellystat's and Dispatcharr's Postgres, through `pg_dump`;
- the rest of `CONFIG_ROOT` as files, leaving out caches, logs, transcodes,
  the live database files and `rendered/`, which every `up` writes again;
- `.env` encrypted to `BACKUP_AGE_RECIPIENT`, or only its variable names when
  there is none - an archive is a weaker place for the stack's credentials
  than the VM;
- a `MANIFEST` of checksums over all of it.

It keeps the newest `BACKUP_KEEP` archives in `BACKUP_DEST`. The library is not
backed up here; docs/01-proxmox.md section 4 covers rebuilding the VM from
the archive.

`media-drill.timer` runs `restore.sh --drill` weekly: it unpacks the newest
archive into a scratch directory, verifies every checksum, runs
`integrity_check` on every database, and has `pg_restore` read every dump. It
touches nothing live, which is why it can run unattended. Both refuse a
corrupted database and a tampered archive; that was tested.

To restore:

```bash
make restore ARCHIVE=/srv/backup/media/media-20260927-031500.tar.gz
```

It stops the stack, moves `CONFIG_ROOT` aside rather than deleting it, unpacks
the archive, reloads the Postgres dumps into fresh servers and starts
everything again. The drill runs first; a restore of an archive that fails it
does not begin.

## The namespace repair

When Docker restarts gluetun - a crash, a daemon restart - gluetun gets a new
network namespace and its members are left in the old one, with no interfaces
at all. They fail closed; they also stay broken. `media-heal.timer` runs
`scripts/heal.sh` every two minutes, compares each member's namespace with
gluetun's by inode, and recreates only the stranded ones. Compose's own
`depends_on: restart: true` covers the case where Compose recreates gluetun.

## When something is wrong

| Symptom | Likely cause |
|---|---|
| Every namespace member unreachable after gluetun restarted | They hold the old namespace. `make heal`, or wait two minutes for the timer |
| gluetun never becomes healthy; its log shows handshake or i/o timeouts | The tunnel's port is not `VPN_ENDPOINT_PORT`, so the VM drops it: `sudo nft list chain inet media forward` shows the "nothing else leaves the VPN bridge" counter rising. Or the provider rejected the key or address |
| gluetun healthy, but nothing resolves in the namespace | The DNS-over-TLS upstream is unreachable through the provider; gluetun's log names it |
| A LAN host other than the Pi reaches a UI directly | `table inet media` is not loaded: `make firewall-check`, then `make firewall` |
| Imports take as long as the download, and the disk fills twice | `torrents/` and `media/` are on different filesystems, or an \*arr sees them through two mounts. `host-prep.sh` refuses the first and `validate.sh` the second |
| An \*arr's UI asks for a login after Authentik | Intended: Authentik authenticates the route, the app authenticates its user, because everything on the Pi reaches the VM as the Pi does |
| "Sign in with Authentik" returns to Jellyfin with an error | The provider's redirect URI is not exactly `https://media.${DOMAIN}/sso/OID/redirect/authentik`, or its slug is not `jellyfin`; `sudo ./scripts/jellyfin-sso.sh --check` says which half fails |
| Authentik signs someone in but Jellyfin refuses them | They are in neither `JELLYFIN_SSO_USER_GROUP` nor `JELLYFIN_SSO_ADMIN_GROUP` in Authentik |
| `make sso` says Jellyfin cannot read Authentik's discovery document | The line names which: `auth.${DOMAIN}` does not resolve (`DNS_SERVERS`, or AdGuard's rewrite on the Pi); nothing accepts a connection (the gateway is down, or the firewall's exception for `172.30.1.96` is not loaded: `make firewall-check`); the certificate is not trusted yet; the gateway answers 502 to 504 while Authentik starts; 404, no route yet, or Authentik without the `jellyfin` application, which the gateway's `make reload` declares; 403, the gateway refusing this VM's address; or an issuer naming another `DOMAIN` |
| Nobody new can sign in to Jellyfin, but devices already signed in play on | Authentik is down. Sign in as the local administrator from the first-run wizard until it is back |
| A torrent seeds on after it completes | It was force-started, which no share limit stops, and `make smoke` names it: stop it, and keep the \*arrs' qBittorrent client at Initial State "Started". Otherwise it seeds to limits of its own, its indexer's Seed Ratio or its category's, which the smoke test notes |
| A private tracker reports a hit-and-run | Its indexer in Prowlarr has no Seed Ratio, so its torrents stopped as they completed; `make seeding` names each one. A torrent autobrr pushes straight to qBittorrent takes its limits from that action's Limits instead |
| Finished torrents stay in qBittorrent, stopped | The \*arr has not imported them, and Activity, Queue says why; or its download client has Remove Completed off |
| Decluttarr restarts every few seconds | A client it was given does not answer, or an \*arr names its download client something other than `qBittorrent` |
| `config-render` exited 1 | A template needs a token that is empty - usually Janitorr's. `docker compose logs config-render` names it |
| A container cannot write `/config` | Its tree belongs to another account, typically after a migration: `sudo chown -R PUID:PGID` that directory |
| Jellyfin shows every client as the Pi | `network.xml` lost the Pi from Known Proxies: Dashboard, Networking |
| Jellyfin or Seerr cannot fetch metadata | `media_direct` resolves only through `DNS_SERVERS`; check that AdGuard answers there |
| Tdarr downloads FFmpeg at every start | `ffmpegVersion` is set; leave it unset for the image's own FFmpeg 7 |
| No skip button on an episode | Intro Skipper has not analysed it yet: episodes are analysed as they arrive, and the rest nightly by Dashboard > Scheduled Tasks > *Detect and Analyze Media Segments*. Otherwise this device's Settings > Playback > Media Segment Actions say *None*, or the library's Media segment providers leave Intro Skipper unticked |
| Intro Skipper's task fails at once, or Jellyfin no longer lists the plugin after an update | Its build does not match Jellyfin's. `make validate` fails a pin that does not; `make check-tags` names the build for the new Jellyfin, and its version and SHA-256 move together in `scripts/jellyfin-plugins.sh`. A missing Chromaprint in Jellyfin's FFmpeg also stops the task, and `make plugins` checks for it |
| Films play until Jellyfin transcodes them, and `make smoke` fails the NVIDIA card | A kernel or driver update left the card without its module: `dkms status` says whether it was built for the running kernel, and `make transcode` what the card still does. docs/01-proxmox.md, section 3, has the rest |
| `docker compose up` fails: `could not select device driver "nvidia"` | Docker has not picked up the NVIDIA Container Toolkit: `sudo systemctl restart docker` |
| Containers lose all networking after firewall work | Something flushed the whole ruleset, Docker's tables with it. `systemctl restart docker`. `firewall.sh` never does that, and its drop-in stops `systemctl restart nftables` doing it |

## Migrating from the old stack

The old `compose.yml` (in this repository's history, before commit `826935d`)
kept each app's state in `/srv/docker/data/media/<app>/config` and mounted
`/mnt/hdd1/media` at `/data` for the \*arrs and at `/media` for Jellyfin.

1. **Stop the old stack**, and back up both trees.
2. **Library.** Mount the old disk at `DATA_ROOT`, without formatting it
   (docs/01-proxmox.md, 2a), and
   move its contents into `torrents/` and `media/`. On one filesystem, `mv`
   is instant. Then `sudo chown -R PUID:PGID` the tree, or set `PUID` and
   `PGID` to the old owner's IDs.
3. **State.** Copy each app's old `config` directory to `CONFIG_ROOT/<app>`:
   `sonarr`, `radarr`, `lidarr`, `prowlarr`, `bazarr`, `jellyfin`, `autobrr`,
   `profilarr`, `tdarr`, `dispatcharr`; the old `readarr` to
   `bookshelf`; the old `jellyseerr` to `seerr`, which migrates it in place.
   `chown` each to the stack's account.
4. **Secrets.** Leave the \*arr keys empty in `.env`: the `env` step adopts
   each one from its `config.xml`, so every consumer configured with the old
   keys keeps working. Put qBittorrent's existing account into
   `QBITTORRENT_USER` and `QBITTORRENT_PASSWORD`, then
   `sudo ./scripts/seed.sh --converge` with it stopped, which adds the API key.
5. **Paths.** In each \*arr, move the root folders to `/data/media/...`
   (Mass Editor, and "No, I'll move the files myself") and the download
   client's category paths to `/data/torrents/...`. In qBittorrent, point
   existing torrents at their new location. In Jellyfin, replace each
   library's `/media/...` folder with `/data/media/...`; watched state is kept
   by provider ID for matched items, so back up first all the same.
6. **Jellystat.** Dump the old database (`jfstat`, owned by `jfstat_admin`)
   and load it into the new one: `pg_restore --no-owner -U jfstat -d jfstat`
   inside `media-jellystat-db`.
7. `make setup`, then `make smoke`.

Two things from the old stack are gone on purpose: Dragonfly, because
Dispatcharr's all-in-one image runs its own Redis; and Wizarr, whose
invitations made local Jellyfin accounts outside Authentik. The gateway's
`make invite` replaces it, and the old `wizarr` directory is not copied.
The accounts it made are local, with no second factor: once their owners
can sign in through Authentik, delete them in Jellyfin's Dashboard, Users.
