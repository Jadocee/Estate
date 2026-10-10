#!/usr/bin/env bash
# Reports which pinned images have moved on upstream.
#
# "Verify tags before deployment" was a convention nobody could act on without
# opening a dozen registry pages. This does it: every image in stacks/ is
# looked up, and anything newer is printed. It changes nothing —
# bumping a tag is a decision, not a chore.
#
# Three ways a pin used to read as "current" while it was not, each now a line
# of its own: a pin whose repository stopped publishing (mvance/unbound, which
# was also amd64-only - every stacks/ image must publish linux/arm64, because
# that is the Pi); a pin whose upstream changed its tag shape (the socket
# proxy's 0.3, a year behind v0.5.0), found by comparing across shapes; and a
# registry that could not be asked, which is counted rather than passed over.
#
# A '!' marks a candidate whose leading version component differs from the pin.
# Those are not drop-in: wg-easy 14 to 15 replaced its environment
# configuration, and a Postgres major is a migration once there is data.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1

command -v python3 >/dev/null || { echo "python3 is required." >&2; exit 1; }

# The whole value, not \S+: a guarded tag like ${VAR:?message with spaces}
# would otherwise be truncated at the first space, losing its closing brace and
# becoming permanently unresolvable - and therefore permanently unchecked.
# The file is kept beside the image: stacks/ runs on the Pi, so every image
# there must publish linux/arm64. Each VM's images are its own repository's,
# selfhost-media's, selfhost-apps' or selfhost-personal's, which checks them
# with a check-tags.sh of its own.
grep -rHE '^[[:space:]]+image:[[:space:]]*' stacks/*.yaml |
  sed -E 's/:[[:space:]]*image:[[:space:]]*/\t/; s/[[:space:]]+$//' |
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


def hub_tag(repo, tag):
    try:
        return fetch("https://hub.docker.com/v2/repositories/%s/tags/%s" % (hub_repo(repo), tag))
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            return None
        raise


def hub_has_tag(repo, tag):
    return hub_tag(repo, tag) is not None


def platforms(repo, tag, ghcr):
    """The architectures the pinned tag actually publishes. A tag that exists
    and is current can still be unrunnable on the Pi: mvance/unbound:1.22.0 was
    amd64-only, and nothing here noticed."""
    if not ghcr:
        info = hub_tag(repo, tag) or {}
        return {i.get("architecture") for i in info.get("images", [])} - {None, "unknown"}
    name = repo[len("ghcr.io/"):]
    token = fetch("https://ghcr.io/token?scope=repository:%s:pull" % name)["token"]
    accept = ", ".join((
        "application/vnd.oci.image.index.v1+json",
        "application/vnd.docker.distribution.manifest.list.v2+json",
        "application/vnd.oci.image.manifest.v1+json",
        "application/vnd.docker.distribution.manifest.v2+json"))
    auth = {"Authorization": "Bearer " + token}
    man = fetch("https://ghcr.io/v2/%s/manifests/%s" % (name, tag), dict(auth, Accept=accept))
    if "manifests" in man:
        return {m.get("platform", {}).get("architecture") for m in man["manifests"]} - {None, "unknown"}
    cfg = fetch("https://ghcr.io/v2/%s/blobs/%s" % (name, man["config"]["digest"]), auth)
    return {cfg.get("architecture")}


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
        except urllib.error.HTTPError as exc:
            # A 404 means no such tags, and hub_has_tag decides. Anything else,
            # on any page, is a list this cannot trust - an empty or truncated
            # one reads as "current" - so it goes to the caller, which counts it.
            if exc.code != 404:
                raise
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


PRE = re.compile(r"(?i)(^|[^a-z])(a|b|alpha|beta|rc|pre|dev|nightly|edge|unstable|pr|custom)([^a-z]|$)")


def lead_str(t):
    m = re.match(r"v?\d+(?:\.\d+)+", t)
    return m.group(0) if m else ""


def lead(t):
    """The leading dotted version of a tag, v-prefix ignored; None for a bare
    integer or a date stamp, which cannot be told apart from a build number."""
    m = lead_str(t)
    return tuple(int(n) for n in m.lstrip("v").split(".")) if m else None


