# Estate audit: everything on 2026-12-03

On 2026-12-03, the request was to fix the flow pages' spinner, to audit
everything, to make sure that exposing services over WireGuard is secure and
to harden and automate anything that could be. This page is the audit. It
covers the six directories, `tools/`, `tests/`, the three workflows, Renovate
and the repository's rules on GitHub, each read from its files, from the
stacks' models with every profile on (`tools/quadlet.py config`) or from what
GitHub's API reports. What a test host allows was run. The gateway's firewall
was loaded into network namespaces standing in for the Pi and its neighbours.
The check of `wg0` ran against a database built from wg-easy 15.5.0's own
migrations. Each new check ran against faults planted in copies of the files
(the gateway's records, §7bl and §7bm, with Renovate's item 12 and the VMs'
latest entries). No host was reached. The spinner and the second factor's
forms are §7bl's. WireGuard's keys and TLS were reviewed on 2026-12-01
(security-audit-2026-12-01.md), and the gateway's routes and Authentik
earlier the same day (security-audit-2026-12-03.md). Their findings stand.

The short answers:

- **Exposing services over WireGuard is secure as configured, and is now
  checked where it could drift.** A peer reaches Traefik, AdGuard and the
  internet, and nothing else of the household's: no LAN host, VM, DMZ host,
  Squid, Authentik's server, the Pi's SSH or wg-easy's page. Nor does it reach
  another peer. What each route then admits a peer to is Traefik's, as the
  earlier review ran it (security-audit-2026-12-03.md, finding 7). The
  firewall takes any address in `WG_SUBNET` from `wg0`, so only WireGuard's
  allowed IPs keep one peer from sending as another. `make smoke` now reads
  them from `wg0` itself, not from wg-easy's database alone (finding 1). IPv6
  from `wg0` is dropped whole (finding 2), and a peer silent for 90 days is
  named (finding 3).
- **Three of the estate's own guards were missing, and now fail a check**
  (findings 4 to 6). Two workflows left the job's token in `.git/config` for
  every later step, and one built a script from a matrix value. Renovate's
  three days' wait, its digest pins and its refusal to merge were written in
  `renovate.json5` and held by nothing. Three VMs set `.env` to 600 at setup
  but did not check it after, as the Pi, the standby and Renovate's VM do.
  Each is fixed, and each new check refused every fault planted in copies of
  the files.
- **One thing is GitHub's to change, not a file's** (finding 7). `main` and
  `dev` take changes by pull request alone, but their rules let an
  administrator's token past them, Renovate's among them, and `main` requires
  no check to pass. No host takes `dev` but at a person's `git pull`, which is
  what holds today.
- **The rest held** (finding 8). No container is privileged, and every one
  runs with `no-new-privileges` and a PID limit. No secret is on a command
  line or in git. Backups are encrypted before they leave a host. SSH takes
  keys alone, and every host's input chain drops by default.

## Findings

| # | Severity | Where | Finding | Status |
|---|---|---|---|---|
| 1 | Low | gateway | Peers told apart by WireGuard alone, and `make smoke` read wg-easy's database, not `wg0` | **Fixed**: `wg0` read and compared |
| 2 | Low | gateway | IPv6 from `wg0` met only rules written for IPv4 | **Fixed**: dropped whole |
| 3 | Low | gateway | A peer unused for months keeps a working key | **Fixed**: named daily |
| 4 | Low | `.github/workflows/` | Two workflows left the job's token on the disk, and one put a value in a script | **Fixed**, and held by `tools/estate.py workflows` |
| 5 | Low | renovate | Renovate's wait, digest pins and refusal to merge held by nothing | **Fixed**: held by `validate.sh` |
| 6 | Low | media, apps, personal | `.env`'s mode set at setup and not checked after | **Fixed**: held by `validate.sh` |
| 7 | Low | GitHub | The rulesets let an administrator's token past them, and `main` requires no check | **Open**: GitHub's settings |
| 8 | None | every directory | Containers, secrets, backups, SSH, firewalls, schedules and pins | **Held** |

### 1. What tells one peer from another: fixed

`gateway.nft` takes any source in `${WG_SUBNET}` from `wg0`, in `input` and
`forward`, so the firewall cannot tell one peer from another. WireGuard can:
it takes from a peer only the sources that peer's allowed IPs name. wg-easy
15.5.0 writes each enabled peer's as its own /32 and Server Allowed IPs
(`generateServerPeer`), and writes `wg0.conf` from its database as it starts
(`WireGuard.Startup`). `make smoke`'s check of wg-easy read that database
alone. So a source `wg0` took that the database did not give went unseen,
whether a hook under **Admin > Hooks** added it or a hand edit to `wg0.conf`
did, which **Restart Interface** keeps, since it runs `wg-quick` on the file as
it stands (`WireGuard.Restart`). A peer given another's address that way could
send as that peer, and one given an address in `WG_ADMIN_SUBNET` would reach
what an administrator's device reaches. Each needs an administrator's hand,
which is why it is rated low.

