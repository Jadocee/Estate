# Standby resolver for gateway/

A Raspberry Pi Zero 2 W that keeps the LAN's DNS and ad-blocking running when
the gateway's Pi 4 cannot: AdGuard Home and Unbound at the gateway's exact
pins, with the gateway's Unbound configuration, the same split-horizon rewrite
and a lean blocklist sized for 512 MB. It does **DNS and ad-blocking only**.
Traefik, Authentik, CrowdSec, WireGuard, Squid and the DMZ stay on the Pi 4,
and nothing here replaces them.

**It is optional.** The gateway runs whole without it while its `DNS_VIP` and
`STANDBY_LAN_IP` are empty, as its `.env.example` ships. The cost is the LAN's
DNS whenever the Pi's AdGuard is down. Build this only to cover that, after
the gateway's failover is on (the gateway's docs/07-standby.md §8).

The router's DHCP advertises one resolver, `DNS_VIP`, and that address floats.
keepalived holds it on the Pi 4 while the Pi is healthy, and moves it here only
when the Pi stops advertising for it (off, rebooting, crashed, or handed over
for maintenance) or when its health probes cost it more priority than this
host has. When the Pi recovers it takes the address back. The rest of the time
this host answers its own probes, the gateway's sync and anyone who asks
`STANDBY_LAN_IP` directly, and nothing else.

It is called the *standby* in code and prose, never the *backup*, because
*backup* already means the gateway's backups (`backup.sh`,
`gateway-backup.timer`).

**The runbook is in the gateway repository:**
[docs/07-standby.md](../gateway/docs/07-standby.md), how the failover
decides, its timings, planned handover, the acceptance drills, split-brain, and
the order in which to bump pins. [AGENTS.md](AGENTS.md) records this
repository's invariants and the decisions behind them. Read it before changing
anything. The five repositories' architecture review, findings and target
design included, is the gateway's
[docs/architecture-review.md](../docs/architecture-review.md).

## Hardware

| | |
|---|---|
| Board | Raspberry Pi Zero 2 W, 512 MB |
| OS | 64-bit Raspberry Pi OS Lite (trixie), as on the Pi 4. Podman comes from Debian's arm64 packages, which the packages step installs at their floors |
| Network | a USB Ethernet adapter: the Zero has no Ethernet port, and `host-prep.sh` switches its Wi-Fi and Bluetooth off. It must share the Pi 4's LAN segment, untagged, never in VLAN 20: VRRP adverts at TTL 255 and gratuitous ARP for `DNS_VIP` do not cross a router |
| Power | its own supply, not the Pi 4's, ideally a UPS that also carries the router and the switch |

**Power decides what the standby covers.** It covers the Pi 4 crashing,
restarting, rebooting, being restored and being maintained. It covers a power
cut only if it, and the router and switch the LAN needs, still have power
when the Pi 4 does not. On the Pi 4's supply, or on the same unprotected
socket, a power cut takes both nodes down together: the LAN has no DNS, and
nothing in the house is left to send the alert, so only the heartbeat checks
outside it page, on each host whose `HEARTBEAT_URL` is set (AGENTS.md §7.3).
Under-voltage on a Zero shows first as the USB adapter dropping out, which
reads as a flapping standby. `make smoke` reports `vcgencmd get_throttled`.

## How it works

