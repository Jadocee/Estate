# Work-issued devices: a network of their own (planned)

Laptops and phones issued by an employer are household members' devices that
the household does not manage. Someone else administers them, installs what
they run and decides what they report, and today, on the household
passphrase, they are LAN members with everything that grants. This page
sets out where they belong instead, on Ethernet and on Wi-Fi, and how to
look after them. It was proposed on 2026-10-24. On 2026-10-25 and 26 the
household chose a network of their own, one 802.1Q switch and the access
point, and bought the access point (§11). On 2026-11-23 the switch went in,
an Omada managed switch with both work docks on it (§6). The network itself
is not built yet, and six decisions are still open.

The short answers:

- **They leave the LAN.** A work laptop on `${LAN_SUBNET}` is whitelisted
  from CrowdSec, skips the AppSec WAF, may open a login on the Pi's sshd and
  wg-easy's API, and reaches every port of every DMZ host (§1). Its endpoint
  agent may inventory the household's devices for the employer.
- **Shape.** A fourth network, VLAN 40, routed by the ER7206 like the IoT
  network of [09-iot.md](09-iot.md), but closed in both directions: the
  internet, and nothing at home. Ethernet comes from the Omada managed
  switch the work docks now hang off, its uplink's router port made a trunk
  (§6). Wi-Fi comes from a work SSID on the household's new Omada EAP723,
  beside the household's own (§5).
- **DNS from public resolvers, not AdGuard.** The segment needs no name in
  `${DOMAIN}`, the household keeps no log of an employer's lookups, and work
  goes on while the Pi is stopped, reinstalled or failing (§7).
- **Nothing on the Pi has to change.** The segment never needs it, and the
  Pi's own rules already stop everything sensitive from a source outside the
  LAN. One proposed rule would make that whole (§8).
- **Until it exists**, the IoT network, once built, is a better place for a
  work laptop than the LAN (§3).
- **Then rotate the household passphrase.** Every work device that joined
  the LAN knows it, and a docked laptop whose Wi-Fi still joins the
  household's network is on both at once (§6).

---

## 1. Why not the LAN

A work device is the clearest case of 06-segments.md §1's question (*if
this device were hostile, what could it reach?*), because two parties can
make it hostile: whoever attacks the employer, and the employer's own tools.

**What `${LAN_SUBNET}` grants it**, each from 06-segments.md §1's table:

| Grant | For a work laptop |
|---|---|
| `trusted_admin` | a login prompt on the Pi's sshd and on wg-easy's API, whose account is root in the host's network namespace, while `TRUSTED_ADMIN_NARROW` is off, as it ships |
| `lan_nets` | every port on every DMZ host, and Traefik |
| `lan-only` | every `chain-internal` route, and the sign-in page of every route behind Authentik |
| the CrowdSec whitelist | its detections never ban it |
| `clientTrustedIPs` | the Traefik plugin skips it entirely, the AppSec WAF included |
| Squid's `allow lan` | the forward proxy |

**What it brings with it.** An employer's device runs software whose job is
to see and act on its surroundings:

- **Endpoint detection and response.** Microsoft Defender for Endpoint, for
  one, inventories the unmanaged devices on the network its laptops join:
  passively, from the multicast discovery traffic every network carries,
  and by probing them actively on networks the employer chooses to monitor,
  which can include a home's (Microsoft Learn, *Device discovery*). The
  household's devices, names and vendors then sit in the employer's console.
- **Remote administration.** The employer's IT, and whoever compromises it,
  can run commands on the device at any hour. A device on the LAN puts that
  reach one hop from everything above.
- **A target worth more than the house.** Attackers who want the employer
  aim at its staff's laptops, wherever they are.

**And the other direction.** The employer is owed a device that the
household's own phones, tablets, guests' devices and appliances cannot
reach. Many remote-working policies ask for exactly that, and a laptop on a
flat LAN with a television and a vacuum is the arrangement they ask to
avoid.

**The privacy runs both ways too.** On the LAN, the household's AdGuard logs
every lookup the work device makes, and the work device's agent can catalogue
the household. Apart, neither holds the other's data.

## 2. The design

