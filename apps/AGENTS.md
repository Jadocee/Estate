# AGENTS.md

Briefing for any LLM or engineer picking this project up. Read it before
changing anything. It records what exists and **why**, so that a decision
already argued through is not quietly reverted by a later change optimising
for something else. It follows the conventions of selfhost-media's AGENTS.md,
the sibling it is modelled on, and of selfhost-gateway's, which both serve.

---

## 1. The goal

The household's utilities for one Proxmox VM on the LAN, behind the Raspberry
Pi that runs selfhost-gateway. The Pi terminates TLS, authenticates and
routes; this VM runs SearXNG, BentoPDF, IT-Tools and CyberChef, and,
optionally, PrivateBin, ConvertX and changedetection.io.

The gateway's design assumes things about the VM that only the VM can
enforce: that it answers the Pi and nothing else, since most of these apps
have no sign-in of their own and forward authentication is then the only
lock; that no container reaches another, since nothing here talks to
anything but the Pi, the web or nothing; and that only the two services that
fetch from the web reach anything beyond the VM, and then the web alone.
Each is enforced by the VM's own firewall; the first again by Proxmox's
firewall around the VM, the second by Docker as well, and the third, where
it keeps the LAN out, by Proxmox's too.

### Definition of done

- [x] SearXNG, BentoPDF, IT-Tools and CyberChef always; PrivateBin,
      ConvertX and changedetection.io each behind a Compose profile
- [x] Published ports admitted from the Pi only, filtered in `forward`
- [x] No container reaches another: inter-container communication off on
      both networks, and the firewall's drops within each bridge and between
      the two, through a published port included; proven on scratch
      networks (section 8)
- [x] Egress for the two services that fetch from the web, and then TCP 80
      and 443 and UDP 443 to public addresses, with DNS through
      `DNS_SERVERS` alone; none for the rest
- [x] Declared networks with pinned bridge names; undeclared bridges dropped,
      and Docker's `docker0` held to DNS and the internet, never home
- [x] table inet apps walked by `validate.sh` against the model section 3
      records, and loaded beside the running stack in a stand-in house
      (section 8)
- [x] Every service read-only, as a numeric account other than root's, with
      every capability dropped and none added
- [x] SearXNG's settings in git and its key in `.env`: limiter off, image
      proxy on, searches by GET, both locked
- [x] Secrets generated when empty; neither is bound to stored state
- [x] Nightly consistent backup, weekly non-destructive restore drill, and an
      optional age-encrypted copy off the VM by a key that cannot delete
- [x] Proxmox's firewall around the VM, printed from `.env` and walked by
      `validate.sh`; run on no Proxmox host (section 7)
- [x] `validate.sh` and `smoke.sh`, each check seen to fail but those
      section 8 names
- [x] Every route on the gateway's `chain-household`, each with a
      forward-auth application of its own, and the gateway's
      `make validate` comparing ports, health paths, monitors, shared values
      and profiles with this checkout
- [x] Each service run on its pinned image but CyberChef, whose GHCR image
      would not pull in the test environment (section 7)

---

## 2. Architecture

```
Pi (PI_LAN_IP) ──► VM_APPS_HOST:8080-8086 ──► table inet apps, forward
                                                │ DNAT'd from @pi: accept
                                                │ anything else from LAN_IF: drop
                     ┌──────────────────────────┴──────────────────────────┐
                     ▼                                                     ▼
               apps_direct                                           apps_ingress
               searxng changedetection                               bentopdf it-tools cyberchef
                                                                     privatebin convertx
                     │       ✗ no container reaches another: within        │
                     │         each bridge, between the two, and           │
                     │         through a published port                    │
                     ▼                                                     ▼
   tcp 80 and 443, udp 443 to the internet;                     ✗ no egress at all
   DNS to DNS_SERVERS; never the LAN
```

| Network | Bridge | Subnet, dynamic range | ICC | Internal | Egress the firewall allows |
|---|---|---|---|---|---|
| `apps_direct` | `apps-direct` | `172.27.1.0/24`, `172.27.1.128/25` | off | no | TCP 80 and 443 and UDP 443 to public addresses; DNS to `DNS_SERVERS`; nothing at home |
| `apps_ingress` | `apps-ingress` | `172.27.2.0/24`, `172.27.2.128/25` | off | no | none: it exists so a container can publish a port |

Both lie in `APPS_CONTAINER_RANGE`, `172.27.0.0/16`, which `scripts/lib.sh`
keeps the LAN out of. There is no internal network: no service here calls
another, so none needs a name to reach one by.

Docker's default bridge, `docker0`, is no network of the stack's: an ad hoc
`docker run` lands there, and a `docker build` runs its steps there. The
firewall holds it to DNS to `DNS_SERVERS` and the internet on any port,
never an address at home, and to no container (section 5).

---

## 3. Invariants - do not break these

1. **Every published port binds to `VM_APPS_HOST`**, and only the forward
   chain decides who reaches it. `validate.sh` fails a port on any other
   address or with no single port number, and a `VM_APPS_HOST` that is not a
   private IPv4 address or is unspecified, loopback, link-local or reserved,
   inside `APPS_CONTAINER_RANGE` or `ADMIN_SUBNET`, the Pi's, or one of
   `DNS_SERVERS`.
2. **A published port is filtered in `forward`, never in `input`.** Docker
   DNATs it before routing, so it never reaches `input`: a rule there reads
   as protection and enforces nothing. This is the gateway's invariant 11.
   `validate.sh` walks the rendered table (section 5) and fails any flow
   from `LAN_IF`, TCP, UDP, ICMP or another protocol, that reaches a
   container other than the Pi's, DNAT'd, and any the VM would route from
   one LAN host to another.
3. **No container reaches another.** Both networks are declared with icc
   `false` in `APPS_NETWORKS`; `host-prep.sh` creates them with
   `com.docker.network.bridge.enable_icc=false` and refuses an existing one
   whose bridge, icc, subnet, range or internal flag differ; the template
   drops what enters and leaves each bridge, and both directions between
   the two, which also closes a published port to a container. Traffic
   within a bridge meets either lock only through `br_netfilter`, so
   `host-prep.sh` persists `net.bridge.bridge-nf-call-iptables = 1` and
   fails when it does not read 1. `validate.sh` fails a network with icc
   false that the template does not drop within, one with icc true that it
   does, any ordered pair of bridges without its drop, and any rule earlier
   in the forward chain, as nft lists it, that could accept or jump that
   traffic first; and its walk of the table fails any flow from a container
   to another, on its own bridge or across, by address or DNAT'd to a
   published port, a network with icc true exempt within itself alone.
   `smoke.sh` fails a network made with icc on or on another bridge, the
   sysctl at anything but 1, and any container address or published port
   that a probe on any network opens.
4. **Only SearXNG and changedetection.io reach beyond the VM, and then the
   web alone.** `apps_direct` may send DNS to `DNS_SERVERS`, and TCP 80 and
   443 and UDP 443 to addresses outside the private set; `apps_ingress` may
   send nothing. `validate.sh` fails any other service on `apps_direct`
   (`EGRESS` in its invariants), and walks the rendered table, holding each
   declared network to its class in `smoke.sh`'s `EGRESS` and failing any
   flow to the home ranges, of any protocol, whatever `@private` holds;
   `smoke.sh` fails `apps_direct` reaching 1.1.1.1's 53, an answer from
   1.1.1.1 directly, or the Pi's 443 or 80, and `apps_ingress` reaching the
   internet, the Pi, the resolvers or a name.
5. **Networks are external, declared once** in `APPS_NETWORKS` in
   `scripts/lib.sh`, with the bridge names the firewall template names.
   Every service declares its networks; Compose's project default network
   is an undeclared bridge, and is dropped both ways. Docker's own
   `docker0`, where an ad hoc `docker run` or a `docker build` lands, may
   send DNS to `DNS_SERVERS` and anything to the internet, and nothing to an
   address at home or to a container (section 5). `validate.sh` fails a
   network that is not external or not declared, a declared bridge the
   template never names, one it names that nothing declares, and a row
   whose subnet leaves `APPS_CONTAINER_RANGE`, whose range leaves its
   subnet, or that overlaps another; its walk fails a stand-in undeclared
   bridge that sends anything, or receives anything but the Pi's, and
   `docker0` reaching beyond what it may.
6. **`userland-proxy: false`**, one of the five keys `host-prep.sh` sets in
   `/etc/docker/daemon.json`, keeping every key of the owner's beside them
   (section 5). With the userland proxy, a connection can arrive from the
   bridge's address instead of the Pi's, and the one accept in the forward
   chain stops matching. `smoke.sh` fails while `docker-proxy` runs.
7. **Every service is read-only, runs as a numeric account and group other
   than root's, drops every capability and adds none**, with
   `no-new-privileges`, a restart policy, `container_name: apps-<service>`,
   at most one profile, an exact tag on `docker.io` or `ghcr.io`, and a
   healthcheck asking a port it publishes. `validate.sh` fails each, on the
   model `COMPOSE_FILE` starts and on `compose.yaml` alone, both with every
   profile on, along with privileged mode, a host namespace, a device and an
   unconfined profile. An exception is made in its tables alone (`CAP_ADD`,
   `WRITABLE`, `AS_ROOT`, today all empty) and gets a row in section 5.
8. **State lives in `CONFIG_ROOT/<service>` and nowhere else; configuration
   comes from `config/static/<service>`, read-only.** `validate.sh` fails a
   named volume, the Docker socket, a mount of another service's tree or of
   `CONFIG_ROOT` whole, a tree `apps_dirs` does not list or one it lists
   that nothing mounts, a writable mount from `config/static`, and anything
   else bound in. It fails SearXNG's `settings.yml`, PrivateBin's
   `conf.php` and ConvertX's `soffice` when other accounts cannot read them,
   or run the last, when they do not hold what the stack relies on, and when
   any secret's value appears in a stack file or `config/`. `smoke.sh`
   fails a tree its service cannot write as its own account, or one holding
   a file of another owner, and a ConvertX whose `soffice` is not the
   wrapper.
9. **The settings that keep each app closed are pinned in the resolved
   model** (`PINS` and `ABSENT` in `validate.sh`): SearXNG's and
   changedetection.io's bind address, changedetection.io's version check,
   `file://` and reserved addresses, and ConvertX's registration,
   unauthenticated use and sharing and plain HTTP; and no `PUID` or `PGID`
   given to ConvertX, whose entrypoint would stop on them. `validate.sh`
   fails each other value.
10. **`.env` is never committed, never archived in plaintext**, and holds
    plain `KEY=value` lines only; `load_env` parses it literally, never by
    sourcing it, and `validate.sh` fails a line Compose and the scripts
    would read differently.
11. **Never `nft flush ruleset`.** Docker's rules are in tables of their own.
    `firewall.sh` replaces `table inet apps` and nothing else, restores only
    that table on revert, and installs a drop-in so that stopping
    `nftables.service` deletes that table alone. The rendered file holds
    that table and nothing else: `validate.sh` loads it in a scratch
    namespace after stand-ins for the five tables Docker keeps, and fails
    one that defines another table or flushes, deletes or adds to theirs.
12. **A check must be able to fail.** Every check in `validate.sh` and
    `smoke.sh` was made to fail on purpose, but those section 8 lists as not
    run. A check that cannot run says so and does not count as a pass.
13. **Proxmox's firewall around the VM drops by default both ways, ends each
    way in a drop of its own, and lists the internet it grants**, rendered
    from `.env` by `proxmox_firewall` in `scripts/lib.sh` alone.
    `validate.sh` walks it, at the ports and protocols its rules name as
    well as a fixed set that includes every published port, a second time
    with both policies read as ACCEPT, and holds its internet to the
    complement of table inet apps' private set; `smoke.sh` fails while the
    host does not enforce it (section 5).
14. **The VM's kernel keeps IPv6, and nothing passes over it.** BentoPDF's,
    IT-Tools' and PrivateBin's nginx listen on `[::]:8080` and stop at start
    without it; Proxmox's firewall for the VM accepts no IPv6 either way.
    `host-prep.sh` refuses a kernel without `/proc/sys/net/ipv6`, and
    `smoke.sh` fails when a LAN host answers the VM on `ff02::1`, which
    `ping` hears only because the input chain accepts ICMPv6 echo replies on
    `LAN_IF` ahead of its drop of what conntrack calls invalid (section 5).
    That check has not yet been run (section 8).
15. **The input chain drops by default, and admits SSH from `@ssh_from`
    alone, on `LAN_IF`**: the Pi and `ADMIN_SUBNET`. Beyond SSH it accepts
    established connections, loopback, the ICMP types it lists and DHCP's
    answer; nothing else from the LAN, and nothing from a container,
    reaches a service on the VM itself. `smoke.sh` cannot see this chain
    from the VM, and `firewall.sh` checks only the Pi's accept, so
    `validate.sh` walks it: it fails the chain's policy anything but drop,
    and any flow from `LAN_IF`, over IPv4 or IPv6, or from a bridge, that
    reaches the VM but SSH from those two and the ICMP types the chain
    lists, which the walk holds fixed: another ICMP type, or another
    protocol, accepted fails. Until 2026-10-09 nothing checked it: an accept
    of all of `LAN_IF`, and SSH from the whole LAN, each passed
    `make validate` (section 8).

---

## 4. Relationship to the gateway

This repository is new. Until 2026-10-09 the gateway carried a placeholder
for this VM, a route `apps.${DOMAIN}` on `chain-admin` to
`${VM_APPS_HOST}:8080`; that route, its monitor, its tile and its Authentik
application are gone, replaced by a route per service here. The gateway
points at this repository, as it does at selfhost-media, and compares what
it must agree with from its own `validate.sh` whenever this checkout sits
beside it (`APPS_REPO`, default `../selfhost-apps`); an absent checkout or
`.env` is a note there, naming what was not compared.

