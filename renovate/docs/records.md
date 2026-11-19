# What was run, and what it showed

The records of this directory, in the order they were written; AGENTS.md's
references to section 8 read here. New records go at the end.

1. **Built and run on 2026-11-19**, the day the owner chose Renovate on a
   VM of its own (the gateway's docs/records.md, sections 7ae and 7af). Run
   in Debian 13 under systemd, in a test container booted from an image
   made with `tools/host-packages.sh renovate`: Docker 29.10.0, containerd
   2.4.2-4, buildx 0.39.0 and Compose 5.8.0, each held. It sat on a network
   of its own beside one stand-in for the Pi, the resolvers, the internet
   at 203.0.113.10, GitHub's API and the alert receiver, and reached
   nothing beyond it. Removed afterwards.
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
     the session's proxy and Renovate's local platform in lookup mode over
     a copy of the tree, no token: exit 0 after 50 seconds, 92 pins read,
     7.7 MB of cache written. It found three releases of that day, each
     younger than the three days `renovate.json5` waits: Valkey 9.2.0,
     Renovate 44.253.2 and changedetection.io 0.70.4. Docker's statistics
     read nothing for that container, so its memory went unmeasured; the
     688 MiB of the morning's lookup, under `docker run`, stands
     (section 7, item 2).
   - `validate.sh --strict --pull` with the contract's fixture, under
     Compose 5.8.0 in Ubuntu 26.04, as CI runs it: exit 0, 13 OK, no FAIL,
     and one note, `systemd-analyze` missing from that container, which
     GitHub's runner has. ShellCheck over the scripts found nothing.
   Not run: on Proxmox, or with its firewall around the VM; Renovate
   against GitHub with a real token (section 7, item 1).
