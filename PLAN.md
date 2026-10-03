# PLAN.md

Outstanding work across this repository and
[selfhost-media](https://github.com/Jadocee/selfhost-media), after
[PR #28](https://github.com/Jadocee/selfhost-gateway/pull/28) was merged into
`dev` as `e656b4c` on 2026-10-03. It is ordered for an agent to pick up.

AGENTS.md is the design record and wins wherever the two disagree. This file
orders work and says when each item is done; it does not restate why a
decision stands. Neither repository has open issues or pull requests, so this
list is the whole backlog.

---

## How to work this plan

- Read AGENTS.md in both repositories first. Their §3 invariants and §5
  decisions stand. A change to behaviour a §5 row describes updates that row
  in the same commit.
- Each item has an owner:
  - **Agent**: code or documentation that can be done and proved in a
    checkout.
  - **Operator**: needs the Pi, the media VM, the router or other hardware.
  - **Decision**: needs the owner's answer first. Do not implement one on a
    guess; ask, and record the answer in AGENTS.md §5.
- Take one item, or a few in the same file, per branch and pull request.
- Prove every change before committing:
  - `bash -n` and `shellcheck -x -S warning` are clean on every changed
    script.
  - `./scripts/validate.sh` exits 0 with failover off, and again with
    `DNS_VIP` and `STANDBY_LAN_IP` both set.
  - Every new check is shown failing on a crafted input (AGENTS.md §6).
  - With selfhost-media checked out at `../selfhost-media`, `validate.sh` also
    checks media parity; run it that way for anything touching the media
    routes or Authentik's Jellyfin client.
- A test `.env`: in a scratch worktree, run `./scripts/setup.sh --only env`,
  then give `ACME_EMAIL` and `CF_DNS_API_TOKEN` non-placeholder values. It
  must stay mode 600.
- Nothing here has run on the Pi. A claim about the kernel, nftables 1.1.3,
  iptables 1.8.11, systemd or Docker 29 is verified against the pinned source
  or marked unverified.
- When an item closes, strike it through here, and strike or amend the
  matching AGENTS.md §7 entry with a pointer to the change.

---

## 1. Operator: first bring-up of PR #28

None of the 82 fixes in PR #28 has run on the hardware. Section 2 can proceed
in parallel, since it is code only; anything that needs live evidence waits
for this.

On the Pi, after pulling `dev` into `/opt/gateway`:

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
      sign-on now creates `sso-<username>` accounts.

Prove it on the hardware:

- [ ] `make validate` and `make smoke` both pass.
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

Small, code-only items from PR #28's review rounds, each confirmed open at
`e656b4c`. Line numbers are as of that commit.

| ID | File | Problem | Done when |
| --- | --- | --- | --- |
| G1 | `scripts/validate.sh` ~2087 | The flush scan matches `flush ruleset` with one literal space, so `nft flush   ruleset` passes | It matches `flush\s+ruleset`, and a crafted script with extra spaces fails validation |
| G2 | `scripts/validate.sh` ~762-775 | The socket-proxy block's placement is checked only as "not below the first allow". The same block moved into `backend docker-events` passes, while the proxy then serves `archive` again | The block must sit inside `frontend dockerfrontend`, after its `deny unless METH_GET` line and before its first allow; the crafted move fails |
| G3 | `scripts/validate.sh` 1472-1473, `vrrp()` | The text check reads only `112` or `vrrp`, so a catch-all written `ip protocol 0x70 drop` is reported missing. It fails safe | A hex catch-all passes and a missing one still fails; or the text check is retired in favour of the packet walk, which already reads hex |
| G4 | `scripts/smoke.sh` ~743-760 | If the proxy image loses `wget`, the probe reports "could not reach docker-socket-proxy" instead of naming the missing client | A missing client is reported as such, and still fails |
| G5 | `scripts/smoke.sh` 349 | The awk that keeps keepalived's log since the last `Reloading` appends a string per line: quadratic under mawk, about 4 minutes at 100,000 lines | The cost is linear, shown by timing 100,000 lines under mawk |
| G6 | `scripts/smoke.sh` 71-76 and ~1171-1190 | `ask()` uses `dig +short`, which exits 0 with no output on SERVFAIL and REFUSED, so the private-zone check can read a refusing resolver as "no records" and pass | Only NOERROR or NXDOMAIN with no address passes; SERVFAIL and REFUSED are a skip, shown with a stub resolver |
| G7 | `scripts/smoke.sh` ~339-350, `scripts/failover-setup.sh` | A refused keepalived reload of a changed configuration (`Cannot change … please restart keepalived`) passes both | Both fail when that line follows the last `Reloading` |
| G8 | `scripts/bouncer-setup.sh` 178 | The Debian 13 hand steps pipe the key through `gpg --dearmor`, and `gpg` may not be installed | The steps keep the armoured key as `.asc` under `/usr/share/keyrings`, after checking trixie's apt accepts an armoured key in `signed-by` |
| G9 | `scripts/host-prep.sh` ~125-185 | The `daemon.json` merge keeps operator keys that contradict the design, such as `iptables: false`, `ipv6: true` or `default-network-opts` enabling IPv6 (AGENTS.md §7.2) | Such keys are refused with the reason, and a crafted file with each is refused |
| G10 | `scripts/lan-inventory.sh` ~336-358 | Its grant list omits `lan_nets`, the LAN-to-DMZ accept, so a LAN address's reach into the DMZ is not reported | The grant is read from the rendered `gateway.nft`, and a LAN address shows it |
| G11 | `config/static/authentik/blueprints/access.yaml` 369 | The Jellyfin profile mapping copies upstream's code with one line changed; an Authentik bump that changes upstream's is not noticed | `--check` compares upstream's managed profile mapping, by hash, with the copy minus its `preferred_username` line, and names a difference |
| G12 | `config/templates/nftables/gateway.nft.tmpl` 140 | The containers' drop of `100.64.0.0/10` also blocks Uptime Kuma's notifications or Vector's remote sink when `ALERT_URL` or `LOG_REMOTE_URL` is a tailnet address | `validate.sh` refuses either URL in `100.64.0.0/10`, naming the drop, or AGENTS.md §5 records the exception |
| G13 | `docs/01-install.md` ~794 | The S3 policy omits `s3:AbortMultipartUpload`, so a failed multipart upload leaves parts behind | The action is added after confirming in AWS's documentation that it cannot delete a completed object, with a lifecycle rule for incomplete uploads |
| G14 | `config/templates/vector/remote.yaml.tmpl` 10; AGENTS.md §5 Vector row | Both cite `pkg/types/logs.go` L113, which does not exist at Traefik v3.7.13 | Both cite the file and lines at the tag that keep query parameters in `RequestPath` |
| G15 | `scripts/dmz-setup.sh` 16; AGENTS.md §5 "proves the gateway" row | Both point at §7.20, now closed | Both point at the §5 row on the gateway's two tables |

---

## 3. Agent: selfhost-media follow-ups

selfhost-media needs no code change for PR #28: `scripts/jellyfin-sso.sh` 137
already sets `defaultUsernameClaim` to `preferred_username`. The gateway's
`validate.sh` passed with it beside this checkout (14 routed ports, 14
monitors), but without its `.env`, so the client ID, secret and group names
were not compared.

| ID | Owner | Item | Done when |
| --- | --- | --- | --- |
| M1 | Agent | docs/03-services.md does not say that single-sign-on accounts appear in Jellyfin as `sso-<username>`, or that no local account may be named `sso-` anything | Both are stated where accounts are described, and AGENTS.md §4's contract lists the rule |
| M2 | Agent | Nothing fails on a local Jellyfin account named `sso-…` | `jellyfin-sso.sh --check` fails on one. First read plugin 4.0.0.4's source to find how it marks the accounts it creates, so its own are not flagged |
| M3 | Decision | The LDAP outpost (`ldap` profile). Its binds use the bare username, so beside single sign-on each person gets a second Jellyfin account. Its provider and outpost are made by hand in Authentik, outside the gateway's blueprints. It has no second factor | The owner chooses: retire the profile, or declare its provider and outpost in the gateway's `access.yaml` with a username mapping that matches. Then implement it in both repositories |
| M4 | Operator | Gateway parity with the media `.env` | `make validate` on the gateway, with `../selfhost-media` and its real `.env`, compares the client ID, secret and groups, and passes |
| M5 | Agent | The script audit in PR #28 covered this repository only | selfhost-media's 18 scripts are audited the same way: two lenses per script group, every finding refuted or confirmed independently, then fixed |
| M6 | Agent | autobrr's seeding limits are not read (its AGENTS.md §7.8) | `qbittorrent-seeding.sh` reads autobrr's actions and fails one that would seed a private tracker below its ratio |
| M7 | Standing | `ghcr.io/goauthentik/ldap` must move with every gateway `AUTHENTIK_TAG` bump | Both are at 2026.8.3 today; a bump that moves one alone is caught by review |

On the VM, at its first run (its AGENTS.md §7):

- [ ] Register Tdarr's administrator immediately after its first start (§7.2).
- [ ] `make smoke` after enabling each of autobrr, Decluttarr, Bookshelf,
      Janitorr and the LDAP outpost, which were never pulled in testing (§7.4).
- [ ] `make transcode` against the real GPU (§7.5).
- [ ] `jellyfin-sso.sh --check` against `https://auth.${DOMAIN}` over TLS
      (§7.6).
- [ ] Check Intro Skipper's markers after the first library scan (§7.7).

---

## 4. Agent, then Operator: boundary changes on the Pi

Each is prepared in code by an agent, with its `validate.sh` assertion, and
applied by the operator through `dmz-setup.sh` on the Pi, which auto-reverts
after 120 seconds. Never apply nftables changes by any other route.

| ID | Item | Preconditions | Done when |
| --- | --- | --- | --- |
| B1 | AGENTS.md §7.21: `forward`'s accept to the container bridges has no `ct status dnat`, so a LAN host routing `DOCKER_SUBNET` via the Pi may reach unpublished ports, the LAPI included | On the Pi: `docker version` and `sudo nft list table ip raw`, to see whether Docker 28's direct-routing drop already covers it; work out which accepts carry same-bridge and container-to-container traffic, which is not DNAT'd | The accept requires `ct status dnat`, nothing that worked stops working, `validate.sh` fails its removal, and §7.21 is struck |
| B2 | AGENTS.md §7.10: `trusted_admin` covers the whole LAN | A second admin path proven first: a console or a WireGuard peer. The operator's established session survives the reload, so the auto-revert cannot catch a lockout that appears only at the next login | `trusted_admin` is `ADMIN_SUBNET` plus `WG_SUBNET`, the operator logs in afresh from both paths, and §7.10 is updated |
| B3 | Audit finding A5: every `gw_edge` container still reaches wg-easy's login at `PI_LAN_IP:51821` | Decision D9 | Either Traefik and Uptime Kuma have pinned `gw_edge` addresses and the `input` accept names only them, or wg-easy's TOTP is on and recorded in §5 |
| B4 | AGENTS.md §7.22: AdGuard's DNS filter is probably loaded twice | `/control/filtering/status` read on the Pi | One copy is disabled, `filters.tsv` no longer adds it, and §7.22 is struck |

---

## 5. Agent: larger code items

| ID | Item | Done when |
| --- | --- | --- |
| L1 | AGENTS.md §7.24: nothing on the Pi notices if Docker's firewall backend changes | `host-prep.sh` asserts the iptables backend and the nf_tables build, as the standby repository's `host-prep.sh` does |
| L2 | AGENTS.md §7.9: no end-to-end proof that a ban drops a packet, or that Authentik accepts the outpost | `smoke.sh` adds a short-lived decision for a test address and sees it in the bouncer's set, and asks the outpost for a session it should refuse; both fail when broken |
| L3 | AGENTS.md §7.8: the bouncer package and logrotate were never audited | Both are read against their pinned versions, and each finding is fixed or recorded |
| L4 | AGENTS.md §7.7: 34 findings from an earlier audit have no verdict, and their list is not in the repository | Each is re-derived from the clusters §7.7 names (the CrowdSec plugin options, the Authentik acquisition, documentation claims) and confirmed or refuted; or §7.7 is closed with what PR #28's audit covered |
| L5 | AGENTS.md §7a item 9: Vector files records by the day it read them | The remap parses the access log's own time, and a restart across midnight files the backlog by record time |
| L6 | AGENTS.md §7.23: the standby's AdGuard API is cleartext HTTP | Done in both this repository and `selfhost-gateway-backup`, as §7.23 lays out; never copy the wildcard key to the Zero |
| L7 | AGENTS.md §7a item 5: the outpost's `HostRegexp` leaves the domain's dots unescaped | The rule is ``Host(`*.${DOMAIN}`)``, tested against a running deployment before merging (Operator) |

---

## 6. Decisions for the owner

Ask before implementing; record each answer in AGENTS.md §5.

| ID | Question | Where it is described |
| --- | --- | --- |
| D1 | Keep IPv6 off on the router, or write a v6 ruleset and bouncer settings and turn it on? | AGENTS.md §7.2, §7.18 |
| D2 | Is the WAN address static, or does `WG_HOST` need a DDNS updater with its own scoped Cloudflare token? | §7.17 |
| D3 | What do guests get? The Wi-Fi passphrase currently grants `trusted_admin`, `lan-only` and the CrowdSec whitelist | §7.15 |
| D4 | An mDNS and SSDP reflector, before any segmentation? | §7.13 |
| D5 | Retire selfhost-media's LDAP outpost, or declare it in the gateway's blueprints? (M3) | selfhost-media AGENTS.md §5 |
| D6 | Adopt a third-party CrowdSec parser for Authentik, or accept that identity-provider and SSH brute force produce no decision? | §7.6 (a), (d) |
| D7 | Mount `/proc` with `hidepid=2` to close the cscli argv window (audit finding A34)? | §5 bouncer-keys row |
| D8 | Which off-box heartbeat (healthchecks.io or a cron elsewhere) covers the silences? | §7.19 |
| D9 | For A5: pin Traefik's and Kuma's `gw_edge` addresses, which recreates the network, or turn on wg-easy's TOTP? | §5 wg-easy rows |

---

## 7. Operator: outside both repositories

These settings cannot be rendered or validated from either checkout. Recheck
them after any router firmware update or Omada re-adoption.

| Where | Task | Reference |
| --- | --- | --- |
| Router (ER7206) | Forward only `WG_PORT`/udp to the Pi; advertise one resolver; no address in VLAN 20; a static route for `DMZ_SUBNET` via `PI_LAN_IP` | docs/05-router.md §1-§4 |
| Router | Management answers `ADMIN_SUBNET` alone, never `PI_LAN_IP`; the DHCP pool excludes `ADMIN_SUBNET` | docs/05-router.md §1, §11 |
| Router | Find out whether outbound 53 and 853 can be blocked, exempting both resolvers; IPv6 off on the LAN | AGENTS.md §7.12 |
| Router and access point | Export both configurations after each change, encrypted, into `BACKUP_DEST/router/` | AGENTS.md §7.14 |
| Managed switch | VLAN 20 tagged to the Pi and the Proxmox host only | AGENTS.md §9 |
| Access point | Bridge mode, with DHCP, DNS relay, UPnP and VPN off | AGENTS.md §5 |
| Proxmox host | Firewall `management` set and `local_network` at `PROXMOX_HOST/32`; resolvers; VLAN-aware `vmbr0` | docs/08-proxmox.md |
| Cloudflare | `WG_HOST` DNS-only, never proxied; no address records in `DOMAIN`; a scoped DNS-01 token | AGENTS.md §5, §7.17 |
| Off-box storage | An rclone key that can write but not delete, with versioning on; a periodic drill of a fetched generation on another machine | docs/01-install.md; AGENTS.md §7.4 |
| Standby (optional) | Build the Pi Zero 2 W and run docs/07-standby.md §11's hardware checklist | docs/07-standby.md |
