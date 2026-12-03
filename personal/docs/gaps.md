# 7. Known gaps

Moved from AGENTS.md on 2026-11-06, unchanged, so that the briefing can be
read whole before any change. An item keeps its number, so a reference such
as "section 7, item 17" reads here. A gap closes here, struck through, with
what closed it. A new one takes the next number. Section numbers are the
briefing's: section 5 docs/decisions.md, section 7 docs/gaps.md and section
8 docs/records.md. The rest are AGENTS.md's.

1. ~~**A container can open a published port at `VM_PERSONAL_HOST`.** Docker
   DNATs a connection from any bridge to the VM's own address and forwards
   it to the app's bridge, and accepts it there. The forward chain accepts
   the Pi's DNAT'd connections from `LAN_IF` and drops the rest of the LAN,
   but says nothing of a DNAT'd connection from a bridge. Measured on Docker
   29.8.2: probes on `personal_direct` opened Actual's and Monica's ports,
   and probes on `personal_ingress` Ghostfolio's, Wallos's and linkding's,
   each reaching its app without the gateway's forward authentication.
   `smoke.sh` fails it, so `make smoke` fails on the VM until the forward
   chain drops a DNAT'd connection that is not the Pi's, after its two
   `LAN_IF` rules (`ct status dnat counter drop`). That rule was run in the
   stand-in: every probe closed, and the Pi still reached all five ports.
   It is not yet in the template.~~ **Closed**: the template's forward
   chain drops every DNAT'd connection left after the Pi's accept and the
   LAN's drop, ahead of `docker0`'s accepts, `firewall.sh` refuses to keep
   a ruleset without that drop below the Pi's accept, unconditional at the
   start of its line, and `validate.sh` fails it missing, narrowed to an
   interface or a connection state, ahead of the Pi's accept, or behind any
   accept but one of replies alone and the `LAN_IF` rules (section 5). Run
   with the rendered template in network namespaces standing in for the LAN
   and the containers, Docker's DNAT of Ghostfolio's port written by hand:
   the Pi opened it, and a LAN stranger, Monica's address and linkding's did
   not. Without the drop, Monica's did. `firewall.sh` itself, in a scratch
   namespace, passed the template through its keep-check and refused the
   drop removed or narrowed (section 8). In the stand-in house, on the first
   build, probes on `personal_direct` opened Actual's and Monica's ports and
   probes on `personal_ingress` the other three, and `smoke.sh` failed both.
   The same rule inserted by hand after the LAN's drop closed all five from
   both networks, its counter at 40 packets, while the Pi still opened all
   five, Actual's discovery still answered from its fixed address and
   `personal_direct` still reached the internet (section 8). The template's
   own copy of the drop was not loaded there, and not run on the VM.
   The media VM's template has had the same drop since 2026-10-10.
2. ~~**The first `make setup` ends in a failing smoke test.** The smoke step
   fails until the first-run items of docs/02-install.md, section 4, are
   done (Wallos's and Monica's first accounts, Ghostfolio's sign-up
   closed) and until a backup exists, which no step makes: `setup.sh` has
   no backup step, and the first nightly run is at 02:30. `sudo make backup`
   then `sudo make smoke`.~~ **Closed**: `setup.sh` has a `backup` step
   between `schedule` and `smoke`, which `make reload` skips, so the first
   `make setup` takes an archive itself and its smoke test fails only the
   first-run items, Proxmox's block until docs/01-proxmox.md, section 6,
   is done, and with `BACKUP_OFFBOX_REMOTE` set the copy off the VM until
   the first push, which the step does not make. `--list`, and dry runs of
   the whole order, `--from stack`, `--reload` and `--only backup`, showed
   it so. The step was not run through `setup.sh` against a stack.
