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
| the Pi | `.env`; `standby-adguard.crt`, when `STANDBY_ADGUARD_CERT` names it; and the three VMs' cut-down `.env` files from `/opt/selfhost-<vm>/.env` |
| the Zero | `.env`; `tls/`, the certificate the Pi's sync trusts |
| each VM | `.env` |

`config/rendered/` on the Pi is rendered again by `make up`, and is not
copied.

## Before starting

- The branch the hosts deploy, `dev` today, holds the one repository.
- Work from a wired machine on the LAN, not over WireGuard: the Pi's steps
  recreate containers, and `make reload` can reload the firewall. Without
  failover, the Pi's DNS pauses while its Unbound is recreated.
- Put your public key in `ADMIN_SSH_KEYS` in each old checkout's `.env`,
  which the move copies: the host step installs it for the account that
  runs it, then turns password logins off. Without a key there, passwords
  stay on and the host's smoke test fails.
- Read the host's own `make validate` on the old checkout first. A host that
  fails it there will fail it here, and the move is no time to find out.

Order: the Zero first, while the Pi holds `DNS_VIP`; then the VMs, in any
order; the Pi last, with DNS handed to an already-moved standby.

## The Zero

```bash
sudo install -d -o "$USER" -g "$USER" /opt/selfhost
git clone --filter=blob:none --sparse https://github.com/Jadocee/selfhost-gateway.git /opt/selfhost
git -C /opt/selfhost sparse-checkout set standby tools
git -C /opt/selfhost switch dev

install -m 600 /opt/standby/.env /opt/selfhost/standby/.env
cp -a /opt/standby/tls /opt/selfhost/standby/tls

cd /opt/selfhost/standby
make validate
./scripts/setup.sh --only host   # the OS baseline, which the smoke test now checks
make up                  # recreates sb-unbound on the new path
make schedule            # every unit now runs from /opt/selfhost/standby
make smoke
```

`make failover-status` on the Pi should still show the Pi holding `DNS_VIP`
and the standby passing both probes, and the Pi's next `make standby-sync`
should verify, since the certificate it trusts is the one copied.

## Each VM

For `<vm>` in `media`, `apps` and `personal`:

```bash
sudo mkdir -p /opt/selfhost && sudo chown "$USER": /opt/selfhost
git clone --filter=blob:none --sparse https://github.com/Jadocee/selfhost-gateway.git /opt/selfhost
git -C /opt/selfhost sparse-checkout set <vm> tools
git -C /opt/selfhost switch dev

install -m 600 /opt/<vm>/.env /opt/selfhost/<vm>/.env

cd /opt/selfhost/<vm>
make validate
make reload              # host, firewall, containers and units, from this tree
make smoke
```

`make reload` applies the tree as it applies a changed `.env`: its schedule
step rewrites every unit to run from `/opt/selfhost/<vm>`, and its firewall
step leaves a ruleset that already matches alone. On the media VM it also
recreates gluetun, so the VPN reconnects and the downloads pause for that
long; `make heal` rejoins any namespace member left behind. The media VM's
WireGuard key, Dozzle pair and qui's session secret are root's files under
`/etc/selfhost-media/` and do not move.

## The Pi

```bash
cd /opt/gateway && make handover          # only with failover on

sudo mkdir -p /opt/selfhost && sudo chown "$USER": /opt/selfhost
git clone https://github.com/Jadocee/selfhost-gateway.git /opt/selfhost
git -C /opt/selfhost switch dev

install -m 600 /opt/gateway/.env /opt/selfhost/gateway/.env
if [ -f /opt/gateway/standby-adguard.crt ]; then
  install -m 644 /opt/gateway/standby-adguard.crt /opt/selfhost/gateway/standby-adguard.crt
  sed -i 's|^STANDBY_ADGUARD_CERT=/opt/gateway/|STANDBY_ADGUARD_CERT=/opt/selfhost/gateway/|' \
    /opt/selfhost/gateway/.env
fi
for vm in media apps personal; do
  [ -f "/opt/selfhost-${vm}/.env" ] &&
    install -m 600 "/opt/selfhost-${vm}/.env" "/opt/selfhost/${vm}/.env"
done

cd /opt/selfhost/gateway
make validate            # parity with all four siblings, from this clone
make reload              # containers, wg-easy, firewall, keepalived, units
make smoke
make reclaim             # only after make handover
```

`make validate` should report each of `media`, `apps`, `personal` and
`standby` compared, with no `parity NOT checked`: that is the first time the
parity checks run against siblings at the commit they were written with.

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
  repositories, each with a notice in its README pointing here. To rename
  this one `selfhost`, first rename or delete the older `Jadocee/selfhost`,
  which holds that name; GitHub then redirects the old address, and each
  host's remote can be moved at leisure:
  `git -C /opt/selfhost remote set-url origin https://github.com/Jadocee/selfhost.git`.
