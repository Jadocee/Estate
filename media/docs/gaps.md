# 7. Known gaps

Moved from AGENTS.md on 2026-11-06, unchanged, so that the briefing can be
read whole before any change. An item keeps its number, so a reference such
as "section 7, item 17" reads here. A gap closes here, struck through, with
what closed it. A new one takes the next number. Section numbers are the
briefing's: section 5 docs/decisions.md, section 7 docs/gaps.md and section
8 docs/records.md. The rest are AGENTS.md's.

1. ~~**Loopback inside the namespace is shared.** Every member reaches every
   other member's loopback listeners. One gluetun per trust group would
   close it, at a tunnel each.~~ **Closed by decision**: see section 5, the
   row on one commercial tunnel. Kept on 2026-11-30: a tunnel per trust
   group costs a connection each from the provider, and the namespace's
   members are the stack's own.
2. ~~**Tdarr's first registration is its administrator.** With `auth` on,
   registration is open until one account exists (tested: the second attempt
   is refused 403). From the first start until someone registers, anyone who
   reaches the route could claim it. Behind `chain-admin` and the gateway's
   peer rule that is the operator, the AdGuard-wizard shape the gateway
   records for itself.~~ **Closed**: Tdarr since 2.94.03, given
   `seededApiKey` and no account, makes `admin` as it starts, with that key
   as its password, so registration is refused from the first start
   (section 5). 3.01.00, rewritten in Rust, does so as 2.95.01 did. An
   install that already has an account keeps it, and gets no `admin`.
3. ~~**`media_direct` allows any public destination on any port.** Narrowing
   it would break metadata sources and live TV on non-web ports.~~ **Closed
   by decision**: see section 5, the row on five networks and four egress
   classes. Kept on 2026-11-30: metadata sources and live TV use ports
   beyond the web's.
4. ~~**Not run here, only read**: Decluttarr, Bookshelf and Janitorr, images
   that could not be pulled in the test environment, and autobrr until
   v1.91.0, which pulled and ran on 2026-11-19 (section 8). Their options were
   verified against their source at the pinned tags. Run `make smoke` after
   enabling each. autobrr's API was run from its v1.89.0 source instead, for
   the seeding check, and Decluttarr v2.2.0 built from its tag, as the stack
   runs it (section 8). The reading missed that Decluttarr v2.1.0 writes a
   file of its own: its log, `./logs/logs.txt` under its working directory,
   `/app`, made and opened as it starts (`src/settings/_constants.py`,
   `Paths`, `src/utils/log_setup.py`, `configure_logging`). Read-only and as
   `PUID`, it stopped at every start, so the default profiles never got past
   the stack step. `CONFIG_ROOT/decluttarr/logs` is bound there now. Those two
   calls were run on the image's base, as the stack runs it (section 8). The
   image itself was not. It missed, too, where Janitorr v1.8.0 reads its
   configuration. Its image has no working directory, nor has its base,
   `eclipse-temurin:24-jre-noble`, so Spring's `./config/` is `/config/`, and
   Jib's `jvmFlags` add `/config/application.yaml` and
   `/workspace/application.y[a]ml` alone (`build.gradle.kts`). The render
   bound at `/workspace/config` was never read: Janitorr would have run on its
   defaults, with no client set and `dryRun` false
   (`ApplicationProperties.kt`), whatever `JANITORR_DRY_RUN` said, and its
   healthcheck passed all the same, the defaults serving 8081 too. The render
   is bound over `/workspace` now. Read, not run (section 8). Nor have
   Jellystat and Profilarr run without `NET_RAW`, or Jellystat's Postgres with
   every capability dropped (section 5): GHCR's blob host was out of reach,
   and Docker Hub refused the pulls with 429. Dropping `NET_RAW` takes away
   raw and packet sockets alone, which none of them is known to open, and a
   process run as `PUID` holds no capability to lose. `make smoke` after
   enabling each is the proof. Dispatcharr 0.31.0 to 0.33.0, and Tdarr 2.95.01
   and 3.01.00, have since run without it, from Docker Hub's copies under
   GHCR's digests (section 8).~~
   **Closed**: each image named here ran on 2026-11-30 from its
   registry, GHCR's blobs reachable at last, with the stack's flags and
   the fixture's renders (docs/records.md, its record of that day).
   Decluttarr v2.2.0 ran as `PUID`, read-only, holding no capability,
   wrote its log into the bound `logs`, and reached for the instances its
   render names, at qBittorrent's 8080 and the \*arrs' ports. Bookshelf was
   healthy in 4 seconds by the stack's check, the app as `PUID` with no
   capability, its API answering 200 with the key and 401 without.
   Janitorr v1.8.0 read the render bound over `/workspace`: it served on
   the render's port, 8978, and called exactly the clients the render
   enables, healthy in 4 seconds against stand-ins for them, as `PUID`.
   Jellystat 1.1.12 without `NET_RAW` made its 19 tables in its Postgres,
   which ran as `PUID` with every capability dropped. Not run: any of them
   against a real \*arr, Jellyfin or Seerr, which `make smoke` proves on
   the VM.

