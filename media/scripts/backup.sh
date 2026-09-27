#!/usr/bin/env bash
# Backs up CONFIG_ROOT to BACKUP_DEST, without stopping anything:
#   every SQLite database through SQLite's online backup API,
#   each Postgres database through pg_dump,
#   the rest of the tree as files.
#
# Never the library. It is re-obtainable, and too large to copy nightly beside
# the rest; Proxmox backs up the VM's disks, and docs/05-operations.md says
# which of them to exclude.
#
# A live database file is not copied with the rest. Read in one pass while the
# application writes, it collects pages from different transactions and can
# restore to something that does not open - or, worse, to something that
# opens and is wrong.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

require_root
load_env "${ROOT}/.env"
python3 -c 'import sqlite3' 2>/dev/null || { echo "python3 with sqlite3 is required." >&2; exit 1; }

stamp="$(date +%Y%m%d-%H%M%S)"
install -d -m 0700 "${BACKUP_DEST}"
stage="$(mktemp -d "${BACKUP_DEST}/.staging-XXXXXX")"
trap 'rm -rf "${stage}"' EXIT
mkdir -p "${stage}/sqlite" "${stage}/postgres"

# Directories whose contents are caches, logs or regenerated on demand. The
# Postgres data directories are here because they are dumped instead, and
# rendered/ because every `up` writes it again from .env.
EXCLUDES=(cache Cache logs log transcodes MediaCover ipc-socket rendered jellystat-db dispatcharr/db)

python3 - "${CONFIG_ROOT}" "${stage}/sqlite" "${stage}/live.list" "${EXCLUDES[@]}" <<'SNAP'
import os, sqlite3, sys

src_root, out_root, live_list, *excluded = sys.argv[1:]
skip_names = {e for e in excluded if "/" not in e}
skip_paths = {os.path.join(src_root, e) for e in excluded if "/" in e}
taken = failed = 0
live = []

for dirpath, dirnames, filenames in os.walk(src_root):
    dirnames[:] = [d for d in dirnames
                   if d not in skip_names and os.path.join(dirpath, d) not in skip_paths]
    for name in filenames:
        path = os.path.join(dirpath, name)
        if os.path.islink(path):
            continue
        try:
            with open(path, "rb") as fh:
                if fh.read(16) != b"SQLite format 3\x00":
                    continue
        except OSError:
            continue
        rel = "./" + os.path.relpath(path, src_root)
        live += [rel + suffix for suffix in ("", "-wal", "-shm", "-journal")]
        # The *arrs' log databases are large and worthless after a restore.
        if name == "logs.db":
            continue
        dest = os.path.join(out_root, os.path.relpath(path, src_root))
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        try:
            # mode=ro: the plain form creates a missing file, so a wrong path
            # would yield an empty database that passes every check below.
            src = sqlite3.connect(f"file:{path}?mode=ro", uri=True, timeout=100)
            dst = sqlite3.connect(dest)
            src.backup(dst, pages=-1)
            verdict = dst.execute("PRAGMA quick_check").fetchone()[0]
            dst.close()
            src.close()
            if verdict != "ok":
                raise sqlite3.DatabaseError(verdict)
            taken += 1
        except sqlite3.Error as exc:
            print(f"FAIL {os.path.relpath(path, src_root)}: {exc}", file=sys.stderr)
            failed += 1

with open(live_list, "w") as fh:
    fh.write("\n".join(live) + "\n")
print(f"sqlite: {taken} databases snapshotted, {failed} failed")
sys.exit(1 if failed else 0)
SNAP

running() { [[ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" == "true" ]]; }
if running media-jellystat-db; then
  docker exec media-jellystat-db pg_dump -U jfstat -d jfstat -Fc > "${stage}/postgres/jellystat.dump"
  echo "postgres: jellystat dumped"
fi
if running media-dispatcharr; then
  # The bundled server trusts its own Unix socket.
  docker exec media-dispatcharr pg_dump -h /var/run/postgresql -U dispatch -d dispatcharr -Fc \
    > "${stage}/postgres/dispatcharr.dump"
  echo "postgres: dispatcharr dumped"
fi

tar_excludes=()
for e in "${EXCLUDES[@]}"; do
  if [[ "${e}" == */* ]]; then
    tar_excludes+=("--exclude=./${e}")
  else
    tar_excludes+=("--exclude=${e}")
  fi
done
# The live database files are left out by exact path - exactly the ones the
# snapshot step found, so a *.db file that is not SQLite is still archived.
tar -C "${CONFIG_ROOT}" "${tar_excludes[@]}" \
    --no-wildcards --exclude-from="${stage}/live.list" \
    -cf "${stage}/config.tar" .
rm -f "${stage}/live.list"

# .env holds every credential in the stack. With an age recipient it travels
# encrypted; without one, only the variable names are recorded, so a restore
# knows what it has to supply.
if [[ -n "${BACKUP_AGE_RECIPIENT:-}" ]] && command -v age >/dev/null; then
  age -r "${BACKUP_AGE_RECIPIENT}" -o "${stage}/env.age" "${ROOT}/.env"
else
  grep -oE '^[A-Za-z_][A-Za-z0-9_]*' "${ROOT}/.env" > "${stage}/env.names"
  echo "note: .env NOT included - set BACKUP_AGE_RECIPIENT (and install age) to encrypt it in"
fi

(cd "${stage}" && find . -type f ! -name MANIFEST -print0 | sort -z | xargs -0 sha256sum > MANIFEST)
archive="${BACKUP_DEST}/media-${stamp}.tar.gz"
tar -C "${stage}" -czf "${archive}.partial" .
mv "${archive}.partial" "${archive}"
chmod 0600 "${archive}"
echo "wrote ${archive} ($(du -h "${archive}" | cut -f1))"

mapfile -t old < <(find "${BACKUP_DEST}" -maxdepth 1 -name 'media-*.tar.gz' -printf '%f\n' | sort -r | tail -n +$(( BACKUP_KEEP + 1 )))
for f in "${old[@]}"; do
  rm -f "${BACKUP_DEST}/${f}"
  echo "pruned ${f}"
done
