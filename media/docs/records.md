# What was run, and what it showed

Moved here from AGENTS.md, section 8, on 2026-11-06, verbatim, when the five
repositories became one; AGENTS.md's references to section 8 read here. A
commit hash quoted below is the old repository's: the estate's
docs/history/media-commit-map.txt gives its hash here. New records go at the
end.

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

- The Proxmox VM's page checked on 2026-11-07, on the owner's request that
  the Proxmox VM setup be verified, in a Debian 13.7 container with
  trixie's own archive:
  - Every package docs/01-proxmox.md and docs/02-install.md install exists
    at trixie's version, `qemu-guest-agent` 10.0.13, `nftables` 1.1.3,
    `python3-yaml` 6.0.2, `age` 1.2.1 and `linux-headers-amd64` 6.12.115
    among them. With `contrib non-free non-free-firmware`, NVIDIA's are
    550.163.01-2, `nvidia-kernel-dkms`, `nvidia-driver`, `nvidia-smi`,
    `libcuda1`, `libnvcuvid1` and `libnvidia-encode1` alike, the branch and
    the version section 3 gives, and `firmware-misc-nonfree` and
    `firmware-intel-graphics` are 20250410-2.
  - DKMS 3.2.2's `dkms generate_mok` wrote `/var/lib/dkms/mok.pub`, the
    file section 3's `mokutil --import` names.
  - Section 2a, steps 3 and 4, on a 300 GiB sparse stand-in: the `sfdisk`
    script made a GPT disk of a 200 GiB `backup` and the rest as `media`;
    both took ext4 by label, `mount -a` with the two `fstab` lines mounted
    each, a hardlink from `torrents/` to `media/` worked, and one into the
    archives failed with EXDEV, as two filesystems are meant to.
  - NVIDIA's toolkit list, through section 3's `sed`, gives `deb
    [signed-by=...]` lines for its stable repository, and its key is NVIDIA's
    open-source projects' key, C95B321B61E88C1809C4F759DDCAE044F796ECB0.
  - `qemu-guest-agent` is a static unit, bound to the agent's port and
    started by udev: `systemctl enable --now` printed that it is not meant
    to be enabled, so the page now starts it, and says why.
  - `sysfb_init` is still a `device_initcall` in Linux 7.4-rc1, so
    `initcall_blacklist=sysfb_init` still names it on Proxmox VE 9.2's 7.0
    kernel.
  - pve-firewall had reached 6.0.7 (section 7, item 27): read, not run.
  - Changed with it: section 4 and its decisions row, which said the host
    takes no Proxmox backups, now follow the gateway's docs/08-proxmox.md,
    section 12, a weekly dump of the OS disk with the HDD left out, and the
    restore after a lost SSD starts from it; docs/02-install.md names
    `ADMIN_SSH_KEYS`. `tools/estate.py check` now fails a tag named alone
    in a shape only one image's pins have, which found AGENTS.md naming
    Jellyfin's `version-12.3ubu2604`, a move behind its pin.
  - Not run: a Proxmox host, the card and the HDD.

- **The VM's own packages pinned and installed by setup, on 2026-11-07**, as
  the owner asked for every host: `setup.sh`'s first step, `packages`, and
  each `make reload` run `../tools/host-packages.sh`, which installs Docker's
  engine, containerd and plugins at the exact versions
  `../tools/host-packages.txt` names, held there, and Debian's packages at
  their floors; `make smoke` fails one not at its version. docs/02-install.md
  and docs/01-proxmox.md install nothing by hand but what cloning needs.
  Run as the gateway's docs/records.md, section 7y, records, on Debian 13.7
  as the media VM: a fresh install, a second run with nothing to move, the
  engine moved within a minor release and across one under running
  containers, each refusal, and Debian's `docker.io` replaced on request.
  Not run: on this VM. NVIDIA's packages stay out of the list: they need
  the card, Secure Boot's enrolment and a reboot (docs/01-proxmox.md,
  section 3).

