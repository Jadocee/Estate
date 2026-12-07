# Podman

Every host runs its stacks under Podman, from Debian 13's own packages
([decisions.md](decisions.md), "Podman, from Debian 13, with Quadlet").
[tools/quadlet.py](../tools/quadlet.py) reads each directory's `compose.yaml`
and `stacks/` as Compose would, and renders one Quadlet unit for each service.
Quadlet makes a systemd service of each unit, and systemd starts, restarts and
orders them.

## Where each host's stacks run

| Host | Podman | Units, as Quadlet reads them | Their environment | Started by |
|---|---|---|---|---|
| the Pi | root's | `/etc/containers/systemd/gateway/` | `/etc/selfhost-gateway/env/` | `gateway.target` |
| the Zero | root's | `/etc/containers/systemd/standby/` | `/etc/selfhost-standby/env/` | `standby.target` |
| the media VM | root's | `/etc/containers/systemd/media/` | `/etc/selfhost-media/env/` | `media.target` |
| the apps VM | the account `apps`, `PUID` | `/etc/containers/systemd/users/<uid>/` | `/etc/selfhost-apps/env/` | `apps.target`, the account's |
| the personal VM | the account `personal`, `PUID` | `/etc/containers/systemd/users/<uid>/` | `/etc/selfhost-personal/env/` | `personal.target`, the account's |
| the Renovate VM | the account `renovate`, 2000 | none: each run is one container, removed when it ends | `/etc/selfhost-renovate/env/` | `renovate-run.timer`, through `scripts/run.sh` |

- A unit is named for its container: `gw-traefik.service` runs `gw-traefik`.
- A rootless account keeps its images, containers and volumes under
  `/var/lib/selfhost-<host>/podman`, in a session that lasts without a login.
- Each environment file is its owner's alone, mode 0600. A unit's command line
  carries no secret.

## Commands

Each Makefile and `setup.sh` runs [tools/stack.sh](../tools/stack.sh), as root
or as the host's account, whichever the host's `scripts/lib.sh` says. It asks
sudo for root when the caller is not.

| Command | What it does |
|---|---|
| `make up` | brings the units up to date and starts the target. A unit that changed, or that started before a setting, a secret file it binds or a render it reads changed, restarts. Each is waited for until healthy |
| `make down`, `make restart` | stops the target, or restarts every unit |
| `make ps` | shows each unit's state and its container's, health included |
| `make logs` | follows every container's log in the journal |
| `../tools/stack.sh . logs <service>` | shows one service's log from every container its unit has run. The last 100 lines unless `-n`, `-f` or `--since` say otherwise |
| `../tools/stack.sh . exec <service> <command>` | runs a command in the running container |
| `../tools/stack.sh . run <service> [command]` | runs the service once, in a container removed when it ends |
| `../tools/stack.sh . podman <arguments>` | runs Podman as the stacks run it, root's or the account's, such as `podman system df` |

Name a service as the stacks do, `traefik`, or as its container, `gw-traefik`.
Each unit runs its container with `--rm`, so `podman logs` shows the running
container alone. The journal keeps the rest:
`journalctl CONTAINER_NAME=gw-traefik`.

## How it differs from Docker

Each behaviour below was read in Podman's or netavark's source, or observed on
Debian 13's Podman under systemd.

### Running and restarting

- **systemd keeps the containers running.** A service's restart policy
  becomes its unit's `Restart=`. systemd starts a new container at each
  restart and counts them in `NRestarts`, which each `smoke.sh` reads. The
  count survives a `daemon-reload`, and resets when the unit is started by
  other means.
- **Dependencies.** A dependency the stacks mark `restart: true` restarts its
  dependents with it. Any other is wanted, not required, so one service's
  restart takes no other down. gluetun's members follow it, and
  `media-heal.timer` rejoins any left in an old namespace
  (media/docs/05-operations.md).
