# PLAN.md

Outstanding work across this directory, [media/](../media) and the
standby's, [standby/](../standby), after
[PR #28](https://github.com/Jadocee/Estate/pull/28) was merged into
`dev` as `e656b4c` on 2026-10-03. It is ordered for an agent to pick up.

AGENTS.md is the design record and wins wherever the two disagree. This file
orders work and says when each item is done. It does not restate why a
decision stands.

**Status, 2026-10-05.** Every Agent item below is struck: done, or done in
code with its operator step in section 0. Every Decision is answered and
recorded in AGENTS.md §5. The agent pass merged into `dev` in all three
repositories on 2026-10-04 (here PRs #30 and #31, the media VM's #10 and
#11, the standby's #1), so the Pi, the Zero and the VM pull it together: the
gateway's `make validate` checks the standby's and the media repository's
parity. What is left is the operator's: section 0 orders this pass's steps,
and section 1's bring-up, M4, section 3's first-run checks on the VM and
section 7's settings stand as before. None of it has yet run on the Pi, the
Zero or the media VM.

---

## How to work this plan

- Read AGENTS.md in both directories first. Their §3 invariants and §5
  decisions stand. A change to behaviour a §5 row describes updates that row
  in the same commit.
- Each item has an owner:
  - **Agent**: code or documentation that can be done and proved in a
    checkout.
  - **Operator**: needs the Pi, the media VM, the router or other hardware.
  - **Decision**: needs the owner's answer first. Do not implement one on a
    guess. Ask, and record the answer in AGENTS.md §5.
- Take one item, or a few in the same file, per branch and pull request.
- Prove every change before committing:
  - `bash -n` and `shellcheck -x -S warning` are clean on every changed
    script.
  - `./scripts/validate.sh` exits 0 with failover off, and again with
    `DNS_VIP` and `STANDBY_LAN_IP` both set.
  - Every new check is shown failing on a crafted input (AGENTS.md §6).
  - With media/ checked out at `../media` and the standby at
    `../standby` (or `MEDIA_REPO` and `STANDBY_REPO` set),
    `validate.sh` also checks both parities. Run it that way for anything
    either reads. The same goes for apps/ and personal/, at
    `../apps` and `../personal` (or `APPS_REPO` and
    `PERSONAL_REPO`).
- A test `.env`: in a scratch worktree, run `./scripts/setup.sh --only env`,
  then give `DOMAIN`, `WG_HOST`, `ACME_EMAIL` and `CF_DNS_API_TOKEN`
  non-placeholder values. It must stay mode 600.
- Nothing here has run on the Pi. A claim about the kernel, nftables 1.1.3,
  iptables 1.8.11, systemd or Docker 29 is verified against the pinned source
  or marked unverified.
- When an item closes, strike it through here, and strike or amend the
  matching AGENTS.md §7 entry with a pointer to the change. An item whose code
  is done but which still needs the Pi, the Zero or the media VM is struck
  once that step is in section 0, and its row names the step.

---

## 0. Operator: after pulling this pass

In this order. Each step names where its detail lives.

1. **L7's live test, on both sides of the pull** (AGENTS.md §7a item 5 gives
   the commands and the expected routers). The gateway branch merged (PR #30)
   before this test ran, so it is still owed. Run it against the running
   Traefik while the Pi still serves the old `HostRegexp` rule. If the Pi has
   pulled already, only the second run remains. Then pull, and add
   `HOMARR_OIDC_CLIENT_SECRET` to `.env`, set to the output of
   `openssl rand -hex 32`: `make validate`, which `make render` runs first,
   and every Compose command refuse to run without it (step 11). Then
   `make render`, which brings in ``Host(`*.${DOMAIN}`)``, and run the test
   again. The pull puts this pass's scripts under the Pi's timers at once:
   with failover configured, `gateway-standby-sync.timer` fails every run
   until step 2 is done, and the daily `gateway-smoke.timer` fails on checks
   later steps satisfy, such as wg-easy's TOTP (step 5). Run steps 1 to 3 in
   one sitting, or stop both timers first
   (`sudo systemctl stop gateway-standby-sync.timer gateway-smoke.timer`):
   step 3's `make reload` starts them again.
2. **With failover configured, the standby first, then the Pi, in one
   sitting** (L6, docs/07-standby.md §9.6, "A standby built before it served
   HTTPS", and drill 10): on the Zero, pull its repository, then
   `make firewall` (keep), `make up`, `make adguard`. Copy only the
   certificate to the Pi's `STANDBY_ADGUARD_CERT`. Every sync fails until
   both are done.
3. **On the Pi**, with `HOMARR_OIDC_CLIENT_SECRET` in `.env` (step 1),
   `make reload`, and type `keep` at the firewall step. This loads B1's
   `ct status dnat` accepts and loopback drop, D1's `IPv6AcceptRA=no`, D2's
   `gw-ddns` rules and B2's switch (off). Inside the 120-second window, run
   the checks in AGENTS.md §7.21. Then the `nft list table ip raw` and `nc`
   checks it lists.
4. **Set the new `.env` values** where wanted, each documented in
   `.env.example`: `CF_DDNS_API_TOKEN` together with `COMPOSE_PROFILES=ddns`,
   since `make validate` refuses either without the other (D2: a token of its
   own, Zone:DNS:Edit on `WG_HOST`'s zone only, docs/01-install.md), and
   `HEARTBEAT_URL` (D8: a healthchecks.io check, period 5 min, grace 10 min,
   alerting outside the house). Delete any `CROWDSEC_ENROLL_KEY` line, which
   nothing reads now. If it held a key, the enrolment it made persists with
   context sharing on, which `make smoke` fails, so run
   `docker compose exec crowdsec cscli console disable context` and
   `docker compose restart crowdsec` (docs/03-security.md). Then
   `make reload`. The Zero gets a `HEARTBEAT_URL` of its own, in its `.env`.
   On the Zero, `make schedule` installs its timer, since the standby has no
   `make reload`.
5. **wg-easy's TOTP, then its password** (D9, B3): after the vpn step, turn
   TOTP on in wg-easy's UI (Account, Enable Two Factor Authentication), then,
   on the same page, change the password (Password, Update Password) to a new
   one kept in your password manager, never in `.env`. Leave
   `WG_ADMIN_PASSWORD` as it is: the copy in the container's environment,
   which Dozzle and Vector can read through their socket proxies, is then a dead
   password, and with TOTP on nothing here logs in with it. A new value in
   `.env` would put the live one back there at the next reload. TOTP alone
   only slows a holder of the password, since 15.5.0 limits no code guesses
   (AGENTS.md §5). `sudo make smoke` fails until TOTP is on, and `make smoke`
   while a password Dozzle and Vector can read still opens the account
   (docs/01-install.md, Post-install step 3).
6. **Authentik** (D5): delete the hand-made LDAP outpost, its application and
   its provider, and take `ldap` out of `MEDIA_PROFILES` in the Pi's `.env`,
   as step 8 takes it out of the media VM's `COMPOSE_PROFILES`
   (docs/01-install.md, Post-install step 4). Deactivate `akadmin` once a
   named administrator exists (§1 below).
7. **AdGuard** (B4): `make adguard-filters`, then read
   `/control/filtering/status` (docs/07-standby.md §11, drill 9): one enabled
   AdGuard DNS filter.
8. **On the media VM** (media/): retire the LDAP outpost as its
   docs/05-operations.md, "A VM that ran the LDAP outpost", gives: remove `ldap`
   from `COMPOSE_PROFILES` and `AUTHENTIK_LDAP_TOKEN` from `.env`, then
   `make reload` (it removes the outpost's container), and uninstall Jellyfin's
   LDAP plugin. Then run `make sso` (M2: seals single-sign-on accounts, signing
   their devices out once, as its docs/04-security.md says). With autobrr on,
   set `AUTOBRR_API_KEY` and run `make seeding` (M6, its docs/02-install.md step
   10). Then run `make validate` and `make smoke`.
9. **B2, only once a second admin path is proven** (a console on the Pi: no
   WireGuard peer reaches sshd): set `TRUSTED_ADMIN_NARROW=1`, apply with
   `dmz-setup.sh`, and log in afresh from `ADMIN_SUBNET` before typing `keep`
   (`.env.example`, docs/06-segments.md §2.1).
10. **Then**, on the Pi, the two checks this pass could not run anywhere else.
    L4-agent-17, whether one AppSec runner can be held: the test in AGENTS.md
    §7.7, from a DMZ host, ending with `cscli decisions delete --ip` for that
    host. And one rotation of Traefik's access log through `logrotate.service`,
    under its sandbox (§7.8): age the log's line in `/var/lib/logrotate/status`
    to an earlier day, `sudo systemctl start logrotate.service`, and see the
    unit succeed, `journalctl -t gateway-logrotate` show no new entry, and a new
    request reach the new `access.log`. Then run `make validate` and
    `make smoke` on the Pi, the Zero and the VM, and `./scripts/client-check.sh`
    from a LAN client. Report anything that differs from AGENTS.md as a §8 row
    or a fix.
11. **Homarr, the household's dashboard** (the media VM's
    docs/02-install.md, "Homarr"). Step 3's `make reload` already rendered
    its route on `chain-household` and applied its two Authentik
    applications. On the media VM: pull, `apt install python3-yaml`, copy the
    Pi's `HOMARR_OIDC_CLIENT_SECRET` into `HOMARR_SSO_CLIENT_SECRET`, add
    `homarr` to `COMPOSE_PROFILES`, and `make reload`. Its image has not run
    anywhere yet, so check it there first: `docker compose ps` shows
    `media-homarr` healthy, `docker top media-homarr` shows every process as
    `PUID`, `docker logs media-homarr` has no permission error, and
    `make smoke` passes. Then on the Pi add `homarr` to `MEDIA_PROFILES`,
    `make reload` (Uptime Kuma watches it from then on) and `make validate`
    with the media directory beside, which compares the secret, the client ID,
    the issuer and the groups. Last, from a LAN client and from a phone on
    WireGuard, open `https://mediahub.${DOMAIN}`: Authentik asks for the second
    factor, a household account lands on the media board and an
    administrator on the admin board, a load with a cold cache shows no 429
    (the browser's network panel, or Traefik's access log for `homarr@file`),
    Homarr's sign-out lands on Authentik's "logged out" page, and
    `./scripts/client-check.sh` finds Homarr's MCP endpoints refused.
12. **The apps and personal VMs** (apps/ and personal/, whose own docs take each
    VM from its Proxmox install). Before pulling, add
    `VM_PERSONAL_HOST=192.168.0.23` to the Pi's `.env`, with its router
    reservation and its exclusion from the DHCP pool (docs/05-router.md). Add
    `APPS_PROFILES=` and `PERSONAL_PROFILES=people,gym`, and
    `ACTUAL_OIDC_CLIENT_SECRET`, `GHOSTFOLIO_OIDC_CLIENT_SECRET`,
    `WALLOS_OIDC_CLIENT_SECRET` and `LINKDING_OIDC_CLIENT_SECRET`, each the
    output of its own `openssl rand -hex 32`. Every Compose command refuses to
    run without the address or a secret. Nametag's client and its profile,
    `circle`, are `make nametag`'s, once the rest is up (personal's
    docs/02-install.md, section 8). Then pull and `make reload`, typing
    `keep` at the firewall step, which adds the personal VM to the drop from
    sshd and wg-easy's API. The reload retires `apps.${DOMAIN}`, whose
    application the blueprint deletes. Its provider, `Apps VM`, stays in
    Authentik serving nothing, so delete it under Applications, Providers. Add
    the couple to `personal` by hand (Directory, Groups, `personal`, Add
    existing user), and once each partner's e-mail address is confirmed as
    theirs, set `email_verified: true` in that account's attributes. Then build
    each VM from its repository, copying the four secrets into the personal VM's
    `.env` as `ACTUAL_SSO_CLIENT_SECRET` and the rest, and each VM's
    `COMPOSE_PROFILES` back into `APPS_PROFILES` and `PERSONAL_PROFILES` here.
    Last, `make reload` and `make validate` with both directories beside, which
    compares their ports, monitors, shared values and clients. Clone each to
    `/opt/selfhost/apps` and `/opt/selfhost/personal`, and give each a `.env` of
    only the lines the comparison reads, at mode 600, never a copy of the VM's
    whole file, whose database passwords, `MONICA_APP_KEY`, never-expiring
    `HOUSEHOLD_TOKEN` and any end-to-end test passwords have no business on the
    host that faces the internet. On the apps VM, `grep -E
    '^(DOMAIN|PI_LAN_IP|VM_APPS_HOST|ADMIN_SUBNET|COMPOSE_PROFILES)=' .env`. On
    the personal VM, `grep -E
    '^(DOMAIN|PI_LAN_IP|VM_PERSONAL_HOST|ADMIN_SUBNET|COMPOSE_PROFILES|[A-Z0-9_]+_SSO_CLIENT_(ID|SECRET))='
    .env`, whose client secrets are the four this `.env` already holds. The
    commands that carry each to the Pi, and the media VM's, are in
    docs/04-services.md, "Each VM against its checkout".

---

## 1. Operator: first bring-up of PR #28

None of the 82 fixes in PR #28 has run on the hardware. Section 0 extends
this list. Anything that needs live evidence waits for it.

On the Pi, after pulling `dev` into `/opt/selfhost/gateway`:

- [ ] Set `AUTHENTIK_BOOTSTRAP_PASSWORD` in `.env` (`openssl rand -base64 24`).
      Every Compose command stops without it.
- [ ] `make reload`, so the host bouncer follows CrowdSec's API to
      `127.0.0.1:808`. The firewall step asks for `keep`, because the
      `nftables.service` drop-in is new.
- [ ] `docker compose up -d --force-recreate docker-socket-proxy`, once, so the
      proxy starts from `config/static/socket-proxy/haproxy.cfg.template`.
- [ ] Confirm the gateway's tables, Docker's DNAT and the CrowdSec bans all
      survive `sudo systemctl restart nftables`.
- [ ] Deactivate `akadmin` once a named administrator exists. Never delete or
      rename it (AGENTS.md §5).
- [ ] Confirm no local Jellyfin account is named `sso-` anything: single
      sign-on now creates `sso-<username>` accounts. The media VM's
      `make smoke` now fails one (M2).

Prove it on the hardware:

- [ ] `make validate` and `make smoke` both pass. `make smoke` now also proves
      a ban drops a forged datagram and the outpost refuses a request without
      a session (L2).
- [ ] `GET /containers/<id>/archive` through the socket proxy answers 403 from
      a container on `gw_socket`.
- [ ] A backup, `make drill`, and one real `restore.sh` into a scratch install,
      which exercises the emptied-cluster replay.
- [ ] `dmz-setup.sh` left to auto-revert once, then Docker's DNAT and the bans
      checked intact. This is the first run on trixie's nftables 1.1.3 and
      iptables 1.8.11.
- [ ] Traefik's, Squid's and Vector's logs read after the first start
      (AGENTS.md §7.8).
- [ ] `acme.json` holds one wildcard certificate, not one per hostname.

Report anything that differs from AGENTS.md as a §8 row or a fix.

---

## 2. Agent: gateway follow-ups

All fifteen are done. Each change, its proof and its crafted failing case are
in the commit that names the ID.

| ID | File | Problem | Done |
| --- | --- | --- | --- |
| ~~G1~~ | `scripts/validate.sh` | The flush scan matched `flush ruleset` with one literal space | Done: STOPPY reads every script, the `nftables.service` drop-in and every nftables file, and fails the two words apart by any whitespace, quotes, backslashes or a brace expansion. Invariant 9 says what it leaves to review |
| ~~G2~~ | `scripts/validate.sh` | The socket-proxy block's placement was checked only as "not below the first allow" | Done: PROXYPY holds the block inside `frontend dockerfrontend`, after `deny unless METH_GET` and before the first allow, and refuses a rule HAProxy would read otherwise |
| ~~G3~~ | `scripts/validate.sh`, `vrrp()` | The VRRP text check read only `112` or `vrrp` | Done: the text check is retired. The packet walk judges the catch-all by what it stops, in any spelling |
| ~~G4~~ | `scripts/smoke.sh` | A missing `wget` read as an unreachable proxy | Done: the missing client is named, and still fails |
| ~~G5~~ | `scripts/smoke.sh` | Keepalived's log was kept in quadratic time | Done: linear, timed under mawk at 100,000 lines |
| ~~G6~~ | `scripts/smoke.sh` | `dig +short` read SERVFAIL and REFUSED as no records | Done: only NOERROR or NXDOMAIN passes. The others skip |
| ~~G7~~ | `scripts/smoke.sh`, `scripts/failover-setup.sh` | A refused keepalived reload passed both | Done: both fail on it |
| ~~G8~~ | `scripts/bouncer-setup.sh` | The Debian 13 hand steps needed `gpg` | Done: the armoured key is kept as `.asc`, proved against trixie's apt 3.0.3 and sqv. It sits in `/etc/apt/keyrings`, where `sources.list(5)` puts a keyring the operator manages, not `/usr/share/keyrings` |
| ~~G9~~ | `scripts/host-prep.sh` | The `daemon.json` merge kept keys that contradict the design | Done: each is refused with its reason |
| ~~G10~~ | `scripts/lan-inventory.sh` | The grant list omitted `lan_nets` | Done: grants are read from every rule of the ruleset `dmz-setup.sh` loads, rendered from `.env` |
| ~~G11~~ | `config/static/authentik/blueprints/access.yaml` | The Jellyfin profile mapping's copy could drift from upstream's | Done: `authentik-blueprints.sh --check` compares them by hash and names a difference |
| ~~G12~~ | `config/templates/nftables/gateway.nft.tmpl` | A tailnet `ALERT_URL` or `LOG_REMOTE_URL` met the containers' `100.64.0.0/10` drop | Done: `validate.sh` refuses every container destination in the range, naming the drop |
| ~~G13~~ | `docs/01-install.md` | The S3 policy omitted `s3:AbortMultipartUpload` | Done, with a lifecycle rule for incomplete uploads |
| ~~G14~~ | `config/templates/vector/remote.yaml.tmpl`. AGENTS.md §5 | A citation named a line that does not exist at Traefik v3.7.13 | Done |
| ~~G15~~ | `scripts/dmz-setup.sh`. AGENTS.md §5 | Pointers to the closed §7.20 | Done |

---

## 3. Agent: media/ follow-ups

| ID | Owner | Item | Status |
| --- | --- | --- | --- |
| ~~M1~~ | Agent | `sso-<username>` accounts and the rule against local `sso-` names were undocumented | Done: docs/03-services.md and the media AGENTS.md §4 contract |
| ~~M2~~ | Agent | Nothing failed on a local `sso-…` account | Done: `jellyfin-sso.sh --check` fails one, and its converge seals each single-sign-on account with a random password |
| ~~M3~~ | Decision | The LDAP outpost | Answered (D5): retired in both repositories. The operator deletes the hand-made provider (section 0 steps 6 and 8) |
| M4 | Operator | Gateway parity with the media `.env` | `make validate` on the gateway, with `../media` and its real `.env`, compares the client ID, secret and groups, and passes |
| ~~M5~~ | Agent | the media VM's scripts had not been audited | Done: two lenses per script group. A verifier that had not reported them confirmed 65 findings, and the fix stage, which had not either, confirmed five more. All 70 are fixed, each reproduced again before its fix, and the audit and every finding are recorded in its AGENTS.md §8 |
| ~~M6~~ | Agent | autobrr's seeding limits were not read | Done: `qbittorrent-seeding.sh` reads autobrr's actions through `AUTOBRR_API_KEY` |
| ~~M7~~ | Standing | The LDAP outpost's tag moving with `AUTHENTIK_TAG` | Moot: the outpost is retired (D5) |

On the VM, at its first run (its AGENTS.md §7):

- [ ] Sign in to Tdarr as `admin`, with the media `.env`'s `TDARR_API_KEY` as the password: Tdarr 3.01.00 makes that account at its first start and takes no registration (§7.2, closed).
- [ ] `make smoke` after enabling each of autobrr, Decluttarr, Bookshelf and
      Janitorr, which were never pulled in testing (§7.4).
- [ ] `make transcode` against the real GPU (§7.5).
- [ ] `jellyfin-sso.sh --check` against `https://auth.${DOMAIN}` over TLS
      (§7.6).
- [ ] Check Intro Skipper's markers after the first library scan (§7.7).
- [x] ~~Decide whether to install `yq` on the VM, so the rendered YAML is parsed
      there too, or accept its §7 entry.~~ Closed there (its §7.11):
      `validate.sh` parses the rendered YAML with PyYAML (`python3-yaml`),
      which its install installs, and `yq` is only a fallback.

---

## 4. Agent, then Operator: boundary changes on the Pi

Each is done in code, with its `validate.sh` assertion, and applied by the
operator through `dmz-setup.sh` on the Pi (section 0), which auto-reverts after
120 seconds. Never apply nftables changes by any other route.

| ID | Item | Status |
| --- | --- | --- |
| ~~B1~~ | `forward`'s accepts into the container bridges had no `ct status dnat` | Done in code, measured on a Docker 29 testbed rather than the Pi. `validate.sh` fails its removal, and §7.21 is struck with the Pi checks to run (section 0 step 3) |
| ~~B2~~ | `trusted_admin` covers the whole LAN | Done in code behind `TRUSTED_ADMIN_NARROW`, off by default. §7.10 stays open until the operator turns it on after proving a second admin path (section 0 step 9) |
| ~~B3~~ | Every `gw_edge` container reaches wg-easy's login | Answered (D9): wg-easy's TOTP, enforced by `make smoke`. The operator turns it on, then changes the password in the UI and leaves `.env`'s (section 0 step 5) |
| ~~B4~~ | AdGuard's DNS filter loaded twice | Done in code: `filters.tsv` names `filter_1`'s own URL and `adguard-filters.sh` disables the duplicate when the operator runs it (section 0 step 7). §7.22 struck |

---

## 5. Agent: larger code items

| ID | Item | Status |
| --- | --- | --- |
| ~~L1~~ | Nothing noticed a change of Docker's firewall backend | Done: `host-prep.sh` asserts the iptables backend and the nf_tables build |
| ~~L2~~ | No end-to-end proof of a ban or of the outpost | Done in `smoke.sh` (§7.9) |
| ~~L3~~ | The bouncer package and logrotate were never audited | Done against v0.0.36 and logrotate 3.22.0. `validate.sh` holds the bouncer's keys to its release (§7.8). The postrotate under `logrotate.service`'s sandbox is section 0 step 10 |
| ~~L4~~ | 34 unverified findings | Done: 80 re-derived by cluster. Of them, 58 were confirmed and fixed or recorded, 21 refuted, and one left unverified (L4-agent-17), whose Pi test is section 0 step 10. §7.7 is struck, and the verdicts are recorded in §7a's third pass |
| ~~L5~~ | Vector filed records by the day it read them | Done: the remap parses the record's own time |
| ~~L6~~ | The standby's AdGuard API was cleartext HTTP | Done in both repositories. The operator applies it (section 0 step 2) |
| ~~L7~~ | The outpost's `HostRegexp` left the domain's dots unescaped | Done in code, and merged (PR #30) before its live test, which the operator runs on both sides of the pull (section 0 step 1) |

---

## 6. Decisions for the owner

All answered on 2026-10-03 and recorded in AGENTS.md §5.

| ID | Question | Answer |
| --- | --- | --- |
| ~~D1~~ | IPv6 off, or a v6 ruleset? | Off end to end. The Pi ignores router advertisements and `make smoke` fails a kernel that forwards IPv6 |
| ~~D2~~ | Static WAN address, or DDNS? | Dynamic: an optional DDNS updater on a token of its own |
| ~~D3~~ | What do guests get? | No guest access. The passphrase is the household's and is rotated if shared |
| ~~D4~~ | An mDNS and SSDP reflector? | None. Reconsidered only with a segmentation plan |
| ~~D5~~ | The LDAP outpost? | Retired in both repositories |
| ~~D6~~ | A CrowdSec parser for Authentik? | None. Identity-provider and SSH brute force produce no decision, by decision |
| ~~D7~~ | `hidepid=2` on `/proc`? | Not taken. The cscli argv window is accepted |
| ~~D8~~ | An off-box heartbeat? | healthchecks.io, from the Pi and the Zero |
| ~~D9~~ | For A5: pinned addresses or wg-easy's TOTP? | TOTP |

---

## 7. Operator: outside the repository

These settings cannot be rendered or validated from either directory. Recheck
them after any router firmware update or Omada re-adoption.

| Where | Task | Reference |
| --- | --- | --- |
| Router (ER7206) | Forward only `WG_PORT`/udp to the Pi, advertise one resolver, put no address in VLAN 20, and add a static route for `DMZ_SUBNET` via `PI_LAN_IP` | docs/05-router.md §1-§4 |
| Router | Management answers `ADMIN_SUBNET` alone, never `PI_LAN_IP`. The DHCP pool excludes `ADMIN_SUBNET` | docs/05-router.md §1, §11 |
| Router | Find out whether outbound 53 and 853 can be blocked, exempting both resolvers. IPv6 off on the LAN, with no RA, DHCPv6 or delegated prefix (D1) | AGENTS.md §7.12, §5 IPv6 row |
| Router and access point | Export both configurations after each change, encrypted, into `BACKUP_DEST/router/` | AGENTS.md §7.14 |
| Managed switch | VLAN 20 tagged to the Pi and the Proxmox host only | AGENTS.md §9 |
| Access point | Bridge mode, with DHCP, DNS relay, UPnP and VPN off. The passphrase rotated if it is ever shared (D3) | AGENTS.md §5 |
| Proxmox host | Firewall `management` set and `local_network` at `PROXMOX_HOST/32`, resolvers, and a VLAN-aware `vmbr0` | docs/08-proxmox.md |
| Cloudflare | `WG_HOST` DNS-only, never proxied, no address records in `DOMAIN`, and a scoped DNS-01 token, with a separate one for DDNS (D2) | AGENTS.md §5 |
| healthchecks.io | One check for the Pi and one for the Zero, alerting outside the house (D8) | docs/01-install.md, docs/07-standby.md |
| Off-box storage | An rclone key that can write but not delete, with versioning on, and the lifecycle rule for incomplete uploads. A periodic drill of a fetched generation on another machine | docs/01-install.md. AGENTS.md §7.4 |
| Standby (optional) | Build the Pi Zero 2 W and run docs/07-standby.md §11's hardware checklist | docs/07-standby.md |
