# The sandbox

A place to install a host of the estate, break it and put it back, without
the host. [tests/sandbox.sh](../tests/sandbox.sh) makes each host a box: a
container of root's Podman running Debian 13, with systemd as PID 1 and
Podman inside. A box holds the working tree as the host's checkout, and the
host's test values from [tests/fixtures/](../tests/fixtures/) as its `.env`.

The gateway's, the standby's and the media VM's stacks run under root's
Podman in their box. The apps, personal and Renovate VMs' run under their
account's, rootless, as on the hosts.

Run it as root, on a machine with Podman. A box is a privileged container,
as Podman inside one needs.

## Commands

`HOST` is `gateway`, `standby`, `media`, `apps`, `personal` or `renovate`.

| Command | What it does |
|---|---|
| `tests/sandbox.sh build` | Builds the box image, `localhost/estate-sandbox:trixie`, with every Debian package `tools/host-packages.txt` names. A box starts where a host stands after its packages step |
| `tests/sandbox.sh up HOST [--isolated] [--images] [--env FILE]...` | Makes HOST's box and starts it, or starts it again. The account `estate` has sudo with no password. Each `--env` file's values are set over the box's `.env`, in order |
| `tests/sandbox.sh sync HOST` | Copies the working tree in again. A file gone from the tree is removed. The `.env`, and what the host's runs wrote, stay |
| `tests/sandbox.sh run HOST [--root] CMD...` | Runs CMD in the box's checkout, as `estate` or as root |
| `tests/sandbox.sh shell HOST [--root]` | Opens a shell there |
| `tests/sandbox.sh pull HOST` | Pulls the images HOST's stacks run into this machine's store, for a box made with `--images` |
| `tests/sandbox.sh snapshot HOST NAME` | Keeps the box as it stands, with its volumes |
| `tests/sandbox.sh restore HOST NAME` | Puts the box back as that snapshot left it |
| `tests/sandbox.sh forget HOST NAME` | Drops that snapshot |
| `tests/sandbox.sh ls` | Lists the image, whether its files have changed since it was built, the boxes and the snapshots |
| `tests/sandbox.sh down HOST` | Stops the box, keeping everything |
| `tests/sandbox.sh rm HOST` | Removes the box and its volumes, keeping its snapshots |
| `tests/sandbox.sh check [RUN...]` | Runs `tests/validate.sh --strict`, or the runs named, in a box of its own with every tool CI has |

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

A box never sees the working tree itself. `sync` copies it in, so a run tests
what was synced. A box holds no real `.env` unless an `--env` file puts values
there, such as stand-ins for a provider's credentials kept outside the tree.
The values go in on standard input, never on a command line.

## The box

**Networks.** Without `--isolated`, a box sits on `estate-sb-lan`, a Podman
network on the fixtures' LAN, `192.168.0.0/24`, at its host's address. Boxes
reach each other as the hosts do, and the internet through this machine.
Podman refuses that network on a machine already on the subnet, so use
`--isolated` there. An isolated box has no network, only an `eth0` with its
host's address and a default route, so what reads the host's own address
finds it.

**Images.** With `--images`, a box also reads this machine's image store,
read-only. Images pulled once here serve every box, and an isolated box needs
no registry. This works for the hosts whose stacks run under root's Podman.
The apps, personal and Renovate VMs' boxes pull their own. `pull` also pulls
the base of each image the host builds, so the setup step that runs
`tools/images.sh` can build it in the box.

**Volumes.** Each box keeps root's containers, every login's home and a
rootless account's home in volumes named for the box. A snapshot copies them
beside the box's committed image. It stops a running box for the copy, so a
container started by hand, outside the box's systemd, is gone afterwards.

**Commands.** `run` and `shell` start their command as a unit of the box's
own systemd, through `systemd-run`, not beside it as `podman exec` would. On a
cgroup v1 machine, logind refuses a session to a process outside the box's
cgroups, so `loginctl` and `systemctl --user` would fail. What a command
leaves running outlives it, as a login's does on a host.

**Starting.** `up` waits for the box's systemd to finish starting, and names
any unit that failed. A health check's failures while a stack starts are not
counted.

## On a cgroup v1 machine

Debian 13's systemd refuses cgroup v1. On a machine that still mounts it, the
box mounts a cgroup2 hierarchy in its place
([init.sh](../tests/sandbox/init.sh)). That hierarchy holds only the
controllers cgroup v1 has not claimed, often none, so:

- **PID limits are off** in every box. The box's set-up turns them off, and
  says so as it starts.
- **Memory limits fail.** A service with one, the standby's AdGuard, does not
  start.
- The host step's `net.core.rmem_max` and `net.core.wmem_max` belong to the
  machine and are refused. Without a WireGuard module, wg-easy's tunnel does
  not come up. The host step names each and goes on.

On a cgroup2 machine the box changes nothing, and every limit applies.

## Checks on an older Podman

`tests/validate.sh` reads every host's units with Quadlet's own generator. A
Podman older than the hosts' floor refuses keys the hosts' Quadlet reads, so
there it notes what it did not read rather than failing.
`tests/sandbox.sh check` runs the whole of `tests/validate.sh --strict` in a
box, on Debian 13's Podman, with what CI adds. Like CI's runner, the box holds
none of the hosts' addresses, so the checks a host makes of its own kernel do
not run.

## What it has not run

A whole install of any host, the VMs' rootless stacks, and the services that
need the internet from a box on the LAN. Nor has it run on a cgroup2 machine,
where every limit applies. The gateway's
[records](../gateway/docs/records.md) give what it has run.
