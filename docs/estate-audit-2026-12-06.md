# Estate audit, 2026-12-06

The latest audit of the whole estate. It covered the six directories,
`tools/`, `tests/`, the three workflows, Renovate and the repository's rules on
GitHub. Each was read from its files, from the stacks' models with every
profile on (`tools/quadlet.py config`) or from GitHub's API. Uptime Kuma's
image was built and run under Podman, the VMs' check of the recovery tools ran
against stand-ins, a sandbox box ran a VM's rootless account, and Trivy scanned
every pinned image. No host was reached.

Earlier audits' findings that are still open are tracked as gaps: the gateway's
44 and the media VM's 46 and 47. This audit's finding 5 is the gateway's 52.
Finding 6 adds to the gateway's 44 and opens the media VM's 55 and the personal
VM's 49.

## The short answers

- **Nothing found is reached from the internet.** None of the Pi's findings
  lies on a path from outside, and every VM's route admits the LAN and
  WireGuard's peers alone (finding 6).
- **Two checks were weaker than they read, and now hold.** Uptime Kuma ran
  with no health check, so nothing would have seen it hang (finding 1). Each
  VM's `make smoke` took a refusal from whatever answered at the Pi's address
  (finding 2).
- **Upstream's images lack fixes their makers have not built.** Every pin is
  its tag's newest build of the newest release, so each fix arrives as Renovate
  moves it. Nametag's and Inbox Zero's Next.js matter most, behind the personal
  VM's sign-in (finding 6).
- **One thing is still GitHub's to change, not a file's** (finding 5).
- **The rest held** (finding 7).

## Findings

| # | Severity | Where | Finding | Status |
|---|---|---|---|---|
| 1 | Low | gateway | Uptime Kuma, built under Podman, had lost the health check upstream's image declares | **Fixed**: declared in its stack, held by `validate.sh` |
| 2 | Low | media, apps, personal | `make smoke` took a 418 for the recovery tools from whatever answered, its certificate unread | **Fixed**: the certificate is checked |
| 3 | None | tests | A box running a VM's rootless account needed `/dev/net/tun` and `modprobe` seen to by hand | **Fixed**: `boot.sh` sees to both |
| 4 | None | personal | The household package named a version nothing reads | **Fixed**: removed |
| 5 | Low | GitHub | The rulesets let an administrator's token past them, and `main` requires no check | **Open**: GitHub's settings, whose steps the [operator's checklist](operator-checklist.md) gives |
| 6 | Low | every host | Upstream's images lack fixes their makers have not built | **Open**: upstream's, and Renovate's to move. Renovate's VM now scans every image weekly and reports each new fixable finding |
| 7 | None | every directory | Containers, secrets, backups, SSH, firewalls, scripts, schedules and pins | **Held** |

### 1. Uptime Kuma's health check

A Podman build writes OCI's image format, which holds no health check, so the
image built from `gateway/images/uptime-kuma` had lost the `extra/healthcheck`
that upstream's declares. Kuma ran unwatched, since `make smoke` and the
stack's wait read only a check the container has. `stacks/observability.yaml`
now declares upstream's check at upstream's timings, and the gateway's
`validate.sh` fails the service without one. Built and run under Podman 4.9.3,
Kuma was healthy, and the check failed with nothing listening (the gateway's
[records](../gateway/docs/records.md), under Uptime Kuma 2.5.13).

### 2. What answers for the recovery tools

Each VM's `make smoke` asks the Pi for `traefik.`, `dns.` and `vpn.${DOMAIN}`
and expects 418, Traefik's refusal of a VM. curl ran with `-k`, so a 418 passed
from anything at `PI_LAN_IP`: another host, if the address was wrong, or a
Traefik serving its own default certificate before ACME had issued. curl now
checks the certificate, so a 418 counts only from what holds the gateway's for
that name. An untrusted certificate is named as such, by curl's exit 60, and no
answer as no answer. Against stand-ins, a trusted 418 passed, and an untrusted
one, a 200 and silence each failed with its own reason. Each VM's operations
page has a row for the new failure.

### 3. A VM's rootless account in the sandbox

A box running a VM's rootless account needed two steps by hand. The account's
network, pasta, opens `/dev/net/tun`, which the box's own `/dev` gave to root
alone. The apps and personal VMs' host steps load `br_netfilter`, which the
kernel has but the box's missing module tree hid from `modprobe`.
`tests/sandbox/boot.sh` now opens the device to every account at each boot, as
udev leaves it on a host, and puts a marked `modprobe` ahead of the real one,
answering for a module the kernel already has. A new box from the image built
with both had the device open to every account. `modprobe br_netfilter` returned
0 there, and a module the kernel lacks still failed. As the box's operator,
pasta gave a command a network of its own. [sandbox.md](sandbox.md) gives both,
with the rules for images in an isolated box.

### 4. The household package's version

`personal/tools/household/package.json` named a version of its own, 26.10.0,
that nothing read. The image's tag follows the Actual it speaks to (`LOCKSTEP`
in `tools/estate.py`). The version is gone from the package and its lock, and
`npm audit` found no advisory.

