# Consumer devices: the television, and the downstream Wi-Fi router

Two questions, one subject: devices you own but do not control, sitting inside
the network's most trusted address range. A smart TV on ethernet and a Wi-Fi
router carrying a robot vacuum and everyone's phones are the same problem seen
from two angles.

The short answers:

- **The TV.** Leave it on the LAN for now. A VLAN buys containment of lateral
  movement and nothing else. The cheaper control that addresses the same threat
  lives in Traefik, not in the router. If you segment it later, the ER7206
  routes that segment, not the Pi, and never VLAN 20.
- **AdGuard.** Yes, it should and it is configured to. Nothing enforces it, and
  nothing on the Pi can. Make the five-minute measurement.
- **The VPN.** No, on every reading. The question contains a false premise: no
  LAN device has ever egressed through a tunnel in this design.
- **The Wi-Fi router.** Put it in access-point mode with its DHCP server, DNS
  relay, UPnP and VPN features off, and manage it as a radio rather than as a
  network. The phones stay on it. The vacuum and its like go on a network of
  their own, which [09-iot.md](09-iot.md) builds.
- **Work-issued devices.** Off the LAN as well, on a network that reaches
  the internet and nothing at home, proposed in
  [10-work-devices.md](10-work-devices.md).

This page is written with DNS failover on. With it off, `DNS_VIP` and
`STANDBY_LAN_IP` empty in `.env`, the one advertised resolver is
`${PI_LAN_IP}`: read the Pi wherever it says `${DNS_VIP}` or the standby.

---

## 1. What a segment buys, and what it does not

Two different problems get argued as one.

| Problem | What it is | Does a VLAN fix it? |
|---|---|---|
| Telemetry, ACR, vendor analytics | egress from the device to its vendor | **No.** That traffic leaves the house identically on VLAN 1 or VLAN 30 |
| Lateral movement | the device reaching, or being reached by, everything else | **Yes.** This is the only thing a segment addresses |

So the question is never "do I trust this device". It is: *if this device were
hostile, what could it reach, and what does closing that cost?*

### `${LAN_SUBNET}` is this deployment's credential

The answer to "what could it reach" is unusually specific here, because eight
rendered enumerations key on LAN membership:

| Where | What LAN membership grants |
|---|---|
| `gateway.nft` `trusted_admin` | sshd on 22, and wg-easy's UI on 51821, in the host namespace, unless `TRUSTED_ADMIN_NARROW=1` keys it on `${ADMIN_SUBNET}` (§2.1) |
| `gateway.nft` `lan_nets` | every port on every DMZ host, and Traefik on 80 and 443, forwarded from `${LAN_IF}` |
| `lan-only` (`middlewares.yaml.tmpl`) | every `chain-internal`, `chain-household`, `chain-household-sameorigin`, `chain-personal`, `chain-identity`, `chain-identity-admin` and `chain-authenticated` route: Jellyfin among them. `chain-household`, `chain-household-sameorigin`, `chain-personal` and `chain-authenticated` only after Authentik, and `chain-personal` only for the group `personal` |
| `home-only` (`middlewares.yaml.tmpl`) | every `chain-recovery` route: Traefik's dashboard, AdGuard and wg-easy, which ask for no second factor, and which no WireGuard peer reaches, nor `${VM_MEDIA_HOST}`, `${VM_APPS_HOST}` or `${VM_PERSONAL_HOST}`, which `recovery-refused` answers 418 |
| `admin-only` (`middlewares.yaml.tmpl`) | every `chain-admin` and `chain-status` route, but keyed on `${ADMIN_SUBNET}`, and `WG_ADMIN_SUBNET`'s peers where set, so LAN membership alone no longer buys it |
| CrowdSec whitelist and its allowlist `gateway` | its detections never produce a decision against the address, and the LAPI allowlist holding the same ranges refuses one added by hand and drops one pulled from the community blocklist or sent by a console, so the host bouncer has none to enforce (`make ban` refuses one first) |
| `clientTrustedIPs` | the CrowdSec plugin skips the source entirely: the IP bouncer **and** the AppSec WAF |
| Squid `http_access allow lan` | the forward proxy is offered |

docs/02-networking.md explains at length why LAN sources are trusted, and how
much less a VPN source is.
It never says who decides what is on the LAN, and nothing in this repository
can. Plugging in a television, bridging an access point or reading out the
Wi-Fi passphrase all add members to that set, and `make validate` passes
identically either way.

One member is this deployment's own: the standby resolver at
`${STANDBY_LAN_IP}` (docs/07-standby.md). It is the exception with written
limits. `gateway.nft` drops it to 22 and 51821 above the `trusted_admin`
accepts, and to everything Traefik publishes, so the `lan-only` and
`clientTrustedIPs` rows reach nothing for it. The VMs at `${VM_MEDIA_HOST}`,
`${VM_APPS_HOST}` and `${VM_PERSONAL_HOST}` are three more: `gateway.nft`
drops them to 22 and 51821
above the same accepts, and Traefik's `recovery-refused` answers them 418 at
the recovery tools, so the `trusted_admin` row reaches nothing for them and
`home-only` no tool.
Its own firewall keeps its containers' egress off every private address, so
what it runs cannot use the rest of this table. The host keeps the CrowdSec
whitelist and Squid rows, and the `lan_nets` row's reach into every DMZ host,
which nothing drops for it.

### The direction nobody argues

A television is not only a client. It runs a casting receiver, a vendor control
API and an embedded web server, all patched on the vendor's schedule.
CVE-2023-6317 through -6320, disclosed in April 2024, were the middle one: LG's
remote-control service on TCP 3000/3001, which LG intended for LAN access only.
An unauthenticated bypass of its PIN prompt minted a privileged account, and
three command injections behind it reached root.

A segment therefore protects the LAN from the TV *and* the TV from every guest
phone. It also breaks every phone-to-TV feature the household uses daily. Both
halves are real and only one of them usually gets written down.

---

## 2. The television

### 2.1 The decision

**Not yet.** Take the free controls, make the measurement nobody has made, and
write the exception down. Segmentation stays a costed escalation rather than a
default.

