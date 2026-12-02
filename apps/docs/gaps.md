# 7. Known gaps

Moved from AGENTS.md on 2026-11-06, unchanged, so that the briefing can be
read whole before any change. An item keeps its number, so a reference such
as "section 7, item 17" reads here. A gap closes here, struck through, with
what closed it. A new one takes the next number. Section numbers are the
briefing's: section 5 docs/decisions.md, section 7 docs/gaps.md and section
8 docs/records.md. The rest are AGENTS.md's.

1. ~~**IT-Tools' visual subnet calculator is blocked.** It loads a page of
   its own in a frame and sends no CSP `frame-ancestors`, and the gateway's
   `security-headers` sends `X-Frame-Options: DENY` on every route
   (`frameDeny`). BentoPDF frames its PDF viewer too, but sends
   `frame-ancestors 'self'`, which browsers honour over the header. The
   headers were measured through Traefik v3.7.14 with the gateway's
   `security-headers` copied in front of both apps. No browser was tried. A
   `SAMEORIGIN` variant of the gateway's headers for these routes would
   restore it: the gateway's decision, recorded there as its section 7, item
   36.~~ **Closed**: from 2026-11-30 the gateway routes IT-Tools on
   `chain-household-sameorigin`, whose headers send `X-Frame-Options:
   SAMEORIGIN`, so the frame of its own is allowed (the gateway's
   docs/decisions.md, its row on IT-Tools' frames). Measured through Traefik
   v3.8.0 on the gateway's rendered routes. No browser was tried.
2. **BentoPDF's Office conversions likely fail in Safari.** Word, Excel,
   PowerPoint and ODF to PDF run LibreOffice in the browser, which needs
   cross-origin isolation. BentoPDF asks for it with
   `Cross-Origin-Embedder-Policy: credentialless`, which Traefik passes
   through and Safari is reported not to support. Every other tool works
   without it. Not tried on an iPhone: `window.crossOriginIsolated` there
   says.
3. ~~**Browsers fetch from third parties for IT-Tools and some of SearXNG's
   results**: IT-Tools' address lookups from ipinfo.io and ipify, its
   translator's, background remover's and formula OCR's models from
   `huggingface.co`, and its currency rates from the dataset's Cloudflare
   copy, each when used. None from jsDelivr, from 2026-11-03: BentoPDF's
   engines and its Noto fonts come from the image built here, and IT-Tools'
   OCR languages from this VM, English and Simplified Chinese alone, and My
   IP's country data from its own image (section 5). From 2026-11-05
   BentoPDF asks no outside host at all, its policy admitting none, and
   IT-Tools' Short URL expander, which sent each URL through the public CORS
   proxy `cors.outils-libre.org`, is hidden. The files themselves never
   leave the browser, and the VM fetches none of it. AdGuard blocking any of
   these hosts breaks the matching feature (docs/03-services.md). BentoPDF's
   signature tools fetch a certificate's issuers, and its timestamp tool
   asks a timestamping authority, through a CORS proxy, and the image is
   built with none: upstream's worker serves bentopdf.com alone, since
   2.8.9. So here a signature whose chain must be fetched fails, as does
   every timestamp, the page's own Content-Security-Policy refusing the
   direct request. Read in the code at 2.8.8, 2.8.10, 2.8.11 and 2.8.12, not
   run in a browser. Until 2026-10-22 these docs said both were reached.
   BentoPDF's first Office conversion downloads some 77 MB through the Pi,
   cached a year after. SearXNG fetches every thumbnail itself, but a map a
   member opens loads its tiles from `tile.openstreetmap.org`, sent the
   search page's origin. A video or track a member opens plays from its
   provider's site, and a Music results page fetches its Wikimedia Commons
   audio as it shows. This was read in the pinned image's templates and
   scripts, not seen in a browser.~~ **Closed by decision**: see section 5,
   the row on what browsers fetch from third parties.
4. ~~**SearXNG's one-click OpenSearch add and the address bar's suggestions
   fail behind forward auth.** Firefox fetches an OpenSearch description and
   suggestions without the page's cookies, so the outpost answers each with
   its sign-in. The engine is added by hand as
   `https://search.${DOMAIN}/search?q=%s` (docs/02-install.md). In-page
   suggestions would work, and are off (section 5). Exempting the paths is
   refused by the gateway, which forbids path-split exemptions. Read in
   Firefox's source and a forum report, not run.~~ **Closed by decision**:
   see the gateway's docs/decisions.md, its row on clients that are not
   browsers. None is carved out.
5. ~~**The search engines see the home's address.** Household queries are
   pooled, but a household is small, and the engines can link them to it.
   Section 5 records the ways to hide it, none taken.~~ **Closed by
   decision**: see section 5, the row on no VPN for SearXNG, kept on
   2026-11-30.
6. ~~**A search typed with no session may still be logged once**, on the
   gateway's `authentik-outpost` router, which takes the sign-in redirect
   with the original URL in `rd=`, and whether Authentik's outpost logs the
   forwarded URI at its log level was not verified (the gateway's AGENTS.md
   section 7). The `searxng` router itself writes no line.~~ **Closed by
   decision**: read at Authentik 2026.8.7 on 2026-11-30, the outpost carries
   the URL asked for, its query whole, in `rd` and again in the OAuth state
   it sends to `auth.${DOMAIN}` (`redirect_to_start` and `auth_start` in
   `src/outpost/proxy/application/handlers/mod.rs`). From that day the
   gateway's off-box copy blanks `rd` as it blanks `state`, run through
   Vector 0.62.0. The local log and its archive keep both, as they keep
   every query, for CrowdSec: see the gateway's docs/decisions.md, its row
   on SearXNG's router.
7. ~~**CyberChef 11.5.0's own image was not run here.** GHCR's blob host
   refused the pull, so every run used its base,
   `nginxinc/nginx-unprivileged@sha256:9b87ad3dd9f431c733f19dfb278c7eb3dba9dca381942c79818bb42f1a566a83`,
   whose nine layers are the image's first nine, with the stack's flags:
   healthy, as 101, read-only. In the stand-in house a local tag of that
   base served one stand-in page in its place. The site itself is first
   served by `make smoke` on the VM.~~
   **Closed**: on 2026-11-21 11.6.0's own image pulled from GHCR and served
   its page, 200, under the stack's read-only root and dropped
   capabilities, nginx 1.30.7 (docs/records.md, its record of that day).
8. **The three nginx images ran only without their IPv6 listens.** This
   test kernel has no IPv6, so BentoPDF, IT-Tools and PrivateBin ran on
   test-only copies of their nginx configurations without `listen
   [::]:8080`, never committed, in the stand-in house as before it. On the
   VM, which keeps IPv6 (section 3, item 14), their own configurations are
   first run there.
9. ~~**ConvertX loses every other file of a batch of documents.** With
   `MAX_CONVERT_PROCESS` at 2, two LibreOffice conversions run at once on
   the one profile `UserInstallation` names, and one of each pair fails:
   six `.docx` files to PDF in one job gave three PDFs, ConvertX logging
   `Command failed: soffice` for the other three. At 1, six of six
   (section 8). `MAX_CONVERT_PROCESS: "1"` in `stacks/extras.yaml` closes
   it, at the cost of every job's files running one at a time.~~
   **Closed**: `MAX_CONVERT_PROCESS` is 1, and as each job keeps its own
   count, so that two jobs can still overlap, every `soffice` runs through
   `config/static/convertx/soffice`, which waits on a lock for the one
   before it (section 5). In the pinned image, five conversions started at
   once lost two documents without it and none with it (section 8). What
   the lock costs is item 23.
10. ~~**ConvertX's first account goes to whoever opens it first**, and
    changedetection.io asks for no password until one is set in its
    Settings. Behind forward auth that is a household member, but any of
    them. `make smoke` fails until ConvertX's account exists, and nothing
    checks changedetection.io's password.~~ **Closed**: from 2026-11-30
    `make smoke` fails changedetection.io as well until its password is set,
    asking its `/` as a visitor with no session, which must be sent to
    `/login`. Run on the pinned 0.70.4: 200 and a failure on a fresh
    datastore, then a redirect to `/login?redirect=/` and a pass once a
    password was set. That whoever opens either first claims it is accepted
    by decision, the owner setting each as it comes up (docs/decisions.md,
    the row on ConvertX's first account).
11. ~~**changedetection.io starts with two watches of its own** on a fresh
    datastore, `news.ycombinator.com` and `changedetection.io`'s
    `CHANGELOG.txt`, and no setting turns that off. They fetch until
    deleted (docs/02-install.md).~~ **Closed**: the image built here starts
    `include_default_watches` false, which upstream sets only for a URL given
    with `-u`, so a fresh datastore has none. Its build fails if that line
    moves (`images/changedetection`, 2026-11-06). A datastore made before
    keeps what it has.
12. ~~**`make check-tags` does not report the smoke test's probe image**,
    `docker.io/library/alpine:3.24.2`, pinned in `scripts/smoke.sh` and in no
    stack file. Its pin moves by hand.~~ **Closed**: `check-tags.sh` reads
    the probe's pin from `scripts/smoke.sh`'s `PROBE=` line and reports it as
    it reports a stack image. With that line gone it reports `${PROBE}` as
    not checked, and counts it, rather than leave the probe out unseen
    (section 8). The pin still moves in `scripts/smoke.sh`.
13. ~~**A first `make setup` ends with the smoke test failing on "no backup
    in BACKUP_DEST"**, as `setup.sh` has no backup step and the first timed
    backup runs that night. `make backup`, then `./scripts/setup.sh --from
    smoke` (docs/02-install.md).~~ **Closed**: `setup.sh` has a `backup`
    step between `schedule` and `smoke`, run as root and not by `--reload`,
    which makes the first archive (docs/02-install.md, section 3).
14. ~~**One failed push alerts at once.** The gateway's `alert.sh` holds a
    failed push until the second night, so a network blip says nothing.
    This one reports the first. The next night's push sends what it left,
    as each run sends every archive since the newest pushed (section 5).~~
    **Closed**: on 2026-11-30 `alert.sh` holds a failed push until its
    second night, as the gateway's does, and the push's success clears the
    count. Run against a stand-in for `ALERT_URL`: nothing on the first
    failure, an alert on the second (docs/records.md, its record of that
    day). The media and personal VMs hold theirs the same way.
15. ~~**A restore brings back neither `.env` nor `config/static`.** The
    first is recovered by hand from `env.age` on a rebuilt VM
    (docs/01-proxmox.md, section 4). The second is left beside the
    checkout's as `.bak` (section 5).~~ **Closed by decision**: see section
    5, the row on a restore and `config/static`. Kept on 2026-11-30: `.env`
    is recovered from `env.age` by hand, since a restore that wrote it would
    need the private key on the VM.
16. ~~**`OWNERS` records the top-level trees alone.** A file deeper in a tree
    owned by someone else is given to `PUID:PGID` by the restore without a
    word. `make smoke` names one in a live tree.~~ **Closed**: from
    2026-11-30 the drill, and so the restore, holds every entry `config.tar`
    records to the account `OWNERS` names, and fails any other's by name,
    ten at most and a count of the rest. Run, the check as `restore.sh`
    holds it, on archives made as `backup.sh` makes them: a tree all the
    account's passed, and a file of root's deep in a tree, one with root's
    group, twelve of another account's and a tree of root's each failed
    (docs/records.md, its record of that day).
17. **Partly closed: nothing ran on a Debian 13 VM or on a Proxmox host.**
    The stand-in house ran the stack on Ubuntu 24.04 with no systemd
    (section 8). There as before it, `systemctl` and `modprobe` were
    stand-ins, kernel IPv6 was faked under `/proc/sys/net`, `host-prep.sh`
    wrote `daemon.json` into a scratch `/etc/docker` and Docker's restart was
    a stand-in, so the running daemon had `dns` and `userland-proxy` false
    alone, and `live-restore` and the log options were never in force.
    `systemd-analyze verify` read the units. The timers never fired, and
    `nftables.service` at boot, `br_netfilter` from `modules-load.d` and
    `OnFailure=` were not exercised. Proxmox's firewall file was walked by
    `validate.sh` alone, and stood in for in the house by one rule, the VM's
    drop at the Pi's 80: unlike media's, it was never run through
    pve-firewall's own parser and simulator, though its renderer prints
    media's file but for one comment. Since then systemd as PID 1 has run
    it: on 2026-11-28 the whole install ran in a Debian 13 test host under
    systemd 257 (item 30), and on 2026-11-30 the health timer fired there
    on its own, five minutes after start, and a failed drill reached
    `alert.sh` through `OnFailure=`, which alerted a stand-in for
    `ALERT_URL` with the unit and its result (docs/records.md, its record
    of that day). Still not run: a calendar timer at its time,
    `nftables.service` loading the file at a boot, Proxmox's firewall file
    through pve-firewall, and a VM on a Proxmox host.
18. ~~**table inet apps was never loaded beside a Docker carrying real
    traffic.** Its whole was loaded in scratch network namespaces, and its
    forward chain as a scoped copy on scratch bridges, since loading it on
    the shared test host would have cut off other work there (section 8).~~
    **Closed**: in the stand-in house it was loaded on the test host itself,
    by `firewall.sh`, beside Docker 29.8.2 running the whole stack, and kept
    through a restart of `dockerd`. The Pi, a television, an admin machine
    and probes on both networks met it as section 8 records. The table
    loaded there had one line more than the template renders, an accept of
    the host's own uplink ahead of the input chain's others, and `LAN_IF`
    was a veth, not a VirtIO NIC.
19. **Partly closed: the off-box push ran against S3, a stand-in for it, and
    never against B2.** It had run against a local rclone remote, with
    wrappers standing in for a key that cannot delete and for an upload that
    lies. On 2026-12-02 it ran against SeaweedFS 4.56's S3 gateway with
    versioning on, with rclone 1.60.1 and age 1.1.1 as Debian 13 ships them.
    Under a key holding the scope docs/01-proxmox.md, section 4, gives, the
    first push, a catch-up and a night with nothing new each passed, the
    probe's delete was refused, the read-back passed and each copy decrypted
    to its archive. A key that could delete failed the unit. The scope the
    page gave before had every upload refused, so the push and the page were
    corrected (section 8). Not tried: B2, and AWS itself, whose IAM SeaweedFS
    stands in for.
20. ~~**A watch on any port but 80 or 443, or on an address at home,
    fails**, by the firewall's design (section 5), and changedetection.io
    fetches without a browser, so a page that needs JavaScript shows
    nothing.~~ **Closed by decision**: see section 5, the row on direct
    egress being the web alone, kept on 2026-11-30.
21. ~~**ConvertX keeps a day's uploads and results on the VM's one disk**,
    outside every archive, so a large video conversion can fill it, and a
    restore brings back the last day's jobs without their files.~~ **Closed
    by decision**: see section 5, the row on ConvertX's day of jobs.
22. ~~**SearXNG logs two harmless warnings**: at start, that
    `/etc/searxng/limiter.toml` is missing, which it does not read with the
    limiter off, and, for a request without forwarding headers, such as its
    healthcheck, that neither `X-Forwarded-For` nor `X-Real-IP` is set.~~
    **Closed**: on 2026-11-30 an empty `limiter.toml` is mounted beside
    `settings.yml`, and the healthcheck sends `X-Real-IP` from 127.0.0.1,
    which SearXNG trusts by default. Run with the stack's flags, the
    healthcheck first: neither line was logged (docs/records.md, its
    record of that day).
23. ~~**A LibreOffice conversion that never ends holds every later one.**
    ConvertX runs `soffice` with no time limit
    (`src/converters/libreoffice.ts` at v0.20.0), and the lock that takes
    conversions in turn (section 5) is held until it exits, so every
    document conversion after it waits, where before the lock each would
    have failed at once. `../tools/stack.sh . restart convertx` ends it. Read in
    the code, not run.~~
    **Closed**: on 2026-11-30 `config/static/convertx/soffice` runs it
    under GNU timeout, 15 minutes, then a kill a minute on. Run in
    v0.20.0's image with the stack's account and read-only root: a
    conversion went through, a hung `soffice` ended with its children
    at the limit, and the conversion queued behind it then ran
    (docs/records.md, its record of that day).
24. ~~**The router's public address is public here.** The firewall's private
    set and Proxmox's listed internet both take the router's WAN address for
    the internet, so a URL naming it, through SearXNG's image proxy or a
    watch, reaches the router from inside. What refuses the VM there is the
    router's admin interface answering `ADMIN_SUBNET` alone (the gateway's
    docs/05-router.md, section 11), assumed of the router whatever address
    it is asked at, not tried on one. Resolving the address into the
    firewall was weighed and not taken: it changes, and the rule would sit
    on a stale address between a change and the next render.~~ **Closed by
    decision**: see section 5, the row on the router's WAN address.
25. **`smoke.sh`'s IPv6 check has never been run.** The test kernel had no
    IPv6, in the stand-in house as before it, so only the branch for an
    interface with no IPv6 address ran.
    The ping of `ff02::1` that runs on the VM, and both its failures, `ping`
    missing and a LAN host answering, were read, not run. On 2026-10-16 the
    script's side of them ran against stand-ins for `ip` and `ping`
    (section 8), and a `LAN_IF` that does not exist fails from that day.
    Until the input chain accepted echo replies on `LAN_IF` (section 5), it
    could not have failed on a VM with table inet apps loaded.
    docs/01-proxmox.md, section 6, step 5 has an install see it fail once.
26. ~~**changedetection.io does not check an HTTPS page's certificate.** At
    0.70.2, as at 0.60.7 to 0.60.10, every fetch passes `verify=False`
    (`content_fetchers/requests.py`, lines 104 and 124 at 0.70.2), and no
    setting changes it. Anyone on the path between the VM and a watched site,
    or anything that answers for the site's name, can serve any certificate,
    and what it serves is recorded as a change and sent in notifications as
    the site's. In the stand-in house its two default watches resolved to the
    stand-in's echo, which served a certificate from a test CA the container
    does not trust, and both fetched with no error (section 8). Upstream
    behaviour at the pin. What holds whatever answers is the firewall, which
    keeps every such fetch off the addresses at home.~~ **Closed**: the image
    built here passes `verify=True` in both places, so a page whose
    certificate fails is refused, saying why, and nothing it served is
    recorded or sent. Its build fails if `verify=False` appears anywhere else
    or the two lines move (`images/changedetection`, 2026-11-06). A
    self-signed stand-in was refused, and one under a CA the fetcher trusted
    fetched (docs/decisions.md).
27. ~~**`validate.sh` catches a firewall file deleting netavark's table, and
    no other.** It parses each file in an empty network namespace, so a
    delete of a table missing there fails, and loads it in another beside a
    stand-in for netavark's, failing a file that leaves any table there but
    its own, or netavark's changed. Under Docker the stand-ins were for the
    five tables Docker 29 keeps through iptables-nft. A table of another
    name made and then deleted in the file, `table inet f2b-table` then
    `delete table inet f2b-table`, leaves the namespace as it found it and
    passes, though on the VM it would delete fail2ban's table (section 8).
    The templates have none. A change that adds one is read, not walked.~~
    **Closed**: on 2026-11-30 each file's own text is held to its table
    too, through `named_tables` in `../tools/nftwalk.py`: a table it names
    beside its own fails, and so does a flush of the whole ruleset. A copy
    of the template given `table inet f2b-table` then `delete table inet
    f2b-table` failed (docs/records.md, its record of that day). The
    personal VM's check holds the same.
28. ~~**The architecture review's findings are open** (the gateway's
    docs/architecture-review.md, 2026-11-06). Those that reach this VM: its
    operating system is outside the repository, with no unattended security
    updates and no SSH policy but the firewall's (F2). Nothing runs
    `validate.sh` or `smoke.sh` on a pull request (F3). Images are pinned by
    tag, not digest, and four are rebuilt here at deploy, BentoPDF's alone
    taking minutes and 1.39 GB (F4). There is no whole-VM backup (F5). This
    file mixes current state with its history (F7). The four local images'
    patches are re-read by hand at each release (F8). changedetection.io's
    unchecked certificates (item 26) are F12 there. Its section 5 is the path.
    Each closes as its remedy lands.~~ **Worked on 2026-11-06, but for what is
    the owner's**: the gateway's docs/architecture-review.md, section 8, gives
    each finding's resolution. changedetection.io's certificates and default
    watches, items 11 and 26, are closed (F12). Left: `BACKUP_OFFBOX_REMOTE`
    (F1), `ADMIN_SSH_KEYS` in `.env` before the next host step (F2), storage
    off the SSD for the whole-VM backup (F5), and the requests that would
    retire the four images' patches (F8).
