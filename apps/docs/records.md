# What was run, and what it showed

Moved here from AGENTS.md, section 8, on 2026-11-06, verbatim, when the five
repositories became one; AGENTS.md's references to section 8 read here. A
commit hash quoted below is the old repository's: the estate's
docs/history/apps-commit-map.txt gives its hash here. New records go at the
end.

A stand-in for the house was built around a test host playing the VM. Its
`LAN_IF` was `lan0`, a veth holding `VM_APPS_HOST` and joined to a switch in
a network namespace of its own, and on the switch, each in a namespace of
its own, were the Pi, a television, an admin machine inside `ADMIN_SUBNET`
and a router. The Pi answered DNS, every name under `DOMAIN` with its own
address and any other with one in the stand-in internet; on 443, with a
certificate from a test CA, a mock Authentik and a stand-in for Traefik
routing each name to the gateway's target on this VM; 200 on 80; and 403
on 3128, as its Squid refuses the house. Beyond the router, which
masqueraded nothing, the stand-in internet held resolvers at 1.1.1.1,
8.8.8.8 and 8.8.4.4, an echo at 1.1.1.4 on 80, 8080 and 443, and an SMTP
server at 1.1.1.5. Only `172.27.0.0/16` was routed into the house; the
host's own traffic left by its own uplink. The stack ran from a copy of this
repository at `/opt/apps`, with a filled `.env` (`LAN_IF=lan0`,
`DNS_SERVERS` the Pi, every profile on) and test-only changes, none
committed. The stand-in's override for trusting its CA was empty here, as
nothing on this VM signs in to Authentik; instead a Compose override put a
local tag of CyberChef's base, serving one stand-in page, in place of its
GHCR image, and gave BentoPDF, IT-Tools and PrivateBin their nginx
configurations without `listen [::]:8080` (section 7, items 7 and 8). And
the template gained `iifname "eth0" accept` as the input chain's first rule,
so that the host's own uplink, which carried other work, stayed open
whatever the table did. The host was Ubuntu 24.04, not Debian 13, with
Docker 29.8.2 and Compose 5.6.0 and no systemd: `systemctl` and `modprobe`
were logging stand-ins; the operator's steps ran as uid 1500 in the
`docker` group, and root's by hand, as `sudo` would run them; and
`host-prep.sh`, `schedule.sh` and the real restore ran in a private mount
namespace with a scratch `/etc/docker` and `/etc/systemd/system` and a fake
`/proc/sys/net/ipv6`, as the kernel has none. The running daemon was given
`dns` and `userland-proxy` false by the harness alone (section 7, item 17).

- `validate.sh`, as the operator, on the filled `.env`: exit 0, 13 OK lines
  and two notes, the off-box remote empty and no ShellCheck. With the
  override named in `COMPOSE_FILE`, it failed on exactly the override's own
  five lines: CyberChef's local tag and the four test mounts.
- `setup.sh`, step by step, as an operator runs it: the preflight made
  `.env` and stopped, refused while `lan0` did not exist, and passed once it
  did; `env` generated both secrets, 64 hex characters each with `.env`
  still 0600, and said on a second run that every secret was set.
  `host-prep.sh` refused the real kernel, which has no IPv6; in the
  namespace it made `apps` at 2000, the trees 0750, the module and sysctl
  files, and both networks on their bridges with icc off, `172.27.1.0/24`
  and `172.27.2.0/24`, Docker addressing from `.128/25`; a second run
  changed nothing. `firewall.sh` answered `no` reverted; answered `keep` it
  persisted the table to `/etc/nftables.conf`, keeping `.pre-apps`, with its
  drop-in, and `--check` then had nothing to do. The `stack` step brought
  all seven up healthy in about 10 seconds and printed the ConvertX
  reminder. `schedule.sh` wrote three services and three timers, which
  `systemd-analyze verify` passed.
- Each container as it ran: 977:977, 101:101 or 2000:2000; `ReadonlyRootfs`
  true and `touch /` refused; `CapEff` and `CapBnd` zero, nothing added, and
  `no-new-privileges` set; every port on 192.168.0.21; SearXNG and
  changedetection.io on `apps_direct`, the other five on `apps_ingress`.
- From the Pi, all seven published ports answered, 200, and 302 for
  ConvertX; from the television and from the admin machine, inside
  `ADMIN_SUBNET`, all seven timed out, and the counter "nothing else from
  the LAN reaches a container" went from 0 to 70. At the VM's 22 the Pi and
  the admin machine were accepted, finding no sshd, and the television was
  dropped; 9999 was dropped for all three.
- `apps_direct`, probed with `alpine:3.24.2` and `--cap-drop ALL`: HTTP and
  HTTPS to the echo answered with the VM's address; TCP 80 and 443 and UDP
  443 opened; names resolved through Docker's resolver, `example.org` to the
  echo and the stand-in's `search.` name to the Pi, and the Pi's 53 opened
  over UDP and TCP. Refused: the echo's 8080 and
  22, UDP 5353, SMTP's 25, 465 and 587, 1.1.1.1's 53 and DNS straight to
  1.1.1.1 and 8.8.8.8, and every LAN address tried, the Pi's 80, 443, 3128
  and 22, the television's 80, 443, 22 and UDP 53, the router's 80, 443 and
  UDP 53, the admin machine's 443, and the VM's own 22 and the bridges'
  gateways. Each refused target answered the television or the VM over
  `lan0` as its control, and the listeners heard nothing but the UDP 443
  allowed.
- `apps_ingress` reached nothing: the internet on no port, DNS neither
  through Docker nor straight to the Pi, 1.1.1.1 or 8.8.8.8, and no LAN
  address or port above. `smoke.sh` agreed.
- No container reached another: from each network, a probe was refused all
  seven container addresses and all seven published ports through
  192.168.0.21. Each of the four lateral drops counted, and the
  undeclared-bridge drops counted nothing.
- SearXNG: `/healthz` answered from the Pi and through its stand-in for
  Traefik. A search from the television through the Pi rendered the results
  page in 3.0 seconds with "No results", every engine having failed TLS
  against the stand-in internet. `/config` showed the limiter and public
  mode off, autocomplete empty, 81 engines and neither onion engine; plain
  `curl` got 200, not 429; `opensearch.xml` named the stand-in's search
  address. `smoke.sh` showed by HMAC over a nonce that it signs with
  `.env`'s key.
- BentoPDF and IT-Tools answered through the Pi with their headers, COOP
  `same-origin`, COEP `credentialless`, `X-Frame-Options: SAMEORIGIN` and
  `frame-ancestors 'self'` for the first, COOP and COEP `require-corp` for
  the second, and a script asset of each answered 200.
- PrivateBin through the Pi: a paste encrypted in the client in PrivateBin's
  v2 format was created, read back by its ID and decrypted to the same text,
  and written `apps:apps` 0640. A second paste from the television within
  ten seconds was refused, while one from the admin machine at the same
  moment was taken: the limit is each `X-Forwarded-For`'s.
- ConvertX through the Pi: `/` sent a visitor to `/setup`; the first
  registration made the account, its cookie `HttpOnly`, `Secure` and
  `SameSite=Strict`, and `/` then went to `/login`. A second registration,
  `/register` and `/setup` all went to `/login`, the second address could
  not sign in, and the users table held one row. A pandoc conversion came
  back, written 2000:2000 0664.
- changedetection.io through the Pi: its API refused a request without its
  key; with it, a watch of the echo was added and fetched from the VM's
  address, the datastore `apps:apps`'s. A password set through Settings
  made `/` answer 302 to `/login?redirect=/`, relative, which followed
  answered 200 on the same port. Its two default watches, of HTTPS names the
  stand-in answered with a certificate from a CA the container does not
  trust, fetched with no error (section 7, item 26). A watch of the echo
  redirecting to the television failed "Redirect blocked", and one of the
  television's own address "Fetch blocked", each before any packet left: the
  private drop's counter did not move, and the television heard nothing
  (section 5).
- Traefik v3.7.14, the image's own binary, in the Pi's namespace, with the
  services of the gateway's `apps.yaml.tmpl` rendered as they stand: all
  seven stayed up, changedetection.io's for 80 seconds and more after its
  password was set. Two controls in the same file went down: a path
  answering 403, and an absolute redirect to an HTTPS name. So the relative
  redirect keeps the gateway's route up.
- `backup.sh` wrote an archive holding `MANIFEST`, `config.tar` without
  ConvertX's uploads, results and live database, the ConvertX snapshot with
  its user and jobs, `static/`, `PROFILES`, `OWNERS` and `env.names`; the
  drill passed it, and with a recipient `env.age` decrypted to `.env` byte
  for byte. A byte flipped in the gzip and the archive truncated (exit 2),
  and `config.tar` tampered with and a database page overwritten under a
  re-summed `MANIFEST` (exit 1), were each refused, leaving no `.unpack-*`;
  a real restore of the tampered archive refused at the checksums and
  stopped nothing.
- A real restore, after one paste was deleted, another made and a watch
  deleted: the first paste read again, the second was gone, the watches
  came back with their history and a recheck answered 200,
  changedetection.io's password and ConvertX's account were kept, every
  file was 2000:2000, the marker was removed and the old tree kept aside,
  and all seven were healthy within 20 seconds.
- `smoke.sh`, three times. On the first install, 33 OK and 11 FAIL: two the
  first install's own, ConvertX's account and no backup, and nine the
  stand-in's, the HTTPS trace at 1.1.1.1 it does not serve (three lines),
  1.1.1.1's 53 from the VM itself (two), Proxmox (one) and the recovery
  tools answering 404, not 418 (three). With the account, a backup and a
  trace over HTTP in `SMOKE_TRACE_URL`, 37 OK and 6 FAIL; with one rule of
  Proxmox's stood in for at the switch, the VM's drop at the Pi's 80, 38 OK
  and 5 FAIL, every one the stand-in's: 1.1.1.1's 53, as the host's own
  traffic was never routed into the house, and the three recovery tools.
  None pointed at this repository.
- With `convert` taken out of `COMPOSE_PROFILES`, the stack step removed
  ConvertX, naming it; put back, ConvertX came up healthy with its account.
  `dockerd` restarted by hand brought all seven back healthy within seconds,
  table inet apps stayed loaded with `firewall.sh --check` finding nothing
  to do, and every reach above was as before.
- Torn down, and the house with it, the host's `daemon.json`,
  `nftables.conf`, `passwd`, `group`, `shadow` and `gshadow` matched their
  checksums, and its routes, rules, tables, namespaces, Docker networks,
  volumes and images the snapshot taken before.
- It found five faults, each since fixed or recorded: `validate.sh` passed
  an input chain accepting all of `LAN_IF`, and SSH accepted from the whole
  LAN (section 3, item 15); `setup.sh`'s ConvertX reminder went unsaid with
  a proxy in the operator's environment, whose 403 answered in ConvertX's
  place; changedetection.io's certificate check (section 7, item 26); its
  checks of the address and each redirect, which section 5 had described
  as the address alone; and `host-prep.sh` writing `daemon.json` whole,
  which dropped the `registry-mirrors` of the test host's file (section 5).

Before the house was built, each part was run where the test environment
allowed: the same host, its kernel 6.18.44, nftables 1.0.9, Python 3.13, a
Docker Hub mirror, and no reach to GHCR's blob host. Containers, networks
and namespaces were named for each run and removed after it; no container
of the stack's own names ran but in the host scripts' test, under project
`apps`, removed after.

- **The stack, every profile on**, from a copy of the tree with a filled
  `.env` and a test-only override outside the repository: containers and
  networks renamed, `VM_APPS_HOST` on a loopback address, CyberChef's base
  image in place of its own, and the three nginx images on configurations
  without `listen [::]` (section 7, items 7 and 8):
  - all seven were healthy within 8 seconds, as declared: 977:977, 101:101
    or 2000:2000, `ReadonlyRootfs` true and `touch /` refused, `CapEff`
    and `CapBnd` zero, `no-new-privileges` set, each tmpfs with its owner
    and mode, `noexec` everywhere but PrivateBin's `/run`;
  - each published port answered 200 at its health path: `:8080/healthz`,
    `:8081/` to `:8084/`, `:8085/healthcheck`, `:8086/`;
  - SearXNG's `/config` showed `ahmia` and `torch` gone, autocomplete empty
    and the limiter off; `/preferences` offered neither method nor image
    proxy; `/opensearch.xml` named `https://search.purplecoral.net/`;
  - BentoPDF sent COOP `same-origin`, COEP `credentialless` and
    `X-Frame-Options: SAMEORIGIN`, IT-Tools COOP and COEP `require-corp`;
  - PrivateBin as 2000 wrote a paste 2000:2000 0640; a second paste from the
    same `X-Forwarded-For` within ten seconds was refused, one from another
    accepted. With `conf.php` at 0600 PrivateBin answered on its defaults; a
    `conf.php` without `[main]` and `[model]` answered 500;
  - ConvertX as 2000: LibreOffice `docx` to PDF, ImageMagick `png` to
    `jpg`, calibre `epub` to `mobi` and pandoc `md` to HTML each wrote its
    result 2000:2000 with `UMASK` honoured, and Inkscape and ffmpeg ran.
    Without `UserInstallation`, LibreOffice exited 77 as 2000 and converted
    as 1000. The first account was made; a second registration got 302 to
    `/login`;
  - changedetection.io as 2000 was healthy and wrote its datastore
    2000:2000;
  - SearXNG with `settings.yml` at 0600 exited with `PermissionError`;
  - with `CONVERTX_JWT_SECRET`, `SEARXNG_SECRET`, `VM_APPS_HOST` or `PUID`
    emptied in turn, `docker compose config` refused the stack naming it.
- **Memory and disk**, the same way under project `adocs`, every profile on,
  on Docker 29.8.2's cgroup v1 accounting:
  - idle after a minute, by `docker stats`: SearXNG 95 MiB, changedetection.io
    61 MiB, PrivateBin 29 MiB, ConvertX 27 MiB, CyberChef's stand-in 5 MiB,
    IT-Tools 5 MiB, BentoPDF 3 MiB: some 225 MiB for all seven;
  - ConvertX's peak, the cgroup's `max_usage_in_bytes` reset before each
    job, page cache and its `/tmp` tmpfs included: six documents to PDF
    with LibreOffice, 182 MiB at `MAX_CONVERT_PROCESS` 2 and 113 MiB at 1;
    a one-minute 1080p H.264 clip, made by ConvertX's own ffmpeg, to WebM,
    518 MiB, in 554 seconds at about 200% CPU, its result 2000:2000;
  - the six documents at 2 gave three PDFs, ConvertX logging `Command
    failed: soffice --headless --convert-to pdf` for the first of each pair;
    at 1, six of six (section 7, item 9);
  - the images as Docker holds them unpacked: SearXNG 382 MB, BentoPDF
    401 MB, IT-Tools 340 MB, PrivateBin 215 MB, ConvertX 5.59 GB,
    changedetection.io 1.66 GB, the probe 13 MB; CyberChef's is its 90 MB
    base and a 95 MB layer, read from its manifest.
