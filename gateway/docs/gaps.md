# 7. Known gaps and the path to done

Moved from AGENTS.md on 2026-11-06, unchanged, so that the briefing can be read
whole before any change. An item keeps its number, so a reference such as
"§7.19" reads here. A gap closes here, struck through, with what closed it. A
new one takes the next number. Section numbers are the briefing's: §5
docs/decisions.md, §7 docs/gaps.md, §8 docs/failure-modes.md and §7a to §7w
docs/records.md. The rest are AGENTS.md's.

1. ~~**`forward` chain hardening.** The `br-*` wildcard accepts are broad.
   Narrowing them to specific bridge names would be stricter but must be
   re-derived whenever a network is added.~~ **Done**: see §5. The objection was
   the right one and is answered by not deriving the names at all: each network
   pins its bridge with `com.docker.network.bridge.name`, so the name is a
   declared fact in `host-prep.sh` that `validate.sh` compares against
   `gateway.nft`, the way invariant 4 handles every other two-place value.
   Closing the set first required `config-render` to stop taking Compose's
   default network, an unpinned bridge nobody had noticed. What is still broad:
   `docker0` is accepted, deliberately (one named interface, not a pattern, and
   where an ad-hoc `docker run` lands). Nothing in this deployment uses it. The
   media VM's `iifname "br-*"` went with `vms/media/`: media/ declares its five
   networks, pins their bridge names the same way, and drops every other bridge
   in `forward`.
2. **IPv6 stays off end to end, by decision**: see §5's IPv6 row. It is
   disabled everywhere (`do-ip6: no` in Unbound, no IPv6 rules in nftables but
   a drop of all IPv6 from `wg0`, `ipv6.enabled: false` in the bouncer), and no
   IPv6 ruleset is written (§7bl). A v4-only policy on a dual-stack host is an
   open door, so turning it on is the project that row describes, not a
   setting. What remains is accepted: off is a router setting no file here
   renders, and a firmware update or an ISP change can turn it on. The Pi
   cannot see that happen, because it ignores the router's advertisements and
   its input chain drops them.
   `client-check.sh` fails an IPv6 resolver on a client (§7.18), and between
   its runs devices hold a path nothing here polices. The Pi itself used to
   forward IPv6, by a `host-prep.sh` sysctl that nothing needed. It no longer
   does, and `make smoke` fails a kernel that does.
   `host-prep.sh` makes its networks without `--ipv6`, which leaves
   Podman's IPv4 alone, where under Docker it passed `--ipv6=false`, refused
   a network that had IPv6, and refused a `daemon.json` that would give
   Docker's networks IPv6, by `ipv6` or by `default-network-opts`.
3. ~~**Second DNS resolver.** AdGuard is a single point of failure for the whole
   LAN. A secondary on the Proxmox host, with the router advertising both,
   would remove it.~~ **Closed, in a different shape, and optional**: see §5
   and docs/07-standby.md. A Pi Zero 2 W running `standby/`
   takes `${DNS_VIP}`, the one address the router advertises, whenever this
   Pi's AdGuard, Unbound or clock fail, and reports that it has. The shape
   proposed here was rejected on both counts: two advertised resolvers, and a
   VM on Proxmox (§5). What remains open:
   - while `DNS_VIP` and `STANDBY_LAN_IP` are empty, as `.env.example` ships
     them, none of this exists and AdGuard is the single point of failure
     this item described.
   - it covers DNS and ad-blocking only.
   - the static consumers (DMZ hosts, VPN peers, Squid) stay on
     `${PI_LAN_IP}` by decision.
   - filtering during a takeover is the standby's lean set, not the Pi's.
   - a power cut that takes both boxes, the router, and the switch between
     them are single points of failure still.
   - a device that ignores DHCP gains nothing.
   - none of it has run on hardware, which docs/07-standby.md §11 is the
     checklist for.
4. **Closed, if configured: the backup can now leave the device.**
   `scripts/backup-push.sh` and `gateway-backup-push.timer` encrypt each
   night's backup to `BACKUP_AGE_RECIPIENT` and `rclone copyto` it to
   `BACKUP_OFFBOX_REMOTE` at 03:45. Guarded per §6: with either variable unset
   the timer is not installed and is removed if it was, and `make validate`
   fails the half-configured state rather than letting the operator believe
   there is a copy off the device. What is still open: the *remote* copy is
   never verified end to end. The drill verifies the local generation, and the
   push checks the uploaded object's size, but nothing decrypts and replays
   what is actually on the far side: that needs somewhere to do it, and doing
   it on the Pi would put the private key back on the machine the copy exists
   to survive. Nor is its origin established: age to a public recipient says
   nothing about who encrypted, and `SHA256SUMS` travels inside the envelope,
   so a drill of a fetched object proves it restores, not that this Pi wrote
   it. After a compromise, restore a generation older than it, through the
   provider's versions. The drill and the restore treat every value a backup
   supplies as data, so a forged one fails them rather than running anything.
   Nothing here backs up the router or the access point either. That is §7.14.
5. ~~**Partly closed: set `ALERT_URL` and failures are reported.**
   `scripts/alert.sh`, wired by `OnFailure=` onto the backup, the drill and the
   new daily smoke test, sends the unit name, its result and the age of the
   newest backup, never log output, which carries tokens and addresses. The
   drill alerts on the first failure because the next signal is a week away. The
   smoke test holds one failure and reports the second, because it legitimately
   fails until the post-install wizards are done and a check that cries wolf on
   every fresh install gets ignored. Its Uptime Kuma push monitor waits two days
   for the same reason, as does the off-box push's, which `alert.sh` holds too.
   At one day each paged for the run it held, two hours after holding it. The
   log prune deliberately does not alert: a failed prune costs disk slowly and
   shows in the archive. Unset `ALERT_URL` is a valid state and `make validate`
   says so rather than staying quiet about it.~~ **Closed by decision**: see §5,
   the row on alerts and the heartbeat. `ALERT_URL` stays optional, the
   operator's to set, and `make validate` notes it while it is unset.
6. **Closed: two accepted by decision, two answered and fixed.** (a)
   ~~the Authentik container log has no CrowdSec parser in the official hub,
   so IdP brute force produces no decisions (a third-party hub author would
   fix it, which is a supply-chain choice for the operator to make~~
   **Accepted by decision**) see §5's Authentik-parser row. The hub's parser
   is a third-party author's: the community `firix/authentik` (parser
   `firix/authentik-logs`, scenarios `firix/authentik-bf` and
   `-bf_user-enum`, in the hub since 2023-10), which reads a
   `type: authentik` stream. Run against 2026.8.3 and v1.8.1, it parsed the
   server's `login_failed` lines and banned after six. It keys on the event's
   `client_ip`, and no source outside the whitelist reaches Authentik, the
   DMZ included, so it could ban no one (run: no decision for LAN, VPN or
   bridge addresses, a ban for a DMZ one as the control). The exception was
   the media VM's LDAP outpost, which names whoever binds: a media-VM
   container, reaching the Pi only as `${VM_MEDIA_HOST}`, so neither bouncer
   could act on its ban. Authorship is no boundary either:
   `crowdsecurity/base-http-scenarios` already installs `ltsich/http-w00tw00t`,
   and `http-generic-bf.yaml` defines `LePresidente/http-generic-401-bf` and
   `-403-bf`. IdP brute force produces no decision, and the second factor is
   the control. (b) ~~CrowdSec's own SQLite database is
   archived hot with no quiescing, so a torn copy would pass the drill, unlike
   Postgres which is dumped.~~ **Answered and fixed**: see §5. It was true and
   worse than stated: the database is in rollback-journal mode, and five of six
   plain copies taken under a write load would not open at all. `crowdsec.db*`
   is now excluded from the tar and snapshotted through SQLite's backup API,
   the `MANIFEST` records it, the drill asserts `integrity_check`,
   `foreign_key_check` and the four tables, and it separately asserts the
   archive has *stopped* carrying a hot copy. A backup taken before this has no
   `crowdsec_db=` line and the drill now fails it by name. (c) ~~every Traefik router declares its own `tls`
   block, which may request per-host certificates.~~ **Answered and fixed**:
   see §5. It was true: `applyModel` copies an entrypoint's `http.tls` onto a
   router only when the router has none, so each router's own block discarded
   the entrypoint's `domains` and ACME derived the domain from the `Host()`
   rule. Still verify `acme.json` after first issuance, and see §5 for what to
   expect in it. (d) SSH brute force against the Pi produces no decision, and
   nothing reads `auth.log`. Only `@trusted_admin` reaches sshd and every
   address in it is whitelisted, and making those ranges bannable for SSH
   would let a mistyped password cut the operator off the recovery path (§5).
   sshd's own settings are the control, and a failed login is in the journal
   alone. **Accepted by decision**, with (a), in the same row: `input` drops
   the DMZ before sshd, so no source a decision could name reaches it.
7. ~~**An adversarial audit left 34 findings unverified.** A nine-dimension audit
   confirmed 14 defects (all fixed) and refuted 3, but its verification stage
   was cut short by a session limit, so 34 candidate findings have no verdict
   either way. They cluster on the CrowdSec plugin options
   (`updateMaxFailure: "0"` possibly failing closed, the AppSec body limit,
   `crowdsecAppsecUnreachableBlock`), the Authentik acquisition having no
   parser and several documentation claims. Two are struck: the logrotate
   item does not describe this stanza, which rotates daily and uses neither
   `size` nor `maxsize` (`scripts/schedule.sh`, audited in §7.8), and
   Vector's fingerprinting was confirmed and fixed (see §5). Each is a specific,
   checkable assertion: work through them rather than re-running a broad audit.~~
   **Closed, by re-deriving the list by cluster**, since the 34 were never
   committed. The three clusters became 80 specific candidates: 29 on the
   plugin's options, 29 on the CrowdSec agent and the Authentik acquisition,
   and 22 on the documentation's claims. Each was given a verdict by a second
   agent against the pinned source and, for most, a run of the pinned images:
   **58 confirmed, 21 refuted and 1 unverified**, one entry each under
   "Third pass" in §7a. Every confirmed one is fixed or recorded where its
   entry says. The LDAP outpost's second factor is answered by the outpost's
   retirement (PLAN.md M3, D5). Of the options named above, `updateMaxFailure`
   was already `"-1"`, the AppSec body limit is now 65536 (both §5), and
   `crowdsecAppsecUnreachableBlock: "false"` was refuted as a defect: every
   caller AppSec inspects is refused by `lan-only` anyway. The Authentik
   acquisition's premise was wrong (§7.6 (a)). The unverified one is whether
   a DMZ host can hold AppSec's one runner (`routines` is unset in
   `acquis.yaml`, so 1: v1.8.1 `pkg/acquisition/modules/appsec/config.go:85-86`)
   until the plugin's 10 s timeout passes other requests uninspected. With the
   64 KiB body cap and `lan-only` after it, the cost would be a missed ban, not
   a backend reached. It needs the Pi: from a DMZ host, hold 50 parallel
   64 KiB POSTs to `https://auth.${DOMAIN}` and meanwhile send one request
   carrying a virtual-patching payload. `cscli alerts list` must then show its
   `appsec` alert. If it does not, set `routines` in `acquis.yaml` and repeat.
   Then `cscli decisions delete --ip` the DMZ host, which the test bans.