- **Every pin at its newest release, on 2026-11-13**, as the owner asked
  for everything at its latest version. Moved: Tdarr to 3.08.00, built
  upstream on 2026-11-13; Homarr to v2.12.0 of 2026-11-06; Seerr to v3.5.2
  of 2026-11-12; Dozzle's agent to v11.4.2 with the gateway's hub;
  Jellystat's Postgres to 18.7 of 2026-11-12; `config-render`'s Alpine to
  its build of 2026-11-05; and to the newest builds under their tags,
  Jellyfin 12.4.0, qBittorrent 5.3.0, Prowlarr 2.7.0, Radarr 6.4.4, Sonarr
  4.0.20, Lidarr 3.1.6 and the base of the Bazarr 1.6.2 built here. Docker's
  packages moved with every host's (the gateway's docs/records.md, section
  7z). Tdarr, Seerr and Postgres are younger than the three days
  `make check-tags` waits, and moved now as asked. `check-tags.sh` now holds
  Postgres and Profilarr within their lines, as the personal VM's does
  (docs/decisions.md). Read: each release's commits, or for Tdarr its
  images (docs/decisions.md, each one's row), and every citation here
  moved. Run, on a test host with Docker 29.9.2, removed afterwards, each
  with the stack's flags:
  - Tdarr 3.08.00 as built here, fresh: anonymous API calls refused 401 and
    the key taken, the internal node registered, its status 3.08.00 on the
    Rust server, its page's script naming no jsDelivr and Monaco's loader
    answered as JavaScript. It logged errors only for the plugin
    repository, which the test host could not fetch.
  - Homarr v2.12.0 as built here: the build's test render now fills
    `NGINX_USER`, which v2.12.0's `run.sh` substitutes, and the build
    passed; from empty, healthy in 2 seconds through Node, as the stack
    asks, a stranger sent to `/init`, its tree owned by 2000.
  - Seerr v3.5.1 from empty, then v3.5.2 over its configuration: healthy,
    as 2000 with no capability, nothing logged as an error or a warning.
  - Jellystat 1.1.12 on Postgres 18.6 from empty, then on 18.7 over the same
    data: 103 migrations at both, `isConfigured` answered, no error; among
    the schema's 20 indexes none of the kinds 18.7's notes ask to be
    rebuilt. Postgres's entrypoint is 18.6's byte for byte, and
    `restore.sh`'s parse check now names 18.7.
  - Each rebuilt linuxserver image, and Bazarr, from an empty `/config` as
    2000 until the stack's health check passed: Jellyfin in 2 seconds,
    qBittorrent in 2, Prowlarr in 3, Radarr in 5, Sonarr in 4, Lidarr in 4
    and Bazarr in 16, each tree owned by 2000. Radarr and Lidarr logged only
    that they could not reach servarr.com through the test host.
  - Dozzle's agent v11.4.2 behind its proxy, beside the gateway's hub (the
    gateway's docs/records.md, section 7z).
  - `check-tags.sh`: Postgres 18.6 reported as an update to 18.7, Profilarr
    v1.1.5 current.
  - `validate.sh --strict --pull` under Compose 5.7.1 in Ubuntu 26.04, as CI
    now runs it: exit 0, 17 OK, no FAIL.
  Not run: on this VM, its card or its disks; `homarr.sh` against v2.12.0,
  the stand-in house and Jellyfin's plugins.
- **Every pin at its newest release again, on 2026-11-16**, as the owner
  asked once the round of 2026-11-13 had merged. Moved: Homarr to v2.13.1
  of 2026-11-14, with v2.13.0 of 2026-11-13 between; Radarr to 7.0.3,
  linuxserver's build of 7.0.3.10918 of 2026-11-16, its first major since
  6; Dozzle's agent to v11.4.3 with the gateway's hub, now set to refuse a
  hub's actions and shell itself; and to the newest builds under their
  tags, Sonarr 4.0.20, linuxserver's ls5 of 2026-11-14, and Jellystat's
  Postgres 18.7, whose new index names the images the old one named.
  Homarr v2.13.1, Radarr's build and Sonarr's are younger than the three
  days `make check-tags` waits, and moved now as asked. Read: Homarr's 65
  commits and Radarr's 109 from 6.4.4.10685 (docs/decisions.md, the rows
  for Homarr, its look, the agent and the \*arrs' authentication). Radarr 7
  runs on .NET 10, adds `DisabledForLocalhost` and OIDC sign-in, keeps API
  v3, and its migration 243 rewrites every file's media info into lists of
  audio and subtitle streams, keeping the old fields in the API, and marks
  every movie's metadata stale, so the first hours after the upgrade
  refresh the whole library through the tunnel. Every citation here moved.
  Run, on a test host with Docker 29.9.2, removed afterwards, each with the
  stack's flags:
  - Homarr: from scratch copies of HEAD's tree and this one with the
    fixture's `.env`, the service alone under Compose, a stand-in on
    `media_apps` answering as Sonarr, Radarr, Lidarr, Bookshelf, Prowlarr,
    qBittorrent and Jellyfin, each checking its key as Homarr's test of it
    sends it, and one on `media_ingress` serving Authentik's discovery
    document under a test CA, which an override gave Homarr as
    `NODE_EXTRA_CA_CERTS`, with `PI_LAN_IP` its address. The old
    `homarr.sh` set v2.12.0 up from empty in 23 seconds, the header image,
    the seven integrations, both boards and their viewers with it, and its
    `--check` passed. Compose recreated it on v2.13.1, healthy in 6
    seconds; the new `--check` passed on v2.12.0's data, the custom CSS
    read from the theme v2.13.1 made of it, and two converges changed
    nothing. From empty, v2.13.1 took the whole declaration in 24 seconds,
    the boards' colours and radius set over the theme's; a second converge
    changed nothing and its `--check` passed. Homarr logged no error but
    `invite.getAll`, refused as `homarr.sh` expects. Before the stand-ins,
    the first converge on v2.12.0 waited on integrations it could not
    test, and the old `homarr.sh`'s `--check` on v2.13.1 named as null the
    five branding fields v2.13.0 took out; the second is what moved
    `homarr.sh` to the theme.
  - Radarr 6.4.4 from an empty `/config`: healthy in 4 seconds, Forms
    sign-in, 401 without the key, the UI sent to `/login`, its database at
    migration 242. A movie and its file, with media info as 6.4.4 writes
    it, two audio streams and two subtitle languages, were put in its
    database, and its API served them. Radarr 7.0.3 over that `/config`:
    healthy in 4 seconds on .NET 10.0.15, migration 243 applied, the file's
    media info rewritten into streams, the first carrying the codec, and
    the API's old fields as 6.4.4 gave them, `eng/jpn`, `DTS-HD MA`, 5.1
    and `eng/fre`. 401 without the key and with a wrong one, from the
    bridge and from loopback; `/login/sso` sent to `/login`; the host
    settings `forms` and `enabled`, OIDC's empty. With `Required` set to
    `DisabledForLocalhost`, `/initialize.json` on loopback answered 200
    with the API key and no session, and with `Enabled` again 302.
  - Prowlarr 2.7.0 beside it: its test of a Radarr application against
    Radarr 7 answered 200, the application was made, 201, and a sync was
    accepted; with a wrong key the test answered 400. Both logged errors
    only for servers the test network could not reach.
  - Sonarr 4.0.20's new build from an empty `/config`: healthy in 4
    seconds, Forms sign-in, 401 without the key; on .NET 6.0.13, as the
    build before it.
  - Dozzle's agent v11.4.3, as the gateway's docs/records.md, section
    7aa, records: behind its proxy beside the hub, and with the two
    settings refusing the hub's restart.
  - Postgres 18.7's new index and the old one name the same amd64 and
    arm64 images, so nothing Jellystat runs changed.
  - `validate.sh --strict --pull` under Compose 5.7.1 in Ubuntu 26.04, as CI
    runs it: exit 0, 17 OK, no FAIL.
  Not run: on this VM, its card or its disks; Radarr 7 against a real
  library, its metadata refresh or its indexers through the tunnel; and
  the views of members in each of Homarr's groups.
- **FlareSolverr rebuilt over Debian's current packages, on 2026-11-16**,
  the owner having left the security audit's open choices to this round
  (../docs/security-audit-2026-11-16.md, finding 2). `images/flaresolverr`
  is upstream's v3.5.2 with `apt-get upgrade` from Debian's archive,
  Chromium and ChromeDriver installed at Debian's newest, and the two
  switches by which upstream's browser takes any certificate removed
  (docs/decisions.md, the FlareSolverr row). Debian's security archive
  carried 156.0.8078.79-1~deb12u1, written there on 2026-11-03; the
  audit's 156.0.8078.73-1~deb12u1 was the release Trivy names as the first
  to fix some of the findings, not the archive's newest, and the audit's
  page now says so. Run on the test host, Docker started for each run and
  stopped after it, with the stack's flags, `cap_drop: ALL` and
  `no-new-privileges`, gluetun's namespace aside:
  - The build: 17 packages moved, Chromium, chromium-common and
    ChromeDriver from 152.0.7977.82-1~deb12u1 to 156.0.8078.79-1~deb12u1,
    and with them OpenSSL 3.0.22, libexpat, libpng, libbrotli, liblzma,
    PCRE2, SASL, perl-base, apt, tzdata and ca-certificates; ChromeDriver
    156.0.8078.79 beside Chromium, and `utils.py` without the two
    switches. The test host's apt reached Debian through its proxy over
    HTTPS, the one change from the Dockerfile here.
  - Upstream's image and this one side by side on a test network, nginx
    serving a page over HTTP, one under a certificate from a test CA that
    each browser's NSS store trusted, and one under a self-signed
    certificate: upstream's served all three, the forged page's content
    included; this one served the first two and answered the third with
    Chromium's `ERR_CERT_AUTHORITY_INVALID` page. Both were healthy, with
    7 tasks, threads included, when idle and at most 128 while a page
    loaded.
  - Trivy 0.76.2 over the image, as the audit ran it: 2 CRITICAL and 7
    HIGH with fixes, against upstream's 39 and 2,030. None is reached
    here: certifi's bundle, which FlareSolverr points Python's TLS at
    though its Python fetches nothing while the image's driver is in
    place; urllib3, which speaks only to ChromeDriver on loopback;
    setuptools' vendored jaraco.context and wheel; and selenium-manager's
    zip crate, which runs only to download a driver.
  - `check-tags.sh`'s new line: current at the floor; with the floor moved
    back to 156.0.8078.73-1~deb12u1, an update naming
    156.0.8078.79-1~deb12u1, published 2026-11-03, and under
    `--min-age 30` the same update waiting.
  Not run: on this VM, in gluetun's namespace, or against a Cloudflare
  challenge through the tunnel.
- **Every service given a PID limit, on 2026-11-16**, the audit's finding
  7, as the owner left it to this round: 2048 on all 25, from each stack
  file's `x-hardening` and on `config-render`, held by `validate.sh`
  (docs/decisions.md, its row), with `media-health.timer` naming any
  container past `HEALTH_PIDS_PCT`, 75 per cent, of its limit. Measured
  first on the test host, 4 vCPUs, each image started with Docker's
  defaults and the least each needs, its tasks, threads included, read
  six to eight times over about half a minute (the gateway's docs/records.md,
  section 7ac, gives the estate's): at rest, Dispatcharr 65 once given its
  `/data` volume, Tdarr 56, Jellyfin 29, Sonarr 25, Seerr 22, qBittorrent
  and Homarr 20, and FlareSolverr 7, and 128 while it loaded a page.
  `validate.sh` failed with the limit taken out of `library.yaml`'s
  `x-hardening`, naming Jellyfin, and `host-health.sh` named a container
  at 9 tasks of its 10 and passed one at 1 of 2048.
  Not run: on this VM, or under a transcode, a scan or an import.
- **Every pin at its newest release a third time, on 2026-11-19**, as the
  owner asked once the round of 2026-11-16 and the changes after it had
  merged. Moved: Dispatcharr to 0.34.1 of 2026-11-17, by way of 0.34.0;
  Prowlarr to 3.0.2, linuxserver's build of 3.0.2.5780 of 2026-11-16, its
  first major since 2; and to the newest builds under their tags, Lidarr
  3.1.6's ls49 and Bazarr 1.6.2's ls373, under the image built here, both
  of 2026-11-18, Jellyfin's ls60 of 2026-11-17, and Jellystat's Postgres
  18.7, rebuilt on 2026-11-18 with the same packages. Docker Engine
  29.10.0 and Compose 5.8.0 come with the VM's next `make reload`, which
  stops and starts its containers once (the gateway's docs/records.md,
  section 7ae). Dispatcharr 0.34.1 is younger than the three days
  `make check-tags` waits, and moved now as asked. Read: Dispatcharr's 78
  commits and Prowlarr 3's notes and authentication (docs/decisions.md,
  their rows), and FlareSolverr's part in Prowlarr's requests, the same at
  3.0.2.5780 as at 2.7.0.5723. Every citation here moved. Run, on a test
  host with Docker 29.9.2, removed afterwards, each with the stack's flags:
  - Dispatcharr 0.33.0 from empty as the stack runs it, `PUID` 2000 and the
    Pi as its trusted proxy, then 0.34.1 over its `/data`, then 0.34.1 from
    empty. 0.33.0 recorded 184 migrations, 0.34.1 over it 189, the five of
    0.34 among them, and 189 from empty. Each time Postgres refused `secret`
    over TCP and took the generated password, and 5432, 5656, 6379, 8001 and
    9191 listened on every interface, read from the namespace's own
    `/proc/net/tcp`, the image having no `ss`. Its errors were nginx's,
    asked before uwsgi's socket existed, and the update check the test
    network refused.
  - Prowlarr 2.7.0 as the stack runs it, then 3.0.2 over its `/config`, then
    3.0.2 from empty: on .NET 10.0.15, Forms sign-in, 401 without the key
    and with a wrong one, 200 with it, a browser's `/` sent to `/login` and
    an XHR answered 401, and over 2.7.0's database no migration but the
    engine's version check. A FlareSolverr proxy could not be added to
    2.7.0 first, its test answering 400 with no FlareSolverr on the test
    network, so its carrying over was not seen. It logged errors only for
    servers the test network could not reach.
  - Lidarr's, Jellyfin's and Bazarr's new builds from an empty `/config`,
    each healthy in 2 to 13 seconds; Bazarr's announcements asked of
    GitHub's raw host.
  - Trivy 0.76.2 with its database of that morning, HIGH and CRITICAL with
    a fix: Prowlarr 3.0.2 none, which closes its part of section 7, item
    46; Lidarr's build 10 CRITICAL and 165 HIGH, its .NET runtime's;
    Dispatcharr and Jellyfin none; Bazarr's 1 and 10, in its Python
    libraries.
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 17 OK, no FAIL.
  Not run: on this VM, its card or its disks; Prowlarr 3 against its
  indexers or through FlareSolverr; Dispatcharr's streams.
- **Every pin at its newest release a fourth time, on 2026-11-19 and
  2026-11-20**, as the owner asked: autobrr to v1.91.0 and Dozzle's agent to
  v11.5.0, each of 2026-11-19 and younger than the three days
  `make check-tags` waits, moved now as asked; a survey on 2026-11-20 found
  the rest current or held. Read: autobrr's scoped keys and its migration
  101, and Dozzle's agent beside the gateway's hub (docs/decisions.md,
  their rows), every citation here moved.
  **autobrr's key wants replacing on this VM**: one made before v1.91.0
  keeps `filters:write` and `lists:invoke` alone, so `make seeding`'s check
  is refused the indexers and the feeds. Make a key in autobrr (Settings,
  API keys) with `filters:read`, `indexers:read` and `feeds:read`, put it
  in `.env` as `AUTOBRR_API_KEY`, and delete the old one; on a 403 the check
  now says so. And the gateway now ships `VM_MEDIA_HOST` empty, so on a
  gateway installed fresh this VM is set there by hand (docs/02-install.md,
  section 2). Run, on a test host with Docker 29.9.2, removed afterwards:
  - autobrr v1.90.0 from empty as the stack runs it, a key made there, then
    v1.91.0 over its database: the old key read the filters, 200, and was
    refused the indexers and the feeds, 403; a key with the three scopes
    read all three and was refused a write and `/api/keys`, 403; asked for
    with no scope, autobrr refused to make one, 400.
  - Dozzle's agent v11.5.0 beside the hub, as the gateway's
    docs/records.md, section 7ah, records: healthy, its host listed, a
    container's logs read through it, the same Docker calls as v11.4.3.
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 17 OK, no FAIL.
  Not run: on this VM; autobrr against its trackers.

- **Every pin at its newest release a fifth time, on 2026-11-21**, as the
  owner asked, with the round of the gateway's docs/records.md, section 7aj:
  autobrr to v1.91.1, qui to v1.36.0 and Homarr to v2.14.0, each younger
  than the three days `make check-tags` waits and moved now as asked, and
  Sonarr 4.0.20 rebuilt under its tag; Postgres stays at 18, a pg_upgrade
  once there is data. Read: each release's changes against the files cited
  here, which hold (docs/decisions.md, their rows), every citation here
  moved. qui now runs with `QUI__PROBLEM_REPORTS=false`, which `validate.sh`
  holds: v1.36.0 sends a Problem report, logs among it, to bin.getqui.com at
  a click once an experimental switch is on (the day's audit,
  ../docs/security-audit-2026-11-21.md, finding 2). Run, on a test host's
  Docker, removed afterwards:
  - autobrr v1.91.1 over v1.91.0's `/config`: a key made on v1.91.0 with
    the three scopes read the filters, the indexers and the feeds, 200 each;
    its migrations applied, no error logged.
  - Sonarr's new digest from an empty `/config` as the fixture's account:
    healthy in 5 seconds, no error logged.
  - qui v1.36.0 with this stack's file and environment: healthy in 2
    seconds; `create-user` as `qui-account.sh` runs it made the account, the
    setup page then requiring none; sign-in 200; another Host 400; with
    `QUI__PROBLEM_REPORTS=false` and the switch on, a report's facts 403,
    "Problem reports are off in the qui config", and with it true,
    answered. `validate.sh`, run on a copy with the line left out, failed
    and named it.
  - Homarr v2.14.0 as built here: the build's own checks passed, no
    jsDelivr address left, nginx 1.30.7, healthy from empty under its
    Compose service; `homarr.sh` converged and `--check` confirmed the
    server settings, the search engine, the media board, the header, the
    groups, the apps and the assistant off, then waited for Authentik's
    discovery document, which no stand-in served this time, so the
    integrations, the admin board and the boards' viewers were neither
    converged nor checked.
  - `check-tags.sh`'s Chromium check now reads the Debian security index
    with a bound, refusing a stream that would expand past 64 MiB (the
    audit's finding 1); run, it found Chromium current.
  - The audit read Dispatcharr's nginx against its configuration:
    November's nginx advisories are not reached, and its next release
    brings Ubuntu's fixes (docs/gaps.md, item 47).
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 17 OK, no FAIL.
  Not run: on this VM; Homarr against Authentik or the \*arrs; autobrr
  against its trackers.

- **Every pin at its newest release a sixth time, on 2026-11-23**, as the
  owner asked, with the round of the gateway's docs/records.md, section 7ak:
  qui to v1.36.1, a security release, Tdarr to 3.09.00, Intro Skipper to
  12.0.8.0, and qBittorrent 5.3.0 and Postgres 18.7 each rebuilt under its
  tag. Read: each release's changes against the files cited here, which
  hold (docs/decisions.md, their rows), and every citation here moved. Run,
  on a test host's Docker, removed afterwards:
  - qui v1.36.1 with this stack's file and environment: healthy in 2
    seconds, `create-user` as `qui-account.sh` runs it, the setup page then
    requiring none, sign-in 200 and another Host 400. With its experimental
    switch off, as it ships, every report route answered 404 whatever
    `QUI__PROBLEM_REPORTS` said.
  - qBittorrent's new digest, linuxserver's build ls488 of 5.3.0 on
    libtorrent 2.1.2, from an empty `/config`: the healthcheck as the stack
    runs it passed after 2 seconds, and no error was logged.
  - Postgres 18.7's new digest with Jellystat's flags, as the stack's
    account with no capability: ready in 2 seconds.
  - Jellyfin with Intro Skipper 12.0.8.0 in its plugins, from an empty
    `/config`: healthy in 2 seconds, the plugin loaded, its `meta.json`
    written as Active with targetAbi 12.4.0.0, and no error naming it.
  - Tdarr 3.09.00 as built here: the build's own checks passed, the page
    asked `/monaco/vs` and no jsDelivr, and Monaco's loader answered as
    JavaScript. Run from empty with the stack's flags, it refused anonymous
    API calls with 401, took the key, reported its Rust server `good`, and
    logged the same five errors as 3.08.00 did here, the test's own refused
    call and its plugin updater refusing this test host's proxy
    certificate.
  - `check-tags.sh` now checks a held pin's digest as well, and reported
    Postgres 18.7's rebuild before the move, where it had said held.
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 17 OK, no FAIL.
  Not run: on this VM. Intro Skipper's analysis of an episode, and Tdarr's
  transcodes.
- **sudo-rs in sudo's place, and Debian 13 the estate's choice for this
  VM, on 2026-11-23**, as the owner asked, with the round of the gateway's
  docs/records.md, section 7al. The host step's OS baseline puts sudo-rs in
  sudo's place once it reads this VM's policy cleanly
  (`../tools/sudo-rs.sh`), and `make smoke` fails until it does. A command
  run as root through it gets the original's umask, so the files the steps
  write keep their modes. docs/01-proxmox.md, section 1, now gives the
  installer's choices: a root password, which only the console takes, the
  operator as the first account and in the group `sudo`, and no software
  but the SSH server and the standard utilities. Run in a Debian 13
  container, as that section records. Not run: on this VM.

- **Every pin at its newest release a seventh time, on 2026-11-27**, as the
  owner asked, with the round of the gateway's docs/records.md, section 7am:
  qui to v1.37.0, a security fix among its 166 commits, qBittorrent to
  5.3.1, Prowlarr to 3.1.0, Tdarr to 3.10.00, FlareSolverr's Chromium floor
  to 156.0.8078.108-1~deb12u1, and Jellyfin, Lidarr 3.1.6 and Bazarr 1.6.2
  each rebuilt under its tag. Docker Engine 29.10.1 and Compose 5.8.1 come
  with the VM's next `make reload`, which stops and starts its containers
  once. Read: each release's changes against the files cited here, which
  hold (docs/decisions.md, their rows), and every citation here moved.
  Prowlarr's three at v3.0.2.5780 were found by hand, as `tools/estate.py
  citations` reads no version of four parts, and Compose's two at v5.3.1
  were read again at v5.8.1. Run, on a test host's Docker, removed
  afterwards, each with the stack's flags:
  - qui v1.37.0 with this stack's file and environment: healthy in 2
    seconds, `create-user` as `qui-account.sh` runs it, the setup page then
    requiring none, sign-in 200, another Host 400, and the problem report
    route 403, as at v1.36.1.
  - qBittorrent 5.3.1, linuxserver's build ls490 on libtorrent 2.1.3, from
    an empty `/config`: the healthcheck as the stack runs it passed after 2
    seconds, and no error was logged.
  - Prowlarr 3.1.0.5799 on .NET 10.0.15, and Lidarr 3.1.6.5079's new build
    on .NET 8.0.27, each from an empty `/config` with the stack's
    capabilities, account and Forms authentication: healthy in 4 and 5
    seconds, 401 without the key and with a wrong one, 200 with it, a
    browser's `/` sent to `/login`, and an XHR without a session answered
    401. Each logged errors only for its own servers, whose certificates
    this test host's proxy replaces.
  - Jellyfin's new build with Intro Skipper 12.0.8.0 in its plugins, from an
    empty `/config`: healthy in 3 seconds, the plugin loaded, its
    `meta.json` written as Active with targetAbi 12.4.0.0, and no error
    naming it.
  - Bazarr's new build, under the image built here, from an empty
    `/config`: healthy in 15 seconds, its files the stack's account's, and
    no error.
  - Tdarr 3.10.00 as built here: the build's own checks passed, upstream's
    page still asking jsDelivr for Monaco 0.36.1, this one asking
    `/monaco/vs` and no jsDelivr, and Monaco's loader answered as
    JavaScript. Run from empty with the stack's flags, it refused anonymous
    API calls with 401, took the key, reported its Rust server `good` at
    3.10.00, and logged the same five errors as 3.09.00 did here, the test's
    own refused call and its plugin updater refusing this test host's proxy
    certificate.
  - FlareSolverr as built here over the new floor: Chromium and ChromeDriver
    156.0.8078.108, a plain page and a trusted one loaded, and a forged
    certificate refused with `ERR_CERT_AUTHORITY_INVALID`.
  - `validate.sh --strict --pull` under Compose 5.8.1 in Ubuntu 26.04, as CI
    runs it: exit 0, 17 OK, no FAIL.
  Not run: on this VM, its card or its disks. Prowlarr against its indexers
  or through FlareSolverr, and Tdarr's transcodes.

- **Every pin at its newest release an eighth time, on 2026-11-29**, as the
  owner asked, with the round of the gateway's docs/records.md, section 7an:
  Homarr to v2.15.0, of 2026-11-28, qBittorrent 5.3.1 and Sonarr 4.0.20
  rebuilt under their tags as linuxserver's builds ls491 and ls7, and
  FlareSolverr's Chromium floor to 156.0.8078.114-1~deb12u1. Read: v2.15.0's
  47 commits, and each file cited here at both tags. Homarr's nginx template
  gains a fifth placeholder, `${NGINX_PROXY_TEMP_DIRECTIVE}`, which its
  `scripts/run.sh` fills at each start, so `images/homarr`'s own `nginx -t`
  now empties it with the other four, where the build would have failed on
  it. `packages/validation/src/app.ts` gains an optional link from an app to
  a Docker container, which `homarr.sh` neither sends nor compares, and the
  `openIn` rewriting cited here moved to `app-model.ts` unchanged. The
  pfSense and Youtarr integrations arrive, neither used here, their icons
  sent to Homarr's own origin with the rest. Every other file cited here is
  byte for byte the same, and every citation moved. Run, on a test host's
  Docker, removed afterwards:
  - Homarr v2.15.0 as built here: the build's checks passed, and it was
    healthy in 2 seconds as the stack's check asks, its rendered
    `nginx.conf` holding `proxy_temp_path` and the cache clearing with no
    placeholder left, an icon served from its own origin, no file naming
    jsDelivr, and its first start's seed logging no error.
  - qBittorrent's and Sonarr's new builds, each from an empty `/config` as
    the fixture's account: healthy in 2 and 17 seconds, no error logged.
  - FlareSolverr rebuilt on Chromium 156.0.8078.114-1~deb12u1: ready in 2
    seconds. The certificate test of 2026-11-27, run again on 2026-11-30
    with Chromium and ChromeDriver 156.0.8078.114: a plain page and a
    trusted one loaded, a forged certificate was refused with
    `ERR_CERT_AUTHORITY_INVALID`, and solving took 25 tasks at most.

- **The open gaps fixed where they can be here, on 2026-11-30**, as the
  owner asked, with the round of the gateway's docs/records.md, section
  7ao. GHCR's blobs reached this test host at last, so images it had
  refused before ran from their registries, each with the stack's flags,
  on a test host's Docker, removed afterwards:
  - A failed push held to its second night. `alert.sh` against a stand-in
    for `ALERT_URL`: nothing on the push's first failure, an alert on its
    second, and a drill's failure alerted at once.
  - Homarr v2.15.0 as `images/homarr` builds it (docs/gaps.md, item 17):
    the real image, Debian 13's with nginx 1.30.7 and Redis 8.8.4, healthy
    in 2 seconds by the stack's check, every process as `PUID` with no
    capability left, `/appdata` `PUID`'s. Redis answered `DENIED` from
    another container on its network and `PONG` on loopback alone, its
    protected mode on. Each `extra_hosts` name resolved to its pin. On a
    one-off with credentials on, an account made through the onboarding
    API, then `reset-password` as `PUID` gave a password that signed in,
    where the first no longer did, and the service then came up healthy on
    the same data, nothing logged as an error.
  - qui v1.37.0's published image (item 44): healthy in 2 seconds by the
    stack's check, Alpine 3.23 holding curl, bash, su-exec and tzdata, as
    `PUID`, read-only, with no capability, its database `PUID`'s, its time
    Sydney's, and a Host outside `QUI__ALLOWED_HOSTS` answered 400.
  - Item 4's images. Decluttarr v2.2.0, read-only as `PUID`, wrote its log
    into the bound `logs` and reached for the instances its rendered
    `config.yaml` names, none answering. Bookshelf
    softcover-v0.4.21.182, healthy in 4 seconds, the app as `PUID` with no
    capability under s6 holding the five linuxserver capabilities, its API
    200 with the key and 401 without. Janitorr v1.8.0 on the rendered
    `application.yml` over `/workspace`: it served on the file's port,
    8978, and called exactly the clients the file enables, Sonarr, Radarr,
    Jellyfin and Seerr, at their pins, and with stand-ins answering them
    was healthy in 4 seconds, as `PUID` with no capability. Without them it
    stopped at start on Seerr. Jellystat 1.1.12 without `NET_RAW` made its
    19 tables in its PostgreSQL 18.7, which ran as `PUID` with every
    capability dropped.
  - An unfinished restore recorded (item 28). The step that writes the
    mark, as `restore.sh` holds it, run twice over a scratch state file,
    kept both restores' lines, the newer first. `backup.sh` with the mark in
    place said "A restore has not finished", exited 1 and made nothing in
    `BACKUP_DEST`.
  - No link followed on the way to a plugin (item 29). On a scratch tree
    holding a plugin at its pin, the check passed. With `data` replaced by
    a link to a copy of the tree, the check as it was passed and the new
    one failed naming `data`, and the hash through the link, given its
    base, matched no pin. With the plugin's own directory a link, the new
    check named it.
  - A dump from before a move (item 42). Dispatcharr 0.32.0 from empty with
    an account and a channel, dumped as `backup.sh` dumps it, 236767 bytes.
    Under 0.34.1 from empty, the load as `restore_pg` ran it before failed
    on `accounts_user_pkey`, exit 1, and committed nothing. `restore_pg` as
    it stands now, its Podman calls given to Docker, failed a dump cut in
    half and left the database as it was, then loaded the 0.32.0 dump into
    the emptied schema in 3 seconds, and after its restart 0.34.1 migrated
    it, the account and the channel kept and no migration left unapplied.
  - An SVG banner's attributes (item 40), through v2.15.0's own sanitiser,
    DOMPurify 3.4.17 in its image: each file uploaded through the API as
    `homarr.sh` uploads one and its address read. A clean banner and an
    Inkscape one passed the new check and were served whole, Inkscape's
    and Sodipodi's markup dropped. One with `fr` and `enable-background`
    was refused at upload, and Homarr dropped both. One with a
    `javascript:` link passed the upload and the served check found the
    link gone. One drawn with `<use>` was refused.
  - Integration grants at the pin (item 25), on v2.15.0's image with a
    qBittorrent stand-in: `interact` granted to a group holding alice and
    not bob. Bob's list and pause were refused 403, alice's both answered
    and the stand-in received her one stop, and with no session the list
    was refused 403 and the pause 401.
  Not run: on this VM, or against a real \*arr, Jellyfin or Seerr.
- **Decided and carried out, on 2026-11-30**, as the owner asked, with the
  round of the gateway's docs/records.md, section 7ao. Items 1, 3, 9, 10,
  19 to 24, 26 and 41 closed by decision, each with its section 5 row or
  the gateway's, and item 12 by change:
  - Dispatcharr's recordings on the HDD (item 12). Dispatcharr 0.34.1, the
    pin, on a test host's Docker with the stack's environment, its config
    at `/data` and a second directory at `/data/recordings`, owned by
    `PUID` and setgid as `host-prep.sh` makes it: answering in 12 seconds,
    its init warning of nothing for the mount, `/data/recordings` the
    second directory, still `PUID`'s and 2775, and a file written there
    as `PUID` landing in it, the config's own `recordings` an empty mount
    point. Podman 5.4.2, in the test host's image, mounted the two in
    either order with the same result. `make validate` failed Dispatcharr
    without the mount and with `DATA_ROOT/media` beside it, each named.
  Not run: on this VM, or a real recording.
- **Valkey in Redis's place, and Homarr in liquid glass, on 2026-11-30**,
  as the owner asked, with the round of the gateway's docs/records.md,
  section 7ap. On a test host's Docker, removed afterwards:
  - Redis 8.8.4, the version Homarr's image copied in, wrote a dump of RDB
    format 14, and Valkey 9.2.1 refused it: "Can't handle RDB format
    version 14", then exited. So Homarr's Valkey writes `valkey.rdb`.
  - Homarr's image built with Valkey 9.2.1's server and client in place of
    Redis's, under the stack's flags with a Redis dump planted in
    `/appdata/redis`: healthy in 9 seconds, `valkey-server` running as
    `PUID` from `/app/valkey.conf`, `server_name:valkey`, three keys
    written by Homarr, the planted dump left unread. Another container got
    `DENIED` from its protected mode. A key written, saved and the
    container restarted was there after, in `valkey.rdb`, `PUID`'s.
  - Dispatcharr's image built with Redis's two packages purged and Valkey's
    server and client in `/usr/bin`, `ldd` finding every library on Ubuntu
    26.04's glibc 2.43. Run with the stack's environment: the web answered
    in 15 seconds and the API 200, uWSGI spawned `valkey-server` as `PUID`,
    both Celery workers answered `inspect ping`, two nodes online, Daphne
    listened, and Valkey held 19 keys, Celery's results, bindings and
    heartbeats among them. `dpkg` listed no Redis package.
  - `check-tags.sh` read the Valkey stage of both Dockerfiles and found it
    current, and `make validate` passed the stylesheet, 13,441 characters
    at most with the banner's rule.
  Not run: on this VM, or a recording through Valkey's Celery queue.

- **The download side declared and converged, on 2026-11-30**, as the
  owner asked for downloading ready to go. On a test host's Docker,
  removed afterwards: the pinned qBittorrent, Prowlarr, Sonarr, Radarr,
  Lidarr and Bookshelf, and FlareSolverr's upstream image, in one holder's
  network namespace as gluetun holds them, every name on its loopback, one
  `/data`, and qBittorrent seeded as `seed.sh` seeds it, `wg0` aside.
  - With Forms required and no account, each app's `/` sent a browser to
    its login, `/initialize.json` too, and a sign-in with any name failed,
    so the first visit the install page described could not happen. Each
    took a login through `config/host` with its API key, and Radarr 7 then
    signed in with its form's `rememberMe=true`, answering 400 to `on`.
    While it had none, each refused any change to its host settings.
  - Each \*arr's qBittorrent client takes qBittorrent's API key, and each
    tested it as it saved it. Their own default categories are
    `tv-sonarr`, `radarr`, `lidarr` and `readarr`, Bookshelf's in
    Readarr's `musicCategory`.
  - Prowlarr 3.1.0 fetched its definitions only through the test host's
    proxy, the Internet Archive's among them, `internetarchive`, v11.
  - From empty, the converge set every login, the four categories, each
    root folder and client, Prowlarr's four applications and the indexer,
    each tested as it saved it, and `--check` then passed 35 checks.
    Prowlarr's FlareSolverr proxy failed its test, FlareSolverr's browser
    having no way out here, and the rest went on. Saved without its test,
    the proxy passed the check.
  - Planted through each app's API as a hand in its UI would make them, each
    reported and then put back: Sonarr's client sending to `tv-sonarr`,
    Radarr's holding a wrong API key, which only Radarr's own test found,
    Sonarr copying instead of hardlinking, Lidarr's root folder gone,
    qBittorrent's `music` saving elsewhere and its automatic management off,
    and Prowlarr's Bookshelf application at the wrong port. A login changed
    in Lidarr and an indexer made in Prowlarr's UI were noted and left
    alone.
  - An indexer declared was made and tagged, and dropped from the file was
    removed. Bookshelf then refused the same name again, "Should be
    unique": it still held the first copy, whose sync had outlasted
    Prowlarr's wait, so Prowlarr's removal missed it. The converge now
    removes such copies, and follows Prowlarr's sync to its end, which
    took two minutes and 45 seconds for three indexers and four \*arrs.
  - With `books` off, Prowlarr's Bookshelf application was removed, and
    made again with it on.
  - Radarr searched Night of the Living Dead, 1968, through the Internet
    Archive: 78 releases, 65 of them naming no quality, which Radarr's
    widest profile, Any, rejects as Unknown, and the larger of the rest
    rejected for size and disk space. It grabbed a 1080p one, and
    qBittorrent held it in `movies`, at `/data/torrents/movies`, under
    automatic torrent management. A Trip to the Moon, 1902, came back with
    16, the first of them a trailer at 1080p and the next five Unknown.
  - `downloads.sh --expected` refused twelve faults planted in the file,
    each named, and passed it as shipped and with a private tracker
    declared as it should be.
  Not run: on this VM, through gluetun's tunnel, against a private
  tracker, a download completing and imported, or FlareSolverr's test
  with a way out. When archive.org's searches timed out through the test
  host's proxy, Prowlarr held the indexer back, and Radarr its copy,
  "blocked till" a time "due to failures", for a minute at first and
  longer after each failure, and a search came back empty meanwhile.
- **The Internet Archive's releases named with their quality, its trailers
  refused, and Jellyfin and Seerr wired, on 2026-11-30**, as the owner asked
  to extend the downloads source to improve the quality profile, and whether
  the next steps could be automatic. On a test host's Docker, removed
  afterwards: the pinned qBittorrent, Prowlarr, Sonarr, Radarr, Lidarr,
  Bookshelf, Jellyfin and Seerr, the download apps in one holder's network
  namespace as gluetun's, Jellyfin beside it as on media_apps, and the
  internet through the test host's proxy.
  - The archive lists each item's formats. For Grateful Dead's 1977-05-08,
    Flac, 24bit Flac, VBR MP3, Ogg Vorbis and Shorten among 22 items, for
    Pride and Prejudice EPUB and Text PDF beside page scans, and for films
    MPEG4, h.264 and Ogg Video, and no resolution. Its VBR MP3s averaged 174
    to 207 kbit/s across three items, LAME's V2.
  - Each *arr's own parser read the words. Radarr and Sonarr read WEBRip as
    WEBRip-480p, and beside a title's 720p or 1080p as WEBRip-720p or
    WEBRip-1080p. Lidarr read FLAC, FLAC 24bit, ALAC, MP3 VBR V2 and MP3
    128, and read MP3 VBR, MP3 V2 and Vorbis alone as Unknown. Bookshelf
    read EPUB, MOBI and PDF once the title led with its author and the word
    was in brackets or after a year.
  - Bookshelf enforces no size: its check returns, "size restriction not
    implemented", before it compares, so its 350 MB a book, which the
    archive's books pass with their page scans, refuses nothing.
  - Prowlarr 3.1.0 read the definition from the read-only directory,
    linuxserver's start-up saying it could not change the mount's owner, as
    it says of Lidarr's plugins mount. Night of the Living Dead's 78
    releases became 67 WEBRip-480p, 5 WEBRip-1080p, 2 WEBRip-720p, one
    Remux-2160p, one Bluray-1080p, one SDTV and one Unknown, 57 approved. A
    Trip to the Moon's 21 all carried a quality, its trailer was refused for
    its word, and the film was grabbed and filed in movies. Pride and
    Prejudice by Jane Austen, searched by author and title, returned 100
    releases, `Jane Austen - Pride and Prejudice [EPUB]` among them, in 69
    seconds. Prowlarr's request for The Adventures of Tom Sawyer: A Novel
    read title:(The Adventures of Tom Sawyer A Novel) AND creator:(Mark
    Twain), the colon stripped, as the template's rendering beforehand had
    it.
  - Jellyfin 12.4.0's wizard and a key, and Seerr v3.5.2 signed in by
    Jellyfin's administrator, as a person would: the converge then connected
    Jellyfin to Sonarr, Radarr and Lidarr, each testing it, gave Seerr
    Radarr and Sonarr with Any and their root folders, and turned its local
    sign-in off. The env step's lines read Seerr's 68-character key from the
    settings Seerr wrote.
  - Planted, each reported and then put back: Radarr's release profile
    narrowed to trailer, Lidarr's gone, Sonarr's Jellyfin connection with a
    wrong key, Radarr's gone, Seerr's Radarr on HD-1080p, its Sonarr gone,
    its local sign-in on, and Prowlarr's Internet Archive back on the
    original definition. A release profile of the household's own for every
    indexer and a 4K Radarr of its own in Seerr were left alone. --check
    then passed 45 checks.
  - Seerr refused the first converge's update of a server, which named the
    server's id: "request/body/id is read-only". The converge no longer
    sends it.
  - --expected refused fourteen faults planted in the file, the definitions
    directory and the stack, each named, and passed them as shipped.
  Not run: on the VM, through the tunnel, an album searched through the
  definition, a book through Bookshelf's own search, which held its copy of
  the indexer back after the test host's proxy timed out, and an import
  reaching Jellyfin. After a while each of Prowlarr's requests through the
  test host's proxy timed out, until a restart of Prowlarr, as after a
  pooled connection gone stale.
- **Indexers by reputation, nothing seeding, Profilarr's quality, Bazarr
  wired and qBittorrent's excluded names, on 2026-12-01**, as the owner asked
  to configure qBittorrent as the download client, configure Cleanuparr, add
  indexers to Prowlarr by their reputation, integrate every *arr, manage
  quality with Prowlarr, and not seed. Asked, the owner chose Profilarr for
  quality and left the cleaner to the estate. On a test host's Docker,
  removed afterwards: the pinned qBittorrent, Prowlarr, Sonarr, Radarr,
  Lidarr, Bookshelf, Profilarr and Bazarr, in one holder's network namespace
  as gluetun's, and the internet through the test host's proxy.
  - Candidates, each made from its definition, tested, searched for a film
    and a series on Prowlarr 3.1.0, then removed: The Pirate Bay, Nyaa,
    LimeTorrents, YTS and Knaben passed. EZTV and 1337x answered "blocked by
    CloudFlare Protection". Torrent Downloads and Uindex were refused.
  - The first converge, from *arrs with no login, categories or indexers,
    set everything it owns in 2 minutes 55 seconds, and failed three *arrs
    for indexers they lacked. Each had refused them on its test, "Query
    successful, but no results in the configured categories". Read from
    Prowlarr's Torznab feed as each *arr's test reads it, Bookshelf's
    categories gave 0 releases from LimeTorrents, Nyaa and The Pirate Bay,
    and Radarr's and Lidarr's 0 from LimeTorrents, where every pair that
    synced gave 2 to 148. LimeTorrents' keywordless page gave 150 releases,
    116 under Other, plainly films, and 34 under TV, as its definition's
    own note says. Prowlarr's health stayed clear. The check now reports
    such a refusal in its OK line.
  - Profilarr v1.1.5: its clone of Dictionarry's database landed on the
    branch v2, V2's layout, and a checkout of `stable` followed. A sync into
    Radarr took 8 seconds and gave it 152 custom formats and the three
    profiles, 1080p Balanced asking 20000, with 82 formats scored, Banned
    Groups among them at -999999, whose 46 entries include YTS, YIFY, RARBG
    and a release naming no group. Emptied and started again, Profilarr took
    its account, the clone, the branch and both instances from one converge,
    17 seconds in all. Stopped as a check began and started 25 seconds
    later, it was waited for, and the check passed at 28 seconds.
  - Bazarr 1.6.2 keeps its key under `auth` in `config/config.yaml`, which
    the env step's lines read, as they read a quoted key and refuse one
    under another section. One converge gave it the login, Sonarr and
    Radarr, an English profile for each new series and film, and five
    providers. It keeps a base URL without its trailing slash, so `/` read
    back empty and the next check failed it, and the converge now asks for
    none. Once the login was set, `/` answered 200 holding neither the key
    nor its name.
  - qBittorrent 5.3.1 kept the 19 excluded names as set, read back.
  - Planted, each reported by --check and put back by the converge:
    qBittorrent's excluded names cut to one, Prowlarr's client in tv,
    Knaben's minimum seeders at 1, Profilarr's Radarr synced hourly with
    Radarr's 2160p Balanced deleted, Bazarr's providers cut to one and its
    Radarr off. Then Sonarr's 1080p Efficient deleted alone was reported and
    synced back. A wrong `ARR_PASSWORD` left Profilarr alone with a note.
  - --expected refused twelve faults planted in the file and .env, each
    named, accepted Knaben's definition named in capitals, as Prowlarr
    names it, and passed the file as shipped.
  - Decluttarr's template rendered with and without `unpack`, and parsed:
    `keep_archives` was true with it alone. Decluttarr v2.2.0, the pinned
    image, ran on the rendered file in test mode, in the same namespace.
    Signed in by the WebUI password, it was refused 401, the test host's
    qBittorrent having been given its API key and no password, and said
    that 5.3.1 takes an API key. Its README at v2.2.0 calls `api_key` the
    recommended way, so the template now renders qBittorrent's key in the
    password's place. On that file it signed in to qBittorrent and the four
    *arrs, ran its jobs on each, which held nothing to act on, and turned on
    qBittorrent's Keep unselected files in ".unwanted" folder as it started.
  Not run: on the VM, through the tunnel, Decluttarr acting on a download, a
  torrent whose excluded file qBittorrent skipped, a subtitle Bazarr
  fetched, and Profilarr's daily sync firing on its own.
- **qui made qBittorrent's frontend, configured by `make downloads`, and
  signing in through Authentik, on 2026-12-01**, as the owner asked for qui
  configured automatically and made qBittorrent's default frontend. On a
  test host's Docker, removed afterwards: the pinned qBittorrent and qui,
  qui given this stack's environment with the test host's names, and the
  gateway's pinned Authentik and Traefik, whose side the gateway's
  docs/records.md, section 7as, records.
  - From an empty qui, `--check` failed its instance as missing. The
    converge made it, by qBittorrent's API key with Local Filesystem
    Access, set the orphan scan to 1440 minutes with Auto-cleanup off, and
    the next check passed.
  - Planted, each reported by `--check` and put back by the converge: the
    instance's host at another port, a WebUI account in its key's place,
    Local Filesystem Access off, the instance off, the orphan scan at ten
    minutes with Auto-cleanup on, and a key qBittorrent refuses. qui
    answered the last one's test with `connected` false and its reason
    under `error`, "instance 2 is in backoff period, will retry in 5m0s",
    which the check now names. The converge's save of the right key then
    passed the test.
  - qui marks its session cookie Secure, so the converge carries the
    session itself over the VM's own HTTP. A wrong `QUI_PASSWORD` left qui
    alone with a note, and the check passed. Four faults planted in `qui:`
    were each refused by name: an instance named by spaces, a grace of -1,
    Auto-cleanup given as the word `no`, and a key the file does not know.
  - qui's sign-in through Authentik, with the gateway's client: the
    administrator, signed in by passkey, came back with a code, and qui
    opened a session for them by oidc. The member was given no code.
  - The gateway's failover at `qbit.${DOMAIN}`, on its rendered services:
    qui's page while qui ran, qBittorrent's 3 seconds after it stopped, and
    qui's again 5 seconds after it started.
  Not run: on the VM, qui reaching Authentik through this firewall's
  exception, and its sign-in through the gateway's TLS and forward auth in
  a real browser.
- **A clean install, `make purge` and `make reinstall`, on 2026-12-01**, as
  the owner asked, by `../tools/reinstall.sh`, in the test host of the
  personal VM's record. `tools/stack.sh install` rendered this VM's units
  on root's Podman, and a container, a volume, a network, a timer, data in
  `CONFIG_ROOT`, a film in `DATA_ROOT` and the VPN's key were planted. The
  purge removed the first five and the units, and kept the film and the
  key. `CONFIG_ROOT` set to `/srv` was refused as too near the root, and
  set to `/srv/media`, which holds `DATA_ROOT`, refused naming it. Not run:
  on the VM, and its `setup.sh` after a purge.
- **SABnzbd, slskd and soularr, and the tunnel's preshared key, on
  2026-12-01**, as the owner asked, in Docker in the sandbox: SABnzbd
  5.1.3, slskd 0.26.2, soularr v1.2.3, Lidarr 3.1.6, Prowlarr 3.1.0, Sonarr
  4.0.20, Radarr 7.0.3 and qBittorrent 5.3.1, each on its pin, the
  namespace members joined to a stand-in for gluetun's at `172.30.3.10` on
  a network standing in for `media_apps`, soularr at `172.30.3.20` beside
  it, with the stack's capabilities, users and read-only roots.
  - The seed step wrote `sabnzbd.ini` before SABnzbd's first start, and it
    came up on 8085. config-render, in its pinned Alpine as `PUID`, rendered
    slskd's, soularr's and Decluttarr's files at 0600.
  - The converge from empty: SABnzbd's settings and five categories, a
    SABnzbd client in Sonarr, Radarr, Lidarr and Prowlarr, each tested by
    its app as it saved, and slskd read back. Its first run lost `tv` and
    `movies`: SABnzbd made its default categories as it first listed them,
    over the two just made. The converge now lists them first, and a fresh
    SABnzbd held all five from the first run.
  - A stand-in news server, TLS on 563 with a test authority added to the
    running SABnzbd's certifi bundle alone: the server saved and its test
    passed. Eight faults planted through the APIs were each reported and
    put back: the release check on, the refused extensions cut to one,
    `tv` saving into the folder itself, the server's certificate unchecked
    and its connections cut, Sonarr's client in another category, Radarr's
    removed, Lidarr's with a wrong key, Prowlarr's removed. A password
    changed at the provider and in `.env` failed the check, 481, and the
    converge sent it again. A certificate for another name failed the
    strict check. A script folder planted was reported and cleared. The
    `usenet` profile off removed the four clients, and on again made them.
  - A stand-in Newznab indexer, declared with `usenet: true`: Prowlarr
    tested and saved it and synced it to the three \*arrs, and a release
    grabbed from Prowlarr's search reached SABnzbd in `manual`, which
    signed in to the news server and failed the job for want of articles,
    which the stand-in holds none of.
  - The seed's check found a port of 8090 and another API key planted in
    `sabnzbd.ini`, and its converge, SABnzbd stopped, put back both.
  - slskd on its rendered file: soularr's key from soularr's address 200,
    from Homarr's 401, and with a forged `X-Forwarded-For`, `X-Real-IP` or
    `Forwarded` 401. readwrite was refused its options and the server's
    state, 403, which is why Homarr, whose slskd integration tests its key
    there, is given none. A share and remote configuration planted in the
    rendered file reached slskd through its watcher, and the check
    reported both. Soulseek's server refused the connection from the
    sandbox, so slskd was never signed in, and the check said so.
  - soularr as `PUID` on its read-only root read Lidarr's wanted list with
    the rendered key and found nothing wanted. Nothing answered on 8265.
    Decluttarr reported SABnzbd `OK`. Lidarr's Standard profile took
    lossy formats from 192 kbit/s.
  - gluetun v3.41.3 with an empty preshared key file listed none and set
    the tunnel up, and with a key listed it.
  - `make validate`, this VM's or the gateway's, failed each of 14 faults
    planted in the files: remote
    configuration on, soularr's key from anywhere or an administrator's, a
    share, scripts on events, soularr's web interface on, its FLAC against
    Standard, its download filter off, `soulseek` without `music`,
    SABnzbd's two keys alike, a Usenet indexer with seeders, SABnzbd's
    port unpublished, gluetun's preshared key unbound, and a preshared key
    that is none.
  Not run: on the VM, Soulseek's sign-in and a search through slskd, an
  album through soularr into Lidarr, a real provider and indexer, and
  Homarr's SABnzbd integration.

- **Every pin at its newest release a ninth time, on 2026-12-02**, as the
  owner asked, with the round of the gateway's docs/records.md, section 7bb:
  Tdarr to 3.11.00, built that day, Unpackerr to 1.1.0, and Radarr 7.0.3
  and Jellyfin 12.4 each rebuilt under its tag, as linuxserver's builds
  ls329 and ls62. Read: Unpackerr's 163 commits, Tdarr's image against
  3.10.00's, the rebuilds' packages, and each file cited here at both tags,
  which hold (docs/decisions.md, rows 30, 31, 92 and 93), and every
  citation here moved. Run, on a test host's Docker, removed afterwards,
  each with the stack's flags:
  - Tdarr 3.11.00 as built here, in 89 seconds: the build's own checks
    passed, and its page asks `/monaco/vs` and no jsDelivr. Its first nine
    of 16 layers are 3.10.00's, a base built on 2026-11-12 and under every
    release since 3.08.00, which carries jellyfin-ffmpeg8 8.1.2 where
    3.03.00's carried jellyfin-ffmpeg7 7.1.4, a change docs/decisions.md,
    row 30, missed at 3.08.00 and now records. Run from empty, it refused
    anonymous API calls with 401, took the key, registered the internal node
    and reported its Rust server `good` at 3.11.00. It logged 3.10.00's
    five errors and six more, each from this test host: its key and
    version checks at start refused the proxy's certificate, and its
    encoder check wanted a plugin the updater could not fetch.
  - Unpackerr 1.1.0 drops the general `delete_delay`, which this file never
    set, a Starr app's own staying 5 minutes, and adds Syncthing's folders
    and a hook's `gate`, neither used here. It leaves `.img` packed in watch
    folders alone, turns MPTCP off on its listeners, declares 5656 in its
    image and moves xtractr from v0.8.0 to v0.10.0. `password.go` and
    `webserver.go` are 1.0.1's, and `historyfile.go` still writes nothing
    while `keep_history` is 0. On the rendered file, against stand-ins for
    Sonarr and Radarr each holding one finished download: both were
    extracted within 15 seconds, under `UMASK` 002 at 664 and 775 and under
    022 at 644 and 755, every file `PUID`'s. Unpackerr ran as `PUID` with
    no capability and `no_new_privs`, listened on nothing, wrote nothing in
    `/config`, asked the stand-ins only for their queues with the right key,
    logged no error and stopped with exit 0.
  - Unpackerr refuses a Starr app's archive that would unpack to more than
    7.5 times its size, a cap no setting changes for them
    (`pkg/unpackerr/start.go` and `handlers.go` at 1.0.1 and 1.1.0 alike),
    where `max_ratio` is a watch folder's alone. The test's first archives,
    of text packed some 50 to 1, were refused, and archives of random data,
    which pack as video does, were not.
  - Radarr 7.0.3.10918's new build on Alpine 3.24.4 and .NET 10.0.15, its
    OpenSSL at 3.5.9-r1, libxml2 at 2.13.9-r5, shadow at 4.20.4-r0 and zstd
    at 1.6.0-r1, from an empty `/config` with the stack's capabilities,
    account and Forms authentication: `/ping` answered in 15 seconds, 401
    without the key and with a wrong one, 200 with it, a browser's `/` sent
    to `/login`, and an XHR without a session answered 401. It logged
    errors only for its own server, whose certificate this test host's
    proxy replaces.
  - Jellyfin 12.4's new build, its libexpat, SQLite library and tzdata
    moved, the last to 2026f, and jellyfin-ffmpeg8 8.1.3 kept with its
    chromaprint muxer, from an empty `/config`: healthy in 8 seconds by the
    stack's check, its 61 migrations applied, run as `PUID`, every file
    under `/config` `PUID`'s, and no error.
  Not run: on this VM, its card or its disks, Tdarr's transcodes, and
  Unpackerr against the real Starr apps.

- **The copy off the VM against S3, on 2026-12-02**, against SeaweedFS 4.56's
  S3 gateway with versioning on, as the gateway's docs/records.md, section
  7bc, records it, with rclone 1.60.1 and age 1.1.1 as Debian 13 ships them
  and this VM's push and `../tools/offbox-verify.sh` from the tree. The scope
  docs/01-proxmox.md, section 4, gave had every upload refused: rclone 1.60.1
  sends an ACL with each, `private` when none is set, which needs
  `s3:PutObjectAcl`, and reads each upload's head back by the version it
  returned, which needs `s3:GetObjectVersion`. The push now passes
  `--s3-acl bucket-owner-full-control`, and the page grants both,
  `s3:PutObjectAcl` for that ACL alone. Under that scope, a 12 MB archive
  went in three parts of 5 MiB and the push exited 0, its probe's delete
  refused. A second run with nothing new probed again, exit 0, the read-back
  passed, and the copy, fetched with the key and decrypted, was the archive
  byte for byte. Under a key that could delete, `--force` pushed and then
  failed, exit 1. Not run: on this VM, or against B2 or AWS itself.