- **changedetection.io's redirect**, on that copy with a password set
  through `SALTED_PASS`: `/` answered 302 with `Location:
  /login?redirect=/`, relative, and followed, 200 from the same port, so a
  health check that follows redirects stays on the VM. Traefik was not run
  against it.
- **The firewall template**, rendered from the test `.env`: `nft -c` passed,
  and loaded in `unshare --net` it listed 27 rules, among them `ct status
  dnat ip saddr @pi accept`; 28 with the input chain's echo-reply line,
  added after review (below). A walk in a scratch namespace standing for the
  VM, with real bridges named `apps-direct` and `apps-ingress`, an
  undeclared bridge and `docker0`, containers in namespaces of their own,
  a stand-in LAN beyond (the Pi, a resolver, a LAN host, a router and
  1.1.1.1), Docker-like DNAT and masquerade in a table of its own,
  `bridge-nf-call-iptables` at 1, and icc on at the bridges so that only the
  table could refuse:
  - 26 flows as intended: the Pi reached a published port and another LAN
    host did not; from `apps-direct`, 443, 80 and UDP 443 opened, 25, 8443
    and UDP 51820 did not, DNS over UDP and TCP reached the resolver and no
    other host, and the Pi's 443 and a LAN host did not; neither network
    reached a container on itself or the other, nor a published port
    through the VM's address; `apps-ingress` reached nothing; the
    undeclared bridge was closed, and `docker0` open, as the template then
    held it (section 5 has since held it to the internet); SSH opened from
    the Pi and `ADMIN_SUBNET` and not from a LAN host, and no container
    reached a host service;
  - control: the same flows after `nft delete table inet apps`, every
    refusal opening, 52 of 52 as expected;
  - with the four container-to-container lines removed, exactly the four
    probes within a bridge, across it both ways and through a published
    port failed.
- **`validate.sh` against 181 single mutations** of a copy of the tree,
  each applied by a helper that aborts if its text is absent and each
  expecting a named line and exit status: preconditions 2, `.env` syntax 7,
  values 36, rendering 3, `config/static` 24, firewall 5, the Proxmox walk
  10 (2 of them controls that must pass), Compose 6, invariants 71 (2
  controls), gateway parity 2, scripts 6, and a crash injected into each of
  its eight Python blocks and lib.sh's `firewall_values`, plus one block
  exiting 0 with no output, 9. All 181 as expected. Among them: a
  `PI_LAN_IP` inside `172.27.0.0/16`, the two secrets equal or uppercase,
  an age recipient one character changed within its alphabet, which only
  its checksum catches, an inline rclone remote, `limiter: 0`, which only
  the type comparison catches, `#header` in `conf.php`, which PHP reads as a
  key, the ingress drop narrowed to TCP 22, an accept for `apps-direct`
  placed above the drops, a `cap_add` of `chown`, `user: 977` and `977:0`,
  ConvertX given `PUID`, and a port written in long syntax. The unmodified
  copy passed, as root and as uid 65534 through `unshare -rn`. Run again on
  the tree as it stands after review, with a filled `.env` and ShellCheck on
  `PATH`: exit 0, 14 OK lines, among them "Proxmox's firewall for this VM,
  walked over 2004 flows", and one note, `BACKUP_OFFBOX_REMOTE` empty.
- **Facts read in the pinned images** for `validate.sh`'s messages, in
  containers with no network: changedetection.io 0.60.7's `LISTEN_HOST`
  default and its version check and address flags; ConvertX v0.19.0's
  reading of each flag as `true` or nothing, and its entrypoint refusing
  `PGID` without `PUID`; PrivateBin 2.0.6's PHP 8.5.9 keeping the last of a
  key given twice, reading `#icon` as a key, passing over a line with no
  `=` and stripping a trailing `; comment`.
- **`smoke.sh`, byte for byte, against the real images, every profile on**,
  on scratch networks with icc off, CyberChef's base and the IPv6-less
  configurations standing in as above, behind a stand-in LAN in a network
  namespace: the Pi (80, and 443 answering 418 for `traefik.`, `dns.` and
  `vpn.`), a resolver, an "internet" answering the trace on 443, TCP 53 and
  UDP 53, a "Proxmox" rule dropping the VM's address to the Pi's 80, a
  `docker` wrapper adding `--dns` in place of `daemon.json`, and the
  template's forward chain loaded as a scoped copy, its bridge names
  swapped:
  - the healthy stack: 38 OK and 2 FAIL in about 35 seconds, the two from
    the shared host itself: `docker-proxy` running, as that daemon has the
    userland proxy on, and `table inet apps` not loaded there. Each passed
    in its own namespace test (below). A teardown and rebuild gave the same
    lines;
  - more than thirty breakages, each failing by name: an archive 27 hours
    old; a container killed and restarted by Docker, restarted by hand,
    stopped, removed, or run with its healthcheck disabled; the scoped
    chain opened to any TCP port, without its private set, with DNS to any
    resolver, with ingress open, missing, and without its four lateral
    drops, when only the hairpins across networks opened; icc turned on
    for one network, failing that line alone with the table in place, and
    with the four drops gone every address and hairpin on it opening; a
    fake `nc` in the probe and a broken probe, each failing as unverified,
    never as a pass; the trace's port closed; SearXNG's limiter on with a
    Valkey, failing the search with 429; SearXNG started on
    `ultrasecretkey` in debug mode, and on a key `.env` no longer holds;
    `conf.php` at 0600, the page still answering 200; a root-owned file in
    a state tree, and the tree itself root's; ConvertX's registration and
    unauthenticated use on; changedetection.io's API token check off; the
    stand-in Proxmox rule removed; the Pi's 443 refused, a resolver down
    and 1.1.1.1's 53 dropped upstream, each turning the canaries they
    control into "unverified"; a DHCP lease; a wrong `LAN_IF`; the recovery
    tools answering 200; a declared network never made, and one with no
    egress class;
  - Docker 29.8.2 alone, with no table, on two icc-off networks: a
    container's address on its own network and on the other was refused,
    and a published port opened from both. Its NAT rules carried `! -i`
    for the port's own bridge: with the userland proxy on, `docker-proxy`
    carried a hairpin within one network unforwarded;
  - eight faults the harness found in the script, fixed before it was
    handed over: an array subscript from `docker inspect`'s trailing line;
    Docker 29 printing a stopped container's address as `invalid IP`;
    `/config` itself answered 429 by the limiter; a here-string's newline;
    the caller's proxy variables taking `curl` elsewhere; refusals counted
    without their control; wording, among it a claim that the limiter
    refuses the gateway's checks, which `/healthz` is exempt from; and the
    file's mode;
  - its host block, cut from the script, in `unshare --net --mount --pid`
    with the rendered table loaded, the render bound over
    `/etc/nftables.conf` and a `systemctl` stand-in: it passed the table and
    no `docker-proxy`; it failed the Pi's accept deleted live, the file
    differing, the unit disabled, the drop-in missing and the table gone;
  - every process's `/proc/<pid>/cmdline` polled every 10 ms through a
    whole run: 2,228 polls over 74 programs, never `SEARXNG_SECRET`'s value;
    the same poller caught it 69 times in one second when it was passed as
    an argument.
- **The host scripts**, each parsed by `bash -n` (`render.sh` by `sh -n`)
  and clean under ShellCheck 0.11.0 with `-x -S warning`, as the tree stands
  (0.9.0 agreed, earlier):
  - `setup.sh` as `nobody` in a private mount namespace: `--list` ran as
    root and `--dry-run` was refused there; `--only env` generated both
    secrets, 64 hex characters and distinct, with `.env` still 0600, and a
    second run said every secret was set; the preflight refused a missing
    `docker` group, an address `LAN_IF` did not hold, and Compose 2.20.2
    and 2.19.9, and took 2.20.3 and 5.6.0. With the real stack under
    project `apps` and the override above, the `stack` step brought all
    seven up healthy in 13 seconds with the ConvertX reminder, removed
    ConvertX when `convert` was taken out of `COMPOSE_PROFILES`, and
    recreated all seven once `daemon.json` was touched;
  - `firewall.sh` in a scratch network namespace with an overlay over
    `/etc` and a `systemctl` stand-in, 13 cases: `--check` with nothing
    loaded failed; an apply answered `no` reverted; `keep` wrote
    `.pre-apps`, the file and the drop-in and enabled the unit; the
    `apps-direct` drop deleted live failed `--check` naming it, and an
    apply put it back; a `DNS_SERVERS` change answered `no` reverted to the
    old resolver set; the drop-in removed and the unit disabled were each
    named, and the drop-in written back without a prompt; a Pi inside
    `172.27.0.0/16` was refused with nothing changed; a template without
    the Pi's accept was reverted by its ERR trap. The real `/etc` and
    ruleset were untouched;
  - `proxmox-firewall.sh` printed media's file but for the Pi's 443
    comment, with the same values; a `/16` `ADMIN_SUBNET` was refused;
  - `host-prep.sh` in a private mount namespace with an overlay over
    `/etc`, a tmpfs over `/proc/sys/net` and stand-ins for `systemctl` and
    `modprobe`, against the real daemon: it refused this kernel, which has
    no IPv6; given the stand-in, it made the `apps` account and group at
    2000, the trees 0750, the two files for `br_netfilter` and the sysctl at
    1, and both networks with their bridge, icc off, subnet and range; a
    second run changed nothing; a network remade with icc on and no range,
    or with a generated bridge and `--internal`, was refused naming both; a
    sysctl that did not take was refused;
  - `backup.sh` and `restore.sh --drill` on real state: a ConvertX account
    held only in the WAL and a pandoc job, a paste, a fresh changedetection
    datastore. The archive held `MANIFEST`, `config.tar` without uploads,
    output or live databases and every entry 2000:2000, the ConvertX
    snapshot with its user and job, `static/`, `PROFILES`, `OWNERS` and
    `env.names`, and the drill passed it; with a recipient, `env.age`
    decrypted to `.env` byte for byte. Nine doctored archives each failed
    the drill for its reason: a byte appended to `config.tar`, `PROFILES`
    missing, ConvertX's database missing with `convert` recorded, a tree
    owned by root in `OWNERS`, a database page overwritten, no `.env` in
    either form, no `settings.yml`, `config.tar` not a tar; the same
    database missing with `convert` off passed. A backup with `convert` on
    and its database moved away failed; with the restore marker present,
    and with `BACKUP_KEEP=0`, it refused; with the lock held a restore
    refused at once and a backup waited; `BACKUP_KEEP=2` pruned two
    archives with their markers and an orphaned marker and left a stray
    `apps-notes.tar.gz`; with no profile and empty trees, the archive was
    written and drilled;
  - a real restore in that namespace: no archive named exited 2 naming the
    newest; `no` restored nothing; `restore` brought back the archived
    paste and removed one made since, gave every file to 2000, kept the old
    tree aside, removed the marker, left an edited `settings.yml` with the
    archive's copy as `.bak`, and all seven came up healthy, ConvertX's
    sign-in working and changedetection.io listing both restored watches. A
    restore whose `mv` failed left the marker, and the next backup refused,
    naming it;
  - `schedule.sh` in three configurations, and `systemd-analyze verify`:
    with nothing optional, three services and timers and no `OnFailure=`;
    with `ALERT_URL` and both off-box variables, the alert unit,
    `OnFailure=` on all four and the push unit and timer, every file 0644;
    a remote without a recipient, no push and a note. The verifier's only
    complaint was `smoke.sh`, which did not exist yet;
  - `alert.sh` against a local listener: a 200 delivered, titled `apps VM:
    apps-backup.service failed`, with no log line; a 302 not delivered,
    exit 1; no listener, curl's 7; `ALERT_URL` empty, nothing sent;
  - `backup-push.sh` with rclone 1.60.1, a local remote and two wrappers,
    one refusing `deletefile`, one faking `copyto`: refused with no remote,
    no recipient, an inline `:local:` and a `,links=true` string, an unknown
    remote and no rclone; a key that could delete pushed and then failed
    on its probe; the wrapper that cannot delete, with `--force`, pushed,
    wrote the marker and left one probe, and the copy fetched back
    decrypted to the archive byte for byte and passed the drill; a re-run
    said already pushed and probed; a `copyto` that left nothing failed
    with no marker; a second push beside the first was refused; a leftover
    `.push-*.age` was swept;
  - `check-tags.sh` against the live registries: exit 1, naming
    changedetection.io 0.60.8 and SearXNG `2026.10.9-9f042d2f6`, the rest
    current. On scratch stack files, IT-Tools pins `2026.7.11` and
    `2025.8.31-13b8f041` each went to `2026.9.27` with no `!`, and other
    tags of the newest day were reported current; media's script, run on
    the same SearXNG pin, named `2026.10.2-19ffbcd30`.
- **After review, on 2026-10-09**, each change run on the tree as it stands,
  against the tree before it where it fixed a fault:
  - `validate.sh` against 15 more single mutations, each expecting its line
    and exit status, all as expected. With neither PyYAML nor yq, the
    `config/static` line claimed only what was checked, exit 0, also with
    `limiter: true`, which the tree before passed under its full claim;
    with PyYAML, `limiter: true` failed. ConvertX's `soffice` at 0644, at
    0750, without `flock`, with its lock outside `/tmp`, with no `#!/bin/sh`,
    missing, not mounted, mounted writable and mounted elsewhere each
    failed by name. `APPS_DATABASES` tying a database to a profile
    `KNOWN_PROFILES` lacks failed, and emptied passed. `echo-reply`
    misspelt in the template failed the parse;
  - the input chain's echo-reply line: the template rendered by
    `render_trees` with a veth as `LAN_IF`, `nft -c` passed, and the table
    loaded whole in `unshare --net --mount` listed the line between `ct
    state established,related accept` and `ct state invalid drop`. With no
    IPv6 here, its IPv4 analogue stood in, a raw-socket broadcast echo sent
    to a second namespace with a fresh identifier each time: the real table
    heard no broadcast reply and answered a unicast ping; the analogue
    inserted at the line's place heard the replies; placed after the
    invalid drop, as adding echo replies to the chain's ICMP set would put
    it, none;
  - `restore.sh` as on a VM rebuilt from nothing, in `unshare --mount`, with
    `BACKUP_DEST` absent and an archive `backup.sh` made moved elsewhere:
    before the change, the drill of that archive stopped on `mktemp`'s "No
    such file or directory", and a drill with none named exited 1 printing
    nothing; after it, the drill passed the archive, a drill with none named
    said "No backup found in" `BACKUP_DEST`, and `BACKUP_DEST` was left
    0700;
  - `backup-push.sh`, before and after the change, in `unshare --mount`
    against a local rclone remote, a wrapper that cannot delete, one whose
    `copyto` claims success and leaves nothing for one named archive, and a
    real age key. Before, a push that ran ahead of two backups lost the
    first of them for good, and a failed upload lost its archive. After, a
    first push sent the newest of three alone; a night as usual sent the
    new one; the catch-up sent both, oldest first; a failed upload of the
    older of two exited 1 with no marker, and the next run sent both in
    order; with nothing new it said already pushed, probed and exited 0;
    `--force` sent the newest alone; no `.push-*.age` was left; and a copy
    fetched back decrypted to its archive byte for byte;
  - ConvertX's `soffice` in `c4illin/convertx:v0.19.0`, in `--rm`
    containers with no network run as the stack runs it (2000:2000,
    read-only, no capability, a `/tmp` tmpfs, `HOME=/tmp` and the same
    `UserInstallation`): the profile warmed by one conversion, then five
    started at once through `PATH`. Without the wrapper, two of the five
    exited 1 with no output, four PDFs of six in all; with it mounted
    read-only at `/usr/local/bin/soffice`, `command -v soffice` named it and
    six of six came back. `soffice --version`, which ConvertX runs at start,
    answered through it;
  - `smoke.sh`'s new ConvertX check, cut from the file, its `docker exec`
    turned into a `docker run --rm` of the pinned image: it passed with the
    wrapper mounted, failed without it and with it at 0644, and failed as
    unverified for a container that does not exist. Run again once it also
    asked for the image's `/usr/bin/soffice`, which the wrapper runs: the
    same four results, and a fifth, failing with that file not executable;
  - `setup.sh --list` as root, and `--dry-run`, `--reload --dry-run`,
    `--dry-run --from backup` and `--only backup --dry-run` as `nobody` in a
    private mount namespace: `backup` between `schedule` and `smoke`, absent
    from a reload, and reached by `--from` and `--only`. The step itself,
    `sudo ./scripts/backup.sh` as `make backup` runs it, was not run through
    `sudo`;
  - every script parsed by `bash -n`, and `render.sh` and the wrapper by
    `sh -n`, and ShellCheck 0.11.0 at `-S warning` found nothing.
