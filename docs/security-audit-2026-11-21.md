# Security audit: the estate on 2026-11-21

On 2026-11-21, the request was for everything to be updated and shown to
work, for the estate's security to be audited, and for confirmation that it
is safe to run. This page is the audit and that answer. It covers all six
directories as they stand in this repository after that day's moves (the
gateway's records, §7aj), read from their Compose models with every profile
on, their scripts, workflows and Dockerfiles, and run on a test host: each
pinned image scanned, each moved image started against its stack's own
configuration, and every directory's checks run as CI runs them. No host
was reached. What the Pi, the Zero, the VMs, Proxmox and the router run is
outside it, as it was for the audit of 2026-11-16, whose open findings are
taken up again below.

The short answers:

- **It is safe to run, as far as a test host can show.** Nothing answers
  from beyond the LAN but WireGuard: every route asks for the LAN or a
  WireGuard peer, and every web interface whose image carries a fixable
  finding asks for an Authentik session as well, but Seerr's, which signs
  its users in through Jellyfin, and wg-easy's, which answers the LAN alone.
  The critical findings were each read against their image's own
  configuration and found not reached (findings 4 and 5). Under Authentik
  2026.8.6, every forward-auth host sent a request without a valid session
  to sign in. The boundary (Traefik, Squid, Unbound, AdGuard Home and its
  sync, Dozzle and Vector) carries no HIGH or CRITICAL finding with a fix,
  and Authentik only setuptools', a build tool.
- **Two findings were this tree's own, and are closed**: the floors tool
  and media's Chromium check expanded Debian's index without a bound
  (finding 1), and qui v1.36.0 brought a button that posts its logs to
  bin.getqui.com, now off, and held off by `validate.sh` (finding 2).
- **Two more were closed by the moves**: Wallos 5.11.3 asks for a session
  before its searches fetch anything (finding 3), and CyberChef's and
  Homarr's images moved to nginx 1.30.7 (finding 4).
- **What remains is upstream's.** PrivateBin's PHP is fixed in upstream's
  nightly build, not yet under the `2.1.1` tag the estate pins (finding 5).
  IT-Tools and Dispatcharr wait on their next releases for nginx's fixes
  (finding 4). Other images ship stale libraries, none reached as
  configured (finding 6). The 2026-11-16 audit's open findings stand as they
  were, but for Prowlarr's, now closed (finding 7).

## Findings

| # | Severity | Where | Finding | Status |
|---|---|---|---|---|
| 1 | Low | `tools/estate.py`, media | Debian's index expanded without a bound | **Fixed** |
| 2 | Low | media | qui v1.36.0 can post a problem report, its logs with it, to bin.getqui.com | **Fixed**: off, and held off |
| 3 | Low | personal | Wallos to 5.11.2 ran its logo and payment searches for a caller signed out | **Fixed** by 5.11.3 |
| 4 | Medium | apps, media | nginx's November advisories, six of them CRITICAL | **Fixed** in CyberChef and Homarr, and in IT-Tools on 2026-11-23. Open in Dispatcharr, not reached |
| 5 | Medium | apps | PrivateBin 2.1.1 on PHP 8.5.12, four advisories CRITICAL | **Fixed** on 2026-11-27, by the tag's rebuild on PHP 8.5.13 |
| 6 | Low | every VM, the Pi | Other images' libraries | Open: upstream's. Not reached as configured |
| 7 | as before | media, gateway | The 2026-11-16 audit's open findings | Prowlarr's closed. The rest as they were |

### 1. Debian's index without a bound: fixed

