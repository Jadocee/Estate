# BentoPDF as the household runs it: upstream's self-hosted image, with every
# file its tools would fetch from cdn.jsdelivr.net served from the image
# instead (AGENTS.md section 5). Each package below is npm's own tarball,
# which Docker fetches and checks against its sha256 before any step runs
# (the sha512 npm publishes for it was checked when the sum was taken), so no
# step here reaches the network. stacks/tools.yaml builds this as
# apps-bentopdf, tagged with the release upstream names: move the two
# together, with the packages that release names. bentopdfteam is the Docker
# Hub account upstream publishes to, with the digests of
# ghcr.io/alam00000/bentopdf-simple; bentopdf/bentopdf-simple stopped at 1.x.
FROM docker.io/bentopdfteam/bentopdf-simple:2.8.11 AS upstream

# The site stage unpacks and rewrites; the image is upstream's with only the
# files that stage added or changed copied over it, so no tarball is a layer.
FROM upstream AS site

# The origin the household reaches BentoPDF at, https://pdf.${DOMAIN}, which
# replaces jsDelivr's in every address its scripts load from.
ARG ORIGIN

# The PDF engines (src/js/utils/wasm-provider.ts at 2.8.11).
ADD --checksum=sha256:cd093f8824761031cae51a5f4f7b47e34030e7a000e09030b7871a11a52e73a0 https://registry.npmjs.org/@bentopdf/pymupdf-wasm/-/pymupdf-wasm-0.11.16.tgz /tmp/npm/@bentopdf/pymupdf-wasm@0.11.16.tgz
ADD --checksum=sha256:b6f60fa98798d422f9eee421134c158bb8840fb705b6f3e1a29bf1f9dcd983f3 https://registry.npmjs.org/@bentopdf/gs-wasm/-/gs-wasm-0.1.1.tgz /tmp/npm/@bentopdf/gs-wasm@0.1.1.tgz
ADD --checksum=sha256:5ab11947165b4e19111931f30593528f73253c09732f5f3deb4608fd524574de https://registry.npmjs.org/coherentpdf/-/coherentpdf-2.5.5.tgz /tmp/npm/coherentpdf@2.5.5.tgz

# OCR: tesseract.js's worker and core where its defaults look, a v before the
# version, and English, the one language served.
ADD --checksum=sha256:9a93bf51c3387f945d10a24bf8b3a4bf2e45c7c7161b8242aafbaf9d3c4b606a https://registry.npmjs.org/tesseract.js/-/tesseract.js-7.0.0.tgz /tmp/npm/tesseract.js@v7.0.0.tgz
ADD --checksum=sha256:ba584355515eaff877552022853c0e71f2cb70466e759d1d6940484929718ee0 https://registry.npmjs.org/tesseract.js-core/-/tesseract.js-core-7.0.0.tgz /tmp/npm/tesseract.js-core@v7.0.0.tgz
ADD --checksum=sha256:c9bddf2e2f0a214ac7918f3f4a3caf45e09ce8674fe26662ae7787ac8927f7bb https://registry.npmjs.org/@tesseract.js-data/eng/-/eng-1.0.0.tgz /tmp/npm/@tesseract.js-data/eng.tgz

# The editor: EmbedPDF's PDFium and the Noto fonts it falls back to, every
# weight of each script (src/js/config/editor-fonts.ts at 2.8.11).
ADD --checksum=sha256:ba712c7734292b0196d3530eac89fc067a38d9604679c0ea0acce84121db7173 https://registry.npmjs.org/@embedpdf/pdfium/-/pdfium-2.9.1.tgz /tmp/npm/@embedpdf/pdfium@2.9.1.tgz
ADD --checksum=sha256:474d091abd00f943422546462277ad3a3f29fdb4f44019a575888d5d8b763f18 https://registry.npmjs.org/@embedpdf/fonts-latin/-/fonts-latin-1.0.0.tgz /tmp/npm/@embedpdf/fonts-latin@1.0.0.tgz
ADD --checksum=sha256:589e6a5f2168430b4ae5a46bfdc4606f1798f5c06be5a2369ab89f75b804a0ad https://registry.npmjs.org/@embedpdf/fonts-sc/-/fonts-sc-1.0.0.tgz /tmp/npm/@embedpdf/fonts-sc@1.0.0.tgz
ADD --checksum=sha256:3627a6a23f0cb07dca9a72db07e2e47afb15b934b850529367458b64b322e8a4 https://registry.npmjs.org/@embedpdf/fonts-tc/-/fonts-tc-1.0.0.tgz /tmp/npm/@embedpdf/fonts-tc@1.0.0.tgz
ADD --checksum=sha256:df8af067c031e5dea31dab7105bf01560cccfe007fe055d7d69b395fc1526b58 https://registry.npmjs.org/@embedpdf/fonts-jp/-/fonts-jp-1.0.0.tgz /tmp/npm/@embedpdf/fonts-jp@1.0.0.tgz
ADD --checksum=sha256:c6e93dac723b37c743af2007fb3e18ac9ce8dce10f65beb100b3c8327571fcec https://registry.npmjs.org/@embedpdf/fonts-kr/-/fonts-kr-1.0.0.tgz /tmp/npm/@embedpdf/fonts-kr@1.0.0.tgz
ADD --checksum=sha256:6877696b89128ba8c488c96456f80dc0a5154d6ea9530148e0ba515fb6b88046 https://registry.npmjs.org/@embedpdf/fonts-arabic/-/fonts-arabic-1.0.0.tgz /tmp/npm/@embedpdf/fonts-arabic@1.0.0.tgz
ADD --checksum=sha256:af0780c63bf2058337fddce3059722811f992137e66537383881a0da3923aac2 https://registry.npmjs.org/@embedpdf/fonts-hebrew/-/fonts-hebrew-1.0.0.tgz /tmp/npm/@embedpdf/fonts-hebrew@1.0.0.tgz