- **After the stand-in run, on 2026-10-09**, each change run on scratch
  copies of the tree as it stands, and against the tree before it:
  - `validate.sh` on the filled test `.env`: exit 0, 15 OK lines, among them
    "table inet apps holds its model, walked over 61135 flows", and two
    notes, the off-box remote empty and no PyYAML; and the same as uid 65534
    through `unshare -rn`;
  - its walk against 31 mutations made on purpose, 30 of the template and
    one of `smoke.sh`'s `EGRESS`, each in a fresh copy, each failing by name
    with exit 1: the stand-in's two, an
    `iifname "${LAN_IF}" accept` under `iif lo accept` (4,043 flows wrong) and
    the SSH rule without `ip saddr @ssh_from` (53); the input chain's policy
    accept; SSH dropped, from a wider set, open on every interface or over
    IPv6; a hole by source port; the Pi's accept without `ct status dnat`,
    widened, or with a stranger in `@pi`; the LAN drop gone, or placed above
    the Pi's accept; direct's private drop, its web-only drop or its limit to
    the resolvers gone; `192.168.0.0/16` taken out of `@private`; the ingress
    drop gone; either undeclared-bridge drop gone, or an accept of `br-*`
    above them; each of `docker0`'s first three rules removed in turn, and its
    last swapped for the blanket accepts it replaced; an accept above the
    drops; a `jump` to a chain accepting a port; a `meta mark` accept, which
    it cannot read; a chain on the `output` hook; the LAN drop under a rate
    limit; and `EGRESS` without `apps_ingress`. Against `validate.sh` as it
    stood before, 30 of them were tried and 27 passed, the stand-in's two
    among them; the order check and the Proxmox walk caught the other three. A
    crash, and an exit 0 with nothing printed, injected into the walk each
    failed it;
  - a second review of the walk found five more templates it passed, each
    since failing by name with exit 1: an input accept of `iifname
    @trusted`, a named set holding `LAN_IF` (4,043 flows wrong), and
    direct's accept of `meta l4proto @protos` above its private drop
    (3,742), since a named set of names was read as one name; SearXNG given
    `ipv4_address` 172.27.1.53 with direct's accept of that source above its
    private drop (3,958), or the LAN's accept of it as a destination above
    the LAN drop (8,136), since every container was walked from one address
    in its dynamic range; and SSH accepted from `::1`, an IPv6 address below
    2^32 having been walked as an IPv4 one. The same-bridge drop on
    `apps-direct` gone, `docker0` accepted into every bridge, port 8080 added
    to direct's web, the input chain accepting a bridge, a port named for
    one LAN host, the Pi's UDP accepted without `ct status dnat`, SSH from
    `docker0`, `docker0`'s DNS to any host, `ens*` accepted on a port, and a
    `vmap` each failed before and after. Controls passed: the
    undeclared-bridge drops written against a named set, and SearXNG at
    172.27.1.53 with the template counting it. The 31 above were run again,
    each failing as before with the same count. Passed then, and failing
    since the closing check below: another table in the same file, which
    the walk did not list, rewriting the source of all that arrives on
    `LAN_IF` to the Pi's in prerouting; and an accept of ICMP from
    `apps-direct` to the LAN, or of GRE to the VM, the flows walked having
    been TCP and UDP;
  - a closing check held `validate.sh` and `host-prep.sh` to every hole
    selfhost-personal's review of its own firewall check found, fixed or
    left open, where the same could be made here, each case a fresh copy of
    the tree, run against the commit before and against the tree as it
    stands. Failing before and still: a verdict map accepting `LAN_IF` in
    the input chain or ahead of the forward chain's LAN drop, accepting
    `docker0` ahead of its rules, on a port in the input chain, or in a
    chain jumped to; a `jump` and a `goto` to chains that accept; a named
    set of interfaces holding `LAN_IF` or `docker0`, and one of protocols; a
    service given a fixed address with an accept keyed on it, home from
    `apps_direct`, from the LAN, or to the resolvers' 53 from
    `apps_ingress`; SSH from `::1`, and from `::c0a8:2`, whose low 32 bits
    are the Pi's address; `@ssh_from` widened where nft merges the Pi and
    `ADMIN_SUBNET` into one range, five ways (an address beside the Pi or
    the range, or the gap between them filled), each failing on added
    addresses alone, the Pi's own set putting the address either side of it
    among those walked; and `apps_ingress` reaching the internet on any
    port, on 443, or from a fixed address. The sound `.env`s nft merges
    passed, as before: a Pi at .240 or .223 beside `192.168.0.224/28`,
    `ADMIN_SUBNET` one address beside the Pi, and the Pi inside it;
  - and passing before, 24 templates, each since failing by name with exit
    1: a second table in the file, five ways (the second review's two, an
    empty one, a `netdev` table, and `ip apps`); `flush ruleset` at its
    head, and Docker's `ip filter` made and deleted in it; ICMP accepted
    from `apps-direct` home and to the internet (810 flows wrong), or to the
    internet alone (240), from `apps_ingress`, from `docker0` home, from the
    LAN into a container (8,040), or through a chain jumped to; ESP from
    `apps_ingress`; every ICMP type, two ICMP and two ICMPv6 types more, and
    all ICMP from a bridge, into the input chain; GRE and IGMP from the LAN,
    IGMP walked because the table names it; an ICMP type given as a number,
    and an ICMP code; and a `th` port keyed on a set of GRE and ESP, or on
    anything but TCP and UDP, which in GRE is the protocol it carries. An
    ICMP accept between bridges, which the order check alone had failed,
    fails the walk as well. Controls passed: the input chain's ICMP rule
    taken out, written with `meta l4proto icmp` and its types in another
    order, or without `ip protocol icmp`, and table inet apps opened again,
    empty. One more passed before only when run as root where the table it
    deletes exists, here a network namespace holding it: fail2ban's `inet
    f2b-table` deleted at the file's head, beside an accept of all of
    `LAN_IF`, parsed against that ruleset, failed to load in the scratch
    namespace, and so was not walked, two notes and exit 0; `nft -c` now
    runs in an empty namespace for root and `sudo` too, and it fails to
    parse. Still passing, as section 7, item 27 says: `inet f2b-table` made
    and deleted in the file. The walk is 77,062 flows with the test `.env`,
    where it was 61,135, and takes about the time it did; the 31 above and
    the second review's 24 were run again, each failing as before, with the
    same count or a larger one, but the review's two controls and its
    forwarded IPv6 hole, which is not walked; `validate.sh` passed the tree
    as root and as uid 65534 through `unshare -rn`, and failed a second
    table and `flush ruleset` the same way as uid 65534. Under eight runs at
    once, one sound case failed "check-tags.sh is neither a setup.sh step",
    unrelated: the list of scripts run by hand is piped into `grep -q` under
    `pipefail`, the race `firewall.sh` avoids, and the case passed alone.
    The `sudo` branch of `nft -c` was not run;
  - `host-prep.sh`'s `daemon.json` section, cut from the file, on a file
    starting with a UTF-8 byte order mark, which `dockerd --validate` of
    Docker 29.8.2 reads as "configuration OK": refused before, merged now,
    with the mirror kept and the written file passing `dockerd --validate`;
    such a file already holding the five keys left alone; a trailing comma,
    an array after a mark, and two marks, which `dockerd` refuses too, still
    refused. Every script parsed, ShellCheck 0.11.0 at `-S warning` found
    nothing, and at every severity `validate.sh` and `host-prep.sh` gave the
    one SC2016 note they gave before;
  - `docker0` in scratch namespaces, a VM facing a stand-in LAN and
    internet with bridges named `docker0` and `apps-ingress` and a container
    on each: with the table, the container on `docker0` reached the echo's
    443, 22 and 8080 and the resolver's 53, and timed out at the Pi's 443, a
    LAN host's 80 and the container on `apps-ingress`, the private drop and
    "docker0 reaches no container" counting; with no table, all seven
    opened, as they did with the template as it stood before;
  - `host-prep.sh`'s `daemon.json` section, cut from the file, in a private
    mount namespace with a scratch `/etc/docker` and stand-ins for
    `systemctl` and `docker`: with no file, it wrote one and restarted
    Docker, and a second run did nothing; the stand-in's file, with
    `registry-mirrors`, was merged with the mirror kept and named, Docker
    restarted once; its keys in another layout were left alone with no
    restart; `userland-proxy` 0 was written as false; an empty file was
    written; a trailing comma, a JSON array, a key given twice and a
    directory each exited 1 with the file untouched and nothing restarted.
    The section as it stood before dropped the mirror;
  - `setup.sh`'s ConvertX line against a stand-in ConvertX and a stand-in
    Squid: before, `302` to `/setup` with no proxy, and Squid's `403` with
    `http_proxy` or `ALL_PROXY` set; after, `302` to `/setup` all three
    ways, and Squid saw nothing;
  - `check-tags.sh` with a stand-in `python3` printing what it was given:
    `docker.io/library/alpine:3.24.2` in the list, which it was not before;
    with the `PROBE=` line removed, `${PROBE}` reported as not checked and
    counted, exit 1. Against the registries, eight pins, the probe current,
    and exit 1 for changedetection.io 0.60.8 and SearXNG
    `2026.10.9-f4822b3fc`, neither moved;
  - changedetection.io 0.60.7, read in its image with no network:
    `verify=False` at lines 103 and 123 of `content_fetchers/requests.py`
    and nowhere else in the app; each redirect checked unless
    `ALLOW_IANA_RESTRICTED_ADDRESSES` is set; `is_fetch_url_allowed` in
    `validate_url.py` resolving the name at fetch time;
  - every script parsed, and ShellCheck 0.11.0 at `-S warning` found
    nothing.
- **These docs**, before review, again after it, and again after the
  stand-in run: every mermaid block parsed by mermaid 11.4.1's own parser
  under jsdom, with a broken block as the control, and each name in it found
  in `.env.example`, the template, `scripts/lib.sh` or the stacks; every
  citation of a document in the code and the docs resolved to a section
  that exists, and after review to the step or the item it names as well;
  and the prose scanned for em dashes, section signs and American
  spellings.
- **The pin moves of 2026-10-10**, each image pulled through the test host's
  Docker Hub mirror and run beside the pin it replaces, with the stack's
  flags under scratch names, on a scratch network with icc off, publishing
  on loopback. The test host gives containers no DNS, so no engine and no
  watch reached the web:
  - `check-tags.sh` before: changedetection.io 0.60.8 and SearXNG
    `2026.10.9-f4822b3fc` newer. Docker Hub listed 22 SearXNG builds after
    the pin up to that one, and the 25 commits behind them were read in a
    clone of upstream's history; changedetection.io 0.60.8's and granian
    2.8.4's release notes were read on GitHub (section 5);
  - SearXNG 2026.10.7-6671d89be as 977:977, read-only, with no capability,
    its three tmpfs, `GRANIAN_HOST`, `SEARXNG_SECRET`, `SEARXNG_BASE_URL`
    and this `settings.yml` mounted read-only: healthy, its healthcheck
    exiting 0; `/healthz` answered `OK`; a search answered 200 with its
    results page, `id="results"` and `id="urls"` in it, and "No results",
    every engine failing to resolve; `/config` showed the limiter and
    public mode off, autocomplete empty and neither onion engine;
    `/opensearch.xml` named the base URL; `CapEff` and `CapBnd` were zero
    and `touch /` refused; `smoke.sh`'s HMAC probe gave the signature of
    the key it was given. Its start logged the same five errors as the pin
    beside it, each from having no network. GHCR's digest for the tag was
    Docker Hub's;
  - the DOI rewrite, asked of each image's own request handling
    (`pre_request` under a test request) with no cookie: off at
    2026.9.23-3cd69d30e; on at 2026.10.7-6671d89be with upstream's default,
    a Springer article's link becoming `https://oadoi.org/10.1007/...`; off
    with `default_doi_resolver: ""`, and on again for a cookie choosing
    oadoi.org. `/preferences` then showed " - " chosen (section 5);
  - changedetection.io 0.60.8 as 2000:2000 with `--init`, read-only, with
    no capability, its `/tmp` tmpfs and the stack's environment, beside
    0.60.7 run the same way: healthy in about 7 seconds, its healthcheck
    exiting 0; `CapEff` and `CapBnd` zero and `touch /` refused; its
    datastore 2000:2000, with two default watches and two tags, as
    0.60.7's; its API refused a request without its key, 403, and a
    `file://` watch, 400; watches of 192.168.0.10 and 10.1.2.3:8080 each
    failed "Fetch blocked" on a recheck, in both versions. With
    `SALTED_PASS` set, `/` answered 302 to `/login?redirect=/`, relative,
    which followed answered 200, and the healthcheck stayed healthy;
    `/site.webmanifest` and `/sw.js` answered 200 without a sign-in;
  - the two images' sources compared with no network:
    `content_fetchers/requests.py`, `validate_url.py`, `api/auth.py` and
    `store/file_saving_datastore.py` the same; `verify=False` at lines 103
    and 123 still; and in both the version check, which
    `DISABLE_VERSION_CHECK` keeps from starting, sets
    `session.verify = False`, which the read of 0.60.7 above, looking for
    `verify=False`, passed over. Five environment variables were added and
    none removed: four named in the code, and on review, in the image,
    `FORCE_MOBILE_HTTPS_STYLE_MANIFEST`, read through a constant;
  - `check-tags.sh` with `HELD` ending a day before 2026-10-09, or empty,
    reported SearXNG newer, exit 1; with changedetection.io pinned at
    0.60.7, a hold through 0.60.7 reported 0.60.8 newer, exit 1, and one
    through 0.60.8 held it, exit 0;
  - `validate.sh` on a copy of the tree with the test `.env` and
    ShellCheck: exit 0, 16 OK lines and one note, `BACKUP_OFFBOX_REMOTE`
    empty. `check-tags.sh` against the registries: every pin current but
    SearXNG, held, exit 0. The two images replaced were removed after.
