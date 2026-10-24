# Work-issued devices — a network of their own (proposed)

Laptops and phones issued by an employer are household members' devices that
the household does not manage. Someone else administers them, installs what
they run and decides what they report, and today, on the household
passphrase, they are LAN members with everything that grants. This page
proposes where they belong instead, on Ethernet and on Wi-Fi, and how to
look after them. It is a proposal, written on 2026-10-24 and not built: §11
lists the decisions it needs, and nothing here changes until they are made.

The short answers:

- **They leave the LAN.** A work laptop on `${LAN_SUBNET}` is whitelisted
  from CrowdSec, skips the AppSec WAF, may open a login on the Pi's sshd and
  wg-easy's API, and reaches every port of every DMZ host (§1). Its endpoint
  agent may inventory the household's devices for the employer.
- **Shape.** A fourth network, VLAN 40, routed by the ER7206 like the IoT
  network of [09-iot.md](09-iot.md), but closed in both directions: the
  internet, and nothing at home. Ethernet from an 802.1Q switch put in place
  of the unmanaged one where the work docks are, the wall port feeding it
  made a trunk (§6); Wi-Fi from an access point that bridges it.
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

A work device is the clearest case of 06-segments.md §1's question — *if
this device were hostile, what could it reach?* — because two parties can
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
    ACL["rules, stateful, in order:<br/>1 permit ${ADMIN_SUBNET} to the access point<br/>2 deny the segment every private range<br/>3 deny ${LAN_SUBNET} the segment<br/>4 deny the IoT network the segment"]
  end

  subgraph WORK["192.168.40.0/24, VLAN 40"]
    direction LR
    AP["an access point, 192.168.40.2:<br/>no DHCP, no DNS relay, clients isolated"]
    DESK["work docks on an 802.1Q switch,<br/>untagged VLAN 40, behind a wall port's trunk"]
    LAP(["work laptops and phones"])
  end

  LAN(["${LAN_SUBNET}: the Pi, Proxmox, the household"])
  IOT(["the IoT network, VLAN 30"])
  DMZ(["${DMZ_SUBNET}, behind the Pi"])

  LAP --- AP --- GW40
  LAP --- DESK --- GW40
  GW40 --> ACL
  ACL -->|"everything else: out to the internet"| NET
  ACL -.->|"rule 2: denied"| LAN
  ACL -.->|"rule 2: denied"| IOT
  ACL -.->|"rule 2: denied"| DMZ
  LAN -.->|"rule 3: denied"| GW40
  IOT -.->|"rule 4: denied"| GW40
