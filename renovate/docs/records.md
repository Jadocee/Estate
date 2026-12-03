# What was run, and what it showed

The records of this directory, in the order they were written; AGENTS.md's
references to section 8 read here. New records go at the end.

1. **Built and run on 2026-11-19**, the day Renovate on a VM of its own was
   chosen (the gateway's docs/records.md, sections 7ae and 7af). Run in Debian
   13 under systemd, in a test container booted from an image made with
   `tools/host-packages.sh renovate`: Docker 29.10.0, containerd 2.4.2-4,
   buildx 0.39.0 and Compose 5.8.0, each held. It sat on a network of its own
   beside one stand-in for the Pi, the resolvers, the internet at
   203.0.113.10, GitHub's API and the alert receiver, and reached nothing
   beyond it. Removed afterwards.
   - `setup.sh`'s steps as the operator, one at a time. packages: six at
     their pins and held, ten of Debian's at their floors, nothing to
     install. preflight and validate: passed, with notes for the workflow,
     which a sparse checkout lacks, and ShellCheck. host: `daemon.json`'s
     six keys merged over two of the test's own, which it kept; the
     baseline's upgrades daily with their reboot at 01:30, and SSH left on
     passwords, since no account that can sudo held a key, as designed.
     firewall: table inet renovate applied, kept and persisted, with its
     drop-in. pull: refused, the test's network having no registry, so the
     image was loaded and the units pointed at it by a test-only override.
     schedule: three timers, Renovate's next on Monday 2026-11-23 at 04:47
     AEDT, Sunday 17:47 UTC. A second firewall run changed nothing.
   - `smoke.sh` against the stand-ins: `daemon.json`, docker0's range, the
     image and the firewall OK. From docker0, Renovate's container resolved
     api.github.com through `DNS_SERVERS` and reached HTTPS at the stand-in
     internet, the control, and was refused that address's 53, the Pi's
     443 and a resolver's 443. GitHub's stand-in accepted the token, push
     allowed, 40 days to its expiry. The timers, the packages and the
     resources OK. It failed where the test is not a VM: no Proxmox firewall,
     so the Pi's 80 opened, and SSH on passwords, as above.
   - `make run`, with the fixture's token: the unit ran `run.sh`, Compose
     ran Renovate 44.252.8 in its container, which asked the stand-in
     GitHub five times and exited 1, "Authentication failure", so the token
     had reached it: a missing one reads "You need to supply a GitHub
     token". In a sample of the process list each second through the run,
     no command line held it. The unit failed, `exit-code`, and `alert.sh`
     posted "renovate-vm: renovate-run.service ended with result
     'exit-code'. Renovate last ran to the end: never on this VM.", with no
     line of the log in it. The cache volume was Renovate's to write.
   - On the test host's own Docker, the service as `compose.yaml` defines
     it, every capability dropped, `no-new-privileges`, its init, its PID
     limit and its cache volume, with an override for the host's network,
     the test environment's proxy and Renovate's local platform in lookup mode
     over a copy of the tree, no token: exit 0 after 50 seconds, 92 pins read,
     7.7 MB of cache written. It found three releases of that day, each
     younger than the three days `renovate.json5` waits: Valkey 9.2.0,
     Renovate 44.253.2 and changedetection.io 0.70.4. Docker's statistics read
     nothing for that container, so its memory went unmeasured; the 688 MiB of
     the morning's lookup, under `docker run`, stands (section 7, item 2).
   - `validate.sh --strict --pull` with the contract's fixture, under
     Compose 5.8.0 in Ubuntu 26.04, as CI runs it: exit 0, 13 OK, no FAIL,
     and one note, `systemd-analyze` missing from that container, which
     GitHub's runner has. ShellCheck over the scripts found nothing.
   Not run: on Proxmox, or with its firewall around the VM; Renovate
   against GitHub with a real token (section 7, item 1).
2. **Run on 2026-11-19, later that day**, with the round of the gateway's
   docs/records.md, section 7ag: Renovate's clone moved into memory, and
   its commits put in Conventional Commits' form.
   - On the test host's Docker, the service as `compose.yaml` defines it,
     with a shell in place of Renovate and this tree mounted to clone from:
     Renovate's account, uid 12021, cloned it into `/tmp/renovate/repos`, a
     tmpfs of 256 MiB mounted `nosuid`, `nodev` and `noexec`, 13 MiB, set a
     stand-in token in the remote, and wrote a file into the cache beside
     it. Then a run killed partway: the stand-in token in the clone's
     `.git/config`, `docker kill`, and the container removed. The volume
     held the cache, the file written before included, and an empty
     `repos/`, and no file in it named the token.
   - Without a mode, the tmpfs took 1777 on a new volume and 755, root's,
     on every run after it: the mode of the mountpoint Docker had left in
     the volume. Renovate's account could not make its clone there, so
     every run after the first would have failed. With `mode: 0o1777`,
     three runs in a row on one volume each could.
   - A blobless clone of `dev` from GitHub, as Renovate makes one
     (`lib/util/git/index.ts` L567-L572 at 44.252.8): 12 MiB, 642 commits.
   - `validate.sh` against three changes to `compose.yaml`: the tmpfs
     removed, `/etc` mounted beside it, and a tmpfs outside the volumes.
     Each failed, its line saying why; the tree as committed passed.
   - `renovate-config-validator --strict` from the pinned image, on
     `renovate.json5` read as a repository's configuration: valid. Then
     item 1's lookup again, with trace logs: exit 0 after 112 seconds, and
     the commits its eight branches would carry, among them "build(deps):
     move Dozzle, the hub and the media VM's agent to v11.5.0", "build(deps):
     move digests of images rebuilt under their tags" and "build(deps): move
     ghcr.io/renovatebot/renovate Docker tag to v44.255.1". It also found
     AdGuard Home v1.0.0, a major release published that day, waiting out
     its three days.
   Not run: Renovate cloning from GitHub into the tmpfs, for want of the
   token (section 7, item 1).
3. **Run on 2026-11-19 and 2026-11-20**, with the round of the gateway's
   docs/records.md, section 7ah: Renovate to 44.255.2, and this VM's state
   on the gateway's dashboard (docs/02-install.md, section 5).
   - Renovate 44.255.2, of 2026-11-19, was its newest release on
     2026-11-20; `url.ts`, `generate.ts` and `deb/packages.ts`, which
     `renovate.json5` and docs/decisions.md cite, were read at it. Its
     image ran a whole lookup of a copy of this tree, with no token, as
     44.252.8's did: exit 0 in 50 seconds, at most 728 MiB, its one
     warning that no token was given, and three moves found, Postgres 19
     for the gateway's Authentik, Jellystat and Ghostfolio, each a major
     its dashboard holds for approval.
   - The VM as setup's host, firewall and schedule steps make it, in
     Debian 13 under systemd, beside a stand-in at the Pi's address for
     the Pi, its resolvers and GitHub's API. The host step made
     `renovate-status`, password `*`, shell `/bin/sh`, its home and
     `.ssh` root's at 755 and its one key root's at 644, with `restrict` and
     the command `scripts/status.sh`; the schedule step installed
     `renovate-status.timer`, every six hours, and the run's
     `ExecStopPost=` refresh.
   - `status.sh` as `renovate-status` printed its document before any
     refresh, saying so. `--refresh` as root asked the stand-in for the
     open pull requests and issues, and kept two of four: the two on
     `renovate/` branches into `dev`, leaving the operator's branch and one
     into `main`; one with `read-the-notes`; and two approvals waiting,
     the ticked one and another issue's left out. Refused by GitHub, 401,
     it kept the error and exited 0; run as another account, it refused.
   - Over SSH from the Pi's address with the gateway's key: the document;
     the same document asked to run anything else; a terminal refused; a
     forward's channel refused, "administratively prohibited", nothing
     through it; a host key that differs refused by the client; the key
     refused on another account. A run that failed then read as failed,
     with its times, and the next run as Monday 04:47 in Sydney.
   - `smoke.sh` passed the account and the document, and `validate.sh`
     the key's form. Under Compose 5.8.0 in Ubuntu 26.04, as CI runs it:
     exit 0, 13 OK, no FAIL.
   Not run: on Proxmox; against GitHub with a real token.

4. **Run on 2026-11-21**, with the round of the gateway's docs/records.md,
   section 7aj: Renovate moved to 44.257.6, younger than the three days
   `make check-tags` waits, moved now as asked. Read from 44.255.2's tag:
   base-image refreshes and fixes to managers this repository does not use;
   the files cited here unchanged, every citation moved. Its lookup of this
   tree ran under `compose.yaml`'s hardening on a test host's Docker: exit 0
   after 54 seconds, 731.8 MiB and 14 processes at most, 92 pins read and 3
   updates proposed, the Postgres 19 majors the estate holds.
   `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04: exit 0,
   13 OK, no FAIL. Not run: on this VM, or against GitHub.

5. **Run on 2026-11-23**, with the round of the gateway's docs/records.md,
   section 7ak: Renovate moved to 44.257.9. Read from 44.257.6's tag: two
   base-image refreshes and a dependency, the files cited here unchanged,
   and every citation moved. Its lookup of this tree ran under
   `compose.yaml`'s hardening on a test host's Docker: exit 0 after 48
   seconds, 719.9 MiB and 15 processes at most, 92 pins read and 3 updates
   proposed, the Postgres 19 majors the estate holds. `validate.sh --strict
   --pull` under Compose 5.8.0 in Ubuntu 26.04: exit 0, 13 OK, no FAIL. Not
   run: on this VM, or against GitHub.
6. **sudo-rs in sudo's place, and Debian 13 the estate's choice for this
   VM, on 2026-11-23**, with the round of the gateway's
   docs/records.md, section 7al. The host step's OS baseline puts sudo-rs in
   sudo's place once it reads this VM's policy cleanly
   (`../tools/sudo-rs.sh`), and `make smoke` fails until it does. A command
   run as root through it gets the original's umask, so the files the steps
   write keep their modes. docs/01-proxmox.md, section 1, now gives the
   installer's choices: a root password, which only the console takes, the
   operator as the first account and in the group `sudo`, and no software
   but the SSH server and the standard utilities. Run in a Debian 13
   container, as that section records. Not run: on this VM.

7. **Run on 2026-11-27**, with the round of the gateway's docs/records.md,
   section 7am: Renovate moved from 44.257.9 to 45.3.0, its first major
   since 44. Read: 45.0.0's five breaking changes, none touching this
   configuration, which sets no `hostRules.dnsCache` and no
   `minimumReleaseAgeExclude`, onboards nothing and runs Renovate's own
   image. And 45.3.0's one change, more production dependency types that
   `:semanticPrefixFixDepsChoreOthers` calls `fix`, which the rule after it
   in `renovate.json5` still makes `build`. Every citation moved. Its
   lookup of this tree ran under `compose.yaml`'s hardening on a test host's
   Docker, at 45.2.0 and then 45.3.0: "No config migration necessary", exit
   0 after 77 seconds, 636.9 MiB and 14 processes at most, 92 pins read and
   3 updates proposed, the Postgres 19 majors the estate holds. Docker
   29.10.1's `dockerd --validate` passed this host's `daemon.json` as
   `host-prep.sh` merges it. `validate.sh --strict --pull` under Compose
   5.8.1 in Ubuntu 26.04: exit 0, 13 OK, no FAIL. Not run: on this VM,
   or against GitHub.

8. **Run on 2026-11-29**, with the round of the gateway's docs/records.md,
   section 7an: Renovate moved from 45.3.0 to 45.4.0, built on 2026-11-28.
   Read: its eight commits, Renovate's base image to 14.1.1 and then 14.2.0
   and dependency bumps, none touching an option or a manager this
   configuration uses. Run on a test host's Docker: 45.4.0 under
   `compose.yaml`'s hardening validated `renovate.json5` strictly, and its
   lookup of this tree after the round's moves said "No config migration
   necessary", exit 0 after 48 seconds, 86 pins read and 3 updates proposed,
   the Postgres 19 majors the estate holds. Not run: on this VM, or against
   GitHub.

9. **Run on 2026-11-30**, as asked that every gap fixable here be
   fixed: `validate.sh` walks the firewall rather than reading its text and
   order (docs/gaps.md, item 5). The table as nft lists it, loaded in a
   scratch namespace beside a stand-in for another tool's, is walked by the
   estate's `tools/nftwalk.py`, the walk the apps and personal VMs use, over
   29804 flows: SSH from the Pi and the admin range on `LAN_IF` passes and
   nothing else in does, nothing is forwarded, and UID 2000 reaches the
   resolvers' 53 and HTTPS on the internet and never home, while every
   other account passes. The file is held to its own table, in its text as
   well. Run on the fixture: 17 OK, no FAIL. Then on seven copies of the
   template, each broken once, and each failed, naming what it broke: SSH
   from anywhere (53 flows wrong), HTTPS accepted before home is refused
   (152), `tcp dport { 80, 443 }` for the account (16), port 8080 accepted
   in (57), the forward chain's policy `accept`, `table inet f2b-table`
   made and deleted, and the account's IPv6 drop removed (4). Not run: on
   this VM.

10. **A clean install, on 2026-12-01**: `make purge` and `make reinstall`,
    by `../tools/reinstall.sh`, which the personal VM's record says was run
    for that VM, rootless as this one is. Not run: on this VM's stack.

11. **Run on 2026-12-02**, with the round of the gateway's docs/records.md,
    section 7bb: Renovate moved from 45.4.0 to 45.12.1, built on
    2026-12-02. Read: its 58 commits. On GitHub, the platform this VM uses,
    a pull request Renovate closed and cannot reopen is now made afresh from
    the new commit, which it pushes back first, where the branch was left at
    the old request's head. Lock file maintenance, off here, skips package
    files without lock files, and the local platform passes its environment
    to `git ls-files`. GitHub Actions' ratchet comments and npm's nested
    overrides, neither used here, are fixed. Renovate's base image moved
    from 14.2.0 to 14.6.2, Node from 26.13.1 to 26.14.0 and cronstrue from
    3.43.0 to 3.50.0. The rest add to or fix managers, platforms and presets
    this configuration does not use. The seven files cited here are byte for
    byte 45.3.0's, so their lines hold, and every citation moved. Run on a
    test host's Docker under `compose.yaml`'s hardening: 45.12.1 validated
    `renovate.json5` strictly, as a global and as a repository
    configuration, and its lookup of this tree after the round's moves said
    "No config migration necessary", exit 0 after 48 seconds, 659 MiB and
    14 processes at most, 88 pins read and 5 updates proposed, each a
    Postgres 19 major the estate holds back. Not run: on this VM, or
    against GitHub.

12. **Run on 2026-12-03**, with the estate's audit
    (../docs/estate-audit-2026-12-03.md): `validate.sh` now holds
    `renovate.json5` to a wait of three days at least, at its top and in
    every rule, to both digest presets and to merging nothing, and
    `compose.yaml` to Renovate's settings and no other. On a copy of the
    tree, through `../tests/validate.sh renovate`: 17 OK, no FAIL. Then on
    nine copies, each broken once, and each failed, naming what it broke:
    the wait taken from the top, a wait of a day, a wait of 71 hours, a
    rule's wait of `null`, `docker:pinDigests` dropped,
    `helpers:pinGitHubActionDigests` dropped, `automerge: true` in a rule,
    the preset `:automergeDigest` and `RENOVATE_EXPOSE_ALL_ENV` in
    `compose.yaml`. A wait of a week passed. Not run: on this VM.
