# Installing

## 1. The VM

A Debian 13 VM built as docs/01-proxmox.md describes, holding `VM_MEDIA_HOST`
on `LAN_IF`, with `DATA_ROOT`'s filesystem mounted.

Nothing more is installed by hand. `setup.sh`'s first step, `packages`,
installs every package the VM runs outside its containers, as
`../tools/host-packages.txt` lists them and the estate's
[docs/facts.md](../../docs/facts.md) shows them: Podman with netavark,
aardvark-dns, crun, conmon and catatonit, then nftables, Python with PyYAML,
curl, sudo, the guest agent, age, rclone and the rest. All are Debian's own,
each at least the release the list names and newer as unattended-upgrades
brings it. `make reload` runs the step again, so a floor raised in the
repository reaches the VM at its next reload, and `make smoke` fails a package
below its floor. A VM that still has Docker's engine is refused:
`../tools/from-docker.sh` moves it to Podman
([docs/podman.md](../../docs/podman.md)).

The operator, the account that runs `setup.sh` and owns `.env`, needs sudo:
the stacks run under root's Podman, as systemd units, and each step that
touches them asks for root itself.

## 2. The gateway side

On the Pi, set the gateway's `VM_MEDIA_HOST` to this VM's address and its
`MEDIA_PROFILES` to a copy of `COMPOSE_PROFILES` here, then run `make reload`
there. The gateway ships its VMs' addresses empty, and while this one is empty
it routes nothing here and watches none of it (the gateway's
docs/08-proxmox.md, section 13). Once it is set, `media`, `qbit`, `prowlarr`,
`sonarr` and `radarr` are routed to `VM_MEDIA_HOST`, and AdGuard's
`*.${DOMAIN}` rewrite already sends every name to the Pi. The optional
services have routes of their own in the gateway's
`config/templates/traefik/dynamic/media.yaml.tmpl`, and a route whose service
is not running answers 502. `DOMAIN` is the gateway's private zone: none of
these names resolve off the LAN or the tunnel, and none is published. From
outside the house, connect WireGuard first.

Check that the shared values agree. `VM_MEDIA_HOST`, `PI_LAN_IP`,
`ADMIN_SUBNET` and `DOMAIN` carry the same names in both directories' `.env`
and must hold the same values. `COMPOSE_PROFILES` here must equal
`MEDIA_PROFILES` there. With this directory beside the gateway's, the
gateway's `make validate` compares all of them and fails on a difference. It
also compares the ports and each monitor's service, profile and health path.
It holds Jellyfin's, Homarr's and qui's client IDs and secrets to the ones the
gateway declares, and Jellyfin's groups to those its application admits.

Authentik already holds Jellyfin's side. The gateway's blueprints declare its
OpenID client, `jellyfin`, and the groups `jellyfin-users` and
`jellyfin-admins`, and the gateway's setup generated the client's secret as
`JELLYFIN_OIDC_CLIENT_SECRET`. Nothing is created in Authentik by hand.

Authentik holds Homarr's side too, for the `homarr` profile. The OpenID client
`homarr` admits `jellyfin-users` and `gateway-admins`, and its secret was
generated as `HOMARR_OIDC_CLIENT_SECRET`. The route `mediahub.${DOMAIN}` is on
`chain-household`, which every LAN device and WireGuard peer reaches through
Authentik.

The `logs` profile runs Dozzle's agent, through which the gateway's Dozzle
reads this VM's logs. The gateway's setup made the pair the two authenticate
each other with, as `DOZZLE_AGENT_CERT` and `DOZZLE_AGENT_KEY`, and its
`make dozzle-pair` makes one for a `.env` that holds none. Copy both lines
into this `.env`. On the gateway, set `DOZZLE_REMOTE_AGENTS` to this VM's
address and port 7007, for example `192.168.0.22:7007|media`, and add `logs`
to its `MEDIA_PROFILES`. Its `make validate` then compares the pair, the
agent's release and its monitor, and its `make smoke` asks the agent whether
it accepts the pair.

