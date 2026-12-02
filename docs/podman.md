# Podman

Since 2026-11-27 every host runs its stacks under Podman, from Debian 13's
own packages, in place of Docker's engine and Compose (the owner's choice:
Podman, with Quadlet as the runner, every host in one change, and the VMs
that need no root rootless). Each directory's `compose.yaml` and `stacks/`
are read as Compose read them, by [tools/quadlet.py](../tools/quadlet.py),
which renders one Quadlet unit for each service. Quadlet makes a systemd
service of each, and systemd starts, restarts and orders them. Docker's
engine, its repository, its key and its pins are gone from every host.

## Where each host's stacks run

| Host | Podman | Units, as Quadlet reads them | Their environment | Started by |
|---|---|---|---|---|
| the Pi | root's | `/etc/containers/systemd/gateway/` | `/etc/selfhost-gateway/env/` | `gateway.target` |
| the Zero | root's | `/etc/containers/systemd/standby/` | `/etc/selfhost-standby/env/` | `standby.target` |
| the media VM | root's | `/etc/containers/systemd/media/` | `/etc/selfhost-media/env/` | `media.target` |
| the apps VM | the account `apps`, `PUID` | `/etc/containers/systemd/users/<uid>/` | `/etc/selfhost-apps/env/` | `apps.target`, the account's |
| the personal VM | the account `personal`, `PUID` | `/etc/containers/systemd/users/<uid>/` | `/etc/selfhost-personal/env/` | `personal.target`, the account's |
| the Renovate VM | the account `renovate`, 2000 | none: each run is one container, removed when it ends | `/etc/selfhost-renovate/env/` | `renovate-run.timer`, through `scripts/run.sh` |

A unit is named for its container: `gw-traefik.service` runs `gw-traefik`. A
rootless account keeps its images, containers and volumes under a home of
its own, `/var/lib/selfhost-<host>/podman`, in a session that lasts without a
login. Each environment file is its owner's alone, 0600, so no other account
reads a secret from it, and a unit's command line carries none.

[tools/stack.sh](../tools/stack.sh) is what each Makefile and `setup.sh`
run, as root or as the account, whichever the host's `scripts/lib.sh` says,
asking sudo for root when the caller is not:

| | |
|---|---|
| `make up` | the units brought up to date and the target started: each unit that changed, or that started before Podman's settings or a secret file it binds did, restarted, and each waited for until healthy |
| `make down`, `make restart` | the target stopped, or every unit restarted |
| `make ps` | each unit's state and its container's, health included |
| `make logs` | every container's log followed in the journal |
| `../tools/stack.sh . logs <service>` | one service's log, from every container its unit has run, the last 100 lines unless `-n`, `-f` or `--since` say otherwise |
| `../tools/stack.sh . exec <service> <command>` | a command in the running container |
| `../tools/stack.sh . run <service> [command]` | the service once, a container removed when it ends |
| `../tools/stack.sh . podman <arguments>` | Podman itself, as the stacks run it, root's or the account's: `podman system df`, say |

A service is named as the stacks name it, `traefik`, or as its container is,
`gw-traefik`. Each unit runs its container with `--rm`, so `podman logs`
shows the running container alone, and the journal keeps the rest:
`journalctl CONTAINER_NAME=gw-traefik`.

## What changed, and why

Each of these was read in Podman's and netavark's source or run on Debian 13
with Podman 5.4.2, netavark 1.14 and systemd 257, as each says.

- **systemd keeps the containers running.** A service's restart policy
  becomes its unit's `Restart=`, and systemd starts a new container at each
  restart. Its `NRestarts` counts those restarts, survives a
  `daemon-reload`, and falls back to 0 only when the unit is started by
  other means, by hand, by `make up` for a change, or at boot (observed),
  which is what each `smoke.sh` reads as Docker's `RestartCount` was. A
  dependency the stacks mark `restart: true` restarts its dependents with
  it. Any other is wanted, not required, so one service's restart takes no
  other down. gluetun's members follow it, even after a `podman restart`
  outside systemd, which the unit sees and answers (observed), and
  `media-heal.timer` rejoins any left in an old namespace otherwise
  (media/docs/05-operations.md).