- **The verification's fixes of 2026-10-16**, the `smoke.sh` defect shown
  on a copy of the tree before the change, then gone after it, and the
  `.env.example` one read, not run:
  - `smoke.sh`'s IPv6 check, cut from the script and run alone with
    `LAN_IF` ens18 and lan0, which the test host lacks: before, "ens18 has
    no IPv6 address, so this VM sends nothing over IPv6", a pass; now a
    failure naming the missing interface as `LAN_IF` in `.env`. eth0 and
    lo, which it has, pass as before, with no IPv6 address on a kernel
    booted without it. With stand-ins for `ip`, giving eth0 a link-local
    address, and for `ping`, printing a reply from that address and, in one
    run, from another, the same before and after: no other host answering
    passed, the other host failed by its address, and `ping` missing
    failed;
  - `.env.example`'s comment on `PI_LAN_IP` said every WireGuard peer
    reaches the stack from that address, as wg-easy masquerades peers to
    it; it now says a peer reaches the stack through Traefik alone, as
    section 4 does, since the gateway's forward chain drops `wg0` to every
    private address (its `config/templates/nftables/gateway.nft.tmpl`):
    read, not run;
  - `validate.sh` on a copy of the tree with the contract's `apps.env` and
    ShellCheck, before and after the change: exit 0, 16 OK lines and one
    note, `BACKUP_OFFBOX_REMOTE` empty, each time. ShellCheck 0.11.0 found
    nothing at warning level in `smoke.sh`, and at every level the same
    note as before; `bash -n` passed.
- **The pin moves of 2026-10-17**, each image pulled through the test host's
  Docker Hub mirror and run beside the pin it replaces, from a copy of this
  tree's stack files with only the container names, the network, ports on
  loopback and a scratch datastore changed by an override, on a scratch
  network with icc off. The test host gives containers no DNS, and its
  proxy answers plain HTTP to the internet 403, so no engine and no watch
  reached the web:
  - `check-tags.sh` before: changedetection.io 0.60.9 and SearXNG
    `2026.10.16-8252c0bf6` newer, the hold covering 2026-10-09 alone. Docker
    Hub listed 12 SearXNG builds after the pin, the newest with `latest`'s
    digest and built from upstream's master, and the 19 commits behind them
    were read in a clone of upstream's history; changedetection.io's 25
    commits from 0.60.8 in a clone of its own, beside its release notes,
    apprise's for 2.0.0 and 2.0.1, Werkzeug's for 3.1.7 to 3.1.9 and
    CPython's for 3.11.17 and 3.14.8 (section 5). Each new tag's index
    digest was the same on GHCR as on Docker Hub;
  - SearXNG 2026.10.16-8252c0bf6 as 977:977, read-only, with no capability
    and `no_new_privs`, its three tmpfs and this `settings.yml`: healthy
    within 22 seconds, its healthcheck exiting 0; `/healthz` answered `OK`;
    a search of Wikipedia alone answered 200 with its results page,
    `id="results"` and `id="urls"` in it, and "No results"; `/config` showed
    the limiter and public mode off, autocomplete and the DOI resolver
    empty, and 81 of 261 engines on, neither onion engine among them, all
    as the pin beside it showed; `/preferences` offered safe search and
    neither `method` nor `image_proxy`; `/opensearch.xml` named the base
    URL; `robots.txt` disallowed `/image`; `CapEff` and `CapBnd` were zero
    and `touch /` refused; `smoke.sh`'s HMAC probe gave the signature of the
    key it was given. Its start logged what the pin beside it did, each line
    from having no network but the two section 7, item 22 names;
  - the image proxy, each version given a test CA by `SSL_CERT_FILE`, its
    one change to the stack's flags, and an HTTPS server on its own loopback
    serving a PNG: a URL signed with `SEARXNG_SECRET` fetched the PNG byte
    for byte through `/image` at 2026.10.16-8252c0bf6, which answered
    `/image_proxy` 404, and through `/image_proxy` at 2026.10.7-6671d89be,
    which answered `/image` 404; a wrong signature got 400 from each. The
    server saw a browser's user agent, no cookie, and `Sec-GPC` and `DNT`.
    Offered HTTP/2, the new build chose it, and the old one HTTP/1.1;
  - the DOI rewrite, asked of each image's own request handling: no
    resolver without a cookie, and oadoi.org's for a cookie choosing it, in
    both;
  - changedetection.io 0.60.9 as 2000:2000 with `init`, read-only, with no
    capability and `no_new_privs`, its `/tmp` tmpfs and the stack's
    environment, beside 0.60.8 run the same way: healthy, its healthcheck
    exiting 0; `CapEff` and `CapBnd` zero and `touch /` refused; its
    datastore 2000:2000, two default watches and two tags, at schema 33
    with the same keys as 0.60.8's; its API refused a request without its
    key, 403, and a `file://` watch, 400; watches of 192.168.0.10,
    10.1.2.3:8080, `localhost:5000`, 169.254.169.254, `[::1]:5000` and
    `0x7f000001:5000` were taken, 201, and each failed "Fetch blocked" on a
    recheck, in both versions, while the default watches failed to connect.
    A test notification from its Settings to `json://` on its own loopback
    was delivered, the same JSON from both versions, and one to `post://`
    there refused, 400, by the custom handler's address check. With
    `SALTED_PASS` set, `/` answered 302 to `/login?redirect=/`, relative,
    which followed answered 200, the healthcheck passing from its first
    check, 5 seconds after start; `/site.webmanifest` and `/sw.js` answered
    200 without a sign-in, and the sign-in page carried the language
    selector;
  - 0.60.8 stopped and 0.60.9 started over the datastore it wrote: 8
    watches and 2 tags, schema 33 with no update run, 0.60.8's API key
    taken, every file still 2000:2000, and two of the private watches
    blocked again on a recheck;
  - the images compared: changedetection.io's on the same Debian 12 with
    the same entrypoint and command, its Python 3.11.16 to 3.11.17, and of
    the same packages apprise, cryptography, Werkzeug and 27 others moved,
    `requests` and `urllib3` not; SearXNG's with the same entrypoint, byte
    for byte, Python 3.14.7 to 3.14.8, OpenSSL 3.6.5 in both, and granian
    and pycparser the only packages moved;
  - `check-tags.sh` with `HELD` empty: SearXNG put back at
    2026.10.7-6671d89be on a scratch copy was reported newer, exit 1; the
    tree against the registries, every pin current, exit 0. `validate.sh`
    on a copy of the tree with the contract's `apps.env` and ShellCheck:
    exit 0, 16 OK lines and one note, `BACKUP_OFFBOX_REMOTE` empty.
- **The pin moves of 2026-10-22**, each image pulled through the test host's
  Docker Hub mirror and run beside the pin it replaces, from a copy of this
  tree's stack files and one of the tree before the moves, with only the
  container names, the networks, ports on loopback, PrivateBin's data
  directory and, for BentoPDF and PrivateBin, their own nginx files less
  the `[::]` listen this kernel lacks (section 7, item 8) changed by an
  override, on scratch networks with icc off. The test host gives containers
  no DNS, so no engine reached the web:
  - `check-tags.sh` before: BentoPDF 2.8.10, the probe's alpine 3.24.3,
    PrivateBin 2.1.0 and SearXNG `2026.10.19-81371861f` newer. Each new
    application tag's index digest was the same on GHCR as on Docker Hub,
    SearXNG's `latest`'s and built from upstream's master. The 7 commits
    behind SearXNG's 7 builds since the pin were read in a clone of
    upstream's history; BentoPDF's 60 from 2.8.8 in a clone of its own,
    beside the notes of 2.8.9 and 2.8.10; PrivateBin's changelog and its
    source from 2.0.6, and its image repository from the 2.0.6 build,
    beside PHP's NEWS for 8.5.10 to 8.5.12; and Alpine's 3.24 recipes for
    musl, zlib and OpenSSL, with OpenSSL's notes for 3.5.9 (section 5);
  - SearXNG 2026.10.19-81371861f as 977:977, read-only, with no capability
    and `no_new_privs`, its three tmpfs and this `settings.yml`: healthy
    within 14 seconds, its first check failing as granian started and each
    after it exiting 0, as the pin's did; `/healthz` answered `OK`; a search
    of Wikipedia alone answered 200 with its results page and "No results";
    `/config` showed the limiter and public mode off, autocomplete and the
    DOI resolver empty, and the pin's 81 of 261 engines on, Brave and
    DuckDuckGo among them, and neither onion engine nor andisearch;
    `/preferences`, byte for byte the pin's but the version, offered safe
    search and neither `method` nor `image_proxy`; `/opensearch.xml` named
    the base URL and `robots.txt` disallowed `/image`; `smoke.sh`'s key
    check, cut from it, passed on both and failed for a wrong key; the DOI
    rewrite stayed off without a cookie and took oadoi.org's for one; and
    its start logged what the pin's did. Given a test CA by `SSL_CERT_FILE`,
    each version fetched a PNG signed with `SEARXNG_SECRET` from its own
    loopback through `/image`, byte for byte, and answered `/image_proxy`
    404 and a wrong signature 400;
  - BentoPDF 2.8.10 as 101:101, read-only, with no capability and
    `no_new_privs` and its three tmpfs, beside 2.8.8: healthy, its start
    logging what 2.8.8's did, no error among it; `/` answered 200 with the
    same COOP, COEP, `X-Frame-Options`, `frame-ancestors` and the rest, but
    a `script-src` of five jsDelivr package folders where 2.8.8's names all
    of jsDelivr; a script asset and a tool page answered 200; `/pdf-to-docx`,
    200 at 2.8.8, answered 301 to `/pdf-to-word`, relative, as `/en/` did to
    `/` and `/merge-pdf/` to `/merge-pdf`, each 404 at 2.8.8; `/sw.js` came
    `no-cache`, where 2.8.8 sent `max-age=31536000`. The two sites, copied
    out and compared, name the same hosts in their code but upstream's CORS
    proxy, which 2.8.10 uses on bentopdf.com alone and 2.8.8 nowhere
    (section 7, item 3);
  - PrivateBin 2.1.0 as 2000:2000, read-only, with no capability and
    `no_new_privs`, its three tmpfs and this `conf.php`, beside 2.0.6:
    healthy, its start logging PHP-FPM ready and nothing else, as 2.0.6's
    did. A paste encrypted in the client as the page does it, AES-256-GCM
    under a PBKDF2 key, with discussion on, was taken; a second from the
    same `X-Forwarded-For` at once was refused, "Please wait 10 seconds
    between each post.", and one from another taken; a comment and a reply
    were taken, and the paste and both read back and decrypted to what was
    sent; every file was 2000:2000, pastes and comments 0640, as 2.0.6
    wrote them; a paste deleted with its token left no file. JSON and
    JSON-LD answers carried `nosniff`, which 2.0.6's did not; a link
    shortened through the new Chhoto proxy, which nothing configures, was
    refused before any fetch; and the page loaded the `bootstrap5` template
    without jQuery. Two comments made in the same second came back from
    2.0.6 reply first, and from 2.1.0 in order. The four things
    `validate.sh` relies on in PHP's INI parser held in 2.1.0's PHP 8.5.12
    as in 2.0.6's 8.5.9: the last of a key given twice kept, `#icon` read
    as a key, a line with no `=` passed over and a trailing `; comment`
    stripped;
  - 2.0.6 stopped and 2.1.0 started over the data it wrote: its paste and
    both comments read back and decrypted, now in order, a comment added to
    the paste and a new paste were taken and the limit held, and every file
    stayed 2000:2000 0640;
  - the images compared: SearXNG's with the same configuration but its
    version, the same base layer, Python 3.14.8 and OpenSSL 3.6.5, typer
    the only one of 32 packages moved, and an entrypoint differing in two
    exit statuses; BentoPDF's with the same account, entrypoint and port,
    nginx 1.31.4 to 1.31.7 on Alpine 3.24, and the same start scripts but
    one; PrivateBin's with every nginx, PHP-FPM, PHP and s6 file, its
    account and its entrypoint the same, PHP 8.5.9 to 8.5.12, Alpine 3.24.1
    to 3.24.2 and OpenSSL 3.5.7 to 3.5.9 among what moved; and alpine
    3.24.3's with BusyBox the same build as 3.24.2's, OpenSSL 3.5.8 to
    3.5.9, musl and zlib a revision each, and a CA bundle three eMudhra
    roots smaller;
  - `smoke.sh`'s probe functions, cut from it, with each alpine as the
    probe, on a scratch network with icc off and stand-ins on the host:
    alike with both, a trace read and its address parsed, the probe's own
    listener and an open port at 0, a closed port, a neighbour container
    and every lookup refused, and `no_egress` firing both ways. BusyBox's
    `wget` refused a certificate from a CA it does not hold, and fetched the
    trace over TLS when told not to check;
  - `check-tags.sh` against the registries, every pin current, exit 0.
    `validate.sh` on a copy of the tree with the contract's `apps.env` and
    ShellCheck: exit 0, 16 OK lines and one note, `BACKUP_OFFBOX_REMOTE`
    empty.
