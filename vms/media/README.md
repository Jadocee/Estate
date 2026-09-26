# Media VM

This directory is **not deployed to the Raspberry Pi.** Copy it to the Proxmox
VM that runs the media stack:

```bash
scp -r vms/media/ user@192.168.0.22:/opt/media/
```

Then, on the VM:

```bash
cd /opt/media
cp .env.example .env && $EDITOR .env
sudo ./vm-prep.sh                              # Docker daemon + firewall
docker compose up -d                           # without GPU
docker compose -f compose.yaml -f compose.gpu.yaml up -d   # with /dev/dri
```

`vm-prep.sh` sets `userland-proxy: false` so the Pi's address is preserved on
inbound connections, then applies a default-drop firewall accepting the service
ports only from the Pi. It auto-reverts after 120 seconds unless confirmed.

Egress for the download clients is through gluetun; Jellyfin egresses directly.
Full rationale in `docs/04-services.md` at the project root.
