# What was run, and what it showed

Moved here from AGENTS.md, section 8, on 2026-11-06, verbatim, when the five
repositories became one; AGENTS.md's references to section 8 read here. A
commit hash quoted below is the old repository's: the estate's
docs/history/personal-commit-map.txt gives its hash here. New records go at
the end.

A stand-in for the house was built around the test host playing the VM, on
2026-10-09. `lan0`, a veth to a switch in its own network namespace,
carried `VM_PERSONAL_HOST`, 192.168.0.23. On the switch were the Pi at
192.168.0.2, answering DNS, serving Authentik's paths at
`auth.standin.test` from a stand-in over TLS under a test CA, routing
`budget`, `wealth`, `subs`, `links` and `people` to the published ports
from a stand-in for Traefik, answering every host on 80, and answering 403
on 3128 in Squid's place; a television at .50; an admin machine at
.225, inside `ADMIN_SUBNET`; and a router at .1. Beyond the router was a
stand-in internet: resolvers at 1.1.1.1, 8.8.8.8 and 8.8.4.4, an address
echo at 1.1.1.4 and a mail server at 1.1.1.5. Only the containers'
`172.29.0.0/16` was routed into it; the host's own traffic kept its uplink.
The stack ran as `personal` itself, from a copy of the first build, before
review's changes (section 7, item 1), installed by `setup.sh` step by step
as an operator account in the `docker` group with `sudo`, its `.env` naming
the stand-in's values, Monica's mail on the stand-in server's 587 with
`tls`, and `BACKUP_OFFBOX_REMOTE` empty. Three things were changed for the
test alone: a Compose override had Actual, Ghostfolio, linkding and Wallos
trust the stand-in's CA; Wallos's nginx listened on IPv4, the host's kernel
having no IPv6 (section 7, item 6); and the input chain gained, as its
first rule, `iifname "eth0" accept`, which kept the host's own uplink while
the table was loaded. The host was Ubuntu 24.04 with Docker 29.8.2 and
Compose 5.6.0, not Debian 13, and had no systemd: `host-prep.sh` wrote
`daemon.json` into a scratch `/etc/docker`, and `schedule.sh` its units
into a copy of `/etc/systemd/system`, a stub answering `systemctl`
(section 7, items 7 and 8). Afterwards the host's routes, rules, nft
tables, `daemon.json` and `/etc/nftables.conf` were as they had been
before.

- Installing, step by step:
  - `validate.sh` passed as the operator in 2.2 s, its `nft -c` as that
    account, noting `BACKUP_OFFBOX_REMOTE` empty and `shellcheck` missing.
    With the override in `COMPOSE_FILE` it passed once the override's files
    were inside the repository, and with them outside failed each mount as
    outside `CONFIG_ROOT` and the repository.
  - `preflight` refused the kernel for want of IPv6 alone, having no check
    of the distribution; before `lan0` existed, it refused because
    `LAN_IF` did not hold the VM's address.
  - `env` generated the eight secrets in their shapes; run again, it said
    every secret was already set.
  - `host` made the account `personal`, 2000:2000, the trees, www-data's
    for linkding and Monica, and the five networks with their bridges,
    ranges, `internal` and ICC off; its `daemon.json` went to the scratch
    copy, and its restart to the stub. Run again, it said Docker's
    configuration was already correct and changed nothing.
  - `firewall`, answered `no`, reverted and left no table; answered `keep`,
    it kept the table, saved `.pre-personal`, wrote the drop-in, and
    `firewall.sh --check` found nothing to do.
  - `stack` pulled the eight images and stopped at the household job's
    build, `npm ci` reaching no registry (section 7, item 5); the step's
    remaining `docker compose up -d --remove-orphans --wait` brought all
    nine services to healthy in 75 s.
  - Actual bootstrapped OpenID at its first start, through the Pi's 443
    under the test CA: `/account/needs-bootstrap` read bootstrapped, OpenID
    alone and multi-user.
- The LAN's way in, through the first build's table:
  - The Pi opened every published port: 5006 with 200, 3333 with 301, and
    8282, 9090 and 8181 with 302. The television and the admin machine
    timed out on all five, and the counter on `nothing else from the LAN
    reaches a container` went from 0 to 50.
  - The Pi's 9000 and 5432 timed out, and its 22 was refused, accepted by
    the input chain with no SSH server there to answer. In the stand-in's
    own proof, with the same table, the admin machine's 22 was refused the
    same way and the television's dropped.
- Egress, from throwaway probes on each network's dynamic addresses:
  - `personal_direct` reached the echo's 80 and 8080 and resolved
    `example.org` through the Pi. It reached none of the Pi's 443, 80 and
    3128, the television's 8080, which was listening, and its neighbours'
    9000, 80, 9090 and 3333.
  - `personal_ingress` reached nothing: no internet, no DNS, no Pi, no LAN
    and no neighbour. `personal_apps`, `personal_folio` and
    `personal_people` reached nothing, the VM's own ports included.
  - Counters moved: `personal_direct`'s egress drop from 0 to 20,
    `personal_ingress`'s from 0 to 43, and the two bridges' drops of
    themselves from 0 to 35 and from 0 to 20.
  - The controls: the host reached each of those neighbours' ports; the
    internal networks kept ICC, `personal_apps` reaching Actual,
    `personal_folio` Ghostfolio's Postgres and its Valkey, which answered
    `-NOAUTH`, and `personal_people` Monica's MariaDB; across networks,
    each attempt failed.
- A container at a published port, the hole section 7, item 1, records: a
  probe on `personal_direct` opened Actual's 5006 and Monica's 8181 at the
  VM's own address, one on `personal_ingress` Ghostfolio's 3333, Wallos's
  8282 and linkding's 9090, and `smoke.sh` failed both. `ct status dnat
  counter drop`, inserted by hand after the LAN's drop, closed all five from
  both networks, its counter at 40 packets, while the Pi still opened all
  five, Actual still fetched its discovery from 172.29.2.10 and
  `personal_direct` still reached the internet; removed again,
  `firewall.sh --check` was clean. It is the rule the template now has.
- An ad hoc `docker run` on `docker0`, with the table loaded, opened the
  television's 8080 and the Pi's 80 and 3128, and not the admin machine's
  22; from `personal_direct` the same three were dropped (section 7,
  item 33).
- The fixed addresses' exceptions:
  - Actual's 172.29.2.10 fetched its discovery on the Pi's 443, and was
    refused the echo's 80, the Pi's 80 and the mail server's 587; a dynamic
    address on `personal_ingress` was refused the Pi's 443.
  - Wallos's, linkding's and Ghostfolio's fixed addresses each reached
    their client's discovery on the Pi's 443 and the echo, and timed out on
    the Pi's 80 and the television's 8080.
  - Monica's and its scheduler's resolved `smtp.standin.example` to
    1.1.1.5 and opened its 587 and 465, and timed out on its 25 and 80, the
    echo's 80 and 443, and the Pi's 443 and 80.
- Sign-in, from a script acting as a browser on the television, through the
  Pi's stand-in for Traefik, the code exchanges each from its app's fixed
  address:
  - Actual: alice signed in, with PKCE, and was made its administrator, the
    owner; bob was made an ordinary user; eve, outside `personal`, was
    refused by the stand-in. A posted password, or a header, was refused,
    every login being OpenID's, and `/account/bootstrap` answered
    `already-bootstrapped`.
  - Ghostfolio: alice signed in and was made `ADMIN`, keyed on `sub`, with
    no security token; bob was made a user; eve was refused. Sign-up,
    switched off as alice, left `enableAuthOidc` alone among its
    permissions, and an anonymous `POST /api/v1/user` got 403.
  - Wallos: the first visit was sent to register, and the household
    account was registered with alice's address; alice, then bob, signed in
    through the stand-in and landed in it, the database holding one user,
    `household`, keyed on the claim `household`, with two sign-in tokens. A
    posted password was refused, and eve. Its guard against server-side
    requests let the code exchange to `auth.standin.test`, a private
    address, through.
  - linkding: alice and bob each got an account of their own at their
    first sign-in, with no usable password; a bookmark posted through the
    Pi with an `https` origin passed its CSRF check; eve was refused.
  - Monica: the first account registered through the Pi, and `/register`
    then answered 403. An invitation to bob and a password reset were each
    delivered to the stand-in's mail server from 192.168.0.23 on 587, which
    offered no STARTTLS: the mail account's password and both mails went in
    clear (section 7, item 10). The reset, asked for with
    `Host: evil.example` straight at 192.168.0.23:8181, still mailed a link
    to `https://people.standin.test`, and the mailed invitation's link
    answered 200.
- The household ledger, against the stack's own actual-server 26.9.0:
  - alice and bob each made a budget through `@actual-app/api` with their
    own session. `actual-bot` signed in through the stand-in and was an
    ordinary user, and docs/06-household.md, section 3's query printed the
    token its browser held. bob was refused granting access to alice's
    budget, `file-denied`; each partner granted `actual-bot` access by
    `POST /admin/access`, as User Access Management does, and the bot then
    listed both.
  - `make household-check` failed first, naming the missing IOU accounts
    and `Shared` groups. Converge, run as `./scripts/household.sh converge`
    since `make household` stopped at its build, made the IOU accounts, the
    `Shared` groups with their nine categories and rules S, G and T in both
    budgets; the check then passed, and a second converge changed nothing.
  - Imported: Coles 150.00 in Groceries, split 90.00 and 60.00; Telstra
    45.00 tagged `#theirs`, 0.00 and 45.00; Sushi Train 85.00 in Dining
    out, 34.00 and 51.00. `make mirror DRY_RUN=1` changed nothing;
    `make mirror` added two copies one way and one the other and stamped the
    split lines; `make settle` said `Bob owes Alice 54.00` from both
    budgets, and that the two IOU accounts agree; a rerun found nothing to
    copy.
  - A split edited to 75.00 and 75.00: one copy changed, 69.00 on both
    sides. Sushi Train deleted: one copy deleted, 120.00 on both. A
    settlement imported on one side: a pending note and exit 0; on both,
    neither owed the other.
  - -5.00 typed by hand into `IOU Alice`: `make mirror` failed, saying the
    two IOU accounts disagree, and `make settle` that they differ by 5.00,
    the row left as it was; removed, the mirror passed. No line of the
    mirror's or the check's carried an amount or a payee.
- `schedule.sh`, with `HOUSEHOLD_MIRROR=true` and `ALERT_URL` set, wrote
  `personal-alert@.service` and the backup, drill, smoke and household
  units into its copy, retired the push's, and stopped at
  `systemctl enable --now`. `systemd-analyze verify` passed the nine units,
  and failed a control broken on purpose.
- Backups, the drill and a restore:
  - `sudo make backup` took 1.2 s: six SQLite snapshots, `pg_dump` and
    `mariadb-dump`, `MANIFEST`, and `OWNERS` with 33:33 for linkding's and
    2000 for the rest; `env.age` decrypted with the test key to `.env` byte
    for byte.
  - `sudo make drill` passed in 9.3 s: six databases, the Postgres dump
    read, and `monica.sql` loading 95 tables and 920 rows. Four damaged
    copies were each refused: bytes flipped, at gzip's `invalid compressed
    data`; `wallos.db` changed under a stale `MANIFEST`, at its checksums;
    the same with `MANIFEST` recomputed, as a malformed database; and
    `monica.sql` truncated, as stopping short of its end.
  - Markers were made in Actual, a transaction, in Monica, a contact, and
    in Ghostfolio, an account; a backup was taken, and the markers deleted,
    each then counting 0. `make restore`, answered `restore`, took 55 s,
    all nine containers healthy within about 30 s of starting, and each
    marker counted 1 again. The owners of all 200 archived entries matched
    the tree before; four of Monica's modes had gained group write from its
    own entrypoint, which the archive held as they were. Each process ran
    as before: 2000 with no capability for Actual, Ghostfolio, Postgres,
    Valkey and MariaDB, 33 for Monica and its scheduler, root with their
    listed capabilities for Wallos and linkding. The unfinished-restore
    marker was gone, and the next backup, `make settle` and `make mirror`
    worked.
- `smoke.sh`, given the stand-in's trace in `SMOKE_TRACE_URL`, ran in 53 s:
  47 OK lines and 8 FAIL. Two were item 1's hole, from each outward
  network. Six were the stand-in's: the Pi's 80 answering, with no Proxmox
  firewall; `traefik.`, `dns.` and `vpn.` answering 404, not the gateway's
  418, the stand-in Pi having no `recovery-refused`; the timers not
  enabled, and the household service never run, with no systemd. With its
  default trace, which the stand-in does not serve, it failed its egress
  control once and passed over the egress probes, the rest alike. So with
  the stack installed as `personal`, `smoke.sh` ran whole and failed the
  published-port hole since closed and what the house lacked - Proxmox, the
  gateway's 418 and systemd - and nothing else, as docs/04-security.md said
  until this record took it over.
- Not run there: Authentik itself, and the gateway's Traefik with its
  forward authentication and certificate (section 7, item 3); the household
  job's build (item 5); systemd, so no timer, `OnFailure=` or load of the
  firewall at boot (item 7); Proxmox's firewall, IPv6 and Debian 13;
  `host-prep.sh` against the host's own `/etc/docker`; STARTTLS on 587
  against a server that offers it, and 465 end to end (item 10);
  `backup-push.sh` and rclone, `make reload`, `check-tags.sh`, and a
  restore onto a fresh tree or after a `PUID` change; every app's own
  interface, each flow being HTTP or the API; and Monica's partner
  registering through the invitation, and its second factors.

The rest of this section ran on 2026-10-09 on that shared test host,
without the stand-in house: Docker 29.8.2 with Compose 5.6.0, on a Linux
6.18 kernel without IPv6, with no systemd, no iproute2 and no Proxmox, and
with other agents' stacks running beside it. GHCR's blob host was out of
reach, and Docker Hub's images came through `mirror.gcr.io` under Docker
Hub's digests. So that nothing here touched
another stack, each harness ran a renamed copy of the repository - its
project, its networks on `10.23x.0.0/16` and its ports on a loopback address
of its own - except where `personal` is named. Each removed its containers,
networks and test trees when done; the host's ten Docker volumes predate
every run.

- The stack, as Compose resolves it, with a filled test `.env`:
  - `docker compose config -q` passed for `COMPOSE_PROFILES` empty,
    `people`, `jobs` and `people,jobs`, resolving 6, 9, 7 and 10 services;
    with every profile on, each network was external with a `personal_*`
    name, each service had `no-new-privileges` and `cap_drop: ALL`, and
    each port's host address was `VM_PERSONAL_HOST`. With
    `MONICA_DB_ROOT_PASSWORD` emptied it failed on the `:?` message with
    `people` off as well.
  - Every long-running image ran under Compose, renamed, and all nine
    services reached healthy under `up --wait`, again after
    `--force-recreate`, and after the scheduler and the database were
    restarted. Read from each container's `/proc`: Actual, Ghostfolio, its
    Postgres and Valkey and Monica's MariaDB ran as 2000 with no effective
    capability; Monica and its scheduler as 33 with none; Wallos's nginx
    master as root with its six, its php-fpm workers as 2000; linkding's
    supervisord as root with its five, uWSGI and the task worker as 33.
    Every read-only root took. The image digests matched the research's
    pins.
  - Three healthchecks were made to fail: Actual's against a closed port
    and an answer without `UP`; Valkey's ping without a password and with a
    wrong one, `NOAUTH` and `WRONGPASS`; the scheduler's with
    `send:reminders` two hours stale, with its row deleted, and killed by
    its timeout with the database paused, recovering a minute after. The
    other six - Ghostfolio's, Postgres's, Wallos's, linkding's, Monica's
    and MariaDB's - were seen passing alone.
  - Measured, idle with no data, two to four minutes after all nine were
    healthy: 0.9 to 1.1 GiB together, each under 0.5% of a core. Ghostfolio
    took 400 to 436 MiB, Actual 48 to 240 MiB, linkding 151 to 178 MiB,
    MariaDB 137 MiB, Monica 47 to 56 MiB, its scheduler 37 MiB, Postgres 39 to
    45 MiB, Wallos 15 MiB and Valkey 4 MiB. The nine images, the household
    job's included, take 5.3 GB; `CONFIG_ROOT` after a first start, 222 MB, of
    which MariaDB 172 MB and Postgres 49 MB.
- The firewall:
  - The template rendered with the example values, `firewall_values`
    printed nothing, `nft -c` passed, and the file loaded twice in a scratch
    namespace, the second load proving the replace-own-table preamble.
  - Its forward chain, renamed to scratch bridges with the input chain and
    the `LAN_IF` lines removed, decided nine cases as designed, a counter
    naming the rule behind each drop: a neighbour on the internal network
    reached; a neighbour on `personal_direct` dropped by the bridge's own
    rule; a fixed address there opening the Pi's 443 and a dynamic one
    dropped; a dynamic one reaching the internet's 443; Actual's address
    opening the Pi's 443 and a dynamic one on `personal_ingress` dropped;
    Monica's and Actual's addresses refused the internet's 443.
  - Where Docker's resolver sends a container's lookups, measured with nft
    counters: with the host's own servers, from the host's namespace, a
    forward drop changing nothing; with `--dns`, as `daemon.json` sets it,
    from the container's address through the forward chain. The same was
    read in moby docker-v29.0.0 (section 5).
  - `firewall_values` named each bad value: a bad `LAN_IF`, a Pi inside
    `172.29.0.0/16`, a public Pi, a loopback resolver, a resolver that is no
    address, an `ADMIN_SUBNET` of /16 and one with host bits set.
    `proxmox_firewall` printed byte for byte what selfhost-media's does for
    the same values, 31 lines with two resolvers, and refused a VM address
    that was none.
  - `firewall.sh`, in a private network and mount namespace with a copy of
    `/etc` and a stand-in Docker table: `--check` with nothing loaded failed;
    `keep` loaded the table, kept the old `/etc/nftables.conf` as
    `.pre-personal` and wrote the drop-in; a rule deleted from the live table
    failed `--check` with a diff naming it; `no` restored the previous
    table; a removed drop-in failed `--check`, and a plain run then wrote it
    without asking; an edited `/etc/nftables.conf` failed with a diff; a bad
    `LAN_IF` was refused with nothing changed; the stand-in Docker table
    survived throughout.
  - `render.sh` failed an empty `DNS_SERVERS`, a variable missing from
    `VARS` and an unset `RENDER_SRC`, removed an output with no template,
    and rendered nothing with no tree named.
- Sign-in, without Authentik (section 7, item 3):
  - Actual's configuration resolved to `trustedProxies` the Pi, login
    method and allowed methods `openid`, token expiry `never` and user
    creation `login`. With no identity provider, `needs-bootstrap` read
    `bootstrapped: false`, the hazard `smoke.sh` fails.
  - Ghostfolio started with no identity provider, its endpoints being
    given; `/api/auth/oidc` answered 302 to `/application/o/authorize/` on
    `auth.<domain>`, and its global permissions were `enableAuthOidc` and
    `createUserAccount`.
  - linkding's `/oidc/authenticate/` answered 302 with PKCE and the
    redirect `https://links.<domain>/oidc/callback/`.
  - Wallos, against a stand-in token and user-info server: the sign-in page
    offered Authentik alone, with the scope `openid email profile wallos`
    and the redirect `.../index.php`; a local registration with the first
    partner's address made account 1; that partner, `email_verified` and
    `wallos_account: household`, linked the claim to account 1; the second,
    another `sub` and address and the same claim, signed in to account 1,
    two login tokens on it; a missing claim was refused; another claim with
    an unknown address got `oidc_user_not_found` and made no account; a
    posted password was refused.
  - Monica: with `Host: evil.example`, every link was still
    `https://people.<domain>`; `/register` served the first account's form;
    MariaDB's log held no root password. Under Apache, `.php`, `.PHP7` and
    `.phtml` in the uploads answered 403, and a `.txt` and a file with no
    extension were served as text. A throwaway Apache with
    `zz-hardening.ini` reported `register_argc_argv`, `expose_php` and
    `display_errors` off and sent no `X-Powered-By`; without it, all three
    on and `X-Powered-By: PHP/8.2.34`.
  - Monica's key: inside `monica:4.1.2-apache`, Laravel's encrypter took 32
    raw bytes and the base64 of 32, and refused 31 bytes and the base64 of
    16, which `validate.sh` holds `MONICA_APP_KEY` to.