- **The pin move of 2026-10-23**, SearXNG's image pulled through the test
  host's Docker Hub mirror and run beside the pin it replaces, from a copy
  of this tree's stack files with the new pin and one of the tree before
  it, with only the container names, the network and ports on loopback
  changed by an override, on a scratch network with icc off. The test host
  gives containers no DNS, and its proxy re-terminates TLS, so no engine
  reached the web and no real certificate chain was seen:
  - `check-tags.sh` before: SearXNG `2026.10.23-629368e40` newer, every
    other pin current. Its index digest was `latest`'s and the same on GHCR
    as on Docker Hub, and its build upstream's master. The 2 commits behind
    the 2 builds since the pin were read in a clone of upstream's history,
    and the base image's change in Void Linux's package history, its
    `ca-certificates` template and converter, and NSS 3.132's
    `certdata.txt`, which marks each of the 49 e-mail roots dropped as
    untrusted for TLS (section 5);
  - SearXNG 2026.10.23-629368e40 as 977:977, read-only, with no capability
    and `no_new_privs`, its three tmpfs and this `settings.yml`: healthy,
    every check exiting 0, where the pin's, started beside it, failed four
    while granian started; `/healthz` answered `OK`; a search of Wikipedia
    alone answered 200 with its results page and "No results"; `/config`
    showed the limiter and public mode off, autocomplete and the DOI
    resolver empty, and the pin's 81 of 261 engines on, Brave and
    DuckDuckGo among them, and neither onion engine; `/preferences`, byte
    for byte the pin's but the version, offered safe search and neither
    `method` nor `image_proxy`; `/opensearch.xml` named the base URL and
    `robots.txt` disallowed `/image`; `smoke.sh`'s SearXNG checks, cut from
    it, passed on both, and its key check failed for a wrong key; the DOI
    rewrite stayed off without a cookie and took oadoi.org's for one; and
    its start logged what the pin's did. Given a test CA by
    `SSL_CERT_FILE`, each version fetched a PNG signed with
    `SEARXNG_SECRET` from its own loopback through `/image`, byte for byte,
    and answered `/image_proxy` 404 and a wrong signature 400. Run as the
    stack runs it, each had the image's `SSL_CERT_FILE`,
    `/etc/ssl/certs/ca-certificates.crt`;
  - the images compared: the same configuration but the version, the same
    files under `/usr/local/searxng` but `searx/version_frozen.py`, the same
    entrypoint, Python 3.14.8 and OpenSSL 3.6.5, and of the virtual
    environment's packages certifi and pycparser moved. Outside it, the CA
    bundle went from 170 roots to 118, root for root the 118 of alpine
    3.24.3's bundle and certifi 2026.10.19's but two emSign roots, and
    liblzma from 5.8.3 to 5.8.4;
  - `check-tags.sh` against the registries, every pin current, exit 0.
    `validate.sh` on a copy of the tree with the contract's `apps.env` and
    ShellCheck: exit 0, 16 OK lines and one note, `BACKUP_OFFBOX_REMOTE`
    empty.
- **`check-tags.sh --json` and `--min-age`, on 2026-10-23**, against the
  registries from copies of the tree: as it stands, every pin current; with
  the pins of the day before, SearXNG's newer build five hours old; and
  with older pins, a GHCR copy of SearXNG's, CyberChef 11.4.0, a digest pin
  and a pin naming a variable, and then with three holds in turn and with
  no `PROBE=` line:
  - with no option, and with `--min-age 0`, each copy printed byte for byte
    what the script before the change printed, with the same exit status;
  - `--min-age 3` reported SearXNG's five-hour-old build as waiting, `~`,
    not counted, and exited 0 where nothing else was newer; over a pin of
    2026-10-16 it passed the two builds of 2026-10-23 and took
    2026.10.19-81371861f, four days old, as the update. BentoPDF 2.8.10,
    four days old, was an update; alpine 3.24.3 and PrivateBin 2.1.0,
    pushed again 18 hours and two days before, were waiting.
    `--min-age 100000` made every update waiting. GHCR's SearXNG was dated
    by the created annotation on its image manifest. GHCR lists a day's
    builds oldest first, so there it named the first of a day's builds, as
    the script does without the option: 2026.10.19-62366b05c as the update
    and 2026.10.23-68647d080 as the newest, where Docker Hub's list, newest
    first, gave 81371861f and 629368e40. CyberChef's images
    carry none, and GHCR's blob host is refused here, so with `--min-age`
    it was unverified, "could not date the pin", as without the option its
    candidates are;
  - a hold covering the newest release was `held`, with its reason, at any
    age; one short of it left the newer release an update, or waiting; a
    walk stopped at a held build. The missing `PROBE=` line, the digest pin
    and the variable were each `unverified`;
  - `--json`, alone and with each age, printed one document that
    `python3 -m json.tool` read, a `pins` entry for each line of the text
    in its order, nothing on stderr, exit 0; a usage error (`--min-age`
    with no number, a negative one or a fraction, an option it does not
    know) exited 2 with nothing on stdout;
  - ShellCheck 0.11.0 found what it found before, one note (SC2016) at
    python's opening quote; `validate.sh` on a copy of the tree with the
    contract's `apps.env`: exit 0, 16 OK lines and one note.
- **docs/01-proxmox.md and docs/02-install.md, section 1, on 2026-10-24**,
  read against their sources, not run: no Proxmox host or Debian 13 VM was
  used. Proxmox VE 9.2 is the newest stable release (pve-manager 9.2.0 of
  2026-05-20; master at 9.2.24, no 9.3), and Debian 13.7, of 2026-09-12,
  trixie's newest point release (its `InRelease`):
  - read: the Create VM wizard in pve-manager 299fddc2, its tabs, labels and
    defaults as section 1 gives them; `x86-64-v2-AES` without AVX or AVX2
    (qemu-server 71ea0ac7, `CPUConfig.pm` L71-79); the VLAN tag's bridge
    commands (pve-common 0b3129a, `Network.pm` L275-298); the VM firewall's
    defaults and `pve-firewall compile` (pve-firewall 9480dd1); Docker's
    Debian page in its docs repository, Debian 13 among the releases it
    serves; and trixie's archive lists as copied on 2026-10-23, every
    package section 1 installs among them;
  - changed in docs/01-proxmox.md: the wizard's EFI Storage, which it
    leaves empty and requires once BIOS is OVMF (`HDEfi.js` L61,
    `SystemEdit.js` L135, `DiskStorageSelector.js` L17-19). In
    docs/02-install.md: 2.20.3 is the release Docker's guide to `include:`
    names (its `data/summary.yaml` L114-115), not the first Compose to read
    it: its reference names 2.20.0 (L150-151), and Compose v2.20.0 bundles
    compose-go v1.16.0, whose loader reads `include:` with its `env_file`.
    `setup.sh` still requires 2.20.3; its comment and section 5's row,
    which called 2.20.3 the first, now say the same as the page;
  - `validate.sh` on a copy of the tree with the contract's `apps.env`,
    before and after: exit 0, 16 OK lines and one note.
- **The README's diagram and overview, and section 2, on 2026-10-24**, read
  against the stacks, the firewall template, `scripts/lib.sh` and
  `.env.example`, and against the gateway's view of this VM, not run:
  - every node, edge and label held as the code has them: the two networks
    with their bridges, ICC and members, ports 8080 to 8086, the web as TCP
    80 and 443 and UDP 443 to public addresses, DNS to `DNS_SERVERS` and
    nothing else at home, and the drops within each bridge and between the
    two; and each route's host, chain and port, each monitor's path and
    profile and the SearXNG tile, as the gateway's `apps.yaml.tmpl`,
    `monitors.yaml.tmpl`, `services.yaml.tmpl` and docs/04-services.md
    have them. Nothing was changed;
  - `validate.sh` on a copy of the tree with the contract's `apps.env`,
    before and after this record: exit 0, 16 OK lines and one note.

- **The pin moves of 2026-10-27**, each image pulled through the test host's
  Docker Hub mirror and run beside the pin it replaces with the stack's
  flags, ports on loopback. The test host gives containers no DNS, so no
  engine and no watch reached the web, and its kernel has no IPv6:
  - read before: Docker Hub's tags, SearXNG's 3 builds since the pin, the
    newest with `latest`'s digest, its index digest the same on GHCR;
    IT-Tools' one release, `stable`'s; changedetection.io's one, `latest`'s.
    SearXNG's 3 commits were read in a clone of upstream's history,
    IT-Tools' 30 in one of the fork's, and changedetection.io's 55 from
    0.60.9 in one of its own, beside its release notes (section 5);
  - changedetection.io 0.60.9 as 2000:2000 with `init`, read-only, with no
    capability and `no_new_privs`, its `/tmp` tmpfs and the stack's
    environment, on an empty datastore: healthy within 16 seconds; `CapEff`
    and `CapBnd` zero and `touch /` refused; schema 33, every file
    2000:2000; its API refused a request without its key, 403, answered one
    with it, 200, and refused a `file://` watch, 400; watches of
    192.168.0.10, 10.1.2.3:8080, 169.254.169.254 and `[::1]:5000` were
    taken, 201;
  - 0.60.10 started over that datastore the same way: healthy within 2
    seconds, with the same capabilities; schema 33 with no update run,
    0.60.9's API key taken and a request without it refused, 403, and a
    `file://` watch refused, 400; a recheck of every watch failed each
    private one, "Fetch blocked: ... resolves to a private/reserved IP
    address", while the default watches failed to connect; 6 watches and 2
    tags kept, every file 2000:2000; Python 3.11.17, requests 2.34.2 and
    urllib3 2.8.0; it stopped with exit 0. At its first start it copied
    `changedetection.json` to `changedetection-0-60-10.json`, 0644 beside
    the original's 0600;
  - SearXNG 2026.10.27-cb74e7f81 and 2026.10.23-629368e40, each as 977:977,
    read-only, with no capability and `no_new_privs`, its three tmpfs and
    this `settings.yml`: `/healthz` answered 200 within a second; a search
    answered 200, every engine unreachable; `/config` showed the limiter
    off; the autocompleter answered 200 in 4 ms; Python 3.14.8 and OpenSSL
    3.6.5 in both. With `SEARXNG_SECRET` set to `ultrasecretkey`, the new
    build exited 1, "server.secret_key is not changed";
  - IT-Tools 2026.10.25 and 2026.9.27, read-only as the stack runs them:
    each stopped at start, nginx's `listen [::]:8080` failing with "Address
    family not supported" and the read-only root keeping the entrypoint from
    removing it, as section 7, item 8 has it and the VM's IPv6 prevents
    (section 5). With the root writable, for this test alone, each ran as
    101: `/` answered 200, its healthcheck passed and a missing asset got
    404; 2026.10.25 served the main bundle gzip, 166,107 bytes against
    558,143, with `Vary: Accept-Encoding`, from 2,012 `.gz` copies, and
    2026.9.27 had none;
  - the images compared: changedetection.io's with the same entrypoint,
    command, environment and Python; IT-Tools' with the same account, 101,
    at 549 MB unpacked against 340 MB; SearXNG's with the same Python and
    OpenSSL. docs/01-proxmox.md takes IT-Tools' new size, and
    docs/03-services.md the hosts IT-Tools' tools still reach;
  - `validate.sh` on a copy of the tree with the contract's `apps.env` and
    ShellCheck: exit 0, 16 OK lines and one note, `BACKUP_OFFBOX_REMOTE`
    empty, line for line as before the moves.

- **IT-Tools read-only, on 2026-10-27**, the run the pin moves of that day
  could not make: both tags through Compose on `stacks/tools.yaml` as
  written, with the contract's `apps.env` but `VM_APPS_HOST` 127.0.0.1,
  `apps_ingress` made as `host-prep.sh` makes it, and an override mounting,
  read-only over `/etc/nginx/conf.d/default.conf`, the image's own baked
  file with its one `listen [::]:8080` line taken out, as BentoPDF's and
  PrivateBin's were on 2026-10-22 (section 7, item 8):
  - 2026.9.27 and 2026.10.25 each healthy, read-only, with every capability
    dropped and `no-new-privileges`, as 101 with `CapEff` and `CapBnd` zero,
    and `touch /` refused; `/` answered 200 with
    `Cross-Origin-Opener-Policy: same-origin` and
    `Cross-Origin-Embedder-Policy: require-corp`, a deep link 200 from the
    single-page fallback, and a missing asset 404;
  - 2026.10.25 served its main bundle gzip with `Vary: Accept-Encoding`,
    558,143 bytes before it, and 2026.9.27, whose bundle is 817,091 bytes,
    served none; each start logged the entrypoint's info lines, the
    read-only `/etc/nginx/conf.d` kept as baked, and nothing at `emerg` or
    `error`.

- **The pin moves of 2026-10-30**, ConvertX v0.20.0 and SearXNG
  2026.10.30-ffa88e3ba, each image pulled through the test host's Docker Hub
  mirror and run beside the pin it replaces with the stack's flags, ports on
  loopback. The test host gives containers no DNS, so no engine reached the
  web:
  - read before: ConvertX's 43 commits since v0.19.0 in a clone of
    upstream's history, its Dockerfile and entrypoint at both tags, and
    every file its comments here cite, now under `src/` as TypeScript where
    v0.19.0's image ran the built `dist/`; SearXNG's 11 commits since the
    pin, and the builds since on GHCR and Docker Hub, the newest at one
    index digest on both (section 5);
  - ConvertX v0.19.0 as 2000:2000 with `init`, read-only, with no capability
    and `no_new_privs`, its `/tmp` tmpfs, the stack's environment and
    `config/static/convertx/soffice` mounted read-only, from an empty data
    directory: healthy within a second; `/` sent an anonymous visitor to
    `/setup` until the first account was made, and to `/login` after;
    `/register`, and a second account posted to it, sent to `/login`;
    LibreOffice and ImageMagick each converted a file, owned 2000:2000; and
    a restart kept the session;
  - v0.20.0 over that data, the same way: healthy at once; v0.19.0's session
    still valid, and the account signing in; the same answers for `/`,
    `/register` and a second account; `command -v soffice` the wrapper, with
    `/usr/bin/soffice` and `flock` there; `/app/convertx` running as 2000
    with no capability and `no_new_privs`; LibreOffice, ImageMagick, pandoc,
    calibre, Inkscape and ffmpeg each converted a file, 0664 and 2000:2000;
    a restart kept the session. It logged Inkscape's two GTK warnings alone.
    The image is 5.6 GB unpacked, as v0.19.0's;
  - SearXNG 2026.10.27-cb74e7f81 and 2026.10.30-1cd13d98d, each as 977:977,
    read-only, with no capability and `no_new_privs`, its three tmpfs and
    this `settings.yml`: `/healthz` answered 200 within 2 seconds; a search
    answered 200, every engine unreachable; `/config` showed the limiter
    off; the autocompleter answered 200; Python 3.14.8 in both,
    python-dateutil 2.9.0.post0 and curl_cffi 0.16.3 against 3.0.0 and
    0.17.0. With `SEARXNG_SECRET` set to `ultrasecretkey`, the new build
    exited 1, "server.secret_key is not changed";
  - 2026.10.30-ffa88e3ba, the pin, two commits of upstream's CI past
    1cd13d98d and at one index digest on Docker Hub and GHCR, run the same
    way: `/healthz` 200 within 3 seconds, a search 200, the limiter off, the
    autocompleter 200, Python 3.14.8; with `ultrasecretkey`, exit 1;
  - `validate.sh` on a copy of the tree with the contract's `apps.env` and
    ShellCheck: exit 0, 16 OK lines and one note, `BACKUP_OFFBOX_REMOTE`
    empty, as before the moves.
