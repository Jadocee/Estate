#!/usr/bin/env bash
# Reports which pinned images have moved on upstream. It changes nothing:
# bumping a tag is a decision, recorded in AGENTS.md, not a chore.
#
# media/scripts/check-tags.sh, itself adapted from the gateway's,
# less its Jellyfin plugin pins, and with one addition: a tag that is a
# release date, alone or followed by the commit it was built from, is ordered
# by that date. SearXNG tags every merge as 2026.9.23-3cd69d30e, and IT-Tools
# releases as 2026.9.27 (2025.8.31-13b8f041 before). Read as any other pin
# is, SearXNG's was wrong twice over: Docker Hub's list was filtered by the
# longest word in the tag, which in a commit is a run of hex letters ('cd'),
# so only tags whose commits happened to hold it were seen, and the commit's
# letters, kept in the pin's shape, left no tag in it, so the newest of those
# few in another shape was named: 2026.10.2-19ffbcd30, with 2026.10.9 out
# (tried 2026-10-09). A year's turn in IT-Tools' was marked as a major one.
# A dated pin's list is asked for unfiltered.
#
# What media's has over the gateway's: the platform asserted is linux/amd64,
# which the VM is. GHCR tag lists are paged. On linuxserver, a candidate in
# another shape is a build tag ending -ls<N>, and one in the pin's shape a
# release that has such a build tag. A candidate on GHCR counts only once its
# image is dated newer than the pin's, and HELD below is this stack's own. A
# registry that could not be asked is counted, not passed over.
#
# A '!' marks a candidate whose leading version component differs from the
# pin. Those are not drop-in: read the upstream release notes first. A dated
# tag's leading component is a year, so it is never marked. SearXNG's and
# IT-Tools' release notes are worth reading at every bump all the same.
#
#   check-tags.sh                 every pin, as above. Exit 1 when one is
#                                 behind, missing, not amd64 or unverified
#   check-tags.sh --min-age DAYS  a newer release counts only once it was
#                                 published DAYS days ago or more, by its
#                                 registry's date: Docker Hub's last push of
#                                 the tag, GHCR's created annotation or image
#                                 config. A pin whose newer releases are all
#                                 younger is waiting (~), and not counted
#   check-tags.sh --json          one JSON document on stdout and nothing
#                                 else, exit 0 whatever it reports: the admin
#                                 dashboard on the Pi runs --json --min-age 3
#                                 from the Pi's clone, beside gateway/
#
# With --min-age, a pin's newer releases are dated newest first until one is
# old enough. Docker Hub's tag list carries every date. Anything else is a
# lookup, ten at most for a pin, so a pin whose eleventh newer release is the
# first old enough reads as waiting. A release that cannot be dated is never
# taken for an update: the pin is unverified instead.
set -uo pipefail

usage() {
  echo "Usage: $0 [--json] [--min-age DAYS]" >&2
  exit 2
}
json=0
min_age=0
while (($#)); do
  case "$1" in
    --json) json=1 ;;
    --min-age)
      [[ "${2:-}" =~ ^[0-9]+$ ]] || usage
      min_age="$2"
      shift
      ;;
    *) usage ;;
  esac
  shift
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
command -v python3 >/dev/null || { echo "python3 is required." >&2; exit 1; }

