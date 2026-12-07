# The Proxmox VM

Renovate runs in a VM of its own on the Proxmox host, not in a container on
it and not on another guest. The VM has its own kernel, so its nftables
table and its containers are its own, and the token it holds sits beside
nothing else the household runs (docs/decisions.md, "A VM of its own on
the Proxmox host").

The host itself is set up in the gateway's docs/08-proxmox.md: installing
it, its address, the VLAN-aware bridge and who may reach its web UI.
Everything here is done in that web UI, as for the other three VMs, whose
pages this one follows. Where a setting is theirs, the apps VM's
docs/01-proxmox.md gives the longer reason.

## 1. Create the VM

Debian 13 (trixie) is what the scripts are written for, and what the
estate runs on every host
([../../docs/decisions.md](../../docs/decisions.md) says why).

In the web UI, **Create VM** (top right), with *Advanced* ticked at the foot
of the wizard. On the OS tab, the Debian 13 netinst ISO the host downloaded
for itself (the gateway's docs/08-proxmox.md, section 10).

| Setting (wizard tab) | Value | Why |
|---|---|---|
| Machine (System) | `q35`, BIOS `OVMF (UEFI)` (EFI Storage `local-lvm`) | the other VMs', so the host has one kind of guest and one procedure |
| CPU (CPU) | type `host`, 1 core | Renovate waits on GitHub and the registries far more than it computes, and runs a few minutes a week |
| Memory (Memory) | 1.5 GiB (1536 MiB), *Ballooning Device* ticked, *Minimum memory* 512 MiB | lookups of the whole repository peaked at up to 732 MiB in Renovate's container, and Debian and Podman take some 300 MiB more. Idle, it needs a fraction of that, and the balloon gives the rest back when the host runs short. Section 2 |
| OS disk (System, then Disks) | 16 GiB, SCSI controller VirtIO SCSI single, Discard, IO thread and SSD emulation on, on `local-lvm` | Debian, Podman, the two pinned images and Renovate's cache, and for each weekly scan Trivy's databases. Discard hands their blocks back when the scan ends. Section 2 |
| Network (Network) | VirtIO on `vmbr0`, the LAN bridge, VLAN Tag `1`, *Firewall* ticked | as the other VMs: Proxmox filters it from outside once section 5 gives it rules, and an untagged port would join every VLAN the bridge carries |
| Options (System, then the VM's Options) | Qemu Agent ticked on the System tab. **Start at boot** yes in the VM's Options once it exists | clean shutdowns from the host and the VM's address in the web UI. A VM that stays off misses its Monday |

In Debian's installer, give root a password, kept in your password
manager. SSH refuses root once the OS baseline holds it to keys, so the
password opens the VM's console alone, the way back in should sudo or SSH
ever fail (section 4). Make your own account the first user: it is the
operator. Under *Software selection*, tick *SSH server* and *standard
system utilities* and untick the rest, so that no desktop is installed.
Partition with *Guided, use entire disk* and *All files in one
partition*, the installer's default, which section 2's figures assume.

Then, as root on the VM's console:

```bash
apt install qemu-guest-agent sudo git make ca-certificates
usermod -aG sudo <you>            # setup's root steps run through sudo
systemctl start qemu-guest-agent
```

Those clone the repository and run `make setup`, whose first step installs
the rest, Podman included (docs/02-install.md, section 1).

Give the VM a fixed address (`VM_RENOVATE_HOST`, `192.168.0.24` in the
examples) outside the router's DHCP pool. Set it in the VM itself, in
`/etc/network/interfaces` on a netinst install, because section 5's firewall
passes no DHCP. The gateway's `.env` names the same address as
`VM_RENOVATE_HOST`, for its monitor, its dashboard's Updates group and its
firewall. Reserve it on the router too (the gateway's docs/05-router.md,
section 1), so that nothing else is given it. On Proxmox the virtio NIC is
`ens18`. That is `LAN_IF`.

## 2. Memory and disk

What was measured, on a test host (docs/records.md): Renovate's lookups of
the whole repository peaked at up to 732 MiB in its container, and its image
takes 1.30 GB under Podman. A run that clones the repository, makes branches
and runs `tools/estate.py` after each move has not been measured, and may
need more (section 7, item 2). Read the first one's peak where it shows
whole: the VM's **Summary** in the web UI, its memory graph over the hour of
the run. Renovate runs in a cgroup of the account's own session, not the
unit's, so the unit's own count of its memory leaves the run out.

This VM's 1.5 GiB passes the host's 16 GB by more than the other guests'
maxima already did, and ballooning carries it (the gateway's
docs/08-proxmox.md, section 10, has the whole budget): it holds 512 MiB when
the host is short, and its run is at 04:47 on a Monday, when the household
is asleep and the other guests idle. The scan an hour later took 511 MiB at
most for one image.

The disk is 16 GiB for the weekly scan. Its databases peak at 3.5 GiB, and
it starts only with 4.5 GiB to spare under `HEALTH_DISK_PCT`, 85% by
default. Debian's default partitioning gives root about 14.3 GiB of 16, so
a scan may start with up to about 6.7 GiB already used, where the VM holds
some 5 GB. Of 12 GiB, root would get about 10.6 GiB, too little
(docs/records.md and docs/decisions.md). `make smoke` checks the room daily.

The disk is thin on `local-lvm`, like every guest's: what it takes from the
pool is what it writes. That is some 5 GB, and 3.5 GiB more while a scan
runs, which fstrim hands back when it ends.

**A VM made with 8 GiB** fails the room check, and every scan with it.
Debian's default partitioning put swap after root, so root cannot simply
grow. Make it again at 16 GiB as section 3 says, since nothing on it needs
keeping. Its new host key goes into the Pi's `RENOVATE_HOST_KEY`
(docs/02-install.md, section 5).

## 3. Nothing to back up, and rebuilding the VM

Nothing here needs keeping (docs/decisions.md): the repository is on
GitHub, Renovate's cache is rebuilt by its next run, and the token is
re-issued in GitHub. The scan's record of what it has reported starts again
with the next scan, which reports nothing. `.env` holds the addresses and
the token. Keep it in your password manager as every host's is kept, and
never copy it off the VM anywhere else.

**After a lost VM**: create it again (section 1), install it with that
`.env` (docs/02-install.md) and start a run with `make run`. A token that
may have been on a disk that left the house is revoked in GitHub and made
again first.

## 4. The way back in

The VM firewall admits SSH from the Pi and from `ADMIN_SUBNET` only. If that
is wrong, `firewall.sh` reverts it after 120 seconds unless you typed `keep`.
If you did, the Proxmox console (the VM's Console tab) needs no network at
all:

```bash
nft delete table inet renovate      # netavark's rules, in the account's namespace, are untouched
```

Then correct `.env` and run `sudo ./scripts/firewall.sh` again.

If Proxmox's firewall shuts SSH out instead, the console still works. On the
host, the VM's **Firewall > Options > Firewall: No** lifts that layer at
once while `table inet renovate` stays in force. Then print and write the
file again, as section 5 says.

## 5. Proxmox's firewall around the VM

`table inet renovate` is written by root on this VM, so whoever takes root
here can rewrite it, and the account's namespace with it. Proxmox holds a
second firewall at the VM's network device, outside the VM.
`make proxmox-firewall` prints it from `.env`:

- **In**: SSH from the Pi and from `ADMIN_SUBNET`, and the admin range's
  ping. Nothing here answers the Pi's Traefik or its Uptime Kuma, so the Pi
  is let in for SSH alone.
- **Out**: `DNS_SERVERS` on 53, the Pi's 443 and its 3128 for Squid, and
  the public IPv4 internet, listed range by range. Every other address in
  the house, broadcast, multicast and all of IPv6 are dropped. The Pi's 443
  is the control `make smoke` opens beside its canary, the Pi's 80.
- **As itself**: only from `VM_RENOVATE_HOST` and the VM's own MAC, and no
  DHCP, since the address is fixed (section 1).

It is the other VMs' file with this VM's values, so the host's view of each
is the same. To install it, on the host's **Shell**, with `<vmid>` this VM's
ID:

```bash
nano /etc/pve/firewall/<vmid>.fw    # paste what make proxmox-firewall printed
```

Then tick **Firewall** on the VM's network device if it is not, and run
`sudo make smoke` on the VM: it fails while the VM can still open the Pi's
80.