- **The pin moves of 2026-11-03**, BentoPDF 2.8.11 and SearXNG
  2026.11.2-cccbc9e15, each image pulled through the test host's Docker Hub
  mirror, its index digest the same on GHCR, and run beside the pin it
  replaces with the stack's flags, ports on loopback; the test host gives
  containers no DNS, so no engine reached the web:
  - read before: BentoPDF's 88 commits since 2.8.10 in a clone of its
    history, its Dockerfile, nginx file and start scripts at both tags, and
    both images' sites copied out; SearXNG's 5 commits since the pin, and
    the builds since on Docker Hub and GHCR (section 5);
  - BentoPDF 2.8.10, then 2.8.11, as 101:101, read-only, with no capability
    and `no_new_privs` and its three tmpfs, each on its own nginx file less
    the `[::]` listen this kernel lacks: healthy at once, nginx's master and
    worker as 101 with no effective capability, each start logging the same
    scripts and no error; `/` answered 200 with the same COOP, COEP,
    `X-Frame-Options`, Content-Security-Policy and the rest, `max-age=300`
    where 2.8.10 sends 3600; a script asset and the merge and compress pages
    answered 200; `/pdf-to-docx`, `/en/` and `/merge-pdf/` answered 301 as
    before; `/tools`, 200 at 2.8.10, answered 301 to `/`, and `/docs`, 301
    at 2.8.10, answered 200; `/sw.js` came `no-cache`. The sites name the
    same hosts in their code but `polar.sh`, `tools.pdf24.org`,
    `www.ilovepdf.com` and `your-domain.example`, each a link in a page of
    documentation or the blog, and `ko-fi.com`, gone; upstream's CORS proxy
    is still used on bentopdf.com alone; and compression's WebAssembly is
    served from the site's own `/assets`;
  - BentoPDF 2.8.11 in Chromium, run as above: the home page and the merge
    tool cross-origin isolated. The merge loads its engine, CoherentPDF
    2.5.5, from `cdn.jsdelivr.net` as it first runs, as 2.8.10 does and
    docs/03-services.md says; with that host refused by the test host's
    proxy, it failed in its worker. With the copy the image carries served
    in that file's place, it merged two one-page PDFs into one of two pages,
    in order, with no error, and no page asked any other host for anything;
  - SearXNG 2026.10.30-ffa88e3ba and 2026.11.2-cccbc9e15, each as 977:977,
    read-only, with no capability and `no_new_privs`, its three tmpfs and
    this `settings.yml`: `/healthz` answered 200 within 2 seconds; a search
    answered 200, every engine unreachable; the autocompleter answered 200;
    `/config` showed the limiter and public mode off and the same 81 of 261
    engines on, by name, ReaderFunded among neither; Python 3.14.8 in both.
    With `SEARXNG_SECRET` set to `ultrasecretkey`, the new build exited 1,
    "server.secret_key is not changed";
  - the images as Docker holds them unpacked: BentoPDF 2.8.11 736 MB and
    SearXNG 387 MB, so the core's four now take about 1.9 GB and every
    profile's 9.3 GB, where docs/01-proxmox.md said 1.3 and 8.8 GB, sums
    from before IT-Tools grew to 549 MB on 2026-10-27; the page now says
    so;
  - the architecture, read as on 2026-10-24: the README's diagram and
    overview and section 2 held as the stacks, the firewall template,
    `scripts/lib.sh` and `.env.example` have them, the two networks with
    their members, ports 8080 to 8086 and the egress of each, as did the
    gateway's routes, monitors and tile for this VM. Nothing there changed;
  - `validate.sh` on a fresh copy of the tree with the contract's
    `apps.env`, ShellCheck on the path: exit 0, 16 OK, no FAIL and its one
    note, as before the moves.
- **jsDelivr removed, 2026-11-03**, as the owner asked: BentoPDF built here
  with every file its tools loaded from there, and IT-Tools' sources set in
  two files of this repository (section 5's rows):
  - read before: BentoPDF 2.8.11's WebAssembly provider, Tesseract runtime,
    editor fonts, service worker and policy, whose addresses are fixed when
    its image is built or set by each browser for itself; its air-gap path
    (`scripts/prepare-airgap.sh`); each package those addresses name, on
    npm, and in them the jsDelivr defaults of tesseract.js's worker, which
    the build rewrites, and of Pyodide, which PyMuPDF replaces with its own
    `assets/`. IT-Tools 2026.10.25's assets: `tools-settings.json` and
    `tools-filter.json` read at its root, the converter's `url`, OCR's
    `lang-url`, its offline mode, and My IP's `iplookup.js`; Monaco, the
    ONNX runtime and Tesseract's worker and core ship in the image;
  - the 14 tarballs fetched from npm's registry and checked against its
    sha512, then pinned by sha256 in `images/bentopdf/Dockerfile`: 209 MB,
    294 MB unpacked, the editor's seven font packs 158 MB of it;
  - BentoPDF built with a test origin, then through `stacks/tools.yaml` from
    a copy of the tree with the contract's `apps.env`: 60 seconds, a cached
    rebuild 1 second, upstream's 736 MB with one layer of 310 MB, 1.27 GB in
    all, the provider naming `https://pdf.home.contract.dev/npm/`. The
    build's own checks refused two builds before it passed, naming a
    CommonJS file the rewrite skipped and the policy's copy in `_headers`;
    `smoke.sh`'s loop found all 14 packages and the policy no jsDelivr;
  - BentoPDF as 101:101, read-only, with no capability, its three tmpfs and
    the test-only nginx file, in Chromium with `pdf.home.contract.dev`
    routed to it: the pages cross-origin isolated; merge made one PDF of two
    pages, in order; PDF to text, through PyMuPDF, read the page's line;
    PDF/A, through Ghostscript, and compression each kept it; OCR, through
    Tesseract with English ticked, read "Scanned receipt 4821"; no request
    went to jsDelivr, and the one other host asked, `rawcdn.githack.com`
    for OCR's text-layer font, was refused by the test host's proxy. Served
    from 127.0.0.1 instead, the page's policy refused the engines at the
    household's origin, which shows it admits no other;
  - IT-Tools with the stack's flags, the two files mounted and its
    test-only nginx file, in Chromium: it served both as the repository
    holds them; My IP was gone from the list and from its own address; the
    currency converter asked `latest.currency-api.pages.dev`, refused here;
    a tool on Monaco loaded its editor from the image; OCR read "Scanned"
    in English from the image's data; no request went to jsDelivr; a
    language the image lacks was answered with the site's page;
  - six breakages each failed `validate.sh` as meant: BentoPDF's tag apart
    from its Dockerfile, `pull_policy` dropped, an `ADD` without its
    checksum, `ORIGIN` on another host, the converter's rates from
    jsDelivr, and My IP shown with its filter unmounted;
  - `validate.sh` on a fresh copy of the tree with the contract's
    `apps.env`, ShellCheck on the path: exit 0, 16 OK, no FAIL and its one
    note, as before.

- **The rest of jsDelivr removed, 2026-11-03**, as the owner asked:
  SearXNG's tracker rules and its icon engines, changedetection.io's diff
  page, and BentoPDF's service worker (section 5's rows):
  - read: every image of this stack, file by file, for jsDelivr's name.
    PrivateBin's holds none. Inert: ConvertX's is one TeX package,
    CyberChef's are defaults its OCR replaces with the image's own paths,
    and IT-Tools' are the defaults its settings and its own copies of
    Monaco, the ONNX runtime and Tesseract override, My IP's left hidden,
    and the tools' descriptions. Its worker precaches neither of its two
    settings files, so no browser keeps upstream's. Live: SearXNG asking
    jsDelivr for the tracker rules at each start, three engines any browser
    could turn on,
    and the diff page's two scripts. BentoPDF's worker kept upstream's
    files by their names, so a browser that used it before would run code
    the policy now refuses, and see the tools fail;
  - built through the stack's files from a copy of the tree with the
    contract's `apps.env`: all three in 93 seconds, again in 2; SearXNG's
    and changedetection.io's layers a few hundred kilobytes; every
    directory written kept upstream's owner and mode. SearXNG's compiled
    module was remade in upstream's mode, an unchecked hash, without
    jsDelivr;
  - SearXNG with the stack's flags and settings: healthy, searching; its
    rules asked of ClearURLs' two hosts alone, refused here, and none of
    jsDelivr; of its 348 engines none whose data jsDelivr serves;
  - changedetection.io with a watch of a stand-in page, seen twice, its
    test container allowed private addresses: both scripts answered 200 as
    JavaScript; in Chromium the diff page took them from itself, each
    loaded, and no other host was asked. html2canvas could not draw the
    page's `color()` styles, as upstream's same release cannot;
  - BentoPDF rebuilt: its worker named `bentopdf-v13-vm1` and asked nginx
    again for a file it lacked, the navigation's fetch untouched; final
    test as before, the five tools each worked, the browser asking jsDelivr
    for nothing;
  - `validate.sh` on six broken copies, each failing as meant: SearXNG's
    and changedetection.io's tags apart from their Dockerfiles, either
    pullable, a script fetched with no checksum, and an icon engine left
    in. Then on a fresh copy of the tree: exit 0, 16 OK, no FAIL and its
    one note.

