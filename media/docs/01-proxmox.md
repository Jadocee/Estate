# The Proxmox VM

The stack runs in a VM on the Proxmox host, not in a container on it and not
on the host itself. The VM has its own kernel, so its nftables table and its
containers are its own: a mistake in either cannot touch the hypervisor or
the other guests, and the gateway's model ("an ordinary LAN member at
`VM_MEDIA_HOST` that answers the Pi alone") is literally true of it.

The host itself is set up in the gateway's docs/08-proxmox.md: installing it,
its address, gateway and resolver, the VLAN-aware bridge, and who may reach
its web UI. Everything here is done in that web UI. The few steps that need a
shell on the host use its **Shell** (the node, then Shell).

## 1. Create the VM

Debian 13 (trixie) is what the scripts are written and tested against,
and what the estate runs on every VM: the root's AGENTS.md, section 6, says
why.

The host this is written for is a desktop PC: an AMD Ryzen 5 2600 (Zen+, 6
cores and 12 threads, AVX2 but no AVX-512, and no integrated graphics), 16 GB
of DDR4, and the GeForce GTX 1070 Ti that section 3 passes to this VM, which
is also the card the host boots on. Its memory sets this VM's, below, and its
lack of integrated graphics sets how the card is handed over (section 3).

In the web UI, **Create VM** (top right) asks for these settings tab by tab.
Tick *Advanced* at the foot of the wizard to see every field. On the OS tab,
choose the Debian 13 netinst ISO, which the host downloads for itself (the
gateway's docs/08-proxmox.md, section 10).

| Setting (wizard tab) | Value | Why |
|---|---|---|
| Machine (System) | `q35`, BIOS `OVMF (UEFI)` (EFI Storage `local-lvm`) | PCIe passthrough, section 3, needs both |
| CPU (CPU) | type `host`, 4 cores | FlareSolverr's Chromium and the transcoders use instructions the default `x86-64-v2-AES` model hides, AVX2 among them. 4 + 2 + 2 for the three LAN VMs, with the DMZ's, fit the host's 12 threads |
| Memory (Memory) | 6 GiB, all of it pinned once the card is passed through (section 3) | below |
| OS disk (System, then Disks) | 64 GiB, SCSI controller VirtIO SCSI single, Discard, IO thread and SSD emulation on, on SSD storage | images (about 15 GB), `CONFIG_ROOT` and Jellyfin's metadata. The databases want low latency |
| Network (Network) | VirtIO on `vmbr0`, the LAN bridge, VLAN Tag `1`, *Firewall* ticked | Proxmox filters the VM from outside it once section 6 gives it rules. Until then the tick passes everything. With no tag the VM's port joins every VLAN the bridge carries, the DMZ's included, and Proxmox's firewall checks a tagged frame's source MAC alone (the gateway's docs/08-proxmox.md, section 5) |
| Options (System, then the VM's Options) | Qemu Agent ticked on the System tab. **Start at boot** in the VM's Options left off until section 3's passthrough is proven (the host back from a reboot with the card on `vfio-pci`, `nvidia-smi` naming it in the VM and `make transcode` passing), then yes | clean shutdowns from the host, and the VM's address shown in the web UI. This VM takes the card the host boots on: started by hand, a passthrough that misbehaves fails one start you are watching, not every boot of a host whose screen is dark |

**Memory.** This VM gets 6 GiB, and once the card is passed through all of
it is pinned for the card's use, so none of it goes back to the host while
the VM idles (section 3). On this host's 16 GB, a little under 16 GiB as
Linux sees it, the guests share:

| Guest | Memory |
|---|---|
| Proxmox itself | about 2 GiB, the minimum Proxmox states for itself, with its root on `ext4` and the guests' disks on LVM-thin, `local-lvm` (the gateway's docs/08-proxmox.md, section 3): not ZFS, whose cache would take memory the guests need |
| this VM | 6 GiB, pinned |
| the personal VM | 3 GiB, ballooning down to 2 GiB (its own docs/01-proxmox.md) |
| the apps VM | 2 GiB, ballooning down to 1 GiB. 3 GiB, down to 2 GiB, with its `convert` profile |
| the Renovate VM | 1.5 GiB, ballooning down to 512 MiB (its own docs/01-proxmox.md) |
| the DMZ's VMs | what remains, about 1 GiB each |

That is 14.5 GiB before the DMZ's VMs, 15.5 with `convert`, and 16.5 or
17.5 with the DMZ's two: ballooning and KSM, which Proxmox runs by itself
(`ksmtuned`), take back what the other guests are not using. The core and the default
profiles should idle well under 6 GiB, since Jellyfin transcodes on the card
rather than in memory. That is reckoned, not yet measured on the VM
(AGENTS.md section 7, item 38). The 8 GiB this VM was given before was an allowance for
Tdarr, Dispatcharr and transcoding on the CPU, which a 16 GB host cannot give
beside the other guests: turn on the `tdarr` or `iptv` profile only once the
host has more memory. The core alone, with no profile on, runs in 4 GiB.
The `logs` profile's agent and its socket proxy took 16 and 18 MiB, measured.

The cheapest change in the whole system is the host's memory. 32 GB of
DDR4, two 16 GB modules or two more 8 GB ones where the board has free slots,
gives this VM its 8 GiB back and the personal VM its 4 GiB, with room to
spare.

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

Give the VM a fixed address: `VM_MEDIA_HOST`, `192.168.0.22` in the examples.
The gateway expects it there (its `.env` carries the same value), and the
router reserves it outside its DHCP pool, as the gateway's docs/08-proxmox.md
section 1 and docs/05-router.md section 1 set out. Set it in the VM itself as
well, rather than leaving a lease to be renewed: Proxmox's firewall passes no
DHCP (section 6), so a lease would lapse, and `make smoke` fails one. On
Proxmox the virtio NIC is `ens18`. That is `LAN_IF`. Choose *Configure network
manually* in the installer, or write `/etc/network/interfaces` afterwards:

```text
auto ens18
iface ens18 inet static
    address 192.168.0.22/24
    gateway 192.168.0.1
```

Its resolver, `nameserver` in `/etc/resolv.conf`, is the one the containers
use, `DNS_SERVERS`: the Pi's AdGuard, `192.168.0.2`, or the gateway's
`DNS_VIP` with its failover on. Proxmox's firewall around the VM admits DNS to
those addresses and to no other at home. Reboot to apply both. `ip addr show
ens18` then lists the address without the `dynamic` that marks a lease.

## 2. Storage for DATA_ROOT

Everything under `DATA_ROOT` must be **one filesystem**. Sonarr and Radarr
import a finished download by hardlinking it into the library, which costs no
space and no time, and `link()` refuses to cross filesystems: across two, every
import silently becomes a full copy. `host-prep.sh` refuses a split tree and
proves a hardlink works before the stack starts.

This host has three disks:

| Disk | Holds | Set up in |
|---|---|---|
| the 250 GB SSD | Proxmox VE, and every VM's OS disk (`local-lvm`) | the gateway's docs/08-proxmox.md |
| one HDD | this VM's library, `DATA_ROOT`, and on a partition of its own the nightly archives, `BACKUP_DEST` | option a, below |
| the other HDD | nothing of this stack's: it is yours, and nothing here touches it | |

The archives sit on the HDD rather than beside `CONFIG_ROOT` on the SSD, so
that either disk's loss is recovered from the other:

- **The SSD:** reinstall, rebuild this VM, and restore its newest archive from
  the HDD (section 4).
- **The HDD:** the library and the archives go. The configuration lives on,
  on the SSD, and Sonarr's and Radarr's databases list everything the library
  held, to search for again.

Three ways to give the VM that filesystem, in order of preference:

**a. Pass a whole disk through.** The simplest and the fastest. The VM owns
the disk outright. The host stops using it. On this host, it is the HDD you
give the library. The other stays yours.

**1. Find the disk, and what it holds.** On the node, **Disks** lists each
disk with its model, serial, size, usage and S.M.A.R.T. health. The disk for
the VM must show no usage by the host: no LVM, no ZFS and no directory storage
on it. Then, in the node's Shell, get its stable name and its contents:

```bash
ls -l /dev/disk/by-id/ | grep -v part   # ata-<model>_<serial> -> ../../sdb
lsblk -f /dev/sdb                       # the name above. FSTYPE and LABEL: empty, or an old library?
```

**2. Pass it to the VM.** The web UI has no field for a whole disk, so this
step is a command, in the same Shell:

```bash
# by-id, never /dev/sdX, which can change at boot
qm set <vmid> --scsi1 /dev/disk/by-id/ata-<model>_<serial>,backup=0
```

`backup=0` keeps the multi-terabyte disk out of the host's weekly dump of
the VM, which copies its OS disk alone (section 4). An HDD has no TRIM, so
`discard=on` buys nothing here. Add it for an SSD.

**3. In the VM, the disk is `/dev/sdb`.** Give it two partitions: 200 GiB for
the nightly archives, and the rest for the library. This erases the disk.

```bash
printf 'label: gpt\nsize=200GiB, name=backup\nname=media\n' | sfdisk /dev/sdb
mkfs.ext4 -L backup /dev/sdb1
mkfs.ext4 -L media /dev/sdb2
```

They are two filesystems on purpose. The \*arrs mount `DATA_ROOT` whole, and
an archive holds every app's keys, so the archives stay outside it. 200 GiB
leaves room for `BACKUP_KEEP`'s fourteen archives as Jellyfin's metadata
grows. `df -h /srv/backup` shows how much is left.

A disk that already holds a library worth keeping, on ext4 or XFS, needs no
formatting. Label its filesystem `media` instead (`e2label`, or
`xfs_admin -L`), give the archives room elsewhere, and rearrange its tree as
docs/05-operations.md describes. On NTFS or exFAT a library cannot serve:
copy it off, format the disk, and copy it back.

**4. Mount both.**

```bash
cat >> /etc/fstab <<'EOF'
LABEL=media  /srv/media/data ext4 defaults,noatime 0 2
LABEL=backup /srv/backup     ext4 defaults,noatime 0 2
EOF
mkdir -p /srv/media/data /srv/backup && mount -a
```

`DATA_ROOT=/srv/media/data` and `BACKUP_DEST=/srv/backup/media`, the
defaults, are then both on the HDD.

The host still sees the physical disk, so it goes on watching its
S.M.A.R.T. health in the same **Disks** list. Its notifications report a
failing disk (the gateway's docs/08-proxmox.md, section 9). Inside the VM the
disk is virtual, and reports no health of its own.

**b. virtiofs**, when the host must keep the filesystem: a ZFS dataset, or a
disk another guest also reads. Proxmox VE 8.4 and later configure it in the
web UI: Datacenter, Directory Mappings, add the host path. Then the VM's
Hardware, Add, Virtiofs, choose the mapping.

```bash
# in the VM, with the mapping's tag
echo 'media /srv/media/data virtiofs defaults,nofail 0 0' >> /etc/fstab
mount /srv/media/data
```

Hardlinks work within one virtiofs share. Keep `torrents/` and `media/` in the
same mapping: two mappings are two filesystems again.

**c. NFS from a NAS.** Not with section 6's firewall, which this VM is meant
to have: Proxmox then refuses the VM every address at home but
`DNS_SERVERS` and the Pi, the NAS's included, and the mount stops working
the moment that file is written. With it, use a or b. Without it, mount the
share on the VM, never inside a container, and export the whole tree as one
share, NFS v4.1 or later with `hard` mounts. The kernel does the mounting, so
no container needs a path to the NAS, and the firewall's rule that
containers never reach the LAN costs nothing. The account's IDs, `PUID` and
`PGID`, must mean the same on the NAS.

## 3. GPU passthrough

Optional. Without a GPU, Jellyfin and Tdarr transcode on the CPU, which is
fine for direct play and one or two software transcodes. With one, add the
matching file to `COMPOSE_FILE` in `.env`, and not before, because a
`devices:` entry for an absent device stops the container starting at all.

First, the host's firmware, in its setup screen as the PC starts (Del or F2
on most boards). The names vary by board and firmware version. These are the
usual ones on an AMD board such as this host's:

- **SVM Mode** on: any VM needs it.
- **IOMMU** set to Enabled, not Auto, under AMD CBS > NBIO Common Options on
  many boards.
- **Above 4G Decoding** on: the card's memory is mapped there.
- **CSM** off, so the host boots by UEFI alone and the card starts through
  its UEFI GOP.
- **Restore on AC Power Loss** set to Power On, so the host comes back after
  a power cut.
- The card in the top x16 slot, the one wired to the CPU, where it normally
  gets an IOMMU group of its own: check it as the NVIDIA steps below do
  before passing it through.

Both vendors need IOMMU on the host first, set in the node's Shell:

```bash
# GRUB: add to GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub
#   iommu=pt          (the IOMMU itself is on by default: on AMD, and on Intel from kernel 6.8)
update-grub
# systemd-boot (ZFS root, Secure Boot off): add the same to /etc/kernel/cmdline, then
proxmox-boot-tool refresh

printf 'vfio\nvfio_iommu_type1\nvfio_pci\n' > /etc/modules-load.d/vfio.conf
update-initramfs -u -k all
reboot
dmesg | grep -e DMAR -e IOMMU -e AMD-Vi   # "IOMMU enabled", and on AMD "AMD-Vi: Interrupt remapping enabled"
```

This host's root is `ext4`, not ZFS, so it boots with GRUB.

### Intel iGPU (Quick Sync)

Pass the whole iGPU to the VM. The host then has no console on it. In the
web UI: the VM's **Hardware > Add > PCI Device**, *Raw Device* `0000:00:02.0`,
and under *Advanced*, **PCI-Express**. The same in the Shell:

```bash
qm set <vmid> --hostpci0 0000:00:02.0,pcie=1
```

In the VM, `ls /dev/dri` should show `renderD128`. The containers carry their
own media drivers. The VM's kernel needs the GPU firmware for low-power
encoding (`apt install firmware-intel-graphics`, from the `non-free-firmware`
component). Then:

```
COMPOSE_FILE=compose.yaml:compose.gpu-intel.yaml
```

Sharing the iGPU between host and guests instead, through SR-IOV virtual
functions on 12th-generation and later parts, needs an out-of-tree kernel
module on both sides. It works, and it is a maintenance commitment every
kernel update renews. Whole-device passthrough has none.

### NVIDIA: the GeForce GTX 1070 Ti

Written for the GTX 1070 Ti, a Pascal (GP104) card. Another NVIDIA card
differs in its PCI IDs, its driver branch and the codecs it does, and the
steps are otherwise the same.

**On the Proxmox host**, in the node's Shell, bind both of the card's
functions, the GPU and its HDMI audio, to `vfio-pci`, so that no host driver
claims either:

```bash
lspci -nn | grep -i nvidia
#   01:00.0 VGA compatible controller [0300]: ... GP104 [GeForce GTX 1070 Ti] [10de:1b82]
#   01:00.1 Audio device [0403]: ... GP104 High Definition Audio Controller [10de:10f0]
ls /sys/bus/pci/devices/0000:01:00.0/iommu_group/devices   # these two, and at most a PCIe bridge
echo 'options vfio-pci ids=10de:1b82,10de:10f0' > /etc/modprobe.d/vfio.conf
echo 'softdep snd_hda_intel pre: vfio-pci' >> /etc/modprobe.d/vfio.conf
printf 'blacklist nouveau\nblacklist nvidia\n' > /etc/modprobe.d/blacklist-gpu.conf
update-initramfs -u -k all && reboot
lspci -nnk -s 01:00 | grep 'in use'                         # vfio-pci, twice
```

The address, `01:00` here, is the board's: on this host's AMD board it may
well be another, and every command here and below takes the one `lspci`
prints at the start of the card's line.

Another device in the card's IOMMU group would have to go to the VM with it:
move the card to another slot rather than pass that device too.

**This host boots on the card.** The Ryzen 5 2600 has no integrated graphics,
so the GTX 1070 Ti is the host's own display as well. The firmware's
framebuffer on it keeps part of the card's memory, and the host's `dmesg` then
shows `BAR 1: can't reserve` when the VM starts, and the card fails in the
VM. So the kernel must leave that framebuffer alone: on this host the line in
`/etc/default/grub` reads, in full,

```
GRUB_CMDLINE_LINUX_DEFAULT="quiet iommu=pt initcall_blacklist=sysfb_init"
```

then `update-grub` and a reboot. From then on the host's screen goes dark as
its kernel starts, and stays dark while the card is `vfio-pci`'s: the host is
reached through its web UI and SSH, from `ADMIN_SUBNET` (the gateway's
docs/08-proxmox.md, section 8). If neither answers, bring the screen back
for one boot by hand. The firmware still drives the card until the kernel
starts, so the GRUB menu shows (Esc as the host starts, if it does not):
press `e` on the first entry, delete `initcall_blacklist=sysfb_init` from the
line that begins `linux`, and press Ctrl-X. That boot has a console and no
working passthrough. Mend what kept the network away, then reboot as normal.
This is why the VM's **Start at boot** stays off until passthrough is proven
(section 1).

Pass the card to the VM with ballooning off. Passthrough pins all of the VM's
memory for the card's DMA, so a balloon could never give any back, and the
host needs the VM's whole memory free to start it. Leave Primary GPU off: the
card transcodes, and the VM keeps its own console. In the web UI:

1. The VM's **Hardware > Memory**: under *Advanced*, untick **Ballooning
   Device**.
2. **Hardware > Add > PCI Device**: *Raw Device* `0000:01:00.0`, the GP104
   [GeForce GTX 1070 Ti], with **All Functions** ticked and **Primary GPU**
   left unticked. Under *Advanced*, tick **PCI-Express**.

The same in the Shell:

```bash
qm set <vmid> --hostpci0 0000:01:00,pcie=1 --balloon 0
```

**In the VM, the driver.** Debian 13 packages NVIDIA's 550 driver, which
supports Pascal. Take it from Debian and from nowhere else. The 580 branch is
the last to support Pascal, and NVIDIA's own CUDA repository for Debian 13
carries only 590 and later: its driver would not know the card, and one has
been reported to leave a GTX 1070 Ti's machine unable to boot. Stay on
trixie's own kernel as well, since DKMS must build the module for every
kernel installed, and the 550 module does not build against the newer
kernels in trixie-backports.

Add `contrib non-free` to the components of the VM's Debian sources
(`Components:` in `/etc/apt/sources.list.d/debian.sources`, or each line of
`/etc/apt/sources.list`), then:

```bash
apt update
apt install linux-headers-amd64
apt install nvidia-kernel-dkms nvidia-driver firmware-misc-nonfree \
  nvidia-smi libcuda1 libnvcuvid1 libnvidia-encode1
```

The last four are what the container toolkit hands Jellyfin: `nvidia-smi`,
CUDA, NVDEC and NVENC. They are named so that each is installed whatever the
driver's package recommends.

With Secure Boot on, which Proxmox's OVMF does when the EFI disk pre-enrols
keys, the kernel refuses a module it cannot verify. DKMS signs the module
with a key of its own, and the firmware must be told to trust that key:

```bash
mokutil --sb-state                          # "SecureBoot enabled": enrol DKMS's key
mokutil --import /var/lib/dkms/mok.pub      # choose a one-time password
reboot                                      # on the VM's console: Enroll MOK, Continue, Yes, the password
```

Then `nvidia-smi` names the card:

```bash
nvidia-smi --query-gpu=name,driver_version --format=csv,noheader
# NVIDIA GeForce GTX 1070 Ti, 550.163.01
```

**In the VM, the NVIDIA Container Toolkit**, from NVIDIA's repository for it.
That repository carries the toolkit and no drivers:

```bash
apt install curl gpg
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
  | gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
  | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
  > /etc/apt/sources.list.d/nvidia-container-toolkit.list
apt update && apt install nvidia-container-toolkit
```

Skip `nvidia-ctk runtime configure`, which is for Docker's engine. Podman
reaches the card through CDI: whenever `COMPOSE_FILE` names
`compose.gpu-nvidia.yaml`, the host step has `nvidia-ctk cdi generate` write
`/etc/cdi/nvidia.yaml`, the card's spec, and Jellyfin's unit names the
device from it, `nvidia.com/gpu=all`. The spec lists the driver's own files,
so after a driver upgrade `make reload` writes it again.

**Jellyfin.** In `.env`:

```
COMPOSE_FILE=compose.yaml:compose.gpu-nvidia.yaml
JELLYFIN_HW_DECODE=h264,hevc,hevc-10bit,mpeg2video,mpeg4,vc1,vp8,vp9,vp9-10bit
JELLYFIN_HW_ENCODE=h264,hevc
```

The two lists are what the GTX 1070 Ti does, and `.env.example` ships them.
Setup's `transcode` step, or `make transcode` later, proves each one on the
card before Jellyfin is told of it. It runs Jellyfin's own FFmpeg inside its
container, as its account, the way Jellyfin 12.4 does. A codec passes only if
its frames reach GPU memory, and HDR10 must be decoded, tone-mapped and
encoded on the card. VC-1 alone is taken on trust, as FFmpeg has no encoder to
make a sample of it, and the step and `make smoke` say so. Any other codec it
cannot make a sample of fails. The step then sets Jellyfin's Dashboard,
Playback, Transcoding page to NVENC with exactly those codecs. It names
anything the card cannot do and sets nothing until the list is corrected,
because Jellyfin fails every stream in a codec it believes the card decodes
when the card cannot. `make smoke` repeats the proof daily, so a kernel or
driver update that takes the card away is reported before a film fails to
play.

| Codec | The GTX 1070 Ti decodes | and encodes |
|---|---|---|
| H.264 | yes | yes |
| HEVC, 8- and 10-bit | yes | yes |
| HEVC range extensions, 4:2:2 and 4:4:4 | no | - |
| VP9, 8- and 10-bit, VP8, MPEG-2 and VC-1 | yes | no |
| MPEG-4 Part 2 (DivX, Xvid) | yes, up to 2048x1024 | no |
| AV1 | no | no |

What the card does not decode, the CPU does, and the card still encodes the
result. On this host that is AV1 above all: this VM's four threads of a Zen+
CPU decode it in software, and a 4K AV1 stream may be more than they decode as
fast as it plays. Direct play, to a client that decodes AV1 itself, needs no
decoding here at all.

The same file gives Tdarr and Dispatcharr the card. Each uses it as its own
settings say: a Tdarr flow that encodes with `hevc_nvenc`, on a node given
GPU workers. A Dispatcharr stream profile whose FFmpeg arguments use
`h264_nvenc`.

| What you see | What it means |
|---|---|
| host `dmesg`: `BAR 1: can't reserve` | the host booted on the card: `initcall_blacklist=sysfb_init`, above |
| `nvidia-smi` in the VM: `couldn't communicate with the NVIDIA driver` | the module is not loaded: `mokutil --sb-state`, then `dkms status` for the running kernel |
| Jellyfin's unit fails: `setting up CDI devices: unresolvable CDI devices nvidia.com/gpu=all` | `/etc/cdi/nvidia.yaml` is missing: `make reload`, whose host step writes it |
| `make transcode`: `nvidia-smi is not in the container` | Jellyfin's unit was rendered without the card: `make up` renders it from `COMPOSE_FILE` again and restarts it |
| `make transcode`: `Cannot load libnvidia-encode.so.1`, or `libnvcuvid.so.1` | the VM lacks that library: `apt install libnvidia-encode1 libnvcuvid1` |
| `make transcode`: `the card refused it` | the card cannot decode that codec: take it out of `JELLYFIN_HW_DECODE` |
| `make transcode`: `NVDEC was not tried on` | FFmpeg could not make that codec's sample, so the card was never asked: run it again, and if it still fails, take the codec out of `JELLYFIN_HW_DECODE` for the CPU to decode |

## 4. Backups, and rebuilding the VM

Inside the VM, `backup.sh` writes a consistent copy of `CONFIG_ROOT` every
night to `BACKUP_DEST`, on the HDD (docs/05-operations.md). That archive and
this directory are everything the VM needs to be rebuilt.

**The host's weekly dump holds this VM's OS disk**, as the gateway's
docs/08-proxmox.md, section 12, sets it up for every LAN VM: to storage off
the SSD, never `local`, which is on it, with the HDD left out by its
`backup=0`. The dump is QEMU's own copy of the running VM, which neither the
card nor the passed-through disk stops, though that disk does stop a Proxmox
snapshot, taken only when every disk can be. The library needs no dump: it
is on the disk that outlives the SSD.

**Keep `.env` where a lost SSD cannot take it with it:** in your password
manager, or set `BACKUP_AGE_RECIPIENT` so that each archive carries it
encrypted (docs/05-operations.md).

**Copy the archives off the host.** The HDD is in the same machine, so the
archives on it outlive a mistake made in an app, not the host. With
`BACKUP_OFFBOX_REMOTE` naming an rclone remote in root's `rclone.conf` and
`BACKUP_AGE_RECIPIENT` set, `schedule.sh` installs
`media-backup-push.timer`, and each night's archive is encrypted to that
recipient and copied off the VM at about 04:15, after the personal VM's
push (`make backup-push` runs it now). `media-offbox-verify.timer` reads
the newest copy back on the 1st and the 15th, every byte, and fails unless
it is the size and SHA-256 that left (`make backup-verify` runs it now).
Give rclone a key that can write, list and read but not delete: the push
writes a probe each run, tries to delete it, and fails if it can, since
root on a compromised VM reads the same `rclone.conf`. The key each
provider needs, as the gateway's docs/01-install.md, "Copying it off the
device", argues permission by permission:

- **Backblaze B2:** an application key restricted to the bucket, with
  `listBuckets`, `listFiles`, `readFiles` and `writeFiles`, and none of
  `deleteFiles`, `writeBuckets` or the file-lock capabilities.
  `writeBuckets` could set a lifecycle rule that deletes on its behalf.
- **S3:** versioning on, and a policy for the VM's user allowing
  `s3:ListBucket` on the bucket, `s3:PutObject`, `s3:GetObject`,
  `s3:GetObjectVersion` and `s3:AbortMultipartUpload` on its objects, and
  `s3:PutObjectAcl` on them only where `s3:x-amz-acl` is
  `bucket-owner-full-control`, the one ACL the push sets, and nothing else:
  in particular not `s3:DeleteObject`, `s3:DeleteObjectVersion`,
  `s3:PutLifecycleConfiguration`, `s3:PutBucketVersioning` or
  `s3:BypassGovernanceRetention`. The gateway's page gives it as JSON, with
  the reason for each.

Each push leaves its probe, `.media-delete-probe-<time>`. Retention is the
provider's, set with another credential as lifecycle rules that expire old
versions and the probes, since the push only ever adds. The read-back
cannot show that a copy decrypts, since the private key is never on the
VM. To prove one restores, fetch it and decrypt it where the key is, then
drill it on the VM, which holds the same archives in the clear:

```bash
rclone copyto <remote>/media-<stamp>.tar.gz.age ./media-<stamp>.tar.gz.age
age -d -i <private-key> -o media-<stamp>.tar.gz media-<stamp>.tar.gz.age
sudo ./scripts/restore.sh --drill ./media-<stamp>.tar.gz
```

**After a lost SSD**, with a dump of this VM on the host's backup storage,
restore the VM rather than rebuild it: the gateway's docs/08-proxmox.md,
section 12, "After a lost SSD", then the newest archive over it, as step 4
below restores it, for the nights since the dump. Without a dump:

1. Reinstall Proxmox VE on the new SSD (the gateway's docs/08-proxmox.md).
2. Create this VM again (section 1) and pass the HDD to it: section 2a,
   steps 1 and 2. **Skip step 3**, which would erase the archives and the
   library. Then mount both (step 4).
3. Install the stack with your `.env` (docs/02-install.md, section 3).
   Expect it to stop at `seeding`, `plugins` or `sso`: your `.env` holds
   keys, Jellyfin's and autobrr's among them, that only the apps you are
   about to restore know. Go on to step 4 from there.
4. Restore the newest archive:
   `make restore ARCHIVE=/srv/backup/media/media-<newest>.tar.gz`. With
   Homarr on, step 3 made a new key for the empty database it found: put
   back the `HOMARR_API_KEY` your saved `.env` holds, or empty it and
   `make dashboard`.
5. Finish the install against the restored apps:
   `./scripts/setup.sh --from seeding`. It runs the steps step 3 did not
   reach, among them `schedule`, which installs the heal, backup, drill and
   smoke timers that the restore does not, and ends with the smoke test.
   Then `sudo make smoke` again after anything it fails on is fixed.

## 5. The way back in

The VM firewall admits SSH from the Pi and from `ADMIN_SUBNET` only. If that
is wrong, `firewall.sh` reverts it after 120 seconds unless you typed `keep`.
If you did, the Proxmox console (the VM's Console tab) needs no network at all:

```bash
nft delete table inet media      # netavark's table is untouched
```

Then correct `.env` and run `sudo ./scripts/firewall.sh` again.

If Proxmox's firewall shuts SSH out instead, the console still works, and on
the host the VM's **Firewall > Options > Firewall: No** lifts that layer at
once while table inet media stays in force. Then print and write the file
again, as section 6 says.

Every console here is the web UI's. The host's own screen is dark once the
card is the VM's (section 3), so the VM's Console tab, in the host's web UI
from `ADMIN_SUBNET`, is the way in. If the host's web UI is out of reach as
well, section 3's GRUB edit gives the host its screen back for one boot.

## 6. Proxmox's firewall around the VM

table inet media is written by root on this VM, so whoever takes root here
can rewrite it, and netavark's with it. Proxmox can hold a second
firewall at the VM's network device, outside the VM, where nothing the VM
runs reaches. `make proxmox-firewall` prints it from `.env`:

- **In**: the Pi, which carries Traefik, Uptime Kuma, Dozzle and its SSH,
  and `ADMIN_SUBNET`'s SSH and ping. No other LAN host reaches the VM at all.
- **Out**: `DNS_SERVERS` on 53, the Pi's 443 for Authentik and its 3128 for
  Squid, which refuses every destination at home, and the public IPv4
  internet, listed range by range. Every other address in the house,
  broadcast, multicast and all of IPv6 are dropped.
- **As itself**: only from `VM_MEDIA_HOST` and the VM's own MAC, and no DHCP,
  since the address is fixed (section 1).

A compromised Jellyfin that escaped its container and took root here would
then reach about what a DMZ host reaches: the internet, and the Pi's DNS,
HTTPS and Squid.
`validate.sh` walks the file over some 3,400 flows, from and to every
address a rule names, each in its own family. The rules end in a drop
each way, both policies drop as well, and the internet is listed rather than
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
   ssh <media-vm> 'cd /opt/selfhost/media && make -s proxmox-firewall' > <vmid>.fw &&
     grep -qx 'enable: 1' <vmid>.fw && tail -n 1 <vmid>.fw | grep -q '^OUT DROP ' &&
     ssh root@<proxmox> 'cat > /etc/pve/firewall/<vmid>.fw' < <vmid>.fw
   ```

   Then, in the host's Shell, `grep -x 'enable: 1' /etc/pve/firewall/<vmid>.fw`
   must print that line, and `pve-firewall compile >/dev/null` must print
   nothing about `<vmid>.fw`. Proxmox skips a line it cannot parse and names
   it there alone. Its daemon logs nothing of the kind.
4. **Tick the device.** The VM's **Hardware > Network Device (net0) > Edit**:
   **Firewall** ticked and VLAN Tag `1`. Section 1 creates the VM with both. A
   VM created before section 1 said so has no tag: set it here. If Hardware
   shows the change pending, in orange, shut the VM down and start it from
   Proxmox. A reboot from inside the VM does not apply it. In the host's
   Shell, `bridge -c vlan show | grep -A1 fwpr<vmid>p0` must then list VLAN 1
   alone. `2-4094` beneath it is the VM still without its tag.
5. **Prove it** on the VM: `sudo make smoke`. Its Proxmox block must pass:
   the Pi's 443 answers, the Pi's 80, which the Pi answers every LAN host,
   does not, and no IPv6 neighbour answers. From a LAN machine outside
   `ADMIN_SUBNET`, the VM no longer answers ping (docs/04-security.md).

Proxmox does not read `.env`. When `VM_MEDIA_HOST`, `PI_LAN_IP`,
`ADMIN_SUBNET` or `DNS_SERVERS` changes, print and write the file again. What
the VM sends and Proxmox drops is logged in the VM's **Firewall > Log**: a
burst there names what something on the VM tried to reach.
