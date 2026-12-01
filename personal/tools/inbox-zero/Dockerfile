# Inbox Zero as the couple run it: upstream's image with the settings its
# pages carry written in at build, and two helpers of the estate's own beside
# it, all run as the stack's account on a read-only root.
#
# Upstream builds its pages with a placeholder for each NEXT_PUBLIC_ setting
# and rewrites them, in place, at every start (docker/scripts/start.sh at
# 2.30.0). A read-only root refuses that, so this build runs upstream's own
# rewrite once, with the origin the household reaches it at. The image then
# holds that origin: tools/images.sh builds it on the VM for the domain .env
# names. stacks/inbox.yaml gives the server the same values, which it reads
# at run time: make validate holds the two together.
#
# kv.mjs answers the HTTP protocol Inbox Zero's Redis client speaks from the
# stack's Valkey, and relay.mjs pulls Gmail's notifications and makes the
# scheduled calls, so nothing outside reaches the VM. Their tests run in the
# build, so an image whose helpers fail them is never made.
# stacks/inbox.yaml builds this as personal-inbox-zero, tagged with the
# release upstream names: move the two together.
FROM ghcr.io/elie222/inbox-zero:2.30.0@sha256:e9970c499a79b8a15bbab21363d1b87ea247c75b2721f036c7cee0e2c78d1fcc AS upstream

# The origin the household reaches Inbox Zero at, https://inbox.${DOMAIN}.
ARG ORIGIN

# The site stage rewrites. The image is upstream's with only the files that
# stage changed copied over it. The build fails when the origin is not an
# HTTPS address, when the pages hold no placeholder, as a release that dropped
# the scheme would, or when one is left after the rewrite. Each file and its
# directories keep the owner and mode upstream gave them.
FROM upstream AS site
ARG ORIGIN
RUN set -eu; \
    case "${ORIGIN}" in https://?*) ;; *) echo "ORIGIN is '${ORIGIN}', not the https address Inbox Zero is reached at" >&2; exit 1 ;; esac; \
    cd /app; \
    grep -rlE 'NEXT_PUBLIC_[A-Z0-9_]+_PLACEHOLDER' apps/web/.next apps/web/public > /tmp/files || true; \
    if [ ! -s /tmp/files ]; then echo "the pages hold no placeholder: is this the release it was written for?" >&2; exit 1; fi; \
    NEXT_PUBLIC_BASE_URL="${ORIGIN}" \
    NEXT_PUBLIC_BYPASS_PREMIUM_CHECKS=true \
    NEXT_PUBLIC_WEBHOOK_ACTION_ENABLED=false \
    NEXT_PUBLIC_DIGEST_ENABLED=false \
      sh docker/scripts/replace-next-public-placeholders.sh > /dev/null; \
    left="$(grep -rlE 'NEXT_PUBLIC_[A-Z0-9_]+_PLACEHOLDER' apps/web/.next apps/web/public || true)"; \
    if [ -n "${left}" ]; then echo "placeholders left after the rewrite:" >&2; echo "${left}" >&2; exit 1; fi; \
    while IFS= read -r f; do mkdir -p "/out/app/${f%/*}"; cp -p "${f}" "/out/app/${f}"; done < /tmp/files; \
    cd /out; \
    find . -type d | while IFS= read -r d; do \
      o="/${d#.}"; \
      if [ -d "${o}" ]; then chown "$(stat -c %u:%g "${o}")" "${d}"; chmod "$(stat -c %a "${o}")" "${d}"; fi; \
    done

# The helpers' tests, on the Node and the ioredis this image carries. The
# build fails if either has moved.
FROM upstream AS helpers
COPY kv.mjs relay.mjs /opt/estate/
COPY test /opt/estate/test
RUN set -eu; \
    node -e 'require("module").createRequire("/app/apps/worker/package.json")("ioredis")'; \
    node --test /opt/estate/test/*.test.mjs > /tmp/test.log 2>&1 || { cat /tmp/test.log >&2; exit 1; }

FROM upstream
COPY --from=site /out/ /
COPY --from=helpers /opt/estate/kv.mjs /opt/estate/relay.mjs /opt/estate/
# The server starts once every migration has applied. Upstream's start goes
# on without them (docker/scripts/start.sh at 2.30.0), and would serve a
# schema older than its code.
CMD ["sh", "-c", "/app/docker/scripts/migrate.sh && exec node apps/web/server.js"]