`tools/estate.py floors`, which the Pi runs every six hours for the
dashboard's Host packages tile, and media's `check-tags.sh`, which reads
Debian's security index for FlareSolverr's Chromium, each expanded the
index's xz stream whole. Each reads deb.debian.org over TLS, so only a
broken mirror or a broken TLS could send a hostile stream, but a few
kilobytes of xz can expand to gigabytes, and the Pi's memory is DNS's too.
Now `estate.py` refuses a stream that would expand past 256 MiB (Debian's
largest index, trixie's main suite, is some 50 MB), and media's check one
past 64 MiB, each reading at most 64 or 16 MiB of it. Run: a 44 KiB stream
that expands to 300 MiB was refused, and the real indexes read as before,
Debian's twenty-three floors current and Chromium current.

Neither checks the index against Debian's signed Release file. A forged one
could at most name a version that apt, which does check, then refuses to
find: `make reload` would fail on a floor raised to it, and install nothing.

### 2. qui's problem reports: fixed

qui v1.36.0 added Report a problem: once an experimental switch is on in its
settings, a click sends a report, logs and all, to bin.getqui.com
(`internal/api/handlers/problem_reports.go` at v1.36.0). The switch is off
until an administrator turns it on, so nothing had been sent, but one click
would have. qui now runs with `QUI__PROBLEM_REPORTS=false`, with which every
report route answers 403: run with the switch on, a report's facts answered
403, "Problem reports are off in the qui config", and with it `true` were
served. media's `validate.sh` fails a model that does not set it.

### 3. Wallos's searches without a session: fixed by 5.11.3

Wallos to 5.11.2 answered its logo search and its payment search, each of
which fetches from a third party on the caller's behalf, to a caller with no
Wallos session. Forward auth had kept both to the couple here, so the
exposure was upstream's more than this estate's. 5.11.3, a security
release, answers both with 401 to anyone signed out, fetches over HTTPS
alone with three redirects at most, and throttles password sign-ins by
address, which `OIDC_DISABLE_PASSWORD_LOGIN` leaves unreached here. Run as
built here: its logo search asked GitHub alone, and both searches answered
401, "Session expired.", signed out (personal/'s records, the item of that
day).

### 4. nginx's November advisories: fixed in two images, not reached in two

nginx 1.30.6 and 1.30.7 fix nine advisories, six of them CRITICAL in Trivy's
count. They are use-after-free in the mail proxy, in HTTP/3, in HTTP/2 and in
the resolver, an HTTP/2 flow-control overflow, a use-after-free when
asynchronous I/O serves a Server Side Includes page, heap overflows when `alias`
meets `rewrite` and `$request_filename` and when a regex `map`'s captures are
read before its value, and a denial of service over TLS. CyberChef 11.6.0 and
Homarr v2.14.0 moved their images to 1.30.7, and both moves are taken (§7aj).

Two images still carry an older nginx. IT-Tools 2026.10.25, built here over
upstream's image, has 1.30.5. Dispatcharr 0.34.1 has Ubuntu's
1.28.3-2ubuntu1.12, to which Ubuntu's next build adds five of the fixes.
Each was read against its own configuration. IT-Tools' nginx listens for
plain HTTP/1.1 on 8080, with no TLS, HTTP/2, HTTP/3, mail, resolver, SSI,
asynchronous I/O, `alias` or `map`, its access log in the stock format and
none of the image's optional modules loaded. Its other findings, Brotli's
decoder, Expat, libxslt and curl, are in libraries only curl and the
image's unloaded modules use. Dispatcharr's nginx listens for plain HTTP/1.1
alike, with none of the mail proxy, HTTP/2, HTTP/3 or resolver its five
need (`docker/nginx.conf` at v0.34.1). So no advisory is reached, and each
sits behind `chain-household` or `chain-admin`. Each moves with its next
release, which `check-tags.sh` reports and Renovate proposes.

Should IT-Tools' be wanted sooner, its site could be copied over
`nginxinc/nginx-unprivileged` at 1.30.7, pinned by digest, which Renovate
then moves: closed today, at the cost of owning the server configuration
upstream ships with the image. Dispatcharr's is Ubuntu's package inside
upstream's image, which its next release rebuilds.

2026-11-23: IT-Tools 2026.11.22 runs nginx 1.31.9, and that move was taken
(the gateway's records, §7ak). Dispatcharr's nginx stays open.

### 5. PrivateBin's PHP: open, upstream's

PrivateBin 2.1.1's image runs PHP 8.5.12. PHP 8.5.13 fixes eight
advisories, four of them CRITICAL: code execution through a session
serialiser mismatch and through partly overwritten session files, PHP-FPM
request smuggling through a request body the script left unread, and a
use-after-free in the time zone cache, and, HIGH, a use-after-free at an
interrupted session's shutdown, PHP-FPM's epoll use-after-free, a local
privilege escalation, and folded response headers and mixed-case HTTPS
addresses in PHP's own HTTP client.

None is reached as PrivateBin runs here. Read in the pinned image, nothing of
PrivateBin's starts a session (the one session handler in it is the AWS SDK's
for DynamoDB, which the Filesystem model never loads), and `session.auto_start`
is off. nginx hands each request to PHP-FPM on a connection of its own, with no
`fastcgi_keep_conn`, so no unread body is left for a request after it.
PrivateBin names no time zone, PHP's being UTC from its own ini, and the classes
that do belong to the cloud storage backends, which are not configured. No URL
shortener is configured, so PrivateBin fetches nothing. It sits behind
`chain-household`.

Upstream has rebuilt it: its nightly build of 2026-11-21, tagged `latest`,
is PrivateBin 2.1.1 on PHP 8.5.13, and Trivy finds no HIGH or CRITICAL
finding with a fix in it. But upstream's `buildx.sh` moves a version tag
only when its maintainers push a git tag, as they did on 2026-11-19 for
nginx 1.30.7, and none names PHP 8.5.13 yet. The estate pins release tags,
not `latest`, so that Renovate can read a version.

The options:

- **Wait for the tag**: once upstream tags the rebuild, `2.1.1` moves with
  it, and Renovate's Monday digest group proposes the new digest, which
  `make reload` takes. Recommended, since nothing is reached meanwhile.
- **Rebuild it here**, upstream's image with Alpine's PHP at 8.5.13 or later,
  as FlareSolverr's Chromium is: closed today, at the cost of another image
  built here and its reproducibility between builds.
- **Switch the `paste` profile off** where PrivateBin goes unused.

2026-11-23: the `2.1.1` tag still names the build of 2026-11-19, on PHP
8.5.12, so this stays open.

2026-11-27: upstream tagged its rebuild of 2026-11-23 as
`2.1.1-alpine3.24-php8.5.13`, and `2.1.1` names it, so the pin moved with it
(the gateway's records, §7am). It runs PHP 8.5.13, and Trivy 0.76.2 finds no
CRITICAL in it, where the build before had 44. Six HIGH remain, all
libxml2's, and PrivateBin's own code calls no XML parser: only the library of
its Google Cloud backend does, and that backend is not configured. This is
closed.

### 6. Other images' libraries: open, upstream's

Trivy's counts remain noisy: `linux-libc-dev`'s headers (Tdarr, Profilarr,
Linkding), Go's standard library in `gosu` (Postgres, MariaDB), in Uptime
Kuma's health-check helper and in Renovate's copy of the Docker CLI,
`x/crypto`'s SSH packages in gluetun and in wg-easy's AmneziaWG, neither of
which speaks SSH, and `yq` in CrowdSec's image are not reached at run time.
Of the rest, each was read against how it runs here:

- **Janitorr v1.8.0**: Tomcat's advisories need its DIGEST or FORM sign-in
  or HTTP/2, and Spring's code execution an `XsltView`, none of which
  Janitorr uses. It publishes no port.
- **Profilarr v1.1.5**: GitPython's code execution needs a repository
  address or a git config the attacker writes, which only an administrator
  sets, behind `chain-admin`.
- **Linkding 1.47.0**: PyJWT's key confusion needs one key to serve both
  HMAC and RSA. Mozilla-django-oidc 5.0.2 refuses a token whose algorithm is
  not `OIDC_RP_SIGN_ALGO`, RS256 here, before it checks one, and the token
  comes from Authentik over Linkding's own back channel.
- **Monica 4.1.2**: Laravel 9's TokenGuard bypass needs that guard, and
  Monica's API guard is Passport's. Monica's exit plan stands (personal/'s
  decisions).
- **Decluttarr v2.2.0** on Debian 12.5, two years of OpenSSL, GnuTLS,
  Kerberos, Expat and Perl behind: it listens on nothing and speaks only to
  the \*arrs and qBittorrent.
- **The Docker socket proxy**: OpenSSL's QUIC server, which HAProxy does not
  run here, and musl's and PCRE2's regex compilers, which see only its own
  configuration's patterns.
- **CrowdSec v1.8.2**: `x/net/html`'s denial of service through crafted
  HTML, at worst CrowdSec down, when the plugin serves on its last
  decisions and passes AppSec by design until it restarts
  (`crowdsec.yaml.tmpl`).
- **Jellystat's shell-quote and proxy-addr**, behind `chain-admin`, and the
  Node libraries of Homepage, wg-easy, Actual, Ghostfolio and Seerr
  (undici, axios, node-forge, brace-expansion, ip-address), each behind its
  chain, Seerr's and wg-easy's as the short answers say.

Each moves with a rebuild upstream, and the Monday digest group brings in a
rebuilt tag.

### 7. The 2026-11-16 audit's open findings, again

- **Finding 3, publishing**: as decided on 2026-11-17, images publish on a
  push to `main` alone, from the one job with `packages: write`. A branch
  that edits the workflow remains, as recorded there.
- **Finding 4, the \*arrs' .NET**: Prowlarr 3.0.2's is closed, its only
  finding now libxml2's. Lidarr 3.1.6 still carries ASP.NET Core 8.0.27's
  two CRITICAL advisories, Sonarr 4.0.20 .NET 6, and Radarr, Sonarr and
  Bookshelf ImageSharp. Each behind `chain-admin`, and each upstream's to
  move.
- **Finding 5, Uptime Kuma**: 2.5.12 still bundles jsonata 2.2.0,
  protobufjs 7.2.6 and node-tar 6.2.1. Its JSON-query monitors are this
  repository's alone, behind `chain-admin`, each expression in a sandbox of
  its own.
- **Finding 8, wg-easy's capabilities**, and **finding 9, credentials in URLs**:
  as they were, the first waiting for a run on the Pi, the second the
  operator's.

## What was checked and held

- **Pins**: 66 image pins, 58 distinct references, each by tag and digest, and
  each tag, asked again after the day's moves, still naming the digest pinned,
  so no other image had been rebuilt under its tag. The built images' references
  hash their inputs, and every Action is pinned by commit. Docker's packages are
  held at their pins, and Debian's twenty-three floors are current.
- **Authentication**: Authentik 2026.8.6 converged from the blueprints,
  and its embedded outpost sent all thirty-two forward-auth hosts to sign in
  with no session and with the session cookie's signature altered, keeping
  only the cookie as issued. `--check` named nothing but `akadmin`'s missing
  second factor, as on any first install.
- **Exposure**: every VM port on its VM's address alone, as each `validate.sh`
  holds. `renovate/` publishes none, and its status account answers with
  `scripts/status.sh` alone, its key `restrict`ed to that command, its home and
  `.ssh` root's and its password locked. The vacuum's address was refused every
  name but its cloud's and time's.
- **TLS**: unchanged since 2026-11-16, 1.2 and up with AEAD suites alone.
  The only checks turned off are, as before, Traefik's `insecure` transport
  to Proxmox's self-signed interface and `make smoke`'s `-k` against the
  test fixture.
- **Workflows**: CI on a pull request into `main`, with `contents: read`, and
  images published on a push to `main` alone. `renovate.yml` runs by hand, its
  checkout keeping no credentials.
- **Secrets**: the Renovate token reaches its container through the environment,
  and its clone, the token in it, stays in memory. No script this round touched
  passes a secret on a command line, and `.env` is mode 600, which every
  `validate.sh` checks.
- **Scans**: Trivy 0.76.2, its database of 2026-11-21 07:02 UTC, for HIGH
  and CRITICAL findings with a fix: the 58 references, arm64 for the Pi's
  and the Zero's and amd64 for the VMs', Dozzle and the socket proxy both
  ways, 60 scans, 20 of them clean, among them every image on the boundary.

Not covered: the hosts themselves, their kernels and packages beyond
`tools/host-packages.txt`, and Authentik's policies and sessions at run time,
beyond the outpost check. Nor were Homarr's sign-in and integrations, which
waited on Authentik's discovery, Proxmox, the router and the access points,
arm64 at run time, or anything an exploit would need a running estate to show.
