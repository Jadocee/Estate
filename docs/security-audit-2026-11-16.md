# Security audit: the estate on 2026-11-16

The owner asked on 2026-11-16, once the second round of pin moves was made,
for the estate's security to be audited. This page is that audit. It covers
all five directories as they stand in this repository after that round
(commit `f2e5f26`), read from their Compose models with every profile on,
their scripts, workflows and Dockerfiles, and run on a test host: each
pinned image scanned, and each capability change below started against the
stack's own images and configuration (the gateway's records, §7ab). No host
was reached. What the Pi, the Zero, the VMs, Proxmox and the router run is
outside it.

The short answers:

- **The boundary holds.** Traefik, Squid, Unbound, AdGuard Home, Dozzle, Vector
  and the CrowdSec plugin carry no HIGH or CRITICAL finding with a fix. TLS is
  1.2 and up with AEAD suites alone. Every image is pinned by digest, every
  download at build by checksum, and every Action by commit. No script was found
  passing a secret on a command line, and the checks that hold the design were
  all seen to pass, and the new ones to fail.
- **One gap was this tree's own, and is closed**: eleven of the gateway's
  services, and both of the standby's, kept Docker's default capabilities,
  `NET_RAW` among them, which the VMs had dropped since 2026-10-08. Now every
  service drops it but wg-easy, three drop every capability, and both
  `validate.sh` files hold the rule (finding 1).
- **The rest was upstream's, or the owner's to choose**, and the owner left the
  choices to this session the same day (each finding's section below says what
  was decided). FlareSolverr is rebuilt over Debian's current Chromium, its
  browser checking certificates (finding 2, fixed). Only `dev` and `main`
  publish images, a branch building them to check its patches (finding 3,
  narrowed). Every service has a PID limit (finding 7, PIDs fixed, memory
  decided against for now). A handful of upstream images still ship stale
  runtimes or packages (findings 4 to 6).

## Findings

| # | Severity | Where | Finding | Status |
|---|---|---|---|---|
| 1 | Medium | gateway, standby | Services kept Docker's default capabilities, `NET_RAW` among them | **Fixed** |
| 2 | High | media | FlareSolverr's Chromium is 152, Debian's is 156, with code-execution CVEs. Its browser takes any certificate | **Fixed** |
| 3 | Medium | `.github/workflows/images.yml` | Any branch publishes images under references the hosts trust | **Narrowed**: a branch that edits the workflow remains |
| 4 | Medium | media | Prowlarr's and Lidarr's bundled ASP.NET Core runtime. Sonarr on .NET 6 | Open: upstream's. Prowlarr's closed by 3.0.2 |
| 5 | Low | gateway | Uptime Kuma's jsonata and protobufjs, both code execution on crafted input | Open: upstream's |
| 6 | Low | every VM | Distribution packages and libraries behind in other images | Open: upstream's |
| 7 | Low | every host | No service but the standby's AdGuard has a memory or PID limit | **PIDs fixed**. Memory decided against for now |
| 8 | Info | gateway | wg-easy keeps Docker's default set in the host's namespace | Open: needs a run on the Pi |
| 9 | Info | gateway | Credentials in URLs stay in the local access log (gap 34) | Open, as recorded |

### 1. Capabilities on the gateway and the standby: fixed

Docker's default set includes `NET_RAW`, with which a container crafts
packets on every network it shares: a compromised Authentik, CrowdSec or
Vector could spoof ARP on `gw_edge`, `gw_security` or `gw_socket` and sit
between Traefik and what it reaches. The media VM dropped it from every
service but gluetun on 2026-10-08, and apps/ and personal/ drop every
capability and add back what a start needs. The gateway never had the rule,
and the inventory found Traefik, AdGuard Home, Unbound, Authentik's three
services, CrowdSec, the main `docker-socket-proxy`, Dozzle, Squid, Vector and
`config-render` on Docker's whole set, `config-render` without
`no-new-privileges` too.

Nothing on the gateway opens a raw socket but wg-easy's iptables. So now every
service drops `NET_RAW` but wg-easy. Traefik, Dozzle and the main socket proxy
drop every capability, Traefik keeping `NET_BIND_SERVICE` and the proxy
read-only with `/tmp` and `/run` on tmpfs. `config-render` has
`no-new-privileges`. Each was run first (§7ab). Traefik's 25 answers, the
plugin, the bans, AppSec and the access log among them, matched Docker's set.
Dozzle's hub read both hosts, the proxy answered and refused as before, and the
rest passed their health checks without `NET_RAW`. `validate.sh` fails a service
that keeps `NET_RAW`, one that adds a capability reaching the network or the
host but wg-easy's `NET_ADMIN`, one without `no-new-privileges` and one that is
privileged. The standby's holds its two. Both checks were seen to fail with one
service's `cap_drop` removed.

