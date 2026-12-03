# Security review: the gateway and the DMZ on 2026-12-03

On 2026-12-03, the request was for sign-in by GitHub, groups given by
invitation, a liquid glass look and Authentik hardened by its own guide, and
for the security of the gateway and the DMZ to be audited. This page is the
audit. It covers the gateway's firewall, its routes and Authentik, read from
the rendered rules, Traefik's configuration and the pinned Authentik's code,
and run in the sandbox: gateway.nft loaded into network namespaces that
stand in for the Pi and its neighbours, and Authentik 2026.8.7 behind the
estate's own Traefik (the gateway's records, §7bh). No host was reached.

The short answers:

- **The DMZ is kept to DNS and Traefik, and Traefik turns it away.** A DMZ
  host reaches AdGuard and Traefik on the Pi and the internet beyond, and
  nothing else of the household's: no LAN host, VM or WireGuard peer, not
  the router and none of the Pi's own services. Every route then carries
  lan-only, home-only or admin-only, and none of them admits the DMZ
  (finding 7).
- **The firewall holds every boundary it claims.** Of 57 connections from a
  LAN device, a VM, the internet, a DMZ host, a WireGuard peer and the
  containers, each met the rule meant for it once one gap was closed
  (findings 1 and 7).
- **Three things reached further than they needed to, and no longer do**
  (findings 1 to 3). Squid would have answered the internet had the router
  forwarded its port. Authentik told Gravatar a hash of each member's
  address. Authentik's pages could load an image from any host, which a page
  with something injected into it could use to send out what it read.
- **Authentik's ways around the second factor are closed here, and were run
  to prove it** (findings 4 to 6). An app password never reaches the outpost
  through Traefik. No token but the outpost's own is made. The initial-setup
  flow turns everyone away once Authentik is set up.

## Findings

### 1. Squid would have answered the internet: fixed

Squid is published on the Pi's LAN address, on 3128, for the LAN and the
containers, and its own rules refuse every other source. gateway.nft dropped
callers from outside the LAN before Traefik and AdGuard, whatever the router
forwards, but not before Squid. So a forward of 3128 put on the router by
mistake would have left Squid's own rules alone in the way. In the test bed,
a connection from an internet address, arriving on the LAN interface as such
a forward would bring it, reached Squid. gateway.nft now drops it in
forward, as it does one to Traefik, and `validate.sh` walks the rendered
rules for a caller from outside the LAN to 3128 and fails one that gets
through. Planted, the walk failed. Run again in the bed, the connection was
refused.

### 2. Gravatar was told a hash of each member's address: fixed

By default, Authentik 2026.8.7 draws an avatar from Gravatar first and from
initials after. To draw one, the server asks Gravatar whether it holds a
picture for a SHA-256 of the member's address, and hands the browser
Gravatar's link if it does (`lib/avatars.py`). Anyone with a list of
addresses can match such a hash, so Gravatar learned which addresses this
household's Authentik holds, from the household's own connection. Avatars
are now drawn from initials alone, an image made on the Pi. That is one of
Authentik's own settings, which no blueprint can reach, so
`authentik-blueprints.sh` sets it beside impersonation, `make smoke` reports
a change and `make reload` puts it back. In the box, the setting changed by
hand was reported and set back, and a member's avatar came back as a `data:`
image.

### 3. Authentik's pages could load an image from anywhere: fixed

`authentik-csp` took the guide's `img-src https: data:`. Its `connect-src`
keeps a page with something injected into it from sending what it reads
anywhere but Authentik, yet an image's address could carry the same to any
HTTPS host. Images now come from Authentik and `data:` alone. Avatars are
`data:` images (finding 2), and the providers' buttons and the brand's logo
are Authentik's own files. No application has an icon by link. `validate.sh`
fails any other source of images, and a plant of the old policy failed it.
In Chromium, through the test Traefik, a member signed in from name to
library, and no page had an image refused, the admin and user interfaces
included (§7bh). An icon given to an application by link will not draw:
upload it instead.

### 4. An app password at the outpost: held

An app password signs in without the second factor wherever Authentik takes
one. The embedded outpost takes one as Basic in an `Authorization` header,
whatever `intercept_header_auth` says (`src/outpost/proxy/auth.rs` at
2026.8.7). The gateway's forward auth sends the outpost the cookie and the
user agent alone (`authRequestHeaders`), and no route hands a client the
outpost's `/auth/` endpoints. Run in the box with an app password of
akadmin's:

- Through Traefik to a route on `chain-authenticated`, Basic and Bearer were
  both sent to sign in, as a request with no credential was.
- Straight to the outpost from Traefik's address, Basic came back 200 as
  akadmin, `gateway-admins` among its groups. Bearer was sent to sign in, as
  an app password is no OAuth token.
- Straight to the outpost from any other address, the outpost ignored
  `X-Forwarded-Host` and answered 404.

So the header list is what holds, and `validate.sh` fails a list that names
`Authorization`, or one left empty, which sends every header. Authentik's
server is out of reach of the LAN, WireGuard and the DMZ (finding 7).

### 5. Tokens and app passwords, reviewed by hand: held