29. ~~**PrivateBin's PHP and IT-Tools' nginx are behind**
    (../docs/security-audit-2026-11-21.md, findings 4 and 5). PrivateBin
    2.1.1's image runs PHP 8.5.12, whose 8.5.13 fixes four CRITICAL
    advisories, and IT-Tools 2026.10.25's runs nginx 1.30.5, whose 1.30.6
    and 1.30.7 fix nine, six of them CRITICAL. None is reached as each runs
    here: PrivateBin starts no PHP session, keeps no FastCGI connection and
    names no time zone, and IT-Tools' nginx has none of the TLS, HTTP/2,
    HTTP/3, mail proxy, resolver, SSI, `alias` or `map` those advisories
    need. Both sit behind `chain-household`. Upstream's nightly PrivateBin,
    `latest`, already runs PHP 8.5.13, and its `2.1.1` tag moves once its
    maintainers tag that rebuild, which Renovate's Monday digest group then
    proposes. IT-Tools' next release brings its nginx. The page gives the
    options for either sooner.~~ **Closed for IT-Tools on 2026-11-23**:
    2026.11.22 runs nginx 1.31.9 (docs/decisions.md, its row). **Closed for
    PrivateBin on 2026-11-27**: upstream tagged its rebuild on PHP 8.5.13,
    `2.1.1-alpine3.24-php8.5.13`, which `2.1.1` names and the pin took
    (docs/decisions.md, its row).
30. **The stack has not run whole under Podman** (2026-11-27). What it
    rests on was run on Podman 5.4.2 in a Debian 13 test host, rootless as
    here (the estate's docs/podman.md): Quadlet's units in the account's
    session and their wait for health, a published port held by the
    account's relay, the account's egress held by its UID, and rules inside
    its namespace beside netavark's. On 2026-11-28 the whole install ran
    there, `setup.sh` step by step on the VM's addressing with the Pi on its
    LAN: the account and its units, the namespace's table applied by each
    unit as its container starts, ChangeDetection, CyberChef and SearXNG
    healthy, each published port answering the Pi and no other LAN host, a
    backup and its drill, and `make smoke`, 27 checks passing. It found
    three faults, since fixed: `tools/stack.sh` and `tools/images.sh` lost
    PUID through sudo, a build's copy was handed to the account by a bare
    UID, which chown refuses, and the units sat behind a wait for
    `network-online.target`, which nothing on a netinst VM asks for. Not
    run here: BentoPDF, IT-Tools and PrivateBin, whose nginx stops at start
    without IPv6, which the test kernel lacks, and `smoke.sh`'s egress
    probes, which want the internet. `make setup` then `make smoke` on the
    VM is the proof.