8. **The rendered options have been audited against the pinned versions, and the
   audit is only half-verified.** Five surfaces were checked against each
   project's own source at its pinned tag: Squid, Vector, the CrowdSec plugin,
   Traefik and the CrowdSec agent. The agent, Dozzle, Authentik, Traefik, the
   plugin and Vector were re-verified at CrowdSec v1.8.1, v11.3.4, 2026.8.5,
   v3.7.16, plugin v1.8.1 and 0.60.0 when those pins moved (§7j), Dozzle again
   at v11.3.5 (§7q), the agent, Dozzle and Vector at v1.8.2, v11.4.0 and 0.61.0
   (§7t), Traefik at v3.7.17 (§7u), Dozzle at v11.4.1 (§7w), and Traefik and
   Dozzle at v3.7.18 and v11.4.2 (§7z), Traefik, Dozzle and the plugin at
   v3.7.19, v11.4.3 and v1.8.2 (§7aa), Vector at 0.62.0 (§7ae), Dozzle at
   v11.5.0 (§7ah), Traefik at v3.8.0 (§7am), and Dozzle and Vector at v11.6.0
   and 0.63.0 (§7ba). `check-tags.sh` watches each for its next stable
   release. Three findings were confirmed against primary
   source and fixed: `crowdsecLapiKeyFile` exists (see §5), `dns_v4_first` is
   `TYPE: obsolete` in Squid 6.6, and Vector's default fingerprinting is
   `checksum`. The host surface is now audited as well:
   crowdsec-firewall-bouncer v0.0.36, what packagecloud's `any` index serves
   (§8), with go-cs-bouncer v0.0.21 and go-cs-lib v0.0.25 (v0.0.38, tagged
   2026-09-17, differs only in its iptables and pf backends), its systemd unit
   and maintainer scripts, and logrotate 3.22.0, trixie's 3.22.0-1, with the
   unit it ships. Each was read at its tag. The bouncer was also built and run
   in a network namespace against a stand-in LAPI, and the stanza run by
   trixie's logrotate against Traefik v3.7.13. Every key in the bouncer's
   template is one it reads, and `validate.sh` now fails one it does not. Since
   2026-11-07 `../tools/host-packages.txt` pins the release apt installs,
   0.0.38, and `make smoke` fails any other, so the next is read before its pin
   moves and that key check is trusted again. The table, chains, sets, priority
   and drop are as `smoke.sh` and the docs expect. Every directive in the stanza
   does what it is there for, and Traefik reopens its log on `USR1` (§5, the
   rotation row). Fixed: `validate.sh` refuses a `$` in either bouncer key. The
   stacks interpolate it and `bouncer-setup.sh` registers it literally, which
   leaves Traefik holding a key the LAPI refuses, and the host bouncer expands
   its own again from its environment (`csstring.StrictExpand`, run).
   `bouncer-setup.sh` keeps its configuration through dpkg's conffile question,
   which without a terminal failed the install outright (dpkg 1.22.22, run), and
   refuses a `crowdsec-firewall-bouncer.yaml.local` beside the rendered file,
   which would override any key in it (`cfg.MergedConfig`), as `make smoke`
   fails one (§7a, agent-26). Also fixed are the comments and docs that said a
   flush lasts until the bouncer's next refresh, that priority −20 is what makes
   a ban hold (a drop in any base chain is final and an accept is not,
   `nf_hook_slow` in the kernel's `net/netfilter/core.c`), and that
   `copytruncate` leaves a sparse file. Recorded rather than fixed: a range
   decision is enforced at its first address alone, which the host bouncer
   drops, because the Traefik plugin matches exact addresses only (v1.7.1, run,
   and plugin v1.8.2 `bouncer.go:391`, read), and a v6 one not at all while IPv6
   is off. A bouncer that starts while the LAPI is down exits, and holds no
   table until it answers. `-t` run by hand removes the live table, and an
   upgrade stops the bouncer, which a conffile prompt answered Y leaves stopped
   (§8). Not run: the postrotate's podman CLI under the logrotate unit's
   `MemoryDenyWriteExecute` and `RestrictNamespaces`, for want of systemd here.
   Its `logger` reaches the journal through the `/dev/log` link systemd 257
   makes in a private `/dev` (`mount_private_dev`). §7a's Third pass took the
   host surface up as well: the bouncer's sets, restarts and dropped replies
   against cs-firewall-bouncer v0.0.36 (agent-03, agent-12, agent-27, docs-03),
   its `.yaml.local` against go-cs-lib v0.0.25 (agent-26), and the rotation
   window against logrotate 3.22.0 (agent-15), each read at the tag and most
   run. Unbound was audited only as far as its own `unbound-checkconf` at 1.26.2
   goes. Of the Third pass's 80 entries, 79 carry a second agent's verdict and
   are established. agent-17's verifier did not finish, and it stays unverified
   until the Pi test in §7.7 is run. The independent re-check of the items above
   them in §7a did not run, so those are reported rather than established. First
   bring-up should still read the logs of Traefik, Squid and Vector
   specifically.
9. **Partly closed: `scripts/smoke.sh` now verifies a running deployment.** It
   asserts what only a live system can show: no container crash-looping, DNS
   answering with the split-horizon rewrite in place, one wildcard in
   `acme.json` rather than a certificate per hostname, Squid denying private
   destinations, the host bouncer owning `table ip crowdsec`, and `${WG_HOST}`
   resolving publicly to something that is not a Cloudflare proxy address. The
   chain split is deliberately *not* among them: from the Pi it cannot fail
   (docs/02-networking.md), and this entry used to claim it anyway.
   `scripts/client-check.sh` covers it from a LAN client, along with the
   question the Pi can never answer (whether that client is using AdGuard at
   all) and whether a wireless client is a real LAN member or sits behind a box
   still NATting or relaying. Whether Traefik loaded the CrowdSec plugin is now
   covered too: both bouncers must have pulled decisions in the last two
   minutes, which also proves the LAPI accepts each key. So is detection itself,
   which `cscli lapi status` never showed: the agent must have parsed the
   Traefik lines it read, the last of them must yield its client as `source_ip`,
   and AppSec must answer the plugin's key on 7422 with virtual patches enabled,
   unless `crowdsecAppsecEnabled` is false, as the README's way to switch AppSec
   off leaves it, when a note says so instead. Each was failed on purpose
   against v1.8.1: an unparsable line, a line whose `ClientHost` Traefik had
   renamed (counted as parsed), a refused key and nothing listening. ~~What
   remains uncovered: whether the bouncer drops a real packet end to end, and
   whether Authentik accepts the outpost. Those still need the procedures in
   docs/.~~ Both are covered now, by `scripts/smoke.sh`. A two-minute decision
   for `203.0.113.250` (RFC 5737, inside none of the four segments, which the
   run checks) must reach a set in `table ip crowdsec` within three of the
   bouncer's pulls, and a rule in its `input` chain and one in its `forward`
   chain must drop every packet from that set, with only counters and other
   drops ahead of either. A datagram forged from the address onto loopback must
   then die on the input rule, its counter rising, while the same datagram from
   `203.0.113.251` arrives. An `EXIT` trap deletes the decision when the run
   ends or is interrupted. Its two minutes are the backstop when the run is
   killed outright. And the embedded outpost, asked at `authentik-server:9000`
   as the `authentik` middleware asks it, must send every forward-auth host the
   blueprints declare to sign in at `auth.${DOMAIN}`: with no session, with its
   own session cookie's signature altered, which must be given a new session id,
   and with that cookie as issued, whose session never signed in and must keep
   its id. Run against crowdsec v1.8.1 with cs-firewall-bouncer v0.0.36's
   release binary, the version packagecloud serves (§8, v0.0.38's `pkg/nftables`
   is identical), in a network namespace with nftables 1.0.9 on Linux 6.18, and
   against Authentik 2026.8.3 with these blueprints, each failure it names also
   shown. Neither has run on the Pi. What the Pi still cannot show is a ban on
   the `forward` hook, which is read rather than exercised. Nor can it show a
   packet that crosses a wire, or forward auth through Traefik, which from the
   Pi meets `lan-only` or `admin-only` first. `client-check.sh` covers the last
   from inside `${ADMIN_SUBNET}`.
10. **Partly closed: `trusted_admin` covers the whole LAN until
    `TRUSTED_ADMIN_NARROW=1`.** `chain-admin` has been narrowed to
    `${ADMIN_SUBNET}`, but by default every consumer device on `${LAN_SUBNET}`
    remains inside sshd's and wg-easy's source allowlist, and always inside
    `chain-internal`, `chain-recovery`, the CrowdSec whitelist and
    `clientTrustedIPs`, and Squid's `allow lan`. Narrowing `trusted_admin` is the more dangerous half:
    `ct state established,related accept` means the operator's own session
    survives the reload, so `dmz-setup.sh`'s 120-second auto-revert does not
    catch a lockout that only appears at the next login. The narrowing to
    `${ADMIN_SUBNET}` therefore exists behind that switch,
    off by default (§5, `.env.example`), its LAN half derived in
    `scripts/trusted-admin.sh` alone: `dmz-setup.sh` refuses an
    `${ADMIN_SUBNET}` outside the LAN, warns when the set changes and asks for
    a fresh login before `keep`, and `make validate` asserts the set and walks
    `input` in both settings. It narrows sshd and
    wg-easy's port 51821 only. `vpn.${DOMAIN}` stays on `chain-recovery`.
    Turning it on is the operator's: prove a second admin path first (a
    physical console, since no WireGuard peer reaches sshd) set the switch,
    apply it through `dmz-setup.sh`, and log in afresh from `${ADMIN_SUBNET}`
    before typing `keep`. The entry closes when that has been done on the Pi.
    `chain-internal` cannot be narrowed at all while Jellyfin is on it, nor
    `chain-recovery` while the recovery property stands. See
    docs/06-segments.md §2.1.