The contract, all of it:

- `VM_APPS_HOST`, `PI_LAN_IP`, `ADMIN_SUBNET` and `DOMAIN` mean the same
  thing in both `.env` files, and `COMPOSE_PROFILES` here is
  `APPS_PROFILES` there. The gateway's `validate.sh` compares all five.
- Each port the gateway routes to is published here on `VM_APPS_HOST`, in
  the short form its `validate.sh` reads in `stacks/*.yaml`
  (`- ${VM_APPS_HOST:?...}:HOST:CONTAINER`): 8080 SearXNG, 8081 BentoPDF,
  8082 IT-Tools, 8083 CyberChef, 8084 PrivateBin, 8085 ConvertX, 8086
  changedetection.io. A port written any other way reads there as one this
  VM does not publish; this repository's `validate.sh` fails one before the
  gateway does.
- Each Compose service name here is the gateway's router, service and Uptime
  Kuma monitor key, and each health path its Traefik health check and
  monitor ask is what the service's healthcheck asks, at the published port:
  `/healthz` for SearXNG, `/healthcheck` for ConvertX, `/` for the rest. A
  monitor waits for its profile in `APPS_PROFILES`. The gateway's
  `validate.sh` compares the keys, paths, ports and profiles, and fails a
  monitor whose port belongs to another service.
- SearXNG's `SEARXNG_BASE_URL` and changedetection.io's `BASE_URL` name
  `search.${DOMAIN}` and `watch.${DOMAIN}`, the gateway's routes to them;
  its `validate.sh` checks each app's own address against its route.
- Every route is on `chain-household`: headers, `lan-only`, compress and
  Authentik forward auth, with no rate limit. Each has a forward-auth
  provider and application of its own in the gateway's
  `config/static/authentik/blueprints/access.yaml`, slugs `search`, `pdf`,
  `tools`, `chef`, `paste`, `convert` and `watch`, each bound to no group,
  so anyone who can sign in passes, with the second factor the gateway's
  Authentik requires on every login. No OpenID client returns to this VM.
- The `searxng` router writes no access log (`observability.accessLogs:
  false`), since every search is in its URL (the gateway's AGENTS.md
  section 5).
- The gateway drops WireGuard peers' traffic to every private address,
  `VM_APPS_HOST` included, because from here a peer is indistinguishable
  from Traefik. A peer reaches the stack through Traefik alone.
- `DOMAIN` is the gateway's private zone, published nowhere: AdGuard's
  `*.${DOMAIN}` rewrite answers each name with the Pi. The gateway publishes
  nothing to the internet but WireGuard, so every URL in these docs works on
  the LAN or through the tunnel only.