An API token reaches Authentik's API, and an app password its token endpoint
and the outpost, without the second factor. No blueprint makes either, and
the gateway's scripts reach Authentik through `ak shell` in the worker,
never a token. So a working gateway holds one token, the embedded outpost's
own, which Authentik makes and manages. In the box, once the app password
above was deleted, the list held that one and the run's own administrator
token, nothing else.

Any other was made by someone, under **Directory**, **Tokens and App
passwords** in the admin interface or in a member's own settings. To list
them, from the gateway's directory on the Pi:

```sh
../tools/stack.sh . exec authentik-worker ak shell <<'PY'
from authentik.core.models import Token
for t in Token.objects.select_related("user").order_by("intent"):
    print(t.intent, t.identifier, t.user.username, t.expires, t.managed)
PY
```

Delete one that `managed` leaves empty and no one can account for. Give any
that must stay an expiry, and make it again under an account outside
`gateway-admins`, so that it reaches less of the API.

### 6. The initial-setup flow: held

With its bootstrap values set, as the gateway's are, Authentik records
itself set up at its first start (`core/setup/signals.py` at 2026.8.7), and
its initial-setup flow admits only a visit begun at `/setup`. In the box,
`/setup` sent the browser to the sign-in page and answered HEAD with 503,
and the flow itself turned away a visit made straight to it. akadmin, the
bootstrap account, keeps a password and no second factor until its first
sign-in enrols one, and `make smoke` says so until then.

### 7. What reaches what, run: held

gateway.nft, rendered from the fixtures, was loaded into network namespaces
standing in for the Pi, a LAN device, a VM, an internet address, a DMZ host,
a WireGuard peer and the containers, with rules of the run's own standing in
for Podman's port forwarding and masquerade. Of 57 connections, each wanted
open or refused, all went as wanted once finding 1 was fixed.

| From | Reaches | Refused |
|---|---|---|
| A LAN device | Traefik, AdGuard, Squid, the Pi's SSH, wg-easy's page and the DMZ's hosts, which the LAN administers | Traefik and Authentik at their container addresses, Postgres and WireGuard peers |
| A VM | Traefik | The Pi's SSH and wg-easy's page |
| The internet, as a forward on the router would bring it | WireGuard | Traefik, AdGuard, Squid and the Pi's SSH |
| A DMZ host | Traefik at either of the Pi's addresses, AdGuard at its LAN address and the internet | DNS at the Pi's DMZ address or outside, LAN hosts, VMs, the router, WireGuard peers, Authentik, Squid, the Pi's SSH and CGNAT addresses |
| A WireGuard peer | Traefik, AdGuard and the internet | LAN hosts, VMs, DMZ hosts, Authentik, Squid, the Pi's SSH and wg-easy's page |
| A container | wg-easy's page, and VMs' apps, DMZ hosts and the internet as the Pi | The router, the Pi's SSH, WireGuard peers and CGNAT addresses. One on an internal network reached nothing, its own bridge's address included |

The bed's limit is its stand-ins: on the Pi, netavark's own rules forward
the published ports. `validate.sh` walks the same rendered rules at every
change.

## What else was weighed

- **The containers reach the LAN and the DMZ as the Pi.** Traefik must reach
  the VMs and the DMZ's hosts, and Uptime Kuma, Homepage and Dozzle the VMs,
  so the containers' way out is open to both. Any of them, Authentik's among
  them, reaches a VM's app from the Pi's address. None of those apps lets
  that address in on its own. The *arrs ask for their own login from every
  address (media's `stacks/vpn.yaml`). qBittorrent's bypass for local
  addresses stays off, which media's `make smoke` checks. The Dozzle agents
  answer the gateway's Dozzle by its certificate alone. Narrowing the way
  out container by container would need each one's address pinned (AGENTS.md
  §5), and was left.
- **SSH and wg-easy's own page answer the whole LAN** until
  `TRUSTED_ADMIN_NARROW=1` narrows both to `ADMIN_SUBNET` (`.env.example`).
  SSH takes keys alone and wg-easy keeps its own login, so the narrowing
  stays the household's to make, and is worth making once the
  administrators' machines have reserved addresses.
- **The DMZ reaching Traefik at all.** Every route turns it away, and
  CrowdSec sees it there first, a tripwire for a DMZ host gone bad
  (`middlewares.yaml.tmpl`).
- **`frame-ancestors 'none'`** where the guide has `'self'`, which the flow
  executor uses for SAML's POST binding. No provider here is SAML, and every
  flow drew in the tests (the gateway's decisions row on the policy).
- **Inline script on Authentik's pages**, which they need, so the policy
  bounds what a page with something injected into it can load and send, not
  whether that runs. A nonce would have to come from Authentik, which sets
  none.
- **Script built from a string on Authentik's pages**, which the guide
  leaves out too. The admin interface draws its documentation panels by
  running MDX in the page (`ak-mdx`), so those panels stay blank, the
  Applications page's side panel among them, and the rest of both interfaces
  drew. A panel of help text is not worth letting an injected page run
  whatever it builds. Later that day the admin interface's page alone was
  allowed it, under a policy of its own, so that its panels draw. The
  sign-in, every other flow and the user interface keep this one, where an
  injected page would meet the household (the gateway's records, §7bj).
