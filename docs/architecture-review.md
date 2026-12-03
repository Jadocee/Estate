# Architecture review: the five repositories, and the design to grow into

On 2026-11-06, the request was for the architecture to be audited, and for how
it can be improved and what the ideal architecture is to be recorded. This
page is that record. It covers all five repositories as they stood on
2026-11-06, after that day's pin moves: this one, the standby
(standby/) and the three VMs (media/, apps/,
personal/). It was written from their Compose stacks, scripts,
READMEs, AGENTS.md files and the runs of 2026-11-06 (§7w), not from memory,
and it changes nothing by itself: each improvement below is a proposal, and
§6 lists what is the operator's to decide.

**Resolved the same day.** §6's questions were decided on 2026-11-06,
and every finding was then worked: §8 records what each became, the commit
that did it, and what is left that only the operator can do. The page above it
stands as the review was written.

The short answers:

- **Keep the design.** It has one boundary that terminates TLS, authenticates
  and routes, nothing public but WireGuard, default-deny at every layer, VMs
  that answer the Pi alone, configuration declared and converged by scripts,
  every image pinned, and checks that have been seen to fail. None of the
  findings below argues for a different topology.
- **What it lacks is mostly around the code, not in it.** No repository runs any
  check on its own. The hosts' operating systems are outside all five. The media
  VM's backups never leave the Proxmox host. Images are pinned by tag, not by
  content, and nine are rebuilt on the hosts at deploy time. What the system
  knows about itself is spread through 1.8 MB of prose.
- **The ideal is the same topology fed by a pipeline**: each pin move
  proposed as a pull request, proved in CI against the repositories' own
  fixtures, every image built and signed once and pulled by digest, the hosts
  themselves declared, every VM's data off-site, and the Pi restorable onto
  a spare within the hour (§4).
- **The path has four phases** (§5). The first takes days and closes the
  three largest risks: media's backups, the hosts' patching and SSH, and
  continuous checks.

## 1. What there is

| Host | Role | Repository | Runs |
|---|---|---|---|
| Raspberry Pi 4, 8 GB | the boundary: ingress, identity, DNS, VPN, egress proxy, logs, status | gateway/ | 17 images, one rebuilt here (Uptime Kuma) |
| Raspberry Pi Zero 2 W | standby resolver, holding `DNS_VIP` when the Pi cannot | standby/ | AdGuard and Unbound at the Pi's pins |
| Proxmox VE host | three VMs, one physical machine | none (docs/08-proxmox.md) | none |
| media VM | Jellyfin, the \*arr apps, downloads behind a commercial VPN | media/ | 25 images, three rebuilt (Homarr, Tdarr, Bazarr) |
| apps VM | the household's browser tools and search | apps/ | 7 images, four rebuilt (BentoPDF, SearXNG, changedetection.io, IT-Tools) |
| personal VM | budget, investments, subscriptions, bookmarks, contacts, gym | personal/ | 11 images, one rebuilt (Wallos) and one of its own (the household job) |

Around them are some 47,000 lines of shell and the Python it embeds, of which
15,902 are the five `validate.sh` and 5,559 the five `smoke.sh`, and five
AGENTS.md files of 747, 495, 271, 209 and 72 KB. No repository has a workflow
under `.github/`. Every image is pinned by tag, its digest written down in prose
when chosen. Nightly backups run everywhere but the standby: the gateway, apps
and personal push them off-site, encrypted, once `BACKUP_OFFBOX_REMOTE` names a
remote, and media keeps them on the Proxmox host's own HDD with no way to push
them at all.

## 2. What holds

These were re-read for this review and stand. The findings do not touch them.

- **The boundary.** Every route sits behind forward auth, the LAN-only and
  admin chains decide who may ask at all, refusals are routers of their own
  at priority 500 that `validate.sh` walks, and CrowdSec bans at the edge and
  in nftables. A VM's firewall admits the Pi alone, and the media VM's
  download side has no path out but the VPN, enforced twice.
- **Least privilege per container.** Read-only roots, no capabilities,
  numeric accounts, socket proxies that refuse every write, internal
  networks for databases, and egress named per network.