3. **No sign-in here was run against Authentik itself.** In the stand-in
   house (section 8), a stand-in serving Authentik's paths over TLS under a
   test CA, its clients bound to `personal` as the gateway's blueprint binds
   them, signed both partners in to Actual, Ghostfolio, Wallos and linkding,
   each app making its code exchange from its own fixed address, and refused
   an account outside `personal`. Wallos's guard against server-side requests
   let `auth.${DOMAIN}`, a private address, through, which had been read in
   `ssrf_helper.php` alone. Not run: a sign-in through Authentik itself, and
   Traefik with the gateway's forward authentication and wildcard
   certificate, the stand-in for it routing each name with no chain, so only
   the client's binding refused the stranger. The gateway's blueprint has
   since been applied to the pinned Authentik 2026.8.7 from empty, every
   entry this VM needs read back, and `Personal email` and
   `Wallos household account` run for both partners and an account outside
   `personal`, on 2026-12-02 (the gateway's AGENTS.md section 7, item 35).
   Every sign-in was driven over HTTP by a script, never clicked in a
   browser.
4. ~~**The household job's own sign-in was not run.** The harness signed in by
   password and used that session's token, the code path the job takes. The
   bot's sign-in through Authentik, its token read from `account.sqlite` for
   an OpenID account, and its access granted through User Access Management
   were not.~~ **Closed** but for Authentik itself: in the stand-in house,
   `actual-bot` signed in through the stand-in for Authentik and was made an
   ordinary user. The token query in docs/06-household.md, section 3,
   printed the token its browser held. Each partner granted it access by
   the request User Access Management sends, `POST /admin/access`, after
   which it listed both budgets, and one partner was refused granting it
   the other's (section 8). Against Authentik it is item 3's. The menus that
   doc names in Actual's interface were read in the 26.9.0 and 26.10.0 web
   bundles, not clicked. That doc now has the bot removed from `personal`
   and deactivated in Authentik once its token is read (section 5). That
   the token then keeps working was read in `account-db` at 26.9.0 and
   26.10.0, not run against Authentik.
5. **The household job's own Dockerfile was not built here.** Build
   containers reach npm's registry only through the test environment's
   proxy, and reached no GitHub, where `better-sqlite3` 12 fetched its
   prebuilt binary at 26.9.0. 13, at 26.10.0, carries it in the package npm
   fetches. A copy differing only by a proxy CA and proxy arguments was
   built and run at each. On 2026-10-22, on Node 24.22.1 and 22.23.4, and on
   2026-10-30, on 24.22.2 and 26.13.0, a copy differing only in its `npm ci`
   line, which read the lock's packages from an npm cache filled from the
   lock on the host, `--offline`, was built with no network at all (section
   8). In the stand-in house the `stack` step stopped at the build, `npm ci`
   reaching no registry, and the job ran on an image whose `src/`,
   `package.json` and `package-lock.json` were the repository's. On the VM
   the build's steps leave through pasta as the account's own sockets,
   which table inet personal's output chain holds to `DNS_SERVERS`, the
   Pi's 443 and the internet (section 5), and through Proxmox's grant of the
   internet. Read from the template and walked by `validate.sh`, not run on
   a VM. Under Docker they left through `docker0`, reasoned from moby's
   source and `docker0` simulated in scratch namespaces.
6. **The test kernel had no IPv6.** Up to 5.10.1 Wallos's nginx bound
   `[::]:80` alone, so on a kernel booted with `ipv6.disable=1` Wallos ran,
   served nothing and read unhealthy, `setup.sh`'s preflight refused such a
   kernel, as it refused the stand-in house's, and every run of Wallos here
   used a test-only nginx.conf listening on IPv4. From 5.10.2 its start
   script makes that change itself when the kernel has no IPv6
   (`startup.sh` at 5.10.2), run here without the test-only files on
   2026-10-23 (section 8), and the preflight no longer asks for IPv6.
   nginx on `[::]:80` for both families, the VM's case with IPv6 on, has
   not been run here.
7. **Partly closed: no systemd, `ip` or `ping` in the test environment.**
   The timers never fired. The units were checked with `systemd-analyze verify`, and
   `alert.sh` ran with `systemctl` and `journalctl` answering nothing.
   `smoke.sh`'s fixed-address, IPv6, timer and household checks ran against
   stubs, and its `firewall.sh --check` and `pgrep` for their failures
   alone, until the stand-in house, where its fixed-address and IPv6 checks
   ran against the stack itself. That house had no systemd either:
   `schedule.sh` wrote its units into a copy of `/etc/systemd/system` and
   stopped at `systemctl enable --now`, and a stub answered nftables'
   `enable` and `is-enabled` and Docker's restart, which is why `smoke.sh`'s
   `firewall.sh --check` line passed there and its timer and household
   lines failed. No `OnFailure=` or `alert.sh` ran. What review added or
   changed in `smoke.sh` (an unfinished restore, the household model, a
   backend that publishes a port) came after the stand-in house, and ran
   as its code cut from the file, against stubs, not in a run of
   `smoke.sh`. Since then a test host has had all three: on 2026-11-28 the
   whole install ran in Debian 13 under systemd 257 as PID 1, `make smoke`
   included (item 41), and on 2026-11-30 the health timer fired there on
   its own, five minutes after start, and a failed drill reached
   `alert.sh` through `OnFailure=`, which alerted a stand-in for
   `ALERT_URL` with the unit and its result (docs/records.md, its record
   of that day). A calendar timer at its time is still not run.
8. **Partly closed: the host was changed only in copies, but for the stand-in house.**
   `host-prep.sh`'s write of `daemon.json` and Docker's restart went to a
   private copy of `/etc` in every run, its merge into an existing file
   (section 5) included, and the real daemon was never restarted by it. In
   the stand-in house, `firewall.sh` wrote the host's own
   `/etc/nftables.conf`, its `.pre-personal` copy and the drop-in, all put
   back afterwards, and Docker ran on `host-prep.sh`'s `daemon.json` with a
   registry mirror added, installed and restarted by hand. Elsewhere
   `firewall.sh` wrote a private copy of `/etc`. `nftables.service` never
   loaded the file at a boot. Proxmox's firewall was absent from the
   stand-in house, and emulated in the smoke harness by one drop. Docker's
   `daemon.json` went with the move to Podman. On 2026-11-28 the whole
   install changed a Debian 13 test host itself, its account, Podman's
   settings, the firewall applied and kept, and the units (item 41).
   `nftables.service` at a boot and Proxmox's firewall are still not run.
9. ~~**The firewall's LAN side was loaded, not exercised.** The forward
   chain's `LAN_IF` rules, the Pi's accept and the LAN's drop, and the
   undeclared-bridge drops were parsed by nft and loaded in a scratch
   namespace. The harnesses loaded the template scoped to their own bridges
   so as not to touch other stacks on the shared host.~~ **Closed** but for
   the undeclared-bridge drops: in the stand-in house, with the first
   build's table loaded, the Pi opened all five published ports and a
   television and an admin machine opened none, the LAN's drop counting 50
   packets. The Pi's 9000 and 5432 timed out, and its 22 was refused,
   accepted by the input chain with no SSH server there, as the admin
   machine's was and the television's was dropped (section 8). Nothing
   there sent through an undeclared bridge, whose drops counted none. They
   are held to their shape by `validate.sh` (section 3, invariant 16). The
   check from a LAN client in docs/04-security.md is the proof on the VM.
10. ~~**Monica's mail on 587 is encrypted only where the server offers
    STARTTLS.** Laravel 9.52's mailer, over Symfony Mailer 6.4.7, encrypts
    by the port whatever `MONICA_MAIL_ENCRYPTION` says: TLS from the first
    byte on 465, the certificate verified. On 587, STARTTLS when it is
    offered, and AUTH after it either way, with no setting to require it
    (`MailManager::createSmtpTransport`, `EsmtpTransport`). In the stand-in
    house, Monica's two addresses resolved the server's name and opened 587
    and 465 through their exception, and a server there offering no STARTTLS
    on 587 received an invitation and a password reset with the mail
    account's password, all in clear. So `.env.example` ships 465 with
    `ssl`, and `make validate` notes 587 (section 5). An operator who sets 587
    takes that risk. Not run: STARTTLS on 587 against a server that offers
    it, and 465 against any server. In the image, the transport Monica
    builds is implicit TLS for 465 and not for 587 (section 8). No real mail
    server was reached.~~ **Closed by decision**: see section 5, the row on
    Monica's mail. Kept on 2026-11-30: 465 ships, and 587, which some
    providers offer alone, stays a note rather than a refusal.
11. **Partly closed: the copy off the VM ran against S3, a stand-in for it,
    and never against B2.** It had run against rclone's local backend, the
    delete probe proven with wrappers that could and could not delete. On
    2026-12-02 it ran against SeaweedFS 4.56's S3 gateway with versioning on,
    with rclone 1.60.1 and age 1.1.1 as Debian 13 ships them. Under a key
    holding the scope docs/05-operations.md gives, the push and a night with
    nothing new passed, the probe's delete was refused, the read-back passed
    and the copy decrypted to its archive. A key that could delete failed the
    unit. The scope the page gave before had every upload refused, so the
    push and the page were corrected (section 8). B2's behaviour,
    `--b2-hard-delete` among it, is the gateway's, ported and read here, and
    AWS itself was not reached.
12. **Proxmox's firewall was walked, not loaded.** `validate.sh` walks the
    file over 3,869 flows with the example values, and `proxmox_firewall`
    prints byte for byte what the media VM's does, whose output
    pve-firewall 6.0.6 parsed and compiled (its AGENTS.md section 8). No
    Proxmox host was in reach.
13. ~~**`validate.sh` ran as root alone.** Its `nft -c` through an
    unprivileged user namespace or `sudo -n`, as the operator on the VM runs
    it, is the media VM's code, not run here.~~ **Closed**: in the
    stand-in house it ran as the operator, its `nft -c` as that account,
    exit 0, and against Docker's live `personal_*` networks. After the live
    run the tree's ran as `nobody`, both of its nft steps through an
    unprivileged user namespace, exit 0 (section 8). Without `nft`, it notes
    that the firewall was not read as nft reads it, and then neither ties
    the exception to the Pi's 443 to its clients, nor checks each exception
    for a source address, the forward chain for its drop of a container's
    DNAT'd connection, nor the firewall's shape, though it still reads the
    file's statements (section 3, invariant 13). `firewall.sh` still refuses
    to keep a ruleset without that drop.
14. ~~**Some checks read other files' text.** `validate.sh` reads
    `EXCLUDES=(...)` in `backup.sh` as one line, reads `package-lock.json`'s
    structure, and reads the stack files' `image:` lines with `restore.sh`'s
    own pattern, so a line the stacks take and the drill would miss, quoted
    say, fails. `firewall.sh` finds the Pi's accept in nft's listing of the
    input chain by its text. A reformatting breaks them, each failing loudly
    rather than passing. Until 2026-11-27 `validate.sh` also read
    `host-prep.sh` for Docker's `enable_icc=false`, and `firewall.sh` found
    the drop of a container's DNAT'd connection the same way.~~ **Closed by
    decision**: see section 5, the row on checks that read another file's
    text.
15. ~~**Session and ID tokens in URLs stay in the gateway's local access
    log.** Actual's sign-in ends at `/openid-cb?token=<session token>`, and
    with `ACTUAL_TOKEN_EXPIRATION=never` that token never expires.
    Ghostfolio's at `/<language>/auth/<token>`, valid 180 days. The
    gateway's Vector blanks both in its off-box copy. Its local log and that
    log's archive keep them (the gateway's AGENTS.md section 7, item 34). An
    expiry on Actual's sessions would end the household job's as well. From
    5.8.4, Wallos's sign-out hands Authentik the partner's ID token, which
    carries their name, address and groups (Authentik puts the scopes'
    claims in it unless told not to, `include_claims_in_id_token` at
    2026.8.5), as `id_token_hint` in the end-session URL. It signs no one in
    to Wallos. The off-box copy did not blank it at first: the gateway's
    pattern (`config/templates/vector/remote.yaml.tmpl`) took parameter
    names that end in `token`, and this one ends in `hint` (read, and the
    pattern run over such a line, on 2026-10-22). The gateway's change of
    the same day blanks any name holding `token` (its AGENTS.md section 5,
    the row on Vector), so the off-box copy no longer carries it. The local
    log and its archive keep it, as they keep the others.~~ **Closed by
    decision**: narrowed on 2026-11-30, when the gateway's `actual` and
    `ghostfolio` routers stopped writing access-log lines, so neither
    sign-in's token reaches its local log or the archive (the gateway's
    docs/decisions.md, its row on those routers). The rest, Wallos's ID
    token, is accepted: see section 5, the row on what the gateway's local
    log keeps.