### 5. GitHub's rules let an administrator's token past them

The two rulesets, read again, are as they were on 2026-12-03. They hold `main`
and `dev` to changes by pull request and refuse a force-push or a deletion.
They name no check that must pass, so a pull request into `main` can merge with
CI failing. They also let the repository's administrators past. A token acts
for the account that made it, so `RENOVATE_TOKEN`, made by an administrator,
could push to `dev` past its rules. This was read from the rulesets, not tried.

What keeps such a push from a host is that no host takes `dev` but at a
person's `git pull`, and that the token sits on a VM that runs nothing else.
The options, each a setting on GitHub:

1. **Name CI's jobs as checks that `main` requires.** A release that fails
   them waits, though an administrator merging by hand can still overrule
   it. Cheap, and recommended.
2. **Run Renovate as an account of its own**, a collaborator with the Write
   role, with one approval required on `dev` and `main`. Its token could then
   push its own branches and open pull requests, and merge nothing. The cost
   is an account to keep, and an approval on every merge.
3. **Keep it as it is.** The token's reach is an administrator's, kept on a VM
   of its own.

### 6. Upstream's images

Trivy 0.76.2 scanned every pinned image, the Pis' for arm64 and the rest for
amd64, for HIGH and CRITICAL findings with a fix. It counts a flaw once for
each package it touches. Every pin is its tag's newest build, and every tag
the newest release, both read from the registries on 2026-12-06. So each fix
below is one upstream has not built yet, and Renovate moves it in when
upstream does.

| Host | Images | With findings | HIGH | CRITICAL | Most of them |
|---|---|---|---|---|---|
| The Pi | 17 | 12 | 317 | 9 | Alpine's and Debian's packages, and Uptime Kuma's Node libraries |
| The standby | 2 | 1 | 7 | 0 | AdGuard Home's Alpine packages, as on the Pi |
| Media VM | 29 | 26 | 5,808 | 164 | Chromium in FlareSolverr's upstream image, 2,763, which the build here replaces, and kernel headers, 1,266, which no container runs |
| Apps VM | 7 | 6 | 64 | 0 | Alpine's packages and ConvertX's Python libraries |
| Personal VM | 11 | 9 | 895 | 31 | linkding's Debian packages, 284 of them kernel headers, and Node libraries |
| Renovate | 1 | 1 | 22 | 1 | Node libraries |

The counts include the 14 images that builds here start from.

**On the Pi, none is reached from outside.** OpenSSL's three are in its QUIC
stack, which nothing there serves: Traefik's HTTP/3 is Go's own. BusyBox's is
in Alpine's OpenRC service for its web server, which no container runs. The
one web server BusyBox runs here, `security-txt`, is the official image,
clean, given its root and an account with no rights. The rest are in pages
behind `chain-admin`'s composition or `chain-recovery` (Uptime Kuma, Homepage
and wg-easy), in tools an image runs at start (Postgres's `gosu`, CrowdSec's
`yq`) or in libraries whose flawed parts the service does not use. Most of
wg-easy's Go findings are in `amneziawg-go`, which wg-easy runs only with
`EXPERIMENTAL_AWG`, unset here (`detectAwg` in the image's
`server/chunks/nitro/nitro.mjs` at 15.5.0).

