# The edge router — TP-Link ER7206

The router is part of this deployment, not context around it. Three of the
gateway's properties depend on settings that live here and nowhere else: what
the internet can reach, whether LAN clients resolve names through AdGuard, and
whether the DMZ is a boundary at all.

This is written for the **ER7206** (1 SFP WAN, 1 RJ45 WAN, 2 changeable
WAN/LAN, 2 LAN; 802.1Q throughout). Menu labels move between firmware releases
and differ again under an Omada controller, so each section states **what must
be true** and how to prove it, with the setting named in the router's own
vocabulary. If a click path has drifted, the verification still holds.

---

## 1. Addressing

| Setting | Value | Why |
|---|---|---|
| LAN interface | `${ROUTER_IP}` on `${LAN_SUBNET}` | the Pi's `12-lan.network` sets this as its gateway |
| DHCP pool | excluding `${PI_LAN_IP}`, `${STANDBY_LAN_IP}`, `${DNS_VIP}` **and all of `${ADMIN_SUBNET}`** | the Pi and the standby are statically addressed, and `${DNS_VIP}` is held by whichever of them is healthy; a lease for any of the three is a slow-motion outage. Exclude the failover pair even while failover is off, if it may ever be turned on. `${ADMIN_SUBNET}` is what `chain-admin` enforces, so a lease inside it hands out administrative reach |
| Address reservation | reserve `${PI_LAN_IP}` to the Pi's MAC | belt and braces, and it documents the address in the router's own UI |
| Address reservation | reserve `${STANDBY_LAN_IP}` to the standby's MAC — the Pi Zero 2 W's USB Ethernet adapter | the standby takes its first address from DHCP, before its `firewall-setup.sh` makes that address static, so the reservation is also what keeps an SSH session alive through the switch |
| `${DNS_VIP}` | excluded from the pool, and **never** reserved or bound to a MAC | it has no MAC of its own. keepalived answers ARP for it with the MAC of whichever node holds it and announces every move with gratuitous ARP (docs/07-standby.md). A reservation or an IP-MAC binding names one node's MAC and refuses the other's |

Neither the Pi nor the standby uses DHCP once installed. Reserving an address
does not configure it — it stops the router handing that address to something
else. Keep `${STANDBY_LAN_IP}` out of the pool even before the standby exists:
once failover is on, the Pi's firewall and keepalived accept VRRP from that
address, so whatever holds it can bid for `${DNS_VIP}`.

### ARP defences

The ER7206's ARP-spoofing defence and IP-MAC binding, and a managed switch's
ARP inspection or IP source guard (DHCP-snooping features, under Omada: ARP
Detection and IP Source Guard), all assume one address has one MAC.
`${DNS_VIP}` deliberately has two, one at a time. So:

- **no binding for `${DNS_VIP}`**, ever;
- bind `${PI_LAN_IP}` and `${STANDBY_LAN_IP}` each to its own MAC if you use
  binding at all, and **never** set the defence to permit only packets that
  match a binding: that drops the VIP's ARP from whichever node holds it;
- on a switch doing ARP inspection or DHCP snooping, **trust both nodes'
  ports**, or give each a static binding. Both are statically addressed, so
  snooping never sees a lease to learn them from, and a gratuitous ARP for
  `${DNS_VIP}` can come from either.

These are the vendors' mechanisms as described, not as tested: none has been
seen on this unit's firmware. What must be true is that a gratuitous ARP from
either node for `${DNS_VIP}` reaches and updates every client, and drill 5 in
docs/07-standby.md is the test that shows it.

## 2. DNS — advertise one resolver, and only one

Set the DHCP-advertised DNS server to `${DNS_VIP}` when failover is on, and to
`${PI_LAN_IP}` while it is off, which is while `DNS_VIP` and `STANDBY_LAN_IP`
are empty in `.env`. Leave the secondary **empty** either way.

Make the change only once AdGuard answers: `make smoke` passes its DNS lines,
or `dig @${PI_LAN_IP} example.com` returns an address. AdGuard serves no DNS
at all until its setup wizard is done (docs/01-install.md, Post-install), so
every device that renews its lease before then is left with none.

`${DNS_VIP}` is not a machine. keepalived keeps it on the Pi while the Pi's
AdGuard, Unbound and clock pass their probes, and moves it to the standby — a
Pi Zero 2 W at `${STANDBY_LAN_IP}` — when they do not. Clients never learn
which node answered, which is the point of it. docs/07-standby.md has the
mechanism.