- **Declared state.** Homarr, Uptime Kuma, AdGuard, Authentik's access and
  the Homepage tiles are converged from files, with a `--check` that reports
  drift. Secrets are generated once and never replaced over state bound to
  them.
- **Pins that move only when read.** `check-tags.sh` in each repository and
  the Updates group show what has moved. Each move so far has been read
  against its source and run before it landed.
- **Failure written down.** Known gaps, failure modes and what each check
  proves are recorded, and each check was seen to fail before it was trusted.

## 3. Findings, ranked

Ranked by what a failure would cost and how likely it is, against what the
remedy costs. Evidence is from the repositories and the runs of 2026-11-06.

| # | Finding | Consequence | Remedy | Effort |
|---|---|---|---|---|
| F1 | The media VM's backups cannot leave the Proxmox host, and the others' leave only once given a remote | one disk or host failure loses every \*arr database, Jellyfin's users and history, Seerr's requests | `backup-push.sh` as apps and personal have it, and a remote set on all four | small |
| F2 | The hosts' operating systems are outside every repository | security updates and SSH policy rest on memory | a host baseline in each `host-prep.sh`, checked by `smoke.sh` | small |
| F3 | No repository checks itself | a regression lands unless the person moving a pin happens to test the path it breaks | CI on every pull request, from the repositories' own fixtures | small, then medium |
| F4 | Images pinned by tag. Nine rebuilt on the hosts at deploy time | the bytes behind a tag can change. A deploy depends on npm and GitHub answering | digest pins. Images built and signed once, pulled by digest | medium |
| F5 | No whole-VM backup. One Proxmox host | restoring a VM means reinstalling it, then its data | vzdump of the system disks to the NAS, a restore rehearsed | medium |
| F6 | The Pi is a single point of failure for all but DNS | ingress, sign-in, VPN and egress stop with it | a cold spare and a rehearsed restore. Later, a warm one | small, then large |
| F7 | 1.8 MB of AGENTS.md, current state and history mixed | slow to read, and it drifts | a short briefing per repository, dated records apart, facts generated | medium |
| F8 | Upstream bundles patched by text in nine images | every release is re-read by hand, and the patches grow | upstream fixes where possible. A patch inventory checked by CI | ongoing |
| F9 | Cross-repository facts held equal by reading sibling checkouts, with the shell libraries copied five times | a change spans five pull requests. Copies diverge | one contract file and one shared library | medium |
| F10 | Status is up or down only | a full disk or exhausted memory shows first as an outage | thresholds pushed to Uptime Kuma | small |
| F11 | Secrets in each host's `.env` | readable by the checkout's owner and in containers' environments | Compose secrets or systemd credentials, per secret | medium |
| F12 | Upstream weak defaults kept, each mitigated | for example changedetection.io fetches without checking certificates | keep the gap lists. Patch or replace where it pays | none |

### F1: the media VM's backups never leave the Proxmox host

The media VM's `.env.example` says it plainly: the nightly archives on the
HDD are application state's "only other copy", and that HDD is in the same
machine, which keeps no Proxmox backups (media/ docs/01-proxmox.md,
section 4). The gateway, apps and personal each push their newest archive
off-site, encrypted to a recipient they require, once `BACKUP_OFFBOX_REMOTE`
names a remote (`backup-push.sh`, its own unit, so a failed push never
discards the local archive). Their `validate.sh` notes when none is set.
The library stays excluded, as now. The archive without it is small.

**Remedy.** Port `backup-push.sh` and its timer to media/ unchanged
in design, and extend the weekly restore drill to fetch the off-site copy
once a month. On the other three, set `BACKUP_OFFBOX_REMOTE`, if it is not
set already.

### F2: the hosts' operating systems are outside every repository

No repository installs or checks unattended security updates, a reboot
window for kernels, or the SSH daemon's policy. The containers are pinned
and read release by release. The operating systems under them, the Pi's
Raspberry Pi OS, the Zero's and the VMs' Debian and the Proxmox host, are
patched only when someone remembers. On 2026-11-05 Alpine published an
OpenSSH advisory, a password-authentication bypass for builds without PAM.
By its own account a build that uses PAM, as Debian's does by default, is
not affected, but nothing here would show whether any host still accepts
passwords at all. The firewalls deciding who reaches sshd, the Pi's
`@trusted_admin` and each VM's admin range, are the only codified control.