- **A stopped stack has no containers.** Each unit runs its container with
  `--rm`, so with a stack stopped no image or volume is in use:
  `podman volume prune` and `podman system prune --volumes` would remove
  every named volume, and `podman image prune -a` every image, those built
  here among them. Never run the first two, and the third only with the
  stack up.
- **A volume the stacks declare external must exist.** The host step makes
  each, and Compose refused to start a service without one. Podman makes a
  missing named volume, empty, as it starts the container (observed), so a
  lost `gw_authentik_db` would come back blank under a Postgres that sets
  itself up afresh, and the night's backup would keep that. So each unit
  checks its external volumes before it starts, and fails naming the one
  missing: `Error: no such volume gw_authentik_db` (observed).
- **No network has a name service.** aardvark-dns, Podman's resolver for a
  network, answers NXDOMAIN for every outside name on an internal network,
  and on any other forwards from the host, where the firewall cannot tell
  which container asked. So every network is made with `--disable-dns`. A
  container asks its resolvers itself, from its own address, as the firewall
  expects, and finds a neighbour by a hosts line at the address the stacks
  fix for it, below the range Podman hands out. Each `validate.sh` holds
  every line to the stacks, and the gateway's to every name its rendered
  configuration dials. An image that asks Docker's own resolver,
  127.0.0.11, for a neighbour, as OpenGym's nginx asks for its server, is
  given the neighbour's fixed address instead (observed).
- **A tmpfs starts empty**, as Docker's did. Podman fills one from what the
  image holds at that path unless told `notmpcopyup`, and a copied file
  keeps the image's owner: OpenGym's nginx, as PUID, could not write over
  the default.conf copied into its conf.d, and stopped at start
  (observed). `tools/quadlet.py` makes every tmpfs the stacks declare
  empty.
- **Nothing keeps one network from another but the estate's rules.** Docker
  dropped what one of its networks sent another, and netavark drops nothing.
  On the Pi, the Zero and the media VM, the host's nftables template drops
  what one bridge sends another, after accepting what netavark translated
  for a published port. On the apps and personal VMs a table of the estate's
  inside the account's network namespace does it, with what crosses between
  neighbours. What stays on a bridge passes, which `br_netfilter`, where
  loaded, sends through the forward hook.
- **Published ports.** On a rootful host netavark translates each one in
  nftables, and conmon holds it open, so a client keeps its address. A
  connection from the host itself to its own address keeps that address,
  and only what comes from loopback or a container's own bridge is given
  the bridge's (observed): from the Pi, Traefik sees `PI_LAN_IP`, where
  Docker showed it a bridge's address. On a rootless VM the account's relay
  takes each connection, so the host's table sees the client, the Pi, and
  the container sees the relay.
- **A container on two networks leaves by the first by name.** netavark
  gives every network's default route the same metric, and the network set
  up last then wins (observed), where Docker took the first by name, which
  every host's firewall was written for: under netavark alone the Pi's
  Traefik would leave by `gw_security`, not `gw_edge`. So each network is
  made with a metric of 100 and its place by name among the host's
  (`stack_route_metric`, [tools/podman.sh](../tools/podman.sh)), and the
  host step holds an existing one to it (observed).
- **Every network has its gateway**, the subnet's first address, which
  Docker gave every network and Podman gives one only when it is not
  internal. Podman's Docker API then reports an internal network's gateway
  as the string `<nil>`, and Traefik v3.8.0 and Dozzle v11.6.0, its agent
  too, read that API with Docker's Go client, which parses every gateway as
  an address (`ParseAddr`): with one container on an internal network,
  Traefik built no route from a label, Dozzle stopped at start and its
  agent listed nothing (observed at Dozzle v11.5.0, and v11.6.0 keeps its <!-- not a pin -->
  moby client, v0.6.3). Homepage and Vector read it regardless.
  Made with its gateway, an internal network still gives its containers no
  default route, and netavark writes no rule for it (observed). The host
  step holds every network to its gateway, and the Pi's firewall drops what
  a container on an internal network sends to its bridge's address for a
  published port, which netavark DNATs as it does any other
  (gateway/docs/decisions.md).