5. **No GPU in the test environment.** The Intel file was resolved by
   Compose, and is rendered by `tools/quadlet.py` since 2026-11-27, not
   exercised. Nor has the NVIDIA card's CDI spec, which the host step has
   `nvidia-ctk` write, met a card: Podman's refusal without one was seen
   (docs/05-operations.md). `jellyfin-transcode.sh` ran against Jellyfin
   10.11.11, and against 12.2 for the GTX 1070 Ti's lists, with a stand-in
   for the card: an `nvidia-smi`, and a wrapper around jellyfin-ffmpeg 7.1.4,
   8.1.3 on 12.2, that answers NVENC and CUDA calls, refusing
   the codecs it is told to as NVDEC and NVENC refuse them. The samples it
   decodes were made by the real FFmpeg, for all twelve names, and the
   tone-mapping filter's options were checked against it. The card's own
   answers are first seen on the VM, by `make transcode` there.
6. **Single sign-on was tested without TLS to Authentik.** The round trip in
   section 8 pointed the plugin at Authentik over plain HTTP inside the test
   network, with the plugin's `DisableHttps`. In the house it reaches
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
   shared at one offset among sounds of their own (section 8). Real
   episodes, and their credits, recaps and previews, still were not.
8. ~~**autobrr's seeding limits are not read.** `qbittorrent-seeding.sh`
   checks each private indexer's Seed Ratio in Prowlarr. A torrent autobrr
   pushes straight to qBittorrent takes its limits from the autobrr action,
   which nothing here reads.~~ **Closed**: `autobrr_limits` in
   `qbittorrent-seeding.sh` reads every enabled autobrr action through
   `AUTOBRR_API_KEY` and fails one that would stop a private tracker's
   torrent short of the Seed Ratio or Seed Time Prowlarr gives the same
   tracker, by its own limits or its category's (section 5).
   Prowlarr's side was tested with its indexers enabled in its database,
   because it tests an indexer on saving and the trackers were out of reach.
   autobrr's against v1.89.0 built from its tag, since its image would not
   pull (section 8).
9. ~~**autobrr's actions that hand a release to an \*arr are noted, not
   judged.** autobrr names the release's indexer by its External Identifier
   (`internal/action/run_sonarr.go`), and Sonarr 4.0.20 looks for an indexer
   of that name (`ReleasePushController.cs`, `ResolveIndexer`). Finding
   none, it hands qBittorrent no seed configuration
   (`SeedConfigProvider.cs`), and the torrent takes qBittorrent's limit, 0
   by default. Prowlarr names the indexers it syncs `<name> (Prowlarr)`
   (`Applications/Sonarr/Sonarr.cs`). Radarr and Lidarr were not read, and
   are presumed the same. Judging these would mean reading each \*arr's
   indexers and its client's category. `qbittorrent-seeding.sh` names such
   an action for a private tracker in a note instead.~~ **Closed by
   decision**: see section 5, the row on judging seeding.
10. ~~**An account single sign-on made has no password of its own until the
    next `make sso`**, which gives it a random one (`jellyfin-sso.sh`,
    `seal`). Saved meanwhile on its user page in Jellyfin's dashboard, a
    rename included, it takes Jellyfin's default provider back and with it
    an empty password, until `make sso`, its next sign-in through Authentik,
    or the daily smoke test, which fails it. `--check` reads the missing
    password from Jellyfin's database and does not fail it: marked, the
    account refuses every password. Only a converge, which writes, gives it
    one, through Jellyfin's own provider, and for that moment, once per
    account, an account without one takes an empty password. A run cut short
    between the two writes leaves the account with Jellyfin's provider: the
    next `--check` fails it if it has no password or an `sso-` name, and
    passes one with a password and another name, as it passes the
    administrator.~~ **Closed by decision**: see section 5, the row on
    Jellyfin's sign-in through Authentik by the SSO plugin. Kept on
    2026-11-30: the window is an administrator saving a new account's page
    before the next `make sso`, and the daily smoke test fails it.
11. ~~**The rendered YAML is parsed only where `yq` is installed**, and the
    install in docs/02-install.md does not install it. Without it,
    `validate.sh` notes that Decluttarr's and Janitorr's rendered
    configurations were not parsed, and each app then finds a mistake in
    them at its start. Whether Debian 13's `yq` package parses as the check
    expects was not verified here: its package pages were out of reach.~~
    **Closed**: `validate.sh` parses them with PyYAML, and refuses a key
    given twice, as Janitorr does. docs/01-proxmox.md and docs/02-install.md
    install PyYAML, as `python3-yaml`, before `setup.sh` first runs the
    check. On twenty files, nothing either app's own loader refused passed
    the check but a mapping nested past SnakeYAML's 50 levels (section 8).
    Where PyYAML is missing, `yq` parses them as before, and the check
    notes that no key given twice was looked for. With neither, it notes
    that nothing was parsed, as it notes a missing `nft`, and names the
    package. Debian's `yq` parses with PyYAML itself: 3.1.0-3, which
    Ubuntu 24.04 carries from Debian, depends on `python3-yaml`. trixie's
    was not read. Nor was Debian 13's `python3-yaml` run: PyYAML 6.0.2,
    the version it is understood to package, ran from PyPI.
