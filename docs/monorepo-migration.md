# Moving each host to the one repository

Until 2026-11-06 each host ran from a checkout of its own repository. Each now
runs from its directory of this repository, at `/opt/selfhost/<dir>`. This
page moves a host that still runs from its old checkout. It moves one host at
a time, keeps the old checkout until the new one has run a night, and renames
nothing on the host.

| Host | Old checkout | Old repository |
|---|---|---|
| the Pi | `/opt/gateway`, with `/opt/selfhost-media`, `/opt/selfhost-apps` and `/opt/selfhost-personal` beside it for the parity checks | `selfhost-gateway` |
| the Zero | `/opt/standby` | `selfhost-gateway-failover` |
| the media VM | `/opt/media` | `selfhost-media` |
| the apps VM | `/opt/apps` | `selfhost-apps` |
| the personal VM | `/opt/personal` | `selfhost-personal` |

## What moves, and what does not

No name that state is kept under changes ([AGENTS.md](../AGENTS.md) §3).

- **Containers, volumes and networks keep their names.** The project name is
  set by `name:` in each `compose.yaml`. Only the containers that bind a file
  from the checkout restart, since that path has changed, each on the volumes
  it had:

  | Host | Restarted by the move |
  |---|---|
  | the Pi | the renderer, the three socket proxies, `security-txt`, Unbound, Authentik's worker, Dozzle, Homepage, CrowdSec |
  | the Zero | Unbound |
  | the media VM | the renderer, qui, Dozzle's socket proxy and gluetun, with every service in its namespace following it |
  | the apps VM | PrivateBin, ConvertX, SearXNG, IT-Tools |
  | the personal VM | the household job, and Monica and its scheduler where they still run |

- **The systemd units keep their names**, but each names the checkout it runs
  from, so the move reinstalls them from the new one. Until then the timers
  still run the old checkout, which is why it stays until the end.
- **Host paths are unchanged**: `/etc/selfhost-<host>/`, `/var/lib/…`,
  `/srv/backup/<host>` and keepalived's files under `/etc/keepalived`.
- **Backups are unaffected.** An archive stores `.env` as `env.age`, and a
  restore writes it into whichever checkout runs it.

The move copies what a checkout holds that git does not:

| Host | Copied from the old checkout |
|---|---|
| the Pi | `.env`, the standby's certificate when `STANDBY_ADGUARD_CERT` names it, and the three VMs' cut-down `.env` files from `/opt/selfhost-<vm>/.env` |
| the Zero | `.env`, and `tls/`, the certificate the Pi's sync trusts |
| each VM | `.env` |

## Before starting

- **Back up** each host and copy the backup off: `make backup`, then
  `make backup-push` where `BACKUP_OFFBOX_REMOTE` is set.
- **Put your public key in `ADMIN_SSH_KEYS`** in each old checkout's `.env`:
  Ed25519, ECDSA or RSA of 3072 bits or more. The host step installs it, then
  holds SSH to keys alone. Without such a key there or in the account's
  `authorized_keys`, the move refuses to start.
- **Run `make validate` in the old checkout.** A host that fails it there
  will fail it here.
- **Work from a wired machine on the LAN**, not over WireGuard. The Pi's steps
  restart containers and can reload the firewall. Without failover, the Pi's
  DNS pauses while its Unbound restarts.
- **On the Pi, never `git pull` in `/opt/gateway` from now on.** That checkout
  now tracks this repository, so a pull would move every file under
  `gateway/` while its units still run the old paths.

Move the Zero first, while the Pi holds `DNS_VIP`. Then move the VMs in any
order, and the Pi last, with DNS handed to the already-moved standby.

**A host still running Docker's engine.** Every step from the new checkout
refuses Docker's engine, so the move stops after it has copied the files. Then,
from the new checkout, move the host to Podman ([podman.md](podman.md),
"Each host") and run the move again to finish.

## How the move runs

Each move is [`tools/migrate.sh`](../tools/migrate.sh), run as the account
that owns the checkout.

