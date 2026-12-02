# AGENTS.md

The briefing across the estate, for any LLM or engineer picking it up. Read
it, then the AGENTS.md of each directory a change touches, before changing
anything. Each directory's briefing records what its host runs and **why**.
This page records how the six fit together and what is decided for all of
them, so that neither is silently reverted by a change optimising for one
host alone.

---

## 1. Layout

| Path | What | Read |
|---|---|---|
| `gateway/` | the Raspberry Pi 4: the boundary | gateway/AGENTS.md |
| `standby/` | the Pi Zero 2 W, optional: DNS when the Pi cannot | standby/AGENTS.md, and the gateway's |
| `media/`, `apps/`, `personal/` | the three VMs | each one's AGENTS.md, and the gateway's §2 and invariant 16 |
| `renovate/` | Renovate's VM: the estate's pins, proposed weekly | renovate/AGENTS.md |
| `docs/` | the estate's own pages: the architecture review, the security audits, the move to one repository, the move to Podman, the facts generated from the code, the old repositories' commit maps | as needed |
| `tests/` | `validate.sh`, which runs every directory's checks against `tests/fixtures/` on a scratch copy, and `sudo-rs.sh`, which runs `tools/sudo-rs.sh` through 81 checks in a Debian 13 container | `validate.sh` before every push, `sudo-rs.sh` when `tools/sudo-rs.sh` or sudo-rs's floor moves |
| `tools/estate.py` | the checks across directories: `docs/facts.md` current, image references at their pins, digests, relative links, the typography of the pages, comments and messages, the copies kept in several directories, diagrams, and the host packages' list and keys. It also keeps the tags of images built here at their upstream release, and, asking the network, which `check` does not, reads Debian's floors against the archive (`floors`, `--write` to raise them) | before every push. `floors` when the dashboard's Host packages tile names one |
| `tools/quadlet.py` | each directory's `compose.yaml` and `.env` read as Compose read them, and rendered as one Quadlet unit for each service, with its environment in a file of its own. `config` prints the model, as `docker compose config` did, which every `validate.sh` reads | by `tools/stack.sh`, and by every `validate.sh` |
| `tools/podman.sh`, `tools/stack.sh` | each host's stacks under Podman, as root or as its service account, as the host's `scripts/lib.sh` says: the units installed where Quadlet reads them, started, stopped, listed, logged from the journal, exec'd into and run once, and Podman's settings for the host (docs/podman.md) | each Makefile and `setup.sh` runs `tools/stack.sh`, and every script sources `tools/podman.sh` through its `lib.sh` |
| `tools/from-docker.sh` | a host's move from Docker's engine to Podman: its containers stopped, Docker's engine, repository, key and tables removed, Podman installed and the host step run, then each volume moved into Podman's storage, its owners translated on a rootless VM | once per host (docs/podman.md) |
| `tools/images.sh` | each host's images made from its own Dockerfiles: pulled from the estate's registry where CI built them from the same files, else built there | when an image is made here |
| `tools/host-packages.sh` | the packages each host runs outside its containers, at the versions `tools/host-packages.txt` gives them, under the vendors' keys in `tools/apt-keys/`: the gateway's bouncer exact and held, Debian's, Podman's among them, at floors. It refuses a host that still has Docker's engine. `--check` reports them, `--pin` prints one | each `setup.sh`'s first step, `packages`, and every `make reload`. Each `smoke.sh` reads it |
| `tools/host-baseline.sh` | the operating system under each host's stack: unattended-upgrades and its reboot window, sudo-rs as sudo, and SSH by key alone. `--check` reports it, and that the host runs Debian 13 | each `host-prep.sh` applies it, each `smoke.sh` reads it |
| `tools/sudo-rs.sh` | sudo-rs in sudo's place, once it reads the host's policy cleanly, and the original back at any failure: the original diverted and no longer setuid, a wrapper of two commands that gives whatever sudo runs the original's umask, and a protected package that keeps both installed. `--check` reports it, `--undo` puts the original back and holds it there, and `--release` ends the hold | `tools/host-baseline.sh` applies it and reads it |
| `tools/host-health.sh` | a host's resources against `.env`'s thresholds: each filesystem's space and inodes, the memory available, each container's tasks against its PID limit, a Pi's temperature and throttling. `--check` also asks that its timer runs | every five minutes, by each host's `<host>-health.timer`. Each `smoke.sh` reads it |
| `tools/progress.sh` | the progress bar of each `setup.sh`: each step's number among the run's, a bar of the steps done and the time taken, then the bar full or where the run stopped. Whole lines alone, so a step's output, its prompts and the scrollback are untouched, and ASCII off a terminal | sourced by every `setup.sh` |
| `tools/offbox-verify.sh` | the newest off-box copy of a host's backup read back, every byte, against the size and SHA-256 its push recorded | twice a month, by each host's `<host>-offbox-verify.timer` |
| `tools/migrate.sh` | a host's move from its old checkout to its directory here: copies what git does not hold, then runs the host's own steps, stopping at the first that fails | once per host, by the old checkout's `make migrate`, or on the Pi by hand (docs/monorepo-migration.md) |
| `tools/reinstall.sh` | a host's install removed and made again, as the gateway's `scripts/gateway-ctl.sh` does for the Pi: `purge` stops and removes what the install made, `CONFIG_ROOT` included, keeping `.env`, the backups, the media library, the keys beside the stack's environment, the firewall, the account and its images. `reinstall` backs up and drills first where the host keeps backups, records a run stopped part way, then runs `setup.sh`, and with `--restore` the restore | by `make purge` and `make reinstall` on the standby and the three VMs, and Renovate's |
| `.github/workflows/` | CI on each pull request into `main`. The images built on it, and published on a push to `main`. Renovate by hand, the fallback for its VM | when it fails |