**Remedy.** A host baseline in each `host-prep.sh`: `unattended-upgrades` for
the security suite, with a nightly reboot window when one is required, and an
sshd drop-in with `PasswordAuthentication no`, `KbdInteractiveAuthentication no`
and `PermitRootLogin no`. `smoke.sh` reads `sshd -T` and the upgrades' last run.
The Proxmox host gets the same as a page of steps in docs/08-proxmox.md, since
no repository runs on it.

### F3: no repository checks itself

There is no workflow under `.github/` in any of the five. `validate.sh` and
`smoke.sh` run where someone runs them, and the containerised runs that
prove each pin move are written for the round and then discarded. On
2026-11-06 two regressions were caught only because that round's runs
happened to cover them: Homarr v2.11 is built on Debian, with no `wget`, so
the stack's healthcheck would have reported it unhealthy for good, and its
`apiKeys.create` refuses the `null` that `homarr.sh` sent, so a first setup
would have stopped (both fixed, media/ section 8). The upgrade path
passed every check. Only the fresh install failed.

**Remedy.** Two steps. First, a workflow per repository on every pull
request: ShellCheck, `validate.sh` against committed contract fixtures
(`.env` files of test values, as the contract runs already use), and the
YAML and Python checks `validate.sh` makes. No Docker is needed for that.
Second, the containerised runs kept as `tests/` and run in CI: each local
image built, each converge script run from empty and over the previous
release's data, as this round's runs were.

### F4: images pinned by tag, and rebuilt on the hosts

Every `image:` names a tag. None carries a digest. A tag is a pointer its
publisher may move: Docker Hub's `alpine:3.24.3`, pinned on 2026-10-22 when
its index listed six platforms, lists eight today under a new index digest.
The amd64 bytes stayed the same, but nothing here would notice if they had
not, and linuxserver.io rebuilds its images under the same version tags.
Nine local images are built on the hosts by `setup.sh` and `make update`,
each `ADD` checked against its sha256, which guards integrity but not
availability: a deploy needs the npm registry and raw.githubusercontent.com
to answer, and BentoPDF's build alone takes minutes and 1.39 GB of the apps
VM's disk.

**Remedy.** Pin `name:tag@sha256:<index digest>`. Teach `check-tags.sh` to
report a moved digest under an unchanged tag, and `validate.sh` to require
one. Build the local images in CI, sign them (cosign, keyless through
GitHub's OIDC), push them to a private registry, and let the hosts pull by
digest and verify the signature. `build:` leaves the stacks, and the hosts
stop needing outbound access at deploy.

### F5: no whole-VM backup, on one Proxmox host

The VMs' data is archived nightly, but no VM can be restored whole: after a
disk failure each is reinstalled from its docs, then its archive restored.
That is hours per VM, with three to do.

**Remedy.** A weekly `vzdump` of each VM's system disk to the NAS (the media
library's disk is already `backup=0`), and a restore of one VM to a scratch
ID each quarter. A Proxmox Backup Server would add deduplication and
verification, at the cost of one more thing to run.

### F6: the Pi is a single point of failure for all but DNS

The standby covers DNS and ad-blocking only (docs/07-standby.md). Traefik,
Authentik, WireGuard, Squid, the DMZ's routing, Dozzle and Uptime Kuma stop
with the Pi, and its storage is its likeliest failure. Authentik's database
and the ACME account are in its backup, so a restore is possible today, but
it has never been timed.

**Remedy, in order of cost.** (a) A cold spare: a second Pi 4 or 5 with the
OS imaged, `make restore` rehearsed onto it, and the time written down,
which is cheap and probably enough for a household. (b) A warm standby
taking the gateway's role as the Zero takes DNS, with keepalived for 443
and 51820 and Authentik's database replicated, which is a large change for
an uncommon failure and is not recommended now.

### F7: 1.8 MB of AGENTS.md

The briefings record why as well as what, which is their value, but current
state and every dated record share one file, the gateway's is 747 KB, and
the workflow asks for it to be read before any change. Prose also drifts:
on 2026-11-06 the standby's AGENTS.md still named adguardhome-sync v0.9.4
as the gateway's pin, three days after v0.9.6 replaced it (corrected that
day). Each pin move also moves dozens of citations by hand.

