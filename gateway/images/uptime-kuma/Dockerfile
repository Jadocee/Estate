# Uptime Kuma as the gateway runs it: upstream's image with the font of
# country flags its page adds, wherever the system draws no flags, served by
# Kuma itself at /assets/TwemojiCountryFlags.woff2 instead of asked of
# cdn.jsdelivr.net (country-flag-emoji-polyfill's default address, called
# with none in dist/assets/index-*.js at 2.5.12, AGENTS.md §4, chain-status).
# The font is the copy upstream's image already carries in node_modules, so
# nothing is fetched to build it, and each pre-compressed copy of a changed
# script, which Kuma serves first, is made again from the changed script.
# stacks/observability.yaml builds this as gw-uptime-kuma, tagged with the
# release upstream names: move the two together.
FROM docker.io/louislam/uptime-kuma:2.5.12-slim-rootless@sha256:212d2131952eded9b2508620455f15f5c2c85c262aafd23b97a7447c53e1d1bc AS upstream

# The site stage rewrites. The image is upstream's with only the files that
# stage added or changed copied over it.
FROM upstream AS site

# The build fails if the page no longer asks jsDelivr for that font alone,
# if the font is missing, or if any file of Kuma's page, compressed or not,
# still names jsDelivr. Every file and directory written keeps the owner and
# mode upstream gave it, since the copy below sets both on the directories
# it lands in.
USER root
RUN set -eu; \
    dist=/app/dist; \
    font=/app/node_modules/country-flag-emoji-polyfill/dist/TwemojiCountryFlags.woff2; \
    want='https://cdn\.jsdelivr\.net/npm/country-flag-emoji-polyfill@0\.1/dist/TwemojiCountryFlags\.woff2'; \
    test -s "$font"; \
    changed="$(find "$dist" -type f \( -name '*.js' -o -name '*.html' -o -name '*.css' \) -print | xargs -r grep -l 'cdn\.jsdelivr\.net' || true)"; \
    if [ -z "$changed" ]; then echo "no file of the page names jsDelivr: is this the release it was written for?" >&2; exit 1; fi; \
    for f in $changed; do \
      if grep -o 'cdn\.jsdelivr\.net[^"`'"'"' )]*' "$f" | grep -qv '^cdn\.jsdelivr\.net/npm/country-flag-emoji-polyfill@0\.1/dist/TwemojiCountryFlags\.woff2$'; then \
        echo "$f asks jsDelivr for more than the flag font:" >&2; grep -o 'cdn\.jsdelivr\.net[^"`'"'"' )]*' "$f" | sort -u >&2; exit 1; \
      fi; \
    done; \
    echo "$changed" | xargs sed -i "s#${want}#/assets/TwemojiCountryFlags.woff2#g"; \
    for f in $changed; do \
      node -e 'const fs = require("fs"), z = require("zlib"), f = process.argv[1], b = fs.readFileSync(f); \
        if (fs.existsSync(f + ".br")) fs.writeFileSync(f + ".br", z.brotliCompressSync(b, { params: { [z.constants.BROTLI_PARAM_QUALITY]: 11, [z.constants.BROTLI_PARAM_SIZE_HINT]: b.length } })); \
        if (fs.existsSync(f + ".gz")) fs.writeFileSync(f + ".gz", z.gzipSync(b, { level: 9 }));' "$f"; \
    done; \
    left="$(find "$dist" -type f \( -name '*.js' -o -name '*.html' -o -name '*.css' \) -print | xargs -r grep -l 'cdn\.jsdelivr\.net' || true)"; \
    for f in $(find "$dist" -type f -name '*.gz'); do zcat "$f" | grep -q 'cdn\.jsdelivr\.net' && left="$left $f"; done; \
    for f in $(find "$dist" -type f -name '*.br'); do node -e 'process.stdout.write(require("zlib").brotliDecompressSync(require("fs").readFileSync(process.argv[1])))' "$f" | grep -q 'cdn\.jsdelivr\.net' && left="$left $f"; done; \
    if [ -n "$(echo $left)" ]; then echo "still naming jsDelivr:" >&2; echo "$left" >&2; exit 1; fi; \
    mkdir -p "/out$dist/assets"; \
    cp -p "$font" "/out$dist/assets/TwemojiCountryFlags.woff2"; \
    chown "$(stat -c %u:%g "$dist/assets")" "/out$dist/assets/TwemojiCountryFlags.woff2"; \
    chmod 0644 "/out$dist/assets/TwemojiCountryFlags.woff2"; \
    for f in $changed; do \
      mkdir -p "/out${f%/*}"; cp -p "$f" "/out$f"; \
      for c in "$f.br" "$f.gz"; do if [ -f "$c" ]; then cp -p "$c" "/out$c"; fi; done; \
    done; \
    cd /out; \
    find . -type d | while read -r d; do \
      o="/${d#.}"; \
      if [ -d "$o" ]; then chown "$(stat -c %u:%g "$o")" "$d"; chmod "$(stat -c %a "$o")" "$d"; fi; \
    done

FROM upstream
COPY --from=site /out/ /