```mermaid
flowchart TB
  NET(["Internet: the employer's VPN and cloud, and everything else"])

  subgraph RTR["TP-Link ER7206: routes VLAN 1, VLAN 30 and VLAN 40"]
    direction TB
    GW40["VLAN 40 gateway, 192.168.40.1<br/>the segment's DHCP, handing out public resolvers"]
    ACL["rules, stateful, in order:<br/>1 deny the segment every private range<br/>2 deny ${LAN_SUBNET} the segment<br/>3 deny the IoT network the segment"]
  end

  subgraph WORK["192.168.40.0/24, VLAN 40"]
    direction LR
    AP["the EAP723's work SSID, bridged to VLAN 40:<br/>no address in the segment, clients isolated"]
    DESK["the two work docks on the Omada switch,<br/>untagged VLAN 40, behind its uplink's trunk"]
    LAP(["work laptops and phones"])
  end

  LAN(["${LAN_SUBNET}: the Pi, Proxmox, the household"])
  IOT(["the IoT network, VLAN 30"])
  DMZ(["${DMZ_SUBNET}, behind the Pi"])

  LAP --- AP --- GW40
  LAP --- DESK --- GW40
  GW40 --> ACL
  ACL -->|"everything else: out to the internet"| NET
  ACL -.->|"rule 1: denied"| LAN
  ACL -.->|"rule 1: denied"| IOT
  ACL -.->|"rule 1: denied"| DMZ
  LAN -.->|"rule 2: denied"| GW40
  IOT -.->|"rule 3: denied"| GW40
```

| What | Value | Why |
|---|---|---|
| VLAN ID | 40 | not 1, the LAN, nor `${DMZ_VLAN_ID}`, which the router only switches, nor 30, the IoT network's |
| Subnet | `192.168.40.0/24` | outside every range in `.env` and the IoT network's. Check that no employer's VPN routes it: a tunnel that claims the device's own network leaves it unable to reach its gateway |
| The router's address in it | `192.168.40.1` | the segment's gateway and DHCP server |
| DHCP pool | `192.168.40.100`–`192.168.40.199` | room below it for fixed addresses |
| The access point | none: the EAP723 is administered on its address in `${LAN_SUBNET}`, reserved on the router | an access point holds no address in a client VLAN (06-segments.md §3.7), so the segment reaches its UI only through the router, which rule 1 refuses |
| DNS handed out | `9.9.9.9` and `149.112.112.112`, Quad9 | public, and two of them is right here (§7) |
| IPv6 | off | as everywhere (AGENTS.md §5) |

What the segment can reach, and how many layers stand in the way:

| From the work network to | The router | The Pi or the host | Layers |
|---|---|---|---|
| the internet | permitted | not in the path | none, by design: it is what the devices need |
| the LAN's devices: phones, laptops, the TV, printers | denied, rule 1 | not in the path | **one, the router's** |
| AdGuard, 53 on `${DNS_VIP}` or `${PI_LAN_IP}` | denied | answered: the container-bridge accept admits it (§8) | one |
| the Pi's 22 and 51821 | denied | dropped: `trusted_admin` holds `${LAN_SUBNET}` at most | two |
| the Pi's 80 and 443 | denied | dropped: callers outside `lan_nets` never reach Traefik | two |
| the Pi's 3128 | denied | the handshake completes, and Squid's `allow lan` refuses at layer 7 | one, and a refusal |
| `${PROXMOX_HOST}` | denied | its firewall admits `${ADMIN_SUBNET}` and `${PI_LAN_IP}` alone (08-proxmox.md §8) | two |
| the standby | denied | its firewall answers nothing outside `${LAN_SUBNET}` but the IoT network's DNS | two |
| the DMZ | denied | only `lan_nets` is let into `${DMZ_IF}` | two |
| the IoT network | denied | not in the path | **one** |
| the router's own UI | not covered by the rules in standalone mode (09-iot.md §4.1) | not in the path | one where the firmware limits it, otherwise none |
| the EAP723's UI, on its LAN address | denied, rule 1 | refused: its Layer-3 accessibility, off as it ships, answers its own subnet alone (§5) | two |
| another work device on the access point | never sees it: client isolation | not in the path | the access point's |

Into the segment, the LAN is denied (rule 2) and the IoT network (rule 3).
The DMZ's egress is internet-only and wg0's peers reach no private address,
both dropped on the Pi, and nothing on the router forwards into the segment
from outside.

## 3. Why this shape, and not another