**Remedy.** Each repository keeps a briefing of current state, invariants and
decisions, a few tens of KB. The dated records move to
`docs/records/YYYY-MM-DD-*.md`. Tables of facts, pins, ports and routes are
generated from the code, and a check in `validate.sh` holds every version quoted
beside a pinned image's name to its pin.

### F8: upstream bundles patched by text

Nine local images exist to change what upstream ships: addresses on
jsDelivr, githack and Google Fonts moved to the household's own origins,
service-worker caches renamed, a refusal of a CORS proxy, a nginx template
extended. Each build fails loudly when upstream's shape moves, which is the
right failure, but each release is re-read by hand, and the patches only
grow.

**Remedy.** Ask upstream for a setting where one would serve every
self-hoster (an icon base address in Homarr, a Monaco path in Tdarr, local
assets in BentoPDF), and drop each patch as its setting lands. Meanwhile
keep each image's assumptions in one inventory that CI checks against
every new release before a person reads it.

### F9: cross-repository facts, and five copies of the libraries

Dozzle's hub and agent releases, the AdGuard and Unbound pins of the Pi and
the Zero, names, addresses and profiles are held equal by `validate.sh`
reading a sibling checkout where one exists (invariant 16), and `lib.sh`,
the firewall helpers, `check-tags.sh` and the backup scripts exist in three
to five copies, nearly every one now different from the others. A change
like 2026-11-06's spans five pull requests.

**Remedy.** Either one contract file, the shared versions and names,
published by this repository and vendored into the others, with CI comparing
it, and one shared library vendored the same way. Or, the larger option, one
repository with a directory per host (§4).

### F10: status is up or down only

Uptime Kuma and the off-site heartbeat say whether each thing answers.
Nothing watches disk, memory or temperature, and on the Pi Authentik alone
wants about 2 GB of 8. A full disk shows first as Postgres failing.

**Remedy.** A host timer per machine pushing thresholds, disk above 85 %,
memory available below 10 %, SoC temperature, to push monitors in Uptime
Kuma, which already alerts through `ALERT_URL`. Grafana and Loki were
weighed and declined on 2026-10-17 (§7g), and nothing here changes that.

### F11: secrets in `.env`

Each host's `.env` is 0600 and never committed, and some secrets already
moved to root-only files (gluetun's WireGuard key, qui's session secret).
The rest reach containers as environment variables, which `docker inspect`
shows to anyone in the `docker` group and `/proc/<pid>/environ` to the
account.

**Remedy.** Move each long-lived secret to a Compose secret, a file under
`/run/secrets` that the service reads, where the application supports one,
and write a rotation procedure per secret beside it.

### F12: upstream weak defaults

changedetection.io fetches without checking certificates (`verify=False` at
0.70.2), starts with two watches of its own, and offers an AI-assistant
server (off, and since 2026-11-06 not registered at all, `DISABLE_MCP`).
Tdarr is closed source. Each is recorded in its repository's gaps with its
mitigation, the firewall and forward auth chief among them. Replacing an
application is the remedy only where its gap cannot be closed by a setting
or a small patch.

## 4. The ideal architecture

The topology stays as README.md draws it. What changes is how releases reach
it, how the hosts themselves are kept, and how recovery is proved.

```mermaid
flowchart LR
  R["Renovate:<br/>one PR per pin,<br/>digest and notes"] --> CI
  O["Operator or agent:<br/>changes"] --> CI
  subgraph CI["CI on every pull request"]
    L["ShellCheck,<br/>validate.sh<br/>against fixtures"] --> B["build<br/>local images"]
    B --> T["tests/: converge<br/>from empty and<br/>over the last release"]
    T --> S["scan"]
  end
  CI -->|merge| P["build, sign,<br/>push by digest"]
  P --> REG[("private<br/>registry")]
  REG -->|"pull by digest,<br/>verify signature"| H["Pi, Zero,<br/>three VMs"]
  H --> BK[("nightly backups:<br/>local and off-site,<br/>every host")]
  BK -.->|restore drills| H
```

