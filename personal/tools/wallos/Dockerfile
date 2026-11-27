# Wallos as the couple run it: upstream's image with its logo search asking
# GitHub, not cdn.jsdelivr.net, for the two icon collections it searches,
# selfh.st's icons and dashboard-icons, and their pictures
# (endpoints/logos/icon_search.php at 5.11.3: the indexes are fetched by
# Wallos, each result's picture by the browser that searched, and the one
# chosen by Wallos again). The same files, from each collection's main
# branch, on GitHub's raw host. Nothing is fetched to build it.
# stacks/subscriptions.yaml builds this as personal-wallos, tagged with the
# release upstream names: move the two together.
FROM docker.io/bellamy/wallos:5.11.3@sha256:84c3b218e144a1292b2be6ad2f0b9d620277e860d307c3cfa5aff3ee629aae17 AS upstream

# The site stage rewrites. The image is upstream's with only the file that
# stage changed copied over it.
FROM upstream AS site

# The build fails if the search no longer asks jsDelivr for both
# collections, or if any file of Wallos's still names jsDelivr afterwards.
# The file and its directories keep the owner and mode upstream gave them,
# since the copy below sets both on the directories it lands in.
RUN set -eu; \
    f=/var/www/html/endpoints/logos/icon_search.php; \
    for c in selfhst/icons homarr-labs/dashboard-icons; do \
      if ! grep -qF "https://cdn.jsdelivr.net/gh/$c/" "$f"; then \
        echo "$f no longer asks jsDelivr for $c: is this the release it was written for?" >&2; exit 1; \
      fi; \
    done; \
    sed -i \
      -e 's#https://cdn\.jsdelivr\.net/gh/selfhst/icons/#https://raw.githubusercontent.com/selfhst/icons/main/#g' \
      -e 's#https://cdn\.jsdelivr\.net/gh/homarr-labs/dashboard-icons/#https://raw.githubusercontent.com/homarr-labs/dashboard-icons/main/#g' "$f"; \
    left="$(grep -rl 'cdn\.jsdelivr\.net' /var/www/html || true)"; \
    if [ -n "$left" ]; then echo "still naming jsDelivr:" >&2; echo "$left" >&2; exit 1; fi; \
    mkdir -p "/out${f%/*}"; \
    cp -p "$f" "/out$f"; \
    cd /out; \
    find . -type d | while read -r d; do \
      o="/${d#.}"; \
      if [ -d "$o" ]; then chown "$(stat -c %u:%g "$o")" "$d"; chmod "$(stat -c %a "$o")" "$d"; fi; \
    done

FROM upstream
COPY --from=site /out/ /