| Option | Verdict | Why |
|---|---|---|
| **A network of their own, routed by the ER7206, closed both ways** | **proposed** | the boundary sits on the one device every packet crosses, each device keeps its own address, and nothing at home depends on it or is reached by it. The pattern is the IoT network's, which this repository has worked through and knows how to prove |
| The IoT network | **the interim**, once it is built | the same router rules already keep it from the LAN and the DMZ. The costs: the devices share a segment with appliances, which the IoT access point's client isolation mitigates on Wi-Fi alone. Their lookups go through AdGuard and its log, and they lose DNS whenever the Pi and the standby both do |
| The LAN, with `TRUSTED_ADMIN_NARROW=1` | a mitigation, not a place | narrowing takes sshd and wg-easy's API off the table (AGENTS.md §5, the `trusted_admin` row), and leaves the whitelist, `clientTrustedIPs`, `lan-only`, the DMZ, and the household within reach of the device's agent |
| A guest SSID on the household access point | rejected | as for the IoT network (AGENTS.md §5): where a bridged guest network isolates anything it cannot be shown to here, and a checkbox label is not a boundary |
| A router of its own, its WAN on the LAN | rejected | its WAN address is a LAN member with every grant above, and the NAT filters the direction nobody needed (06-segments.md §3.4) |
| A router of its own, its WAN on VLAN 40 | the fallback for employer-supplied hardware | an employer's teleworker router or access point takes its WAN from this segment and is boxed in by the same rules. The cost is attribution: the router sees one client |
| The device's own firewall alone | not a boundary the household controls | the employer configures it, may change it, and it does nothing for the household's side |

## 4. The router

As in 09-iot.md §4, creating a *network*, a VLAN with its own subnet,
gateway and DHCP scope, is required here and forbidden for VLAN
`${DMZ_VLAN_ID}` on the same screen. Check the VLAN ID before saving. The
labels are those of TP-Link's FAQs 3309, 4025, 4074 and 4279 and the ER7206
user guide, read rather than seen on this unit. §10 proves what they must
achieve.

### 4.1 Standalone

1. **Network > LAN**, *Add*: name `Work`, VLAN 40, IP address
   `192.168.40.1`, mask `255.255.255.0`, DHCP server on, the pool from §2,
   Primary DNS `9.9.9.9`, Secondary DNS `149.112.112.112`, IPv6 off.
2. **Network > VLAN > VLAN**, edit VLAN 40. A new LAN entry's VLAN joins
   every LAN port in standalone mode (FAQ 4279), so prune it to one member:
   the Omada switch's uplink port (§6), egress **TAG**, which stays in VLAN 1,
   untagged, with PVID 1. Take it off the Pi's, the Proxmox host's and the
   main Wi-Fi router's ports, until the EAP723 takes the last (§5).
3. **Preferences > IP Group**: entries and groups for `WORK`
   (`192.168.40.0/24`), `LAN` (`${LAN_SUBNET}`), `IOT` (the IoT network,
   once it exists) and `PRIVATE`, which holds three entries: `10.0.0.0/8`,
   `172.16.0.0/12` and `192.168.0.0/16`.
4. **Firewall > Access Control**, in this order, the smallest ID winning:

   | ID | Policy | Service | Direction | Source | Destination |
   |---|---|---|---|---|---|
   | 1 | Block | ALL | ALL | `WORK` | `PRIVATE` |
   | 2 | Block | ALL | ALL | `LAN` | `WORK` |
   | 3 | Block | ALL | ALL | `IOT` | `WORK` |

   Each block is one-way and stateful (FAQ 3309): the blocked side cannot
   open a connection, and replies to the other side's still pass. Rule 1
   names every private range, not the LAN, the DMZ and the IoT network one
   by one, so a network added later is covered without a new rule, and it
   keeps the segment from the EAP723's UI, which answers on the LAN. Rule 3
   belongs to the IoT network's list as much as to this one: without it,
   appliances may open connections to work devices, because the IoT
   network's own rules deny the LAN and the DMZ alone. Where the IoT network
   is not built, leave rule 3 out until it is.

The rules govern what the router routes. Traffic to the router's own
addresses may pass them in standalone mode (09-iot.md §4.1): its UI's own
limit to `${ADMIN_SUBNET}`, where the firmware has one, is the only control.

### 4.2 Under an Omada controller

Not used: the household decided on 2026-10-25 against an Omada controller.
This stays for a change of mind, which needs the switch beside the router of
05-router.md §4, step 1, first.

