# Records — what was run, found and decided

The standby's runs until 2026-11-07 are recorded in the rows of
docs/decisions.md they decided. From then on each is recorded here, at the
end, under the next number.

## 1. Docker and the rest pinned, installed by the packages step — what was run, 2026-11-07

The owner asked for every host's own packages to be pinned to their newest
releases, required, and installed and updated by the hosts themselves. The
standby's `setup.sh` now runs `../tools/host-packages.sh` as its first step,
`packages`: Docker's engine, containerd and plugins at the exact versions
`../tools/host-packages.txt` names, from Docker's Debian repository under the
key committed in `../tools/apt-keys/`, and held there; keepalived, dig,
arping, PyYAML, openssl and the rest at their floors. `make setup` runs it
again, so a pin moved in the repository reaches the Zero at its next run,
which comes before the Pi's reload. `host-prep.sh` no longer prints Docker's
install by hand, its decision row says why the engine is pinned, and
`make smoke` reads `--check`.

Run as the gateway's docs/records.md §7y records, in Debian 13.7 on amd64.
Not run: on the Zero, on arm64 or on Raspberry Pi OS.

## 2. Docker's packages moved with every host's — what was run, 2026-11-13

The owner asked for everything at its newest release. The standby's AdGuard
Home v0.107.80 and Unbound 1.26.2 are still current; its packages moved with
every host's, containerd.io to 2.4.2-4, Buildx to 0.39.0 and Compose to 5.7.1
(`../tools/host-packages.txt`), and its next `make setup` moves them, before
the Pi's reload.

Run as the gateway's docs/records.md §7z records, in Debian 13 on amd64: from
empty, and from the previous pins, each moved in one run and held.
`tests/validate.sh --strict --pull standby` under Compose 5.7.1 in Ubuntu
26.04, as CI now runs it: exit 0, 18 OK, no FAIL.

Not run: on the Zero, on arm64 or on Raspberry Pi OS.

## 3. Both services drop `NET_RAW` — what was run, 2026-11-16

