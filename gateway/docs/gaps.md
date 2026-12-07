# 7. Known gaps

The gaps still open on the Pi. Each keeps its number, so a reference such as
"§7.46", or "docs/gaps.md, item 46", reads here. A gap that closes is removed,
and what closed it is described where it now lives: a decision in
docs/decisions.md, a check in the scripts or a run in docs/records.md. The
closed gaps are in this page's history up to commit 6e0eafe. A new gap takes the
next number, 56.

### 2. IPv6 can come back on at the router unseen

IPv6 stays off end to end, by decision (docs/decisions.md). Unbound has
`do-ip6: no` and the bouncer `ipv6.enabled: false`. The firewall writes no IPv6
ruleset and drops all IPv6 from `wg0`, and `make smoke` fails a kernel that
forwards IPv6. Off is a router setting no file here renders, and a firmware
update or an ISP change can turn it on. The Pi cannot see that happen, since it
ignores the router's advertisements and its input chain drops them.
`client-check.sh` fails a client with an IPv6 resolver, but between its runs a
device holds a path nothing here polices. Turning IPv6 on is the project that
decision describes, not a setting, because a policy for IPv4 alone on a host
with both is an open door.

### 4. The copy off the Pi is read back, but decrypted only by hand

`backup-push.sh` encrypts each night's backup to `BACKUP_AGE_RECIPIENT` and
copies it to `BACKUP_OFFBOX_REMOTE` (docs/01-install.md). On the 1st and the
15th, `gateway-offbox-verify.timer` reads the newest copy back, every byte,
against the size and SHA-256 the push recorded. Two things stay open:

- Nothing on the Pi can prove the copy decrypts, as the private key is never
  there. That drill is the operator's, on a machine that holds the key
  (../docs/operator-checklist.md).
- A copy fetched onto a new Pi does not prove where it came from. Encryption by
  age to a public recipient says nothing about who encrypted, and the record of
  what was pushed went with the lost card. After a compromise, restore a
  generation older than it, through the provider's versions. The drill and the
  restore treat every value a backup supplies as data, so a forged one fails
  them rather than running anything.

### 8. AppSec's one runner and logrotate's own unit have not been tested

- AppSec runs one routine, as `routines` is unset in `acquis.yaml`
  (`pkg/acquisition/modules/appsec/config.go` at v1.8.1). Whether a DMZ host can
  hold it until the plugin's timeout of 10 seconds passes other requests
  uninspected is unverified. With the body limit of 64 KiB and `lan-only` after
  it, the cost would be a missed ban, not a backend reached. The test needs the
  Pi. From a DMZ host, hold 50 parallel POSTs of 64 KiB to
  `https://auth.${DOMAIN}` and meanwhile send one request carrying a payload a
  virtual patch matches. `cscli alerts list` must then show its `appsec` alert.
  If it does not, set `routines` in `acquis.yaml` and repeat. Then remove the
  ban the test gives the DMZ host, with `cscli decisions delete --ip`.
- The rotation's postrotate, which asks Podman to signal Traefik, has not run
  under the logrotate unit's `MemoryDenyWriteExecute` and `RestrictNamespaces`.
  docs/failure-modes.md gives what the journal shows if it fails.
- Unbound is checked only as far as its own `unbound-checkconf` goes.

### 9. A ban on the `forward` hook is read, not exercised

`make smoke` bans `203.0.113.250` for two minutes. The ban must reach a set in
`table ip crowdsec` within three of the bouncer's pulls, and a rule in its
`input` chain and one in its `forward` chain must drop every packet from that
set. A datagram forged from the address onto loopback must then die on the input
rule, while the same datagram from `203.0.113.251` arrives. The `forward` rule
is read rather than exercised, because from the Pi no packet crosses a wire.
Forward auth through Traefik meets `lan-only` or `admin-only` first when asked
from the Pi, so `client-check.sh` covers it from inside `${ADMIN_SUBNET}`.

### 10. `trusted_admin` covers the whole LAN until it is narrowed on the Pi

`chain-admin` admits `${ADMIN_SUBNET}` alone. By default every device on
`${LAN_SUBNET}` stays inside sshd's and wg-easy's source allowlist. It is always
inside `chain-internal`, `chain-recovery`, the CrowdSec whitelist,
`clientTrustedIPs` and Squid's `allow lan`. `TRUSTED_ADMIN_NARROW=1` narrows
sshd and wg-easy's port 51821 to `${ADMIN_SUBNET}`, through
`scripts/trusted-admin.sh` (docs/decisions.md). It is off by default because
narrowing is the dangerous half: `ct state established,related accept` keeps the
operator's own session through the reload, so `dmz-setup.sh`'s revert after 120
seconds misses a lockout that appears only at the next login.