1. **Settings > Wired Networks > LAN**, *Create New LAN*: name `Work`,
   purpose *Interface*, VLAN 40, gateway `192.168.40.1/24`, DHCP on with the
   pool from §2, DNS Server *Manual* with the two resolvers, IPv6 off. Give it
   one gateway LAN port, the one toward §6's switch. The default LAN stays
   untagged on every gateway port (FAQ 4073), so the work ports hang off a
   switch, never off the gateway itself.
2. **Settings > Profiles > Groups**: an IP group `PRIVATE`, as in §4.1.
3. **Settings > Network Security > ACL > Gateway ACL**, direction LAN→LAN,
   States Type *Auto*, this order:

   | Order | Policy | Source | Destination |
   |---|---|---|---|
   | 1 | Deny | network `Work` | IP group `PRIVATE` |
   | 2 | Deny | network LAN | network `Work` |
   | 3 | Deny | network IoT | network `Work` |
   | 4 | Deny | network `Work` | *Gateway Management Page* |

   Rule 4 is the one the standalone router cannot express: TP-Link's FAQ 4074
   denies a network the gateway's own interface addresses with it. It drops
   every packet the segment sends to them, so after adding it confirm that a
   device's lease still renews (§10). Remove it if leases start lapsing.
   Leave *Bi-Directional* unticked on each: every rule here is one-way on
   purpose, and States Type *Auto* already admits the replies.

## 5. Wi-Fi: the EAP723

The household bought a TP-Link Omada EAP723 on 2026-10-26 (§11, decision
3). It runs standalone, with no controller, and carries two SSIDs: the
household's, untagged on VLAN 1, and the work network's, on VLAN 40. The
household's moves here from the old household access point, which retires
once the EAP723 is shown to cover the house. The IoT network keeps a radio
of its own, an old TP-Link router (09-iot.md), so no IoT SSID goes on the
EAP723. It takes the main Wi-Fi router's place, a router port of its own
(05-router.md §4), or a port on §6's switch. Either port is a trunk, VLAN 1
untagged and VLAN 40 tagged. A mis-set SSID puts its devices on the wrong
network silently, so §10 is run once per SSID.

It takes 802.3at PoE+, from the switch or an injector, or a 12 V 1.5 A
adapter. Neither comes in the box, and an 802.3af port is not enough.

| Setting | Value | Why |
|---|---|---|
| Mode | standalone. Cloud and remote management off, where offered | no controller, by decision on 2026-10-25. Remote management is a second way in, secured by someone else |
| Its address | in `${LAN_SUBNET}`, reserved on the router, on the untagged VLAN. Management VLAN off | it holds no address in the work segment (06-segments.md §3.7) |
| Layer-3 accessibility | off, as it ships | its UI then answers its own subnet alone, so a client of the work SSID is refused twice: here, and by rule 1 |
| Work SSID | its own name, such as `home-work`, broadcast, on VLAN 40 | not the household's, and not the IoT network's |
| Work SSID's bands | 5 GHz, with 2.4 GHz under the same name for range | conferencing wants the 5 GHz band's capacity, and work devices handle band steering |
| Work SSID's security | WPA3-Personal, or WPA2/WPA3 where a device needs WPA2. A long random passphrase, the work network's alone | a device that learns it gains the internet and nothing else |
| SSID isolation | on for the work SSID | two work devices, perhaps two employers', have no reason to reach each other |
| Household SSID | VLAN off, so untagged on VLAN 1. A new passphrase | moving the household onto it is the rotation §9 and 09-iot.md §11 ask for |
| Guest Network | off on every SSID | Omada's guest mode blocks every private address. The boundary here is the router's rules, not a checkbox |
| Admin account, firmware | a long random password. Current firmware, checked against TP-Link's advisories | its UI holds both networks' settings, and answers every LAN host |

## 6. Ethernet: the work docks

**The cabling** (05-router.md §4). Since 2026-11-23 the router's four
LAN-capable ports hold the Pi, the Proxmox host, the main Wi-Fi router and
the uplink of an Omada managed switch. The switch carries both work docks,
beside PC 1, PC 2, the TV, the IoT network's access point and an unmanaged
gigabit switch with the Steam Machine and the PlayStation 5. Until its VLANs
are set, every port on it is on VLAN 1, and a docked work laptop is a LAN
member with every grant of §1.