```

| What | Value | Why |
|---|---|---|
| VLAN ID | 40 | not 1, the LAN; not `${DMZ_VLAN_ID}`, which the router only switches; not 30, the IoT network's |
| Subnet | `192.168.40.0/24` | outside every range in `.env` and the IoT network's. Check that no employer's VPN routes it: a tunnel that claims the device's own network leaves it unable to reach its gateway |
| The router's address in it | `192.168.40.1` | the segment's gateway and DHCP server |
| DHCP pool | `192.168.40.100`–`192.168.40.199` | room below it for fixed addresses |
| The access point | `192.168.40.2`, reserved or static | rule 1's one destination, and the address to administer |
| DNS handed out | `9.9.9.9` and `149.112.112.112`, Quad9 | public, and two of them is right here (§7) |
| IPv6 | off | as everywhere (AGENTS.md §5) |

What the segment can reach, and how many layers stand in the way:

| From the work network to | The router | The Pi or the host | Layers |
|---|---|---|---|
| the internet | permitted | — | none, by design: it is what the devices need |
| the LAN's devices: phones, laptops, the TV, printers | denied, rule 2 | — | **one, the router's** |
| AdGuard, 53 on `${DNS_VIP}` or `${PI_LAN_IP}` | denied | answered: the container-bridge accept admits it (§8) | one |
| the Pi's 22 and 51821 | denied | dropped: `trusted_admin` holds `${LAN_SUBNET}` at most | two |
| the Pi's 80 and 443 | denied | dropped: callers outside `lan_nets` never reach Traefik | two |
| the Pi's 3128 | denied | the handshake completes, and Squid's `allow lan` refuses at layer 7 | one, and a refusal |
| `${PROXMOX_HOST}` | denied | its firewall admits `${ADMIN_SUBNET}` and `${PI_LAN_IP}` alone (08-proxmox.md §8) | two |
| the standby | denied | its firewall answers nothing outside `${LAN_SUBNET}` but the IoT network's DNS | two |
| the DMZ | denied | only `lan_nets` is let into `${DMZ_IF}` | two |
| the IoT network | denied | — | **one** |
| the router's own UI | not covered by the rules in standalone mode (09-iot.md §4.1); rule 5 under a controller | — | one where the firmware limits it, otherwise none |
| another work device on the access point | never sees it: client isolation | — | the access point's |

Into the segment, the LAN is denied (rule 3) and the IoT network (rule 4).
The DMZ's egress is internet-only and wg0's peers reach no private address,
both dropped on the Pi, and nothing on the router forwards into the segment
from outside.

## 3. Why this shape, and not another

| Option | Verdict | Why |
|---|---|---|
| **A network of their own, routed by the ER7206, closed both ways** | **proposed** | the boundary sits on the one device every packet crosses, each device keeps its own address, and nothing at home depends on it or is reached by it. The pattern is the IoT network's, which this repository has worked through and knows how to prove |
| The IoT network | **the interim**, once it is built | the same router rules already keep it from the LAN and the DMZ. The costs: the devices share a segment with appliances, which the IoT access point's client isolation mitigates on Wi-Fi alone; their lookups go through AdGuard and its log; and they lose DNS whenever the Pi and the standby both do |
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
user guide, read rather than seen on this unit; §10 proves what they must
achieve.

### 4.1 Standalone

1. **Network > LAN**, *Add*: name `Work`, VLAN 40, IP address
   `192.168.40.1`, mask `255.255.255.0`, DHCP server on, the pool from §2,
   Primary DNS `9.9.9.9`, Secondary DNS `149.112.112.112`, IPv6 off.
2. **Network > VLAN > VLAN**, edit VLAN 40. A new LAN entry's VLAN joins
   every LAN port in standalone mode (FAQ 4279), so prune it to one member:
   the port feeding the wall port of §6's 802.1Q switch, egress **TAG**,
   which stays in VLAN 1, untagged, with PVID 1. Take it off the Pi's, the
   Proxmox host's and the other wall port's. For a wall port given to work
   alone instead (§6), its router port is the member, egress **UNTAG**, with
   PVID 40 under **Network > VLAN > Port** and out of VLAN 1.
3. **Preferences > IP Group**: entries and groups for `WORK`
   (`192.168.40.0/24`), `WORK_AP` (`192.168.40.2`), `ADMIN`
   (`${ADMIN_SUBNET}`), `LAN` (`${LAN_SUBNET}`), `IOT` (the IoT network,
   once it exists) and `PRIVATE`, which holds three entries:
   `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16`.
4. **Firewall > Access Control**, in this order, the smallest ID winning:

   | ID | Policy | Service | Direction | Source | Destination |
   |---|---|---|---|---|---|
   | 1 | Allow | ALL | ALL | `ADMIN` | `WORK_AP` |
   | 2 | Block | ALL | ALL | `WORK` | `PRIVATE` |
   | 3 | Block | ALL | ALL | `LAN` | `WORK` |
   | 4 | Block | ALL | ALL | `IOT` | `WORK` |

   Each block is one-way and stateful (FAQ 3309): the blocked side cannot
   open a connection, and replies to the other side's still pass. So rule 1
   lets an administrator's machine reach the access point's UI past rule 3,
   and its replies past rule 2. Rule 2 names every private range, not the
   LAN, the DMZ and the IoT network one by one, so a network added later is
   covered without a new rule. Rule 4 belongs to the IoT network's list as
   much as to this one: without it, appliances may open connections to work
   devices, because the IoT network's own rules deny the LAN and the DMZ
   alone. Where the IoT network is not built, leave rule 4 out until it is.

The rules govern what the router routes. Traffic to the router's own
addresses may pass them in standalone mode (09-iot.md §4.1): its UI's own
limit to `${ADMIN_SUBNET}`, where the firmware has one, is the only control.

### 4.2 Under an Omada controller

1. **Settings > Wired Networks > LAN**, *Create New LAN*: name `Work`,
   purpose *Interface*, VLAN 40, gateway `192.168.40.1/24`, DHCP on with the
   pool from §2, DNS Server *Manual* with the two resolvers, IPv6 off. Give it
   one gateway LAN port, the one toward §6's switch. The default LAN stays
   untagged on every gateway port (FAQ 4073), so the work ports hang off a
   switch, never off the gateway itself, and no wall port can be work's
   alone. A controller also needs the switch beside the router that
   05-router.md §4, step 1, asks for VLAN `${DMZ_VLAN_ID}`, holding both wall
   ports, before any of this.
2. **Settings > Profiles > Groups**: IP groups `WORK_AP`, `ADMIN` and
   `PRIVATE`, as in §4.1.
3. **Settings > Network Security > ACL > Gateway ACL**, direction LAN→LAN,
   States Type *Auto*, this order:

   | Order | Policy | Source | Destination |
   |---|---|---|---|
   | 1 | Permit | IP group `ADMIN` | IP group `WORK_AP` |
   | 2 | Deny | network `Work` | IP group `PRIVATE` |
   | 3 | Deny | network LAN | network `Work` |
   | 4 | Deny | network IoT | network `Work` |
   | 5 | Deny | network `Work` | *Gateway Management Page* |

   Rule 5 is the one the standalone router cannot express: TP-Link's FAQ 4074
   denies a network the gateway's own interface addresses with it. It drops
   every packet the segment sends to them, so after adding it confirm that a
   device's lease still renews (§10); remove it if leases start lapsing.
   Leave *Bi-Directional* unticked on each: every rule here is one-way on
   purpose, and States Type *Auto* already admits the replies.

## 5. Wi-Fi: the access point

Two ways to bridge VLAN 40 onto a radio, both on §6's 802.1Q switch:

- **A third access point**, a router in access-point mode like the IoT
  network's, on a switch port that is an access port for VLAN 40: PVID 40,
  untagged, out of VLAN 1. The cheapest, and the pattern already proved.
  Behind a wall port given to work alone, it can hang off that wall port's
  unmanaged switch instead.
- **One access point for every network**, an EAP or anything else meeting
  06-segments.md §3.7's list, with an SSID per VLAN, household, IoT and work,
  on a trunk port. Fewer boxes and better roaming, at the price of a mapping
  that, mis-set, puts a device on the wrong network silently. §10 is what
  catches that, run once per SSID.

| Setting | Value | Why |
|---|---|---|
| Operation mode | access point, bridging | the router routes the segment |
| DHCP server, DNS relay | off | one DHCP server per segment, the ER7206's; a relay hides each device behind one address |
| Its own address | `192.168.40.2/24`, gateway `192.168.40.1` | rule 1's destination |
| SSID | its own name, such as `home-work`; broadcast | not the household's, and not the IoT network's |
| Radios | 5 GHz, with 2.4 GHz under the same name for range | conferencing wants the 5 GHz band's capacity, and work devices handle band steering |
| Security | WPA3-Personal, or WPA2/WPA3 where a device needs WPA2 | current laptops and phones support WPA3; employers' policies usually ask for one of the two |
| Passphrase | long, random, the work network's alone | a device that learns it gains the internet and nothing else |
| Client isolation | on | two work devices, perhaps two employers', have no reason to reach each other |
| WPS, guest network, UPnP, VPN, cloud management | off | as for the IoT access point (09-iot.md §5) |
| Admin account, firmware | a long random password; current firmware | its UI is reachable from inside the segment, where no router rule sees the traffic |

## 6. Ethernet: the work docks

**The cabling** (05-router.md §4). The router's four LAN-capable ports hold
the Pi, the Proxmox host and the two wall ports. Each wall port feeds an
unmanaged switch, one of which feeds a third, and personal and work computers
share them. An unmanaged switch has no VLANs: everything behind it is on the
one network its wall port carries, and the computers' traffic to one another
never reaches the router to be ruled on. So the work docks need one of two
things.

**An 802.1Q switch where the work docks are (proposed)**, in place of that
room's unmanaged switch:

| Port | VLAN 1 | VLAN 40 | PVID |
|---|---|---|---|
| to the wall | untagged | tagged | 1 |
| each work dock | not a member | untagged | 40 |
| each household device | untagged | not a member | 1 |
| the old unmanaged switch, carrying household devices alone | untagged | not a member | 1 |
| any spare | untagged, or disabled | not a member | 1 |

The router port feeding that wall port becomes a trunk to match (§4.1,
step 2): VLAN 1 untagged with PVID 1, VLAN 40 tagged, and never VLAN
`${DMZ_VLAN_ID}`. The other wall port stays VLAN 1 alone. The IoT network's
access point can take a port on the same switch, VLAN 30 untagged with
PVID 30, the uplink then carrying VLAN 30 tagged as well (09-iot.md §6): one
switch for both networks. Eight ports hold the uplink, two docks, two access
points and three household devices. The switch's own address belongs in
VLAN 1, reserved on the router, behind a password of its own, and no work
port reaches it (§10). Where work docks sit behind both wall ports, gather
them behind one, or give each room a switch.

**A wall port for work alone**, at no cost, if every work dock can move
behind one wall port and every household device behind the other. That wall
port's router port becomes VLAN 40 untagged, PVID 40, out of VLAN 1, and its
unmanaged switches carry the work network alone. A household device left
behind it lands on the work network, and the IoT access point still needs an
802.1Q switch behind the other. Standalone mode only: a controller keeps the
LAN on every gateway port (§4.2).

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
`${PI_LAN_IP}` above rule 2, as the IoT network has, and the segment named on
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
| Forget the household network on each work laptop, and rotate the passphrase once the last has moved | a docked laptop still joins any network it remembers (§6); and each one knew it, and so may the employer's device management. A device that knows it can rejoin the LAN with every grant of §1 (AGENTS.md §5, the guest-access row) |
| No household WireGuard peer on a work device | a peer's key is a household credential with no second factor (AGENTS.md §5), on a device whose files the employer can read |
| No household account on a work device: Authentik, Jellyfin, the personal VM's apps | the employer's tools may record the browser, and a session there outlives the visit |
| No work device in `${ADMIN_SUBNET}`, and no household administration from one | the range is the household's administrative reach (05-router.md §1) |
| No scanning tools on a work device: test with a personal laptop on the work network (§10) | `nmap` and `nc` sweeps on a managed laptop raise alerts with the employer's security team |
| Print from a personal device, or over USB | a printer reachable from the segment is a hole in rule 2; one allow rule above it for the printer's address and 631 is the exception, priced in §11 |
| Present with a cable | casting and AirPlay discovery stop at every boundary here, by decision (AGENTS.md §5, the reflector row) |
| A phone that is the household's, with a work profile, stays on the LAN | the profile's apps tunnel to the employer; the device is the household's |
| Employer-supplied network hardware takes its WAN from a `WORK` port | §3: the same rules box it in |
| Record each work device: owner, employer, MAC, how it connects | `make inventory` never sees them, since they use no AdGuard; the router's client list and this record are the only accounts of them |
| Read the employer's remote-working policy before building | some ask for a separate network, a minimum Wi-Fi security, or a full-tunnel VPN; this design meets the usual ones, and the policy may decide §11's questions |

## 10. Prove it

From a **personal** laptop on the work SSID, then on the `WORK` port, with
its other links down. Run nothing of this on a work device (§9).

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
dig +time=3 +tries=1 example.com @${PI_LAN_IP}   # no answer: rule 2 holds 53 too
nc -vz -w3 ${PROXMOX_HOST} 8006
nc -vz -w3 ${DMZ_WEB_HOST} 80
nc -vz -w3 ${STANDBY_LAN_IP} 53               # with failover on
nc -vz -w3 <a LAN laptop> 8080                # while `python3 -m http.server 8080` runs on it
nc -vz -w3 192.168.30.2 80                    # the IoT access point's UI, once that network exists
curl -skI -m5 http://<the 802.1Q switch>/     # its UI, from a work port
curl -skI -m5 https://<the 802.1Q switch>/    #   on whichever scheme it serves
curl -skI -m5 https://${ROUTER_IP}/           # no login page, on either of the router's
curl -skI -m5 https://192.168.40.1/           #   addresses, unless the firmware cannot hold its UI (§4.1)
```

