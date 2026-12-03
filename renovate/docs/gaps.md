# 7. Known gaps

An item keeps its number, so a reference such as "section 7, item 2" reads
here. A gap closes here, struck through, with what closed it. A new one
takes the next number. Section numbers are the briefing's: section 5
docs/decisions.md, section 7 docs/gaps.md and section 8 docs/records.md.
The rest are AGENTS.md's.

1. **No run against GitHub has been made.** The VM was built and run in a
   test of Debian 13 under systemd, its run reaching a stand-in for GitHub,
   and Renovate's container ran a whole lookup of the repository with no
   token (section 8). The token is the operator's to make, and until it is
   set, here or in the workflow, Renovate has not opened a pull request.
   The first run with it is worth reading whole: `make run`, then
   `make logs`.
2. **Its memory is reckoned, not measured on a run that pushes.** 1.5 GiB
   comes from a lookup's 688 MiB in the container. A run that clones,
   branches and runs `tools/estate.py` after each move may need more. With
   it, the guests' maxima pass the host's 16 GB by more than before, and
   their disks the thin pool's, which ballooning, KSM and thin provisioning
   carry until one of them is used in full (the gateway's
   docs/08-proxmox.md, section 10). More memory for the host closes the
   first and a larger SSD the second. Read the first run's peak on the VM's
   memory graph in Proxmox
   (docs/01-proxmox.md, section 2) and set the VM's memory from it.
3. ~~**Nothing outside the VM notices it is off.**~~ Closed on 2026-11-20:
   with `VM_RENOVATE_HOST` in the gateway's `.env`, the Pi's Uptime Kuma asks
   whether this VM's SSH answers, and pages when it does not, and the
   dashboard's Renovate tiles show its last run and say when it was not
   reached (docs/02-install.md, section 5). Its own alerts still report a
   failed run, smoke test or resources check.
4. ~~**Its checkout moves only when the operator pulls.** A merged move of
   Renovate's own pin, or of anything here, reaches the VM at its next `git
   pull` and `make reload`, as on every host. Until then it runs the release
   it has.~~ **Closed by decision**: see section 5, the row on the checkout
   moving when the operator pulls.
5. ~~**The firewall is held to its text and order, not walked.**~~ Closed
   on 2026-11-30: `validate.sh` walks the table as the apps VM's does,
   through the estate's `tools/nftwalk.py`, over 29804 flows, and holds the
   file to its own table, in its text as well. Each of seven broken copies
   failed: SSH from anywhere, HTTPS accepted before home is refused, plain
   HTTP for the account, a second service in, the forward chain's policy
   accept, fail2ban's table made and deleted, and the account given IPv6
   (docs/records.md, item 9). `make smoke` still proves the same through
   pasta, against a control.
6. ~~**The token's Workflows permission is not checked.** GitHub's answer
   for the repository says whether the token may push, not whether it may
   change a workflow, which Renovate needs to move the Actions' pins. A
   token without it fails on that move alone, in the run's log.~~ **Closed
   by decision**: see section 5, the row on the token's Workflows
   permission.
