# The household ledger's job, built on the VM by `make household` and run by
# Compose (stacks/budget.yaml) as the stack's account, with a read-only root.
#
# Node 22 on Alpine, held there (scripts/check-tags.sh, HELD): the job is
# built and tested on it. @actual-app/api 26.9.0 asks for Node 20 or later,
# and 26.10.0 for 22, so the next server release needs no new base. Its one
# native module, better-sqlite3, installs a prebuilt binary for musl, so the
# image carries no compiler. The tag is pinned to a release, as every image in
# the stack is (AGENTS.md section 6).
FROM docker.io/library/node:22.23.3-alpine

WORKDIR /app
ENV NODE_ENV=production

# The lock file pins @actual-app/api to the server's exact version and every
# package beneath it; npm ci installs exactly that, or fails.
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund && npm cache clean --force

COPY src ./src

# Compose runs it as PUID:PGID; node is the image's own unprivileged account,
# for a run without Compose.
USER node
ENTRYPOINT ["node", "/app/src/main.js"]