This is the setting most often "improved" into breaking the system. Adding
`1.1.1.1`, or the router itself, as a secondary does not add redundancy —
clients pick between advertised resolvers freely, so roughly half of internal
name lookups bypass AdGuard. Those miss the `*.${DOMAIN} → ${PI_LAN_IP}`
rewrite, resolve to the public address instead, and hairpin or fail. The
symptom is the worst kind: services work intermittently, per device, with no
pattern.

Advertising the two nodes' own addresses, or `${STANDBY_LAN_IP}` beside
`${DNS_VIP}`, fails more quietly and just as surely. Both nodes hold the
rewrite, so names keep resolving. But the standby carries deliberately lean
blocklists, sized for 512 MB, so a share of every device's lookups would be
filtered by the smaller set all the time rather than only during a takeover,
and which share depends on each client's resolver selection. And how soon a
client abandons an advertised resolver that has stopped answering is that
client's own timeout, different on every operating system: the failover that
one floating address makes identical for every device becomes per-device
again. `${PI_LAN_IP}` alone still works, and has no failover — when the Pi's
AdGuard stops, so does DNS on every device. With failover off that is the
arrangement, chosen knowingly. With it on, `client-check.sh` fails all of
these.

**Switching an existing LAN over.** A client learns its DNS server when it
renews its lease, so the change reaches each device on its own schedule. At
least one full lease period before the switch, lower the lease time — an hour
is plenty — so that every client is on the short lease when the advertised
server changes. Switch to `${DNS_VIP}`, wait an hour, and put the lease time
back. Until a device renews it keeps `${PI_LAN_IP}`, which still answers, with
no failover.

**Any outbound DNS rule must exempt both nodes**, or the Pi alone while
failover is off. If you ever add an ACL here
that denies 53 and 853 to everything but the LAN's own resolvers — the
enforcement docs/06-segments.md §2.2 discusses, unconfirmed on this unit
(AGENTS.md §7.12) — it must exempt **both `${PI_LAN_IP}` and
`${STANDBY_LAN_IP}`** as sources. Each node's Unbound recurses to the root
servers from its own host address. Exempt only the Pi, and the standby's
recursion dies silently: its keepalived probes are local, so it keeps its
place in the election, and the first anyone hears of it is the whole LAN
getting SERVFAIL during the next takeover. Its daily smoke test is the only
thing that would say so first. Exempting `${DNS_VIP}` does nothing: no query
to an outside resolver is ever sent from it, because keepalived adds it as a
secondary address, which is never chosen as a source.

Verify from a LAN client:

```bash
nslookup traefik.${DOMAIN}      # Server: ${DNS_VIP} (${PI_LAN_IP} with failover off); the answer ${PI_LAN_IP}, not a public address
./scripts/client-check.sh       # one advertised resolver, and with failover on the standby holds the rewrite
```

## 3. Port forwarding — exactly three things

Three things, four rows: 443 is forwarded as both TCP and UDP.

Under the router's NAT / Virtual Server configuration, forward to
`${PI_LAN_IP}`:

| External | Protocol | Internal | For |
|---|---|---|---|
| 80 | TCP | 80 | ACME HTTP fallback and the redirect to HTTPS |
| 443 | TCP | 443 | HTTPS ingress |
| 443 | **UDP** | 443 | HTTP/3 — Traefik publishes `443/udp` and it is easy to miss |
| `${WG_PORT}` | UDP | `${WG_PORT}` | WireGuard |

Nothing else, ever. Certificates use DNS-01, so port 80 is optional; closing it
costs plain-HTTP visitors a redirect and nothing more.

Two router features must stay **off**:

- **UPnP.** It exists to let any LAN device open a port through the boundary
  without being asked. That is the exact opposite of "nothing is public by
  accident", and it silently undoes the enumeration above.