Its properties, beyond today's:

- **Every change is a pull request that CI has proved.** Pin moves arrive
  from Renovate with their digests and release notes. CI runs `validate.sh`
  against the fixtures, builds each local image and runs the converge
  scripts from empty and over the previous release's data. People read what
  CI cannot judge: security-sensitive releases (Traefik, Authentik,
  CrowdSec, AdGuard, WireGuard) and any patch whose assumptions moved.
- **Images are built and signed once.** Hosts pull by digest and verify the
  signature. No host builds, and a deploy needs nothing outside but the
  registry.
- **The hosts are declared too.** `host-prep.sh` owns updates, SSH, time and
  the Docker daemon's settings, and `smoke.sh` proves them.
- **Every host's data is off-site and restorable**, the media VM's included,
  with whole-VM images on the NAS and a drill per quarter. The Pi restores
  onto a spare within the hour.
- **Facts are generated and prose is short.** Each AGENTS.md says what is true
  now and why. The history lives in dated records, and tables come from the
  code.

### Alternatives weighed

| Option | What it is | For | Against | Verdict |
|---|---|---|---|---|
| A. Lean | §5's first phase only | least change | the toil and the hand-checking stay | the floor, not the goal |
| B. Pipeline | the design above | closes F1 to F10 with the tools already in use | a registry and CI to look after | **recommended** |
| C. Platform | k3s or Talos on the VMs, Flux or Argo CD, the Pi as an edge node | declarative and self-healing, standard tooling | re-implements what nftables, the socket proxies and the per-VM firewalls guarantee, with more moving parts than a household needs, and little room for it on the Pi | not recommended |
| D. NixOS hosts | each host declared as a flake, Docker kept for the services | the strongest answer to F2, with atomic rollbacks | rewrites every `host-prep.sh`. A steep learning curve | worth a trial on one VM later |

**One repository or five.** Five mirror the hosts and keep each checkout
small, which suits per-host deploys. One would make F9's changes atomic and
need one CI. The contract file and shared library of F9 give most of the
benefit without moving any history, so keep five unless the operator prefers
fewer pull requests.

## 5. The path

| Phase | Work | Proven by | Effort |
|---|---|---|---|
| 1. Close the largest risks | F1: `backup-push.sh` for media. F2: the host baseline in each `host-prep.sh` and its check in `smoke.sh`. The Proxmox page. F3, first step: a workflow per repository running ShellCheck and `validate.sh` against committed fixtures | an off-site media archive restored in a drill. `make smoke` showing key-only SSH and security updates on every host. CI green on a pull request and red on a planted error | days |
| 2. Make moves cheap | F4: digest pins, held by `validate.sh` and watched by `check-tags.sh`. Renovate, grouped per repository. F3, second step: this round's runs kept as `tests/` and run in CI. F7: the citation check | a Renovate pull request proved by CI without hands | weeks |
| 3. Build once | F4: images built, signed and pushed by CI. `build:` gone from the stacks. F7: briefings split from records. F9: the contract file and shared library. F10: thresholds | a host updated with no outbound access but the registry | a month or two |
| 4. Recover faster | F5: vzdump to the NAS and a quarterly VM restore. F6: a cold spare Pi and a timed restore | the times written into docs/01-install.md and media/ docs/01-proxmox.md | when the operator chooses |

## 6. For the operator to decide

- Renovate as GitHub's hosted app, or run from a scheduled workflow.
  **Decided: a scheduled workflow**, from Renovate's own image, pinned by
  digest (§8, F4).