11. ~~**Partly closed: `scripts/lan-inventory.sh` records who is on the LAN and
    what it grants them.** Eight rendered enumerations key on `${LAN_SUBNET}`
    (`admin-only` arrived with §2.1's split, `lan_nets` with the LAN's accept
    into the DMZ, §5, `home-only` with the recovery tools' own chain, §5, and
    `forwardedHeadersTrustedIPs`, which granted nothing, went, §5), and nothing
    recorded who held that credential. The script reports every address the Pi
    can see, from AdGuard's persistent clients, auto-clients and query stats,
    from its own neighbour table, and from wg0's peers, and for each one, the
    grants it actually holds. Those grants are **parsed from the templates**,
    not restated here: widen `lan-only` and the next run says so, because it
    read the file rather than a copy of it. The firewall's are read by
    `nft_grants()` from the ruleset `dmz-setup.sh` would load, rendered from
    `.env` rather than read from the kernel, taking every rule that admits by
    source: an accept naming one, and a drop or reject of every source outside
    one, which leaves the rules after it to that range, as the LAN's gate on
    Traefik does. A hand-kept list of sets had left `lan_nets` out, and with it
    a LAN address's reach into the DMZ. Any other rule naming a source must
    drop, reject or masquerade it. One the parse cannot read (a negated accept,
    a jump, a verdict map) fails the run, naming `gateway.nft` or `standby.nft`.
    An accept by interface names no address, so a peer's line omits what wg0's
    own accepts give it. Nor is a drop of every other source that matches
    nothing but the interface a grant: `${DMZ_IF}`'s says which addresses arrive
    there, not what they reach, and an earlier draft that read it as one
    labelled every DMZ host `input`, a chain that offers the DMZ nothing. It
    reads the grants as `render.sh` renders them with `.env`, because it used to
    resolve five subnet variables itself and kept only `${VAR}` tokens: a
    literal range or any other variable added to `lan-only` left the device it
    admitted reported as holding nothing (reproduced with both). `trusted_admin`
    renders with the LAN half `scripts/trusted-admin.sh` derives, as
    `dmz-setup.sh` loads it, so with `TRUSTED_ADMIN_NARROW=1` an address outside
    `${ADMIN_SUBNET}` is reported without it (§7.10, observed with the neighbour
    table stubbed). A template whose shape changed enough to break the parse, or
    a member that is not an address range, is a failure, since a grant list read
    short says less than the truth and an empty one reads as "entitled to
    nothing", the opposite of it. `--baseline` records the set and later runs
    name what has appeared or gone, which is the detection half of this gap. A
    baseline is refused while any source did not answer, unless `make
    inventory-baseline FORCE=1`, because every later run that reaches the
    missing source would list what it sees as NEW. wg0's peers are read through
    `gw-wg-easy`'s own `wg` when the host has none, which nothing here installs.
    **What is still open, and is not closable here:** the Pi is not the LAN's
    default gateway, so every source is a device *volunteering* something (a DNS
    query, a packet addressed to the Pi, a handshake). A device that does none
    of those is absent from the inventory and present on the LAN, holding every
    grant in it. Only the router sees the segment. And because the router serves
    DHCP, a renewed lease reads as one arrival plus one departure, so the
    NEW/GONE signal is only as trustworthy as the address reservations
    docs/05-router.md §1 asks for, which is why it is deliberately **not** wired
    to `ALERT_URL`: a check that cries wolf on every lease renewal is one people
    learn to ignore, and §5 already says so about the smoke test.~~ **Closed by
    decision**: see §5, the row on the LAN inventory. What the Pi cannot see
    stays the router's, and the inventory a report.
12. **Router-side DNS enforcement is unconfirmed on this unit.** Whether the
    ER7206 can express an outbound ACL on destination ports 53 and 853 in this
    mode and firmware, and whether "DNS Override" exists at all (it is gated
    on Omada Controller v5.15.20+ with matching gateway firmware) decides
    whether the only available enforcement point exists. Neither has been seen
    on the device. Note also that any such rule must exempt **both**
    `${PI_LAN_IP}` and `${STANDBY_LAN_IP}` as sources, since each node's
    Unbound recurses from its own address. Miss the Pi and the household loses
    DNS while the change reads as hardening. Miss the standby and nothing
    visible happens: its keepalived probes are local, so it keeps its place,
    and the first failover serves SERVFAIL to the whole LAN. Only the
    standby's daily smoke test, which resolves a public name, would say so
    first. `${DNS_VIP}` needs no exemption, because no query to an outside
    resolver is ever sent from it: it is a secondary address, never chosen as
    a source (docs/05-router.md §2).
13. ~~**No mDNS or SSDP reflector, and no decision about one.** There is no
    Avahi, no reflector and no IGMP proxy here, so any routed boundary
    permanently ends casting, AirPlay, AirPrint, DLNA, Wake-on-LAN and
    Jellyfin's UDP 7359 client discovery across it. This is what makes every
    segmentation option cost something the household notices.~~ **Closed by
    decision**: see §5's reflector row. There is still no Avahi, no reflector
    and no IGMP proxy, and discovery stops at every routed boundary by design.
    A reflector is reconsidered only together with a specific segmentation
    plan.
14. ~~**Partly closed: the router's configuration is backed up, if exported.**
    Only the router's own UI can export it, so a person has to, after each
    change. Encrypted to `BACKUP_AGE_RECIPIENT` and put in
    `${BACKUP_DEST}/router/`, the newest export rides along with every nightly
    backup and so leaves the device with it. A plaintext one there is refused
    with a warning (docs/05-router.md §11). An access point's configuration is
    still in no backup, and nothing notices a router export going stale. Sits
    beside §7.4.~~ **Closed**: from 2026-11-30 `make smoke` notes a router
    export never made, or one more than 90 days old, and fails one kept in the
    clear beside it, from backup.sh's own directory, run on scratch exports
    (§7ao). An access point's and the Omada switch's configuration stay in no
    backup, by decision: see §5, the row on the router's export.
15. ~~**No guest access policy.** The only honest current answer is that handing
    out the Wi-Fi passphrase admits a device to `trusted_admin`, `lan_nets`,
    `lan-only`, the CrowdSec whitelist, `clientTrustedIPs` and Squid, and
    nothing here mitigates it.~~ **Closed by decision**: see §5's guest-access
    row. There is no guest access: the passphrase is the household's alone and
    is rotated if it is ever shared (docs/06-segments.md §3.2). Nothing here can
    enforce that, and rotation is the only way back.
16. ~~**AdGuard's per-client capability is unverified against v0.107.79.**~~
    Answered against the pinned version's own documentation and its
    `openapi.yaml`: a persistent client carries filtering, parental,
    safe-browsing and safe-search toggles, blocked services, upstreams and
    tags, and **Custom filtering rules** accepts `$client` and `$ctag`
    modifiers, so a per-device exception is a rule, and filtering can be
    turned off for one client. There is no per-client filter-list field: lists
    are global. A reservation therefore buys a rule-level lever, not a
    per-device list. Recorded in docs/06-segments.md §3.5.
17. ~~**The public DNS records are unowned.** Nothing in this tree creates
    `${DOMAIN}`, `*.${DOMAIN}` or `${WG_HOST}`, records their proxy status, or
    notices when they go stale, and every check here passes without them,
    because DNS-01 writes only TXT and AdGuard answers `*.${DOMAIN}` locally. A
    record is state, not a step. Decide whether the WAN address is static or
    whether a Cloudflare DDNS updater is a component of this deployment. Note
    that the ACME token already carries `Zone:DNS:Edit`, so a DDNS updater
    reusing it shares the blast radius, and a separately scoped token is
    safer.~~ **Closed by decision D2 (2026-10-03): the WAN address is dynamic.**
    The optional `cloudflare-ddns` service in `stacks/access.yaml` keeps
    `${WG_HOST}`'s A record with `CF_DDNS_API_TOKEN`, a token of its own on
    `${WG_HOST}`'s zone, which `validate.sh` refuses equal to
    `CF_DNS_API_TOKEN`. `smoke.sh` compares the record with the address the
    updater last set and fails a proxied one (§5, the DDNS row). What stays
    open: the updater keeps a proxy status as it finds it, so DNS-only is
    enforced by `make smoke` rather than by the updater. With the updater off,
    `${WG_HOST}` is the operator's record as before. `${DOMAIN}` stays owned by
    nobody, which is the point of a private zone, and `make smoke` fails it
    resolving publicly.