Turning it on is the operator's. Prove a second way in first, a physical
console, since no WireGuard peer reaches sshd. Then set the switch, apply it
through `dmz-setup.sh` and log in afresh from `${ADMIN_SUBNET}` before typing
`keep`. The gap closes when that has been done on the Pi. `chain-internal`
cannot be narrowed while Seerr and Jellyfin's variant of it serve every LAN
device, nor `chain-recovery` while the recovery property stands
(docs/06-segments.md §2.1).

### 12. Router-side DNS enforcement has not been seen on the ER7206

Whether the ER7206 can hold an outbound ACL on destination ports 53 and 853 in
this mode and firmware, and whether its "DNS Override" exists at all (Omada
Controller v5.15.20 or later, with matching gateway firmware), decides whether
the only point of enforcement exists. Neither has been seen on the device.

Any such rule must exempt both `${PI_LAN_IP}` and `${STANDBY_LAN_IP}` as
sources, since each node's Unbound recurses from its own address. Miss the Pi
and the household loses DNS while the change reads as hardening. Miss the
standby and nothing shows until its first failover serves SERVFAIL to the whole
LAN, as its keepalived probes are local. Only the standby's daily smoke test,
which resolves a public name, would say so first. `${DNS_VIP}` needs no
exemption, as no query to an outside resolver is ever sent from it
(docs/05-router.md §2).

### 29. The IoT network's router half is outside the repository

The Pi and the standby carry their half through `IOT_SUBNET` (docs/09-iot.md).
The segment is declared, confined on the Pi to AdGuard and answered by the
standby while it holds `${DNS_VIP}`. `make inventory` names it, and
`client-check.sh` run from inside it checks it. Two limits stay open:

- Whether this unit's firmware holds the one-way rules statefully, and a rule to
  the WAN scoped by port, is read from TP-Link's FAQs, not seen. docs/09-iot.md
  §10.2 shows the first, and §10.1's `dig @1.1.1.1` the second.
- That the standby's `.env` names the Pi's `IOT_SUBNET` is checked by neither
  host, as neither reads the other's `.env`. The Pi's `make validate` says so.

### 30. The geoblock has not been built on a Pi

`geo-allow.sh` built Australia's set from DB-IP's list of November 2026 in 0.67
seconds on a test host with four x86 cores (docs/records.md, under the
geoblock). A Pi's build time is unmeasured, and the first `make schedule` with
`GEO_ALLOW` set shows it.

- `geo_input`'s IPv6 drop has met no packet, as the test kernel had no IPv6.
- The restore unit has run under a user manager alone. Under the Pi's system
  manager it orders after `basic.target`, later than `nftables.service`, so at
  boot every country is admitted until it runs.
- What the list gets wrong is DB-IP's to correct, and an Australian address
  placed abroad is refused until it is.
- The router's own country filter (docs/03-security.md) has not been examined.

### 31. security.txt reaches no outside reader

It is served where every route here is, to the LAN and the peers, while the
audience of RFC 9116 is outside (docs/decisions.md). Publishing it is the
operator's: copied to a public site of the domain's, or served by Cloudflare at
the public zone's edge. The second needs a proxied hostname that is not
`WG_HOST` and has not been tried (docs/03-security.md). A copy published
elsewhere is not checked by `make smoke`, so its `Expires` is renewed by hand
when this one is.

### 42. Work-issued devices are LAN members

On the household passphrase an employer's laptop holds every grant of
docs/06-segments.md §1. Among them are the login prompts of sshd and wg-easy's
API while item 10's narrowing is off, every port of every DMZ host, `lan-only`,
the CrowdSec whitelist, `clientTrustedIPs` and Squid. Its endpoint agent may
inventory the household for its employer, and the household's AdGuard logs the
employer's lookups.

docs/10-work-devices.md plans a network of their own, VLAN 40, routed by the
ER7206 and closed in both directions, with public resolvers and nothing asked of
the Pi. Three of its nine decisions are taken: that network, a work SSID on the
household's Omada EAP723 and the Omada switch, which holds both docks. Six are
open, and the network is not built. Until the switch's VLANs are set, the docks
are on VLAN 1 like every other port.

### 44. Six security findings stay open on the Pi

- **No service on the Pi has a memory limit.** Every service has a PID limit,
  but a limit under a service's peak is an OOM kill of DNS, Authentik, Postgres
  or a transcode. So each waits for its peak to be read on its own host, at its
  busiest, from cgroup v2's `memory.peak`.
