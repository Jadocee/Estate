# Secrets: where each lives, who can read it, and how to rotate it

Every secret starts in a host's `.env`, mode 0600 and never committed. From
there it reaches its consumer one of two ways:

- **As a file.** `host-prep.sh` writes it under `/etc/selfhost-<host>/`, owned
  by root and readable by the consuming container's group alone, and the
  container reads it from `/run/secrets` through a setting of its own
  (`*_FILE`, or Authentik's `file://`). Nothing but root, that group and the
  container sees it. On the Pi the writer is `scripts/secret-files.sh`, which
  the host step runs and so does everything that starts one of its consumers:
  `make up`, `render`, `restart` and `update`, the stack step, a restore and
  a reinstall's backup.
- **In the environment.** The container's environment holds it, which `podman
  inspect` shows to root, to the stack's account on a rootless VM, and to
  anything reading Podman's socket through a proxy that allows container
  inspect: on the Pi Traefik's Docker provider, Vector and Dozzle. On the media
  VM its Dozzle agent. It is also in `/proc/<pid>/environ`, readable by root and
  the container's own user.

The review's F11 ([architecture-review.md](architecture-review.md)) asked for
the first wherever the application supports it. Since 2026-11-06 the Pi's most
valuable secrets go that way. The rest stay in the environment because their
applications read them nowhere else. A secret below marked *file* is checked:
the gateway's `make validate` fails a service whose environment carries its
value, and `make smoke` fails a running container that does. `make validate`
also fails one holding a `$`, which the stacks, carrying them before, expanded
and the file holds as written, so the container would be given another value,
and Postgres keeps the password it was made with: such a value takes a new
one, by the procedure its row names. Quotes, blanks and comments around a
value it fails in any key.

## The Pi (gateway/)

| `.env` key | Read by | How | Rotating it |
|---|---|---|---|
| `AUTHENTIK_SECRET_KEY` | Authentik's server and worker | *file*: `/etc/selfhost-gateway/secrets/authentik/secret_key` | Every session and every token signed with it ends: the household signs in again. [Procedure A](#a-a-file-the-gateway-writes) |
| `PG_PASS` | Authentik's Postgres, once, as it makes the cluster. Authentik's server and worker | *file*: `…/secrets/postgres/pg_pass` and `…/secrets/authentik/pg_pass` | The server keeps the password it was made with, so the role changes first. [Procedure B](#b-a-database-password) |
| `CF_DNS_API_TOKEN` | Traefik, for the ACME DNS challenge | *file*: `…/secrets/traefik/cf_dns_api_token`, through lego's `CF_DNS_API_TOKEN_FILE` | Make the new token in Cloudflare (Zone · DNS · Edit, on `DOMAIN`'s zone alone), then Procedure A for `traefik`, then revoke the old one |
| `DOZZLE_AGENT_CERT`, `DOZZLE_AGENT_KEY` | Dozzle | *file*: `/etc/selfhost-gateway/dozzle-pair/` | `scripts/dozzle-pair.sh` makes a new pair. Copy it to each agent's `.env` ([gateway/docs/01-install.md](../gateway/docs/01-install.md)) |
| `CF_DDNS_API_TOKEN` | the DDNS updater | environment: `validate.sh` holds it to `CLOUDFLARE_API_TOKEN`, the one form verified against the pinned release | A token on `WG_HOST`'s zone alone, which can edit that zone and nothing else. New token in Cloudflare, `.env`, `make reload`, revoke the old |
| `CROWDSEC_BOUNCER_KEY`, `CROWDSEC_FIREWALL_BOUNCER_KEY` | CrowdSec (`BOUNCER_KEY_*`), Traefik's plugin, the firewall bouncer | environment | `.env`, `make reload`. CrowdSec registers each bouncer under its key as it starts. A key changed on a running install: `sudo podman exec gw-crowdsec cscli bouncers delete traefik` (or `firewall`), then `make reload` |
| `*_OIDC_CLIENT_SECRET` | Authentik's worker, for its blueprints' `!Env`. Each VM's application | environment: Authentik's blueprints read no file | The same value in both `.env` files: the Pi's `make reload` re-applies the blueprints, then the VM's `make reload` |
| `AUTHENTIK_BOOTSTRAP_PASSWORD` | Authentik's worker, on a database not yet set up | environment | Read once. After setup change `akadmin`'s password in Authentik and put a fresh random value here, so the worker's environment holds no password that works |
| `WG_ADMIN_PASSWORD` | wg-easy, as `INIT_PASSWORD`, on its first start | environment | Read once, likewise: change the password in wg-easy, then a fresh random value here |
| `UPTIME_KUMA_PASSWORD` | `scripts/uptime-kuma.sh`. The push tokens derive from it | `.env` alone | Change it in Kuma's settings first, or `.env` no longer opens Kuma. Then `.env`, then `make reload`, which moves the push tokens with it |

## The standby (standby/)

Its AdGuard account's password is rendered into AdGuard's configuration, and
`HEARTBEAT_URL` and `ALERT_URL` are read by host scripts alone: no container's
environment holds a secret. Rotating the AdGuard password is the standby's
`make reload`, then the same value in the gateway's `STANDBY_ADGUARD_PASSWORD`
and its `make standby-sync`.

## The VMs (media/, apps/, personal/)

Already files: gluetun's WireGuard key and qui's session secret on the media VM
(`/etc/selfhost-media/`). Every other secret is read from the environment,
because the application reads it nowhere else at its pin. That holds for
Jellystat, Homarr, Janitorr and the \*arr clients on the media VM, for SearXNG
and ConvertX on the apps VM, and for Ghostfolio, Monica, linkding, Wallos,
Actual, the household job, Inbox Zero, its bridge and its relay, and Nametag
on the personal VM. A database server beside one of
them could take its password from a file (`POSTGRES_PASSWORD_FILE`,
`MARIADB_PASSWORD_FILE`), but the application beside it holds the same value in
its own environment, so that alone would move nothing out of reach. What keeps
them is each VM's firewall, Proxmox's around it, and that only root, and on
a rootless VM the stack's account, reads the containers' inspect: the
operator through sudo.

| Kind | Examples | Rotating it |
|---|---|---|
| A database password | `JELLYSTAT_DB_PASSWORD`, `DISPATCHARR_DB_PASSWORD`, `GHOSTFOLIO_DB_PASSWORD`, `MONICA_DB_PASSWORD`, `INBOX_ZERO_DB_PASSWORD`, `NAMETAG_DB_PASSWORD` | [Procedure B](#b-a-database-password), then the VM's `make reload` |
| A signing key or salt | `JELLYSTAT_JWT_SECRET`, `CONVERTX_JWT_SECRET`, `SEARXNG_SECRET`, `GHOSTFOLIO_JWT_SECRET`, `INBOX_ZERO_AUTH_SECRET`, `NAMETAG_AUTH_SECRET` | `.env`, `make reload`: sessions signed with the old one end |
| A secret two containers share | `INBOX_ZERO_INTERNAL_API_KEY`, `INBOX_ZERO_CRON_SECRET`, `INBOX_ZERO_PUBSUB_TOKEN`, `INBOX_ZERO_KV_TOKEN`, `INBOX_ZERO_CACHE_PASSWORD` | Empty it in `.env` and `make reload`, which generates another and restarts each container that holds it |
| A secret one container presents to itself | `NAMETAG_CRON_SECRET`, which the VM's timer sends to Nametag from inside its container | Empty it in `.env` and `make reload`, which generates another and restarts Nametag |
| A key that encrypts stored data | `HOMARR_SECRET_ENCRYPTION_KEY`, `MONICA_APP_KEY`, `INBOX_ZERO_EMAIL_ENCRYPT_SECRET` and `_SALT` | Not rotated in place: what it encrypted, Homarr's integration secrets, Monica's encrypted fields, each mailbox's Google tokens, is unreadable under a new one. Export, rotate, re-enter, or for Inbox Zero, link each mailbox again |
| A salt users' tokens are checked against | `GHOSTFOLIO_ACCESS_TOKEN_SALT` | Every security token issued under it stops working: sign-in through Authentik is unaffected |
| An application's API key | `SONARR_API_KEY`, `RADARR_API_KEY`, `JELLYFIN_API_KEY`, `SEERR_API_KEY` | Regenerate it in the application's own settings, then the same value in `.env`, and `make reload` for the clients that read it |
| A client secret | `HOMARR_SSO_CLIENT_SECRET`, `ACTUAL_SSO_CLIENT_SECRET`, `WALLOS_SSO_CLIENT_SECRET`, `NAMETAG_SSO_CLIENT_SECRET` | As the Pi's `*_OIDC_CLIENT_SECRET`, above: both `.env` files |
| A Google credential | `INBOX_ZERO_GOOGLE_CLIENT_SECRET`, `INBOX_ZERO_PUBSUB_KEY` | The client's secret is reset under its client in the Google Cloud console. The relay's key is deleted under its service account, and `make inbox-google` makes another ([personal/docs/02-install.md](../personal/docs/02-install.md), section 7). Then `.env` and `make reload` |
| A model provider's key | `INBOX_ZERO_LLM_API_KEY` | Revoke it at the provider, make another, `.env`, `make reload` |
| A bank's token | `HOUSEHOLD_A_UP_TOKEN`, `HOUSEHOLD_B_UP_TOKEN` | Revoke it in the Up app, make a new one, `.env`, `make reload` ([personal/docs/06-household.md](../personal/docs/06-household.md)) |

## Renovate's VM (renovate/)

One secret, read from the environment because Renovate reads its token
nowhere else.

| `.env` key | Read by | How | Rotating it |
|---|---|---|---|
| `RENOVATE_TOKEN` | Renovate, for the length of one run | environment: `scripts/run.sh` exports it, `compose.yaml` names it as a bare key, and `stack_run` writes the run's environment to a file of the account's alone for `podman run --env-file`, removed after, so it is on no command line, and the container goes with the run. Between runs it is in `.env` alone: the remote of Renovate's clone carries it during a run, on a tmpfs that goes with the container, a run killed partway included, so it reaches no disk unless the VM swaps. `make smoke` hands it to curl on standard input | Before it expires, which `make smoke` fails a week ahead, make a new fine-grained token on this repository alone, with the permissions [renovate/docs/02-install.md](../renovate/docs/02-install.md), section 2, lists. Put it in `.env`, run `make smoke`, then revoke the old one. The workflow's fallback reads the repository's own `RENOVATE_TOKEN` secret, which moves the same way |

## Procedures

### A. A file the gateway writes

```bash
# on the Pi, in gateway/: the new value in .env, then
sudo ./scripts/secret-files.sh     # rewrites only the files that differ
../tools/stack.sh . restart authentik-server authentik-worker   # or: traefik
make smoke
```

`secret-files.sh` replaces each file by a rename, and the containers bind
the directory, not the file, so a restarted container reads the new value.
`make up` writes the files too, and restarts each running unit that binds a
file written since it started, a directory bound whole among them
(`stack_stale`, tools/podman.sh).

### B. A database password

The server keeps the password the role was made with: `POSTGRES_PASSWORD_FILE`
and its peers are read only as the cluster is first made. So the role
changes first, from standard input, never an argument, which every local
user can read in the process list:

```bash
# Postgres, with the Pi's Authentik as the example and the new value already in .env.
# Read as written, as the scripts read .env: sourcing it runs whatever any
# value holds after a blank. Single quotes are doubled for the SQL.
pg_pass="$(sed -n 's/^PG_PASS=//p' .env | tail -n 1)"
printf "ALTER ROLE authentik PASSWORD '%s';\n" "${pg_pass//\'/\'\'}" |
  sudo podman exec -i gw-authentik-postgres psql -U authentik -d authentik -q
sudo ./scripts/secret-files.sh
../tools/stack.sh . restart authentik-postgres authentik-server authentik-worker
```

On a VM the role, the container and the clients are the stack's own:
Jellystat's or Dispatcharr's Postgres, Ghostfolio's, or Monica's MariaDB
(`ALTER USER … IDENTIFIED BY …`, through `mariadb -u root -p` with the root
password typed at its prompt), then `make reload`. Typed by hand, a single
quote in the password is doubled inside the SQL.