```mermaid
flowchart TB
  RTR["Edge router ${ROUTER_IP}<br/>its DHCP advertises ${DNS_VIP} as the only resolver"]
  LANC(["LAN clients"])
  RTR -.->|"advertised, never enforced"| LANC
  LANC -->|"DNS queries"| VIP{"${DNS_VIP}<br/>on ${LAN_IF} of exactly one node"}

  subgraph PI["Raspberry Pi 4, ${PI_LAN_IP}: gateway/"]
    direction TB
    KAPI["keepalived<br/>priority 150, preempt_delay 30"]
    PIDNS["gw-adguardhome, gw-unbound"]
    SYNC["gw-adguardhome-sync<br/>gateway-standby-sync.timer, every 15 minutes"]
  end

  subgraph ZERO["Pi Zero 2 W, ${STANDBY_LAN_IP}: standby/"]
    direction TB
    KASB["keepalived<br/>priority 100"]
    INP["table inet standby, chain input<br/>policy drop"]
    FWD["table inet standby, chain forward<br/>policy drop"]
    AGH["sb-adguardhome<br/>rewrite: every name under ${DOMAIN} answers ${PI_LAN_IP}"]
    UB["sb-unbound<br/>172.28.1.53 on sb_dns"]
    WATCH["standby-watch.timer<br/>every 5 minutes"]
  end

  KAPI -.->|"holds it while the Pi 4 is healthy"| VIP
  KASB -.->|"holds it only when the Pi 4 cannot"| VIP
  VIP -->|"on the Pi 4"| PIDNS
  VIP -->|"on this node: netavark's DNAT, then<br/>ct status dnat, port 53 from ${LAN_SUBNET}<br/>and the gateway's IoT network, if any"| FWD
  KAPI -->|"VRRP adverts, unicast, TTL 255"| INP
  INP -->|"from ${PI_LAN_IP} only"| KASB
  SYNC -->|"HTTPS to port 3443, pinning this host's certificate,<br/>admitted from ${PI_LAN_IP} alone"| FWD
  FWD --> AGH
  AGH -->|"upstream 172.28.1.53:53"| UB
  UB --> ROOT(["root servers"])
  WATCH -->|"fails while ${DNS_VIP} is held here,<br/>reported on the second run in a row"| ALERT(["standby-alert@.service to ${ALERT_URL}"])
```

Dotted edges say who holds the address. Solid ones are packets. The router
*advertises* `DNS_VIP`. Nothing *enforces* it, here or on the gateway, so a
device with a hard-coded resolver is not covered by any of this.

A query that reaches this node is DNATed by netavark to `sb-adguardhome` and
admitted in `forward` by `ct status dnat`: a published port never reaches
`input`. AdGuard answers every name under `${DOMAIN}` with `PI_LAN_IP` itself,
and sends the rest to `sb-unbound`, which recurses from the root servers. It
never forwards to the Pi's AdGuard, so each client keeps its own address in the
query log and its own rate limit.

Two owners share this AdGuard. The gateway owns the DNS server settings,
rewrites, user rules, allowlists, clients, blocked services, access lists and
the filtering switch, and its `gateway-standby-sync.timer` pushes them here
every 15 minutes: **edit them on the Pi, never here.** This host owns its
blocklists (`config/static/adguard/filters.tsv`), its query log (6 hours) and
its statistics (24 hours).

What failover does not cover: DMZ hosts, WireGuard peers and Squid resolve at
`PI_LAN_IP:53` by the gateway's decision, and lose DNS with the Pi. Internal
names still resolve to `PI_LAN_IP` whichever node answers, so while the Pi is
down they resolve and then fail to connect. Only DNS and ad-blocking carry on.

## Installing