- **wg-easy keeps the engine's default capabilities** in the host's network
  namespace, with `NET_ADMIN` and `NET_RAW` added, as Podman's default set
  leaves `NET_RAW` out. `NET_ADMIN` there already reaches the host's routes and
  firewall, so the rest adds little. Dropping them waits for a run on the Pi,
  since nothing here can bring WireGuard up in a scratch namespace.
- **Uptime Kuma 2.5.13 bundles jsonata 2.2.0 and protobufjs 7.2.6**, which carry
  CVEs of code execution, with node-tar 6.2.1, by its `package-lock.json`.
  jsonata's expressions are the JSON-query monitors', and every monitor here is
  declared by `uptime-kuma.sh` behind `chain-admin`. Since 2.5.12 each
  expression runs in a sandbox of its own. The image built here changes only the
  status page's files. Kuma's next release should carry the fixes.
- **CrowdSec v1.8.2 carries a flaw in `x/net/html`**, a denial of service at
  worst, which its next release fixes.
- **Twelve of the Pi's 17 images lack fixes upstream has not built.** Trivy
  found them on 2026-12-06, each pin its tag's newest build of the newest
  release, Uptime Kuma's and CrowdSec's among them. None lies on a path from
  outside (../docs/estate-audit-2026-12-06.md, finding 6). Renovate moves each
  fix in as upstream builds it, and the Renovate VM's weekly scan reports each
  fixable finding that appears after its first (renovate/docs/decisions.md,
  "The estate's images are scanned here weekly").
- **A branch that edits the images workflow** to ask for `packages: write` can
  publish under a reference a reviewed change will compute, and every host would
  pull its bytes. Only `main` publishes, and a branch's own `images.sh` cannot,
  but a push runs the workflow file it carries. It needs a token that may push
  workflows, and the edit stays in the branch's history. Closing it is GitHub's
  settings (item 52): give this repository read access alone in each package's
  Actions settings, and publish with a token that only an environment restricted
  to `main` holds. Or have the hosts build every image.

### 45. sudo-rs has not run on a host

`tools/sudo-rs.sh` passed its 81 checks in Debian 13 containers, and the
sandbox's host step switched a box to it (docs/records.md, under sudo-rs and the
sandbox). It has not run on a Pi, on Raspberry Pi OS or on a VM over SSH. Each
host's next `make reload`, or the standby's `make setup`, is its first run
there.

- If sudo-rs refuses the host's policy, the original stays and `make smoke`
  fails with the reason.
- If sudo-rs misbehaves once in place, `sudo tools/sudo-rs.sh --undo` puts the
  original back.
- If sudo fails outright, a VM's root password at its console is the way in, as
  is `qm guest exec` on the Proxmox host. A Pi's root has no password, so its
  way in is its SD card.

The gap closes with a host's first run, recorded.

### 46. The stacks have not run whole on the Pi

Only the first install has run on the Pi, in October 2026 under Docker. Under
Podman the whole install has run on a test host given the Pi's addressing,
through a relay that passed only named hosts (docs/records.md, under the whole
install). The Pi moves from Docker as ../docs/podman.md gives. Not run anywhere
yet:

- ACME's issuance and Unbound's recursion, and so the blocklists' downloads
- the kernel's WireGuard and keepalived's failover with the standby
- the DMZ's VLAN and the PID limits
- every service on arm64

`make setup`, then `make smoke`, on the Pi is the proof of each.

### 49. Passkeys and qui's sign-in have not run in a browser on the Pi

Passkeys ran through Authentik 2026.11.0's flow executor, driven as a browser
drives it with a software authenticator, and in Chromium's virtual authenticator
(docs/records.md, under Passkeys). qui's sign-in ran end to end against
Authentik 2026.8.7 with the test host's addresses (docs/records.md, under qui),
and an OpenID sign-in against 2026.11.0, the run playing the client's part
(docs/records.md, under OpenID). Not run:

- a browser's own passkey prompt, with a real platform authenticator
- a hardware key over USB or NFC, or a phone's passkey across devices
- either sign-in from the LAN, through the Pi's certificate and the outpost

Signing in by a passkey once on the Pi is the proof of the first, and opening
`qbit.<domain>` after it of the second.

### 50. Sign-in by Apple, Google and GitHub has not met the providers

Each ran in a box, against one HTTPS stand-in answering as each provider at its
own host names: all three at Authentik 2026.8.7, and GitHub again at 2026.11.0,
which left Apple's and Google's sources as they were (docs/records.md, under
Apple, Google and GitHub). It covered a join from an invitation's page and the
refusals without an invitation or with a spent one. Each member returned with
the second factor, and each source was switched off and on again. Not run:

- Apple, Google and GitHub themselves, so neither the set-up at each that
  docs/01-install.md gives nor what each really sends back
