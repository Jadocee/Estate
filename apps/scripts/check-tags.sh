#!/usr/bin/env bash
# Reports which pinned images have moved on upstream. It changes nothing:
# bumping a tag is a decision, recorded in AGENTS.md, not a chore.
#
# selfhost-media's scripts/check-tags.sh, itself adapted from the gateway's,
# less its Jellyfin plugin pins, and with one addition: a tag that is a
# release date, alone or followed by the commit it was built from, is ordered
# by that date. SearXNG tags every merge as 2026.9.23-3cd69d30e, and IT-Tools
# releases as 2026.9.27 (2025.8.31-13b8f041 before). Read as any other pin
# is, SearXNG's was wrong twice over: Docker Hub's list was filtered by the
# longest word in the tag, which in a commit is a run of hex letters ('cd'),
# so only tags whose commits happened to hold it were seen; and the commit's
# letters, kept in the pin's shape, left no tag in it, so the newest of those
# few in another shape was named - 2026.10.2-19ffbcd30, with 2026.10.9 out
# (tried 2026-10-09). A year's turn in IT-Tools' was marked as a major one.
# A dated pin's list is asked for unfiltered.
#
# What media's has over the gateway's: the platform asserted is linux/amd64,
# which the VM is; GHCR tag lists are paged; on linuxserver, a candidate in
# another shape is a build tag ending -ls<N>, and one in the pin's shape a
# release that has such a build tag; a candidate on GHCR counts only once its
# image is dated newer than the pin's; and HELD below is this stack's own. A
# registry that could not be asked is counted, not passed over.
#
# A '!' marks a candidate whose leading version component differs from the
# pin. Those are not drop-in: read the upstream release notes first. A dated
# tag's leading component is a year, so it is never marked; SearXNG's and
# IT-Tools' release notes are worth reading at every bump all the same.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
command -v python3 >/dev/null || { echo "python3 is required." >&2; exit 1; }

# The smoke test's probe is named in no stack file, so its pin is read from
# the line scripts/smoke.sh keeps it on. Without that line, the probe is
# reported as unverified rather than left out unseen.
probe="$(sed -n 's/^PROBE=//p' scripts/smoke.sh 2>/dev/null)"
# shellcheck disable=SC2016  # the name itself, printed as a pin it cannot check
[[ -n "${probe}" ]] || probe='${PROBE}, no longer in scripts/smoke.sh'
{
  grep -rhE '^[[:space:]]+image:[[:space:]]*' stacks/*.yaml |
    sed -E 's/^[[:space:]]+image:[[:space:]]*//; s/[[:space:]]+(#.*)?$//'
  printf '%s\n' "${probe}"
} |
  sort -u |
python3 -c '
import datetime, json, re, sys, urllib.error, urllib.request

TIMEOUT = 25

# Pins held on purpose: the newest tag each hold covers, and why. The reason
# is also beside the pin in its stack file and in AGENTS.md section 5. A
# candidate newer than the tag a hold names is reported as any other, so a
# hold made over one release does not hide the next; a dated tag is compared
# by its day, so a hold over a day of SearXNG builds ends with that day.
HELD = {
    "docker.io/searxng/searxng": ("2026.10.9", "the builds of 2026-10-09 bring nothing this stack uses"),
}


def held(name, newest):
    """Why a pin is held at this candidate, or None: no hold, or a candidate
    newer than the last tag its hold covers."""
    if name not in HELD:
        return None
    through, why = HELD[name]
    if dated(through):
        covered = dated(newest) is not None and dated(newest) <= dated(through)
    else:
        covered = version(newest) <= version(through)
    return why if covered else None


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
    """Up to 300 tags, the most recently pushed first."""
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


# A release date, and optionally the commit it was built from: seven hex
# digits or more, as git abbreviates them. Nothing else after it, so
# IT-Tools 2026.9.27-baseurl-it-tools, a build for another path, is not one.
DATED = re.compile(r"(20\d\d)\.(\d{1,2})\.(\d{1,2})(?:-[0-9a-f]{7,40})?")


def dated(t):
    """The date a dated tag names, or None for any other tag."""
    m = DATED.fullmatch(t)
    if not m:
        return None
    try:
        return datetime.date(*(int(n) for n in m.groups()))
    except ValueError:
        return None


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
    when = dated(tag)
    try:
        tags = ghcr_tags(repo) if registry == "ghcr.io" else hub_tags(repo, "" if when else literal(tag))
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
    if when:
        # Every dated tag of a later day, with its commit or without. Docker
        # Hub lists the most recently pushed first, and a stable sort keeps
        # that order within a day, so of a later day with several tags the
        # newest pushed is named. Another tag of the day the pin was made is
        # not counted: the commits cannot be ordered by name, and the next
        # day that has a tag supersedes both.
        newer = sorted((t for t in tags if dated(t) and dated(t) > when), key=dated, reverse=True)
        cross = []
    else:
        rx = shape(tag)
        candidates = {t for t in tags if rx.fullmatch(t)}
        # linuxserver keeps years-old tags of the same shape (jellyfin
        # 2021.12.16, lidarr 8.1.2135, qbittorrent 20.04.1), and every live
        # release of theirs also carries build tags ending -ls<N>. A candidate
        # without one is a relic.
        if repo.startswith("linuxserver/"):
            built = [t for t in tags if re.search(r"-ls\d+$", t)]
            candidates = {c for c in candidates
                          if any(re.match(r"^v?%s[^0-9]" % re.escape(release(c)), b) for b in built)}
        newer = sorted((c for c in candidates if version(c) > version(tag)), key=version, reverse=True)
        # A tag-shape change upstream (a v prefix gained or dropped) leaves
        # nothing newer in the shape of the pin, and "current" would be
        # reported for ever. The gateway compares leading versions across
        # shapes; on linuxserver, only build tags, since its relics in other
        # shapes carry none. As in the gateway, the leading version orders
        # them, so the digits of a suffix never outrank a third component; the
        # build breaks a tie. A tag naming only a line, fewer components than
        # the pin, counts once that line holds a release, since until then it
        # can be a release candidate under another name.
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
    # pin whose suffix has them.
    if newest == tag:
        print("  ok %-52s current" % image)
    elif held(name, newest):
        print("  -- %-52s held: %s (newest %s)" % (image, held(name, newest), newest))
    else:
        major = "!" if not when and version(newest)[:1] != version(tag)[:1] else " "
        print(" %s-> %-52s %s: %s" % (major, image, how, newest))
        behind += 1

print()
if behind:
    print("%d pin(s) behind, missing, not amd64 or unverified." % behind)
    sys.exit(1)
print("Every pin is current or deliberately held.")
'