# The smoke test's probe is named in no stack file, so its pin is read from
# the line scripts/smoke.sh keeps it on. Without that line, the probe is
# reported as unverified rather than left out unseen.
probe="$(sed -n 's/^PROBE=//p' scripts/smoke.sh 2>/dev/null)"
# shellcheck disable=SC2016  # the name itself, printed as a pin it cannot check
[[ -n "${probe}" ]] || probe='${PROBE}, no longer in scripts/smoke.sh'
# An image built here (images/, apps-<service>:<tag> in its stack) is
# checked by the release its Dockerfile's upstream stage builds from, which
# validate.sh holds its tag to.
{
  grep -rhE '^[[:space:]]+image:[[:space:]]*' stacks/*.yaml |
    sed -E 's/^[[:space:]]+image:[[:space:]]*//; s/[[:space:]]+(#.*)?$//' |
    grep -vE '^apps-[a-z0-9-]+:'
  sed -nE 's/^FROM[[:space:]]+([^[:space:]]+)[[:space:]]+AS[[:space:]]+upstream[[:space:]]*$/\1/p' images/*/Dockerfile 2>/dev/null
  printf '%s\n' "${probe}"
} |
  sort -u |
CT_JSON="${json}" CT_MIN_AGE="${min_age}" python3 -c '
import datetime, json, os, re, sys, urllib.error, urllib.request

TIMEOUT = 25
JSON = os.environ.get("CT_JSON") == "1"
MIN_AGE = int(os.environ.get("CT_MIN_AGE") or 0)
NOW = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
# Dates looked up for one pin with --min-age, newest first, at most.
LOOKUPS = 10
ACCEPT = ", ".join(("application/vnd.oci.image.index.v1+json",
                    "application/vnd.docker.distribution.manifest.list.v2+json",
                    "application/vnd.oci.image.manifest.v1+json",
                    "application/vnd.docker.distribution.manifest.v2+json"))
# What a tag list or a lookup made for another reason already says of a date:
# Docker Hub lists each tag with its last push, and GHCR candidates are dated
# by their image config whenever the pin has a newer version.
HUB_DATES = {}
CREATED = {}
PINS = []

# Pins held on purpose: the newest tag each hold covers, and why. The reason
# is also beside the pin in its stack file and in AGENTS.md section 5. A
# candidate newer than the tag a hold names is reported as any other, so a
# hold made over one release does not hide the next. A dated tag is compared
# by its day, so a hold over a day of SearXNG builds ends with that day.
# None today.
HELD = {}

# What else must move with a pin, said beside it when it is behind.
WITH = {
    "docker.io/bentopdfteam/bentopdf-simple": "move the apps-bentopdf tag in stacks/tools.yaml with it, and the"
                                              " packages images/bentopdf/Dockerfile adds to those the release names",
    "docker.io/searxng/searxng": "move the apps-searxng tag in stacks/search.yaml with it",
    "docker.io/sharevb/it-tools": "move the apps-it-tools tag in stacks/tools.yaml with it",
    "docker.io/dgtlmoon/changedetection.io": "move the apps-changedetection tag in stacks/extras.yaml with it, and the"
                                             " scripts images/changedetection/Dockerfile adds to those the diff page names",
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

# A pin is written name:tag@sha256:<index digest>. What its tag names now is
# what Docker Hub lists with the tag, or what GHCR answers a manifest request
# with. A tag that names another image than the pinned one was rebuilt under
# the same name, which the weekly digest refresh takes and no release does.
DIGEST_ACCEPT = ", ".join((
    "application/vnd.oci.image.index.v1+json",
    "application/vnd.docker.distribution.manifest.list.v2+json",
    "application/vnd.oci.image.manifest.v1+json",
    "application/vnd.docker.distribution.manifest.v2+json"))


def rebuilt(registry, repo, tag, digest):
    """The digest the tag names now, where it is not the pinned one."""
    if not digest:
        return None
    if registry == "docker.io":
        now = fetch("https://hub.docker.com/v2/repositories/%s/tags/%s" % (repo, tag)).get("digest")
    else:
        token = fetch("https://ghcr.io/token?scope=repository:%s:pull" % repo)["token"]
        req = urllib.request.Request("https://ghcr.io/v2/%s/manifests/%s" % (repo, tag), method="HEAD",
                                     headers={"Authorization": "Bearer " + token, "Accept": DIGEST_ACCEPT})
        with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
            now = resp.headers.get("Docker-Content-Digest")
    return now if now and now != digest else None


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
    raise RuntimeError("more than 50000 tags. The list was not read to its end")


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
        HUB_DATES.update(((repo, r["name"]), r.get("tag_last_pushed") or r.get("last_updated"))
                         for r in data.get("results", []))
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
    CREATED[(repo, tag)] = fetch("https://ghcr.io/v2/%s/blobs/%s" % (repo, man["config"]["digest"]), auth).get("created", "")
    return CREATED[(repo, tag)]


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
    the line has one, as many parts long and no pre-release: personal/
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


def say(line):
    """The text report. With --json, stdout carries the document alone."""
    if not JSON:
        print(line)


def stamp(text):
    """A registry date as an aware UTC datetime, or None."""
    m = re.match(r"(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})(?:\.\d+)?(Z|[+-]\d{2}:?\d{2})?$", str(text or "").strip())
    if not m:
        return None
    zone = m.group(3) or "Z"
    zone = "+00:00" if zone == "Z" else zone if ":" in zone else zone[:3] + ":" + zone[3:]
    try:
        return datetime.datetime.fromisoformat(m.group(1) + "T" + m.group(2) + zone).astimezone(datetime.timezone.utc)
    except ValueError:
        return None


def iso(when):
    return when.strftime("%Y-%m-%dT%H:%M:%SZ") if when else None


def age(when):
    hours = int((NOW - when).total_seconds() // 3600)
    return "%d h" % hours if hours < 48 else "%d days" % (hours // 24)


def old_enough(when):
    return (NOW - when).total_seconds() >= MIN_AGE * 86400


def parts(image):
    """The short name and the pinned tag of a reference as written: the last
    part of its path, or for an unresolved one the variable it names."""
    m = re.fullmatch(r"(?:[^/\s]+/)*([^/:@\s]+)(?::([^@\s]+))?(?:@(\S+))?", image)
    if not m:
        var = re.search(r"\$\{(\w+)", image)
        return (var.group(1) if var else image), ""
    return m.group(1), m.group(2) or m.group(3) or ""


def record(name, ref, pin, status, candidate=None, published=None, major=False, note=""):
    PINS.append({"name": name, "ref": ref, "pin": pin, "status": status, "candidate": candidate,
                 "published": iso(published), "major": bool(major), "note": note})


def known(registry, repo, tag):
    """The date of a tag that was read already, asking nothing."""
    return stamp((HUB_DATES if registry == "docker.io" else CREATED).get((repo, tag)))


def ghcr_published(repo, tag):
    """When the linux/amd64 image of a tag was built: the OCI created
    annotation on the index, on its entry there or on the image manifest,
    else the image config, as ghcr_created reads it."""
    auth = {"Authorization": "Bearer " + ghcr_token(repo)}
    key = "org.opencontainers.image.created"
    man = fetch("https://ghcr.io/v2/%s/manifests/%s" % (repo, tag), dict(auth, Accept=ACCEPT))
    when = (man.get("annotations") or {}).get(key)
    if not when and "manifests" in man:
        amd64 = [m for m in man["manifests"]
                 if m.get("platform", {}).get("architecture") == "amd64" and m.get("platform", {}).get("os") == "linux"]
        if not amd64:
            return ""
        when = (amd64[0].get("annotations") or {}).get(key)
        if not when:
            man = fetch("https://ghcr.io/v2/%s/manifests/%s" % (repo, amd64[0]["digest"]), dict(auth, Accept=ACCEPT))
            when = (man.get("annotations") or {}).get(key)
    return when or fetch("https://ghcr.io/v2/%s/blobs/%s" % (repo, man["config"]["digest"]), auth).get("created", "")


class Spent(Exception):
    """A pin has used every lookup it may."""


def by_age(registry, repo, name, tag, groups):
    """With --min-age, which of the newer releases is the update: each group
    of candidates walked newest first, the first published MIN_AGE days ago or
    more. On GHCR a candidate counts only once its image is dated after the
    pin, as newest_built has it, and the next group is walked only when none
    of the first is. Returns status, candidate, date, how, note."""
    budget = [LOOKUPS]

    def date_of(t):
        if registry == "docker.io" and stamp(HUB_DATES.get((repo, t))):
            return stamp(HUB_DATES[(repo, t)])
        if budget[0] < 1:
            raise Spent()
        budget[0] -= 1
        if registry == "docker.io":
            info = fetch("https://hub.docker.com/v2/repositories/%s/tags/%s" % (repo, t))
            return stamp(info.get("tag_last_pushed") or info.get("last_updated"))
        return stamp(ghcr_published(repo, t))

    pinned_at, first, spent = None, None, False
    if registry == "ghcr.io":
        try:
            pinned_at = date_of(tag)
        except Exception as exc:
            return "unverified", None, None, "newer", "could not date the pin %s: %s" % (tag, exc)
        if pinned_at is None:
            return "unverified", None, None, "newer", "could not date the pin %s" % tag
    for group, how in groups:
        for c in group:
            try:
                when = date_of(c)
            except Spent:
                spent = True
                break
            except Exception as exc:
                return "unverified", c, None, how, "could not date %s: %s" % (c, exc)
            if when is None:
                return "unverified", c, None, how, "could not date %s" % c
            if pinned_at and when <= pinned_at:
                continue
            if held(name, c):
                if first is None:
                    return "held", c, when, how, held(name, c)
                spent = True
                break
            first = first or (c, when, how)
            if old_enough(when):
                return "update", c, when, how, ""
        if first or spent:
            break
    if first:
        return "waiting", first[0], first[1], first[2], "%s is %s old, under %d days" % (first[0], age(first[1]), MIN_AGE)
    if spent:
        return "unverified", None, None, "newer", "no newer release dated after the pin within %d lookups" % LOOKUPS
    return "current", None, None, "newer", ""


behind = 0
waiting = 0
for image in (l.strip() for l in sys.stdin):
    if not image:
        continue
    image, _, digest = image.partition("@")
    short, pinned = parts(image)
    if "${" in image or "@" in image:
        say("  ?  %-52s not a plain tag, not checked" % image)
        record(short, image, pinned, "unverified", note="not a plain tag, so not checked")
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
        say("  ?  %-52s could not query: %s" % (image, exc))
        record(short, image, pinned, "unverified", note="could not query: %s" % exc)
        behind += 1
        continue
    if not present:
        say("  !! %-52s pinned tag does not exist upstream" % image)
        record(short, image, pinned, "unverified", note="pinned tag does not exist upstream")
        behind += 1
        continue
    if "amd64" not in archs:
        say("  !! %-52s publishes no linux/amd64 image (%s)" % (image, ",".join(sorted(archs)) or "none"))
        record(short, image, pinned, "unverified",
               note="publishes no linux/amd64 image (%s)" % (",".join(sorted(archs)) or "none"))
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
        # shapes. On linuxserver, only build tags, since its relics in other
        # shapes carry none. As in the gateway, the leading version orders
        # them, so the digits of a suffix never outrank a third component. The
        # build breaks a tie. A tag naming only a line, fewer components than
        # the pin, counts once that line holds a release, since until then it
        # can be a release candidate under another name.
        pin = lead(tag)
        cross = sorted((t for t in tags if pin and lead(t) and lead(t)[:max(len(pin), 3)] > pin
                        and not PRE.search(release(t)[len(lead_str(t)):]) and t not in candidates
                        and released(t, tags, pin)
                        and (not repo.startswith("linuxserver/") or re.search(r"-ls\d+$", t))),
                       key=lambda t: (lead(t), version(t)), reverse=True)

    def major(c):
        return not when and version(c)[:1] != version(tag)[:1]

    if MIN_AGE and (newer or cross):
        if registry == "ghcr.io":
            groups = [(newer[:10], "newer"), (cross, "newer in another tag shape")]
        else:
            groups = [(newer, "newer")] if newer else [(cross, "newer in another tag shape")]
        status, cand, at, how, note = by_age(registry, repo, name, tag, groups)
        if status == "current":
            say("  ok %-52s current" % image)
        elif status == "held":
            say("  -- %-52s held: %s (newest %s)" % (image, note, cand))
        elif status == "waiting":
            say("  ~  %-52s %s: %s, %s old. Under %d days, not counted" % (image, how, cand, age(at), MIN_AGE))
            waiting += 1
        elif status == "unverified":
            say("  ?  %-52s %s" % (image, ("%s: %s, but %s" % (how, cand, note)) if cand else note))
            behind += 1
        else:
            say(" %s-> %-52s %s: %s" % ("!" if major(cand) else " ", image, how, cand))
            if name in WITH:
                say("     %s" % WITH[name])
            behind += 1
        record(short, image, pinned, status, cand, at, cand and major(cand), note)
        continue
    newest, how = tag, "newer"
    if (newer or cross) and registry == "ghcr.io":
        # A newer version must also be a newer image. Relics that survive the
        # filter above, qbittorrent 14.3.9 built in 2021 among them, fail this.
        try:
            newest = newest_built(repo, tag, newer[:10]) if newer else tag
            if newest == tag and cross:
                newest, how = newest_built(repo, tag, cross), "newer in another tag shape"
        except Exception as exc:
            say("  ?  %-52s could not date the candidates: %s" % (image, exc))
            record(short, image, pinned, "unverified", note="could not date the candidates: %s" % exc)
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
        try:
            moved = rebuilt(registry, repo, tag, digest)
        except Exception as exc:                          # noqa: BLE001 - report, count
            say("  ?  %-52s could not read the digest its tag names: %s" % (image, exc))
            record(short, image, pinned, "unverified", note="could not read the digest its tag names: %s" % exc)
            behind += 1
            continue
        if moved:
            say("  ~> %-52s rebuilt: the tag names %s now, not %s" % (image, moved[:19], digest[:19]))
            record(short, image, pinned, "rebuilt", pinned, note="the tag now names %s" % moved)
            behind += 1
        else:
            say("  ok %-52s current" % image)
            record(short, image, pinned, "current")
    elif held(name, newest):
        say("  -- %-52s held: %s (newest %s)" % (image, held(name, newest), newest))
        record(short, image, pinned, "held", newest, known(registry, repo, newest), major(newest), held(name, newest))
    else:
        say(" %s-> %-52s %s: %s" % ("!" if major(newest) else " ", image, how, newest))
        if name in WITH:
            say("     %s" % WITH[name])
        record(short, image, pinned, "update", newest, known(registry, repo, newest), major(newest), WITH.get(name, ""))
        behind += 1

if JSON:
    print(json.dumps({"repo": "apps", "checked": iso(NOW), "min_age_days": MIN_AGE, "pins": PINS},
                     ensure_ascii=False, indent=1))
    sys.exit(0)
print()
if behind:
    print("%d pin(s) behind, missing, not amd64 or unverified." % behind)
    sys.exit(1)
if waiting:
    print("Every pin is current, deliberately held or waiting: %d newer only by releases under %d days old."
          % (waiting, MIN_AGE))
    sys.exit(0)
print("Every pin is current or deliberately held.")
'