- The Pi answers every LAN host on 80, and its Squid refuses every
  destination at home (the gateway's `internal_dst`). `smoke.sh` proves
  Proxmox's firewall around this VM by the first, the Pi's 80 timing out
  for this VM alone, with the Pi's 443, which that firewall grants, as the
  control; the firewall grants 3128 on the strength of the second.
- The gateway's recovery tools, Traefik's dashboard, AdGuard and wg-easy,
  answer the LAN with no second factor, and refuse `VM_APPS_HOST` by its
  address: its `recovery-refused` answers 418 at `traefik.`, `dns.` and
  `vpn.${DOMAIN}`, which `smoke.sh` checks from here. Its `input` chain
  drops this VM at the Pi's sshd and wg-easy's API.
- The gateway's Homepage shows one tile for this VM, SearXNG's, under
  Servers, asking what its monitor asks, `:8080/healthz`: SearXNG runs under
  no profile, so its status is the VM's.

---

## 5. Decisions already made - do not silently revert

Rows dated 2026-10-09 were decided as this repository was built, with the
owner's design of that day.

| Decision | Rationale | What a naive change would break |
|---|---|---|
| A **VM**, not an LXC container or the Proxmox host | The VM's kernel owns its nftables table and its Docker daemon, so neither can touch the hypervisor or another guest, and "an ordinary LAN host that answers the Pi" is literally true. The same reason as selfhost-media's | Docker in an LXC shares the host's kernel and nftables; on the host itself, a firewall mistake reaches every guest |
| **Proxmox's firewall around the VM**, printed by `make proxmox-firewall` and written to `/etc/pve/firewall/<vmid>.fw` by hand: in, the Pi and `ADMIN_SUBNET`'s SSH and ping; out, `DNS_SERVERS`' 53, the Pi's 443 and 3128, and the public IPv4 internet as listed ranges; no IPv6, no DHCP, and no address or MAC but the VM's own; both policies drop, and each way ends in a drop of its own | Root on the VM can rewrite table inet apps and Docker's rules; Proxmox enforces this one at the VM's network device, out of its reach. selfhost-media's file and renderer, the same grants for every VM so the gateway's view of each is one: `proxmox_firewall` here prints media's output but for one comment (diffed against media's own function on the same `.env`). Nothing here signs in to Authentik, so the Pi's 443 is kept as the control `smoke.sh` opens beside its canary on the Pi's 80, and 3128 is the Squid the VM may fetch packages through. Media's AGENTS.md section 5 records why the internet is listed rather than granted as "everything but home", and the closing drops, from pve-firewall 6.0.6 run on its file; here `validate.sh` walks the printed file over 2,004 flows (section 8), and no Proxmox code was run on it | Media's row: a drop of the private ranges ahead of an accept-all hands the LAN back the moment Proxmox skips the drop; `policy_out: ACCEPT` passes IPv6 link-local to every device in the house; another grant to the Pi opens that service to a root VM; a value typed on the host rather than printed from `.env` drifts unseen |
| The VM's network device carries **VLAN Tag 1** | On the gateway's VLAN-aware `vmbr0` a device with no tag is a trunk for VLANs 2-4094 as well, so root on the VM could open a sub-interface on the DMZ's VLAN past both Proxmox's firewall and the Pi. Media's AGENTS.md section 5 and the gateway's have the derivation | Clearing the tag hands a compromised VM the DMZ's VLAN, and nothing on the VM sees it |
| **2 GiB, ballooning down to 1 GiB; with `convert`, 3 GiB down to 2 GiB**, sized for the host as it is: a desktop with a Ryzen 5 2600 and 16 GB of memory, holding every guest and Proxmox itself (2026-10-11) | The owner named the host on 2026-10-11. The three LAN VMs had asked for 14 GiB, 15 with `convert`, and Proxmox wants about 2 GiB more, with the DMZ's VMs still to come: more than 16 GB holds. The media VM's 6 GiB is pinned by its card, so the guests that can give memory back do. This one idles in about 225 MiB (section 8), so a 1 GiB floor costs it nothing; with `convert` the floor rises to 2 GiB, because ConvertX's 512 MiB `/tmp` is a tmpfs and a running LibreOffice is memory the balloon cannot take back. The gateway's docs/08-proxmox.md, section 10, has the whole budget | A 1 GiB floor with `convert` on lets the balloon squeeze a conversion into the OOM killer when the host is busiest; no balloon at all leaves the host short as soon as the DMZ's VMs run |
| **Every route on the gateway's `chain-household`, each with a forward-auth application of its own, bound to no group** | The gateway's decision of 2026-10-09, relied on here. The utilities are the whole household's, and most have no sign-in of their own, so forward auth is the lock between them and every appliance on the LAN: `chain-internal` has none, `chain-admin` refuses the household outside `ADMIN_SUBNET`, and `chain-authenticated`'s rate limit answers part of a single-page app's first load 429 (the gateway's AGENTS.md section 5). `forward_single` is per host, so each route has its provider, slug its host's first label | Binding them to a group leaves out every member `make invite` adds; on `chain-internal` a television reaches a search engine and a paste service that ask nobody |
| Published ports admitted by **`ct status dnat` from `@pi`**, not by a port list | Every published port is covered, including one added later; there is nothing to keep in step. It matters more here than on the media VM, since most of these apps have no login behind forward auth | A port list drifts, and the drift is a port open to the LAN, around Authentik |
| **Two networks, two egress classes, no internal network** | Each container gets the least that works: SearXNG and changedetection.io fetch from the web, and nothing else here starts a connection: the static tools run in the browser, and PrivateBin and ConvertX are handed what they work on. No service calls another, so no network gives one a name to call. `validate.sh` keeps `apps_direct` to its two (`EGRESS`), a decision of its own for any third | One network gives every container the egress of the most demanding; an internal network hands every service a neighbour to reach by name |
| **No container reaches another, enforced twice, between the networks and through a published port as well**: icc off on both networks, and four drops in the forward chain, within `apps-direct`, within `apps-ingress`, and each way between them | Decided on 2026-10-09, beyond the design's drops within each bridge. A compromised SearXNG has no business with changedetection.io's port, nor BentoPDF with PrivateBin's. Docker's icc option is set at creation and lost on a network recreated by hand; the template's drop holds regardless. Between two networks Docker's isolation refuses a container's address but not a published port: a container asking for `VM_APPS_HOST:8084` is DNAT'd as the Pi is, then forwarded from one bridge to the other, never through `LAN_IF`, so only the cross drops see it, and SearXNG's image proxy would fetch it for any result naming it. Run on scratch networks against Docker 29.8.2 (section 8): with icc off and the four drops gone, only the hairpins across networks opened; with icc on and the drops in place, nothing did; with both gone, every address and hairpin within a network opened. In a scratch namespace with the rendered table, removing the four lines made exactly the four matching probes fail | Removing the cross drops "because Docker isolates networks" reopens every published port to every container; relying on icc alone leaves a recreated network open; an accept above the drops leaves them nothing to see, which `validate.sh` fails |
| **`br_netfilter` loaded and `net.bridge.bridge-nf-call-iptables = 1` persisted** by `host-prep.sh` (`/etc/modules-load.d/apps.conf`, `/etc/sysctl.d/90-apps.conf`) | A packet between two containers on one bridge is switched, not routed, and meets the forward hook, the template's drops and Docker's icc rule alike, only through `br_netfilter` with that sysctl at 1. Docker normally sets it; the table does not rely on that. `systemd-sysctl` runs after `systemd-modules-load`, so a boot has the module before the setting | At 0 both locks within a bridge see nothing, and every check above still reads the configuration as right; `smoke.sh` fails it |
| **Direct egress is the web alone**: TCP 80 and 443 and UDP 443 to addresses outside the private set, DNS to `DNS_SERVERS` and no other resolver | Decided on 2026-10-09, narrower than the media VM's "anything public". SearXNG's image proxy fetches whatever image URL a result names, following redirects, with no private-address check (`webapp.py` L1016-1083 at 2026.10.23-629368e40, where it answers at `/image`; it fetched from its own loopback on 2026-10-17, 2026-10-22 and 2026-10-23, section 8). changedetection.io fetches whatever a member asks it to watch; 0.70.2 refuses a private or reserved address before it connects, at the address the watch names and at each redirect (`is_fetch_url_allowed` in `validate_url.py`, which resolves the name afresh, and the redirect loop in `content_fetchers/requests.py`; seen in the stand-in house at 0.60.7, both files byte for byte the same at 0.60.8 and 0.60.9 and changed at 0.60.10 only in how a Jinja2 template is recognised and in the fetcher's PDF flag, each of which refused watches of private addresses the same way, section 8), unless `ALLOW_IANA_RESTRICTED_ADDRESSES` is true, but it looks the name up again to connect, and a later release may check less. Of its notifications, only those through its own `get://`, `post://` and like handlers are checked so: apprise's own services, `json://` among them, delivered to the container's loopback at 0.60.8 and 0.60.9 alike (section 8). So the firewall's private set is what holds after SearXNG's redirects, for a notification through one of apprise's services, and against a DNS answer that changes between check and connection, a parser difference or a release, the router's own public address aside (section 7, item 24). Nothing here speaks anything but HTTP, HTTPS and HTTP/3, so a compromised container cannot send mail, open SSH or tunnel out on another port. SearXNG's engines that use HTTP/3 fall back to TCP | Widening it to every port lets a compromised container out on anything; dropping the private set turns the image proxy into a way to the router, the NAS and Proxmox. A watch on another port, or on an address at home, fails: by design, and docs/03-services.md says so |
| Bridges accepted **by name**; any other bridge dropped both ways; and **`docker0`, for an ad hoc `docker run` or a `docker build`, held to DNS to `DNS_SERVERS` and the internet on any port**, never an address at home and no container | The networks are declared, with their bridge names pinned; a Compose default network or a hand-made one sends and receives nothing. selfhost-media's rule. `docker0`'s was decided on 2026-10-09 after the stand-in run: media's template then accepted it both ways, as this one did, and in a scratch namespace a container on it reached the Pi's 443, a LAN host and a container on `apps-ingress` (section 8). Media has held it the same way since 2026-10-10. A troubleshooting container is run there by hand, and a build step runs whatever a package's install script says; neither has business with the router, the NAS, Proxmox or a published port here past the gateway's sign-in. So `docker0` is held to direct's rule, DNS to the resolvers and nothing in the private set, but not narrowed to the web as direct is: a build fetches from wherever its steps name, and a troubleshooting container may be there to test another port. Its last rule drops whatever else it sends, and the undeclared-bridge drops that follow refuse anything new into it but the Pi's DNAT'd connections. `validate.sh` walks it (section 3, item 5) | A `br-*` wildcard trusts whatever Docker creates next; `docker0` accepted both ways again hands any ad hoc container or build step the house and every published port here, around forward authentication; narrowed to the web, a build that fetches from another port fails |
| **`validate.sh` walks table inet apps as the kernel evaluates it**, over some 77,000 flows with the test `.env`, and holds each to the model section 3 records; a rule it cannot read fails | Decided on 2026-10-09, after the stand-in run showed an accept of all of `LAN_IF` in the input chain, and SSH accepted from the whole LAN, each passing `make validate` (section 8): that `nft` parses a file says nothing of what it does, `smoke.sh` cannot see the input chain from the VM, and `firewall.sh` checks only the Pi's accept. The walk takes the listing `nft` gives of the table loaded in a scratch namespace: every chain on a hook sees each new connection, the first verdict in each decides, else its policy, a drop in any is final, and `jump` and `goto` are followed. Each flow is held to its place in the model: SSH from the Pi and `ADMIN_SUBNET` on `LAN_IF`, and nothing else to the VM itself but the ICMP types the input chain lists; the Pi, DNAT'd, the one way from the LAN to a container, and nothing routed LAN to LAN; out of `LAN_IF`, each declared network as `smoke.sh`'s `EGRESS` classes it, read from its `declare -A` line, and `docker0` to `DNS_SERVERS`' 53 and the internet; no container to another; a stand-in undeclared bridge to and from nothing, the Pi's DNAT'd connection into it or `docker0` neither required nor refused. Every address and port the table names is tried at its edges and either side, and an address inside a bridge's subnet as a container there as well, since a service given that address is the one a rule keyed on it lets through; a named set is read as what it holds, for interfaces and protocols as for addresses and ports. The flows are TCP and UDP at those ports, every ICMP and ICMPv6 type `nft` has a name for, and GRE, ESP, AH, SCTP and any other protocol the table names, without ports; a `th` port, which in another protocol's header is something else, GRE's protocol for one, is read only in a rule that keeps to TCP and UDP. The home ranges are fixed in the walk, not read from `@private`, so a range taken out of the set fails; so are the ICMP types the input chain may take, so one added to the table fails until it is added to the walk. The file is held to table inet apps alone: loaded in the scratch namespace after stand-ins for the five tables Docker 29 keeps through iptables-nft, it fails if the ruleset then holds another table, or theirs are not as they were, as `flush ruleset` would leave them (section 7, item 27). A match, statement or hook it does not model, such as a mark, a raw payload, a verdict map, a rate-limited verdict or a chain on `output`, fails by name, as does a network with no `EGRESS` class. Forwarded IPv6 is not walked: no network here has it, and Proxmox drops it. Where `nft` cannot list the table it is a note, as the forward chain's order check is | A grep for the rules expected passes a rule added above them, or one widened beside them; a walk that passed over what it cannot read would let a `meta mark` accept through unseen; reading the home ranges from `@private` passes a set with one taken out; listing the one table passes a second in the file, and walking TCP and UDP alone an accept of ICMP or GRE |
| **All seven services read-only, with no capability, as a numeric account**: SearXNG as `977:977`, the three static tools as `101:101`, and PrivateBin, ConvertX and changedetection.io as `PUID:PGID` | Decided on 2026-10-09, departing from the design's PrivateBin as `65534:82` and ConvertX started as root to drop to `PUID`. SearXNG's image runs as root with Docker's default capabilities and its entrypoint drops neither; the static tools are already 101 in their images, pinned so a later image that starts as root does not. Run as `PUID`, every tree in `CONFIG_ROOT` has one owner, which `host-prep.sh` creates and `restore.sh` gives back with one `chown`. Tested at the pins (section 8): PrivateBin 2.0.6's s6, nginx and php-fpm, 2.1.0's on 2026-10-22 and 2.1.1's on 2026-11-06, ran as 2000 and wrote a paste 2000:2000 0640; ConvertX v0.19.0, with `PUID` unset so its entrypoint skips `usermod` and `gosu`, converted with LibreOffice, ImageMagick, pandoc, calibre, Inkscape and ffmpeg as 2000:2000 with `UMASK` honoured; changedetection.io 0.60.7, 0.60.8 on 2026-10-10, 0.60.9 on 2026-10-17, 0.60.10 on 2026-10-27 and 0.70.2 on 2026-11-06 wrote its datastore as 2000:2000. Every container showed `CapEff` and `CapBnd` zero and `touch /` refused | Giving ConvertX `PUID` back: its entrypoint runs `usermod` as no root, on a read-only root, and stops (`validate.sh` fails it, `ABSENT`). Running PrivateBin as `65534:82` splits `CONFIG_ROOT` between two owners, and the restore's `chown` locks PrivateBin out of its pastes |
| **The VM's kernel keeps IPv6**, and the three nginx images keep their own `listen [::]:8080` | BentoPDF's, IT-Tools' and PrivateBin's nginx stop at start when a listen cannot open, and their switches for dropping that line rewrite files at start, which a read-only root refuses; a copy of upstream's nginx configuration in git would drift at every image bump. So the kernel keeps IPv6, `host-prep.sh` refuses one without it, and Proxmox's firewall accepts no IPv6 either way. SearXNG and changedetection.io bind `0.0.0.0` (`GRANIAN_HOST`, `LISTEN_HOST`), since granian's default `::` stops at start without IPv6 | Booting with `ipv6.disable=1` stops three of the seven at start; a copied nginx configuration falls behind its image |
| **The input chain accepts ICMPv6 echo replies on `LAN_IF` ahead of `ct state invalid drop`** | Decided on 2026-10-09, after review. `smoke.sh` proves that Proxmox passes no IPv6 by pinging `ff02::1`. Each host answers from its own address, which matches no connection conntrack keeps for a ping sent to a group, and conntrack starts none for an echo reply (`nf_conntrack_proto_icmpv6.c`), so every answer reads as invalid: dropped there, before any accept, the check could never fail. The kernel discards an echo reply no ping asked for, so the line opens nothing. Its IPv4 analogue was run in a scratch namespace (section 8): before the invalid drop, broadcast echo replies reached the socket; after it, none did. selfhost-media's input chain, from which this one was ported, has had the same line since 2026-10-10 | Folding it into the chain's ICMPv6 set, which comes after the invalid drop, or deleting it as an unsolicited accept, leaves the IPv6 check passing whatever Proxmox does |
| **SearXNG 2026.11.5-3e95f6cd2**, from `docker.io/searxng/searxng`; its index digest when chosen was `sha256:ffad724acd87b8dd312328d18da88ddd42e5c4b1d23231594662620053c13cae`, Docker Hub's and GHCR's alike | SearXNG has no stable branch: every merge is a tag, `YYYY.M.D-<commit>`, and engines break as search sites change their markup, so the pin goes stale faster than the others; `check-tags.sh` orders such a tag by its date (below). Moved on 2026-10-17 from 2026.10.7-6671d89be, ending the hold over the builds of 2026-10-09, as the owner asked for every service at its newest release: 2026.10.16-8252c0bf6 was the newest of the 12 builds since, and upstream's master, when read, and every one of the 19 commits behind them was read in upstream's history. No security fix; `searx/settings_defaults.py`, `preferences.py`, the plugins, the templates, the limiter, `limiter.toml`, `botdetection/`, the settings loader and the container's entrypoint and Dockerfiles unchanged, and `searx/settings.yml` only in the website of the ayo engine, which is off, so every key `settings.yml` sets keeps its name and its default. One change touches this stack: since 2026.10.15 (`b00212a83`) the image proxy answers at `/image`, not `/image_proxy`, so that an image a member saves is not named for SearXNG, and fetches over the default network, offering HTTP/2, where a network of its own kept it to HTTP/1.1. The setting and its lock keep the name `image_proxy`, nothing here or in the gateway names the path, and a page opened before the move shows no thumbnails until it is reloaded. Beside it: image descriptions that vanished in Firefox are back; fixes to xprivo, yep and resulthunter, each off by default here; upstream's CI actions and web-client types bumped; and, read on 2026-10-10 in the builds of 2026-10-09, translations, a translated hotkeys help, rebuilt web-client assets, log calls rewritten for pylint and granian 2.8.4. The image's Python moved from 3.14.7 to 3.14.8, with CPython's security fixes, and of its packages only granian and pycparser. Run on 2026-10-17 with the stack's flags and this `settings.yml` (section 8). Moved on 2026-10-22 to 2026.10.19-81371861f, the newest of the 7 builds since and upstream's master when read, each of its 7 commits read in upstream's history. No security fix; `searx/webapp.py`, `settings_defaults.py`, `searx/settings.yml`, `preferences.py`, the plugins, the templates, the limiter, `limiter.toml`, `botdetection/`, the settings loader, `searx/network/` and `requirements-server.txt` byte for byte the same, so every key `settings.yml` sets keeps its name and its default, and every line of `webapp.py` cited here its place. Brave's engine, on by default, is mended (#6819): it sends curl's own `Accept-Encoding` again and reads the results Brave then serves inside a script; DuckDuckGo, on by default, no longer fails a search for a colour code; andisearch came and went, off throughout. The two Dockerfiles became one with the same steps, and the entrypoint exits 1, not 127, when the settings file or a mounted directory is missing, which nothing here reads; of the image's packages only typer moved, to 0.27.3, on the same Python 3.14.8 and OpenSSL 3.6.5. Run on 2026-10-22 beside the pin it replaces (section 8). Moved on 2026-10-23 to 2026.10.23-629368e40, the newer of the 2 builds since and upstream's master when read, both of its commits read in upstream's history. `searx/`, `container/` and `requirements-server.txt` byte for byte the same, so every key `settings.yml` sets keeps its name and its default, and every line of `webapp.py` cited here its place; the commits move certifi from 2026.7.22 to 2026.10.19 in `requirements.txt`, and the web client's build tools, which the image does not run. In the image only `searx/version_frozen.py` differs under `/usr/local/searxng`, and of its packages certifi and pycparser moved, on the same Python 3.14.8, OpenSSL 3.6.5 and entrypoint. What reaches this stack came with its base, `searxng/base`, rebuilt on 2026-10-23 from Void Linux: on 2026-10-20 Void stopped exporting as TLS roots the roots Mozilla trusts for e-mail alone, and took NSS 3.131.1's removal of three emSign roots. So the CA bundle SearXNG checks every engine and every image it fetches against, the image's `SSL_CERT_FILE`, which `searx/network/client.py` hands to curl, went from 170 roots to 118: those NSS 3.132 trusts for TLS, the very set of alpine 3.24.3's bundle. A site whose chain ends only at one of the 49 e-mail roots dropped, DigiCert Global Root CA, GlobalSign Root CA and the Entrust and QuoVadis roots among them, now fails in SearXNG as it does in Firefox, the engine reported with "SSL error: certificate validation has failed"; no engine could be asked here (section 8). Beside it liblzma moved from 5.8.3 to 5.8.4. Run on 2026-10-23 beside the pin it replaces (section 8). Moved on 2026-10-27 to 2026.10.27-cb74e7f81, the newest of the 3 builds since, `latest`'s and upstream's master when read, each of its 3 commits read in upstream's history. No security fix. Autocomplete's requests carry SearXNG's outgoing timeout again and fail on an HTTP error (#6886), both of which they had lost, and autocomplete is off here; tagesschau, off by default, leaves the general category (#6882); and translations were updated. `searx/webapp.py`, `searx/settings.yml`, `settings_defaults.py`, `preferences.py`, the plugins, the templates, the limiter, `limiter.toml`, `botdetection/`, `searx/network/`, `container/` and both requirements files byte for byte the same, so every key `settings.yml` sets keeps its name and its default, and every line of `webapp.py` cited here its place; the image keeps Python 3.14.8 and OpenSSL 3.6.5. Run on 2026-10-27 beside the pin it replaces (section 8). Moved on 2026-10-30 to 2026.10.30-ffa88e3ba, the newest of the builds since and upstream's master when read, each of its 11 commits read in upstream's history. No security fix. python-dateutil moved from 2.9.0.post0 to 3.0.0, curl_cffi from 0.16.3 to 0.17.0, certifi to 2026.10.23 and granian to 2.8.5; xprivo, off by default here, reports a rate limit as one; the currency, external bang, Ahmia and user-agent data were refreshed; and translations. The last two commits are upstream's CI alone. `searx/webapp.py`, `searx/settings.yml`, `settings_defaults.py`, `preferences.py`, the plugins, the templates, the limiter, `limiter.toml`, `botdetection/`, `searx/network/` and `container/` byte for byte the same, so every key `settings.yml` sets keeps its name and its default, and every line of `webapp.py` cited here its place; the image keeps Python 3.14.8. Run on 2026-10-30 beside the pin it replaces (section 8). Moved on 2026-11-03 to 2026.11.2-cccbc9e15, the newest of the 5 builds since, `latest`'s and upstream's master when read, each of its 5 commits read in upstream's history. No security fix. A new engine, ReaderFunded, arrives in `searx/settings.yml` inactive, so the 81 engines on are the pin's, by name; Qwant's request parameters and the Brave API engine's cache header change; the Tor check's timeout drops from 60 seconds to 10, that check unused here; and the web client's dependencies moved. `searx/webapp.py`, `settings_defaults.py`, `preferences.py`, the plugins, the templates, the limiter, `limiter.toml`, `botdetection/` and `container/` are byte for byte the same, and `searx/network/` but that timeout, so every key `settings.yml` sets keeps its name and its default, and every line of `webapp.py` cited here its place; the image keeps Python 3.14.8. Run on 2026-11-03 beside the pin it replaces (section 8). Moved on 2026-11-06 to 2026.11.5-3e95f6cd2, two commits on, each an engine's fix, boardreader renewing its session and braveapi no longer reading web results as news, neither touching what this stack sets or the tracker list; run that day beside the pin it replaces (section 8). The container has run granian, not uWSGI, since 2025-07-04, so the old advice to let it write `uwsgi.ini` on a first start no longer applies. Its caches are SQLite files in `/tmp` and every preference is in the browser's cookie, so it keeps no state | Pinning `latest`; moving the pin unread, when a merge can change defaults or paths: one in the week before 2026.9.23 turned several image engines off, one on 2026-10-02 the DOI rewrite on, and one on 2026-10-15 moved the image proxy |
| **SearXNG rebuilt here without jsDelivr**: `apps-searxng:2026.11.5-3e95f6cd2`, from `images/searxng` over upstream's image, its tracker remover's rules asked of GitHub, where ClearURLs publishes them, then of ClearURLs' own two hosts | The tracker remover loads ClearURLs' rules from the first of three addresses that answers, jsDelivr's copy first (`searx/data/tracker_patterns.py`, `CLEAR_LIST_URL`, at 2026.11.5-3e95f6cd2), so every start of SearXNG asked jsDelivr. The image is upstream's with that address made GitHub's for the same file, `ClearURLs/Rules` on its `gh-pages` branch, so three sources remain, and the module's compiled copy made again: upstream compiles it as an unchecked hash, which Python runs whatever the source says, so the old list would have stayed. No step fetches anything; the build fails if the list no longer names jsDelivr once, or if a file but the three icon engines', removed in `settings.yml`, still names it. Run on 2026-11-03, and at 2026.11.5-3e95f6cd2 on 2026-11-06 (section 8) | Pulling upstream's image again has SearXNG ask jsDelivr at each start; editing the source without its compiled copy changes nothing. `validate.sh` holds the tag to the Dockerfile's and `pull_policy` to never |
| **SearXNG's limiter off, with no Valkey**, and `public_instance` false | The limiter keeps bots from getting a public instance's address CAPTCHA'd. Only household members holding an Authentik session reach this one, and the gateway publishes nothing to the internet. On, it needs a Valkey of its own, answers anything but a browser 429, the gateway's health checks on `/` and scripts included, and with no trusted proxy configured counts the whole household as one client, the Pi (`limiter.py`, `botdetection/` at the pin; observed with Valkey 9.1.2: plain `curl` got 429, the sixteenth search in 20 seconds from one client got 429). `/healthz` is exempt, which is why every health check asks it. `validate.sh` fails `limiter` or `public_instance` not `false`; `smoke.sh` fails the limiter on | Turning it on "for safety" breaks every client but a browser and makes the household one bucket; leaving it on without Valkey logs that it requires one and limits nothing |
| **SearXNG searches by GET, with the image proxy on, both locked** in `preferences.lock` | A forward-auth session that has lapsed sends the browser through Authentik and back to the URL it asked for: with GET the query is in it and survives, with POST the body is lost and the first search after every lapse lands on the front page (reasoned from the forward-auth design, not run end to end). The image proxy fetches thumbnails as SearXNG, HMAC-signed with the secret, so no member's browser shows an image host its address or takes its cookies. Locked, no browser's Preferences may change either. The cost of GET is that the query is in the URL, which the gateway's `searxng` router therefore keeps out of its access log | POST loses searches behind forward auth; with the proxy off every browser fetches every thumbnail from the image hosts; unlocked, one browser's choice undoes either for itself |
| **SearXNG's settings merged over upstream's**: `use_default_settings` with the onion engines `ahmia` and `torch` removed, and the icon engines `devicons`, `lucide` and `selfhst icons`, autocomplete and the favicon resolver off, HTML results only, no query in the page title, safe search 0 and no DOI resolver by default | Merged, the file holds only what differs, so an upstream default changes with the pin unless this file spells it out, which it does for everything the rest of the repository relies on. The onion engines answer only through Tor and failed to load at every start. The three icon engines take their data from jsDelivr, which nothing here reaches; off by default, any browser could turn them on in Preferences, and removed, none can, which `validate.sh` holds. Autocomplete would send each query as it is typed to a third party, and a browser's own address-bar suggestions fail behind forward auth anyway (Firefox fetches them without cookies); the favicon resolver would learn every result's domain. Safe search is each browser's to change in Preferences unless added to the lock. The DOI resolver, decided on 2026-10-10: since 2026.10.2 a resolver chosen in `default_doi_resolver` or a browser's Preferences turns the Open Access DOI rewrite on, and upstream's default is oadoi.org, so every paper among the results would link through oadoi.org, which would learn each one a member opens; with `""` a paper links to its own site, as at every pin before, and a member may choose a resolver for their own browser. Seen in the pinned image (section 8) | `use_default_settings` removed makes this file the whole configuration, with no engine in it, which `validate.sh` fails; autocomplete on sends partial queries out; `default_doi_resolver` removed sends every click on a paper through oadoi.org |
| **SearXNG's key from `.env` alone**, `SEARXNG_SECRET`, and none in `settings.yml` | Unset, SearXNG refuses to start on upstream's published `ultrasecretkey` - outside debug mode only (`webapp.py` L1380 at the pin). It signs the image proxy's links and nothing stored, so a new one breaks only the thumbnails of a page already open. `validate.sh` fails a `secret_key` anywhere in the file and any secret's value in git; `smoke.sh` compares the key SearXNG signs with to `.env`'s by HMAC over a fresh nonce, never printing either | A key in git is a key in every clone; a container not recreated since `.env` changed keeps its old key, which `smoke.sh` names |
| **No VPN for SearXNG** | Decided on 2026-10-09. The engines see the home's address, and SearXNG removes the rest: cookies, accounts, the browser's fingerprint and every thumbnail host's contact with a browser (a map, a video or a track a member opens loads from its own site: docs/03-services.md). Three ways to hide the address were weighed and recorded, not taken. **gluetun** beside SearXNG, as the media VM's namespace: a second VPN key, as the media VM's gluetun is on another Docker host and a proxy there would break that VM's "answers the Pi alone"; and VPN exit addresses are CAPTCHA'd and rate-limited by Google, Bing, DuckDuckGo and Brave, which suspend an engine for an hour, seven days or fifteen (`search.suspended_times` at the pin), degrading every result for the household. **The Pi's Squid**: the same home address, so no privacy gained, HTTPS through it is CONNECT only so nothing is cached, it loads the Pi, and its job is a package cache with every home destination denied; an allowlist for some eighty engines and any image host cannot be kept. **Tor** (`using_tor_proxy`): the worst CAPTCHA rates of the three, for the two onion engines' sake. An optional gluetun profile remains open to the owner who values the address over the results | Routing it through a VPN without the owner's choice trades result quality for a privacy the household did not ask for; through Squid gains nothing and burdens the Pi |
| **BentoPDF's self-hosted build, rebuilt here without jsDelivr**: `apps-bentopdf:2.8.11`, from `images/bentopdf` over `docker.io/bentopdfteam/bentopdf-simple:2.8.11`; its index digest when chosen was `sha256:3bbab98791694b77bc70ab03bf1b2ea89e568a75ef172c27d95cbdbdf810038f`, the same as `ghcr.io/alam00000/bentopdf-simple:v2.8.11` | The self-hosted build has every PDF tool and none of bentopdf.com's own pages, as upstream advises. `bentopdfteam` is the Docker Hub account upstream publishes to; `bentopdf/bentopdf-simple` there is marked deprecated and stopped at 1.x. 2.8.8 was past its four advisories of 2026 (a stored XSS fixed in 2.8.3, two SSRFs in its CORS-proxy worker and a timestamp URL fixed in 2.8.7) and dropped its analytics. Every PDF is processed in the browser, so the VM serves files and nothing more. Its `PORT`, `DISABLE_IPV6` and `ROBOTS_NOINDEX` rewrite files at start, refused by the read-only root, so each stays at its default. Moved on 2026-10-22 to 2.8.10, of 2026-10-19, after 2.8.9 of 2026-10-18, which was published as no image; both releases' notes and the source from 2.8.8 read. 2.8.10 fixes two advisories against every release to 2.8.9, GHSA-v77x-cvmx-ggp4 and GHSA-qch9-77q9-j7p6, unpublished when it was chosen; its one security commit hardens the sanitise, flatten, redaction and signature validation tools, which run in the browser, upstream's own Cloudflare proxies, and the Content-Security-Policy, whose `script-src` now names the five jsDelivr package folders the tools load rather than all of jsDelivr. The image's account, entrypoint, port, nginx's pid path, its listens and every other header are as they were, and of its start scripts one now calls apk with `--no-network`; nginx moved from 1.31.4 to 1.31.7. New redirects, relative, send renamed tools' old addresses to the new (`/pdf-to-docx` to `/pdf-to-word`, `/decrypt-pdf` and `/encrypt-pdf` to `/unlock-pdf` and `/protect-pdf`), and `/en/` and a trailing slash to the page; the service worker is now served `no-cache`, where 2.8.8 sent it with a year's `max-age`, keeps a new cache and caches no answer that arrived through a redirect. Its signature and timestamp tools use no proxy here, upstream's serving bentopdf.com alone since 2.8.9 (section 7, item 3). Run on 2026-10-22 beside 2.8.8 (section 8). Moved on 2026-11-03 to 2.8.11, of 2026-10-31, its 88 commits since 2.8.10 read; none is marked a security fix. Every tool still runs in the browser: compression moves to upstream's own engine, Hyper Compress, a WebAssembly module the site serves itself and runs in a worker; the Multi Tool's page grid gives way to the PDF engine's organiser; Markdown to PDF renders LaTeX; and tools can be marked as favourites. The image's account, entrypoint, port, listens, start scripts but one, and Content-Security-Policy, `script-src` and all, are 2.8.10's; nginx moved from 1.31.7 to 1.31.8. `ROBOTS_NOINDEX` now writes a header to `/etc/nginx/tmp`, a tmpfs here, rather than rewriting the pages, and is left off. The site grew from 263 MB to 534 MB, mostly every page translated, and the image from 437 MB to 736 MB; the hosts its code names are 2.8.10's, but for four in links of its documentation and blog pages, none fetched. `/` is cached five minutes rather than an hour, `/tools` now redirects to `/`, and `/docs` answers without a redirect. Its signature and timestamp tools still use upstream's CORS proxy on bentopdf.com alone. Run on 2026-11-03 beside 2.8.10 (section 8). From 2026-11-03, as the owner asked, no tool loads from jsDelivr. Its engines' addresses are fixed when the image is built (`VITE_WASM_*`, `VITE_TESSERACT_*` and `VITE_EMBEDPDF_FONTS_URL`, read in `src/js` at 2.8.11), and a browser's own setting reaches only that browser, so the stack builds `apps-bentopdf` over upstream's image: Docker fetches npm's tarball of each package a tool loads, PyMuPDF 0.11.16, Ghostscript 0.1.1, CoherentPDF 2.5.5, tesseract.js 7.0.0 and its core, Tesseract's English data, EmbedPDF's PDFium 2.9.1 and its seven Noto font packs, checked against a sha256 pinned in the Dockerfile (npm's sha512 checked when it was taken), and unpacks each at `/npm/<package>@<version>/`, the path jsDelivr serves it at, so one rewrite of the origin, to `ORIGIN`, `https://pdf.${DOMAIN}`, moves every address: the site's, those inside tesseract.js's worker, and the service worker's. Absolute, since Tesseract's worker is a blob that resolves nothing relative. The policy drops jsDelivr, and the build fails if any file but documentation still names it or a package goes unasked for. PyMuPDF's Pyodide loads from its own `assets/` (`indexURL: this.assetPath`), so its jsDelivr default goes unused. The image is upstream's with one layer added, 380 MB with its fonts, 1.39 GB in all; no step reaches the network, and the stack never pulls it (`pull_policy: never`); `setup.sh`'s stack step and `make build` build it, in seconds when nothing changed, and `validate.sh` holds its tag to the release the Dockerfile builds from, its packages to npm's registry with a sha256 each, and `ORIGIN` to the route. OCR reads English alone, its one language served; another fails rather than asking elsewhere. Run on 2026-11-03 in Chromium: merge, PDF to text, PDF/A, compression and OCR each worked, and the browser asked no host but the site (section 8). Its Noto fonts, which its OCR writes a text layer in and its editors draw text with, one for each script, come from the image too: 27 files at the two commits of googlefonts' `noto-cjk` and `noto-fonts` its font loader names on `rawcdn.githack.com`, fetched from GitHub's raw host against a sha256 each, 67 MB, at `/gh/` on the same paths, the loader's addresses moved there and githack dropped from the policy; the build fails if a font the loader names is not here. Its PDF editor's stylesheet imports Open Sans from Google mid-sheet, where every browser ignores an `@import`, so nothing asks Google for it (Chromium, 2026-11-05): the dead import goes, and the policy drops Google's two font hosts and upstream's CORS proxy, which the signing tools use on `bentopdf.com` alone, so it admits no host but the site's own. Its service worker's cache takes a name of its own, `bentopdf-v13-vm1`, so a browser that kept upstream's files under the same names drops them as the new worker starts, and a file the worker lacks it asks nginx for again rather than take the browser's copy, which nginx lets it keep for a year; the build fails if the worker is not the shape that was written for | The deprecated repository's `latest` is 1.15.4; the full build serves bentopdf.com's marketing pages; upstream's image alone sends every browser to jsDelivr for its engines, and a pin moved without the packages its release names fails the build |
| **The maintained IT-Tools fork**, `docker.io/sharevb/it-tools:2026.10.25`; its index digest when chosen was `sha256:c6e68a94af10c73cb4e53eaa78726d8abbbb4ad1a89a3f127a69f85a9ae029ab` | `corentinth/it-tools` last released 2024.10.22, runs as root on port 80, and only its `nightly` moves. The fork merges nearly all of the original's tools and many more, runs as 101 on 8080, and ships its Plausible tracking off. `NGINX_ENTRYPOINT_WORKER_PROCESSES_AUTOTUNE` is emptied, as its entrypoint would otherwise try to rewrite `nginx.conf` on a read-only root at every start. Moved on 2026-10-27 from 2026.9.27 to 2026.10.25, the one release since and `stable`'s digest, its 30 commits read in the fork's history. Three are security fixes, all in the browser: its token, password, passphrase and PIN generators, htpasswd's salts and the database builder's default password drew on `Math.random()`, and now draw on `crypto.getRandomValues()`, so a secret made with one of them before the move is worth making again; a shared link to the visual subnet calculator could run script on its origin, and one to the database builder could add statements to the SQL a member copies, both now escaped. The runtimes of its translator, background remover, OCR and GIF-to-MP4 tools, the ONNX runtime, ffmpeg's core and tesseract with its English and Simplified Chinese data, ship in the image rather than load from jsDelivr; the models still come from Hugging Face (section 7, item 3), and an offline mode, which this stack does not set, hides every tool that needs the internet. nginx serves the gzip copies the build now makes of its scripts and styles (`gzip_static`), so the main bundle reaches a browser at 166 KB, not 558; unpacked, the image grew from 340 MB to 549 MB. Its account, port, entrypoint and base image are as they were, and its nginx configuration gained that block alone. Run on 2026-10-27 beside the pin it replaces, first with its root writable, the test host having no IPv6, then read-only with the stack's flags on its own nginx file less the `[::]` listen (section 8). From 2026-11-03 none of its tools sends a browser to jsDelivr: it reads `tools-settings.json` and `tools-filter.json` at its root as each browser opens it (`tools-settings` and `tools.store` in its assets at 2026.10.25), and the stack mounts both from `config/static/it-tools`, read-only. The currency converter's `url` names the same dataset's Cloudflare copy, `https://latest.currency-api.pages.dev/`, its README's fallback; OCR's `lang-url` a path on this VM, where only the image's English and Simplified Chinese are, so another language fails, its nginx answering the missing file with its page; and My IP, whose country data `iplookup.js` takes from jsDelivr alone, is hidden by `excludeToolsFilterRegex`. Monaco, the ONNX runtime and Tesseract's worker and core ship in the image, so their jsDelivr defaults go unused. Neither file is in the service worker's cache. `validate.sh` holds the mounts and what both say; run on 2026-11-03 in Chromium (section 8) | The original runs as root on an nginx of 2024, unmaintained; without the two files, its currency rates, OCR languages and My IP each send the browser to jsDelivr |
| **IT-Tools rebuilt here without jsDelivr**: `apps-it-tools:2026.10.25`, from `images/it-tools` over upstream's image, My IP's country data served by IT-Tools itself | My IP finds a country for an address from data its `iplookup.js` asks `cdn.jsdelivr.net` for (`TOP_URL` at 2026.10.25), which was why it was hidden. The image carries that data, `@iplookup/country-extra` 1.0.20261103 (MIT, 8.3 MB), from npm's registry against its sha256, at `npm/@iplookup/country-extra/` beside the page, and the module's address for it becomes one beside itself. Its service worker keeps each script it has run, by address, for 30 days (`app-chunks` in `sw.js`), so a browser that ran My IP before would run upstream's `iplookup.js` again: that cache takes a name of its own. The data is a dated snapshot, a newer one a new tarball and sha256. The build fails if either file is not the shape it was written for, or if any file names jsDelivr but the tools' descriptions, defaults the settings and the image's own copies override, and Data Faker's portrait addresses, written out as text. Run on 2026-11-03 (section 8) | Pulling upstream's image again sends every browser that opens My IP to jsDelivr. `validate.sh` holds the tag to the Dockerfile's, `pull_policy` to never and each `ADD` to npm's registry with a sha256 |
| **IT-Tools' Short URL expander hidden**, by `config/static/it-tools/tools-filter.json`'s `excludeToolsFilterRegex`, `^/short-urls-expander$` | The expander sends each URL it is given, for its headers and redirects, through a public CORS Anywhere instance, `cors.outils-libre.org`, a stranger's server (`short-urls-expander` in its assets at 2026.10.25, `defaultUrl`); no other tool's code names a proxy. The owner chose on 2026-11-05 to drop it rather than run a proxy here. Hidden, it is gone from the list, and its address answers the site's 404; with upstream's empty filter its page opens with that proxy filled in. My IP, the currency converter and OCR stay | `validate.sh` fails a filter that leaves the expander shown, one that hides My IP, the currency converter or OCR, and the file unmounted |
| **CyberChef from GHCR**, `ghcr.io/gchq/cyberchef:11.5.0`; its index digest when chosen was `sha256:f04a39926344faf8e4cbbc8c92fb125d2b466f9be62db09aff23c7c406101a51` | GCHQ publishes the image on GHCR alone; Docker Hub carries third parties' rebuilds. 11.5.0 has a security fix (no autobake of a loaded recipe with a manual-bake operation), as 11.4.0 had for an XSS. It is nginx-unprivileged's `stable-alpine` with the site added: its first nine layers are that base's, byte for byte, which is what stood in for it here (section 7) | A third party's rebuild trusts one more publisher |
| Images from **Docker Hub where the publisher pushes the same digests there**, GHCR where it publishes nowhere else | Decided on 2026-10-09, by the design's rule for these two repositories. SearXNG, BentoPDF, IT-Tools, PrivateBin and ConvertX publish identical digests on both, and Docker Hub's was the copy the test environment could pull and run, GHCR's blob host being out of its reach, so the image pinned is the image tested. The cost is media's reason for the other choice: Docker Hub limits anonymous pulls per address, and every VM in the house shares one, so an update that meets the limit fails its pull until it lifts. With the same digest, moving a pin to its GHCR name changes which registry must be up and nothing else; `make check-tags` reads either | Moving to a third party's copy, or to a tag whose digest differs between the two, is a different image from the one run here |
| **`host-prep.sh` sets five keys in `/etc/docker/daemon.json` and keeps the owner's others**: `userland-proxy` false, `live-restore` true, `dns` from `DNS_SERVERS`, `log-driver` `json-file` and `log-opts` of three 10 MB files, each set whole; **a file it cannot read is refused** | Decided on 2026-10-09, after the stand-in run. Written whole, as selfhost-media's wrote it until 2026-10-10, the file lost every key the owner had set: the test host's `registry-mirrors` was gone after one run (section 8), and a mirror is how an owner keeps this house's pulls under Docker Hub's per-address limit (the row above). The next `make setup` or `make reload` would have removed it and restarted Docker without a word. Merged, the keys the stack relies on are this script's, and the owner's others are kept, and named whenever it writes. A file that is not one JSON object, or that names a key twice, which Docker and the script could each read differently, is refused with nothing written and nothing restarted, since replacing it would lose whatever it holds; an absent or empty file reads as `{}`. The file is compared as JSON, where `false` and `0` differ, so one that says the same in another layout is left alone, and Docker restarts only on a real change | Writing the file whole drops a registry mirror and restarts Docker at each change; merging into a file it cannot parse loses the owner's keys or misreads them; comparing as text restarts Docker over a layout |
| **PrivateBin 2.1.1** (`paste`), with `conf.php` from `config/static`: the limit between pastes kept per `X-Forwarded-For`, no identicons, a new comment refused unless its encryption seals in its document's and parent's IDs, pastes as files in `CONFIG_ROOT/privatebin` | Every request arrives from the Pi, so by the connection's address the whole household would share one ten-second limit. Traefik on the Pi deletes any `X-Forwarded-For` a client sends, since no entry point of the gateway's trusts forwarded headers, and writes the address it saw, so the header cannot be forged from a browser, and nothing but the Pi reaches this port. Identicons are derived from that address and a salt kept in the data directory, which every backup holds. PrivateBin passes over a configuration it cannot read without a word and runs on its defaults (`lib/Configuration.php` at 2.1.1), so `validate.sh` fails the file unreadable by others and `smoke.sh` fails it unread. Pastes are encrypted in the browser, the key in the link's fragment, which no browser sends. Moved on 2026-10-22 from 2.0.6 to 2.1.0, of 2026-10-18, a minor release, its changelog and its source from 2.0.6 read. `lib/Configuration.php` adds only a `[chhoto]` section, for a URL shortener nothing here names, so every default this file leaves alone is as it was, a file it cannot read is still passed over, and `[main]`, `[model]` and `[model_options]` are still required; the traffic limiter, the salt, the model and the filters are byte for byte the same, so the limit is still each `X-Forwarded-For`'s. Bootstrap 3 and its templates went, and jQuery with them; `bootstrap5`, the default, is what runs here. JSON and JSON-LD answers now carry `nosniff`, a comment file is matched by its name and passed over without a valid date, and comments made in the same second sort in order. The image's nginx, PHP-FPM, PHP and s6 files, its account and its entrypoint are byte for byte 2.0.6's; its PHP moved from 8.5.9 to 8.5.12, past PHP's thirteen advisories of 8.5.11 and 8.5.12, on Alpine 3.24.2 with OpenSSL 3.5.9. The `2.1.0` tag was rebuilt on 2026-10-21 for that PHP, also tagged `2.1.0-alpine3.24-php8.5.12`; its index digest when chosen was `sha256:0f80fb240c3c3073c53a82893da7c7d62f03f4e05403855b720e4371541ba412`, Docker Hub's and GHCR's alike, where the first build, of 2026-10-18, keeps the tag `2.1.0-alpine3.24`. Run on 2026-10-22 beside 2.0.6, and over the data 2.0.6 wrote (section 8). Moved on 2026-11-06 to 2.1.1, of 2026-11-04, its image changed in nothing but the release it fetches. Two of its fixes reach this instance: an SVG attachment's preview can no longer run script in the instance's origin, and a password's characters above U+00FF are no longer cut before its key is derived, older documents still readable; and `sizelimit` is checked over the whole request. New, `discussionrequireauthenticatedids` refuses a comment whose encryption does not seal in its document's and parent's IDs, and the page skips one sealed for elsewhere (`lib/Model/Comment.php`, `lib/FormatV2.php` and `js/privatebin.js` at 2.1.1); every page from 2.1.1 seals both, so it is on here, and comments made before still show. Its index digest when chosen was `sha256:9fbcc4d5671b974cafb55948d6fc3ab9eaf77f0c39271a50a16dd71bd4c4d3e6`, Docker Hub's and GHCR's alike. Run on 2026-11-06 over the data 2.1.0 wrote, in Chromium (section 8) | Without the header, one member's paste holds every other member off for ten seconds; with identicons, a backup and its salt give the members' addresses back; a file mode of 0600 silently undoes both |
| **ConvertX v0.20.0** (`convert`), as `PUID` with `HOME=/tmp` and `UserInstallation` pointing LibreOffice's profile into `/tmp`; `JWT_SECRET` from `.env`; `ACCOUNT_REGISTRATION`, `ALLOW_UNAUTHENTICATED`, `UNAUTHENTICATED_USER_SHARING` and `HTTP_ALLOWED` all false; uploads and results deleted after a day; one file of a job at a time, and **every LibreOffice conversion through `config/static/convertx/soffice`, one at a time** | No account of `PUID`'s number exists in the image, and LibreOffice exits 77, "User installation could not be completed", for an account it cannot look up unless told where its profile goes (reproduced as 2000, passed as 1000). Unset, `JWT_SECRET` is made anew at every start, signing everyone out. ConvertX reads each flag as false unless it is the string `true` (`src/helpers/env.ts` at v0.20.0), and pinned false here: registration stays open for the first account whatever it says (below), and plain HTTP would strip the cookie's Secure flag. Every LibreOffice run shares the one profile `UserInstallation` names, and a second `soffice` started while one runs exits 1 without a word, failing its file: at `MAX_CONVERT_PROCESS` 2, six documents in one job gave three PDFs (section 8). At 1, a job converts its files in turn, peaking at 113 MiB against 182 at 2, where the default, 0, starts them all at once; but each job keeps its own count, so two members' jobs, or one member's quick ones, still overlap. So `config/static/convertx/soffice`, mounted read-only at `/usr/local/bin/soffice`, ahead of the image's own on its `PATH`, runs `exec flock /tmp/libreoffice.lock /usr/bin/soffice "$@"`: each conversion waits for the one before it, across jobs as well. ConvertX runs `soffice` by name, from `src/converters/libreoffice.ts` alone, at v0.20.0. `validate.sh` fails the file unreadable or unexecutable by other accounts, without its lock, or not mounted read-only at `/usr/local/bin/soffice` (`CONFIG_FILES`); `smoke.sh` fails a container whose `soffice` is not the wrapper, or that has no `flock` or no `/usr/bin/soffice` for it to run. One conversion that never ends now holds the rest (section 7). v0.20.0, released 2026-10-28, replaced v0.19.0 on 2026-10-30, its 43 commits read. The server is now one binary that Bun compiles, `/app/convertx`, which the entrypoint runs in both its branches, the release image still `debian:testing-slim` with every converter and, new, DjVu's. The upload list now sets a file's name as text, where v0.19.0 wrote it into the page as HTML, so a file named as markup was drawn as markup in the page of whoever uploaded it (`public/script.js`, `3de071d`); and a long auto-delete interval no longer overflows its timer (#672). The flags, `JWT_SECRET`, the first-account rule, `MAX_CONVERT_PROCESS` and `soffice` by name read as before (`src/helpers/env.ts`, `src/services/user.ts`, `src/pages/user.tsx`, `src/converters/main.ts`). Run as the stack runs it, over v0.19.0's data (section 8) | `PUID` given back stops the entrypoint (`ABSENT`); no `UserInstallation` stops every LibreOffice conversion; registration on lets anyone past the gateway's sign-in make an account; the wrapper unmounted, not executable or not first on `PATH`, as a pin moved unread may leave it, and documents converted together fail one of each pair; an image with no `/usr/bin/soffice`, and every one fails |
| **ConvertX's first account is whoever opens it first**, and nothing here claims it | ConvertX makes the first account at `/setup` whatever `ACCOUNT_REGISTRATION` says (`!ACCOUNT_REGISTRATION && !FIRST_RUN`, `pages/user.js` at v0.19.0), and refuses every one after (tested: the second got 302 to `/login`). Claiming it from `setup.sh` would put its password in `.env`. Behind forward auth only the household reaches the page, so `setup.sh`'s stack step says out loud while it is open, `smoke.sh` fails until the account exists, and docs/02-install.md says who should make it. The stack step asks ConvertX directly, past any proxy, as `smoke.sh` does: in the stand-in house a proxy in the operator's environment, the Pi's Squid as one set for apt would be, answered in ConvertX's place, and the reminder went unsaid (section 8) | Claiming it from a script keeps a password in `.env` that ConvertX never needs again; saying nothing leaves the page to whichever member happens on it first; a probe that honours the operator's proxy says nothing whenever one is set |
| **changedetection.io 0.70.2** (`watch`), on `apps_direct`, as `PUID`, with `DISABLE_VERSION_CHECK`, `HIDE_REFERER`, `ALLOW_FILE_URI=false`, `ALLOW_IANA_RESTRICTED_ADDRESSES=false`, `LOGGER_LEVEL=INFO` and `DISABLE_MCP`, and **no browser beside it** | It fetches the pages it watches, so it needs the web. Without the version check it posts its version, its install's identifier and how many pages it watches to changedetection.io once a day (`flask_app.py` at 0.70.2). `file://` would read the container's own files, and a watch on a private address is refused by the app as well as the firewall. Its default log level is DEBUG. A Playwright browser for JavaScript pages would be a Chromium with the web's reach beside it; pages are fetched plainly instead. Its `/` redirects to `/login?redirect=/`, relative, keeping a query where there is one, once a password is set (`unauthorized_handler`, `flask_app.py`; seen on a scratch copy), so a health check that follows it stays on the VM. At the pin it fetches HTTPS without checking the certificate, which no setting changes (section 7, item 26). 0.60.8, taken on 2026-10-10 from 0.60.7, added five settings for features this stack does not use (`LITELLM_FETCH_PRICING_FROM_GITHUB`, `LLM_SUMMARY_WORKERS`, `PWA_NAME` with `PWA_SHORT_NAME`, and `FORCE_MOBILE_HTTPS_STYLE_MANIFEST`, read through a constant in `blueprint/pwa/service.py`) and an install as a phone app, which is not offered here: its Settings page offers it only to a request it takes for HTTPS, which behind the gateway, with `USE_X_SETTINGS` and `FORCE_MOBILE_HTTPS_STYLE_MANIFEST` unset, none is, and a browser fetches the manifest without cookies, which forward authentication answers with its sign-in. Its service worker is registered all the same, by every page a browser loads over HTTPS, as each member's does through the gateway (`templates/base.html`); it caches nothing and passes each page load straight through (read, not run). Moved on 2026-10-17 to 0.60.9, of 2026-10-12, the one release after 0.60.8, its notes, its source from 0.60.8 and both images read: no security fix in its notes, and no environment variable added or removed; `content_fetchers/requests.py`, `validate_url.py`, `api/auth.py`, `store/file_saving_datastore.py`, `flask_app.py`, `blueprint/pwa/service.py`, `templates/base.html`, the Dockerfile and its entrypoint byte for byte the same, so the certificate, address and redirect checks, the API key, the atomic saves, the version check and the phone app's offer are as they were. It adds a `unixtime` filter for notification templates and the language selector to the sign-in page, and reads a price with a decimal comma, "39,99", as 39.99 rather than 3999, which upstream warns may change a price stored wrongly before, so a restock or price watch may report one change. Its dependencies moved. apprise 1.13.1 to 2.0.1, a major release, whose notes have it refuse a notification URL holding a setting it does not know, such as a bad `?format=`, where 1.x passed over it, drop email's `use_pgp=` and `?pgpkey=` for `pgp_mode=` and `?pgppub=`, send to several services at once and, in 2.0.1, rename BulkSMS's `user` and `pass` to `token` and `secret`; changedetection.io's code around it is unchanged, and it counts any warning or error apprise logs as a failed notification, so each notification URL is worth a test after the move (docs/05-operations.md). Werkzeug 3.1.6 to 3.1.9, whose own server answers every request here (`socketio.run` with `allow_unsafe_werkzeug`, `changedetectionio/__init__.py`): its one advisory is for Windows, and the rest checks a `Host` header more strictly and fixes its parsers. cryptography 44.0.0 to 50.0.2, reached here only by apprise's services that sign or encrypt; and Python 3.11.16 to 3.11.17, with CPython's security fixes, on the same Debian 12. Run on 2026-10-17 with the stack's flags, and over a datastore 0.60.8 had written (section 8). Moved on 2026-10-27 to 0.60.10, of 2026-10-26, the one release after 0.60.9 and `latest`'s digest, its notes, its 55 commits and its source from 0.60.9 read. No advisory, and four changes that harden it: a notification template's `regex_replace`, which did nothing outside the main thread, where notifications are rendered, now runs there under a ten-second limit against a pattern built to backtrack (#4577, #4585); the API refuses a watch whose URL, link, headers or body hold broken Jinja2, as the edit form does (#4587); the browser fetchers, which this stack does not run, keep proxy credentials out of their logs (#4502); and the API's recheck of every watch passes over paused ones, or with `with_errors=1` asks only those that failed (#4506). `api/auth.py`, `store/file_saving_datastore.py`, `templates/base.html`, `blueprint/pwa/service.py` and the entrypoint are byte for byte the same; `content_fetchers/requests.py` only declares that it fetches PDFs, which moves `verify=False` a line (section 7, item 26); and `validate_url.py` only finds Jinja2 by a pattern where any `{%` or `{{` did, so a URL holding `{%22` is no longer rendered, and still refuses a private or reserved address at the address and at each redirect. `flask_app.py` changes only the theme, which follows the device's light or dark setting until a member picks one, and the API's system information, which now also gives a holder of the key whether a newer version is out, the base URL, the tag count and whether every watch is paused or muted. Three settings are new, for plugins and a regex's time limit (`PLUGIN_ASYNC_HOOK_TIMEOUT`, `PLUGIN_CONSECUTIVE_FAILURES_ERRORED` and `REGEX_TIMEOUT_SECONDS`), none needed here, and none went; LiteLLM is imported only once an LLM is configured, and none is here. The image, built with uv, keeps its entrypoint, command, environment and Python 3.11.17, with requests 2.34.2 and urllib3 2.8.0. At its first start over 0.60.9's datastore it copied `changedetection.json` to `changedetection-0-60-10.json`, the backup it takes at each new version, 0644 where the original is 0600, in a directory of `PUID`'s at 0750. Run on 2026-10-27 with the stack's flags, and over a datastore 0.60.9 had written (section 8). Moved on 2026-11-06 to 0.70.2, of 2026-11-05, after 0.70.0 and 0.70.1, its 90 commits read at their tags. They add an MCP server for AI assistants at `/mcp/v1`, and an OAuth sign-in for it at `/.well-known/oauth-*` and `/oauth/*`: off until switched on in its settings, and once on with a read-only mode that asks no sign-in (`blueprint/mcp` at 0.70.2). With `DISABLE_MCP=true`, which the stack sets and `validate.sh` holds, neither is registered at all (`flask_app.py`). The AI settings moved to `/settings/llm`, and nothing reaches a model without a key and an address given there. Fetching, the switches above and the API's key check are as before (`content_fetchers/requests.py`, `api/auth.py`), `verify=False` included (section 7, item 26). Its image is Debian 12's with Python 3.11.18, requests 2.34.2 and urllib3 2.8.0; its index digest when chosen was `sha256:36ebb3586e9a6b14af6fb488c6e29b60eceb79ee414ecdb6ac2b91dd25b1c7ba`. Over 0.60.10's datastore it wrote `changedetection-0-70-2.json` and `before-update-34-<time>.tar.gz`, a copy of the datastore taken before its schema update, each 0644 in `PUID`'s 0750 directory. Run on 2026-11-06 with the stack's flags, over a datastore 0.60.10 had written (section 8) | A browser sidecar adds Chromium on the egress network; the version check reports the household's watch count out |
| **changedetection.io rebuilt here without jsDelivr**: `apps-changedetection:0.70.2`, from `images/changedetection` over upstream's image, its diff page's two scripts served by itself | The diff page, which can save a diff as a picture, takes html2canvas 1.4.1 and piexifjs 1.0.6 from jsDelivr (`blueprint/ui/templates/diff.html` at 0.70.2); nothing else of the app names it. The image is upstream's with both (MIT) in `static/js`, fetched from npm's registry against a sha256 each, and the two tags pointing there through `static_content()`, as its other scripts do. piexifjs ships no minified copy, which jsDelivr makes on request, so its `piexif.js` is served. Run on 2026-11-03, and at 0.70.2 on 2026-11-06 (section 8) | Pulling upstream's image again sends every browser that opens a diff to jsDelivr. `validate.sh` holds the tag to the Dockerfile's, `pull_policy` to never and each `ADD` to npm's registry with a sha256 |
| **IT-Tools, CyberChef, PrivateBin, ConvertX and changedetection.io beside SearXNG and BentoPDF**, each for a job none of the others does | The owner's design of 2026-10-09, chosen from the candidates in the next row. **IT-Tools**: the everyday converters, generators and formatters in one static site, run in the browser, holding nothing and reaching nothing. **CyberChef**: GCHQ's workbench for encodings, hashes and data formats, static as well and from its publisher's own image; nothing leaves the browser but an operation the member runs, such as HTTP request. **PrivateBin**: text shared between members without a third party, encrypted in the browser, so the VM holds only ciphertext and losing it loses only pastes. **ConvertX**: what BentoPDF cannot do, audio, video, ebooks and other formats converted on the server, at a 5.59 GB image and the VM's third GiB of memory, so optional. **changedetection.io**: a page watched for changes, the one job here besides search that needs the web, so optional, and the second of `EGRESS`'s two | A service added for a job one of these already does doubles the surface and the pins to follow; one that fetches from the web is a third member of `apps_direct`, a decision of its own (the networks row above) |
| **Stirling-PDF, Omni-Tools, VERT, LibreTranslate, Excalidraw, draw.io, Mazanoke, ntfy, Karakeep, Glance, PairDrop, FreshRSS and Miniflux, Wallabag and Readeck, and Open WebUI with Ollama considered and left out** | **Stirling-PDF**: BentoPDF's tools again, run on the server instead of in the browser, Java, LibreOffice and OCR in a 1.1 GB image (compressed) that starts as root. **Omni-Tools**: overlaps IT-Tools, and its last versioned release, 0.6.0, was on 2025-10-03, with only `latest` moving since, so there is nothing current to pin. **VERT**: no version tags at all, and by default it sends video conversions to vert.sh's server (`PUB_VERTD_URL`); ConvertX does that work in the house. **LibreTranslate**: downloads its models at first start and wants gigabytes of memory for them. **Excalidraw**: publishes only `latest`, runs as root on an old nginx, and its sharing and collaboration go through excalidraw.com's servers. **draw.io**: a 1.35 GB Tomcat image whose README says a read-only root is not supported, which every service here has, and a release almost daily. **Mazanoke**: image compression that IT-Tools and BentoPDF partly cover; its image runs as root and edits its configuration at start, and could not be pulled to try otherwise. **ntfy**: alerts go to an ntfy outside the house (`ALERT_URL`) so that they arrive when the house is down, and one on this VM would reach a phone only over WireGuard. **Karakeep**: overlaps linkding on selfhost-personal, and needs Chromium and Meilisearch beside it, crawling the web. **Glance**: the gateway already runs Homepage, and the media VM Homarr. Those ten were read on 2026-10-09, each image or, where it could not be pulled, its Dockerfile at the release. Weighed on 2026-10-10 on what each is, their images not read: **PairDrop**, whose transfers go device to device over WebRTC, and a WireGuard peer reaches nothing at home directly (the gateway's AGENTS.md section 5), so from away its transfers would need a relay, or its fallback through its own server; **FreshRSS and Miniflux**, and **Wallabag and Readeck**, each a third service fetching from the web, for each member's own reading, whose phone apps and extensions call an API that forward authentication answers with Authentik's sign-in, while linkding on selfhost-personal already keeps the couple's bookmarks; **Open WebUI with Ollama**, since this VM has no GPU, the host's card being the media VM's, and a model of any use on the CPU wants more memory than this VM's 2 or 3 GiB | Adding one without a decision of its own brings a second tool for a job already done, work moved from the browser to the server, a third service with the web's reach, or a client that cannot pass forward authentication |
| **Two secrets, both generated freely** when empty: `SEARXNG_SECRET` and `CONVERTX_JWT_SECRET`, 64 lowercase hex characters each | Neither is bound to anything stored: a new SearXNG key breaks the thumbnails of a page already open, and a new ConvertX key signs everyone out. So `setup.sh`'s `env` step generates either whenever it is empty, without the check selfhost-media makes for a secret an app's state was created with; `validate.sh` fails another form, and the two being equal. A secret added later that is bound to state must stop instead, as media's `step_env` does | Copying one secret into both makes a key read out of SearXNG sign ConvertX's cookies |
| **Backups on the VM's one disk, and an off-box copy optional**: `BACKUP_DEST` beside `CONFIG_ROOT`; `BACKUP_AGE_RECIPIENT` and `BACKUP_OFFBOX_REMOTE` both optional on this VM; **no Proxmox-level backups** | Decided on 2026-10-09. This VM has no second disk, and the host's other HDD is its owner's, so the nightly archives undo a mistake made in an app, and only the off-box copy outlives the disk. What is at stake here is small: pastes, ConvertX's account and a day's files, and the list of watched pages. So both are the owner's to set, and an empty remote is a note in `validate.sh`, `host-prep.sh` and `schedule.sh`, never a failure. `backup-push.sh` refuses to send anything off the VM without a recipient, so `validate.sh` fails a remote set without one. Proxmox's own backups would land on `local`, on the SSD they would protect, in the host's small root filesystem | Making either required fails installs that chose to keep nothing off-box; a remote without a recipient installs no push while the owner believes there is a copy |
| **Each archive records what it must hold**: `MANIFEST`, `config.tar`, `sqlite/`, `static/`, `PROFILES`, `OWNERS`, and `env.age` or `env.names`; **the drill holds it to that record** | Decided on 2026-10-09. With no optional profile on, an archive holds no database at all, so media's rule, at least one database, would fail a whole archive. Instead `PROFILES` records `COMPOSE_PROFILES` as it was, and the drill requires every database `APPS_DATABASES` in `scripts/lib.sh` ties to a profile recorded there (today ConvertX's `mydb.sqlite`), and `backup.sh` fails when such a profile is on and its database was not snapshotted. `OWNERS` records the account and each top-level tree's owner, and the drill fails a tree some other account owned, since the restore gives every tree to `PUID:PGID`. `static/` is `config/static` as it ran, an uncommitted edit included. `MANIFEST` stays plain `sha256sum` output | Media's at-least-one-database rule fails every archive with the profiles off; without `PROFILES`, an archive missing ConvertX's database passes; without `OWNERS`, a restore can lock an app out of a tree that was never `PUID`'s |
| **ConvertX's uploads and results are left out of every archive** | They are transient and the bulk of the tree, videos among them, and ConvertX deletes each with its job after a day; it makes both directories again as a job needs them (`pages/upload.js`, `pages/convert.js` at v0.19.0). A restore lists the last day's jobs with nothing left to download | Archiving them copies every video converted that day, nightly, onto the one disk |
| **An unfinished restore is recorded**, at `/var/lib/selfhost-apps/restore-unfinished`, **and `backup.sh` refuses while it stands** | The gateway's; selfhost-media lists its absence as a known gap. `restore.sh` writes it before it moves `CONFIG_ROOT` aside and removes it once the unpacked tree is whole and owned, before `host-prep.sh` runs. A half-restored tree archived as the newest is what the drill would pass and the off-box copy keep | Without it, the night after a failed restore archives the half-restored tree as the newest |
| **A restore writes no `config/static` file over the checkout**: one that differs from the archive's is left in place, with the archive's copy beside it as `<file>.bak` | The settings are git's; the archive has what ran when it was made. `.gitignore` already ignores `*.bak` | Writing over a tracked file makes a restore a silent edit of the repository |
| **One lock for `backup.sh`, the drill and `restore.sh`**, `/run/selfhost-apps/backup.lock`, and the sweep of what a killed run left; a backup waits up to an hour, a drill half an hour, a restore refuses | selfhost-media's, whose AGENTS.md section 5 has the reasoning: a run ended by SIGKILL leaves its `.staging-*`, `apps-*.tar.gz.partial` or `.unpack-*` for good, and only a run holding the lock may remove another's | Media's row |
| The backup **copies plain files live**, takes tar's exit 1 as a copy, snapshots SQLite through its online backup API and walks the tree by descriptor | selfhost-media's. PrivateBin writes each paste once, and changedetection.io replaces its JSON by renaming a whole new file over it (`save_json_atomic` at 0.70.2), so neither is read half-written | Media's row |
| **The off-box copy is its own script and unit**, `backup-push.sh`, ported from the gateway's: a named rclone remote only, `copyto` never `sync`, the archive age-encrypted to `BACKUP_AGE_RECIPIENT`, its size checked on the remote, a marker `<archive>.pushed` beside it, its own lock, and a probe each run that the key cannot delete; **every archive newer than the newest pushed, oldest first**, the newest alone when none has been | A push inside `backup.sh` would make a failed upload a failed backup, run inside its cleanup, and stop the prune. `sync` makes the remote mirror the VM, so a wrong VM deletes every copy; and since root on a compromised VM reads the same `rclone.conf`, what keeps the copies is a key that cannot delete, which a probe asks the remote each run, under a new name each time (the gateway saw a fixed name pass for good on a versioned B2 stand-in). An inline connection string would put the key in rclone's command line and the journal. The marker sits beside its archive, so the prune removes both; its own lock means a long upload never holds a backup or a drill. `After=` orders the push behind the backup only while both are queued at once: after a night the VM was off, each timer catches up after a random delay of its own (`RandomizedDelaySec=` applies to a catch-up too, `systemd.timer(5)`), and the push may run before the day's backup. Decided on 2026-10-09, after review: a push that sent the newest alone then passed that archive over for good, as it did one whose upload failed. Oldest first, an upload that fails stops the run with no marker written, so the newest marked archive is always where the next run starts; with none marked, the first push after the remote is set up sends one archive, not `BACKUP_KEEP` | Media has no off-box copy; a push with `sync`, or a key that can delete, makes the copy as mortal as the VM; pushing the newest alone loses a night's archive whenever the push catches up first or fails |
| The timers at **02:40 backup, 03:30 push, Sunday 05:10 drill, 06:00 smoke**, each with up to 20 minutes' delay and `Persistent=true` | Set apart from the media VM's 03:15, Sunday 04:40 and 05:30, as every VM's disk is on the host's one SSD. The backup and the drill `Wants=` Docker, which neither uses here; the smoke test `Requires=` it; the push needs the network, not Docker. Each unit's job is bounded fifteen minutes past its own timeout, as media's are | Media's rows on `Wants=` and the job bound |
| **`alert.sh` is media's**, with no hold for a failed push | The gateway's holds a failed push until its second night; here one failed push alerts at once (section 7) | - |
| `check-tags.sh` **orders a dated tag by its date** | SearXNG tags every merge `2026.9.23-3cd69d30e` and IT-Tools releases as `2026.9.27`. Read as media's script reads any pin, SearXNG's was wrong twice over: Docker Hub's list was filtered by the longest run of letters in the tag, from the commit, and the commit's letters, kept in the pin's shape, matched no other tag, so it named `2026.10.2-19ffbcd30` when `2026.10.9` existed (tried on 2026-10-09). A dated pin's list is asked for unfiltered, a later day's tag is newer, another tag of the pin's own day is not counted, and a year's turn is never marked `!` | Media's shape rule reports a SearXNG pin current for ever, or names the wrong tag |
| `check-tags.sh` **takes `--json` and `--min-age DAYS`**, for the admin dashboard on the Pi | Decided on 2026-10-23, with the gateway's script: a timer on the Pi runs each repository's own from a checkout beside the gateway's, as `check-tags.sh --json --min-age 3`, and merges the documents to show which pins have an update at least three days old. With no option the script prints and exits byte for byte as before, and `--min-age 0` the same. `--min-age` counts a newer release only once it was published that many days ago: on Docker Hub the tag's last push, `tag_last_pushed` or else `last_updated`, from the tag list the script reads already; on GHCR the `org.opencontainers.image.created` annotation of the index or the image, else the image config's `created`. The newer releases are dated newest first, ten lookups at most for a pin, and the first old enough is the update; a pin whose newer releases are all younger is waiting, marked `~` and not counted, and one whose release cannot be dated is unverified, never an update. A hold is reported as before: `held` while it covers the newest release, and a release past it an update or waiting. `--json` prints one document, `repo`, `checked`, `min_age_days` and a `pins` entry for each line the text prints, in its order, each with `status` `update`, `waiting`, `current`, `held` or `unverified`, the release it names, that release's date and a note; it exits 0 whatever it reports, and 2 for a usage error, like any other run. A re-pushed tag is dated by its last push, so alpine 3.24.3, given two more architectures on 2026-10-23, and PrivateBin 2.1.0, rebuilt on 2026-10-21, read as younger than their releases (section 8) | Anything else on stdout with `--json`, or exit 1 for a pin behind, breaks the Pi's merge; an undated release taken for an old one shows an update the dashboard was asked to wait on; a change to the text without an option changes `make check-tags`, which the operator reads |
| **`smoke.sh` reads the stack from the resolved Compose model**, holds each declared network to an egress class (`EGRESS` in `smoke.sh`, by the network's name less `apps_`), probes with `--cap-drop ALL`, pairs every "must not" with a control opened from the VM itself, and fails while no backup is younger than 26 hours; `setup.sh` makes the first archive before its own smoke step | Decided on 2026-10-09. Names, ports, health paths and state mounts are what the stack files say, as the gateway's monitors read them. `APPS_NETWORKS` keeps its six columns, which `host-prep.sh` reads, so the class lives in `smoke.sh`, and a declared network with none fails. A probe joins the stack's bridges, so it holds no more than its containers. A refusal counts only from a probe whose own `nc` was seen to connect, as BusyBox's `nc` answers an option it does not know as it answers a refused connection, and only once the VM itself has opened the same target: a Pi, a resolver or 1.1.1.1's 53 that is down, or refused upstream, would otherwise pass every canary. A backup that stopped running alerts nothing; this is where it shows. `validate.sh` reads `EGRESS` from its `declare -A` line, which therefore stays one line, and walks the rendered firewall against the same classes (above) | Probing a hard-coded list misses a service renamed or added; a refusal without its control passes a probe that never ran |
| **Exceptions live in `validate.sh`'s tables**: `EGRESS`, `CAP_ADD`, `WRITABLE`, `AS_ROOT`, `PINS`, `ABSENT` and `CONFIG_FILES` | Decided on 2026-10-09. They are read by nothing else, so they sit beside the checks that hold the stack to them. A change to one is a decision and gets a row here | An exception made by loosening a check silently covers every service |
| **No `config-render` service**: `render.sh` runs on the host only, and requires `RENDER_SRC` and `RENDER_OUT` | Nothing here mounts a rendered file into a container; the one template is the firewall, rendered by `firewall.sh` and `validate.sh` through `render_trees` | - |
| **Compose 2.20.3 or later** | `compose.yaml` is made of `include:` entries, each with its `env_file`, and 2.20.3 is the release Docker's guide to `include:` names (its Compose file reference gives 2.20.0, so 2.20.3 is the cautious of the two); `setup.sh`'s preflight refuses an older one | An older Compose reads a stack with no services |
| **No fixed addresses**, and the lower half of each subnet still kept from Docker's own | Nothing here signs in to Authentik or has another exception keyed on its address. `--ip-range` keeps Docker's assignments in the upper half all the same, so an exception added later, keyed on a fixed address, can never fall to a container Docker addressed itself; `validate.sh` ties any fixed address to the firewall both ways, as media's does | - |
| **`PUID` 2000**, a service account, by default | selfhost-media's: 1000 is usually the admin's own login. `host-prep.sh` creates `apps` with no login and no home | Using the admin's ID makes a container compromise write as the admin |

---

## 6. Conventions

- **Comments** convey intent; no narration of what a line obviously does.
- **Australian English** in prose, and selfhost-media's typography: a
  spaced hyphen, never an em dash, and "section N", never a section sign.
- **Pins** are exact releases; `make check-tags` reports drift, a dated
  tag by its date (section 5), the smoke test's probe included, which it
  reads from `scripts/smoke.sh`'s `PROBE=` line. A tag that names only a
  line counts once that line has a release: selfhost-personal's Valkey
  `9.2-alpine` was a release candidate's alias. Holds live in `HELD` in
  `check-tags.sh`, beside the pin and in section 5; there are none today,
  SearXNG's over the builds of 2026-10-09 having ended with its move on
  2026-10-17. A hold names the newest tag it covers, a dated one by its day,
  so a release after it is reported again. Since 2026-10-23
  `check-tags.sh --min-age DAYS` counts a release only once it is that
  old, and `--json` prints one document for the Pi's dashboard, which runs
  both (section 5).
  `validate.sh` refuses a tag that names less than a whole release, three
  version parts, since a shorter one moves with each release.
- **Option names** are verified against the pinned release's source, not
  memory. Each row above names the file it came from.
- **Secrets** come from `.env` only, never a stack file, a template or
  `config/static`.
- **Optional services** are Compose profiles, never commented out; a
  service carries one profile at most, which the gateway's monitor waits
  for.
- **Exceptions** are made in `validate.sh`'s tables alone, with a row in
  section 5.
- **Scripts**: `setup.sh` is the install order and the only place it exists;
  a script is either a step, a scheduled unit or listed in `validate.sh`'s
  `outside` array.

### Workflow for any change

```bash
make validate     # the gate
make up
make smoke
```

---

## 7. Known gaps

1. **IT-Tools' visual subnet calculator is blocked.** It loads a page of its
   own in a frame and sends no CSP `frame-ancestors`, and the gateway's
   `security-headers` sends `X-Frame-Options: DENY` on every route
   (`frameDeny`). BentoPDF frames its PDF viewer too, but sends
   `frame-ancestors 'self'`, which browsers honour over the header. The
   headers were measured through Traefik v3.7.14 with the gateway's
   `security-headers` copied in front of both apps; no browser was tried.
   A `SAMEORIGIN` variant of the gateway's headers for these routes would
   restore it: the gateway's decision, recorded there as its section 7,
   item 36.
2. **BentoPDF's Office conversions likely fail in Safari.** Word, Excel,
   PowerPoint and ODF to PDF run LibreOffice in the browser, which needs
   cross-origin isolation; BentoPDF asks for it with
   `Cross-Origin-Embedder-Policy: credentialless`, which Traefik passes
   through and Safari is reported not to support. Every other tool works
   without it. Not tried on an iPhone: `window.crossOriginIsolated` there
   says.
3. **Browsers fetch from third parties for IT-Tools and some of SearXNG's
   results**: IT-Tools' address lookups from ipinfo.io and ipify, its
   translator's, background remover's and formula OCR's models from
   `huggingface.co`, and its currency rates from the dataset's Cloudflare
   copy, each when used. None from jsDelivr, from 2026-11-03: BentoPDF's
   engines and its Noto fonts come from the image built here, and IT-Tools'
   OCR languages from this VM, English and Simplified Chinese alone, and My
   IP's country data from its own image (section 5). From 2026-11-05
   BentoPDF asks no outside host at all, its policy admitting none, and
   IT-Tools' Short URL expander, which sent each URL through the public
   CORS proxy `cors.outils-libre.org`, is hidden. The files themselves never
   leave the browser, and the VM fetches none of it; AdGuard blocking any of
   these hosts breaks the matching feature (docs/03-services.md). BentoPDF's
   signature tools fetch a certificate's issuers, and its timestamp tool
   asks a timestamping authority, through a CORS proxy, and the image is
   built with none: upstream's worker serves bentopdf.com alone, since
   2.8.9. So here a signature whose chain must be fetched fails, as does
   every timestamp, the page's own Content-Security-Policy refusing the
   direct request. Read in the code at 2.8.8, 2.8.10 and 2.8.11, not run in
   a browser; until 2026-10-22 these docs said both were reached. BentoPDF's
   first Office conversion downloads some 77 MB through the Pi, cached a
   year after. SearXNG fetches every thumbnail itself, but a map a member
   opens loads its tiles from `tile.openstreetmap.org`, sent the search
   page's origin; a video or track a member opens plays from its provider's
   site; and a Music results page fetches its Wikimedia Commons audio as it
   shows: read in the pinned image's templates and scripts, not seen in a
   browser.
4. **SearXNG's one-click OpenSearch add and the address bar's suggestions
   fail behind forward auth.** Firefox fetches an OpenSearch description and
   suggestions without the page's cookies, so the outpost answers each with
   its sign-in. The engine is added by hand as
   `https://search.${DOMAIN}/search?q=%s` (docs/02-install.md); in-page
   suggestions would work, and are off (section 5). Exempting the paths is
   refused by the gateway, which forbids path-split exemptions. Read in
   Firefox's source and a forum report, not run.
5. **The search engines see the home's address.** Household queries are
   pooled, but a household is small, and the engines can link them to it.
   Section 5 records the ways to hide it, none taken.
6. **A search typed with no session may still be logged once**, on the
   gateway's `authentik-outpost` router, which takes the sign-in redirect
   with the original URL in `rd=`; and whether Authentik's outpost logs the
   forwarded URI at its log level was not verified (the gateway's AGENTS.md
   section 7). The `searxng` router itself writes no line.
7. **CyberChef 11.5.0's own image was not run here.** GHCR's blob host
   refused the pull, so every run used its base,
   `nginxinc/nginx-unprivileged@sha256:9b87ad3dd9f431c733f19dfb278c7eb3dba9dca381942c79818bb42f1a566a83`,
   whose nine layers are the image's first nine, with the stack's flags:
   healthy, as 101, read-only; in the stand-in house a local tag of that
   base served one stand-in page in its place. The site itself is first
   served by `make smoke` on the VM.
8. **The three nginx images ran only without their IPv6 listens.** This
   test kernel has no IPv6, so BentoPDF, IT-Tools and PrivateBin ran on
   test-only copies of their nginx configurations without `listen
   [::]:8080`, never committed, in the stand-in house as before it; on the
   VM, which keeps IPv6 (section 3, item 14), their own configurations are
   first run there.
9. ~~**ConvertX loses every other file of a batch of documents.** With
   `MAX_CONVERT_PROCESS` at 2, two LibreOffice conversions run at once on
   the one profile `UserInstallation` names, and one of each pair fails:
   six `.docx` files to PDF in one job gave three PDFs, ConvertX logging
   `Command failed: soffice` for the other three; at 1, six of six
   (section 8). `MAX_CONVERT_PROCESS: "1"` in `stacks/extras.yaml` closes
   it, at the cost of every job's files running one at a time.~~
   **Closed** - `MAX_CONVERT_PROCESS` is 1; and as each job keeps its own
   count, so that two jobs can still overlap, every `soffice` runs through
   `config/static/convertx/soffice`, which waits on a lock for the one
   before it (section 5). In the pinned image, five conversions started at
   once lost two documents without it and none with it (section 8). What
   the lock costs is item 23.
10. **ConvertX's first account goes to whoever opens it first**, and
    changedetection.io asks for no password until one is set in its
    Settings. Behind forward auth that is a household member, but any of
    them; `make smoke` fails until ConvertX's account exists, and nothing
    checks changedetection.io's password.
11. **changedetection.io starts with two watches of its own** on a fresh
    datastore, `news.ycombinator.com` and `changedetection.io`'s
    `CHANGELOG.txt`, and no setting turns that off. They fetch until
    deleted (docs/02-install.md).
12. ~~**`make check-tags` does not report the smoke test's probe image**,
    `docker.io/library/alpine:3.24.2`, pinned in `scripts/smoke.sh` and in no
    stack file. Its pin moves by hand.~~ **Closed** - `check-tags.sh` reads
    the probe's pin from `scripts/smoke.sh`'s `PROBE=` line and reports it as
    it reports a stack image; with that line gone it reports `${PROBE}` as
    not checked, and counts it, rather than leave the probe out unseen
    (section 8). The pin still moves in `scripts/smoke.sh`.
13. ~~**A first `make setup` ends with the smoke test failing on "no backup
    in BACKUP_DEST"**, as `setup.sh` has no backup step and the first timed
    backup runs that night. `make backup`, then `./scripts/setup.sh --from
    smoke` (docs/02-install.md).~~ **Closed** - `setup.sh` has a `backup`
    step between `schedule` and `smoke`, run as root and not by `--reload`,
    which makes the first archive (docs/02-install.md, section 3).
14. **One failed push alerts at once.** The gateway's `alert.sh` holds a
    failed push until the second night, so a network blip says nothing;
    this one reports the first. The next night's push sends what it left,
    as each run sends every archive since the newest pushed (section 5).
15. **A restore brings back neither `.env` nor `config/static`.** The first
    is recovered by hand from `env.age` on a rebuilt VM
    (docs/01-proxmox.md, section 4); the second is left beside the
    checkout's as `.bak` (section 5).
16. **`OWNERS` records the top-level trees alone.** A file deeper in a tree
    owned by someone else is given to `PUID:PGID` by the restore without a
    word; `make smoke` names one in a live tree.
17. **Nothing ran on a Debian 13 VM, under systemd as PID 1, or on a
    Proxmox host.** The stand-in house ran the stack on Ubuntu 24.04 with no
    systemd (section 8). There as before it, `systemctl` and `modprobe` were
    stand-ins, kernel IPv6 was faked under `/proc/sys/net`, `host-prep.sh`
    wrote `daemon.json` into a scratch `/etc/docker` and Docker's restart was
    a stand-in, so the running daemon had `dns` and `userland-proxy` false
    alone, and `live-restore` and the log options were never in force;
    `systemd-analyze verify` read the units; the timers never fired, and
    `nftables.service` at boot, `br_netfilter` from `modules-load.d` and
    `OnFailure=` were not exercised. Proxmox's firewall file was walked by
    `validate.sh` alone, and stood in for in the house by one rule, the VM's
    drop at the Pi's 80: unlike media's, it was never run through
    pve-firewall's own parser and simulator, though its renderer prints
    media's file but for one comment.
18. ~~**table inet apps was never loaded beside a Docker carrying real
    traffic.** Its whole was loaded in scratch network namespaces, and its
    forward chain as a scoped copy on scratch bridges, since loading it on
    the shared test host would have cut off other work there (section 8).~~
    **Closed** - in the stand-in house it was loaded on the test host itself,
    by `firewall.sh`, beside Docker 29.8.2 running the whole stack, and kept
    through a restart of `dockerd`; the Pi, a television, an admin machine
    and probes on both networks met it as section 8 records. The table
    loaded there had one line more than the template renders, an accept of
    the host's own uplink ahead of the input chain's others, and `LAN_IF`
    was a veth, not a VirtIO NIC.
19. **The off-box push ran against a local rclone remote**, with wrappers
    standing in for a key that cannot delete and for an upload that lies.
    B2 and S3 and their key scopes were not tried.
20. **A watch on any port but 80 or 443, or on an address at home, fails**,
    by the firewall's design (section 5); and changedetection.io fetches
    without a browser, so a page that needs JavaScript shows nothing.
21. **ConvertX keeps a day's uploads and results on the VM's one disk**,
    outside every archive, so a large video conversion can fill it, and a
    restore brings back the last day's jobs without their files.
22. **SearXNG logs two harmless warnings**: at start, that
    `/etc/searxng/limiter.toml` is missing, which it does not read with the
    limiter off; and, for a request without forwarding headers, such as its
    healthcheck, that neither `X-Forwarded-For` nor `X-Real-IP` is set.
23. **A LibreOffice conversion that never ends holds every later one.**
    ConvertX runs `soffice` with no time limit
    (`src/converters/libreoffice.ts` at v0.20.0), and the lock that takes
    conversions in turn (section 5) is held until it exits, so every
    document conversion after it waits, where before the lock each would
    have failed at once. `docker compose restart convertx` ends it. Read in
    the code, not run.
24. **The router's public address is public here.** The firewall's private
    set and Proxmox's listed internet both take the router's WAN address
    for the internet, so a URL naming it, through SearXNG's image proxy or
    a watch, reaches the router from inside. What refuses the VM there is
    the router's admin interface answering `ADMIN_SUBNET` alone (the
    gateway's docs/05-router.md, section 11), assumed of the router whatever
    address it is asked at, not tried on one. Resolving the address into
    the firewall was weighed and not taken: it changes, and the rule would
    sit on a stale address between a change and the next render.
25. **`smoke.sh`'s IPv6 check has never been run.** The test kernel had no
    IPv6, in the stand-in house as before it, so only the branch for an
    interface with no IPv6 address ran;
    the ping of `ff02::1` that runs on the VM, and both its failures, `ping`
    missing and a LAN host answering, were read, not run; on 2026-10-16 the
    script's side of them ran against stand-ins for `ip` and `ping`
    (section 8), and a `LAN_IF` that does not exist fails from that day.
    Until the input chain accepted echo replies on `LAN_IF` (section 5), it
    could not have failed on a VM with table inet apps loaded.
    docs/01-proxmox.md, section 6, step 5 has an install see it fail once.
26. **changedetection.io does not check an HTTPS page's certificate.** At
    0.70.2, as at 0.60.7 to 0.60.10, every fetch passes `verify=False`
    (`content_fetchers/requests.py`, lines 104 and 124 at 0.70.2), and no
    setting changes it. Anyone on the path between the VM and a watched
    site, or anything that answers for the site's name, can serve any
    certificate, and what it serves is recorded as a change and sent in
    notifications as the site's. In the stand-in house its two default
    watches resolved to the stand-in's echo, which served a certificate from
    a test CA the container does not trust, and both fetched with no error
    (section 8). Upstream behaviour at the pin; what holds whatever answers
    is the firewall, which keeps every such fetch off the addresses at home.
27. **`validate.sh` catches the firewall's file deleting Docker's five
    tables, and no others.** It parses the file in an empty network
    namespace, so a delete of a table missing there fails, and loads it in
    another after stand-ins for the tables Docker 29 keeps through
    iptables-nft, failing a file that leaves any table there but inet apps,
    or theirs changed. A table of another name made and then deleted in the
    file, `table inet f2b-table` then `delete table inet f2b-table`, leaves
    the namespace as it found it and passes, though on the VM it would
    delete fail2ban's table, or Docker's own under its nftables backend
    (section 8). The template has none; a change that adds one is read, not
    walked.
28. **The architecture review's findings are open** (selfhost-gateway's
    docs/11-architecture-review.md, 2026-11-06). Those that reach this VM:
    its operating system is outside the repository, with no unattended
    security updates and no SSH policy but the firewall's (F2); nothing
    runs `validate.sh` or `smoke.sh` on a pull request (F3); images are
    pinned by tag, not digest, and four are rebuilt here at deploy,
    BentoPDF's alone taking minutes and 1.39 GB (F4); no whole-VM backup
    (F5); this file mixes current state with its history (F7); and the four
    local images' patches are re-read by hand at each release (F8).
    changedetection.io's unchecked certificates (item 26) are F12 there.
    Its section 5 is the path; each closes as its remedy lands.

---

## 8. What was run, and what it showed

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