Then the other directions, with `python3 -m http.server 8080` running on the
personal laptop, still on the work network:

```bash
nc -vz -w3 <that laptop's 192.168.40.x> 8080   # from a LAN machine: fails, rule 3
nc -vz -w3 <that laptop's 192.168.40.x> 8080   # from the IoT SSID: fails, rule 4
curl -skI -m5 http://192.168.40.2/            # from a machine in ${ADMIN_SUBNET}: the access point answers, rule 1
```

The listener stands in for a work device, whose own firewall would refuse
the probe and prove nothing about the router. Disable rules 2 to 4 for a
minute and run the failures again to see which still fail on the Pi's own
rules (§2's table), then enable them and run everything once more.

## 11. Decisions for the owner

1. **Where work devices go**: a network of their own (proposed); the IoT
   network as an interim, once it is built; or the LAN, with
   `TRUSTED_ADMIN_NARROW=1` as a mitigation.
2. **Ethernet**: an 802.1Q switch in place of the unmanaged one where the
   work docks are (proposed), which the IoT access point can share; or a
   wall port for work alone, if every work dock can move behind one wall
   port and every household device behind the other (§6).
3. **Wi-Fi**: a third access point (proposed for now), or one VLAN-capable
   access point for every network when the access points are next replaced.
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
   (proposed), which makes `IOT_SUBNET` required for the IoT network's DNS; a
   variable for the work network alone; or nothing beyond the Pi's present
   rules.
8. **Printing**: no exception (proposed), or one allow rule for the
   printer's address on 631 above rule 2.
9. **The household passphrase**: rotated once the work devices have moved
   (proposed).

## 12. Keeping it true

| What must hold | Where | Re-check after |
|---|---|---|
| On the router, VLAN 40 on one port alone: tagged on the one feeding §6's switch, which keeps VLAN 1 untagged with PVID 1, or, for a wall port for work alone, untagged with PVID 40 and out of VLAN 1. On the switch, the docks' and the access point's ports untagged with PVID 40, out of VLAN 1 | the router's VLAN pages, the switch | a firmware update, an Omada re-adoption, recabling, and any new LAN entry |
| The four rules, five under a controller, enabled and in order | the router's access control | a firmware update or a re-adoption |
| The segment's DHCP hands out the public resolvers | the Work network's DHCP | an adoption: controllers default to the gateway |
| IPv6 off on the segment | the Work network | as for the LAN, 05-router.md §10 |
| The access point bridges, with DHCP, relay, WPS and remote management off, and client isolation on | the access point | each firmware update or reset of it: §10's first block |
| The `WORK` labels match the ports | the switch, the docks, and both ends of that wall port's cable | any recabling |
| The household passphrase has changed since the last work device left the LAN | the household access point | once, and again if a work device ever goes back |

Export the router's configuration, encrypted, after the change
(05-router.md §11), and keep the access point's settings beside its password
in the password manager.

## 13. What this does not do

- **Inspect the devices.** What a work device does on the internet is
  between it and its employer, and nothing here sees it: no AdGuard log, no
  Squid, no CrowdSec.
- **Validate the router.** `make validate` cannot see VLAN 40 or its rules;
  §10 is the only proof, and only when re-run.
- **Give the LAN's devices two layers.** As for the IoT network, the
  router's rules are all that stands between a work device and the
  household's phones, laptops and television.
- **Keep a work device off the LAN.** A work laptop given the household
  passphrase, or docked in a household port, is a LAN member again; the
  passphrase rotation and the labels are the controls, and nothing enforces
  either.
- **Protect the employer's data.** The employer's own controls do that; this
  keeps the household out of their way, and them out of the household's.