`wg-easy-config.sh --check`, which `make smoke` runs, now also reads
`wg show wg0 allowed-ips` and fails a source `wg0` takes from a peer that
wg-easy does not give it. It names the peer and the remedy: remove what added
it, then restart wg-easy (`sudo ../tools/stack.sh . restart wg-easy`), which
writes `wg0` from its database as it starts. Against a database built from
15.5.0's migrations and a stand-in answering `wg show`, it failed a peer given
another's address, an address in the administrators' range, an IPv6 range or
a LAN range, and passed the clean case (§7bl, 11 cases). Its fallbacks to
`sudo`, which never ran since the script runs as root alone, are gone.

### 2. IPv6 from `wg0`: fixed

IPv6 is off end to end, and `gateway.nft`'s `inet` table meets IPv6 only
through rules written for IPv4. Some name no family, the peers' way out to the
internet among them, and the private ranges dropped ahead of that accept are
IPv4's. wg-easy runs with `DISABLE_IPV6` and gives no peer an IPv6 address,
but a peer's allowed IPs widened by hand to an IPv6 range would have met only
those rules and, were the Pi ever to route IPv6, passed to the LAN. `input`
and `forward` now drop all IPv6 from `wg0` ahead of every grant, and
`validate.sh` fails either drop missing or placed below an accept or a jump.
Planted five ways, it failed each (§7bl). The namespaces' seven IPv6
connections could not run, for want of IPv6 in the test host's kernel, and are
counted as not run.

### 3. A key on a device lost or sold: named

A peer's key is its credential, and nothing said when one went unused.
`make smoke` now names each enabled peer with no handshake in 90 days, or none
since it was made more than 90 days ago, as a note: a key a device no longer
uses still opens the tunnel for whoever holds that device, so disable it at
`https://vpn.<DOMAIN>`. Run with a peer idle 100 days, one made in January
with no handshake since and one made that day, it named the first two alone.

### 4. Two workflows left their token on the disk: fixed, and checked

`actions/checkout` writes the job's token into `.git/config` unless told
`persist-credentials: false`, and every later step of the job can read it
there. `ci.yml`'s two checkouts and `images.yml`'s two left it, the publishing
job's among them, whose token writes packages. Nothing here read it, but
nothing needed it either. `ci.yml` also ran
`tests/validate.sh --strict --pull ${{ matrix.run }}`, which GitHub writes
into the script before the shell reads it. The value is the workflow's own, so
nothing could be injected, but it is the shape an injection takes. Each
checkout now sets `persist-credentials: false`, and the value reaches the
script through `env:`.

`tools/estate.py workflows`, new and run by `check`, holds all three workflows
to that and to what they already did. Each grants reading at its top, and more
only in the job that needs it. Each action is pinned by a commit's full SHA
and each image by digest. No trigger a fork can start runs a workflow with
this repository's secrets. On 13 copies, each broken once, it failed each,
naming the line, and it passed the workflows as they stand (§7bm).

### 5. Renovate's safeguards held by nothing: fixed, and checked

