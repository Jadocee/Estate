# 7. Known gaps

The gaps still open on the media VM. Each keeps its number, so a reference
such as "section 7, item 17" reads here. A gap that closes is removed, and
its fix is described where it now lives. A new gap takes the next number,
59.

### 5. No GPU has run here

The test environment has no GPU. `tools/quadlet.py` renders the Intel file,
but it has not met an iGPU. The NVIDIA card's CDI spec, which the host step
has `nvidia-ctk` write, has not met a card either: only Podman's refusal
without one was seen (docs/05-operations.md). `jellyfin-transcode.sh` ran
with a stand-in for the card, an `nvidia-smi` and a wrapper around
jellyfin-ffmpeg that answers NVENC and CUDA calls, refusing the codecs it is
told to as NVDEC and NVENC refuse them. The samples it decodes were made by
the real FFmpeg for all twelve names, and the tone-mapping filter's options
were checked against it (docs/records.md). The card's own answers are first
seen on the VM, by `make transcode` there.

### 6. Seerr's Quick Connect has not run from a session Authentik opened

The plugin's sign-in has run over TLS to the pinned Authentik, through the
gateway's routes under the run's CA, with the plugin's three "(Insecure)"
switches off (docs/records.md). In the house the plugin reaches
`https://auth.${DOMAIN}` under the gateway's certificate, which
`jellyfin-sso.sh --check` proves on every smoke run. Seerr's Quick Connect
sign-in ran against Jellyfin directly, approved from a session signed in by
password rather than through Authentik.

### 7. Intro Skipper's detection has not run on real episodes

The test library held none. Its install, its load, its scheduled tasks and
every converge path ran, and it found the intros of generated episodes, a
melody shared at one offset among sounds of their own (docs/records.md). Not
run: real episodes, with their credits, recaps and previews.

### 18. Sign-in has not run through the Pi itself

It ran in the sandbox: Jellyfin under its unit, behind the gateway's rendered
routes and middlewares on its Traefik, against the pinned Authentik with the
gateway's blueprints (docs/records.md). That run differed from the house in
five ways:

- a test CA in place of Let's Encrypt's wildcard
- a link between two boxes standing for the LAN
- CrowdSec's plugin a stand-in
- neither this VM's firewall nor Proxmox's in the path
- Seerr not running behind its route.

WireGuard was not in it.

### 27. Proxmox's firewall has not run on a Proxmox host

Proxmox's packages and documentation were out of the test environment's
reach when it ran, so pve-firewall 6.0.6 and pve-common 9.2.3 ran from their
GitHub mirrors with the cluster and VM modules stubbed: its parser, its
iptables compiler and its simulator (docs/records.md). pve-firewall 6.0.7's
changes were read and not run. They touch the ARP filter's handling of
aliases, `!` entries and containers' addresses in an `ipfilter-net<N>` set,
and refuse an interface on a rule of direction forward. The file
docs/01-proxmox.md section 6 prints holds one address in that set and no
such rule.

Not run: the compiled rules loaded around a running VM, which `make smoke`
on the VM proves, and Proxmox's nftables backend, `proxmox-firewall`, which
a host may run instead and which reads the same file through its own parser.

### 31. `smoke.sh`'s ping of `ff02::1` has not run with table inet media loaded

Its runs on a kernel with IPv6 had no table inet media in the VM's
namespace. The line that accepts ICMPv6 echo replies on `LAN_IF` ahead of
the input chain's drop of invalid packets (docs/decisions.md) was proven by
its IPv4 analogue alone, since the test kernel has no IPv6
(docs/records.md). Until a run on the VM, or on a kernel with IPv6 and this
table loaded, its pass is read, not run.

### 38. The media VM's 6 GiB is reckoned, not measured

No run here has held the whole stack's memory. The core and the default
profiles are expected to idle well under 6 GiB, with Jellyfin transcoding on
the card (docs/decisions.md). `free -m` and `podman stats --no-stream` on
the VM after a week of use say whether that holds. If not, a profile goes,
or the host gets the 32 GB docs/01-proxmox.md section 1 sets out.

### 39. The banner has been seen in Chromium alone, and not through the gateway

Chromium drew it at 390, 844, 1280, 1920 and 2560 pixels wide, straight from
Homarr's port with sessions written into its database (docs/records.md).
Firefox and Safari were not run. Homarr's canvas rests on `zoom`, which both
support. Inside it the banner measures itself as Homarr's inset of each card
does, in pixels times the inverse scale and in percentages of the width. It
leaves out viewport units, which Chromium zooms there and another browser
might not. Through the gateway the image is one more request under forward
auth, carrying neither `ApiKey` nor `Authorization`, which the gateway's
refusal router turns away at `mediahub.${DOMAIN}`. That has not run.

### 44. qui has not run behind the real outpost

qui's published image runs with the stack's flags, and its own sign-in ran
end to end through the gateway's pinned Authentik with the stack's settings
and the test host's issuer address. The gateway's failover to qBittorrent's
page ran too (docs/records.md). Behind the gateway, a stand-in answered as
Authentik's outpost. Not run:

- the real outpost's forward auth before qui
- its sign-in through the gateway's TLS in a real browser, under Let's
  Encrypt's certificate
- qui reaching Authentik through this VM's firewall exception
- hardlink cross-seeding
- its automations and backups against real torrents.

### 46. Lidarr's and Sonarr's runtimes are behind

