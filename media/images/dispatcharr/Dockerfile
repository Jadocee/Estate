# Dispatcharr as the household runs it: upstream's all-in-one image with
# Valkey in Redis's place. Upstream installs Redis 8.10.3 from Redis's own
# repository, and its uWSGI starts redis-server beside Celery and Daphne
# (docker/uwsgi.ini at v0.34.1). This build purges both Redis packages, puts
# Valkey's server and client in /usr/bin, built for Debian 13 and run here
# on Ubuntu 26.04's newer glibc, and has uWSGI start valkey-server. The
# redis-server and redis-cli names stay as links to Valkey's, for the
# development modes' uWSGI files. No step reaches the network.
# stacks/vpn.yaml builds this as media-dispatcharr, tagged with the release
# upstream names: move the two together.
FROM ghcr.io/dispatcharr/dispatcharr:0.34.1@sha256:3716ebb0aba133fe8b3d311505dc49966b7fddff742d9ab710ccd19d04658195 AS upstream

FROM docker.io/valkey/valkey:9.2.1-trixie@sha256:1b0f8bddc9e92cfb06880738844dcfab84133c7b6a4825f5379cfcd7b8d53c70 AS valkey

# The site stage writes what changes. The image is upstream's with Redis's
# packages purged and only the files that stage wrote copied over it.
FROM upstream AS site

COPY --from=valkey /usr/local/bin/valkey-server /usr/local/bin/valkey-cli /tmp/valkey/

# The build fails if uWSGI does not start Redis as this was written for, or
# if Valkey lacks a library the image holds. Every directory written keeps
# the owner and mode upstream gave it, since the copy below sets both on the
# directories it lands in.
RUN set -eu; \
    u=/app/docker/uwsgi.ini; \
    start='attach-daemon = redis-server --timeout $(REDIS_IDLE_TIMEOUT) --loglevel warning'; \
    if [ "$(grep -cxF "$start" "$u")" != 1 ]; then \
      echo "$u does not start Redis the way Valkey's swap was written for" >&2; exit 1; \
    fi; \
    mkdir -p /out/app/docker /out/usr/bin; \
    sed 's#^attach-daemon = redis-server #attach-daemon = valkey-server #' "$u" > /out/app/docker/uwsgi.ini; \
    chown --reference="$u" /out/app/docker/uwsgi.ini; chmod --reference="$u" /out/app/docker/uwsgi.ini; \
    grep -qxF 'attach-daemon = valkey-server --timeout $(REDIS_IDLE_TIMEOUT) --loglevel warning' /out/app/docker/uwsgi.ini; \
    install -m 0755 /tmp/valkey/valkey-server /tmp/valkey/valkey-cli /out/usr/bin/; \
    ln -s valkey-server /out/usr/bin/redis-server; \
    ln -s valkey-cli /out/usr/bin/redis-cli; \
    if ldd /out/usr/bin/valkey-server /out/usr/bin/valkey-cli | grep -F 'not found' >&2; then \
      echo "Valkey needs a library Dispatcharr's image lacks" >&2; exit 1; \
    fi; \
    /out/usr/bin/valkey-server --version; \
    cd /out; \
    find . -type d | while read -r d; do \
      o="/${d#.}"; \
      if [ -d "$o" ]; then chown "$(stat -c %u:%g "$o")" "$d"; chmod "$(stat -c %a "$o")" "$d"; fi; \
    done

FROM upstream
RUN dpkg --purge redis-server redis-tools
COPY --from=site /out/ /