**The switch's ports** are set as 09-iot.md §6's table gives them, one
switch for both networks. For the work network, that means:

| Port | VLAN 1 | VLAN 40 | PVID |
|---|---|---|---|
| the uplink, to the router | untagged | tagged | 1 |
| work laptop 1's dock and work laptop 2's dock | not a member | untagged | 40 |
| PC 1, PC 2, the TV and the unmanaged gigabit switch | untagged | not a member | 1 |
| the IoT network's access point | not a member | not a member | 30 |
| any spare | untagged, or disabled | not a member | 1 |

The uplink's router port becomes a trunk to match (§4.1, step 2): VLAN 1
untagged with PVID 1, VLAN 40 tagged, VLAN 30 tagged for the IoT network,
and never VLAN `${DMZ_VLAN_ID}`. The main Wi-Fi router's port stays VLAN 1
alone until the EAP723 takes it (§5). The switch's own address belongs in
VLAN 1, reserved on the router, behind a password of its own, and no work
port reaches it (§10).

**A wall port for work alone** was the no-cost alternative, not chosen
(§11, decision 2): every work dock behind one wall port, every household
device behind the other, and that wall port's router port VLAN 40 alone. It
could not carry the EAP723's household SSID.

**Never send VLAN 40 tagged into an unmanaged switch.** It hands the tagged
frames to every port, so each device behind it can join the work network
with one command, and a work dock plugged into it, untagged, stays on the
LAN.

**Docks follow the port, not the laptop.** A personal laptop in the work
dock lands on the work network, which costs it the household's services and
nothing more. A work laptop in a household port lands on the LAN with every
grant of §1, which is the failure this page exists to prevent. Label the
work ports `WORK`, on the switch and at the docks: the labels are the only
control over that.

**A docked laptop is on every network it knows.** Ethernet puts it on
VLAN 40, and its Wi-Fi still joins any network it remembers. If that is the
household's, the laptop is a LAN member as well, and §1 applies in full.
Forget the household network on each work laptop before it moves, and rotate
the passphrase once all have (§9). On the work SSID, both links are VLAN 40.

## 7. DNS

**Public resolvers, two of them.** On the LAN, 05-router.md §2 insists on
one advertised resolver: clients split their lookups among those they are
given, and only AdGuard holds the `*.${DOMAIN}` rewrite. Neither reason
applies here. A work device needs no name in `${DOMAIN}`, and a second
public resolver is redundancy rather than a bypass. Quad9 refuses names on
its threat lists, which keeps some of what AdGuard's lists would give.

What it buys:

- **Independence.** Work goes on while the Pi is stopped (`make stop`),
  reinstalled, or failing, and while the standby is too.
- **No household log of the employer.** AdGuard's query log would hold every
  name a work device looks up, internal ones included where the employer's
  DNS is not tunnelled.
- **No broken work tools.** A household blocklist that catches an
  employer's telemetry or sign-in endpoint becomes a support ticket the
  household cannot explain.

Most employers' VPNs and security agents take over the device's DNS anyway,
so the choice matters most for a device that is not on its VPN.

**AdGuard instead** would put the segment's lookups in its log and under its
lists. It would need a rule 0 permitting 53 to `${DNS_VIP}` and
`${PI_LAN_IP}` above rule 1, as the IoT network has, and the segment named on
the Pi and the standby as `IOT_SUBNET` is, which neither yet supports for a
second segment. It is not proposed.

## 8. The Pi

**Nothing needs to change.** The segment uses neither AdGuard nor anything
else on the Pi, and §2's table shows what the Pi already stops on its own if
the router's rules are missing: sshd and wg-easy's API, Traefik, the DMZ and
the peers. What it does not stop is AdGuard answering a query and Squid
completing a handshake, through the container-bridge accept for published
ports, as it did for the IoT network before `IOT_SUBNET` (AGENTS.md §5).

**Proposed, as a decision of its own** (§11, decision 7): one rule in
`gateway.nft`'s `forward` chain, straight after `jump iot_forward`:

```
iifname "${LAN_IF}" ip saddr != @lan_nets drop comment "a routed network nothing here names reaches nothing the Pi forwards"
```