1. It copies what git does not hold, once. It never copies over a file
   already there, so an edit made to the copy survives a second run.
2. It names any tracked file changed in the old checkout, and anything else
   there outside git, without copying either.
3. It runs the host's own steps from the new checkout. It stops at the first
   that fails, and says how to run the move again and how to go back.
4. Once every step passes, it lists anything under `/etc` that still names the
   old checkout.

Its dry run prints the steps without running them, which also serves as the
move by hand.

## The Zero

```bash
cd /opt/standby
git pull                  # its last commit, with make migrate
make migrate DRY_RUN=1    # the sparse clone at /opt/selfhost, then the plan
make migrate
```

It copies `.env` and `tls/`. Then, from `/opt/selfhost/standby`, it runs
`make validate`, the packages and host steps, `make up`, `make schedule` and
`make smoke`.

On the Pi, `make failover-status` should still show the Pi holding `DNS_VIP`
and the standby passing both probes. The Pi's next `make standby-sync` should
verify, since the certificate it trusts is the one copied.

## Each VM

For `<vm>` in `media`, `apps` and `personal`:

```bash
cd /opt/<vm>
git pull
make migrate DRY_RUN=1
make migrate
```

It copies `.env`, then runs `make validate`, `make reload` and `make smoke`
from `/opt/selfhost/<vm>`. `make reload` moves the host's packages to their
floors, rewrites every unit to run from the new checkout, and leaves a
firewall that already matches alone.

On the media VM, gluetun restarts, so the VPN reconnects and downloads pause.
`make heal` rejoins any namespace member left behind. The VM's WireGuard key,
Dozzle pair and qui's session secret are root's files under
`/etc/selfhost-media/`, and do not move.

`make migrate` clones from the old checkout's own `origin`, with the
repository's name changed, so it signs in as that checkout does. A host whose
access was a deploy key for its old repository alone needs one for this
repository first, or `MONOREPO_URL=` naming an address it can reach.

## The Pi

```bash
sudo install -d -o "$USER" -g "$USER" /opt/selfhost
git clone --branch dev https://github.com/Jadocee/Estate.git /opt/selfhost
/opt/selfhost/tools/migrate.sh gateway --dry-run
/opt/selfhost/tools/migrate.sh gateway
```

It copies `.env`, the three VMs' cut-down `.env` files and the standby's
certificate, moving `STANDBY_ADGUARD_CERT` to the copy. Then, from
`/opt/selfhost/gateway`:

1. `make validate`, which should report `media`, `apps` and `personal` compared,
   `standby` with failover on and no `parity NOT checked`.
2. `make handover`, with failover on.
3. `make reload`, for the containers, wg-easy, the firewall, keepalived and
   the units.
4. `make smoke`, then `make reclaim`.

A move that stops after the handover leaves DNS with the standby, and says so.
For a standby that does not answer, `--no-handover` keeps `DNS_VIP` on the Pi,
and its DNS pauses while AdGuard and Unbound restart.

## Afterwards

- **Leave the old checkout one night.** The next morning, check each host.
  `systemctl list-units --all '*gateway*' '*standby*' '*media*' '*apps*'
  '*personal*'` should show every unit's last run green.
  `grep -rl /opt/gateway /etc/systemd/system` (or `/opt/standby`,
  `/opt/<vm>`) should find nothing. Then remove the old checkout.
- **To roll back** before the old checkout is removed, run the same step from
  it: `make reload` in `/opt/gateway` or `/opt/<vm>`, or `make up` and
  `make schedule` in `/opt/standby`. These rewrite the units back.
- **On GitHub**, archive the four old repositories once every host has moved,
  each with a notice in its README pointing here. This repository was renamed
  from `Jadocee/selfhost-gateway` to `Jadocee/Estate`. GitHub redirects the
  old address until another repository takes the name, so move each host's
  remote when convenient:

  ```bash
  git -C /opt/selfhost remote set-url origin https://github.com/Jadocee/Estate.git
  ```