- Renovate on one of the estate's own hosts instead of GitHub's runners, asked
  on 2026-11-19. Assessed that day (the gateway's docs/records.md, §7ae): it
  can, the same pinned image running on amd64 and arm64, a lookup of the whole
  repository in 44 s and at most 0.7 GB, and with no token every pin found but
  those on GitHub, the Actions' digests and the CrowdSec plugin's module. It
  saves little, a run of a few minutes a week, and it moves the one secret
  either way needs, a token that pushes branches and opens pull requests,
  workflows among them, from a repository secret lent to one job onto a host
  that deploys `dev`. Neither place had run it: the workflow's nine runs from
  2026-11-06 to 2026-11-14 each stopped at its check that `RENOVATE_TOKEN` is
  set, and the tenth found no runner, the month's minutes spent. Advised: the
  workflow, with the token set. On a host, a small VM of its own. **Decided: a
  VM of its own** (`renovate/`), its run a systemd timer at Monday 04:47 in
  Sydney, the token in its `.env`, and the workflow **kept, by hand alone**, as
  its fallback (the same day, renovate/docs/decisions.md). The
  token is still the operator's to make, for either.
- A private registry, or public images (they hold no secrets, but show what
  the household runs). **Decided: private**, this repository's packages on
  GHCR (§8, F4).
- Five repositories with a contract file, or one. **Decided: one**, this
  repository, a directory per host (§8, F9).
- Whether a cold spare Pi is enough, or a warm standby is wanted. **A cold
  spare**, as advised. The warm standby stays declined (§8, F6).
- Whether to keep applications that need patching where an alternative
  needs none (changedetection.io and BentoPDF are the heaviest). **Kept**:
  each patch is a few lines its build asserts, and changedetection.io's two
  weak defaults are now patched too (§8, F8 and F12).

## 7. What this review did not do

It ran nothing beyond the day's pin-move runs (§7w), changed no topology,
and measured no host: the Pi's memory, the SD or SSD's wear and the Proxmox
host's disks were not read. Its counts are the repositories' on 2026-11-06.

## 8. What each finding became, 2026-11-06

Each row names the commit that did the work on the branch `ccr-0a55d086-0foxzm`,
and what it ran. The last column is what only the operator can do. A finding is
closed when that column is empty.

| | Resolution | Commits | Left to the operator |
|---|---|---|---|
| F1 | The media VM's `backup-push.sh`, ported unchanged in design: each new archive encrypted and copied off with `rclone copyto`, a key that can delete refused, at 04:15 after the personal VM's push. On all four hosts that push, the newest copy read back twice a month, every byte, against the size and SHA-256 its marker recorded (`tools/offbox-verify.sh`). Twice a month, not monthly: Uptime Kuma 2.5.9 holds a monitor's wait in one `setTimeout`, which Node runs at once past 24.8 days, and the gateway's `validate.sh` now refuses such a monitor. That reason proved wrong on 2026-12-02: Kuma has waited with `unlimited-timeout`'s `setTimeout` since 2.5.0, so the schedule stays, for a copy gone bad to show within a fortnight, and `validate.sh` no longer refuses such a monitor (the gateway's records §7ba). The smoke tests fail an archive or a copy too old | `13e1a0c`, `2cc6dcc` | Set `BACKUP_OFFBOX_REMOTE` and `BACKUP_AGE_RECIPIENT` on each host, with the scoped keys each page gives. Decrypt and drill one copy, with the private key, where it is kept |
| F2 | `tools/host-baseline.sh` from each `host-prep.sh`: unattended-upgrades on Debian's security suite and point updates, and the Raspberry Pi archive on the Pi and the Zero, with a reboot at `HOST_REBOOT_TIME`. Its sshd drop-in allows no passwords, no keyboard-interactive logins and no root, and is written only while an account that can sudo holds a key sshd would accept. Each `smoke.sh` reads `--check`: `sshd -T`, the upgrades' last run, a reboot left waiting. The Proxmox host's own steps are in gateway/docs/08-proxmox.md, section 6 | `35d71bc`, `213f6e6`, `bcf2854` | Put your public key in `ADMIN_SSH_KEYS` in each host's `.env` before its next host step, which installs it. Choose the Pi's `HOST_REBOOT_TIME`, and follow the Proxmox steps |
| F3 | CI on every push: ShellCheck over every script, `tools/estate.py check`, and `tests/validate.sh --strict` for each directory against committed fixtures, the gateway twice. A check that did not run fails | `3c6ee4e`, `705473b` | Require the CI check on the default branch |
| F4 | Every pulled image and upstream stage pinned by tag and index digest, refused otherwise by every `validate.sh`. Renovate self-hosted on a schedule, with the estate's holds and groups. The images made here built once by CI into private GHCR packages under references their inputs give, pulled by a host with the same files, built there otherwise. No signatures: a keyless one would publish the repository's identity, and a key would be a secret nothing verifies | `3fb0a41`, `ea173e6`, `3746a3b` | Set `RENOVATE_TOKEN`, set `ESTATE_DOMAIN` for Homarr's and BentoPDF's images, and give each host `GHCR_USER` and a `read:packages` token |
| F5 | The steps for a weekly `vzdump` of each VM's system disk to storage off the SSD, `backup=0` disks left out, the personal VM's to the host's own USB disk alone since a dump is unencrypted, a quarterly restore to a scratch ID kept off the LAN, timed, and the restore of each VM after a lost SSD | `9080893` | Provide the storage, a NAS share or a USB disk. Add the job, then run the first restore and record its time |
| F6 | A cold spare: the steps to keep a second Pi imaged and current, the switch onto it with `setup.sh` around `restore.sh`, and a timed rehearsal. The warm standby declined | `9080893` | Buy the spare. Rehearse once and record the time |
| F7 | Each briefing split into current state and what it cites: `AGENTS.md`, `docs/decisions.md`, `docs/gaps.md`, `docs/records.md`, and the gateway's and standby's `docs/failure-modes.md`. `docs/facts.md` is generated from the Compose files and checked, and a version beside an image's name on a page of current state fails unless it is the pin or marked as kept on purpose | `348491e`, `3c6ee4e`, `6bc3007` | nothing |
| F8 | `docs/upstream.md`: the nine images that change upstream's, what each changes, how CI checks each against every release (each Dockerfile asserts what it patches, and the Images workflow builds Renovate's branches), and the request that would retire each | `9080893` | File the nine requests upstream |
| F9 | One repository, a directory per host, every file's history kept. Each host checks out its own directory and `tools/`, where the shared scripts now live. The parity checks always find their sibling in a full clone | `1148cda` to `168329d`, `e0ae065` | Move each host to the monorepo checkout: `git pull && make migrate` in each old checkout but the Pi's, which clones and runs `tools/migrate.sh gateway` (docs/monorepo-migration.md). Archive the four old repositories |
| F10 | `tools/host-health.sh` every five minutes on every host: each filesystem's space and inodes past 85 %, memory available under 10 %, and a Pi's SoC at 80 °C or throttled, each in `.env`. It alerts through each host's `alert.sh`, held once and then hourly, with the breach named, and on the Pi each success reaches an Uptime Kuma push monitor | `977f30a` | nothing |
| F11 | The Pi's `AUTHENTIK_SECRET_KEY`, `PG_PASS` and `CF_DNS_API_TOKEN` written by `secret-files.sh`, which everything that starts their containers runs first, as files readable by their container's group alone and read through `file://`, `POSTGRES_PASSWORD_FILE` and lego's `_FILE`, in no environment, which `validate.sh` and `smoke.sh` hold. `docs/secrets.md` gives every host's secrets, why the rest stay in environments, and the rotation of each | `873a46f`, `534233f` | After setup, replace `AUTHENTIK_BOOTSTRAP_PASSWORD` and `WG_ADMIN_PASSWORD` with values that open nothing |
| F12 | changedetection.io checks certificates on every fetch and redirect, and starts with no watches of its own, each patch asserted at build. The other weak defaults stay listed in each directory's gaps with their mitigations | `0fe0e0e` | nothing |

Found along the way and fixed: the gateway's and the standby's `schedule.sh`
wrote root-run units under the caller's umask, so a umask of 000 left them
writable by any local account (`2cc6dcc`). CI now ShellChecks `tools/` too.

Not run anywhere but in containers and stand-ins: a Raspberry Pi, a Proxmox
host, B2 or S3, Cloudflare, and a live rotation. Each commit's message names
what it ran.
