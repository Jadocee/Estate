# 7. Known gaps

Moved from AGENTS.md on 2026-11-06, unchanged, so that the briefing can be read
whole before any change. An item keeps its number, so a reference such as
"§7.19" reads here. A gap closes here, struck through, with what closed it. A
new one takes the next number. Section numbers are the briefing's: §5
docs/decisions.md, §7 docs/gaps.md and §8 docs/failure-modes.md. The rest are
AGENTS.md's.

1. ~~**HTTPS for AdGuard's admin port.**~~ Closed. `scripts/adguard-setup.sh`
   makes a certificate here for `STANDBY_LAN_IP` and applies it through
   `/control/tls/configure`, with HTTPS on 3443. `standby.nft` admits 3443 from
   `PI_LAN_IP` and port 3000 from nowhere on the LAN. The gateway's sync pins
   the certificate (its `stacks/dns.yaml` and `scripts/standby-sync.sh`), and
   `smoke.sh` on both hosts fails in its last 30 days (§5). What it leaves:
   AdGuard advertises DNS-over-HTTPS on 3443 through DDR, which only the Pi
   can reach, and each new certificate reaches the Pi by hand, over SSH.
   Proved against v0.107.79 containers, not yet on the Zero: the gateway's
   docs/07-standby.md §11, drill 10.
2. ~~**Docker's support statement on nftables.** Docker's Debian install page
   says firewall rules created with `nft` are not supported on a host running
   Docker. Docker's own place for such rules is its `DOCKER-USER` chain. It is
   a support statement, not a mechanical conflict: `table inet standby`'s
   `forward` chain runs at `filter - 10`, before Docker's `FORWARD` at
   `filter`, so its drop is final and its accept still has to pass Docker's
   chain. Re-read it at every Docker major.~~ **Closed on 2026-11-27**: the
   standby runs Podman, whose netavark keeps its rules in a table of its own,
   `inet netavark`, through its nftables driver, and `table inet standby`'s
   `forward` chain at `filter - 10` meets netavark's, whose policy is accept.
3. ~~**A WAN outage, or a shared power cut, is silence.**~~ **Closed where
   `HEARTBEAT_URL` is set**: see §5, the off-site heartbeat row, and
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
6. ~~**Split-brain confirmation needs iputils' `arping`**, which
   `failover-setup.sh` installs. Only a second ARP reply for `DNS_VIP` makes
   `standby-watch.sh` say "split-brain CONFIRMED". Where `arping` is absent or
   another implementation, a real split-brain in which the Pi's Unbound still
   answers reads as "its clock probe is failing, it handed over, or VRRP is not
   reaching it (split-brain not confirmed)", and `make failover-status` on the
   Pi, or `ip addr` on both, has to tell them apart.~~ **Closed by decision**:
   see §5, the row on confirming split-brain.
7. **The standby has not run under Podman on a Zero** (2026-11-27).
   Podman's bind of an address the host lacks, refused without
   `ip_nonlocal_bind` and accepted with it, and `podman network reload
   --all` after a flush were run in a Debian 13 test host (the estate's
   docs/podman.md). On 2026-11-28 the whole install ran in a test host given
   the standby's address, with no gateway on its LAN: packages, preflight,
   validate, host, firewall, stack, adguard, failover and schedule, then
   `make smoke`, 37 checks passing. AdGuard came up healthy on its address
   and on `DNS_VIP`, the adguard step closed its wizard and matched the
   gateway's settings, and keepalived, hearing no gateway, took `DNS_VIP`,
   through which a LAN client then resolved. Not run here, the test host
   lacking the internet and cgroup v2's controllers: Unbound's check, the
   blocklists, the memory limit, AdGuard's filter rebuild in 512 MB with no
   daemon beside it, an OOM kill restarted by systemd, keepalived's hand back
   to the gateway, and the sync from the Pi. `make setup` then `make smoke`
   on the Zero, and the gateway's docs/07-standby.md drills, are the proof.