The security audit of 2026-11-16 (../docs/security-audit-2026-11-16.md,
finding 1; the gateway's records, §7aa and §7ab) found this host's two
services on Docker's default capabilities, `NET_RAW` among them, as the
gateway's were. Both now drop it, and `validate.sh` fails either without it,
without `no-new-privileges`, privileged, or adding a capability that reaches
the network or the host (docs/decisions.md, its row). No pin moved here: the
round of 2026-11-16 found AdGuard Home and Unbound current.

Run, on a test host with Docker 29.9.2, removed afterwards, as the gateway's,
which are these images at these pins: AdGuard Home v0.107.80 answered its
page, and Unbound 1.26.2 on the gateway's `unbound.conf` answered `drill`,
with `NET_RAW` dropped as with Docker's set. `tests/validate.sh --strict
standby` in Ubuntu 26.04 passed with 19 OK, the new check among them, and
failed with Unbound's `cap_drop` taken out, on that check alone.

Not run: on the Zero itself, or on arm64.

## 4. Both services given a PID limit — what was run, 2026-11-16

The owner left the security audit's open choices to the session that made
it (../docs/security-audit-2026-11-16.md, finding 7; the gateway's records,
§7ac). Both services now have a PID limit of 2048, which `validate.sh`
holds (docs/decisions.md, its row), and `standby-health.timer` names either
past `HEALTH_PIDS_PCT`, 75 per cent, of its limit.

Run as the gateway's, which are these images at these pins: AdGuard Home
v0.107.80 ran 8 tasks, threads included, at rest, and Unbound 1.26.2 on the
gateway's `unbound.conf` 2. `tests/validate.sh standby` passed with 19 OK,
and failed with Unbound's limit taken out, on that check alone.

Not run: on the Zero itself, or on arm64.

## 5. Sydney's time the default — what was run, 2026-11-19

The owner asked on 2026-11-19 for Sydney's time in place of Brisbane's as
the estate's default (the gateway's records, §7ae). `.env.example` and
`tests/fixtures/standby.env` now name `Australia/Sydney`. AdGuard Home is the
one service here that reads `TZ`, Unbound having no zoneinfo, and a Zero
already set up keeps its `.env`'s zone until it is edited. No pin moved
here: the round of that day found AdGuard Home and Unbound current. Docker
Engine 29.10.0 and Compose 5.8.0 come with its next `make setup`, as the
gateway's own packages do (§7ae).

Run: `tests/validate.sh --strict --pull standby` in Ubuntu 26.04, as CI runs
it: exit 0, 19 OK, no FAIL.

Not run: on the Zero itself, or on arm64.

## 6. AdGuard Home v1.0.0, Unbound rebuilt and the renderer's copy — what was run, 2026-11-19 and 2026-11-20

The owner asked for AdGuard Home's update and every other pin's. AdGuard
Home moved to v1.0.0, a major release, and Unbound 1.26.2 to its rebuild
under the same tag, here and on the Pi together; `adguard-setup.sh` and the
pages citing v0.107.80 moved with them (docs/decisions.md, their rows). From
v1.0.0, AdGuard's default bootstrap is Cloudflare's rather than Quad9's, so a
standby rebuilt now differs there from a Pi set up earlier until its first
push, `FORCE=1` as ever, carries the Pi's. And since the gateway's
`render.sh` gained blocks and two derived lists, this copy took both, its
`VARS` and `is_secret()` its own as before.

Run as the gateway's docs/records.md §7ah records: the standby moved first,
the sync holding on `dns_info.upstream_mode` until the Pi moved, then
passing without `FORCE`; a standby rebuilt at v1.0.0, matched by `FORCE=1`;
its certificate set the same way at both releases; Unbound's two digests
with this directory's files. `tests/validate.sh --strict --pull standby` in
Ubuntu 26.04: exit 0, 19 OK, no FAIL; `gateway-failover`, comparing this
copy of `render.sh` with the Pi's, passed.

Not run: on the Zero itself, or on arm64.

## 7. sudo-rs in sudo's place: what was run, 2026-11-23

The owner asked for sudo to be replaced by sudo-rs on every host. The host
step's OS baseline does it here as on the Pi, once sudo-rs reads this Pi's
policy cleanly (`../tools/sudo-rs.sh`), and `make smoke` fails until it
does. It sets aside raspberrypi-sys-mods' `/etc/sudoers.d/010_global-tty`,
whose one setting sudo-rs 0.2.5 does not know, so that sudo asks in each
terminal rather than once for all of them. The original sudo stays
installed, without its setuid bit, as `rpi-eeprom` depends on it.

Run as the gateway's docs/records.md §7al records, in a Debian 13 container
with Raspberry Pi OS's four drop-ins and a first account granted sudo with
no password, as `010_pi-nopasswd` grants it. Not run: on the Zero itself,
or on arm64.

10. **Run on 2026-12-01**, as the owner asked for a clean install option on
    every host: `make purge` and `make reinstall`, by `../tools/reinstall.sh`,
    in the test host of the personal VM's record. An `sb-` container, the
    `sb_` volumes and network, and a schedule unit were planted, and the
    purge removed them and kept `tls/`. `make reinstall RESTORE=1` was
    refused, the standby keeping no backup. Not run: on the Zero, and its
    `setup.sh` after a purge.

## 8. AdGuard Home v1.0.1: what was run, 2026-12-02

The owner asked on 2026-12-02 for everything to be updated. AdGuard Home
moved to v1.0.1, here and on the Pi together, and the citations of v1.0.0 in
`adguard-setup.sh`, `host-prep.sh`, `compose.yaml` and AGENTS.md moved where
the code they cite was read again at v1.0.1: `web.go` L485-L498, L835-L839
and L898-L906 and `config.go` L690-L692 hold what L481-L494, L831-L835,
L894-L902 and L707-L709 held. The schema stays 35, and nothing the setup
sends or reads changed.

Run as the gateway's docs/records.md §7bd records: the standby moved first,
the sync failing on the version difference alone until the Pi moved, then
matching. The setup found everything in place at v1.0.1, its certificate
served on 3443 as before, and a standby rebuilt at v1.0.1 matched without
`FORCE`.

Not run: on the Zero itself, or on arm64.
