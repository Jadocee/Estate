# AGENTS.md

Briefing for any LLM or engineer picking up the standby resolver. Read this,
and the gateway's
[AGENTS.md](../gateway/AGENTS.md),
before changing anything. It records not just what exists but **why**, so that decisions
already argued through are not silently reverted by a later agent optimising
for something else: memory, convenience, or symmetry with the gateway.

The runbook (mechanism, timings, handover, acceptance drills, split-brain and
the pin-bump order) is the gateway's
[docs/07-standby.md](../gateway/docs/07-standby.md).
It is not repeated here.

---

## 1. The goal

A Raspberry Pi Zero 2 W that keeps the LAN's DNS and ad-blocking running when
the gateway's Pi 4 cannot: off, rebooting, crashed, being restored, or handed
over for maintenance. It answers `DNS_VIP`, the one resolver address the
router's DHCP advertises, only while keepalived has moved that address here,
and gives it back when the Pi recovers. Nothing else moves: Traefik, Authentik,
CrowdSec, WireGuard, Squid and the DMZ stay on the Pi.

The whole host is optional. With the gateway's `DNS_VIP` and `STANDBY_LAN_IP`
empty, failover is off and the Pi reads, runs, monitors and waits for nothing
of this directory. The root AGENTS.md §2 holds that, and CI proves it. So a
change here never makes the gateway need it.

The objective is the gateway's (default-deny at every layer, each exception
written down) plus one of its own: **ready without being trusted.** The
standby holds no credential of the Pi's, is configured from the Pi, and while
it serves it answers as the Pi would, with fewer blocklists.

### Definition of done

- [x] AdGuard Home and Unbound at the gateway's pins, with the gateway's Unbound
      configuration and split-horizon rewrite
- [x] A blocklist set that fits 512 MB, and a memory limit that is enforced
- [x] keepalived taking `DNS_VIP` only when the Pi cannot hold it, with probes
      byte-identical to the Pi's
- [x] A default-drop firewall in its own table, never touching netavark's
- [x] A static address that keeps `DNS_VIP` across networkd and
      NetworkManager events
- [x] AdGuard's setup wizard closed from the host before the LAN can reach it
- [x] Takeover, split-brain and unready-standby alerts, and a daily smoke test
- [x] Settings mirrored from the Pi, never edited here
- [x] The sync's API over HTTPS, with a certificate made here and pinned on the
      Pi, and plain HTTP closed to the LAN

Remaining work is in §7.

---

## 2. Architecture

```
LAN clients ── the router's DHCP advertises DNS_VIP, and only DNS_VIP
   │
   ▼
DNS_VIP 192.168.0.53 ── on exactly one node, moved by keepalived
   │                     (VRRP v2, unicast, VRID 53, advert_int 1, TTL 255)
   ├─ Pi 4       192.168.0.2   priority 150, preempt_delay 30   gateway/
   └─ Zero 2 W   192.168.0.3   priority 100                     standby/
        │
        ├── nftables ─ table inet standby    default-drop input and forward
        ├── keepalived + /etc/keepalived/dns-health.sh (adguard, unbound, clock)
        ├── sb-adguardhome  :53 on STANDBY_LAN_IP and DNS_VIP, :3000 and :3443 on STANDBY_LAN_IP
        │     └──► sb-unbound 172.28.1.53 (sb_dns) ──► root servers
        ├── standby-watch.timer, standby-smoke.timer, standby-health.timer ──► standby-alert@.service ──► ALERT_URL
        └── standby-heartbeat.timer ──► HEARTBEAT_URL, a healthchecks check off-site
```

| Network | Purpose | Internal |
|---|---|---|
| `sb_dns` | AdGuard ↔ Unbound. 172.28.1.0/24, bridge `sb-dns`: the gateway's `gw_dns` subnet, so `172.28.1.53` means Unbound on both hosts | no: Unbound recurses and AdGuard downloads its lists |

Priorities are weights, never FAULT: a lone node always keeps `DNS_VIP`, so a
probe that misfires cannot take the LAN's DNS away when there is nowhere to
move it.

| | Pi 4 | Standby |
|---|---|---|
| Base priority | 150 | 100 |
| `adguard` probe failing | −120 | −90 |
| `unbound` probe failing | −60 | −60 |
| `clock` probe failing | −60 | −60 |
| `make handover` (track file) | −100 | none |

