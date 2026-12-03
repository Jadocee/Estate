# Estate audit, 2026-12-03

The latest audit of the whole estate. It covered the six directories,
`tools/`, `tests/`, the three workflows, Renovate and the repository's rules on
GitHub. Each was read from its files, from the stacks' models with every
profile on (`tools/quadlet.py config`) or from GitHub's API. The gateway's
firewall ran in network namespaces standing in for the Pi and its neighbours.
No host was reached.

Earlier audits' findings that are still open are tracked as gaps: the
gateway's 44, the media VM's 46 and 47, and this audit's finding 7 as the
gateway's 52.

## The short answers

- **Exposing services over WireGuard is secure as configured, and now checked
  where it could drift.** A peer reaches Traefik, AdGuard and the internet,
  and nothing else of the household's: no LAN host, VM, DMZ host, Squid,
  Authentik's server, the Pi's SSH or wg-easy's page. It reaches no other peer
  either. What each route then admits a peer to is Traefik's to decide.
- **Three of the estate's own guards were missing, and now fail a check**
  (findings 4 to 6).
- **One thing is GitHub's to change, not a file's** (finding 7).
- **The rest held** (finding 8).

## Findings

| # | Severity | Where | Finding | Status |
|---|---|---|---|---|
| 1 | Low | gateway | Peers were told apart by WireGuard alone, and `make smoke` read wg-easy's database, not `wg0` | **Fixed**: `wg0` is read and compared |
| 2 | Low | gateway | IPv6 from `wg0` met only rules written for IPv4 | **Fixed**: dropped whole |
| 3 | Low | gateway | A peer unused for months keeps a working key | **Fixed**: named daily |
| 4 | Low | `.github/workflows/` | Two workflows left the job's token on the disk, and one put a value in a script | **Fixed**, and held by `tools/estate.py workflows` |
| 5 | Low | renovate | Renovate's wait, digest pins and refusal to merge were held by nothing | **Fixed**: held by `validate.sh` |
| 6 | Low | media, apps, personal | `.env`'s mode was set at setup and not checked after | **Fixed**: held by `validate.sh` |
| 7 | Low | GitHub | The rulesets let an administrator's token past them, and `main` requires no check | **Open**: GitHub's settings |
| 8 | None | every directory | Containers, secrets, backups, SSH, firewalls, schedules and pins | **Held** |

### 1. What tells one peer from another

`gateway.nft` accepts any source in `${WG_SUBNET}` from `wg0`, so only
WireGuard's allowed IPs keep one peer from sending as another. `make smoke`
read the peers from wg-easy's database alone, so a source added by a hook or
a hand edit to `wg0.conf` went unseen. `wg-easy-config.sh --check` now also
reads `wg show wg0 allowed-ips`, and fails a source that wg-easy does not
give that peer. Each fault needed an administrator's hand, hence low.

### 2. IPv6 from `wg0`

IPv6 is off end to end, but a peer's allowed IPs widened by hand to an IPv6
range would have met only rules written for IPv4. `input` and `forward` now
drop all IPv6 from `wg0` ahead of every grant, and `validate.sh` fails either
drop missing or misplaced.

### 3. A key on a device lost or sold

`make smoke` now names each enabled peer with no handshake in 90 days. Disable
such a key at `https://vpn.<DOMAIN>`.

### 4. Workflows' tokens

Each checkout now sets `persist-credentials: false`, and a matrix value
reaches its script through `env:`. `tools/estate.py workflows`, run by
`check`, holds every workflow to the rules in AGENTS.md §5.

### 5. Renovate's safeguards

Renovate's `validate.sh` now fails a `renovate.json5` with no wait or one
under three days, a digest preset missing, or any merge. It also fails a
setting that would hand the token to the commands a move runs.

### 6. `.env`'s mode on the VMs

Each VM's `validate.sh` now fails a `.env` that other accounts can read, as
the gateway's, the standby's and Renovate's already did.

### 7. GitHub's rules let an administrator's token past them

The two rulesets hold `main` and `dev` to changes by pull request and refuse a
force-push or a deletion. They name no check that must pass, so a pull request
into `main` can merge with CI failing. They also let the repository's
administrators past. A token acts for the account that made it, so
`RENOVATE_TOKEN`, made by an administrator, could push to `dev` past its
rules. This was read from the rulesets, not tried.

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

### 8. What held

- **Containers.** 79 services with every profile on. None is privileged.
  Every one runs with `no-new-privileges` and a PID limit, and its image is
  pinned by digest or built here. Sixty-two drop every capability and fifteen
  more drop `NET_RAW` at least. Podman's API socket is mounted read-only by
  four proxies alone. One service has a memory limit, and the rest wait to be
  measured (the gateway's gap 44).
- **Secrets.** No script puts a secret on a command line. Every host's
  `validate.sh` fails a `.env` others can read, and Renovate's fails its
  token's value in any file git holds.
- **Backups.** `.env` goes into an archive encrypted, or not at all. Each push
  off a host refuses to run without a recipient.
- **SSH.** Keys alone, for members of `sudo` and the estate's group, by
  post-quantum key exchange alone.
- **Firewalls.** Every host's input chain drops by default, and so does every
  forward chain but the media VM's, which narrows netavark's rules and ends
  each bridge's with a drop.
- **Schedules and pins.** `tools/estate.py check` passed, and every pin was
  surveyed against its newest release on 2026-12-02.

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
- **GitHub's Actions settings, secrets and environments** could not be read.
  Every workflow sets its own grants, so the default token's grants reach
  none of them.

## Not run

On any host, against GitHub with Renovate's token, or with a real WireGuard
peer and its keys. No IPv6 ran at all.