- **A stopped stack has no containers**, since each unit runs its container
  with `--rm`. With a stack stopped, `podman volume prune` and
  `podman system prune --volumes` would remove every named volume, and
  `podman image prune -a` every image. Never run the first two. Run the third
  only with the stack up.
- **A missing external volume stops its unit.** Podman would make a missing
  named volume, empty, as it starts the container. A lost `gw_authentik_db`
  would then come back blank, and the night's backup would keep that. So each
  unit checks its external volumes before it starts and fails naming the one
  missing.
- **A tmpfs starts empty**, as Docker's did. Podman would otherwise copy into
  it what the image holds at that path, with the image's owners.
- **Logs go to the journal**, each line tagged with its container's name. The
  Pi's journal is capped at 512 MB.

### Networks

- **No network has a name service.** aardvark-dns answers NXDOMAIN for every
  outside name on an internal network, and on any other forwards from the
  host, where the firewall cannot tell which container asked. So every
  network is made with `--disable-dns`. A container asks its resolvers itself,
  from its own address. It finds a neighbour by a hosts line at the address the
  stacks fix for it. Each `validate.sh` holds every line to the stacks.
- **Nothing keeps one network from another but the estate's rules.**
  netavark drops nothing between networks, where Docker did. On the Pi, the
  Zero and the media VM, the host's nftables template drops what one bridge
  sends another. On the apps and personal VMs, a table inside the account's
  network namespace does it.
- **Published ports keep the client's address.** On a rootful host netavark
  translates each port in nftables. A connection from the host to its own
  address keeps that address too: from the Pi, Traefik sees `PI_LAN_IP`. On a
  rootless VM the account's relay takes each connection, so the host's table
  sees the client and the container sees the relay.
- **A container on two networks leaves by the first by name**, as the
  firewalls were written for. netavark gives every default route the same
  metric, so each network is made with a metric by its place among the
  host's (`stack_route_metric` in [tools/podman.sh](../tools/podman.sh)).
- **Every network has its gateway**, the subnet's first address, internal
  networks included. Without one, Podman's Docker API reports the gateway as
  `<nil>`, which Traefik's and Dozzle's Docker client cannot parse: Traefik
  then built no route from a label, and Dozzle stopped at start. An internal
  network still gives its containers no default route. The Pi's firewall
  drops what a container on an internal network sends to its bridge's address
  for a published port (gateway/docs/decisions.md).
- **Ports below 1024 are open to any account** inside a container's own
  network namespace, as Docker set them. Podman leaves the limit at 1024.
  [tools/podman.sh](../tools/podman.sh) sets it in every host's Podman
  settings, with `ping_group_range`. A container on the host's network keeps
  the host's own.

### Security and settings

- **Capabilities.** Podman's defaults leave out `NET_RAW`, `MKNOD` and
  `AUDIT_WRITE`, which Docker's held. Each stack still drops `NET_RAW`, or all,
  and each `validate.sh` holds it to that.
- **The API the socket proxies read** is Podman's, from `podman.socket`, on the
  Pi and the media VM. It speaks Docker's. Unconfined, it would answer every
  read the proxies refuse, so each proxy's policy is what stands between a
  reader and the rest (gateway/docs/03-security.md).
- **No proxy variable reaches a container unasked.** Podman would copy the
  caller's proxy variables into the container. Every host's Podman settings
  turn that off.
- **The estate's Podman settings cannot be undone silently.** Podman reads
  each `.conf` in `containers.conf.d` in byte order, a later file winning key
  by key. The host step refuses each of the estate's keys that a later
  drop-in sets otherwise, naming the file (`stack_conf_refuse_undone`).
- **Every image names its registry.** Debian's Podman searches no registry
  for a short name. Every pin and every build's upstream stage names its
  registry, `docker.io/` for Docker Hub, and `tools/estate.py digests` fails
  one that does not. A pin names its digest as well, so a reload during an
  internet outage still runs.
- **NVIDIA's card** reaches Jellyfin through CDI. The host step has
  `nvidia-ctk` write `/etc/cdi/nvidia.yaml`, and the unit names the device
  from it.
