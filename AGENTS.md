# AGENTS.md

Briefing for any LLM or engineer picking this project up. Read this before
changing anything. It records not just what exists, but **why**, so that
decisions already argued through are not silently reverted by a later agent
optimising for a different objective.

---

## 1. The goal

A Raspberry Pi 4 acting as the single security boundary for a home network:
all ingress, all egress, DNS, identity, intrusion prevention and VPN. A
separate Proxmox host runs application workloads in VMs; the Pi routes to them
and authenticates on their behalf. A VLAN DMZ isolates anything the internet can
reach.

The design objective is **default-deny at every layer**, with each exception
written down and justified. A change that widens exposure is acceptable; a
change that widens exposure *silently* is not.

### Definition of done

- [x] Traefik ingress with wildcard TLS via DNS-01
- [x] AdGuard + Unbound recursive DNS with split horizon
- [x] Authentik SSO with forward auth across hosts
- [x] CrowdSec IPS + AppSec WAF
- [x] WireGuard remote access reaching the whole LAN
- [x] Squid forward proxy
- [x] Docker socket never exposed directly
- [x] VLAN DMZ with enforced inter-segment policy
- [x] Media stack with commercial-VPN-only egress
- [x] Dozzle log aggregation
- [ ] Firewall bouncer on the host (nftables), see §7
- [ ] Automated restore drill, see §7
- [ ] Log shipping / retention beyond Dozzle's live view, see §7

---

## 2. Architecture

```
Internet
   │  router forwards ONLY 80/tcp, 443/tcp+udp, 51820/udp
   ▼
Raspberry Pi 4 ── eth0    192.168.1.2   LAN
                ├─ eth0.20 10.20.0.1    DMZ (VLAN 20)
                └─ wg0     10.8.0.1     VPN
   │
   ├── Traefik ──► local containers (gw_edge)
   │           ──► Proxmox VMs (file provider)
   │           ──► DMZ hosts (file provider)
   ├── AdGuard ──► Unbound ──► root servers
   ├── Authentik (forward auth for Traefik)
   ├── CrowdSec (agent + LAPI + AppSec)
   ├── Squid (egress proxy)
   ├── Dozzle (logs, via socket proxy)
   └── wg-easy (host netns)
```

| Network | Purpose | Internal |
|---|---|---|
| `gw_edge` | Traefik ↔ routed services | no |
| `gw_dns` | AdGuard ↔ Unbound | no |
| `gw_identity` | Authentik ↔ Postgres/Redis | yes |
| `gw_socket` | Traefik/CrowdSec/Dozzle ↔ socket proxy | yes |
| `gw_security` | Traefik ↔ CrowdSec LAPI + AppSec | no |

---

## 3. Invariants — do not break these

1. **No container gets `/var/run/docker.sock` directly.** Everything goes
   through `docker-socket-proxy` with `POST=0`. If a new service needs Docker
   access, add it to `gw_socket` and set `DOCKER_HOST`.
2. **Every Traefik router has exactly one chain.** No router may be defined
   without a `middlewares:` entry. See §4 for which.
3. **Anything on `chain-public` or `chain-authenticated` must have its backend
   in the DMZ.** A public chain pointing at a LAN host is a hole through the
   segment boundary and defeats the DMZ entirely.
4. **`config/templates/` is rendered; `config/static/` is not.** Adding a
   `${VAR}` to a template *requires* adding it to `substitute()` in
   `scripts/render.sh`. `validate.sh` enforces this — do not disable the check.
5. **Networks and volumes are external**, created by `host-prep.sh`. Never
   convert them to Compose-managed: `include:` merges unpredictably and shared
   state would then be owned by whichever stack started first.
6. **`userland-proxy: false`** in `/etc/docker/daemon.json` on both the Pi and
   the media VM. Without it Docker may rewrite source addresses on published
   ports, which silently breaks `ipAllowList` and CrowdSec attribution.
7. **`.env` is never committed or archived.** It holds the Cloudflare token,
   Postgres password and Authentik secret key.
8. **wg-easy runs `network_mode: host`.** Bridge mode masquerades peer traffic,
   so peers lose their `10.8.0.x` identity and are denied by `lan-only`.

---

## 4. Middleware chains

| Chain | Composition | Use for |
|---|---|---|
| `chain-public` | headers, rate limit, compress, CrowdSec | internet-facing, DMZ backend |
| `chain-authenticated` | above + Authentik forward auth | internet-facing, DMZ backend, browser clients |
| `chain-internal` | headers, `lan-only`, compress | LAN/VPN only |
| `chain-admin` | above + Authentik forward auth | LAN/VPN **and** a session |

`chain-internal` deliberately omits CrowdSec: internal ranges are whitelisted
anyway, and banning yourself out of the recovery tools is a bad failure mode.

**Recovery tools stay on `chain-internal`, not `chain-admin`.** Traefik's
dashboard, AdGuard and wg-easy must remain reachable when Authentik is down —
otherwise a DNS or identity outage prevents you logging in to fix the DNS or
identity outage. Everything else administrative uses `chain-admin`.

---

## 5. Decisions already made — do not silently revert