18. ~~**IPv6 is a hole in this analysis as well as in the deployment.**~~
    **An accepted residual, watched from a client**: see §5's IPv6 row.
    AdGuard publishes 53 on an IPv4 literal and Unbound is `do-ip6: no`, so
    AdGuard cannot be the v6 resolver. docs/05-router.md §1 now says the router
    keeps IPv6 off on the LAN, and its §10 lists the setting among those to
    re-check. If the ISP or the router ever enables it on the LAN, devices
    acquire a resolver this deployment does not filter and a path its firewall
    does not police: see §7.2. The Pi cannot notice: from `dmz-setup.sh` on
    it ignores the router's advertisements and its input chain drops them
    (§5's IPv6 row), so it takes no IPv6 address or route whatever is offered,
    and a prefix advertised without a resolver shows only to the two commands
    in docs/05-router.md §1. `client-check.sh` notices the
    resolver half from a client: it reads NetworkManager's IPv6 servers,
    `/etc/resolv.conf` and every systemd-resolved default-route link, and fails
    an address beside the advertised one. On a NetworkManager client it used to
    read IPv4 alone, and passed with an RDNSS resolver in use (reproduced
    against a stub `nmcli`). A loopback forwarder in `resolv.conf` with no
    manager's list behind it is a skip, whatever is listed beside it: nothing
    read says where it forwards, and judging the other lines alone passed one
    in front of an unseen
    upstream (reproduced).
19. ~~**Mostly closed: the silences page from outside the house, once
    `HEARTBEAT_URL` is set** (§5, the off-box heartbeat row). `OnFailure=`
    reports a unit that ran and failed. It cannot report a unit that never ran,
    a Pi that is powered down, or a WAN outage, and those are silence, which is
    indistinguishable from everything being well. The construct that covers it
    is the inverse: an off-box service expecting a periodic check-in and
    complaining when it stops arriving. The standby is that other machine for
    one question, and a healthchecks.io check is for the rest.
    `standby-watch.timer` on the Zero fails every five minutes while it holds
    `${DNS_VIP}` (the Pi off, wedged, unhealthy or handed over), and its
    `alert.sh` reports the second consecutive failure to its own ntfy topic,
    then hourly while it lasts. So a Pi that is off, or whose DNS is broken, now
    pages someone within ten minutes. The other direction is covered while the
    sync is configured: with `STANDBY_ADGUARD_*` and `ALERT_URL` set, a dead
    standby fails `gateway-standby-sync.service` at "cannot read the standby's
    AdGuard", which reports its second consecutive failure, about 30 minutes in,
    and then reminds hourly. **What the heartbeat now covers.**
    `scripts/heartbeat.sh`, run by `gateway-heartbeat.timer` every five minutes,
    pings `HEARTBEAT_URL` while AdGuard, Unbound, Traefik, both CrowdSec
    bouncers and Uptime Kuma are healthy, and sends the reasons to its `/fail`
    after a second failed run. The standby's own `heartbeat.sh` does the same
    for its AdGuard, its Unbound and keepalived, to a check of its own. With
    each check at a 5-minute period and a 10-minute grace:~~ **Closed by
    decision**: see §5, the row on alerts and the heartbeat. `HEARTBEAT_URL`
    stays optional, the operator's to set.
    - a WAN outage pages within 15 minutes, from both checks, through
      healthchecks' own channels.
    - so does a power cut that takes both boxes, or either one.
    - a Pi that is up with Uptime Kuma wedged, stopped or with every monitor
      paused pages within about 15 minutes, naming Kuma. A Pi wedged as a whole
      falls silent and pages as quickly.
    - a dead standby pages on its own check, sync or no sync.

    **What is still silence:**
    - all of the above on a host whose `HEARTBEAT_URL` is unset, which
      `make validate` notes on each.
    - the alerting path beyond the house: healthchecks.io down, a check
      whose integrations deliver to something in this house, such as an ntfy
      instance behind this Pi, or an instance in the house under a name
      `validate.sh` cannot place (it fails one under `DOMAIN` or on the Pi's
      own networks).
    - Kuma checking but unable to deliver: the heartbeat proves Kuma records
      its checks, not that its notifications to `ALERT_URL` arrive. wg-easy,
      Authentik, Squid, the backups and the certificate stay Kuma's and
      `make smoke`'s to report, through `ALERT_URL`, and during a WAN outage
      those wait for the WAN.

    So "no alerts" means "nothing failed that either heartbeat asserts", where
    both are set, and still only "no alerts were delivered" for the rest.
20. ~~**`dmz-setup.sh`'s revert flushes the whole ruleset, and may not be able to
    put Docker's back.**~~ **Closed**: see §5, the row on the gateway's two
    tables. It was worse than written. On iptables 1.8.10 and nftables 1.0.9 the
    snapshot held no `xt` lines and reloaded with exit 0, so the `' xt '` test
    this item recommended gave an all-clear, while iptables-nft could no longer
    read Docker's `nat` table and every ban made or lifted in the window was
    undone. A first run's revert also left the DMZ's VLAN up and addressed with
    no policy on it. And Debian's `nftables.service` flushed everything not
    only at a hand-run restart but at every nftables upgrade, which its package
    try-restarts. The revert now snapshots and restores `table inet gateway`
    and `table ip gateway_nat` alone and takes down what its units brought up,
    and the unit stops through a drop-in that deletes those two tables. Still
    open: none of it has run on trixie's nftables 1.1.3 and iptables 1.8.11, or
    on the Pi.
21. ~~**The `forward` chain's `oifname { "gw-…" } accept` has no
    `ct status dnat`.** It accepts any packet routed to a container bridge, not
    only published ports. A LAN host that adds `ip route add ${DOCKER_SUBNET}
    via ${PI_LAN_IP}` may reach container ports that were never published, the
    CrowdSec LAPI among them. The LAPI is published on `127.0.0.1:808` only,
    precisely to keep it off every real interface (§5). Whether Docker's own
    protection against direct routing, added in Engine 28, drops such packets
    first has not been checked on the Pi: read `docker version` and
    `sudo nft list table ip raw`. The standby is built the other way from the
    start: every grant in its `forward` chain is `ct status dnat` plus a port.
    Adding `ct status dnat` to the accept here is a separate change, made
    through `dmz-setup.sh` once nothing is shown to rely on direct routing.~~
    **Closed**: see §5, the row on what `forward` admits into the container
    bridges: `gateway.nft.tmpl`'s bridge, `docker0` and DMZ accepts require
    `ct status dnat`, `forward` drops what was first addressed to `127.0.0.0/8`
    above them all, `wg0` is granted by port and out-interface alone (§5, the
    peer row, then its accept named `${LAN_IF}` and `${DMZ_IF}`), and
    `validate.sh`'s rule-order walk fails each undone. Measured on a testbed,
    not on the Pi: Docker 29.8.1 over iptables 1.8.11 (nf_tables) and nftables
    1.1.3, as Alpine builds them in netshoot v0.14, on kernel 6.18 rather than
    trixie's 6.12, with the five networks made as `host-prep.sh` makes them, its
    `daemon.json` and sysctls, wg-easy 15.4.0's PostUp, the rendered ruleset
    loaded by `nft -f`, and a LAN host, a DMZ host and a peer each in a
    namespace of its own, `${DMZ_IF}` and `wg0` being veths of those names.
    Every verdict was read from `nft monitor trace`. `gw_ddns`, added after the
    measurement, was not on the testbed: it is held to the same accept, which
    the rule-order walk checks on it as on the five. Under Docker's defaults
    every packet routed at a container's address was already dropped, before
    this change as after it: on the three non-internal networks in `raw`
    `PREROUTING`, which `forward` never saw, and on `gw_identity` and
    `gw_socket`, which are internal and get no raw rule, in `DOCKER-INTERNAL`
    after `forward` had accepted it. With `allow-direct-routing`, and again with
    `DOCKER_INSECURE_NO_IPTABLES_RAW=1`, a LAN host and a peer reached the
    LAPI's 8080 and Traefik's 443 at the containers' own addresses, a LAN host
    `docker0`'s published port too, and a DMZ host Traefik's 443 and
    AdGuard's 53. With the change `forward` dropped each of them. With
    `DOCKER_INSECURE_NO_IPTABLES_RAW=1` a LAN host that routed `127.0.0.1` via
    the Pi also reached the LAPI at `127.0.0.1:808` through the bridge accept,
    `ct status dnat` or not, and Kuma, sending the same to its gateway, through
    the `iifname` accept. With the loopback drop both stopped at it. Under
    Docker's defaults its own `raw` rule stopped both first, but not a LAN
    host's `127.0.0.1:443`, which reached Traefik, published on every address,
    until the loopback drop took it. The 40 other flows tried, published ports
    from the LAN, the media VM, the DMZ and peers, LAN to DMZ, peers to the LAN,
    the DMZ and the internet, container egress, same-bridge traffic on all five
    bridges, hairpin and cross-bridge DNAT, `docker0`, the host to
    `127.0.0.1:808`, and the refusals already in place, ended the same before
    and after under Docker's defaults, `allow-direct-routing` and
    `DOCKER_INSECURE_NO_IPTABLES_RAW=1` alike, and so did eight with failover
    on. Same-bridge traffic does traverse `forward`, `iif` and `oif` both the
    bridge, because Docker sets `bridge-nf-call-iptables` while the userland
    proxy is off (`enableBrNfCallIptables`, `bridge_linux.go` at
    docker-v29.8.1). On the testbed's DNAT'd connection to Traefik,
    `ct status dnat` and `ct status != dnat` each counted all eight packets,
    `ct status == dnat` and `ct status { dnat }` none. Still open: traffic from
    one bridge to a container's own address on another is accepted here by
    `iifname` and stopped only by Docker. With `allow-direct-routing` a
    `gw_edge` container reached the LAPI that way. On the Pi, apply it with
    `dmz-setup.sh`, and inside its 120-second window, before typing `keep`, show
    that the paths it rewrote still work, as docs/05-router.md §9 does: from a
    WireGuard peer, `curl -so /dev/null -w '%{http_code}\n'
    https://media.${DOMAIN}` (200 or 302), `dig @${PI_LAN_IP} example.com`, and
    a connection to the internet, while one to a LAN host times out. From a DMZ
    host, `dig @${PI_LAN_IP} example.com` and `curl -sI https://www.${DOMAIN}`
    (403 from Traefik). `make smoke` sends nothing in from either. Then run
    `podman version`. Under Docker, `sudo nft list table ip raw` listed
    Docker's own drops of direct access, one per container on a non-internal
    network and one for the LAPI's loopback port, which netavark has none of.
    Run `make validate` and `make smoke`. Last, from an `${ADMIN_SUBNET}` host with
    `sudo ip route add ${DOCKER_SUBNET} via ${PI_LAN_IP}` for the duration, run
    `nc -zv -w 2` to `gw-docker-socket-proxy`'s address on port 2375. It must
    time out, now at `forward`: the `dropped-forward` counter in `sudo nft list
    chain inet gateway forward` rises and `journalctl -k` shows
    `nft-forward-drop` with `OUT=gw-socket`.
22. ~~**`filters.tsv` probably loads the AdGuard DNS filter twice.**~~
    **Closed**: see §5, the row on the blocklist file. Confirmed against
    v0.107.79 in a container, with the lists served from a local mirror of
    their repositories' published branches, because `adguardteam.github.io` was
    out of the test host's reach. Its setup wizard enables `filter_1`, the
    HostlistsRegistry `filter_1.txt` (`internal/home/config.go` L551-L556), and
    the old `adguard-filters.sh` then added the AdGuardSDNSFilter `filter.txt`
    beside it: both enabled, at 177,794 rules each. HostlistsRegistry compiles
    `filter_1` from that one source
    (`filters/general/filter_1_DnsFilter/configuration.json`), and the two
    files held the same rules on 2026-10-03. `filters.tsv` now names
    `filter_1`'s own URL, so a fresh install finds it present and adds nothing.
    `adguard-filters.sh` counts a copy at the source address as the list too,
    enabled or not, so it adds no `filter_1` where the operator turned the list
    off or deleted `filter_1`, nor to an older configuration whose `filter_1`
    is the source address itself, as in AdGuard's `internal/configmigrate` test
    data. While `filter_1` is enabled it disables every enabled copy at the
    source address, never the other way round. Addresses compare without case
    in scheme and host, and without a default port, query or fragment, and
    `validate.sh`, reading both from `adguard-filters.sh`, refuses the source
    address in `filters.tsv` and `filter_1`'s spelt any other way. Whether
    GitHub Pages serves each such spelling is unverified. AdGuard would hold
    any it can download as another list. A second run changes nothing. The
    sync never copies the Pi's blocklists to the standby
    (`FEATURES_FILTERS_BLACKLIST: "false"` in `stacks/dns.yaml`, adguardhome-sync
    v0.10.2 `internal/sync/action-general.go` L106-L124 writes the replica's
    blocklists only with that switch on), so the change stays on the Pi, and
    the standby still switches the same `filter_1` URL off for its memory
    budget. Operator: after the next `make adguard-filters` on the Pi, read
    `/control/filtering/status` (docs/07-standby.md §11, drill 9) and confirm
    one enabled AdGuard DNS filter: `filter_1.txt`, or the copy at
    `AdGuardSDNSFilter/Filters/filter.txt` where `filter_1` was disabled or
    deleted on purpose.
23. ~~**The standby's AdGuard API is cleartext HTTP** (§5).~~ Closed, as laid
    out: the standby's `adguard-setup.sh` makes a certificate on the Zero for
    `${STANDBY_LAN_IP}` and applies it through `/control/tls/configure` on 3443,
    with DNS-over-TLS and DNS-over-QUIC at 0. Only the certificate comes here,
    as `STANDBY_ADGUARD_CERT`, pinned in the sync container with `SSL_CERT_FILE`
    and `SSL_CERT_DIR` (`stacks/dns.yaml`) and in `standby-sync.sh`, and
    `FEATURES_TLS_CONFIG` stays `"false"`. Plain HTTP to the standby is dropped
    in `standby_forward` and refused by `validate.sh` (§5, the HTTPS row). What
    it costs is a certificate lifecycle: two years, renewed on the Zero, copied
    here by hand, with `make smoke` failing on both hosts for the last 30 days.
    Not yet run on the hardware: docs/07-standby.md §11, drill 10.
24. ~~**Docker states that nftables rules beside it are unsupported.** Its
    Debian install page says "Firewall rules created with nft are not
    supported on a system with Docker installed", and names `DOCKER-USER` as
    the supported hook (docker/docs `engine/install/debian.md:34-37`). Both
    hosts nonetheless run their own `table inet` with a `forward` hook at
    `filter - 10`, which works mechanically: a drop there is final, and an
    accept still meets Docker's own `FORWARD` chain. Docker's nftables-backend
    documentation itself recommends separate tables of that kind
    (`firewall-nftables.md:49-60`). The risk is a future Engine release that
    changes this, with no obligation on Docker to keep it working. The
    standby's `host-prep.sh` asserts that the firewall backend is iptables and
    that iptables is the nf_tables build, so a changed default is at least
    noticed there. ~~Nothing on this Pi checks either.~~ **Closed**: see §5,
    the row on Docker's firewall backend: this Pi's `host-prep.sh` asserts
    both, and `ip6tables` too, and refuses a `daemon.json` that selects
    another backend. The arrangement Docker calls unsupported stands, and a
    release that changes it within the iptables backend is a change neither
    check can see.~~ **Closed on 2026-11-27**: the Pi and the standby run
    Podman, whose netavark keeps its rules in a table of its own through its
    nftables driver, `inet netavark`, and the gateway's `table inet` at
    `filter - 10` meets netavark's chain, whose policy is accept
    (docs/02-networking.md, Interaction with netavark).
25. ~~**`authentik-blueprints.sh` reaches into Authentik's own modules.** Its
    comparison reads the models, the setup flag, the brand
    `get_brand_for_request` picks for `auth.${DOMAIN}` and the default flow's
    blueprint inside the image, and its apply disables the bootstrap blueprint's
    instance and drives the blueprint `Importer` and records `BlueprintInstance`
    status as the worker's task does, where `ak apply_blueprint` records nothing
    and took minutes before deadlocking. Both are internal to Authentik,
    verified at 2026.8.3 and run again at 2026.8.4 (§7f) and 2026.8.5 (§7j). An
    Authentik bump therefore re-runs, on a scratch database: a fresh start,
    `authentik-blueprints.sh`, `--check`, and one drifted value converged. A
    change there fails the `authentik` step and `make smoke` as Authentik that
    could not be read or applied. It cannot pass silently. A change to
    Authentik's own profile scope does not fail that step, whose converge cannot
    follow it: `--check`, and so `make smoke`, names it, and the copy in
    `access.yaml` then takes upstream's new code and keeps its `sso-` prefix
    (§5).~~ **Closed by decision**: see §5, the row on the scripts that drive
    Authentik's and Uptime Kuma's internals.
26. ~~**`uptime-kuma.sh` drives Kuma's socket.io API**, the one its UI uses,
    which Kuma does not document as stable: the events, their arguments, the
    fields `editMonitor` copies and the order of the first messages after a
    connection (Kuma drops any event sent before its `info`) were read from
    2.5.5's `server/server.js` and verified against 2.5.5, then 2.5.6. A Kuma
    bump therefore re-runs, on a scratch volume: a converge from empty,
    `--check`, a monitor edited and removed in the UI converged, and `--push`. A
    change fails the monitors step and `make smoke` as Kuma that could not be
    read. It cannot pass silently. At 2.5.6 (2026-10-10) `server/server.js`,
    `server/client.js`, `server/socket-handlers/` and `server/model/` are
    byte-identical to 2.5.5's, and every event the script sends or listens for
    is there. Run against `louislam/uptime-kuma:2.5.6-slim-rootless` with the
    stack's flags: a converge from empty made the account, the settings, every
    group and monitor, and the status page. `--check` was clean. A monitor
    renamed with its interval changed, and another deleted, both through the
    UI's own events, were named by `--check` (exit 1) and put back by the next
    converge, after which `--check` and a second converge changed nothing.
    `--push gateway-backup` exited 0 and its monitor's newest beat read up,
    `OK`, while a push for a job nothing declares exited 1. `heartbeat.sh`'s
    read of the newest heartbeat row worked on that database. At 2.5.7
    (2026-10-24) the four are byte-identical to 2.5.6's,
    `server/monitor-types/tcp.js` the only server file changed, and the walk
    passed again, over 2.5.6's data and from empty (§7l). At 2.5.8 (2026-10-27)
    `server/server.js` and `server/model/monitor.js` each lost the one line that
    carried `expectedTlsAlert`, 2.5.7's TCP TLS field, which nothing here sends.
    `server/client.js` and `server/socket-handlers/` are 2.5.7's, every event
    the script sends or listens for is there, and the walk passed again, over
    2.5.7's data and from empty (§7q). At 2.5.9 (2026-11-03) `server/server.js`
    and the socket handlers changed only the module their response cache comes
    from. `server/client.js` is 2.5.8's, and the walk passed again, over 2.5.8's
    data and from empty (§7u). At 2.5.11 (2026-11-13) nothing under `server/`
    changed but the embedded MariaDB's stop and its password reset, which SQLite
    never reaches, and the walk passed again, over 2.5.9's data and from empty
    (§7z). At 2.5.12 (2026-11-19) jsonata runs in a sandbox of its own and
    nothing else under `server/` changed but where it comes from, and the walk
    passed again, over 2.5.11's data and from empty (§7ae).~~ **Closed by
    decision**: see §5, the row on the scripts that drive Authentik's and Uptime
    Kuma's internals.
27. ~~**Squid's entrypoint repeats the end of its logs when Pebble restarts
    Squid.** The rock's `/usr/local/bin/entrypoint.sh` brings Squid's logs into
    Pebble with `tail --follow=name --retry` on `access.log`, `error.log`,
    `store.log` and `cache.log`, and `tail` begins with the last ten lines of
    each. Every start of the container, a restart of its unit, a host reboot and
    Pebble's restart of a failed Squid among them, therefore puts up to ten
    access-log and ten `cache.log` lines into Dozzle and the archive again. The
    lines Squid writes while it stops reach Docker only through that repeat
    (observed). A recreated container, as `make render` and an image update
    make, starts with empty logs, because `/var/log/squid` is not a volume.
    `container_stream` files a repeated line by its own stamp (§5). One older
    than `LOG_RETENTION_DAYS`, as after Squid has been idle or stopped that
    long, therefore recreates the day directory `gateway-log-prune` removed,
    holding only repeated lines. The prune goes by a directory's mtime, which is
    then the repeat's, so it keeps that directory another `LOG_RETENTION_DAYS`
    (observed). A line without a stamp keeps the time of the repeat, so a start
    after midnight files it under the new day, marked `gw_time_from: docker`: an
    indented continuation, the resource summary Squid writes when it stops
    (`PrintRusage`, `src/tools.cc` L328-L342 at `SQUID_7_2`), and a `cache.log`
    line stamped in the hour repeated when daylight saving ends. `error.log` is
    written by nothing at that tag, and `store.log` only with `cache_store_log`,
    which defaults to `none`, so their tails stay silent. Ending the repeat
    means replacing the image's entrypoint, and a `tail` started at the end
    would lose the stopping lines instead. Pruning by the day a directory names,
    not its mtime, would remove a recreated one at the next run. None of these
    is done. Under Podman each start of the unit is a new container: Quadlet
    runs it with `--replace --rm` and its stop removes it (Podman 5.4.2's
    generator, read on 2026-11-30), so a restart of the unit and a host reboot
    begin with empty logs and repeat nothing. Only Pebble's restart of a failed
    Squid, inside a container still running, repeats its tails. The lines Squid
    writes as it stops are no longer repeated at the next start, as the
    container is gone, and whether its `tail` passes them on before it ends was
    not run.~~ **Done** on 2026-12-02: Squid writes `cache.log` and its access
    log to stderr, which Pebble passes on as each line is written, and keeps a
    copy of the access log for `cache-report.sh` under a name no tail follows,
    so the tails have nothing to repeat, and the lines Squid writes as it stops
    reach the log (§5, the row on Squid's logs). Run, those lines were what this
    item had left: as the gateway ran Squid, Pebble's stop ended the tails
    before Squid wrote them, so under Podman they were lost. The prune goes by
    the day a directory names, so a day a repeat recreated goes at the next run
    (`log-prune.sh`). Both run on 2026-12-02 (§7bc).
28. ~~**Homarr's sign-out ends Homarr's session and the outpost's, not
    Authentik's.** media/ sends it to
    `https://mediahub.${DOMAIN}/outpost.goauthentik.io/sign_out`, which ends the
    outpost's sessions for `mediahub` and the provider's tokens and shows
    Authentik's "logged out" page, as §7a item 5 reads from 2026.8.3's source.
    Authentik's own session lives on until that page's "Log out of authentik",
    so the next load of `mediahub.${DOMAIN}` passes without a second factor. Two
    more costs of forward auth in front of an application that signs in itself,
    both accepted: an outpost session that lapses while a board is open turns
    the board's fetches into redirects until the page is loaded again, and
    Homarr reads an account's groups only at sign-in, so a member removed from
    `jellyfin-users` keeps that board until Homarr's session ends, up to the 12
    hours media/ sets. The sign-out was run against Authentik 2026.8.3 with the
    blueprints applied and a stand-in for Homarr's image (media/ AGENTS.md
    section 8): Homarr's Log-out landed on Authentik's "You've logged out of
    Homarr forward auth" page, which offers "Log out of authentik", and the next
    load of the dashboard, then at `home.${DOMAIN}`, signed straight back in
    with no second factor asked. The other two were not run against Authentik.~~
    **Closed by decision**: see §5, the row on Homarr's sign-out.
29. **The IoT network's router half is configuration this repository cannot
    render or validate** (docs/09-iot.md). Its Pi and standby halves were
    closed on 2026-10-07 by `IOT_SUBNET` (§5): the segment is declared,
    confined on the Pi to AdGuard, answered by the standby while it holds
    `${DNS_VIP}`, named by `make inventory`, and checked by `client-check.sh`
    run from inside it. Three limits stay open. Whether this unit's firmware
    expresses the one-way rules, statefully, and a port-scoped rule to the
    WAN is read from TP-Link's FAQs, not seen: docs/09-iot.md §10.2 shows the
    first, §10.1's `dig @1.1.1.1` the second. That the standby's `.env` names
    the Pi's `IOT_SUBNET` is checked by neither host, since neither reads the
    other's `.env`. The Pi's validate says so. And the access point's
    configuration is in no backup (§7.14). Since 2026-11-23 the access point
    hangs off the Omada switch, whose VLANs are in no backup either.
30. **Partly closed: the geoblock's list was fetched from here, and never
    built on a Pi** (§5). `download.db-ip.com` was refused by this
    environment's proxy, so `geo-allow.sh` was proven against files written
    in DB-IP's documented `start,end,country` form. On 2026-11-30 it fetched,
    and November's list, 4.6 MB and 732,796 ranges, built Australia's set
    with `geo-allow.sh`'s own builder: 12,277 IPv4 prefixes holding
    57,061,157 addresses, a 207,781-byte file, built in 0.67 seconds and
    loaded beside `geo.nft` in a scratch namespace in 0.06, on a 4-vCPU x86
    test host. 8.8.8.8 was refused and Telstra's 139.130.4.5 admitted
    (docs/records.md, its record of that day). A Pi's build time is still
    unmeasured, and the first `make schedule` with `GEO_ALLOW` set shows it.
    A file in another form fails the build rather than loading. The kernel the proofs
    ran on has no IPv6, so `geo_input`'s IPv6 drop was loaded, never sent a
    packet, and the restore unit ran under a user manager, not the Pi's
    system one, whose services order after `sysinit.target` and
    `basic.target` instead, so at boot it runs once those are reached,
    later than `nftables.service`, with every country admitted meanwhile.
    What the list gets wrong is DB-IP's to correct, and an Australian
    address placed abroad is refused until it is. The geoblock admits any
    Australian address by design, and the router's own country filter
    (docs/03-security.md) was not examined.
31. **security.txt reaches no outside reader** (§5). It is served where every
    route here is, to the LAN and the peers, and RFC 9116's audience is
    outside. Publishing it is the operator's: copied to a public site of the
    domain's, or served by Cloudflare at the public zone's edge, which needs a
    proxied hostname that is not `WG_HOST` and was not verified, its
    documentation being out of reach from here (docs/03-security.md). A copy
    published elsewhere is not checked by `make smoke`, so its `Expires` is
    renewed by hand when this one is.
32. ~~**Forward auth refuses the apps and personal VMs' non-browser clients, and
    no carve-out is made.** Every route to both VMs carries forward auth, which
    answers anything that is not a browser holding the outpost's cookie with a
    redirect to `auth.${DOMAIN}`. So linkding's browser extension and mobile
    apps, which send `Authorization: Token <key>` across origins, Monica's
    CardDAV and CalDAV at `/dav` and its REST API, Ghostfolio's and Actual's
    APIs, `@actual-app/api` scripts run from elsewhere and any phone app all
    fail. A top-level navigation, such as linkding's bookmarklet, works. Traefik
    never sends `Authorization` to the outpost (§5), so a token is no way past
    it either. A carve-out would be a router on the same host for those paths on
    a chain without forward auth, which is the path split §5 rejects for
    Jellyfin's API for the same reason: every exempted prefix is trusted to the
    application and drifts between its releases, and `validate.sh` fails a
    provider's `skip_path_regex`. Choosing one, for linkding's extension or
    Monica's phone sync, is a decision and a §5 row. The jobs
    selfhost- personal runs itself, its household mirror among them, talk to
    Actual on the VM, not through this Pi, and are unaffected.~~ **Closed by
    decision**: see §5, the row on clients that are not browsers. None is carved
    out.
33. ~~**A forward-auth session lapses after about an hour, and a single-page app
    open across it fails its background requests until reloaded.** No provider
    in `access.yaml` sets `access_token_validity`, so each takes Authentik's
    default, `hours=1`, and the outpost's cookie lives that long
    (`providers/oauth2/models.py` and `src/outpost/proxy/application/mod.rs` at
    2026.8.3, read). A navigation then signs back in silently from Authentik's
    own session, but a script's `fetch` gets a redirect to another origin and
    fails. Homarr already bears this (item 28). Actual and Ghostfolio, which
    sync in the background, now do too. Lengthening those providers' validity is
    a gateway decision not taken: a longer cookie is a longer replay for a
    stolen one.~~ **Closed by decision**: see §5, the row on forward-auth
    sessions. The hour stays.
34. ~~**Credentials in URLs stay in the local access log and the archive.**
    Actual's sign-in ends at `/openid-cb?token=<session token>`, a token that by
    default never expires, and Ghostfolio's at `/<language>/auth/<JWT>`, valid
    180 days. `remote_redacted` blanks both on the way off-box (§5, the Vector
    row), and the archive keeps them, as it keeps every credential in a URL,
    because CrowdSec's scenarios read the access log as written. Anyone who can
    read `gw_logs_archive`, or the live log, holds a session for each sign-in
    kept there. The option, not taken, is `observability.accessLogs: false` on
    the `actual` and `ghostfolio` routers, as `searxng` has, at the cost of the
    record for two routes. And a signed-out browser asking for a search is sent
    to `/outpost.goauthentik.io/start?rd=<that URL>` on `authentik-outpost`,
    which logs like every router, so its query may land in the log once there.
    Whether the 2026.8.3 outpost carries `rd` that way was not checked, and that
    router serves every host, so it was left alone.~~ **Closed**: see §5, the
    row on Actual's and Ghostfolio's routers. From 2026-11-30 neither writes an
    access-log line, so neither sign-in's session reaches the local log or the
    archive, run on Traefik v3.8.0 (§7ao). A signed-out request's URL is logged
    once on `authentik-outpost` and in the OAuth state on `auth.${DOMAIN}`, and
    blanked off-box from 2026-11-30, as the SearXNG row says.
35. ~~**The personal VM's Authentik side was never applied to Authentik.**
    Authentik's image could not be pulled where this was built, so the group
    `personal`, the twelve forward-auth providers, the four clients,
    `Personal email` and `Wallos household account` were checked by
    `authentik-blueprints.sh --expected`, by its comparison driven with a live
    state built from the declaration, and by `make validate`, never by an apply.
    The two mappings' expressions, `request.user.attributes` and
    `ak_is_group_member`, were read against 2026.8.3's source, not run, nor was
    the live read that now lists `personal`. Nametag's client, from 2026-12-02,
    is the same: the conditions that skip it with an empty secret were read in
    2026.8.7's source and judged by `authentik-blueprints.sh`, never applied.
    The first `make reload` on the Pi is therefore the first apply: run
    `make smoke` after it. Four things stay by hand and are named in PLAN.md §0,
    step 12. One is deleting the orphan `Apps VM` provider, which serves nothing
    once the outpost list is replaced, and another adding the couple to
    `personal`. The third is setting `email_verified: true` on each partner's
    account once their address is known to be theirs, without which Wallos signs
    nobody in. The fourth is the router's reservation and pool exclusion for
    `${VM_PERSONAL_HOST}`.~~ **Done** on 2026-12-02. Applied whole, if not read
    back, on 2026-12-01 (§7as). Then, from empty, the pinned Authentik 2026.8.7
    with the committed blueprints and the fixture's `.env` applied all three,
    and every entry of the personal VM's block was read back: the group, its 13
    applications each bound to `personal`, the 8 forward-auth providers each
    served by the outpost, the 5 clients confidential with the code grant alone
    and `Personal email`, Wallos's with its own mapping, and `actual-bot`
    deactivated. Both expressions ran, for two members of `personal` and an
    account outside it, through Authentik's test of a mapping. With Nametag's
    secret emptied the file applied, in place and from empty, and from empty its
    client and application alone were absent (§7bc). The four steps by hand stay
    in PLAN.md §0, step 12.
36. ~~**Some of the apps VM's utilities meet the gateway's headers and lose a
    feature.** `security-headers` sends `X-Frame-Options: DENY` on every route,
    replacing an app's own `SAMEORIGIN`, and IT-Tools' visual subnet calculator
    loads a page of its own in a frame, with no CSP `frame-ancestors` to
    override the header, so it is blocked. BentoPDF frames its PDF viewer too,
    but sends `frame-ancestors 'self'`, which browsers honour over the header.
    BentoPDF's Office conversions need cross-origin isolation, which it asks for
    itself with `Cross-Origin-Embedder-Policy: credentialless`, and Traefik
    passes through. Safari does not support `credentialless`, so there they
    likely fail. And SearXNG's OpenSearch one-click add and its suggestions fail
    behind forward auth, so the engine is added by hand as
    `https://search.${DOMAIN}/search?q=%s`. The headers were run through Traefik
    v3.7.14 with this `security-headers` in front of BentoPDF 2.8.8 and IT-Tools
    2026.9.27. No browser was tried. A `SAMEORIGIN` variant of
    `security-headers` for those routes would restore the frames. It is a
    decision about one header on one chain, not taken.~~ **Closed**: see §5, the
    row on IT-Tools' frames. From 2026-11-30 IT-Tools' router is on
    `chain-household-sameorigin`, which sends `X-Frame-Options: SAMEORIGIN`, so
    the frame of its own is allowed, run on Traefik v3.8.0 with no browser
    (§7ao). BentoPDF's Office conversions in Safari and SearXNG's OpenSearch add
    are accepted there, the first a browser's limit and the second forward
    auth's, with no route carved out.
37. ~~**The sibling parity was first proved against checkouts still being
    built.** The real apps/ and personal/ have no `.env`, as no checkout does,
    so their shared values, profiles and client secrets are compared only in
    scratch copies given one (§7b). Their docs exist now, and docs/08-proxmox.md
    section 10 matches them: each VM's docs/01-proxmox.md gives its settings,
    and its `make proxmox-firewall` prints Proxmox's firewall. Its reading has
    limits worth knowing. A service's scopes are compared only where it sets a
    variable ending in `SCOPE` or `SCOPES`, so Actual's fixed `openid email
    profile` is not read, while linkding's default is, since personal/ names it
    as `OIDC_RP_SCOPES` for this comparison. A routed service that names another
    route's host in its environment fails, which none does today but a future
    cross-link would. A healthcheck that names no `http://127.0.0.1` or
    `localhost` URL leaves that monitor's path, and Traefik's health check's,
    uncompared, with a note, as for four of the media VM's. Monica's `/login`
    health path rests on reading laravel/ui's `showLoginForm` at 4.1.2, a plain
    form before its first account and after. It was not run with a database. A
    client's return path is compared where a `*_REDIRECT_URL` or
    `*_CALLBACK_URL` names it, or, for Actual, Ghostfolio and linkding, as the
    app builds it (§5, the personal clients' row). For any other app that names
    none, it is noted, not compared.~~ **Closed by decision**: see §5, the row
    on the sibling parity's reading.
38. ~~**What Traefik answers itself leaves no access-log line.** Traefik v3
    logs a request to one of its internal services only under
    `accessLog.addInternals`, which is off here. So the 418s of
    `homarr-refused` (Homarr's MCP endpoints and discovery documents, an API
    key or an `Authorization` header) and of `recovery-refused` (a VM asking
    for `traefik.`, `dns.` or `vpn.${DOMAIN}`), every request to Traefik's
    dashboard and the redirects to HTTPS reach neither CrowdSec nor the
    archive, and the probes a review would look for are not kept. Turning it
    on was weighed on 2026-10-16 and left until it can be run: it logs
    `ping@internal` too, which Traefik's health check asks every 30 seconds
    and Homepage's status and Uptime Kuma's monitor ask besides, each a line
    CrowdSec parses and Vector archives, so it wants the `ping` entry point's
    `observability.accessLogs: false` beside it. Neither was run against
    v3.7.14 here. Set both once a run shows the 418s logged and the pings
    not.~~ **Closed**: see §5, the row on what Traefik answers itself.
    Both were set on 2026-10-17, once a run of v3.7.14 on this repository's
    rendered configuration showed the 418s and a redirect logged with them, and
    no ping, Docker's health checks included (§7e).
39. ~~**A forward of 53 put on the router by mistake would make AdGuard an
    open resolver.** `gateway.nft`'s drop of a source outside `lan_nets`
    arriving on `LAN_IF` covers the bridges' 80 and 443 alone, against a
    forward put back by mistake. AdGuard's 53 is published on `PI_LAN_IP` the
    same way and admitted as forwarded to a container, so with a forward of
    53 the internet would get the household's rewrites and filtering, and
    only the router's one forward of WireGuard (§5) holds that. Adding 53 to
    the drop was weighed on 2026-10-16 and not done: a routed segment's DNS
    also comes from outside `lan_nets`, and docs/09-iot.md relies on it
    working with no change on the Pi while `IOT_SUBNET` is unset. A narrower
    rule, refusing 53 from a source that is not private, would close it and
    keep that working. It is a new rule, wanting its own packet walk in a
    namespace and docs/09-iot.md beside it.~~ **Done** on
    2026-12-02: the narrower rule, refusing 53 on `LAN_IF` from every
    source outside 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16, below the
    drop of callers outside `lan_nets` to Traefik and above the bridges'
    accept (§5, the row on AdGuard's 53). `validate.sh` walks it both ways,
    and in scratch namespaces the LAN and a routed segment were answered
    and the internet and CGNAT's range refused (§7bc).
40. ~~**The media VM's environment sits in Dozzle's memory.** Its agent sends
    every container's environment to Dozzle as inspect returns it, values
    included: the \*arrs' keys, qBittorrent's password, the databases'
    passwords. Dozzle shows the names alone while `DOZZLE_ENABLE_SHELL` is
    false, which `validate.sh` holds, so the values are readable by code running
    as Dozzle, or as root on the Pi, as the Pi's own containers' environments
    already are through its socket proxy. The media VM's proxy refusing inspect
    broke the agent's view of every container, health and ports included (media/
    AGENTS.md section 5). A secret passed to a container as a file does not
    travel: since 2026-10-17 the VPN's private key reaches gluetun so, a file
    only root reads on the VM, and the rest could follow where their images read
    one.~~ **Closed by decision**: see §5, the row on Dozzle's agent and the
    media VM's environment.
41. ~~**Whoever reaches Dozzle reads the media VM's logs.** Dozzle asks no
    one to sign in (`none`), and every container on `gw_edge` and
    `gw_socket` reaches it directly, as do the administrators past
    `chain-admin` (docs/03-security.md, "Dozzle"). With the agent each of
    them reads every media container's logs as it reads the Pi's, pushes
    a notification rule the agent then runs, and can link a Dozzle Cloud
    account whose tools read every host's logs through Dozzle
    (`cloudLinkOwner` in `internal/web/cloud_link_state.go`,
    `internal/cloud/tools_logs.go` at v11.3.2).~~ **Done** on 2026-10-17,
    by decision: see §5, the row on Dozzle's networks. Dozzle is
    on `gw_logs`, internal, with Traefik and Uptime Kuma alone, and on
    `gw_dozzle`, alone, which reaches the VMs on 7007 and 2375 and nothing
    else, so no Cloud either. It reads Docker through a proxy of its own.
    What remains is the administrators past `chain-admin`, Kuma, which
    monitors it there, and root on the Pi, through Docker: the host's own
    traffic to Dozzle's port is dropped. The values in item 40 stay hidden
    from them while the shell is off, which `validate.sh` holds.
42. **Work-issued devices are LAN members.** On the household passphrase an
    employer's laptop holds every grant of docs/06-segments.md §1:
    `trusted_admin`'s login prompts on sshd and wg-easy's API while the
    narrowing is off, every port of every DMZ host, `lan-only`, the CrowdSec
    whitelist and `clientTrustedIPs`, and Squid. Its endpoint agent may
    inventory the household for its employer, and the household's AdGuard
    logs the employer's lookups. docs/10-work-devices.md plans a network of
    their own, VLAN 40, routed by the ER7206 and closed in both directions,
    with public resolvers and nothing asked of the Pi. Three of its nine
    decisions were taken on 2026-10-25 and 26 (§7p): that network, one
    802.1Q switch where the work docks are, and a work SSID on the
    household's new Omada EAP723. The switch went in on 2026-11-23, an Omada
    managed switch with both docks on it (§7ak). Six decisions are open, and
    the network itself is not built, so until the switch's VLANs are set the
    docks are on VLAN 1 like every other port.
43. ~~**The architecture review's findings are open**
    (docs/architecture-review.md, 2026-11-06). Twelve, ranked. The design itself
    stands. Those that reach this Pi: the host's operating system is outside the
    repository, with no unattended security updates and no SSH policy but the
    firewall's (F2). Nothing runs `validate.sh` or `smoke.sh` on a pull request
    (F3). Images are pinned by tag, not digest, and Uptime Kuma is rebuilt here
    at deploy (F4). The Pi is a single point of failure for all but DNS, its
    restore never timed (F6). This file mixes current state with its history
    (F7). Dozzle's and the standby's versions are held equal by reading sibling
    directories (F9). Status is up or down only (F10), and secrets reach
    containers through the environment (F11). §5 of that page is the path, §6
    what is the operator's to decide. Each closes as its remedy lands, as the
    gaps above do.~~ **Worked on 2026-11-06, but for what is the operator's**:
    the review's §8 gives each finding's resolution and its commit. What is left
    on this Pi: `ADMIN_SSH_KEYS` in its `.env` before the next host step, and
    its `HOST_REBOOT_TIME` (F2). It needs `RENOVATE_TOKEN`, `ESTATE_DOMAIN` and
    a `read:packages` token (F4), the cold spare, with its rehearsal timed (F6),
    and `BACKUP_OFFBOX_REMOTE` set (F1). `AUTHENTIK_BOOTSTRAP_PASSWORD` and
    `WG_ADMIN_PASSWORD` are still to be replaced after setup with values that
    open nothing (F11, docs/secrets.md).
44. **The security audit's open findings reach the estate**
    (../docs/security-audit-2026-11-16.md). Those this Pi holds: a branch that
    edits the images workflow to ask for `packages: write` can still publish
    under a reference a reviewed change will compute, which only the operator's
    settings close (finding 3). Since 2026-11-17 only `main` publishes, and a
    branch's own `images.sh` cannot (§7ac and §7ad). No service but the
    standby's AdGuard has a memory limit (finding 7, decided against until each
    is measured on its host), though every service has a PID limit since
    2026-11-16 (§7ac). wg-easy keeps the engine's default set in the host's
    namespace, `NET_ADMIN` and `NET_RAW` added since Podman's leaves `NET_RAW`
    out, waiting for a run on the Pi (finding 8). Uptime Kuma's jsonata 2.2.0
    and protobufjs 7.2.6 carry code-execution CVEs on input only its declared
    monitors give, though since 2.5.12 jsonata runs in a sandbox of its own
    (finding 5, §7ae). 2.5.13, the pin since 2026-12-02, bundles the same two
    and node-tar 6.2.1, by its `package-lock.json`, and the image built here
    changes only the page's files. Its capability finding is closed (§5, the
    `NET_RAW` row, §7ab). The page gives each one's options. The audit of
    2026-11-21 (../docs/security-audit-2026-11-21.md, finding 7) found each as
    it was, and added nothing this Pi holds open but CrowdSec v1.8.2's
    `x/net/html`, a denial of service at worst, which its next release brings up
    (its finding 6, §7aj).