- **Podman's packages are Debian's**, at floors like the rest
  (`tools/host-packages.txt`). As root, `tools/host-packages.sh --check`,
  which `make smoke` runs, asks `podman info` whether the runtime, conmon,
  netavark, aardvark-dns and pasta are those packages' own. Podman looks under
  `/usr/local` first, so a newer build left there would otherwise run unseen.

### Rootless hosts

- A service the stacks run as a numeric user runs under `keep-id`, so that
  user is the account outside the container. Any other service runs with root
  as the account, and every other ID in the account's subordinate ranges.
- The host's table holds the account's egress by its UID.
- Each unit waits for `network-online.target`. A netinst VM reaches it only
  when some unit asks, so the host step has the system ask at every boot.
- sudo leaves the caller's environment behind, so `tools/stack.sh` and
  `tools/images.sh` read the account's `PUID` from `.env` themselves.

## Moving a host from Docker

[tools/from-docker.sh](../tools/from-docker.sh) moves one host once, before
its first setup under Podman. Each step is skipped where it is done already,
so a run cut short can run again.

1. Stop and remove the project's containers, and move each volume's data out
   of Docker's tree into `/var/lib/selfhost-from-docker/<host>/`.
2. Remove Docker's packages, never purging them, since purging Debian's
   `docker.io` deletes `/var/lib/docker`. Remove its repository, key and
   holds.
3. Delete the iptables-nft tables Docker left where every rule in them is
   Docker's. Their `FORWARD` policy, `DROP`, would take what Podman's
   networks forward until a reboot. A table holding anything else is named
   and left.
4. Install Podman (`tools/host-packages.sh`) and run the host step
   (`scripts/host-prep.sh`): Podman's settings, the networks, the volumes and,
   on a rootless VM, the account.
5. Move each volume's data into Podman's volume of the same name, by rename
   where it can and by copy otherwise, keeping owners, modes, ACLs and
   attributes. On a rootless VM, each file is then given the owner its
   container sees.

On a rootless VM, with `S` the first of the account's subordinate IDs:

| Service runs as | ID 0 in the container | the service's own ID, `X` | any other ID `n` |
|---|---|---|---|
| a numeric user, under `keep-id` | `S` | the account's own | `S + n` below `X`, `S + n - 1` above it |
| anything else | the account's own | | `S + n - 1` |

The owners Docker left are noted before anything changes them, so a second
run gives the same owners rather than mapping twice.

### Before starting

- Back up each host on its old version and copy it off: `make backup`, then
  `make backup-push` where `BACKUP_OFFBOX_REMOTE` is set. On a rootless VM,
  take a new backup once the move has run, since the old one holds Docker's
  owners.
- Work from a wired machine on the LAN, not over WireGuard. The Pi's stacks
  carry WireGuard, and they stop for the move.
- Move the Zero first, while the Pi holds `DNS_VIP`. Then move the VMs in any
  order, and the Pi last, with DNS handed to the standby. Without failover, the
  LAN resolves nothing while the Pi moves.

### Each host

```bash
cd /opt/selfhost/<dir>
git -C /opt/selfhost pull                      # the branch the hosts deploy
make handover                                  # the Pi only, with failover on
sudo ../tools/from-docker.sh . --check         # what it would move
sudo ../tools/from-docker.sh .                 # asks, then moves
make setup                                     # every step, under Podman
make smoke
make reclaim                                   # the Pi only, with failover on
```

Until `from-docker.sh` has run, every other step refuses a host with Docker's
engine, so nothing starts a second engine beside the first.

### Once it has run a night

Remove Docker's own data once the stacks run as they did:

```bash
sudo rm -rf /var/lib/docker /var/lib/containerd
sudo apt-get purge docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras
sudo groupdel docker
```

The purge takes only the configuration the removal left, `/etc/docker` among
it. `/var/lib/selfhost-from-docker/<host>/` holds the move's notes, and can go
too.
