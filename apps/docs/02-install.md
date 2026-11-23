# Installing

## Before you start

These are yours to decide or supply. Nothing here chooses them for you. The
rest of `.env` has working defaults, or is generated.

| Decide or supply | Why | Where it goes |
|---|---|---|
| Which optional services run: `paste`, `convert`, `watch`, any or none | the core (SearXNG, BentoPDF, IT-Tools and CyberChef) always runs. Each profile adds a service and its state, and `watch` a second one that fetches from the web | `COMPOSE_PROFILES`, and the same list in the gateway's `APPS_PROFILES` (section 2) |
| With `convert`, 3 GiB of memory for the VM rather than 2, and a ballooning minimum of 2 GiB rather than 1 | ConvertX's converters, and its 512 MiB `/tmp` held in memory, which the balloon cannot take back | the VM's **Hardware > Memory**, before `convert` is added (docs/01-proxmox.md, section 2) |
| With `convert`, which member makes ConvertX's one account | its first visitor makes the only account there will be, and every member then signs in with it | that member opens it straight after the `make reload` that starts it (section 4, step 6) |
| An age key pair made on your own machine, its private half kept there and in your password manager, or the decision to go without | with it, `.env` goes into each archive encrypted. Without it, as its variable names alone, and nothing is copied off the VM | `BACKUP_AGE_RECIPIENT` (docs/01-proxmox.md, section 4) |
| An rclone remote whose key can write and list but not delete, or the decision to keep every archive on the VM's one disk | the off-box copy is the only one that outlives the disk. `make validate` notes while there is none | `BACKUP_OFFBOX_REMOTE`, named in root's `rclone.conf` (docs/01-proxmox.md, section 4) |
| An ntfy topic, or another alert URL, that someone is subscribed to | a failed backup, off-box push, drill or smoke test is reported there. While it is empty, only the VM's journal records one | `ALERT_URL` |
| A way Wikimedia can reach whoever runs this SearXNG: an email address, as `mailto:`, or a web address | from 2026.11.12 SearXNG loads its Wikipedia, Wikidata and map engines only with one, which goes to Wikipedia and Wikidata alone in their User-Agent (docs/decisions.md). `make validate` fails while it is empty | `SEARXNG_CONTACT_URL` |
| The VM's address, `192.168.0.21` in the examples, outside the router's DHCP pool and reserved there to the VM's MAC | the gateway forwards to it. Proxmox's firewall passes no DHCP, so the address is set in the VM itself, and `make smoke` fails a lease | `VM_APPS_HOST`, the router (the gateway's docs/05-router.md, section 1), and the VM's `/etc/network/interfaces` (docs/01-proxmox.md, section 1) |

## 1. The VM

A Debian 13 VM built as docs/01-proxmox.md describes, holding `VM_APPS_HOST`
on `LAN_IF`, its kernel with IPv6.

Nothing more is installed by hand. `setup.sh`'s first step, `packages`,
installs every package the VM runs outside its containers at the version
`../tools/host-packages.txt` gives it, each listed in the estate's
[docs/facts.md](../../docs/facts.md): Docker Engine, containerd and the
Compose and Buildx plugins from Docker's own Debian repository, signed by
the key in `../tools/apt-keys/`, each at an exact version and held there,
and Debian's own, nftables, Python and PyYAML, curl, sudo, iproute2, kmod,
procps, the guest agent, age, rclone and the rest, each at least the release
the list names, newer as unattended-upgrades brings it. `make reload` runs
it again, so a pin moved in the repository reaches the VM at its next
reload, and `make smoke` fails a package that is not at its version.
Debian's `docker.io` is replaced, and its containerd with it, only when you
say so at the step's prompt.

Of Debian's, each has its use. `nft` loads the firewall. `python3-yaml` lets
`make validate` refuse a key given twice in SearXNG's settings, which SearXNG
would read as the last, and without it or `yq` those settings go unchecked,
which `make validate` notes. `ip`, `modprobe` and `sysctl` are what `setup.sh`
and `host-prep.sh` check the address and bridge filtering with. `ping` is the
smoke test's IPv6 check. `age` encrypts `.env` into each archive once
`BACKUP_AGE_RECIPIENT` is set, and `rclone` copies the archives off the VM
once `BACKUP_OFFBOX_REMOTE` is (docs/01-proxmox.md, section 4).

The operator, the account that runs `setup.sh` and owns `.env`, needs the
Docker socket. Membership of the `docker` group is root-equivalent, so nothing
here grants it for you:

```bash
usermod -aG docker <you>          # then log out and in again
```

## 2. The gateway side

Install the gateway first: this VM is reached through it alone, and its
routes, Authentik and DNS are in place before anything here answers. On the
Pi, set the gateway's `VM_APPS_HOST` to this VM's address and its
`APPS_PROFILES` to a copy of `COMPOSE_PROFILES` here, then `make reload`
there: the gateway ships its VMs' addresses empty, and while this one is, it
routes nothing here and watches none of it (the gateway's
docs/08-proxmox.md, section 13). With the address set, on a gateway pulled
since 2026-10-09, the apps VM's side is there:

- **Seven routes**, one per service, in its
  `config/templates/traefik/dynamic/apps.yaml.tmpl`: `search`, `pdf`,
  `tools`, `chef`, `paste`, `convert` and `watch` under `${DOMAIN}`, each on
  `chain-household`. A route whose service is not running answers 502, then
  503.
- **Seven forward-auth applications**, one per route, in its
  `config/static/authentik/blueprints/access.yaml`, each bound to no group:
  anyone who can sign in passes, with a second factor. Nothing is created in
  Authentik by hand. A gateway installed before then still lists the
  placeholder's provider, `Apps VM`, serving nothing: delete it under
  Applications, Providers (its PLAN.md, section 0, step 12).
- **Uptime Kuma's monitors**, one per service, and a SearXNG tile on its
  Homepage. The optional services' monitors wait for their profiles in the
  gateway's `APPS_PROFILES`.
- AdGuard's `*.${DOMAIN}` rewrite already sends every name to the Pi.
  `DOMAIN` is the gateway's private zone: none of these names resolve off
  the LAN or the tunnel, and none is published. From outside the house,
  connect WireGuard first.

Check that the shared values agree: `VM_APPS_HOST`, `PI_LAN_IP`,
`ADMIN_SUBNET` and `DOMAIN` are spelled the same, and must hold the same
values, in both directories' `.env`, and `COMPOSE_PROFILES` here must equal
`APPS_PROFILES` there. With this directory beside the gateway's in the same repository,
its `make validate` also compares the ports, health paths, monitors and
profiles.

## 3. Configure and install

```bash
sudo mkdir -p /opt/selfhost && sudo chown "$USER": /opt/selfhost
git clone --filter=blob:none --sparse https://github.com/Jadocee/selfhost-gateway.git /opt/selfhost
git -C /opt/selfhost sparse-checkout set apps tools   # this VM's directory, and the scripts hosts share
cd /opt/selfhost/apps
cp .env.example .env && chmod 600 .env
$EDITOR .env
```

Fill in the addresses, the paths, `COMPOSE_PROFILES` and
`SEARXNG_CONTACT_URL`, and, if you want a copy off the VM, the backup
section (docs/01-proxmox.md, section 4). Put your public key in
`ADMIN_SSH_KEYS` as your `.pub` file holds it: the `host` step
adds it to your `authorized_keys`, then turns password logins off, and
without a key there they stay on and `make smoke` fails. Leave the two
secrets empty: the `env` step generates each one.

```bash
make setup
```

| Step | Runs as | What it does |
|---|---|---|
| `packages` | root | Docker Engine, containerd and the Compose and Buildx plugins at their pins in `../tools/host-packages.txt`, from Docker's repository under the key in `../tools/apt-keys/`, and held there. Debian's packages the VM needs at or above their floors. It refuses one past its pin, and Debian's `docker.io` unless you confirm its replacement. Again at each `make reload` |
| `preflight` | you | tools, Compose 2.20.3+, the socket, and that `LAN_IF` really holds `VM_APPS_HOST`. It makes `.env` from the example if there is none, and stops |
| `env` | you | generates `SEARXNG_SECRET` and `CONVERTX_JWT_SECRET` while empty, never replacing one that is set |
| `validate` | you | `scripts/validate.sh`, the same gate as `make validate` |
| `host` | root | refuses a kernel without IPv6, then the `apps` account at `PUID`, the trees in `CONFIG_ROOT`, bridge filtering, its own five keys in `daemon.json`, keeping any of yours, and the two networks with inter-container communication off, then the OS baseline, `../tools/host-baseline.sh`: unattended-upgrades for Debian's security suite and point updates, a reboot they need at `HOST_REBOOT_TIME`, sudo-rs as sudo once it reads the policy cleanly (`../tools/sudo-rs.sh`), and SSH by key alone once an account that can sudo holds a key, refused until one does |
| `firewall` | root | applies `table inet apps`, then waits for you to type `keep` |
| `stack` | you | pulls the pinned images, removes the containers of a profile switched off, recreates any started before `daemon.json` last changed, and waits for every container to be healthy. It says so while ConvertX's first account is still to be made |
| `schedule` | root | the backup, drill and smoke timers, the off-box push with both its variables set, and the failure alert with `ALERT_URL` |
| `backup` | root | the first archive, so the smoke test finds one. The timer's first is that night |
| `smoke` | root | proves the result |

At the `firewall` step, open a second SSH session before typing `keep`: if the
new session cannot connect, let the 120 seconds run out and the previous table
comes back. A step that fails names the command that resumes from it.

On a first install the `smoke` step fails on two things that only you can
settle, and says which:

- **Proxmox's firewall** is not yet in force: docs/01-proxmox.md, section 6.
- **ConvertX's account**, with `convert` on: section 4, step 6.

Then `./scripts/setup.sh --from smoke`.

## 4. First run, app by app

Every URL is the gateway's route, from any LAN device or WireGuard peer:
Authentik asks for the password and the second factor first, and then, for
most of these, nothing more.

1. **SearXNG** at `https://search.${DOMAIN}`. Its settings are
   `config/static/searxng/settings.yml` and need nothing on a first run.
   Each browser keeps its own preferences in a cookie, and may change
   anything but the method and the image proxy, which are locked
   (docs/03-services.md). Add it as the browser's search engine **by hand**:
   its one-click OpenSearch add and the address bar's suggestions fail
   behind forward authentication, because the browser fetches both without
   the page's cookies. The address is
   `https://search.${DOMAIN}/search?q=%s`:
   - Firefox 140 or later: Settings, Search, Search Shortcuts, Add, with that
     address. Then choose it as the default above.
   - Chrome and Edge: `chrome://settings/searchEngines`, Site search, Add,
     with that address. Then Make default.
   - Firefox on Android: Settings, Search, Add search engine.
   - Safari on iOS cannot use a search engine of your own.

   A search typed in the address bar then goes to SearXNG, and survives a
   lapsed Authentik session: the browser is sent through the sign-in and
   back to the search.
2. **BentoPDF** at `https://pdf.${DOMAIN}`, **IT-Tools** at
   `https://tools.${DOMAIN}` and **CyberChef** at `https://chef.${DOMAIN}`.
   Nothing to set: each runs in the browser and keeps what it keeps there.
   BentoPDF's PDF engines, OCR and editor's fonts come from the image this VM
   builds for it (images/bentopdf), not from jsDelivr. docs/03-services.md
   lists what each browser still fetches from elsewhere.
3. **PrivateBin** (`paste`): add `paste` to `COMPOSE_PROFILES` and
   `make reload`. On the Pi, add it to `APPS_PROFILES` and `make reload`
   there, so Uptime Kuma watches it. Then `https://paste.${DOMAIN}`. A
   paste's link carries its key after `#`, so share the whole link. Its
   reader must be signed in to the gateway too.
4. **changedetection.io** (`watch`): add `watch` the same way, then
   `https://watch.${DOMAIN}`:
   - It starts with no watches: the image built here leaves out the two
     upstream adds to a fresh datastore (`images/changedetection`). One
     made before 2026-11-06 may still hold them, on `news.ycombinator.com`
     and changedetection.io's `CHANGELOG.txt`: delete both.
   - It asks for no password until one is set. Set one in Settings, General,
     if more than the gateway's sign-in should stand in front of it. Leave
     Settings, API, "access token" ticked, as it is, or `make smoke` fails.
   - It fetches each page plainly, without a browser, and reaches only TCP
     80 and 443 and UDP 443 on public addresses: a page that needs
     JavaScript shows nothing, and a watch on another port or on an address
     at home fails (docs/03-services.md).
5. Before ConvertX, give the VM 3 GiB of memory and a minimum of 2 GiB
   (docs/01-proxmox.md, section 2).
6. **ConvertX** (`convert`): add `convert` the same way. ConvertX makes its
   first account for whoever opens it first, and refuses every account after
   that one, so the member who means to keep it opens
   `https://convert.${DOMAIN}/` straight after `make reload`, which says so
   while the page is open, and makes it there. That account is then the one
   every member signs in with, behind the gateway's sign-in.
   `make smoke` fails until it exists. Uploads and results are deleted after
   a day.

Then `make smoke`, and from a LAN machine that is not the Pi, the one check
the VM cannot make of itself (docs/04-security.md):

```bash
nc -vz -w3 192.168.0.21 8080     # must time out: only the Pi reaches the stack
```

## 5. Changing things later

Edit `.env`, then `make reload`: it re-runs the install order without the
install-only steps, applies the firewall only when what it would load differs
from what is loaded or from what the next boot would load, and lets Compose
recreate whatever the change touched. A change to Docker's `daemon.json`,
which a new `DNS_SERVERS` makes, recreates every container: one that kept
running through Docker's restart keeps the DNS servers it started with. A
profile switched off has its containers removed by the stack step of
`make reload` or `make setup`: Compose itself leaves them running, `make up`
included. Copy `COMPOSE_PROFILES` to the gateway's `APPS_PROFILES` whenever
it changes.

After a `git pull` that moves a pin in `../tools/host-packages.txt`,
`make reload` moves the package with it in its first step. Docker's engine
moving within a minor release leaves the containers running, through the
`live-restore` `host-prep.sh` sets. Across one, which Docker does not
support it through, the step stops them first and starts them again after.

`config/static` is mounted file by file, so a container keeps the file it
started with when an edit or a `git pull` writes a new one in its place, and
SearXNG and PrivateBin read theirs at start alone. After an edit there,
`docker compose restart searxng`, `privatebin` or `convertx`, then
`make validate`, which holds each file to what the stack relies on.