def released(t, tags, pin):
    """Whether a tag names a release. One with fewer leading parts than the pin
    is an alias that moves with its line, and names a release only once that
    line holds a release as many parts long as the pin, pre-releases aside:
    valkey/valkey 9.2-alpine was 9.2.0-rc1-alpine, digest for digest, on
    2026-10-10, when 9.2 had no release (selfhost-personal found it)."""
    if len(lead(t)) >= len(pin):
        return True
    return any(lead(r) and len(lead(r)) >= len(pin) and lead(r)[:len(lead(t))] == lead(t)
               and not PRE.search(r[len(lead_str(r)):]) for r in tags)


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
    "postgres": "a major is a pg_upgrade once there is data, not a tag",
    "ubuntu/squid": "tracks the 26.04 LTS rock; a 26.10 or 27.04 track is an interim base, not a supported upgrade",
}

behind = 0
untagged = 0
for line in sys.stdin:
    source, _, image = line.strip().partition("\t")
    if not image:
        continue
    pi = source.startswith("stacks/")
    image = re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)(?::[?+-][^}]*)?\}",
                   lambda m: env.get(m.group(1), m.group(0)), image)
    if "${" in image:
        # Never skip in silence: an image this cannot resolve is an image whose
        # pin nobody is checking, which is indistinguishable from a current one.
        print("  ?  %-46s unresolved variable - not checked" % image)
        behind += 1
        continue
    if "@" in image:
        # The colon inside a digest would be taken for the tag separator below.
        print("  ?  %-46s pinned by digest - not checked" % image)
        behind += 1
        continue
    repo, _, tag = image.rpartition(":")
    if not repo or "/" in tag:
        # No tag floats on :latest, so nothing pins the image and nothing here
        # can say whether it runs on the Pi. A colon before the last slash is a
        # registry port, not a tag.
        print("  !! %-46s has no explicit tag - not checked" % image)
        behind += 1
        untagged += 1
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
    except Exception as exc:                       # noqa: BLE001 - report, count
        # Counted: a 429 or an outage is a pin nobody checked, and reading it
        # as current is how this script ended every run in success regardless.
        print("  ?  %-46s could not query: %s" % (image, exc))
        behind += 1
        continue

    if not present:
        print("  !! %-46s pinned tag does not exist upstream" % image)
        behind += 1
        continue

    if pi:
        try:
            archs = platforms(plain if not ghcr else repo, tag, ghcr)
        except Exception as exc:                   # noqa: BLE001 - report, count
            print("  ?  %-46s could not read its platforms: %s" % (image, exc))
            behind += 1
            continue
        if "arm64" not in archs:
            print("  !! %-46s publishes no linux/arm64 image (%s)" % (image, ",".join(sorted(archs)) or "none"))
            behind += 1
            continue

    rx = shape(tag)
    candidates = sorted({t for t in tags if rx.fullmatch(t)}, key=version)
    newest = candidates[-1] if candidates else tag

    if version(newest) <= version(tag):
        # A tag-shape change upstream (0.3 -> v0.5.0, 10.11.11 -> 12.1ubu2604-ls50)
        # leaves nothing in the shape of the pin to compare against, so "current"
        # would be reported for ever. Look across shapes before saying so. A
        # tag naming only a line counts once that line has a release — until
        # then it can be a release candidate under another name.
        pin = lead(tag)
        cross = sorted({t for t in tags if pin and lead(t) and not PRE.search(t[len(lead_str(t)):])
                        and lead(t)[:len(pin)] > pin and released(t, tags, pin)}, key=lead) if pin else []
        if cross and repo not in HELD:
            major = "!" if lead(cross[-1])[:1] != pin[:1] else " "
            print(" %s-> %-46s newer in another tag shape: %s" % (major, image, cross[-1]))
            behind += 1
        else:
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
    print("%d pin(s) behind, missing, unrunnable on the Pi or unverified. A version-line" % behind)
    print("change is marked with ! - read the upstream release notes before moving it,")
    print("and record it in AGENTS.md.")
else:
    print("Every pin is current or deliberately held.")

# Drift is reported, not failed: moving a pin is a decision. An image with no
# tag has no pin to drift from, so it fails the run.
sys.exit(1 if untagged else 0)
'