12. ~~**Dispatcharr's recordings are on the SSD, and in no backup.**
    Dispatcharr v0.33.0 records to `/data/recordings`, fixed
    (`apps/channels/tasks.py`), which is
    `CONFIG_ROOT/dispatcharr/recordings` on the 64 GiB OS disk. `backup.sh`
    leaves them out as media, too large to copy nightly and growing while a
    recording runs, so a lost SSD loses them, and a long recording can fill
    that disk. A restore moves them aside with the rest of `CONFIG_ROOT` and
    brings none back: removing that tree removes them, unless they are moved
    back first, as docs/05-operations.md, Backups, gives. Moving them to the
    HDD would give Dispatcharr a mount of `DATA_ROOT`, a decision of its own
    beside the one-`/data`-tree row (section 5).~~ **Closed**: from
    2026-11-30 Dispatcharr mounts `DATA_ROOT/recordings` at
    `/data/recordings`, its only mount of `DATA_ROOT`, so recordings fill
    the HDD, not the OS disk, and a restore of `CONFIG_ROOT` leaves them
    where they are (section 5, the row on Dispatcharr's recordings). They
    are in no backup, as the library is in none. `host-prep.sh` makes the
    directory, and `validate.sh` fails Dispatcharr without that mount or
    with any other of `DATA_ROOT`.
13. ~~**A backup, a drill or a restore killed outright leaves its working
    files.** A run ended by SIGKILL or a power cut runs no trap, so a backup's
    `.staging-*` directory, a copy of `CONFIG_ROOT`, and its
    `media-*.tar.gz.partial`, and a drill's or a restore's `.unpack-*`, a
    whole archive unpacked, every app's keys and dumps included, stay in
    `BACKUP_DEST`, and no later run removes them. Each takes room every later
    night needs. In `/tmp` the next boot would clear an `.unpack-*`, but an
    archive can outgrow `/tmp` (section 5, the one-HDD row). Sweeping them at
    the start would need a lock, as the gateway's `backup.sh` takes, so that
    one run cannot remove another's work, and would cover `.unpack-*` as well.
    Neither `backup.sh` nor `restore.sh` here takes one.~~ **Closed**:
    `backup.sh`, the drill and `restore.sh` take one lock,
    `/run/selfhost-media/backup.lock`, before any working file is made, and
    with it held remove what a run killed outright left in `BACKUP_DEST`, by
    name and a link as a link, naming each (`backup_lock` in
    `scripts/lib.sh`). A backup and a drill wait for it, and a restore
    refuses (section 5). Run on scratch trees with a stand-in for `docker`,
    on this host and in Debian 13's userland. The timers were not run under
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
    printed "could not query" for both plugins. Each fails closed. The pin
    moves once both scripts read that shape and it is decided which tag to
    pin: a `-ls<N>` tag holds one build, so `make update` would no longer
    bring linuxserver's weekly rebuilds in.~~ **Closed**: Jellyfin is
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
    (`TimeoutStartSec=0` in `contrib/init/systemd/docker.service`, the
    docker-ce package's unit was not read), holds the backup behind `After=`
    for as long.~~ **Closed**: `alert.sh` reads how the unit's newest start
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
    Intro Skipper's directories to their pins on every run. A third,
    installed from Jellyfin's catalogue by an administrator or written
    there by a compromised Jellyfin, is reported by nothing here. Judging
    it would mean a list of the directories allowed, kept beside both
    scripts' pins.~~ **Closed**: `jellyfin-plugins.sh` judges every entry
    there, in a converge and in `--check`, which `make smoke` runs daily:
    only the pins in force, each a directory, Jellyfin's marker and
    `configurations`, with no assembly or link in it, may be there, and
    anything else is named and left where it is (section 5). It reads the
    SSO plugin's version from `jellyfin-sso.sh`, and setup's `plugins`
    step now follows `sso`. Run on 12.2 with each kind of entry planted as
    Jellyfin's account (section 8). An old version planted while its pin
    is missing is named by `--check`, but a converge that installs the pin
    removes it first, as it removes every other version of that plugin.
17. ~~**Homarr's image was not run here.** GHCR's blob host refused the pull,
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
    stand-in discovery document in place of Authentik. v2.3.0's sign-in,
    session and integration runs were not repeated on it. The real image's
    own packaging is still first run by `make reload` and `make smoke` on
    the VM. v2.6.0's stand-in, built the same way from its tag, a25fadb18,
    on 2026-10-17, bootstrapped, converged, held drift, drew both boards and
    took over a v2.4.0 stand-in's database (section 8). Its `nginx -t` at
    start, new in `run.sh`, passed as `PUID` with Debian's nginx, not
    Alpine's. v2.7.0, pinned on 2026-10-22, and v2.8.2, pinned on
    2026-10-23, have not run even as stand-ins: a build needs more disk than
    the test host had to spare, and their changes were read alone (section
    8).~~
    **Closed**: v2.15.0 as `images/homarr` builds it from the real image
    ran on 2026-11-30 with the stack's flags. The real image is Debian 13's
    now, not Alpine's: nginx 1.30.7, and Redis 8.8.4 of its own build.
    Its entrypoint dropped every process to `PUID` with no capability
    left, `/appdata` stayed `PUID`'s, and the stack's healthcheck passed in
    2 seconds. Redis kept protected mode on: another container on its
    network was answered `DENIED`, and only loopback `PONG`. Each
    `extra_hosts` name resolved to its pin, Homarr's DNS cache off. On a
    one-off with credentials on, as `homarr.sh` runs it, an account made
    through the onboarding API, then `reset-password` as `PUID` gave a
    password that signed in, where the first one no longer did, and the
    service then came up healthy on the same data (docs/records.md, its
    record of that day).

18. **Sign-in has not run through the Pi itself.** It ran against
    Authentik 2026.8.3 with the gateway's blueprints, its embedded outpost
    and Traefik v3.7.13 serving the gateway's rendered routes and
    middlewares (section 8), but under a test CA in place of Let's
    Encrypt's wildcard, on one Docker bridge standing for both the LAN and
    `media_ingress`, with CrowdSec's plugin a no-op, without this VM's
    firewall in the path, and with Seerr and Jellyfin as stand-ins behind
    their routes. WireGuard was not in it.
19. ~~**Homarr answers its neighbours around nginx, and around forward
    auth.** Next.js on 3000 and the websocket server on 3001 listen on every
    interface, so every container on `media_ingress` and `media_apps`
    reaches them without nginx. Redis on 6379 relies on protected mode to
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
    query does. Read and not run. v2.8.2 adds none. Any uploaded image is
    served to them too, by its ID, with no session: here only the header
    image, the household's banner, which hides nothing (section 5, from
    2026-10-11).~~ **Closed by decision**: see section 5, the row on what
    Homarr answers its own networks.
20. ~~**The converge key is an administrator's credential that never meets
    Authentik.** `HOMARR_API_KEY` opens Homarr's whole API to anything that
    reaches port 7575: the VM itself, and anything on the Pi. It lives in
    `.env` alone.~~ **Closed by decision**: see section 5, the row on what
    Homarr answers its own networks.
21. ~~**A member taken out of a group keeps its boards until their next
    sign-in.** Homarr reads the groups claim at sign-in only, and its
    sessions last 12 hours (`AUTH_SESSION_EXPIRY_TIME`), renewed silently
    while Authentik's session lives. An API key would outlast both, with the
    groups Homarr last read, and Homarr's MCP endpoints make one from any
    session that reaches them and consents on Homarr's page, so the gateway
    refuses those endpoints, and any request carrying a key, at
    `mediahub.${DOMAIN}` (its AGENTS.md section 5). `homarr.sh --check`
    names any key but `HOMARR_API_KEY`'s, and a converge removes it.~~
    **Closed by decision**: see section 5, the row on what Homarr answers
    its own networks.
22. ~~**What a board shows reaches everyone who views it.** The calendar
    shows every media user what Sonarr and Radarr monitor, and any signed-in
    user can list every app with its link and the internal address Homarr
    pings (`app.selectable`, `packages/api/src/router/app.ts`), the admin
    apps' included. The cost summary shows every media user what the
    household spends on the server, line by line, and Homarr adds a "words ·
    characters" count under it that no option hides (`notebook/display.ts`
    L12).~~ **Closed by decision**: see section 5, the row on what Homarr
    answers its own networks.
