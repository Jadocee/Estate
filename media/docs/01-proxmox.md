# The Proxmox VM

The stack runs in a VM on the Proxmox host, not in a container on it and not
on the host itself. The VM has its own kernel, so its nftables table and its
Docker daemon are its own: a mistake in either cannot touch the hypervisor or
the other guests, and the gateway's model - "an ordinary LAN member at
`VM_MEDIA_HOST` that answers the Pi alone" - is literally true of it.

The host itself is set up in the gateway's docs/08-proxmox.md: installing it,
its address, gateway and resolver, the VLAN-aware bridge, and who may reach
its web UI. Everything here is done in that web UI. The few steps that need a
shell on the host use its **Shell** (the node, then Shell).

## 1. Create the VM

Debian 13 (trixie) is what the scripts are written and tested against.

In the web UI, **Create VM** (top right) asks for these settings tab by tab;
tick *Advanced* at the foot of the wizard to see every field. On the OS tab,
choose the Debian 13 netinst ISO, which the host downloads for itself (the
gateway's docs/08-proxmox.md, section 10).

| Setting (wizard tab) | Value | Why |
|---|---|---|
| Machine (System) | `q35`, BIOS `OVMF (UEFI)` | PCIe passthrough, section 3, needs both |
| CPU (CPU) | type `host`, 4 cores | FlareSolverr's Chromium and the transcoders use instructions the default `x86-64-v2-AES` model hides |
| Memory (Memory) | 8 GiB; 4 GiB for the core alone | Jellyfin transcoding, Chromium, Tdarr and Dispatcharr's Postgres are the large consumers |
| OS disk (System, then Disks) | 64 GiB, SCSI controller VirtIO SCSI single, Discard, IO thread and SSD emulation on, on SSD storage | images (about 15 GB), `CONFIG_ROOT` and Jellyfin's metadata; the databases want low latency |
| Network (Network) | VirtIO on `vmbr0`, the LAN bridge, no VLAN tag, *Firewall* unticked | the VM filters for itself; two firewalls on one path is two places to look |
| Options (System, then the VM's Options) | Qemu Agent ticked on the System tab; **Start at boot** yes in the VM's Options once it exists | clean shutdowns, and consistent backups (section 4) |

Then, in the VM:

```bash
apt install qemu-guest-agent nftables python3 curl sudo
systemctl enable --now qemu-guest-agent
```

Give the VM a fixed address - `VM_MEDIA_HOST`, `192.168.0.22` in the examples.
The gateway expects it there (its `.env` carries the same value), and the
router reserves it outside its DHCP pool, as the gateway's docs/08-proxmox.md
section 1 and docs/05-router.md section 1 set out. On Proxmox the virtio NIC
is `ens18`; that is `LAN_IF`.

## 2. Storage for DATA_ROOT

Everything under `DATA_ROOT` must be **one filesystem**. Sonarr and Radarr
import a finished download by hardlinking it into the library, which costs no
space and no time, and `link()` refuses to cross filesystems: across two, every
import silently becomes a full copy. `host-prep.sh` refuses a split tree and
proves a hardlink works before the stack starts.

This host has three disks, and each has one job:

| Disk | Holds | Set up in |
|---|---|---|
| the 250 GB SSD | Proxmox VE, and every VM's OS disk (`local-lvm`) | the gateway's docs/08-proxmox.md |
| the larger HDD | `DATA_ROOT`: `torrents/`, `media/` and `transcode/`, passed whole to this VM | option a, below |
| the other HDD | the host's `backup` storage: Proxmox's VM backups, and the disk `BACKUP_DEST` lives on | section 4 |

Losing any one disk then costs one thing:

- **The SSD:** restored from the second HDD.
- **The second HDD:** only the backup history.
- **The library's HDD:** the library itself, which has no copy. It is also
  the one thing that can be fetched again: Sonarr's and Radarr's databases,
  backed up on the second HDD, list everything it held.

Three ways to give the VM that filesystem, in order of preference:

**a. Pass a whole disk through.** The simplest and the fastest. The VM owns
the disk outright; the host stops using it. On this host, it is the larger
HDD.

**1. Find the disk, and what it holds.** On the node, **Disks** lists each
disk with its model, serial, size, usage and S.M.A.R.T. health. The disk for
the VM must show no usage by the host: no LVM, no ZFS and no directory storage
on it. Then, in the node's Shell, get its stable name and its contents:

```bash
ls -l /dev/disk/by-id/ | grep -v part   # ata-<model>_<serial> -> ../../sdb
lsblk -f /dev/sdb                       # the name above; FSTYPE and LABEL: empty, or an old library?
```

**2. Pass it to the VM.** The web UI has no field for a whole disk, so this
step is a command, in the same Shell:

```bash
# by-id, never /dev/sdX, which can change at boot
qm set <vmid> --scsi1 /dev/disk/by-id/ata-<model>_<serial>,backup=0
```

`backup=0` keeps a multi-terabyte library out of Proxmox's VM backups
(section 4). An HDD has no TRIM, so `discard=on` buys nothing here; add it
for an SSD.

**3. In the VM, the disk is `/dev/sdb`.** What comes next depends on what
`lsblk -f` showed.

- **Empty, or holding nothing you want:** make the filesystem. This erases
  the disk.

  ```bash
  mkfs.ext4 -L media /dev/sdb
  ```

- **The old library**, such as the old stack's `/mnt/hdd1`: **do not format
  it**.
  - **If it is ext4 or XFS**, which keep hardlinks and Linux ownership, use
    its filesystem as it is. Label it, so that the mount below finds it:
    `e2label /dev/sdb1 media`, or `xfs_admin -L media /dev/sdb1`, naming the
    partition `lsblk -f` showed in the VM (`/dev/sdb1` as a rule). Then
    rearrange its tree as docs/05-operations.md describes.
  - **If it is NTFS or exFAT**, it cannot serve: copy the library off,
    format the disk, and copy the library back.

**4. Mount it at `DATA_ROOT`.**

```bash
echo 'LABEL=media /srv/media/data ext4 defaults,noatime 0 2' >> /etc/fstab   # xfs, for an XFS disk
mkdir -p /srv/media/data && mount /srv/media/data
```

The host still sees the physical disk, so it goes on watching its
S.M.A.R.T. health in the same **Disks** list. Its notifications report a
failing disk (the gateway's docs/08-proxmox.md, section 9). Inside the VM the
disk is virtual, and reports no health of its own.

**b. virtiofs**, when the host must keep the filesystem - a ZFS dataset, or a
disk another guest also reads. Proxmox VE 8.4 and later configure it in the
web UI: Datacenter, Directory Mappings, add the host path; then the VM's
Hardware, Add, Virtiofs, choose the mapping.

```bash
# in the VM, with the mapping's tag
echo 'media /srv/media/data virtiofs defaults,nofail 0 0' >> /etc/fstab
mount /srv/media/data
```

Hardlinks work within one virtiofs share. Keep `torrents/` and `media/` in the
same mapping - two mappings are two filesystems again.

**c. NFS from a NAS.** Mount it on the VM, never inside a container, and
export the whole tree as one share, NFS v4.1 or later with `hard` mounts. The
kernel does the mounting, so no container needs a path to the NAS, and the
firewall's rule that containers never reach the LAN costs nothing. The
account's IDs, `PUID` and `PGID`, must mean the same on the NAS.

## 3. GPU passthrough

Optional. Without a GPU, Jellyfin and Tdarr transcode on the CPU, which is
fine for direct play and one or two software transcodes. With one, add the
matching file to `COMPOSE_FILE` in `.env` - and not before, because a
`devices:` entry for an absent device stops the container starting at all.

Both vendors need IOMMU on the host first, set in the node's Shell:

```bash
# GRUB: add to GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub
#   intel_iommu=on iommu=pt          (AMD CPUs: iommu=pt; the IOMMU is on by default)
update-grub
# systemd-boot (ZFS root): add the same to /etc/kernel/cmdline, then
proxmox-boot-tool refresh

printf 'vfio\nvfio_iommu_type1\nvfio_pci\n' >> /etc/modules
update-initramfs -u -k all
reboot
dmesg | grep -e DMAR -e IOMMU          # "IOMMU enabled"
```

### Intel iGPU (Quick Sync)

Pass the whole iGPU to the VM; the host then has no console on it. In the
web UI: the VM's **Hardware > Add > PCI Device**, *Raw Device* `0000:00:02.0`,
and under *Advanced*, **PCI-Express**. The same in the Shell:

```bash
qm set <vmid> --hostpci0 0000:00:02.0,pcie=1
```

In the VM, `ls /dev/dri` should show `renderD128`. The containers carry their
own media drivers; the VM's kernel needs the GPU firmware for low-power
encoding (`apt install firmware-misc-nonfree`, from the `non-free-firmware`
component). Then:

```
COMPOSE_FILE=compose.yaml:compose.gpu-intel.yaml
```

Sharing the iGPU between host and guests instead, through SR-IOV virtual
functions on 12th-generation and later parts, needs an out-of-tree kernel
module on both sides. It works, and it is a maintenance commitment every
kernel update renews; whole-device passthrough has none.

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

Another device in the card's IOMMU group would have to go to the VM with it:
move the card to another slot rather than pass that device too. If the host
boots on the card, with no integrated graphics or with them off in the
firmware, the firmware's framebuffer keeps part of the card's memory, and the
host's `dmesg` shows `BAR 1: can't reserve`. Add `initcall_blacklist=sysfb_init`
to the kernel command line, where the IOMMU options went. The host's console
then goes dark; the web UI and SSH carry on.

Pass the card to the VM with ballooning off. Passthrough pins all of the VM's
memory for the card's DMA, so a balloon could never give any back, and the
host needs the VM's whole memory free to start it. Leave Primary GPU off: the
card transcodes, and the VM keeps its own console. In the web UI:

1. The VM's **Hardware > Memory**: under *Advanced*, untick **Ballooning
   Device**.
2. **Hardware > Add > PCI Device**: *Raw Device* `0000:01:00.0`, the GP104
   [GeForce GTX 1070 Ti], with **All Functions** ticked. Under *Advanced*,
   tick **PCI-Express** and leave **Primary GPU** unticked.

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
keys, the firmware refuses a module it cannot verify. DKMS signs the module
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
systemctl restart docker
```

Skip `nvidia-ctk runtime configure`: the compose file asks for the GPU with a
device request, which Docker serves through the toolkit without a runtime
entry, and `host-prep.sh` owns `/etc/docker/daemon.json` and would replace
the entry anyway. Restart Docker all the same, so that the daemon picks the
toolkit up.

**Jellyfin.** In `.env`:

```
COMPOSE_FILE=compose.yaml:compose.gpu-nvidia.yaml
JELLYFIN_HW_DECODE=h264,hevc,hevc-10bit,mpeg2video,mpeg4,vc1,vp8,vp9,vp9-10bit
JELLYFIN_HW_ENCODE=h264,hevc
```

The two lists are what the GTX 1070 Ti does, and `.env.example` ships them.
Setup's `transcode` step, or `make transcode` later, proves each one on the
card before Jellyfin is told of it. It runs Jellyfin's own FFmpeg inside its
container, as its account, the way Jellyfin 10.11 does. A codec passes only if
its frames reach GPU memory, and HDR10 must be decoded, tone-mapped and
encoded on the card. The step then sets Jellyfin's Dashboard, Playback,
Transcoding page to NVENC with exactly those codecs. It names anything the
card cannot do and sets nothing until the list is corrected, because
Jellyfin fails every stream in a codec it believes the card decodes when the
card cannot. `make smoke` repeats the proof daily, so a kernel or driver
update that takes the card away is reported before a film fails to play.

| Codec | The GTX 1070 Ti decodes | and encodes |
|---|---|---|
| H.264 | yes | yes |
| HEVC, 8- and 10-bit | yes | yes |
| HEVC range extensions, 4:2:2 and 4:4:4 | no | - |
| VP9, 8- and 10-bit; VP8; MPEG-2; VC-1 | yes | no |
| MPEG-4 Part 2 (DivX, Xvid) | yes, up to 2048x1024 | no |
| AV1 | no | no |

What the card does not decode, the CPU does, and the card still encodes the
result.

The same file gives Tdarr and Dispatcharr the card. Each uses it as its own
settings say: a Tdarr flow that encodes with `hevc_nvenc`, on a node given
GPU workers; a Dispatcharr stream profile whose FFmpeg arguments use
`h264_nvenc`.

| What you see | What it means |
|---|---|
| host `dmesg`: `BAR 1: can't reserve` | the host booted on the card: `initcall_blacklist=sysfb_init`, above |
| `nvidia-smi` in the VM: `couldn't communicate with the NVIDIA driver` | the module is not loaded: `mokutil --sb-state`, then `dkms status` for the running kernel |
| `docker compose up`: `could not select device driver "nvidia"` | Docker has not picked the toolkit up: `systemctl restart docker` |
| `make transcode`: `nvidia-smi is not in the container` | Jellyfin's container was made without the card: `make up` recreates it from `COMPOSE_FILE` |
| `make transcode`: `Cannot load libnvidia-encode.so.1`, or `libnvcuvid.so.1` | the VM lacks that library: `apt install libnvidia-encode1 libnvcuvid1` |
| `make transcode`: `the card refused it` | the card cannot decode that codec: take it out of `JELLYFIN_HW_DECODE` |

## 4. Backups at the Proxmox level

Two layers, for two failures. Inside the VM, `backup.sh` writes a consistent
copy of `CONFIG_ROOT` every night (docs/05-operations.md). Outside it,
Proxmox's own backup of the OS disk brings back the whole VM - Debian, Docker,
images, configuration - in one restore.

**Both layers land on the second HDD**, apart from the SSD they protect and
from the library:

1. **Make it a storage.** On the node, **Disks > Directory > Create**: the
   second HDD, filesystem `ext4`, name `backup`, with **Add Storage** ticked.
   The disk must be unused. If it holds anything, look at what it holds
   before **Disks > Wipe Disk**, which erases it.
2. **Let it hold both kinds.** **Datacenter > Storage > backup > Edit**:
   Content **Backup** and **Disk image**.
3. **Give the VM's own archives a disk there.** On the VM, **Hardware > Add >
   Hard Disk**:
   - storage `backup`;
   - 200 GiB, as qcow2, which grows only as it fills;
   - **Backup** unticked, so that Proxmox does not back up the backups.

   In the VM it is `/dev/sdc`:

   ```bash
   mkfs.ext4 -L backup /dev/sdc
   echo 'LABEL=backup /srv/backup ext4 defaults,noatime 0 2' >> /etc/fstab
   mkdir -p /srv/backup && mount /srv/backup
   ```

   `BACKUP_DEST=/srv/backup/media`, the default, is then on the HDD.
4. **Point Proxmox's backup job at it**, below.

After a reinstall of the host, mount the disk again and add the storage
without formatting anything. **Disks > Directory > Create** would format the
disk, so instead, in the Shell:

```bash
mkdir -p /mnt/pve/backup
echo "UUID=$(blkid -s UUID -o value /dev/sdc1) /mnt/pve/backup ext4 defaults 0 2" >> /etc/fstab
mount /mnt/pve/backup
```

Then add it under **Datacenter > Storage > Add > Directory**: ID `backup`,
directory `/mnt/pve/backup`, the same two contents. Use the second HDD's own
device name, from `lsblk -f`; `/dev/sdc1` above is only an example.

- Snapshot mode with the guest agent: Proxmox freezes the filesystem for the
  instant of the snapshot, so the databases are captured consistent rather
  than torn.
- Keep the data disk out (`backup=0`, above). virtiofs and NFS mounts are
  never included.
- Schedule it after the VM's own backup, 04:00 or later, so each Proxmox
  backup also carries that night's archive if `BACKUP_DEST` is on the OS disk.

In the web UI: **Datacenter > Backup > Add**:

- Storage `backup`;
- Schedule `04:30`;
- Selection mode *Include selected VMs*, with this VM ticked;
- Mode **Snapshot**;
- on the Retention tab, *Keep Last* `7`.

## 5. The way back in

The VM firewall admits SSH from the Pi and from `ADMIN_SUBNET` only. If that
is wrong, `firewall.sh` reverts it after 120 seconds unless you typed `keep`;
if you did, the Proxmox console (the VM's Console tab) needs no network at all:

```bash
nft delete table inet media      # Docker's own tables are untouched
```

Then correct `.env` and run `sudo ./scripts/firewall.sh` again.