Whatever the router routes to the Pi from a network that `.env` does not name
would then reach no published port and no DMZ host. It covers this segment,
any later one, and a router rule lost in a firmware update, without a
variable for each. Its cost is the IoT network's: its DNS, which today needs
no change on the Pi (09-iot.md §7), would need `IOT_SUBNET` set, since
`iot_forward`'s accept is then all that admits it. `make validate` would
walk it as it walks `iot_forward`. Nothing else forwarded arrives on
`${LAN_IF}` from outside the LAN: replies are established, the WireGuard
port terminates on the host, and the router forwards nothing else.

## 9. Looking after the devices

| Practice | Why |
|---|---|
| Work devices join the work network alone, by Wi-Fi or the `WORK` port | every other place is the LAN |
| Forget the household network on each work laptop, and rotate the passphrase once the last has moved | a docked laptop still joins any network it remembers (§6), and each one knew it, and so may the employer's device management. A device that knows it can rejoin the LAN with every grant of §1 (AGENTS.md §5, the guest-access row) |
| No household WireGuard peer on a work device | a peer's key is a household credential with no second factor (AGENTS.md §5), on a device whose files the employer can read |
| No household account on a work device: Authentik, Jellyfin, the personal VM's apps | the employer's tools may record the browser, and a session there outlives the visit |
| No work device in `${ADMIN_SUBNET}`, and no household administration from one | the range is the household's administrative reach (05-router.md §1) |
| No scanning tools on a work device: test with a personal laptop on the work network (§10) | `nmap` and `nc` sweeps on a managed laptop raise alerts with the employer's security team |
| Print from a personal device, or over USB | a printer reachable from the segment is a hole in rule 1. One allow rule above it for the printer's address and 631 is the exception, priced in §11 |
| Present with a cable | casting and AirPlay discovery stop at every boundary here, by decision (AGENTS.md §5, the reflector row) |
| A phone that is the household's, with a work profile, stays on the LAN | the profile's apps tunnel to the employer. The device is the household's |
| Employer-supplied network hardware takes its WAN from a `WORK` port | §3: the same rules box it in |
| Record each work device: owner, employer, MAC, how it connects | `make inventory` never sees them, since they use no AdGuard. The router's client list and this record are the only accounts of them |
| Read the employer's remote-working policy before building | some ask for a separate network, a minimum Wi-Fi security, or a full-tunnel VPN. This design meets the usual ones, and the policy may decide §11's questions |

## 10. Prove it

From a **personal** laptop on the work SSID, then on the `WORK` port, with
its other links down. Run nothing of this on a work device (§9). Run the
first block on the household SSID as well: it must give an address in
`${LAN_SUBNET}`, as the work SSID must one in `192.168.40.0/24`, or an SSID
is mapped to the wrong VLAN.

```bash
ip -4 addr                                    # 192.168.40.x, from the pool
ip route                                      # default via 192.168.40.1
resolvectl dns || cat /etc/resolv.conf       # 9.9.9.9 and 149.112.112.112, nothing at home
curl -so /dev/null -w '%{http_code}\n' https://example.com   # 200: the internet
sudo dhclient -v -r <iface> && sudo dhclient -v <iface>      # a lease is released and taken again: the router answers DHCP
```

Every one of these must fail, over TCP rather than ping (06-segments.md §4):

```bash
for p in 22 53 80 443 3128 51821; do nc -vz -w3 ${PI_LAN_IP} $p; done
dig +time=3 +tries=1 example.com @${PI_LAN_IP}   # no answer: rule 1 holds 53 too
nc -vz -w3 ${PROXMOX_HOST} 8006
nc -vz -w3 ${DMZ_WEB_HOST} 80
nc -vz -w3 ${STANDBY_LAN_IP} 53               # with failover on
nc -vz -w3 <a LAN laptop> 8080                # while `python3 -m http.server 8080` runs on it
nc -vz -w3 192.168.30.2 80                    # the IoT access point's UI, once that network exists
curl -skI -m5 http://<the 802.1Q switch>/     # its UI, from a work port
curl -skI -m5 https://<the 802.1Q switch>/    #   on whichever scheme it serves
curl -skI -m5 https://<the EAP723>/           # its UI, from the work SSID
curl -skI -m5 https://${ROUTER_IP}/           # no login page, on either of the router's
curl -skI -m5 https://192.168.40.1/           #   addresses, unless the firmware cannot hold its UI (§4.1)
```

