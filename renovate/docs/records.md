# 8. What was run, and what it showed

The latest run of each part of this VM that no automated check repeats:
when it ran, what ran, what it showed and what it did not run. A new run
replaces its part's entry. Earlier runs are in this page's history, up to
commit 6e0eafe. `make validate` and `../tests/validate.sh` repeat the rest
on every change.

### The install, in Debian 13 under systemd (2026-11-19)

`setup.sh`'s steps, one at a time, in a Debian 13 test container under
systemd, on a network of its own with stand-ins for the Pi, the resolvers,
the internet, GitHub's API and the alert receiver. The stack ran under
Docker then, before the estate moved to Podman.

- **Steps.** packages, preflight and validate passed. The host step set up
  the baseline and left SSH on passwords, since no account that can sudo
  held a key, as designed. The firewall was applied, kept and persisted, and
  a second run changed nothing. The schedule's next run was Monday
  2026-11-23 at 04:47 AEDT.
- **Smoke.** The container resolved through `DNS_SERVERS` and reached HTTPS
  on the stand-in internet, the control. It was refused that address's 53,
  the Pi's 443 and a resolver's 443. GitHub's stand-in accepted the token,
  push allowed, with 40 days left. It failed where the test is not a VM: with
  no Proxmox firewall, the Pi's 80 opened.
- **`make run`**, with the fixture's token: Renovate exited 1,
  "Authentication failure", so the token had reached it. No command line
  held the token, sampled each second through the run. The unit failed,
  and `alert.sh` posted the failure with no line of the log in it.

Not run: the whole install since the move to Podman, rootless as the
account `renovate`. On Proxmox, with its firewall. Against GitHub with a
real token (section 7, item 1).

### Renovate's clone in memory (2026-11-19)

The service as `compose.yaml` defined it, under Docker on a test host, with
a shell in place of Renovate.

- Renovate's account cloned this tree into the tmpfs, 13 MiB, and set a
  stand-in token in the remote. The container was killed partway and
  removed. The volume held the cache and an empty `repos/`, and no file in
  it named the token.
- Without a mode, the tmpfs took 1777 on a new volume and root's 755 on
  every run after, so every run after the first would have failed. With
  `mode: 0o1777`, three runs in a row on one volume each cloned.
- A blobless clone of `dev` from GitHub, as Renovate makes one: 12 MiB.

Not run: under Podman. Renovate cloning from GitHub (section 7, item 1).

### The dashboard's status account (2026-11-20)

The host, firewall and schedule steps in Debian 13 under systemd, beside a
stand-in for the Pi, its resolvers and GitHub's API.

- The host step made `renovate-status`: password `*`, its home, `.ssh` and
  its one key root's, the key with `restrict` and the command
  `scripts/status.sh`.
- `status.sh --refresh`, as root, kept the two pull requests of four on
  `renovate/` branches into `dev`, one marked `read-the-notes`, and the two
  approvals waiting. Refused by GitHub with a 401, it kept the error and
  exited 0. Run as another account, it refused.
- Over SSH from the Pi's address, with the gateway's key: the document,
  whatever command was asked. A terminal and a forward were refused, and so
  was the key on another account. A host key that differed was refused by
  the client.

On 2026-12-02, under the estate's SSH policy, a key with `restrict,command=`
as this account holds it ran its command alone (`../tests/ssh.sh` repeats
it).

Not run: on Proxmox. Against GitHub with a real token.

### Renovate at its pin, 45.16.1 (2026-12-06)

Its 31 commits since 45.14.1 were read. One reaches a manager this
configuration uses: a regex manager now pins no digest its match cannot
write back, and the three here look up a Go module, a Debian package and a
PyPI package, which `docker:pinDigests` never pins. Another keeps a pull
request's configuration and controls when a body too long for GitHub is
cut. The files cited here are byte for byte 45.14.1's. Under Podman 4.9.3,
with `compose.yaml`'s hardening, its image took 1.30 GB, and it validated
`renovate.json5` strictly, as a global and as a repository configuration.
Its lookup of this tree said "No config migration necessary" and exited 0
after 51 seconds, at most 563 MiB and 14 processes. It read 86 pins and
proposed 5 moves, each a Postgres 19 major the estate holds back. Lookups
since 2026-11-19 peaked between 563 and 732 MiB, the lowest under Podman.

Not run: on this VM. Against GitHub.

### The firewall, walked (2026-11-30)

`validate.sh` walks `table inet renovate` with `../tools/nftwalk.py` over
29804 flows, as on the apps and personal VMs. Seven copies of the template,
each broken once, each failed and named what it broke: SSH from anywhere,
HTTPS accepted before home is refused, port 80 for the account, a second
port in, the forward chain's policy `accept`, the account's IPv6 drop
removed and fail2ban's table made and deleted.

Not run: on this VM.

### What `validate.sh` holds Renovate's settings to (2026-12-03)

On a copy of the tree, through `../tests/validate.sh renovate`, nine copies,
each broken once, each failed and named what it broke: the wait taken from
the top, a wait of a day, a wait of 71 hours, a rule's wait of `null`,
`docker:pinDigests` dropped, `helpers:pinGitHubActionDigests` dropped,
`automerge: true` in a rule, the preset `:automergeDigest` and
`RENOVATE_EXPOSE_ALL_ENV` in `compose.yaml`. A wait of a week passed.

Not run: on this VM.

### A clean install (2026-12-01)

Not run on this VM's stack. The personal VM's, by the same
`../tools/reinstall.sh` and rootless as this one is, was (the personal VM's
docs/records.md).
