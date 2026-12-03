# The sandbox

A place to install a host of the estate, break it and put it back, as often
as a change needs, without the host. [tests/sandbox.sh](../tests/sandbox.sh)
makes each host a box: a container of root's Podman running Debian 13 with
systemd as PID 1 and Podman's own stack inside, made from
[tests/sandbox/](../tests/sandbox/), holding the working tree as the host's
checkout and the host's test values from [tests/fixtures/](../tests/fixtures/)
as its `.env`. The gateway's, the standby's and the media VM's stacks run
under root's Podman in their box, and the apps, personal and Renovate VMs'
under their account's, rootless, as on the hosts. It replaced the test hosts
each round of testing built by hand, Docker containers made afresh each time
(the gateway's records, §7be).

Run it as root, on a machine with Podman: a box is a privileged container,
as Podman inside one needs.

## Commands

| Command | What it does |
|---|---|
| `tests/sandbox.sh build` | Builds the box image, `localhost/estate-sandbox:trixie`, from `tests/sandbox/` with every Debian package `tools/host-packages.txt` names for any host, so a box starts where a host stands after its packages step. About 30 seconds once Debian's image is here |
| `tests/sandbox.sh up HOST [--isolated] [--images] [--env FILE]...` | Makes HOST's box and starts it, or starts it again: the account `estate`, with sudo and no password, the working tree at `/opt/selfhost`, and HOST's fixture as its `.env`. Each `--env` file's values are set over the box's `.env`, in the order given |
| `tests/sandbox.sh sync HOST` | Copies the working tree in again: what git tracks and each new file it does not ignore. A file synced before and gone from the tree since is removed. The `.env`, and what the host's runs wrote, stay |
| `tests/sandbox.sh run HOST [--root] CMD...` | Runs CMD in the box's checkout of HOST, as `estate` or as root |
| `tests/sandbox.sh shell HOST [--root]` | A shell there |
| `tests/sandbox.sh pull HOST` | Pulls the images HOST's stacks run into this machine's store, which a box made with `--images` reads |
| `tests/sandbox.sh snapshot HOST NAME` | Keeps the box as it stands, its volumes with it |
| `tests/sandbox.sh restore HOST NAME` | Puts the box back as that snapshot left it |
| `tests/sandbox.sh forget HOST NAME` | Drops that snapshot |
| `tests/sandbox.sh ls` | The image, whether the files it was built from have changed since, the boxes and the snapshots |
| `tests/sandbox.sh down HOST` | Stops the box, keeping everything |
| `tests/sandbox.sh rm HOST` | Removes the box and its volumes, its snapshots kept |
| `tests/sandbox.sh check [RUN...]` | `tests/validate.sh --strict`, or the runs named, in a box of its own with every tool CI has, on the working tree as it stands |

HOST is `gateway`, `standby`, `media`, `apps`, `personal` or `renovate`.

## A round of testing

```sh
sudo tests/sandbox.sh build
sudo tests/sandbox.sh pull gateway
sudo tests/sandbox.sh up gateway --isolated --images
sudo tests/sandbox.sh run gateway ./scripts/setup.sh
sudo tests/sandbox.sh snapshot gateway installed
# change the tree, then
sudo tests/sandbox.sh sync gateway
sudo tests/sandbox.sh run gateway make reload
# and when a step went wrong
sudo tests/sandbox.sh restore gateway installed
```

A box never sees the working tree itself: `sync` copies it in, so a run
tests what was synced. It never holds a real `.env` unless an `--env` file
puts values there: stand-ins for a provider's credentials, say, kept outside
the tree. The values go in through standard input, never on a command line.

## The box

**Networks.** A box made without `--isolated` sits on `estate-sb-lan`, a
Podman network on the fixtures' LAN, `192.168.0.0/24`, whose gateway is the
router's address, and at the address the fixtures give its host. So boxes
reach each other as the hosts do, and the internet through this machine. A
machine already on that subnet cannot have the network: Podman refuses it,
and `--isolated` is the way. An isolated box has no network at all, only an
`eth0` with its host's address and a default route through the router's, as
the host has, so what reads the host's own address finds it.

**Images.** With `--images`, a box reads this machine's image store as well
as its own, mounted read-only, so images pulled once here serve every box,
by tag and digest as the stacks name them, and an isolated box needs no
registry. That is for the hosts whose stacks run under root's Podman. The
apps, personal and Renovate VMs' run under an account, whose Podman cannot
read root's store, so their boxes pull their own. `pull` also pulls the base
of each image the host builds from a Dockerfile of its own, so the setup
step that runs `tools/images.sh`, the gateway's `stack`, makes those in the
box. Until it has, their units fail, as the gateway's Uptime Kuma did in a
box that had run the host step alone.

**Volumes.** Podman's storage cannot sit on a box's own overlay, so each box
keeps root's containers, every login's home and, on a rootless host, the
account's home in volumes named for the box. A snapshot copies them beside
the box's committed image, stopping a running box for the copy and starting
it again, so a container started by hand in it, outside the box's systemd,
is gone afterwards. `rm` deletes the volumes and leaves the snapshots.

**Commands in a box.** `run` and `shell` start their command as a unit of the
box's own systemd, through `systemd-run`, rather than beside it, as `podman
exec` would. On a machine that mounts cgroup v1, a process `podman exec`
starts sits outside the box's cgroups, and logind refuses it a session, so
`loginctl` and `systemctl --user` fail. A unit runs as a login's would, the
account's session the one its linger keeps. What a command leaves running
outlives it, as a login's does on a host (`KillMode=process`): `podman run
-d`, run from a unit, leaves the container's `conmon` in the unit's own
cgroup, and the unit's end would otherwise kill it, leaving a container that
runs with no log, no stop and no exit code.

**Starting.** `up` waits for the box's systemd to finish starting. A unit
named for a container's ID is one run of its health check, which fails
while a stack is still starting, as on a host. `up` counts those, and names
any other unit that failed.

## On a cgroup v1 machine

systemd 257, Debian 13's, refuses cgroup v1. On a machine that still mounts
it, as Ubuntu 24.04 in a cloud container did on 2026-12-02, the box mounts a
cgroup2 hierarchy in its place, moves into a cgroup named for itself and
starts systemd in a cgroup namespace rooted there
([init.sh](../tests/sandbox/init.sh)). That hierarchy holds only the
controllers cgroup v1 has not claimed, which was none there, so:

- **PID limits are off** in every box: crun cannot apply one without the
  pids controller, and every service of the estate sets one, so the box's
  own set-up sets Podman's default and each unit's limit to none, and says
  so as it starts. A script's own `podman run --pids-limit` still fails
  there.
- **Memory limits fail**: a container given one failed to start, crun
  finding no `memory.max` to write, so a service with one, the standby's
  AdGuard (`mem_limit: 300m`), would not start there either.

Neither is a fault of the estate's: on a cgroup2 machine the box changes
nothing and every limit applies. The same machine refused the host step's
`net.core.rmem_max` and `net.core.wmem_max`, which belong to the machine,
not the box, and has no WireGuard module, so wg-easy's tunnel cannot come
up. The host step said each and went on.

## Checks on an older Podman

`tests/validate.sh` reads every host's units with Quadlet's own generator.
A Podman older than the hosts' floor in `tools/host-packages.txt`, as Ubuntu
24.04's 4.9.3 is, has a generator that refuses keys the hosts' reads, so
there it notes that it did not read them rather than failing.
`tests/sandbox.sh check` runs the whole of `tests/validate.sh --strict` in a
box, on Debian 13's Podman, the hosts' own, and with what CI adds:
keepalived's health script and its account. Like CI's runner, the box holds
none of the hosts' addresses, so the checks a host makes of its own kernel,
which run only where they find its address, do not run there. It pulls the
one image the gateway's checks compare a template with into this machine's
store first, so the box needs no network.

## What it has run

The gateway's records, §7be, record the sandbox's own proof: each command, a
host step in an isolated box, a snapshot broken and restored, two boxes on
the LAN. §7bf records the first change tested in it end to end, Sign in with
Apple and with Google, on the pinned Authentik with stand-ins for both
providers. §7bg and §7bh record the second: sign-in by GitHub, groups given
by invitation, the sign-in pages' look and Authentik hardened by its own
guide, on the same image. They ran with a stand-in for GitHub and Chromium
through the estate's own Traefik, with the gateway's firewall loaded into
network namespaces that stand in for the Pi and its neighbours. §7bi records
the third, PurpleCoral in Authentik's place: Authentik set up from an empty
database in a new box, then its flow pages, user interface and admin
interface drawn in Chromium for a member signed in through the sign-in page.

It has not yet run a whole install of any host, the VMs' rootless stacks or,
from a box on the LAN, the services that need the internet. Nor has it run on
a cgroup2 machine, where every limit applies.