- The household ledger (`tools/household`, against
  `docker.io/actualbudget/actual-server:26.9.0` run hardened, two budgets
  made through `@actual-app/api` 26.9.0):
  - The harness passed 25 of 25 from source in 45.5 s, and 25 of 25 with
    each step run in the built image, read-only with every capability
    dropped, in 64 s. It covers refused configuration and tokens; converge
    creating, idempotent, `--check` naming drift and putting it back by the
    rule's own ID, a stray split rule reported and left; the rules on
    import; the mirror's dry run, adds, rerun, an edit, a deletion, copies
    changed by hand, drift it did not make, settlements pending and stale,
    old and recent cut-overs, and an encrypted budget's new sync ID; and the
    lock. No line of the mirror's output carried an amount or a payee.
  - Ten mutations, each on a scratch copy, each made the harness fail:
    no stamping of split lines (#4805); a check that always agrees; a
    mirror touching any row; no pending allowance; an amount in the output;
    `HOUSEHOLD_SINCE` ignored, which first passed because every cut-over
    tested was older than the settlement window, until a recent one was
    added; no drift reported; no stray detection; rules recreated rather
    than corrected; the lock opened without `O_EXCL`.
  - After review, three cases were added: one settlement's two sides dated
    20 and 22 days ago; T with its text condition deleted, and then a copy
    of T moved to another stage beside it; and a category of a `Shared`
    name added in a group after `Shared`. The harness passed 28 of 28 from
    source, and each new case, run alone against the code before it,
    failed: the settlement as not matched in 14 days with both accounts
    agreeing, T as lacking with the changed rule unnamed, and the copy
    moved to the other group.
  - Through Compose and `scripts/household.sh`, renamed, as 2000 with a
    read-only root on an internal network alone: each command with
    `HOUSEHOLD_*` empty exited 2 naming exactly what it needs; `check`
    failed, converge created, `check` passed; the worked example of
    docs/06-household.md, section 2, imported and mirrored, gave "Bob owes
    Alice 54.00" from both budgets, "IOU Bob and IOU Alice agree", and the
    category totals that section states. Two runs at once: the second
    waited for the lock, both exited 0, no lock was left. With Actual
    stopped, starting and removed, the script said `exited`, `starting` and
    `not there`, each exit 1; the first version said `unhealthy` for a
    stopped container, Docker keeping its last health, and was fixed.
  - The image, built from the repository's Dockerfile with a proxy CA added
    (section 7, item 5): `better-sqlite3`'s musl binary installed with no
    compiler, loading SQLite 3.53.2, on Node v22.23.3, the base
    `node:22.23.3-alpine` at the digest Docker Hub lists. The lock file
    holds 69 packages, each from registry.npmjs.org with a sha512
    integrity.
- Backups, the drill and a restore, on the real stack under project
  `personal`, from a test copy, its ports on a loopback address, with data
  seeded in each app:
  - `backup.sh` took 1.3 s: five SQLite databases, linkding's in WAL mode
    among them, `pg_dump` and `mariadb-dump`, a `MANIFEST` over ten files,
    `OWNERS` recording 33:33 for linkding's and 2000:2000 for the rest;
    `config.tar` with numeric owners and none of `ghostfolio-db`,
    `monica-db`, `monica/framework`, a live database or its `-wal` or
    `-shm`; `env.age` decrypting with the test key.
  - It failed, as designed: Ghostfolio's Postgres stopped; Monica's MariaDB
    stopped with `people` on (with it off, a note and an archive);
    `BACKUP_KEEP=0`, writing nothing; the restore marker present; the
    recipient empty, writing the archive with `env.names` and then failing.
    With `BACKUP_KEEP=3` the prune kept the three newest and removed a
    pruned archive's `.pushed` mark and an orphan mark.
  - The drill passed in 15.7 s: five databases and their owners, the
    Postgres dump parsing, the MariaDB dump loading into the throwaway
    server, 95 tables and 741 rows. Each of twelve tamperings failed it: a
    `MANIFEST` mismatch, a corrupted page, an `OWNERS` line missing, extra
    or garbled, a truncated Postgres dump, a truncated MariaDB dump, a bad
    statement, an appended `DELETE`, a `DROP` with foreign keys off, every
    `INSERT` removed, an archive with no database, and the stacks pinning
    MariaDB twice; an image that could not be pulled left the dump
    unchecked, and failed.
  - A restore, after data had changed in all four apps, finished in 88 s
    with all nine services healthy: linkding back to three bookmarks, Wallos
    to two subscriptions, Monica's migrations to 276, Ghostfolio's tags to
    three; the owners and modes of all 33 archived entries identical to the
    tree before the backup; the household timer stopped and started again,
    the marker written and removed. With a one-off job running, the first
    version stopped the stack before refusing, and a retry after a failed
    restore did not restart the timer; both were fixed, and run again.
  - `backup-push.sh` with rclone 1.71.1 against a local remote: an unset
    remote, an inline connection string, an unknown remote and a missing
    recipient were refused; a key that could delete pushed, wrote the mark
    and then failed on the probe; one that could not passed; `--force`
    pushed again; the remote object, decrypted, was the archive byte for
    byte; a remote reporting the wrong size failed with no mark left; with
    the backup's lock held, it waited and went on.
- The host scripts, in a private mount namespace with a copy of `/etc`:
  - `setup.sh` as a non-root operator generated the eight secrets in their
    shapes, then said every secret was set; refused, generating nothing,
    while `monica-db` held a file and `MONICA_APP_KEY` was empty, and while
    `sudo` failed; and its preflight refused this kernel for want of IPv6.
    Its stack step built the job's image from a stand-in Dockerfile
    (section 7, item 5), removed Monica's three containers
    with `people` off while a one-off run went on, and after `daemon.json`
    was touched recreated the six running containers it had started before.
  - `host-prep.sh` against the real daemon made the account `personal`
    (2000), the trees with their owners - 33:33 for linkding's and
    Monica's - and the five networks with their bridges, ranges, `internal`
    and `enable_icc=false`; a rerun changed nothing; a network made without
    its range and `--internal` was recreated, its drift named; one made
    without `enable_icc=false` with a stopped container attached was
    refused, naming the container; `monica/app` replaced by a link to a
    root-owned directory was refused, and the directory left as it was.
  - `schedule.sh` installed and removed the push, household and alert units
    with their settings, and `systemd-analyze verify` passed the set but for
    scripts not yet written in that copy. `alert.sh`, against a local
    capture server: one post for a backup's failure with its unit and the
    archive's age; the household's first failure held, the second sent, the
    third suppressed within the hour; a 500 and a 302 each failed.
  - `check-tags.sh` against the registries: Postgres 18.6 and linkding
    1.47.0 current, Node 22 and Monica 4 held, five pins behind (section 7,
    item 30), the job's image passed over as built here, the lockstep at
    26.9.0; on a scratch copy, a `FROM` with no registry, the API at 26.10.0
    and a missing lock file each failed.
- `validate.sh`:
  - On a filled copy it exited 0 in about 5.5 s, with three notes: Monica's
    mail logged, `BACKUP_OFFBOX_REMOTE` empty, and no `personal_*` networks
    in Docker yet. Its walk of Proxmox's firewall covered 2,081 flows.
  - 210 crafted breakages, each a fresh copy with one change, each produced
    its failure or note and none on a note line where a failure belonged:
    `.env` syntax (9), the firewall values (3), the values check (over 60,
    from placeholders to household shapes, mail, the age recipient's
    checksum and the remote's form), crashes of each Python block (7),
    rendering and nft (5), the Proxmox walk (9), Compose (3), the
    invariants (over 90: ICC both ways, fixed addresses, the Pi's 443 given
    to a prefix, to Monica or unkeyed, every database row, `EXCLUDES`, the
    lockstep, the job's build, every pin, Monica's mounts and settings,
    long-syntax ports), Docker's live networks (7, on scratch networks) and
    the scripts (7).
  - With `.env.example` copied as `.env` it failed on the eight generated
    secrets, the four sign-in secrets, the recipient and Compose's `:?`; in
    the repository with no `.env` it failed at once, writing nothing.
- `smoke.sh`, in a renamed copy of the full stack beside stand-ins: a
  network namespace for the Pi serving Authentik's discovery over TLS, DNS,
  80 and 3128, an internet trace and a mail server, Proxmox emulated by one
  drop, and the firewall loaded for the copy's bridges alone:
  - Before writing it: a container on one bridge opened another bridge's
    port published on the host's address, Docker's DNAT and its accept for
    that port each counting one packet (section 7, item 1).
  - Nine runs drove each check's pass and most of its failures, all but
    those section 7, item 31, lists. The first, as found
    after install, failed exactly the first-run items, the published-port
    gap, `docker-proxy` (on in the test daemon), the firewall's persisted
    state, the missing archive and the timers; the last passed every line
    but the note on `BACKUP_OFFBOX_REMOTE`, in 58 s. Planted faults each
    failed their line: the firewall widened four ways; Ghostfolio's
    database on `personal_direct`; Valkey without its password; a client's
    discovery slug removed; a password row in Actual's `auth` table and an
    administrator's `HOUSEHOLD_TOKEN`; Ghostfolio's sign-up reopened;
    Wallos's Disable Login on, and its password sign-in back; a linkding
    account with a usable password; `APP_FORCE_URL=false`; a DHCP lease, an
    IPv6 neighbour, the Pi's 80 answering, the recovery tools answering 200;
    an archive 30 hours old and no `.pushed` mark; ICC on with the drop
    removed, every neighbour's port opened; an undeclared network; Monica's
    mail on a closed port; a missing or stray timer; a household run failed,
    stale or never run; an Actual started while discovery answered 404,
    `bootstrapped: false`, which smoke failed three ways.
- The gateway, as it concerns this repository: its `validate.sh` with this
  checkout beside it exited 0 with 89 OK lines, failover off and on,
  matching all five ports, five monitors and their health paths, five
  services' own addresses and the four clients' IDs, from `.env.example`;
  on copies with a filled `.env` here, the clients' secrets and the shared
  values as well. Among its 62 crafted failures, those of this VM's side
  were each caught: a personal application unbound, bound to
  `jellyfin-users` or to `gateway-admins`; a route to this VM on
  `chain-household` or `chain-internal`; a client unbound, with
  `refresh_token`, a regular-expression redirect or a redirect to no route;
  enrolment into `personal`, and `personal` under `gateway-admins`;
  Wallos's health path, Monica's profile and linkding's service renamed;
  Actual's discovery slug, Ghostfolio's issuer without its slash, Wallos's
  redirect and an extra scope; a secret or a client ID apart; and this
  VM's address, `DOMAIN` or profiles differing. Traefik v3.7.14 took a
  server out of its route when its health check followed an absolute
  redirect, which is why Monica's health path is `/login` (section 5).
- Three commands docs/02-install.md and docs/05-operations.md give, on
  throwaway containers of the pinned images: linkding's promotion of an
  account through Django's shell, as 33, left it a superuser with no usable
  password and its files 33's; its clearing of every account's password took
  two accounts with one each to none; Monica's invitation, made through its
  own form after a first registration, stored a 100-character key, and
  `/invitations/accept/<key>` answered 200 without the signature and expiry
  the mailed link carries, and 404 for a wrong key.
- These docs: every mermaid block parsed with mermaid 11.4.1's own parser;
  every file was searched for em dashes, section signs and US spellings,
  and every variable, make target, script, path and section a doc names
  was checked against the tree.
- After review, the changes it asked for, on scratch copies of the
  repository and stand-ins, none on the VM:
  - The firewall: the template rendered and passed `nft -c`; loaded in a
    scratch namespace, nft listed the drop of a DNAT'd connection right
    after the `LAN_IF` drop and before `docker0`'s accepts. Network
    namespaces then stood in for the LAN, the Pi at 192.168.0.2 and a
    stranger at .5, and for Monica, linkding and Ghostfolio at their fixed
    addresses on `pers-ingress` and `pers-direct`, with Docker's DNAT of
    `192.168.0.23:3333` written by hand: with the rendered table loaded,
    the Pi opened it and the stranger, Monica and linkding did not, the
    drop counting six packets; with the template less the drop, Monica
    opened it. `firewall.sh` in a scratch namespace, answered `no`, applied
    the template and passed its keep-check, then reverted; with the drop
    removed, or narrowed to one interface, it refused to keep the ruleset
    and reverted.
  - `validate.sh` on the tree with a filled `.env` exited 0 with 14 OK
    lines. Eleven copies, each with one change, each failed with its own
    line: the drop removed, narrowed to `pers-ingress`, or moved after
    `docker0`'s accepts; the source key taken from Monica's mail exception;
    an accept to `LAN_IF` on port 25 naming no interface in; a
    `categories.txt` of comments alone, one naming a category twice, and
    none; a second MariaDB tag in an `x-` block; Postgres's `image:` line
    quoted, which Compose takes and `restore.sh`'s pattern misses; and
    Monica's database bound below `CONFIG_ROOT/monica-db`.
  - A second review found four changes the two firewall checks or the pin
    check let through, each run on a copy: the drop narrowed by
    `ct state established`, and the drop moved ahead of the Pi's accept,
    both passed by `validate.sh`; that move, and an interface match written
    after the drop's counter, both kept by `firewall.sh`; and Postgres's
    `image:` with its value on the next line, which Compose takes and
    `restore.sh`'s pattern finds nowhere, passed by `validate.sh`. Fixed,
    `validate.sh` failed each of them, the Pi's accept removed, and the
    eleven copies above, and passed the tree; `firewall.sh` in a scratch
    namespace refused the drop removed, narrowed to an interface before or
    after its counter, narrowed to established connections, or ahead of
    the Pi's accept, and kept the tree's.
  - The drill, with a real `mariadb:12.3.2` throwaway, on archives shaped
    as `backup.sh` writes them with the dump at 0640, 0600 and 0644: before
    the change, 0640 failed as not loading, on `Permission denied`; after
    it, 0640 and 0600 loaded, and a dump with a syntax error still failed.
  - `restore.sh`'s restore, with `docker` and `systemctl` stubbed so that
    no Compose call reached a project: a job run in progress, `down`
    failing, a container still running, success, the timer disabled, and
    `host-prep.sh` failing after the move. Before the change, a failed
    `down` and a container still running left the timer stopped; after it,
    the timer started once on every way out before the move and on
    success, never while disabled, and stayed stopped, saying so, after
    half a restore.
  - `backup.sh`, with `docker` stubbed: a recipient one character off, and
    the private key's line in its place, each wrote the archive with
    `env.names`, failed and exited 1, where before each wrote no archive; a
    valid recipient wrote `env.age` and exited 0.
  - `smoke.sh`'s new code, cut from the file and run against stubs: a
    backend publishing 5432 failed, and its later pass no longer said it
    published nothing; the unfinished-restore marker failed, quoting its
    line, and its absence passed; the household model check passed on exit
    0 and failed on 1, 2 and 75, the last as unverified.
  - `setup.sh --list`, and dry runs of the whole order, `--from stack`,
    `--reload` and `--only backup`, put `backup` between `schedule` and
    `smoke` and left it out of `--reload`; `systemd-analyze calendar`
    parsed `*-*-* 02:00`. `bash -n` passed every script, and shellcheck
    0.11.0 found nothing at any level that the tree before the change did
    not.
  - The gateway's `validate.sh`, on scratch copies of the gateway and its
    three siblings, this tree among them: exit 0, the personal sign-in
    parity passing. With `Personal email` taken from the gateway's linkding
    client, it failed on linkding's `OIDC_RP_SCOPES`; with the tree before
    the change, which left linkding's scopes to its default, it passed.
  - docs/01-proxmox.md, section 4's listing of the newest archive off the
    VM, with rclone 1.71.1 over an alias of a local directory holding two
    archives and two delete probes, printed the newer archive and no probe.
    That an English locale's `sort` puts the probes after the archives was
    the review's finding, run there with `en_AU.UTF-8`.
- After the stand-in house, the changes it asked for, on scratch copies of
  the repository, none in the stand-in house and none on the VM:
  - The published-port drop needed no change: review had put it in the
    template, and the stand-in house's trial of the same rule, above, is
    its proof at run time.
  - `validate.sh`'s check of the firewall's shape (section 3, invariant
    16), on the tree with a filled `.env`: exit 0 as root, and as `nobody`
    on a readable copy, its nft steps through an unprivileged user
    namespace as the operator's are, each printing that the firewall holds
    its shape. 28 crafted templates, each a fresh copy with one change, each
    failed it with its own line: the LAN's drop removed; the Pi's accept
    removed, or widened to any LAN source; `@pi` widened; the drop of
    `personal_direct`'s, `personal_ingress`'s or the internal networks'
    egress removed, or the internal one narrowed to two of them; either
    undeclared-bridge drop removed, or the first sparing an `eth1`; SSH
    from the whole LAN; `@ssh_from` widened; `tcp dport 8080 accept`, a bare
    accept, the policy `accept`, and the stand-in house's
    `iifname "eth0" accept` in the input chain, and a jump to a third
    chain; `@resolvers` widened; `docker0`'s drop removed, its rules as
    they were before, its DNS to any host, and an exception to the Pi's
    443 from it; `personal_direct` accepted to a LAN host; an accept of
    `LAN_IF` ahead of the LAN's drop; a bare accept, `ct state new accept`
    and a `return` from `pers-ingress` in the forward chain. On the tree
    before, 21 of the 24 that apply there passed with no failure, all but a
    bare forward accept and the Pi's accept removed or widened; the four
    `docker0` cases do not apply there, and its `docker0`, open, passed.
    The five firewall cases of the review above - the published-port drop
    missing, narrowed and late, Monica's mail unkeyed, and an accept from
    any bridge unkeyed - each still failed. A second review then found
    two ways past it, each passing with no failure until corrected: a
    verdict map, as `iifname vmap { LAN_IF : accept }` ahead of the LAN's
    drop, the same for `docker0` ahead of its drop, and
    `tcp dport vmap { 8080 : accept }` in the input chain; and Monica's mail
    exception widened to every port, or to port 25 as well. It also found
    the check failing a sound `.env`: a Pi beside `ADMIN_SUBNET`, at .240 or
    .223 with .224/28, or an `ADMIN_SUBNET` of the one address beside the
    Pi, which nft's auto-merge lists as one range. Since, each of the five
    widenings fails with its own line, those three `.env`s pass, `@ssh_from`
    widened by one address beside such a Pi still fails, and the 28 cases
    and the review's five above still fail.
  - `docker0`: the rendered template passed `nft -c`. In a scratch network
    and mount namespace holding a stand-in `docker0` and `pers-direct`,
    each with a container, a LAN with the Pi on 53, 80, 443 and 3128 and a
    television on 8080, an internet host on 80, Docker's masquerade and
    the rendered table: with the template before, `docker0`'s container
    opened the Pi's 80, 443 and 3128 and the television's 8080; with the
    new one it opened the internet host and the Pi's 53 alone, as
    `pers-direct`'s did, the new drop counting 8 packets. No table was
    left in the host's namespace.
  - `host-prep.sh`'s merge of `daemon.json`, its block cut from the file and
    run in a private mount namespace with `/etc/docker` a scratch directory
    and `systemctl` and `docker` stubbed, over eight files: none wrote the
    five keys and restarted Docker; the same settings in another layout
    were already correct, with no restart; `registry-mirrors` beside a
    syslog driver and other resolvers kept the mirror, named it, and
    replaced `dns` and `log-opts` whole, and a rerun was already correct; a
    blank file was taken as `{}`; `userland-proxy` written `0` was rewritten
    `false`; a trailing comma, a JSON list and `dns` given twice were each
    refused, exit 1, the file byte for byte as it was. The host's own
    `daemon.json` was not touched.
  - Monica's mail: `validate.sh` noted `smtp` on 587 with `tls`, passed 465
    with `ssl`, failed 25, and with `log` on 465 noted only the logged
    mail. Inside `monica:4.1.2-apache`, with no network, Monica's own mail
    manager built implicit TLS for 465 with `ssl` and with `tls`, and not
    for 587 with either, `verify_peer` at its default, true, in all four.
    With `.env.example` copied as `.env`, `validate.sh` printed the same
    failures and notes as with the one before.
  - `schedule.sh`, in a private mount namespace with a scratch
    `/etc/systemd/system`, a `systemctl` stub and `BACKUP_OFFBOX_REMOTE` and
    `ALERT_URL` set: exit 0, the push's timer at `*-*-* 03:50`;
    `systemd-analyze verify` passed the push's and the backup's units, and
    `systemd-analyze calendar` the time.
  - `bash -n` passed every script; shellcheck 0.11.0 found nothing at
    warning level, and at every level nothing but `validate.sh`'s
    deliberate SC2016, which the tree before has too.
  - The household job, `tools/household`, was not changed, and its harness
    not run again.
  - Against the blind spots selfhost-apps' review found in its own firewall
    walk (section 7, item 34), on scratch copies of the tree with a filled
    `.env`, each a fresh copy with one change. 54 templates against table inet
    personal's checks, 40 of them new, each fails now with its own line. 45 of
    them failed before as well, on the shape check: a verdict map named, or
    jumping to a third chain, and a jump and a goto to one; a named set of
    interfaces in the input chain, ahead of the LAN's drop or `docker0`'s, and
    as the output interface ahead of `personal_ingress`'s drop, a set of
    protocols from `personal_direct` and into the input chain, of ports taking
    Monica's mail to 25 as well, and of connection states holding `new` ahead
    of the LAN's drop; an accept keyed on linkding's fixed address to home, on
    Actual's from the LAN, on linkding's into the input chain, and on an
    address newly fixed for Ghostfolio's database, its stack and
    `PERSONAL_FIXED` to match; SSH from `ip6 saddr ::1`, `::192.168.0.2`
    accepted from the LAN, and IPv6 from `personal_direct` ahead of its drop;
    Actual's and `personal_direct`'s exceptions to the Pi's 443, Monica's DNS
    and an internal network's DNS each widened to any port or to more ports;
    ICMP to home from `personal_direct`, to the resolvers, from Monica's
    addresses and from `docker0`, ESP from the LAN, GRE and SCTP into the
    input chain, and `redirect` and `nd-redirect` among the input chain's
    ICMP; and fourteen of round 2's, of verdict maps, interface sets, widened
    exceptions, all of ICMP and `@ssh_from` widened, beside a merged Pi among
    them.
  - Eight passed with no failure until this change: a second table, with a
    prerouting chain giving a LAN host the Pi's address or a forward chain of
    its own accepting `pers-direct`; `flush ruleset` at the top, and again
    split by a backslash; Docker's `ip filter` made and deleted;
    `destroy table ip nat`; an `include` beside the table; and
    `delete table inet personal` at the end, which left nft nothing to list. A
    `flush ruleset` after the first statement failed `nft -c` before, and
    fails this check as well now.
  - Eleven Proxmox files, `proxmox_firewall` given one more rule: an IN accept
    from one LAN host on 22 or on anything, from a /27 on 8006, to the
    broadcast address on 137 and to linkding's address routed through the VM,
    and an accept of `fe80::5` or of `::c0a8:32`, 192.168.0.50 as an integer,
    in or out. Those nine passed and fail now, the low address walked as IPv6;
    a GRE accept and an OUT accept to a LAN host failed before and after. The
    walk covers 3,869 flows, where it covered 2,081.
  - Controls: the tree, the Pi at .240, .223 and .230 beside or inside
    .224/28, and an `ADMIN_SUBNET` of the one address beside the Pi each exit
    0, as does linkding's address named by a counter alone, and a DNS
    exception keyed on a fixed address from `personal_apps` still passes
    (section 7, item 34); the undeclared-bridge drops written `!= @declared`
    fail, as before, the check reading the set as able to hold anything. Each
    new block, made to crash, fails. The 53 of round 2's cases its log
    records, rerun, each gave the same exit.
  - `validate.sh` on the tree exits 0 as root, and as `nobody` with both nft
    steps through an unprivileged user namespace, each printing that the file
    replaces table inet personal and touches no other table. `bash -n` passed
    every script; shellcheck 0.11.0 found nothing at warning level, and at
    every level the same as the tree before.
  - `host-prep.sh`'s reading of `daemon.json`, its block cut from the file,
    over fourteen files beside `dockerd --validate` of Docker 29.8.2: UTF-16
    with a byte order mark, either way round, which Docker reads, was refused
    and is merged now, written back as UTF-8 that Docker reads, and the same
    settings in UTF-16 are already correct; a UTF-8 mark is read as before;
    UTF-16 without a mark, a mark before broken JSON, a trailing comma and a
    list are refused, as Docker refuses them, and a key given twice, in UTF-16
    too, by design.
- On 2026-10-10, the household job's split of what the rules missed
  (section 5), with the harness in `tools/household/test` against
  `docker.io/actualbudget/actual-server:26.9.0` in a throwaway container:
  - The gap first, on the code before the fix: new steps imported purchases
    uncategorised and gave them a category afterwards, one through the
    awaited batch (Groceries) and one through `api.updateTransaction`
    (Dining out, polled until it landed), and added `#theirs` afterwards to
    a third through the batch, each beside a twin given the same category
    or notes at import. The suite passed 30 of 30 asserting the gap: no
    rule ran on any edit, and after `mirror` the three were still whole,
    with no copy in the other budget, while the mirror copied the twins,
    "1 added" one way and "2 added" the other, and printed that `IOU Bob`
    and `IOU Alice` agree.
  - A probe dumped every field of a rule's split made at import, to match
    the job's to it: the purchase's payee blanked, the lines' sort orders 0
    and -1, the transfer line's note `<partner>'s share`, not cleared. A
    `Shared` purchase tagged `#theirs` after its import kept S's split.
  - After the fix: the edit still runs no rule, kept as a standing check;
    the dry run counts the splits and writes nothing; the run splits; a
    rerun prints no change. The job's splits equal their twins' rule splits
    line for line, rounding included: -33.33 at 60% gives -20.00 and
    -13.33, at 40% -13.33 and -20.00, and `#theirs` 0.00 and -12.34. The
    lines are stamped, the IOU leg exists, and the copies land in both
    budgets with their categories and notes. Left alone: a row dated before
    `HOUSEHOLD_SINCE`, a row on an unlisted account, an uncategorised row,
    a settlement transfer tagged `#theirs`, and every copy in the IOU
    accounts though they sit in `Shared` categories; every existing split
    kept its line IDs and amounts.
  - A 70/30 split made by hand, a line into `IOU Bob`, saved through the
    batch the interface uses, not clicked, was copied as a rule's is, -30.00
    with its first non-transfer line's category, stamped, and never split
    again (section 7, item 22).
  - The first run after the fix failed three steps with HTTP 429:
    actual-server's own limiter allows 500 requests a minute from one
    address, and its log showed about 500 in a minute. The harness now reads
    `RateLimit-Remaining` and `RateLimit-Reset` from `/health` and waits
    out the minute when few are left.
  - The suite passed 33 of 33 from source in 75 s, and 33 of 33 in 64 s
    through `personal-household:26.9.0` rebuilt from a copy of the
    Dockerfile differing only by a proxy CA and proxy arguments (section 7,
    item 5), the image's `/app/src` identical to the tree's. `node --check`
    passed every file in `src/`.
- On 2026-10-10, Actual from 26.9.0 to 26.10.0, the API and the job's image
  with it (section 5):
  - Read: the release notes of 26.10.0, the only release between the two,
    and actualbudget/actual's tracker, searched that day, holding no issue
    filed against it. The two images' server bundles, diffed with their
    chunk names aside: accounts, sessions, OpenID, the sync endpoints and
    the rate limits unchanged; `load-config` reading the two `_FILE`
    variables; the server's own migrations the same, `.migrate` naming them
    as before. `@actual-app/core`'s source and the API's bundle at both
    versions, for what the job uses: `batchUpdateTransactions` reads the
    accounts only when an edit sets one (#8944), and runs no rule; the rules
    on import run each rule's conditions and actions as before, fetching the
    running balance only for a rule that reads it (#8946), with the parent's
    notes, payee and account on each split line for formulas (#8898), and
    fixed-percent still rounded by `Math.round`; `importTransactions` and its
    matching unchanged; `init` with a session token unchanged; sync now
    deferring a message for a table or column it does not know (#8519,
    section 7, item 36), with a migration adding `messages_pending` to each
    budget's database; and `init` now proving its data directory writable.
    The web bundle's `onSave`, the phone's `TransactionEdit`, **Run Rules**,
    the menus docs/06-household.md names and the Net Worth report's filter
    as at 26.9.0. New in that bundle (#8802): `fetchNewsFeed`, from the
    browser, of `news.json` on raw.githubusercontent.com every six hours,
    on unless `showNewsFeed` is unticked in Settings, as
    `notifyWhenUpdateIsAvailable` gates the release check; the server's
    `connect-src` allows any https origin.
  - Moving the API: `npm install` moved `@actual-app/api`,
    `@actual-app/core`, `@actual-app/crdt` and `better-sqlite3`, which the
    API pins; dropped 36 packages, `prebuild-install` and `bindings` and
    what they pulled in, for `node-addon-api`; and lifted `uuid` from 14.0.2
    to 14.0.3, which nothing asked for, and which was put back. npm then
    left the lock as it was, 34 packages, each from registry.npmjs.org with
    a sha512 integrity.
  - The first build of the image failed: npm ran node-gyp over
    `better-sqlite3` 13's `binding.gyp`, which wants a Python that
    `node:22.23.3-alpine` lacks, though the package carries its musl binary
    and loads it first; on the host, with a compiler, it had built a binary
    nothing loads. With `ignore-scripts` in `tools/household/.npmrc`, the
    image built with neither, loading `prebuilds/linuxmusl-x64.node`, SQLite
    3.53.4, on Node v22.23.3, and `npm ci` on the host built nothing.
  - The harness passed 33 of 33 from source in 75 s, and 33 of 33 in 69 s
    through `personal-household:26.10.0`, built from a copy of the
    Dockerfile differing only by a proxy CA and proxy arguments, its
    `/app/src`, lock file and `.npmrc` identical to the tree's. Its standing
    checks held: no rule runs on a saved edit, an unstamped split line still
    swallows a later import of its amount (#4805), and a category's name
    repeats across groups.
  - A probe ran `model.js`'s two findings again: a 50% rule and a
    `#split70` rule on one -100.00 purchase left 0.00 and -30.00, both into
    the IOU account; a split rule with no account test split a row in the
    IOU account into a transfer to itself, -25.00 and -25.00.
  - actual-server 26.10.0 as the stack runs it, from `docker compose config`
    with the test `.env`: as 2000:2000, read-only, every capability dropped,
    `no-new-privileges`, `ACTUAL_HOSTNAME=0.0.0.0` with the rest of its
    environment, and its own healthcheck, healthy at its first check,
    `/info` naming 26.10.0. With no Authentik it logged
    `configuration-error` and served with `/account/bootstrap` open, and a
    posted password made an administrator, as at 26.9.0 (section 5);
    `smoke.sh`'s reading of `account.sqlite`, through the image's own
    `better-sqlite3` 13, then said `methods:password`.
  - An upgrade in place, against a stand-in OpenID provider, the discovery
    URL alone pointed at it: 26.9.0 bootstrapped OpenID; alice signed in as
    owner and administrator, bob and `actual-bot` as ordinary users; alice
    made a budget through the 26.9.0 API and granted the bot access, and the
    bot wrote to it. The same `/data` under 26.10.0: healthy, `.migrate`
    unchanged, OpenID alone in `needs-bootstrap` and in `auth`, the three
    sessions valid with their roles, a password sign-in and
    `/account/bootstrap` refused, an anonymous session check 401, a new
    sign-in an ordinary user; the bot, through the 26.10.0 API, read the
    budget and wrote to it, and alice's 26.10.0 API read that.
  - Back to 26.9.0 on that `/data`: healthy, OpenID configured; the 26.9.0
    API refused the bot's copy 26.10.0 had migrated,
    `out-of-sync-migrations`, and read the budget from a fresh directory
    (docs/06-household.md, section 9).
  - `validate.sh` on a filled copy exited 0 with its three notes, and failed
    a copy with the job's tag, and one with the lock file, left at 26.9.0;
    `check-tags.sh` reported actual-server 26.10.0 current and the lockstep
    at 26.10.0, and the lockstep apart on the first of those copies.
- On 2026-10-10, Ghostfolio, Wallos and MariaDB moved, and Valkey stayed
  (section 5):
  - Read: Ghostfolio's changelog from 3.74.0 to 3.82.0, and the two tags'
    source diffed: of sign-in, the discovery URL's helper and a status check
    alone, passport-openidconnect still 0.1.2 and the auth controller,
    strategy and service unchanged; `main.ts`'s shutdown hooks and its
    security headers behind the new flag; the one new variable; the liveness
    route; deletion of one's own account under subscriptions alone; two
    migrations; `npm ci` in the Dockerfile and `stop_grace_period` in
    upstream's Compose file. GitHub's issues opened since 2026-10-04, read
    that day, held no report against 3.79.0 to 3.82.0. Wallos's two commits
    from 5.8.2 to 5.8.3, and the two images' web roots, nginx, PHP and cron
    configuration and Alpine packages diffed; no issue against 5.8.3. MariaDB
    12.3.3's release notes, and the two images' scripts and configuration
    diffed. Valkey's tags upstream and on Docker Hub, their digests, and
    9.2.0-rc1's release notes.
  - Ghostfolio, on throwaway networks with the stack's own settings, from
    `docker compose config` with the test `.env`: 2000:2000, read-only,
    every capability dropped, `no-new-privileges`, `init`, the issuer and
    the three endpoints, beside Postgres 18.6 and Valkey 9.1.2 as the stack
    runs them, with Authentik's stand-in from the stand-in house serving on
    the network's gateway address, which `extra_hosts` named, and its CA
    trusted for the test alone. 3.73.0 first: healthy; alice signed in
    through the stand-in and was made `ADMIN`, bob an ordinary user, and
    alice made an account and a tag; stopped in 0.4 s, exit 143, the signal
    killing it. 3.82.0 on that database: Prisma applied the two new
    migrations, 128 in all, and `MarketData` held the new unique key and
    none of the three dropped indexes; healthy within 20 s;
    `/api/v1/health` and `/api/v1/health/liveness` answered 200. The 3.73.0
    session tokens still worked; alice and bob signed in again as the same
    accounts, roles kept, the account and tag there. Global permissions were
    `enableAuthOidc` and `createUserAccount`; with User Signup switched off,
    `enableAuthOidc` alone, which `smoke.sh`'s reading of them passed, an
    anonymous sign-up was refused 403, and a member's first sign-in made no
    account and returned without a token, while bob still signed in. It ran
    as 2000 with no effective capability under tini, and stopped in 1.9 s,
    exit 0; without `init`, Node as PID 1, in 1.8 s, exit 0.
  - Discovery at 3.82.0, the three endpoints blanked: with the stand-in
    answering, Ghostfolio asked
    `/application/o/ghostfolio/.well-known/openid-configuration`, one slash,
    and sent a sign-in to the authorize endpoint; with `extra_hosts` naming
    an address nothing answers, it failed discovery at every start and was
    restarted four times in 45 s. With the stack's endpoints and that same
    address, healthy at once, never restarted.
  - Valkey 9.2.0-rc1-alpine in 9.1.2's place, the stack's flags: healthy,
    Ghostfolio 3.82.0 healthy against it with `/api/v1/health` at 200,
    `save` empty, `appendonly no`, `/data` empty, and a PING without the
    password answered `-NOAUTH`. Its `valkey-cli` printed a warning on stderr
    for `REDISCLI_AUTH`, which 9.1.2's does not. Not adopted (section 5).
  - Wallos, the stack's settings, as root renumbering www-data to 2000 with
    its six capabilities, nginx on IPv4 by a test-only configuration
    (section 7, item 6) and the stand-in's CA in its bundle. 5.8.2 first:
    the first visit was sent to register, the household account was
    registered with alice's address, and alice's sign-in through the
    stand-in linked the claim to account 1. The same tree under 5.8.3:
    healthy within 9 s; the sign-in page with no password field and
    a link to Authentik; bob signed in to account 1, its second login
    token; a posted password returned the sign-in page, made no token, and
    left the next request unsigned in; `service-worker.php` served as
    JavaScript, not cached, its cache `static-cache-v5.8.3`, and
    `service-worker.js` the stub that loads it. nginx's and php-fpm's
    masters, crond and the start script ran as root with the six
    capabilities, php-fpm's workers as 2000 and nginx's as its own account,
    with none.
  - MariaDB, Monica's database's settings: 12.3.2 made a fresh tree as
    2000, and Monica's account made three tables, one named `select`, one
    with a foreign key, and rows with a quote and an umlaut. The same tree
    under 12.3.3: healthy within 9 s, 2000 with no effective capability, its
    entrypoint saying no upgrade was required, `mariadb_upgrade_info` still
    12.3.2, the rows intact. `mariadb-dump`, as `backup.sh` runs it with
    `MYSQL_PWD` from the container's environment, wrote a dump ending
    `-- Dump completed`. An archive shaped as `backup.sh` writes one, the
    dump at 0640, passed `restore.sh --drill` from a copy of the tree, its
    throwaway server read from the stack's pin, 12.3.3: 3 tables, 7 rows,
    in 3.3 s; the same archive with one broken statement failed it, the
    dump not loading.
  - `validate.sh` on a filled copy exited 0 with no failure and its three
    notes; `check-tags.sh` on the repository exited 0, every pin current or
    held, Valkey and Monica current; on a copy with Ghostfolio at 3.73.0
    and Valkey at 9.1.1-alpine it reported both behind, 3.82.0 and
    9.1.2-alpine, exit 1. shellcheck 0.11.0 found in `check-tags.sh` what it
    found before. The images the stacks no longer pin were removed.
- On 2026-10-16, the verification's fixes (section 5's rows for starting
  Actual afresh and for the household harness; section 7, items 27 and
  37), each defect shown on a copy of the tree before the change, then gone
  after it. dockerd was not running on the test host that day and was not
  started, so actual-server ran as `@actual-app/sync-server` 26.10.0 from
  npm, installed with no install script, under Node 22.22.0 on loopback:
  the build the image carries, its chunks' names, hashed from their
  content, those the verification read in the image.
  - Starting Actual afresh, with a scratch `CONFIG_ROOT/actual` as its
    `/data`, the stack's `ACTUAL_*` settings and a stand-in for Authentik's
    discovery document over HTTP, `smoke.sh`'s Actual block cut from each
    tree and run against it, `docker exec` standing in as node in the
    server's own package. A first start with the stand-in down: not
    bootstrapped, which both trees failed twice, as before. `account.sqlite`
    removed alone, the stand-in up: "Migrations: DONE", then "no such
    table: users"; `/health` UP, `/account/needs-bootstrap` 500 for "no such
    table: auth", `account.sqlite` 0 bytes. Before, smoke said "an answer
    that is not the bootstrap state" and "could not be read"; now one line,
    a database with no tables, `.migrate` kept, and the step to run. The
    step's own block, taken from docs/02-install.md and run from a directory
    whose `.env` names `CONFIG_ROOT`, Compose's two commands standing in as
    the server stopped and started: `account.sqlite` 69,632 bytes again,
    "OpenID configured!", bootstrapped with OpenID alone and multi-user, and
    both of smoke's checks passed in both trees.
  - `smoke.sh`'s discovery loop, cut from each tree, against a TLS stand-in
    for Authentik whose certificate is not trusted, linkding's, Wallos's and
    Ghostfolio's `sh -c` run here with curl 8.5.0: before, 18 lines, 15 of
    them untagged, curl's advice after each FAIL; now three FAIL lines, each
    naming the certificate problem. With the certificate trusted, three OK
    lines, as before.
  - `smoke.sh`'s IPv6 check, cut from each tree, with `LAN_IF` ens18, which
    this host lacks: before, "ens18 has no IPv6 address, so this VM sends
    nothing over IPv6", a pass; now a failure naming the missing interface.
    eth0 and lo passed as before, with no IPv6 address on a kernel booted
    without it; the `ff02::1` branch was not run.
  - The household harness, with a stand-in for the three docker commands
    `server.mjs` makes, running that server package in the container's
    place, and faults put into the test process by `--import`. The first
    `/health` request never settling but for an abort: before, "Promise
    resolution is still pending but the event loop has already resolved", 3
    passed, 30 cancelled and the server left running, as in the
    verification's run; now aborted after ten seconds, 33 of 33, nothing
    left. The same request deaf to its abort: before, the same; now the
    same cancellation, and `after()` removed the server. `api.shutdown()`
    never settling: before, the 30 passed, then the run waited until it was
    killed at 300 s, the server left running; now the server was removed a
    minute after the last test, and the run still waited until killed
    (section 7, item 37). Five runs as they stand: 33 of 33 each, in 77 or
    78 s, nothing left.
  - Not run that day, for want of dockerd, and run on 2026-10-17 (below):
    the household suite against the server's image in Docker, and through
    the job's image (`HOUSEHOLD_TEST_IMAGE`); and actual-server's image and
    its Compose service. `smoke.sh` whole against a running stack was not
    run on either day; its Actual block was, against the image.
  - `.env.example`'s line on WireGuard peers and the row on apps left out,
    now weighed against 3 GiB: read, not run.
  - `validate.sh` with the contract's `personal.env`: 16 OK, no FAIL and
    its three notes, the same as before the change, one of them that
    dockerd was not reachable. ShellCheck 0.11.0 found nothing at warning
    level in `smoke.sh`, and at every level the same 7 notes as before;
    `bash -n` passed.
- On 2026-10-17, the fixes of 2026-10-16 run live, with dockerd 29.8.2 and
  Compose 5.6.0 on the same host, and a defect they left in the household
  harness found and fixed (section 5).
  - Starting Actual afresh, through `actualbudget/actual-server:26.10.0`
    started by Compose from a copy of the tree with the contract's
    `personal.env`, `CONFIG_ROOT` a scratch tree, and `stacks/budget.yaml`'s
    service as written but for a test-only override: the container renamed,
    published on loopback, the two external networks replaced by bridges
    made with `host-prep.sh`'s options under other names, and
    `auth.<DOMAIN>` pinned to the proof bridge's gateway, where a stand-in
    for Authentik's discovery document answered over TLS, its certificate
    trusted through `NODE_EXTRA_CA_CERTS`, or nothing did. `smoke.sh`'s
    Actual block, cut from HEAD and from the tree, ran against the
    container, its `docker exec` included. A first start with discovery
    refused: `/account/needs-bootstrap` 200, not bootstrapped, no sign-in
    method, which both trees failed twice. The step's own block from
    docs/02-install.md, section 4, step 1, run from the copy, its four
    commands as written and the Actual block in place of `sudo make smoke`,
    discovery still refused: up again in 3 s, `/account/needs-bootstrap`
    200 with `bootstrapped` false and `account.sqlite` 69,632 bytes, a
    first start's state. The step as HEAD gave it, `account.sqlite` alone,
    the stand-in answering: "OpenID configuration found", then "no such
    table: users"; `/health` UP, `/account/needs-bootstrap` and an OpenID
    sign-in 500, `account.sqlite` 0 bytes, `.migrate` kept. HEAD's smoke
    said "an answer that is not the bootstrap state" and "could not be
    read"; the tree's, one line naming the empty database, `.migrate` and
    the step. The step as it now is, from there, the stand-in answering:
    "OpenID configured!", bootstrapped with OpenID alone and multi-user, an
    OpenID sign-in answered with the stand-in's `authorize/` endpoint, and
    both of smoke's checks passed in both trees. Run twice from a fresh
    tree, the same both times.
  - The household suite, `npm test` in a copy of the tree, its server
    `actual-server:26.10.0` in Docker as the harness starts it, a shim
    labelling each container: five runs, 33 of 33 each, in 77 to 92 s, each
    run's server seen while it ran and none left after it by `docker ps -a`
    on the harness's prefix. Ctrl-C mid-suite, SIGINT to the run's process
    group after six tests: npm exited 130, and the server and the work
    directory were left, twice. Three changes were needed, each run before
    the next. A `once` handler at the foot of the file: SIGINT after six
    tests left nothing, but SIGTERM after twelve left both, the second
    SIGTERM, from node --test, ending the process halfway through. The
    handler kept: a signal at a random point inside `before()` left the
    server in 3 of 25 runs, and in 15 of 15 under strace, the process ended
    by Node's own handler during `docker run` or `docker port`, which
    node:test made before the file had loaded as far as the handler, its
    listeners then 0. The handler above `before()`: 4 of 45 runs under
    strace left it, the process ending with code 7 after its `test:enqueue`
    report to node --test, gone, failed with `EPIPE`. With the stream
    handlers as well, nothing was left in 30 such runs under strace and 25
    without, nor by SIGINT after six and twenty tests or SIGTERM after
    twelve.
  - The suite as it now stands: five runs, 33 of 33 each, in 76 to 94 s,
    nothing left; SIGINT after six tests, npm exiting 130 and nothing left
    within 2 s. Once through the job's own image
    (`HOUSEHOLD_TEST_IMAGE=personal-household:26.10.0`, its `src` and lock
    file identical to the tree's): 33 of 33 in 89 s, its 52 job containers
    each removed by `--rm`, nothing left.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck 0.11.0 on the path and dockerd reachable:
    exit 0, 16 OK, no FAIL and three notes, its lines those of 2026-10-16
    but one: where dockerd was not reachable, the note now says Docker
    holds no `personal_*` network yet.
- On 2026-10-17, Ghostfolio moved from 3.82.0 to 3.86.0 (section 5), with
  dockerd 29.8.2 and Compose 5.6.0 on the same host.
  - Read: Ghostfolio's changelog at 3.86.0 from 3.83.0 to 3.86.0, and its
    releases on GitHub, where 3.86.0 is the latest; its tags upstream and
    on Docker Hub, none newer, and 3.86.0's image, for linux/amd64, arm64
    and arm/v7. The two tags' source diffed, 52 commits: the
    configuration, the auth module, controller, OpenID strategy and
    discovery helper, the health and info routes, the Dockerfile, the
    entrypoint and upstream's Compose file unchanged; `main.ts` changed
    only in what it hands the MCP middleware, behind `ENABLE_FEATURE_MCP`;
    the JWT and API-key strategies now keep the client of each request,
    under subscriptions alone; one migration; *Ghostfolio AI*'s file
    import and the permission it needs; the MCP server's new checks;
    Prisma 7.10.0 and passport-openidconnect 0.1.2, its `lib/strategy.js`
    identical in both images; in the lock, `ai` and its three `@ai-sdk`
    packages alone.
  - Run on throwaway networks made with `host-prep.sh`'s options under
    other names, from `docker compose config` of the tree with the
    contract's `personal.env`, `CONFIG_ROOT` a scratch tree, and
    `stacks/wealth.yaml` as written but for a test-only override: the
    containers renamed, the port not published, and the stand-in house's
    Authentik serving on the direct bridge's gateway, 172.29.1.128, the
    first address of the dynamic range, where Docker 29.8.2 put it, which
    `PI_LAN_IP` and so `extra_hosts` named, its CA trusted through
    `NODE_EXTRA_CA_CERTS`. Postgres 18.6 and Valkey 9.1.2 ran as the stack
    runs them. 3.82.0 on a fresh tree first: 128 migrations applied, the
    seed run, healthy within a minute; alice signed in through the
    stand-in and was made `ADMIN`, bob an ordinary user, each keyed on
    `sub`; an anonymous sign-up made a third account, with a security
    token; alice made an account and a tag. `POST /api/v1/auth/anonymous`
    took that token with `ENABLE_FEATURE_AUTH_TOKEN=false`, and refused a
    wrong one, 403 (section 7, item 19). Stopped in 2.0 s, exit 0.
  - 3.86.0 from the tree as changed, its configuration rendered the same
    but for the image: Prisma found 129 migrations, applied
    `20261011000000_added_last_request_client_to_analytics` and ran the
    seed; healthy within 12 s; `/api/v1/health` and
    `/api/v1/health/liveness` answered 200. `Analytics` held the new
    column and enum, and no request wrote a row to it. The 3.82.0
    sessions still worked; alice and bob signed in again as the same
    accounts, roles kept, the account and the tag there; the token sign-in
    still took the anonymous account's token. Each token exchange came
    from 172.29.1.13 with `client_secret_post`, scope `openid` twice, no
    PKCE and no nonce, as at 3.82.0. Global permissions were
    `enableAuthOidc` and `createUserAccount`; with User Signup switched
    off, `enableAuthOidc` alone, which `smoke.sh`'s reading of them passed,
    an anonymous sign-up was refused 403, and a member's first sign-in
    made no account, logged "Sign up forbidden" and returned without a
    token, while bob still signed in. `POST /api/v1/ai/activities` as the
    administrator: 403. tini and node ran as 2000 with no capability in
    any set and `NoNewPrivs`; `docker diff` showed Docker's own mounts
    alone, and `/tmp` held Node's compile cache, 2.6 MB. Stopped in 1.9 s,
    exit 0; without `init`, Node as PID 1, in 2.0 s, exit 0; started again,
    no pending migration. Idle with that data, sampled for two minutes:
    431 MiB, where 3.82.0 held 452 MiB sampled the same way, both near the
    400 to 436 MiB measured on the first build (above).
  - Discovery at 3.86.0, the three endpoints blanked: with the stand-in
    answering, Ghostfolio asked
    `/application/o/ghostfolio/.well-known/openid-configuration`, one
    slash, and alice signed in; with `extra_hosts` naming an address
    nothing answers, "Failed to fetch OIDC configuration from issuer" at
    every start, and three restarts in 45 s. With the stack's endpoints and
    that address, healthy, never restarted, and `/api/auth/oidc` still
    sent a sign-in to the authorize endpoint.
  - `smoke.sh`'s discovery loop, for Ghostfolio, and its Ghostfolio block,
    cut from the tree and run against 3.86.0: the health and sign-in
    checks passed; the discovery check failed on the stand-in's
    certificate, which the image's curl does not trust, and passed with
    `CURL_CA_BUNDLE` naming the stand-in's CA, for the test alone.
  - 3.82.0 again over 3.86.0's database: no pending migration, its Prisma
    passing over the newer one; healthy, and a 3.86.0 session read alice's
    accounts. Not a way back the docs offer: the archive is
    (docs/05-operations.md).
  - A dump of 3.86.0's database, made as `backup.sh` makes it, parsed as
    `restore.sh --drill` parses one, and loaded into a fresh Postgres 18.6
    as a restore loads it: 3 users, 4 accounts, the tag, 129 migrations and
    the new enum.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck 0.11.0 on the path: exit 0, 16 OK, no FAIL
    and its three notes, line for line as before the change;
    `check-tags.sh` on the repository exited 0, Ghostfolio 3.86.0 current
    and every other pin current or held.
  - Not run: Authentik itself, the firewall and Proxmox's around the VM,
    a real portfolio's data, and the gathering of prices, which had no
    internet in the test.
- On 2026-10-22, Ghostfolio moved from 3.86.0 to 3.90.0 (section 5), with
  dockerd 29.8.2 and Compose 5.6.0 on the same host.
  - Read: Ghostfolio's changelog at 3.90.0 from 3.87.0 to 3.90.0; its tags
    upstream and on Docker Hub, none newer, and 3.90.0's image, for
    linux/amd64, arm64 and arm/v7; the two issues opened upstream since
    2026-10-14, neither a report against them. The two tags' source
    diffed, 72 commits: the configuration, `main.ts`, the auth controller,
    OpenID strategy and discovery helper, the health and info routes, the
    Dockerfile, the entrypoint and upstream's Compose file unchanged but
    for the paths modules are imported from, Redis's cache module having
    moved whole; `REDIS_TLS` added, false by default, the connection built
    as at 3.86.0 while it is; two migrations, and the balance service
    writing by the new key; Prisma 7.10.0 and passport-openidconnect 0.1.2,
    its `lib/strategy.js` identical in both images; `package.json`'s engine
    raised to Node 22.23.4, which the image carries.
  - Run as on 2026-10-17, on throwaway networks made with `host-prep.sh`'s
    options under other names, from `docker compose config` of each tree
    with the contract's `personal.env`, `CONFIG_ROOT` a scratch tree, the
    stand-in house's Authentik on the direct bridge's gateway,
    172.29.1.128, and `stacks/wealth.yaml` as written but for a test-only
    override: the containers renamed, the port not published, the
    stand-in's CA trusted. The two renderings differed in the image alone.
    3.86.0 on a fresh tree first: 129 migrations, healthy within 43 s;
    alice signed in through the stand-in and was made `ADMIN`, bob an
    ordinary user; an anonymous sign-up made a third account, with a
    security token; alice made an account with balances on two days, one
    day's posted twice and kept once, and a tag. Stopped in 1.9 s, exit 0.
  - 3.90.0 from the tree as changed: Prisma applied
    `20261014000000_added_user_id_to_unique_constraint_of_account_balance`
    and `20261017000000_added_account_update_scope_to_mcp_access`, 131 in
    all; healthy within 11 s. `AccountBalance` held the new unique key and
    not the old, every row kept; there was no access of type `MCP` for the
    second to widen. The 3.86.0 sessions still worked; alice and bob signed
    in again as the same accounts, roles kept, the account, its balances
    and the tag there; a balance posted again for a day that had one
    changed it rather than adding a second. The token sign-in still took
    the anonymous account's token, and refused a wrong one, 403.
    `POST /api/v1/ai/activities` as the administrator: 403. With User
    Signup switched off, `enableAuthOidc` alone, which `smoke.sh`'s reading
    passed; an anonymous sign-up was refused 403, and a member's first
    sign-in made no account, logged "Sign up forbidden" and returned
    without a token, while bob still signed in. tini and node ran as 2000
    with no capability in any set, `NoNewPrivs` and seccomp; `docker diff`
    showed Docker's own mounts alone, and `/tmp` Node's compile cache,
    2.6 MB. Stopped in 1.9 s, exit 0; without `init`, in 1.8 s, exit 0;
    started again, no pending migration, healthy in 11 s. Idle for two
    minutes on that data: 386 to 387 MiB, where 3.86.0, sampled the same
    way on the same data, held 386 to 389 MiB and once 440 MiB.
  - Discovery at 3.90.0, the three endpoints blanked: with the stand-in
    answering, Ghostfolio asked
    `/application/o/ghostfolio/.well-known/openid-configuration`, one
    slash, and alice signed in; with `extra_hosts` naming an address
    nothing answers, "Failed to fetch OIDC configuration from issuer" at
    every start, and four restarts in 45 s. With the stack's endpoints and
    that address, healthy, never restarted, and `/api/auth/oidc` still sent
    a sign-in to the authorize endpoint.
  - `smoke.sh`'s discovery loop, for Ghostfolio, and its Ghostfolio block,
    cut from the tree and run against 3.90.0: the health and sign-in checks
    passed; the discovery check failed on the stand-in's certificate, which
    the image's curl does not trust, and passed with `CURL_CA_BUNDLE`
    naming the stand-in's CA, for the test alone.
  - 3.86.0 again over 3.90.0's database: no pending migration, healthy, a
    3.90.0 session read alice's accounts, and two balances posted by the
    key 3.90.0 replaced, one changing a day's and one adding a day, went
    through, no day holding two. Not a way back the docs offer: the
    archive is (docs/05-operations.md). Both releases, once an account in
    AUD existed, logged that Yahoo's quotes could not be fetched: the test
    had no internet.
  - A dump of 3.90.0's database, made as `backup.sh` makes it, parsed as
    `restore.sh --drill` parses one, and loaded into a fresh Postgres 18.6
    as a restore loads it: 3 users, 4 accounts, 4 balances, 131 migrations
    and the new key.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck 0.11.0 on the path: exit 0, 16 OK, no FAIL
    and its three notes, line for line as before the change;
    `check-tags.sh` on the repository exited 0, Ghostfolio 3.90.0 current
    and every other pin current or held.
  - Not run: Authentik itself, the firewall and Proxmox's around the VM,
    a real portfolio's data, and the gathering of prices.
- On 2026-10-22, Wallos moved from 5.8.3 to 5.10.1 (section 5), on the
  same host.
  - Read: Wallos's changelog at 5.10.1 from 5.8.4 to 5.10.1; its tags
    upstream and on Docker Hub, none newer, and 5.10.1's image, for
    linux/amd64, arm64 and arm/v7; the two issues opened upstream since
    2026-10-16, on the PHP that 5.10.1's rebuild replaced and on a month's
    total for a subscription billed every two days, neither touching
    sign-in; and Authentik 2026.8.4's `end_session.py` and `models.py`. The
    two tags' source diffed, 36 commits, 5.8.4's one squashed pull request
    (#1267) its notes do not describe: `login.php`, `registration.php`,
    `startup.sh`, the OpenID callback and settings, the guard against
    server-side requests and `health.php` unchanged; `checksession.php`
    writing the spent state to the session before the token exchange;
    `logout.php` sending `id_token_hint`, `client_id` and
    `post_logout_redirect_uri`; the endpoints' refusals answering 405, 403
    and 401 where they answered 200; two migrations; the service worker's
    cache named after its newest script or stylesheet as well. The two
    images: PHP 8.3.35 and 8.3.36, c-ares, ca-certificates, tzdata and zlib
    newer, Alpine 3.24.2 in both; the start script, nginx's and php-fpm's
    configuration, root's crontab, `health.php`, `login.php`, the callback
    and the guard identical by checksum.
  - Run on the throwaway direct network, from `docker compose config` of
    each tree with the contract's `personal.env` and `CONFIG_ROOT` a
    scratch tree, `stacks/subscriptions.yaml` as written but for a
    test-only override: the container renamed, the port not published,
    nginx on IPv4 by its two files with that one line changed (section 7,
    item 6), and the stand-in's CA added to the image's bundle. The two
    renderings differed in the image alone. 5.8.3 first: `login.php` sent
    a stranger to register, the household account was registered with
    alice's address, alice's sign-in through the stand-in linked the claim
    to account 1, and two subscriptions were saved through the endpoint
    its form posts to, with the page's CSRF token. Its sign-out sent
    `post_logout_redirect_uri` alone. Stopped in 0.2 s, exit 131, by its
    start script's own trap, as 5.10.1 was.
  - 5.10.1 from the tree as changed: healthy within 6 s; migrations
    000060 and 000061 ran, 60 in all, and `subscription_payers` and
    `subscription_categories` held each subscription's payer and category;
    `integrity_check` ok, and no broken foreign key. alice's sign-in from
    5.8.3 still held; bob signed in to account 1, its second login token,
    still the one user; eve, outside `personal`, was refused by the
    stand-in. A posted password returned the sign-in page, made no token,
    and left the next request unsigned in. After a sign-in through the
    stand-in, sign-out ended the session and sent the stand-in's
    end-session endpoint `id_token_hint`, the ID token, signed RS256 and
    carrying the claims of every scope the client asks, the partner's
    name, address and groups among them, with `client_id=wallos` and the
    return address, which the stand-in took; a session restored from
    5.8.3's sign-in cookie, not made by OpenID, was ended in Wallos alone.
    `service-worker.php` served as JavaScript, not cached, its cache
    `static-cache-v5.10.1-<time>`. dumb-init, the start script, crond and
    nginx's and php-fpm's masters ran as root with the six capabilities,
    php-fpm's workers as 2000 and nginx's as its own account, with none.
    `smoke.sh`'s discovery loop, for Wallos, and its Wallos block, cut from
    the tree: all three lines passed.
  - 5.8.3 again over 5.10.1's database: "No migrations to run", healthy;
    alice signed in and saved a third subscription, which got no row in the
    two new tables. Back on 5.10.1, with no migration left to run, it was
    listed, its category shown from the column, and missed by the filters
    by category and by payer, which read the new tables alone
    (docs/05-operations.md).
  - `validate.sh` as in the Ghostfolio record above, the same run;
    `check-tags.sh` on the repository exited 0, Wallos 5.10.1 current.
  - Not run: Authentik itself, its end-session endpoint given an ID token,
    and Wallos's notifications, push and own backup, which 5.8.4 changed.
- On 2026-10-22, the household job moved from Node 22.23.3 to 24.22.1, and
  one package beneath the API within its range (section 5), on the same
  host.
  - Read: nodejs/Release's schedule, by which 24 is an LTS line, in
    maintenance from 2026-10-20, 26 one only from 2026-10-28, and an odd
    line never one; nodejs.org's index and the notes of 22.23.4 and
    24.22.1, the security releases of 2026-10-21, OpenSSL 3.5.9 in both;
    the semver-major changes of 23.0.0 and 24.0.0, and the test runner's
    across 23.x and 24.x. Of what the job, the harness and the API use: the
    spec reporter now the default; `test()` returning no promise, which
    nothing awaited; and none of the APIs removed or deprecated
    (`url.parse`, `fs.F_OK` and the rest, `dirent.path`, `SlowBuffer` but in
    the API's browser bundle, which Node never loads). npm 11's breaking
    changes, of which `--ignore-scripts` now covering `prepare` as well
    touches `.npmrc`, and widens it. `better-sqlite3` 13.0.3 is built
    against Node-API 10, which 24.22.1 offers. uuid 14.0.3 changes no
    source from 14.0.2: its two published packages differ in
    `package.json` alone.
  - `npm outdated` in a scratch copy: nothing for `@actual-app/api`, at
    26.10.0 as the server is; with `--all`, uuid 14.0.2, wanted at 14.0.3
    by the API, `@actual-app/core` and `@actual-app/crdt`, each asking
    `^14.0.2`, and six others whose newer releases lie outside the ranges
    asking for them, crdt's own 3.1.4 among them, which the API pins at
    3.1.3. `npm update`, under npm 10.9.4 and 11.19.1 alike, moved uuid
    alone, three lines of the lock, and `npm ci` then left the lock as it
    was: 34 packages, none compiled.
  - The harness, 33 tests, `HOUSEHOLD_TEST_PREFIX` naming its server and a
    shim naming its job containers: the tree before, from source on Node
    22.22.0, 33 of 33 in 73 s; the lock as changed, from source on 22.22.0
    and on 24.22.1, 33 of 33 in 74 s each; through the image built on
    24.22.1, the harness run as 2000 with Docker's group, so that its 52
    job containers each ran as 2000:2000, read-only, with every capability
    dropped, `no-new-privileges` and `--init`, 33 of 33 in 57 s; through
    the image built on 22.23.4 the same way, 33 of 33 in 68 s. Nothing was
    left after any run. Under 24.22.1, SIGINT to the run's process group
    after six and after twenty tests, npm exiting 130, and SIGTERM after
    twelve, 143, each left neither server nor work directory.
  - The images, built from copies of the Dockerfile differing only in
    their `npm ci` line, which read an npm cache filled from the lock on
    the host, `--offline`, with no network at all (section 7, item 5): 34
    packages each, `better-sqlite3` loading `prebuilds/linuxmusl-x64.node`,
    SQLite 3.53.4, no `build/` and no compiler in the image, on Node
    v24.22.1 with npm 11.19.1 and on v22.23.4 with npm 10.9.9, Alpine
    3.24.3; `/app`'s `src`, `package.json`, lock and `.npmrc` identical to
    the tree's. Without `.npmrc`, `npm ci` on node:24.22.1-alpine ran
    node-gyp over `better-sqlite3` and failed for want of Python. Built the
    same way from the tree as changed, its comments included, the image's
    `/app` was the tree's file for file, and the harness through it, as
    2000, passed 33 of 33 in 56 s.
  - Through Compose, from the changed tree's own `stacks/budget.yaml` with
    the contract's `personal.env`, the `HOUSEHOLD_*` values filled, and a
    test-only override naming the image built on 24.22.1 and a throwaway
    internal network on which a hardened actual-server 26.10.0 answered as
    `actual`, run as `household.sh` runs it, `run --rm --no-deps -T`:
    `check` failed naming the missing model; converge made it; `check`
    passed; with a shared purchase imported through the API, the mirror's
    dry run and its run copied the share, and `balance` said "Bob owes
    Alice 60.00" from both budgets. While a run went, docker-init and node
    ran as 2000 with no capability, `NoNewPrivs` and seccomp, the root and
    `/config` read-only and `/tmp` writable, on that network alone.
  - `validate.sh` as in the Ghostfolio record above, the same run;
    `check-tags.sh` on the repository exited 0, Node current in 24.x and
    held there, 26.12.1 shown beyond the line and not counted, and the
    lockstep at 26.10.0.
  - Not run: the build through `docker0` and npm's registry on the VM
    (section 7, item 5), and the job against the stack's own Actual
    behind its OpenID settings.
- On 2026-10-23, Ghostfolio moved from 3.90.0 to 3.91.0 (section 5), with
  dockerd 29.8.2 and Compose 5.6.0 on the same host.
  - Read: Ghostfolio's changelog at 3.91.0; its tags upstream and on Docker
    Hub, none newer, and 3.91.0's image, for linux/amd64, arm64 and arm/v7,
    pushed on 2026-10-23. The two tags' source diffed, 16 commits: no
    migration; `main.ts`, the auth module, controller and OpenID strategy,
    the configuration, the middlewares, the Dockerfile and the entrypoint
    unchanged; the health, info, export, import, logo and cache controllers
    moved whole under `endpoints/`, their routes the same; the asset
    endpoint refusing an anonymous request, and the dividends import
    checking the caller's permission; a helper for the MCP server's limits,
    which stays off; and the lock's audit fix, moving or adding sixteen
    packages the server runs with, body-parser 2.3.0, qs 6.16.1 and
    proxy-addr 2.0.8 among them. The two images: the same user, entrypoint
    and command, Node 22.23.4, curl 7.88.1 on Debian 12.15, Prisma 7.10.0
    with 131 migrations, ioredis 5.10.1 and bull 4.16.5; the entrypoint,
    `schema.prisma` and passport-openidconnect 0.1.2's `lib/strategy.js`
    identical by checksum.
  - Run as on 2026-10-22, on throwaway networks made with `host-prep.sh`'s
    options under other names, from `docker compose config` of each tree
    with the contract's `personal.env`, `CONFIG_ROOT` a scratch tree, the
    stand-in house's Authentik on the direct bridge's gateway,
    172.29.1.128, and `stacks/wealth.yaml` as written but for the same
    test-only override. The two renderings differed in the image alone.
    3.90.0 on a fresh tree first: 131 migrations, healthy within 53 s;
    alice signed in through the stand-in and was made `ADMIN`, bob an
    ordinary user; an anonymous sign-up made a third account, with a
    security token; alice made an account with a day's balance posted
    twice and kept once, and a tag. Stopped in 1.8 s, exit 0.
  - 3.91.0 from the tree as changed: "No pending migrations to apply",
    healthy within 11 s; `/api/v1/health` and `/api/v1/health/liveness`
    answered 200. The 3.90.0 sessions still read the same accounts; alice
    and bob signed in again as the same accounts; a balance posted again
    for a day that had one changed it, and one for a new day was added.
    The token sign-in took the anonymous account's token and refused a
    wrong one, 403, and that account's 3.90.0 session still worked. The
    asset endpoint refused an anonymous request, 401, and answered alice.
    With User Signup switched off, `enableAuthOidc` alone; an anonymous
    sign-up was refused 403, and a new member's first sign-in made no
    account and returned without a token, while bob still signed in. tini
    and node ran as 2000 with no capability in any set, `NoNewPrivs` and
    seccomp; the root was read-only, `docker diff` showed Docker's own
    mounts alone, and `/tmp` Node's compile cache, 2.6 MB. 469 MiB just
    after its start, 415 MiB a minute later. Stopped in 2.0 s, exit 0;
    started again, no pending migration, healthy within 13 s.
  - `smoke.sh`'s discovery loop, for Ghostfolio, and its Ghostfolio block,
    cut from the tree and run against 3.91.0: the health and sign-in checks
    passed; the discovery check failed on the stand-in's certificate, and
    passed with `CURL_CA_BUNDLE` naming the stand-in's CA, for the test
    alone.
  - 3.90.0 again over 3.91.0's database: no pending migration, healthy
    within 12 s; a 3.91.0 session read alice's accounts, and a balance
    posted for a day that had one changed it. Both releases logged that
    Yahoo's quotes could not be fetched: the test had no internet.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck 0.11.0 on the path: exit 0, 16 OK, no FAIL
    and its three notes, line for line as before the change;
    `check-tags.sh` on the repository exited 0, Ghostfolio 3.91.0 current
    and every other pin current or held.
  - Not run: discovery with the endpoints blanked, its module unchanged; a
    dump and restore, the schema unchanged; Authentik itself, the firewall
    and Proxmox's around the VM, a real portfolio's data, and the gathering
    of prices.
- On 2026-10-23, Wallos moved from 5.10.1 to 5.10.2 (section 5), on the
  same host.
  - Read: Wallos's changelog at 5.10.2; its tags upstream and on Docker
    Hub, none newer, and 5.10.2's image, for linux/amd64, arm64 and arm/v7,
    pushed on 2026-10-23 (Hub's `main`, pushed after it, is a build of the
    branch, not a release). The two tags' source diffed, 4 commits (#1287
    and its release): `startup.sh` alone, beside the version and the
    changelog. Before nginx starts it now rewrites
    `listen [::]:80 ipv6only=off;` to `listen 80;` in `nginx.conf` and
    `http.d/default.conf` when `/proc/net/if_inet6` is missing, and with
    it present changes nothing. `login.php`, `logout.php`, the OpenID
    callback and settings, the guard against server-side requests,
    `health.php` and the migrations unchanged. The two images: PHP 8.3.36
    in both, rebuilt; Alpine 3.24.3, nginx 1.30.6, brotli 1.2.1 and musl
    1.2.6-r3 newer; the same healthcheck, entrypoint and command; nginx's
    and php-fpm's configuration, root's crontab, `health.php`,
    `login.php`, the callback, the guard and the CA bundle identical by
    checksum.
  - Run on the throwaway direct network as on 2026-10-22, from
    `docker compose config` of each tree with the contract's
    `personal.env`, `stacks/subscriptions.yaml` as written but for a
    test-only override: the container renamed, the port not published, and
    the stand-in's CA added to the image's bundle. The two renderings
    differed in the image alone. 5.10.1 first, without the test-only nginx
    files of section 7, item 6: nginx stopped at
    `socket() [::]:80 failed (97: Address family not supported by
    protocol)`, and nothing listened on 80 while php-fpm listened on 9000.
    With them: the household account registered with alice's address,
    alice's sign-in through the stand-in linked the claim to account 1, and
    two subscriptions were saved through the endpoint its form posts to,
    each given its payer's and category's rows. Stopped in 0.2 s, exit 131,
    by its start script's own trap, as 5.10.2 was.
  - 5.10.2 from the tree as changed, without the test-only nginx files:
    "IPv6 not available, configuring nginx to listen on IPv4 only", the two
    files rewritten byte for byte to what the test-only ones hold, nginx on
    0.0.0.0:80; healthy within 6 s, "No migrations to run", 60 in all.
    alice's sign-in from 5.10.1 still held; bob signed in to account 1, its
    second login token, still the one user; eve, outside `personal`, was
    refused by the stand-in. A posted password returned the sign-in page
    with no password field, made no token, and left the next request
    unsigned in. Both subscriptions were listed, their rows in the two
    tables kept, `integrity_check` ok. After a sign-in through the
    stand-in, sign-out ended the session and sent the stand-in's
    end-session endpoint `id_token_hint`, signed RS256 with the same
    claims, `client_id=wallos` and the return address. `service-worker.php`
    served as JavaScript, not cached, its cache
    `static-cache-v5.10.2-<time>`. dumb-init, the start script, crond and
    nginx's and php-fpm's masters ran as root with the six capabilities,
    php-fpm's workers as 2000 and nginx's as its own account, with none.
    Restarted, it made the same rewrite, which found nothing left to
    change, and was healthy within 6 s. `smoke.sh`'s discovery loop, for
    Wallos, and its Wallos block, cut from the tree: all three lines
    passed.
  - 5.10.1 again over 5.10.2's database, with the test-only nginx files:
    "No migrations to run", healthy within 6 s, alice's session held.
  - `validate.sh` as in the Ghostfolio record above, the same run;
    `check-tags.sh` on the repository exited 0, Wallos 5.10.2 current.
  - Not run: nginx on `[::]:80` for both families, the VM's case with IPv6
    on (section 7, item 6); Authentik itself; Wallos's notifications.
- On 2026-10-23, `check-tags.sh` gained `--json` and `--min-age` (section
  5), on the same host.
  - Run against the registries with no option, `--min-age 0`, `--min-age 3`
    and `--min-age 100000`, each with and without `--json`, on three trees:
    the repository as changed, every pin current; HEAD's, Wallos 5.10.1 and
    Ghostfolio 3.90.0 behind; and a scratch tree adding an older Ghostfolio,
    Postgres and Node in their held lines, Valkey a major behind, a missing
    tag, a digest, an unresolved variable, a GHCR pin, a `FROM` naming no
    registry and the lockstep apart. With no option, each tree's report and
    exit status were the unchanged script's byte for byte, and the report
    of `--min-age 0` the same. With 3, Wallos 5.10.2 and Ghostfolio 3.91.0,
    out for hours, were waiting and not counted, exit 0 on HEAD's tree;
    Ghostfolio 3.86.0 was behind on 3.89.0, the newest release at least
    three days old, with 3.91.0 named as waiting; Node 24.22.0 was waiting
    on 24.22.1 inside its held line; Valkey 8.1.1 was behind on 9.1.2,
    `major`. With 100000, every update was waiting. Every `--json` run
    printed one document, which `python3 -m json.tool` read, and exited 0,
    with the registries unreachable as well, every image then unverified; a
    usage error exited 2 with nothing on stdout.
  - GHCR's dating: the annotation read from the index of two images that
    carry it, ghcr.io/astral-sh/uv and ghcr.io/immich-app/immich-server;
    the annotation on the linux/amd64 entry or manifest, the config's
    `created` and an unreadable date against stubbed answers. The config
    blob itself is refused here, as is every GHCR candidate's date in the
    report, which says so and counts the pin unverified, as before.
  - ShellCheck 0.11.0: the one note it gave before, SC2016 on the
    program's opening quote, and nothing else.
- On 2026-10-24, docs/01-proxmox.md and docs/02-install.md, section 1, were
  read against their sources, not run: no Proxmox host or Debian 13 VM was
  used. Proxmox VE 9.2 is the newest stable release (pve-manager 9.2.0 of
  2026-05-20; master at 9.2.24, no 9.3), and Debian 13.7, of 2026-09-12,
  trixie's newest point release (its `InRelease`).
  - Read: the Create VM wizard in pve-manager 299fddc2, its tabs, labels and
    defaults as section 1 gives them; the VLAN tag's bridge commands
    (pve-common 0b3129a, `Network.pm` L275-298); the VM firewall's defaults
    and `pve-firewall compile` (pve-firewall 9480dd1); Docker's Debian page
    in its docs repository; and trixie's archive lists as copied on
    2026-10-23, every package section 1 installs among them.
  - Changed in docs/01-proxmox.md: the wizard's EFI Storage, which it
    leaves empty and requires once BIOS is OVMF (`HDEfi.js` L61,
    `SystemEdit.js` L135, `DiskStorageSelector.js` L17-19); and Debian 13
    as what the scripts are written for, no longer tested against, since
    this section records no run on it: the stand-in's host was Ubuntu
    24.04, and Debian 13 is among what was not run there.
  - `validate.sh` with the contract's `personal.env`, before and after: 16
    OK and no FAIL, its output the same.
- On 2026-10-24, the README's diagram and overview and section 2 were read
  against the stacks, the firewall template, `scripts/lib.sh` and
  `.env.example`, and against the gateway's view of this VM, not run.
  - Held as the code has them: the five networks with their bridges, ICC
    and members; the six fixed addresses and the exception each keys; the
    five published ports; and each route's host, chain and port, each
    monitor's path and profile and the Actual Budget tile, as the gateway's
    `personal.yaml.tmpl`, `monitors.yaml.tmpl`, `services.yaml.tmpl` and
    docs/04-services.md have them. Nothing was changed.
  - `validate.sh` with the contract's `personal.env`, before and after: 16
    OK and no FAIL, its output the same.
- On 2026-10-27, Up's feed was built from docs/plans/bank-feeds.md, its
  phases 0 and 1 (section 5): `up-fetch`, the job's `feeds` phase and
  command, `make feeds`, and their checks in `validate.sh` and `smoke.sh`.
  - `tools/household/test/up.test.mjs`, against a stand-in for Up's API on
    a loopback port and actual-server 26.10.0: 19 of 19, and the whole
    suite 52 of 52, from source and again with each step in the built
    image, read-only with every capability dropped, `up-fetch` on the
    host's network. The image was built as on 2026-10-22, `npm ci` reading
    an npm cache filled from the lock on the host, `--offline` (section 7,
    item 5).
  - What the first runs found, each fixed and then held by a step: Actual's
    import counts a split's lines among the rows it adds; re-importing a
    row already there wrote a split purchase's category again at every
    run, as Actual's views show none on a split's parent (`CASE WHEN
    _.isParent = 1 THEN NULL` in `v_transactions_internal`), and counted it
    matched; and ActualQL's default `inline` splits leave a split's parent
    out, so the first query for the Up IDs already held missed every split
    purchase. The feed now skips every row whose Up ID the account holds,
    read with `splits: 'all'` and the deleted rows, and counts Up's rows.
  - P5's hazard shown on this version: with a split's lines unstamped, a
    dry run counted a new purchase of a line's amount as a match; stamped
    first, the run added it.
  - `validate.sh` with the contract's `personal.env`: 16 OK, no FAIL, its
    three notes. 23 changes made to fail on purpose, each failing for its
    own reason alone: `HOUSEHOLD_UP` true with no partner fed, and
    `HOUSEHOLD_UP` or `HOUSEHOLD_UP_TAGS` neither true nor false; a token
    alone, a token with a space; accounts malformed, an Up name twice, two
    into one, one into the IOU account; a cut-over of 2026-02-30, and one
    written 1/10/2026; `HOUSEHOLD_TOKEN` and a budget password given to
    up-fetch, an Up token to the job; up-fetch on `personal_apps`, and on
    both networks; `pull_policy` gone; a second mount, and the whole
    `household` mounted; another image; another entrypoint; a writable
    root; up-fetch removed. `HOUSEHOLD_UP` true with the mirror off is a
    note. ShellCheck finds nothing at warning level, and the gateway's
    sibling checks, with this checkout beside it, pass as before.
  - Not run: Up itself (section 7, item 38); `household.sh`'s fetch and
    `smoke.sh`'s Up block against a running stack; the build on the VM.
- On 2026-10-27, Ghostfolio moved from 3.91.0 to 3.93.0 and Valkey from
  9.1.2 to 9.1.3 (section 5), with dockerd 29.8.2 and Compose 5.6.0 on the
  same host.
  - Read: Ghostfolio's changelog for 3.92.0 and 3.93.0; its tags upstream
    and on Docker Hub, none newer, and 3.93.0's image, for linux/amd64,
    arm64 and arm/v7, built on 2026-10-25. The two tags' source diffed, 20
    commits: no migration; `main.ts`, the configuration, the middlewares,
    `redis.helper.ts`, the Dockerfile, the entrypoint and `schema.prisma`
    unchanged; the auth module, controller and OpenID strategy moved under
    `endpoints/auth/`, the strategy and the service whole, the controller
    and the module changing only their imports and the WebAuthn routes'
    return types; the subscription module moved under `services/`. Valkey's
    notes for 9.1.3, of 2026-10-26, upgrade urgency SECURITY (section 5).
    The two images of each: the same user, entrypoint and command,
    Ghostfolio's on Node 22.23.4 and Valkey's under tini.
  - Run with `stacks/wealth.yaml` as written but for a test-only override,
    `b7p-` names and no published port, from a copy of the tree with the
    contract's `personal.env`, `CONFIG_ROOT` a scratch tree, on throwaway
    networks made with `host-prep.sh`'s subnets, ranges and bridge options
    under other names; no stand-in Authentik this time. 3.91.0 with Valkey
    9.1.2 on a fresh tree first: 131 migrations, healthy within 10 s, the
    liveness route 200; an anonymous sign-up made an account, 201, with its
    default cash account. Stopped, exit 0.
  - 3.93.0 with Valkey 9.1.3 over it: 131 migrations found and none applied,
    healthy within 7 s, the liveness route 200; 3.91.0's session still read
    the account; the token sign-in took that account's token, 201, and
    refused a wrong one, 403; an anonymous request for accounts was refused,
    401; the OpenID start answered 302 from the endpoints given, nothing
    discovered; node ran as 2000 with no effective capability and
    `NoNewPrivs`. Valkey reported 9.1.3, answered `PONG` with
    `REDISCLI_AUTH` and refused a wrong password, `WRONGPASS`; Ghostfolio
    stopped with exit 0.
  - 3.91.0 again, with Valkey 9.1.3, over 3.93.0's database: healthy within
    7 s, its session reading the account.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck 0.11.0 on the path: exit 0, 16 OK, no FAIL
    and its three notes, line for line as before the moves.
  - Not run: sign-in through Authentik, and discovery with the endpoints
    blanked, its module's logic unchanged; a dump and restore, the schema
    unchanged; Valkey in cluster mode, where the advisory lies; and the
    gathering of prices.
- Read, not run: Actual's interface menus named in docs/06-household.md, and
  its category learning, pitfall P11 there, whose threshold is from the
  26.9.0 and 26.10.0 sources; MariaDB's automatic upgrade of its system
  tables; Monica's tolerance of dropped gravatar lookups; Monica's mail
  over TLS against a server, on either port, read in Symfony Mailer 6.4.7
  and seen only as the transport it builds; the B2 and S3 behaviour of the
  push; `HOUSEHOLD_TOKEN`'s UUID shape, from `account-db` at 26.9.0 and
  26.10.0; and how BuildKit's `RUN` steps reach the network, from moby
  docker-v29.0.0, with one test build printing its address. Read on
  2026-10-10: where Actual 26.9.0 runs rules, the web
  interface's `TransactionsTable` `onSave` for a row with a temporary ID
  alone, the phone's `TransactionEdit` the same, and the server's
  `batchUpdateTransactions` never; **Run Rules** in the register's selection
  menu, `run-rules` in the web bundle; and `validateSession` in `account-db`,
  which checks a token against Actual's own sessions and `users.enabled`
  alone, so `actual-bot` deactivated in Authentik keeps its token
  (section 5); each the same at 26.10.0, read the same day.
- **openGym 1.4.3 added, on 2026-10-27** (section 7, item 39), read at its
  tag, not run:
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, `gym` in `COMPOSE_PROFILES` and `OPENGYM_INVITE_ONLY=1`:
    exit 0, 16 OK and its three notes, as before. With
    `OPENGYM_INVITE_ONLY=0` it noted sign-up open, and with an account ID in
    `OPENGYM_ADMIN_UIDS` the admin. Each failed alone:
    `OPENGYM_INVITE_ONLY=yes`; `OPENGYM_ADMIN_UIDS=abc, def`; `RP_ID`
    another name; `ALLOW_GUEST` or `COACH_DISABLED` removed;
    `FIRST_USER_ADMIN` or `PASSWORD_LOGIN` set; the server publishing 3000;
    the server on `personal_ingress` as well, or nginx on `personal_direct`;
    `BACKEND` another name; `pers-gym` out of the template's drop of what
    the internal networks send out; nginx as 101:101; its healthcheck on
    another port;
  - `smoke.sh`'s openGym block, run on its own with `curl` answering as the
    server would, `/api/health` and `/api/config` as `api/server.js` writes
    them: it passed a closed sign-up, and failed sign-up open, guest mode
    on, a 503's `{"ok":false,"writable":false}` and an answer that is not
    JSON, each naming its cause;
  - the gateway's `make validate` against this tree: its 6 personal routes
    and monitors, openGym's among them, ask what each service's healthcheck
    asks, and it failed openGym's application unbound from `personal`,
    Traefik's check on `/`, and a published port moved to 8384;
  - not run: either image, so nothing of openGym itself (section 7, item
    39).
- **openGym off the internet, on 2026-10-30**: its
  server is on `personal_gym` alone, so the pushes it would send fail where
  they are made, each logged, and no subscription is dropped for it
  (`api/server.js`, `sendPush`, read, not run). `validate.sh` with the
  contract's `personal.env`: exit 0, 16 OK and its three notes; the server
  put back on `personal_direct` failed alone.
- On 2026-10-30, Ghostfolio moved from 3.93.0 to 3.94.0 and the household
  job's Node from 24.22.1 to 24.22.2, inside its held line (section 5), as
  asked for every service at its newest release; dockerd 29.8.2 and Compose
  5.6.0 on the same host.
  - Read: Ghostfolio's changelog for 3.94.0 and the two tags' source, 19
    commits: no migration; `main.ts`, the auth module, the configuration,
    `schema.prisma`, the Dockerfile and the entrypoint unchanged. Node
    24.22.2's notes, of 2026-10-28: five V8 backports and a stream fix, no
    security release. Node 26 became an LTS line with 26.13.0 that same day;
    `check-tags.sh` still holds the job at 24, as section 5 decided, and a
    move to 26 waits for the operator. Every other pin was current or held.
  - Ghostfolio, with `stacks/wealth.yaml` as written but for the test-only
    override of 2026-10-27's run (`b10p-` names this time), from a copy of
    the tree with the contract's `personal.env` and a scratch `CONFIG_ROOT`:
    3.93.0 with Valkey 9.1.3 on a fresh tree, 131 migrations, healthy within
    12 s; an anonymous sign-up made an account, 201, with its default cash
    account. 3.94.0 over it: 131 migrations found and none applied, healthy
    within 9 s; 3.93.0's session read the account; the token sign-in took
    its token, 201, and refused a wrong one, 403; an anonymous request for
    accounts was refused, 401; the OpenID start answered 302; the AI
    service's health check refused an anonymous request, 401, and answered
    the account's session, its first and so an administrator, 503, no
    provider being set; node ran as 2000 with no effective capability and
    `NoNewPrivs`; Valkey answered `PONG` with its password and refused a
    wrong one. 3.93.0 again over 3.94.0's database: healthy, the account
    read.
  - The household image, built from `tools/household` as the Dockerfile says
    but for its `npm ci` line, which read an npm cache the host filled from
    the lock, `--offline`, with no network: Node v24.22.2 with npm 11.19.1
    on Alpine 3.24.3, 31 entries in `node_modules`, `better-sqlite3` loading
    its prebuilt binary with no `build/`, SQLite 3.53.4, no compiler, and
    `/app` the tree's file for file. As 2000, read-only, with no capability,
    it answered with its usage. The harness through it, the job's containers
    read-only, with every capability dropped, `no-new-privileges` and
    `--init`: 52 of 52 in 120 s, nothing left behind. It ran as root, the
    scratch copy's parent admitting root alone, so its job containers ran as
    0:0, not as 2000 as on 2026-10-22.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck on the path: exit 0, 16 OK, no FAIL and its
    three notes, as before the moves.
  - Not run: sign-in through Authentik; the job through Compose against a
    running stack; and Node 26.
- On 2026-10-30, the household job moved from Node
  24.22.2 to 26.13.0, Node 26's first release as an LTS line, of 2026-10-28
  (section 5), on the same host.
  - Read: nodejs/Release's schedule, by which 26 is an LTS line from
    2026-10-28, in maintenance from 2027-10-20 and supported until
    2029-04-30, and 24 in maintenance since 2026-10-20; 26.13.0's notes; the
    semver-major changes of 25.0.0 and 26.0.0, and the test runner's across
    25.x and 26.x. Of what the job, the harness and the API use, nothing is
    removed: not `fs.F_OK` and the rest, nor `SlowBuffer` but in the API's
    browser bundle, nor the `_stream_*` modules but in sql.js's debug
    builds, neither of which Node loads, nor `http`'s `writeHeader`. The
    API's AES-GCM, for an encrypted budget, takes Buffer keys from
    `pbkdf2Sync` and makes 16-byte tags, so neither the end of short tags
    without `authTagLength` (DEP0182) nor the runtime deprecation of
    `CryptoKey` keys (DEP0203) reaches it; `localStorage`, undefined in 26
    without a file, is read only in the browser bundle; `Temporal`, on by
    default, is named only in comments; `fetch` is Undici 8's, which
    `up-fetch` asks with redirects refused. The module ABI moved to 147, and
    `better-sqlite3` 13.0.3 carries one Node-API binary per platform, so
    nothing is rebuilt. npm 11.20.0 comes with it, against 11.19.1.
  - The harness from source on Node 26.13.0, its release tarball checked
    against `SHASUMS256.txt`, from the lock installed by its own npm, the
    lock unchanged: 52 of 52 in 126 s, with no warning, and `better-sqlite3`
    loading SQLite 3.53.4 on the host. SIGINT to the run's process group
    after six and after twenty tests, npm exiting 130, and SIGTERM after
    twelve, 143, each left neither server nor work directory.
  - The image, from a copy of the Dockerfile differing only in its `npm ci`
    line, which read that run's npm cache, `--offline`, with no network:
    Node v26.13.0 with npm 11.20.0 on Alpine 3.24.3, 31 entries in
    `node_modules`, `better-sqlite3` loading its prebuilt binary with no
    `build/`, SQLite 3.53.4, no compiler, `node` still uid 1000, and `/app`
    the tree's file for file. As 2000, read-only, with no capability, the
    job answered with its usage and `up-fetch` refused for want of tokens.
    The harness through it, the job's containers read-only, with every
    capability dropped, `no-new-privileges` and `--init`: 52 of 52 in 133 s,
    nothing left behind; run as root, as with 24.22.2 (above), so its job
    containers ran as 0:0. Without `.npmrc`, `npm ci` on
    `node:26.13.0-alpine` ran node-gyp over `better-sqlite3` and failed for
    want of Python.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`: exit 0, 16 OK, no FAIL and its three notes;
    `check-tags.sh` reports `node:26.13.0-alpine` current in its held line.
  - Not run: the job through Compose against a running stack, and the image
    built on the VM from npm's registry, as `make household` builds it.
- On 2026-11-03, as asked for every service at its newest
  release, Actual moved from 26.10.0 to 26.11.0, with the API, the lock and
  the job's image, Ghostfolio from 3.94.0 to 3.97.0 and Wallos from 5.10.2
  to 5.10.4 (section 5); every other pin was current or held, Node 26.13.0
  among them. The architecture was checked as well. Docker 29.8.2 on the
  same host.
  - Read: Actual's 131 release notes and its server's, `@actual-app/core`'s
    and the API's source at both tags: no migration, the server's or a
    budget's; `account-db`, the rate limit and the import's week either
    side unchanged; the API's `shutdown` signing out only a session it made
    by password; the interface's sign-out posting its token to the new
    `/account/logout`. Ghostfolio's changelog from 3.95.0 and its 40
    commits; Wallos's notes of 5.10.3 and 5.10.4 and their 5 commits.
  - The lock, moved as docs/06-household.md, section 9, says, on Node
    26.13.0: `@actual-app/api` and `@actual-app/core` to 26.11.0 and
    `@actual-app/crdt` to 3.1.4, which the API pins, and es-toolkit from
    1.52.0 to 1.53.1, inside core's new `^1.52.0`, as `npm update` moved
    it; 34 packages, each from registry.npmjs.org with a sha512 integrity.
  - The harness from source on Node 26.13.0 against actual-server 26.11.0:
    52 of 52 in 114 s, with no warning, `npm ci` leaving the lock as it
    was. Its standing checks held: no rule runs on a saved edit, and
    stamped split lines stop a later import merging into them (#4805).
  - The image, from a copy of the Dockerfile differing only in its `npm ci`
    line, which read that run's npm cache, `--offline`, with no network:
    Node v26.13.0 with npm 11.20.0 on Alpine 3.24.3, 31 entries in
    `node_modules`, `better-sqlite3` loading its prebuilt binary, SQLite
    3.53.4, no compiler, and `/app` the tree's file for file. As 2000,
    read-only, with no capability, the job answered with its usage and
    `up-fetch` refused for want of tokens. The harness through it: 52 of
    52 in 142 s, nothing left behind; run as root, as on 2026-10-30, so its
    job containers ran as 0:0. Without `.npmrc`, `npm ci` failed in
    node-gyp, as before. The harness's signal handling, unchanged, was not
    run again.
  - The upgrade in place, as on 2026-10-10, from `docker compose config` of
    a copy of the tree with the contract's `personal.env`: actual-server as
    2000:2000, read-only, with every capability dropped, against a
    stand-in OpenID provider, the discovery URL alone pointed at it. Under
    26.10.0 alice signed in as owner and administrator, bob and
    `actual-bot` as ordinary users; alice made a budget through the 26.10.0
    API, the bot could not see it until she granted it access, then wrote
    to it. The same `/data` under 26.11.0: healthy, `.migrate` unchanged,
    OpenID alone in `needs-bootstrap`; the three sessions valid with their
    roles; an anonymous check 401; a password sign-in and
    `/account/bootstrap` refused; a new sign-in an ordinary user. The bot,
    through the 26.11.0 API, wrote to the budget, and its token was still
    valid after that API's `shutdown` and worked again; alice's 26.11.0 API
    read the bot's rows, and bob, not granted, saw no budget.
    `/account/logout` ended bob's session, which answered `unauthorized`
    after, and refused a call without a token. No session's token was in
    either server's log. Back to 26.10.0 on that `/data`: healthy, every
    session valid, and the 26.10.0 API read the bot's copy, there being no
    migration for it to refuse.
  - Ghostfolio, with `stacks/wealth.yaml` as changed but for the test-only
    override of 2026-10-27's run (`b12p-` names this time), from a copy of
    the tree with the contract's `personal.env` and a scratch `CONFIG_ROOT`:
    3.94.0 with Valkey 9.1.3 on a fresh tree, 131 migrations; an anonymous
    sign-up made an account, 201, and a manual activity in AUD, 201, its
    currency and its asset profile's both AUD in the database. 3.97.0 over
    it: healthy within 11 s, 132 migrations, envalid 9.0.0 accepting the
    stack's environment; 3.94.0's session read the account; the token
    sign-in took its token, 201, and refused a wrong one, 403; an anonymous
    request for accounts was refused, 401; the OpenID start answered 302;
    the activity's currency was empty in the database, its profile's AUD,
    and its value 125, as before; node ran as 2000 with no effective
    capability and `NoNewPrivs`, and stopped with exit 0. 3.94.0 again over
    that database: healthy, the account and the activity read, its currency
    still empty. 3.97.0 once more over it: `/api/v1/info` gave
    `enableAuthOidc` and `createUserAccount` and not `enableAuthToken`,
    which `smoke.sh` reads as OpenID on, the token sign-in hidden and
    sign-up open until switched off. Both images: Node v22.23.4 and curl
    7.88.1 on Debian 12.15.
  - Wallos, from `docker run` with the stack's capabilities, environment and
    volumes, on a kernel without IPv6: 5.10.2 from empty, with password
    sign-in allowed for that start alone, there being no Authentik to sign
    in through; the household account registered, signed in and saved two
    subscriptions through the form's endpoint, and one name was then set in
    the database to `<img src=x onerror=alert(1)>`, as a payload stored past
    the form would be. 5.10.4 over it, password sign-in off: healthy within
    3 s, "No migrations to run"; the sign-in page with no password field and
    Authentik's button; a posted password refused; the remembered session
    valid; the list endpoint giving the planted name as plain text, and
    refusing an anonymous request, 401; dumb-init, the start script, crond
    and the two masters as root with the six capabilities, php-fpm's pool
    as 2000 and nginx's worker as 100 with none; the database's integrity
    ok. 5.10.2 again over it: no migration, the session valid. Then each in
    Chromium, with the same capabilities but no OpenID settings, signed in
    by the remembered session's cookie: 5.10.2's subscriptions page ran the
    planted name twice, two `img` elements made of it; 5.10.4's ran it
    nowhere and showed it as text; neither's statistics or home page ran
    it. The images differ in curl 8.23.0 and the web root's 17 changed files
    alone, on PHP 8.3.36, nginx 1.30.6 and Alpine 3.24.3. The release check
    at start asked api.github.com, which the test's network refused;
    docs/03-services.md now names it.
  - The architecture, read as on 2026-10-24: the README's diagram and
    overview and section 2 against the stacks, the firewall template,
    `scripts/lib.sh` and `.env.example`, and the gateway's view of this
    VM. All held as the code has them, the six networks with their members,
    the fixed addresses, the six published ports, and each route's host,
    chain and port, but one line of section 2's drawing: `opengym-api`
    still stood on `personal_direct`, where 2026-10-30 had moved it to
    `personal_gym` alone, as the README's diagram and the table below it
    say. It now stands there only.
  - `validate.sh` on a fresh copy of the tree with the contract's
    `personal.env`, ShellCheck on the path: exit 0, 16 OK, no FAIL and its
    three notes, as before the moves.
  - Not run: sign-in through Authentik; the job through Compose against a
    running stack; the image built on the VM from npm's registry, as `make
    household` builds it.
- **jsDelivr off Wallos, on 2026-11-03**, as asked that nothing
  use it (section 5):
  - read: every image of this stack, file by file, for jsDelivr's name.
    Actual's, Ghostfolio's and linkding's are in code their pages do not
    run: Django's map widgets, a flag Ghostfolio hides, packages' own
    files. openGym's web build and its server hold none, nor does Monica's
    own code, whose two are Stripe's payment page, which no request reaches
    without Stripe's keys, and a script for the command line. Live:
    Wallos's logo search, server and browser both;
  - `tools/wallos` built through `stacks/subscriptions.yaml` from a copy of
    the tree with the contract's `personal.env`: 17 seconds, again in 1;
    upstream's 295 MB and a layer of a few kilobytes; every directory
    written kept upstream's owner and mode;
  - the search's own code, run by PHP's command line in the image through
    this host's proxy: for jellyfin, one result from selfh.st's icons, two
    from dashboard-icons and three from both, every picture on
    `raw.githubusercontent.com`, the first answering 200 as a PNG. Wallos
    started as the stack starts it sent `/` to its sign-in, and with no
    route out answered the search with no results; its nginx sets no
    policy that would refuse the pictures;
  - `validate.sh` on six broken copies, each failing as meant: the tag
    apart from the Dockerfile, pullable, built from the household's
    directory, an `ADD`, upstream's image again, and another service built
    here. Then on a fresh copy of the tree: exit 0, 16 OK, no FAIL and its
    three notes.
  - Not run: a search from a browser behind the gateway, signed in.
- On 2026-11-06, as asked for every service at its newest
  release, with the architecture reviewed (section 7, item 40), Ghostfolio
  moved from 3.97.0 to 3.98.0 and openGym from 1.4.3 to 1.4.4, both images
  (section 5), and the probe image to Alpine 3.24.4; every other pin was
  current or held. Docker 29.8.2 on the same host, removed afterwards.
  - Read: Ghostfolio's changelog and its 11 commits at both tags; openGym's
    changelog and its server, web template and Dockerfiles at both tags;
    Alpine's announcement and the two images' packages, apk-tools 3.0.8 to
    3.0.9 their one difference.
  - Ghostfolio 3.97.0 from empty, with the stack's definition, Postgres and
    Valkey: an anonymous account made, and an account in AUD with a
    balance; 3.98.0 over that database ran no migration, read both
    accounts on 3.97.0's session, signed in by token and refused a wrong
    one, 403; answered anonymous reads 401 and the OpenID start 302; ran as
    2000 with no capability and `NoNewPrivs`; and Valkey refused a client
    without its password. 3.97.0 again read both accounts.
  - openGym 1.4.3, then 1.4.4, both containers under `stacks/gym.yaml`
    itself, on throwaway networks, the server's internal, with `RP_ID` and
    `ORIGIN` set to the test browser's `http://localhost:18383`. Pulled from
    GHCR, which served their blobs to this host now (section 7, item 39).
    In Chromium with a virtual passkey: on 1.4.3 a profile made with the
    passkey, a workout and a weigh-in saved, revision 1; Compose recreated
    both on 1.4.4, healthy within 23 seconds; on the same session the
    profile and both records read back; signed out, `/api/me` 401; signed
    in with the passkey again, the data read. No host but the page's own
    was asked. Each ran as 2000, the server found no name to resolve, a
    fetch to the internet failing `EAI_AGAIN`, and its data files were
    0600 but the audit log and state file's 0644 in a 0750 directory.
    1.4.4's policy carried `frame-src https://www.youtube-nocookie.com`,
    1.4.3's none; a made-up watch code answered 400, `pair-invalid`; and
    with `OPENGYM_INVITE_ONLY=1` a profile with no code answered 403,
    `invite`.
  - The probe's commands on Alpine 3.24.4, as selfhost-media's section 8
    records for the same day, answered as on 3.24.3.
  - `validate.sh` on a fresh copy of the tree: exit 0, 16 OK, no FAIL and
    its three notes.
  - Not run: openGym behind the gateway, on `gym.${DOMAIN}` with Authentik
    in front; its `recover.js`, backup and restore; Ghostfolio's sign-in
    through Authentik.

- **The Proxmox VM's page checked, on 2026-11-07**,
  beside the media VM's, whose docs/records.md has the run: every package
  docs/01-proxmox.md installs exists at Debian 13.7's version, and
  `qemu-guest-agent`'s unit is static, started by udev, so the page now
  starts it rather than enabling it. The host's weekly dump of the VMs
  (the gateway's docs/08-proxmox.md, section 12) takes this one to the
  host's own USB disk alone, never a NAS share: a dump is the disk
  unencrypted, and this VM's data leaves it encrypted or not at all.
  Section 3, section 4 and the decisions row say so, and
  docs/02-install.md names `ADMIN_SSH_KEYS`. Not run: a Proxmox host.

- **The VM's own packages pinned and installed by setup, on 2026-11-07**, as
  asked for every host: `setup.sh`'s first step, `packages`, and each `make
  reload` run `../tools/host-packages.sh`, which installs Docker's engine,
  containerd and plugins at the exact versions `../tools/host-packages.txt`
  names, held there, and Debian's packages at their floors; `make smoke` fails
  one not at its version. docs/02-install.md and docs/01-proxmox.md install
  nothing by hand but what cloning needs. Run as the gateway's
  docs/records.md, section 7y, records, on Debian 13.7 as the media VM: a
  fresh install, a second run with nothing to move, the engine moved within a
  minor release and across one under running containers, each refusal, and
  Debian's `docker.io` replaced on request. Not run: on this VM.

- **Every pin at its newest release, on 2026-11-13**:
  Ghostfolio to 3.99.0 of 2026-11-07 and its Postgres to 18.7 of
  2026-11-12; Wallos to 5.11.1 of 2026-11-07, rebuilt here; the household
  job's Node to 26.13.1 of 2026-11-11, a security release, and its lock file
  to the newest releases its ranges admit, better-sqlite3 13.1.1,
  @bufbuild/protobuf 2.17.0 and es-toolkit 1.53.2. Docker's packages moved
  with every host's (the gateway's docs/records.md, section 7z); Actual,
  linkding, Monica, its MariaDB, Valkey and openGym are current. Postgres and
  Node are younger than the three days `make check-tags` waits, and moved
  now as asked. Ghostfolio's new `ENABLE_FEATURE_MCP_OAUTH` is written down
  as false, and `validate.sh` holds it there. Run, on a test host with
  Docker 29.9.2, removed afterwards, each with the stack's flags:
  - Ghostfolio 3.98.0 on Postgres 18.6 from empty, 132 migrations, then
    3.99.0 on 18.7 over the same data: its one migration applied, healthy in
    7 seconds, `/.well-known/oauth-authorization-server` and `/mcp` 404, no
    warning or error logged; among the schema's 73 indexes none of the kinds
    18.7's notes ask to be rebuilt.
  - Wallos 5.10.4 as built at HEAD from empty, an account registered, then
    5.11.1 as built here over its database: the migrations to 000068
    applied, folders and a paid date among them; at both the sign-in page
    offered Authentik alone, with no password field, and a posted password
    was refused; the logo search asks GitHub; the database is 2000's. Only
    the update check failed, for want of the internet.
  - The household job's image, `personal-household:26.11.0`, on Node
    26.13.1 with better-sqlite3 13.1.1 and SQLite 3.54.1, built with the
    test host's proxy certificate added for `npm ci` alone: the harness's 52
    tests passed.
  - `validate.sh --strict --pull` under Compose 5.7.1 in Ubuntu 26.04, as CI
    now runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM.
- **Every pin at its newest release again, on 2026-11-16**, as asked once the
  round of 2026-11-13 had merged: Ghostfolio to 3.100.0 of 2026-11-15;
  openGym's two images to 1.4.5 of 2026-11-14; the household job's lock file
  to better-sqlite3 13.2.0 of 2026-11-14; and to the newest indexes under
  their tags, Postgres 18.7 and Monica 4.1.2, each naming the amd64 and arm64
  images it named before. Actual, linkding, Wallos, MariaDB, Valkey and Node
  are current. All three moves are younger than the three days `make
  check-tags` waits, and moved now as asked. openGym 1.4.5 turns on, unless
  told otherwise, scoped API tokens that outlive the session and the passkey
  that made them; the stack now sets `API_TOKENS`, `MCP`, `TRAINERS` and
  `ADMIN_DATA_VIEW` off, and `validate.sh` holds each (docs/decisions.md, its
  row). Read: each release's commits, and every citation here moved. Run, on a
  test host with Docker 29.9.2, removed afterwards, each with the stack's
  flags:
  - Ghostfolio 3.99.0 from empty on Postgres 18.7 as its tag stood on
    2026-11-13, then 3.100.0 over the same data on the tag's new index:
    healthy in 11 seconds, 133 migrations at both,
    `/.well-known/oauth-authorization-server` and `/mcp` 404, no warning or
    error logged; among the schema's 73 indexes none of the kinds 18.7's
    notes ask to be rebuilt.
  - openGym's server 1.4.4 from empty, then 1.4.5 over its `/data`, as 2000
    with a read-only root and no capability: healthy in 2 seconds, and
    `GET /api/tokens`, `POST /api/tokens/revoke`, both OAuth discovery
    documents and `POST /api/oauth/register` 404. With 1.4.5's own defaults
    the two token routes answered 401, present and asking for a session,
    and with `MCP` on as well the discovery documents answered 200 and the
    registration 400. The web container 1.4.5 before the stack's server:
    `/api/health` and the app 200 through nginx, `/api/tokens` 404.
  - The household job's image, `personal-household:26.11.0`, on Node
    26.13.1 with better-sqlite3 13.2.0 and SQLite 3.54.1, built with the
    test host's proxy certificate added for `npm ci` alone: the harness's 52
    tests passed from source and again through the image.
  - Postgres's and Monica's new indexes and the old ones name the same
    amd64 and arm64 images, so nothing they run changed.
  - `validate.sh --strict --pull` under Compose 5.7.1 in Ubuntu 26.04, as CI
    runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM; openGym with a passkey.
- **Every service given a PID limit, on 2026-11-16**, the security audit's
  finding 7 (../docs/security-audit-2026-11-16.md), decided the same day: 2048
  on all 13, from each stack file's `x-hardening` and on the household job's
  two services, held by `validate.sh` (docs/decisions.md, its row), with
  `personal-health.timer` naming any container past `HEALTH_PIDS_PCT`, 75 per
  cent, of its limit. Measured first on a test host with 4 vCPUs, each image
  started with Docker's defaults and the least each needs, its tasks, threads
  included, read six times over about half a minute (the gateway's
  docs/records.md, section 7ac, gives the estate's): Ghostfolio 11 at rest,
  its Postgres 9 and its Valkey 8, Monica's MariaDB 13, and Monica 6, Apache's
  parent and five children. `validate.sh` failed with the limit taken out of
  `wealth.yaml`'s `x-hardening`, naming Ghostfolio, its Postgres and its
  Valkey. Not run: on this VM, or under load.
- **Every pin at its newest release a third time, on 2026-11-19**, as asked
  once the round of 2026-11-16 had merged. Moved: Wallos to 5.11.2 of
  2026-11-18, rebuilt here; Valkey to 9.1.4 of 2026-11-18, a security release;
  and to the newest builds under their tags, Ghostfolio's Postgres 18.7,
  rebuilt on 2026-11-18 with the same packages, and Monica's MariaDB 12.3.3,
  rebuilt on 2026-11-11. Docker Engine 29.10.0 and Compose 5.8.0 come with the
  VM's next `make reload` (the gateway's docs/records.md, section 7ae). Wallos
  5.11.2 and Valkey 9.1.4 are younger than the three days `make check-tags`
  waits, and moved now as asked. Read: Wallos 5.11.2's one fix and Valkey
  9.1.4's notes (docs/decisions.md, their rows). Every citation here moved.
  The estate's default zone is now Sydney's, as this VM's already was, and the
  household job's Up harness, written for Brisbane's fixed offset, now gives
  each time the offset Sydney had on its day. Run, on a test host with Docker
  29.9.2, removed afterwards, each with the stack's flags:
  - Wallos 5.11.1 built here from empty, waited out to its migration
    000068, then 5.11.2 over its database: migration 000069 ran, 68
    recorded, `health.php` 200 and `login.php` 302; from empty, its sign-in
    page 200. Its logo search asks GitHub's raw host alone. It logged its
    update check, refused by the test network, and at 5.11.1's first start
    one `database table is locked` in migration 000016.
  - Ghostfolio's stack under Compose, the VM's networks made as
    `host-prep.sh` makes them: dev's pins from empty, all three healthy 10
    seconds after Compose started Ghostfolio, 133 migrations; then this
    tree's over that data, Compose recreating the database and the cache.
    Valkey 9.1.4 ran as 2000 with `save` empty, `appendonly no` and
    `maxmemory-clients` 0, and refused a PING without the password, NOAUTH,
    and with a wrong one, WRONGPASS; Postgres 18.7 kept the 133; and
    Ghostfolio's health answered OK. While the two were replaced it logged
    errors reaching its cache, for two seconds, and none in the seconds
    after.
  - Monica's MariaDB under Compose, the people network made as
    `host-prep.sh` makes it: dev's build from empty, healthy in 6 seconds as
    2000, and a row written; then this tree's over its data, healthy in 6
    seconds, the row kept, its root read-only, and `MARIADB_AUTO_UPGRADE`
    finding no upgrade required. The rebuild carries Ubuntu 24.04's updates
    to 10 of its 151 packages: apt, ca-certificates, PCRE2, Perl and SQLite.
    It logged three warnings, each the test host's: its open-file limit,
    io_uring refused by its sysctl, and no IPv6.
  - The household suite, `npm test` in a copy of the tree in the job's own
    Node 26 image, Docker's socket and a client lent to it for its server:
    52 of 52 in 99 s, the Up harness's times in Sydney's offsets, and no
    server left after it.
  - Trivy 0.76.2, HIGH and CRITICAL with a fix: Wallos's build and Valkey
    none; Postgres's and MariaDB's 1 and 25 each, all in Go's standard
    library inside `gosu`, which a container started as the stack's account
    never runs.
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM; Wallos's renewals over a year of real payments;
  Monica itself over the rebuilt MariaDB.
- **Every pin at its newest release a fourth time, on 2026-11-19 and
  2026-11-20**: Ghostfolio's Valkey to 9.2.0, and
  Monica 4.1.2 to its rebuild of 2026-11-19 under the same tag, PHP 8.2.36
  and Apache 2.4.71 in it; a survey on 2026-11-20 found the rest current or
  held. Valkey 9.2.0 is younger than the three days `make check-tags`
  waits, and moved now as asked (docs/decisions.md, their rows). And the
  gateway now ships `VM_PERSONAL_HOST` empty, so on a gateway installed
  fresh this VM is set there by hand (docs/02-install.md, section 2).
  Run, on a test host with Docker 29.9.2, removed afterwards, each with the
  stack's flags:
  - Ghostfolio with Valkey 9.2.0 as its cache: healthy in 7 seconds;
    Valkey answered `NOAUTH` without the password and with a wrong one,
    kept nothing on disk, `save ''` and `appendonly no`, and held the
    queue's keys Ghostfolio wrote; Ghostfolio logged no error.
  - Monica over MariaDB 12.3.3 as `people.yaml` runs them: the digest it
    replaces from empty, healthy in 6 seconds, 276 migrations, its first
    account registered, and `/register` then refused, 403; the new digest
    over that data, healthy in 3 seconds, no migration pending, the account
    signed in to its dashboard, `register_argc_argv`, `expose_php` and
    `display_errors` off as Apache's PHP reads them, a PHP file in the
    uploads refused, 403, and the scheduler healthy in 27 seconds.
  - **Monica's password check, found by that run**: its default rules add
    `uncompromised`, a lookup of each new password's hash prefix at
    `api.pwnedpasswords.com`, which Laravel passes when no answer comes,
    reporting an error. With HTTPS out dropped, as `personal_ingress` drops
    it, the first registration took 10.9 seconds, an error and its trace
    logged; with `APP_PASSWORD_RULES` its other four, 0.9 seconds and
    nothing logged. The stack now sets those four, and `validate.sh` holds
    them (docs/decisions.md, its row).
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM; Monica's mail, or a reset through it.

- **Every pin at its newest release a fifth time, on 2026-11-21**, with the
  round of the gateway's docs/records.md, section 7aj: Wallos to 5.11.3, a
  security release younger than the three days `make check-tags` waits, moved
  now as asked, and MariaDB 12.3.3 rebuilt under its tag. Read: Wallos's
  changes against the files cited here, which hold (docs/decisions.md, its
  row), every citation here moved. Run, on a test host's Docker, removed
  afterwards:
  - Wallos 5.11.3 as built here: its logo search asking GitHub alone; the
    sign-in page 200; the logo and payment searches answered 401, "Session
    expired.", to a caller signed out, the release's fix and the day's
    audit's finding 3 (../docs/security-audit-2026-11-21.md).
  - MariaDB's new digest from empty: healthy in 5 seconds,
    12.3.3-MariaDB-ubu2404.
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM; Wallos's sign-in through Authentik.

- **Postgres 18.7 rebuilt under its tag, on 2026-11-23**, with the round of
  the gateway's docs/records.md, section 7ak: gosu 1.20, and the socket
  directory moved to `/run/postgresql`. Read against Ghostfolio's database,
  which keeps a tmpfs at `/var/run/postgresql` on a read-only root: in this
  image `/var/run` links to `/run`, so that tmpfs is the new directory. Run,
  on a test host's Docker, removed afterwards, with those flags, as the
  stack's account with no capability: the old digest and the new were each
  ready in 2 seconds, the socket in place. `check-tags.sh` now checks a
  held pin's digest as well, and reported this rebuild before the move.
  `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04: exit 0,
  16 OK, no FAIL. Not run: on this VM, or with Ghostfolio's data.
- **sudo-rs in sudo's place, and Debian 13 the estate's choice for this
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

- **Valkey 9.2.1 and Monica's rebuild, on 2026-11-27**, with the round of
  the gateway's docs/records.md, section 7am: Valkey from 9.2.0, its notes
  read against the stack's flags, which hold (docs/decisions.md, its row),
  and Monica's `4.1.2-apache` rebuilt under its tag, Monica 4.1.2 still, on
  PHP 8.2.36 and Apache 2.4.71. Run, on a test host's Docker, removed
  afterwards, as the stack runs each: Valkey 9.2.1 healthy after 1 second,
  a key set and read with the password and refused without it. Monica's
  rebuild was read for its versions alone. `validate.sh --strict --pull`
  under Compose 5.8.1 in Ubuntu 26.04: exit 0, 16 OK, no FAIL. Not run:
  on this VM, or with Monica's or Ghostfolio's data.

- **The household job's tests under Podman, on 2026-11-27**, with the move
  to Podman (the estate's docs/podman.md). The tests now run their
  containers with Podman unless `HOUSEHOLD_TEST_ENGINE` names another, each
  rootless one given the caller's own IDs with `--userns keep-id`, and the
  test server's tmpfs owned by its user with `U`, as Podman refuses the
  `uid=` and `gid=` Docker took ("unknown mount option"). Run in a Debian
  13 test host under systemd, as an account of UID 2000, rootless, on
  Podman 5.4.2 with actual-server 26.11.0: `node --test`, all 52 passed,
  and no container was left. A one-off with `--userns keep-id`, joined to
  another container's network namespace as the image-based run joins the
  server's, reached it and wrote its file as the caller's own UID. Not run:
  the steps in the built image, `HOUSEHOLD_TEST_IMAGE`, or on this VM.

- **Wallos 5.13.0, Ghostfolio 3.101.0 and MariaDB 12.3.4, on 2026-11-29**,
  with the round of the gateway's docs/records.md, section 7an. Wallos 5.12.0
  and 5.13.0 were published that day, and Ghostfolio 3.101.0 the day before.
  Read:
  - Wallos's six commits from 5.11.3. Its start now finishes its schema
    changes before it serves, and installs `/etc/cron.d/cronjobs` where
    5.11.3's deleted root's crontab, so from 5.12.0 its scheduled jobs run
    at last: the reminders and email queues, the exchange rates, and the
    six-hourly check for a newer release that docs/03-services.md names.
    Saved AI providers arrive, with migrations 000071 and 000072.
    `login.php`, the OpenID callback, the logo search's addresses and the
    start's renumbering of `www-data` are byte for byte the same, and every
    citation moved. New in `includes/http_client.php`, a list of the
    catalogues' hosts let past Wallos's own address checks while a proxy is
    set names jsDelivr. `tools/wallos` now takes jsDelivr off that list, as
    nothing here asks it and no proxy is set, and its build failed on the
    name until then, as it is meant to.
  - Ghostfolio 3.101.0: translations, dependencies, Prisma 7.10.1 with no
    new migration, and fixes to the holding chart and the admin lists.
  - MariaDB 12.3.4, released on 2026-11-16: fixes to InnoDB's crash
    recovery and to corruption, the Connect engine's, and
    `slave_connections_needed_for_purge` back to 0 for replication, which
    nothing here runs. No CVE is named.
  Run, on a test host's Docker, removed afterwards, each with the stack's
  flags:
  - Wallos 5.11.3 as built here from empty, then 5.13.0 over its database
    and logos: healthy in 2 seconds each, 69 migrations then 71, the
    database still the account's, no password field on the sign-in page,
    and the crontab empty under 5.11.3 and holding 11 jobs under 5.13.0,
    `crond` running.
  - Ghostfolio 3.101.0 from empty on the stack's PostgreSQL 18.7 and
    Valkey 9.2.1: healthy in 7 seconds, its 133 migrations applied.
  - MariaDB 12.3.3 from empty with a row written, then 12.3.4 over its data
    directory: healthy in 3 seconds, "MariaDB upgrade not required", the row
    kept and in the dump.

- **The open gaps fixed where they can be here, on 2026-11-30**, with the
  round of the gateway's docs/records.md, section 7ao. Each change was run as
  follows, on a test host's Docker unless named otherwise, and removed
  afterwards:
  - The backup on the night the clocks go forward (docs/decisions.md, the
    row on `TZ`'s time). In a Debian 13 test host with systemd 257 as PID
    1, its own zone UTC: on 2027-10-03 the timer's 02:00 falls on the
    Monday, and its 03:00 on the Sunday, the timer loaded with both.
    `backup.sh --nightly` is the apps VM's step, under this VM's archive
    name, and ran there (apps/docs/records.md, its record of that day).
    This VM's own was not run.
  - The firewall file's own text held to its table, as on the apps VM,
    where a copy given fail2ban's table, made and deleted, failed. The
    fixture's files passed here.
  - A failed push held to its second night. `alert.sh` against a stand-in
    for `ALERT_URL`: nothing on the push's first failure, an alert on its
    second, and a drill's failure alerted at once.
  - Ghostfolio's security tokens (docs/gaps.md, item 19). The check's query
    and verdict, against 3.101.0's database migrated on PostgreSQL 18.7:
    none of 0 accounts, none of 2 OpenID accounts, "1 of 2" once a token
    was given to one, none of 2 once the remedy in docs/05-operations.md
    cleared it, and NOT checked with the database stopped.
  - MariaDB's upgrade of its system tables (item 23). 12.2.2 from empty
    with the stack's flags and a row written, then 12.3.4 over its data
    directory: its entrypoint backed the system database up to
    `system_mysql_backup_12.2.2-MariaDB.sql.zst`, 617 kB, as `PUID`, ran
    `mariadb-upgrade` on the system tables alone, kept the row, and was
    healthy in 6 seconds. The next start said "MariaDB upgrade not
    required".
  - `make monica-root` (item 24). Its reset, as the script runs it, in
    12.3.4 with the stack's flags over a database made with one root
    password, once with a new one of 28 characters and once with one
    holding a quote, a backslash, a double quote and a dollar sign: each
    time root signed in with the new value and not the old, Monica's
    account and row were kept, root's account kept its form, and root
    stayed bound to `localhost`, refused over TCP. Against a directory
    with no database the reset ended 1. Not run: the script's stop and
    start of Monica's units.
  - Actual's snapshots read again (item 26). The tar step as `backup.sh`
    holds it, against a 64 MiB `file-a.blob` rewritten in place: a rewrite
    through the first pass alone was archived whole by the second, a
    minute later, and one through all three kept the third, each with
    tar's warning.
  - The timers and `OnFailure=` under systemd (items 7 and 8). In the same
    kind of test host, `schedule.sh` with `ALERT_URL` at a local listener:
    the health timer fired on its own five minutes after start and its
    check passed, and the drill, started by hand with no archive to read,
    failed and reached `alert.sh` through `OnFailure=`, and the listener
    received "personal-drill.service ended with result 'exit-code'".
  - The ledger cases read, not run (item 22), each a test of the household
    job's own against actual-server 26.11.0 on Docker: a third line added
    by hand left one share with line 1's category and stamped all three
    lines, two IOU legs in one purchase became two shares each naming its
    leg, a closed IOU account and one taken off budget were refused by
    `converge --check` and the mirror, which copied nothing, and two budgets
    of one name were refused by name. The closed account's first run found
    the mirror would write into it: `openIou` now refuses a closed account
    as converge does. All 56 of the job's tests passed.
  - The smoke test's faults read, not driven (item 31), each check run as
    `smoke.sh` holds it: Wallos's page with no link to Authentik and a
    listener on 9000, Ghostfolio's `/api/v1/info` without `enableAuthOidc`
    and with `enableAuthToken`, linkding's accounts unreadable, and Monica's
    `/login` answering 500 or writing a link from the request's Host and its
    `/register` 302 or 418, each against a stand-in, and Ghostfolio's
    database publishing 5432, its cache on `personal_direct` and an engine
    smoke does not know, against real containers on Docker. Each failed
    naming its fault, and each control passed.
  Not run: on this VM.
- **Decided and carried out, on 2026-11-30**, with the
  round of the gateway's docs/records.md, section 7ao. Items 10, 14, 16 to
  18, 20, 21, 25, 29 and 36 closed by decision, each with its section 5 row
  or the gateway's, 15 narrowed by change and closed by decision, and 19
  closed by change:
  - Ghostfolio's token sign-in refused at the gateway (item 19), and
    Actual's and Ghostfolio's routers writing no access log (item 15),
    through the gateway's Traefik as its record says.
  Not run: on this VM.
- **Actual set up by `make household`, and 2Up fed, on 2026-12-01**, as asked
  ("Auto setup actual; finish integrating Up bank and add 2Up support"),
  against actual-server 26.11.0 on Docker in this container:
  - Read in the 26.11.0 source: a token is checked against `sessions` and
    `users` alone, `expires_at` in seconds and -1 never
    (`validate-user.ts`). The multiuser migration makes the hidden `''`
    owner, and the first named OpenID sign-in becomes the owner while no
    named user exists (`accounts/openid.ts`). `countUserAccess` counts a
    file's owner, so `POST /admin/access` for the owner answered 400,
    `user-already-have-access` (observed), and a transfer of ownership
    leaves the old owner nothing.
  - `scripts/household.sh identity`, as root, against a database the stack's
    account (UID 2000) owned under a running server: with no owner, it
    failed naming `https://budget.<DOMAIN>`, and made nothing. With one, it
    made `actual-bot`, its session, and the token in `.env`, whose owner and
    mode 0600 it kept, and Actual took the token as `actual-bot`, `BASIC`.
    A second run changed nothing, and the database stayed the account's,
    with no journal left.
  - `tools/household/test/setup.test.mjs`, seven steps: the job's account
    and session, each budget made and handed to its partner with the job's
    access, the joint budget opened to both, Bob, an ordinary user, seeing
    his and the joint budget alone, the accounts and categories made, the
    access taken away and given back, two budgets of one name, the bot
    disabled, made an administrator or the owner, another's token and an
    expired session, each refused or renewed. Then 2Up read once with
    Alice's token, contributions in `Contributions` under each name, joint
    purchases noted `by` who made them, a hold left, starting balances the
    day before the cut-over on each fed account, every balance agreeing with
    Up's, a second run changing nothing, Alice's token refused and Bob's
    reading 2Up, and a partner's own account named as the joint one refused.
    All passed. Five faults planted in turn, each failing its step:
    contributions uncategorised, a handover without the job's access, the
    starting balance on the cut-over, the joint account picked as any, and
    an administrator taken as the bot.
  - The whole suite then, 63 tests across the household, lock, Up and setup
    files, all passed. Two of the Up feed's messages changed and their tests
    with them.
  - `make validate` against the fixture, and against values for the joint
    budget and 2Up, good and each wrong: a partner named `actual-bot`, a
    joint owner C, a joint budget that is a partner's, the joint feed's two
    values apart, and a joint feed with no budget or no token, each named.
  - The gateway's `access.yaml` keeping `actual-bot`, run against Authentik
    2026.8.7 as the gateway's record says.
  Not run: on this VM, and against Up itself (section 7, items 38 and 42).
- **A clean install, `make purge` and `make reinstall`, on 2026-12-01**, as
  asked ("Add a clean install option to completely reinstall everything"), in
  a test host: the Debian 13.8 image this VM's runs used, under systemd, with
  Podman 5.4.2, tmpfs under the stores, since rootless overlay storage refuses
  an overlayfs below it, and `modprobe` stood in for, the kernel there having
  no module files.
  - This VM's own `host-prep.sh` made the account and its six networks, and
    `tools/stack.sh install` its units. Planted on them: a running
    container, a one-off run's, a volume, a timer and its service, the
    alert template, data in `CONFIG_ROOT`, a failure counter, a key file
    beside the stack's environment, and an archive. `make purge` removed one
    timer, one service, two containers, one volume, six networks, three unit
    files, the stack's units, environment files and target, and
    `CONFIG_ROOT`, and kept `.env`, the archive, the key file, the account
    and its image. A second purge found nothing to do.
  - Found and fixed: `systemctl list-unit-files` exits 1 when nothing
    matches, which ended the leftovers check silently, and the first record
    of a run, made with `install -d -m 0700 /var/lib/selfhost-personal`,
    locked the account out of its own home, `lstat ... permission denied`
    from its Podman. The record now has a directory of its own. The same
    line was in this VM's `restore.sh` and the apps VM's, where the marker
    of an unfinished restore is written, so a restore would have lost the
    account its Podman part way: both now keep that directory 0755, as
    `host-prep.sh` makes it.
  - `make reinstall`, against stand-ins for `validate.sh`, `setup.sh`,
    `backup.sh` and `restore.sh`: from nothing, a backup, its drill, the
    purge and the install, the record cleared, and the archive named for
    `make restore`. With the install failing, the record kept and the line
    to run again named, `FROM=` that archive, and a plain run refused.
    That line run, no new backup, the drill, the install, the record
    cleared. `RESTORE=1`: a backup, its drill, the purge, the install, and
    the restore answered `restore`. `RESTORE=1` with `NO_BACKUP=1` and no
    archive, and `make purge RESTORE=1`, refused. The directory stayed 0755
    and the account's Podman answered throughout.
  - The media VM's purge on root's Podman, and the standby's, ran in the
    same host, as their records say.
  Not run: a host's own `setup.sh` after a purge, and a real backup and
  restore, on any VM.
- **Inbox Zero, on 2026-12-01**, run in this container
  under Docker on its pinned images, the stack's settings and the fixtures'
  domain, as uid 2000 on read-only roots with no capability (section 5).
  - The image: `personal-inbox-zero:2.30.0` built from upstream's 2.30.0 in
    66 seconds, the rewrite touching 2.8 MB of pages, 51 files naming
    `https://inbox.fixture.test` and none a placeholder. An origin over
    plain HTTP failed the build. The helpers' 20 tests pass in the build.
  - The app: 213 migrations applied in 9 seconds, then the server. Its
    health with the header answered `database: healthy`, its pages named
    the origin, and Google's sign-in began with the redirect URI
    `https://inbox.fixture.test/api/auth/callback/google` and the scopes
    `gmail.modify` and `gmail.settings.basic`. The webhook refused a wrong
    token, 403, and the scheduled routes a missing secret, 401. Nothing in
    its log was refused a write.
  - The bridge: the real `@upstash/redis` 1.38.0, the release Inbox Zero
    bundles, ran 19 checks against it and Valkey 9.2.1: strings in UTF-8,
    `set` with `ex` and `nx` as the OAuth lock does, objects as JSON,
    counters, `eval` and scripts by their SHA loaded on `NOSCRIPT`, `scan`,
    `publish`, pipelines, transactions, 200 commands at once through the
    client's own batching, 2 MB values, replies without base64, `FLUSHALL`
    and `CONFIG` refused, and a wrong token refused. Found and fixed:
    ioredis turns `HGETALL`'s reply into an object, which the bridge sent as
    null, and the client failed on it. It now sends the list Valkey did,
    with a test. The app wrote its own keys through it.
  - The relay, against a stand-in for Google's token endpoint and Pub/Sub
    under a test CA, which checked the assertion's signature with the
    service account's public key: one token, the notification pulled,
    posted to the webhook and acknowledged. Each scheduled call, made as
    the relay makes it, answered 200, and with a wrong secret 401.
  - Faults planted at run time, each caught: Pub/Sub refusing the pull, 403,
    in the relay's state and its health check stale, then passing again
    once Pub/Sub answered. A wrong verification token, 403, the
    notification kept and taken by the right relay once it ran. A key
    Google does not hold, `invalid_grant`. A key naming another token
    endpoint, refused at start. Valkey stopped, the bridge's health 503 and
    `make smoke`'s probe failing, then passing once it was back. A database
    that refused the app's password, the container exiting 1 with no
    server.
  - Faults planted in a copy of the repository, each named by `make
    validate`: 23 on this VM (the pages and the server apart, another
    origin, a tag apart from the Dockerfile, the upstream stage without its
    digest, the relay on one network, the database on `personal_direct`,
    the bridge publishing a port, the relay's cron secret apart, QStash, a
    health key, the sensitive-data policy allowed, an empty or malformed
    client ID, an address that is not one, a malformed topic, a key not
    base64 JSON, a key naming another token endpoint, a model on the LAN, a
    short bridge token, an empty generated secret, the database left in the
    tar, the database not dumped, and the network missing from the
    namespace's table), and 9 on the gateway (the refusal gone, below the
    route or without the scheduled paths, the access log on, the monitor
    gone, another port, another chain, the binding to `personal` gone, and
    the provider off the outpost). Found and fixed: `inbox-google.sh` was
    neither a step nor a target, which `make validate` refuses once it is
    committed, so `make inbox-google` runs it.
  - `scripts/inbox-google.sh` against a stand-in for gcloud: everything made
    and a key written to a file only its owner reads, then kept on a second
    run with no second key, an existing file refused, a refused key named
    with its likely cause and the file removed, and a malformed project ID
    refused.
  - `make validate --strict` in the Podman test host: this VM's 16 units
    read by Quadlet's generator, 19 checks, and the gateway's 111.
    `make check-tags` called 2.30.0 current.
  - Measured idle: the app 491 MiB, its Postgres 55 MiB, Valkey 4 MiB, the
    bridge and the relay 20 MiB each, and at most 12 processes in any.
  Not run: these units under the account's own Podman on the VM, Google
  itself (section 7, item 45), `make smoke` on the VM, and the gateway's
  refusal through a running Traefik, which its validate reads from the
  routers alone.
- **Inbox Zero an install of its own, and its unused features off, on
  2026-12-02**, run in this container against the pinned
  2.30.0 (docs/decisions.md, the rows on each):
  - The image built with all eleven page settings decided in the Dockerfile.
    A copy whose list left one out failed the build, naming
    `NEXT_PUBLIC_BASE_URL` as a placeholder the build does not decide. Read
    in the built server's chunks: the eleven sit there as one object, so the
    round before's claim that the server reads four of them at run time was
    wrong, and the stack's copies of them are gone. `make validate` fails a
    stack that sets one, so the round before's planted fault of the pages
    and the server apart fails now as a stack setting what the image
    decides.
  - Run with the ten switched off in the stack: the external API answered
    400, "External API is not enabled", follow-up reminders answered that
    they are disabled, Microsoft's sign-in was not offered, the sign-in page
    answered 200 and the deep health check healthy, with no error logged.
  - `make inbox` through a terminal, with a stand-in for `setup.sh`: an
    address that is not one, and a client ID that is not Google's, were
    asked for again, neither secret reached the screen, `.env` gained each
    value and `inbox` in `COMPOSE_PROFILES`, and the reload ran once.
    `--status` said on and that nothing lacked. `OFF=1` took the profile
    out, kept the values and reloaded once, and said so again when run
    twice. On again with no terminal, the values kept, it reloaded at once.
    With values lacking and no terminal it refused, naming them, and a
    `--from` file with a bad value was refused before `.env` changed.
  - `make validate` on a copy with the profile off and every Inbox Zero
    value empty: passed, 18 checks. With the profile on and the values
    empty: failed, naming the nine generated secrets, the eight values asked
    for and the four shared secrets each pair needs.
  - `env_put` writes `.env` by a rename now, keeping its owner and mode, and
    refuses a value with a line break. `scripts/household.sh` uses it in
    place of its own copy. ShellCheck runs one process a script: `make
    validate` here took 7.0 s where it took 9.0 s.
  - `make validate --strict` in the Podman test host: 19 checks here, and
    the gateway's 112.
  Not run: `make inbox` on the VM, and Google itself (section 7, item 45).
- **Nametag, on 2026-12-02**, run in this container
  against the pinned 0.68.0 and Postgres 18.7, as `stacks/circle.yaml` sets
  them, under Docker in place of the account's Podman (docs/decisions.md,
  the rows on Nametag):
  - From an empty database, as the stack's account on a read-only root with
    no capability, behind `init`: its entrypoint applied 35 of 35
    migrations, seeded the relationship types and served, healthy in 22
    seconds. `/api/health` reported its database connected,
    `/api/auth/providers` listed `oidc` alone, and
    `/api/auth/available-providers` gave password sign-in off and Authentik
    on. A password sign-up and a reset answered 403, the scheduled calls and
    the maintenance call 401, without the secret and with a wrong one. A
    password posted through NextAuth's own sign-in was refused, the log
    naming no provider `credentials`. The sign-in page's first paint holds
    the password form, which its script hides once it has read which ways
    in are on: the docs say so.
  - `scripts/circle.sh --run`'s two calls, by Node's fetch inside the
    container: both answered, with no reminder due and nothing in the
    trash. The blank mail values read as unset, as upstream's check of its
    environment means them to.
  - Behind one proxy, the address Nametag recorded for a request was the
    last in `X-Forwarded-For`, the one Traefik writes.
  - Stopped in 0.1 s, exit 0. Started again over its data: healthy in 7
    seconds, no migration pending.
  - `make circle` through a terminal, with a stand-in for `setup.sh`: a value
    that is not a secret was asked for again, neither reached the screen
    when typed after the prompt, `.env` gained the secret, the client's ID
    and `circle` in `COMPOSE_PROFILES`, keeping its mode, 600, and the reload
    ran once. With no terminal it refused, naming what to copy. `--status`
    said on or off and whether the secret is there. `OFF=1` took the profile
    out, kept the secret and reloaded once, and said so again when run
    twice.
  - `make validate` on a copy with the profile on and the client secret
    empty: failed, naming it. With the profile off and the secret empty:
    passed, 18 checks.
  Not run: the units under the account's own Podman on the VM, a sign-in
  through Authentik, whose client was never applied (the gateway's
  docs/gaps.md, item 35), mail, and `make smoke` on the VM.
- **Nametag 0.69.0, on 2026-12-02**, run in this container against
  Postgres 18.7 with the settings `stacks/circle.yaml` gives them, under
  Docker in place of the account's Podman (docs/decisions.md, the rows on
  Nametag):
  - 0.68.0 from an empty database: 35 of 35 migrations, healthy in 16
    seconds. 0.69.0 over that database: its one new migration applied, 36
    in all, `carddav_pending_imports.ignoredAt` there, healthy in 3 seconds.
    Stopped in 0.17 s, exit 0, then started again over its data: healthy in
    4 seconds, no migration pending. 0.69.0 from an empty database: 36
    migrations, healthy in 4 seconds.
  - At each version: `/api/health` reported its database connected,
    `/api/auth/providers` listed `oidc` alone, named Authentik, and
    `/api/auth/available-providers` gave password sign-in off. A password
    sign-up and a reset answered 403. The scheduled calls answered 401
    without the secret and with a wrong one, and 200 with it, with nothing
    to do. The new route to set aside an import answered 401 to a request
    with no session, where 0.68.0, which lacks it, answered 404.
  - Its log held a warning for each refused request and one that no Redis
    is set, and nothing else.
  Not run: what the record above did not run.
- **Actual 26.12.0, on 2026-12-02**, with the household job's API, its lock
  and its image, and Node from 26.13.1 to 26.14.0, run in this container
  under Docker 29.9.2 in place of the account's Podman:
  - Read: the notes of 26.12.0, of 2026-12-01 and the only release since
    26.11.0, the server's, `@actual-app/core`'s and the API's source at both
    tags, and Node 26.14.0's notes, a minor LTS release with no security
    fix. The server adds API keys for single budgets and its first two
    migrations of its own database since 26.4.0, three tables for them. A
    budget gains one migration. Sync refuses a message stamped more than
    five minutes ahead. The server falls back to `0.0.0.0` where `::`
    fails, and the API's `deleteTransaction` now waits for its write, as
    `updateTransaction` has since 26.11.0 (#9307, #9602). The import's
    matching, `validate-user.ts`, `accounts/openid.ts`, `app-admin.js` and
    the rate limit are 26.11.0's, and the rules gain only a date range and
    leave a completed schedule's rule out of new transactions.
  - The lock, moved as docs/06-household.md, section 9, says, on Node
    26.14.0: `@actual-app/api` and `@actual-app/core` to 26.12.0 and
    lru-cache from 11.5.3 to 11.5.4, inside its range, and
    `@sqlite.org/sqlite-wasm` 3.54.1-build1 added, which core declares for
    the browser and the API's Node bundle never names. 35 packages in all,
    each from registry.npmjs.org with a sha512 integrity.
  - The harness from source on Node 26.14.0 against actual-server 26.12.0:
    63 of 63 in 114 s, `npm ci` leaving the lock as it was.
  - The image, from a copy of the Dockerfile differing only in its `npm ci`
    line, which read that run's npm cache, `--offline`, with no network:
    built in 15 s, Node v26.14.0 with npm 11.21.3 on Alpine 3.24.4, 32
    entries in `node_modules`, `better-sqlite3` loading its prebuilt
    binary, SQLite 3.54.1, no compiler and no npm cache. As 2000, read-only,
    with no capability, the job answered with its usage and `up-fetch`
    refused for want of tokens.
  - The harness through the image first failed 3 of 63: the job there
    shares the server's network namespace, so its requests count against
    that namespace's loopback, an address the harness's wait for Actual's
    limit of 500 requests a minute did not watch, and it ran out. The wait
    now asks the server's own container too (`test/household.test.mjs`,
    `headroom()`), and the run then passed 63 of 63 in 132 s.
  - P4 (docs/06-household.md, section 7) is now a step of the harness:
    against 26.12.0 the API's edit of a split's line changed that line and
    that field alone, its transfer kept, and its edit and its deletion had
    each written when they answered. The step that waited for the API's
    edit no longer waits. With it, and with `src/actual.js`'s comment
    corrected, the tree as committed: 64 of 64 from source in 108 s, and
    64 of 64 in 135 s through its image rebuilt, `/app` the tree's 18
    files, file for file.
  - The upgrade in place, as on 2026-11-03, from the stack's settings:
    actual-server as 2000:2000, read-only, with every capability dropped,
    against a stand-in OpenID provider. Under 26.11.0 from an empty `/data`
    alice signed in as owner and administrator, bob and `actual-bot` as
    ordinary users, and alice made a budget through the 26.11.0 API, which
    the bot could not see until she granted it access, then wrote to.
    26.12.0 over that `/data`: healthy in 1.6 s, its two migrations applied
    and the rest of `.migrate` kept, and OpenID alone in `needs-bootstrap`.
    The three sessions were valid with their roles, a request with no token
    answered 401, a password sign-in and `/account/bootstrap` were refused,
    and a new sign-in made an ordinary user. The bot wrote through the
    26.12.0 API to its 26.11.0 copy, and its token stayed valid after that
    API's `shutdown`. Alice's account read the bot's rows from a fresh copy,
    and bob's, not granted, saw no budget.
  - The API keys, over that data: bob's request for one to alice's budget
    was refused, 403. Alice's was made, 201, and stored as its SHA-256
    alone. It listed that budget and nothing else, and the users, another
    key and who may open the budget each answered 401. A key the bot made
    for the budget it had been granted was refused once alice took the
    access away, and stayed refused when she gave it back. Alice's own,
    revoked, answered 401. No session's token and no key was in the
    server's log.
  - Back to 26.11.0 over that data: it refused to start, exit 1,
    `Missing migration file: 1793059200000-create-api-keys.js`. With the
    three tables dropped and the two entries taken out of `.migrate`, as
    root and in place, as docs/06-household.md, section 9, now says: the
    files kept their owner and mode, 26.11.0 started with its 8
    migrations, and 26.12.0 after it applied both again, 10.
  - The listen address, `ACTUAL_HOSTNAME` unset, on this kernel without
    IPv6: 26.11.0 logged `Listening on :::5008...` and exited 0, and
    26.12.0 logged `Listening on 0.0.0.0:5008...`, healthy in 1.6 s.
  Not run: the job through Podman against a running stack, the image built
  on the VM from npm's registry, the P4 step against an older release, and
  a disabled user's key and a switched login method, which were read.

- **MariaDB's and Monica's images rebuilt under their tags, on
  2026-12-02**, run in this container on Docker 29.9.2 with the stack's
  flags, each removed afterwards. MariaDB 12.3.4's image was rebuilt for
  Ubuntu 24.04's security updates: the C library and `libc-bin` from
  2.39-0ubuntu8.9 to 8.12, OpenSSL and `libssl3t64` from
  3.0.13-0ubuntu3.16 to 3.17, `libsystemd0` and `libudev1` from
  255.4-1ubuntu8.18 to 8.19, rsync from 3.2.7-1ubuntu1.5 to
  3.2.8-0ubuntu0.24.04.1, `libdbi-perl` and the CA certificates. It is
  12.3.4-MariaDB-ubu2404 still, with `gosu` 1.20 and the same
  `docker-entrypoint.sh`. Monica's index changed its riscv64 image and that
  image's attestation alone: its amd64 image, `sha256:2b3e92707370...`, and
  its arm64 one are those it named before, so `/var/www/html` is file for
  file the same.
  - The previous digests from empty: the database healthy after 7 seconds
    and Monica after 6, its 276 migrations applied and none pending,
    `/login` answering 200 and `/` 302 to `/register`, no `X-Powered-By`, a
    PHP file in the uploads refused, 403, every process `www-data` and the
    database 2000. The database stopped in 0.28 seconds, exit 0.
  - The new digests over that data: the database healthy after 3 seconds,
    "MariaDB upgrade not required", and Monica after 3, with the same
    answers, the data directory still owned by 2000:2000 and the storage
    by `www-data`.
  - The new digests from empty: healthy after 5 and 6 seconds, with the
    same answers. The one line at error in Monica's log was Apache's
    refusal of the uploads' PHP file, AH01630.
  Not run: on this VM, with an account signed in, or the scheduler.

- **The copy off the VM against S3, on 2026-12-02**, against SeaweedFS 4.56's
  S3 gateway with versioning on, as the gateway's docs/records.md, section
  7bc, records it, with rclone 1.60.1 and age 1.1.1 as Debian 13 ships them
  and this VM's push and `../tools/offbox-verify.sh` from the tree. The scope
  docs/05-operations.md gave had every upload refused: rclone 1.60.1 sends an
  ACL with each, `private` when none is set, which needs `s3:PutObjectAcl`,
  and reads each upload's head back by the version it returned, which needs
  `s3:GetObjectVersion`. The push now passes
  `--s3-acl bucket-owner-full-control`, and the page grants both,
  `s3:PutObjectAcl` for that ACL alone. Under that scope, the push exited 0,
  its probe's delete refused, a second run with nothing new probed again,
  exit 0, and the read-back passed. The copy, fetched with the key and
  decrypted, was the archive byte for byte. Under a key that could delete,
  `--force` pushed and then failed, exit 1, naming docs/05-operations.md. Not
  run: on this VM, or against B2 or AWS itself.

- **`.env`'s mode, on 2026-12-03**, with the estate's audit
  (../docs/estate-audit-2026-12-03.md): `validate.sh` now fails a `.env`
  that any account but its owner can read, as the gateway's, the standby's
  and Renovate's do. Run through `../tests/validate.sh` on a copy of the
  tree, the fixture installed at mode 600 passed, and at 644, 640 and 604
  each failed, naming the mode. Not run: on this VM.