16. ~~**Forward auth refuses every client that is not a browser.**
    linkding's browser extension and phone apps, Monica's CardDAV, CalDAV
    and API, Wallos's iCal feed, Actual's desktop app and Ghostfolio's API
    all meet Authentik's sign-in page, and no carve-out is made (the
    gateway's AGENTS.md section 7, item 32). The household job is not one of
    them: it reaches Actual over `personal_apps`.~~ **Closed by decision**:
    see the gateway's docs/decisions.md, its row on clients that are not
    browsers. None is carved out.
17. ~~**A forward-auth session lapses after about an hour**, and Actual or
    Ghostfolio left open across it stops syncing until the page is reloaded
    (the gateway's AGENTS.md section 7, item 33).~~ **Closed by decision**:
    see the gateway's docs/decisions.md, its row on forward-auth sessions.
    The hour stays.
18. ~~**Monica carries published, unpatched holes.** Stored injection in
    several fields (CVE-2024-54951, -54994, -54996, -54998 and -54999) stays
    open, for the couple alone to reach behind forward auth. Its invitation
    links never expire, whatever the mail says: the key alone opens the form
    until it is used (section 8). Its weekly gravatar lookups are dropped by
    the firewall, which upstream's code tolerates (read, not run).~~
    **Closed by decision**: see section 5, the row on Monica 4.1.2 and its
    exit plan. Kept on 2026-11-30: each hole needs one of the couple to
    write the injection, behind forward auth bound to `personal`, and an
    invitation goes to the other partner alone.
19. ~~**Partly closed: Ghostfolio's token sign-in still answers, and `make
    smoke` fails a token.** `ENABLE_FEATURE_AUTH_TOKEN` hides it, and `POST
    /api/v1/auth/anonymous` takes a security token from any account that has
    one (read at 3.72.0, unchanged at 3.101.0 but for its file's place, and
    run at 3.82.0 and 3.86.0 on 2026-10-17, at 3.90.0 on 2026-10-22, at
    3.91.0 on 2026-10-23, at 3.93.0 on 2026-10-27 and at 3.94.0 on
    2026-10-30, section 8). Accounts made through Authentik have none until
    one is made in their settings, which docs/02-install.md says never to
    do. From 2026-11-30 `smoke.sh` counts the accounts holding one in
    Ghostfolio's database and fails any, and docs/05-operations.md says how
    to clear them. Run on 3.101.0's migrated database: none of two, one of
    two once a token was given, and none again once cleared
    (docs/records.md, its record of that day). The route itself still
    answers, as upstream has no setting that closes it.~~ **Closed**: from
    2026-11-30 the gateway refuses the route itself. `ghostfolio-refused`
    answers `/api/v1/auth/anonymous` in any case, with or without a trailing
    slash and by any method, 418 from Traefik ahead of Ghostfolio's route,
    and Ghostfolio's port answers the Pi alone (docs/04-security.md). So a
    token, were one made, signs nobody in. `make smoke` still fails one. Run
    on Traefik v3.8.0 with the gateway's rendered routes (the gateway's
    docs/decisions.md, its row on the refusal).
20. ~~**The household job and Actual's owner can read both budgets.** The
    job downloads both whole, and Actual's administrator can open every
    budget on the server. End-to-end encryption would need its passwords in
    `.env` (section 5).~~ **Closed by decision**: see section 5, the row on
    end-to-end encryption, kept on 2026-11-30: the job needs both budgets
    whole, and their passwords would sit in `.env` beside its token.
21. ~~**The mirror's open ends.** Payees it makes in the partner's budget
    for copied merchants are never removed. Its grace and match periods, 14
    and 7 days, are constants in `mirror.js`. The zero-sum check counts the
    IOU accounts' history from before `HOUSEHOLD_SINCE`, which must
    therefore agree at the cut-over.
    `config/static/household/categories.txt` is a proposal. A run that waits
    five minutes for the lock and gives up, exit 75, counts as a failure to
    its timer, as does `smoke.sh`'s model check, as unverified, when the
    same wait runs out. A purchase the job splits keeps its payee, where a
    rule's split at import blanks it (cosmetic). `#theirs` added to a
    purchase already split by the ratio leaves it at the ratio until its
    lines are edited (docs/06-household.md, section 4), run against 26.9.0.
    **Run Rules** in the register's selection menu, which
    docs/06-household.md offers as the manual way to split at once, was read
    in the 26.9.0 and 26.10.0 web bundles (`run-rules`), not clicked.~~
    **Closed by decision**: see section 5, the row on the mirror's open
    ends.
22. ~~**Some ledger cases were read, not run**: a split with a third line
    added by hand, two IOU legs in one purchase, an IOU account closed or
    taken off budget, and two budgets of one name. A two-line split made by
    hand, one line into the IOU account, is now run: saved through the
    batch the interface saves a split with, not clicked, a 70/30 split was
    copied as a rule's is, with its first non-transfer line's category,
    stamped, and never split again (section 8).~~ **Closed**: each is a
    test of the household job's own from 2026-11-30, run against
    actual-server 26.11.0: a third line added by hand left one share, with
    line 1's category, and all three lines stamped. Two IOU legs in one
    purchase were copied as two shares, each naming its leg. A closed IOU
    account, and one taken off budget, were refused by name by converge,
    and by the mirror, which copied nothing: the run found the mirror wrote
    to a closed one, which it now refuses as converge does. Two budgets of
    one name were refused by name, and the job opened neither. All 56 of
    the job's tests passed (docs/records.md, its record of that day).
23. ~~**MariaDB's upgrade of its system tables was not run.**
    `MARIADB_AUTO_UPGRADE` upgrades them at the first start of a newer major
    or minor, from a server started without grants (read in its entrypoint).
    A patch is not one: 12.3.2's tree started under 12.3.3 on its tables as
    they were, the entrypoint saying no upgrade was required (section 8).~~
    **Closed**: run on 2026-11-30 with the stack's flags, a minor apart.
    12.2.2's tree, with a row written, started under the pin, 12.3.4,
    which backed its system database up into the data directory, upgraded
    the system tables alone, kept the row, and was healthy in 6 seconds.
    Its next start found no upgrade required (docs/records.md, its record
    of that day). Each such backup, 617 kB here, stays in the data
    directory, which the nightly archive leaves out, as it dumps the
    database.
24. ~~**A lost `MONICA_DB_ROOT_PASSWORD` is not scripted.** `setup.sh`
    refuses to generate one over the database. A new value set by hand
    starts the stack, and root keeps the old one until reset by hand
    (docs/05-operations.md).~~ **Closed**: from 2026-11-30 `make
    monica-root` gives root the value `.env` holds, by MariaDB's own reset,
    in a one-off of the service with no network and without its grant
    tables. Run on 12.3.4 with the stack's flags, once with a password
    holding a quote, a backslash and a dollar sign: root signed in with
    the new value and not the old, Monica's account and rows were kept, and
    root stayed bound to `localhost` (docs/records.md, its record of that
    day). Not run: the script's stop and start of Monica's units on this
    VM.
25. ~~**A restore onto a host whose `PUID` differs keeps the recorded
    owners.** It says so, and does not renumber them.~~ **Closed by
    decision**: see section 5, the row on the owners a restore keeps.
26. ~~**Actual's budget snapshots can be archived torn.** Actual rewrites a
    `file-*.blob` in place when a budget is made, reset or uploaded whole,
    never as it syncs. One rewritten while tar reads it is torn in that
    night's archive, and whole in the next.~~ **Closed**: from 2026-11-30 a
    pass tar ends with 1, a file changed as it read it, is read again a
    minute on, twice at most, and the first that saw no change is kept. Run
    on the step as `backup.sh` holds it, against a 64 MiB blob rewritten in
    place: a rewrite in the first pass was archived whole by the second, a
    minute later, and one through all three passes kept the third, with
    tar's warning for each (docs/records.md, its record of that day). Not
    run: the whole backup on this VM.
27. ~~**The remedy for an Actual that did not bootstrap was not run.**
    docs/02-install.md, section 4, removes its account database for a fresh
    first start, which was run. The removal itself, and the export and
    import of budgets made meanwhile, were not.~~ **Closed** but for the
    export and import of budgets made meanwhile: run on 2026-10-16, the
    removal as the step gave it, `.migrate` kept, left Actual answering 500
    to every account request. The step now removes `.migrate` as well, and
    Actual then bootstrapped OpenID as a first start does (section 5). Run
    against 26.10.0's own code on 2026-10-16, and on 2026-10-17 through its
    image, started by Compose from the stack's own service (section 8).
28. **The rebuild after a lost disk was not run end to end.**
    docs/01-proxmox.md, section 4, orders steps that were each run on their
    own: setup's steps one by one, a restore over a fresh tree, the push's
    fetch and decryption. With `BACKUP_OFFBOX_REMOTE` set, root's rclone
    remote is gone with the disk, and the steps there configure it again.
    The smoke test fails the copy off the VM until the first push.
29. ~~**Administrators outside `personal` are refused the couple's apps by
    design**, and the gateway's Homepage tile for Actual links to a route
    that refuses them. Its status dot still works.~~ **Closed by decision**:
    by design: see the gateway's docs/decisions.md, its row on the couple's
    apps on `chain-personal`. The tile stays, its status dot serving every
    administrator and its link the couple alone.
30. ~~**Five pins were behind on the day they were set.** `make check-tags`
    on 2026-10-09 reported actual-server 26.10.0 (with the lockstep), Wallos
    5.8.3, Ghostfolio 3.81.0, MariaDB 12.3.3 and Valkey 9.2 in another tag
    shape. None was moved that day: each is the operator's to read and decide.
    Whether this VM's timers clash with the apps VM's on the same disk was
    not checked either.~~ **Closed**: actual-server moved to 26.10.0, with
    the lockstep, on 2026-10-10, and Ghostfolio to 3.82.0, Wallos to 5.8.3
    and MariaDB to 12.3.3 the same day. Valkey's 9.2 was a release
    candidate's alias, which `check-tags.sh` no longer counts (section 5).
    The timers did clash: the backup's window, 02:30 to 02:50, overlapped
    the apps VM's, 02:40 to 03:00. It now starts at 02:00, by 02:20
    (section 5).
31. ~~**Some of `smoke.sh`'s failures were read, not driven.** Its nine runs
    planted most faults (section 8), but not Wallos's sign-in page without its
    link to Authentik, or Ghostfolio's `enableAuthOidc` missing or
    `enableAuthToken` present, where only `createUserAccount` was planted. Nor
    did they plant `VM_PERSONAL_HOST:9000` answering, an engine
    `PERSONAL_DATABASES` names that smoke does not know, linkding's accounts
    unreadable, or Monica's `/login` or `/register` answering something
    unexpected. A database or cache publishing a port was driven only as the
    backend loop cut from the file, against stubs, after review. Each reads as
    able to fail. None has been seen to.~~
    **Closed**: each was driven on 2026-11-30, its check run as `smoke.sh`
    holds it, taken from the file whole, and each failed naming its fault
    beside a control that passed. Against stand-ins answering as each app
    would: Wallos's sign-in page with no link to Authentik, and a listener
    answering 9000. Ghostfolio's `/api/v1/info` without `enableAuthOidc`,
    and with `enableAuthToken`. linkding's accounts unreadable. Monica's
    `/login` answering 500 and its `/register` 302, then `/login` writing a
    link from the Host it was asked for and `/register` 418. Against real
    containers, Docker's, whose inspect reads as Podman's for these fields:
    Ghostfolio's database publishing 5432, its cache on `personal_direct`
    as well, and an engine `PERSONAL_DATABASES` names that smoke does not
    know (docs/records.md, its record of that day).
32. ~~**`validate.sh` read the firewall's exceptions, not its shape.** It
    printed `invariants hold: networks, firewall, ...` while reading only the
    drops and accepts keyed to fixed addresses. On a scratch copy in the live
    run, each of these alone left it at no failure. The LAN's drop was
    removed, and the Pi's accept removed or widened to any LAN source. Each
    egress drop, `personal_direct`'s, `personal_ingress`'s and the internal
    networks', was removed, and an undeclared-bridge drop. SSH was accepted
    from the whole LAN, and `tcp dport 8080 accept`, or a bare accept, put in
    the input chain. The stand-in house's own `iifname "eth0" accept`
    validated clean as well. `smoke.sh` catches the egress drops at run time
    alone and says it cannot see the LAN's side, and `firewall.sh --check`
    compares with whatever the template says, so the LAN's drop and SSH's
    limit were Proxmox's alone.~~ **Closed**: `validate.sh` holds the
    firewall's shape (section 3, invariant 16). 28 crafted templates, each a
    fresh copy with one change, each failed it with its own line. On the tree
    before, 21 of the 24 that apply there had passed (section 8).
33. ~~**A container on `docker0` reached every host at home.** table inet
    personal accepted Docker's default bridge whole. In the stand-in house,
    with the table loaded, an ad hoc `docker run` opened the television's
    8080 and the Pi's 80 and 3128, where a probe on `personal_direct` opened
    none. Proxmox's firewall alone stood in its way, where section 1 holds
    every limit twice.~~ **Closed**: `docker0` is held to `personal_direct`'s
    rule, DNS to `DNS_SERVERS` and the internet, never a private address,
    and `validate.sh` holds it there (section 5). Run with `docker0`
    simulated in scratch namespaces (section 8). Not on the VM, nor the
    household build through it (item 5). The media VM's template has
    held `docker0` to DNS and the internet, never home, since 2026-10-10.
34. ~~**The firewall checks shared blind spots the apps VM's review found in
    its own.** That review walked its firewall and found a named set of
    interfaces or protocols read as one name, a container at a fixed address
    walked from another address, IPv6 below 2^32 walked as IPv4, and a second
    table and anything but TCP and UDP not walked at all. Here the shape
    check, which walks no flow, already failed every one of them but the
    second table wherever it let something past a drop or into the VM, as it
    fails `@ssh_from` widened beside a Pi merged with `ADMIN_SUBNET` and an
    exception widened to any port. But a second table in the rendered file, a
    `flush ruleset`, which Debian's own `nftables.conf` opens with, and a
    delete of another table each passed, nft listing table inet personal alone
    and no trace of the last two. The walk of Proxmox's firewall met an IN
    accept keyed on one host at home, or on a destination but the VM's own
    address, and any rule keyed on an IPv6 address, at no flow, each
    passing.~~ **Closed**: `validate.sh` reads the rendered file's statements
    and fails any but table inet personal replaced, and any table nft makes of
    it beside this one (section 3, invariant 13). The walk takes every address
    a rule names, at its edges and in its own family, as a sender and as where
    it sends (invariant 15). Run on scratch copies. Not on the VM (section 8).
    Two parts stay open. An exception of the three shapes, DNS, the Pi's 443
    or Monica's mail, keyed on a fixed address, passes from an internal
    network as from any other. Docker's internal flag, which `host-prep.sh`
    sets and `validate.sh` compares with Docker's networks, is what leaves it
    no way out. And `make firewall` loads the file without `validate.sh`, so a
    template edited to flush the ruleset is refused only where `validate.sh`
    runs: `make validate`, `setup`, `reload`, `up`, `restart` and `update`.
35. ~~**A purchase categorised after its import was never shared.** Actual
    26.9.0 runs rules only on a transaction being created or imported, never
    on a saved edit, and an Australian bank's OFX or CSV arrives
    uncategorised: a purchase given a `Shared` category or `#theirs`
    afterwards stayed whole, so it reached neither IOU account and the
    zero-sum check still agreed. The harness had imported every purchase
    with its category already set, so the path the couple would take was
    never run.~~ **Closed**: every mirror run first splits such a purchase
    as S or G would (section 5). The harness reproduced the gap against
    26.9.0 before the fix, and after it the job's splits equal the rules'
    line for line (section 8). On the VM, statements from a real bank were
    not imported.
36. ~~**A newer client's sync messages pass the job by unannounced.** From
    26.10.0 the budget engine defers a synced message for a table or column
    it does not know, as one from a newer Actual would carry, where 26.9.0
    failed the sync. The job then mirrors and checks what it knows, and the
    API's warning goes to the console the job silences (`src/log.js`). The
    web interface comes from the server, at its version, so only Actual's
    desktop app, newer than the server, could send one. Read in
    `@actual-app/core` at 26.10.0 (`sync/index.ts`, `apply`), not run.~~
    **Closed by decision**: see section 5, the row on the sync messages the
    job lets pass.
37. **Why one run of the household harness was cancelled whole was not
    found.** In the verification of 2026-10-16, one run of six drained its
    event loop about a second into `before()`, inside `startServer()`'s wait
    for `/health`, with a request that never settled. The fourteen runs
    that followed, its sceptics' among them, and some thousands of health
    requests made as that wait makes them never did it again. The
    harness now aborts each request of that wait after ten seconds, and
    removes its server whatever `before()` or the API's shutdown did
    (section 5). A request deaf to its abort still cancels the suite, the
    server removed, and a shutdown that never settles leaves the test
    process running on the API's own handles until it is killed, the server
    removed after a minute (section 8). Eleven whole runs against the
    server's image on 2026-10-17 did not do it again either.
38. **Up's feed was not run against Up.** Its stand-in serves what Up's
    published API and tim-smart's sync describe. Round-ups are transactions of
    their own, named "Round Up", each a transfer to the saver. Cashback sits
    inside the purchase it paid back, and a payment's reference in its
    `message`. Where the app makes a token, under Data sharing, is from search
    results. The first real month, and a week of dry runs beside the
    statements imported by hand (docs/plans/bank-feeds.md, section 12), settle
    each. Meanwhile the balance check notes any account where the stand-in was
    wrong.

39. ~~**openGym was read, not run.**~~ **Mostly closed on 2026-11-06.**
    Until then neither image could be pulled here, GHCR's blobs coming from
    a host this test host's proxy refused. On 2026-11-06 GHCR served both,
    and 1.4.3 then 1.4.4 ran under `stacks/gym.yaml` itself (section 8):
    nginx-unprivileged and the server as `PUID` on read-only roots, the
    server on an internal network with no way out, a passkey made and
    signed in with in Chromium, and a profile's data carried across the
    upgrade. Still not run: the passkey ceremony behind the gateway, on
    `gym.${DOMAIN}` with Authentik in front, `recover.js` through
    `docker exec`, the backup and restore of `CONFIG_ROOT/opengym`, and the
    two containers' memory. `make smoke`'s checks of openGym ran against
    canned answers (section 8).
40. ~~**The architecture review's findings are open** (the gateway's
    docs/architecture-review.md, 2026-11-06). Those that reach this VM: its
    operating system is outside the repository, with no unattended security
    updates and no SSH policy but the firewall's (F2). Nothing runs
    `validate.sh` or `smoke.sh` on a pull request (F3). Images are pinned by
    tag, not digest, and Wallos and the household job are built here at deploy
    (F4). There is no whole-VM backup (F5). This file mixes current state with
    its history (F7). Wallos's patch is re-read by hand at each release (F8),
    and the bank feeds' tokens, like every secret here, reach their containers
    through the environment (F11). Its section 5 is the path. Each closes as
    its remedy lands.~~ **Worked on 2026-11-06, but for what is the
    operator's**: the gateway's docs/architecture-review.md, section 8, gives
    each finding's resolution. Left: `BACKUP_OFFBOX_REMOTE` (F1),
    `ADMIN_SSH_KEYS` in `.env` before the next host step (F2), storage off the
    SSD for the whole-VM backup (F5), and Wallos's request upstream (F8). The
    bank feeds' tokens stay in the environment, as Actual and the household
    job read them nowhere else (docs/secrets.md, F11).
