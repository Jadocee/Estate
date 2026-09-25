#!/usr/bin/env bash
# Reports which pinned images have moved on upstream.
#
# "Verify tags before deployment" was a convention nobody could act on without
# opening a dozen registry pages. This does it: every image in stacks/ and
# vms/media/ is looked up, and anything newer in the same shape as the pin is
# printed. It changes nothing — bumping a tag is a decision, not a chore.
#
# A '!' marks a candidate whose leading version component differs from the pin.
# Those are not drop-in: wg-easy 15 dropped the environment configuration this
# deployment relies on, and a Postgres major is a migration, not a tag.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1

command -v python3 >/dev/null || { echo "python3 is required." >&2; exit 1; }

# The whole value, not \S+: a guarded tag like ${VAR:?message with spaces}
# would otherwise be truncated at the first space, losing its closing brace and
# becoming permanently unresolvable - and therefore permanently unchecked.
grep -rhE '^[[:space:]]+image:[[:space:]]*' stacks/*.yaml vms/media/*.yaml |
  sed -E 's/^[[:space:]]*image:[[:space:]]*//; s/[[:space:]]+$//' |
  sort -u |
python3 -c '
import json, os, re, sys, urllib.error, urllib.request

TIMEOUT = 25
PAGES = 3


def fetch(url, headers=None):
    req = urllib.request.Request(url, headers=headers or {})
    with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
        return json.load(resp)


def hub_repo(repo):
    return repo if "/" in repo else "library/" + repo


def hub_has_tag(repo, tag):
    try:
        fetch("https://hub.docker.com/v2/repositories/%s/tags/%s" % (hub_repo(repo), tag))
        return True
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            return False
        raise


def hub_tags(repo, needle):
    """Docker Hub orders by upload time, and a repository publishing nightlies
    buries its releases. Filtering by the literal fragment of the pin is what makes
    the answer trustworthy rather than merely fast."""
    out = []
    for page in range(1, PAGES + 1):
        url = ("https://hub.docker.com/v2/repositories/%s/tags"
               "?page_size=100&page=%d&ordering=last_updated" % (hub_repo(repo), page))
        if needle:
            url += "&name=" + needle
        try:
            data = fetch(url)
        except urllib.error.HTTPError:
            break
        out += [r["name"] for r in data.get("results", [])]
        if not data.get("next"):
            break
    return out


def ghcr_tags(repo):
    token = fetch("https://ghcr.io/token?scope=repository:%s:pull" % repo)["token"]
    return fetch("https://ghcr.io/v2/%s/tags/list?n=2000" % repo,
                 {"Authorization": "Bearer " + token}).get("tags", [])


def shape(tag):
    """A regex matching tags built like this one: v1.6.4 -> v\\d+\\.\\d+\\.\\d+"""
    return re.compile("".join(
        r"\d+" if part.isdigit() else re.escape(part)
        for part in re.split(r"(\d+)", tag)
    ))


def literal(tag):
    """The longest alphabetic run in the tag, used to narrow the registry query."""
    words = re.findall(r"[A-Za-z]+", tag)
    return max(words, key=len) if words else ""


def version(tag):
    return tuple(int(n) for n in re.findall(r"\d+", tag))


# Tags written as ${VAR} are resolved from .env, falling back to .env.example
# so the check is useful before the gateway is configured.
env = {}
for path in (".env.example", ".env"):
    if os.path.exists(path):
        for line in open(path):
            if "=" in line and not line.lstrip().startswith("#"):
                k, _, v = line.strip().partition("=")
                env[k] = v

# Pins held deliberately. The reason lives beside the pin in the stack file and
# in AGENTS.md §5; this list only stops a decided question being re-asked daily.
HELD = {
    "ghcr.io/wg-easy/wg-easy": "v15 dropped the environment configuration this design uses",
    "postgres": "a major is a pg_upgrade once there is data, not a tag",
    "ubuntu/squid": "tracks the 26.04 LTS rock; a 26.10 or 27.04 track is an interim base, not a supported upgrade",
}

behind = 0
for line in sys.stdin:
    image = line.strip()
    if not image:
        continue
    image = re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)(?::[?+-][^}]*)?\}",
                   lambda m: env.get(m.group(1), m.group(0)), image)
    if "${" in image:
        # Never skip in silence: an image this cannot resolve is an image whose
        # pin nobody is checking, which is indistinguishable from a current one.
        print("  ?  %-46s unresolved variable - not checked" % image)
        behind += 1
        continue
    repo, _, tag = image.rpartition(":")
    if not repo:
        continue

    ghcr = repo.startswith("ghcr.io/")
    plain = repo.split("/", 1)[1] if repo.startswith(("lscr.io/", "docker.io/")) else repo

    try:
        if ghcr:
            tags = ghcr_tags(repo[len("ghcr.io/"):])
            present = tag in tags
        else:
            tags = hub_tags(plain, literal(tag))
            present = tag in tags or hub_has_tag(plain, tag)
    except Exception as exc:                       # noqa: BLE001 - report, continue
        print("  ?  %-46s could not query: %s" % (image, exc))
        continue

    if not present:
        print("  !! %-46s pinned tag does not exist upstream" % image)
        behind += 1
        continue

    rx = shape(tag)
    candidates = sorted({t for t in tags if rx.fullmatch(t)}, key=version)
    newest = candidates[-1] if candidates else tag

    if version(newest) <= version(tag):
        print("  ok %-46s current" % image)
    elif repo in HELD:
        print("  -- %-46s held at %s: %s" % (image, tag, HELD[repo]))
    else:
        major = "!" if version(newest)[:1] != version(tag)[:1] else " "
        print(" %s-> %-46s newer: %s" % (major, image, newest))
        behind += 1

# Plugin pins are not images. experimental.plugins.<name>.version in the Traefik
# static template names a Go module tag that the loop above never sees, so a
# newer plugin would otherwise never be reported and a hold on it would go
# stale in silence. proxy.golang.org answers for any public module; upper-case
# letters in a module path are escaped as !x there.
template = os.path.join("config", "templates", "traefik", "traefik.yaml.tmpl")
if os.path.exists(template):
    text = open(template).read()
    for module, pinned in re.findall(r"moduleName:\s*(\S+)\s*\n\s*version:\s*(\S+)", text):
        escaped = re.sub(r"[A-Z]", lambda m: "!" + m.group(0).lower(), module)
        label = "plugin %s" % module.rsplit("/", 1)[-1]
        try:
            latest = fetch("https://proxy.golang.org/%s/@latest" % escaped)["Version"]
        except Exception as exc:                   # noqa: BLE001 - report, continue
            print("  ?  %-46s could not query proxy.golang.org: %s" % (label, exc))
            behind += 1
            continue
        if version(latest) <= version(pinned):
            print("  ok %-46s current (%s)" % (label, pinned))
        elif module in HELD:
            print("  -- %-46s held at %s: %s" % (label, pinned, HELD[module]))
        else:
            major = "!" if version(latest)[:1] != version(pinned)[:1] else " "
            print(" %s-> %-46s %s, newer: %s" % (major, label, pinned, latest))
            behind += 1

print()
if behind:
    print("%d pin(s) behind or missing. A version-line change is marked with ! - read" % behind)
    print("the upstream release notes before moving it, and record it in AGENTS.md.")
else:
    print("Every pin is current or deliberately held.")
'