**The gateway first**, as its docs/07-standby.md
[§8, step 1](../gateway/docs/07-standby.md#8-building-the-standby)
has it. With `DNS_VIP` and `STANDBY_LAN_IP` set in the gateway's `.env`, run
there, in this order:

```bash
make validate                  # both addresses, or neither
make up                        # AdGuard publishes DNS_VIP beside PI_LAN_IP
make dmz                       # loads the standby's rules, standby.nft, then type keep
make failover                  # keepalived, and the Pi takes DNS_VIP
```

`make failover` there refuses without the VRRP accept that `make dmz` loads.
Built the other way round, this host takes `DNS_VIP` at its own `failover`
step, and its watch fails, and pages where `ALERT_URL` is set, until the Pi
joins.

Then, on the router: reserve `STANDBY_LAN_IP` to the USB adapter's
MAC address, and keep `STANDBY_LAN_IP` and `DNS_VIP` out of the DHCP pool
(the gateway's [docs/05-router.md](../gateway/docs/05-router.md)).
Leave the advertised DNS server alone until the end.

1. **Flash** 64-bit Raspberry Pi OS Lite (trixie) with Raspberry Pi Imager. In
   its OS customisation, create a user and enable SSH, with a public key rather
   than a password. Leave Wi-Fi unconfigured: until `host-prep.sh` disables the
   radio and the Zero reboots, a Wi-Fi address in `LAN_SUBNET` answers ARP for
   `DNS_VIP` outside every firewall grant.
2. **Boot** with the USB Ethernet adapter attached, and SSH in at
   `STANDBY_LAN_IP`, the router's reservation.
3. **Clone** the repository to `/opt/selfhost`, owned by the user who will run
   it, with `standby/` and `tools/`, the scripts every host shares, checked
   out:

   ```bash
   sudo apt install git                         # if it is not there
   sudo install -d -o "$USER" -g "$USER" /opt/selfhost
   git clone --filter=blob:none --sparse https://github.com/Jadocee/Estate.git /opt/selfhost
   git -C /opt/selfhost sparse-checkout set standby tools   # standby/ and the shared tools/
   cd /opt/selfhost/standby
   ./scripts/setup.sh                           # installs the packages, creates .env, then stops
   ```

4. **Edit `.env`.** The first run of `setup.sh` created it at mode 600 from
   `.env.example`, generated `ADGUARD_PASSWORD` and set `ADGUARD_USER` to
   `admin`. Set `LAN_IF` to the adapter's name (`ip -br link`, it may be
   `enx<mac>`), and make `DOMAIN`, `LAN_SUBNET`, `ROUTER_IP`, `PI_LAN_IP`,
   `STANDBY_LAN_IP`, `DNS_VIP`, `ADMIN_SUBNET` and `IOT_SUBNET` exactly what
   the gateway's `.env` says. `IOT_SUBNET` is empty unless the gateway has an
   IoT network (its docs/09-iot.md). `ALERT_URL` is optional: give it its own
   ntfy topic, never the gateway's, on a service outside the gateway such as
   ntfy.sh. The gateway drops this host's traffic to everything behind its
   Traefik, and an alert that the Pi is down cannot depend on the Pi.
   `HEARTBEAT_URL` is optional too: a healthchecks.io check of this host's
   own, never the gateway's, with a 5-minute period and a 10-minute grace,
   which pages when this host goes quiet (the gateway's docs/07-standby.md
   §8). `make validate` refuses one under `DOMAIN` or on `LAN_SUBNET`. Put
   your SSH public key in `ADMIN_SSH_KEYS`, Ed25519, ECDSA or RSA of 3072
   bits or more: the `host` step adds it to your `authorized_keys`, then
   holds SSH to the estate's policy, keys alone among it (the gateway's
   docs/03-security.md, SSH on every host). Without a key there, password
   logins stay on and `make smoke` fails.
5. **Check the packages.** The first run's packages step installed Podman
   and its parts from Debian's archive, at or above the floors
   `../tools/host-packages.txt` gives them, with keepalived, dig, arping and
   the rest of what this host runs. The estate's
   [docs/facts.md](../docs/facts.md) lists them. A Zero that still has
   Docker's engine is refused, and moves with `../tools/from-docker.sh`
   ([docs/podman.md](../docs/podman.md)). `make setup` runs the step again,
   so a floor raised in the repository reaches this host at its next run, the
   standby before the Pi. The stacks are root's Podman's, so the steps that
   touch them ask sudo for root.
6. **Run the rest:** `./scripts/setup.sh --from preflight`.

`scripts/setup.sh` is the install order, and the only place it exists
(`./scripts/setup.sh --list`):

