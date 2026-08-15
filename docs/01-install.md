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

`validate.sh` checks every required variable, catches leftover placeholders and
the doubled-`$` rule for `WG_PASSWORD_HASH`, then parses both the Compose
project and the nftables ruleset. Run it before every change, not just the
first.

Back up with `sudo ./scripts/backup.sh /srv/backup/gateway` — it archives the
ACME store, AdGuard config, CrowdSec state, WireGuard peers and Authentik media,
dumps Postgres, copies `.env` at mode 600, and keeps fifteen generations. Losing
`gw_authentik_db` without a dump means rebuilding every provider by hand.

Generate secrets:

```bash
openssl rand -base64 60          # AUTHENTIK_SECRET_KEY
openssl rand -base64 36          # PG_PASS
openssl rand -hex 32             # CROWDSEC_BOUNCER_KEY
docker run --rm ghcr.io/wg-easy/wg-easy:14 wgpw 'your-password'   # WG_PASSWORD_HASH
```

`WG_PASSWORD_HASH` must have every `$` doubled to `$$` inside `.env`.

## Post-install

1. **AdGuard** — browse `https://dns.<domain>`, run the wizard, set the admin
   interface to port **3000** (Traefik routes to 3000), upstream DNS to
   `unbound:53`, then add the DNS rewrite `*.<domain>` -> `<PI_LAN_IP>`.
2. **Router** — forward TCP 80/443 and UDP 51820 to the Pi; set the Pi as the
   only DHCP-advertised DNS server; give the Pi a static lease.
3. **Authentik** — `https://auth.<domain>/if/flow/initial-setup/`. Create a
   Proxy Provider in *forward auth (single application)* mode per protected
   host, then add all providers to the **embedded outpost**. The embedded
   outpost needs no Docker access, which is why the worker has none.
4. **Cloudflare token** — scoped to `Zone:DNS:Edit` + `Zone:Zone:Read` for the
   zone only. DNS-01 is used so no port needs opening for certificate issuance
   and a wildcard is obtained.