Lidarr 3.1.6's bundled ASP.NET Core runtime carries CVE-2026-70188 and
CVE-2026-88092 (docs/records.md). Sonarr 4.0.20 runs on .NET 6.0.13, out of
support. Each moves with its next release, behind `chain-admin` and its own
Forms sign-in until then.

### 47. Dispatcharr's nginx is behind

Dispatcharr 0.34.1's image carries Ubuntu's nginx 1.28.3-2ubuntu1.12.
Ubuntu's next build adds the fixes for five of November's nginx advisories,
in the mail proxy, HTTP/2, HTTP/3 and the resolver, none of which its
configuration uses (`docker/nginx.conf` at v0.34.1). The image built here
keeps upstream's packages apart from Redis's, so the fix arrives with
upstream's next release. It sits behind `chain-admin` until then.

### 48. The stack has not run whole, on Podman or on the VM

Each piece the move to Podman rests on ran in a Debian 13 test host, and
five of the stack's services ran there with the stack's own capability flags
(docs/records.md). Not run:

- the stack's own services on their units
- heal's repair of a member stranded otherwise
- gluetun's tunnel and its health check
- the GPU (item 5).

`make setup` then `make smoke` on the VM is the proof of each.

### 49. The download side has not run on this VM

Its converge ran on the pinned images in one network namespace standing for
gluetun's, with the internet through a test host's proxy rather than the
tunnel (docs/records.md). Not run:

- a private tracker
- an indexer through FlareSolverr, whose browser had no way out
- the indexers through Mullvad's addresses, which a site may treat otherwise
  than the test host's
- an album searched through the estate's definition, or a book through
  Bookshelf's own search
- a download completing, being imported and reaching Jellyfin
- Decluttarr acting on a download
- a torrent whose excluded file qBittorrent skipped
- a subtitle Bazarr fetched
- Profilarr's daily sync firing on its own.

`make setup`, then `make smoke`, on the VM is the proof of each.

### 50. Soulseek has not been reached

slskd ran on its pin and rendered file, and soularr against Lidarr, but the
test environment's network refused the connection to Soulseek's server
(docs/records.md). slskd's sign-in, a search and a download have not run,
nor has soularr's whole path from a wanted album to Lidarr's import.
`make setup`, an artist in Lidarr, then `make smoke` on the VM is the proof.

### 51. SABnzbd has met a stand-in provider and indexer alone

Both spoke the protocols, and a grab reached SABnzbd, but no article was
downloaded, unpacked or imported by an \*arr (docs/records.md). Homarr's
SABnzbd integration has not run.

### 52. slskd takes no incoming connection from a peer

The tunnel forwards it no port, and gluetun's one forwarded port, where a
provider gives one, is qBittorrent's. slskd reaches peers that accept
connections, and through Soulseek's server those that ask. A peer behind a
firewall of its own is out of reach both ways.

### 55. Bookshelf's and Janitorr's images are behind

Bookshelf softcover-v0.4.21.182 runs on Alpine 3.21, which Trivy reports
out of support, with curl, libxml2, libxslt and ImageSharp behind. Janitorr
v1.8.0's Tomcat 10.1.44 and Spring 6.2.10 carry flaws of authentication
bypass and code execution. Each is the newest release of its app (the
estate's docs/estate-audit-2026-12-06.md, finding 6). Bookshelf sits behind
`chain-admin`. Janitorr publishes no port and has no route, so only the
containers on its networks reach it. Each closes with a release on current
packages, which Renovate moves in.

### 56. Aurral has met no real sign-in or download

Aurral ran on its pin against each client on its pin, and each test passed
through Aurral (docs/records.md). No one has signed in to it through
Authentik's client `aurral`, which the gateway's `make validate` compares
with this directory but no Authentik has applied with Aurral beside it. No
album has reached its library through a client, and no Soulseek login has
been made (item 50). Its discovery has not read the internet's music data.
Each is first seen on the VM, where `make smoke` runs Aurral's tests daily.

### 57. Aurral's Subsonic API takes thousands of password guesses an hour

Aurral allows ten failed sign-ins a quarter hour at `/api/auth/login`, but
its Subsonic API at `/rest` falls only under its limit on every request,
5000 a quarter hour from one address (`backend/app.ts` at v3.3.0). A wrong
password there answers 200 with the error in the body
(`backend/routes/subsonic.ts`), so CrowdSec cannot see it either. That is
20,000 guesses an hour from one address inside `chain-internal`, which
admits only the LAN and the VPN. `TRUST_PROXY` keeps the address the Pi
names, so a forged one cannot reset the count, and `aurral-subsonic` writes
no access log, so no guess or password is kept. A limit at Traefik sized to
a player's bursts of covers would allow nearly as many. It closes with a
limit on failures in Aurral, or a long password for each account a player
signs in with.

### 58. Dispatcharr's own Postgres is 17, at its defaults

Dispatcharr's all-in-one image installs PostgreSQL 17 from Postgres's own
repository (`docker/DispatcharrBase` at v0.34.1), and its entrypoint
starts it with `pg_ctl`, a port its only setting
(`docker/entrypoint.sh`). So it runs neither the estate's major nor
`config/static/postgres/start.sh`, which sizes every other Postgres to its
host and refuses an empty cluster beside a full one (the estate's
docs/decisions.md, Every Postgres starts through one start script). Its
database holds channels, guide data and recordings' metadata, small
enough that the defaults cost little, and the image built here changes
Redis alone. It closes with upstream's modular mode, whose Postgres runs
in a container of its own, which would then be a `postgres` image through
the script, Dispatcharr's data carried to it by a dump and replay.

