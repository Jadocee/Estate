# Moving each host to the one repository

Until 2026-11-06 each host ran from a checkout of its own repository:

| Host | Old checkout | Old repository |
|---|---|---|
| the Pi | `/opt/gateway`, with `/opt/selfhost-media`, `/opt/selfhost-apps` and `/opt/selfhost-personal` beside it for the parity checks, cut-down `.env` files and all | `selfhost-gateway` |
| the Zero | `/opt/standby` | `selfhost-gateway-failover` |
| the media VM | `/opt/media` | `selfhost-media` |
| the apps VM | `/opt/apps` | `selfhost-apps` |
| the personal VM | `/opt/personal` | `selfhost-personal` |

Each now runs from its directory of this repository at `/opt/selfhost/<dir>`.
This page moves one host at a time, with its old checkout kept until the new
one has run a night, and nothing on the host renamed.

## What moves, and what does not

Nothing that holds state is in a checkout but the files below, and none of
the names the state is kept under changes ([AGENTS.md](../AGENTS.md) §3):

- **The Compose project keeps its name**, set by `name:` in each
  `compose.yaml`, so every container, volume and network is the one that
  already exists. Started from the new directory, Compose adopts the running
  containers and recreates only those that bind a file from the checkout,
  since that path has changed, each on the volumes it had:

  | Host | Recreated by the move |
  |---|---|
  | the Pi | the renderer, the three socket proxies, `security-txt`, Unbound, Authentik's worker, Dozzle, Homepage, CrowdSec |
  | the Zero | Unbound |
  | the media VM | the renderer, qui, Dozzle's socket proxy, and gluetun, with every service in its namespace following it |
  | the apps VM | PrivateBin, ConvertX, SearXNG, IT-Tools |
  | the personal VM | the household job, Monica and its scheduler |

  A local image keeps its tag wherever its build context sits, so none is
  rebuilt by the move itself.
- **The systemd units keep their names**, but each `ExecStart=` names the
  checkout it runs from, so each host reinstalls them from the new one. Until
  then the timers still run the old checkout, which is why it stays until
  the end.
- **Host paths are unchanged**: `/etc/selfhost-<host>/`, `/var/lib/…`,
  `/srv/backup/<host>`, keepalived's files under `/etc/keepalived`.
- **Backups are unaffected.** An archive stores `.env` as `env.age`, by name,
  and a restore writes it into whichever checkout runs it.

What a checkout holds that git does not, and that the move copies:

| Host | Copied from the old checkout |
|---|---|
| the Pi | `.env`, `standby-adguard.crt` when `STANDBY_ADGUARD_CERT` names it, and the three VMs' cut-down `.env` files from `/opt/selfhost-<vm>/.env` |
| the Zero | `.env`. `tls/`, the certificate the Pi's sync trusts |
| each VM | `.env` |

`config/rendered/` on the Pi is rendered again by `make up`, and is not
copied.

## Before starting

- The branch the hosts deploy, `dev` today, holds the one repository, and
  each old repository's own deploy branch holds its last commit, which adds
  `make migrate`: `dev` for `selfhost-media` and `selfhost-gateway-failover`,
  `main` for `selfhost-apps` and `selfhost-personal`.
- On the Pi, never `git pull` in `/opt/gateway` from then on. That checkout
  is this repository's, so the pull would move every file under `gateway/`
  while its units still run the old paths.
- Work from a wired machine on the LAN, not over WireGuard: the Pi's steps
  recreate containers, and `make reload` can reload the firewall. Without
  failover, the Pi's DNS pauses while its Unbound is recreated.
- Put your public key in `ADMIN_SSH_KEYS` in each old checkout's `.env`,
  which the move copies, Ed25519, ECDSA or RSA of 3072 bits or more: the
  host step installs it for the account that runs it, then holds SSH to the
  estate's policy, keys alone among it. Without such a key there or in that
  account's `authorized_keys`, the move refuses to start, since SSH would
  stay as it was and the host's smoke test fail.
- Read the host's own `make validate` on the old checkout first. A host that
  fails it there will fail it here, and the move is no time to find out.

Order: the Zero first, while the Pi holds `DNS_VIP`, then the VMs, in any order,
and the Pi last, with DNS handed to an already-moved standby.