| Decision | Rationale | What a naive change would break |
|---|---|---|
| CrowdSec bouncer in **`stream`** mode | Caches decisions locally; a LAPI outage degrades to stale data, not blanket 403s | Switching to `live` makes CrowdSec a hard availability dependency for all ingress |
| Traefik depends on CrowdSec with `service_started`, not `service_healthy` | Follows from stream mode | Reintroduces a 30–60 s boot stall and a single point of failure |
| Authentik runs **on the Pi**, not a VM | The gateway must not depend on the thing it is a gateway to | Moving it means Proxmox downtime breaks authentication, including the route used to fix Proxmox |
| Media VM is on the **LAN** with `chain-internal`, reached over WireGuard | DMZ policy drops DMZ→LAN, so a DMZ media VM cannot mount LAN storage | "Fixing" this by allowing SMB/NFS through the DMZ boundary removes most of the DMZ's value |
| **No path-split auth exemptions** for media APIs | Every exempted prefix is trusted to the application and drifts between releases | Reintroducing it creates an unauthenticated surface that grows silently |
| Configuration is **templated** from one `.env` | Traefik static config and Squid cannot interpolate env vars | Hardcoding values scatters the domain and IPs across a dozen files |
| DMZ is a **VLAN sub-interface**, not macvlan | macvlan containers cannot reach the host; the VLAN is switch-enforced | A macvlan "DMZ" is not a security boundary |
| Media stack DNS resolves **through the commercial tunnel** (`DOT: "on"`) | Resolving via AdGuard would leak every tracker hostname from the home address while traffic left via VPN | Pointing it at AdGuard for "consistent filtering" reconstructs exactly what the tunnel hides |
| gluetun outbound scoped to **two `/32`s** | A download client is the most likely to be exploited and least entitled to reach a NAS | Widening to the LAN `/24` gives a compromised client the whole network |
| **Rejected: tunnel brokers** (e.g. Pangolin) | Requires a public VPS to be useful; on the Pi it is a second proxy behind the same port forwards | Adding one back reintroduces a dependency the user explicitly removed |
| Jellyfin **not** publicly exposed | Forward auth breaks non-browser clients; VPN is stronger and simpler | Exposing it via `chain-authenticated` breaks every TV and mobile client |

---

## 6. Conventions

- **Stacks**: one file per concern in `stacks/`, merged by `include:` in
  `compose.yaml`. Relative paths inside them resolve from `stacks/`, hence
  `../config/...`.
- **Naming**: containers `gw-*`, networks and volumes `gw_*`.
- **Pinning**: every image has an explicit tag. Tags reflect knowledge current
  to May 2026 and should be verified against upstream before deployment.
- **Comments**: configuration files carry only comments that convey operator
  intent. No narration of what a line obviously does.
- **Australian English** in all prose.
- **Secrets** come from `.env` only. Never inline a credential in a stack file
  or template.

### Workflow for any change

```bash
make validate          # variables, placeholders, Compose, nftables, template drift
make render            # re-render config after touching a template
make up
make logs
```

Firewall changes go through `scripts/dmz-setup.sh`, which snapshots the ruleset
and **auto-reverts after 120 seconds** unless confirmed. Never apply nftables
changes to this host by any other route; it is remote and headless.

---

## 7. Known gaps and the path to done

1. **Host-level CrowdSec bouncer.** The Traefik plugin only sees HTTP. DNS,
   WireGuard and Squid traffic is unprotected by decisions. Install
   `crowdsec-firewall-bouncer-nftables` on the Pi, publish LAPI on loopback,
   and register with `cscli bouncers add firewall`. Verify the package name for
   the running OS release — this is the one step not pinned by the repo.
2. **Restore drill.** `scripts/backup.sh` is untested against a real restore.
   Write `scripts/restore.sh` and prove `gw_authentik_db` can be rebuilt from a
   dump, since losing it means recreating every provider by hand.
3. **Log retention.** Dozzle is a live view, not storage. If durable logs are
   wanted, ship Traefik's JSON access log somewhere with retention. Note that
   CrowdSec already parses it — do not change its format or path without
   updating `config/static/crowdsec/acquis.yaml`.
4. **`forward` chain hardening.** Already default-drop. The `br-*` wildcard
   accepts are broad; narrowing them to specific bridge names would be stricter
   but must be re-derived whenever a network is added.
5. **IPv6.** Currently disabled end to end (`do-ip6: no` in Unbound, no IPv6
   rules in nftables). If the ISP provides it, the firewall needs an equivalent
   ruleset before enabling — a v4-only policy on a dual-stack host is an open
   door.
6. **Second DNS resolver.** AdGuard is a single point of failure for the whole
   LAN. A secondary on the Proxmox host, with the router advertising both,
   would remove it.

---

## 8. Failure modes worth knowing

| Symptom | Likely cause |
|---|---|
| VPN clients denied by `lan-only` | `userland-proxy` not `false`; peers appear as the bridge gateway |
| Pages load but video stalls over VPN | MSS clamping missing or MTU mismatch; check the `maxseg` rule |
| Traefik route returns 404 after a template edit | `render` not re-run, or the variable is missing from `render.sh` |
| Config contains a literal `${VAR}` | Same cause; `validate.sh` catches this |
| Certificates fail to issue | Cloudflare token scope; needs `Zone:DNS:Edit` + `Zone:Zone:Read` |
| Everything on the VM breaks after adding gluetun | `FIREWALL_OUTBOUND_SUBNETS` missing the addresses it must reach |
| Locked out after a firewall change | Wait 120 s; `dmz-setup.sh` reverts automatically |
| CrowdSec bans a LAN device | Whitelist parser or `clientTrustedIPs` not covering the range |

---

## 9. Deployment targets

- **`/opt/gateway`** on the Raspberry Pi — everything except `vms/`.
- **`vms/media/`** is copied to the Proxmox media VM, not the Pi. It lives in
  this tree so the deployment is versioned as one thing. See its own README.

Physical prerequisite: a **managed switch** carrying VLAN 20 tagged to the Pi
and the Proxmox host. Without it the DMZ is not a boundary — any host can
assign itself a DMZ address. There is no software substitute.