A healthy Pi beats any standby. A Pi whose Unbound or clock fails (90) loses
to a healthy standby (100). A Pi whose AdGuard fails (30) loses even to a
standby whose Unbound fails (40). A fault both share, such as the clock, keeps
the Pi ahead (90 against 40). Every probe answers without the WAN, so a WAN
outage never moves `DNS_VIP`.

Four things live outside the containers because they must: the nftables table,
keepalived and its probe script, the static address under systemd-networkd,
and the timers. Each is installed by a script in `scripts/`, never by hand.

The other half lives in gateway/: the Pi's keepalived and its handover
flag, `gateway-standby-sync.timer` and `scripts/standby-sync.sh`, the gateway
firewall's VRRP accept and the drops that make `PI_LAN_IP` mean something here,
and the parity check in its `validate.sh`.

---

## 3. Invariants: do not break these

1. **Never serves DHCP.** The router does, and two DHCP servers on one subnet
   answer first-response. *Enforced by* `standby.nft`, whose `input` admits only
   VRRP, SSH, a few ICMP types and replies, so no host daemon hears a DISCOVER,
   and whose `forward` admits nothing from the LAN but ports 53 and 3443 to
   `sb-dns`. `sb-adguardhome` also sits on a bridge, where LAN broadcasts never
   reach it, and the gateway's sync sets `FEATURES_DHCP_SERVER_CONFIG` and
   `FEATURES_DHCP_STATIC_LEASES` to `false`, which its `validate.sh` asserts.
2. **Never forwards to the Pi's AdGuard.** It answers clients directly, so each
   keeps its own address in the query log, its own `/32` rate limit and its own
   client settings, and the standby does not fail with the Pi it stands in for.
   *Enforced by* the upstream `172.28.1.53:53`, which `smoke.sh` fails
   otherwise, and by `standby.nft`'s forward drop on container traffic to
   private ranges other than `ROUTER_IP:53`, which would drop an upstream at
   `PI_LAN_IP`. Podman's conmon holds :53 and relays nothing, netavark
   translating each query in nftables, so AdGuard sees each client's own
   address, with `smoke.sh` failing on anything else listening there.
3. **The rewrite answers `PI_LAN_IP`.** `*.${DOMAIN}` resolves to the Pi,
   whichever node answers: the services behind those names live there, and this
   host serves none of them. *Enforced by* `adguard-setup.sh`, which seeds it
   and fails without it, and by the gateway's sync, which mirrors it and holds
   the push while the Pi lacks it. In keepalived, the `adguard` probe expects
   `PI_LAN_IP` for `vrrp-probe.${DOMAIN}` and costs this node 90 otherwise, and
   `smoke.sh` checks it on both hosts.
4. **Never holds the Pi's credentials.** `.env` holds this AdGuard's own account
   and this host's own `ALERT_URL` and `HEARTBEAT_URL`, nothing of the
   gateway's. The sync runs on the Pi and pushes, so the Pi's `ADGUARD_PASSWORD`
   never leaves it. *Enforced by* the direction of the sync, and by
   `.env.example`, which has no variable for any gateway credential. The
   gateway's `validate.sh` fails `STANDBY_ADGUARD_PASSWORD` equal to
   `ADGUARD_PASSWORD`, and its `standby-sync.sh` refuses to push in that case.
   The gateway also drops, from `STANDBY_LAN_IP`, SSH and wg-easy's UI on the Pi
   and everything behind its Traefik (ports 80 and 443 after DNAT, so wg-easy's
   UI through its route too): the standby is not an administrator there. So this
   host's `ALERT_URL` and `HEARTBEAT_URL` must not be services the gateway
   publishes. `validate.sh` fails a `HEARTBEAT_URL` whose host is under `DOMAIN`
   or on `LAN_SUBNET`.
5. **Never `nft flush ruleset`.** netavark owns `inet netavark` here, and
   writes a network's rules as a container joins it. A flush stops every
   published port and all container egress until each container starts again.
   *Enforced by* `standby.nft`'s `table` / `delete table inet standby` idiom,
   and by `firewall-setup.sh`, which snapshots and reverts only that table,
   persists only that table to `/etc/nftables.conf`, and gives
   `nftables.service` an `ExecStop=` that deletes only that table. `validate.sh`
   fails a `flush ruleset` or any other table in `standby.nft`, and any command
   on another table's rules, chains, sets, maps or elements: at boot, before
   netavark has made its table, nft refuses the whole file for it and leaves no
   `table inet standby` at all.