- **Ports below 1024 are open to any account** in a container's own network
  namespace, as Docker set them, which the stacks were written for. Podman
  leaves 1024, and Monica's Apache, running as 33, could not bind 80
  (observed). [tools/podman.sh](../tools/podman.sh) sets it in every host's
  Podman settings, with Podman's own `ping_group_range`, and a container on
  the host's network is given neither, the host keeping its own (observed).
- **Capabilities.** Podman's defaults leave out `NET_RAW`, `MKNOD` and
  `AUDIT_WRITE`, which Docker's held. Each stack still drops `NET_RAW`, or
  all, and each `validate.sh` holds it to that, whatever a host's settings
  grant.
- **Logs** go to the journal, each container's line tagged with its name.
  The Pi's journal is capped at 512 MB, near what Docker's log rotation
  gave the containers together.
- **The API the socket proxies read** is Podman's, from `podman.socket`, on
  the Pi and the media VM. It speaks Docker's, reporting version 1.41 and
  serving newer paths as well (observed). Unconfined it would answer every
  read the proxies refuse, so each proxy's policy is what stands between a
  reader and the rest (gateway/docs/03-security.md). Through the proxies'
  own policies, Traefik's Docker provider built a route from a label,
  Vector's `docker_logs` read a container's lines, Homepage read status and
  stats, and Dozzle's hub read the Pi and an agent on the media VM's
  networks (observed).
- **No proxy variable reaches a container unasked.** Podman copies the
  proxy variables of whoever runs `podman run` into the container, where
  Docker copied none, and a Dozzle hub run from a shell with `HTTPS_PROXY`
  set dialled that proxy for its agent (observed). Every host's Podman
  settings turn that off, so a container has what its unit gives it.
- **The estate's Podman settings are not undone unsaid.** Podman reads each
  `.conf` in `containers.conf.d` in byte order, a later one winning key by
  key (observed on Podman 5.4.2), so the host step refuses each key of the
  estate's that a drop-in read after its own sets otherwise, naming the
  file, and on a rootless VM each of the account's own drop-ins
  ([tools/podman.sh](../tools/podman.sh), `stack_conf_refuse_undone`).
- **Every image names its registry.** Docker read a short name as Docker
  Hub's, and Debian's Podman sets no registry to search, so it refuses one:
  Uptime Kuma's build stopped at its `FROM` (observed). Every pin, and every
  build's upstream stage, names its registry, `docker.io/` for Docker Hub,
  and `tools/estate.py digests` fails one that does not. A pin names its
  digest as well, so the stack step pulls only an image missing here, and
  a reload during an internet outage still runs.
- **NVIDIA's card** reaches Jellyfin through CDI: the host step has
  `nvidia-ctk` write `/etc/cdi/nvidia.yaml`, and the unit names the device
  from it.
- **Podman's packages are Debian's**, at floors like the rest
  (`tools/host-packages.txt`), each raised to trixie's newest build, and
  move with Debian's updates. The floors cover what Debian's podman
  depends on too: containers-common's settings and seccomp profile, the
  registries and signature policy, and the libraries it links. As root,
  `tools/host-packages.sh --check`, which `make smoke` runs, asks `podman
  info`, as the stacks run Podman, whether the runtime, conmon, netavark,
  aardvark-dns and, rootless, pasta are those packages' own, and whether
  the seccomp profile is containers-common's. Podman looks for netavark and
  aardvark-dns under `/usr/local` before Debian's own directory (observed),
  so a newer build left there would otherwise run unseen. No daemon holds
  the containers, so nothing is pinned or held as Docker's engine was. The
  gateway's CrowdSec bouncer is the one package still pinned.