Each directory stands alone on its host. Its scripts find their tree from
their own path (`ROOT="$(cd "$(dirname "$0")/.." && pwd)"`), its project,
whose name its units, its environment directory and its target carry, is
named in its `compose.yaml` (`name: gateway`, `standby`, `media`, `apps`,
`personal`, `renovate`), and its `.env` is its own, mode 600, never
committed.
No directory's scripts reach into another's, except the gateway's checks,
which read their siblings by path.

Each directory's knowledge of itself is in four places, kept apart so the
first can be read whole:

| Page | Holds | Read |
|---|---|---|
| `AGENTS.md` | the goal, the architecture, the invariants, the conventions, the deployment | in full, before any change |
| `docs/decisions.md` | every decision, why it stands, and what a naive change would break | the rows naming what a change touches |
| `docs/gaps.md` | the known gaps, open and closed, numbered | the open ones naming what a change touches |
| `docs/records.md` | what was run, found and decided, dated | where a page cites it |

The gateway and the standby add `docs/failure-modes.md`, a symptom and its
likely cause per row. Section numbers stay the briefing's, so "§5" or
"section 7, item 17" leads to the page through the briefing's stub.

## 2. What crosses directories

- **The gateway's side of each VM lives in `gateway/`**: its routes file
  (`config/templates/traefik/dynamic/<vm>.yaml.tmpl`), its forward-auth
  providers and OpenID clients (`config/static/authentik/blueprints/access.yaml`),
  its monitors, its dashboard tiles, the firewall rules that name its
  address, and the Dozzle agent Dozzle dials there. The VM's side is the
  services. The gateway's `validate.sh` holds the two equal (its invariant
  16) by reading `../media`, `../apps` and `../personal`. `MEDIA_REPO`,
  `APPS_REPO` and `PERSONAL_REPO` point it elsewhere.
- **The standby runs the gateway's DNS pins**, AdGuard Home and Unbound, and
  copies of `gateway.conf`, `dns-health.sh`, `lib.sh` and `render.sh` with
  keepalived's shared parameters. The gateway's `validate.sh` compares them
  with `../standby` (`STANDBY_REPO`) while failover is on, and CI always.
  A pin moves on the standby first, then on the Pi
  (gateway/docs/07-standby.md).
- **The standby is optional.** With the gateway's `DNS_VIP` and
  `STANDBY_LAN_IP` empty, nothing on the Pi reads, runs, monitors or waits
  for it: no keepalived, firewall rule, sync, monitor or parity check.
  `tests/validate.sh` runs the gateway that way without `standby/` beside it,
  so a change that makes the Pi need the Zero fails CI.
- **So is the Proxmox host, and each of its guests.** With the gateway's
  `PROXMOX_HOST`, a VM's `VM_*_HOST` or a DMZ host's address empty, as
  `.env.example` ships them, nothing on the Pi routes to, watches, tiles or
  compares that guest, and setting the address, then `make reload`, brings
  it in (gateway/docs/08-proxmox.md §13). `tests/validate.sh gateway-pi` runs
  the gateway with all of them empty, so a change that makes the Pi need the
  host fails CI.
- **Shared values are spelled alike in both `.env` files**: `DOMAIN`,
  `PI_LAN_IP`, each VM's address and `ADMIN_SUBNET`. Each VM's
  `COMPOSE_PROFILES` is copied into the gateway's `.env` as
  `MEDIA_PROFILES`, `APPS_PROFILES` or `PERSONAL_PROFILES`. On the Pi, a VM
  directory's `.env` holds only the lines the comparison reads
  (gateway/docs/04-services.md).
