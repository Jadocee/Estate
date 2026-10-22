# AGENTS.md

Briefing for any LLM or engineer picking up the standby resolver. Read this,
and the gateway's
[AGENTS.md](https://github.com/Jadocee/selfhost-gateway/blob/HEAD/AGENTS.md),
before changing anything. It records not just what exists but **why**, so that decisions
already argued through are not silently reverted by a later agent optimising
for something else — memory, convenience, or symmetry with the gateway.

The runbook — mechanism, timings, handover, acceptance drills, split-brain and
the pin-bump order — is the gateway's
[docs/07-standby.md](https://github.com/Jadocee/selfhost-gateway/blob/HEAD/docs/07-standby.md).
It is not repeated here.

---

## 1. The goal

A Raspberry Pi Zero 2 W that keeps the LAN's DNS and ad-blocking running when
the gateway's Pi 4 cannot: off, rebooting, crashed, being restored, or handed
over for maintenance. It answers `DNS_VIP` — the one resolver address the
router's DHCP advertises — only while keepalived has moved that address here,
and gives it back when the Pi recovers. Nothing else moves: Traefik, Authentik,
CrowdSec, WireGuard, Squid and the DMZ stay on the Pi.

The objective is the gateway's — default-deny at every layer, each exception
written down — plus one of its own: **ready without being trusted.** The
standby holds no credential of the Pi's, is configured from the Pi, and while
it serves it answers as the Pi would, with fewer blocklists.

### Definition of done

- [x] AdGuard Home and Unbound at the gateway's pins, with the gateway's Unbound
      configuration and split-horizon rewrite
- [x] A blocklist set that fits 512 MB, and a memory limit that is enforced
- [x] keepalived taking `DNS_VIP` only when the Pi cannot hold it, with probes
      byte-identical to the Pi's
- [x] A default-drop firewall in its own table, never touching Docker's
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
   ├─ Pi 4       192.168.0.2   priority 150, preempt_delay 30   selfhost-gateway
   └─ Zero 2 W   192.168.0.3   priority 100                     this repository
        │
        ├── nftables ─ table inet standby    default-drop input and forward
        ├── keepalived + /etc/keepalived/dns-health.sh (adguard, unbound, clock)
        ├── sb-adguardhome  :53 on STANDBY_LAN_IP and DNS_VIP, :3000 and :3443 on STANDBY_LAN_IP
        │     └──► sb-unbound 172.28.1.53 (sb_dns) ──► root servers
        ├── standby-watch.timer, standby-smoke.timer ──► standby-alert@.service ──► ALERT_URL
        └── standby-heartbeat.timer ──► HEARTBEAT_URL, a healthchecks check off-site
```

| Network | Purpose | Internal |
|---|---|---|
| `sb_dns` | AdGuard ↔ Unbound; 172.28.1.0/24, bridge `sb-dns` — the gateway's `gw_dns` subnet, so `172.28.1.53` means Unbound on both hosts | no: Unbound recurses and AdGuard downloads its lists |

Priorities are weights, never FAULT: a lone node always keeps `DNS_VIP`, so a
probe that misfires cannot take the LAN's DNS away when there is nowhere to
move it.

| | Pi 4 | Standby |
|---|---|---|
| Base priority | 150 | 100 |
| `adguard` probe failing | −120 | −90 |
| `unbound` probe failing | −60 | −60 |
| `clock` probe failing | −60 | −60 |
| `make handover` (track file) | −100 | — |

A healthy Pi beats any standby. A Pi whose Unbound or clock fails (90) loses
to a healthy standby (100); a Pi whose AdGuard fails (30) loses even to a
standby whose Unbound fails (40); a fault both share, such as the clock, keeps
the Pi ahead (90 against 40). Every probe answers without the WAN, so a WAN
outage never moves `DNS_VIP`.

Four things live outside Docker because they must: the nftables table,
keepalived and its probe script, the static address under systemd-networkd,
and the timers. Each is installed by a script in `scripts/`, never by hand.

The other half lives in selfhost-gateway: the Pi's keepalived and its handover
flag, `gateway-standby-sync.timer` and `scripts/standby-sync.sh`, the gateway
firewall's VRRP accept and the drops that make `PI_LAN_IP` mean something here,
and the parity check in its `validate.sh`.

---

## 3. Invariants — do not break these

1. **Never serves DHCP.** The router does, and two DHCP servers on one subnet
   answer first-response. *Enforced by* `standby.nft`: `input` admits only
   VRRP, SSH, a few ICMP types and replies, so no host daemon hears a
   DISCOVER, and `forward` admits nothing from the LAN but ports 53 and 3443
   to `sb-dns`; `sb-adguardhome` sits on a bridge, where LAN broadcasts never
   reach it; and the gateway's sync sets `FEATURES_DHCP_SERVER_CONFIG` and
   `FEATURES_DHCP_STATIC_LEASES` to `false`, which its `validate.sh` asserts.
2. **Never forwards to the Pi's AdGuard.** It answers clients directly, so each
   keeps its own address in the query log, its own `/32` rate limit and its
   own client settings, and the standby does not fail with the Pi it stands in
   for. *Enforced by* the upstream `172.28.1.53:53`, which `smoke.sh` fails
   otherwise; `standby.nft`'s forward drop on container traffic to private
   ranges other than `ROUTER_IP:53`, which would drop an upstream at
   `PI_LAN_IP`; and `userland-proxy: false` in `daemon.json`, with
   `smoke.sh` failing on a `docker-proxy` listening on :53.
3. **The rewrite answers `PI_LAN_IP`.** `*.${DOMAIN}` resolves to the Pi,
   whichever node answers: the services behind those names live there, and
   this host serves none of them. *Enforced by* `adguard-setup.sh`, which seeds
   it and fails without it; the gateway's sync, which mirrors it and holds the
   push while the Pi lacks it; keepalived's `adguard` probe, which expects
   `PI_LAN_IP` for `vrrp-probe.${DOMAIN}` and costs this node 90 otherwise; and
   `smoke.sh` on both hosts.
4. **Never holds the Pi's credentials.** `.env` holds this AdGuard's own
   account and this host's own `ALERT_URL` and `HEARTBEAT_URL`, nothing of the
   gateway's. The sync runs on the Pi and pushes, so the Pi's
   `ADGUARD_PASSWORD` never leaves it.
   *Enforced by* the direction of the sync; `.env.example`, which has no
   variable for any gateway credential; and the gateway's `validate.sh`, which
   fails `STANDBY_ADGUARD_PASSWORD` equal to `ADGUARD_PASSWORD`, and its
   `standby-sync.sh`, which refuses to push in that case. The gateway also
   drops, from `STANDBY_LAN_IP`, SSH and wg-easy's UI on the Pi and everything
   behind its Traefik (ports 80 and 443 after DNAT, so wg-easy's UI through its
   route too): the standby is not an administrator there. So this host's
   `ALERT_URL` and `HEARTBEAT_URL` must not be services the gateway
   publishes; `validate.sh` fails a `HEARTBEAT_URL` whose host is under
   `DOMAIN` or on `LAN_SUBNET`.
5. **Never `nft flush ruleset`.** Docker owns the `ip` filter, nat and raw
   tables here, written through iptables-nft, and rewrites them only when it
   restarts; a flush stops every published port and all container egress.
   *Enforced by* `standby.nft`'s `table` / `delete table inet standby` idiom;
   `firewall-setup.sh`, which snapshots and reverts only that table, persists
   only that table to `/etc/nftables.conf`, and gives `nftables.service` an
   `ExecStop=` that deletes only that table; and `validate.sh`, which fails a
   `flush ruleset` or any other table in `standby.nft`, and any command on
   another table's rules, chains, sets, maps or elements: at boot, before
   Docker has made its tables, nft refuses the whole file for it and leaves no
   `table inet standby` at all.
6. **A published port is filtered in `forward`, on `ct status dnat`.** Docker
   DNATs it in prerouting, so it never reaches `input`, and a `forward` rule on
   `ip daddr DNS_VIP` or `STANDBY_LAN_IP` never matches. This is the gateway's
   invariant 11, and the same trap. *Enforced by* `validate.sh`: a `ct status
   dnat` accept for port 53, every such grant scoped `iifname LAN_IF`, port 3443
   only from `PI_LAN_IP`, no accept for port 3000 at all, and no `forward`
   accept naming either address. It judges the rendered file a statement at a
   time, as nft reads it: a rule joined to another by `;`, or laid over several
   lines, is judged whole, and a file it cannot read so — a command outside the
   table's block, an include, a variable — fails as unverified. For 3000 and
   3443 it reads ports as nft does (hex, octal, ranges, sets, service names,
   `!=`), an accept with no port test as admitting both, and a verdict map as
   one rule per `accept` entry (a named map as admitting both). A `jump` or
   `goto` in `forward` fails: the check does not follow it into another chain.
   Nor does it follow one, or a verdict map, in `input`, where VRRP and the
   Pi's SSH are judged, so those fail too; and the chains named `input` and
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
8. **A read-only replica for the mirrored settings — edit on the Pi.** §4 says
   which. The sync replaces the DNS server settings and user rules wholesale
   and deletes rewrites and allowlists that exist only here. *Enforced by* the
   gateway's `standby-sync.sh`, which refuses to push over a section it reads
   back when that section differs both from its last push and from the Pi — an
   edit made here — unless `FORCE=1`. It reads back only part of what it pushes
   (§4); an edit here to the rest is overwritten without warning. Also by
   `adguard-setup.sh`, which writes mirrored values only in the run that
   completes the wizard or while no `*.${DOMAIN}` rewrite exists; and by port
   3443, which only the Pi host and its `gw_dns` containers can reach (§5).
9. **IPv4 only.** *Enforced by* `host-prep.sh` (`disable_ipv6` on all and
   default), `12-lan.network` (`LinkLocalAddressing=no`, `IPv6AcceptRA=no`),
   `gateway.conf` (`do-ip6: no`), `standby.nft`'s policy drop, which grants
   nothing over IPv6, and `validate.sh`, which fails any non-IPv4 address.
10. **`.env` is never committed.** It holds this AdGuard's password — the
    credential the gateway's sync sends every 15 minutes, inside TLS — and
    `ALERT_URL` and `HEARTBEAT_URL`, whose ntfy topic and check UUID are
    themselves credentials. `tls/`, where `adguard-setup.sh` writes the
    certificate the Pi pins, is per host and kept out too; it holds no key.
    *Enforced by* `.gitignore`. It is mode 600, as the env step creates it,
    and `make validate` fails any wider mode, which lets every local account
    read it, `keepalived_script` included.

---

## 4. Who owns each AdGuard setting

| Setting | Owner | How it gets here |
|---|---|---|
| DNS server settings (upstream `172.28.1.53:53`, bootstrap, cache, `cache_ttl_min 0`, `cache_optimistic` off, rate limit with `ratelimit_subnet_len_ipv4 32`, blocking mode, DNSSEC), rewrites, user rules, allowlists, clients, blocked services, access lists, general settings, the filtering switch and the list update interval | **Pi** | Pushed by `gateway-standby-sync.timer` every 15 minutes. `adguard-setup.sh` seeds the Pi's values for the few this host needs before the first push, then only reports differences |
| Blocklists (`config/static/adguard/filters.tsv`, with `filter_1` disabled), query log (6 hours), statistics (24 hours), both ignoring the two probe names | **Standby** | `adguard-setup.sh`, on every run. The sync's `FEATURES_FILTERS_BLACKLIST`, `FEATURES_QUERY_LOG_CONFIG` and `FEATURES_STATS_CONFIG` are `false` |
| AdGuard's TLS: HTTPS on 3443 for the sync, with a certificate made here | **Standby** | `adguard-setup.sh`, on every run (§5). The sync's `FEATURES_TLS_CONFIG` is `false`, so the Pi's TLS settings never come here; only the certificate's public half goes the other way, by hand |
| DHCP | nobody | Not mirrored and not used |

Two consequences follow. The lean lists refresh at the Pi's interval, because
the interval rides with the filtering switch. And every filtering write
rebuilds AdGuard's filter engines (§5), so a change to the Pi's user rules or
allowlists costs this host a rebuild within 15 minutes.

The gateway's divergence guard does not read back everything the sync pushes.
It refuses to push over an edit made here to what it does read: the rewrites
and their switch, custom rules, allowlists, the filtering switch and update
interval, client names and IDs, blocked-service IDs, access lists, and
thirteen DNS settings — the upstreams and their mode, bootstrap, the rate limit
and its IPv4 prefix, the cache size and TTL bounds, optimistic caching, the
blocking mode, DNSSEC, the protection switch and EDNS client subnet. An edit
here to anything else it mirrors — a client's other settings, the
blocked-services schedule, the remaining DNS settings, parental control, safe
browsing, safe search — is overwritten at the next push without warning.

Of the settings this host owns, the guard compares only the blocklists. Each
push records their URLs and enabled flags, `filter_1` included, and the next
sync refuses when they have changed: a list added, removed, enabled or
disabled, here or through `filters.tsv` and `adguard-setup.sh`. The push never
touches them, so `FORCE=1` on the Pi does not revert the change; it records
the new set as the baseline, and adding a list therefore takes one
`make standby-sync FORCE=1` there. `smoke.sh` here fails any enabled list
`filters.tsv` does not name. The query-log and statistics settings are
compared by no sync; `smoke.sh` checks the query log's retention and that both
ignore the two probe names.

---

## 5. Decisions already made — do not silently revert

| Decision | Rationale | What a naive change would break |
|---|---|---|
| **Firewall before the stack**, the reverse of the gateway's install order | AdGuard v0.107.79 registers its install handlers only on first run, and `/control/install/configure` carries no authentication (`internal/home/web.go:286-293`, `controlinstall.go:671-686`): whoever posts first creates the administrator and chooses the upstream. The gateway never publishes AdGuard's admin API; this host must, for the sync. So `table inet standby`, which forwards nothing to port 3000, and 3443 from `PI_LAN_IP` alone, is loaded before AdGuard first listens, and the `adguard` step completes the wizard straight after the stack starts. Every way of starting the stack checks the table first: `setup.sh`'s `stack` step (through `sudo`, so `--only stack` and `--from stack` cannot skip it) and the Makefile's `FIREWALL_GUARD` on `up`, `restart` and `update`, which runs `nft` as root or through `sudo -n` and refuses when it cannot look. `FORCE=1` overrides the Makefile's. `adguard-setup.sh`'s recovery message, for a wizard someone else claimed, puts `make firewall` before the fresh start | Restoring the gateway's order "for consistency" publishes an unauthenticated wizard on `STANDBY_LAN_IP:3000` to the whole LAN until the operator reaches the next step. Docker's own chains accept published ports; nothing else stands in the way. Dropping the guard reopens that window whenever `make up` meets a fresh volume, the recovery above included |
| The setup wizard is **automated, from the host** | The gateway's §5 (the row on configuring AdGuard through the API) once recorded the wizard as "a browser step nothing here can automate"; it now keeps the Pi's wizard manual by choice. At v0.107.79 it is one POST that exists only until the first account is made. `adguard-setup.sh` posts it from this host to `STANDBY_LAN_IP:3000` — host-originated traffic takes Docker's OUTPUT DNAT and never meets `forward` — with the account from `.env`, because the gateway's `.env` needs the same pair as `STANDBY_ADGUARD_*` before the account exists. It then proves the wizard closed (`get_addresses` no longer answers 200), and `smoke.sh` asks the same question daily without credentials | Completing it by hand through `ssh -L` works, but leaves the window open until someone does. An account made in the UI with any password but `.env`'s fails every sync until both sides agree. Opening port 3000 to `ADMIN_SUBNET` "so the wizard can be done in a browser" is the API row below |
| **AdGuard's healthcheck fetches `/login.html`**, not `/control/status` | Once `adguard-setup.sh` has made the account, `/control/status` answers an unauthenticated request with 401, so a healthcheck on it passes only before setup and leaves `sb-adguardhome` unhealthy for good after it. The login page needs no login and answers 200 both before setup, through the redirect to the wizard, and after (checked with `docker exec` on v0.107.79). The gateway's `stacks/dns.yaml` had the same check, and the same fault, from before the standby existed; it now fetches the same page | Returning to `/control/status`, or another authenticated API path, "because it proves more" makes the container unhealthy from the first setup on, so every `make smoke` fails and the daily smoke alerts from its second day |
| AdGuard's work volume is **0700 and mounted `nocopy`**, as on the gateway (decided 2026-10-16) | AdGuard v0.107.79 checks its work directory at every start and warns unless it is 0700 (`internal/permcheck/security_unix.go`), but tightens it only while migrating a configuration file whose mode is not 0600 (`migrate_unix.go:18-33`), and it writes its own at 0600, so this host warned at every start, indefinitely. The image's `/opt/adguardhome/work` is 0755 and owned by `nobody`. `host-prep.sh` makes `sb_adguard_work` 0700, and `compose.yaml` mounts it `nocopy`, because Docker copies an image directory's mode and ownership onto an empty named volume at its first mount, over what the host set (moby docker-v29.8.1, `daemon/container/container_unix.go`, `copyExistingContents`). The image names no user, so AdGuard runs as root and the root-owned directory stays writable. Observed on 2026-10-16 with the image's own v0.107.79 binary: the warning at every start at 0755, fresh and configured, and none at 0700. Run on 2026-10-17 under Docker 29.8.2 and Compose 5.6.0, from this `compose.yaml` under a test override (its published ports taken off, its container, networks and volumes renamed) on a fresh volume given, by hand, the `chmod 0700` that `host-prep.sh` applies: the directory stayed 0700 and root's through the first start, the wizard and a restart, and AdGuard logged no permissions warning at either start. Without `nocopy`, with the `chmod` or without it, the first start left the directory 0755 and owned by 65534, the image's, and AdGuard warned at both starts; with `nocopy` and no `chmod` it stayed at the 0755 `docker volume create` gives it, and AdGuard warned at both | Dropping `nocopy` brings the warning back on every fresh volume, and dropping the `chmod` on every volume; `make validate` fails either. A volume recreated with a bare `docker volume create` misses the `chmod`, which is why `adguard-setup.sh`'s recovery message and §8 recreate it through `host-prep.sh` |
| **Lean blocklists, owned here**: HaGeZi Pro mini (74,990 rules), TIF mini (227,685) and the DoH/VPN/Tor/Proxy Bypass list (16,300) — 318,975 rules in the builds of 16 October 2026 — with AdGuard's default `filter_1` (183,103) disabled; **`smoke.sh` fails above 380,000 rules** (decided 2026-10-16) | AdGuard v0.107.79 builds a new filter engine beside the old one at every list refresh and every filtering write, and frees the old one only after the swap (`internal/filtering/filtering.go` L748-L777). AdGuardHome PR #8498 (unmerged, absent from v0.107.79) measured a 2.10 M-rule HaGeZi list at 273 MiB of steady heap and 854 MiB at a changed rebuild; issue #8491 records that list's update taking AdGuard v0.107.78 from 436,528 kB to 888,148 kB resident and into an OOM kill on a 1 GB router. HaGeZi's full TIF, which the Pi carries, was 2,291,474 rules on 25 September 2026, which scales to about 298 MiB steady and 930 MiB at the peak, and HaGeZi's README says it needs "at least 2 GB RAM". The Zero's budget, inferred: 420–450 MiB after the firmware's reservation, less 50–70 for the OS, 60–90 for dockerd and containerd, 30–45 for Unbound with full caches, about 5 for keepalived and a 50 MiB `MemAvailable` floor, which leaves AdGuard 160–250 MiB at its peak. The same three lists held 275,896 rules on 25 September, at about 130 bytes per rule an estimated 69 MiB RSS steady, 115 MiB at a rebuild with `GOGC=20` and 154 MiB at a concurrent one; `filter_1` alone would add about 50 MiB to the rebuild. Scaled in proportion to the rules, which if anything overstates them, the 16 October set comes to 80, 133 and 178 MiB. The lists move daily and not only upwards: from 271,419 to 323,684 rules between 25 September and 16 October (HaGeZi's README at 26 commits in that span), TIF mini swinging by 20,000 within days, and Pro mini rising from 59,217 to 74,990 while HaGeZi added a top-sites source to it. The budget was 320,000, sized on the September builds with 16% headroom, and every build from 8 to 14 October but one stood above it. The lists refresh at the Pi's interval (§4), so any standby running then, however old its build, would have reached those counts and failed its daily smoke, and paged, on list growth alone: inferred from HaGeZi's README history, as no standby was running. It is now 380,000, where the same scaling gives 158 MiB at a rebuild, inside the low end of AdGuard's 160–250, and 212 MiB at a concurrent one, inside the high end and the 300 MB limit: 19% above the 16 October set and 17% above the highest build seen. `smoke.sh`'s check, fed crafted counts, passes 380,000 and fails 380,001, allowlists included. No smaller set fits better: TIF has no tier below mini, and the bypass list is 16,300 rules. Pro mini with TIF mini is HaGeZi's own low-memory recipe; the bypass list is in no HaGeZi tier. Sources: HaGeZi's README at commits e7323f4 (25 September) and 610042c (16 October) and the list headers, fetched 2026-10-16; PR #8498; issue #8491. The figures are estimates from the PR's multipliers, not measurements on a Zero: the drill in the gateway's docs/07-standby.md (§11, drill 8) records `MemAvailable` during a forced refresh | Mirroring the Pi's lists — `FEATURES_FILTERS_BLACKLIST` on the gateway, or adguardhome-sync's README variable names (`…_FEATURES_FILTERS_FEATURES_…`), which the program never reads and whose `REPLICA1_FEATURES_` prefix switches every replica feature on — sends millions of rules to a 512 MB board, and the first rebuild kills the resolver while it serves the LAN. More lists push the peak past the budget: `smoke.sh` fails above 380,000 rules and `validate.sh` above five lists. Raising the budget again spends the low end of AdGuard's share on an ordinary rebuild; lowering it toward the lists' own size pages on their ordinary swings. Re-enabling `filter_1` spends the headroom a concurrent rebuild needs |
| **`GOGC=20`, `mem_limit` = `memswap_limit` = 300m, the memory cgroup**, and `OOMScoreAdjust=-900` for keepalived | PR #8498 measured the rebuild peak at `GOGC=20` at about 0.68 of the default's (597 against 878 MiB on one CPU for the same list), for some CPU during the rebuild. The limit turns a runaway into an OOM kill of `sb-adguardhome`, which Docker restarts, rather than the kernel choosing keepalived or sshd; swap equal to memory means none, because an AdGuard pushed into zram slows until its probe times out and costs the node its priority later and less clearly than a restart. Raspberry Pi OS is reported to boot with the memory controller off (inferred from pi-gen#917, not observed here), and Docker then ignores both limits, so `host-prep.sh` adds `cgroup_enable=memory cgroup_memory=1` to `cmdline.txt` and `smoke.sh` fails until the controller is active. keepalived's drop-in keeps the process bidding for `DNS_VIP` away from the OOM killer | Removing `GOGC` returns the peak to about one and a half times this one. Raising or dropping `memswap_limit` lets AdGuard swap into zram. Dropping the `cmdline.txt` edit, or never rebooting after it, leaves `compose.yaml` stating a limit that nothing enforces — the gateway's §6 failure exactly. Raising `mem_limit` to fit more lists spends memory the rest of the host needs |
| **Unbound: the gateway's file, included, then resized** | `gateway.conf` is the gateway's `unbound.conf`, byte for byte — hardening, DNSSEC, `do-ip6: no` and the TTL-0 `alive.gw-health` record the `unbound` probe asks for — and the gateway's `validate.sh` compares the two. `unbound.conf` includes it, then sets `num-threads 1`, the four slab counts to 1, `msg-cache-size 8m`, `rrset-cache-size 16m` and `so-rcvbuf 0`. At 1.26.2, as at 1.26.1, `include:` reads the file as though its text stood in place, and each option overridden takes a single value that the parser overwrites at every assignment (`util/configparser.y`), so the later one wins. The image's own `unbound-checkconf` passes, and `-o` shows the overrides in effect with every other value the gateway's. The gateway's two threads, four slabs and 32m + 64m caches are sized for a Pi 4. Run again at 1.26.2 on 2026-10-22, beside 1.26.1 (the gateway's AGENTS.md §7j): `unbound-checkconf` passes, `-o` gives the same effective values at both, the daemon answers the `alive.gw-health` record and refuses `version.bind`, and recursion was not run, for want of upstream DNS on the test host. 1.26.2 is the floor while `gateway.conf` sets `unwanted-reply-threshold`: a non-zero threshold opens the cache-poisoning side channel it fixes (CVE-2026-109125) | Editing `gateway.conf` here fails the gateway's parity check, which exists to catch a standby that validates or answers differently. A list option added to the override block — `access-control`, `private-address`, `local-data` — appends to the gateway's rather than replacing it. Copying the file to resize it inline forks it |
| **Unbound by address**, `172.28.1.53`, in the gateway's `gw_dns` subnet | AdGuard resolves an upstream *hostname* through its bootstrap servers, Quad9 by default, never through Docker's DNS, and the sync pushes the Pi's upstream here whole. `172.28.1.53:53` therefore has to be Unbound on both hosts, so `sb_dns` is 172.28.1.0/24 and `sb-unbound` has the same fixed address. keepalived's `unbound` probe asks that address directly | An upstream of `unbound:53`, or another subnet here, leaves the mirrored upstream pointing at nothing, or at a public resolver through the bootstrap. `validate.sh` checks the address and that `host-prep.sh`'s subnet contains it |
| **Weights, never FAULT**, and `adguard` costs **90** here where it costs the Pi 120 | An unweighted script puts a node in FAULT, which releases `DNS_VIP` even when the other node cannot take it: a probe that misfires on both would leave the LAN with no resolver. With weights a lone node always keeps the address. 100 less 120 is below keepalived's floor of 1 and would only be clamped there; at 10, a standby whose AdGuard has failed still sits below a Pi with any single fault (30 at worst) without relying on the clamp. The template carries no `preempt_delay` or `nopreempt`, so it outbids a degraded Pi at once; the Pi's own `preempt_delay 30` decides when it takes the address back | Copying the Pi's −120 "for symmetry" makes the order depend on a clamp. Making any probe unweighted reintroduces a self-inflicted LAN-wide outage. `nopreempt` or a `preempt_delay` here keeps a degraded Pi serving. `validate.sh` here fails the `adguard` weight, `nopreempt` and `preempt_delay`; the gateway's parity check fails an `unbound` or `clock` probe that differs from the Pi's |
| **Static address under systemd-networkd with `KeepConfiguration=static`**; NetworkManager told to leave `LAN_IF` alone; cloud-init's network configuration disabled | `DNS_VIP` is an address keepalived adds, foreign to every network manager. systemd-networkd 257 deletes foreign addresses whenever it configures a link — at start and restart, on `networkctl reconfigure`, and on a reload that changed the link's file — unless `KeepConfiguration=` keeps them; `static` keeps permanent ones, which the VIP is (`src/network/networkd-address.c`, `link_drop_unmanaged_addresses`, at v257.13). NetworkManager, Raspberry Pi OS Lite's default, deletes external addresses on a reapply, on `nmcli con up` and `con down`, and on an administrative link down and up (1.52.1). cloud-init turns the Imager's network configuration into a netplan profile for NetworkManager at every boot. keepalived re-adds a stripped VIP, but through a BACKUP and MASTER flap with a DNS gap of about half a second. `firewall-setup.sh` makes all of it inside its 120-second auto-revert, and waits for `STANDBY_LAN_IP` with an infinite lifetime and the default route via `ROUTER_IP` before loading the ruleset | Leaving NetworkManager on `LAN_IF`, or dropping `KeepConfiguration`, turns every package upgrade that restarts networkd, and every `nmcli` touch on the interface, into a flap while this host serves. Two managers on one interface also fight over the static address itself |
| **Wi-Fi and Bluetooth disabled** (`dtoverlay=disable-wifi`, `disable-bt`, under an explicit `[all]`) | The Imager configures Wi-Fi readily, and a second interface in `LAN_SUBNET` answers ARP for this host's addresses — `DNS_VIP` included — where every firewall grant, scoped `iifname LAN_IF`, admits nothing. Clients whose ARP resolves there lose DNS during a takeover. `smoke.sh` fails unless `LAN_IF` is the only interface in `LAN_SUBNET` and `wlan0` is absent or down | Re-enabling Wi-Fi "as a spare link" brings back a takeover that serves only some clients, and a second path into the host the firewall does not describe |
| **`/etc/resolv.conf` never names the Pi**: `STANDBY_LAN_IP`, then `1.1.1.1` with `timeout:1 attempts:1`; NetworkManager `dns=none` | The standby must not depend on what it stands in for: a Pi that is down, or up and answering badly, must not take this host's own lookups with it. The public line is load-bearing: before the stack exists the host cannot pull the images that would answer, and after a long power cut a stale clock fails Unbound's DNSSEC until NTP catches up. The short timeout keeps it out of normal operation, where it would resolve internal names publicly. NetworkManager rewrites the file at every lease or link event unless told it is not its own. `smoke.sh` fails on `PI_LAN_IP` or `DNS_VIP` in it, or on any first server but `STANDBY_LAN_IP` | Pointing it at `DNS_VIP` "like every other LAN host" hands this host the Pi's faults whenever the Pi holds the address. Dropping the public line leaves nothing that resolves between power-on and the first NTP sync |
| **NTP by address**: timesyncd `FallbackNTP=162.159.200.1 162.159.200.123 216.239.35.0 216.239.35.4` (time.cloudflare.com and time.google.com, resolved 2026-09-26) | The Zero has no real-time clock, and trixie no longer ships fake-hwclock: timesyncd starts from the last time it saved. After a long power-off the clock is behind, Unbound's DNSSEC fails, names stop resolving, and NTP by name would wait on the DNS it is needed to repair. The clock is also keepalived's third probe (−60). Addresses let it recover with no DNS at all | Returning to server names recreates that loop after every long outage — the case the standby exists for. The addresses were resolved on one day and can move: check them when the clock probe fails after a cold start |
| **SSH from `ADMIN_SUBNET`, or jumped through the Pi** | sshd is the one host service offered. `PI_LAN_IP` as a source is shared on the LAN — the Pi itself, every WireGuard peer and every container on the Pi's non-internal bridges are masqueraded to it — so on its own it cannot mean "the Pi". The gateway's `forward` chain drops whatever it would forward to port 22 at `STANDBY_LAN_IP` ("reach the standby's SSH from the Pi itself, not through it") and at `DNS_VIP`, which is this host while it holds it. So a connection from `PI_LAN_IP` here originates on the Pi host: `ssh -J` through the Pi's sshd, which has already authenticated the user, or another process in the Pi's host network namespace, such as wg-easy. That jump names `STANDBY_LAN_IP`, and so does this host's grant (`ip daddr ${STANDBY_LAN_IP}`), so SSH from `PI_LAN_IP` to `DNS_VIP` is refused here too, whatever the gateway forwards. `validate.sh` fails an input accept that admits `PI_LAN_IP` to port 22 at any other destination, reading the port as nft does: `ssh`, a range, a set, a verdict map, or no port test at all | Widening SSH to `LAN_SUBNET` admits every consumer device. Removing the gateway's drop at `STANDBY_LAN_IP` silently turns the `PI_LAN_IP` grant into "every VPN peer and every Pi container", with nothing on this host to show it. Dropping the grant's destination does the same at `DNS_VIP` during every takeover, held off only by the gateway's second drop |
| **AdGuard answers `dns_clients`**: `LAN_SUBNET`, and the gateway's IoT network with it when `IOT_SUBNET` names one | Decided on 2026-10-07 with the gateway's IoT network (its docs/09-iot.md, and its §5 row on `IOT_SUBNET`). The router routes that network's queries to `DNS_VIP` with their sources intact, so while this host holds the address they arrive from outside `LAN_SUBNET`, and until then the DNS grant named the LAN alone: a takeover cut every appliance's DNS. `scripts/dns-clients.sh` derives `DNS_CLIENTS` from the two for both scripts that render `nftables`, `firewall-setup.sh` and `validate.sh`, and refuses an `IOT_SUBNET` that is not plain dotted quads, which nft would load as another range; it is kept out of `lib.sh`, which is byte-identical with the gateway's. `make validate` refuses a range that is not private, is longer than /30, or overlaps `LAN_SUBNET`, `ADMIN_SUBNET` or `sb_dns`; holds every DNS grant to exactly the LAN and the segment; and fails any other script that sets `DNS_CLIENTS`. The router's rules keep the segment from `STANDBY_LAN_IP`, so it reaches this AdGuard at `DNS_VIP` alone | An `IOT_SUBNET` left empty here while the gateway sets it is silent until a takeover: neither host reads the other's `.env`, and the gateway's validate can only check that this checkout takes the range. Admitting the segment anywhere but the DNS grant, `admin_nets` above all, would hand an appliance SSH here |
| **AdGuard's API admitted from `PI_LAN_IP` alone, and only over HTTPS on 3443** — the exception to the gateway never publishing its admin port | The gateway's sync pushes to `https://STANDBY_LAN_IP:3443` with Basic authentication, trusting this host's certificate and nothing else (the next row). The gateway forwards that port only from its `gw-dns` bridge, so `PI_LAN_IP` here is the gateway host — a host-network process such as wg-easy included — or a container on `gw_dns`: the sync, and also `gw-adguardhome` and `gw-unbound`. Never a VPN peer, nor a Traefik or Authentik container. That matters beyond confidentiality: AdGuard v0.107.79 counts failed logins per source address *before* checking credentials and blocks the address for 15 minutes after five (`internal/home/authhttp.go:572-593`, `config.go:465-466`). With every peer masqueraded to `PI_LAN_IP`, any one of them guessing would lock the sync out, indefinitely if repeated. What is left is recorded, not closed: a compromised `gw-unbound`, which parses answers from arbitrary authoritative servers, or `gw-adguardhome` could lock the sync out the same way, or, while this host is being rebuilt, reach the setup wizard before `adguard-setup.sh` does. Port 3000, the same API in plain HTTP, stays published on `STANDBY_LAN_IP` for this host alone — `adguard-setup.sh`, `smoke.sh` and `ssh -L` reach it from here, and the healthcheck from inside the container — and nothing in `forward` admits it, so no credential crosses the LAN in clear. The password is still this host's own and never the gateway's: the gateway holds it in its `.env`. People reach the UI with `ssh -L` from `ADMIN_SUBNET` | Opening port 3443 or 3000 to `ADMIN_SUBNET` or the LAN "to use the UI" publishes the login, and the lockout, to every device there, and invites edits the next sync erases (invariant 8). Admitting 3000 from `PI_LAN_IP` again lets a sync pointed at plain HTTP send the password in clear: the gateway's `validate.sh` refuses an `http://` sync URL and its firewall drops what it would forward to 3000, but this rule is the one that still holds when both are wrong. Relaxing the gateway's `iifname != "gw-dns"` drop does the same from the other side |
| **A self-signed certificate made here, for `STANDBY_LAN_IP` alone, pinned on the gateway**; HTTPS on 3443 with no forced redirect, no DNS-over-TLS, -QUIC or DNSCrypt, and no `server_name` | AdGuard v0.107.79 takes the pair through `/control/tls/configure` as base64 PEM (`internal/home/tls.go`, `unmarshalTLS`), keeps a self-signed certificate with a warning only (`validateCertificate`), and refuses `port_https` equal to its web port (`web.go`, `validatePorts`; observed: "duplicated values: [3000]"), so HTTPS has a port of its own. A 200 from that call is not acceptance: it answers 200 with the status, and keeps the old configuration, when the pair does not load (`handleTLSConfigure`), so `adguard-setup.sh` checks `valid_cert`, `valid_key` and `valid_pair`, then makes a handshake that trusts the served certificate alone. Turning HTTPS on, or moving its port, is sent twice, disabled first: AdGuard starts its HTTPS server on `config.TLS.PortHTTPS` (`web.go` L459-L467), which the configure handler writes only in a deferred call after the restart has begun (`web.go` L778-L782, L846-L848; `config.go` L895-L898), so a single call bound the old port, 443, on 2 of 26 fresh installs while reporting 3443, and the staged pair bound 3443 on 26 of 26 (observed). It makes an ECDSA P-256 key and a two-year certificate with `openssl req -x509`, whose only subject alternative name is `IP:STANDBY_LAN_IP`, with `CA:FALSE` and `serverAuth`; hands both to AdGuard over this host's own connection to its API; and writes only the certificate, to `tls/adguard.crt`. The key exists only in AdGuard's configuration file, in `sb_adguard_conf`, at 0600. A run makes a new pair when there is none, when the certificate names anything else, in its last 30 days, or with `RENEW=1`, and puts drifted settings back with the same certificate (`private_key_saved`). Pinned, it is accepted by Python 3.11, by Python 3.13, whose default context adds `VERIFY_X509_STRICT`, and by Go 1.27, and another certificate for the same address is refused by all three (observed). `force_https` stays off: AdGuard's authentication middleware wraps the redirect (`web.go`, `wrapMux`; `control.go`, `handleHTTPSRedirect`), so a request carrying Basic authentication over HTTP is checked, a failed login counted, and only then redirected, after the password has crossed; and the redirect answers this host's own scripts with 307 (observed). `serve_plain_dns` is always sent as `true`: port 53 is what this host is for. With HTTPS on, AdGuard answers a DDR query, `_dns.resolver.arpa` SVCB, with DNS-over-HTTPS on 3443 (`internal/dnsforward/process.go`, `makeDDRResponse`; observed, where the Pi's AdGuard answers none), and `handle_ddr` is not in its API. A client that tries it during a takeover meets this host's `forward` drop, and the certificate names `STANDBY_LAN_IP`, never `DNS_VIP`, so verified discovery cannot succeed; how each client then falls back to port 53 is not observed | Copying the gateway's wildcard certificate and key here puts the Pi's key for every `*.${DOMAIN}` name on a lesser box: never. A certificate from a public CA, or a CA pinned on the Pi, would admit anything that CA signs for this address. Switching `force_https` on "to be safe" sends the password in clear and then redirects it. Renewing without copying `tls/adguard.crt` to the Pi stops every sync until it is copied, which is loud by design and never a fallback to HTTP. An ED25519 key is refused by AdGuard (`validatePKey`) |
| **`standby-watch.timer`, not keepalived notify scripts**, and an alert after 5–10 minutes | keepalived 2.3.3 forks and execs a notify script, never waits for it, gives it no timeout, and has the kernel signal it when keepalived exits (`PR_SET_PDEATHSIG`, `lib/notify.c:161-247`); it runs as `keepalived_script`, which cannot read the mode-600 `.env` that holds `ALERT_URL`. A notification sent from inside keepalived is lost exactly when keepalived stops, and a failed delivery leaves no trace. `standby-watch.sh` runs as root every five minutes and fails while this host holds `DNS_VIP`, or could not take it (keepalived inactive, in FAULT, or running with a dropped script), or cannot watch it (a `DNS_VIP` that is not a dotted quad, or a `LAN_IF` that is not there). Holding it, it says why. With the Pi's AdGuard silent at `PI_LAN_IP`, the Pi is down, unhealthy or handed over. Its answering shows only that the Pi and its AdGuard are up, since the rewrite needs no Unbound, so the watch then names one of three: "split-brain CONFIRMED", only when iputils `arping -D` sees another host answer ARP for `DNS_VIP`; the Pi's Unbound failing, when `alive.gw-health` asked through the Pi's AdGuard does not answer, which is a correct takeover (the gateway's acceptance drill 1); or else the Pi's clock probe, a handover, or VRRP not reaching the Pi, "split-brain not confirmed". `alert.sh` holds the first failure and reports the second in a row, so a takeover is reported 5–10 minutes after it starts, then hourly while it lasts, and a failed delivery is retried at the next run. A Pi `make restart` or `make update` hands `DNS_VIP` here for a minute or two, is seen by at most one run, and pages nobody | Moving the alert into `notify_master` pages on every Pi maintenance, loses the alert whenever keepalived stops, and cannot read `ALERT_URL`. A threshold of 1 pages on every Pi restart. A longer timer lengthens a real outage's silence. Calling every hold while the Pi answers a split-brain sends the operator after one that does not exist whenever the Pi yields for its Unbound |
| **An off-site heartbeat**, `HEARTBEAT_URL`: a healthchecks.io check of this host's own, pinged every five minutes by `standby-heartbeat.timer` | The gateway's decision D8 (its §5, the off-box heartbeat row), made for both hosts. The watch and `alert.sh` need this host up and online to say anything, so this host off, a power cut and a WAN outage were silence (§7.3). A check outside the house that expects a ping every five minutes, with a grace of ten, turns that silence into a page. `heartbeat.sh` pings only while this host could take DNS over: its AdGuard answers keepalived's rewrite probe on `STANDBY_LAN_IP`, its Unbound answers `alive.gw-health` behind it, and keepalived is active. Holding `DNS_VIP` is this host working, which the watch reports. Otherwise the reasons go to `/fail`, after one run held at `/log`, so a sync that rebuilds the filters pages nobody. The unit fails only when the check could not be told, and `alert.sh` reports the second miss, then hourly. At a minute past every fifth, clear of the watch and of the gateway's sync at :07, :22, :37 and :52 | The gateway's check pinged from here as well would stay up while either host lives and hide the other's silence. A success ping that does not wait for the probes says only that the Zero has power. Failing the unit on a failed probe too pages twice. A check in the house goes down with what it watches, and behind the gateway's Traefik it never hears from here (invariant 4): `validate.sh` fails a host under `DOMAIN` or on `LAN_SUBNET` |
| **`down`, `restart` and `update` refuse while this host holds `DNS_VIP`** | This host is then the LAN's only resolver: stopping or recreating AdGuard is an outage for every DHCP client, at the one time the standby matters. The Makefile reads `DNS_VIP` from `.env` literally, never sourcing it, after dropping a trailing CR or space, and refuses when it cannot tell: a value that is not a dotted quad, or that `ip` cannot look up. `FORCE=1` overrides. `restart` and `update` check the firewall first (the first row) | Removing the guard lets routine work on the standby take out the LAN's DNS while the Pi is down |
| **Docker Engine from a package archive, installed by hand**; the iptables firewall backend through iptables-nft | `host-prep.sh` installs nothing: it prints the commands for Docker's Debian repository and refuses a `dockerd` that no package owns, or one from anywhere but that repository or the Debian and Raspberry Pi archives. Never get.docker.com: a remote script run as root, installing whatever is newest rather than a version anyone chose. `standby.nft` was written against Docker's iptables backend running through iptables-nft, with this host's `forward` chain at `filter - 10`, ahead of Docker's | Piping get.docker.com into a shell is the network-fetched root step the gateway's §5 refuses to take silently. A static binary or a snap leaves an engine no package manager updates. Docker's nftables backend (experimental at 29) or iptables-legacy moves Docker's rules out from under the forward chain, or out of `nft list ruleset` altogether; `host-prep.sh` refuses both |
| **`host-prep.sh` merges four keys into `/etc/docker/daemon.json`**, at the gateway's values, and keeps every other key (decided 2026-10-16) | The four are `userland-proxy: false` (invariant 2), `live-restore`, and `json-file` logs capped at three files of 10m, each set whole: `log-opts` belongs to the log driver, and an option of another driver's would stop Docker starting. Until 2026-10-16 the script wrote the file whole, under a comment calling it the gateway's byte for byte after the gateway's had become a merge, so any other key, such as a `data-root` moved to a USB disk, went at the next run, and Docker restarted on an empty `/var/lib/docker`. It now merges as selfhost-media's and selfhost-personal's do. The result is compared as JSON, not as text, so a file that already says the same in another layout, the one earlier runs wrote included, is left alone and Docker is not restarted, which would take this host's DNS down. A file that is not one JSON object, or names a key twice, is refused with nothing changed; one with a byte order mark is read as Docker reads it (moby docker-v29.8.1 `daemon/config/config.go:528-553`). The gateway owns three more keys (`dns`, `dns-opts`, `ip-forward-no-drop`) and refuses settings it is not built for; here `docker info` checks the firewall backend straight after. Run on 2026-10-16: the script's own block on thirteen files, with `systemctl` stubbed, and `dockerd --validate` 29.8.2 on what it wrote; not on a Zero | Writing the file whole again drops the owner's keys and restarts Docker without them. Comparing as text restarts Docker, and takes the standby's DNS down, whenever the file says the same in another layout |
| **No `check-tags.sh` here** | The pins are the gateway's, by invariant 7. The gateway's `check-tags.sh` already reports registry drift for `adguard/adguardhome` and `klutchell/unbound`, arm64 included, and its `validate.sh` compares both pins with this repository. A second report would be a second source of truth for the same two tags. Pins move here first, then on the Pi, while the Pi holds `DNS_VIP` | A report here invites bumping the standby on its own; the gateway's parity check then fails, and its sync fails on `Versions do not match` every 15 minutes until the Pi follows |
| **Nothing here is backed up**: a dead standby is rebuilt with `setup.sh`, then the gateway's `make standby-sync` | Everything on this host is mirrored, disposable or in this repository. `adguard-setup.sh` recreates the account, the blocklists and the query-log and statistics settings; the query log (6 hours) and statistics are this host's own and not worth keeping. The mirrored settings return with the first sync. The Pi's `last.json` still describes the old standby, but the sync recognises a rebuilt one: exactly what `adguard-setup.sh` seeds — the `*.${DOMAIN}` rewrite to `PI_LAN_IP`, and no custom rules, allowlists, clients, blocked services or access lists — where the last push left more. It notes that the standby looks freshly built, and pushes. A standby that lost only part of its mirrored content is still refused, so a deletion made here is still caught. The first push needs `make standby-sync FORCE=1`, or `sudo rm /var/lib/gateway-standby-sync/last.json` on the Pi, in two cases: the rebuilt standby's blocklists differ from the old one's, because `filters.tsv` changed in between, which the rebuild recognition never waives; or the Pi holds nothing beyond the seeds and has moved a mirrored setting, such as the DNS cache size, from a fresh install's value. The AdGuard account, the one secret the gateway also holds, is in its `.env` as `STANDBY_ADGUARD_*`, which the gateway's backup carries when it is encrypted to `BACKUP_AGE_RECIPIENT`. A rebuild makes a new certificate, so `tls/adguard.crt` goes to the Pi again before that first push, which fails on the old one. Only `ALERT_URL`'s topic and `HEARTBEAT_URL` need writing down elsewhere, or replacing; a rebuild without `HEARTBEAT_URL` leaves its check paging | A backup here means a second backup system, schedule and drill for state the gateway already holds or that expires within hours — and an undrilled backup is a belief, as the gateway's §5 says. Treating every standby that differs from `last.json` as rebuilt would let the push revert a deletion made here without a word |

---

## 6. Conventions

The gateway's
[AGENTS.md §6](https://github.com/Jadocee/selfhost-gateway/blob/HEAD/AGENTS.md#6-conventions)
applies here unchanged: a check must be able to fail, and one that could not run says so
and never counts as a pass; a diagram is drawn from real names, with no
hard-coded colours, and never blurs enforced into advertised; third-party
options are verified against the pinned version's own source; comments convey
intent, not narration; Australian English; secrets come from `.env` only;
optional features are guarded rather than commented out.

What is particular to this repository:

- **Naming**: containers `sb-*`, networks and volumes `sb_*`, units
  `standby-*`, the table `inet standby`, the compose project `standby`. The word
  is *standby*, never *backup*, in code and prose.
- **Four files are the gateway's**, and are copied from it, never edited here:
  `config/static/unbound/gateway.conf`, `config/static/keepalived/dns-health.sh`,
  `scripts/lib.sh`, and `scripts/render.sh` outside `VARS` and `is_secret()`.
  That includes `render.sh`'s header, which names the gateway's callers and its
  default trees on purpose; every caller here names its trees explicitly.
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
- **Versions checked against**, for this host: keepalived 2.3.3 (Debian
  trixie), AdGuard Home v0.107.79, Unbound 1.26.2, systemd 257, NetworkManager
  1.52.1, Python 3.13 (trixie's, which runs every script's Python) and 3.11,
  and OpenSSL 3.5.7 (trixie's, which makes the certificate); on the
  gateway's side, adguardhome-sync v0.9.4, its `stacks/dns.yaml` pin, whose
  go.mod requires Go 1.27.2, and Python 3.11 and 3.13, which pin the
  certificate; off-site, healthchecks v4.4
  (`hc/api`, `hc/settings.py`), whose `/log`, `/fail`, POST handling and
  endpoint suffixes `heartbeat.sh` and `validate.sh` rely on.

### Workflow for any change

```bash
make validate               # variables, addresses, rendering, Compose, nftables, keepalived
sudo ./scripts/validate.sh  # on the Zero: adds nft -c and keepalived --config-test
make smoke                  # on the Zero, after the change is live
```

Then, in the gateway checkout beside this one, run
`STANDBY_REPO=../selfhost-gateway-failover make validate`: parity with the
gateway is checked only there, and a run that finds no checkout at
`STANDBY_REPO` only notes that it did not check, which fails nothing. Firewall
changes go through `make firewall`, which auto-reverts after 120 seconds
unless confirmed; never apply nftables to this host by any other route.

---

## 7. Known gaps

1. ~~**HTTPS for AdGuard's admin port.**~~ Closed. `scripts/adguard-setup.sh`
   makes a certificate here for `STANDBY_LAN_IP` and applies it through
   `/control/tls/configure`, with HTTPS on 3443; `standby.nft` admits 3443 from
   `PI_LAN_IP` and port 3000 from nowhere on the LAN; the gateway's sync pins
   the certificate (its `stacks/dns.yaml` and `scripts/standby-sync.sh`), and
   `smoke.sh` on both hosts fails in its last 30 days (§5). What it leaves:
   AdGuard advertises DNS-over-HTTPS on 3443 through DDR, which only the Pi
   can reach; and each new certificate reaches the Pi by hand, over SSH.
   Proved against v0.107.79 containers, not yet on the Zero: the gateway's
   docs/07-standby.md §11, drill 10.
2. **Docker's support statement on nftables.** Docker's Debian install page
   says firewall rules created with `nft` are not supported on a host running
   Docker; Docker's own place for such rules is its `DOCKER-USER` chain. It is
   a support statement, not a mechanical conflict: `table inet standby`'s
   `forward` chain runs at `filter - 10`, before Docker's `FORWARD` at
   `filter`, so its drop is final and its accept still has to pass Docker's
   chain. Re-read it at every Docker major.
3. ~~**A WAN outage, or a shared power cut, is silence.**~~ **Closed where
   `HEARTBEAT_URL` is set** — see §5, the off-site heartbeat row, and
   `scripts/heartbeat.sh`. An alert from this host still needs it, the router
   and the WAN all up, but its healthchecks check, outside the house, pages
   15 minutes after the last ping when any of them goes: this host off, a
   power cut that takes both Pis, or a WAN outage, which the gateway's check
   reports too. What stays silent is the gateway's §7.19 list: a host whose
   `HEARTBEAT_URL` is unset, which `make validate` notes, and a check whose
   notifications go somewhere that is down with the house. Proved with
   stand-ins for healthchecks and ntfy, not yet against healthchecks.io from
   the Zero: the gateway's docs/07-standby.md §11, drills 3 and 4.
4. **The memory figures are estimates.** §5's budget comes from PR #8498's
   measurements scaled by rule count, not from a Zero. Run the drill in the
   gateway's docs/07-standby.md that records `MemAvailable` during a forced
   list refresh before trusting the numbers. The 380,000-rule budget
   (2026-10-16) leans on them harder than 320,000 did: a drill that ends
   below the 50 MiB floor means a lower budget, and fewer rules, not a
   larger memory limit.
5. **Filtering is narrower during a takeover.** About 320,000 rules against the
   Pi's millions, by design: nothing larger fits 512 MB (§5). Recorded, not
   fixable on this board.
6. **Split-brain confirmation needs iputils' `arping`**, which
   `failover-setup.sh` installs. Only a second ARP reply for `DNS_VIP` makes
   `standby-watch.sh` say "split-brain CONFIRMED". Where `arping` is absent or
   another implementation, a real split-brain in which the Pi's Unbound still
   answers reads as "its clock probe is failing, it handed over, or VRRP is not
   reaching it (split-brain not confirmed)", and `make failover-status` on the
   Pi, or `ip addr` on both, has to tell them apart.

---

## 8. Failure modes worth knowing

| Symptom | Likely cause |
|---|---|
| `sb-adguardhome` will not start: it cannot bind `DNS_VIP`, and `STANDBY_LAN_IP:53` goes down with it | `net.ipv4.ip_nonlocal_bind` is not 1. The Pi holds `DNS_VIP`, and Docker binds every published address; `host-prep.sh` sets it. `validate.sh` only notes a 0 until `host-prep.sh` has written `/etc/sysctl.d/99-standby.conf`, because on a fresh Zero `setup.sh` validates before the `host` step; after that it fails, and `smoke.sh` always does |
| `sb-adguardhome` restarts during a list refresh; `docker inspect` shows `OOMKilled` true | The enabled rules grew past the budget (`make smoke` prints the count), `GOGC` was removed, or a sync write landed during the refresh and made a concurrent rebuild. The daily smoke fails on the first run to see a restart and, run as root, leaves `/var/lib/standby-alert/smoke-restart`, so `alert.sh` reports that failure at once instead of holding it for a second day that never comes: the next run compares with the count just recorded, and passes. The marker goes only once the alert is delivered |
| `make smoke` says the memory cgroup is enabled but "reboot pending" | `host-prep.sh` edited `cmdline.txt`. Until the reboot, the 300 MB limit is not enforced |
| This host holds `DNS_VIP` while its own AdGuard is dead | keepalived dropped a track script and runs with none. Its journal says `Disabling track script`, `Unable to set default user` or `not executable for uid`: `keepalived_script` is missing, or `/etc/keepalived/dns-health.sh` is missing or not executable by it. Permissions that are too open are not among the causes: keepalived 2.3.3 checks a script for them only when it would run it as root (`lib/notify.c`, `check_security`), never as `keepalived_script`, so a probe made writable by others runs on with nothing in the journal, and only `make failover`, which installs it root-owned at 0755 again, puts that right. `make failover` fails in that state, and the watch and smoke both report it. Fix the cause and run `make failover` again: it reloads keepalived, and both then read only what keepalived has logged since that reload |
| `make smoke` notes that keepalived's start-up lines have rotated out of the journal, and gives its state as inferred | Expected on a standby that has run for days: a BACKUP keepalived logs almost nothing after it starts, and the 32M journal, which the firewall's drop logging fills, rotates its start-up lines away. The dropped-script check could not be re-read, which is noted rather than passed or skipped. `make failover` reloads keepalived even when nothing changed, which logs the script checks again and fails if they show a dropped script; `make smoke` then reads them and passes that check again. The state stays inferred from whether `LAN_IF` holds `DNS_VIP`, because a reload keeps it and logs no transition. A dropped-script line logged since keepalived's last reload, or since it started if it has not reloaded, fails as before, and a SKIP means the journal could not be read at all (`sudo make smoke`) |
| `failover-setup.sh` refuses: the firewall "does not admit VRRP from the gateway" | `table inet standby` is not loaded, or predates the VRRP rule: `make firewall`. Another VRRP rule above the accept, such as a drop, takes every advert first and is refused too; `make validate` names it |
| The watch reports "split-brain CONFIRMED": both nodes hold `DNS_VIP` | Another host answered ARP for `DNS_VIP` while this one holds it. VRRP is not arriving in one direction: one firewall lacks the other's accept, the TTL is not 255, or a switch or the router's ARP defence drops it. `tcpdump -ni <LAN_IF> vrrp` on both |
| The watch says the Pi's AdGuard answers at `PI_LAN_IP` but its Unbound does not | A correct takeover, not a split-brain: the Pi's Unbound failed, its probe cost it 60, and at 90 it yielded to this host's 100 — the gateway's acceptance drill 1 does it on purpose. Repair Unbound on the Pi, which then takes `DNS_VIP` back by itself |
| The watch says this host holds `DNS_VIP` while the Pi answers, "split-brain not confirmed" | The Pi's clock probe is failing (`timedatectl` there), the Pi was handed over — expected after a `make handover` longer than five minutes — or VRRP is not reaching it. `make failover-status` on the Pi says which. Without iputils' `arping` here, a real split-brain reads this way too (§7.6) |
| `DNS_VIP` vanishes for a second when networkd restarts, or after an `nmcli` command on `LAN_IF` | `KeepConfiguration=static` is missing from `12-lan.network`, or NetworkManager still manages `LAN_IF`. keepalived re-adds the address through a flap |
| Clients get public addresses for internal names while this host serves | The `*.${DOMAIN}` rewrite is missing or disabled here, or filtering is off, which switches rewrites off too. The gateway owns all three; `make smoke` here names which |
| A change made in this AdGuard's web UI has disappeared | The gateway's sync overwrote it: the setting is the Pi's (§4). Make it on the Pi |
| The gateway's sync refuses, printing `diff` lines | A section the guard reads (§4) differs here from the last push and from the Pi: an edit made here, or a standby only partly reset. Make the edit on the Pi, or run `make standby-sync FORCE=1` there to discard it. A `blocklists:` line means this host's own lists changed since the last push — added, removed, enabled or disabled here, or through `filters.tsv` and `adguard-setup.sh` — which the push never reverts; once the change is known to be yours, the same `FORCE=1` records it. A standby rebuilt from nothing is recognised and pushed to, except in the two cases §5 lists |
| The gateway's sync fails at "cannot read the standby's AdGuard" with `CERTIFICATE_VERIFY_FAILED` and `self-signed certificate`, or its tool says `x509: certificate signed by unknown authority` | The Pi's `STANDBY_ADGUARD_CERT` is not the certificate AdGuard serves here: `adguard-setup.sh` made a new one (a rebuild, `RENEW=1`, its last 30 days, a changed `STANDBY_LAN_IP`) and it was not copied across. Copy `tls/adguard.crt` to the Pi; `make smoke` here says whether the file and AdGuard agree |
| The gateway's sync fails with `certificate has expired` | Nobody renewed it in the 30 days both smoke tests failed. `make adguard` here, then copy `tls/adguard.crt` to the Pi |
| `adguard-setup.sh` says `https://STANDBY_LAN_IP:3443/control/status does not answer`, with `Connection refused` | AdGuard bound HTTPS on another port while reporting 3443 (§5, the certificate row), or never restarted it. `make restart` while the gateway holds `DNS_VIP`, then `make adguard` |
| `make smoke` says AdGuard's TLS settings are not `adguard-setup.sh`'s, or `adguard-setup.sh` says AdGuard redirects plain HTTP | Someone changed them in the UI; `force_https` makes AdGuard answer plain HTTP with 307, the healthcheck's and this host's scripts' included. `make adguard` puts them back with the same certificate, working over HTTPS until it has |
| The gateway's sync fails with 401, then cannot log in at all for 15 minutes | `STANDBY_ADGUARD_*` in the gateway's `.env` differ from `ADGUARD_*` here, and AdGuard blocks a source after five failed logins. Both `validate.sh` refuse a `$` in either value, which Compose would interpolate |
| The gateway's sync fails on `Versions do not match` | The pins differ: a bump is half done. Finish it on the Pi |
| Every published port stops answering after a firewall change, though `table inet standby` loaded cleanly | Something flushed the whole ruleset, Docker's tables with it — `nft flush ruleset`, or a stock `nftables.service` stop without the `60-standby.conf` drop-in. `sudo systemctl restart docker` writes Docker's tables again (`live-restore` keeps the containers) |
| Nothing resolves after a long power cut, and the clock probe fails | No real-time clock: Unbound's DNSSEC fails against the stale time until NTP, by address, catches up. `timedatectl` says whether it has |
| `firewall-setup.sh` reverts: `LAN_IF` "did not take static" within 20 seconds | Another `.network` file for `LAN_IF` wins — netplan renders them too — or the link is down |
| SSH to the standby is refused from a machine that reaches the Pi | It is outside `ADMIN_SUBNET`. Jump through the Pi (`ssh -J`) to `STANDBY_LAN_IP`, never `DNS_VIP`: the gateway drops forwarded SSH to both, and this host admits the jump only at its own address. WireGuard peers must do the same |
| The USB adapter drops out and the standby flaps | Under-voltage; `make smoke` reads `vcgencmd get_throttled`. Give it a better supply |
| Lookups are slow for the first minute after a takeover | Expected: nothing but the probes queries this Unbound while the Pi serves, so its cache is cold |
| An appliance on the gateway's IoT network stops resolving while this host holds `DNS_VIP` | `IOT_SUBNET` is empty here, or not the gateway's value: `nft list set inet standby dns_clients` shows what this host admits. Set it as the gateway's `.env` has it, then `make validate` and `make firewall` |
| The Pi was off and no takeover alert arrived | `ALERT_URL` is unset; the router or the WAN was down too; `ALERT_URL` is a service published through the Pi's Traefik, which the gateway's firewall refuses to this host and which goes down with the Pi; or delivery failed — `systemctl list-units --failed 'standby-*'` shows a failed `standby-alert@` instance |
| The heartbeat check pages, and nothing else arrived | Silence: this host is off, lost its power or link, or the WAN is down, when the gateway's check pages too. A `/fail` names what failed in the check's events: AdGuard, Unbound or keepalived. `standby-heartbeat.service` failing instead means the check could not be told: a 404 is a check deleted or a `HEARTBEAT_URL` mistyped |
| `make down`, `restart` or `update` refuse, saying this standby holds `DNS_VIP`, or that they cannot tell | This host holds `DNS_VIP` and is the LAN's only resolver. Bring the Pi back first (`make status`), or `FORCE=1`. Cannot tell: `DNS_VIP` in `.env` is not a dotted quad, which `make validate` names, or `ip` could not look it up |
| `make up`, `restart` or `update` refuse: "table inet standby is not loaded, or could not be checked" | The firewall is not loaded (`make firewall`), or the check could not run `nft` as root: `sudo -v`, then again. `setup.sh`'s `stack` step refuses for the same reason. `FORCE=1` overrides the Makefile's, and on a fresh `sb_adguard_conf` volume opens the setup wizard to the LAN |
| `adguard-setup.sh` says the wizard "closed before this script completed it" | Something else claimed this AdGuard in the window, which means the firewall was not loaded first. As the message says: `docker compose down`; remove and recreate the `sb_adguard_conf` and `sb_adguard_work` volumes (`docker volume rm`, then `sudo ./scripts/host-prep.sh`, which also gives the work volume the 0700 AdGuard expects); `make firewall`; then `./scripts/setup.sh --from stack`. The gateway's next sync then normally recognises a freshly built standby and pushes to it (§5 has the exceptions) |
| AdGuard logs `found unexpected permissions` for `/opt/adguardhome/work`, `perm=0755 want=0700`, at every start | The volume was created, or first mounted, before `compose.yaml` mounted it `nocopy` (2026-10-16), so Docker copied the image's 0755 directory over it. `sudo ./scripts/host-prep.sh` sets 0700 again, and `nocopy` keeps it. Run on 2026-10-17 (§5): a volume first started under the old mount, left 0755 and owned by 65534 with the wizard done, was given by hand the `chmod 0700` that `host-prep.sh` applies and started from this `compose.yaml`, under the same test override; it stayed 0700 and 65534's, which AdGuard, running as root, still writes, and AdGuard logged no warning at that start or at a restart. AdGuard v0.107.79 tightens it only while migrating a configuration file whose mode is not 0600, which its own never is, so it warns until then. Observed with the image's own v0.107.79 binary on 2026-10-16: the warning at every start at 0755, fresh and configured, and none at a root-owned 0700 |
| An ad-hoc `docker run` on this host has no network | By design: nothing is forwarded for `docker0`. Use `--network host`, or troubleshoot from the gateway |

---

## 9. Deployment target

- **`/opt/standby`** on the Raspberry Pi Zero 2 W, owned by the user who runs
  `setup.sh`, who is in the `docker` group.
- The units `schedule.sh` writes (`standby-watch.*`, `standby-smoke.*`,
  `standby-heartbeat.*`, `standby-alert@.service`) name the checkout by absolute path. keepalived runs
  copies under `/etc/keepalived`, and `/etc/nftables.conf` is a copy of the
  rendered table. Moving the checkout means re-running `schedule.sh`, not
  editing units; a template change means re-running `make failover` or
  `make firewall`.
- Outside the checkout the scripts also own four keys of
  `/etc/docker/daemon.json` (§5), `/etc/sysctl.d/99-standby.conf`, the edits
  to `/boot/firmware/cmdline.txt` and `config.txt` (with dated `.bak` copies
  beside them), `/etc/resolv.conf`,
  `/etc/NetworkManager/conf.d/90-standby-*.conf`,
  `/etc/cloud/cloud.cfg.d/99-standby-network.cfg`,
  `/etc/systemd/network/12-lan.network`, the `60-standby.conf` drop-ins for
  `nftables`, `keepalived`, timesyncd and journald,
  `/etc/systemd/resolved.conf.d/99-standby.conf` where resolved is installed,
  `/var/lib/standby-alert/` and `/var/lib/standby-heartbeat/`.
- **The gateway** — selfhost-gateway on the Pi 4 — holds the other half: its
  keepalived at 150 with the handover flag, the sync and `STANDBY_ADGUARD_*`,
  the parity check, and the runbook.
- **The router** holds what no script here can set: the `STANDBY_LAN_IP`
  reservation, `STANDBY_LAN_IP` and `DNS_VIP` outside the DHCP pool, the DHCP
  DNS server set to `DNS_VIP` alone, and no ARP defence or IP-MAC binding on
  `DNS_VIP`. The gateway's docs/05-router.md is the procedure.

Physical prerequisite: the Zero's switch port is on the Pi 4's LAN segment,
untagged — not VLAN 20. VRRP adverts at TTL 255 and gratuitous ARP for
`DNS_VIP` do not cross a router, and there is no software substitute.
