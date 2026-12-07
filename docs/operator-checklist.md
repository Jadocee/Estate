# What only the operator can do

The scripts set up and check everything they can reach. This page lists what
they cannot: settings outside the repository, values only the operator can
choose or create, and drills that need the hardware. Each item names the page
that gives its steps.

Recheck the network settings after any router firmware update or Omada
re-adoption.

## Outside the repository

| Where | Do | Steps |
|---|---|---|
| Router (ER7206) | Forward only `WG_PORT`/udp to the Pi. Advertise one resolver. Give the router no address in VLAN 20. Route `DMZ_SUBNET` via `PI_LAN_IP`. | gateway/docs/05-router.md §2 to §5 |
| Router | Let its management answer `ADMIN_SUBNET` alone, never `PI_LAN_IP`. Keep `ADMIN_SUBNET` out of the DHCP pool. | gateway/docs/05-router.md §1 and §11 |
| Router | Keep IPv6 off on the LAN: no router advertisements, DHCPv6 or delegated prefix. Block outbound 53 and 853 if the router can, with both resolvers exempt. | gateway/docs/05-router.md §1 and §2 |
| Router and access point | Export both configurations after each change, encrypted, into `BACKUP_DEST/router/`. | gateway/docs/05-router.md §11 |
| Managed switch | Tag VLAN 20 to the Pi and the Proxmox host alone. | gateway/docs/05-router.md §4 |
| Access point | Bridge mode, with DHCP, DNS relay, UPnP and its VPN off. Rotate the passphrase if it is ever shared. | gateway/docs/05-router.md §10 |
| Proxmox host | Set the firewall, the resolvers and a VLAN-aware `vmbr0`. | gateway/docs/08-proxmox.md §5 and §8 |
| Cloudflare | Keep `WG_HOST` DNS-only, never proxied, and give `DOMAIN` no address records. Make a scoped DNS-01 token, and a separate token for DDNS. | gateway/docs/01-install.md, Bring-up |
| healthchecks.io | Make a project whose integrations alert outside the house. Put a read-write API key of it in each host's `HEALTHCHECKS_API_KEY`, where setup makes that host's check, then revoke the key. Or make both checks by hand. | gateway/docs/01-install.md, "Being told when the Pi goes quiet" |
| Off-box storage | Make a key that can write but not delete, turn versioning on, and add a lifecycle rule for incomplete uploads. | gateway/docs/01-install.md, "Copying it off the device" |

## Values in each host's `.env`

| Value | Hosts | Do |
|---|---|---|
| `ADMIN_SSH_KEYS` | every host | Put your public keys here before the host's next host step. The baseline installs them, and writes the SSH policy only once a key is in place. |
| `HOST_REBOOT_TIME` | the Pi | Choose the time. A reboot stops ingress, sign-in and the VPN. Empty, as it ships, an upgrade's reboot waits for a person, and `make smoke` fails after a week. |
| `BACKUP_OFFBOX_REMOTE`, `BACKUP_AGE_RECIPIENT` | the Pi and the three service VMs | Set both, with the scoped key above. Keep the private key off every host. |
| `GHCR_USER`, `GHCR_TOKEN` | every host that runs an image made here | Give a token that can read packages and nothing else. Without it, the host builds its images itself ([registry.md](registry.md)). |
| `AUTHENTIK_BOOTSTRAP_PASSWORD`, `WG_ADMIN_PASSWORD` | the Pi | After setup, run `make authentik-password` and `make wg-easy-totp` from a terminal. Each gives its account a new password, shown once, so neither value opens anything ([secrets.md](secrets.md)). |
| `SSO_SEED` | the media and personal VMs | Copy the Pi's `MEDIA_SSO_SEED` into the media VM's `.env`, and its `PERSONAL_SSO_SEED` into the personal VM's, once each. Each VM derives its sign-in secrets from it, and its setup asks for it on a terminal while `.env` lacks it ([secrets.md](secrets.md)). |
| `CROWDSEC_ENROL_KEY` | the Pi | Give the CrowdSec console's account a second factor, then make the key there. Once the next `make reload` has sent the enrolment, accept the Pi on the console's Security Engines page, unless its Auto-enroll is on. |
| `RENOVATE_TOKEN` | the Renovate VM | Make the token, as renovate/docs/02-install.md gives. Nothing runs without it. |

## On GitHub

- Set the repository variable `ESTATE_DOMAIN`. The Images workflow builds
  Homarr's and BentoPDF's images with it.
- Name CI's jobs as checks that `main` requires. Its ruleset, `protect-main`,
  holds *Require status checks to pass* with no check named, so a pull request
  into `main` can merge with CI failing. Add the checks such a pull request
  reports, `ShellCheck and the estate's checks` and `validate` with each run of
  `.github/workflows/ci.yml`'s matrix, each from GitHub Actions alone, so that
  nothing else can report a pass by that name. The rule's
  *Require branches to be up to date*, already on, then holds each release
  after the first until `dev` has `main`'s last merge, which the pull request's
  *Update branch* adds. An administrator's token still passes the rules
  ([estate audit](estate-audit-2026-12-06.md), finding 5).
- Archive the four repositories the estate came from, once every host has
  moved ([monorepo-migration.md](monorepo-migration.md)).
- File the upstream requests in [upstream.md](upstream.md). Each one, once
  accepted, retires a patch.

## Drills and spares

- **Decrypt an off-box copy** with the private key, where it is kept, and
  restore it into a scratch install. No host can, since no host holds the
  key (gateway/docs/01-install.md, "Copying it off the device").
- **Whole-VM backups.** Provide the storage, a NAS share or a USB disk. Add
  the vzdump job, then run the first restore and record its time
  (gateway/docs/08-proxmox.md §12).
- **A cold spare Pi.** Buy a second Pi of the same model and keep it imaged
  and current. Rehearse the switch once and record the time
  (gateway/docs/01-install.md, "A cold spare").
- **The standby, if wanted.** Build the Zero and run its acceptance drills
  (gateway/docs/07-standby.md §8 and §11).

## Moves a running host may still need

- A host still running from one of the old repositories moves to
  `/opt/selfhost` with [monorepo-migration.md](monorepo-migration.md).
- A host still running Docker's engine moves to Podman with
  [podman.md](podman.md).
- A Renovate VM made with an 8 GiB disk is made again at 16 GiB, or its
  weekly image scan refuses for want of room
  (renovate/docs/01-proxmox.md, section 2).

## Runs only a real host can make

Some changes have run only in the sandbox or against stand-ins. Each
directory's `docs/gaps.md` names them. Run each on its host, then close the
gap with what the run showed.