23. ~~**The bootstrap's one-off answers its networks for its minute.** It
    runs with `credentials` on and publishes nothing, but a container on
    `media_ingress` or `media_apps` could reach its sign-in form while it
    runs, about 13 seconds here.~~ **Closed by decision**: see section 5,
    the row on what Homarr answers its own networks.
24. ~~**An icon the image lacks draws nothing.** From 2026-11-03 Homarr's
    addresses for jsDelivr point at its own origin, and only the icons its
    boards and their pages showed are served (section 5): an integration the
    boards do not use, or an icon repository's picture, in the admin pages,
    answers 404 and draws an empty box. A browser that cached Homarr's
    scripts before the change, which Next marks immutable under the same
    names, empties its cache of Homarr on its first page from the image of
    2026-11-03: Homarr's nginx sends `Clear-Site-Data: "cache"` with a page
    while the browser lacks the cookie `homarr_cache` of that date, and the
    cookie with it (`images/homarr/clear-site-data.*.conf`). A browser that
    keeps no cookie is cleared at each page. A later change that again
    alters scripts under their names moves the date, in both places, to ask
    every browser once more.~~ **Closed by decision**: see section 5, the
    row on Homarr rebuilt without jsDelivr. Kept on 2026-11-30: an icon no
    board uses draws an empty box in the admin pages, the price of asking
    jsDelivr for nothing.
25. ~~**Homarr counted a grant on an integration as everyone's, up to
    v2.6.0.** v2.6.0, as v2.3.0 and v2.4.0, loads every group's grants on
    an integration (`packages/api/src/middlewares/integration.ts`,
    `groupPermissions: true`) and counts them for whoever asks
    (`packages/auth/permissions/integration-permissions.ts`,
    `constructIntegrationPermissions`), never checking that the caller is
    in the group, or signed in at all. Run against Authentik 2026.8.3 with
    `interact` granted to `gateway-admins` on each integration: alice, in
    `jellyfin-users`, paused every torrent through `widget.downloads.pause`
    and tested every indexer by their IDs, and the stand-ins received both.
    With no session the pause got 401, but the downloads list answered with
    the torrents. So no integration holds a grant here (section 5), and
    `gateway-admins` act through Homarr's global `integration-interact-all`,
    which counts only for its members: the same calls then got 403. What
    remains: a grant made in Homarr's UI would open its integration so
    until the next converge removes it, and `--check` names it. v2.7.0's
    middleware, as v2.8.2's, loads only the caller's own grants and its
    groups' (#7243), so at the pin a grant should count for its holders
    alone. That was read in the source and not run, and going back to
    v2.6.0 would open it again.
    Upstream's to fix. Worth reporting.~~
    **Closed** upstream, from v2.7.0, and run at the pin on 2026-11-30.
    v2.15.0's middleware loads the caller's own grants and those of the
    caller's groups alone (`packages/api/src/middlewares/integration.ts`,
    `getCallerPermissionRelationsAsync`). Run on v2.15.0's image with
    `interact` on a qBittorrent stand-in granted to a group holding alice
    and not bob: bob's list and pause were refused 403, alice's both
    answered and the stand-in received her one stop, and with no session
    the list was refused 403 and the pause 401, where v2.6.0 had listed the
    torrents (docs/records.md, its record of that day). No integration
    holds a grant here still (section 5).
