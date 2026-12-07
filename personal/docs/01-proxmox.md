# The Proxmox VM

The stack runs in a VM on the Proxmox host, not in a container on it and not
on the host itself. The VM has its own kernel, so its nftables table and its
containers are its own: a mistake in either cannot touch the hypervisor or
the other guests, and the gateway's model ("an ordinary LAN member at
`VM_PERSONAL_HOST` that answers the Pi alone") is literally true of it. It
is a VM of its own, too, rather than more containers on the media or apps
VM: the couple's finances share no kernel with a download client or with
tools the whole household reaches (AGENTS.md section 5).

The host itself is set up in the gateway's docs/08-proxmox.md: installing
it, its address, gateway and resolver, the VLAN-aware bridge and who may
reach its web UI. Everything here is done in that web UI. The few steps that
need a shell on the host use its **Shell** (the node, then Shell).

## 1. Create the VM

Debian 13 (trixie) is what the scripts are written for, and what the
estate runs on every VM: the root's AGENTS.md, section 6, says why.

In the web UI, **Create VM** (top right) asks for these settings tab by tab.
Tick *Advanced* at the foot of the wizard to see every field. On the OS tab,
choose the Debian 13 netinst ISO, which the host downloads for itself (the
gateway's docs/08-proxmox.md, section 10).

| Setting (wizard tab) | Value | Why |
|---|---|---|
| Machine (System) | `q35`, BIOS `OVMF (UEFI)` (EFI Storage `local-lvm`) | nothing is passed through to this VM, so it needs neither. They are the media VM's, and one recipe for every guest on the host leaves one firmware to reason about |
| CPU (CPU) | type `host`, 2 cores | `host` gives the guest the host CPU's own instructions, which costs nothing on one host with nowhere to migrate to, and leaves no image here to find one missing. Two cores: idle, each container was measured under 0.5% of one, and the busy moments (a first start's migrations, the household job's run every fifteen minutes, the nightly backup) are short |
| Memory (Memory) | 3 GiB (3072 MiB), *Ballooning Device* ticked, *Minimum memory* 2 GiB (2048 MiB) | the host is a 16 GB desktop that holds every guest and Proxmox itself, and the media VM's 6 GiB is pinned by its card, so this VM takes no more than it uses: the balloon hands back what it is not using when the host runs short (the gateway's docs/08-proxmox.md, section 10, has the whole budget). Measured, the nine containers idle at 0.9 to 1.1 GiB with no data, Ghostfolio the largest at about 400 MiB and Actual up to 240 MiB (AGENTS.md section 8). The rest of the 3 GiB is for the household job, a Node process of its own each run, the backup's dumps and compression, Debian and Podman, the page cache the three databases read through and data an empty install does not have. The 2 GiB floor keeps the idle stack and the job clear of the balloon. With 32 GB in the host, give it 4 GiB. Inbox Zero, under the profile `inbox`, adds about 0.6 GiB idle, measured on 2026-12-01: its server 491 MiB, its Postgres 55 MiB and its Valkey, bridge and relay 44 MiB between them. It takes more while a model's answers are parsed. With it on, give the VM 4 GiB and a 3 GiB floor where the host's budget allows, or keep 3 GiB with less page cache for the databases |
| OS disk (System, then Disks) | 32 GiB, SCSI controller VirtIO SCSI single, Discard, IO thread and SSD emulation on, on `local-lvm` | the images (5.3 GB with the household job's), `CONFIG_ROOT` (222 MB after a first start) and `BACKUP_DEST`, which keeps fourteen nightly archives of it on this same disk (section 2). The databases want the SSD's latency |
| Network (Network) | VirtIO on `vmbr0`, the LAN bridge, VLAN Tag `1`, *Firewall* ticked | Proxmox filters the VM from outside it once section 6 gives it rules. Until then the tick passes everything. With no tag the VM's port joins every VLAN the bridge carries, the DMZ's included, and Proxmox's firewall checks a tagged frame's source MAC alone (the gateway's docs/08-proxmox.md, section 5) |
| Options (System, then the VM's Options) | Qemu Agent ticked on the System tab. **Start at boot** yes in the VM's Options once it exists | clean shutdowns from the host, the VM's address shown in the web UI, and the couple's apps back after the host restarts |

In Debian's installer, give root a password, kept in your password
manager. SSH refuses root once the OS baseline holds it to keys, so the
password opens the VM's console alone, the way back in should sudo or SSH
ever fail (section 5). Make your own account the first user: it is the
operator. Under *Software selection*, tick *SSH server* and *standard
system utilities* and untick the rest, so that no desktop is installed.

Then, as root on the VM's console:

```bash
apt install qemu-guest-agent sudo git make ca-certificates
usermod -aG sudo <you>            # setup's root steps run through sudo
# a static unit, never enabled: udev starts it at each boot while the
# VM's Qemu Agent option is on
systemctl start qemu-guest-agent
```

Those clone the repository and run `make setup`, whose first step installs
the rest, Podman included (docs/02-install.md, section 1).

Give the VM a fixed address: `VM_PERSONAL_HOST`, `192.168.0.23` in the
examples. The gateway expects it there (its `.env` carries the same value),
and the router reserves it outside its DHCP pool, as the gateway's
docs/08-proxmox.md, section 1, and docs/05-router.md, section 1, set out.
Set it in the VM itself as well, rather than leaving a lease to be renewed:
Proxmox's firewall passes no DHCP (section 6), so a lease would lapse, and
`make smoke` fails one. On Proxmox the virtio NIC is `ens18`. That is
`LAN_IF`. Choose *Configure network manually* in the installer, or write
`/etc/network/interfaces` afterwards:

```text
auto ens18
iface ens18 inet static
    address 192.168.0.23/24
    gateway 192.168.0.1
```

Its resolver (`nameserver` in `/etc/resolv.conf`) is the one the containers
use, `DNS_SERVERS`: the Pi's AdGuard at `192.168.0.2`, or the gateway's
`DNS_VIP` with its failover on. Proxmox's firewall around the VM admits DNS
to those addresses and to no other at home. Reboot to apply both.
`ip addr show ens18` then lists the address without the `dynamic` that marks
a lease.

The kernel may keep IPv6 or be booted without it: no network here carries
IPv6, and Proxmox's firewall passes none. Wallos's nginx listens on `[::]:80`
for both families where the kernel has IPv6, and from 5.10.2 its start
script moves it to IPv4 alone where it has none (`startup.sh` at 5.13.1).
openGym's nginx adds `[::]:8080` beside its IPv4 listen where the kernel
has IPv6, and skips it where it has none. It edits only the rendered
`conf.d/default.conf`, a tmpfs (`web/30-listen-on-ipv6.sh` at 1.4.6).

## 2. Storage

This VM has one disk, the OS disk above, on the host's SSD. Nothing is passed
through to it. The host's two HDDs are not this VM's: one is the media VM's
whole, the other the operator's own (media/docs/01-proxmox.md,
section 2).

`CONFIG_ROOT` (`/srv/personal/config` by default) and `BACKUP_DEST`
(`/srv/backup/personal`) are directories on that disk and need no filesystem
of their own. `host-prep.sh` makes the trees under `CONFIG_ROOT`, each owned
by the account its container writes as. `backup.sh` makes `BACKUP_DEST` at
0700, root's alone, since every archive holds the household's finances.
`validate.sh` refuses either inside the other, or either nested with the
repository: `BACKUP_DEST` under `CONFIG_ROOT` would put every archive into
the next one, and `CONFIG_ROOT` under `BACKUP_DEST` would put the stack's
state among what the backup prunes.

## 3. Backups, and the copy off the VM

Inside the VM, `backup.sh` writes a consistent copy of `CONFIG_ROOT` every
night to `BACKUP_DEST` (docs/05-operations.md, Backups). On the same disk as
what it copies, that archive undoes a mistake made in an app, and gives the
weekly drill something to prove. It does not survive the disk. What does is
the copy off the VM: with `BACKUP_OFFBOX_REMOTE` set, `backup-push.sh`
encrypts each night's archive whole and copies it to an rclone remote, by a
key it proves cannot delete. Whether to set it is a decision,
recorded with its reasons in AGENTS.md section 5. While it is empty,
`make validate`, `host-prep.sh` and `make smoke` each say that every archive
is on the one disk.

`BACKUP_AGE_RECIPIENT` is required either way: an archive holds the budgets,
the portfolio and the address book, and `.env` inside it holds the single
sign-on seed and secrets and the keys that open Ghostfolio's and Inbox
Zero's data, so `.env` goes in only encrypted to it, and `make validate`
fails while it is empty. Make the key away from this VM and keep its private
half there:

```bash
age-keygen -o ~/.age/personal.key     # on your own machine, printing the public key, age1...
```

**The host's weekly dump takes this VM only to the host's own USB disk**,
never to a NAS share (the gateway's docs/08-proxmox.md, section 12). A dump
is the VM's disk unencrypted, the finances and `.env` in the clear, and this
VM's data leaves it encrypted or not at all. On a USB disk of the host's it
is no more exposed than this disk already is to the host's root. Never on
`local`, which is on the SSD it would protect. With a NAS, or no dump, the
rebuild in section 4 is the recovery.

**Keep `.env` where a lost disk cannot take it with it:** in your password
manager. Every archive carries it as well, as `env.age`, which the private
key opens.

## 4. Rebuilding the VM

With a dump of this VM on the host's USB disk (section 3), restore the VM
rather than rebuild it: the gateway's docs/08-proxmox.md, section 12, "After
a lost SSD", then the newest archive over it for the nights since the dump,
fetched and put in place as steps 3 and 4 below do, and restored by step 6.

Without one, after losing the SSD or only this VM's disk, the newest archive
off the VM and this directory are everything the VM needs:

1. Reinstall Proxmox VE on the new SSD (the gateway's docs/08-proxmox.md).
   Skip this after losing the VM alone.
2. Create this VM again (section 1), with its fixed address, and install
   Podman and the operator's access as docs/02-install.md, section 1, says.
   Clone the repository to `/opt/selfhost`, with `personal/` alone checked
   out, as in docs/02-install.md, section 3.
3. On the machine that holds the private key, fetch the newest archive,
   decrypt it, and take `.env` out of it if your own copy is gone. The
   remote lists the archives as `personal-<stamp>.tar.gz.age`, beside the
   push's delete probes, `.personal-delete-probe-<time>`, which an English
   locale's sort would put after them. The filter and a byte order keep the
   newest archive last:

   ```bash
   rclone lsf --files-only --include 'personal-*.tar.gz.age' b2:house-backups/personal | LC_ALL=C sort | tail -n 1
   rclone copyto b2:house-backups/personal/personal-<stamp>.tar.gz.age ./personal-<stamp>.tar.gz.age
   age -d -i ~/.age/personal.key -o personal-<stamp>.tar.gz personal-<stamp>.tar.gz.age
   tar -xzOf personal-<stamp>.tar.gz ./env.age | age -d -i ~/.age/personal.key > personal.env
   scp personal-<stamp>.tar.gz personal.env <you>@192.168.0.23:
   ```

4. On the VM, put both in place:

   ```bash
   sudo install -d -m 0700 /srv/backup/personal
   sudo mv ~/personal-<stamp>.tar.gz /srv/backup/personal/
   mv ~/personal.env /opt/selfhost/personal/.env && chmod 600 /opt/selfhost/personal/.env
   ```

   With `BACKUP_OFFBOX_REMOTE` set in that `.env`, the rclone remote it
   names went with the old disk: `rclone.conf` is root's, lives on the VM
   and is in no archive. Configure it again as root, which the push's timer
   runs as, under the name before the colon in `BACKUP_OFFBOX_REMOTE`, with
   a key that cannot delete (docs/05-operations.md, The copy off the VM):

   ```bash
   sudo rclone config
   ```

5. Prepare the host and load the firewall, without starting the stack on an
   empty tree:

   ```bash
   cd /opt/selfhost/personal
   for s in preflight validate host firewall; do ./scripts/setup.sh --only "$s" || break; done
   ```

6. Restore the archive:
   `make restore ARCHIVE=/srv/backup/personal/personal-<stamp>.tar.gz`. It
   drills the archive first, moves the empty tree aside, unpacks it with the
   owners it recorded, loads each database's dump into a fresh server and
   starts the stack (docs/05-operations.md, Backups).
7. Finish the install against the restored apps:
   `./scripts/setup.sh --from stack`. It builds the household job's image,
   waits for every container, checks the ledger if `HOUSEHOLD_MIRROR` is
   true, installs the timers, which the restore does not, takes a fresh
   archive of the restored tree, and ends with the smoke test, whose
   Proxmox block fails on a new host until step 8. With
   `BACKUP_OFFBOX_REMOTE` set, it fails as well until an archive has gone
   off the VM again, "no archive has been copied off the VM", since the
   `.pushed` marks went with the old disk.
8. Write Proxmox's firewall around the VM again (section 6), since a new
   host has none. With `BACKUP_OFFBOX_REMOTE` set, `make backup-push` sends
   the fresh archive, the first through the remote configured in step 4.
   Then `sudo make smoke`.

This order was not run end to end. Each of its steps was, on its own, but
configuring rclone again in step 4 (AGENTS.md section 7, item 28). A
mistake made in an app, with the disk whole, needs step 6 alone, with the
archive from the night before it.

## 5. The way back in

The VM firewall admits SSH from the Pi and from `ADMIN_SUBNET` only. If that
is wrong, `firewall.sh` reverts it after 120 seconds unless you typed `keep`.
If you did, the Proxmox console (the VM's Console tab) needs no network at all:

```bash
nft delete table inet personal   # the containers' own rules are untouched
```

Then correct `.env` and run `sudo ./scripts/firewall.sh` again.

If Proxmox's firewall shuts SSH out instead, the console still works, and on
the host the VM's **Firewall > Options > Firewall: No** lifts that layer at
once while table inet personal stays in force. Then print and write the file
again, as section 6 says.

## 6. Proxmox's firewall around the VM

table inet personal is written by root on this VM, so whoever takes root here
can rewrite it, and the account's namespace with it. Proxmox can hold a
second firewall at the VM's network device, outside the VM, where nothing
the VM runs reaches. `make proxmox-firewall` prints it from `.env`, exactly
as media/ prints its own:

- **In**: `ADMIN_SUBNET`'s SSH and ping, and the Pi, which carries Traefik,
  Uptime Kuma and its SSH. No other LAN host reaches the VM at all.
- **Out**: `DNS_SERVERS` on 53, the Pi's 443 for Authentik and its 3128 for
  Squid, which refuses every destination at home, and the public IPv4
  internet, listed range by range. Every other address in the house,
  broadcast, multicast and all of IPv6 are dropped.
- **As itself**: only from `VM_PERSONAL_HOST` and the VM's own MAC, and no
  DHCP, since the address is fixed (section 1).

A compromised Wallos or linkding that escaped its container and took root
here would then reach about what a DMZ host reaches: the internet, and the
Pi's DNS, HTTPS and Squid. `validate.sh` walks the file over some 3,900
flows, at every port the stacks publish and every port a rule names, from
and to every address one names, IPv6 included. The rules end in a drop each
way, both policies drop as well, and the internet is listed rather than
granted as "everything but home", so a line Proxmox could not parse, rule or
option, would take reach away, never grant it.

1. **The datacenter firewall is on**: the gateway's docs/08-proxmox.md,
   section 8. Without it the VM's rules do nothing, which step 5 catches.
2. **Print it** on the VM: `make proxmox-firewall`, and read it.
3. **Write it on the host** as `/etc/pve/firewall/<vmid>.fw`, `<vmid>` being
   this VM's ID, in the host's **Shell**:

   ```bash
   cat > /etc/pve/firewall/<vmid>.fw    # paste the file, then Ctrl-D
   ```

   Or, from an admin machine that reaches both over SSH, printed to a file
   there and checked before it is copied. A pipe straight to the host would
   write it an empty file whenever the printing failed, and Proxmox reads a
   VM's file without `enable: 1` as its firewall off:

   ```bash
   ssh <personal-vm> 'cd /opt/selfhost/personal && make -s proxmox-firewall' > <vmid>.fw &&
     grep -qx 'enable: 1' <vmid>.fw && tail -n 1 <vmid>.fw | grep -q '^OUT DROP ' &&
     ssh root@<proxmox> 'cat > /etc/pve/firewall/<vmid>.fw' < <vmid>.fw
   ```

   Then, in the host's Shell, `grep -x 'enable: 1' /etc/pve/firewall/<vmid>.fw`
   must print that line, and `pve-firewall compile >/dev/null` must print
   nothing about `<vmid>.fw`. Proxmox skips a line it cannot parse and names
   it there alone. Its daemon logs nothing of the kind.
4. **Tick the device.** The VM's **Hardware > Network Device (net0) > Edit**:
   **Firewall** ticked and VLAN Tag `1`. Section 1 creates the VM with both.
   If Hardware shows the change pending, in orange, shut the VM down and
   start it from Proxmox. A reboot from inside the VM does not apply it. In
   the host's Shell, `bridge -c vlan show | grep -A1 fwpr<vmid>p0` must then
   list VLAN 1 alone. `2-4094` beneath it is the VM still without its tag.
5. **Prove it** on the VM: `sudo make smoke`. Its Proxmox block must pass:
   `VM_PERSONAL_HOST` is fixed, not a lease, and the Pi's 443 answers while
   the Pi's 80, which the Pi answers every LAN host, does not. No IPv6
   neighbour answers. From a LAN machine outside `ADMIN_SUBNET`, the VM no
   longer answers ping (docs/04-security.md).

Proxmox does not read `.env`. When `VM_PERSONAL_HOST`, `PI_LAN_IP`,
`ADMIN_SUBNET` or `DNS_SERVERS` changes, print and write the file again. What
the VM sends and Proxmox drops is logged in the VM's **Firewall > Log**: a
burst there names what something on the VM tried to reach.