6. **A published port is filtered in `forward`, on `ct status dnat`.** netavark
   DNATs it in prerouting, so it never reaches `input`, and a `forward` rule on
   `ip daddr DNS_VIP` or `STANDBY_LAN_IP` never matches. This is the gateway's
   invariant 11, and the same trap. *Enforced by* `validate.sh`: a `ct status
   dnat` accept for port 53, every such grant scoped `iifname LAN_IF`, port 3443
   only from `PI_LAN_IP`, no accept for port 3000 at all, and no `forward`
   accept naming either address. It judges the rendered file a statement at a
   time, as nft reads it: a rule joined to another by `;`, or laid over several
   lines, is judged whole, and a file it cannot read so (a command outside the
   table's block, an include, a variable) fails as unverified. For 3000 and
   3443 it reads ports as nft does (hex, octal, ranges, sets, service names,
   `!=`), an accept with no port test as admitting both, and a verdict map as
   one rule per `accept` entry (a named map as admitting both). A `jump` or
   `goto` in `forward` fails: the check does not follow it into another chain.
   Nor does it follow one, or a verdict map, in `input`, where VRRP and the
   Pi's SSH are judged, so those fail too, and the chains named `input` and
   `forward` must be the one base chain on their namesakes' hooks, since nft
   runs every base chain on a hook and a drop of VRRP in another is final.
7. **Pins equal the Pi's.** A different AdGuard answers differently and a
   different Unbound validates differently, and neither is visible until the
   day this host takes over. *Enforced from the gateway*: its `validate.sh`
   compares the AdGuard and Unbound pins, requires `gateway.conf`,
   `dns-health.sh` and `lib.sh` to be byte-identical, `render.sh` identical
   apart from `VARS` and `is_secret()`, and the keepalived templates to agree
   on `vrrp_version`, VRID, `advert_int`, the VIP and every probe but the
   `adguard` target and weight. It also fails a checkout that does not publish
   its sync URL's port on `STANDBY_LAN_IP`, grant it from `PI_LAN_IP` in
   `standby.nft.tmpl`, and give it to AdGuard as `port_https` in
   `adguard-setup.sh`. Its sync also fails on `Versions do not match`.
8. **A read-only replica for the mirrored settings: edit on the Pi.** §4 says
   which. The sync replaces the DNS server settings and user rules wholesale
   and deletes rewrites and allowlists that exist only here. *Enforced by* the
   gateway's `standby-sync.sh`, which refuses to push over a section it reads
   back when that section differs both from its last push and from the Pi (an
   edit made here) unless `FORCE=1`. It reads back only part of what it pushes
   (§4). An edit here to the rest is overwritten without warning. Also by
   `adguard-setup.sh`, which writes mirrored values only in the run that
   completes the wizard or while no `*.${DOMAIN}` rewrite exists, and by port
   3443, which only the Pi host and its `gw_dns` containers can reach (§5).
9. **IPv4 only.** *Enforced by* `host-prep.sh` (`disable_ipv6` on all and
   default), `12-lan.network` (`LinkLocalAddressing=no`, `IPv6AcceptRA=no`),
   `gateway.conf` (`do-ip6: no`), `standby.nft`'s policy drop, which grants
   nothing over IPv6, and `validate.sh`, which fails any non-IPv4 address.
10. **`.env` is never committed.** It holds this AdGuard's password (the
    credential the gateway's sync sends every 15 minutes, inside TLS) and
    `ALERT_URL` and `HEARTBEAT_URL`, whose ntfy topic and check UUID are
    themselves credentials. `tls/`, where `adguard-setup.sh` writes the
    certificate the Pi pins, is per host and kept out too. It holds no key.
    *Enforced by* `.gitignore`. It is mode 600, as the env step creates it,
    and `make validate` fails any wider mode, which lets every local account
    read it, `keepalived_script` included.

---

## 4. Who owns each AdGuard setting

| Setting | Owner | How it gets here |
|---|---|---|
| DNS server settings (upstream `172.28.1.53:53`, bootstrap, cache, `cache_ttl_min 0`, `cache_optimistic` off, rate limit with `ratelimit_subnet_len_ipv4 32`, blocking mode, DNSSEC), rewrites, user rules, allowlists, clients, blocked services, access lists, general settings, the filtering switch and the list update interval | **Pi** | Pushed by `gateway-standby-sync.timer` every 15 minutes. `adguard-setup.sh` seeds the Pi's values for the few this host needs before the first push, then only reports differences |
| Blocklists (`config/static/adguard/filters.tsv`, with `filter_1` disabled), query log (6 hours), statistics (24 hours), both ignoring the two probe names | **Standby** | `adguard-setup.sh`, on every run. The sync's `FEATURES_FILTERS_BLACKLIST`, `FEATURES_QUERY_LOG_CONFIG` and `FEATURES_STATS_CONFIG` are `false` |
| AdGuard's TLS: HTTPS on 3443 for the sync, with a certificate made here | **Standby** | `adguard-setup.sh`, on every run (§5). The sync's `FEATURES_TLS_CONFIG` is `false`, so the Pi's TLS settings never come here. Only the certificate's public half goes the other way, by hand |
| DHCP | nobody | Not mirrored and not used |

Two consequences follow. The lean lists refresh at the Pi's interval, because
the interval rides with the filtering switch. And every filtering write
rebuilds AdGuard's filter engines (§5), so a change to the Pi's user rules or
allowlists costs this host a rebuild within 15 minutes.

The gateway's divergence guard does not read back everything the sync pushes. It
refuses to push over an edit made here to what it does read: the rewrites and
their switch, custom rules, allowlists, the filtering switch and update
interval, client names and IDs, blocked-service IDs, access lists, and thirteen
DNS settings (the upstreams and their mode, bootstrap, the rate limit and its
IPv4 prefix, the cache size and TTL bounds, optimistic caching, the blocking
mode, DNSSEC, the protection switch and EDNS client subnet). An edit here to
anything else it mirrors (a client's other settings, the blocked-services
schedule, the remaining DNS settings, parental control, safe browsing, safe
search) is overwritten at the next push without warning.

Of the settings this host owns, the guard compares only the blocklists. Each
push records their URLs and enabled flags, `filter_1` included, and the next
sync refuses when they have changed: a list added, removed, enabled or
disabled, here or through `filters.tsv` and `adguard-setup.sh`. The push never
touches them, so `FORCE=1` on the Pi does not revert the change. It records
the new set as the baseline, and adding a list therefore takes one
`make standby-sync FORCE=1` there. `smoke.sh` here fails any enabled list
`filters.tsv` does not name. The query-log and statistics settings are
compared by no sync. `smoke.sh` checks the query log's retention and that both
ignore the two probe names.

---

## 5. Decisions already made: do not silently revert

Each decision, why it stands and what a naive change would break is now
[docs/decisions.md](docs/decisions.md), one row each, under this number, so a
reference to §5 reads there. Before changing a component, search that page for
its name and read every row that names it: a change to behaviour a row describes
updates that row in the same commit.

---

## 6. Conventions

The gateway's [AGENTS.md §6](../gateway/AGENTS.md#6-conventions) applies here
unchanged. A check must be able to fail, and one that could not run says so and
never counts as a pass. A diagram is drawn from real names, with no hard-coded
colours, and never blurs enforced into advertised. Third-party options are
verified against the pinned version's own source. Comments convey intent, not
narration. Prose is in Australian English, secrets come from `.env` only, and
optional features are guarded rather than commented out.

What is particular to this directory:

- **Naming**: containers `sb-*`, networks and volumes `sb_*`, units
  `standby-*`, the table `inet standby`, the project `standby`. The word
  is *standby*, never *backup*, in code and prose.
- **Four files are the gateway's**, and are copied from it, never edited here:
  `config/static/unbound/gateway.conf`, `config/static/keepalived/dns-health.sh`,
  `scripts/lib.sh`, and `scripts/render.sh` outside `VARS` and `is_secret()`.
  That includes `render.sh`'s header, which names the gateway's callers and its
  default trees on purpose. Every caller here names its trees explicitly.
- **`scripts/setup.sh` owns the install order.** A new script under `scripts/`
  is either referenced there as `scripts/<name>.sh` or listed in
  `validate.sh`'s `outside` array, and is executable.
- **systemd units** are written from heredocs with letters-only delimiters,
  which `validate.sh`'s `OnFailure=` scan relies on. `${ONFAILURE}` goes in
  `[Unit]`, `${CLEARCOUNT}` in `[Service]`, and every `Type=oneshot` has a
  finite `TimeoutStartSec=`.
- **Python heredocs pass by keyword what Python 3.13 deprecates by
  position** (`re.split`'s `maxsplit`, `re.sub`'s `count`): trixie ships 3.13,
  and a heredoc whose stderr `validate.sh` reads as a FAIL turns any warning
  into one. One did, and stopped `make validate`, `make up` and `setup.sh` on
  every 3.13 host until 2026-10-16. Since then every heredoc compiles under
  3.11 and 3.13 with warnings as errors, and those `validate.sh`, `smoke.sh`
  and `setup.sh` run raise no DeprecationWarning under either.
- **Versions checked against**, for this host: keepalived 2.3.3 (Debian trixie),
  AdGuard Home v1.0.0, Unbound 1.26.2, systemd 257, NetworkManager 1.52.1,
  Python 3.13 (trixie's, which runs every script's Python) and 3.11, and
  OpenSSL 3.5.7 (trixie's, which makes the certificate). On the gateway's side
  they are adguardhome-sync v0.10.1, its `stacks/dns.yaml` pin, whose go.mod
  requires Go 1.27.4, and Python 3.11 and 3.13, which pin the certificate.
  Off-site it is healthchecks v4.4 (`hc/api`, `hc/settings.py`), whose `/log`,
  `/fail`, POST handling and endpoint suffixes `heartbeat.sh` and `validate.sh`
  rely on.

### Workflow for any change

```bash
make validate               # variables, addresses, renders, stacks, nftables, keepalived
sudo ./scripts/validate.sh  # on the Zero: adds nft -c and keepalived --config-test
make smoke                  # on the Zero, after the change is live
```

Then, in the gateway directory beside this one, run
`STANDBY_REPO=../standby make validate`: parity with the
gateway is checked only there, and only while the gateway's failover is on.
A run that finds no checkout at `STANDBY_REPO` only notes that it did not
check, which fails nothing. From any clone, whatever its `.env`,
`tests/validate.sh gateway-failover` checks it with the test values. Firewall
changes go through `make firewall`, which auto-reverts after 120 seconds
unless confirmed. Never apply nftables to this host by any other route.

---

## 7. Known gaps

The known gaps, open and closed, are now [docs/gaps.md](docs/gaps.md), numbered
as they were, so a reference to an item of §7 reads there. Read the open ones
before changing what they name.

---

## 8. Failure modes worth knowing

The failure modes, each a symptom and its likely cause, are now
[docs/failure-modes.md](docs/failure-modes.md), so a reference to §8 reads
there. Read it when something fails that this page does not explain.

---

## 9. Deployment target

- **`/opt/selfhost/standby`** on the Raspberry Pi Zero 2 W, owned by the user who runs
  `setup.sh`. The stacks are root's Podman's, so the steps that touch them ask
  sudo for root, as each script says.
- The units `schedule.sh` writes (`standby-watch.*`, `standby-smoke.*`,
  `standby-heartbeat.*`, `standby-alert@.service`) name the checkout by absolute path. keepalived runs
  copies under `/etc/keepalived`, and `/etc/nftables.conf` is a copy of the
  rendered table. Moving the checkout means re-running `schedule.sh`, not
  editing units. A template change means re-running `make failover` or
  `make firewall`.
- Outside the checkout the scripts also own Podman's settings,
  `/etc/containers/containers.conf.d/50-selfhost.conf`, the units in
  `/etc/containers/systemd/standby/` and their environment in
  `/etc/selfhost-standby/env/`, `/etc/sysctl.d/99-standby.conf`, the edits
  to `/boot/firmware/cmdline.txt` and `config.txt` (with dated `.bak` copies
  beside them), `/etc/resolv.conf`,
  `/etc/NetworkManager/conf.d/90-standby-*.conf`,
  `/etc/cloud/cloud.cfg.d/99-standby-network.cfg`,
  `/etc/systemd/network/12-lan.network`, the `60-standby.conf` drop-ins for
  `nftables`, `keepalived`, timesyncd and journald,
  `/etc/systemd/resolved.conf.d/99-standby.conf` where resolved is installed,
  `/var/lib/standby-alert/` and `/var/lib/standby-heartbeat/`.
- **The gateway**, gateway/ on the Pi 4, holds the other half: its
  keepalived at 150 with the handover flag, the sync and `STANDBY_ADGUARD_*`,
  the parity check, and the runbook.
- **The router** holds what no script here can set: the `STANDBY_LAN_IP`
  reservation, `STANDBY_LAN_IP` and `DNS_VIP` outside the DHCP pool, the DHCP
  DNS server set to `DNS_VIP` alone, and no ARP defence or IP-MAC binding on
  `DNS_VIP`. The gateway's docs/05-router.md is the procedure.

Physical prerequisite: the Zero's switch port is on the Pi 4's LAN segment,
untagged, not VLAN 20. VRRP adverts at TTL 255 and gratuitous ARP for
`DNS_VIP` do not cross a router, and there is no software substitute.
