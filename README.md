# The household's estate

One repository for the machines that serve the household: a Raspberry Pi 4
at the boundary, three VMs on one Proxmox host and a fourth there for
Renovate alone, and, if wanted, a Pi Zero 2 W that stands by for the Pi's
DNS. Each machine's stack is a directory of its own, with its own Compose
files, run as systemd units under Podman ([docs/podman.md](docs/podman.md)),
and its own scripts, checks, documentation and records. What crosses between
them, routes, sign-in clients, monitors, shared addresses and the resolver's
pins, is held equal by the gateway's `make validate`, which reads each sibling
directory beside it.

**The standby is optional.** The estate runs whole without it: failover is
off while the gateway's `DNS_VIP` and `STANDBY_LAN_IP` are empty, as its
`.env.example` ships, and then the Pi needs nothing of `standby/`, which CI
proves on each pull request into `main`. The cost is DNS: while the Pi's
AdGuard is down, the LAN resolves nothing. Turning it on later is
[gateway/docs/07-standby.md](gateway/docs/07-standby.md) §8.

**So is the Proxmox host.** The Pi can be installed first and run alone: while
the gateway's `PROXMOX_HOST`, each VM's address and the DMZ's hosts' are empty,
as its `.env.example` ships them, nothing on the Pi routes to, watches or
compares a guest that is not there, which CI proves as it does for the
standby. Each guest comes in later by its address and `make reload`, one at a
time if wanted
([gateway/docs/08-proxmox.md](gateway/docs/08-proxmox.md) §13).

| Directory | Host | Runs | Start with |
|---|---|---|---|
| [gateway/](gateway/) | Raspberry Pi 4 | the boundary: Traefik, CrowdSec, AdGuard and Unbound, Authentik, WireGuard, Squid, Dozzle and Vector, Uptime Kuma, Homepage | [README](gateway/README.md), [install](gateway/docs/01-install.md) |
| [standby/](standby/) | Raspberry Pi Zero 2 W, optional | AdGuard and Unbound at the gateway's pins, holding `DNS_VIP` when the Pi cannot | [README](standby/README.md), [runbook](gateway/docs/07-standby.md) |
| [media/](media/) | the media VM | Jellyfin, the \*arr apps, downloads behind a commercial VPN | [README](media/README.md), [install](media/docs/02-install.md) |
| [apps/](apps/) | the apps VM | the household's browser tools and search | [README](apps/README.md), [install](apps/docs/02-install.md) |
| [personal/](personal/) | the personal VM | budget, investments, subscriptions, bookmarks, contacts, gym | [README](personal/README.md), [install](personal/docs/02-install.md) |
| [renovate/](renovate/) | the Renovate VM | Renovate, weekly: a pull request into `dev` for each pin's move | [README](renovate/README.md), [install](renovate/docs/02-install.md) |

The Proxmox host itself is configured by hand, from
[gateway/docs/08-proxmox.md](gateway/docs/08-proxmox.md). No directory runs
on it.

## Checkouts

Every host clones this repository to `/opt/selfhost` and runs from its own
directory. The Pi holds the whole estate, since its `make validate` and its
dashboard's update summary read every sibling. The Zero, where there is one,
holds its own directory alone, and each VM its own and `tools/`, so no host
carries another's configuration.

```bash
sudo mkdir -p /opt/selfhost && sudo chown "$USER": /opt/selfhost

# the Pi
git clone https://github.com/Jadocee/Estate.git /opt/selfhost

# the Zero, if there is one: standby/, with tools/, the scripts the hosts share
git clone --filter=blob:none --sparse https://github.com/Jadocee/Estate.git /opt/selfhost
git -C /opt/selfhost sparse-checkout set standby tools

# each VM: <dir> is media, apps, personal or renovate, with tools/, the
# scripts the hosts share, among them the one that pulls or builds the
# images made here
git clone --filter=blob:none --sparse https://github.com/Jadocee/Estate.git /opt/selfhost
git -C /opt/selfhost sparse-checkout set <dir> tools
```

Each directory's install page takes it from there. A host that ran from the
five repositories of before 2026-11-06 moves with
[docs/monorepo-migration.md](docs/monorepo-migration.md), keeping every
volume, unit name and backup, and a host that ran under Docker moves to
Podman with [docs/podman.md](docs/podman.md), keeping every volume.

## Changing it

- **One branch, one pull request**, however many directories a change
  touches. A pin the Pi and the Zero share, or a VM's port and the route to
  it, moves in one commit.
- **CI proves each pull request into `main`**
  ([.github/workflows/ci.yml](.github/workflows/ci.yml)), and nothing else
  starts it, since Actions minutes are counted. It runs ShellCheck over every
  script, and each directory's `validate.sh` against the test values in
  [tests/fixtures/](tests/fixtures/), the gateway's twice, with failover off and
  no `standby/` beside it and with failover on, comparing itself with all four
  siblings. It also runs [tools/estate.py](tools/estate.py), which holds
  [docs/facts.md](docs/facts.md) to the Compose files and every image reference
  on a page of current state to its pin. `tests/validate.sh --strict` and
  `python3 tools/estate.py check` run the same locally, never touching a real
  `.env`, and are what a pull request into `dev` is checked by.
- **A change runs in the sandbox before a host**:
  [tests/sandbox.sh](tests/sandbox.sh) makes each host a box of Debian 13
  under systemd, with Podman inside, to install into, snapshot, break and
  restore ([docs/sandbox.md](docs/sandbox.md)).
- **Images made here are built once**, by CI on a push to `main`
  ([.github/workflows/images.yml](.github/workflows/images.yml)), into the
  repository's private packages on GHCR. A pull request into `main` builds
  them and publishes nothing. A host with a token that reads packages pulls
  the one built from exactly its own files, and builds any other itself
  ([tools/images.sh](tools/images.sh)).
- **Renovate proposes each pin's move** once a week, on Monday mornings,
  from a VM of its own ([renovate/](renovate/)), as a pull request into
  `dev` ([renovate.json5](renovate.json5)), a release three days old. The
  checks run locally prove it, and CI at the next pull request into `main`.
  A person reads what neither can judge, and merges.
- **Read [AGENTS.md](AGENTS.md) first**, then the briefing of each directory
  touched. They record why as well as what.

## The estate's own pages

| Page | What it holds |
|---|---|
| [AGENTS.md](AGENTS.md) | the briefing across directories: layout, contracts, workflow, conventions |
| [docs/architecture-review.md](docs/architecture-review.md) | the review of 2026-11-06: what holds, twelve findings, the design to grow into, and what was decided |
| [docs/monorepo-migration.md](docs/monorepo-migration.md) | moving each host from its own repository's checkout to `/opt/selfhost` |
| [docs/facts.md](docs/facts.md) | every image each directory pulls or builds, generated from the Compose files |
| [docs/podman.md](docs/podman.md) | how the stacks run under Podman, what changed from Docker and why, and moving a host from Docker |
| [docs/registry.md](docs/registry.md) | the images made here: built once by CI into the private registry, pulled by the hosts that have their files |
| [docs/sandbox.md](docs/sandbox.md) | the sandbox: each host as a box of Debian 13 under systemd with Podman inside, to install into, snapshot, break and restore while testing a change |
| [docs/secrets.md](docs/secrets.md) | every secret: where it lives, who can read it, which reach their containers as files, and how to rotate each |
| [docs/upstream.md](docs/upstream.md) | what each image made here changes in upstream's, how CI checks it against each release, and the request that would retire it |
