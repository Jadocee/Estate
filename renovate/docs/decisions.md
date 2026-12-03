# 5. Decisions already made: do not silently revert

Each section is a decision in force on this VM: what it is, why it stands,
and what a naive change would break. The estate's own decisions are in
[../../docs/decisions.md](../../docs/decisions.md).

A change to behaviour a section describes updates that section in the same
commit. A decision that is reversed is replaced, with the reason, so the
page holds only what is in force. Section numbers are AGENTS.md's: section
5 is this page, section 7 docs/gaps.md and section 8 docs/records.md.

## Where it runs

### A VM of its own on the Proxmox host (2026-11-19)

Renovate runs on a VM that runs nothing else.

**Why.** Its one secret pushes branches and opens pull requests to `dev`,
workflows among them, and every host deploys `dev`. On a VM of its own,
nothing runs beside it: not the apps VM's web fetchers, the media VM's
downloads, the household's finances or the boundary. The apps VM, which has
the room, and GitHub's runners, which lend the token to one job, were
weighed. Isolation was chosen, at a cost in memory the host has not got to
spare (section 7, item 2).

**Do not** move it onto another VM, where a token that can change what
every host runs would sit beside services that fetch untrusted content. Nor
onto the Pi, beside the boundary itself.

### A VM, not an LXC container (2026-11-19)

**Why.** A VM's own kernel owns its nftables table and its containers, as
on every VM here.

**Do not** use an LXC container. It shares the host's kernel and nftables.

### 1.5 GiB of memory, ballooning to 512 MiB, and an 8 GiB disk (2026-11-19)

**Why.** Lookups of the whole repository peaked between 637 and 732 MiB in
Renovate's container (docs/records.md), and Debian and Podman take some
300 MiB more. Idle, the VM needs a fraction of that, and the balloon gives
the rest back. Its image is 2.01 GB, and its cache holds the lookups.

**Do not:**

- Give it less memory. A run that clones and pushes, larger than the
  lookups measured, would meet the OOM killer on a Monday.
