#!/usr/bin/env bash
# Reports which pinned images have moved on upstream. It changes nothing:
# bumping a tag is a decision, recorded in AGENTS.md, not a chore.
#
# Adapted from the gateway's scripts/check-tags.sh, with three differences:
# the platform asserted is linux/amd64, which the VM is; GHCR tag lists are
# paged, because the linuxserver repositories hold more than 6000 tags and a
# single page would report a stale pin as current; and HELD below is this
# stack's own. A registry that could not be asked is counted, not passed over.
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
    "ghcr.io/goauthentik/ldap": "moves with AUTHENTIK_TAG in the gateway, never alone",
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
                      if any(re.match(r"^v?%s[^0-9]" % re.escape(c), b) for b in built)}
    newer = sorted((c for c in candidates if version(c) > version(tag)), key=version, reverse=True)
    newest = tag
    if newer and registry == "ghcr.io":
        # A newer version must also be a newer image. Relics that survive the
        # filter above - qbittorrent 14.3.9, built in 2021 - fail this.
        try:
            pinned_at = ghcr_created(repo, tag)
            for c in newer[:10]:
                if ghcr_created(repo, c) > pinned_at:
                    newest = c
                    break
        except Exception as exc:
            print("  ?  %-52s could not date the candidates: %s" % (image, exc))
            behind += 1
            continue
    elif newer:
        newest = newer[0]
    if version(newest) <= version(tag):
        print("  ok %-52s current" % image)
    elif name in HELD:
        print("  -- %-52s held: %s (newest %s)" % (image, HELD[name], newest))
    else:
        major = "!" if version(newest)[:1] != version(tag)[:1] else " "
        print(" %s-> %-52s newer: %s" % (major, image, newest))
        behind += 1

# The one pin that is not an image: the SSO plugin for Jellyfin, whose version
# and hash sit in scripts/jellyfin-sso.sh. Only a release built for the ABI of
# the pinned Jellyfin is a candidate.
label = "jellyfin-plugin-sso (scripts/jellyfin-sso.sh)"
try:
    pinned = re.search(r"(?m)^SSO_VERSION=(\S+)$", open("scripts/jellyfin-sso.sh").read()).group(1)
    abi = re.search(r"linuxserver/jellyfin:(\d+\.\d+)\.", open("stacks/library.yaml").read()).group(1)
    manifest = fetch("https://raw.githubusercontent.com/9p4/jellyfin-plugin-sso/manifest-release/manifest.json")
    found = [v["version"] for plugin in manifest for v in plugin["versions"]
             if str(v.get("targetAbi", "")).startswith(abi + ".")]
    newest = max(found, key=lambda v: tuple(int(x) for x in v.split(".")))
    if newest == pinned:
        print("  ok %-52s current" % ("%s %s" % (label, pinned)))
    else:
        print("  -> %-52s newer: %s - move SSO_VERSION and SSO_SHA256 together" % ("%s %s" % (label, pinned), newest))
        behind += 1
except Exception as exc:                                  # noqa: BLE001 - report, count
    print("  ?  %-52s could not query: %s" % (label, exc))
    behind += 1

# Intro Skipper publishes a manifest per Jellyfin release line. Only a build
# the pinned Jellyfin can load is a candidate: same line, and a target no newer
# than the image.
label = "intro-skipper (scripts/jellyfin-plugins.sh)"
try:
    script = open("scripts/jellyfin-plugins.sh").read()
    pinned = re.search(r"(?m)^INTRO_SKIPPER_VERSION=(\S+)$", script).group(1)
    guid = re.search(r"(?m)^INTRO_SKIPPER_GUID=(\S+)$", script).group(1)
    jf = re.search(r"linuxserver/jellyfin:(\d+)\.(\d+)\.(\d+)", open("stacks/library.yaml").read())
    server = tuple(int(x) for x in jf.groups())
    manifest = fetch("https://raw.githubusercontent.com/intro-skipper/manifest/main/%d.%d/manifest.json" % server[:2])
    found = [v["version"] for plugin in manifest if plugin.get("guid") == guid for v in plugin["versions"]
             if tuple(int(x) for x in str(v.get("targetAbi", "0.0.0")).split(".")[:3]) <= server]
    newest = max(found, key=lambda v: tuple(int(x) for x in v.split(".")))
    if newest == pinned:
        print("  ok %-52s current" % ("%s %s" % (label, pinned)))
    else:
        print("  -> %-52s newer: %s - move INTRO_SKIPPER_VERSION and INTRO_SKIPPER_SHA256 together" % ("%s %s" % (label, pinned), newest))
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