26. ~~**What would seed a public torrent is read only from Prowlarr.** With
    the ratio at 0, `make seeding` fails a public indexer's Seed Ratio
    there, but not one set on an indexer added to an \*arr itself, nor an
    autobrr action's Ratio limit, or its category's, for a public tracker.
    Each torrent so given a limit fails the check while it seeds, which a
    daily smoke test misses for one that reaches its ratio within the day.
    Judging them would mean reading each \*arr's indexers, and holding
    autobrr's actions for public trackers to a ratio of 0 as those for
    private trackers are held to theirs.~~ **Closed by decision**: see
    section 5, the row on judging seeding.
27. **Proxmox's code was run on the file. A Proxmox host was not.** Its
    packages, source and documentation (`download.proxmox.com`,
    `git.proxmox.com`, `pve.proxmox.com`) are outside the test environment's
    network policy, so pve-firewall 6.0.6 and pve-common 9.2.3 were run from
    their GitHub mirrors, cluster and VM modules stubbed: its parser, its
    iptables compiler and its simulator (section 8). Not run: the compiled
    rules loaded around a running VM, which `make smoke` on the VM is the
    proof of, and Proxmox's nftables backend, `proxmox-firewall`, which a
    host may run instead and which reads the same file through its own
    parser. On 2026-11-07 those hosts answered, and pve-firewall had
    reached 6.0.7: its changes since 6.0.6 are to the ARP filter's
    handling of aliases, `!` entries and containers' addresses in an
    `ipfilter-net<N>` set, and a refusal of an interface on a rule of
    direction forward. The file section 6 prints holds one address in that
    set and no such rule, so the run of 6.0.6 stands for it, read and not
    run (section 8).
28. ~~**A restore that fails after moving `CONFIG_ROOT` aside leaves the
    half-restored tree in its place**, and the next backup, nightly or
    `make backup`, archives it as the newest, which the drill then checks
    and the prune counts. The gateway's `restore.sh` records an unfinished
    restore in `/var/lib/gateway-restore/unfinished` and refuses a backup
    while it stands. This directory's does not. Found closing item 13.
    The lock keeps a backup from running beside a restore, not after one
    that failed.~~
    **Closed**: from 2026-11-30 `restore.sh` records an unfinished restore
    in `/var/lib/selfhost-media/restore-unfinished` before it moves
    `CONFIG_ROOT` aside, keeping the line a failed one left, and removes it
    once the stack is back with its databases loaded. While it stands,
    `backup.sh` refuses and `make smoke` fails, as on the personal VM. Run:
    the mark written by the step as `restore.sh` holds it, twice over, kept
    both restores' lines, and `backup.sh` with it in place refused, exit 1,
    and wrote nothing (docs/records.md, its record of that day). Not run: a
    whole restore that fails part-way.
29. ~~**`plugin_assemblies` and `jellyfin_plugin` follow a link in the middle
    of the path** to a plugin's directory: `data` or `plugins` replaced by a
    link would have them read, as root, a tree Jellyfin may not load. The
    whole-directory check of item 16 opens `jellyfin`, `data` and `plugins`
    without following one and fails such a link by name, daily in
    `make smoke`, and the install writes as Jellyfin's account, but
    `jellyfin-sso.sh --check` run alone passes it.~~
    **Closed**: from 2026-11-30 `jellyfin_plugin` looks at each directory
    below `CONFIG_ROOT` on the way to a plugin and fails one that is a link,
    naming it, reading and installing nothing under it, and
    `plugin_assemblies`, given that base, opens each without following a
    link, so a link there matches no pin. Run on a scratch tree: with
    `data` replaced by a link to a copy, the check before passed and this
    one failed naming `data`, and with the plugin's own directory a link it
    named that (docs/records.md, its record of that day).
30. ~~**A container can open a published port at `VM_MEDIA_HOST`.** Docker
    DNATs a connection from any bridge to the VM's own address, forwards it
    to the app's bridge and accepts it there. The forward chain accepted the
    Pi's DNAT'd connections from `LAN_IF` and dropped the rest of the LAN,
    and said nothing of one from a bridge. personal/ and
    apps/, built from this design, found it in theirs. Here, with
    the rendered template in scratch namespaces, nine flows from containers
    opened a published port, Jellyfin's address to Homarr's 7575 and
    Homarr's to Sonarr's 8989 among them, round the gateway's forward
    authentication.~~ **Closed**: the forward chain drops every DNAT'd
    connection left after the Pi's accept and the LAN's drop, `firewall.sh`
    refuses to keep a ruleset without it, `validate.sh` fails it missing,
    narrowed or misplaced, and `smoke.sh` probes the published ports from
    inside (section 5). Every URL one service is given for another was read
    first, in the stack files, the templates, `dashboard.yaml`,
    `homarr.sh`, `jellyfin-sso.sh` and docs/02-install.md: each is a name
    on `media_apps` or loopback in the namespace, none `VM_MEDIA_HOST`, so
    nothing that works is cut off. Profilarr's and autobrr's, which the
    docs left to the operator, are now listed in docs/03-services.md. Run in
    scratch namespaces with Docker's NAT written by hand, and the smoke
    probe on a test host's Docker against a stand-in for the drop (section
    8). Not on the VM. A hairpin, a container opening a port its own
    bridge's app publishes, was run only in the namespaces: the test host's
    userland proxy relays one itself, which the VM's, off, does not.
