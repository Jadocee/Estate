# 7. Known gaps

The gaps still open on the standby. Each keeps its number, so a reference
such as "§7.4" reads here. A gap that closes is removed, and its fix is
described where it now lives. A new gap takes the next number.

### 4. The memory figures are estimates

The blocklist budget (§5) comes from PR #8498's measurements, scaled by rule
count, not from a Zero. The 380,000-rule budget leans on them harder than
320,000 did. Run the gateway's docs/07-standby.md drill that records
`MemAvailable` during a forced list refresh before trusting the numbers. A
drill that ends below the 50 MiB floor means a lower budget and fewer rules,
not a larger memory limit.

### 5. Filtering is narrower during a takeover

About 320,000 rules against the Pi's millions, by design: nothing larger fits
512 MB (§5). Recorded, not fixable on this board.

### 7. The standby has not run under Podman on a Zero

The whole install ran in a test host given the standby's address
(docs/records.md). It has not run where the test host lacked the internet and
cgroup v2's controllers: Unbound's health check, the blocklists, the memory
limit, AdGuard's filter rebuild in 512 MB, an OOM kill restarted by systemd,
keepalived handing back to the gateway and the sync from the Pi. `make setup`
then `make smoke` on the Zero, and the gateway's docs/07-standby.md drills, are
the proof.

### 8. The firewall step checks neither its address nor its terminal

`scripts/firewall-setup.sh` switches `LAN_IF` to static `STANDBY_LAN_IP` as the
gateway's `dmz-setup.sh` switches the Pi's, without that script's two refusals
(the gateway's docs/decisions.md, `dmz-setup.sh` refuses a taken `PI_LAN_IP`
and a terminal the switch would freeze). It applies a `STANDBY_LAN_IP` another
host holds. A terminal that reached the Zero at another address freezes with
the prompt in it, and the step reverts unanswered. Until it refuses both, check
that nothing answers at `STANDBY_LAN_IP`, and run the step inside tmux or from
the console.