- **The dashboard's Updates group** runs each directory's own
  `check-tags.sh --json --min-age 3` from the Pi's full clone, for the VMs
  whose addresses the gateway's `.env` sets, and with the Renovate VM's set
  reads that VM's `scripts/status.sh` over SSH, as `renovate-status`, whose
  one key runs that script alone (gateway/docs/04-services.md, "Renovate on
  the dashboard").
- **Renovate's VM runs `renovate/compose.yaml`**, and so does the workflow
  when started by hand. Each run reads the root's `renovate.json5` from
  GitHub and runs `tools/estate.py` after a move. `renovate/`'s
  `validate.sh` holds the run's time to `renovate.json5`'s schedule and the
  workflow to runs by hand.

A change to any of these is one commit that touches both sides.

## 3. Names that stay

Host state keeps the names it had before the five repositories became one, and
no change of layout renames it. That covers the project names, and with them
every container, its unit, every volume and every network (`gw-*` and `gw_*`,
`sb-*` and `sb_*`, and each VM's), the systemd units, the paths
`/etc/selfhost-<host>/`, `/var/lib/…` and `/srv/backup/<host>`, and the
`# BEGIN selfhost-gateway` markers that installed hosts carry. A unit names the
path of the checkout it runs from, so a host that moves its checkout reinstalls
its units from the new one
([docs/monorepo-migration.md](docs/monorepo-migration.md)).

## 4. Workflow

1. Branch from `dev`. One pull request per change, however many directories
   it touches.
2. Read the briefing of each directory touched, and the gateway's when a
   VM's routes, sign-in, monitors or profiles change. Then search each
   one's `docs/decisions.md` for what the change touches, and read every
   row that names it. A change to behaviour a row describes updates that
   row in the same commit.
3. Run `tests/validate.sh --strict` and `python3 tools/estate.py check`
   before pushing: CI runs them on a pull request into `main` alone
   (`.github/workflows/ci.yml`), so for a pull request into `dev`,
   Renovate's included, they are the proof. The first runs each directory's
   `validate.sh` against `tests/fixtures/`, test values that never touch a
   real `.env`, the gateway's three times: with failover off and no
   `standby/` beside it, with failover on, and with no Proxmox host. A
   fixture gains a variable when
   `.env.example` gains one. On a host, `make validate` checks the host's
   own `.env`.
4. A pin moves only once its release notes and source are read, its
   citations moved, and the image run. The run is recorded.
5. A record of what was run, found and decided goes at the end of that
   directory's `docs/records.md`, in the style of the records before it:
   the gateway's under the next letter, a VM's as its next item. The
   standby, whose runs so far are recorded in its decision rows, starts one
   with its next. The briefing keeps what is true now and cites the record.

## 5. Conventions

- **Commits** follow Conventional Commits, `type(scope): summary`
  ([the specification](https://www.conventionalcommits.org/en/v1.0.0/)).
  The type is `feat`, `fix`, `perf`, `refactor`, `docs`, `test`, `build`, `ci`,
  `chore` or `revert`. The scope is what the change is about: a directory
  (`gateway`, `standby`, `media`, `apps`, `personal`, `renovate`), `tools`,
  `tests` or `docs`, or `estate` for one across several. A pin's move is
  `build(deps)` and an Action's `ci(deps)`, as Renovate writes them
  (`renovate.json5`). The summary is imperative and lower case with no full
  stop, the subject line at most 72 characters, and the body says why. A change
  a host cannot take by `make reload` alone, a new `.env` value, a router
  setting or a step by hand, adds `!` before the colon and a `BREAKING CHANGE:`
  footer that says what to do. Commits before 2026-11-19 keep their own form.
  History is never rewritten for it.
- **Typography.** No em dash and no semicolon in any sentence a person
  reads: pages, comments, the messages a script prints, commit messages and
  pull requests (2026-11-23, the owner's rule). A spaced hyphen or en dash
  standing for a dash counts as one. Use a full stop, a comma, a colon,
  brackets or a new sentence instead, in plain and grammatical English.
  Every page was rewritten to it the same day, and every script's comments and
  messages on 2026-11-27, code untouched. Records keep their words, as below.
  `tools/estate.py check`, which CI runs, fails a page whose prose or diagram
  labels break the rule, an em dash in any other file, and a semicolon between
  words in a comment. In `gateway/`, `standby/`, this page and `docs/`, `§` is
  allowed and lines wrap at 80. In `media/`, `apps/`, `personal/` and
  `renovate/`, write "section N" for `§`, and wrap lines at about 76 to 78.
  Australian English throughout.
- **No links to Claude sessions**, in a commit, a pull request, a page or
  anywhere else in the estate (2026-11-23, the owner's rule).
- **History reads through the move.** Every file carries its repository's
  whole history, rewritten under its directory on 2026-11-06, so
  `git log --follow <dir>/<file>` and `git blame` reach its first commit.
  A commit hash quoted before that date in the standby's or a VM's records
  is its old repository's. `docs/history/<dir>-commit-map.txt` gives each
  one's hash here. The gateway's hashes did not change.
- **Records are verbatim.** Each `docs/records.md` holds the records that
  stood in its briefing until 2026-11-06, unchanged, names of the old
  repositories included. Fix the briefing, not the record.
- **A briefing stays short.** It says what is true now and what must hold.
  The argument for a choice goes in `docs/decisions.md`, the evidence in
  `docs/records.md`, each cited from where it matters.
- **A version on a page of current state is its pin.** An image's reference,
  a version beside its name, or a tag named alone in a shape only that
  image's pins have, that is not what the stacks pin fails
  `tools/estate.py check`, so a pull request that moves a pin fails until
  the prose naming the old one moves too. A version kept on purpose, the one
  a test ran against or a pin that never existed, carries `<!-- not a pin -->`
  on its line. Records, decisions, gaps and failure modes quote old versions
  freely. Better still, name no version in prose: `docs/facts.md` has them.

## 6. Decided for the estate

| Decision | Why | Do not |
|---|---|---|
| **One repository, a directory per host** (2026-11-06, the owner's choice, docs/architecture-review.md, F9) | A change across the Pi and a VM is one commit and one review, the gateway's parity checks always find their sibling in a full clone, and one CI covers all five | Split a directory back out: each change across hosts becomes a pull request per repository again, and a check that finds no sibling notes it rather than failing |
| **Each host checks out what it runs**: the Pi a full clone at `/opt/selfhost`, the Zero and each VM a sparse clone of its own directory and `tools/`, the scripts the hosts share | The Pi's checks and dashboard read every sibling. No other host needs another's configuration, and none should hold it | Give a VM a full clone to save a step: it then carries the Pi's and the other VMs' configuration for nothing |
| **Every image pinned by tag and digest**, `name:tag@sha256:<index digest>`, in each stack and each Dockerfile's upstream stage (2026-11-06, docs/architecture-review.md, F4) | A tag is a pointer its publisher may move, and some do by design (linuxserver's, Jellyfin's `version-12.4ubu2604`). The digest names bytes, the multi-platform index's, so the Pi, the Zero and the VMs run the same image whatever the registry later does. Every `validate.sh` and `tools/estate.py digests` refuse an image pulled without one. Each `check-tags.sh` reports a tag that now names another image as `rebuilt` | Drop a digest to save a step: the pin then means whatever the tag names at the next pull, which is how a host comes to run bytes nobody chose |
| **A private registry: this repository's packages on GHCR**, holding the images CI builds from each directory's Dockerfiles. A host pulls the one built from exactly its own files and domain, and builds it otherwise (2026-11-06, the owner's question in the review's §6, F4) | Every repository here is private, and the images are not neutral: Homarr's and BentoPDF's carry the household's domain, and the set of them says what the household runs. GHCR's packages take the repository's access, CI publishes on a push to `main` alone with the workflow's own token and no stored secret, a pull request into `main` building the same images with a token that writes no package, and a host reads with a token that can read packages and nothing else, or none, and builds. A reference is a hash of the image's inputs, its files, its build arguments and its platform, so no host runs an image built from files it does not have, and CI never writes one twice. No signatures: a keyless one would publish this repository's identity to a public transparency log, and a key would be one more secret that nothing here verifies | Make the packages public: the domain and the inventory go with them. Pull by tag alone: a host could run an image built from other files than its own. Drop the local build: a host without the token, or the registry down, could not deploy. Publish from every branch again: a reference is written once, so a branch that wrote one first, before the reviewed change that computes it merged, would be what every host ran (docs/security-audit-2026-11-16.md, finding 3) |
| **One operating-system baseline for every host**, `tools/host-baseline.sh`, applied by each `host-prep.sh` and read by each `smoke.sh` (2026-11-06, the review's F2). It sets unattended-upgrades to Debian's origins, the security suite and point updates, and on Raspberry Pi OS to its own archive as well, which alone carries the kernel and firmware. It reboots at `HOST_REBOOT_TIME`, 01:30 on the Zero and the VMs and the owner's choice on the Pi. Its sshd drop-in, first in `sshd_config.d`, allows no passwords, no keyboard-interactive logins and no root. It also names the system and puts sudo-rs in sudo's place, as the rows **Debian 13, trixie, on every host** and **sudo is sudo-rs on every host** below say | The containers were pinned and read release by release and the systems under them patched when someone remembered. On 2026-11-05 an OpenSSH advisory left nothing here able to say whether any host still took passwords. The drop-in is written only while an account that can sudo holds a key sshd would accept, in an `authorized_keys` only it can write, so the baseline never locks its operator out. Until then the smoke test fails. `ADMIN_SSH_KEYS` in `.env`, public keys and so no secret, puts the operator's there first, added and never removed, so no host needs `ssh-copy-id` by hand. Podman's packages are Debian's, and move with its updates: no daemon holds the containers, each kept by its own conmon, as Docker's engine held them, whose every upgrade restarted them all. The gateway's bouncer stays out, held at its pin (the next row). The Proxmox host gets the same as steps (the gateway's docs/08-proxmox.md, section 6), with root's logins by key rather than none, since the VMs' pages reach it as root | Turn on automatic reboots for the Pi without choosing the time: ingress, sign-in and the VPN stop with it. Write the drop-in without the key check: a host set up with a password locks its operator out. Add a vendor's repository to the origins: a night's upgrade moves a package nobody read |
| **Each host's own packages at versions the repository names**, `tools/host-packages.txt`, installed by every `setup.sh`'s first step, `packages`, again at each `make reload` and the standby's `make setup`, and read by each `smoke.sh` (`tools/host-packages.sh`, 2026-11-07, the owner's request): the gateway's CrowdSec bouncer at an exact version from its vendor's repository, held with apt-mark. Debian's at floors, Podman's among them since Docker's engine left on 2026-11-27 (docs/podman.md), the archive's newest build when last raised, which `tools/estate.py floors` and the dashboard's Host packages tile name the archive passing, and `floors --write` raises (2026-11-20, the owner's request) | The images were pinned to bytes and read release by release, while the packages under them were whatever the operator installed the day they followed a vendor's guide, and the bouncer whatever packagecloud served, and nothing moved again unless someone remembered: a host rebuilt today would run other packages than one built last month. An exact pin, held, is what a person chose, and nothing else moves it: Renovate proposes each release from the vendor's arm64 index, a person reads and merges it, and each host's next reload installs it. The keys are committed, their fingerprints held by `tools/estate.py`, so no install trusts that day's download. Debian's packages take floors, not pins: the archive keeps only its newest build of each, so an exact pin stops installing at the next security release, and a hold would keep that release off the host, undoing the baseline above. A floor still has to move, or a host that unattended-upgrades stopped reaching passes every check: the estate's own tool reads trixie, its point updates and its security suite, which Renovate's deb datasource cannot, since it asks for the `Packages.gz` that suite does not publish, and counts a build only once amd64 and arm64 both have it, so no host is asked for what its archive lacks. The list names what the estate installs, configures or calls, sshd and unattended-upgrades among them, and leaves the rest of the system to unattended-upgrades, whose runs `tools/host-baseline.sh` checks. A package newer than its pin is refused, not downgraded, and a host that still has Docker's engine is refused, for `tools/from-docker.sh` to retire | Pin Debian's packages exactly: a fresh install fails at the next security release, and a hold keeps the security updates off. Drop the bouncer's hold: an upgrade by hand moves it onto a release nobody read. Fetch the keys at install time: what is trusted is then whatever that day's download serves. Install a package by a vendor's script: a remote script run as root, installing the newest rather than the pin. Raise a floor to one architecture's build: the other's hosts stop at the packages step until theirs is built |
| **Podman, from Debian 13, with Quadlet, on every host**: root's on the Pi, the Zero and the media VM, a service account's on the apps, personal and Renovate VMs (2026-11-27, the owner's choice: "Move to podman or a better alternative", every host in one change, rootless on the VMs) | No daemon holds every container as root: each container is a systemd unit Quadlet makes, started at boot by its host's target, restarted by systemd, its log in the journal, and on three VMs nothing of the stacks is root at all. Podman's packages are Debian's, moving with its security updates, so nothing is pinned or held, where Docker's engine was six packages from a vendor's repository, moved together by hand. The stacks stay Compose files, read as Compose read them by `tools/quadlet.py`, so their syntax, Renovate's manager, every check that reads the model and `docs/facts.md` stay as they were. What Podman does otherwise is in the stacks and the firewalls now: no name service on any network, since aardvark-dns answers NXDOMAIN for outside names on an internal network, so fixed addresses and hosts lines, the estate's own drops between networks, which netavark keeps none of, ports below 1024 open inside each container's namespace, which Podman leaves at 1024, and the socket proxies on Podman's API (docs/podman.md). Weighed and set aside: Docker rootless, still a daemon for each account and a vendor's packages to pin. podman-compose, a reimplementation of Compose with no units of its own. Kubernetes manifests for `podman kube play`, every stack rewritten into another format for nothing on a single host. k3s or Nomad, an orchestrator for hosts that each run alone | Run Compose against Podman's socket: a long-lived API service then holds every container's life again, as Docker's daemon did, and the units, their ordering and their restarts are lost. Give a rootless VM's account a sudo rule: the stacks become root's in all but name. Turn a network's name service back on: an internal network's containers resolve nothing outside, and the rest ask through the host, where the firewall cannot tell them apart. Install Podman from another repository than Debian's: the floors and the security updates no longer cover it |
| **Debian 13, trixie, on every host** (2026-11-23, the owner's question). On each VM, Debian's netinst image at its newest point release: root given a password that only the console takes, the operator the first account and a member of the group `sudo`, and no software chosen but the SSH server and the standard utilities (each VM's docs/01-proxmox.md, section 1). On the Pis, 64-bit Raspberry Pi OS Lite, which is Debian 13 with the Pi's own archive beside it. `tools/host-baseline.sh --check` fails a host on any other system. The estate moves to Debian 14 all at once, the Pis as Raspberry Pi OS does, after 14's first point release and before trixie's full support ends on 2028-08-09 | One system under every host keeps one of everything: one archive for `tools/estate.py floors` to read, one baseline, and one Podman, Debian 13's own, under every stack. Raspberry Pi OS is Debian 13 already, so the VMs run the same system on another architecture. trixie has Debian's full support until 2028-08-09 and its LTS until 2030-06-30. It packages NVIDIA's 550 driver, the last for the media VM's Pascal card, which DKMS builds against trixie's own kernel, and the netinst image installs that kernel and nothing that was not chosen. The root password is the way back in through Proxmox's console when sudo or SSH fails, and SSH refuses root. Weighed and set aside: Ubuntu 26.04 LTS, with sudo-rs as its sudo and five years of support, which would be a second system, with its own archive and pockets for the floors, another Podman, snap, netplan and Pro's prompts. Fedora CoreOS and Flatcar, which update themselves atomically but bring their own engine, which the estate's floors cannot hold, take NVIDIA's driver only as a module built apart, and have no apt for the baseline. Alpine, on whose musl NVIDIA's driver is not supported, and whose OpenRC runs none of the units. Proxmox's containers in place of VMs, which share the host's kernel and need a container engine nested in them. Debian's cloud images, quicker to start from, which bring cloud-init and, in their smaller form, the cloud kernel, for four VMs that are each installed once | Install a VM from another system, or from another image than Debian's netinst: the floors and the baseline are trixie's, and `--check` fails it. Move one host to Debian 14 alone: the floors are read for one codename at a time. Give the media VM a kernel from trixie-backports: the 550 module does not build against it (media/docs/01-proxmox.md, section 3) |
| **sudo is sudo-rs on every host** (2026-11-23, the owner's request): Debian 13's own sudo-rs, at its floor in `tools/host-packages.txt`, in the original's place, put there by `tools/sudo-rs.sh`, which the baseline runs at each `host-prep.sh`, so at a host's next `make reload` or the standby's `make setup`. The original stays installed, diverted by dpkg to `sudo.ws` and held without its setuid bit by a `dpkg-statoverride` on `/usr/bin/sudo`. `/usr/bin/sudo` is a wrapper of two commands that adds 022 to the caller's umask, as the original does, then runs sudo-rs, and `visudo` is visudo-rs. `selfhost-sudo-rs`, a package of no files built on the host, depends on both and is protected, so neither apt nor dpkg removes either. Raspberry Pi OS's `010_global-tty` is set aside, and `sudoedit` is gone. `tools/sudo-rs.sh --undo` puts the original back and holds it there, and `--release` ends the hold. The Proxmox host has no sudo to replace: its shell is root's | The original is C, setuid root on every host, and its memory errors have given ordinary accounts root before, Baron Samedit (CVE-2021-3156) among them. sudo-rs is a memory-safe sudo that reads the same `/etc/sudoers` and PAM files, Ubuntu's default since 25.10, and Debian 13 carries it with security support. Nothing changes until sudo-rs reads the host's policy without a word on its standard error and lets root, the group `sudo` and the account running setup run commands as root, and a failure after that puts the original back, so the switch cannot lock its operator out (`tests/sudo-rs.sh`, 81 checks, and gateway/docs/records.md §7al). The original stays because Raspberry Pi OS's `rpi-eeprom` needs it, through `raspi-utils` and `raspinfo`, and because its policy and PAM files are those sudo-rs reads. dpkg looks an override up by the name the package gives a file, not the diversion's, so one on `sudo.ws` was undone by the original's first reinstall, as the run showed. sudo-rs 0.2.5 runs a command with its caller's umask, 002 for an account on Debian 13, so the files root made would be writable by their group, which logrotate, for one, refuses. sudo-rs 0.2.7 sets the umask as the original does, and the wrapper is then merely redundant. Without the guard, `apt remove sudo-rs` would leave sudo nothing to run, and apt would swap the original for sudo-ldap, which provides `sudo` with no version, so the guard's dependencies carry one. `010_global-tty`'s one setting, a ticket that all of an account's terminals share, is unknown to sudo-rs 0.2.5, which asks in each terminal instead. sudo-rs keeps a record of its own, so the first sudo after the switch asks for the password again | Remove the original: the Pi's bootloader updates go with it, and so do the policy and PAM files sudo-rs reads. Put the override on `sudo.ws`: the next upgrade of the original is setuid again. Link `/usr/bin/sudo` to sudo-rs while sudo-rs is older than 0.2.7: every file root makes is writable by its group. Take sudo-rs from trixie-backports: the security suite's unattended upgrades no longer reach it. Count on `sudoedit`, `--askpass` or I/O logging: sudo-rs 0.2.5 has none of them |
| **Resources checked every five minutes on every host**, `tools/host-health.sh` from a `<host>-health.timer`, alerting through each host's own `alert.sh` (2026-11-06, the review's F10): each filesystem's space or inodes past 85 %, memory available under 10 %, a container past 75 % of its PID limit (2026-11-16), a Pi's SoC at 80 °C or throttled by its firmware, each in `.env` | Status was up or down, so a disk filling or memory running out showed first as an outage. Every host already alerts on a failed unit, so the check is a unit that fails. Each `alert.sh` holds the first failure, a scan's moment, reports the second naming the breach in sizes and per cents, and reminds hourly. On the Pi a success also reaches Uptime Kuma, as every gateway job's does, so a timer that stopped pages there. On the others `make smoke` fails while it is not running. A push to Kuma from each VM was weighed and left: it needs an unauthenticated route through Traefik and a token on each VM, for what the VM's own alert already says. The Proxmox host's temperatures stay unwatched: no guest can read them | One check per resource, each its own timer: five times the units for one decision. Alert at the first breach: a library scan pages the household |
| **Each off-box copy read back twice a month**, every byte, against the size and SHA-256 its push recorded (`tools/offbox-verify.sh`, a `<host>-offbox-verify.timer` beside each push, 2026-11-06, the review's F1) | The push checks the size the remote reports as it uploads, and nothing looked again: an object expired by a lifecycle rule, replaced or truncated, or a key that can no longer read, would show only on the day the archive is needed. One script for the four hosts that push, since their markers share a format. Streamed, so it needs no room. Twice a month, not monthly: the Pi's Uptime Kuma waits for its run, and 2.5.11 holds a monitor's wait in one `setTimeout`, which Node runs at once past 24.8 days, so the gateway's `validate.sh` refuses a monitor that would wait longer. It cannot show that a copy decrypts: the private key is never on a host, so that drill stays the owner's | Read back monthly: the Pi's push monitor would check without pause. Decrypt on the host: the private key would sit beside what it protects |
| **Renovate, self-hosted, on a VM of its own** (`renovate/`, since 2026-11-19, the owner's choice, from a scheduled workflow from 2026-11-06), not the hosted app (the owner's question in the review's §6), **weekly**, on Monday mornings at 04:47 in Sydney in either season, its timer written in Sydney's zone. The workflow kept, **by hand alone**, as its fallback | It runs from its own image, pinned by digest in `renovate/compose.yaml` and moved by itself like any other pin, so no third party holds a token to this repository. It runs `tools/estate.py` after each move, which keeps the tags of images built here at their upstream release and `docs/facts.md` current, which the hosted app's sandbox would not. Its rules are the estate's: three days' age, the holds each `check-tags.sh` keeps, the pins two directories share moved in one request, and digests refreshed weekly. Its one secret, `RENOVATE_TOKEN`, pushes to the branch every host deploys, so it is kept on a VM that runs nothing else, in that VM's `.env`, and handed to the container for one run. The workflow, with the same token in the repository's secrets, runs the same file and script when the VM cannot. Until the owner makes the token, nothing runs: no run of the workflow from 2026-11-06 got past its check for it (docs/architecture-review.md, §6). It merges nothing | Run it from `GITHUB_TOKEN`: that token may not change a workflow, and Renovate moves the Actions' pins in them. Give the workflow a schedule again: two Renovates push over each other's branches. Move the VM's run out of Monday's first six hours in Sydney: the week's digest refresh, scheduled there, would never be proposed. Move it onto another host: the token then sits beside services that fetch untrusted content, or beside the boundary. Merge without reading: what CI cannot judge, a security release's notes and a patched image's assumptions, still needs a person |
| **The standby is optional** (2026-11-19, the owner's request): with the gateway's `DNS_VIP` and `STANDBY_LAN_IP` empty, as `.env.example` ships, failover is off and the Pi reads, runs, monitors and waits for nothing of `standby/`, the parity check included | The Zero buys one thing, the LAN's DNS while the Pi's AdGuard is down, and costs a second host to patch, power and watch. Every gateway script already gated keepalived, the firewall's rules, the sync, the monitors and the hand-offs on the two addresses. What still leaned on the Zero was the parity check, which held a Pi with no standby to files no host ran, a smoke note about a sync with nothing to sync to, and pages that counted the Zero among the machines. The parity check runs again the moment failover is turned on, before anything takes the address, and CI runs the gateway both ways on every pull request into `main`, the off run without `standby/` beside it | Read `standby/` from the gateway with failover off: a Pi without a Zero comes to need one. Drop the failover-on run from CI: the two drift unseen until the day the Zero takes over |
| **The Proxmox host is optional, and each of its guests** (2026-11-20, the owner's request): with the gateway's `PROXMOX_HOST`, a VM's `VM_*_HOST`, `DMZ_WEB_HOST` or `DMZ_API_HOST` empty, as `.env.example` ships them, the Pi routes to, watches, tiles and compares nothing of that guest. Authentik keeps every provider and client ready | A Pi installed before its Proxmox host was given addresses for guests that did not exist, so Traefik answered their routes 502 and Uptime Kuma paged for some thirty monitors until the host came. Each address now guards what names it: a route file by its first line, a tile, a group or a monitor by a block `render.sh` keeps while it is set, the firewall's `vm_hosts` and `recovery-refused` from the VMs set, and a VM's parity check by its address. Per address, so the guests can come one at a time. Authentik's side stays declared, with the secrets the env step made, so a guest added later needs its address and `make reload` alone (gateway/docs/08-proxmox.md §13). CI runs the gateway with all of them empty, beside the full run | Require an address again: a Pi with no Proxmox host cannot be installed, and CI's `gateway-pi` run fails. Gate Authentik's providers on the guests too: adding one later changes Authentik as well, and its routes answer 404 until the authentik step has run |
| **The installers' progress bar prints whole lines** (`tools/progress.sh`, 2026-11-19, the owner's request): each step's heading carries its number among the run's, a bar of the steps done and the time taken, and the run ends with the bar full or where it stopped | A footer pinned to the screen's last line, as apt draws one, was weighed: it needs a scrolling region, which a run killed part-way leaves set, which a pager or a program's own bar inside a step resets, and which not every terminal keeps in its scrollback, the record an operator scrolls back through when a step fails. Headings cost none of that: a step's output, its prompts and sudo's question are as they were, and a log or `tee` reads the same, in ASCII. Steps differ too widely for a count of them to estimate the time left, so the bar shows the time taken | Pin the bar with a scrolling region: the scrollback the failure messages rely on may go with it. Estimate the time left from the step count: the gateway's stack step alone can take most of a run |
| **CI on a pull request into `main` alone**, and the images built there. **Published on a push to `main` alone**. **Renovate weekly**, on its own VM since 2026-11-19 (the row above). Each workflow also started by hand (2026-11-17, the owner's, once the account's Actions minutes for the month ran out) | Every push to every branch ran CI's seven jobs, and the Images workflow's four where an image's inputs changed, agent sessions' and Renovate's branches among them, and the month's minutes were spent by 15 November, after which no job starts at all, Renovate's own included. `main` is the branch `dev` is released to, so every check is kept there. A pull request into `dev`, Renovate's included, is proved by `tests/validate.sh --strict` and `python3 tools/estate.py check` run locally (§4). The hosts deploy `dev` (docs/monorepo-migration.md), so a merge into it reaches them before CI has run: a release that breaks an image's patch shows at the latest when a host builds it, where `make update` and setup's stack step stop before anything is replaced. Publishing from `main` alone ties the registry to what CI checked: between releases a host on `dev` builds itself any image whose inputs `main` has not published, as before 2026-11-06, and pulls again once `dev` is released. Renovate runs once a week, on the Monday morning its digest refresh is scheduled for, so each week's moves arrive together | Start CI on a push again: the minutes go on every agent's and Renovate's branch. Keep a pull request from `dev` into `main` open: each push to `dev` runs CI on it again, so open it when `dev` is to be released |
| **Every timer keeps `TZ`'s time**: each `OnCalendar=` a host's `schedule.sh` writes names `${TZ}`, from that host's `.env`, whatever zone the host itself keeps, Renovate's run alone naming Sydney's (2026-11-28, the owner's choice) | Nothing in the estate sets a host's own zone, which is whatever its image or installer left. The test hosts' was UTC, where the Pi's 03:00 backup would run in Sydney's afternoon. A zone in `OnCalendar=` has been systemd's since 235, and systemd refuses a timer whose zone it cannot read, so each `schedule.sh` refuses such a `TZ` before it writes a unit, and each `validate.sh` asks `systemd-analyze`. `TZ`'s own clock changes still apply. In Sydney's, on the night the clocks go forward no time from 02:00 to 02:59 exists, and systemd 257 skips a timer set there for that night alone. The apps and personal VMs' backups are set there, so each timer runs `backup.sh --nightly` again an hour later, which does nothing when tonight's archive is there and is that night's backup otherwise (2026-11-29). When the clocks go back, such a timer runs once | Do not write an `OnCalendar=` without `${TZ}`: `tools/estate.py check` fails it. Do not give `TZ` POSIX's `:Area/City` or a rule string: systemd refuses both. `systemctl list-timers` shows each time in the host's own zone |