Each move is [`tools/migrate.sh`](../tools/migrate.sh), run as the account
that owns the checkout. It copies what git does not hold, once, never over a
copy already there, so an edit made to the copy survives a second run. It
names any tracked file changed in the old checkout, and anything else there
outside git, without copying either. It then runs the host's own steps from
the new checkout and stops at the first that fails, saying how to run the move
again and how to go back. Once all pass, it lists anything under `/etc` that
still names the old checkout. Its dry run prints the steps without running
them, which is also the move by hand.

## The Zero

```bash
cd /opt/standby
git pull                  # its last commit, with make migrate
make migrate DRY_RUN=1    # the sparse clone at /opt/selfhost, then the plan
make migrate
```

It copies `.env` and `tls/`, the certificate the Pi's sync trusts. From
`/opt/selfhost/standby`, it then runs `make validate`, and
`./scripts/setup.sh --only packages` for Docker and the rest at the pins in
`tools/host-packages.txt`, which the smoke test now checks. It runs
`./scripts/setup.sh --only host` for the OS baseline, which the smoke test
checks too, and `make up`, which recreates `sb-unbound` on the new path. Last
come `make schedule`, after which every unit runs from the new checkout, and
`make smoke`.

`make failover-status` on the Pi should still show the Pi holding `DNS_VIP`
and the standby passing both probes, and the Pi's next `make standby-sync`
should verify, since the certificate it trusts is the one copied.

## Each VM

For `<vm>` in `media`, `apps` and `personal`:

```bash
cd /opt/<vm>
git pull
make migrate DRY_RUN=1
make migrate
```

It copies `.env`, then runs `make validate`, `make reload` and `make smoke`
from `/opt/selfhost/<vm>`. `make reload` applies the tree as it applies a
changed `.env`: its packages step moves Docker and the rest to their pins,
its schedule step rewrites every unit to run from the new checkout, and its
firewall step leaves a ruleset that already matches alone.
On the media VM it also recreates gluetun, so the VPN reconnects and the
downloads pause for that long. `make heal` rejoins any namespace member left
behind. The media VM's WireGuard key, Dozzle pair and qui's session secret
are root's files under `/etc/selfhost-media/` and do not move.

`make migrate` clones from the old checkout's own `origin`, with the
repository's name changed, so it signs in as that checkout does. A host
whose access was a deploy key for its old repository alone needs one for
this repository first, or `MONOREPO_URL=` naming an address it can reach.

## The Pi

```bash
sudo install -d -o "$USER" -g "$USER" /opt/selfhost
git clone --branch dev https://github.com/Jadocee/Estate.git /opt/selfhost
/opt/selfhost/tools/migrate.sh gateway --dry-run
/opt/selfhost/tools/migrate.sh gateway
```

It copies `.env` and the three VMs' cut-down `.env` files from
`/opt/selfhost-<vm>/.env`. Where `STANDBY_ADGUARD_CERT` names a certificate in
`/opt/gateway`, it copies that too, and moves the line to the copy. Then, from
`/opt/selfhost/gateway`, it runs `make validate`, which should report each of
`media`, `apps` and `personal` compared, and `standby` with failover on, with no
`parity NOT checked`. With failover on, it runs `make handover`. Then come
`make reload`, for the containers, wg-easy, the firewall, keepalived and the
units, `make smoke` and `make reclaim`. A move that stops after the handover
leaves DNS with the standby and says so. For a standby that does not answer,
`--no-handover` keeps `DNS_VIP` on the Pi, its DNS pausing while AdGuard and
Unbound are recreated.

## Afterwards

- **Leave the old checkouts one night.** The next morning, on each host,
  `systemctl list-units --all '*gateway*' '*standby*' '*media*' '*apps*'
  '*personal*'` should show every unit's last run green, and
  `grep -rl /opt/gateway /etc/systemd/system` (or `/opt/standby`,
  `/opt/<vm>`) should find nothing. Then remove the old checkout.
- **Rolling back**, before the old checkout is removed, is the same step
  from it: `make reload` in `/opt/gateway` or `/opt/<vm>`, or `make up` and
  `make schedule` in `/opt/standby`, which rewrite the units back.
- **On GitHub**, once `dev` carries this repository: archive the four old
  repositories, each with a notice in its README pointing here. This one was
  renamed from `Jadocee/selfhost-gateway` to `Jadocee/Estate`, and GitHub
  redirects the old address, so each host's remote can be moved at leisure:
  `git -C /opt/selfhost remote set-url origin https://github.com/Jadocee/Estate.git`.
  A redirect holds only until another repository takes the old name.