Then the other directions, with `python3 -m http.server 8080` running on the
personal laptop, still on the work network:

```bash
nc -vz -w3 <that laptop's 192.168.40.x> 8080   # from a LAN machine: fails, rule 2
nc -vz -w3 <that laptop's 192.168.40.x> 8080   # from the IoT SSID: fails, rule 3
curl -skI -m5 https://<the EAP723>/           # from the LAN: its UI answers
```

The listener stands in for a work device, whose own firewall would refuse
the probe and prove nothing about the router. Disable rules 1 to 3 for a
minute and run the failures again to see which still fail on the Pi's own
rules (§2's table), then enable them and run everything once more.

## 11. Decisions for the operator

1. **Where work devices go**: decided on 2026-10-25, a network of their
   own. The alternatives were the IoT network as an interim, and the LAN
   with `TRUSTED_ADMIN_NARROW=1` as a mitigation.
2. **Ethernet**: decided on 2026-10-25, one 802.1Q switch where the work
   docks are, shared with the IoT access point (§6). An Omada managed switch
   went in on 2026-11-23, with both docks on it. Its VLANs are set as §6
   gives them once the network is built.
3. **Wi-Fi**: decided on 2026-10-26, a work SSID on the Omada EAP723,
   beside the household's (§5).
4. **DNS**: public resolvers (proposed), or AdGuard, which needs the Pi and
   the standby to name a second segment first (§7).
5. **Visitors**: whether the work network may also carry visitors' devices.
   It is internet-only with client isolation, so a visitor on it gains
   nothing at home, and §10 can show it: the doubt behind the decision
   against guest access (AGENTS.md §5) was that no guest network here could
   be shown to isolate. That decision is reopened only if the answer is yes.
6. **The LAN's reach into it**: closed both ways (proposed), or open from the
   LAN as the IoT network is. Nothing in the house needs to start a
   connection to a work device.
7. **The Pi's second layer**: the drop of unnamed routed networks in §8
   (proposed), which makes `IOT_SUBNET` required for the IoT network's DNS, or a
   variable for the work network alone, or nothing beyond the Pi's present
   rules.
8. **Printing**: no exception (proposed), or one allow rule for the
   printer's address on 631 above rule 1.
9. **The household passphrase**: rotated once the work devices have moved
   (proposed).

## 12. Keeping it true

| What must hold | Where | Re-check after |
|---|---|---|
| On the router, VLAN 40 tagged on the Omada switch's uplink port, which keeps VLAN 1 untagged with PVID 1, and on the EAP723's port once it takes the main Wi-Fi router's place. On the switch, the docks' ports untagged with PVID 40 and out of VLAN 1 | the router's VLAN pages, the switch | a firmware update, an Omada re-adoption, recabling, and any new LAN entry |
| The three rules enabled and in order | the router's access control | a firmware update |
| The segment's DHCP hands out the public resolvers | the Work network's DHCP | an adoption: controllers default to the gateway |
| IPv6 off on the segment | the Work network | as for the LAN, 05-router.md §10 |
| The EAP723's work SSID on VLAN 40 with SSID isolation on, its household SSID untagged, Guest Network off on both, cloud and remote management off, Layer-3 accessibility off | the EAP723 | each firmware update or reset of it: §10's first block, once per SSID |
| The `WORK` labels match the ports | the switch, the docks, and both ends of the uplink's cable | any recabling |
| The household passphrase has changed since the last work device left the LAN | the EAP723's household SSID | once, and again if a work device ever goes back |

Export the router's configuration, encrypted, after the change
(05-router.md §11), and keep the EAP723's settings beside its password in
the password manager.

## 13. What this does not do

- **Inspect the devices.** What a work device does on the internet is
  between it and its employer, and nothing here sees it: no AdGuard log, no
  Squid, no CrowdSec.
- **Validate the router.** `make validate` cannot see VLAN 40 or its rules.
  §10 is the only proof, and only when re-run.
- **Give the LAN's devices two layers.** As for the IoT network, the
  router's rules are all that stands between a work device and the
  household's phones, laptops and television.
- **Keep a work device off the LAN.** A work laptop given the household
  passphrase, or docked in a household port, is a LAN member again. The
  passphrase rotation and the labels are the controls, and nothing enforces
  either.
- **Protect the employer's data.** The employer's own controls do that. This
  keeps the household out of their way, and them out of the household's.
