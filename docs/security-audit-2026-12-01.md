# Security review: WireGuard and the media VM on 2026-12-01

On 2026-12-01, the request was for SABnzbd, slskd and soularr to be added
beside Lidarr and set up, for WireGuard's security and the media services'
to be reviewed, and for quantum security to be added to WireGuard with
preshared keys among the means. This page is the review. It covers the
gateway's WireGuard, wg-easy and TLS, the media VM's tunnel to its
provider, and the media services, the three new ones in full, read from
their pinned images' code and run on a test host (media's records, and the
gateway's §7au). No host was reached.

The short answers:

- **WireGuard already had a preshared key on every peer**, and the review
  added the checks that keep it so. wg-easy 15.5.0 makes one per peer with
  `wg genpsk` and writes it into both ends. `make smoke` now fails a peer
  without one, a key two peers share, and a peer the interface holds that
  wg-easy does not list (finding 1).
- **The weak point was the key's journey, and it was already covered.**
  Each device's preshared key reaches it inside its configuration, over
  HTTPS. Traefik 3.8.0 agrees X25519MLKEM768, the hybrid of X25519 and
  ML-KEM-768, with any client that offers it, as Go's default does, so a
  recording of that page stays unreadable too. Checks now keep it so
  (finding 2). The QR code crosses no network at all.
- **The media VM's tunnel takes its provider's preshared key** where the
  provider gives one, AirVPN among them (finding 3). Mullvad and ProtonVPN
  give none, so for them the tunnel to the provider rests on Curve25519,
  and `make smoke` says so.
- **Four of the new services' defaults were unsafe here, and none is run
  that way** (findings 4 to 7): soularr's web interface hands anyone both
  keys, slskd ships with a known login, and SABnzbd with no login and
  qBittorrent's port.

## Findings

### 1. A peer without a preshared key would go unseen: fixed

wg-easy 15.5.0 creates each peer's key as it creates the peer
(`ClientService.create`, `wg genpsk`), writes it as `PresharedKey` in the
server's peer and the client's configuration, and keeps it in a column
that is `NOT NULL`. A peer added another way, through Hooks or `wg set`, or
a configuration imported without the key, would have none, and nothing
looked. `wg-easy-config.sh --check` now reads each peer's key from
wg-easy's database, failing one missing, not 32 bytes, or shared with
another peer, and asks WireGuard itself, `wg show wg0 preshared-keys`,
failing a peer it holds with none or that wg-easy does not list. Planted
on a database built from 15.5.0's migrations, each was named, and a clean
one passed. To rotate a peer's key, delete the peer and create it again.

### 2. The exchange that carries each configuration: held

The key protects a recorded tunnel only while it stays secret, and it
travels inside the configuration. Traefik serves wg-easy's page, and every
other, with Go's default key exchange, which since Go 1.24 leads with
X25519MLKEM768. Asked from OpenSSL 3.5.9, the pinned Traefik agreed the
hybrid offered alone, and preferred it to X25519 offered beside it.
`validate.sh` now fails a `curvePreferences` list that does not lead with
the hybrid, and a TLS version capped below 1.3, the only version with a
post-quantum exchange. `make smoke` asks the live Traefik for the hybrid
alone. A client with TLS 1.2 alone, an old television's, still gets the
classical exchange, which is kept for it. Authentication stays classical,
ECDSA certificates, which no recording can break later.

### 3. The media VM's tunnel to its provider: fixed where the provider allows

gluetun v3.41.3 reads a preshared key from a secret file. `.env`'s
`WIREGUARD_PRESHARED_KEY` now goes there as the private key does, root's,
0600, empty while `.env` has none, which gluetun reads as no key. Run on
the pin, both ways. Mullvad's post-quantum tunnels need its own app, which
gluetun cannot stand in for.

### 4. soularr's web interface hands out both keys: fixed

On by default, it serves `config.ini`, Lidarr's and slskd's API keys in it,
to anyone who asks, and replaces it with whatever is posted, with no login
(`webui/webui.py` at v1.2.3). It is off, `WEBUI_ENABLED` false, and soularr
runs as the stack's account on a read-only root with no capability, on
`media_apps` alone. `validate.sh` fails the interface on, and `make smoke`
fails anything answering on its port.

### 5. slskd's known login and open settings: fixed

slskd's defaults are a login of slskd and slskd and an HTTPS listener with
a certificate of its own. Its configuration is now rendered, read-only,
with `ARR_USER`'s login, plain HTTP behind Traefik, its settings and files
out of its web interface's reach, and one API key, soularr's, taken from
soularr's fixed address alone. slskd ignored a forged `X-Forwarded-For`,
`X-Real-IP` and `Forwarded` for that address. It shares nothing, by the
household's rule, and its Soulseek listener is refused on `media_apps`.

### 6. SABnzbd with no login, on qBittorrent's port: fixed

The image gives SABnzbd a host and no port, so on a first start without its
ini it would listen on 8080 beside qBittorrent, and SABnzbd keeps no login
by default while counting every private address as local. Its ini is now
seeded before the first start, on 8085 with `ARR_USER`'s login, and the
converge holds its news servers to TLS with the certificate checked
strictly, no script folder, and every extension `excluded_files` names
failing a download. A certificate for another name failed the check.

### 7. Homarr would need slskd's administrator key: declined

Homarr v2.15.0 tests an slskd integration's key on a route slskd 0.26.2
opens to an administrator's key alone. Homarr shows slskd's tile and status,
and holds no key of slskd's.

## What else was weighed

- **Rosenpass**, a post-quantum exchange that replaces WireGuard's
  preshared key every two minutes, would protect a key that leaked. It
  needs its own daemon on both ends, and no phone has one, so it was set
  aside.
- **Raising the gateway to TLS 1.3 alone** would make every exchange
  post-quantum for clients that offer it, and lock out the household's
  older televisions. Kept at 1.2 and above.
- **The existing media services**, reviewed again for authentication,
  privileges and exposure: each holds as its rows in media's
  docs/decisions.md describe, and the open items stand in media's
  docs/gaps.md.