- **What remained, resolved, 2026-11-03**, as the owner asked: SearXNG's
  rules asked of GitHub first, My IP back in IT-Tools with its data from
  its own image, and BentoPDF's Noto fonts from its image, not githack
  (section 5's rows):
  - read: BentoPDF's font loader, `assets/font-loader-*.js`, names 27 fonts
    on `rawcdn.githack.com`, at commit f8d1575 of googlefonts' `noto-cjk`
    and ffebf8c of `noto-fonts`, for its OCR's text layer and its three
    editors; each fetched from GitHub's raw host at the same commit was a
    font, none a Git LFS pointer. IT-Tools loads `iplookup.js` as a module
    only from My IP's page, fetches `4.idx` and then the block the address
    falls in beside its `TOP_URL`, and its worker caches same-origin
    scripts for 30 days; three more of its files name jsDelivr, all inert:
    the English descriptions, the converter's default its settings
    override, and Data Faker's portrait addresses, written out as text;
  - built through the stack's files from a copy of the tree with the
    contract's `apps.env`: 16 seconds, again in 1. BentoPDF's layer is now
    380 MB, 1.39 GB in all, its 27 fonts 67 MB; IT-Tools' a few
    megabytes, upstream's owners and modes kept. IT-Tools' build stopped
    on its own check at first, naming the three inert files above, which
    were read and allowed by name. Both GitHub addresses, the rules' and
    Bazarr's announcements', answered from this host;
  - IT-Tools with the stack's flags and its settings mounted, in Chromium
    with ipify's two answers stubbed: My IP back in the list; its page
    showed 8.8.8.8 and 2001:4860:4860::8888, US, United States and NA;
    its data came from `npm/@iplookup/country-extra/` on the site, and no
    request went to jsDelivr;
  - BentoPDF's five tools as before, each working, the browser asking no
    host but the site, githack no longer among them;
  - a browser moved from upstream's BentoPDF to this image at one origin,
    `https://pdf.test` on 443, with a test CA trusted in a profile of its
    own (BentoPDF registers no worker on `localhost` or a port): upstream's
    worker, `bentopdf-v13`, cached 46 files, its engines' and Tesseract's
    scripts naming jsDelivr. With the image changed under it, the new
    worker announced itself and reloaded the page; afterwards one cache,
    `bentopdf-v13-vm1-static`, and the same two scripts, by the same
    names, naming the site's own `/npm/`;
  - `validate.sh` on six broken copies, each failing as meant: IT-Tools'
    tag apart from its Dockerfile, pullable, its data with no checksum, a
    font from githack, a font from a branch rather than a commit, and
    upstream's IT-Tools again. Then on a fresh copy of the tree: exit 0,
    16 OK, no FAIL and its one note.

- **No outside host for BentoPDF, and no public proxy for IT-Tools,
  2026-11-05**, as the owner chose (section 5's rows):
  - read: Google's font hosts are named in one file of BentoPDF's, its PDF
    editor's bundle, in an `@import` placed after other rules; in Chromium
    the editor drew with it in its stylesheet and asked Google for nothing.
    Upstream's CORS proxy is named only by the signing tools, which use it
    on `bentopdf.com` alone. IT-Tools' code names `cors.outils-libre.org`
    in the Short URL expander alone, its descriptions aside;
  - BentoPDF built from a copy of the tree with the contract's
    `apps.env`: its policy `style-src 'self' 'unsafe-inline'`, `font-src
    'self' data:`, `connect-src 'self' blob:`, no `https://` source left,
    and no file but its documentation naming Google, githack or jsDelivr;
    the editor's stylesheet without the import, still naming Open Sans; no
    host but the site asked from the editor, the signing tool or the
    watermark tool; the five tools as before, each working;
  - IT-Tools with both files mounted, in Chromium: the expander gone from
    the list and answering 404 at its address; My IP showing 8.8.8.8 as
    US; the converter asking its Cloudflare copy. With upstream's empty
    filter, the expander opened with `//cors.outils-libre.org` filled in;
  - `validate.sh` on three broken copies, each failing as meant: a filter
    hiding nothing, one hiding My IP too, and the file unmounted. Then on a
    fresh copy of the tree: exit 0, 16 OK, no FAIL and its one note.

- **The pin moves of 2026-11-06**, on the owner's request for every service
  at its newest release, with the architecture reviewed (section 7, item
  28): changedetection.io 0.70.2, PrivateBin 2.1.1, SearXNG
  2026.11.5-3e95f6cd2 and Alpine 3.24.4 (section 5's rows for each); every
  other pin was current. Run with Docker 29.8.2, removed afterwards:
  - `images/changedetection` and `images/searxng` built through
    `stacks/extras.yaml` and `stacks/search.yaml` from copies of the branch's
    base and of the tree with the contract's `apps.env`, about 50 seconds
    each; at 0.70.2 the diff page's two tags pointed at its own
    `static/js`, and SearXNG's list asked GitHub, then ClearURLs, and named
    no jsDelivr;
  - changedetection.io as the stack runs it, a stand-in page on a test
    network and `ALLOW_IANA_RESTRICTED_ADDRESSES=true` for the test alone:
    0.60.10 from empty made its key, refused the API without it, 403, and
    took a watch of the page; 0.70.2 over that datastore, with
    `DISABLE_MCP=true`, took the same key, kept the three watches, saw the
    page change, and served both scripts, which its diff page in Chromium
    loaded from itself, no other host asked. Asked of it, `/mcp/v1` and
    the OAuth routes had no handler, the well-known addresses 404 and the
    others 405; without `DISABLE_MCP` the server answered 404, "switched
    off", and the OAuth routes 404, each registered. Both ran as 2000 with
    no capability, and 0.60.10 and 0.70.2 alike stopped only at Docker's
    `SIGKILL`, 20 seconds on. In this Chromium, html2canvas 1.4.1 could
    not draw the page at 0.60.10 or 0.70.2, "an unsupported color
    function", so the diff's save-as-picture fails here as it would with
    jsDelivr's copy, the same file;
  - SearXNG at both builds, as the stack runs it: `/healthz` 200 in a
    second, a search 200, 81 of 258 engines on, each engine failing to
    resolve with no route out;
  - PrivateBin 2.1.0 then 2.1.1 over its data, each with its tree's
    `conf.php`, in Chromium. 2.1.0's page made a document but threw a
    TypeError, reading `state`, before showing its discussion; 2.1.1's
    showed that document, took a comment on it and showed it, then made a
    document of its own and a comment on that, no other host asked. Sent
    by hand to 2.1.1, a comment sealed with no IDs, as 2.1.0's page sealed
    them, and one sealed for another document were refused, "Invalid
    data.", and one sealed for its own taken;
  - Alpine 3.24.4: `smoke.sh`'s probe commands, as selfhost-media's
    section 8 records for the same day, answered as 3.24.3's;
  - `validate.sh` on five broken copies, each failing as meant:
    `DISABLE_MCP` unset or false, and `discussionrequireauthenticatedids`
    gone, false or commented out. Then on a fresh copy of the tree: exit 0,
    16 OK, no FAIL and its one note.

Read, not run:

- SearXNG fetching ClearURLs' rules, with no route out here; both GitHub
  addresses answered from this host instead.
- CyberChef 11.5.0 and the three nginx images on their own configurations,
  and the VM's kernel IPv6 (section 7, items 7 and 8).
- A Debian 13 VM, systemd firing the timers and catching them up after a
  night the VM was off, `OnFailure=`, the journal, `nftables.service` and
  `br_netfilter` at boot, `live-restore` and the log options in force, and
  a Proxmox host (section 7, item 17).
- `make setup` as one command, run by an operator account through `sudo`,
  and `make reload` as a whole: in the stand-in house each step ran on its
  own, the operator's as uid 1500 and root's by hand; `firewall.sh --check`
  and the stack step's handling of profiles, which `make reload` runs, ran
  apart. `backup-push.sh`, `alert.sh` and `check-tags.sh` were not run in
  the house.
- `smoke.sh`'s IPv6 check as the VM runs it: here and in the stand-in
  house, only its branch for an interface with no IPv6 address ran. Its
  failure for a `LAN_IF` that does not exist, from 2026-10-16, ran only
  here, cut from the script and run alone (section 8); its ping of
  `ff02::1`, and both its failures, `ping` not installed and a LAN host
  answering, ran only against stand-ins for `ip` and `ping` (section 7,
  item 25). Also never exercised: a container running unhealthy, SearXNG
  answering 200 without its results page, and `/config` reporting the
  limiter on as JSON (with the limiter on, `curl` got 429 first).
- `smoke.sh`'s default trace, `https://1.1.1.1/cdn-cgi/trace`, and its
  canary at 1.1.1.1's 53, from the VM itself: the host's own traffic was
  never routed into the house, so a trace over HTTP stood in for the first,
  and the second stayed unverified.
- ConvertX's own server converting two jobs' documents through the wrapper
  at once: on 2026-10-30 it converted through it one job at a time (above),
  and the lock's taking them in turn was run with `soffice` alone.
- The gateway end to end: Traefik ran in the stand-in house with the
  gateway's routes and none of its middlewares, so Authentik's outpost,
  forward authentication and the gateway's 418 `recovery-refused` were
  never in front of the stack; and no browser, so SearXNG's OpenSearch and
  suggestions behind it, BentoPDF's cross-origin isolation in Safari and
  IT-Tools' framed subnet calculator were not tried.
- `docker0` under the table as Docker uses it: no `docker run` or
  `docker build` ran on it with its present rules loaded, and
  docs/04-security.md's two checks of it were written, not run; bridges in
  scratch namespaces stood for it (above).
- SearXNG's image proxy fetching from the web, or with the stack's flags
  alone: SearXNG makes no outgoing request over plain HTTP, and the
  stand-in's certificate was one it does not trust, so in the house every
  image failed before it was fetched; on 2026-10-17, 2026-10-22 and
  2026-10-23 it fetched from its own loopback, given a test CA (above).
- `check-tags.sh --min-age` dating a GHCR image by its config, the path
  CyberChef's images need: the test host is refused GHCR's blob host, so
  it ran only to that refusal. Nor was the Pi's timer run, or the
  dashboard that merges the documents.
- SearXNG 2026.10.23-629368e40's smaller CA bundle against the engines and
  the image hosts themselves: whether any site the household searches
  still sends a chain ending only at one of the 49 e-mail roots its base
  dropped was not seen, since no real chain reached the test host
  (section 5).
- Real search engines, the real 1.1.1.1 answering TCP 53 from the home's
  address, and B2 or S3.
- changedetection.io's install as a phone app, new in 0.60.8 and the same in
  0.60.9 and 0.60.10, behind the gateway: no browser fetched its manifest or
  registered its service worker through forward authentication (section 5).
- apprise 2.0.1 sending to a real service, or taking a notification URL a
  member saved under 1.x, and changedetection.io 0.60.9 reading again a
  price stored wrongly before: its notifications went to a listener on its
  own loopback alone, and no watch fetched a page (section 5).
- BentoPDF 2.8.10 in a browser: its narrower Content-Security-Policy, its
  service worker's new cache, the renamed tools, and the signature and
  timestamp tools that reach no proxy here (section 7, item 3) were read in
  the image and asked of its nginx, not tried in a browser. Its two
  advisories were unpublished, so what they fix was read in its one
  security commit alone (section 5).
- PrivateBin's page in a browser before 2.1.1: at 2.1.0 a client encrypting
  as the page does drove its API, and at 2.1.1 the page itself made
  documents and comments (above); no attachment was made through it.
- The probe on alpine 3.24.3 against the real 1.1.1.1, the Pi and the
  resolvers: its functions ran against stand-ins on a scratch bridge.
- IT-Tools 2026.10.25 in a browser, and on its own nginx file unchanged: no
  browser tried its generators, the runtimes it now serves itself or its
  gzip copies through the gateway, and it ran read-only only on a copy of
  its nginx file less the `[::]` listen this test kernel lacks (section 7,
  item 8).
- changedetection.io's notifications and a `regex_replace` in one: none was
  sent at 0.60.10 or 0.70.2, and the ten-second limit was read, not run
  (section 5).
- BentoPDF and IT-Tools behind the gateway; BentoPDF's editor writing text
  in each script, and its service worker, whose script the test's routing
  did not reach; and any of it in Safari.

- **The Proxmox VM's page checked, on 2026-11-07**, as the owner asked,
  beside the media VM's, whose docs/records.md has the run: every package
  docs/01-proxmox.md installs exists at Debian 13.7's version, and
  `qemu-guest-agent`'s unit is static, started by udev, so the page now
  starts it rather than enabling it. Section 4 and its decisions row now
  follow the host's weekly dump of the whole VM (the gateway's
  docs/08-proxmox.md, section 12), and docs/02-install.md names
  `ADMIN_SSH_KEYS`. Not run: a Proxmox host.

- **The VM's own packages pinned and installed by setup, on 2026-11-07**, as
  the owner asked for every host: `setup.sh`'s first step, `packages`, and
  each `make reload` run `../tools/host-packages.sh`, which installs Docker's
  engine, containerd and plugins at the exact versions
  `../tools/host-packages.txt` names, held there, and Debian's packages at
  their floors; `make smoke` fails one not at its version. docs/02-install.md
  and docs/01-proxmox.md install nothing by hand but what cloning needs.
  Run as the gateway's docs/records.md, section 7y, records, on Debian 13.7
  as the media VM: a fresh install, a second run with nothing to move, the
  engine moved within a minor release and across one under running
  containers, each refusal, and Debian's `docker.io` replaced on request.
  Not run: on this VM.

- **Every pin at its newest release, on 2026-11-13**, as the owner asked:
  SearXNG to 2026.11.12-de722ab1b of 2026-11-12 and changedetection.io to
  0.70.3 of 2026-11-09, each rebuilt here. Docker's packages moved with
  every host's (the gateway's docs/records.md, section 7z); PrivateBin,
  ConvertX and the three tools are current. SearXNG is younger than the
  three days `make check-tags` waits, and moved now as asked. From
  2026.11.12 its Wikipedia, Wikidata and OpenStreetMap engines need
  `general.contact_url`: `SEARXNG_CONTACT_URL` in `.env`, required, with
  `outgoing.useragent_suffix` a single space so that Wikimedia alone is sent
  it, as the owner chose (docs/decisions.md). Two statements that
  changedetection.io takes any certificate, in `stacks/extras.yaml` and
  docs/04-security.md, had been wrong since the image built here began
  checking them on 2026-11-06, and now say what it does. Run, on a test host
  with Docker 29.9.2, removed afterwards, each with the stack's flags:
  - SearXNG as built here, with `mailto:household@example.org`: healthy in
    2 seconds and every engine loaded; Wikipedia's and Wikidata's
    User-Agent `SearXNG/2026.11.12+de722ab1b household@example.org`, every
    other engine that names itself `SearXNG/2026.11.12+de722ab1b` alone; its
    first fetch of the tracker rules asked GitHub. Without the contact, the
    Wikipedia, Wikidata and OpenStreetMap engines refused to load, which
    `validate.sh` now fails first. No search reached Wikimedia: it would have
    carried the test's contact.
  - changedetection.io 0.70.3 as built here, from empty as 2000: healthy in
    2 seconds, no watch of its own, `/mcp/v1` and the OAuth discovery 404,
    `verify=True` twice in its fetcher, and a watch on an HTTPS stand-in
    under a self-signed certificate refused, `CERTIFICATE_VERIFY_FAILED`,
    with nothing recorded. `ALLOW_IANA_RESTRICTED_ADDRESSES` was true for
    that run alone, since the stand-in's address is private.
  - `validate.sh --strict --pull` under Compose 5.7.1 in Ubuntu 26.04, as CI
    now runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM; a search through Wikipedia.
- **Every pin at its newest release again, on 2026-11-16**, as the owner
  asked once the round of 2026-11-13 had merged: SearXNG to
  2026.11.15-2d500cb6b of 2026-11-15, rebuilt here; the rest is current.
  It is younger than the three days `make check-tags` waits, and moved now
  as asked. Read: its 8 commits (docs/decisions.md, its row), none touching
  the contact, the User-Agent or the tracker list, and every citation here
  moved. Run, on a test host with Docker 29.9.2, removed afterwards, with
  the stack's flags:
  - SearXNG as built here, with `mailto:household@example.org`: healthy in
    3 seconds, 81 of 257 engines enabled as before; Wikipedia's and
    Wikidata's User-Agent `SearXNG/2026.11.15+2d500cb6b
    household@example.org`, every other engine that names itself
    `SearXNG/2026.11.15+2d500cb6b` alone; its first fetch of the tracker
    rules asked GitHub, then ClearURLs' two hosts, each refused by the
    test host's proxy. Without the contact, the Wikipedia, Wikidata and
    OpenStreetMap engines refused to load, as before.
  - `validate.sh --strict --pull` under Compose 5.7.1 in Ubuntu 26.04, as CI
    runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM; a search through Wikipedia or DuckDuckGo.
- **Every service given a PID limit, on 2026-11-16**, the security
  audit's finding 7 (../docs/security-audit-2026-11-16.md), as the owner
  left it to the session that made it: 2048 on all seven, from each stack
  file's `x-hardening`, held by `validate.sh` (docs/decisions.md, its
  row), with `apps-health.timer` naming any container past
  `HEALTH_PIDS_PCT`, 75 per cent, of its limit. Measured first on a test
  host with 4 vCPUs, each image started with Docker's defaults and the
  least each needs, its tasks, threads included, read six to eight times
  over about half a minute (the gateway's docs/records.md, section 7ac, gives
  the estate's): ConvertX 8 at rest, and SearXNG 8 once its server was
  bound to IPv4. `validate.sh` failed with the limit taken out of
  `tools.yaml`'s `x-hardening`, naming BentoPDF, CyberChef and IT-Tools.
  Not run: on this VM, or ConvertX converting.
- **Every pin at its newest release a third time, on 2026-11-19**, as the
  owner asked: SearXNG to 2026.11.19-368baa340 of that day, rebuilt here,
  and PrivateBin 2.1.1 to its rebuild of 2026-11-19, new images for amd64
  and arm64 under the same tag. Docker Engine 29.10.0 and Compose 5.8.0
  come with the VM's next `make reload` (the gateway's docs/records.md,
  section 7ae). SearXNG's build is younger than the three days
  `make check-tags` waits, and moved now as asked; Renovate, which could
  never have proposed one, now orders its builds by their date (the same
  record). Read: SearXNG's 7 commits (docs/decisions.md, its rows), none
  touching the contact, the User-Agent, the limiter or the tracker list,
  and every citation here moved. Run, on a test host with Docker 29.9.2,
  removed afterwards, with the stack's flags:
  - SearXNG as built here, with `mailto:household@example.org`: healthy in
    3 seconds, 81 of 257 engines enabled as before; Wikipedia's and
    Wikidata's User-Agent `SearXNG/2026.11.19+368baa340
    household@example.org`, every other engine that names itself
    `SearXNG/2026.11.19+368baa340` alone; a search page answered 200 with
    no network. Its first fetch of the tracker rules asked GitHub, then
    ClearURLs' two hosts, each refused by the test host's proxy. Without
    the contact, the Wikipedia, Wikidata and OpenStreetMap engines refused
    to load, as before.
  - PrivateBin's rebuild under Compose from this tree, `VM_APPS_HOST`
    127.0.0.1, `apps_ingress` and `apps_direct` made bare, and an override
    mounting, read-only over `/etc/nginx/http.d/site.conf`, the image's own
    file with its one `listen [::]:8080` line taken out, which this test
    kernel lacks (section 7, item 8): healthy in 6 seconds as 2000:2000,
    `conf.php` readable, its page `privatebin.js?2.1.1`. A paste was made,
    its files written as 2000:2000, the next at once refused, "Please wait
    10 seconds between each post.", and one eleven seconds later taken.
    Without the override nginx stopped at start, as section 7, item 8 has
    it.
  - Trivy 0.76.2, HIGH and CRITICAL with a fix: none in either.
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM; a search through Wikipedia or DuckDuckGo.
- **Every pin at its newest release a fourth time, on 2026-11-19 and
  2026-11-20**, as the owner asked: changedetection.io to 0.70.4 and
  BentoPDF to 2.8.12, each of 2026-11-19, each rebuilt here, and younger
  than the three days `make check-tags` waits, moved now as asked; a survey
  on 2026-11-20 found the rest current. Read: changedetection.io in the
  files its rows cite and what changed beside them, a recording of one
  check's traffic that only its MCP server or `HAR_UUID_RECORD` asks for,
  neither here; BentoPDF's engines' addresses, its editor's fonts and its
  image, its nginx moved to 1.31.9 and its site given a funding manifest
  (docs/decisions.md, their rows). Every citation here moved. And the
  gateway now ships `VM_APPS_HOST` empty, so on a gateway installed fresh
  this VM is set there by hand (docs/02-install.md, section 2). Run, on a
  test host with Docker 29.9.2, removed afterwards, each with the stack's
  flags:
  - changedetection.io 0.70.4 as built here, from empty as 2000: healthy in
    2 seconds, no watch of its own, `/mcp/v1` and the OAuth discovery 404,
    `verify=True` twice in its fetcher, and a watch on an HTTPS stand-in
    under a self-signed certificate refused, `CERTIFICATE_VERIFY_FAILED`,
    with nothing recorded and no HAR file written; its diff page's two
    scripts served by itself, 200, and the page naming no jsDelivr.
  - BentoPDF 2.8.12 as built here: the build's own checks passed, and the
    page, a package and a font came from the site, which named neither
    jsDelivr nor githack and whose policy names no other host.
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM; BentoPDF's tools in a browser.

- **Every pin at its newest release a fifth time, on 2026-11-21**, as the
  owner asked, with the round of the gateway's docs/records.md, section 7aj:
  SearXNG to 2026.11.20-cd6d28091, the newest of that day's eight builds,
  and CyberChef to 11.6.0, a security release whose nginx moved to 1.30.7,
  each younger than the three days `make check-tags` waits and moved now as
  asked. Read: each against the files cited here, which hold
  (docs/decisions.md, their rows), every citation here moved. Run, on a
  test host's Docker, removed afterwards:
  - SearXNG as built here, under the stack's flags: healthy in 3 seconds,
    the healthcheck as the stack runs it passing; its tracker rules asked of
    GitHub first, then of ClearURLs' two hosts, all refused by this test
    host's proxy, as before; the new nuget and purili engines disabled.
  - CyberChef 11.6.0, its own image pulled from GHCR this time: its page
    served, 200, nginx 1.30.7, under the read-only root and dropped
    capabilities, no error logged. Gaps item 7 is closed.
  - The day's audit (../docs/security-audit-2026-11-21.md, findings 4 and
    5) read PrivateBin's PHP 8.5.12 and IT-Tools' nginx 1.30.5 against each
    image's configuration: none of their advisories is reached, and each
    waits on upstream (docs/gaps.md, item 29).
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM; a search answered by an engine.

- **Every pin at its newest release a sixth time, on 2026-11-23**, as the
  owner asked, with the round of the gateway's docs/records.md, section 7ak:
  SearXNG to 2026.11.21-c6ee3e9fd, and IT-Tools to 2026.11.22, whose nginx
  1.31.9 closes gaps item 29 for IT-Tools. Read: each against the files
  cited here, which hold (docs/decisions.md, their rows), and every citation
  here moved. Run, on a test host's Docker, removed afterwards:
  - SearXNG as built here, under the stack's flags: healthy in 3 seconds,
    the healthcheck as the stack runs it passing, and its tracker rules
    asked of GitHub first, then of ClearURLs' two hosts.
  - IT-Tools 2026.11.22 as built here, under the stack's flags and on a copy
    of its nginx file without the `[::]` listen this test kernel lacks
    (section 7, item 8): serving in 2 seconds, 200, on nginx 1.31.9, the
    healthcheck as the stack runs it passing, `iplookup.js` asking for its
    data beside itself, the country data and both settings files answering
    200, the service worker's cache under the build's own name, and no
    error logged. On its own file, nginx stopped at start for want of IPv6,
    which the VM's kernel keeps.
  - PrivateBin: its `2.1.1` tag still names the build of 2026-11-19, on PHP
    8.5.12, so gaps item 29 stays open for it.
  - `validate.sh --strict --pull` under Compose 5.8.0 in Ubuntu 26.04, as CI
    runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM. A search answered by an engine, and IT-Tools' new
  tools in a browser.
- **sudo-rs in sudo's place, and Debian 13 the estate's choice for this
  VM, on 2026-11-23**, as the owner asked, with the round of the gateway's
  docs/records.md, section 7al. The host step's OS baseline puts sudo-rs in
  sudo's place once it reads this VM's policy cleanly
  (`../tools/sudo-rs.sh`), and `make smoke` fails until it does. A command
  run as root through it gets the original's umask, so the files the steps
  write keep their modes. docs/01-proxmox.md, section 1, now gives the
  installer's choices: a root password, which only the console takes, the
  operator as the first account and in the group `sudo`, and no software
  but the SSH server and the standard utilities. Run in a Debian 13
  container, as that section records. Not run: on this VM.

- **Every pin at its newest release a seventh time, on 2026-11-27**, as the
  owner asked, with the round of the gateway's docs/records.md, section 7am:
  SearXNG to 2026.11.26-b5605b8f2, and PrivateBin's `2.1.1` rebuilt by
  upstream on PHP 8.5.13, which closes section 7, item 29. Read: each
  against the files cited here, which hold (docs/decisions.md, their rows),
  and every citation here moved. Run, on a test host's Docker, removed
  afterwards:
  - SearXNG as built here, under the stack's flags: healthy within 10
    seconds, the healthcheck as the stack runs it passing, and its tracker
    rules asked of GitHub first, then of ClearURLs' two hosts. Its warnings
    were this test host's: its proxy's certificate refused for those rules,
    a request with no forwarded address, and the limiter's file, which the
    limiter, off here, does not read.
  - PrivateBin's new build beside the build before it, each as the stack
    runs it on a copy of its nginx file without the `[::]` listen this test
    kernel lacks (section 7, item 8): healthy in 2 seconds, a paste written
    as the stack's account, the same client's next refused for ten seconds,
    and no error. On their own file, both stopped at start for want of IPv6,
    which the VM's kernel keeps. Beside PHP 8.5.13 and libxml2, only the AWS
    SDK and Guzzle under `/srv/vendor` changed. Trivy 0.76.2, with its
    database of that day, HIGH and CRITICAL with a fix: 44 CRITICAL and 51
    HIGH in the build before, PHP's and libxml2's, and in the new one no
    CRITICAL and 6 HIGH, libxml2's, which PrivateBin's own code never calls.
  - `validate.sh --strict --pull` under Compose 5.8.1 in Ubuntu 26.04, as CI
    runs it: exit 0, 16 OK, no FAIL.
  Not run: on this VM. A search answered by an engine, and a paste read
  back in a browser.

- **SearXNG at 2026.11.29-254cb8159, on 2026-11-29**, published that day, as
  the owner asked, with the round of the gateway's docs/records.md, section
  7an. Read: its nine commits, data refreshes, translations, the web
  client's build, and certifi 2026.11.20, PyYAML 6.0.4 and granian 2.8.9.
  `searx/settings.yml`, `utils.py`, `webapp.py`, the Wikipedia engine and the
  tracker list are byte for byte the same, and every citation moved. Run,
  built here, with this stack's flags and `settings.yml`, on a test host's
  Docker: healthy in 2 seconds, the healthcheck as the stack runs it
  passing, 80 engines on, the contact in Wikipedia's and Wikidata's
  User-Agent alone, and without a contact those engines and OpenStreetMap
  refusing to load, as before.

- **The open gaps fixed where they can be here, on 2026-11-30**, as the
  owner asked, with the round of the gateway's docs/records.md, section
  7ao. Each change was run as follows, on a test host's Docker unless
  named otherwise, and removed afterwards:
  - The backup on the night the clocks go forward (docs/decisions.md, the
    row on `TZ`'s time). In a Debian 13 test host with systemd 257 as PID 1, its
    own zone UTC: on 2027-10-03 the timer's 02:40 falls on the Monday, and
    its 03:40 on the Sunday, the timer loaded with both. `backup.sh
    --nightly` backed up with only the night before's archive in
    `BACKUP_DEST`, did nothing with that night's there, and refused an
    unknown option. A run with no option backed up regardless.
  - The firewall file's own text held to its table (docs/gaps.md, item
    27). A copy of the template given `table inet f2b-table` and then
    `delete table inet f2b-table`, which leaves the scratch namespace as
    it found it, failed `validate.sh` by the name, and the template passed.
  - SearXNG's two warnings (item 22). With the empty `limiter.toml`
    mounted and the healthcheck sending `X-Real-IP`, the image of
    2026.11.29-254cb8159 under the stack's flags, the healthcheck first,
    logged neither line.
  - A failed push held to its second night (item 14). `alert.sh` against
    a stand-in for `ALERT_URL`: nothing on the push's first failure, an
    alert on its second, and a drill's failure, which nothing holds,
    alerted at once.
  - The time limit on LibreOffice (item 23). In ConvertX v0.20.0's image as
    the stack's account, read-only, with `config/static/convertx/soffice`
    mounted as the stack mounts it: a document converted, a hung `soffice`
    ended at the limit with no `soffice.bin` or `oosplash` left, and the
    conversion queued behind it then ran.
  - The timers and `OnFailure=` under systemd (item 17). In the same kind
    of test host, `schedule.sh` with `ALERT_URL` at a local listener: the
    health timer fired on its own five minutes after start and its check
    passed, and the drill, started by hand with no archive to read, failed
    and reached `alert.sh` through `OnFailure=`, and the listener received
    "apps-drill.service ended with result 'exit-code'".
  - Every file's owner held to the account (item 16), the check as
    `restore.sh` holds it, on archives made as `backup.sh` makes them: a
    tree all the account's passed, 8 entries, and a file of root's deep in
    a tree, one of the account's with root's group, twelve of another
    account's, named ten and the count of the rest, and a tree of root's
    each failed.
  Not run: on this VM.
- **Decided and carried out, on 2026-11-30**, as the owner asked, with the
  round of the gateway's docs/records.md, section 7ao. Items 3 to 6, 15,
  20, 21 and 24 closed by decision, each with its section 5 row or the
  gateway's, and items 1 and 10 by change:
  - changedetection.io's password (item 10). The smoke block against
    upstream's 0.70.4, the image `images/changedetection` builds over, on
    a test host's Docker: on a fresh datastore `/` answered 200 and the
    block failed, naming it, and with a password in `changedetection.json`
    `/` answered 302 to `/login?redirect=/` and the block passed. Read
    beside it: 0.70.4 keeps its settings in `changedetection.json`,
    migrating `url-watches.json`, and its password on Settings, General.
  - IT-Tools' frames (item 1), through the gateway's Traefik as its record
    says.
  Not run: on this VM, or in a browser.
- **A clean install, `make purge` and `make reinstall`, on 2026-12-01**, as
  the owner asked, by `../tools/reinstall.sh`, which the personal VM's
  record says was run in a test host for that VM, rootless as this one is.
  The same run found that `restore.sh` set the directory holding the
  account's home to 0700 as it wrote the marker of an unfinished restore,
  which locked the personal VM's account out of its Podman: here it now
  keeps that directory 0755, as `host-prep.sh` makes it. Not run: on this
  VM's stack.

- **changedetection.io 0.71.1, on 2026-12-02**, of 2026-11-30, younger
  than the three days `make check-tags` waits and moved now as the owner
  asked, with the round of the gateway's docs/records.md, section 7bb. Read:
  its 85 commits from 0.70.4 at the tag, and the code both images run,
  copied out of each (docs/decisions.md, its rows). Every citation here
  moved. Run in this container on Docker 29.9.2, removed afterwards, each
  start with the stack's flags as 2000:2000:
  - Both images built from their Dockerfiles, 0.70.4's from the last
    commit's: Debian 12, Python 3.11.18, requests 2.34.2 and urllib3
    2.8.0 in each, apprise 2.2.0 then 2.3.0, `verify=True` twice and
    `verify=False` nowhere in the fetcher, a fresh datastore's own watches
    off, no jsDelivr in the app and both scripts in its `static/js`.
  - 0.70.4 from empty: healthy after 1 second, no watch, `/` open with no
    password. With a password set in `changedetection.json` as Settings,
    General stores one: `/` with no session sent to `/login?redirect=/`, a
    sign-in answered 302 with two cookies, neither marked SameSite, and `/`
    with them 200, again after a restart.
  - 0.71.1 over that datastore: healthy after 9 seconds on its first,
    unwarmed start. It kept `changedetection-0-71-1.json` beside 0.70.4's
    copy, took `before-update-35-<time>.tar.gz` and
    `before-update-36-<time>.tar.gz` and applied both updates, schema 34 to
    36, and made `notifications/`, every file 2000's. 0.70.4's cookies
    were sent to `/login?redirect=/`. A new sign-in set both cookies
    `SameSite=Lax`, and `/` with them answered 200. The API refused a
    request with no key or a wrong one, 403, and with its key listed no
    watch and an empty notification queue. The diff page's two scripts
    answered 200 with no session.
  - 0.71.1 from empty: healthy after 1 second, with no password `/mcp/v1`,
    both `/.well-known/oauth-*` routes, `/oauth/authorize` and
    `/oauth/token` each 404. With a password, signed in, each 404, and with
    no session each sent to `/login`, as an address that does not exist
    is. `flaskapi_guard` is not installed.
  - With `ALLOW_IANA_RESTRICTED_ADDRESSES` true for this start alone and a
    test CA named in `REQUESTS_CA_BUNDLE`: a watch on an HTTPS stand-in
    under a self-signed certificate refused, `CERTIFICATE_VERIFY_FAILED`,
    with nothing recorded, and one on a stand-in under the test CA fetched
    and recorded. No HAR file was written.
  Not run: on this VM, a notification sent or retried, and its live
  updates in a browser before and after a password change, which were
  read.

- **SearXNG at 2026.12.1-21ec6283b, on 2026-12-02**, of 2026-12-01, the
  newest of three builds since and younger than the three days
  `make check-tags` waits, moved now as the owner asked, with the round of
  the gateway's docs/records.md, section 7bb. Read: its 11 commits.
  OpenStreetMap's labels now load into SearXNG's data cache in `/tmp` when
  the first is asked for, not into each process's memory. Wikidata's queries
  carry a timeout, highlighting no longer doubles a backslash, and the
  bundled data was refreshed. `searx/settings.yml`, `utils.py`, `webapp.py`,
  the cache's code, the Wikipedia engine and the tracker list are byte for
  byte the same, and every citation moved. Run, built here in 7 seconds, with
  this stack's flags, `settings.yml` and `limiter.toml`, in this container on
  Docker 29.9.2: the tracker list asking GitHub first, Python 3.14.8 on Void
  Linux, healthy after 8 seconds, the healthcheck as the stack runs it
  passing, 80 engines on of 258, and a search page 200 with no engine
  reachable. Every label read back after loading in 0.2 seconds, in German,
  French and English, and `/tmp` held 8.2 MB of its 64, where it had held
  0.2. Not run: a search that reaches an engine, on this VM.

- **The copy off the VM against S3, on 2026-12-02**, against SeaweedFS 4.56's
  S3 gateway with versioning on, as the gateway's docs/records.md, section
  7bc, records it, with rclone 1.60.1 and age 1.1.1 as Debian 13 ships them
  and this VM's push and `../tools/offbox-verify.sh` from the tree. The scope
  docs/01-proxmox.md, section 4, gave had every upload refused: rclone 1.60.1
  sends an ACL with each, `private` when none is set, which needs
  `s3:PutObjectAcl`, and reads each upload's head back by the version it
  returned, which needs `s3:GetObjectVersion`. The push now passes
  `--s3-acl bucket-owner-full-control`, and the page grants both,
  `s3:PutObjectAcl` for that ACL alone. Under that scope, the first push sent
  the one archive there was and exited 0, its probe's delete refused. With
  the next archive made, the push caught up to it, exit 0, and a run with
  nothing new probed again, exit 0. The read-back passed, and both copies,
  fetched with the key and decrypted, were their archives byte for byte.
  Under a key that could delete, `--force` pushed and then failed, exit 1.
  After the newest copy was written over with another key, the read-back
  failed, exit 1. Not run: on this VM, or against B2 or AWS itself.
