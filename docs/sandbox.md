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
| `tests/sandbox.sh build [--ca FILE]` | Builds the box image, `localhost/estate-sandbox:trixie`, with every Debian package `tools/host-packages.txt` names, OpenSSH from the backports through the source and pin `tools/host-packages.sh --sources` writes, and age built at its pin by `tools/go/Containerfile` in `/usr/local/bin`. A box starts where a host stands after its packages step. The image it replaces goes, unless a box or a snapshot still runs it. `--ca` trusts FILE's certificate in the build, where a proxy on the way to Go's module proxy signs its own |
| `tests/sandbox.sh up HOST [--isolated] [--images] [--env FILE]...` | Makes HOST's box and starts it, or starts it again. The account `estate` has sudo with no password. Each `--env` file's values are set over the box's `.env`, in order |
| `tests/sandbox.sh sync HOST` | Copies the working tree in again. A file gone from the tree is removed. The `.env`, and what the host's runs wrote, stay |
| `tests/sandbox.sh run HOST [--root] CMD...` | Runs CMD in the box's checkout, as `estate` or as root |
| `tests/sandbox.sh shell HOST [--root]` | Opens a shell there |
| `tests/sandbox.sh pull HOST` | Pulls the images HOST's stacks run into this machine's store, for a box made with `--images`. It reads them from the box's `.env`, so the box must be up |
| `tests/sandbox.sh snapshot HOST NAME` | Keeps the box as it stands, with its volumes |
| `tests/sandbox.sh restore HOST NAME` | Puts the box back as that snapshot left it |
| `tests/sandbox.sh forget HOST NAME` | Drops that snapshot |
| `tests/sandbox.sh ls` | Lists the image, whether its files have changed since it was built, the boxes and the snapshots |
| `tests/sandbox.sh down HOST` | Stops the box, keeping everything |
| `tests/sandbox.sh rm HOST` | Removes the box and its volumes, keeping its snapshots |
| `tests/sandbox.sh check [--env FILE]... [--patch FILE]... [RUN...]` | Runs `tests/validate.sh --strict`, or the runs named, in a box of its own with every tool CI has. `--env` and `--patch` plant a fault, as [below](#planting-a-fault) |
| `tests/sandbox.sh fresh HOST... [OPTION...]` | Installs each HOST from nothing in a new box, a line for each step, as [below](#installing-from-nothing) |
| `tests/sandbox.sh link HOST HOST` | Joins two boxes with a cable of their own, so that isolated boxes reach each other, until either stops |
| `tests/sandbox.sh serve HOST URL FILE` | Answers the box's `curl` for URL with FILE. `serve HOST --off` puts `curl` back |

## A round of testing

```sh
sudo tests/sandbox.sh build
sudo tests/sandbox.sh up gateway --isolated --images
sudo tests/sandbox.sh pull gateway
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

`run` passes its standard input to the command, so a step that asks reads its
answers from there: `printf 'keep\n' | sudo tests/sandbox.sh run renovate
./scripts/setup.sh --only firewall`. Give a run from a script an empty input,
`printf ''`, so that a question nobody answers ends it rather than waiting.

## Installing from nothing

`fresh` runs a host's install from nothing, one host after another:

```sh
sudo tests/sandbox.sh fresh media apps personal renovate standby gateway
```

For each host it removes the box, makes a new one, isolated unless `--lan` is
given, and runs these, each a step with a line of its own:

1. `make purge YES=1`, on a box no install has touched.
2. The setup steps packages, preflight, validate, host and firewall, or those
   `--steps` lists, comma separated.
3. Where the steps include host, a login over SSH as the box's account from
   inside the box, `tools/host-baseline.sh --check` and
   `tools/host-packages.sh --check`, then `make purge YES=1`, the host step
   again and the baseline's check again.

The host step applies SSH's policy only once an account that can sudo holds a
key, and leaves passwords on otherwise. So `fresh` makes a key for the run and
sets it as `ADMIN_SSH_KEYS` over each fixture, under any `--env`, and the login
uses it. The two checks exit 0 whatever they find, so a FAIL line from either
fails its step, unless it names a setup step the run did not take, such as the
gateway's bouncer step.

Each step reads the answers it asks for and nothing else: `y` and `keep` for
the standby's firewall, and `keep` for the other hosts'. A question with no
answer ends the step rather than waiting. The gateway's firewall asks too
whether a new SSH login from another host still gets in, which a box cannot
know, so `fresh` skips that step and says so. Run it by hand. On a kernel
without IPv6, the apps VM's host step stops at its first check, so `fresh`
skips it there, with the login and the checks that judge it, and says why.

A step that fails shows the last lines of its output, and its box is kept to
look into. Otherwise the box goes, or stays with `--keep`. Each step's output
is in the directory `fresh` names, or the one `--logs` gives. It exits 1 if
any step failed. `--images` and `--env` make the box as `up` does.

## Planting a fault

A check is proved by making it fail on what it guards against.
`tests/validate.sh` plants the fault in its scratch copy, never in the tree:

- `--env FILE` sets FILE's `KEY=value` lines over each run's `.env`.
- `--patch FILE` applies FILE, a diff from the tree's root, to the copy.

`tests/sandbox.sh check` passes both on, with each file mounted into its box.

## The box

**Networks.** Without `--isolated`, a box sits on `estate-sb-lan`, a Podman
network on the fixtures' LAN, `192.168.0.0/24`, at its host's address. Boxes
reach each other as the hosts do, and the internet through this machine.
Podman refuses that network on a machine already on the subnet, so use
`--isolated` there. An isolated box has no network, only its LAN interface
with its host's address and a default route, so what reads the host's own
address finds it. Its lookups fail at once, since each nameserver beyond the
router is unreachable, so a step that fetches goes on with what it has rather
than waiting out the resolver. Either way the interface has the name the
host's `.env` gives `LAN_IF`, `eth0` on the Pis and `ens18` on the VMs, so
each preflight finds it as on the host. The gateway's and the standby's host
steps replace `/etc/resolv.conf`, which Podman keeps mounted in a box on the
network, so make their boxes `--isolated`.

`link` joins two running boxes with a cable: a veth pair with an end in each,
named for the box at its other end, and a route over it to that box's address
alone. Isolated boxes reach each other over it, as the hosts do. It goes when
either box stops.

**Downloads.** An isolated box cannot fetch what a step downloads, such as a
Jellyfin plugin's archive. `serve` answers a URL from a file fetched and
checked outside the box. The box's `curl` becomes
[curl.sh](../tests/sandbox/curl.sh), which answers each URL it was given a
file for, logs the answer to `/var/log/estate-sandbox-served.log` and passes
every other call to `curl`. A step that checks the download's checksum checks
the file too, so serve the file at the pin.

**Images.** With `--images`, a box also reads this machine's image store,
read-only. Images pulled once here serve every box, and an isolated box needs
no registry. This works for the hosts whose stacks run under root's Podman.
The apps, personal and Renovate VMs' boxes pull their own. `pull` also pulls
the base of each image the host builds, so the setup step that runs
`tools/images.sh` can build it in the box. An isolated VM's box can pull
nothing, so the units its account enabled, which start at each boot as on the
VM, wait on images it does not hold. Load each image a test needs into the
account's store first, and stop the units it does not need. An image a test
puts in place of a pulled one is named with a registry, such as `sb.test/`,
since `tools/quadlet.py` renders no unit for a name without one, `localhost/`
among them.

**Devices and modules.** A box's `/dev` is its own. Its set-up opens
`/dev/net/tun` to every account, as udev does on a host, since a rootless
account's network needs it. Where the box holds no module tree for this
machine's kernel, a stand-in `modprobe` reports a module the kernel already has
as loaded, so the apps and personal VMs' host steps load `br_netfilter` as on a
host. A module the kernel lacks still fails.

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
  says so as it starts. A one-off `stack.sh run` of a service with one still
  passes it to Podman, which no setting overrides, and fails there: a test's
  own override with `pids_limit: 0` lets it start.
- **Memory limits are off** in every unit. The standby's AdGuard is the one
  unit that sets one. The box's set-up adds `--memory=0` after the unit's
  own, and says so as it starts.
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

A whole install of any host and the services that need the internet from a box
on the LAN. The apps VM's host step on a kernel without IPv6. Of the VMs'
rootless stacks, only some of the personal VM's services, under its account's
systemd: its [records](../personal/docs/records.md) give which. Nor has it run
on a cgroup2 machine, where every limit applies. Each host's `docs/records.md`,
such as the [gateway's](../gateway/docs/records.md), gives what else it has run.