41. **The stack has not run whole under Podman** (2026-11-27). What it
    rests on was run on Podman 5.4.2 in a Debian 13 test host, rootless as
    here (the estate's docs/podman.md): Quadlet's units in the account's
    session and their wait for health, a published port held by the
    account's relay, the account's egress held by its UID, rules inside its
    namespace beside netavark's, the owners `tools/from-docker.sh` gives
    Monica's, linkding's and Actual's trees, and the household job's tests
    (section 8). Not run here: the stack's own services on their units, the
    namespace's table applied by each unit as its container starts,
    `smoke.sh`'s probes against them, and the household job's image built
    by the account. On 2026-11-28 the whole install ran there, `setup.sh`
    step by step on the VM's addressing with the Pi on its LAN, after the
    apps VM's run had fixed the tools both share (apps/docs/gaps.md, item
    30): all eleven services healthy on their units in the account's
    session, the namespace's table letting Ghostfolio's database answer
    `personal_folio` and refusing it every other network, each published
    port the account's own relay, a backup and its drill, and `make smoke`,
    35 checks passing. It found two faults, since fixed: a tmpfs Podman
    filled from the image, where Docker's starts empty, so OpenGym's nginx
    could not write its configuration, and OpenGym's web container asking
    Docker's own resolver for its server by name. Not run here: the
    household job's image built by the account, whose `npm ci` wants the
    internet, the single sign-on and egress checks, which want the gateway
    and the internet, and the first accounts, which a person makes in a
    browser. `make setup` then `make smoke` on the VM is the proof, and
    AGENTS.md section 1 keeps its item open until then.