31. **`smoke.sh`'s ping of `ff02::1` has not run with table inet media
    loaded.** Until 2026-10-10 the input chain dropped every answer as
    invalid ahead of any accept, so the check could not fail on the VM.
    Its runs in section 8, on a kernel with IPv6, had no table inet media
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
    way, where section 1 holds every limit twice.~~ **Closed**: `docker0`
    is held to `media_direct`'s rule, DNS to `DNS_SERVERS` and the
    internet, never a private address, and reaches no container. The same
    run then opened the internet and the Pi's 53 alone (section 5). Not run
    on the VM.
33. ~~**`validate.sh` read the firewall's syntax, not its shape.** It passed a
    template whose input chain accepted everything, whose LAN drop,
    published-port drop or any way-out drop was gone, whose `docker0` was
    accepted whole, or which flushed the ruleset or made a second table: 48 of
    51 crafted templates, each with one such change, passed it.~~ **Closed**:
    it reads the table's shape and the file's one table (section 3, invariants
    9 and 12), and the Proxmox walk visits every address a rule names, each in
    its own family (invariant 11). The 51 templates and five Proxmox files
    each fail now (section 8). One part stays open, as in personal/:
    `make firewall` loads the file without `validate.sh`, so a template edited
    to flush the ruleset is refused only where `validate.sh` runs
    (`make validate`, `setup`, `reload`, `up`, `restart` and `update`).
34. ~~**`host-prep.sh` replaced `daemon.json` whole**, dropping every key the
    operator set, a registry mirror among them, at each run.~~ **Closed**: it
    merges its five keys and refuses a file it cannot read (section 5). Run on
    twelve files in a scratch `/etc/docker` with Docker stubbed. Never against
    a running daemon.
35. ~~**A drill or a restore on a VM rebuilt from nothing failed before it
    began**: it unpacked in `BACKUP_DEST`, which only a backup made.~~
    **Closed**: both make it (section 5).
36. ~~**A night age refused the recipient wrote no archive at all.**~~
    **Closed**: the archive is written with `.env`'s variable names, the
    run fails, and `validate.sh` checks the recipient (section 5).
37. ~~**`validate.sh` failed a sound tree now and then**, and `setup.sh
    --only` or `--from` refused a step that exists: each piped `printf`
    into `grep -q` under `pipefail`.~~ **Closed**: each matches in the
    shell or a here-string (section 6, and section 8).
38. **The media VM's 6 GiB is reckoned, not measured.** No run here has
    held the whole stack's memory: the core and the default profiles are
    expected to idle well under 6 GiB, Jellyfin transcoding on the card
    (section 5). `free -m` and `podman stats --no-stream` on the VM after a
    week of use say whether that holds. If not, a profile goes, or the host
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
    turns away at `mediahub.${DOMAIN}`. Not run.
40. ~~**An SVG banner's attributes are not compared, and no Homarr has served
    one through the checks of 2026-10-16.** `homarr.sh` judges a served SVG
    by its parsing as XML and by its elements (section 5). DOMPurify also
    drops attributes outside its list. Inkscape's and Sodipodi's, which draw
    nothing, are among them, but a drawing resting on another it drops would
    pass. The checks ran against a fake of Homarr's API serving DOMPurify
    3.4.11's own output for each file, and Chromium 141 drew each file and
    that output (section 8). Homarr's image was not run for them (item 17).
    A Homarr pin that moves DOMPurify can change what it keeps: the served
    SVG is still judged, but `--expected`'s list is 3.4.11's until it is
    moved with the pin.~~
    **Closed**: from 2026-11-30 `--expected` refuses an attribute
    DOMPurify's lists drop, by its name in lower case, those in Inkscape's
    or Sodipodi's namespace left out, and the served SVG is held to each
    attribute counted, so one dropped for its value shows too. The lists
    are DOMPurify 3.4.17's, which Homarr v2.15.0's image ships, its
    elements the same as 3.4.11's. Run through v2.15.0's own sanitiser,
    each file uploaded and its address read: a clean banner and an
    Inkscape one passed and were served whole, one with `fr` and
    `enable-background` was refused and both were indeed dropped, a
    `javascript:` link passed the upload and the served check caught it
    gone, and a `<use>` was refused (docs/records.md, its record of that
    day). A Homarr pin that moves DOMPurify still moves the lists with it.
41. ~~**The gateway's Dozzle holds this VM's environment.** With `logs` on,
    the agent sends every container's environment to the hub as inspect
    returns it, values and all: the \*arrs' keys, qBittorrent's password,
    the databases' passwords. The hub shows the names alone while its shell
    is off, which the gateway's `validate.sh` holds, so the values are
    readable by code running as the gateway's Dozzle, or as root on the Pi.
    Whoever reaches that Dozzle reads every container's logs here and pushes
    notification rules the agent runs: since 2026-10-17 the gateway keeps it
    on a network only Traefik and its Uptime Kuma share, with no way to the
    internet, and drops the Pi's own traffic to it, so the administrators
    past `chain-admin`, Kuma and root on the Pi alone, and no Dozzle Cloud.
    And the one pair every agent shares lets any agent VM's `.env` read this
    VM's containers (the gateway's AGENTS.md section 7, items 40 and 41, and
    section 5's row on Dozzle's networks). Refusing inspect at the proxy
    broke the agent's view instead (section 5). A secret passed as a file
    rather than a variable does not travel: since 2026-10-17 the VPN's
    private key, the one secret here that is an account elsewhere, reaches
    gluetun so (section 5). The rest could follow where their images read a
    file. Not done for them.~~ **Closed by decision**: see the gateway's
    docs/decisions.md, its row on Dozzle's agent and the media VM's
    environment.