- **DMZ host** (the router's single-address forward-everything setting). It
  shares a name with this project's DMZ and is its opposite: it removes a
  boundary rather than adding one. See docs/02-networking.md.

Also disable remote/WAN management of the router itself, and keep its admin
interface reachable from the LAN only.

## 4. VLAN 20 — the router must switch it, never route it

This is the section that decides whether the DMZ means anything.

```mermaid
flowchart TB
  NET(["Internet"]) --> WAN

  subgraph RTR["TP-Link ER7206"]
    direction TB
    WAN["WAN — routes, NATs, and forwards exactly<br/>80/tcp, 443/tcp, 443/udp, ${WG_PORT}/udp"]
    L3["layer 3 — the LAN's default gateway.<br/>Ordinary LAN traffic leaves through here"]
    SW["layer 2 only for VLAN ${DMZ_VLAN_ID}:<br/>port membership, no IP address, no DHCP scope"]
  end

  LANC(["LAN clients"]) --> L3
  L3 --> WAN
  L3 -->|"only ${DMZ_SUBNET}, and only because of the<br/>static route: ${DMZ_SUBNET} via ${PI_LAN_IP}"| ETH0
  WAN -->|"the four forwarded ports,<br/>which terminate ON the Pi"| ETH0

  subgraph PI["Raspberry Pi 4 — the only layer-3 device on VLAN ${DMZ_VLAN_ID}"]
    direction TB
    ETH0["${LAN_IF} — untagged, ${PI_LAN_IP}"]
    VLIF["${DMZ_IF} — tagged, ${DMZ_PI_IP}<br/>gateway.nft's forward chain runs here"]
  end

  ETH0 --- VLIF
  SW -.->|"tagged frames, switched — never routed"| VLIF
  DMZH(["DMZ hosts — static addresses,<br/>${DMZ_PI_IP} as their gateway"]) --- SW

  SW -.->|"if the router is EVER given an address in<br/>${DMZ_SUBNET} it routes this itself,<br/>and every rule in gateway.nft is bypassed"| L3
```

The division of labour is the whole section: the router **switches** VLAN
`${DMZ_VLAN_ID}` and the Pi **routes** it. Two edges carry the consequences. The
static route is what makes LAN→DMZ work at all — without it, administering a DMZ
host from a LAN machine fails while the same thing from the Pi succeeds, which
reads as a firewall problem and is not one. And the dashed edge back into the
router's layer 3 is the failure this section exists to prevent: it is not an
error state the router reports, it is a working DMZ that has quietly stopped
isolating.

The ER7206 can carry VLAN 20 between the Pi and the Proxmox host, acting as the
managed switch the design requires — but only as a **layer 2** participant. It
must have no IP address in `${DMZ_SUBNET}` and no DHCP server on that VLAN.

| Port | VLAN 1 (LAN) | VLAN `${DMZ_VLAN_ID}` |
|---|---|---|
| to the Pi | untagged | **tagged** |
| to the Proxmox host | untagged | **tagged** |
| to the standby (Pi Zero 2 W) | untagged | **not a member** |
| to a physical DMZ device | — | untagged |
| everything else | untagged | not a member |

The standby is named because it is the one LAN host that will be patched in
next to the Pi, and copying the Pi's port settings is the natural mistake. It
has no VLAN interface and nothing to do with the DMZ. A tagged membership
delivers the DMZ's frames to its adapter and leaves it one `ip link add` away
from joining the segment.

**If the router holds an address in `${DMZ_SUBNET}`, it will route between the
DMZ and the LAN itself, and every rule in `gateway.nft` is bypassed.** The Pi
drops DMZ→LAN; a DMZ host that can use the router as its gateway simply goes
around the Pi. Nothing warns you — the DMZ keeps working, and stops isolating.

So: create VLAN `${DMZ_VLAN_ID}` as port membership only. Do not create a LAN
interface, IP address, or DHCP scope for it. DMZ hosts are statically addressed
with `${DMZ_PI_IP}` as their gateway, which is the Pi.

**This prohibition is specific to VLAN 20.** Creating a *network* — a VLAN ID
with its own subnet, gateway address and DHCP scope — is the ordinary way to
add a segment on this router, and it is what a segment for a television or for
IoT devices would require. Same screen, same fields, opposite requirement: for
those it is mandatory, for VLAN `${DMZ_VLAN_ID}` it silently voids every DMZ
rule in `gateway.nft`. Check which VLAN ID is in the field before saving. The
segmentation questions themselves are worked through in
[06-segments.md](06-segments.md).

Verify from a DMZ host:

```bash
ip route            # default via ${DMZ_PI_IP} — the Pi, not the router
ping -c1 ${ROUTER_IP}   # must fail: the Pi drops DMZ→router
```

Both matter. The first proves the intended path; the second proves there is no
second one.

With only four LAN-capable ports, a separate managed switch is likely anyway.
The same rule applies to it: VLAN 20 tagged where the Pi and Proxmox connect,
and no layer-3 interface for it anywhere except the Pi.

## 5. Static route to the DMZ

The Pi's firewall permits LAN→DMZ, but LAN clients send everything to their
default gateway — the router — which has no idea where `${DMZ_SUBNET}` is
unless told. Add one static route:

| Destination | Next hop | Interface |
|---|---|---|
| `${DMZ_SUBNET}` | `${PI_LAN_IP}` | LAN |

Without it, administering DMZ hosts from a LAN machine fails while the same
thing from the Pi succeeds — which reads as a firewall problem and is not one.

**Do not add a route for `${WG_SUBNET}`.** wg-easy runs in the host namespace
and source-NATs peer traffic to `${PI_LAN_IP}` before it reaches the LAN, so
LAN devices only ever see the Pi. A route for the VPN range is unnecessary, and
adding one invites the assumption that peers arrive un-NATted, which they do
not. See docs/02-networking.md.

## 6. WAN, MTU and latency

- **Connection type** as your ISP requires. On **PPPoE, set the WAN MTU to
  1492**. The Pi clamps MSS in its `forward` chain, but that only covers
  traffic the Pi forwards — DMZ and VPN. Ordinary LAN egress goes LAN → router
  → WAN and never touches the Pi, so its MTU handling is the router's problem
  alone.
- **Bandwidth control**, set to roughly 90–95% of your measured line rate, is
  the crude bufferbloat control this router offers. If "the internet feels
  slow" under load, this changes more than any cache will: it moves the queue
  from the ISP's buffer, where you cannot manage it, to the router's, where you
  can. Measure first — an incorrectly low cap is indistinguishable from a slow
  connection.
- **Attack Defense / DoS protection** is safe to enable and complements
  CrowdSec rather than duplicating it: the router acts on packet rates, the Pi
  on request behaviour.

Destination NAT preserves the source address, so CrowdSec sees real public
addresses and bans them accurately. Do not put anything between the WAN and the
Pi that rewrites source addresses — a proxy or ALG in that path makes every
attacker look like the router, and CrowdSec will eventually ban it.

## 7. Leave the router's VPN alone

The ER7206 terminates IPsec, OpenVPN, L2TP, PPTP and — on current firmware —
WireGuard. This deployment uses none of them. Remote access is wg-easy on the
Pi, and the reason is not preference:

- Peers must keep their `${WG_SUBNET}` addresses. Traefik's `lan-only`
  middleware and CrowdSec's `clientTrustedIPs` are both written against that
  range, and the design goes to some trouble (host networking, `userland-proxy:
  false`) to preserve it end to end.
- A router-terminated tunnel lands traffic directly on the LAN, behind nothing.
  It does not traverse `gateway.nft`, the firewall bouncer, or any Traefik
  chain, so remote access would be governed by a second policy that no part of
  this repository describes or validates.

Two remote-access paths mean two policies and one of them unaudited. Forward
`${WG_PORT}/udp` to the Pi and leave the router's VPN section empty.

## 8. Omada controller mode

Everything above holds if the ER7206 is adopted by an Omada controller; only
the location changes. The two settings worth re-checking after adoption, because
controller defaults differ from standalone ones:

- the DMZ VLAN is created as a network **without** a gateway/subnet assigned to
  the router, and with DHCP disabled;
- the DHCP DNS for the LAN network is still `${DNS_VIP}` alone, or
  `${PI_LAN_IP}` alone with failover off, not "auto" — controllers commonly
  default to advertising the gateway itself;
- the pool still excludes `${PI_LAN_IP}`, `${STANDBY_LAN_IP}` and `${DNS_VIP}`,
  and no ARP defence the controller enables binds `${DNS_VIP}` (§1).

Adopting a router re-pushes its whole configuration. Re-verify §1, §2, §4 and
§5 afterwards rather than assuming the settings survived.

## 9. Checklist

Against a freshly configured router, all of these should hold:

```bash
# From a LAN client
nslookup traefik.${DOMAIN}          # Server: ${DNS_VIP}, or ${PI_LAN_IP} with failover off; -> ${PI_LAN_IP}
dig +short traefik.${DOMAIN} @${STANDBY_LAN_IP}   # with failover on -> ${PI_LAN_IP}: the standby holds the same rewrite
ip route get 10.20.0.11             # -> via ${ROUTER_IP}, which forwards to the Pi
curl -I https://traefik.${DOMAIN}   # -> 200/302, not a router login page

# From a DMZ host
ip route                            # default via ${DMZ_PI_IP}
dig @${PI_LAN_IP} example.com       # -> answers: DNS is the DMZ's one allowed service
curl -sI https://www.${DOMAIN}      # -> answers: Traefik is the other
ping -c1 ${ROUTER_IP}               # -> no reply: DMZ->router is dropped
ping -c1 <any LAN device>           # -> no reply: DMZ->LAN is dropped
nc -vz -w3 ${PI_LAN_IP} 22          # -> times out: dropped, not rejected
nc -vz -w3 ${PI_LAN_IP} 3128        # -> times out: Squid is not offered to the DMZ

# From outside (mobile data) — resolve the NAME, not a remembered address.
# The record going stale is the failure this catches, and a correct port
# forward is not the same thing as a correct record.
dig +short vpn.${DOMAIN} @1.1.1.1     # must equal the current WAN address
nc -vz "$(dig +short vpn.${DOMAIN} @1.1.1.1)" 443     # open
nc -vz -w3 "$(dig +short vpn.${DOMAIN} @1.1.1.1)" 22  # times out — SSH is never forwarded
```

A Cloudflare anycast address in that first answer rather than your own means
the record is proxied, which breaks WireGuard entirely and makes CrowdSec ban
the edge — see docs/01-install.md's post-install DNS step.

The failures are the DMZ working; the two successes prove it is not merely
unplugged. If a failure turns into a success, the router is routing VLAN
`${DMZ_VLAN_ID}` and §4 has not been applied. If the two successes fail, the
problem is the gateway rather than the router — the DMZ's DNS and Traefik
access is granted in the firewall's `forward` chain, because published
container ports are DNAT'd and never reach `input`.

**Pinging the Pi itself from the DMZ is not a test.** The `input` chain accepts
`echo-request` on every interface, above the DMZ rules, so the Pi answers on
any of its addresses — including `${PI_LAN_IP}`. That is deliberate, and it is
not the DMZ leaking: those packets terminate on the Pi rather than crossing it.
What must fail is traffic *through* the Pi to another LAN host, which the
`forward` chain drops. Test with a LAN device, not the gateway.

---

## 10. What else the router holds, and when to re-check it

Three of this deployment's properties depend on §2, §4 and §5. Anything you
attach to the LAN adds settings here that nothing in this repository can render
or validate either — and their failure mode is the same one §4 describes: it
keeps working and stops enforcing.

| Setting | Where | Re-check after |
|---|---|---|
| Address reservations for the Pi, the standby, the TV and any access point | DHCP | a firmware update or an Omada re-adoption |
| The DHCP pool still excludes `${ADMIN_SUBNET}` | DHCP | the same — a re-pushed pool is how a television becomes an administrator |
| The DHCP pool still excludes `${PI_LAN_IP}`, `${STANDBY_LAN_IP}` and `${DNS_VIP}` | DHCP | the same — a lease on `${DNS_VIP}` is an ARP fight with whichever node holds it |
| DHCP pool size | DHCP | bridging an access point — every wireless device now takes a lease from here |
| Advertised DNS, still `${DNS_VIP}` alone, or `${PI_LAN_IP}` alone with failover off | DHCP | any adoption; controllers default to advertising the gateway |
| No reservation or IP-MAC binding for `${DNS_VIP}`, and no ARP defence set to permit matching entries only | DHCP, ARP defence | any adoption, and switching on any ARP or anti-spoofing feature — §1 |
| Both nodes' switch ports trusted, or statically bound, wherever ARP inspection or DHCP snooping runs | the switch | any switch configuration change |
| An access point's uplink port: untagged VLAN 1, **not** a member of VLAN `${DMZ_VLAN_ID}` | port VLAN membership | recabling, and any switch configuration change |
| The standby's port: untagged VLAN 1, **not** a member of VLAN `${DMZ_VLAN_ID}` | port VLAN membership | the same |
| Any outbound DNS ACL exempts `${PI_LAN_IP}`, and `${STANDBY_LAN_IP}` with failover on | ACL | adding or editing one — §2 |
| The NAT / Virtual Server list is still §3's rows and nothing else, UPnP off | NAT | anyone adding a games console — see below |
| Bandwidth Control, if set | §6 | a change of line rate |
| The public A records still point at the current WAN address, DNS-only | the DNS provider, not the router | any WAN address change — nothing in this deployment notices |

**Nothing here is backed up.** `backup.sh` archives Docker volumes, the
Authentik dump and `.env`; it holds nothing router-side. Export the router's
configuration into `${BACKUP_DEST}` by hand after any change, or this checklist
is the only record of what the correct state was.

**The console trap.** A games console on the LAN will report a strict or
moderate NAT type and degrade party chat, and the household fix everyone
reaches for is turning UPnP on — which silently undoes §3's enumeration and is
exactly the kind of decision AGENTS.md §5 exists to record. The alternative is
a scoped static forward for that console, priced against §3's "nothing else,
ever".

Consumer devices — the television, a downstream Wi-Fi router, IoT — are worked
through in [06-segments.md](06-segments.md), including what LAN membership
grants and why a segment is not the first control to reach for.
