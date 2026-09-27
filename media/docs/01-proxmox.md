# The Proxmox VM

The stack runs in a VM on the Proxmox host, not in a container on it and not
on the host itself. The VM has its own kernel, so its nftables table and its
Docker daemon are its own: a mistake in either cannot touch the hypervisor or
the other guests, and the gateway's model - "an ordinary LAN member at
`VM_MEDIA_HOST` that answers the Pi alone" - is literally true of it.

## 1. Create the VM

Debian 13 (trixie) is what the scripts are written and tested against.

| Setting | Value | Why |
|---|---|---|
| Machine | `q35`, BIOS `OVMF (UEFI)` | PCIe passthrough, section 3, needs both |
| CPU | type `host`, 4 cores | FlareSolverr's Chromium and the transcoders use instructions the default `x86-64-v2-AES` model hides |
| Memory | 8 GiB; 4 GiB for the core alone | Jellyfin transcoding, Chromium, Tdarr and Dispatcharr's Postgres are the large consumers |
| OS disk | 64 GiB, VirtIO SCSI single, `discard=on`, `iothread=1`, `ssd=1`, on SSD storage | images (about 15 GB), `CONFIG_ROOT` and Jellyfin's metadata; the databases want low latency |
| Network | VirtIO on `vmbr0`, the LAN bridge, Proxmox firewall off for this NIC | the VM filters for itself; two firewalls on one path is two places to look |
| Options | QEMU Guest Agent: enabled; Start at boot: yes | clean shutdowns, and consistent backups (section 4) |

Then, in the VM:

```bash
apt install qemu-guest-agent nftables python3 curl sudo
systemctl enable --now qemu-guest-agent
```

Give the VM a fixed address - `VM_MEDIA_HOST`, `192.168.0.22` in the examples.
The gateway expects it there (its `.env` carries the same value), and the
router should hand it out by reservation, as the gateway's docs/05-router.md
describes for every server. On Proxmox the virtio NIC is `ens18`; that is
`LAN_IF`.

## 2. Storage for DATA_ROOT

Everything under `DATA_ROOT` must be **one filesystem**. Sonarr and Radarr
import a finished download by hardlinking it into the library, which costs no
space and no time, and `link()` refuses to cross filesystems: across two, every
import silently becomes a full copy. `host-prep.sh` refuses a split tree and
proves a hardlink works before the stack starts.

Three ways to give the VM that filesystem, in order of preference:

**a. Pass a whole disk through.** The simplest and the fastest. The VM owns
the disk outright; the host stops using it.

```bash
# on the Proxmox host - by-id, never /dev/sdX, which can change at boot
qm set <vmid> --scsi1 /dev/disk/by-id/ata-<model>_<serial>,backup=0,discard=on
```

```bash
# in the VM
mkfs.ext4 -L media /dev/sdb
echo 'LABEL=media /srv/media/data ext4 defaults,noatime 0 2' >> /etc/fstab
mkdir -p /srv/media/data && mount /srv/media/data
```

`backup=0` keeps a multi-terabyte library out of Proxmox's VM backups
(section 4). The old stack's single `/mnt/hdd1` disk fits this option as it
is: pass it through and mount it at `DATA_ROOT`, and migrate the tree as
docs/05-operations.md describes.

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

Both vendors need IOMMU on the host first:

```bash
# Proxmox host, GRUB: add to GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub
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

Pass the whole iGPU to the VM; the host then has no console on it.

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

### NVIDIA

Bind the card and its audio function to `vfio-pci` on the host, then pass both
functions:

```bash
lspci -nn | grep -i nvidia                       # note both [10de:xxxx] IDs
echo 'options vfio-pci ids=10de:xxxx,10de:yyyy' > /etc/modprobe.d/vfio.conf
printf 'blacklist nouveau\nblacklist nvidia\n' > /etc/modprobe.d/blacklist-gpu.conf
update-initramfs -u -k all && reboot
qm set <vmid> --hostpci0 0000:01:00,pcie=1
```

In the VM, install the driver until `nvidia-smi` works, then the NVIDIA
Container Toolkit package. Skip `nvidia-ctk runtime configure`: the compose
file asks for the GPU with a device request, which Docker serves through the
toolkit's hook without a runtime entry, and `host-prep.sh` owns
`/etc/docker/daemon.json` and would replace the entry anyway.

```
COMPOSE_FILE=compose.yaml:compose.gpu-nvidia.yaml
```

## 4. Backups at the Proxmox level

Two layers, for two failures. Inside the VM, `backup.sh` writes a consistent
copy of `CONFIG_ROOT` every night (docs/05-operations.md). Outside it,
Proxmox's own backup of the OS disk brings back the whole VM - Debian, Docker,
images, configuration - in one restore.

- Snapshot mode with the guest agent: Proxmox freezes the filesystem for the
  instant of the snapshot, so the databases are captured consistent rather
  than torn.
- Keep the data disk out (`backup=0`, above). virtiofs and NFS mounts are
  never included.
- Schedule it after the VM's own backup, 04:00 or later, so each Proxmox
  backup also carries that night's archive if `BACKUP_DEST` is on the OS disk.

## 5. The way back in

The VM firewall admits SSH from the Pi and from `ADMIN_SUBNET` only. If that
is wrong, `firewall.sh` reverts it after 120 seconds unless you typed `keep`;
if you did, the Proxmox console (the VM's Console tab) needs no network at all:

```bash
nft delete table inet media      # Docker's own tables are untouched
```

Then correct `.env` and run `sudo ./scripts/firewall.sh` again.