- Give it more disk. That takes from the thin pool the other guests share
  (the gateway's docs/08-proxmox.md, section 10).

### Nothing backed up (2026-11-19)

Nothing here is state. `.env` is kept in the password manager, as every
host's is. The token is issued again in GitHub, and the next run rebuilds
the cache.

**Do not** archive `.env` off the VM. The archive would carry the token,
and nothing else here needs one.

## How it runs

### Renovate is a job of `compose.yaml` (2026-11-27)

Renovate is a service of `compose.yaml` with a profile of its own, `job`.
`stack_run` runs it once, and its container is removed when it ends. `up`
never starts it.

**Why.** `compose.yaml` is where every host keeps its pins. So
`tools/estate.py` holds its tag and digest, `docs/facts.md` lists it, and
`renovate.json5`'s Compose manager moves it: Renovate moves itself like any
other pin. The profile keeps an `up` from starting the job as a daemon, so
no unit is rendered for it. The workflow runs the same file on GitHub's
runner, so the two runs cannot differ.

**Do not** run an inline `podman run` with its own image reference. That is
a second pin, which neither the estate's checks nor Renovate's Compose
manager would see.

### The GitHub workflow is kept, by hand alone (2026-11-19)

`../.github/workflows/renovate.yml` runs `scripts/run.sh` on this
`compose.yaml`, started from the Actions tab.

**Why.** It is the fallback for a week this VM cannot run, with the same
image, settings and repository. `validate.sh` fails it with a schedule, an
image of its own or another script.

**Do not** give it a schedule. A second Renovate would run beside this one,
each pushing over the other's branches, and spend the Actions minutes the
account counts.

### `make run` starts the unit (2026-11-19)

`make run` starts `renovate-run.service`, not the script.

**Why.** A run by hand is then the weekly run: the same environment, one at
a time, and its failure reported the same way. systemd does not start a
unit that is already starting.

**Do not** run `scripts/run.sh` by hand beside the timer's run. That is two
Renovates on one repository.

### Monday 04:47 in Sydney (2026-11-19)

`renovate-run.timer`'s `OnCalendar=` names Sydney's zone, whatever `TZ`
says.

**Why.** `renovate.json5` reads its schedule in Sydney's time and proposes
the week's digest refresh in Monday's first six hours alone, so the run must
fall there in either season. systemd has taken a zone in a calendar since
version 235, so the run is 04:47 in Sydney all year. `validate.sh` holds
the time to `renovate.json5`'s timezone and digest schedule. `Persistent=`
runs a week the VM slept through at its next boot.

**Do not** move the run outside Monday's first six hours, where it never
proposes the week's digests. Nor write it in UTC, which moves with the
season.

### The checkout moves when the operator pulls (2026-11-30)

As on every host, a merged move reaches the VM at its next `git pull` and
`make reload`.

**Why.** What runs is then what the operator chose to take. Pulling by
itself would deploy whatever reached the branch, Renovate's own moves among
them, with no one looking.

**Do not** add a timer that pulls. It would deploy a merge nobody reviewed,
on the host that pushes.

## What it holds and what it reaches

### The token in `.env`, for one run (2026-11-19)

The token is in `.env`, mode 600. Renovate's container gets it in its
environment for the length of one run.

**Why.**

- Every secret in the estate starts in a host's `.env`
  ([../../docs/secrets.md](../../docs/secrets.md)).
- Renovate reads its token from the environment alone. A file under
  `/etc/selfhost-renovate/` would move it nowhere out of reach, since the
  operator who can read `.env` takes root through sudo for every step.
- `run.sh` hands it to `stack_run`, which writes the run's environment to a
  file only the account can read, gives it to `podman run --env-file` and
  removes it after (`../tools/podman.sh`). So the token is never on a
  command line, where every local account could read it from `/proc`.
- The container goes with the run.

**Do not:**

- Keep a root-only token file beside `.env`. It is a second place to keep
  and rotate, for no gain.
- Write the value into `compose.yaml`, which puts it in git.
- Pass it as an argument, which puts it in `/proc/<pid>/cmdline`.

### Its clone in memory (2026-11-19)

Renovate's clone sits on a tmpfs of 256 MiB, mode 1777, at
`/tmp/renovate/repos`, over the cache volume.

**Why.**

- The clone's remote carries the token (`lib/util/git/url.ts` at 45.12.1).
  Renovate deletes the clone as each run ends
  (`lib/workers/repository/index.ts` L204-L210). So a run killed partway,
  by its unit's timeout, `systemctl stop` or a power cut, left it in the
  volume until the next run ended.
- On a tmpfs the clone goes with the container. It reaches the disk only if
  the VM swaps it.
- A blobless clone of `dev`, as Renovate makes one
  (`lib/util/git/index.ts` L567-L572), was 12 MiB.
- Without a mode, the tmpfs takes the mode of the mountpoint the engine
  left in the volume. Under Docker that was root's 755, and every run after
  the first was refused its clone (docs/records.md).

**Do not:**

- Move the clone back into the volume to save memory. A killed run would
  leave the token on the disk again.
- Drop the mode. The second run would fail, and every one after it.
- Put the whole of `/tmp/renovate` in memory. Each week's lookups would
  lose their cache.

### Pasta, and HTTPS alone (2026-11-27)

Each connection the container makes is a socket of the account `renovate`.
The output chain holds that account to `DNS_SERVERS`' 53, then refuses
everything at home, then allows TCP 443 on the internet, then refuses the
rest.

**Why.** Everything Renovate asks, it asks over HTTPS: GitHub's API and
git, the registries, the package indexes, PyPI and Go's proxy. Nothing at
home is any business of a run's. Home is refused before the web is
accepted, so a release of Renovate, or a script it runs after a move, that
turned on the house reaches none of it. Rootless, the output chain sees the
account by its UID, whatever address the container holds in its namespace.

**Do not** put the container on the host's network, which gives it this
VM's SSH and every port at home. Nor exempt the account from the output
chain, which hands a run the house.

### No capability, port, socket or host file (2026-11-19)

Renovate's container has `cap_drop: ALL`, `no-new-privileges`, an init, a
PID limit, a volume of its own for its cache, and its clone on a tmpfs.

**Why.** Renovate runs as its image's own account and needs none of them. A
container API socket would hand the engine to whatever a run executes. A
host directory would be somewhere a run could leave files for root to read.

**Do not** mount a socket "to let Renovate pull". Every package script a run
executes would get the engine.

## Its checks and its status

### Daily, `make smoke` asks GitHub about the token (2026-11-19)

It asks whether the token is accepted, whether it may push and how long it
has left.

**Why.** An expired token is the likeliest reason a Monday run fails.
GitHub gives a fine-grained token's expiry in a header of each answer, so
the smoke test notes the token a month before it lapses and fails it a
week before.

**Do not** leave the token to the run. It would fail on a Monday, and the
week's moves would wait for someone to notice.

### The token's Workflows permission is learnt from the first move that needs it (2026-11-30)

**Why.** GitHub's answer for a repository says whether a token may push,
not whether it may change a workflow, and the only test is a push that
changes one. A token without it fails that move alone, named in the run's
log, and every other move proceeds. docs/02-install.md names the permission
when the token is made.

**Do not** check it by a push. That writes to the repository to learn a
permission.

### No `check-tags.sh` (2026-11-19)

**Why.** The one pin here is Renovate's own image, which Renovate moves
every week it runs. The Pi's dashboard reads the gateway's and the other
VMs' reports, and none for the standby either, whose pins are the
gateway's.

**Do not** add one. It would report, a week late, the one pin Renovate
proposes itself.

### The gateway's dashboard reads this VM over SSH (2026-11-20)

The account `renovate-status` has one key, `GATEWAY_STATUS_KEY`, written
with `restrict` and the command `scripts/status.sh`. It is in `ssh-users`,
the group the estate's SSH policy admits beside `sudo`.

**Why.**

- The dashboard shows this VM's runs and, from GitHub, the open pull
  requests and the approvals waiting. Only `RENOVATE_TOKEN` can read those,
  so the token stays here.
- `status.sh --refresh`, as root, every six hours and after each run, keeps
  what it asked in a file that holds no secret. `status.sh` prints it for
  whoever logs in as `renovate-status`.
- sshd runs that and nothing else, whatever is asked, with no terminal,
  forwarding or agent (docs/records.md).
- sshd already listens, for the Pi and the admin range alone, so nothing new
  answers on the network.
- The account's password is `*`, which matches none. Unlike a locked
  account, it refuses no key whether or not sshd uses PAM.

**Do not:**

- Put a read-only token on the Pi. It is a second GitHub credential, on the
  host at the boundary, for what this VM can already read.
- Serve a status page over HTTP. That is a listening service on the VM that
  holds the token.
- Give the key a shell, or drop `restrict`. The Pi's key would log in here,
  beside the token.

## Reinstalling

### `make purge` and `make reinstall`, as the gateway's (2026-12-01)

`../tools/reinstall.sh` removes what the install made and installs it
again.

**Why.** Everything the install made comes back from `.env` and the
checkout: the stack's units and environment, the schedule, the networks and
volumes, and Renovate's cache, which the next run fills again. So all of it
goes. What the checkout cannot make again, or makes again only at a cost,
stays: `.env`, the keys beside the stack's environment, the firewall, which
keeps SSH reachable, the service account, its images and the packages. A
run stopped part way is recorded, and the next goes on from there.

**Do not:**

- Remove the account, the images or the firewall. That is slow, and SSH
  could go with the firewall.
- Keep the stack's units or the schedule. A reinstall would then install
  onto what it meant to replace.