- the script the sign-in page's Apple button loads from Apple
- a browser posting Apple's answer back to Authentik, which Apple sends as a
  form from its own site: that request carries Authentik's session only as the
  browser's rules for cross-site cookies allow

The first member to join by each provider in a browser on the LAN, then sign in
by it from the sign-in page, is the proof of all three.

### 51. PurpleCoral's look has been seen only in the sandbox's Chromium

It ran in a box at Authentik 2026.11.0, through a test Traefik with the
gateway's own configuration, drawn in Playwright's Chromium (docs/records.md,
under PurpleCoral). Not seen: Firefox, Safari or a phone's own browser, none of
which the sandbox holds. Nor has a screen reader spoken it, so whether each
browser reads the logo by its name is not known either.

One thing stays as Authentik draws it. The sign-in carries three fields named
only by their `autocomplete`, for a password manager to fill, in a form of their
own placed off the page (`IdentificationStage.ts`). Tab from "Log in" reaches
the first, which sends focus back to the name field, so Tab circles the form and
the list of languages is reached by Shift+Tab. Hidden from the keyboard, the
fields would be hidden from password managers too, so the mend is upstream's:
the fields kept from the keyboard and the accessibility tree alike, as
`tabindex="-1"` and `aria-hidden` would keep them.

The first member to sign in on the LAN from a phone and from a computer, light
and dark, is the proof of the rest.

### 52. GitHub lets an administrator's token past both branches' rules

`main` and `dev`, the branch every host deploys, each take changes by pull
request alone and refuse a force-push or a deletion. But their rulesets name no
check that must pass, and let the repository's administrators past them always.
A token acts for the account that made it, so `RENOVATE_TOKEN`, made by an
administrator, could push to `dev` past its rules, or open a pull request and
merge it, which needs no approval (read from the rulesets, not tried). No host
takes `dev` but at a person's `git pull`, which is what holds. The settings are
GitHub's, not a file here. ../docs/estate-audit-2026-12-06.md, finding 5, weighs
naming CI's jobs as checks `main` requires and running Renovate as an account of
its own. ../docs/operator-checklist.md, On GitHub, gives the steps for the
first.

### 53. The check of the sources `wg0` takes has run on stand-ins alone

`wg-easy-config.sh --check` read a database built from wg-easy 15.5.0's own
migrations and a stand-in for `wg show`, in 11 cases. The drop of IPv6 from
`wg0` was loaded in a kernel without IPv6, so its seven IPv6 cases did not run
(docs/records.md, under what a WireGuard peer reaches). The first `make smoke`
on the Pi, with the household's peers, is the proof of the check. The drop stays
unproven against a real IPv6 packet, which the Pi, with IPv6 off end to end,
should never see.

### 54. CrowdSec's offline start and enrolment by key have met stand-ins alone

`start.sh` and the enrolment by `CROWDSEC_ENROL_KEY` ran against stand-ins for
the Central API, the console's two calls and `version.crowdsec.net`
(docs/records.md, CrowdSec without the internet, and enrolment by key). The
real console's answers, to a refused key, a held engine and an accepted one, and
its Auto-enroll, have not been seen, nor a Pi rebooted with its WAN down. The
first `make reload` on the Pi with the key set is the proof of the enrolment,
and `make smoke` says whether the console accepted it.

### 55. Off-box backups are encrypted to X25519 alone

Every off-box copy is encrypted with age to `BACKUP_AGE_RECIPIENT`, an X25519
recipient, as Debian's age, 1.2.1, has no post-quantum one. A copy taken from
the bucket today could be opened by whoever breaks X25519 later, where SSH,
TLS and WireGuard already hold against that. Neither trixie nor its backports
carry an age with a post-quantum recipient (2026-12-07). When one does, take it
as OpenSSH is taken ([../../docs/decisions.md](../../docs/decisions.md#openssh-from-debians-backports-pinned-to-it-alone-2026-12-07)),
make a post-quantum key and recipient, and let `validate.sh` take its shape.

### 56. proxmox-vm.sh has not run on a Proxmox host

`tests/proxmox-vm.sh` booted the script's own cloud-init files on the pinned
image under QEMU, on Proxmox's q35 layout with OVMF and Secure Boot, and
logged in over SSH by the post-quantum host key (docs/records.md, the LAN VMs'
script). Its `qm`, `pvesh` and `pvesm` were stand-ins, so Proxmox VE 9's own
`qm create` with `import-from`, the cloud-init drive it builds from the
snippets, `qm guest exec` and `qm disk resize` have not been seen taking these
arguments. The first VM made on the host is the proof: the script ends with
its host keys and passwords, or names what failed and leaves the VM to look
into (docs/08-proxmox.md §10).