45. **sudo-rs has not yet run on a host.** `tools/sudo-rs.sh` passed its 81
    checks in a Debian 13 container (`tests/sudo-rs.sh`, §7al), but has not
    run on a Pi, on Raspberry Pi OS, or on a VM under systemd and over SSH.
    Each host's next `make reload`, or the standby's `make setup`, is its
    first run there. If sudo-rs refuses the host's policy, the original
    stays and `make smoke` fails with the reason. If sudo-rs misbehaves once
    in place, `sudo tools/sudo-rs.sh --undo` puts the original back. If sudo
    fails outright, a VM's root password at its console is the way in, and
    so is `qm guest exec` on the Proxmox host. A Pi's root has no password,
    so its way in is its SD card. Closes with a host's first run, recorded.
46. **The stacks have not run whole under Podman on the Pi** (2026-11-27).
    Run on Podman 5.4.2 in a Debian 13 test host (the estate's
    docs/podman.md): the units and their wait for health, fixed addresses
    and hosts lines on networks with no name service, netavark's DNAT
    keeping a client's address, the host's own connection keeping its own,
    the API the proxies read and what it answers unconfined, the LAPI's
    loopback port held by conmon, each network's default route ranked by
    name, a unit refusing to start without its external volume, and
    Podman's errors for a missing network, bind source, held port and
    address the host lacks. Through the three proxies' own units and
    policies: Traefik's Docker provider building a route from a label,
    Vector's `docker_logs` reading a container's lines, Homepage's status
    and stats, and Dozzle's hub, with an agent. Traefik and Dozzle list no
    container at all while an internal network has no gateway, so each
    network is made with one now (docs/podman.md), and the drop of what a
    container on an internal network sends to its bridge's address for a
    published port was run with that bridge forwarding and without. On
    2026-11-28 the whole install ran there, `setup.sh` step by step as its
    operator with sudo, on a test host given the Pi's addressing: packages,
    preflight, validate, host, firewall (applied and kept), stack,
    authentik, monitors and schedule, then the health check, a backup and
    its drill, and `make smoke`, 35 checks passing. AdGuard, Authentik with
    Postgres, Dozzle, Homepage, security.txt, Uptime Kuma and Vector came up
    healthy, and the three proxies, Squid, Unbound and `config-render`
    running, each on its real unit under Podman's default capabilities. It
    found four faults, since fixed: the preflight asked the operator's own
    Podman for the architecture, Uptime Kuma's build named its base with no
    registry, `smoke.sh` ran its probes through `timeout pm`, which runs no
    shell function, and the stack step pulled images it held. Later that day
    a relay passing only named hosts (Traefik's plugin catalogue, CrowdSec's
    hub, packagecloud.io and Debian's archive among them) let the rest run:
    the stack step with all 18 units up, then authentik, monitors, vpn,
    bouncer, failover (off), schedule and filters, and `make smoke`, 59
    checks passing. Traefik loaded its plugin and routed on 443, the plugin
    and the host bouncer pulled decisions, a ban dropped a datagram forged
    from its address, AppSec answered with 213 virtual patches, CrowdSec
    attributed a Traefik log line to its client, and wg-easy applied its
    legacy iptables hooks and agreed with `.env`. wg-easy ran on wireguard-go,
    through a TUN device given to the test host alone, whose kernel has no
    WireGuard. It found one fault, since fixed: `smoke.sh` read the empty
    `acme.json` Traefik keeps until its first ACME save as a missing volume.
    Not run there: ACME's issuance and Unbound's recursion, the relay
    answering DNS itself, and so the blocklists' downloads, the kernel's
    WireGuard, keepalived's failover with the standby, the DMZ's VLAN, the
    PID limits, and every service on arm64. `make setup` then `make smoke` on
    the Pi is the proof of each.
47. ~~**Nothing refuses an operator's Podman settings read after the
    estate's.** Podman reads every file in `containers.conf.d` in order, and
    one after `50-selfhost.conf` can undo a key of it: the firewall driver,
    the containers' resolvers, `default_sysctls` or the journal for logs.
    Under Docker `host-prep.sh` refused a `daemon.json` key that contradicted
    the design (§5, the row on the estate's Podman settings). An undone key
    shows only where a check happens to look: `make smoke` fails a relay in
    front of the ports and another holder of the LAPI's port, and names
    nothing else.~~
    **Closed**: from 2026-11-30 the host step refuses each key of the
    estate's that a `.conf` drop-in read after `50-selfhost.conf` sets
    otherwise, naming the file and the key, and on a rootless VM each one
    of the account's drop-ins, read after its `containers.conf`
    (`stack_conf_refuse_undone`, `tools/podman.sh`). One that sets a key to
    the estate's value, or a key the estate leaves alone, is left be. Run:
    Podman 5.4.2 took a later drop-in's `log_driver` over the estate's, and
    not an earlier one's nor a `.bak`'s, and the check refused the later
    drop-in undoing `firewall_driver`, a broken one and an account's
    drop-in giving other resolvers, and passed the rest (docs/records.md,
    its record of that day).
48. ~~**The Pi's own probe of a `lan-only` route passes now, and nothing
    uses that.** Under Podman a connection from the Pi to its own published
    port keeps `${PI_LAN_IP}` (observed), which `lan-only` admits, where
    Docker gave it a bridge's address that every route refused. So
    `make smoke` could ask from the Pi what only `client-check.sh` asks from
    a LAN client, Homarr's refusals at `mediahub.${DOMAIN}` among them (§5,
    the row on Homarr's MCP endpoints), and does not yet.~~ **Closed**: from
    2026-11-30 `make smoke` asks from the Pi that Traefik refuses Homarr's
    MCP registration, a discovery document and a request carrying an
    `ApiKey` header, 418 each, and names what any other answer means: 403
    `lan-only` refusing the Pi, 302 forward auth in `homarr-refused`'s
    place, 404 no router. Run on Traefik v3.8.0 with the routes rendered
    from the fixture: from an address on the LAN all three were 418, from
    one outside it 403, with `homarr-refused` taken out 500 from forward
    auth with no Authentik behind it, and with no media route 404, each
    named (docs/records.md, §7ao). The chain split, `lan-only` against
    `admin-only`, still wants a LAN client, as the Pi is one address.
49. **Passkeys and qui's sign-in have not run in a browser, on the Pi, or
    through Traefik's TLS and forward auth** (2026-12-01). The sign-in page's
    passkeys ran through Authentik 2026.8.7's flow executor, driven as a
    browser drives it, with a software authenticator: enrolment at the
    second-factor stage, sign-in by the passkey alone, a missing user
    verification refused. qui's sign-in ran end to end against the same
    Authentik, and qbit.<domain>'s failover on Traefik v3.8.0, each with the
    test host's addresses (docs/records.md, §7as). Not run: a browser's own
    conditional mediation and a real platform authenticator, a hardware key
    over USB or NFC, a phone's passkey across devices, and either sign-in
    from the LAN through the Pi's certificate and the outpost. Signing in by
    a passkey once on the Pi is the proof of the first, and opening
    qbit.<domain> after it of the second.
50. **Sign-in by Apple, by Google and by GitHub has not run against any of the
    three** (2026-12-02, GitHub from 2026-12-03). Apple's and Google's ran on
    Authentik 2026.8.7 in the sandbox (the estate's docs/sandbox.md), with one
    stand-in server for both providers, which Authentik's containers reached
    at the providers' own host names: a join by each from an invitation's
    page, the refusals without an invitation and with a spent one, each
    member's return with the second factor, then both switched off and on
    again (docs/records.md, §7bf). GitHub's ran there on 2026-12-03, against a
    stand-in at github.com and api.github.com: a join from an invitation's
    page with the login suggested, a return, the same account kept through a
    rename, the refusals of another account holding the old login and the
    source switched off and on again (docs/records.md, §7bg). Not run: Apple,
    Google and GitHub themselves, so neither the set-up at each that
    docs/01-install.md gives nor what each really sends back. The sign-in
    page's Apple button runs a script it loads from Apple, which has not run
    either. Nor has a browser posted Apple's answer back to Authentik: Apple
    sends it as a form from its own site, and that request carries Authentik's
    session only as the browser's rules for cross-site cookies allow. The
    first member to join by each provider in a browser on the LAN, then sign
    in by it from the sign-in page, is the proof of all three.
51. **PurpleCoral's look has been seen only in the sandbox's Chromium**
    (2026-12-03). It ran on Authentik 2026.8.7 in the sandbox (the estate's
    docs/sandbox.md), through a test Traefik with the gateway's own
    configuration: the sign-in, join and second-factor pages and every flow
    given a reef of its own, the library and the settings, light and dark, wide
    and phone-sized, and the admin interface with the styles and without them
    (docs/records.md, §7bi and §7bj). Chromium also drew it as a Pixel 7 and
    asked for less transparency, more contrast, forced colours or less motion,
    and gave its accessibility tree. In forced colours the fields and cards had
    no edge and focus showed nothing, which `look.css` now draws in the system's
    colours (§7bj). The tree named the flow card's logo "authentik Logo", text
    Authentik fixes in `web/src/flow/FlowExecutor.ts` at 2026.8.7, and the
    keyboard stopped, unseen, on the flow inspector's closed drawer. `look.css`
    now draws the logo again under the brand's title and hides the closed drawer
    (§7bk). Not seen: Firefox, Safari or a phone's own browser, none of which
    the sandbox holds, or a screen reader speaking, so whether each browser
    reads the logo by its new name is not known either. One thing stays as
    Authentik draws it. The sign-in carries three fields named only by their
    `autocomplete`, for a password manager to fill, in a form of their own
    placed far off the page (`IdentificationStage.ts`). Tab from "Log in"
    reaches the first, which sends focus back to the name field, so Tab circles
    the form and the list of languages is reached by Shift+Tab. Hidden from the
    keyboard, the fields would be hidden from the password managers too, so the
    mend is upstream's: the fields kept from the keyboard and the accessibility
    tree alike, as `tabindex="-1"` and `aria-hidden` would keep them. The first
    member to sign in on the LAN from a phone and from a computer, light and
    dark, is the proof of the rest.
52. **GitHub lets an administrator's token past both branches' rules**
    (2026-12-03). `main` and `dev`, the branch every host deploys, each take
    changes by pull request alone and refuse a force-push or a deletion, but
    their rulesets name no check that must pass and let the repository's
    administrators past them always. A token acts for the account that made
    it, so `RENOVATE_TOKEN`, made by an administrator, could push to `dev` past
    its rules, or open a pull request and merge it, which needs no approval
    (read from the rulesets, not tried). No host takes `dev` but at a person's
    `git pull`, which is what holds. The settings are GitHub's, not a file
    here. ../docs/estate-audit-2026-12-03.md, finding 7, weighs naming CI's
    jobs as checks `main` requires and running Renovate as an account of its
    own.
53. **The check of the sources `wg0` takes has run on stand-ins alone**
    (2026-12-03). `wg-easy-config.sh --check` read a database built from
    wg-easy 15.5.0's own migrations and a stand-in for `wg show`, in 11 cases,
    and the drop of IPv6 from `wg0` was loaded in a kernel without IPv6, so its
    seven IPv6 cases did not run (§7bl). The first `make smoke` on the Pi, with
    the household's peers, is the proof of the check. The drop stays unproven
    against a real IPv6 packet, which the Pi, with IPv6 off end to end, should
    never see.
