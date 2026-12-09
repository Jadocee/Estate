# Aurral as the household runs it: upstream's image without cloudflared.
# For a listen link with files, a friend's grant or a lounge, Aurral starts
# a Cloudflare quick tunnel to its own port (backend/services/shareLinks/
# tunnel.ts at v3.3.0), which would reach Aurral from the internet past the
# gateway, its sign-in and its LAN rule. Without the program, Aurral marks
# the tunnel unavailable and runs on. The build fails if upstream no longer
# puts cloudflared where it is removed from, or if any other copy is still
# on PATH. Nothing is fetched to build it. stacks/library.yaml builds this
# as media-aurral, tagged with the release upstream names: move the two
# together.
FROM ghcr.io/lklynet/aurral:3.3.0@sha256:8804166fbf0131594d357c0474794d2428100dc9e5055d026bbc7c90e2343c32 AS upstream

FROM upstream
RUN set -eu; \
    f=/usr/local/bin/cloudflared; \
    if [ ! -x "$f" ]; then echo "$f is missing: is this the release it was written for?" >&2; exit 1; fi; \
    rm -f "$f"; \
    if command -v cloudflared >/dev/null 2>&1; then echo "cloudflared is still on PATH at $(command -v cloudflared)" >&2; exit 1; fi