| Step | Root | What it does |
|---|---|---|
| `packages` | yes | `../tools/host-packages.sh`: Podman, netavark, aardvark-dns, crun, conmon and catatonit, keepalived, dig, arping, PyYAML and the rest, all Debian's, at or above their floors. Refuses a package past its pin, and a Zero that still has Docker's engine |
| `env` | no | Creates `.env` from `.env.example` with a generated AdGuard password, then stops for you to edit it |
| `preflight` | no | Requires podman, python3, curl and openssl. It warns if nft or dig is missing |
| `validate` | no | `scripts/validate.sh`: variables, addresses, rendering, the stacks, nftables, keepalived. On a fresh Zero `ip_nonlocal_bind` is a note until the `host` step has set it, and a failure after |
| `host` | yes | `scripts/host-prep.sh`: Podman's settings, sysctls, the memory cgroup, radios off, resolver and clock, the journal cap, `sb_dns` and the volumes, then the OS baseline, `../tools/host-baseline.sh`: unattended-upgrades for Debian's security suite and point updates and the Raspberry Pi archive, a reboot they need at `HOST_REBOOT_TIME`, sudo-rs as sudo once it reads the policy cleanly (`../tools/sudo-rs.sh`), and SSH held to the estate's policy, keys alone among it, once an account that can sudo holds the key Imager installed |
| `firewall` | yes | `scripts/firewall-setup.sh`: static `STANDBY_LAN_IP` under systemd-networkd and `table inet standby`. It asks first, and reverts after 120 seconds unless you type `keep` |
| `stack` | yes | `../tools/stack.sh . up`: the images pulled, the units rendered and `standby.target` started, once `nft` confirms `table inet standby` is loaded. It refuses otherwise |
| `adguard` | no | `scripts/adguard-setup.sh`: completes AdGuard's setup wizard from this host, seeds the gateway's values until the first sync, applies the lean blocklists, query log and statistics, and makes the certificate for AdGuard's HTTPS port, `tls/adguard.crt` |
| `failover` | yes | `scripts/failover-setup.sh`: keepalived at priority 100 with its three probes. It fails unless the config test and the journal show every probe kept. With nothing changed it reloads keepalived, so the journal shows them afresh |
| `schedule` | yes | `scripts/schedule.sh`: `standby-watch.timer` every five minutes, `standby-smoke.timer` daily, `standby-health.timer` every five minutes for the disks, memory, temperature and each container's tasks against its PID limit (`../tools/host-health.sh`), `standby-alert@.service` when `ALERT_URL` is set, and `standby-heartbeat.timer` every five minutes when `HEARTBEAT_URL` is. Each time is `TZ`'s, named in its timer whatever zone the Zero keeps ([the estate's §6](../AGENTS.md)) |
| `smoke` | no | `scripts/smoke.sh`, advisory at this point |

The firewall comes *before* the stack, the reverse of the gateway's order,
because AdGuard's first-run wizard hands the resolver to whoever completes it,
with no login, and port 3000 is published here. The `stack` step, `make up`,
`make restart` and `make update` all refuse while `table inet standby` is not
loaded, so `--only stack` and `--from stack` cannot skip it either. Every step
is idempotent. Resume with `./scripts/setup.sh --from <step>`, run one with
`--only`, or see what would run with `--dry-run`.

`host-prep.sh` edits `/boot/firmware/cmdline.txt` (the memory cgroup) and
`config.txt` (the radios) on its first run, prints `REBOOT REQUIRED` and stops
the run there. Reboot, then resume with `./scripts/setup.sh --from firewall`.
Carrying on first would start AdGuard with its memory limit unenforced and the
Wi-Fi radio possibly still holding a `LAN_SUBNET` address. `make smoke` reports
"reboot pending" for as long as the controller is inactive.

## Reinstalling from nothing

`make reinstall` removes what this Pi's install made and installs it again, as
the gateway's own does for the main Pi (`../tools/reinstall.sh`).

1. It validates `.env`. The standby keeps no backup, so none is taken: the Pi's
   next sync pushes its settings here again.
2. It asks you to type `reinstall`, then stops the timers and the stack, and
   removes every `sb-` container and `sb_` volume and network, the stack's
   units, environment files and target, the schedule's units, the failure
   counters, and AdGuard's own settings.
3. It runs `setup.sh` from the start, so everything is as on a first install.

It keeps `.env`, the keys in `/etc/selfhost-standby` beside the stack's
environment, the certificate in `tls/`, which the Pi's sync trusts, the
firewall, the images, and the packages. A run that stops part way is recorded,
and the next goes on from where it stopped. `make purge` stops and removes
alone. `YES=1` asks nothing, for either. Its purge was run in a test host on
Debian 13 with Podman 5.4.2 (the personal VM's docs/records.md).

## Then, on the gateway

1. In the gateway's `.env`, set `STANDBY_ADGUARD_USER` and
   `STANDBY_ADGUARD_PASSWORD` to this host's `ADGUARD_USER` and
   `ADGUARD_PASSWORD`. `DNS_VIP` and `STANDBY_LAN_IP` must already be the same
   on both.
2. Copy this host's certificate, never its key, to the Pi 4, and name it in
   the gateway's `.env` as `STANDBY_ADGUARD_CERT`. Over SSH, which checks both
   hosts' keys, from a machine that reaches both:

   ```bash
   ssh <standby> cat /opt/selfhost/standby/tls/adguard.crt |
     ssh <pi> 'cat > /opt/selfhost/gateway/standby-adguard.crt && chmod 644 /opt/selfhost/gateway/standby-adguard.crt'
   ```

   It stays readable by all: the sync's container reads it as uid 1001.
   `adguard-setup.sh` printed its SHA-256 fingerprint, and the gateway's
   `make validate` prints the one it holds: they must match.
3. On the Pi 4, where keepalived already runs from the gateway's part above:

   ```bash
   sudo ./scripts/schedule.sh    # installs gateway-standby-sync.timer, :07/:22/:37/:52
   make standby-sync             # the first push, verified on both sides
   ```

4. On the router, set the DHCP DNS server to `DNS_VIP` and nothing else (the
   gateway's docs/05-router.md §2). Clients move over as their leases renew.
5. Confirm that `make failover-status` on the Pi says who holds `DNS_VIP` and
   whether this standby answers, and that `make smoke` passes on both. Check
   `make status` here too. Then run the acceptance drills in the gateway's
   [docs/07-standby.md](../gateway/docs/07-standby.md): at the least
   `make handover` and `make reclaim` on the Pi, with a query loop running
   against `DNS_VIP`.

From then on, change AdGuard on the Pi 4. Each sync overwrites this host's
rewrites, rules, allowlists, clients and DNS settings. Before it pushes, it
reads this host back and compares it with its last push, and it refuses,
failing its unit, to push over an edit made here to any of: the rewrites and
their switch, custom rules, allowlists, the filtering switch and update
interval, client names and IDs, blocked-service IDs, access lists and thirteen
of the DNS settings. Make the edit on the Pi too, or discard it with
`make standby-sync FORCE=1` there. An edit here to anything else the Pi
mirrors (a client's other settings, the blocked-services schedule, the
remaining DNS settings, parental control, safe browsing or safe search) is
overwritten without warning.

The push never touches this host's own blocklists, but each sync records them
and refuses once they differ from its last push: a list added, removed,
enabled or disabled, here or through `filters.tsv`. `make standby-sync FORCE=1`
on the Pi records the new set once the change is known to be yours, and this
host's `make smoke` fails any enabled list `filters.tsv` does not name. The
query-log and statistics settings are compared by no sync. `make smoke` checks
the query log's retention and that both ignore the probe names.

## Common operations

```bash
make setup      # every step, in order, idempotent (./scripts/setup.sh --list)
make validate   # variables, addresses, rendering, the stacks, nftables, keepalived
make up         # validate, check the firewall is loaded, then start both containers
make smoke      # could this standby take over right now? (sudo make smoke checks more)
make status     # keepalived's state, whether DNS_VIP is held here, the containers
make logs       # follow both containers
make ps         # container status and health
make firewall   # static address and table inet standby, auto-reverting after 120 s
make failover   # install or update keepalived
make schedule   # the takeover watch, the daily smoke test, alerts and the heartbeat
make adguard    # re-run adguard-setup.sh (idempotent)
make pull       # fetch the pinned images without applying them
make update     # pull and apply the pinned images, then prune
make restart    # recreate both containers
make down       # stop them, leaving the volumes
```

`down`, `restart` and `update` refuse while this host holds `DNS_VIP`, because
it is then the LAN's only resolver. `up`, `restart` and `update` also refuse
unless `table inet standby` is loaded, because AdGuard on a fresh volume would
serve its setup wizard to the whole LAN. As a user, that check runs `nft`
through `sudo -n`, so run `sudo -v` first. `FORCE=1` overrides both guards.
Pins move here first, then on the gateway, while the Pi 4 holds `DNS_VIP`.

`sudo ./scripts/validate.sh` on the Zero adds what needs root: `nft -c` on the
rendered ruleset and `keepalived --config-test`. What this host cannot check
(that its pins, Unbound configuration, probes and VRRP parameters match the
gateway's), the gateway's `make validate` checks, with its failover on,
against a checkout of this repository beside its own, named in
`STANDBY_REPO`: `STANDBY_REPO=../standby make validate` there. A run that
finds no checkout at `STANDBY_REPO` only notes that parity was not checked,
which fails nothing. With failover off it compares nothing, there being no
standby to drift. From any clone, `tests/validate.sh gateway-failover`
compares the two with the gateway's test values.

## Repository layout

```
.
├── compose.yaml              project "standby": sb-unbound and sb-adguardhome at the gateway's pins
├── .env.example              this host's addresses, its own AdGuard account, ALERT_URL and HEARTBEAT_URL
├── Makefile                  common operations, of which up, restart and update need the firewall
│                             loaded, and down, restart and update guard DNS_VIP
├── config/
│   ├── static/               used verbatim, no substitution
│   │   ├── unbound/
│   │   │   ├── gateway.conf  the gateway's unbound.conf, byte for byte
│   │   │   └── unbound.conf  includes gateway.conf, then this host's sizing
│   │   ├── adguard/
│   │   │   └── filters.tsv   the lean blocklists this host owns
│   │   └── keepalived/
│   │       └── dns-health.sh keepalived's probes, byte-identical to the gateway's
│   └── templates/            rendered from .env by scripts/render.sh
│       ├── keepalived/       keepalived.conf: priority 100, peer PI_LAN_IP
│       ├── nftables/         standby.nft: table inet standby, default drop
│       └── network/          12-lan.network: static address, KeepConfiguration=static
├── scripts/
│   ├── setup.sh              the install order: start here
│   ├── lib.sh                .env parsing and rendering helpers, the gateway's byte for byte
│   ├── dns-clients.sh        whom AdGuard answers: LAN_SUBNET, and IOT_SUBNET when set
│   ├── render.sh             the gateway's renderer, with this host's variables
│   ├── host-prep.sh          Podman's settings, sysctls, boot partition, resolver, clock, sb_dns
│   ├── firewall-setup.sh     static address and table inet standby, with 120 s auto-revert
│   ├── adguard-setup.sh      AdGuard's wizard, first-sync seed, blocklists, query log, statistics, the HTTPS certificate
│   ├── failover-setup.sh     keepalived, its probes, and proof that it kept them
│   ├── schedule.sh           the watch, smoke and heartbeat timers, and the alert handler
│   ├── standby-watch.sh      fails while this host holds DNS_VIP, or could not take it
│   ├── alert.sh              reports a failed unit to ALERT_URL, via OnFailure=
│   ├── heartbeat.sh          tells HEARTBEAT_URL, off-site, every 5 minutes that this host could take over, or why not
│   ├── smoke.sh              post-deployment: could this standby take over now
│   └── validate.sh           pre-flight checks: run before every change
├── AGENTS.md                 invariants, decisions, known gaps: read before changing anything
└── README.md
```

`config/templates/` is rendered and `config/static/` is not, as on the gateway.
Four files are the gateway's and are copied, never edited here:
`config/static/unbound/gateway.conf`, `config/static/keepalived/dns-health.sh`,
`scripts/lib.sh`, and `scripts/render.sh` apart from its variable list and
`is_secret()`. Its header still names the gateway's callers, on purpose.

Nothing on this host is backed up. A dead standby is rebuilt with the steps
above, then `make standby-sync` on the Pi. The Pi's record of its last push
still describes the old standby, but the sync recognises a rebuilt one: it
holds only what `adguard-setup.sh` seeds, where the last push left more. It
says the standby looks freshly built, and pushes. A standby that lost only
part of its mirrored settings is still refused. So is a rebuilt one whose
blocklists differ from the old one's, because `filters.tsv` changed in
between, and one rebuilt while the Pi itself holds nothing beyond those seeds
but has moved a mirrored setting, such as the DNS cache size, from a fresh
install's value. In each of those the first push is
`make standby-sync FORCE=1`. The AdGuard account, the one secret the gateway
also holds, is in its `.env` as `STANDBY_ADGUARD_*`. Keep `ALERT_URL` and
`HEARTBEAT_URL` somewhere else, or replace them, because a rebuild without
`HEARTBEAT_URL` leaves its check paging. A rebuild also makes a new
certificate, so copy `tls/adguard.crt` to the Pi again (step 2 above).

The certificate is valid for two years. `make smoke` fails here, and on the
Pi, from 30 days before it expires. `make adguard` then makes a new one, and
`RENEW=1 make adguard` makes one at any time. Each new certificate stops the
gateway's sync until the Pi holds it, so copy it across straight away. An
expired one stops the sync too, loudly: nothing falls back to plain HTTP, which
this host's firewall no longer admits from the LAN.