`renovate.json5` waits three days for a release, so that one its publisher
pulls back is never proposed. It pins images and Actions by digest, and it
merges nothing, a person merging each move after reading it. None of that was
checked: a line removed, or one rule's `automerge: true`, would have passed
every check, and Renovate would have acted on it the next Monday. Renovate's
`validate.sh` now fails a `renovate.json5` with no wait at its top, a rule
waiting less than three days, either digest preset missing or a merge by
itself, by a key or by a preset. It also fails a setting given Renovate's
container beyond those it holds, since one, `RENOVATE_EXPOSE_ALL_ENV`, would
hand the token to the commands a move runs. On nine copies, each broken once,
it failed each, and it passed the files as they stand and a wait of a week
(Renovate's records, item 12).

### 6. `.env`'s mode on the VMs: fixed, and checked

Every secret a host holds is in its `.env`. The env step makes it 600 on every
host, but a restore decrypted with a redirect, or a copy, leaves it at the
umask, readable by every local account until that step runs again. The
gateway's, the standby's and Renovate's `validate.sh` failed such a mode, and
the media, apps and personal VMs' did not. Now they do. Through
`tests/validate.sh` on a copy of the tree, each VM's fixture passed at mode
600 and failed at 644, 640 and 604 (each VM's records).

### 7. GitHub's rules let an administrator's token past them: open

The repository's two rulesets, as GitHub's API reports them, hold `main` and
`dev`, the branch every host deploys, to changes by pull request, and refuse a
force-push or a deletion. They name no check that must pass, so a pull request
into `main` can merge with CI failing. They also let the repository's
administrators past them always. A token acts for the account that made it, so
`RENOVATE_TOKEN`, made by an administrator as Renovate's install asks, could
push to `dev` past its rules, or open a pull request and merge it, which needs
no approval. This was read from the rulesets, not tried.

What keeps such a push from a host is that no host takes `dev` but at a
person's `git pull`, and that the token sits on a VM that runs nothing else
(the estate's decisions, Renovate's row). The rules cannot bind a token an
administrator made. The options, each a setting on GitHub rather than a file
here:

- **Name CI's jobs as checks `main` requires.** A release that fails them then
  waits, though an administrator merging by hand can still overrule it. Cheap,
  and recommended.
- **Run Renovate as an account of its own**, a collaborator with the Write
  role. With one approval required on `dev` and `main`, and administrators let
  past for pull requests alone, its token could push its own branches and open
  requests, and merge nothing. The cost is an account to keep, and an approval
  or an administrator's bypass on every merge.
- **Keep it as it is**: the token's reach is an administrator's, kept on a VM
  of its own.

### 8. What held

- **The containers.** Read from the six directories' models with every
  profile on: 79 services. None is privileged, and every one runs with
  `no-new-privileges` and a PID limit. Every one's image is pinned by digest
  or built here, three of them reusing an image their own stack builds.
  Sixty-two drop every capability and fifteen more drop `NET_RAW` at least.
  wg-easy drops none and adds `NET_ADMIN` and `NET_RAW` on the host's network,
  to run `wg0`. gluetun drops none and adds `NET_ADMIN` and the tunnel's
  device. Only Traefik publishes on every address, 80 and 443, which the
  firewall bounds. Podman's API socket is mounted, read-only, by four proxies
  alone, three on the Pi and one on the media VM, and whatever reads it reads
  a proxy. One service has a memory limit, the standby's AdGuard, and the rest
  wait to be measured.
- **Secrets.** No script puts a secret on a command line: tokens reach curl
  and `podman login` on standard input, and the Python the scripts run sets
  its own headers. Every host's `validate.sh` fails a `.env` others can read
  (finding 6), and Renovate's fails its token's value in any file git holds.
- **Backups.** `.env` goes into an archive encrypted to
  `BACKUP_AGE_RECIPIENT`, or not at all. Every archive is kept in a directory
  of mode 0700. The push off each host that keeps a backup refuses to run
  without a recipient.
- **SSH.** Keys alone, for members of `sudo` and the estate's group, by
  post-quantum key exchange alone, with no agent, X11, tunnel or remote
  forwarding, three tries and every attempt logged (`tools/host-baseline.sh`).
- **The hosts' firewalls.** Every host's input chain drops by default, and so
  does every forward chain but the media VM's, which narrows netavark's rules
  and ends each bridge's with a drop (media's decisions). Renovate's
  `validate.sh` walked its VM's table over 29804 flows in this audit's runs.
- **Schedules and pins.** `tools/estate.py check` passed: 77 image references
  pinned by tag and digest, 35 timers each naming its zone and every relative
  link resolving. Every pin was surveyed against its newest release on
  2026-12-02 (the gateway's records, §7bb).

The gateway's gap 44 holds the 2026-11-16 audit's findings still open, as
they were: memory limits, wg-easy's capabilities and what only GitHub's
settings close on the images workflow.

## What else was weighed

- **CrowdSec never bans a peer.** Its engine's whitelist holds
  `${WG_SUBNET}`, which trusts a peer as the LAN is trusted. A key is the
  credential, and a ban would cut the household's own devices off while away,
  so it stays, a risk accepted.
- **wg-easy's per-client firewall**, off here, adds drops to iptables'
  `FORWARD`. A drop in any base chain at a hook is final, so it could narrow
  what `gateway.nft` grants and never widen it.
- **Images pulled by their inputs' tag.** A host pulls
  `<name>:<tag>-<inputs>` from the registry with no signature to check. A
  reference is written once, by CI on `main`, but whatever holds the package's
  write, a workflow on `main` among them, could push it again. The
  architecture review's remedy, signing each image (its F4), is not taken. A
  host with no registry token builds every image itself
  (security-audit-2026-11-16.md, finding 3).
- **GitHub's settings this audit could not read**: the Actions settings, the
  repository's secrets and its environments. Every workflow sets its own
  grants (finding 4), so the default token's grants reach none of them.

## Not run

On any host, against GitHub with Renovate's token or with a real WireGuard
peer and its keys. No IPv6 ran at all.