**On the VMs, every route admits the LAN and WireGuard's peers alone**, and
each VM's firewall takes the apps' ports from the Pi alone. What matters most:

- **Nametag 0.69.0 and Inbox Zero 2.30.0 run Next.js 16.1.6 and 16.2.6**, with
  flaws of code execution: an AVIF image optimised through `sharp`'s
  `libheif`, a `use cache` function returning typed arrays and, in Inbox Zero,
  `next/og` given a visitor's values. `sharp`'s flaw on glibc does not apply,
  as both images are Alpine's. Each is reached through Authentik by a member
  of `personal` alone (the personal VM's gap 49).
- **Bookshelf runs on Alpine 3.21, which Trivy reports out of support**, with
  curl, libxml2 and ImageSharp behind. Janitorr's Tomcat and Spring carry
  flaws of authentication and code execution, and no route leads to it (the
  media VM's gap 55).
- Lidarr's and Sonarr's runtimes and Dispatcharr's nginx stand as the media
  VM's gaps 46 and 47 give them.

### 7. What held

- **Containers.** 76 services with every profile on, Monica's three gone. None
  is privileged. Every one runs with `no-new-privileges` and a PID limit.
  Sixty are pinned by digest, thirteen are built here and three run an image
  their stack builds. Fifty-nine drop every capability and fifteen more drop
  `NET_RAW` at least. The other two, wg-easy and gluetun, add `NET_ADMIN` for
  a tunnel. Podman's API socket is mounted read-only by four proxies alone.
  One service has a memory limit, the standby's AdGuard Home, and the rest
  wait to be measured (the gateway's gap 44).
- **Secrets.** No script puts a secret on a command line: an `Authorization`
  goes on curl's standard input, in a curl configuration file or on Python's
  own request. Every host's `validate.sh` fails a `.env` others can read.
- **Backups.** `.env` goes into an archive encrypted, or not at all. Each push
  off a host refuses to run without an age recipient.
- **SSH.** Keys alone, for members of `sudo` and the estate's group, by
  post-quantum key exchange alone.
- **Firewalls.** Every host's input chain drops by default, and so does every
  forward chain but the media VM's, which narrows netavark's rules and ends
  each bridge's with a drop.
- **Scripts.** ShellCheck 0.11.0 passed all 146 at warning level, each from
  its own directory as CI runs it. No recursive removal can reach `/` through
  an empty variable: each path under a variable refuses an empty one.
- **Schedules, pins and Monica.** `tools/estate.py check` passed. Every pin
  was surveyed against its newest release on 2026-12-06, and no tracked file
  names Monica.

## Weighed and left

- **CrowdSec never bans a peer.** Its whitelist holds `${WG_SUBNET}`. A key is
  the credential, and a ban would cut the household's own devices off while
  away. A risk accepted.
- **wg-easy's per-client firewall** stays off. Its drops could only narrow
  what `gateway.nft` grants.
- **Images pulled by their inputs' tag** carry no signature. A reference is
  written once, by CI on `main`, but whatever can write the package could push
  it again. A host with no registry token builds every image itself
  ([decisions.md](decisions.md), "A private registry").
- **Building in Docker's format** would keep upstream's health checks. Each
  stack declares its own instead, which holds whichever tool builds the image.
- **Rebuilding pulled images over current packages**, as FlareSolverr's is,
  would clear most of finding 6's packages before upstream does. It costs a
  build of each on its host at every move, and nothing it would clear is
  reached from outside. FlareSolverr's earned it: it renders untrusted pages.
- **Two probes skip the certificate**, the heartbeat's of Traefik and `make
  smoke`'s of the router's page. Each asks only whether something answers,
  and Uptime Kuma watches Traefik's certificate.
- **Upstream's code cited by line** keeps its numbers. Each citation names its
  release, so the line cannot move under it.
- **GitHub's Actions settings, secrets and environments** could not be read.
  Every workflow sets its own grants, so the default token's grants reach none
  of them.

## Not run

On any host, against GitHub with Renovate's token or with a real WireGuard peer
and its keys. Trivy read the images' packages, not what each service loads, so
the VMs' findings beyond those named were counted, not traced.