### 2. FlareSolverr's browser: fixed

FlareSolverr v3.5.2, the newest release, was built on 2026-09-12 with
Debian 12's Chromium `152.0.7977.82-1~deb12u1`. Debian's security archive
carries `156.0.8078.79-1~deb12u1`, written there on 2026-11-03. (This page
first gave `156.0.8078.73-1~deb12u1`, the release Trivy names as the first
to fix some of the findings, not the archive's newest.) Trivy names 39
CRITICAL and 2,030 HIGH findings with fixes, almost all Chromium's, among
them arbitrary code execution in ANGLE and through use-after-free
(CVE-2026-87500, -87512, -87621, -87654, -91729), and its certifi still
trusts emSign's compromised intermediates (GHSA-6q48-6c7w-9gw2).
FlareSolverr exists to load the pages of indexer sites, which is to say
untrusted content, and it does so inside gluetun's namespace.

Upstream's `utils.py` also starts Chromium with `--ignore-certificate-errors`
and `--ignore-ssl-errors`, so whoever is on the tunnel's path could answer
for any page or script it loads, and with
`--disable-features=LocalNetworkAccessChecks`, so a page it loads can reach
the namespace's loopback.

What already limits it: every neighbour on that loopback asks for a login
(qBittorrent's localhost authentication is on, the \*arrs require Forms and
refuse `DisabledForLocalhost`, and `make smoke` fails until Bazarr has one),
and the namespace reaches nothing but the tunnel. What it does not limit: a
compromised browser holds whatever it is asked to fetch and the tunnel's
egress.

The options:

- **Switch the `flaresolverr` profile off** where no indexer needs it, as
  most do not: nothing to build, and Prowlarr names any indexer that then
  fails. Recommended first.
- **Build `media-flaresolverr` here**, upstream's image with Debian's current
  `chromium`, `chromium-common`, `chromium-driver` and certifi installed over
  it: signed by Debian, the version recorded at each build, as the estate's
  other rebuilt images are recorded. It costs the image's reproducibility
  between builds, and a build whenever Debian moves.
- **Replace it** with a solver on a maintained browser, Byparr say, after the
  same reading and runs any image gets here.
- **Wait for upstream**, which has released nothing since 2026-09-12.

**Decided on 2026-11-16: the second, and more.** `media/images/flaresolverr` is
upstream's image with `apt-get upgrade` from Debian's signed archive, Chromium
and ChromeDriver at Debian's newest and no older than the Dockerfile's
`CHROMIUM_FLOOR`, and the two certificate switches removed, since Prowlarr makes
each request itself first, its certificate checked, and asks FlareSolverr only
for a Cloudflare challenge. The local-network switch stays: its prompt is what
upstream turned it off for, and every neighbour on that loopback asks for a
login. Run: 17 packages moved. Upstream's image served a page under a forged
certificate and this one refused it, a trusted page and a plain one loading in
both. Trivy then found 2 CRITICAL and 7 HIGH, none reached (certifi's bundle,
left as upstream's since nothing of FlareSolverr's Python fetches over TLS here,
urllib3 to ChromeDriver on loopback, setuptools' vendored copies, and
selenium-manager's zip crate). The media VM's `check-tags.sh` names a newer
Chromium in the archive, which Renovate cannot read. Moving the floor rebuilds
the image (media/'s docs/decisions.md and docs/records.md). The profile stays
the owner's to switch off where no indexer needs it, which removes the browser
altogether.

### 3. The images workflow publishes from any branch: narrowed

`images.yml` runs on a push to any branch, with `packages: write`, and runs
that branch's own `tools/images.sh`. A reference is the hash of an image's
inputs, written once and never replaced, and a host pulls the reference its
own files give with no other check (the root AGENTS.md §6, the registry
row). So a branch whose `images.sh` writes the reference that a pending,
reviewed change will compute, but builds something else, wins: when the
reviewed change merges, CI finds the reference published and skips it, and
every host pulls the branch's bytes. It needs push access, which the owner,
`RENOVATE_TOKEN` and agent sessions such as this one hold.

The options:

- **Publish from `dev` and `main` alone** (`on.push.branches`): a branch
  still runs CI, and its images are built when it merges, minutes later.
  Recommended: one line, and no host ever runs a branch.
- **A protected environment** with a required reviewer for the publishing
  job: closes it the same way, at a click per merge.
- **Keep it**: the risk is the push access, and the record of every push.

Two corrections to these, made the same day. A branch filter alone would
have stopped the branch builds that docs/upstream.md relies on: Renovate's
pull requests fail when a release moves what a patch expects because the
workflow builds the images on them. And neither option binds a branch that
changes the workflow: a push runs the workflow file it carries,
`permissions` included, and an environment guards its own secrets, not the
workflow's token.

**Decided on 2026-11-16**: two jobs. On `dev` and `main`, `publish`, with
`packages: write`, runs `tools/images.sh --push`. On any other branch,
`build`, with `packages: read`, runs the new `--build`, which builds what
`--push` would and publishes nothing. A branch's own `images.sh` can no
longer write a reference, and its build still checks its patches. What
remains is a branch that also edits the workflow to ask for
`packages: write`: it needs a token that may push workflows, which the
owner's, Renovate's and agent sessions' tokens are, and the edit is in the
branch's history. Closing that is the owner's, outside the tree: protect
`dev` and `main`, then give this repository read access alone in each
package's Actions settings and publish with a token that only an
environment restricted to those two branches holds, so the workflow's own
token can write no package (for a private repository, protected branches
and environments need a paid plan), or have the hosts build every image,
as before 2026-11-06.

On 2026-11-17, the month's Actions minutes spent, the owner had CI run on a
pull request into `main` alone, and this build with it, and publishing on a
push to `main` alone: no other branch's push starts the workflow, `dev`'s
included (the gateway's records, §7ad).

### 4. Stale .NET runtimes in the \*arrs: open, upstream's

Prowlarr 2.7.0 and Lidarr 3.1.6 ship self-contained runtimes whose ASP.NET
Core carries CVE-2026-70188, a security feature bypass, and CVE-2026-88092,
tampering, 10 CRITICAL each in Trivy's count. Sonarr 4.0.20 runs on .NET
6.0.13, out of support since 2024-11. Radarr 7.0.3, Sonarr and Bookshelf
carry SixLabors.ImageSharp findings. Radarr 7 restricts its decoders and
suppresses those advisories upstream. Each is behind `chain-admin` and its
own Forms sign-in, and only the Pi reaches its port. Nothing can be done here
short of rebuilding upstream's binaries: each moves with its next release,
which `check-tags.sh` reports, and Sonarr's v5, on a current runtime, is
worth taking once it is stable.

2026-11-19: Prowlarr 3.0.2 runs on .NET 10.0.15, and Trivy 0.76.2, its
database of that morning, found no HIGH or CRITICAL finding with a fix in
it. Lidarr 3.1.6's rebuild of 2026-11-18 still carries both CVEs, 10
CRITICAL and 165 HIGH in all (media/'s records, the item of that day).

### 5. Uptime Kuma's dependencies: open, upstream's

2.5.11 bundles jsonata 2.2.0 (CVE-2026-77414 and -77415, code execution
through a crafted expression), protobufjs 7.2.6 (CVE-2026-41242) and node-tar
6.2.1. The expressions are the JSON-query monitors', and every monitor here
is declared by this repository (`uptime-kuma.sh`), behind `chain-admin`, so
no one outside the administrators writes one. Its next release should carry
the fixes.

2026-11-19: 2.5.12 evaluates each expression in a `node:vm` context of its
own, bounded in time, depth and size (`server/jsonata-sandbox.js`), but
bundles the same jsonata, protobufjs and node-tar, and Trivy still names all
three CVEs (the gateway's records, §7ae).

### 6. Other images' packages: open, upstream's

Trivy's counts are noisy: `linux-libc-dev`, Go's standard library inside `gosu`,
and build tools are not reached at run time. Of what is reached, there are
libbrotli's out-of-bounds write (CVE-2026-111497) in Authentik 2026.8.5,
CyberChef and IT-Tools, Decluttarr's Debian (libexpat, OpenSSL), Janitorr's
Tomcat and Jackson, Jellystat's and Tdarr's Node libraries, Bazarr's Python
ones, and Monica, unmaintained, whose exit plan stands (personal/'s decisions).
Each answers the Pi or its own network alone. Each moves with a rebuild
upstream. The weekly digest refresh brings a rebuilt tag in.

### 7. No resource limits: PIDs fixed

No service but the standby's AdGuard (300 MB) has a memory or PID limit. A
runaway process, a fork bomb from a converter fed a hostile file in ConvertX, or
a leak in anything, can take a host down, the Pi with it. `host-health.sh`
alerts at 10 % of memory left, which tells of it and stops nothing. The options
are a `pids_limit` on every service, generous enough for the busiest, measured
first (Jellyfin, Tdarr and the \*arrs run many threads, which count), or memory
limits on the Pi's services, measured, as the standby's AdGuard has, or neither,
as now.

**Decided on 2026-11-16, the first**: a PID limit of 2048 on all 67
services, processes and threads together. Measured first, each image
started with Docker's defaults on a test host with 4 vCPUs (the gateway's
records, §7ac): the most at rest was Dispatcharr's 65, its Postgres, Redis,
uWSGI, Daphne and Celery in one container, then Tdarr's 56. The most seen
at all was FlareSolverr's 128 while it loaded a page. 2048 is Podman's
default for every container, sixteen times that. Every `validate.sh` fails
a service without a limit from 1 to 2048, and `tools/host-health.sh` names
a container past `HEALTH_PIDS_PCT`, 75 per cent, of its limit, so a fork
bomb held there is reported, not only contained. Memory limits are decided
against until each service's peak is read on its own host, at its busiest,
from `docker stats` or cgroup v2's `memory.peak`: a limit under a peak is an
OOM kill of DNS, Authentik, Postgres or a transcode, where the kernel's own
OOM killer already takes the largest process.

### 8. wg-easy's capabilities: open

wg-easy runs in the host's network namespace with `NET_ADMIN` and Docker's
default set, `NET_RAW` included, which its legacy iptables needs for the
masquerade hooks. `NET_ADMIN` there already reaches the host's routes and
firewall, so the rest adds little. Dropping it (`cap_drop: ALL`, adding back
`NET_ADMIN`, `NET_RAW` and whatever its start needs) waits for a run on the
Pi, since nothing here can bring WireGuard up in a scratch namespace.

### 9. Credentials in URLs: open, as recorded

Gap 34 of the gateway's docs/gaps.md stands: Jellyfin's `?api_key=`,
Actual's `/openid-cb?token=`, Ghostfolio's `/auth/<JWT>` and Authentik's
`?itoken=` stay in the Pi's access log and its archive, and the off-box copy
blanks them. Its option, `observability.accessLogs: false` on the routes
concerned, remains the owner's.

## What was checked and held

- **Exposure**: every VM port publishes on its VM's address alone, and each
  directory's `validate.sh` walks its firewall. Traefik publishes 80 and 443
  on every address, which `gateway.nft` filters, AdGuard's 53 and Squid's 3128
  publish on `PI_LAN_IP` alone, and CrowdSec's API on loopback.
- **Authentication**: every route's chain, provider and binding as the
  gateway's invariants hold them. This round's new defaults closed: Radarr's
  `DisabledForLocalhost`, which run here handed a loopback caller the API
  key and which `validate.sh` already refused, openGym's API tokens and MCP,
  and the Dozzle agent's own refusal of actions.
- **TLS**: 1.2 and up, ECDHE with AES-GCM or ChaCha20 alone, HSTS for a year
  with subdomains, the headers middleware on every chain.
- **Supply chain**: 65 references pinned by tag and digest, every `ADD` from the
  network checksum-pinned, and the one `npm ci` from a lock file with no install
  scripts. Workflows run on push and dispatch alone, with `contents: read` but
  the images job's `packages: write`, since finding 3's decision the publishing
  job's on `dev` and `main` alone, and every Action pinned by commit.
- **Secrets**: no script found putting a password, token or key in argv.
  Authentik's key and database password and the ACME token reach their
  containers as files, and `.env` is mode 600, which every `validate.sh` checks.
- **Scans**: 58 references, two of them again after a registry error, with
  Trivy 0.76.2 for HIGH and CRITICAL findings that have a fix, arm64 for the
  Pi's and the Zero's, amd64 for the VMs'.

Not covered: the hosts themselves, their kernels and packages beyond
`tools/host-packages.txt`'s pins, Authentik's policies and sessions at run time,
Proxmox, the router and the access points, and anything an exploit would need a
running estate to show.