42. ~~**A Dispatcharr dump from before its pin's release may not restore
    under it.** `restore.sh` loads each dump with `pg_restore --clean
    --if-exists` into the database the pinned image has just made, which
    drops only what the dump names. 0.33.0's `accounts_userappdata`
    (migration 0008) refers to `accounts_user`, which a 0.32.0 dump cannot
    drop and make again, so its load failed on `accounts_user_pkey`. In
    one transaction, it committed nothing, and Dispatcharr kept the empty
    database it had made, the old tree moved aside. An archive from before
    a Dispatcharr move restores under the pin it was taken with
    (docs/05-operations.md). The same dump loaded into an emptied schema,
    and 0.33.0 migrated it at its next start with the account and channel
    intact (section 8, 2026-10-24), so `restore_pg` could empty the schema
    first. Not done.~~
    **Closed**: from 2026-11-30 `restore_pg` empties the schema and loads
    the dump in one transaction, the dump made SQL in full first, with a
    two-minute lock timeout. Run with the function as `restore.sh` holds
    it, against 0.34.1 from empty: the load as it was failed on
    `accounts_user_pkey` and committed nothing, a dump cut in half failed
    and left the database as it was, and 0.32.0's dump, with an account
    and a channel, loaded, after which 0.34.1 migrated it at its restart
    with both kept and no migration left (docs/records.md, its record of
    that day).
---

43. ~~**Unpackerr's extracts are not group-writable.** The template's
    `file_mode` and `dir_mode`, `0664` and `0775`, pass through Docker's
    umask, `0022`, so an extract lands `0644` (observed at 1.0.0, which
    logged "Umask: 18", 0.16.1 kept a zip entry's own mode). Every \*arr
    runs as the same `PUID` and owns what it hardlinks, so imports work.
    What fails is any other member of `PGID` changing an extract. Unpackerr
    reads no `UMASK`. An entrypoint that sets one before it starts would be
    the fix, and is not made.~~ **Closed**: Unpackerr starts under `.env`'s
    `UMASK`: its entrypoint is the image's shell, which sets it and hands
    over to the binary (section 5). Through Compose, an archive's files
    landed `0664` and its folder `0775` at `002` (section 8).

44. **Partly closed: qui's published image ran, behind a stand-in for
    Authentik.** GHCR served qui's manifests, but its blobs came from
    pkg-containers.githubusercontent.com, which this host's proxy refused
    until 2026-11-30, and no other registry carries qui. Its runs used v1.33.1's, v1.34.0's
    and v1.35.0's release binaries, each checked against the release's
    `checksums.txt`, in an image rebuilt from its Dockerfile's final stage
    on Docker Hub's `alpine:3.23`, without the apk extras Alpine's mirror
    refused: curl, bash, tzdata and su-exec. The stack's path uses none of
    them, the entrypoint's non-root branch and busybox `wget` for the
    healthcheck, but the published image itself was not run. Behind the
    gateway, Traefik v3.7.16, and v3.7.17 on 2026-11-03, ran the gateway's
    own route and chain for it with a test CA's certificate, and a stand-in
    answered as Authentik's outpost. The real outpost, its sign-in and Let's
    Encrypt were not run. Nor were its time zones without tzdata, its
    hardlink cross-seeding, or its automations and backups against real
    torrents. On 2026-11-30 the published v1.37.0 ran from GHCR with the
    stack's flags: healthy by the stack's check in 2 seconds, as `PUID`,
    read-only, holding no capability, its database `PUID`'s, and a Host
    outside `QUI__ALLOWED_HOSTS` answered 400. It carries curl, bash,
    su-exec and tzdata after all, and `TZ` gave it Sydney's time
    (docs/records.md, its record of that day). On 2026-12-01 qui's own
    sign-in ran end to end through the gateway's pinned Authentik, with the
    stack's settings and the test host's issuer address, and the gateway's
    failover to qBittorrent's page on Traefik v3.8.0 (section 8). Still not
    run: the real outpost's forward auth before qui, its sign-in through the
    gateway's TLS in a real browser, qui reaching Authentik through this
    VM's firewall exception, Let's Encrypt, hardlink cross-seeding, and its
    automations and backups against real torrents.
45. ~~**The architecture review's findings are open** (the gateway's
    docs/architecture-review.md, 2026-11-06). The first is this VM's:
    its nightly archives sit on the Proxmox host's own HDD and never leave
    it, where the gateway, apps and personal can each push theirs off-site,
    encrypted, once given a remote (F1), so one disk or host failure loses
    every \*arr database, Jellyfin's users and history and Seerr's
    requests. The rest reach it as they reach the others: the host's
    operating system outside the repository (F2), no check run on a pull
    request (F3), images pinned by tag and three rebuilt here at deploy
    (F4), no whole-VM backup (F5), this file mixing current state with its
    history (F7), and Homarr's, Tdarr's and Bazarr's patches re-read by
    hand at each release (F8). Its section 5 is the path. Each closes as
    its remedy lands.~~
    **Worked on 2026-11-06, but for what is the operator's**: the gateway's
    docs/architecture-review.md, section 8, gives each finding's
    resolution. The copy off the host (F1) waits for
    `BACKUP_OFFBOX_REMOTE` and a scoped key, the whole-VM backup (F5)
    for storage off the SSD, the host's baseline (F2) for `ADMIN_SSH_KEYS` in
    `.env` before the next host step, and the requests that
    would retire Homarr's, Tdarr's and Bazarr's patches (F8) for the operator
    to file.
