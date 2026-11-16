#!/usr/bin/env bash
# The images a directory builds from its own Dockerfiles: pulled from the
# estate's registry when CI has published them for exactly these inputs, and
# built here when it has not, as before.
#
#   tools/images.sh <dir>           pull each enabled one, or build it
#   tools/images.sh <dir> --list    name each one, with the reference its inputs give
#   tools/images.sh <dir> --push    CI on dev and main: build and publish each one
#                                   not yet published
#   tools/images.sh <dir> --build   CI on a pull request into main: build the
#                                   ones --push would, and publish none
#
# An image's reference is IMAGE_REGISTRY/<name>:<tag>-<inputs>, where <inputs>
# is a hash of its Dockerfile's directory, file by file, its build arguments as
# Compose resolves them from .env, and the platform it runs on. The same inputs
# give the same reference wherever it is worked out, so a host pulls only what
# CI built from the files the host has; anything else is built here. A
# reference is written once, by CI on dev or main, and never replaced; a pull
# request into main builds what it would publish, so a release that breaks a
# patch fails there.
#
# .env may set IMAGE_REGISTRY (ghcr.io/jadocee/selfhost-gateway unless it
# does), and GHCR_USER and GHCR_TOKEN, a token that reads packages and nothing
# else; with no token, every image is built here. The token goes to docker
# login on stdin, never in an argument.
set -euo pipefail

dir="$(cd "${1:?usage: tools/images.sh <dir> [--list|--push|--build]}" && pwd)"
mode="${2:-pull}"
case "${mode}" in pull|--list|--push|--build) ;; *) echo "usage: tools/images.sh <dir> [--list|--push|--build]" >&2; exit 2 ;; esac
cd "${dir}"

# The value .env gives a key, the last line's, as Compose reads it.
env_value() { sed -n "s/^$1=//p" .env 2>/dev/null | tail -n1; }

registry="${IMAGE_REGISTRY:-$(env_value IMAGE_REGISTRY)}"
registry="${registry:-ghcr.io/jadocee/selfhost-gateway}"
case "$(basename "${dir}")" in
  gateway|standby) platform=linux/arm64 ;;
  *) platform=linux/amd64 ;;
esac

# Every service Compose would build: with --push or --build all of them,
# every profile on; otherwise those COMPOSE_PROFILES enables. One line each:
# service, local image, reference, context, then the build arguments as
# KEY=VALUE.
profiles=()
[[ "${mode}" == --push || "${mode}" == --build ]] && profiles=(--profile '*')
plan="$(docker compose "${profiles[@]}" config --format json | REGISTRY="${registry}" PLATFORM="${platform}" python3 -c "$(cat <<'PY'
import hashlib, json, os, sys

model = json.load(sys.stdin)
registry, platform = os.environ["REGISTRY"], os.environ["PLATFORM"]
for name, svc in sorted((model.get("services") or {}).items()):
    build = svc.get("build")
    if not build or not svc.get("image"):
        continue
    context = build["context"]
    args = {k: "" if v is None else str(v) for k, v in (build.get("args") or {}).items()}
    h = hashlib.sha256()
    h.update(("image %s\nplatform %s\n" % (svc["image"], platform)).encode())
    for k in sorted(args):
        h.update(("arg %s=%s\n" % (k, args[k])).encode())
    files = []
    for root, dirs, names in os.walk(context):
        dirs.sort()
        files += [os.path.join(root, n) for n in names]
    for path in sorted(files, key=lambda p: os.path.relpath(p, context)):
        with open(path, "rb") as fh:
            h.update(("file %s %s\n" % (os.path.relpath(path, context), hashlib.sha256(fh.read()).hexdigest())).encode())
    local = svc["image"]
    repo, _, tag = local.rpartition(":")
    print("\t".join([name, local, "%s/%s:%s-%s" % (registry, repo, tag, h.hexdigest()[:12]), context]
                    + ["%s=%s" % (k, args[k]) for k in sorted(args)]))
PY
)")"

if [[ -z "${plan}" ]]; then
  echo "$(basename "${dir}"): builds no image here"
  exit 0
fi

if [[ "${mode}" == --list ]]; then
  cut -f1-3 <<<"${plan}"
  exit 0
fi

if [[ "${mode}" == --push || "${mode}" == --build ]]; then
  # The domain an image is built for is in its build arguments; one built for
  # the fixtures' would never be pulled by a host, so it is not published.
  publish=(--push)
  [[ "${mode}" == --build ]] && publish=()
  status=0
  while IFS=$'\t' read -r name local ref context args; do
    if [[ "${args}" == *fixture.test* ]]; then
      echo "skip ${name}: its build arguments name the fixtures' domain; set ESTATE_DOMAIN to $([[ "${mode}" == --push ]] && echo publish || echo build) it"
      continue
    fi
    if docker buildx imagetools inspect "${ref}" >/dev/null 2>&1; then
      echo "published already: ${ref}"
      continue
    fi
    build_args=()
    if [[ -n "${args}" ]]; then
      IFS=$'\t' read -r -a pairs <<<"${args}"
      for kv in "${pairs[@]}"; do build_args+=(--build-arg "${kv}"); done
    fi
    echo "building ${name} for ${platform} as ${ref}$([[ "${mode}" == --build ]] && echo ', publishing nothing')"
    docker buildx build --platform "${platform}" "${build_args[@]}" --tag "${ref}" "${publish[@]}" "${context}" || status=1
  done <<<"${plan}"
  exit "${status}"
fi

user="$(env_value GHCR_USER)"
token="$(env_value GHCR_TOKEN)"
logged_in=0
if [[ -n "${user}" && -n "${token}" ]]; then
  if docker login "${registry%%/*}" -u "${user}" --password-stdin <<<"${token}" >/dev/null 2>&1; then
    logged_in=1
  else
    echo "note: could not log in to ${registry%%/*} as ${user}; every image is built here" >&2
  fi
fi

while IFS=$'\t' read -r name local ref context args; do
  if docker image inspect "${ref}" >/dev/null 2>&1; then
    docker tag "${ref}" "${local}"
    echo "${name}: ${local} is ${ref}, already here"
  elif [[ ${logged_in} -eq 1 ]] && docker pull -q "${ref}" >/dev/null 2>&1; then
    docker tag "${ref}" "${local}"
    echo "${name}: ${local} pulled as ${ref}"
  else
    echo "${name}: building ${local} here$([[ ${logged_in} -eq 1 ]] && echo ", the registry has none for these inputs")"
    docker compose build --quiet "${name}"
    docker tag "${local}" "${ref}"
  fi
done <<<"${plan}"