The reasoning is not that the risk is imaginary: network position alone is the
authentication for `chain-internal` and `chain-recovery`, and Traefik's
dashboard on the latter publishes the whole router, middleware and backend map
to anyone who reaches it
(the bouncer key itself no longer appears there: it is read from a file outside
the served directory, AGENTS.md §5). It is that a VLAN is an
expensive way to buy that particular containment when a cheaper control sits
inside this repository, where it can be rendered, validated and reverted:

> **The cheapest real control is to split `lan-only` in two, and it is now
> applied.** It was used in exactly two places, `chain-internal` and
> `chain-admin`. A second `ipAllowList`, `admin-only` (`${ADMIN_SUBNET}`, plus
> `WG_ADMIN_SUBNET`'s peers where set), is used by `chain-admin`, so the
> Proxmox, Dozzle and \*arr
> *routes* are no longer reachable by the TV, the vacuum, a guest's phone or
> any bridged wireless device. One middleware definition, one substituted line, one
> variable through invariant 4's three-place chain, no VLAN, no hardware, no
> `nft` change, no loss of casting. `validate.sh` asserts the split and rejects
> an `admin-only` range that covers `${LAN_SUBNET}`, which would read as
> correct and enforce nothing.
>
> Price it honestly in the same breath. It leaves the recovery tools alone, so
> the Traefik dashboard, AdGuard and wg-easy stay open to the LAN, on
> `chain-recovery` now: that is AGENTS.md §4's recovery property and narrowing
> it is what makes a DNS outage unrecoverable. It does not touch Squid's `allow lan`. It cannot touch a
> direct LAN connection to `${PROXMOX_HOST}:8006`, because both hosts are on
> the LAN and that traffic is switched. The Pi is not in the path and never can
> be. The host's own firewall can refuse it (docs/08-proxmox.md §8). And a device with root on it re-addresses around an `ipAllowList`. It
> contains an unprivileged appliance and opportunistic scanning, which is the
> realistic threat.

`chain-internal` cannot simply be narrowed the same way, because Jellyfin is on
it: see §2.4.

`trusted_admin`, the set that admits sshd and wg-easy's UI on 51821 in the host
namespace, and no WireGuard peer, can be narrowed the same way, to
`${ADMIN_SUBNET}`, and the code is in place behind `TRUSTED_ADMIN_NARROW=1` in
`.env`. It ships **off**, and the set stays the whole LAN until the operator
turns it on (AGENTS.md §5, §7.10). It is the dangerous half: the SSH session
that applies it is established and survives the reload, so `dmz-setup.sh`'s
120-second auto-revert passes while the next login fails. Turning it on takes
four steps, in order. Prove a second way in first, a console on the Pi, since no
WireGuard peer reaches sshd. Reserve your admin machines into `${ADMIN_SUBNET}`.
Apply the switch through `dmz-setup.sh`, never by hand. Before typing `keep`,
make a fresh SSH login from `${ADMIN_SUBNET}`. `dmz-setup.sh` asks for it
whenever the set changes and reverts on anything but `y`. It narrows the host's
own ports only: wg-easy's login through `vpn.${DOMAIN}` stays on
`chain-recovery`, open to the whole LAN, for the recovery property.

### 2.2 Does it still go through AdGuard?

It should, it is configured to, and nobody has ever watched it. Three separate
statements, and the third is the one that matters: this deployment has never
been run (AGENTS.md §7.9).

**What is configured.** The router advertises `${DNS_VIP}` and only
`${DNS_VIP}` (05-router.md §2). That is one address, held by the Pi while its
AdGuard, Unbound and clock are healthy and by the standby resolver otherwise
(docs/07-standby.md). With failover off it advertises `${PI_LAN_IP}` alone.
On the Pi, the TV's query is DNAT'd by netavark in prerouting into a `gw_*`
bridge, so it is filtered in the `forward` chain by the accept of what
netavark translated for a published port, and never reaches `input`:
invariant 11. Because a published port keeps its client's address and the
only masquerade in `table ip gateway_nat` matches `${DMZ_SUBNET}`, AdGuard
records the TV's own address rather than the Pi's. The standby runs the
same Podman settings, so during a takeover its
AdGuard records the TV's address too, in its own six-hour query log. Split
horizon then rewrites `*.${DOMAIN}` to `${PI_LAN_IP}` on either node, which is
the TV's only route to Jellyfin: the media VM's ruleset admits its published
ports, 8096 among them, from the Pi alone.

**What enforces it: nothing, and nothing on the Pi can.** Ordinary LAN egress
goes LAN → router → WAN and never crosses the Pi (AGENTS.md §2), so no rule in
`gateway.nft` can drop, redirect or even observe a LAN device's DNS. The
advertised resolver is configuration compliance from a cooperative client.

**What the blocklists do and do not cover.** HaGeZi's DoH/VPN/Proxy bypass list
in `config/static/adguard/filters.tsv` is a list of hostnames, so it can only
fire on a lookup: the *bootstrap* resolution of a public resolver's name, and
only from a device that asks AdGuard at all. The list does not describe itself
that narrowly. That limit is this repository's reading of what a hostname list
can do. What its header does concede is the enforcement it cannot provide,
addressed to the operator: redirect outbound UDP 53 to an internal server, and
block DoT and DoQ on 853. Neither control exists here, for the reason above. A
device using DNS-over-HTTPS to an IP literal makes no lookup, so no blocklist
can fire.

The measurement, which takes five minutes and has never been made:

```
# On the router: reserve the TV's MAC, and confirm the client list shows the
# reservation in use (a stale lease will otherwise masquerade as a bypass).
# In AdGuard: filter the query log to that address, power-cycle the TV,
# open one streaming app. Use the Pi's AdGuard, and check first that the Pi
# holds DNS_VIP (make failover-status). During a takeover the queries are in
# the standby's log instead.
```

Queries must appear within seconds. **An empty log is ambiguous** (it is
produced both by "the TV is quiet" and by "the TV has moved to DoH and is
invisible"), so add a positive control: resolve a known-blocked domain from the
TV and see it in the log.

Two traps if you ever reach for router-side enforcement:

- **Never deny outbound 53 network-wide.** Unbound recurses to the root servers
  from `${PI_LAN_IP}`, and the standby's Unbound from `${STANDBY_LAN_IP}`. A
  blanket rule takes the whole household's DNS while reading as hardening. A
  rule that exempts only the Pi is worse, because it is silent: the standby
  keeps passing its local probes and fails the whole LAN on the day it takes
  over. Exempt both (05-router.md §2).
- **Denying 53 and 853 does not address DoH**, which runs on 443. A control
  that does not cover the failure it is filed against produces the appearance
  of enforcement, which is worse than none.

Whether the ER7206 can express an outbound ACL on destination port at all, and
whether its "DNS Override" feature exists on this unit (it is gated on Omada
Controller v5.15.20+ and matching gateway firmware, and ER7206 V1's newest
firmware recommends Controller 5.13) is unconfirmed. AGENTS.md §7 records it
as unknown rather than as a step you can follow.

### 2.3 Does it go through the VPN?

No, on every reading, and the word *still* is a false premise worth correcting
first. **No LAN device has ever egressed through any tunnel in this design.**
The media stack's VPN covers its download containers, on a different machine.

| Reading | Answer |
|---|---|
| wg-easy on the Pi | wg0 is *inbound* remote access with no upstream tunnel. A peer's full-tunnel traffic exits via the home connection through the router: the same exit address the TV already uses. Routing the TV into it would change its exit address by exactly nothing |
| gluetun on the media VM | its guarantee is namespace sharing (`network_mode: service:gluetun`), which is why it is a structural kill switch rather than a firewall rule. Physical hardware cannot join a container's namespace. Reproducing it means a tunnel container, a kill switch and policy routing, and this tree contains no `ip rule`, no fwmark and no secondary routing table |
| the router's own VPN | already rejected: 05-router.md §7, AGENTS.md §5 |
| a VPN app on the TV | breaks the TV's primary function, and an Australian exit does not help. Netflix documents that a VPN connection is served only the titles it holds worldwide rights to, and refuses outright with "You seem to be using a VPN or proxy" (E106). ABC iview documents that a VPN prevents it establishing your location, and that one set to Australia may still fail. None of them publishes the detection mechanism, so this repository does not assert one |
| **the TV reachable *over* the inbound VPN** | no longer: a peer reaches nothing at home directly, so a phone abroad does not reach the TV's control API, and casting to it from away was never possible. A peer reaches Jellyfin itself, through `media.${DOMAIN}` |

A VPN app on the TV also collides with the AdGuard half of the same question.
Resolve at home while egressing through a provider and you have exactly the
leak pattern the media stack's DNS-through-the-tunnel decision exists to
prevent: the tunnel hides the traffic while every hostname is resolved from
the home address. Resolve through the tunnel instead and you lose the `*.${DOMAIN}`
rewrite, and `media.${DOMAIN}`, whose zone publishes no records at all, does not
resolve: Jellyfin, deliberately not public, becomes unreachable.

And the repository has already decided this question one layer down:
docs/04-services.md excludes Jellyfin from the tunnel because playback "needs to
be reachable and serve at line rate. Sending playback through a commercial VPN
would be pointless and slow". A television is the client end of that stream.

**The arrangement the question is reaching for does exist, for phones.** A
roaming WireGuard peer egresses through a tunnel *and* resolves through AdGuard
(allowed IPs `0.0.0.0/0` with AdGuard as its DNS, the peer defaults wg-easy is
seeded with). It works because the peer
is a general-purpose computer that can run a WireGuard client and because it is
*away* from the home network. A television inside the house has nothing to gain
from a tunnel that terminates in the same house.

### 2.4 What isolating it would actually cost

Every item here is a consequence of the TV's address leaving `${LAN_SUBNET}`.
None of them is hypothetical.

1. **Jellyfin returns 403.** `lan-only` is exactly `${LAN_SUBNET}` and
   `${WG_SUBNET}`, and `media.${DOMAIN}` carries `chain-internal`.
   **Do not fix this by adding the segment to `lan-only`**: that one line
   hands the TV every `chain-internal`, `chain-household`,
   `chain-household-sameorigin`, `chain-personal`, `chain-identity`,
   `chain-identity-admin` and `chain-authenticated` route. The recovery tools
   moved to `home-only`, and since §2.1's split Dozzle, Proxmox and the \*arr
   UIs are no longer among them either, which narrows the blast radius
   without removing the objection. The correct fix is a separate
   `ipAllowList` and a separate chain applied to the `jellyfin` router alone.
   `chain-identity` is the precedent for adding a chain rather than widening
   a shared one. Note what that drags with it: README's "Ten middleware
   chains", AGENTS.md §4's table and docs/02-networking.md's chain tables all
   become wrong together.
2. **The TV becomes bannable, and the ban takes its DNS with it.** The new
   subnet is outside `whitelists.yaml.tmpl` and outside `clientTrustedIPs`. A
   TV app hammering a 404 can earn a CrowdSec decision. The host bouncer drops
   it in the kernel ahead of the gateway tables, so the TV loses DNS and
   Jellyfin together while the query log shows nothing. Either add the segment
   to both files or decide deliberately that it is bannable.
3. **Discovery ends, permanently.** There is no mDNS reflector, no Avahi, no
   SSDP relay and no IGMP proxy in this deployment, by decision (AGENTS.md
   §5): one is reconsidered only as part of a segmentation plan that says
   which services may cross, and in which direction. Casting, AirPlay, DLNA,
   Spotify Connect, vendor remote apps, Wake-on-LAN (an L2 broadcast) and
   Jellyfin's own client auto-discovery (UDP 7359) all die at a routed
   boundary. A unicast permit does not restore them, because the discovery
   packets never arrive. The TV must then be pointed at `https://media.${DOMAIN}`
   by hand: a name that resolves only because of AdGuard's rewrite, so the
   TV's media path acquires a hard dependency on the gateway's DNS for a server
   that is not on the Pi. The standby holds the same rewrite, but it answers
   `${PI_LAN_IP}`, and Jellyfin is reached through Traefik on the Pi, so a Pi
   outage stops playback either way.
4. **Reachability over WireGuard is not what changes**: a peer already
   reaches no LAN device directly (§2.3's last row).
5. **The TV is probably dual-homed.** A television on ethernet still has the
   Wi-Fi passphrase saved from setup, on a different MAC address. A
   reservation, a source-scoped ACL and a port PVID each cover one interface.
   Move the ethernet port into a VLAN and the TV may simply associate to the
   SSID and be back inside `${LAN_SUBNET}`, with the segment looking correct
   and enforcing nothing. **Forget the Wi-Fi network on the TV, and verify it
   has.** This is free and it is a prerequisite for every other step.
6. **DHCP.** A television can take a reservation, so this is survivable for the
   TV, but note that nothing in this deployment serves DHCP and nothing can be
   made to: AdGuard is bridge-networked with only 53/tcp+udp published, and its
   DHCP server requires host networking, which would lose `gw_dns` and its
   `172.28.1.53` upstream, move its DNS from `forward` to `input` where
   `iifname "${DMZ_IF}" drop` kills the DMZ's DNS, and break its Traefik
   `docker.network` label. The standby is no way round it either: it is
   bridge-networked the same way and deliberately serves no DHCP. This is the
   fact that gives the TV and the vacuum different answers.

### 2.5 If you segment it anyway: who routes the segment

**Never VLAN 20.** The DMZ is one flat layer-2 segment: intra-subnet traffic is
switched and never enters the `forward` chain, so no rule in `gateway.nft` can
separate a TV from `${DMZ_WEB_HOST}` and `${DMZ_API_HOST}`. The TV would reach
`http://${DMZ_API_HOST}:8080` directly: no Traefik, no TLS, no rate limit, no
CrowdSec, no AppSec, and for the `chain-authenticated` backend no Authentik.
It would also make the TV bannable in CrowdSec, as every DMZ host is, and
carry VLAN 20 over the Omada switch's uplink to the TV's port, moving the
DMZ's physical perimeter out of the cupboard. `validate.sh` cannot
see any of this: invariant 3 checks that no route answers the internet, never
who else shares the DMZ's VLAN.

That leaves a genuine trade, and it is a trade rather than a rule. The fork is
not "segment or not" (that question is settled above, and the answer is not yet)
but *who routes it* if one is ever built:

```mermaid
flowchart TB
  SEG(["a TV segment, if one is ever built"]) --> Q{"which device routes it?"}

  Q -->|"the ER7206"| RR["policy lives in ER7206 ACLs"]
  Q -->|"the Pi, as a fourth leg"| PR["policy lives in gateway.nft.tmpl"]

  RR --> RR1(["not in git, not rendered, not validated,<br/>not backed up. Implicit-permit, so a<br/>mistake fails silent-OPEN"])
  RR --> RR2(["re-pushed on an Omada re-adoption"])
  RR --> RR3(["never touches the Pi:<br/>full throughput, and the TV survives a reboot"])

  PR --> PR1(["in git, rendered from .env, applied by<br/>dmz-setup.sh with its 120-second auto-revert"])
  PR --> PR2(["the Pi becomes a packet single point of failure<br/>for the household's most-used appliance"])
  PR --> PR3(["internet video crosses one 1 GbE interface twice"])

  RR -.->|"either way, the Pi still needs rules: traffic from a<br/>router-routed VLAN arrives on ${LAN_IF}, matches no<br/>iifname ${DMZ_IF} rule, and reaches every published port<br/>but Traefik's through the bridges' ct status dnat accept"| PR1
```

Neither column is the safe one, which is why the detail below is a table rather
than a recommendation.


| | Router-routed | Pi-routed (a fourth leg) |
|---|---|---|
| Where the policy lives | ER7206 ACLs, not in git, not rendered, not validated, not backed up, implicit-permit so failure is silent-open, and re-pushed on an Omada re-adoption | `gateway.nft.tmpl`: in git, rendered from `.env`, applied through `dmz-setup.sh` with its 120-second auto-revert |
| DHCP | the router serves it | nothing does. Hand-address the TV |
| Throughput | never touches the Pi | internet video crosses the Pi's single 1 GbE interface twice. Jellyfin already does today, because Traefik proxies it |
| Availability | TV keeps working when the Pi reboots (bar DNS: the standby's firewall answers only `${LAN_SUBNET}`, so a segment gets no failover without a rule there too) | the Pi becomes a packet single point of failure for the household's most-used appliance |
| The ordering trap | does not arise | a per-segment drop written below the container-bridge `oifname` accept silently never matches, and `nft -c` cannot catch it because nftables accepts an `iifname` for an interface that does not exist |

The router-routed option is the smaller change and the recommended one *if* a
segment is built. But note that the Pi-routed option is the only one of the two
that is in version control at all, and that the DMZ carries the identical
unchecked-ordering weakness and shipped anyway, with 05-router.md §9's
empirical checklist as the mitigation. That precedent, not a prohibition, is
what a Pi-routed segment would have to follow.

> **The menu action is the same one §4 forbids.** Creating a *network* on the
> ER7206 (a VLAN ID with its own subnet, gateway address and DHCP scope) is
> exactly what 05-router.md §4 tells you never to do for VLAN 20, on the same
> screen. For a TV segment it is **required**. For VLAN 20 it silently voids
> every DMZ rule in `gateway.nft`. Same operation, opposite requirement, and
> the failure is invisible. Check which VLAN ID is in the field before saving.

**The Pi still needs rules even when the router routes the segment.** Traffic
from a router-routed VLAN arrives on `${LAN_IF}`, matches none of the
`iifname "${DMZ_IF}"` rules, and is accepted by the container-bridge `oifname`
accept, so it
reaches *every* published container port. Squid's TCP handshake completes and
`http_access allow lan` refuses at layer 7, which `nc -vz` never sees. Mirror
the DMZ's shape, above the container-bridge accept and above the drop of
callers from outside the LAN, which would otherwise take a subnet it does not
know for the internet and refuse it Traefik:

```
iifname "${LAN_IF}" ip saddr <TV_SUBNET> ip daddr @docker_nets ct status dnat udp dport 53 accept
iifname "${LAN_IF}" ip saddr <TV_SUBNET> ip daddr @docker_nets ct status dnat tcp dport 53 accept
iifname "${LAN_IF}" ip saddr <TV_SUBNET> ip daddr @docker_nets ct status dnat tcp dport { 80, 443 } accept
iifname "${LAN_IF}" ip saddr <TV_SUBNET> ip daddr @docker_nets ct status dnat udp dport 443 accept
iifname "${LAN_IF}" ip saddr <TV_SUBNET> ip daddr @docker_nets counter drop
```

The IoT network of [09-iot.md](09-iot.md) has its own version of these,
rendered from `IOT_SUBNET` as `iot.nft`: DNS alone, since nothing in it is a
Traefik client, and a drop of everything else it would have the Pi forward
(09-iot.md §7). `make validate` walks it. A TV segment would deserve the
same, a variable and a chain of its own, rather than the lines above pasted
into `gateway.nft.tmpl`.

The router-side deny list has one rule readers omit: the router holds the
static route `${DMZ_SUBNET}` via `${PI_LAN_IP}`. `gateway.nft`'s
`iifname "${LAN_IF}" oifname "${DMZ_IF}" ip saddr @lan_nets accept` refuses a
TV segment outside `${LAN_SUBNET}` on the Pi. It used to admit it on interface
alone. Keep an explicit deny for `${DMZ_SUBNET}` on the router anyway (a
network-typed selection misses it, because it is a static-route destination and
not one of the router's own networks) so that the DMZ does not depend on one
rule, and never let the segment in by adding it to `lan_nets`, which also
widens the anti-publish drop's notion of the LAN.

And be honest about coverage: under a router-routed VLAN, **nothing on the Pi
backstops TV → `${PROXMOX_HOST}` or TV → any LAN host.** That direction never
traverses the Pi. Only 22 and 51821 (`input`, `@trusted_admin`) and, once the
rules above exist, the container ports have a genuine second layer.

### 2.6 A non-security reason to separate it

"Its own network" is also the natural unit for the ER7206's Bandwidth Control
(05-router.md §6). Capping the TV so a 4K stream does not ruin a video call is
a legitimate household reason to separate it, needs no deny rule at all, and is
unrelated to everything above. If that is the actual motivation, say so: it
changes which parts of §2.5 matter.

### 2.7 The cheap controls, in order

1. **Forget the Wi-Fi network on the TV.** Free, and a prerequisite for
   everything else (§2.4.5).
2. **Turn ACR / viewing information off in the TV's own settings.** No menu
   path is named here because it differs across Tizen, webOS, Android TV and
   Google TV and none has been confirmed. Treat it as unverifiable vendor
   compliance: it is free, take it, and do not count it as an enforced
   control. Re-check it after any TV firmware update or factory reset. Nothing
   here would notice it being restored.
3. **Reserve its address on the router** and make the AdGuard measurement in
   §2.2.
4. **Set `${ADMIN_SUBNET}`** to the range you administer from. The `lan-only`
   split in §2.1 is already applied. The variable is what makes it mean
   anything. Reserving your machines into the range is not enough on its own:
   a reservation puts *your* devices inside it and keeps nothing else out, so
   the range must also be excluded from the router's DHCP pool
   (05-router.md §1). Otherwise the next device to take a lease is an
   administrator.
5. **Confirm nothing is forwarded to it**: 05-router.md §3's table is still
   the whole NAT list, with UPnP and "DMZ host" off.
6. **Consider not networking it at all.** The cheapest and most effective
   control for a TV's telemetry, its ACR, its listening services and its
   unpatched web server is to not give it an address: no cable, no passphrase,
   and drive the panel from a small streaming box you can actually update,
   which is also a better Jellyfin client. It is the only option on this page
   that is provable with a check that cannot be faked: no lease, no ARP entry,
   no queries, and the TV's own settings showing no address.

---

## 3. The downstream Wi-Fi router

On 2026-10-26 the household bought an Omada EAP723 to replace it: run
standalone, it bridges the household's SSID onto VLAN 1 and the work
network's onto VLAN 40, and it meets §3.7's list (10-work-devices.md §5).
The downstream router retires once the EAP723 is shown to cover the house,
and until then this section applies to it. §3.6's checks and §4 apply to the
EAP723's household SSID as they did to the router.

### 3.1 First establish what it is

Everything turns on one fact, and the cable tells you before any command does:
**WAN-to-LAN means it is routing. LAN-to-LAN means it is bridging.** Confirm
from a laptop joined to its Wi-Fi:

```bash
ip -4 addr        # an address inside ${LAN_SUBNET} -> already bridged
ip route          # default via the Wi-Fi box, on a foreign subnet -> router/NAT mode
```

Also record what nobody has written down: its make and model, and whether it
is a mesh kit or the ISP's own box. Since 2026-11-23 the household's main
Wi-Fi router has a router port of its own, beside the Pi, the Proxmox host
and the Omada switch's uplink (05-router.md §4), so that port alone decides
its VLAN: VLAN 1 untagged, and a member of nothing else.

### 3.2 The decision

**Put it in access-point / bridge mode and manage it as a radio, not as a
network.** One SSID. Every wireless device becomes an ordinary LAN client with
a DHCP reservation. The phones stay on it. The appliances go on the IoT
network of [09-iot.md](09-iot.md), as decided on 2026-10-07.

```mermaid
flowchart TB
  W(["a phone, the vacuum, a guest's laptop"]) --> BOX{"what is the box doing?"}

  BOX -->|"routing and NATting<br/>(out of the carton)"| NAT["one source address for everything behind it:<br/>the box's own"]
  BOX -->|"bridged, but the DNS relay<br/>was left on"| RLY["frames pass through untouched,<br/>but QUERIES are re-sourced by the box"]
  BOX -->|"bridged, relay and<br/>DHCP both off"| BR["every device is an ordinary<br/>${LAN_SUBNET} member"]

  NAT --> N1(["AdGuard, Traefik, CrowdSec and Vector<br/>all see one client. Per-device filtering,<br/>per-device attribution and per-device<br/>banning collapse together"])
  RLY --> R1(["AdGuard sees one client, while Traefik and Vector<br/>still see the real address. Only the DNS half<br/>collapses, which is why this is the step<br/>most often skipped: nothing looks wrong"])
  BR --> B1(["a reservation, a $client rule and a<br/>ban can each name one device"])

  BR -.->|"but if its DHCP server is left on too"| DHCP(["two servers answer first-response,<br/>and internal name resolution goes intermittent<br/>for whichever devices lease from the wrong one"])
```

The three states are not degrees of the same thing. Full NAT collapses
everything the deployment attributes by source address. A leftover DNS relay
collapses only AdGuard's view, and leaves every other log correct, which is
precisely why it survives a bridge-mode conversion that otherwise went right.

| Step | Why |
|---|---|
| AP / bridge mode | see §3.3 |
| DHCP server **off** | exactly one DHCP server exists on `${LAN_SUBNET}`, and it is the ER7206 |
| DNS forwarder / relay **off** | the step most often skipped. It collapses AdGuard's per-client view exactly as NAT does, with nothing to indicate it |
| UPnP/IGD **off** | a device behind it must not be able to open a path without being asked |
| remote/WAN management **off** | as for the ER7206 |
| any VPN client or server **off** | a VPN-client SSID is a second egress policy with no kill switch, on hardware this repository neither renders nor validates. A VPN server is the second remote-access path 05-router.md §7 rejects |
| static management address, reserved on the ER7206 | the same arrangement §1 of 05-router.md uses for the Pi, and for the same reason |
| uplink port untagged VLAN 1, **not** a member of VLAN `${DMZ_VLAN_ID}` | a consumer AP is a transparent layer-2 bridge. A port left tagged for VLAN 20 puts wireless clients inside the DMZ with a passphrase as the only barrier |
| passphrase known to the household alone, and **rotated if it is ever shared** | there is no guest access (AGENTS.md §5). Whoever holds the passphrase is a `${LAN_SUBNET}` member with everything §1's table grants, and nothing here records who joined, so changing it on the AP, then on every household device, is the only way to take that back |

Two practical notes. On most consumer hardware **the mode change
factory-resets the unit**, so record the SSID and passphrase first and re-enter
them afterwards: dozens of devices then re-associate without anyone walking
the house. And once bridged its WAN port is unused: label it, or something gets
plugged into it.

### 3.3 What bridging buys, and what it costs

Bridging buys **attribution**. In router/NAT mode every device behind the box
collapses to one source address in AdGuard's query log, in Traefik's access log
and in Vector's archive, and that address is inside `${LAN_SUBNET}`, so
`lan-only` passes and the CrowdSec whitelist covers it. Nothing fails. You
simply stop being able to tell which device did anything.

One thing bridging does **not** recover, contrary to the obvious guess:
AdGuard's rate limit. `ratelimit` (20 queries per second by default) buckets
clients by masked prefix rather than by address, and
`ratelimit_subnet_len_ipv4` defaults to 24, so every device in
`${LAN_SUBNET}` already shares one budget whether the downstream box NATs or
not. It also applies to UDP only, so a client that falls back to TCP is not
limited at all. `ratelimit_subnet_len_ipv4` is 32 here, for a per-device
limit. It is a post-install setting (01-install.md), mirrored to the standby
by the sync and checked by `make smoke`, and nothing but it changes the
default. From v1.0.0 `ratelimit_whitelist` exempts the addresses it lists
(`internal/dnsforward/config.go` L400-L416). v0.107.80 read it and ignored
it. List only a host that resolves for many devices, never a range.

It may also be advertising itself as resolver to its clients. Whether that
bypasses split horizon depends on the model: a box that forwards to the
resolver its WAN lease supplied still reaches AdGuard, and the only casualty is
attribution. A box with a hardcoded or ISP resolver loses the `*.${DOMAIN}`
rewrite as well. Prove which with `nslookup traefik.${DOMAIN}` from a device on
that SSID, and read the `Server:` line: `${DNS_VIP}` is right, and the box's
own address is the relay. A relay also cuts its clients off from the
failover, since what happens when the Pi's AdGuard stops depends on where the
box forwards.

Bridging costs the incidental inbound barrier the downstream NAT provided.
Every wireless device is now individually inside `${LAN_SUBNET}` and therefore
inside all eight enumerations in §1. That is the trade, stated plainly: legible
logs and one fewer undocumented policy, in exchange for a larger trusted set.
The `lan-only` split in §2.1 is what pays most of it back.

One capacity consequence: every wireless device now takes a lease from the
ER7206. 05-router.md §1 specifies the pool only by what it excludes:
`${PI_LAN_IP}`, `${STANDBY_LAN_IP}`, `${DNS_VIP}` and `${ADMIN_SUBNET}`. It
says nothing about its size. A default pool, forty devices and phones cycling
randomised MACs per SSID will exhaust it, and the symptom looks like flaky
Wi-Fi.

### 3.4 Why not the obvious alternatives

**Double NAT as the boundary: rejected.** A consumer router filters WAN→LAN
and passes LAN→WAN, and it does not know its WAN is your trusted LAN. So the
direction nobody needed is blocked and the one that matters is wide open,
masqueraded to a single address that inherits `lan-only`, `@trusted_admin`'s
SSH and 51821 grants (unless `TRUSTED_ADMIN_NARROW=1` keys that set on
`${ADMIN_SUBNET}`, §2.1), `@lan_nets`'s reach into every DMZ host, Squid's
`allow lan`, `clientTrustedIPs` and the CrowdSec whitelist. The ER7206 cannot
filter it either: that address and the Pi are on one subnet, so the traffic is
switched and never routed. The genuine fault is the WAN's placement inside
`${LAN_SUBNET}`, which is why the answer is bridge mode rather than a different
NAT arrangement.

**A guest SSID as the IoT boundary: rejected.** Both of its plausible shapes
are bad, and which one you have is unverifiable from here. If the guest bridge
blocks private-to-private traffic (which TP-Link documents verbatim for its
Omada access points, naming all three RFC1918 ranges, but nowhere for its
consumer routers, whose manuals say only whether guests may "access your local
network" and never state the mechanism), the vacuum cannot reach
`${PI_LAN_IP}:53` and loses
AdGuard, stripping filtering from the device trusted least. If it is station
isolation only, there is no boundary against the wired LAN at all. Vendor
documentation for several likely vendors also says guest isolation loses effect
in AP/bridge mode, or that forcing it on leaves guest clients with no lease and
no internet. Writing "the vacuum is isolated" into this repository on the
strength of a checkbox label is the failure AGENTS.md §6 names.

**Isolating the phones: rejected, and backwards.** Phones are the onboarding
tool for every IoT device in the house and the client for mDNS and SSDP
discovery. Isolating them ends casting, AirPlay, AirPrint and local smart-home
control, and forces the vacuum's control entirely through the vendor cloud:
increasing dependence on the risk segmentation was meant to reduce. Isolate
untrusted appliances, if anything is isolated at all.

**Buying a VLAN-capable AP now: premature, and since overtaken.** It was the
right capability at the wrong time. See §3.7. The household has since decided
to give its appliances a network of their own, with a second router bridging
one radio on an untagged access port, which reaches the same place
(09-iot.md).

### 3.5 The vacuum

Its dominant risks are vendor telemetry, cloud-account compromise and
conscription for outbound abuse. None of them is touched by any SSID
arrangement. What does touch the first is AdGuard, which is why a guest bridge
that blocks it makes things worse.

It belongs on the IoT network now, and 09-iot.md §8 has its settings and
onboarding. Two things to know before writing policy for it:

- **Its control path is the cloud.** Blocking its telemetry often breaks the
  app, and the realistic outcome of that is somebody disabling filtering for
  the whole house on a Sunday. Make the exception per client instead: AdGuard
  v1.0.1 takes a `$client` or `$ctag` modifier in **Custom filtering
  rules**, and a persistent client can have filtering turned off entirely.
  What it cannot do is enable one blocklist for one client: filter lists are
  global, and the per-client fields are the filtering, parental, safe-browsing
  and safe-search toggles, blocked services, upstreams and tags. So the
  reservation buys a rule-level lever, not a per-device list. The vacuum's
  has been pulled since 2026-11-20 the other way: every name refused its
  address but Roborock's and the time servers', which the robot's cloud and
  clock need, while the phones running the app are untouched (09-iot.md
  §8.3).
- **Onboarding needs layer 2.** Setting up a new device generally requires the
  phone on the same segment, over SoftAP or Bluetooth. Any future IoT segment
  needs an onboarding procedure written next to it, or the segment gets
  dismantled the first time something is replaced.

Give it a DHCP reservation so its query-log identity is stable, and check for a
full day that queries actually appear.

### 3.6 Managing it over time

"How should it be managed" has an ongoing reading, and it is the part with no
answer in this repository today:

- **Who administers it, and where does its password live?** There is no place.
  `.env` is the only secret store and it belongs to the Pi. `backup.sh`
  archives the Podman volumes, the Authentik dump and `.env`, and nothing
  router- or AP-side at all.
- **Firmware updates re-verify nothing automatically.** An update or a factory
  reset can restore router mode and its DHCP server, and the failure is silent:
  everything keeps working and attribution quietly stops. Re-run §4's Wi-Fi
  block after every one.
- **It becomes the second device holding configuration this repository cannot
  render or validate.** AGENTS.md §9 already names the edge router. The AP
  belongs beside it.

### 3.7 If a real IoT boundary is later wanted

It is now wanted, and [09-iot.md](09-iot.md) is the plan: the router-routed
option of §2.5, one bridged radio on an untagged access port, and no
reflector, since every device that is discovered stays on the LAN. What
follows is the requirement it was built against.

Write the capability requirement down now and buy against it only once
segmentation is actually decided. An access point that:

- bridges, and holds no address in any client VLAN.
- runs no DHCP server and no DNS relay.
- terminates no tunnel.
- offers per-SSID 802.1Q tagging with a trunk uplink.
- offers a 2.4 GHz SSID without forced band steering, and WPA2 as well as WPA3:
  many IoT devices support neither 5 GHz nor WPA3.
- administers locally with the WAN down.

Per-SSID tagging buys ports and radios, not security: one bridged radio per
segment on an untagged access port reaches the same place. And the real
decision is not the hardware: it is where those wireless VLANs terminate. On
the ER7206 means policy this repository cannot validate. On the Pi means
clients it cannot serve DHCP to.

The plan decides discovery as well. A reflector for mDNS and SSDP is
reconsidered with it and never on its own (AGENTS.md §5). Without one, casting
and every other discovered service stop at the new boundary (§2.4).

The household's EAP723 meets the list in standalone mode, and carries the
household's and the work network's SSIDs. The IoT network keeps a radio of
its own, an old TP-Link router on an untagged access port (09-iot.md), so
the segment trusted least never shares a configuration with the household's.

---

## 4. Verification

### The television, as it stands today

```bash
# From a LAN client
nslookup media.${DOMAIN}            # Server: ${DNS_VIP} -> ${PI_LAN_IP}, not a public address
```

- In AdGuard, filter the query log to the TV's reserved address, power-cycle the
  TV and open one app. **Queries must appear.** Add a positive control by
  resolving a known-blocked domain from the TV, so "not using AdGuard" is
  distinguished from "not resolving right now".
- Play a title from `media.${DOMAIN}` on the TV. Success confirms the AdGuard
  rewrite, `chain-internal`, `lan-only` and the media VM's accept for the Pi
  are all lined up, and it is the before-measurement for any later
  segmentation, because this is the exact path segmentation breaks.
- In the TV's network settings, confirm the Wi-Fi network is forgotten.
- On the router, read the NAT / Virtual Server list: only the rows in
  05-router.md §3, none pointing at the TV, UPnP and "DMZ host" off.
- After turning ACR off, watch the query log for that client for an hour.
  Domains still appearing but blocked means the TV is still fingerprinting and
  only DNS is stopping it. Domains disappearing means the toggle worked. These
  are different states.

State honestly what cannot be tested: **no check in this repository can prove a
LAN device is not also using a hardcoded DoH endpoint.**

### The Wi-Fi router

```bash
# From a wireless client, all of it at once: membership, one layer-2 hop, one
# DHCP server, one resolver, the rewrite, filtering, and the chain split
./scripts/client-check.sh                    # after: eval "$(ssh pi 'cd /opt/selfhost/gateway && make -s client-env')"

# The same things by hand
ip -4 addr                                   # an address inside ${LAN_SUBNET}
nslookup traefik.${DOMAIN}                   # -> ${PI_LAN_IP}, and the Server: line must be ${DNS_VIP}
sudo nmap --script broadcast-dhcp-discover -e <iface>   # one offer, from ${ROUTER_IP}

# From the Pi, while that client pings ${PI_LAN_IP}
sudo tcpdump -ni ${LAN_IF} icmp              # source must be the client's own address
```

With `TRUSTED_ADMIN_NARROW=1` the Pi refuses `ssh pi` from a client outside
`${ADMIN_SUBNET}`, the one that must prove `chain-admin` refuses the LAN: run
`make -s client-env` on the Pi and paste what it prints into that client's
shell instead of the `eval`.

The tcpdump is the decisive test: it reads the source address rather than the
reply, so the `input` chain's blanket ICMP accept cannot make it pass
spuriously. If every wireless device shows the same address, the box is still
translating or still relaying DNS.

- In AdGuard, **Top clients** must list wireless devices separately. One
  address accounting for the whole house means NAT or a DNS relay is still in
  play. Note the wrinkle: iOS 14+ and Android 10+ use a randomised per-SSID MAC
  address by default, so a phone's address is not the one on any label and has
  to be read off the device or its current lease. On WPA2 or WPA3 it is stable
  (Apple defaults to Fixed, Android's randomisation is persistent and survives
  forgetting the network), so a reservation holds once made. It breaks on a
  factory reset, on "reset network settings", and on open or weak SSIDs, where
  Apple rotates the address every two weeks.
- On the router, read the VLAN membership of the main Wi-Fi router's port:
  untagged VLAN 1, not a member of VLAN `${DMZ_VLAN_ID}`. This is the one
  failure with no software mitigation.
- **These will succeed, and that is the honest documentation of what LAN
  membership grants, not a check that must fail, unless
  `TRUSTED_ADMIN_NARROW=1` (§2.1):**

  ```bash
  nc -vz -w3 ${PI_LAN_IP} 22
  nc -vz -w3 ${PI_LAN_IP} 51821
  nc -vz -w3 ${PROXMOX_HOST} 8006
  curl -so /dev/null -w '%{http_code}\n' https://traefik.${DOMAIN}
  ```

  With `TRUSTED_ADMIN_NARROW=1` the first two time out from a client outside
  `${ADMIN_SUBNET}` and connect from inside it, the switch's proof from the LAN.
  But `curl -sI https://pve.${DOMAIN}` and `curl -sI https://logs.${DOMAIN}`
  from a client outside `${ADMIN_SUBNET}` must return 403, and the same two
  from a machine inside it must not: that pair is the §2.1 split's proof, and
  the only thing in this block that distinguishes it from the previous
  arrangement. Both halves are needed: a one-sided check cannot tell an
  allowlist from a missing route, and the router is `pve`, not `proxmox`.

**Do not use `ping <another wireless client>` to test client isolation.**
Windows ships with inbound ICMP echo blocked on all three firewall profiles, so
a Windows target may not answer whether isolation is on, off, or absent from
the firmware. The result is uninterpretable in the other direction too:
non-Windows clients answer, and Windows answers once File and Printer Sharing
is enabled, which is normally the default on a Private network, and home
Wi-Fi is a Private network. That is the same vacuous-test pattern 05-router.md
§9 closes with. Bind a listener
(`python3 -m http.server 8080`) on a second client and probe that port instead.

### If a TV segment is ever built

Test from a laptop patched into the TV's port with that PVID. A television has
no shell.

- Must work: an address in the new subnet, and the default route via the
  router's leg **in that subnet** (a router-routed segment requires the router
  to hold an address in it, and 05-router.md §4's no-address rule applies to
  VLAN 20 and does not transfer). `nslookup traefik.${DOMAIN}` must answer
  `${PI_LAN_IP}`, and `curl -sI https://media.${DOMAIN}` must return 200 or 302.
- Must fail: `nc -vz -w3 ${PROXMOX_HOST} 8006`, `nc -vz -w3 ${DMZ_WEB_HOST} 80`,
  and `nc -vz -w3 ${PI_LAN_IP} 22`, `3128` and `51821`. Use TCP probes, not
  ICMP: a router ACL matches by service, so an ICMP-only probe can pass
  against a rule that permits TCP.
- Then the check that separates the two layers: temporarily disable the
  router's catch-all deny and re-run them. Only 22 and 51821 (and the
  container ports, once §2.5's rules exist) must still fail. Everything else
  passes on the router's ACLs alone, and should be recorded as untested if this
  step is skipped.
- After any router firmware upgrade or Omada re-adoption, re-run every failing
  check. Adoption re-pushes the controller's configuration, so a hand-made ACL
  is exactly the thing that does not survive, and its loss is silent, because
  the segment keeps working and stops isolating.

---

## 5. What none of this can enforce

- **Which resolver a LAN device uses.** The Pi is not the LAN's default
  gateway. That traffic never crosses it. The advertised resolver is compliance
  from a cooperative client, and so is the failover: `${DNS_VIP}` moving to
  the standby helps exactly the devices that were using it.
- **DNS-over-HTTPS, at all.** An IP-literal endpoint makes no bootstrap lookup,
  and separating DoH from ordinary HTTPS on a shared CDN address needs SNI
  inspection, which AGENTS.md §5 rejects twice.
- **Anything held on the router or the AP.** `make validate` passes identically
  whether an ACL exists, is correctly ordered, or was silently re-pushed away.
  Those settings are also not in `backup.sh`.
- **Telemetry, by any network control available here.** Segmentation does not
  touch the risk most people buy it for.
- **Membership of `${LAN_SUBNET}`.** Seven enumerations key on it and nothing
  records or detects who joins.

Two failure modes worth expecting rather than diagnosing from scratch: an
allowlist-shaped egress rule that omits NTP leaves a device with a drifting
clock and TLS failures in every app, and most TVs and IoT devices decide "the
network is broken" by fetching a vendor connectivity-check URL, so a blocklist
covering that hostname disables the device's apps in a way indistinguishable
from a dead network. Both belong in the operator's head before the first
blocklist complaint arrives.