46. **The \*arrs' runtimes are behind** (../docs/security-audit-2026-11-16.md,
    findings 2 and 4). ~~FlareSolverr v3.5.2, its newest release, was built on
    2026-09-12 with Debian 12's Chromium 152, where Debian carries 156, and
    Trivy names code-execution CVEs among its CRITICAL findings. It loads
    indexers' pages, untrusted content, inside gluetun's namespace, where
    every neighbour asks for a login. The options were its profile off where
    no indexer needs it, which is recommended first, an image built here with
    Debian's current Chromium over upstream's, a solver on a maintained
    browser, or waiting for upstream.~~ **Closed for FlareSolverr on
    2026-11-16**: the image built here (images/flaresolverr) runs Debian's
    current packages, Chromium 156 when built, and its browser checks
    certificates (docs/decisions.md, the FlareSolverr row, and
    docs/records.md, the item of that day). **Closed for Prowlarr on
    2026-11-19**: 3.0.2 runs on .NET 10.0.15, and Trivy found no HIGH or
    CRITICAL finding with a fix in it (docs/records.md, the item of that day).
    Lidarr 3.1.6's bundled ASP.NET Core runtime still carries CVE-2026-70188
    and CVE-2026-88092, rebuilt by linuxserver on 2026-11-18 as before, and
    Sonarr 4.0.20 runs on .NET 6.0.13, out of support. Each moves with its
    next release, behind `chain-admin` and its own Forms sign-in until then.
47. **Dispatcharr's nginx is behind**
    (../docs/security-audit-2026-11-21.md, finding 4). Dispatcharr
    0.34.1's image carries Ubuntu's nginx 1.28.3-2ubuntu1.12, to which
    Ubuntu's next build adds the fixes for five of November's nginx
    advisories, in the mail proxy, HTTP/2, HTTP/3 and the resolver, none of
    which its configuration uses (`docker/nginx.conf` at v0.34.1). It sits
    behind `chain-admin`. Its next release rebuilds it.
48. **The stack has not run whole under Podman** (2026-11-27). Each piece
    the move rests on was run on Podman 5.4.2 in a Debian 13 test host (the
    estate's docs/podman.md): Quadlet's units and their wait for health,
    fixed addresses and hosts lines on networks with no name service,
    netavark's translation keeping a client's address, the API the proxy
    answers, a missing bind source refused, and `podman network reload
    --all` after a flush, and with stand-ins under the real
    `tools/stack.sh`, a gluetun restart reaching its member through systemd,
    `podman restart media-gluetun` answered the same way, and a wait for a
    service's health. And Dozzle's agent through its proxy's policy, on the
    stack's five networks as the host step makes them, a hub reading it,
    which it could not while an internal network had no gateway (the
    estate's docs/podman.md). And on 2026-11-28 gluetun, Jellystat,
    Dispatcharr, Profilarr and Tdarr, each with the stack's own capability
    flags over Podman's defaults, which leave out `MKNOD` and `AUDIT_WRITE`
    as well as `NET_RAW`, beside the same with Docker's set restored: each
    behaved alike under both, refused nothing, gluetun setting up its
    firewall and WireGuard, and Jellystat reaching for its database. Not run
    here: the stack's own services on their units, heal's repair of a member
    stranded otherwise, gluetun's tunnel and health, and the GPU.
    `make setup` then `make smoke` on the VM is the proof of each.
49. **The download side has not run on this VM** (2026-11-30). Its converge
    ran on the pinned images in one network namespace as gluetun's, with the
    internet through a test host's proxy rather than the tunnel: from empty,
    against changes planted as each UI would make them, through a search and
    grab of a film the Internet Archive holds, with the archive's releases
    named by the estate's definition, and with Jellyfin and Seerr connected
    (section 8). Not run here: a private tracker, an indexer through
    FlareSolverr, whose browser had no way out, an album searched through
    the estate's definition, a book through Bookshelf's own search, and a
    download completing, imported, and reaching Jellyfin. On 2026-12-01 the
    five indexers, the no-seeding rule, qBittorrent's excluded names,
    Prowlarr's own client, Profilarr's quality and Bazarr's wiring ran the
    same way, and Decluttarr in test mode, and later that day qui's instance
    and orphan scan. Not run here: the indexers
    through Mullvad's addresses, which a site may treat otherwise than the
    test host's, Decluttarr acting on a download, a torrent whose excluded
    file qBittorrent skipped, a subtitle Bazarr fetched, and Profilarr's
    daily sync firing on its own. `make setup`, then `make smoke`, on the VM
    is the proof of each.

50. **Soulseek has not been reached** (2026-12-01). slskd ran on its pin
    and rendered file, and soularr against Lidarr, but the sandbox refused
    the connection to Soulseek's server, so slskd's sign-in, a search, a
    download and soularr's whole path from a wanted album to Lidarr's
    import were not run. `make setup`, an artist in Lidarr, then `make
    smoke` on the VM is the proof.
51. **SABnzbd has met a stand-in provider and indexer alone** (2026-12-01).
    Both spoke the protocols, and a grab reached SABnzbd, but no article
    was downloaded, unpacked or imported by an \*arr, and Homarr's SABnzbd
    integration was not run.
52. **slskd takes no incoming connection from a peer.** The tunnel forwards
    it no port, and gluetun's one forwarded port, where a provider gives
    one, is qBittorrent's. slskd reaches peers that accept connections,
    and through Soulseek's server those that ask, so a peer behind a
    firewall of its own is out of reach both ways.

