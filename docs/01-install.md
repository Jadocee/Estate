# Installation

## Bring-up

```bash
sudo mkdir -p /opt/gateway && sudo chown $USER: /opt/gateway
# copy this tree to /opt/gateway
cd /opt/gateway
cp .env.example .env && ${EDITOR:-nano} .env
sudo ./scripts/host-prep.sh
./scripts/validate.sh
docker compose up -d
```

Then the three host-side installers, in this order. Each is idempotent, and
each does something Docker cannot do on the host's behalf:

```bash
sudo ./scripts/dmz-setup.sh       # VLAN and default-drop firewall
sudo ./scripts/bouncer-setup.sh   # CrowdSec decisions enforced in nftables
sudo ./scripts/log-retention.sh   # log rotation, archive pruning, weekly drill
```

`bouncer-setup.sh` needs the stack already running, because it registers
against the LAPI that `stacks/security.yaml` publishes on `127.0.0.1:8080`. It
refuses to proceed rather than installing a bouncer that silently enforces
nothing.

## Validation

`validate.sh` is the gate for every change, not just the first:

- every required variable is present and no placeholder survives;
- `WG_PASSWORD_HASH` has its `$` doubled, checked against the literal file
  rather than a shell-expanded copy;
- the Compose project parses, in a clean environment so the check matches what
  `docker compose up` will actually read;
- **every template renders** with the real values, with no unsubstituted
  variable left behind and none silently blanked;
- the rendered YAML parses, and the rendered nftables ruleset parses;
- every router carries a middleware chain, public chains appear only where the
  DMZ backends are declared, and `host-prep.sh` creates every external volume.

The last group enforces the invariants in AGENTS.md mechanically. If a check
fails, the fix is the configuration, not the check.

## Generating secrets

```bash
openssl rand -base64 60          # AUTHENTIK_SECRET_KEY
openssl rand -base64 36          # PG_PASS
openssl rand -hex 32             # CROWDSEC_BOUNCER_KEY
openssl rand -hex 32             # CROWDSEC_FIREWALL_BOUNCER_KEY  (must differ)
docker run --rm ghcr.io/wg-easy/wg-easy:14 wgpw 'your-password'   # WG_PASSWORD_HASH
```

`WG_PASSWORD_HASH` must have every `$` doubled to `$$` inside `.env`, because
Compose treats a single `$` as the start of an interpolation and would strip it.

The two CrowdSec keys are deliberately separate: the Traefik plugin and the
host firewall bouncer register as different bouncers, so either can be revoked
without disarming the other.

## Backup and restore

```bash
sudo ./scripts/backup.sh /srv/backup/gateway   # or: make backup
./scripts/restore.sh --drill                   # or: make drill
```

The backup archives the ACME store, AdGuard config, CrowdSec state, WireGuard
peers and Authentik media, dumps Postgres with `--clean --if-exists`, writes
`SHA256SUMS` and a `MANIFEST`, and keeps fifteen generations.

**`.env` is not archived in plaintext.** It holds the Cloudflare token, the
Postgres password and the Authentik secret key, and a backup directory is a
weaker place to keep those than the gateway. Set `BACKUP_AGE_RECIPIENT` to a
public key and install `age`, and it is included encrypted; otherwise only the
list of variable names is recorded and the script says so.

```bash
age-keygen -o ~/.age/gateway.key      # keep the private key OFF the Pi
# BACKUP_AGE_RECIPIENT=age1...        # the public half goes in .env
age -d -i ~/.age/gateway.key env.age > .env   # when restoring
```

The drill is the part that matters. It verifies the checksums, checks every
volume archive is readable, then replays the Authentik dump into a throwaway
Postgres on a `none` network and asserts the schema and `authentik_core_user`,
`authentik_core_application` and `authentik_flows_flow` came back populated.
Nothing running is touched, so it runs unattended every Sunday via the timer
`log-retention.sh` installs. Check it with:

```bash
systemctl list-timers 'gateway-*'
journalctl -u gateway-restore-drill.service -n 40
```

A real restore stops the stack, replaces the volume contents, replays the
database and brings everything back up:

```bash
make restore FROM=/srv/backup/gateway/20260101-030000
```

Two things are outside the backup by design: `.env` unless you encrypted it,
and the host-level configuration — re-run `dmz-setup.sh`, `bouncer-setup.sh`
and `log-retention.sh` after rebuilding a Pi.

Losing `gw_authentik_db` without a dump means rebuilding every provider,
application and flow by hand. That is the single artefact the drill exists for.

## Keeping the pins honest

```bash
make check-tags
```

Every image in `stacks/` and `vms/media/` is looked up in its registry and
compared with the pin, resolving `${AUTHENTIK_TAG}` from `.env`. Deliberate
holds are reported as held, with the reason, so a clean run means "current or
decided" rather than "nothing to see". It changes nothing on its own — bumping
a tag is a decision, and the reason belongs in AGENTS.md §5.

It also catches a pin that never existed: `ubuntu/squid:6.10-24.04_beta` was
one, and would have failed at first pull.

## Post-install

1. **AdGuard** — browse `https://dns.<domain>`, run the wizard, set the admin
   interface to port **3000** (Traefik routes to 3000), upstream DNS to
   `unbound:53`, then add the DNS rewrite `*.<domain>` -> `<PI_LAN_IP>`.
2. **Router** — forward TCP 80, TCP/UDP 443 and UDP `${WG_PORT}` to the Pi,
   advertise the Pi as the *only* DNS server, reserve its address, and add a
   static route to the DMZ. Full procedure, with the traps that silently
   disable the DMZ, in [05-router.md](05-router.md).
3. **Authentik** — `https://auth.<domain>/if/flow/initial-setup/`. Create a
   Proxy Provider in *forward auth (single application)* mode per protected
   host, then add all providers to the **embedded outpost**. The embedded
   outpost needs no Docker access, which is why the worker has none.
4. **Cloudflare token** — scoped to `Zone:DNS:Edit` + `Zone:Zone:Read` for the
   zone only. DNS-01 is used so no port needs opening for certificate issuance
   and a wildcard is obtained.
5. **Confirm the host bouncer enforces** — see docs/03-security.md; a bouncer
   that registered but is not banning is indistinguishable from one that works
   until the day it matters.