42. **2Up was not run against Up** (2026-12-01). The joint feed reads 2Up
    with one partner's token and tells each partner's contribution by the
    account it came from, as that 2Up transaction's `transferAccount`. Up's
    published API marks 2Up `ownershipType` `JOINT` and lists it for both
    customers. Whether it names the other partner's own account there, read
    with one partner's token, is the stand-in's assumption
    (`tools/household/test/setup.test.mjs`), not read from Up. Should Up
    leave it out, that partner's contributions arrive uncategorised under
    Up's description, the balance check still agreeing, and the fix is to
    tell them by the `performingCustomer` Up names instead. The first real
    month settles it (docs/06-household.md, section 12).
43. **The job's own account was made in a database Actual had open**
    (2026-12-01). The identity step writes `account.sqlite` while Actual
    runs, as the stack's account, through SQLite's own locking, and Actual
    reads sessions and access from the database at every request
    (`validate-user.ts`, `user-service.ts` at 26.11.0). Run against
    actual-server 26.11.0 in this container, by the household tests and by
    `household.sh identity` as root against a database the stack's account
    owned. Not run on the VM's own Podman, whose `make household` is the
    proof.
44. **Upstream has numbered no Inbox Zero image since 2.30.0** (2026-12-01).
    Its registry holds `latest` and a tag per commit after 2026-05-18, and
    `latest` of 2026-12-01 carries 334 migrations to 2.30.0's 213. The
    estate pins releases, so 2.30.0 it is, six and a half months behind,
    and `make check-tags` calls it current while nothing numbered is newer.
    A numbered release closes it: move the Dockerfile's upstream stage and
    the stack's tag together, then `make build`, whose checks and tests read
    the new release (section 5).
45. **Inbox Zero was not run against Google** (2026-12-01). Its image, its
    213 migrations, the bridge with the real Upstash client, the relay's
    signed assertion, pull, delivery and acknowledgement, and the scheduled
    calls ran here against Valkey, Postgres and a stand-in for Google's
    token endpoint and Pub/Sub, under a test CA (section 8). Not run: a
    Google sign-in, the list of allowed addresses refusing another, a
    mailbox's watch with Gmail, a real notification, and a mail read by a
    model. The first mailbox linked on the VM is the proof, and `make smoke`
    then fails a lapsed watch or a relay whose pulls Google stops answering.
46. **Inbox Zero writes its webhook's verification token to its log**
    (2026-12-01). The token rides in the webhook's URL, as Pub/Sub's push
    would send it, and Inbox Zero logs that URL with each notification
    (`app/api/google/webhook` at 2.30.0), so the journal holds it. It lets
    its holder post a notification, which makes Inbox Zero read the mailbox
    again and nothing more, on `personal_inbox` alone, as the gateway
    refuses the path. The journal is root's and `adm`'s. A token passed
    another way needs a change upstream.