# Each tarball unpacks to /npm/<package>@<version>/, the path jsDelivr serves
# it at, so one rewrite of the origin moves every address: the site's, those
# inside tesseract.js's worker, and the service worker's. The policy then
# drops jsDelivr, so a browser refuses any address the rewrite missed. The
# build fails if any file but documentation still names it, or if a package
# here is one no script asks for. The service worker's cache takes a name of
# its own, so a browser that kept upstream's files under the same names
# drops them, and for a file it lacks it asks nginx again rather than take
# the browser's copy, which nginx lets it keep for a year.
USER root
RUN set -eu; \
    case "${ORIGIN:-}" in */) bad=1 ;; https://?*|http://?*) bad= ;; *) bad=1 ;; esac; \
    if [ -n "$bad" ]; then echo "ORIGIN must be the site's own origin, no path, not '${ORIGIN:-}'" >&2; exit 1; fi; \
    html=/usr/share/nginx/html; \
    cd /tmp/npm; \
    for t in $(find . -name '*.tgz'); do \
      d="$html/npm/${t#./}"; d="${d%.tgz}"; mkdir -p "$d"; tar -xzf "$t" -C "$d" --strip-components=1; \
    done; \
    find "$html/npm" -type d -exec chmod 0755 {} +; \
    find "$html/npm" -type f -exec chmod 0644 {} +; \
    changed="$(find "$html" -path "$html/docs" -prune -o -type f \( -name '*.js' -o -name '*.mjs' -o -name '*.cjs' -o -name '*.html' -o -name '*.json' \) -print \
      | xargs -r grep -l 'https://cdn\.jsdelivr\.net' || true)"; \
    echo "$changed" | xargs -r sed -i "s#https://cdn\.jsdelivr\.net#${ORIGIN}#g"; \
    sed -i -E 's# https://cdn\.jsdelivr\.net[^ ;"]*##g' /etc/nginx/security-headers.conf /etc/nginx/security-headers-docs.conf "$html/_headers"; \
    left="$(find "$html" /etc/nginx -path "$html/docs" -prune -o -type f ! -name '*.md' ! -name '*.map' ! -name '*.d.ts' -print \
      | xargs -r grep -l 'cdn\.jsdelivr\.net' || true)"; \
    if [ -n "$left" ]; then echo "still naming jsDelivr:" >&2; echo "$left" >&2; exit 1; fi; \
    for p in @bentopdf/pymupdf-wasm@0.11.16 @bentopdf/gs-wasm@0.1.1 coherentpdf@2.5.5 tesseract.js@v @embedpdf/pdfium@2.9.1 @embedpdf/fonts-; do \
      grep -rqF "${ORIGIN}/npm/$p" "$html/assets" || { echo "no script asks for $p" >&2; exit 1; }; \
    done; \
    grep -qF "${ORIGIN}/npm/tesseract.js-core@v" "$html/npm/tesseract.js@v7.0.0/dist/worker.min.js"; \
    grep -qF "${ORIGIN}/npm/@tesseract.js-data/" "$html/npm/tesseract.js@v7.0.0/dist/worker.min.js"; \
    sw="$html/sw.js"; \
    if [ "$(grep -c "^const CACHE_VERSION = 'bentopdf-v[0-9]*';\$" "$sw")" != 1 ] \
        || [ "$(grep -c '^async function cacheFirstStrategyWithDedup' "$sw")" != 1 ]; then \
      echo "$sw is not the shape its cache name and fetch were written for" >&2; exit 1; \
    fi; \
    sed -i -e "s#^const CACHE_VERSION = 'bentopdf-v\([0-9]*\)';\$#const CACHE_VERSION = 'bentopdf-v\\1-vm1';#" \
      -e "/^async function cacheFirstStrategyWithDedup/,/const networkResponse = await fetch(request);/ s#const networkResponse = await fetch(request);#const networkResponse = await fetch(request, { cache: 'no-cache' });#" "$sw"; \
    if [ "$(grep -c "cache: 'no-cache'" "$sw")" != 1 ] || ! grep -q "^const CACHE_VERSION = 'bentopdf-v[0-9]*-vm1';\$" "$sw"; then \
      echo "$sw did not take its cache name and fetch" >&2; exit 1; \
    fi; \
    mkdir -p "/out$html" /out/etc/nginx; \
    mv "$html/npm" "/out$html/npm"; \
    for f in $changed "$html/_headers" "$sw"; do \
      case "$f" in "$html/npm/"*) continue ;; esac; \
      mkdir -p "/out${f%/*}"; cp -p "$f" "/out$f"; \
    done; \
    cp -p /etc/nginx/security-headers.conf /etc/nginx/security-headers-docs.conf /out/etc/nginx/

FROM upstream
COPY --from=site /out/ /
