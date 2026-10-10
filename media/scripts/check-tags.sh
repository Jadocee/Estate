#!/usr/bin/env bash
# Reports which pinned images have moved on upstream. It changes nothing:
# bumping a tag is a decision, recorded in AGENTS.md, not a chore.
#
# Adapted from the gateway's scripts/check-tags.sh, with five differences:
# the platform asserted is linux/amd64, which the VM is; GHCR tag lists are
# paged, because the linuxserver repositories hold more than 6000 tags and a
# single page would report a stale pin as current; on linuxserver, a candidate
# in another shape is a build tag ending -ls<N>, and one in the pin's shape a
# release that has such a build tag; a candidate on GHCR, in the pin's shape or
# another, counts only once its image is dated newer than the pin's; and HELD
# below is this stack's own. A registry that could not be asked is counted,
# not passed over.
#
# A '!' marks a candidate whose leading version component differs from the
# pin. Those are not drop-in: read the upstream release notes first.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
command -v python3 >/dev/null || { echo "python3 is required." >&2; exit 1; }

grep -rhE '^[[:space:]]+image:[[:space:]]*' stacks/*.yaml |
  sed -E 's/^[[:space:]]+image:[[:space:]]*//; s/[[:space:]]+(#.*)?$//' |
  sort -u |
python3 -c '
import json, re, sys, urllib.error, urllib.request

TIMEOUT = 25

# Pins held on purpose. The reason is also beside the pin in its stack file
# and in AGENTS.md section 5.
HELD = {
    "docker.io/library/postgres": "a major is a pg_upgrade once there is data, not a tag",
    "docker.io/santiagosayshey/profilarr": "V2 is published but upstream calls it a closed beta",
}


def fetch(url, headers=None):
    req = urllib.request.Request(url, headers=headers or {})
    with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
        return json.load(resp)


def ghcr_token(repo):
    return fetch("https://ghcr.io/token?scope=repository:%s:pull" % repo)["token"]


def ghcr_tags(repo):
    auth = {"Authorization": "Bearer " + ghcr_token(repo)}
    tags, last = [], None
    for _ in range(50):
        url = "https://ghcr.io/v2/%s/tags/list?n=1000" % repo + ("&last=%s" % last if last else "")
        page = fetch(url, auth).get("tags") or []
        tags += page
        if len(page) < 1000:
            return tags
        last = page[-1]
    raise RuntimeError("more than 50000 tags; the list was not read to its end")


def hub_tags(repo, needle):
    out = []
    for page in range(1, 4):
        url = ("https://hub.docker.com/v2/repositories/%s/tags?page_size=100&page=%d&ordering=last_updated"
               % (repo, page)) + ("&name=" + needle if needle else "")
        try:
            data = fetch(url)
        except urllib.error.HTTPError as exc:
            if exc.code != 404:
                raise
            break
        out += [r["name"] for r in data.get("results", [])]
        if not data.get("next"):
            break
    return out


def hub_has(repo, tag):
    try:
        fetch("https://hub.docker.com/v2/repositories/%s/tags/%s" % (repo, tag))
        return True
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            return False
        raise


def platforms(registry, repo, tag):
    if registry == "docker.io":
        info = fetch("https://hub.docker.com/v2/repositories/%s/tags/%s" % (repo, tag))
        return {i.get("architecture") for i in info.get("images", [])} - {None, "unknown"}
    auth = {"Authorization": "Bearer " + ghcr_token(repo)}
    accept = ", ".join(("application/vnd.oci.image.index.v1+json",
                        "application/vnd.docker.distribution.manifest.list.v2+json",
                        "application/vnd.oci.image.manifest.v1+json",
                        "application/vnd.docker.distribution.manifest.v2+json"))
    man = fetch("https://ghcr.io/v2/%s/manifests/%s" % (repo, tag), dict(auth, Accept=accept))
    if "manifests" in man:
        return {m.get("platform", {}).get("architecture") for m in man["manifests"]} - {None, "unknown"}
    cfg = fetch("https://ghcr.io/v2/%s/blobs/%s" % (repo, man["config"]["digest"]), auth)
    return {cfg.get("architecture")}


def ghcr_created(repo, tag):
    """When the linux/amd64 image of a tag was built, from its config blob."""
    auth = {"Authorization": "Bearer " + ghcr_token(repo)}
    accept = ", ".join(("application/vnd.oci.image.index.v1+json",
                        "application/vnd.docker.distribution.manifest.list.v2+json",
                        "application/vnd.oci.image.manifest.v1+json",
                        "application/vnd.docker.distribution.manifest.v2+json"))
    man = fetch("https://ghcr.io/v2/%s/manifests/%s" % (repo, tag), dict(auth, Accept=accept))
    if "manifests" in man:
        amd64 = [m for m in man["manifests"]
                 if m.get("platform", {}).get("architecture") == "amd64" and m.get("platform", {}).get("os") == "linux"]
        if not amd64:
            return ""
        man = fetch("https://ghcr.io/v2/%s/manifests/%s" % (repo, amd64[0]["digest"]), dict(auth, Accept=accept))
    return fetch("https://ghcr.io/v2/%s/blobs/%s" % (repo, man["config"]["digest"]), auth).get("created", "")


def shape(tag):
    return re.compile("".join(r"\d+" if p.isdigit() else re.escape(p) for p in re.split(r"(\d+)", tag)))


def version(tag):
    return tuple(int(n) for n in re.findall(r"\d+", tag))


def literal(tag):
    words = re.findall(r"[A-Za-z]+", tag)
    return max(words, key=len) if words else ""


PRE = re.compile(r"(?i)(^|[^a-z])(a|b|alpha|beta|rc|pre|dev|nightly|edge|unstable|pr|custom)([^a-z]|$)")


def release(t):
    """The release a tag names: a linuxserver version- tag, the newest build of
    one release, names it after the prefix."""
    return t[len("version-"):] if t.startswith("version-") else t


def lead_str(t):
    m = re.match(r"v?\d+(?:\.\d+)+", release(t))
    return m.group(0) if m else ""


def lead(t):
    """The leading dotted version of a tag, v-prefix ignored; None for a bare
    integer or a date stamp, which cannot be told apart from a build number."""
    m = lead_str(t)
    return tuple(int(n) for n in m.lstrip("v").split(".")) if m else None


def released(t, tags, pin):
    """Whether a tag names a release. One with fewer leading parts than the
    pin is an alias that moves with its line, and names a release only once
    the line has one, as many parts long and no pre-release: selfhost-personal
    found valkey/valkey 9.2-alpine to be 9.2.0-rc1-alpine, digest for digest,
    on 2026-10-10, when 9.2 had no release."""
    if len(lead(t)) >= len(pin):
        return True
    return any(lead(r) and len(lead(r)) >= len(pin) and lead(r)[:len(lead(t))] == lead(t)
               and not PRE.search(release(r)[len(lead_str(r)):]) for r in tags)


def newest_built(repo, tag, newer):
    """The first of newer whose linux/amd64 image was built after the pin."""
    pinned_at = ghcr_created(repo, tag)
    for c in newer:
        if ghcr_created(repo, c) > pinned_at:
            return c
    return tag


def target(release):
    """The targetAbi of a plugin release as Jellyfin compares it with its own
    version: as four components, the missing ones 0."""
    return (tuple(int(x) for x in str(release.get("targetAbi", "0.0.0")).split(".")) + (0, 0, 0))[:4]


behind = 0
for image in (l.strip() for l in sys.stdin):
    if not image:
        continue
    if "${" in image or "@" in image:
        print("  ?  %-52s not a plain tag - not checked" % image)
        behind += 1
        continue
    registry, _, rest = image.partition("/")
    repo, _, tag = rest.rpartition(":")
    name = registry + "/" + repo
    try:
        tags = ghcr_tags(repo) if registry == "ghcr.io" else hub_tags(repo, literal(tag))
        present = tag in tags or (registry == "docker.io" and hub_has(repo, tag))
        archs = platforms(registry, repo, tag) if present else set()
    except Exception as exc:
        print("  ?  %-52s could not query: %s" % (image, exc))
        behind += 1
        continue
    if not present:
        print("  !! %-52s pinned tag does not exist upstream" % image)
        behind += 1
        continue
    if "amd64" not in archs:
        print("  !! %-52s publishes no linux/amd64 image (%s)" % (image, ",".join(sorted(archs)) or "none"))
        behind += 1
        continue
    rx = shape(tag)
    candidates = {t for t in tags if rx.fullmatch(t)}
    # linuxserver keeps years-old tags of the same shape (jellyfin 2021.12.16,
    # lidarr 8.1.2135, qbittorrent 20.04.1), and every live release of theirs
    # also carries build tags ending -ls<N>. A candidate without one is a relic.
    if repo.startswith("linuxserver/"):
        built = [t for t in tags if re.search(r"-ls\d+$", t)]
        candidates = {c for c in candidates
                      if any(re.match(r"^v?%s[^0-9]" % re.escape(release(c)), b) for b in built)}
    newer = sorted((c for c in candidates if version(c) > version(tag)), key=version, reverse=True)
    # A tag-shape change upstream (jellyfin 10.11.11 -> 12.1ubu2604-ls51, a v
    # prefix gained or dropped) leaves nothing newer in the shape of the pin,
    # and "current" would be reported for ever. The gateway compares leading
    # versions across shapes; here, on linuxserver, only build tags, since its
    # relics in other shapes (2021.12.16, 20.04.1) carry none. Those that do
    # (qbittorrent 14.3.8.99202110081405-...-ls157) fail the dating below,
    # which is why these are not capped at ten. As in the gateway, the
    # leading version orders them, so the digits of a suffix (ubu2604) never
    # outrank a third component; the build breaks a tie. A pin of two
    # components (jellyfin version-12.2ubu2604) still sees a third, 12.2.1, as
    # newer. A tag naming only a line, fewer components than the pin, counts
    # once that line holds a release, since until then it can be a release
    # candidate under another name; sonarr 5.14-2.0.0.5344-ls15, a build of
    # 2021 that the dating once turned away, is now passed over here.
    pin = lead(tag)
    cross = sorted((t for t in tags if pin and lead(t) and lead(t)[:max(len(pin), 3)] > pin
                    and not PRE.search(release(t)[len(lead_str(t)):]) and t not in candidates
                    and released(t, tags, pin)
                    and (not repo.startswith("linuxserver/") or re.search(r"-ls\d+$", t))),
                   key=lambda t: (lead(t), version(t)), reverse=True)
    newest, how = tag, "newer"
    if (newer or cross) and registry == "ghcr.io":
        # A newer version must also be a newer image. Relics that survive the
        # filter above - qbittorrent 14.3.9, built in 2021 - fail this.
        try:
            newest = newest_built(repo, tag, newer[:10]) if newer else tag
            if newest == tag and cross:
                newest, how = newest_built(repo, tag, cross), "newer in another tag shape"
        except Exception as exc:
            print("  ?  %-52s could not date the candidates: %s" % (image, exc))
            behind += 1
            continue
    elif newer:
        newest = newer[0]
    elif cross:
        newest, how = cross[0], "newer in another tag shape"
    # Each candidate above was judged newer already, one in another shape by
    # its leading version, which every run of digits would misjudge against a
    # pin whose suffix has them: 12.2.1ubu2604-ls61 against version-12.2ubu2604.
    if newest == tag:
        print("  ok %-52s current" % image)
    elif name in HELD:
        print("  -- %-52s held: %s (newest %s)" % (image, HELD[name], newest))
    else:
        major = "!" if version(newest)[:1] != version(tag)[:1] else " "
        print(" %s-> %-52s %s: %s" % (major, image, how, newest))
        behind += 1

# The one pin that is not an image: the SSO plugin for Jellyfin, whose version
# and hash sit in scripts/jellyfin-sso.sh. Jellyfin loads a plugin whose
# targetAbi is no newer than its own version, compared in all four components,
# 12.2.0.0 for 12.2 (PluginManager.cs L755 at v12.2, LoadManifest). Only a
# release it can load is a candidate: one built for its release line, or,
# while none is, for the line the pinned build targets, as 4.0.0.4 for 10.11
# runs on 12.2 (AGENTS.md section 8).
def jellyfin():
    """The pinned Jellyfin release in four components, and its release line:
    major.minor for 10.x, the major alone from 12, whose plugins target x.0."""
    m = re.search(r"linuxserver/jellyfin:(?:version-)?(\d+)\.(\d+)(?:\.(\d+))?(?![\d.])",
                  open("stacks/library.yaml").read())
    server = (tuple(int(x or 0) for x in m.groups()) + (0,))[:4]
    return server, line(server)


def line(v):
    return v[:1] if v[0] >= 12 else v[:2]


label = "jellyfin-plugin-sso (scripts/jellyfin-sso.sh)"
try:
    pinned = re.search(r"(?m)^SSO_VERSION=(\S+)$", open("scripts/jellyfin-sso.sh").read()).group(1)
    server, own = jellyfin()
    manifest = fetch("https://raw.githubusercontent.com/9p4/jellyfin-plugin-sso/manifest-release/manifest.json")
    loads = [v for plugin in manifest for v in plugin["versions"] if target(v) <= server]
    pinned_line = next((line(target(v)) for v in loads if v["version"] == pinned), None)
    if pinned_line is None:
        raise LookupError("the manifest lists no %s that the pinned Jellyfin loads" % pinned)
    found = [v["version"] for v in loads if line(target(v)) == own] or \
            [v["version"] for v in loads if line(target(v)) == pinned_line]
    newest = max(found, key=lambda v: tuple(int(x) for x in v.split(".")))
    if newest == pinned:
        print("  ok %-52s current" % ("%s %s" % (label, pinned)))
    else:
        print("  -> %-52s newer: %s - move SSO_VERSION, SSO_SHA256 and SSO_ASSEMBLIES together" % ("%s %s" % (label, pinned), newest))
        behind += 1
except Exception as exc:                                  # noqa: BLE001 - report, count
    print("  ?  %-52s could not query: %s" % (label, exc))
    behind += 1

# Intro Skipper publishes a manifest per Jellyfin release line: 10.11/ for
# 10.11, and 12.0/ for every 12.x. Only a build the pinned Jellyfin can load is
# a candidate: its line, and a target no newer than the image.
label = "intro-skipper (scripts/jellyfin-plugins.sh)"
try:
    script = open("scripts/jellyfin-plugins.sh").read()
    pinned = re.search(r"(?m)^INTRO_SKIPPER_VERSION=(\S+)$", script).group(1)
    guid = re.search(r"(?m)^INTRO_SKIPPER_GUID=(\S+)$", script).group(1)
    server, own = jellyfin()
    manifest = fetch("https://raw.githubusercontent.com/intro-skipper/manifest/main/%s/manifest.json"
                     % ".".join(str(x) for x in (own + (0,))[:2]))
    found = [v["version"] for plugin in manifest if plugin.get("guid") == guid for v in plugin["versions"]
             if line(target(v)) == own and target(v) <= server]
    newest = max(found, key=lambda v: tuple(int(x) for x in v.split(".")))
    if newest == pinned:
        print("  ok %-52s current" % ("%s %s" % (label, pinned)))
    else:
        print("  -> %-52s newer: %s - move INTRO_SKIPPER_VERSION, INTRO_SKIPPER_SHA256,"
              " INTRO_SKIPPER_ASSEMBLIES and INTRO_SKIPPER_ABI together" % ("%s %s" % (label, pinned), newest))
        behind += 1
except Exception as exc:                                  # noqa: BLE001 - report, count
    print("  ?  %-52s could not query: %s" % (label, exc))
    behind += 1

print()
if behind:
    print("%d pin(s) behind, missing, not amd64 or unverified." % behind)
    sys.exit(1)
print("Every pin is current or deliberately held.")
'