- **Rootless hosts.** A service the stacks run as a numeric user runs under
  `keep-id`, so that user is the account outside the container, and the
  trees the host step gives `PUID:PGID` stay the container's own. Any other
  service runs with root as the account, and every other ID in the
  account's subordinate ranges, which the host step gives it in
  `/etc/subuid` and `/etc/subgid`. The account's egress is held by its UID
  in the host's table. Each unit waits for the system's
  `network-online.target`, up to 90 seconds at a time, and a netinst VM
  reaches that target only when some unit asks for it: nothing did, and the
  apps stack sat queued behind the wait (observed), so the host step has
  the system ask for it at every boot. And sudo leaves the caller's
  environment behind, so `tools/stack.sh` and `tools/images.sh`, which run
  through it, read the account's PUID from `.env` themselves.

## Moving a host from Docker

[tools/from-docker.sh](../tools/from-docker.sh) moves one host once, from the
directory it runs, before that host's first setup under Podman. In order,
each step skipped where it is done already, so a run cut short is run again:

1. The project's containers are stopped and removed, one-offs included, and
   each volume's data is moved out of Docker's tree into
   `/var/lib/selfhost-from-docker/<host>/`, where the two share a
   filesystem.
2. Docker's packages are removed, never purged: purging Debian's
   `docker.io` deletes `/var/lib/docker`. Its repository and key go, and its
   holds with them.
3. The iptables-nft tables Docker left are deleted where every rule in them
   is Docker's, since their `FORWARD` policy, `DROP`, would take what
   Podman's networks forward until a reboot. A table holding anything else
   is named and left.
4. Podman is installed (`tools/host-packages.sh`), then the host step runs
   (`scripts/host-prep.sh`): Podman's settings, the networks, the volumes
   and, on a rootless VM, the account.
5. Each volume's data is moved into Podman's volume of the same name, by
   rename where it can be, and copied with its owners, modes, ACLs and
   attributes where it cannot. On a rootless VM every file below each tree
   the stacks mount is then given the owner its container sees there.

The owners a rootless VM's files are given follow how the account's Podman
maps IDs, where `S` is the first of the account's subordinate IDs:

| Service runs as | ID 0 in the container | the service's own ID, `X` | any other ID `n` |
|---|---|---|---|
| a numeric user, under `keep-id` | `S` | the account's own | `S + n` below `X`, `S + n - 1` above it |
| anything else | the account's own | | `S + n - 1` |

Under Docker each was the host's own ID. The owners Docker left are noted
before anything changes them, and each file is given its owner from that
note, so a second run gives the same owners again rather than mapping twice.
Proved on 2026-11-27 in a Debian 13 test host, on the Renovate VM's cache
volume and on the personal VM's trees: Monica's, at 33 under `keep-id`, went
from 33 to the account and from root to `S`, linkding's, run as root, from
33 to `S + 32` and from root to the account, a setuid bit kept, and a run
again said the move was done.

### Before starting

- Back up each host on its old version, and copy it off: `make backup`, then
  `make backup-push` where `BACKUP_OFFBOX_REMOTE` is set. On a rootless VM,
  an archive from before the move holds Docker's owners, which its
  containers cannot use there, so take a new one once the move has run.
- Work from a wired machine on the LAN, not over WireGuard: the stacks stop
  for the move, and the Pi's carry WireGuard.
- Order: the Zero first, while the Pi holds `DNS_VIP`, then the VMs, in any
  order, and the Pi last, with DNS handed to the standby. Without failover,
  the LAN resolves nothing while the Pi moves.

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

Until `from-docker.sh` has run, every step but it refuses a host with Docker's
engine, so nothing starts a second engine beside the first. `make setup` runs
each step again, each changing only what differs, and starts the stacks.

### Once it has run a night

Docker's own data is left for the operator, once the stacks run as they did:

```bash
sudo rm -rf /var/lib/docker /var/lib/containerd
sudo apt-get purge docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras
sudo groupdel docker
```

The purge takes only the configuration the removal left, `/etc/docker`
among it, and says which of those packages a host never had.
`/var/lib/selfhost-from-docker/<host>/` holds the notes of the move, and
can go with them.