Authentik holds qui's side as well, for the `qui` profile. Its OpenID client,
`qui`, admits `gateway-admins` alone, as every admin route's application does,
and its secret is the gateway's `QUI_OIDC_CLIENT_SECRET`. qBittorrent's route,
`qbit.${DOMAIN}` on `chain-admin`, answers with qui while qui answers its
health check, and with qBittorrent's own page otherwise.

## 3. Configure and install

```bash
sudo mkdir -p /opt/selfhost && sudo chown "$USER": /opt/selfhost
git clone --filter=blob:none --sparse https://github.com/Jadocee/Estate.git /opt/selfhost
git -C /opt/selfhost sparse-checkout set media tools   # this VM's directory, and the scripts hosts share
cd /opt/selfhost/media
cp .env.example .env && chmod 600 .env
$EDITOR .env
```

Fill in the addresses, the paths, `COMPOSE_PROFILES` and the VPN section. Put
your public key in `ADMIN_SSH_KEYS` as your `.pub` file holds it, Ed25519,
ECDSA or RSA of 3072 bits or more. The `host` step adds it to your
`authorized_keys`, then holds SSH to the estate's policy, which admits keys
alone (the gateway's docs/03-security.md, SSH on every host). Without a key
there, password logins stay on and `make smoke` fails. Leave the secrets
empty: the `env` step generates each one, and adopts the key an \*arr already
holds if you are bringing an old configuration across (docs/05-operations.md,
migrating). For the VPN, take the WireGuard private key and address from your
provider's configuration generator. For Mullvad, that is the account page's
WireGuard configuration, for one device.

```bash
make setup
```

| Step | Runs as | What it does |
|---|---|---|
| `packages` | root | every package the VM runs outside its containers, Podman's among them, at or above its floor in `../tools/host-packages.txt`. It refuses a VM that still has Docker's engine, and runs again at each `make reload` |
| `preflight` | you | the tools, and that `LAN_IF` really holds `VM_MEDIA_HOST`, then `/dev/net/tun` and the device or toolkit the GPU file needs |
| `env` | you | generates every empty secret, or adopts the one an app already holds: an \*arr's, qBittorrent's or SABnzbd's from its configuration, Seerr's and Bazarr's from their settings once each has made one. It never replaces one bound to existing state |
| `validate` | you | `scripts/validate.sh`, the same gate as `make validate` |
| `host` | root | the account, the trees, Podman's settings and API socket, the five networks, NVIDIA's CDI spec with `compose.gpu-nvidia.yaml` and the secret files containers read: gluetun's key, qui's session secret with `qui` on and the Dozzle agent's pair with `logs` on. Then the OS baseline, `../tools/host-baseline.sh`: unattended-upgrades for Debian's security suite and point updates, rebooting at `HOST_REBOOT_TIME` when they need it, sudo-rs as sudo once it reads the policy cleanly (`../tools/sudo-rs.sh`) and SSH, installed if missing and held to the estate's keys-only policy once an account that can sudo holds a key, which it asks for on a terminal |
| `firewall` | root | applies `table inet media`, then waits for you to type `keep` |
| `seed` | root | qBittorrent's account, key, binding and static forwarded port. Jellyfin's known proxy. With `usenet` on, SABnzbd's port and keys |
| `stack` | root | pulls the pinned images, and pulls or builds those made here. Before Homarr or qui first serves anyone, it makes their accounts and Homarr's key (steps 7 and 10 below). Then it brings the units up and waits for every container |
| `downloads` | you | the download side from `config/static/downloads/downloads.yaml` (step 1 below): the login of Prowlarr and each \*arr that has none, qBittorrent's categories, each \*arr's root folder, client and release profiles, then Prowlarr's applications, FlareSolverr proxy and indexers, each tested as it is saved. Each \*arr's Jellyfin connection follows once `JELLYFIN_API_KEY` exists (step 3 below). With their profiles on, it wires Profilarr, Seerr once its setup is done (step 6 below), Bazarr (step 8 below), qui (step 10 below), SABnzbd and slskd as well |
| `seeding` | you | sets qBittorrent's share limit through its API from `QBITTORRENT_SEED_RATIO`, by default 0, so each torrent stops as it completes. It then fails a force-started torrent that is seeding. With the limit at 0, it also fails a torrent not marked private that seeds on by share limits of its own or its category's, a public indexer in Prowlarr with a Seed Ratio and a private one without. With `autobrr` on, once `AUTOBRR_API_KEY` exists (step 11 below), it fails an autobrr action that would stop a private tracker's torrent short of that indexer's Seed Ratio or Seed Time, or of a longer Pack Seed Time |
| `sso` | root | Jellyfin's sign-in through Authentik (step 5 below). It says it is skipping until `.env` holds the provider's client. Configured, it waits up to fifteen minutes (`SSO_WAIT`, in seconds) for the gateway's Authentik to answer, saying what stands in the way |
| `plugins` | root | Intro Skipper, Jellyfin's other pinned plugin: installed from its release only if it matches its pinned SHA-256, with Jellyfin restarted once, then read back from Jellyfin's API once `JELLYFIN_API_KEY` exists. `JELLYFIN_INTRO_SKIPPER=false` removes it. It fails anything in Jellyfin's plugins directory that is neither a pinned plugin nor Jellyfin's own, and removes none of it. It runs after `sso`, which installs the SSO plugin and replaces its previous version once its pin moves |
| `dashboard` | root | Homarr's groups, boards, permissions and integrations from `config/static/homarr/dashboard.yaml` (step 7 below). It says it is skipping with the `homarr` profile off. It waits up to `SSO_WAIT`, as `sso` does, for Authentik to answer Homarr |
| `transcode` | root | with `compose.gpu-nvidia.yaml`, proves every codec `JELLYFIN_HW_DECODE` and `JELLYFIN_HW_ENCODE` name on the card, inside Jellyfin's container, then sets Jellyfin to transcode on it once `JELLYFIN_API_KEY` exists (step 4 below). Without the NVIDIA file it says so and does nothing |
| `schedule` | root | the heal, backup, drill, smoke and health timers, and once configured the off-box push and its check |
| `smoke` | root | proves the result |

At the `firewall` step, open a second SSH session before typing `keep`: if the
new session cannot connect, let the 120 seconds run out and the previous table
comes back. A step that fails names the command that resumes from it.

## 4. First run, app by app

The order below avoids doing anything twice. Every URL is the gateway's route,
from a machine in `ADMIN_SUBNET` or on WireGuard. Each admin route asks for an
Authentik session first and then for the app's own login.

1. **The download side** is wired by the `downloads` step from
   `config/static/downloads/downloads.yaml`, and `make downloads` puts it back
   whenever an app's UI has changed it (docs/03-services.md, downloads).
   Prowlarr and each \*arr get the login `ARR_USER` with `ARR_PASSWORD`: with
   Forms required and no account, their pages admit no one. qBittorrent gets
   the file names it never downloads and the categories `tv`, `movies`,
   `music` and `books`, each saving to `/data/torrents/<category>`, as well as
   `manual` for what Prowlarr's search page grabs. Each \*arr gets its root
   folder in `/data/media` and qBittorrent as its client, by qBittorrent's API
   key, in its own category. Prowlarr gets an application for each \*arr, its
   own qBittorrent client and the declared indexers, with the priorities and
   minimum seeders it hands every \*arr, as well as its FlareSolverr proxy
   with the `flaresolverr` profile on. With the `profilarr` profile on,
   Profilarr gets the login `ARR_USER` too, and syncs the declared quality
   profiles into Sonarr and Radarr daily (docs/03-services.md, Profilarr).
   Sign in at each \*arr's and Prowlarr's route as `ARR_USER`.
   `https://qbit.${DOMAIN}` answers with qui while qui runs (step 10 below),
   and otherwise with qBittorrent's own page, where you sign in as
   `QBITTORRENT_USER`. Leave qBittorrent's Seeding Limits alone: the `seeding`
   step sets them from `QBITTORRENT_SEED_RATIO`, and the next `make reload`
   would put them back.
2. **Where downloads come from** is the household's choice, and what may
   lawfully be fetched stays the household's to judge. The file ships five
   public indexers chosen by reputation, so the chain can be tried from the
   first install (docs/03-services.md, where downloads come from). Among them
   is the Internet Archive, a library of films, television, music and books
   mostly in the public domain, which Prowlarr searches through the estate's
   own copy of its definition (docs/03-services.md, the Internet Archive's
   releases). Add another under `indexers:` by its Prowlarr definition's name,
   with any account in `.env` as `${NAME}`, then run `make downloads`. Nothing
   here seeds, by the household's rule (`seeding: false`), so `make validate`
   refuses a private tracker, where every download would be a hit-and-run.
   Joining one takes `seeding: true`, `private: true` and a `seed_ratio` or
   `seed_time` for it. Usenet, with the `usenet` profile on, needs the
   household's news provider in `.env` (`SABNZBD_SERVER_HOST` and its account)
   and an indexer with an account, declared with `usenet: true` as the file's
   own example shows. Soulseek, with the `soulseek` profile on, needs nothing:
   the `env` step makes slskd's account, and soularr searches for each album
   Lidarr wants once an artist is added there.
3. **Jellyfin in each \*arr** needs nothing by hand: once step 4 has put
   `JELLYFIN_API_KEY` in `.env`, `make downloads` connects Jellyfin to
   Sonarr, Radarr and Lidarr, each tested against it, so a new import
   appears without a library scan.
4. **Jellyfin** at `https://media.${DOMAIN}`: run the wizard, then add
   libraries at `/data/media/movies`, `/data/media/tv` and
   `/data/media/music`. The account the wizard makes stays the one local
   administrator, with a long password and a name that does not begin `sso-`
   (docs/03-services.md): it is the way in while Authentik is down. The Pi is
   already a known proxy. With an Intel or AMD GPU, set Dashboard, Playback,
   Transcoding to VAAPI or QSV, with the device `/dev/dri/renderD128`. Make an
   API key (Dashboard, API Keys) and put it in `JELLYFIN_API_KEY`. The `sso`,
   `plugins` and `transcode` steps use it, as do each \*arr's connection,
   Janitorr and Homarr's widget. With the NVIDIA card, run `make transcode`
   once the key is in `.env`, and leave that page to it: it proves each codec
   in `.env` on the card and sets the page to match (docs/01-proxmox.md,
   section 3). Intro Skipper, from the `plugins` step, needs nothing here: it
   analyses each episode in the background, and by default every device then
   offers to skip intros and credits (docs/03-services.md).
5. **Single sign-on**: copy the gateway's `JELLYFIN_OIDC_CLIENT_SECRET` into
   `JELLYFIN_SSO_CLIENT_SECRET` (`JELLYFIN_SSO_CLIENT_ID` ships as
   `jellyfin`), then run `make sso`. It installs the pinned plugin and
   restarts Jellyfin once. It then configures the provider, puts "Sign in with
   Authentik" on the login page, checks that Quick Connect is on and proves
   that Jellyfin can read Authentik's discovery document. While the gateway is
   still coming up, it waits for that for up to fifteen minutes, and says each
   minute what it is waiting on: a name that does not resolve, nothing
   listening, a certificate not yet issued, Authentik starting or Authentik
   without the `jellyfin` application the gateway's blueprints declare. A 403
   refusal or a wrong issuer ends the wait at once, since waiting cannot fix
   either.

   People join by invitation: on the Pi, `make invite FOR=<name>` prints a
   link that works once and expires. Whoever opens it chooses a username and a
   password, or Apple, Google or GitHub where the gateway offers them, then
   enrols a passkey or TOTP. They land in `jellyfin-users` unless the link
   names other groups (the gateway's docs/01-install.md). To make someone a
   Jellyfin administrator as well, add them to `jellyfin-admins` in Authentik,
   under Directory, Groups. Sign in with the button: Authentik asks for the
   password, or hands over to the provider, then asks for the second factor.
   On a television or phone app, choose Quick Connect: the app shows a code.
   Approve it from the browser, in your user menu, Quick Connect. Someone in
   neither group is refused, the gateway's own `akadmin` included. After
   someone's first sign-in, run `make sso` again: the plugin makes each
   account with no password, and `make sso` gives it a random one
   (docs/04-security.md).
6. **Seerr** (`requests`) at `https://requests.${DOMAIN}`: set it up with
   Jellyfin at `http://jellyfin:8096` as the local administrator, which only
   that administrator's password can do. Then run `make reload`. The `env`
   step adopts Seerr's key from its settings, and the `downloads` step adds
   Radarr and Sonarr to Seerr with their root folders and the quality profile
   `downloads.yaml` names under `requests:`, 1080p Balanced as shipped, which
   Profilarr syncs. It then turns Seerr's local sign-in off, so the household
   signs in with Jellyfin by Quick Connect and every account still comes from
   Authentik.
7. **Homarr** (`homarr`): copy the gateway's `HOMARR_OIDC_CLIENT_SECRET`
   into `HOMARR_SSO_CLIENT_SECRET` (`HOMARR_SSO_CLIENT_ID` ships as
   `homarr`) and add `homarr` to `COMPOSE_PROFILES`, then run `make reload`.
   The `env` step makes `HOMARR_SECRET_ENCRYPTION_KEY`. The `firewall` step
   loads Homarr's exception (the Pi's 443 for Authentik) and waits for
   `keep`. The `stack` step makes Homarr's only local account,
   `homarr-converge`, and its key, `HOMARR_API_KEY`, on a one-off that
   publishes nothing, before Homarr serves anyone from its database. The
   `dashboard` step declares the rest. On the Pi, add `homarr` to the
   gateway's `MEDIA_PROFILES` and run `make reload` there, so Uptime Kuma
   watches it. Then open `https://mediahub.${DOMAIN}` from any LAN device or
   WireGuard peer. Authentik asks for the password and the second factor,
   and Homarr opens on the media board for `jellyfin-users` and on the admin
   board for `gateway-admins`. Authentik refuses anyone in neither group.
   Each board opens under the household's banner, the image beside the
   declaration that `header:` names. Nothing is set in Homarr's own UI: edit
   `config/static/homarr/dashboard.yaml`, or `custom.css` beside it for the
   look, then run `make dashboard` (docs/03-services.md, Homarr). Its
   `costs:` ship as `null`, so the media board's cost summary shows dashes
   until the household's figures are in. Jellyfin's, Seerr's, Jellystat's,
   autobrr's and Bazarr's widgets wait for their keys, which each app makes
   after its first start: `make validate` names each one that is empty and
   where to get it. Put it in `.env`, then run `make dashboard`.
8. **Bazarr** (`subtitles`) needs nothing by hand: `make reload` adopts its
   key from its settings into `BAZARR_API_KEY`, and the `downloads` step then
   gives it the login `ARR_USER` and connects Sonarr and Radarr. It also sets
   the languages and providers `downloads.yaml` names, with a language profile
   for each new series and film. Bazarr ships with no login, and with none
   hands its key to anyone who opens it, which `make smoke` fails. Sign in at
   `https://bazarr.${DOMAIN}` as `ARR_USER`.
9. **Tdarr** (`tdarr`): open `https://tdarr.${DOMAIN}` and sign in as `admin`,
   with `TDARR_API_KEY` from `.env` as the password: Tdarr makes that account
   at its first start, and registers no one. Change the password in Tdarr if
   you like. The key keeps its access to the API, which the internal node and
   `make smoke` use. Add its libraries under `/data/media`, with the transcode
   cache at `/temp`.
10. **qui** (`qui`), qBittorrent's frontend at `https://qbit.${DOMAIN}`, needs
    nothing by hand. With `qui` in `COMPOSE_PROFILES`, as shipped, the `env`
    step makes `QUI_SESSION_SECRET` and `QUI_PASSWORD`. The `stack` step makes
    qui's one account, `QUI_USER`, on a one-off that publishes nothing, before
    qui first serves anyone: its setup page would make it for whoever opened
    it first. The `downloads` step then gives qui its instance: qBittorrent at
    `http://qbittorrent:8080` by `QBITTORRENT_API_KEY`, with Local Filesystem
    Access, since qui sees `/data/torrents` as qBittorrent does. Its Orphan
    Scan's grace is 1440 minutes with Auto-cleanup off, so an extract
    Unpackerr made is imported before a scan lists it (docs/03-services.md).
    Copy the gateway's `QUI_OIDC_CLIENT_SECRET` into `QUI_SSO_CLIENT_SECRET`
    and run `make reload` again: qui then signs administrators in through
    Authentik, with its password form hidden. Until then, sign in with
    `QUI_USER` and `QUI_PASSWORD`. A password changed in qui stays, and
    `make downloads` then leaves qui's instance as it is, saying so. On the
    Pi, `qui` in the gateway's `MEDIA_PROFILES` has Uptime Kuma watch it.
11. **The rest**, if enabled: set up Jellystat at `https://stats.${DOMAIN}`
    with Jellyfin at `http://jellyfin:8096`. autobrr and Dispatcharr each
    answer at their route with a login of their own, and Profilarr signs in
    as `ARR_USER`. docs/03-services.md lists every address one app is given
    for another, always a name and never `VM_MEDIA_HOST`, whose ports the
    VM's firewall keeps from every container. Once autobrr's account exists,
    make a key in its **Settings > API keys** with `filters:read`,
    `indexers:read` and `feeds:read` and no more. Put it in
    `AUTOBRR_API_KEY` and run `make seeding`: from then on the check fails
    without it, since it reads each action's seeding limits
    (docs/03-services.md, seeding).
12. **Janitorr**, only once the tokens it needs exist: `JELLYFIN_API_KEY`, and
    `SEERR_API_KEY` and `JELLYSTAT_API_KEY` with those profiles on. Put a
    local Jellyfin account for it, a program's and the one other local
    account, in `JANITORR_JELLYFIN_USER` and `JANITORR_JELLYFIN_PASSWORD`.
    Then add `janitorr` to `COMPOSE_PROFILES` and run `make reload`. It starts
    in dry-run mode: read its log for a week before setting
    `JANITORR_DRY_RUN=false`.

Then run `make smoke`. From a LAN machine that is not the Pi, make the one
check the VM cannot make of itself (docs/04-security.md):

```bash
nc -vz -w3 192.168.0.22 8989     # must time out: only the Pi reaches the stack
```

## 5. Changing things later

Edit `.env`, then run `make reload`. It runs every step but `preflight` and
`smoke`, in the install's order. It applies the firewall only when what it
would load differs from what is loaded or from what the next boot would load,
and restarts each unit the change touched. A change to Podman's settings,
which a new `DNS_SERVERS` makes, restarts every unit: a container keeps the
DNS servers it started with.

After a `git pull` that raises a floor in `../tools/host-packages.txt`,
`make reload` upgrades the package in its first step. Podman runs no daemon,
so a move of its packages leaves the containers running.

Every `up` that starts Unpackerr, Decluttarr or Janitorr also re-renders the
profile-aware configurations, so switching a profile on or off updates
Decluttarr's and Unpackerr's lists with it. A profile switched off has its
units stopped and removed by the stack step of `make reload` or `make setup`,
and by `make up`.
